class ApplicationController < ActionController::Base
  helper_method :current_customer

  private

  # Replace with your own auth (Devise, has_secure_password...). The example has one signed-in customer.
  def current_customer
    @current_customer ||= { id: "cust_demo", name: "Acme Studio" }
  end
end
