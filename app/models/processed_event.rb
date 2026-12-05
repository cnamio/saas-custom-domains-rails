# Webhooks are retried with the same event id: remember the ones already handled.
class ProcessedEvent < ApplicationRecord
  validates :event_id, presence: true, uniqueness: true
end
