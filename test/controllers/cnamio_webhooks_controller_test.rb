require "test_helper"

# The webhook route (POST /webhooks/cnamio): signature over the raw body, timestamp window, idempotency.
class CnamioWebhooksControllerTest < ActionDispatch::IntegrationTest
  SECRET = "whsec-example-for-tests".freeze

  setup do
    @job_id = "job_#{SecureRandom.uuid}"
    CustomDomain.create!(domain: "shop.example.com", customer_id: "cust_demo", status: "pending", job_id: @job_id)
  end

  def send_event(event, secret: SECRET, timestamp: Time.now.to_i, body: nil, signed: true)
    raw = event.to_json
    signature = "sha256=" + OpenSSL::HMAC.hexdigest("SHA256", secret, "#{timestamp}.#{raw}")
    headers = { "CONTENT_TYPE" => "application/json" }
    headers.merge!("Cnamio-Timestamp" => timestamp.to_s, "Cnamio-Signature" => signature) if signed
    post "/webhooks/cnamio", params: body || raw, headers: headers
  end

  def added(**extra)
    { id: SecureRandom.uuid, type: "domain.added", job_id: @job_id, user_id: "cust_demo", domain: "shop.example.com" }.merge(extra)
  end

  def domain_status = CustomDomain.find_by!(domain: "shop.example.com").status

  test "a valid domain.added marks the domain active" do
    use_env(CREDENTIALS.merge("CNAMIO_WEBHOOK_SECRET" => SECRET))
    send_event(added)
    assert_response :ok
    assert_equal "active", domain_status
  end

  test "refused with 401 and nothing changes: wrong secret, edited body, old timestamp, no headers" do
    use_env(CREDENTIALS.merge("CNAMIO_WEBHOOK_SECRET" => SECRET))
    event = added
    send_event(event, secret: "another-secret")
    assert_response :unauthorized
    send_event(event, body: event.merge(domain: "evil.example.com").to_json)
    assert_response :unauthorized
    send_event(event, timestamp: Time.now.to_i - 301)
    assert_response :unauthorized
    send_event(event, signed: false)
    assert_response :unauthorized
    assert_equal "pending", domain_status
  end

  test "with credentials the sandbox-only secret is refused, and a missing secret answers 503" do
    use_env(CREDENTIALS.merge("CNAMIO_WEBHOOK_SECRET" => SECRET))
    send_event(added, secret: CnamioClient::SANDBOX_WEBHOOK_SECRET)
    assert_response :unauthorized
    use_env(CREDENTIALS)
    send_event(added)
    assert_response :service_unavailable
  end

  test "sandbox mode accepts the sandbox-only secret" do
    use_env({})
    send_event(added, secret: CnamioClient::SANDBOX_WEBHOOK_SECRET)
    assert_response :ok
    assert_equal "active", domain_status
  end

  test "retries are idempotent; timeouts fail the domain; unknown domains and other events get a 200" do
    use_env(CREDENTIALS.merge("CNAMIO_WEBHOOK_SECRET" => SECRET))
    timeout = { id: SecureRandom.uuid, type: "domain.propagation.timeout", job_id: @job_id, user_id: "cust_demo", domain: "shop.example.com" }
    send_event(timeout)
    assert_equal "failed", domain_status
    send_event(timeout)
    assert_equal true, response.parsed_body["duplicate"]
    send_event({ id: SecureRandom.uuid, type: "domain.added", job_id: "job_#{SecureRandom.uuid}", user_id: "cust_other", domain: "shop.example.com" })
    assert_response :ok
    assert_equal "failed", domain_status, "another customer cannot claim this domain"
    send_event({ id: SecureRandom.uuid, type: "webhook.test", application_id: "app_test" })
    assert_response :ok
  end
end
