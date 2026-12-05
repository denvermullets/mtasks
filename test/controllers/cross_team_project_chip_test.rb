require 'test_helper'

# A-123 lives on team A in team B's project. Carol belongs to B; Alice belongs only to A.
class CrossTeamProjectChipTest < ActionDispatch::IntegrationTest
  setup do
    @alice = User.create!(name: 'Alice', email: 'chip_alice@example.com', password: 'password')
    @carol = User.create!(name: 'Carol', email: 'chip_carol@example.com', password: 'password')
    @team_a = Workspace.create!(name: 'Chip WS A', owner: @alice).teams.create!(name: 'Team A', identifier: 'CHA')
    @team_b = Workspace.create!(name: 'Chip WS B', owner: @carol).teams.create!(name: 'Team B', identifier: 'CHB')
    @team_a.team_memberships.create!(user: @alice)
    @team_b.team_memberships.create!(user: @carol)
    lane = @team_a.lanes.create!(name: 'Backlog', position: 0)
    @team_b.lanes.create!(name: 'Backlog', position: 0)
    @project_b = @team_b.projects.create!(name: 'B project')
    @project_a = @team_a.projects.create!(name: 'A project')
    @cross = @team_a.issues.create!(title: 'Cross', lane: lane, creator: @alice, project: @project_b)
    @same = @team_a.issues.create!(title: 'Same', lane: lane, creator: @alice, project: @project_a)
    @project_path = team_project_path(@team_b, @project_b)
  end

  test 'project-team member sees a linked KEY · Name chip' do
    sign_in_as(@carol)
    get team_issue_path(@team_b, @cross)
    assert_response :success
    assert_select "a[href='#{@project_path}'].cursor-pointer", text: /CHB · B project/
  end

  test 'non-member sees plain text with a tooltip and no link' do
    sign_in_as(@alice)
    get team_issue_path(@team_a, @cross)
    assert_response :success
    assert_includes response.body, 'CHB · B project'
    assert_select "a[href='#{@project_path}']", false
    assert_select '[title*="Team B"]'
  end

  test 'same-team project chip is unchanged' do
    sign_in_as(@alice)
    get team_issue_path(@team_a, @same)
    assert_response :success
    assert_select "a[href='#{team_project_path(@team_a, @project_a)}']", false
    assert_select '[title*="member"]', false
  end

  test 'board card never links to a project the viewer cannot open' do
    sign_in_as(@alice)
    get team_issues_path(@team_a)
    assert_response :success
    assert_select "a[href='#{@project_path}']", false
  end
end
