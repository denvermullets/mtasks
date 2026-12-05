require 'test_helper'

class TeamTest < ActiveSupport::TestCase
  include ActionMailer::TestHelper

  setup do
    @alice = User.create!(name: 'Alice', email: "ta_#{SecureRandom.hex(4)}@example.com", password: 'password')
    @bob = User.create!(name: 'Bob', email: "tb_#{SecureRandom.hex(4)}@example.com", password: 'password')
    @team_a = Workspace.create!(name: 'TA WS', owner: @alice).teams.create!(name: 'TA', identifier: 'TAA')
    @team_b = Workspace.create!(name: 'TB WS', owner: @bob).teams.create!(name: 'TB', identifier: 'TBB')
    @team_a.team_memberships.create!(user: @alice)
    @team_b.team_memberships.create!(user: @bob)
    @lane_a = @team_a.lanes.create!(name: 'Backlog', position: 0)
    @lane_b = @team_b.lanes.create!(name: 'Backlog', position: 0)
    @project_b = @team_b.projects.create!(name: 'B project')
    @cross = @team_a.issues.create!(title: 'Cross', lane: @lane_a, creator: @alice, project: @project_b)
    @own_b = @team_b.issues.create!(title: 'B own', lane: @lane_b, creator: @bob, project: @project_b)
    @template = @team_a.recurring_issues.create!(title: 'Weekly', frequency: :weekly, weekday: 1,
                                                 next_run_on: Date.current, project: @project_b,
                                                 creator: @alice)
  end

  test 'archiving the project team clears the project on other teams issues, authored by the actor' do
    @team_b.archive!(@bob)

    assert_nil @cross.reload.project_id
    assert_nil @cross.archived_at
    version = @cross.versions.last
    assert_equal @bob.id.to_s, version.whodunnit
    assert_includes VersionDescriptionService.call(version), 'removed from project'
  end

  test 'archiving the project team clears other teams recurring templates' do
    @team_b.archive!(@bob)

    assert_nil @template.reload.project_id
  end

  test 'archiving the project team archives its own issues as before' do
    @team_b.archive!(@bob)

    assert_not_nil @own_b.reload.archived_at
    assert_equal @project_b.id, @own_b.project_id
  end

  test 'archiving the home team keeps the cross-team project link' do
    @team_a.archive!(@alice)

    assert_equal @project_b.id, @cross.reload.project_id
    assert_not_nil @cross.archived_at
  end

  test 'archiving sends no notifications' do
    assert_no_difference -> { Notification.count } do
      assert_no_emails { @team_b.archive!(@bob) }
    end
  end

  test 'clears roll back if the archive fails' do
    RecurringIssue.define_singleton_method(:where) { |*| raise ActiveRecord::StatementInvalid, 'boom' }
    begin
      assert_raises(ActiveRecord::StatementInvalid) { @team_b.archive!(@bob) }
    ensure
      RecurringIssue.singleton_class.remove_method(:where)
    end

    assert_equal @project_b.id, @cross.reload.project_id
    assert_nil @team_b.reload.archived_at
  end
end
