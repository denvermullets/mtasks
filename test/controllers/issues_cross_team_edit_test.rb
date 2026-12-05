require 'test_helper'

# A-123 lives on team A inside team B's project. Bob (B only) edits it at the B URL.
class IssuesCrossTeamEditTest < ActionDispatch::IntegrationTest
  setup do
    @alice = User.create!(name: 'Alice Edit', email: 'ce_alice@example.com', password: 'password')
    @bob = User.create!(name: 'Bob Edit', email: 'ce_bob@example.com', password: 'password')
    @carol = User.create!(name: 'Carol Outsider', email: 'ce_carol@example.com', password: 'password')
    @team_a = Workspace.create!(name: 'CE WS A', owner: @alice).teams.create!(name: 'Team A', identifier: 'CEA')
    @team_b = Workspace.create!(name: 'CE WS B', owner: @bob).teams.create!(name: 'Team B', identifier: 'CEB')
    @team_a.team_memberships.create!(user: @alice)
    @team_b.team_memberships.create!(user: @bob)
    @lane_a = @team_a.lanes.create!(name: 'A Backlog', position: 0)
    @lane_a2 = @team_a.lanes.create!(name: 'A Doing', position: 1)
    @lane_b = @team_b.lanes.create!(name: 'B Backlog', position: 0)
    @label_a = @team_a.labels.create!(name: 'a-label', color: '#ff0000')
    @label_b = @team_b.labels.create!(name: 'b-label', color: '#00ff00')
    @project_b = @team_b.projects.create!(name: 'B project')
    @issue = @team_a.issues.create!(title: 'Cross-team', lane: @lane_a, creator: @alice, project: @project_b)
    @plain = @team_a.issues.create!(title: 'Plain', lane: @lane_a, creator: @alice)
  end

  test 'edit form for a project-team member offers the home team lanes and labels' do
    sign_in_as(@bob)
    get edit_team_issue_path(@team_b, @issue)
    assert_response :success
    assert_includes response.body, 'A Doing'
    assert_includes response.body, 'a-label'
    assert_not_includes response.body, 'B Backlog'
    assert_not_includes response.body, 'b-label'
  end

  test 'assignee picker lists both teams members for either editor' do
    [@bob, @alice].each do |editor|
      sign_in_as(editor)
      get edit_team_issue_path(editor == @bob ? @team_b : @team_a, @issue)
      assert_response :success
      assert_includes response.body, 'Alice Edit'
      assert_includes response.body, 'Bob Edit'
      assert_not_includes response.body, 'Carol Outsider'
    end
  end

  test 'project-team member saves every in-place field' do
    sign_in_as(@bob)
    patch team_issue_path(@team_b, @issue), params: { issue: {
      title: 'Renamed', description: 'New desc', lane_id: @lane_a2.id, label_ids: [@label_a.id],
      assignee_id: @bob.id, priority: 'high', estimate: 3, due_date: '2027-01-02'
    } }
    assert_response :redirect
    @issue.reload
    assert_equal 'Renamed', @issue.title
    assert_equal @lane_a2, @issue.lane
    assert_equal [@label_a], @issue.labels.to_a
    assert_equal @bob, @issue.assignee
    assert_equal 3, @issue.estimate
    assert_equal Date.new(2027, 1, 2), @issue.due_date
  end

  test 'a lane from the editor team is rejected' do
    sign_in_as(@bob)
    patch team_issue_path(@team_b, @issue), params: { issue: { lane_id: @lane_b.id } }
    assert_response :unprocessable_entity
    assert_equal @lane_a, @issue.reload.lane
  end

  test 'a label from the editor team is rejected' do
    sign_in_as(@bob)
    patch team_issue_path(@team_b, @issue), params: { issue: { label_ids: [@label_b.id] } }
    assert_response :unprocessable_entity
    assert_empty @issue.reload.labels
  end

  test 'an assignee in neither team is rejected' do
    sign_in_as(@bob)
    patch team_issue_path(@team_b, @issue), params: { issue: { assignee_id: @carol.id } }
    assert_response :unprocessable_entity
    assert_nil @issue.reload.assignee_id
  end

  test 'a same-team issue rejects a lane from another team and an outside assignee' do
    sign_in_as(@alice)
    patch team_issue_path(@team_a, @plain), params: { issue: { lane_id: @lane_b.id } }
    assert_response :unprocessable_entity
    patch team_issue_path(@team_a, @plain), params: { issue: { assignee_id: @bob.id } }
    assert_response :unprocessable_entity
    patch team_issue_path(@team_a, @plain), params: { issue: { lane_id: @lane_a2.id, assignee_id: @alice.id } }
    assert_response :redirect
  end

  test 'adding a label via issue_labels reads from the home team' do
    sign_in_as(@bob)
    post team_issue_issue_labels_path(@team_b, @issue), params: { label_id: @label_a.id }, as: :turbo_stream
    assert_response :success
    assert_equal [@label_a], @issue.reload.labels.to_a
    post team_issue_issue_labels_path(@team_b, @issue), params: { label_id: @label_b.id }, as: :turbo_stream
    assert_response :not_found
  end
end
