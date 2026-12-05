require 'test_helper'

class IssueAssigneeDropTest < ActiveSupport::TestCase
  setup do
    @alice = User.create!(name: 'Alice', email: 'iad_alice@example.com', password: 'password')
    @bob = User.create!(name: 'Bob', email: 'iad_bob@example.com', password: 'password')
    @team_a = Workspace.create!(name: 'IAD WS A', owner: @alice).teams.create!(name: 'Team A', identifier: 'IAA')
    @team_b = Workspace.create!(name: 'IAD WS B', owner: @bob).teams.create!(name: 'Team B', identifier: 'IAB')
    @team_a.team_memberships.create!(user: @alice)
    @team_b.team_memberships.create!(user: @bob)
    @lane = @team_a.lanes.create!(name: 'Backlog', position: 0)
    @project_b = @team_b.projects.create!(name: 'B project')
    @issue = @team_a.issues.create!(title: 'X', lane: @lane, creator: @alice, project: @project_b, assignee: @bob)
  end

  test 'clears an unreachable assignee in memory without saving' do
    @issue.project = nil
    assert IssueAssigneeDrop.call(@issue)
    assert_nil @issue.assignee_id
    assert_equal @bob.id, @issue.reload.assignee_id
  end

  test 'does nothing while the issue stays in the project' do
    assert_not IssueAssigneeDrop.call(@issue)
    assert_equal @bob.id, @issue.assignee_id
  end
end
