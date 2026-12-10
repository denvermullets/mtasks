module ApplicationCable
  class Connection < ActionCable::Connection::Base
    # api_token is nil on cookie (web) connections. On Bearer connections it is part of the
    # connection identifier, which is what lets ApiToken#revoke! find and close that token's sockets.
    identified_by :current_user, :api_token

    def connect
      set_user_from_session || set_user_from_api_token || reject_unauthorized_connection
    end

    private

    # The Origin check stops other websites from opening a socket that rides the browser's session
    # cookie. Browsers can't set an Authorization header on a WebSocket, so a Bearer request isn't
    # coming from a browser and has no cookie to steal. Native clients (the Android Live connection)
    # send no Origin at all, so they skip the check. The token itself is still checked in #connect.
    # Every cookie (browser) connection keeps the normal same-origin / allowed_request_origins check.
    def allow_request_origin?
      bearer_token.present? || super
    end

    def set_user_from_session
      session = Session.find_by(id: cookies.signed[:mtasks_session_id])
      return false unless session

      self.current_user = session.user
    end

    # Non-browser clients (the Android Live connection) send a user token instead of a cookie. The
    # exclusive host/device scopes never open a socket, same as they never reach ordinary endpoints.
    def set_user_from_api_token
      token = ApiToken.authenticate(bearer_token)
      return false if token.nil? || token.exclusive?

      token.touch(:last_used_at)
      self.api_token = token
      self.current_user = token.user
    end

    def bearer_token
      request.authorization.to_s.delete_prefix('Bearer ').strip.presence
    end
  end
end
