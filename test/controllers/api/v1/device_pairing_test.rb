require 'test_helper'

module Api
  module V1
    class DevicePairingTest < ActionDispatch::IntegrationTest
      setup do
        @user = User.create!(name: 'Pair User', email: 'pair@example.com', password: 'password')
        @user_token = ApiToken.generate_for(@user)
      end

      def headers_for(raw)
        { 'Authorization' => "Bearer #{raw}", 'Content-Type' => 'application/json' }
      end

      def mint_code
        post api_v1_device_tokens_path, headers: headers_for(@user_token.raw_token)
        response.parsed_body['code']
      end

      def mint_user_code
        post api_v1_device_tokens_path, params: { kind: 'user' }.to_json, headers: headers_for(@user_token.raw_token)
        response.parsed_body['code']
      end

      def exchange(code, name: nil)
        post exchange_api_v1_device_tokens_path, params: { code: code, name: name }.compact.to_json,
                                                 headers: { 'Content-Type' => 'application/json' }
      end

      test 'a user token mints a short-lived code' do
        post api_v1_device_tokens_path, headers: headers_for(@user_token.raw_token)
        assert_response :created
        assert response.parsed_body['code'].present?
        assert_in_delta 5.minutes.from_now.to_i, Time.zone.parse(response.parsed_body['expires_at']).to_i, 5
      end

      test 'the raw code is not stored' do
        code = mint_code
        assert_not_includes DeviceExchangeCode.pluck(:code_digest), code
      end

      test 'a device or host token cannot mint codes' do
        %w[device host].each do |scope|
          token = ApiToken.generate_for(@user, scopes: [scope])
          post api_v1_device_tokens_path, headers: headers_for(token.raw_token)
          assert_response :forbidden
        end
      end

      test 'a read-only token cannot mint codes' do
        read_only = ApiToken.generate_for(@user, scopes: %w[read])
        post api_v1_device_tokens_path, headers: headers_for(read_only.raw_token)
        assert_response :forbidden
      end

      test 'exchanging a code returns a device-scoped token and needs no authorization header' do
        code = mint_code
        exchange(code)
        assert_response :success
        token = ApiToken.authenticate(response.parsed_body['token'])
        assert_equal %w[device], token.scopes
        assert_equal @user, token.user
      end

      test 'a device-kind code exchanges for a device token named Phone' do
        exchange(mint_code)
        assert_equal 'Phone', ApiToken.authenticate(response.parsed_body['token']).name
      end

      test 'a code minted for a user sign-in exchanges for a read+write token on all teams, named by the request' do
        exchange(mint_user_code, name: 'Android · Pixel 8')
        assert_response :success
        token = ApiToken.authenticate(response.parsed_body['token'])
        assert_equal %w[read write], token.scopes.sort
        assert_not token.team_scoped?
        assert_equal 'Android · Pixel 8', token.name
        assert_equal @user, token.user
        get api_v1_me_path, headers: headers_for(response.parsed_body['token'])
        assert_response :success
      end

      test 'a user-kind exchange without a name falls back to a default name' do
        exchange(mint_user_code)
        assert_equal 'Phone', ApiToken.authenticate(response.parsed_body['token']).name
      end

      test 'the exchange request cannot upgrade a device code to a user token' do
        exchange(mint_code, name: 'Sneaky')
        assert_equal %w[device], ApiToken.authenticate(response.parsed_body['token']).scopes
      end

      test 'an unknown kind is refused when minting' do
        post api_v1_device_tokens_path, params: { kind: 'admin' }.to_json, headers: headers_for(@user_token.raw_token)
        assert_response :unprocessable_entity
      end

      test 'a user-kind code is single-use and expires after 5 minutes' do
        code = mint_user_code
        exchange(code)
        assert_response :success
        exchange(code)
        assert_response :unauthorized
        expired = mint_user_code
        travel 6.minutes do
          exchange(expired)
          assert_response :unauthorized
        end
      end

      test 'a code is single-use' do
        code = mint_code
        exchange(code)
        assert_response :success
        exchange(code)
        assert_response :unauthorized
      end

      test 'an expired code is refused' do
        code = mint_code
        travel 6.minutes do
          exchange(code)
          assert_response :unauthorized
        end
      end

      test 'an unknown or blank code is refused' do
        exchange('nope')
        assert_response :unauthorized
        exchange(nil)
        assert_response :unauthorized
      end

      test 'the device token can read hosts and nothing else' do
        code = mint_code
        exchange(code)
        raw = response.parsed_body['token']
        get api_v1_hosts_path, headers: headers_for(raw)
        assert_response :success
        get api_v1_me_path, headers: headers_for(raw)
        assert_response :forbidden
      end
    end
  end
end
