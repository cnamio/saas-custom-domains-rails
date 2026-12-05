# A customer's own domain. pending: waiting for DNS · active: Cnamio confirmed every record · failed: 72 h without that.
# health is the monitoring state after connection (domain.records_missing / domain.records_restored).
class CustomDomain < ApplicationRecord
  STATUSES = %w[pending active failed].freeze
  FORMAT = /\A(?=.{4,253}\z)([a-z0-9](?:[a-z0-9-]{0,61}[a-z0-9])?\.)+[a-z]{2,63}\z/

  validates :domain, presence: true, uniqueness: true, format: { with: FORMAT }
  validates :customer_id, presence: true
  validates :status, inclusion: { in: STATUSES }

  def self.normalize(value)
    name = value.is_a?(String) ? value.strip.downcase.delete_suffix(".") : ""
    name.match?(FORMAT) ? name : nil
  end

  def as_page_json
    { domain: domain, status: status, health: health, jobId: job_id, updatedAt: updated_at&.iso8601 }
  end
end
