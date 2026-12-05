require "test_helper"

# Webhook verification and the per-customer records, against vectors computed with the official Node.js SDK
# (verifyWebhook and ownershipValue), so this client signs and checks exactly like the SDKs.
class CnamioClientTest < ActiveSupport::TestCase
  SECRET = "whsec-example-for-tests".freeze
  BODY = '{"id":"evt_1","type":"domain.added","domain":"shop.example.com"}'.freeze
  TIMESTAMP = "1796500000".freeze
  SIGNATURE = "sha256=d3c6f10779c2cd1e3fb53072265a9323bc501d37230b072dd1d7000a21b1682c".freeze
  NOW = 1_796_500_100

  test "accepts the signature the SDK computes" do
    assert CnamioClient.verify_webhook(BODY, TIMESTAMP, SIGNATURE, SECRET, now: NOW)
  end

  test "refuses a wrong secret, an edited body, a bad signature and missing values" do
    refute CnamioClient.verify_webhook(BODY, TIMESTAMP, SIGNATURE, "another-secret", now: NOW)
    refute CnamioClient.verify_webhook(BODY.sub("shop", "evil"), TIMESTAMP, SIGNATURE, SECRET, now: NOW)
    refute CnamioClient.verify_webhook(BODY, TIMESTAMP, "sha256=00", SECRET, now: NOW)
    refute CnamioClient.verify_webhook(BODY, nil, SIGNATURE, SECRET, now: NOW)
    refute CnamioClient.verify_webhook(BODY, TIMESTAMP, nil, SECRET, now: NOW)
    refute CnamioClient.verify_webhook(BODY, TIMESTAMP, SIGNATURE, "", now: NOW)
    refute CnamioClient.verify_webhook(BODY, "17965e5", SIGNATURE, SECRET, now: NOW)
  end

  test "refuses a timestamp more than 5 minutes away" do
    refute CnamioClient.verify_webhook(BODY, TIMESTAMP, SIGNATURE, SECRET, now: NOW + 301)
    refute CnamioClient.verify_webhook(BODY, TIMESTAMP, SIGNATURE, SECRET, now: 1_796_500_000 - 301)
  end

  test "records: a CNAME plus the ownership TXT, same value as the SDKs" do
    records = CnamioClient.new(CREDENTIALS).records_for("cust_demo")
    assert_equal [
      { type: "CNAME", host: "{SUBDOMAIN}", value: "customers.example-saas.com", ttl: 300 },
      { type: "TXT", host: "_example-saas-verify.{SUBDOMAIN}", value: "example-saas-verify=f58f39e95ee3919bbfc6ed0fe2c19b71", ttl: 300 }
    ], records
  end

  test "credentials without an ownership key are refused; sandbox mode works without one" do
    assert_raises(ArgumentError) { CnamioClient.new("CNAMIO_APPLICATION_ID" => "app_x", "CNAMIO_SECRET" => "y").records_for("c") }
    assert_equal 2, CnamioClient.new({}).records_for("c").size
  end

  test "the webhook secret: the env value, the sandbox-only one only in sandbox mode" do
    assert_equal CnamioClient::SANDBOX_WEBHOOK_SECRET, CnamioClient.new({}).webhook_secret
    assert_nil CnamioClient.new(CREDENTIALS).webhook_secret
    assert_equal SECRET, CnamioClient.new(CREDENTIALS.merge("CNAMIO_WEBHOOK_SECRET" => SECRET)).webhook_secret
  end
end
