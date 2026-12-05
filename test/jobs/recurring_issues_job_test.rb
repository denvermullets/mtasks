require 'test_helper'

class RecurringIssuesJobTest < ActiveJob::TestCase
  setup do
    @user = User.create!(name: 'Ryan', email: "rij-#{SecureRandom.hex(4)}@example.com", password: 'password')
    @workspace = Workspace.create!(name: 'Acme', owner: @user)
    @team = @workspace.teams.create!(name: 'Engineering', identifier: 'RIJ')
    @team.team_memberships.create!(user: @user)
  end

  def recurring(**attrs)
    @team.recurring_issues.create!({ title: 'Deploy', creator: @user, frequency: :daily }.merge(attrs))
  end

  test 'files issues only for due, active templates' do
    due = recurring(next_run_on: Date.current)
    recurring(title: 'Later', next_run_on: Date.current + 1)
    recurring(title: 'Paused', next_run_on: Date.current, active: false)

    assert_difference -> { @team.issues.count }, 1 do
      RecurringIssuesJob.perform_now
    end
    assert_equal due, @team.issues.last.recurring_issue
    assert_enqueued_jobs 1, only: HourglassOutboundEmitterJob
  end

  test 'spawning keeps a B project after the saver left B' do
    team_b = @workspace.teams.create!(name: 'Team B', identifier: 'RJB')
    team_b.team_memberships.create!(user: @user)
    project_b = team_b.projects.create!(name: 'B project')
    template = recurring(next_run_on: Date.current, project: project_b)
    team_b.team_memberships.find_by(user: @user).destroy

    RecurringIssuesJob.perform_now

    assert_equal project_b, template.issues.last.project
  end

  test 'running twice in a day files one issue' do
    recurring(next_run_on: Date.current)

    assert_difference -> { @team.issues.count }, 1 do
      2.times { RecurringIssuesJob.perform_now }
    end
  end

  # 20:00 UTC on the 23rd is already 05:00 on the 24th in Tokyo, but still the 23rd in UTC and Los Angeles.
  test 'a template is due once its own zone reaches the date' do
    travel_to Time.utc(2026, 9, 23, 20, 0) do
      utc = recurring(title: 'UTC', next_run_on: Date.new(2026, 9, 24))
      pacific = recurring(title: 'Pacific', time_zone: 'Pacific Time (US & Canada)', next_run_on: Date.new(2026, 9, 24))
      tokyo = recurring(title: 'Tokyo', time_zone: 'Tokyo', next_run_on: Date.new(2026, 9, 24))

      RecurringIssuesJob.perform_now

      assert_empty utc.issues
      assert_empty pacific.issues
      assert_equal 1, tokyo.issues.count
      assert_equal Date.new(2026, 9, 25), tokyo.reload.next_run_on
    end
  end

  test 'spawning notifies an assignee who is not the creator' do
    teammate = User.create!(name: 'Alex', email: "rij-#{SecureRandom.hex(4)}@example.com", password: 'password')
    @team.team_memberships.create!(user: teammate)
    recurring(next_run_on: Date.current, assignee: teammate)

    perform_enqueued_jobs(only: NotificationJob) { RecurringIssuesJob.perform_now }

    notification = Notification.sole
    assert_equal teammate, notification.user
    assert_equal @user, notification.actor
    assert_equal 'assigned', notification.action
    assert_equal @team.issues.last, notification.issue
  end

  test 'spawning a template assigned to its creator, or unassigned, notifies no one' do
    recurring(next_run_on: Date.current, assignee: @user)
    recurring(title: 'Unassigned', next_run_on: Date.current)

    assert_difference -> { @team.issues.count }, 2 do
      RecurringIssuesJob.perform_now
    end
    assigned = enqueued_jobs.select do |job|
      job['job_class'] == 'NotificationJob' && job['arguments'].first['action'] == 'assigned'
    end
    assert_empty assigned
  end

  test 'spawning notifies team admins with issue_created, with the template creator as actor' do
    admin = User.create!(name: 'Ada', email: "rij-#{SecureRandom.hex(4)}@example.com", password: 'password')
    @team.team_memberships.create!(user: admin, role: :admin)
    recurring(next_run_on: Date.current)

    perform_enqueued_jobs(only: NotificationJob) { RecurringIssuesJob.perform_now }

    notification = Notification.sole
    assert_equal admin, notification.user
    assert_equal 'issue_created', notification.action
    assert_equal @user, notification.actor
  end
end
