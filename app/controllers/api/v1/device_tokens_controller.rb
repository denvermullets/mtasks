module Api
  module V1
    # Pairing a phone. The desktop (user token) mints a short-lived, single-use code that goes in the
    # QR; the phone trades it for a device-scoped token. The code is the only credential on exchange,
    # so that one action skips token authentication.
    class DeviceTokensController < BaseController
      skip_before_action :authenticate_api_token!, only: :exchange
      skip_before_action :authorize_api_token_scope!, only: :exchange
      skip_before_action :configure_paper_trail_whodunnit, only: :exchange

      # The code is the only credential here, so cap guesses per IP.
      rate_limit to: 10, within: 1.minute, only: :exchange, with: lambda {
        render json: { error: 'Too Many Requests', message: 'Try again later' }, status: :too_many_requests
      }

      def create
        record, raw = DeviceExchangeCode.mint_for(current_user)
        render json: { code: raw, expires_at: record.expires_at.utc.iso8601 }, status: :created
      end

      def exchange
        user = DeviceExchangeCode.redeem(params[:code])
        unless user
          return render json: { error: 'Unauthorized', message: 'Invalid or expired code' },
                        status: :unauthorized
        end

        token = ApiToken.generate_for(user, name: 'Phone', scopes: %w[device])
        render json: { token: token.raw_token }
      end
    end
  end
end
