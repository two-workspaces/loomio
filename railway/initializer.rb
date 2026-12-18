# frozen_string_literal: true

# Added by the Railway template (two-workspaces/loomio); not part of Loomio.

# Railway's edge sends "X-Forwarded-For: visitor, edge node" and X-Real-IP with the visitor's
# address (it replaces one sent by the visitor). Thruster then adds the edge's internal address.
# Rails would take one of the last two for the visitor, so every sign-in limit would be shared by
# everyone. Hand on the visitor's address alone.
class RailwayClientIp
  def initialize(app)
    @app = app
  end

  def call(env)
    visitor = begin
      IPAddr.new(env["HTTP_X_REAL_IP"].to_s.strip).to_s
    rescue IPAddr::Error
      nil
    end
    if visitor
      env["HTTP_X_FORWARDED_FOR"] = visitor
    else
      env.delete("HTTP_X_FORWARDED_FOR")
    end
    env.delete("HTTP_CLIENT_IP")
    env.delete("HTTP_FORWARDED")
    @app.call(env)
  end
end
Rails.application.config.middleware.insert_before 0, RailwayClientIp

# The trial sign-up of loomio.com (POST /api/v1/trials) creates an account and a group without
# looking at FEATURES_DISABLE_CREATE_USER or FEATURES_DISABLE_CREATE_GROUP. Close it with them.
module RailwayClosedTrials
  def create
    features = AppConfig.app_features
    return super if features[:create_user] && features[:create_group]

    render json: { errors: { user_email: [ I18n.t("auth_form.invitation_required") ] } }, status: :forbidden
  end
end
Rails.application.config.to_prepare do
  unless Api::V1::TrialsController.include?(RailwayClosedTrials)
    Api::V1::TrialsController.prepend(RailwayClosedTrials)
  end
end

# Without SMTP Loomio keeps every "sent" e-mail in memory for good and nobody sees it. Drop them.
# Sign-in codes are never written to the log: an administrator lets people in with "Sign in as".
class RailwayNoDelivery
  def initialize(settings)
    @settings = settings
  end

  def deliver!(mail)
    return unless mail.subject == I18n.t("email.login.subject", site_name: AppConfig.theme[:site_name])

    Rails.logger.warn("railway: someone asked for a sign-in e-mail, but no SMTP server is set, so none was sent. " \
                      "An administrator can make them a one-time link: Admin > Users > the person > Sign in as")
  end
end
if ENV["SMTP_SERVER"].blank?
  Rails.application.config.action_mailer.delivery_method = :railway_none
  ActiveSupport.on_load(:action_mailer) do
    add_delivery_method :railway_none, RailwayNoDelivery
    self.delivery_method = :railway_none
  end
end
