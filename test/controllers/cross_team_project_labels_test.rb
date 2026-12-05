require 'test_helper'

class CrossTeamProjectLabelsTest < ActionDispatch::IntegrationTest
  setup do
    @user = User.create!(name: 'Test User', email: 'xteam_labels@example.com', password: 'password')
    @workspace = Workspace.create!(name: 'WS', owner: @user)
    @team = @workspace.teams.create!(name: 'Home', identifier: 'HOM')
    @other = @workspace.teams.create!(name: 'Other', identifier: 'BKEY')
    @team.team_memberships.create!(user: @user)
    @lane = @team.lanes.create!(name: 'Backlog', position: 0)
    @foreign = @other.projects.create!(name: 'Foreign Proj', status: 'backlog')
    @own = @team.projects.create!(name: 'Own Proj', status: 'backlog')
    sign_in_as(@user)
  end

  test 'issue sidebar shows KEY · Name for a cross-team project' do
    issue = @team.issues.create!(title: 'X', lane: @lane, creator: @user)
    issue.update_columns(project_id: @foreign.id)
    get team_issue_path(@team, issue)
    assert_response :success
    assert_includes response.body, 'BKEY · Foreign Proj'
  end

  test 'issue sidebar shows only the name for a same-team project' do
    issue = @team.issues.create!(title: 'X', lane: @lane, creator: @user, project: @own)
    get team_issue_path(@team, issue)
    assert_response :success
    assert_includes response.body, 'Own Proj'
    assert_not_includes response.body, 'HOM · Own Proj'
  end

  test 'issue card shows KEY · Name for a cross-team project' do
    issue = @team.issues.create!(title: 'X', lane: @lane, creator: @user)
    issue.update_columns(project_id: @foreign.id)
    get team_issues_path(@team)
    assert_response :success
    assert_includes response.body, 'BKEY · Foreign Proj'
  end

  test 'new issue form shows KEY · Name when prefilled with a cross-team project' do
    get new_team_issue_path(@team, project_id: @foreign.id)
    assert_response :success
    assert_includes response.body, 'BKEY · Foreign Proj'
  end

  test 'new issue form shows only the name for a same-team project' do
    get new_team_issue_path(@team, project_id: @own.id)
    assert_response :success
    assert_includes response.body, 'Own Proj'
    assert_not_includes response.body, 'HOM · Own Proj'
  end
end
