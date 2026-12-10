require 'test_helper'

module Api
  module V1
    class HostsControllerTest < ActionDispatch::IntegrationTest
      include ActiveJob::TestHelper

      setup do
        @user = User.create!(name: 'Host Owner', email: 'host-owner@example.com', password: 'password')
        @other = User.create!(name: 'Other Owner', email: 'host-other@example.com', password: 'password')
        @user_token = ApiToken.generate_for(@user)
      end

      def headers_for(token)
        { 'Authorization' => "Bearer #{token.raw_token}", 'Content-Type' => 'application/json' }
      end

      def register_host(user_token = @user_token, **params)
        post api_v1_hosts_path, params: params.to_json, headers: headers_for(user_token)
        body = response.parsed_body
        [Host.find(body['host']['id']), body['token']]
      end

      def host_headers(raw)
        { 'Authorization' => "Bearer #{raw}", 'Content-Type' => 'application/json' }
      end

      def report(host, raw, **overrides)
        body = { host_id: host.id, protocol_version: 1, status: 'online',
                 terminals: [{ id: 't1', state: 'working' }, { id: 't2', state: 'needs_you' }],
                 notify: [] }.merge(overrides)
        put state_api_v1_host_path(host), params: body.to_json, headers: host_headers(raw)
      end

      def device_for(user)
        ApiToken.generate_for(user, scopes: %w[device])
      end

      # --- registration ---

      test 'user token registers a host and gets a host-scoped token bound to it' do
        assert_difference -> { Host.count }, 1 do
          post api_v1_hosts_path, headers: headers_for(@user_token)
        end
        assert_response :created
        raw = response.parsed_body['token']
        host = Host.find(response.parsed_body['host']['id'])
        assert_equal @user, host.user
        token = ApiToken.authenticate(raw)
        assert_equal %w[host], token.scopes
        assert_equal token, host.api_token
      end

      test 'registering with an existing host_id rotates its token and revokes the old one' do
        host, old_raw = register_host
        post api_v1_hosts_path, params: { host_id: host.id }.to_json, headers: headers_for(@user_token)
        assert_response :success
        new_raw = response.parsed_body['token']
        assert_not_equal old_raw, new_raw
        assert_equal host.id, response.parsed_body['host']['id']
        assert_equal 1, Host.where(user: @user).count

        report(host, old_raw)
        assert_response :unauthorized
        report(host, new_raw)
        assert_response :success
      end

      test 'rotating another users host is not found' do
        other_host, = register_host(ApiToken.generate_for(@other))
        post api_v1_hosts_path, params: { host_id: other_host.id }.to_json, headers: headers_for(@user_token)
        assert_response :not_found
      end

      test 'a read-only user token cannot register a host' do
        read_only = ApiToken.generate_for(@user, scopes: %w[read])
        post api_v1_hosts_path, headers: headers_for(read_only)
        assert_response :forbidden
      end

      test 'a host token cannot register hosts' do
        _, raw = register_host
        post api_v1_hosts_path, headers: host_headers(raw)
        assert_response :forbidden
      end

      # --- state report ---

      test 'host token reports state and rows are replaced' do
        host, raw = register_host
        report(host, raw)
        assert_response :success
        assert_equal({ 't1' => 'working', 't2' => 'needs_you' }, host.host_terminals.pluck(:terminal_id, :state).to_h)
        assert_equal 'online', host.reload.status
        assert_equal 1, host.protocol_version

        report(host, raw, status: 'asleep', terminals: [{ id: 't2', state: 'idle' }, { id: 't3', state: 'stopped' }])
        assert_response :success
        assert_equal({ 't2' => 'idle', 't3' => 'stopped' }, host.host_terminals.pluck(:terminal_id, :state).to_h)
        assert_equal 'asleep', host.reload.status
      end

      test 'an empty terminal list clears the host' do
        host, raw = register_host
        report(host, raw)
        report(host, raw, terminals: [])
        assert_response :success
        assert_equal 0, host.host_terminals.count
      end

      test 'state report rejects names, working directories, tabs and mac name' do
        host, raw = register_host
        report(host, raw, mac_name: "Ryan's Mac")
        assert_response :unprocessable_entity
        report(host, raw, terminals: [{ id: 't1', state: 'idle', name: 'secret', cwd: '/Users/x' }])
        assert_response :unprocessable_entity
        report(host, raw, tabs: [])
        assert_response :unprocessable_entity
        assert_equal 0, host.host_terminals.count
      end

      test 'state report validates status, terminal state and protocol version' do
        host, raw = register_host
        report(host, raw, status: 'dozing')
        assert_response :unprocessable_entity
        report(host, raw, terminals: [{ id: 't1', state: 'confused' }])
        assert_response :unprocessable_entity
        report(host, raw, protocol_version: nil)
        assert_response :unprocessable_entity
        report(host, raw, terminals: [{ id: 't1', state: 'idle' }, { id: 't1', state: 'idle' }])
        assert_response :unprocessable_entity
      end

      test 'a host token only reaches its own host' do
        host, = register_host
        _, other_raw = register_host
        report(host, other_raw)
        assert_response :not_found
      end

      test 'a user token cannot report state' do
        host, = register_host
        put state_api_v1_host_path(host), params: { protocol_version: 1, status: 'online', terminals: [] }.to_json,
                                          headers: headers_for(@user_token)
        assert_response :forbidden
      end

      test 'a mismatched host_id in the body is rejected' do
        host, raw = register_host
        report(host, raw, host_id: host.id + 1000)
        assert_response :unprocessable_entity
      end

      # --- delete ---

      test 'deleting a host removes it and revokes its token' do
        host, raw = register_host
        report(host, raw)
        delete api_v1_host_path(host), headers: headers_for(@user_token)
        assert_response :no_content
        assert_not Host.exists?(host.id)
        report(host, raw)
        assert_response :unauthorized
      end

      test 'deleting another users host is not found' do
        other_host, = register_host(ApiToken.generate_for(@other))
        delete api_v1_host_path(other_host), headers: headers_for(@user_token)
        assert_response :not_found
        assert Host.exists?(other_host.id)
      end

      # --- read ---

      test 'device token lists only the users hosts with terminal states' do
        host, raw = register_host
        report(host, raw)
        other_host, other_raw = register_host(ApiToken.generate_for(@other))
        report(other_host, other_raw)

        get api_v1_hosts_path, headers: headers_for(device_for(@user))
        assert_response :success
        hosts = response.parsed_body['hosts']
        assert_equal([host.id], hosts.map { |h| h['id'] })
        assert_equal 'online', hosts.first['status']
        assert_equal([{ 'id' => 't1', 'state' => 'working' }, { 'id' => 't2', 'state' => 'needs_you' }],
                     hosts.first['terminals'].sort_by { |t| t['id'] })
      end

      test 'a host silent for 25 minutes reads offline, computed at read time' do
        host, raw = register_host
        report(host, raw)
        device = device_for(@user)

        travel 24.minutes do
          get api_v1_hosts_path, headers: headers_for(device)
          assert_equal 'online', response.parsed_body['hosts'].first['status']
        end
        travel 26.minutes do
          get api_v1_hosts_path, headers: headers_for(device)
          assert_equal 'offline', response.parsed_body['hosts'].first['status']
          assert_equal 2, response.parsed_body['hosts'].first['terminals'].size, 'last-known terminals stay'
        end
        assert_equal 'online', host.reload.status, 'stored status is untouched'
      end

      test 'a host that never reported reads offline' do
        register_host
        get api_v1_hosts_path, headers: headers_for(device_for(@user))
        assert_equal 'offline', response.parsed_body['hosts'].first['status']
      end

      test 'index answers 304 on a matching ETag and a fresh body once state changes' do
        host, raw = register_host
        report(host, raw)
        device = device_for(@user)

        get api_v1_hosts_path, headers: headers_for(device)
        etag = response.headers['ETag']
        assert etag.present?

        get api_v1_hosts_path, headers: headers_for(device).merge('If-None-Match' => etag)
        assert_response :not_modified

        report(host, raw, terminals: [{ id: 't1', state: 'idle' }])
        get api_v1_hosts_path, headers: headers_for(device).merge('If-None-Match' => etag)
        assert_response :success
      end

      test 'the ETag changes when the offline cutoff passes' do
        host, raw = register_host
        report(host, raw)
        device = device_for(@user)
        get api_v1_hosts_path, headers: headers_for(device)
        etag = response.headers['ETag']

        travel 26.minutes do
          get api_v1_hosts_path, headers: headers_for(device).merge('If-None-Match' => etag)
          assert_response :success
        end
      end

      test 'a read user token lists only the users hosts' do
        host, = register_host
        register_host(ApiToken.generate_for(@other))

        get api_v1_hosts_path, headers: headers_for(ApiToken.generate_for(@user, scopes: %w[read]))
        assert_response :success
        assert_equal([host.id], response.parsed_body['hosts'].map { |h| h['id'] })
      end

      test 'a write-only user token cannot list hosts' do
        get api_v1_hosts_path, headers: headers_for(ApiToken.generate_for(@user, scopes: %w[write]))
        assert_response :forbidden
      end

      test 'a host token cannot list hosts' do
        _, raw = register_host
        get api_v1_hosts_path, headers: host_headers(raw)
        assert_response :forbidden
      end

      # --- notify / push enqueue ---

      test 'notify enqueues one push job naming reported terminals' do
        host, raw = register_host
        assert_enqueued_with(job: HostNeedsYouPushJob, args: [host.id, %w[t2]]) do
          report(host, raw, notify: %w[t2])
        end
        assert_response :success
      end

      test 'notify must be a list of strings naming reported terminals' do
        host, raw = register_host
        [%w[t2 ghost], [1], 't2', { 'a' => 'b' }].each do |bad|
          assert_no_enqueued_jobs(only: HostNeedsYouPushJob) { report(host, raw, notify: bad) }
          assert_response :unprocessable_entity, bad.inspect
        end
      end

      test 'host_id is required in the body' do
        host, raw = register_host
        body = { protocol_version: 1, status: 'online', terminals: [] }
        put state_api_v1_host_path(host), params: body.to_json, headers: host_headers(raw)
        assert_response :unprocessable_entity
      end

      test 'terminal ids must be strings of at most 128 characters and at most 1000 terminals' do
        host, raw = register_host
        report(host, raw, terminals: [{ id: 1, state: 'idle' }])
        assert_response :unprocessable_entity
        report(host, raw, terminals: [{ id: 'x' * 129, state: 'idle' }])
        assert_response :unprocessable_entity
        report(host, raw, terminals: [{ id: 'x' * 128, state: 'idle' }])
        assert_response :success
        report(host, raw, terminals: Array.new(1001) { |i| { id: "t#{i}", state: 'idle' } })
        assert_response :unprocessable_entity
        report(host, raw, terminals: Array.new(1000) { |i| { id: "t#{i}", state: 'idle' } })
        assert_response :success
        assert_equal 1000, host.host_terminals.count
      end

      test 'a revoked host token is refused' do
        host, raw = register_host
        ApiToken.authenticate(raw).revoke!
        report(host, raw)
        assert_response :unauthorized
      end

      test 'two needs-you reports for one terminal within 60 seconds push only once' do
        host, raw = register_host
        phone = device_for(@user)
        device = PushDevice.create!(user: @user, api_token: phone, apns_token: 'tok-1')
        device.push_device_hosts.create!(host: host)
        fake = Class.new do
          attr_reader :sent

          def initialize = @sent = []

          def push(notification)
            @sent << notification
            Struct.new(:ok?, :status, :body).new(true, '200', nil)
          end
        end.new
        Apns::Client.connection = fake

        perform_enqueued_jobs do
          report(host, raw, notify: %w[t2])
          report(host, raw, notify: %w[t2])
        end
        assert_equal 1, fake.sent.size

        travel 61.seconds do
          perform_enqueued_jobs { report(host, raw, notify: %w[t2]) }
        end
        assert_equal 2, fake.sent.size
      ensure
        Apns::Client.connection = nil
      end

      test 'no job is enqueued when notify is empty' do
        host, raw = register_host
        assert_no_enqueued_jobs(only: HostNeedsYouPushJob) { report(host, raw) }
      end
    end
  end
end
