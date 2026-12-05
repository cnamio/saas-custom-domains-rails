Rails.application.routes.draw do
  root "settings#show"

  post "/api/cnamio/session", to: "cnamio_sessions#create"
  get "/api/domains", to: "domains#index"
  post "/api/domains/job", to: "domains#job"

  # Register https://<your app>/webhooks/cnamio as the webhook URL in the Cnamio dashboard.
  post "/webhooks/cnamio", to: "cnamio_webhooks#create"
end
