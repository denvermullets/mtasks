module Api
  module V1
    # The calling token's own lifecycle, so a phone can revoke itself at sign-out. Revocation is
    # the same ApiToken#revoke! the web /api-tokens page uses.
    class CurrentTokensController < BaseController
      # Any valid token may revoke itself, whatever its scopes (read-only, device and host
      # included). Authentication still applies; there is just no scope to require.
      skip_before_action :authorize_api_token_scope!

      def destroy
        @current_api_token.revoke!
        head :no_content
      end
    end
  end
end
