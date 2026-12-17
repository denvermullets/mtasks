require 'test_helper'

# Every change to a user's Notifications reaches their LiveChannel stream as an id-only message.
class NotificationLiveBroadcastTest < ActiveSupport::TestCase
  include ActiveJob::TestHelper
  include ActionCable::TestHelper

  setup do
    @owner = User.create!(name: 'Olive', email: 'nlb_owner@example.com', password: 'password')
    @ryan = User.create!(name: 'Ryan', email: 'nlb_ryan@example.com', password: 'password')
    @bea = User.create!(name: 'Bea', email: 'nlb_bea@example.com', password: 'password')
    workspace = Workspace.create!(name: 'NLB', owner: @owner)
    @team = Team.create!(name: 'Platform', identifier: 'NLB', workspace: workspace)
    TeamMembership.create!(user: @owner, team: @team, role: :admin)
    TeamMembership.create!(user: @ryan, team: @team)
    TeamMembership.create!(user: @bea, team: @team)
    @lane = Lane.create!(name: 'Backlog', team: @team, position: 0)
    @issue = Issue.create!(title: 'T', team: @team, lane: @lane, creator: @ryan)
  end

  def stream(user)
    LiveChannel.broadcasting_for(user)
  end

  def live_messages(user)
    broadcasts(stream(user)).map { |m| JSON.parse(m) }
  end

  def notification_for(user, **attrs)
    Notification.create!({ user: user, actor: @ryan, issue: @issue, action: 'commented', message: 'm' }.merge(attrs))
  end

  test 'a new notification broadcasts notification.created with its id only' do
    NotificationService.call(issue: @issue, actor: @bea, action: 'commented')

    notification = Notification.find_by!(user: @ryan)
    assert_equal [{ 'type' => 'notification.created', 'notification_id' => notification.id }], live_messages(@ryan)
    assert_no_broadcasts(stream(@bea))
  end

  test 'each creation notification broadcasts its own created, never an updated rollup' do
    perform_enqueued_jobs { NotificationService.notify_issue_created(issue: @issue, actor: @ryan) }
    notification = Notification.find_by!(user: @owner)
    assert_equal [{ 'type' => 'notification.created', 'notification_id' => notification.id }], live_messages(@owner)

    second = Issue.create!(title: 'T2', team: @team, lane: @lane, creator: @ryan)
    perform_enqueued_jobs { NotificationService.notify_issue_created(issue: second, actor: @ryan) }

    assert_equal 2, Notification.where(user: @owner).count
    newest = Notification.where(user: @owner).order(:id).last
    assert_equal({ 'type' => 'notification.created', 'notification_id' => newest.id }, live_messages(@owner).last)
    assert_equal 2, live_messages(@owner).size
  end

  test 'a mention broadcasts notification.created' do
    MentionNotificationService.call(issue: @issue, actor: @ryan, text: "hey @#{@bea.name}")

    mention = Notification.find_by!(user: @bea, action: 'mentioned')
    assert_equal [{ 'type' => 'notification.created', 'notification_id' => mention.id }], live_messages(@bea)
  end

  test 'mark_as_read! broadcasts notification.read once' do
    notification = notification_for(@bea)

    assert_broadcast_on(stream(@bea), { type: 'notification.read', notification_id: notification.id }) do
      notification.mark_as_read!
    end
    assert_no_broadcasts(stream(@bea)) { notification.mark_as_read! }
  end

  test 'mark_all_read! broadcasts notification.read_all to each affected user' do
    notification_for(@bea)
    notification_for(@bea)
    notification_for(@owner)

    assert_broadcast_on(stream(@bea), { type: 'notification.read_all' }) do
      assert_broadcast_on(stream(@owner), { type: 'notification.read_all' }) do
        Notification.mark_all_read!
      end
    end
    assert_equal 1, broadcasts(stream(@bea)).size
  end

  test 'mark_all_read! on one user inbox leaves other streams alone' do
    notification_for(@bea)
    notification_for(@owner)

    @bea.notifications.mark_all_read!

    assert_equal [{ 'type' => 'notification.read_all' }], live_messages(@bea)
    assert_no_broadcasts(stream(@owner))
  end

  test 'mark_all_read! with nothing unread broadcasts nothing' do
    notification_for(@bea, read_at: Time.current)

    assert_no_broadcasts(stream(@bea)) { @bea.notifications.mark_all_read! }
  end

  test 'the broadcast waits for the surrounding transaction to commit' do
    notification = notification_for(@bea)

    Notification.transaction do
      notification.mark_as_read!
      assert_no_broadcasts(stream(@bea))
    end
    assert_broadcasts(stream(@bea), 1)
  end

  test 'a rolled back transaction broadcasts nothing' do
    notification = notification_for(@bea)

    Notification.transaction do
      notification.mark_as_read!
      raise ActiveRecord::Rollback
    end
    assert_no_broadcasts(stream(@bea))
  end
end
