module Hosts
  # Mints a host-scoped token bound to the Host (saving a new Host first) and revokes the previous
  # one, so rotating cuts the old credential off at once.
  class IssueToken < Service
    def initialize(host:)
      @host = host
    end

    def call
      Host.transaction do
        old = @host.api_token
        token = ApiToken.generate_for(@host.user, name: 'Terminal Host', scopes: %w[host])
        @host.update!(api_token: token)
        old&.revoke!
        token
      end
    end
  end
end
