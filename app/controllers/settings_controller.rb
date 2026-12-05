class SettingsController < ApplicationController
  layout false

  def show
    @mode = CnamioClient.shared.mode
  end
end
