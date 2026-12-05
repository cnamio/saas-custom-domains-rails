require "securerandom"

namespace :cnamio do
  desc "Live check against api.cnamio.com: check a domain, connect it and follow its status (sandbox without credentials)"
  task :smoke, [:domain] => :environment do |_task, args|
    cnamio = CnamioClient.new
    domain = args[:domain].presence || "smoke-#{Time.now.to_i}.example.com"
    records = cnamio.records_for("cust_smoke")
    check = cnamio.check_domain(domain, records)
    puts "mode: #{cnamio.mode}, domain: #{domain}"
    puts "check_domain: provider=#{check['provider']} setupType=#{check['setupType']} connectMethods=#{check['connectMethods']} conflicts=#{check['recordConflicts'] || []}"
    job = cnamio.connect(domain, records, user_id: cnamio.credentials? ? "cust_smoke" : nil)
    puts "connect: job_id=#{job['job_id']} status=#{job['status']}"
    job["records"].each { |r| puts "  #{r['type']} #{r['host']} -> #{r['value']}" }
    # Cnamio checks propagation by itself (every 10 s at first); follow it for up to a minute.
    7.times do
      status = cnamio.status(job["job_id"])
      puts "status: #{status['status']} connected=#{status['connected']} propagation=#{status['propagation_status']}"
      break if %w[completed failed].include?(status["status"])

      sleep 10
    end
  end

  desc "Send a locally signed webhook to the running app: bin/rails 'cnamio:simulate_webhook[shop.example.com]'"
  task :simulate_webhook, [:domain, :type, :url] => :environment do |_task, args|
    domain = args[:domain] or abort("usage: bin/rails 'cnamio:simulate_webhook[shop.example.com,domain.added,http://localhost:3000]'")
    type = args[:type].presence || "domain.added"
    url = URI.join(args[:url].presence || "http://localhost:3000", "/webhooks/cnamio")
    secret = CnamioClient.new.webhook_secret or abort("Set CNAMIO_WEBHOOK_SECRET.")
    row = CustomDomain.find_by(domain: domain)
    body = JSON.generate(
      id: SecureRandom.uuid, type: type, job_id: row&.job_id, user_id: row&.customer_id || "cust_demo", domain: domain,
      provider: "sandbox", setup_type: "manual", propagation_status: type == "domain.added" ? "success" : "timeout",
      data: { records_propagated: [], records_non_propagated: [] }
    )
    timestamp = Time.now.to_i.to_s
    signature = "sha256=" + OpenSSL::HMAC.hexdigest("SHA256", secret, "#{timestamp}.#{body}")
    response = Net::HTTP.post(url, body, "Content-Type" => "application/json", "Cnamio-Timestamp" => timestamp,
      "Cnamio-Signature" => signature, "Cnamio-Event-Id" => SecureRandom.uuid)
    puts "#{response.code} #{response.body}"
  end
end
