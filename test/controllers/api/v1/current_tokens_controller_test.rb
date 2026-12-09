require 'test_helper'

module Api
  module V1
    class CurrentTokensControllerTest < ActionDispatch::IntegrationTest
      setup do
        @user = User.create!(name: 'Revoke User', email: 'revoke@example.com', password: 'password')
        @other = User.create!(name: 'Revoke Other', email: 'revoke-other@example.com', password: 'password')
      end

      def headers_for(token)
        { 'Authorization' => "Bearer #{token.raw_token}", 'Content-Type' => 'application/json' }
      end

      test 'revokes the calling token and later calls with it get 401' do
        token = ApiToken.generate_for(@user)

        delete api_v1_current_token_path, headers: headers_for(token)
        assert_response :no_content
        assert token.reload.revoked?

        get api_v1_me_path, headers: headers_for(token)
        assert_response :unauthorized
        delete api_v1_current_token_path, headers: headers_for(token)
        assert_response :unauthorized
      end

      test 'works for any valid token whatever its scopes' do
        [%w[read], %w[read write], %w[device], %w[host]].each do |scopes|
          token = ApiToken.generate_for(@user, scopes: scopes)

          delete api_v1_current_token_path, headers: headers_for(token)
          assert_response :no_content, "scopes #{scopes.inspect}"
          assert token.reload.revoked?, "scopes #{scopes.inspect}"
        end
      end

      test 'leaves the users other tokens and other users tokens untouched' do
        token = ApiToken.generate_for(@user, name: 'Phone')
        sibling = ApiToken.generate_for(@user, name: 'Laptop')
        foreign = ApiToken.generate_for(@other)

        delete api_v1_current_token_path, headers: headers_for(token)

        assert_not sibling.reload.revoked?
        assert_not foreign.reload.revoked?
        get api_v1_me_path, headers: headers_for(sibling)
        assert_response :success
      end

      test 'a call without a token gets 401' do
        delete api_v1_current_token_path
        assert_response :unauthorized
      end
    end
  end
end
