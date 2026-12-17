require 'test_helper'

class NotificationServiceTest < ActiveSupport::TestCase
  include ActiveJob::TestHelper

  setup do
    @actor = User.create!(name: 'Ryan', email: 'ns_ryan@example.com', password: 'password')
    @assignee = User.create!(name: 'Sam', email: 'ns_sam@example.com', password: 'password')
    @creator = User.create!(name: 'Cat', email: 'ns_cat@example.com', password: 'password')
    workspace = Workspace.create!(name: 'NS Workspace', owner: @actor)
    @team = Team.create!(name: 'Team', identifier: 'JRST', workspace: workspace)
    [@actor, @assignee, @creator].each { |u| TeamMembership.create!(user: u, team: @team) }
    @lane = Lane.create!(name: 'Backlog', team: @team, position: 0)
    @issue = Issue.create!(title: 'T', team: @team, lane: @lane, creator: @creator, assignee: @assignee)
  end

  test 'assigned notifies only the assignee with a tailored message' do
    assert_difference -> { Notification.count }, 1 do
      NotificationService.call(issue: @issue, actor: @actor, action: 'assigned')
    end

    notification = Notification.last
    assert_equal @assignee, notification.user
    assert_equal "Ryan assigned you #{@issue.identifier}", notification.message
  end

  test 'assigned never notifies the actor' do
    assert_no_difference -> { Notification.count } do
      NotificationService.call(issue: @issue, actor: @assignee, action: 'assigned')
    end
  end

  test 'notify_assigned enqueues a NotificationJob without a version' do
    assert_enqueued_with(job: NotificationJob,
                         args: [{ issue_id: @issue.id, actor_id: @actor.id, action: 'assigned' }]) do
      NotificationService.notify_assigned(issue: @issue, actor: @actor)
    end
  end

  test 'notify_assigned skips self-assignment and unassigned issues' do
    assert_no_enqueued_jobs(only: NotificationJob) do
      NotificationService.notify_assigned(issue: @issue, actor: @assignee)
      @issue.update_columns(assignee_id: nil)
      NotificationService.notify_assigned(issue: @issue, actor: @actor)
    end
  end

  def version_with(changes)
    PaperTrail::Version.create!(item_type: 'Issue', item_id: @issue.id, event: 'update',
                                object_changes: changes, created_at: Time.current)
  end

  test 'lane change plus reassignment gives the new assignee one assignment notification' do
    in_progress = Lane.create!(name: 'In Progress', team: @team, position: 1)
    version = version_with('lane_id' => [@lane.id, in_progress.id], 'assignee_id' => [nil, @assignee.id])

    assert_difference -> { Notification.count }, 2 do
      NotificationService.call(issue: @issue, actor: @actor, action: 'changed_status', version: version)
    end

    mine = Notification.where(user: @assignee)
    assert_equal ['changed_assignee'], mine.pluck(:action)
    assert_equal "Ryan changed assignee from Unassigned to Sam on #{@issue.identifier}", mine.first.message
    creator_note = Notification.find_by!(user: @creator)
    assert_equal 'changed_status', creator_note.action
    assert_equal "Ryan changed lane from Backlog to In Progress on #{@issue.identifier}", creator_note.message
    assert_not Notification.exists?(user: @actor)
  end

  test 'lane change plus reassignment to the actor leaves the actor unnotified' do
    in_progress = Lane.create!(name: 'In Progress', team: @team, position: 1)
    @issue.update_columns(assignee_id: @actor.id)
    version = version_with('lane_id' => [@lane.id, in_progress.id], 'assignee_id' => [@assignee.id, @actor.id])

    NotificationService.call(issue: @issue, actor: @actor, action: 'changed_status', version: version)

    assert_equal [@creator.id], Notification.pluck(:user_id)
    assert_equal ['changed_status'], Notification.pluck(:action)
  end

  test 'status-only change notifies creator and assignee with the status action' do
    in_progress = Lane.create!(name: 'In Progress', team: @team, position: 1)
    version = version_with('lane_id' => [@lane.id, in_progress.id])

    NotificationService.call(issue: @issue, actor: @actor, action: 'changed_status', version: version)

    assert_equal [@assignee.id, @creator.id].sort, Notification.pluck(:user_id).sort
    assert_equal ['changed_status'], Notification.pluck(:action).uniq
  end

  test 'assignee-only change notifies everyone with changed_assignee' do
    version = version_with('assignee_id' => [nil, @assignee.id])

    NotificationService.call(issue: @issue, actor: @actor, action: 'changed_assignee', version: version)

    assert_equal [@assignee.id, @creator.id].sort, Notification.pluck(:user_id).sort
    assert_equal ['changed_assignee'], Notification.pluck(:action).uniq
  end

  def add_member(name)
    User.create!(name: name, email: "ns_#{name.downcase}@example.com", password: 'password').tap do |user|
      TeamMembership.create!(user: user, team: @team)
    end
  end

  test 'async runs resolve the assignee as of each version, not the live one' do
    bea = add_member('Bea')
    tess = add_member('Tess')
    in_progress = Lane.create!(name: 'In Progress', team: @team, position: 1)

    @issue.update!(assignee: bea)
    first = @issue.versions.last
    @issue.update!(lane: in_progress)
    status = @issue.versions.last
    @issue.update!(assignee: tess)
    second = @issue.versions.last

    NotificationService.call(issue: @issue, actor: @actor, action: 'changed_assignee', version: first)
    assert_equal [bea.id, @creator.id].sort, Notification.pluck(:user_id).sort
    assert_equal "Ryan changed assignee from Sam to Bea on #{@issue.identifier}",
                 Notification.find_by!(user: bea).message

    Notification.delete_all
    NotificationService.call(issue: @issue, actor: @actor, action: 'changed_assignee', version: second)
    assert_equal [tess.id, @creator.id].sort, Notification.pluck(:user_id).sort

    Notification.delete_all
    NotificationService.call(issue: @issue, actor: @actor, action: 'changed_status', version: status)
    assert_equal [bea.id, @creator.id].sort, Notification.pluck(:user_id).sort
  end

  test 'commented notifies everyone who has already commented, plus creator and assignee' do
    participant = User.create!(name: 'Pat', email: 'ns_pat@example.com', password: 'password')
    TeamMembership.create!(user: participant, team: @team)
    @issue.comments.create!(user: participant, body: 'earlier')
    comment = @issue.comments.create!(user: @actor, body: 'new')

    assert_difference -> { Notification.where(action: 'commented').count }, 3 do
      NotificationService.call(issue: @issue, actor: @actor, action: 'commented', comment: comment)
    end

    recipients = Notification.where(action: 'commented').map(&:user)
    assert_equal [@assignee, @creator, participant].sort_by(&:id), recipients.sort_by(&:id)
    assert(Notification.where(action: 'commented').all? { |n| n.comment == comment })
  end

  test 'commented never notifies the commenter and notifies each participant once' do
    @issue.comments.create!(user: @creator, body: 'first')
    @issue.comments.create!(user: @creator, body: 'second')
    comment = @issue.comments.create!(user: @creator, body: 'third')

    NotificationService.call(issue: @issue, actor: @creator, action: 'commented', comment: comment)

    assert_equal [@assignee], Notification.where(action: 'commented').map(&:user)
  end

  test 'non-comment actions do not notify commenters' do
    participant = User.create!(name: 'Pat', email: 'ns_pat2@example.com', password: 'password')
    @issue.comments.create!(user: participant, body: 'earlier')

    NotificationService.call(issue: @issue, actor: @actor, action: 'updated')

    assert_not_includes Notification.all.map(&:user), participant
  end
end
