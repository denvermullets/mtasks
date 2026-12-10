require 'test_helper'

module Api
  module V1
    class ExclusiveScopesTest < ActionDispatch::IntegrationTest
      setup do
        @user = User.create!(name: 'Scope User', email: 'scope-excl@example.com', password: 'password')
        @workspace = Workspace.create!(name: 'Scope WS', owner: @user)
        @team = @workspace.teams.create!(name: 'Scope Team', identifier: 'SCX')
        @team.team_memberships.create!(user: @user)
      end

      def headers_for(token)
        { 'Authorization' => "Bearer #{token.raw_token}", 'Content-Type' => 'application/json' }
      end

      test 'host and device are available scopes' do
        assert_includes ApiToken::AVAILABLE_SCOPES, 'host'
        assert_includes ApiToken::AVAILABLE_SCOPES, 'device'
      end

      test 'an exclusive scope cannot be combined with any other scope' do
        %w[host device].each do |scope|
          token = @user.api_tokens.new(token_digest: SecureRandom.hex, scopes: ['read', scope])
          assert_not token.valid?, "#{scope} + read must be invalid"
        end
        assert_not @user.api_tokens.new(token_digest: SecureRandom.hex, scopes: %w[host device]).valid?
      end

      test 'host and device tokens are refused by every ordinary endpoint' do
        %w[host device].each do |scope|
          token = ApiToken.generate_for(@user, scopes: [scope])

          get api_v1_me_path, headers: headers_for(token)
          assert_response :forbidden, "GET /me with #{scope}"

          get api_v1_teams_path, headers: headers_for(token)
          assert_response :forbidden, "GET teams with #{scope}"

          get api_v1_team_projects_path(@team), headers: headers_for(token)
          assert_response :forbidden, "GET projects with #{scope}"

          post api_v1_team_labels_path(@team), params: { label: { name: 'x' } }.to_json, headers: headers_for(token)
          assert_response :forbidden, "POST labels with #{scope}"
        end
      end

      test 'user tokens reach the phone endpoints only with the matching read or write scope' do
        get api_v1_hosts_path, headers: headers_for(ApiToken.generate_for(@user, scopes: %w[write]))
        assert_response :forbidden
        put api_v1_push_device_path, params: { apns_token: 'abc' }.to_json,
                                     headers: headers_for(ApiToken.generate_for(@user, scopes: %w[read]))
        assert_response :forbidden

        token = ApiToken.generate_for(@user)
        get api_v1_hosts_path, headers: headers_for(token)
        assert_response :success
        put api_v1_push_device_path, params: { apns_token: 'abc' }.to_json, headers: headers_for(token)
        assert_response :no_content
      end

      test 'a device token still reaches only the phone endpoints' do
        token = ApiToken.generate_for(@user, scopes: %w[device])
        get api_v1_hosts_path, headers: headers_for(token)
        assert_response :success
        post api_v1_hosts_path, headers: headers_for(token)
        assert_response :forbidden
        put api_v1_push_device_path, params: { apns_token: 'abc' }.to_json, headers: headers_for(token)
        assert_response :no_content
      end
    end
  end
end
