require 'test_helper'

class NotificationServiceIssueCreatedTest < ActiveSupport::TestCase
  include ActiveJob::TestHelper

  setup do
    @owner = User.create!(name: 'Olive', email: 'nsic_owner@example.com', password: 'password')
    @admin = User.create!(name: 'Ada', email: 'nsic_admin@example.com', password: 'password')
    @ryan = User.create!(name: 'Ryan', email: 'nsic_ryan@example.com', password: 'password')
    @bea = User.create!(name: 'Bea', email: 'nsic_bea@example.com', password: 'password')
    workspace = Workspace.create!(name: 'NSIC', owner: @owner)
    @team = Team.create!(name: 'Platform', identifier: 'PLT', workspace: workspace)
    TeamMembership.create!(user: @owner, team: @team, role: :admin) # owner also listed as admin: deduped
    TeamMembership.create!(user: @admin, team: @team, role: :admin)
    TeamMembership.create!(user: @ryan, team: @team)
    TeamMembership.create!(user: @bea, team: @team)
    @lane = Lane.create!(name: 'Backlog', team: @team, position: 0)
  end

  def create_issue(actor, **attrs)
    issue = Issue.create!({ title: 'T', team: @team, lane: @lane, creator: actor }.merge(attrs))
    perform_enqueued_jobs { NotificationService.notify_issue_created(issue: issue, actor: actor) }
    issue
  end

  def for_user(user)
    Notification.where(user: user)
  end

  test 'a creation by a member notifies each other admin once and not the creator' do
    issue = create_issue(@ryan)

    assert_equal 1, for_user(@owner).count
    assert_equal 1, for_user(@admin).count
    assert_equal 0, for_user(@ryan).count
    assert_equal 0, for_user(@bea).count
    notification = for_user(@admin).sole
    assert_equal 'issue_created', notification.action
    assert_equal "Ryan created #{issue.identifier}", notification.message
    assert_equal issue, notification.issue
    assert_equal 1, notification.group_count
  end

  test 'an admin actor is excluded' do
    create_issue(@admin)

    assert_equal 0, for_user(@admin).count
    assert_equal 1, for_user(@owner).count
  end

  test 'an admin who is the assignee gets only assigned' do
    issue = Issue.create!(title: 'T', team: @team, lane: @lane, creator: @ryan, assignee: @admin)
    perform_enqueued_jobs do
      NotificationService.notify_assigned(issue: issue, actor: @ryan)
      NotificationService.notify_issue_created(issue: issue, actor: @ryan)
    end

    assert_equal %w[assigned], for_user(@admin).pluck(:action)
    assert_equal %w[issue_created], for_user(@owner).pluck(:action)
  end

  test 'three creations in the window roll up with the same actor' do
    create_issue(@ryan)
    travel 3.minutes
    create_issue(@ryan)
    travel 3.minutes
    last = create_issue(@ryan)

    assert_equal 1, for_user(@admin).count
    notification = for_user(@admin).sole
    assert_equal 'issues_created', notification.action
    assert_equal 3, notification.group_count
    assert_equal 'Ryan created 3 issues in Platform', notification.message
    assert_equal last, notification.issue
    assert_equal @ryan, notification.actor
    assert_nil notification.read_at
    assert_equal 1, for_user(@owner).count
  end

  test 'a mixed-actor rollup uses the neutral message and keeps it' do
    create_issue(@ryan)
    create_issue(@bea)
    notification = for_user(@admin).sole
    assert_equal 2, notification.group_count
    assert_equal '2 issues were created in Platform', notification.message
    assert_equal @bea, notification.actor

    create_issue(@bea)
    notification.reload
    assert_equal 3, notification.group_count
    assert_equal '3 issues were created in Platform', notification.message
  end

  test 'the window slides with each creation' do
    create_issue(@ryan)
    travel 8.minutes
    create_issue(@ryan)
    travel 8.minutes
    create_issue(@ryan)

    assert_equal 3, for_user(@admin).sole.group_count
  end

  test 'a creation after the window starts a new individual notification' do
    create_issue(@ryan)
    travel NotificationService::ROLLUP_WINDOW + 1.minute
    create_issue(@ryan)

    assert_equal 2, for_user(@admin).count
    assert_equal %w[issue_created issue_created], for_user(@admin).pluck(:action)
  end

  test 'a read rollup is not extended' do
    create_issue(@ryan)
    create_issue(@ryan)
    for_user(@admin).sole.mark_as_read!
    create_issue(@ryan)

    assert_equal 2, for_user(@admin).count
    assert_equal 'issue_created', for_user(@admin).order(:id).last.action
    assert_equal 2, for_user(@admin).order(:id).first.group_count
  end

  test 'a notification for another team is not rolled up' do
    other_team = Team.create!(name: 'Other', identifier: 'OTH', workspace: @team.workspace)
    TeamMembership.create!(user: @admin, team: other_team, role: :admin)
    other_lane = Lane.create!(name: 'Backlog', team: other_team, position: 0)
    create_issue(@ryan)
    create_issue(@ryan, team: other_team, lane: other_lane)

    assert_equal 2, for_user(@admin).count
  end

  test 'admins of the project team get nothing for a cross-team issue' do
    bob = User.create!(name: 'Bob', email: 'nsic_bob@example.com', password: 'password')
    team_b = Team.create!(name: 'Other', identifier: 'OTH', workspace: @team.workspace)
    TeamMembership.create!(user: bob, team: team_b, role: :admin)
    project = team_b.projects.create!(name: 'B project')

    create_issue(@ryan, project: project)

    assert_equal 0, for_user(bob).count
    assert_equal 1, for_user(@admin).count
  end
end
