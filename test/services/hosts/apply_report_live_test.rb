require 'test_helper'

module Hosts
  class ApplyReportLiveTest < ActiveSupport::TestCase
    include ActionCable::TestHelper
    include ActiveJob::TestHelper

    setup do
      @user = User.create!(name: 'Live Host User', email: 'live-host@example.com', password: 'password')
      @other = User.create!(name: 'Live Host Other', email: 'live-host-other@example.com', password: 'password')
      @host = Host.create!(user: @user, status: 'online', reported_at: Time.current)
      @stream = LiveChannel.broadcasting_for(@user)
    end

    def report(terminals, notify: [])
      result = ApplyReport.call(
        host: @host,
        report: { 'host_id' => @host.id, 'protocol_version' => 1, 'status' => 'online',
                  'terminals' => terminals.map { |id, state| { 'id' => id, 'state' => state } },
                  'notify' => notify }
      )
      assert result.ok?, result.errors.inspect
    end

    def needs_you(terminal_id) = { type: 'needs_you', host_id: @host.id, terminal_id: terminal_id }
    def cleared(terminal_id) = { type: 'needs_you.cleared', host_id: @host.id, terminal_id: terminal_id }

    def messages
      broadcasts(@stream).map { |m| JSON.parse(m, symbolize_names: true) }
    end

    test 'broadcasts needs_you for each terminal in notify, to the owner only' do
      report({ 't1' => 'needs_you', 't2' => 'needs_you', 't3' => 'working' }, notify: %w[t1 t2])

      assert_equal [needs_you('t1'), needs_you('t2')], messages
      assert_no_broadcasts LiveChannel.broadcasting_for(@other)
    end

    test 'a duplicated notify id broadcasts once' do
      report({ 't1' => 'needs_you' }, notify: %w[t1 t1])

      assert_equal [needs_you('t1')], messages
    end

    test 'broadcasts needs_you.cleared when a terminal leaves needs_you' do
      report({ 't1' => 'needs_you', 't2' => 'needs_you' }, notify: %w[t1 t2])
      clear_messages(@stream)

      report({ 't1' => 'working', 't2' => 'needs_you' })

      assert_equal [cleared('t1')], messages
    end

    test 'broadcasts needs_you.cleared when a needs_you terminal disappears from the report' do
      report({ 't1' => 'needs_you' }, notify: %w[t1])
      clear_messages(@stream)

      report({})

      assert_equal [cleared('t1')], messages
    end

    test 'a terminal that was not needs_you sends nothing when it changes or disappears' do
      report({ 't1' => 'working', 't2' => 'idle' })
      report({ 't1' => 'stopped' })

      assert_empty messages
    end

    test 'needs_you is capped at one per terminal per 60 seconds' do
      report({ 't1' => 'needs_you' }, notify: %w[t1])
      report({ 't1' => 'needs_you' }, notify: %w[t1])
      assert_equal [needs_you('t1')], messages

      travel(TerminalPushClaim::PUSH_INTERVAL + 1.second) do
        report({ 't1' => 'needs_you' }, notify: %w[t1])
      end
      assert_equal [needs_you('t1'), needs_you('t1')], messages
    end

    test 'the cap is per terminal' do
      report({ 't1' => 'needs_you' }, notify: %w[t1])
      report({ 't1' => 'needs_you', 't2' => 'needs_you' }, notify: %w[t1 t2])

      assert_equal [needs_you('t1'), needs_you('t2')], messages
    end

    test 'cleared is never capped' do
      report({ 't1' => 'needs_you' }, notify: %w[t1])
      report({ 't1' => 'working' })
      report({ 't1' => 'needs_you' }, notify: %w[t1])
      report({ 't1' => 'working' })

      assert_equal [needs_you('t1'), cleared('t1'), cleared('t1')], messages
    end

    test 'the live cap and the APNs cap are independent' do
      TerminalPushClaim.claim(@host, %w[t1])

      report({ 't1' => 'needs_you' }, notify: %w[t1])

      assert_equal [needs_you('t1')], messages
      assert_equal [], TerminalPushClaim.claim(@host, %w[t1])
      assert_equal [], TerminalPushClaim.claim(@host, %w[t1], channel: 'live')
    end

    test 'the iOS push job is still queued for the notify list' do
      assert_enqueued_with(job: HostNeedsYouPushJob, args: [@host.id, %w[t1]]) do
        report({ 't1' => 'needs_you' }, notify: %w[t1])
      end
    end

    test 'a refused report broadcasts nothing' do
      result = ApplyReport.call(host: @host, report: { 'host_id' => @host.id, 'bogus' => 1 })

      refute result.ok?
      assert_empty messages
    end
  end
end
