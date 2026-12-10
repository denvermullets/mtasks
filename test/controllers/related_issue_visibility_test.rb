require 'test_helper'

# A-123 sits in B's project. Its parent and blocker live on team A outside B's projects, so Bob
# (B only) sees them as bare identifiers; the related issue that is also in B's project shows fully.
class RelatedIssueVisibilityTest < ActionDispatch::IntegrationTest
  setup do
    @alice = User.create!(name: 'Alice', email: 'rv_alice@example.com', password: 'password')
    @bob = User.create!(name: 'Bob', email: 'rv_bob@example.com', password: 'password')
    @team_a = Workspace.create!(name: 'RV WS A', owner: @alice).teams.create!(name: 'Team A', identifier: 'RVA')
    @team_b = Workspace.create!(name: 'RV WS B', owner: @bob).teams.create!(name: 'Team B', identifier: 'RVB')
    @team_a.team_memberships.create!(user: @alice)
    @team_b.team_memberships.create!(user: @bob)
    @lane_a = @team_a.lanes.create!(name: 'Backlog', position: 0)
    @team_b.lanes.create!(name: 'Backlog', position: 0)
    @project_b = @team_b.projects.create!(name: 'B project')
    @parent = @team_a.issues.create!(title: 'Secret parent title', lane: @lane_a, creator: @alice)
    @blocker = @team_a.issues.create!(title: 'Secret blocker title', lane: @lane_a, creator: @alice)
    @visible = @team_a.issues.create!(title: 'Visible related title', lane: @lane_a, creator: @alice,
                                      project: @project_b)
    @issue = @team_a.issues.create!(title: 'Cross-team', lane: @lane_a, creator: @alice,
                                    project: @project_b, parent_issue: @parent)
    IssueDependency.create!(blocking_issue: @blocker, blocked_issue: @issue, kind: 'blocks')
    IssueDependency.create!(blocking_issue: @issue, blocked_issue: @visible, kind: 'relates')
  end

  test 'project-team member sees unreachable parent and blocker as bare identifiers' do
    sign_in_as(@bob)
    get team_issue_path(@team_b, @issue)
    assert_response :success
    assert_includes response.body, @parent.identifier
    assert_includes response.body, @blocker.identifier
    assert_not_includes response.body, 'Secret parent title'
    assert_not_includes response.body, 'Secret blocker title'
    assert_select 'a[href=?]', team_issue_path(@team_a, @parent), count: 0
    assert_select 'a[href=?]', team_issue_path(@team_a, @blocker), count: 0
  end

  test 'project-team member sees reachable related issues in full' do
    sign_in_as(@bob)
    get team_issue_path(@team_b, @issue)
    assert_includes response.body, 'Visible related title'
    # Bob isn't on team A, so the link opens it through his own team.
    assert_select 'a[href=?]', team_issue_path(@team_b, @visible)
  end

  test 'home-team member sees every related issue in full' do
    sign_in_as(@alice)
    get team_issue_path(@team_a, @issue)
    assert_includes response.body, 'Secret parent title'
    assert_includes response.body, 'Secret blocker title'
    assert_includes response.body, 'Visible related title'
    assert_select 'a[href=?]', team_issue_path(@team_a, @parent)
    assert_select 'a[href=?]', team_issue_path(@team_a, @blocker)
  end
end
