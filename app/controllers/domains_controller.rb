class DomainsController < ApplicationController
  JOB_ID = /\Ajob_[0-9a-f-]{36}\z/

  # GET /api/domains: the customer's domains. Pending ones with a job are reconciled with GET /connect/{jobId}/status,
  # which also covers a webhook that never arrived (and sandbox mode, which sends none).
  def index
    cnamio = CnamioClient.shared
    rows = CustomDomain.where(customer_id: current_customer[:id]).order(:domain).to_a
    rows.each do |row|
      next unless row.status == "pending" && row.job_id.present?

      begin
        status = cnamio.status(row.job_id)
      rescue CnamioClient::Error
        next # not now (rate limit, network, or an expired sandbox session): keep it pending
      end
      case status["status"]
      when "completed" then row.update!(status: "active", health: status["health"])
      when "failed" then row.update!(status: "failed")
      end
    end
    render json: { mode: cnamio.mode, domains: rows.map(&:as_page_json) }
  end

  # POST /api/domains/job { domain, jobId }: the connect window finished (onCnamioSuccess); keep its job id.
  def job
    domain = CustomDomain.normalize(params[:domain])
    row = domain && CustomDomain.find_by(domain: domain, customer_id: current_customer[:id])
    return render(json: { error: "unknown_domain" }, status: :not_found) unless row

    job_id = params[:jobId].to_s
    return render(json: { error: "invalid_job" }, status: :bad_request) unless job_id.match?(JOB_ID)

    row.update!(job_id: job_id, status: "pending") unless row.status == "active"
    render json: { domain: row.domain, jobId: job_id }
  end
end
