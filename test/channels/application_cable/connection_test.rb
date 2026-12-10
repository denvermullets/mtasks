require 'test_helper'

module ApplicationCable
  class ConnectionTest < ActionCable::Connection::TestCase
    include ActionCable::TestHelper

    setup do
      @user = User.create!(name: 'Cable User', email: 'cable@example.com', password: 'password')
      @other = User.create!(name: 'Cable Other', email: 'cable-other@example.com', password: 'password')
    end

    def bearer(token)
      { 'Authorization' => "Bearer #{token.raw_token}" }
    end

    def internal_channel
      "action_cable/#{connection.connection_identifier}"
    end

    test 'connects with a cookie session and no token' do
      session = @user.sessions.create!
      cookies.signed[:mtasks_session_id] = session.id

      connect

      assert_equal @user, connection.current_user
      assert_nil connection.api_token
    end

    test 'cookie session wins over a Bearer token' do
      session = @user.sessions.create!
      cookies.signed[:mtasks_session_id] = session.id
      token = ApiToken.generate_for(@other)

      connect headers: bearer(token)

      assert_equal @user, connection.current_user
      assert_nil connection.api_token
    end

    test 'connects with a Bearer user token' do
      token = ApiToken.generate_for(@user, name: 'Phone')

      connect headers: bearer(token)

      assert_equal @user, connection.current_user
      assert_equal token, connection.api_token
      assert token.reload.last_used_at.present?
    end

    test 'a read-only user token can connect' do
      token = ApiToken.generate_for(@user, scopes: %w[read])

      connect headers: bearer(token)

      assert_equal @user, connection.current_user
    end

    test 'rejects with no credentials' do
      assert_reject_connection { connect }
    end

    test 'rejects an unknown token' do
      assert_reject_connection { connect headers: { 'Authorization' => 'Bearer not-a-real-token' } }
    end

    test 'rejects a revoked token' do
      token = ApiToken.generate_for(@user)
      token.revoke!

      assert_reject_connection { connect headers: bearer(token) }
    end

    test 'rejects host and device scoped tokens' do
      %w[host device].each do |scope|
        token = ApiToken.generate_for(@user, scopes: [scope])

        assert_reject_connection { connect headers: bearer(token) }
      end
    end

    test 'revoking the token disconnects its sockets without reconnect' do
      token = ApiToken.generate_for(@user)
      connect headers: bearer(token)

      assert_broadcast_on(internal_channel, { type: 'disconnect', reconnect: false }) do
        token.revoke!
      end
    end

    test 'revoking one token leaves sockets on other tokens and cookie sessions alone' do
      kept = ApiToken.generate_for(@user, name: 'Laptop')
      connect headers: bearer(kept)
      kept_channel = internal_channel

      session = @user.sessions.create!
      cookies.signed[:mtasks_session_id] = session.id
      connect
      cookie_channel = internal_channel

      revoked = ApiToken.generate_for(@user, name: 'Phone')
      revoked.revoke!

      assert_no_broadcasts(kept_channel)
      assert_no_broadcasts(cookie_channel)
      assert_broadcasts("action_cable/#{[@user.to_gid_param, revoked.to_gid_param].sort.join(':')}", 1)
    end
  end

  # ActionCable::Connection::TestCase calls #connect directly and never runs the Origin check, so
  # these build a real connection from a Rack env, the same way the cable server does.
  class OriginPolicyTest < ActiveSupport::TestCase
    HOST = 'justanotherissuetracker.com'.freeze

    def origin_allowed?(headers = {})
      env = Rack::MockRequest.env_for("https://#{HOST}/cable", { 'HTTP_HOST' => HOST }.merge(headers))
      Connection.new(ActionCable.server, env).send(:allow_request_origin?)
    end

    test 'a browser on the same host is allowed' do
      assert origin_allowed?('HTTP_ORIGIN' => "https://#{HOST}")
    end

    test 'a browser from a foreign origin is refused' do
      assert_not origin_allowed?('HTTP_ORIGIN' => 'https://evil.example')
    end

    test 'a request with no Origin and no token is refused' do
      assert_not origin_allowed?
    end

    test 'the app connection with a Bearer token and no Origin is allowed' do
      assert origin_allowed?('HTTP_AUTHORIZATION' => 'Bearer some-token')
    end

    test 'a Bearer connection is allowed whatever Origin it sends' do
      assert origin_allowed?('HTTP_AUTHORIZATION' => 'Bearer some-token', 'HTTP_ORIGIN' => 'https://evil.example')
    end

    test 'an empty Bearer header does not skip the check' do
      assert_not origin_allowed?('HTTP_AUTHORIZATION' => 'Bearer ', 'HTTP_ORIGIN' => 'https://evil.example')
    end
  end
end
