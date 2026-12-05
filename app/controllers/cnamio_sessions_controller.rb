# POST /api/cnamio/session { domain }: the customer typed a domain. Save it as pending and create a Cnamio session for
# the connect window, on the server, with the secret that never reaches the browser.
class CnamioSessionsController < ApplicationController
  def create
    domain = CustomDomain.normalize(params[:domain])
    return render(json: { error: "invalid_domain", message: "Type a domain such as shop.example.com." }, status: :bad_request) unless domain

    existing = CustomDomain.find_by(domain: domain)
    if existing && existing.customer_id != current_customer[:id]
      return render(json: { error: "domain_taken", message: "Another customer already uses this domain." }, status: :conflict)
    end

    cnamio = CnamioClient.shared
    begin
      records = cnamio.records_for(current_customer[:id])
    rescue ArgumentError => e
      return render(json: { error: "not_configured", message: e.message }, status: :internal_server_error)
    end

    cnamio_session = if cnamio.credentials?
      cnamio.create_session(user_id: current_customer[:id], domain: domain, dns_records: records)
    else
      cnamio.create_session
    end

    if existing.nil? || existing.status == "failed"
      row = existing || CustomDomain.new(domain: domain)
      row.update!(customer_id: current_customer[:id], status: "pending", job_id: nil, health: nil)
    end

    user_id = cnamio.credentials? ? current_customer[:id] : cnamio.sandbox_user_id
    body = { mode: cnamio.mode, token: cnamio_session[:token], applicationId: cnamio_session[:applicationId], dnsRecords: records, prefilledDomain: domain }
    body[:userId] = user_id if user_id
    render json: body
  rescue CnamioClient::Error => e
    render json: { error: e.status == 401 ? "cnamio_credentials" : "cnamio_unavailable", message: "Custom domains are unavailable right now." },
      status: :bad_gateway
  end
end
