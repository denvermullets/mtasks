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

  test 'a burst of creations gives one notification per issue, never a rollup' do
    issues = [create_issue(@ryan), create_issue(@bea), create_issue(@ryan)]

    notifications = for_user(@admin).order(:id)
    assert_equal 3, notifications.count
    assert_equal %w[issue_created] * 3, notifications.pluck(:action)
    assert_equal issues, notifications.map(&:issue)
    assert_equal [1, 1, 1], notifications.pluck(:group_count)
    assert_equal issues.map { |i| "#{i.creator.name} created #{i.identifier}" }, notifications.pluck(:message)
    assert_equal 3, for_user(@owner).count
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
