require "test_helper"

# The session route (POST /api/cnamio/session) and the status reconciliation, with api.cnamio.com stubbed.
class CnamioSessionsControllerTest < ActionDispatch::IntegrationTest
  test "credentials: /token is called on the server with the secret, bound to the customer, the domain and the records" do
    use_env(CREDENTIALS)
    stub_cnamio
    post "/api/cnamio/session", params: { domain: " Shop.Example.com " }, as: :json
    assert_response :ok
    body = response.parsed_body
    assert_equal "app-session-token", body["token"]
    assert_equal "app_test_example", body["applicationId"]
    assert_equal "shop.example.com", body["prefilledDomain"]
    assert_equal "cust_demo", body["userId"]
    assert_equal %w[CNAME TXT], body["dnsRecords"].map { |r| r["type"] }
    refute_includes response.body, "example-secret-for-tests", "the secret never reaches the browser"
    assert_requested(:post, "https://api.cnamio.com/token") do |req|
      JSON.parse(req.body) == { "applicationId" => "app_test_example", "secret" => "example-secret-for-tests", "userId" => "cust_demo",
                                "domain" => "shop.example.com", "dnsRecords" => body["dnsRecords"] }
    end
    assert_equal "pending", CustomDomain.find_by!(domain: "shop.example.com").status
  end

  test "sandbox: no credentials -> a sandbox session, its own user id, no /token call" do
    stub_cnamio
    post "/api/cnamio/session", params: { domain: "shop.example.com" }, as: :json
    body = response.parsed_body
    assert_equal "sandbox", body["mode"]
    assert_equal "sandbox-token", body["token"]
    assert_equal "app_sandbox", body["applicationId"]
    assert_equal "sbx_user", body["userId"], "a sandbox session refuses any other user id"
    post "/api/cnamio/session", params: { domain: "blog.example.com" }, as: :json
    assert_requested :post, "https://api.cnamio.com/v1/agent/sandbox", times: 1
    assert_not_requested :post, "https://api.cnamio.com/token"
  end

  test "refused locally: invalid domain, a domain of another customer" do
    use_env(CREDENTIALS)
    stub_cnamio
    post "/api/cnamio/session", params: { domain: "not a domain" }, as: :json
    assert_response :bad_request
    CustomDomain.create!(domain: "taken.example.com", customer_id: "cust_other", status: "active")
    post "/api/cnamio/session", params: { domain: "taken.example.com" }, as: :json
    assert_response :conflict
    assert_not_requested :post, "https://api.cnamio.com/token"
  end

  test "a missing ownership key with credentials is a configuration error" do
    use_env("CNAMIO_APPLICATION_ID" => "app_x", "CNAMIO_SECRET" => "y")
    post "/api/cnamio/session", params: { domain: "shop.example.com" }, as: :json
    assert_response :internal_server_error
    assert_equal "not_configured", response.parsed_body["error"]
  end

  test "Cnamio refusing the credentials becomes a 502" do
    use_env(CREDENTIALS)
    stub_cnamio(token_status: 401)
    post "/api/cnamio/session", params: { domain: "shop.example.com" }, as: :json
    assert_response :bad_gateway
    assert_equal "cnamio_credentials", response.parsed_body["error"]
  end

  test "the job id from the connect window is kept and the status route turns the domain active" do
    use_env(CREDENTIALS)
    stub_cnamio
    post "/api/cnamio/session", params: { domain: "shop.example.com" }, as: :json
    job_id = "job_#{SecureRandom.uuid}"
    post "/api/domains/job", params: { domain: "shop.example.com", jobId: job_id }, as: :json
    assert_response :ok
    post "/api/domains/job", params: { domain: "shop.example.com", jobId: "nope" }, as: :json
    assert_response :bad_request

    get "/api/domains", as: :json
    assert_equal [["shop.example.com", "active"]], response.parsed_body["domains"].map { |d| [d["domain"], d["status"]] }
    assert_requested(:get, "https://api.cnamio.com/connect/#{job_id}/status",
      headers: { "Authorization" => "Bearer app-session-token", "applicationId" => "app_test_example" })
  end
end
