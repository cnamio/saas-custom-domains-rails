# POST /webhooks/cnamio: verify the signature over the raw body, then apply the event. domain.added means every record
# is live. Answer 2xx only after storing the result: anything else is retried by Cnamio. No CSRF: Cnamio signs it.
class CnamioWebhooksController < ActionController::API
  def create
    secret = CnamioClient.shared.webhook_secret
    return render(json: { error: "webhook_secret_missing" }, status: :service_unavailable) unless secret

    raw = request.raw_post # the raw body: the signature covers these exact bytes
    unless CnamioClient.verify_webhook(raw, request.headers["Cnamio-Timestamp"], request.headers["Cnamio-Signature"], secret)
      return render(json: { error: "bad_signature" }, status: :unauthorized)
    end

    event = begin
      JSON.parse(raw)
    rescue JSON::ParserError
      nil
    end
    return render(json: { error: "invalid_json" }, status: :bad_request) unless event.is_a?(Hash)

    event_id = event["id"].presence
    return render(json: { received: true, duplicate: true }) if event_id && ProcessedEvent.exists?(event_id: event_id)

    CustomDomain.transaction do
      apply(event)
      ProcessedEvent.create!(event_id: event_id) if event_id
    end
    render json: { received: true }
  end

  private

  def apply(event)
    # Match by job id first; otherwise the domain must belong to the customer the event names (user_id).
    row = CustomDomain.find_by(job_id: event["job_id"]) if event["job_id"].present?
    if row.nil? && event["domain"].present? && event["user_id"].present?
      row = CustomDomain.find_by(domain: event["domain"], customer_id: event["user_id"])
    end
    return if row.nil? # an unknown domain still gets a 200, so it is not retried

    case event["type"]
    when "domain.added" then row.assign_attributes(status: "active", health: "healthy")
    when "domain.propagation.timeout" then row.status = "failed"
    when "domain.records_missing", "domain.records_restored" then row.health = event["health"]
    end
    row.job_id = event["job_id"].presence || row.job_id
    row.save!
  end
end
