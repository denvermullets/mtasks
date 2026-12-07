module Apns
  # The one place that talks APNs (apnotic, HTTP/2). Credentials come from Rails credentials
  # (apns: key_id, team_id, bundle_id, key, environment) or the APNS_* ENV vars; nothing is committed.
  # Tests set `connection` to a fake.
  module Client
    ALERT = 'A Terminal needs you'.freeze
    DEAD_TOKEN_REASONS = %w[BadDeviceToken DeviceTokenNotForTopic].freeze

    class << self
      attr_writer :connection

      def configured?
        @connection.present? || credentials[:key].present?
      end

      # APNs says the token will never work again: 410, or a 400 naming the token (other 400s are
      # about the payload or topic and say nothing about this device).
      def dead_token?(response)
        return false unless response

        status = response.status.to_s
        return true if status == '410'

        body = response.body
        status == '400' && body.is_a?(Hash) && DEAD_TOKEN_REASONS.include?(body['reason'])
      end

      # Returns the Apnotic response (or nil when unconfigured).
      def deliver(apns_token:, host_id:, terminal_id:)
        return nil unless configured?

        connection.push(build(apns_token, host_id, terminal_id))
      end

      private

      def build(apns_token, host_id, terminal_id)
        Apnotic::Notification.new(apns_token).tap do |n|
          n.alert = ALERT
          n.topic = credentials[:bundle_id]
          n.apns_collapse_id = "host-#{host_id}"
          n.custom_payload = { host_id: host_id, terminal_id: terminal_id }
        end
      end

      def connection
        @connection ||= begin
          opts = { auth_method: :token, cert_path: StringIO.new(credentials[:key].to_s),
                   team_id: credentials[:team_id], key_id: credentials[:key_id] }
          if credentials[:environment].to_s == 'production'
            Apnotic::Connection.new(opts)
          else
            Apnotic::Connection.development(opts)
          end
        end
      end

      def credentials
        creds = Rails.application.credentials.apns || {}
        %i[key key_id team_id bundle_id environment].index_with do |k|
          ENV.fetch("APNS_#{k.to_s.upcase}", creds[k])
        end
      end
    end
  end
end
