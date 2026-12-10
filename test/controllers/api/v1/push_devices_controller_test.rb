require 'test_helper'

module Api
  module V1
    class PushDevicesControllerTest < ActionDispatch::IntegrationTest
      setup do
        @user = User.create!(name: 'Push User', email: 'push@example.com', password: 'password')
        @other = User.create!(name: 'Push Other', email: 'push-other@example.com', password: 'password')
        @device = ApiToken.generate_for(@user, scopes: %w[device])
        @host = Host.create!(user: @user)
        @other_host = Host.create!(user: @other)
      end

      def headers_for(token)
        { 'Authorization' => "Bearer #{token.raw_token}", 'Content-Type' => 'application/json' }
      end

      test 'device token sets its apns token and followed hosts' do
        put api_v1_push_device_path, params: { apns_token: 'abc123', host_ids: [@host.id] }.to_json,
                                     headers: headers_for(@device)
        assert_response :success
        device = PushDevice.find_by!(api_token: @device)
        assert_equal 'abc123', device.apns_token
        assert_equal [@host.id], device.hosts.pluck(:id)
      end

      test 'a second call updates the same registration and replaces followed hosts' do
        second = Host.create!(user: @user)
        put api_v1_push_device_path, params: { apns_token: 'a', host_ids: [@host.id] }.to_json,
                                     headers: headers_for(@device)
        put api_v1_push_device_path, params: { apns_token: 'b', host_ids: [second.id] }.to_json,
                                     headers: headers_for(@device)
        assert_response :success
        assert_equal 1, PushDevice.where(api_token: @device).count
        device = PushDevice.find_by!(api_token: @device)
        assert_equal 'b', device.apns_token
        assert_equal [second.id], device.hosts.pluck(:id)
      end

      test 'following another users host is rejected' do
        put api_v1_push_device_path, params: { apns_token: 'a', host_ids: [@other_host.id] }.to_json,
                                     headers: headers_for(@device)
        assert_response :unprocessable_entity
        assert_nil PushDevice.find_by(api_token: @device)
      end

      test 'a blank apns token is rejected' do
        put api_v1_push_device_path, params: { apns_token: '', host_ids: [] }.to_json, headers: headers_for(@device)
        assert_response :unprocessable_entity
      end

      test 'a concurrent first registration that loses the insert race still succeeds' do
        calls = 0
        user = @user
        device = @device
        original = PushDevice.method(:find_or_initialize_by)
        PushDevice.define_singleton_method(:find_or_initialize_by) do |attrs|
          calls += 1
          if calls == 1
            create!(user: user, api_token: device, apns_token: 'winner')
            new(attrs)
          else
            original.call(attrs)
          end
        end
        begin
          put api_v1_push_device_path, params: { apns_token: 'loser', host_ids: [@host.id] }.to_json,
                                       headers: headers_for(@device)
        ensure
          PushDevice.singleton_class.remove_method(:find_or_initialize_by)
        end
        assert_response :success
        assert_equal 1, PushDevice.where(api_token: @device).count
        assert_equal 'loser', PushDevice.find_by!(api_token: @device).apns_token
      end

      test 'a write user token sets its own registration' do
        user_token = ApiToken.generate_for(@user)
        put api_v1_push_device_path, params: { apns_token: 'android', host_ids: [@host.id] }.to_json,
                                     headers: headers_for(user_token)
        assert_response :success
        device = PushDevice.find_by!(api_token: user_token)
        assert_equal 'android', device.apns_token
        assert_equal [@host.id], device.hosts.pluck(:id)
      end

      test 'read-only and host tokens cannot manage push registration' do
        [ApiToken.generate_for(@user, scopes: %w[read]), ApiToken.generate_for(@user, scopes: %w[host])].each do |t|
          put api_v1_push_device_path, params: { apns_token: 'a', host_ids: [] }.to_json, headers: headers_for(t)
          assert_response :forbidden
        end
      end

      test 'revoking the device token drops its registration' do
        put api_v1_push_device_path, params: { apns_token: 'a', host_ids: [] }.to_json, headers: headers_for(@device)
        @device.revoke!
        put api_v1_push_device_path, params: { apns_token: 'a', host_ids: [] }.to_json, headers: headers_for(@device)
        assert_response :unauthorized
      end
    end
  end
end
