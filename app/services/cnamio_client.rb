require "json"
require "net/http"
require "openssl"
require "time"

# Server only: this app's Cnamio client. There is no Ruby SDK, so it calls the documented REST API
# (https://cnamio.com/openapi.json) with net/http, the way the Node.js and Python SDKs do.
#
# - CNAMIO_APPLICATION_ID and CNAMIO_SECRET set: your own test or live application ("credentials" mode).
# - Not set: "sandbox" mode. A 30-minute session of Cnamio's agent sandbox (POST /v1/agent/sandbox, the REST twin of
#   the MCP tool start_sandbox) stands in for your application. No account, nothing real is read or written: any
#   domain connects, conflict.<domain> has a record in the way, pending.<domain> never propagates. The sandbox sends no
#   webhooks to you, so this app also reconciles with the status route (and `bin/rails cnamio:simulate_webhook` sends
#   a locally signed webhook to try the endpoint).
class CnamioClient
  # A non-2xx answer from Cnamio (status 0 when Cnamio could not be reached).
  class Error < StandardError
    attr_reader :status

    def initialize(status, message = nil)
      super(message.presence || "Cnamio answered #{status}")
      @status = status
    end
  end

  API_BASE_URL = "https://api.cnamio.com".freeze
  # Not secrets: only accepted in sandbox mode, so the example runs with no setup.
  SANDBOX_WEBHOOK_SECRET = "sandbox-mode-only-webhook-secret".freeze
  SANDBOX_OWNERSHIP_KEY = "sandbox-mode-only-ownership-key".freeze
  RECORD_PREFIX = "example-saas-verify".freeze
  SESSION_REUSE = 50 * 60 # session tokens live 60 minutes
  NETWORK_ERRORS = [SocketError, SystemCallError, Timeout::Error, OpenSSL::SSL::SSLError, IOError].freeze
  SHARED_LOCK = Mutex.new

  # One per server process, so sessions are reused across requests.
  def self.shared
    SHARED_LOCK.synchronize { @shared ||= new }
  end

  # Tests only: forget the shared client after changing the environment.
  def self.reset!
    SHARED_LOCK.synchronize { @shared = nil }
  end

  # Cnamio-Signature is "sha256=<hex>" of HMAC-SHA256("{Cnamio-Timestamp}.{raw body}"); the timestamp must be
  # within 5 minutes. Pass the raw body exactly as received.
  def self.verify_webhook(raw_body, timestamp, signature, secret, now: Time.now.to_i, tolerance: 300)
    timestamp = timestamp.to_s
    return false if secret.blank? || !timestamp.match?(/\A\d{1,12}\z/) || (now - timestamp.to_i).abs > tolerance

    expected = "sha256=" + OpenSSL::HMAC.hexdigest("SHA256", secret, "#{timestamp}.#{raw_body}")
    ActiveSupport::SecurityUtils.secure_compare(expected, signature.to_s)
  end

  attr_reader :mode

  def initialize(env = ENV)
    @base_url = (env["CNAMIO_BASE_URL"].presence || API_BASE_URL).chomp("/")
    @application_id = env["CNAMIO_APPLICATION_ID"].presence
    @secret = env["CNAMIO_SECRET"].presence
    @ownership_key = env["CNAMIO_OWNERSHIP_KEY"].presence
    @webhook_secret = env["CNAMIO_WEBHOOK_SECRET"].presence
    @target = env["CUSTOM_DOMAIN_TARGET"].presence || "customers.example-saas.com"
    @mode = @application_id && @secret ? :credentials : :sandbox
    @lock = Mutex.new
    @server_session = nil
    @sandbox = nil
  end

  def credentials? = mode == :credentials
  def sandbox? = mode == :sandbox

  # A CNAME to your hosting plus a TXT only this customer can satisfy (same values as recordsForUser in the SDKs).
  def records_for(customer_id)
    key = @ownership_key || (sandbox? ? SANDBOX_OWNERSHIP_KEY : nil)
    raise ArgumentError, "Set CNAMIO_OWNERSHIP_KEY (any long random string) in the server environment." unless key

    value = OpenSSL::HMAC.hexdigest("SHA256", key, customer_id.to_s)[0, 32]
    [
      { type: "CNAME", host: "{SUBDOMAIN}", value: @target, ttl: 300 },
      { type: "TXT", host: "_#{RECORD_PREFIX}.{SUBDOMAIN}", value: "#{RECORD_PREFIX}=#{value}", ttl: 300 }
    ]
  end

  # POST /token: a 60-minute session for the connect window. Binding the user, the domain and the records means the
  # page cannot change them. In sandbox mode, the sandbox session (the browser and the server must share it: a
  # sandbox session only sees the connections it started).
  def create_session(user_id: nil, domain: nil, dns_records: nil)
    if sandbox?
      session = sandbox_session
      return { token: session["auth_token"], applicationId: session["application_id"] }
    end

    body = { applicationId: @application_id, secret: @secret }
    body[:userId] = user_id.to_s if user_id
    body[:domain] = domain if domain
    body[:dnsRecords] = dns_records if dns_records
    data = request(:post, "/token", body: body)
    { token: data.fetch("auth_token"), applicationId: @application_id }
  end

  # A sandbox session has a user id of its own and refuses any other one.
  def sandbox_user_id
    sandbox? ? @sandbox&.fetch("user_id") : nil
  end

  def check_domain(domain, dns_records)
    session_call(:post, "/checkdomain", { domain: domain, dnsRecords: dns_records, checkConflicts: true })
  end

  # Manual setup: returns the exact records to show and starts watching propagation.
  def connect(domain, dns_records, user_id: nil)
    body = { domain: domain, dnsRecords: dns_records }
    body[:userId] = user_id.to_s if user_id
    session_call(:post, "/connect", body)
  end

  # { "status" => "pending" | "in_progress" | "completed" | "failed", "connected" => ..., "health" => ... }
  def status(job_id)
    session_call(:get, "/connect/#{URI.encode_www_form_component(job_id)}/status")
  end

  def webhook_secret
    @webhook_secret || (sandbox? ? SANDBOX_WEBHOOK_SECRET : nil)
  end

  private

  # Session-token routes: Authorization: Bearer <token> plus the applicationId header. An expired token is renewed once.
  def session_call(method, path, body = nil)
    attempts = 0
    begin
      token = session_token(force: attempts.positive?)
      application_id = sandbox? ? @sandbox["application_id"] : @application_id
      request(method, path, body: body, headers: { "Authorization" => "Bearer #{token}", "applicationId" => application_id })
    rescue Error => e
      attempts += 1
      retry if e.status == 401 && attempts == 1
      raise
    end
  end

  def session_token(force: false)
    return sandbox_session(force: force)["auth_token"] if sandbox?

    @lock.synchronize do
      if force || @server_session.nil? || @server_session[:renew_at] <= Time.now
        @server_session = { token: create_session[:token], renew_at: Time.now + SESSION_REUSE }
      end
      @server_session[:token]
    end
  end

  # One sandbox session per process, renewed a minute before it expires.
  def sandbox_session(force: false)
    @lock.synchronize do
      if force || @sandbox.nil? || Time.iso8601(@sandbox["expires_at"]) - 60 <= Time.now
        @sandbox = request(:post, "/v1/agent/sandbox", body: { client: { name: "saas-custom-domains-rails" } })
      end
      @sandbox
    end
  end

  def request(method, path, body: nil, headers: {})
    uri = URI.parse(@base_url + path)
    req = (method == :get ? Net::HTTP::Get : Net::HTTP::Post).new(uri)
    req["Accept"] = "application/json"
    req["User-Agent"] = "saas-custom-domains-rails"
    headers.each { |name, value| req[name] = value }
    if body
      req["Content-Type"] = "application/json"
      req.body = JSON.generate(body)
    end
    response = Net::HTTP.start(uri.host, uri.port, use_ssl: uri.scheme == "https", open_timeout: 10, read_timeout: 30) do |http|
      http.request(req)
    end
    data = response.body.present? ? (JSON.parse(response.body) rescue nil) : nil
    raise Error.new(response.code.to_i, data.is_a?(Hash) ? data["message"] : nil) unless response.is_a?(Net::HTTPSuccess)

    data
  rescue *NETWORK_ERRORS => e
    raise Error.new(0, "Cnamio could not be reached (#{e.class}).")
  end
end
