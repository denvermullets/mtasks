require 'test_helper'

class LiveChannelTest < ActionCable::Channel::TestCase
  setup do
    @user = User.create!(name: 'Live User', email: 'live@example.com', password: 'password')
    @other = User.create!(name: 'Live Other', email: 'live-other@example.com', password: 'password')
  end

  test 'subscribes to the current user stream' do
    stub_connection current_user: @user, api_token: nil

    subscribe

    assert subscription.confirmed?
    assert_has_stream_for @user
  end

  test 'ignores params asking for another user stream' do
    stub_connection current_user: @user, api_token: nil

    subscribe user_id: @other.id

    assert_has_stream_for @user
    assert_equal [LiveChannel.broadcasting_for(@user)], subscription.streams
  end

  test 'rejects a connection without a user' do
    stub_connection current_user: nil, api_token: nil

    subscribe

    assert subscription.rejected?
  end

  test 'a broadcast reaches the subscriber and not other users' do
    stub_connection current_user: @user, api_token: nil
    subscribe

    assert_broadcast_on(LiveChannel.broadcasting_for(@user), { type: 'notification.created', notification_id: 42 }) do
      LiveChannel.deliver(@user, 'notification.created', notification_id: 42)
    end
    assert_no_broadcasts(LiveChannel.broadcasting_for(@other))
  end

  test 'builds every message type with ids only' do
    assert_equal({ type: 'notification.created', notification_id: 1 },
                 LiveChannel.message('notification.created', notification_id: 1))
    assert_equal({ type: 'notification.updated', notification_id: 1 },
                 LiveChannel.message('notification.updated', notification_id: 1))
    assert_equal({ type: 'notification.read', notification_id: 1 },
                 LiveChannel.message('notification.read', notification_id: 1))
    assert_equal({ type: 'notification.read_all' }, LiveChannel.message('notification.read_all'))
    assert_equal({ type: 'needs_you', host_id: 7, terminal_id: 't1' },
                 LiveChannel.message('needs_you', host_id: 7, terminal_id: 't1'))
    assert_equal({ type: 'needs_you.cleared', host_id: 7, terminal_id: 't1' },
                 LiveChannel.message('needs_you.cleared', host_id: 7, terminal_id: 't1'))
  end

  test 'refuses unknown types, extra keys, missing keys and nil ids' do
    assert_raises(ArgumentError) { LiveChannel.message('issue.created', issue_id: 1) }
    assert_raises(ArgumentError) { LiveChannel.message('notification.created', notification_id: 1, title: 'x') }
    assert_raises(ArgumentError) { LiveChannel.message('needs_you', host_id: 7) }
    assert_raises(ArgumentError) { LiveChannel.message('notification.read', notification_id: nil) }
  end
end
