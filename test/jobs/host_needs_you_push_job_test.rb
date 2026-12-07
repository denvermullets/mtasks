require 'test_helper'

class HostNeedsYouPushJobTest < ActiveJob::TestCase
  # Stands in for the Apnotic connection: records every notification instead of opening HTTP/2.
  class FakeApns
    attr_reader :sent

    def initialize
      @sent = []
    end

    def push(notification)
      @sent << notification
      Struct.new(:ok?, :status).new(true, '200')
    end
  end

  setup do
    @user = User.create!(name: 'Job User', email: 'job@example.com', password: 'password')
    @host = Host.create!(user: @user, status: 'online', reported_at: Time.current)
    @host.host_terminals.create!(terminal_id: 't1', state: 'needs_you')
    @host.host_terminals.create!(terminal_id: 't2', state: 'needs_you')
    @phone = register_phone('tok-follow', hosts: [@host])
    @apns = FakeApns.new
    Apns::Client.connection = @apns
  end

  teardown { Apns::Client.connection = nil }

  def register_phone(apns_token, hosts:, user: @user)
    token = ApiToken.generate_for(user, scopes: %w[device])
    device = PushDevice.create!(user: user, api_token: token, apns_token: apns_token)
    hosts.each { |h| device.push_device_hosts.create!(host: h) }
    device
  end

  test 'pushes the fixed text with only host_id and terminal_id to following phones' do
    HostNeedsYouPushJob.perform_now(@host.id, %w[t1])

    assert_equal 1, @apns.sent.size
    n = @apns.sent.first
    assert_equal 'tok-follow', n.token
    assert_equal 'A Terminal needs you', n.alert
    assert_equal({ host_id: @host.id, terminal_id: 't1' }, n.custom_payload)
  end

  test 'pushes collapse per host' do
    HostNeedsYouPushJob.perform_now(@host.id, %w[t1 t2])
    assert_equal 2, @apns.sent.size
    assert_equal ["host-#{@host.id}"], @apns.sent.map(&:apns_collapse_id).uniq
  end

  test 'phones that do not follow the host get nothing' do
    other_host = Host.create!(user: @user)
    register_phone('tok-other', hosts: [other_host])
    stranger = User.create!(name: 'Stranger', email: 'stranger@example.com', password: 'password')
    register_phone('tok-stranger', hosts: [], user: stranger)

    HostNeedsYouPushJob.perform_now(@host.id, %w[t1])
    assert_equal %w[tok-follow], @apns.sent.map(&:token)
  end

  test 'at most one push per terminal per 60 seconds' do
    HostNeedsYouPushJob.perform_now(@host.id, %w[t1])
    HostNeedsYouPushJob.perform_now(@host.id, %w[t1])
    assert_equal 1, @apns.sent.size

    travel 61.seconds do
      HostNeedsYouPushJob.perform_now(@host.id, %w[t1])
    end
    assert_equal 2, @apns.sent.size
  end

  test 'the cap is per terminal, not per host' do
    HostNeedsYouPushJob.perform_now(@host.id, %w[t1])
    HostNeedsYouPushJob.perform_now(@host.id, %w[t2])
    assert_equal 2, @apns.sent.size
  end

  test 'the cap survives a state report that keeps the terminal' do
    HostNeedsYouPushJob.perform_now(@host.id, %w[t1])
    Hosts::ApplyReport.call(host: @host, protocol_version: 1, status: 'online',
                            terminals: [{ id: 't1', state: 'needs_you' }], notify: [])
    HostNeedsYouPushJob.perform_now(@host.id, %w[t1])
    assert_equal 1, @apns.sent.size
  end

  test 'a deleted host is ignored' do
    id = @host.id
    @host.destroy!
    assert_nothing_raised { HostNeedsYouPushJob.perform_now(id, %w[t1]) }
    assert_empty @apns.sent
  end

  test 'a phone without an apns token is skipped' do
    @phone.update!(apns_token: nil)
    HostNeedsYouPushJob.perform_now(@host.id, %w[t1])
    assert_empty @apns.sent
  end
end
