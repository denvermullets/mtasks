module Api
  module V1
    # Pairing a phone. The desktop (user token) mints a short-lived, single-use code that goes in the
    # QR; the phone trades it for a token. The code's kind (set when minted) decides which: `device`
    # (default) is a narrow device-scoped token, `user` a full read+write token on all teams. The
    # exchange names the token after the phone. The code is the only credential on exchange,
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
        kind = params[:kind].presence || 'device'
        unless DeviceExchangeCode::KINDS.include?(kind)
          message = "kind must be one of: #{DeviceExchangeCode::KINDS.join(', ')}"
          return render json: { error: 'Unprocessable Entity', message: message }, status: :unprocessable_entity
        end

        record, raw = DeviceExchangeCode.mint_for(current_user, kind: kind)
        render json: { code: raw, expires_at: record.expires_at.utc.iso8601 }, status: :created
      end

      def exchange
        code = DeviceExchangeCode.redeem(params[:code])
        unless code
          return render json: { error: 'Unauthorized', message: 'Invalid or expired code' },
                        status: :unauthorized
        end

        name = params[:name].to_s.strip.first(100).presence || 'Phone'
        scopes = code.kind == 'user' ? ApiToken::USER_SCOPES : %w[device]
        token = ApiToken.generate_for(code.user, name: name, scopes: scopes)
        render json: { token: token.raw_token }
      end
    end
  end
end
