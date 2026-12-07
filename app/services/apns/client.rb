module Apns
  # The one place that talks APNs (apnotic, HTTP/2). Credentials come from Rails credentials
  # (apns: key_id, team_id, bundle_id, key, environment) or the APNS_* ENV vars; nothing is committed.
  # Tests set `connection` to a fake.
  module Client
    ALERT = 'A Terminal needs you'.freeze
    BAD_TOKEN_STATUSES = %w[400 410].freeze

    class << self
      attr_writer :connection

      def configured?
        @connection.present? || credentials[:key].present?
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
