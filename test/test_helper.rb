ENV["RAILS_ENV"] ||= "test"
require_relative "../config/environment"
require "rails/test_help"
require "webmock/minitest" # every HTTP call is stubbed: nothing reaches api.cnamio.com

class ActiveSupport::TestCase
  CNAMIO_ENV = %w[CNAMIO_APPLICATION_ID CNAMIO_SECRET CNAMIO_OWNERSHIP_KEY CNAMIO_WEBHOOK_SECRET CUSTOM_DOMAIN_TARGET CNAMIO_BASE_URL].freeze
  CREDENTIALS = { "CNAMIO_APPLICATION_ID" => "app_test_example", "CNAMIO_SECRET" => "example-secret-for-tests", "CNAMIO_OWNERSHIP_KEY" => "k" * 32 }.freeze

  setup do
    @saved_env = ENV.to_h.slice(*CNAMIO_ENV)
    CNAMIO_ENV.each { |key| ENV.delete(key) }
    CnamioClient.reset!
  end

  teardown do
    CNAMIO_ENV.each { |key| ENV.delete(key) }
    ENV.update(@saved_env)
    CnamioClient.reset!
  end

  def use_env(values)
    CNAMIO_ENV.each { |key| ENV.delete(key) }
    values.each { |key, value| ENV[key] = value }
    CnamioClient.reset!
  end

  def stub_cnamio(token_status: 200)
    json = { "Content-Type" => "application/json" }
    stub_request(:post, "https://api.cnamio.com/v1/agent/sandbox").to_return(status: 201, headers: json, body: {
      application_id: "app_sandbox", auth_token: "sandbox-token", user_id: "sbx_user", expires_at: (Time.now.utc + 1800).iso8601
    }.to_json)
    token_body = token_status == 200 ? { auth_token: "app-session-token" } : { message: "Invalid application credentials." }
    stub_request(:post, "https://api.cnamio.com/token").to_return(status: token_status, headers: json, body: token_body.to_json)
    stub_request(:get, %r{\Ahttps://api\.cnamio\.com/connect/job_[0-9a-f-]{36}/status\z}).to_return(status: 200, headers: json,
      body: { status: "completed", connected: true, health: "healthy" }.to_json)
  end
end
