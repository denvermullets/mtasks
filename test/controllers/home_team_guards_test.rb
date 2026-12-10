require 'test_helper'

# A-123 lives on team A but sits in a project owned by team B. Bob (B only) may only take it out of
# B's project, link it to issues he can reach (on any team), and read it; destroy, team moves and sub-issue
# creation need home-team membership. Carol belongs to A and B and keeps every action.
class HomeTeamGuardsTest < ActionDispatch::IntegrationTest
  setup do
    @alice = User.create!(name: 'Alice', email: 'htg_alice@example.com', password: 'password')
    @bob = User.create!(name: 'Bob', email: 'htg_bob@example.com', password: 'password')
    @carol = User.create!(name: 'Carol', email: 'htg_carol@example.com', password: 'password')
    @team_a = Workspace.create!(name: 'HTG WS A', owner: @alice).teams.create!(name: 'Team A', identifier: 'HTA')
    @team_b = Workspace.create!(name: 'HTG WS B', owner: @bob).teams.create!(name: 'Team B', identifier: 'HTB')
    @team_c = Workspace.create!(name: 'HTG WS C', owner: @bob).teams.create!(name: 'Team C', identifier: 'HTC')
    @team_a.team_memberships.create!(user: @alice)
    @team_a.team_memberships.create!(user: @carol)
    @team_b.team_memberships.create!(user: @bob)
    @team_b.team_memberships.create!(user: @carol)
    @lane_a = @team_a.lanes.create!(name: 'Backlog', position: 0)
    @lane_b = @team_b.lanes.create!(name: 'Backlog', position: 0)
    @project_b = @team_b.projects.create!(name: 'B project')
    @project_b2 = @team_b.projects.create!(name: 'B project two')
    @project_c = @team_c.projects.create!(name: 'C project')
    @issue = @team_a.issues.create!(title: 'Cross-team', lane: @lane_a, creator: @alice, project: @project_b)
    @plain_a = @team_a.issues.create!(title: 'Plain issue A', lane: @lane_a, creator: @alice)
    @in_b_project = @team_a.issues.create!(title: 'A in B project', lane: @lane_a, creator: @alice,
                                           project: @project_b)
    @b_issue = @team_b.issues.create!(title: 'B issue', lane: @lane_b, creator: @bob)
  end

  test 'home_team_member? is true only for members of the issue team' do
    assert @issue.home_team_member?(@alice)
    assert @issue.home_team_member?(@carol)
    assert_not @issue.home_team_member?(@bob)
  end

  # destroy

  test 'project-team member cannot destroy the issue' do
    sign_in_as(@bob)
    assert_no_difference 'Issue.count' do
      delete team_issue_path(@team_b, @issue)
    end
    assert_redirected_to team_issue_path(@team_b, @issue)
  end

  test 'home-team member can destroy the issue' do
    sign_in_as(@alice)
    assert_difference 'Issue.count', -1 do
      delete team_issue_path(@team_a, @issue)
    end
  end

  # team move

  test 'project-team member cannot move the issue to another team' do
    @team_c.team_memberships.create!(user: @bob)
    sign_in_as(@bob)
    patch team_issue_move_path(@team_b, @issue, target_team_id: @team_c.id)
    assert_equal @team_a.id, @issue.reload.team_id
  end

  test 'project-team member cannot move an issue outside their reach' do
    @team_c.team_memberships.create!(user: @bob)
    sign_in_as(@bob)
    patch team_issue_move_path(@team_b, @plain_a, target_team_id: @team_c.id)
    assert_equal @team_a.id, @plain_a.reload.team_id
  end

  test 'home-team member can move the issue to another of their teams' do
    sign_in_as(@carol)
    patch team_issue_move_path(@team_a, @issue, target_team_id: @team_b.id)
    assert_equal @team_b.id, @issue.reload.team_id
  end

  test 'team picker is hidden for a project-team member' do
    sign_in_as(@bob)
    get team_issue_path(@team_b, @issue)
    assert_response :success
    assert_select '[data-dropdown="team"]', count: 0
  end

  test 'team picker is shown for a home-team member' do
    sign_in_as(@carol)
    get team_issue_path(@team_a, @issue)
    assert_select '[data-dropdown="team"]'
  end

  # sub-issues

  test 'project-team member cannot create sub-issues under the issue' do
    sign_in_as(@bob)
    post team_issue_sub_issues_path(@team_b, @issue), params: { target_issue_ids: [@plain_a.id] },
                                                      as: :turbo_stream
    assert_nil @plain_a.reload.parent_issue_id
    assert_response :forbidden
  end

  test 'project-team member cannot search for sub-issue candidates' do
    sign_in_as(@bob)
    get search_team_issue_sub_issues_path(@team_b, @issue, q: 'Plain')
    assert_response :forbidden
  end

  test 'project-team member cannot set the issue parent' do
    sign_in_as(@bob)
    patch parent_team_issue_sub_issues_path(@team_b, @issue), params: { parent_issue_id: @plain_a.id },
                                                              as: :turbo_stream
    assert_nil @issue.reload.parent_issue_id
  end

  test 'home-team member can create sub-issues' do
    sign_in_as(@carol)
    post team_issue_sub_issues_path(@team_a, @issue), params: { target_issue_ids: [@plain_a.id] },
                                                      as: :turbo_stream
    assert_equal @issue.id, @plain_a.reload.parent_issue_id
  end

  test 'sub-issue controls are hidden for a project-team member' do
    sign_in_as(@bob)
    get team_issue_path(@team_b, @issue)
    assert_select '#issue_hierarchy'
    assert_select '#issue_hierarchy a', text: /New sub-issue/, count: 0
  end

  # project

  test 'project-team member can clear the project' do
    sign_in_as(@bob)
    patch team_issue_path(@team_b, @issue), params: { issue: { project_id: '' } }
    assert_nil @issue.reload.project_id
  end

  test 'project-team member cannot switch to another project' do
    sign_in_as(@bob)
    patch team_issue_path(@team_b, @issue), params: { issue: { project_id: @project_b2.id } }
    assert_equal @project_b.id, @issue.reload.project_id
  end

  test 'project-team member keeping the same project is not refused' do
    sign_in_as(@bob)
    patch team_issue_path(@team_b, @issue), params: { issue: { project_id: @project_b.id, title: 'Renamed' } }
    assert_equal 'Renamed', @issue.reload.title
  end

  test 'project-team member cannot set the issue parent through update' do
    sign_in_as(@bob)
    patch team_issue_path(@team_b, @issue), params: { issue: { parent_issue_id: @plain_a.id } }
    assert_nil @issue.reload.parent_issue_id
  end

  test 'home-team member can switch to an eligible project of another of their teams' do
    sign_in_as(@carol)
    patch team_issue_path(@team_a, @issue), params: { issue: { project_id: @project_b2.id } }
    assert_equal @project_b2.id, @issue.reload.project_id
  end

  test 'home-team member cannot use a project on a team they are not in' do
    sign_in_as(@carol)
    patch team_issue_path(@team_a, @issue), params: { issue: { project_id: @project_c.id } }
    assert_equal @project_b.id, @issue.reload.project_id
  end

  test 'update refuses a parent from another team' do
    sign_in_as(@carol)
    patch team_issue_path(@team_a, @issue), params: { issue: { parent_issue_id: @b_issue.id } }
    assert_nil @issue.reload.parent_issue_id
  end

  test 'update accepts a parent from the home team' do
    sign_in_as(@carol)
    patch team_issue_path(@team_a, @issue), params: { issue: { parent_issue_id: @plain_a.id } }
    assert_equal @plain_a.id, @issue.reload.parent_issue_id
  end

  test 'create refuses a project on a team the user is not in' do
    sign_in_as(@carol)
    assert_no_difference 'Issue.count' do
      post team_issues_path(@team_a),
           params: { issue: { title: 'New', lane_id: @lane_a.id, project_id: @project_c.id } }
    end
    assert_response :unprocessable_entity
  end

  test 'create accepts an eligible project on another of the creators teams' do
    sign_in_as(@carol)
    assert_difference 'Issue.count', 1 do
      post team_issues_path(@team_a),
           params: { issue: { title: 'New', lane_id: @lane_a.id, project_id: @project_b.id } }
    end
    assert_equal @project_b.id, Issue.find_by!(title: 'New').project_id
  end

  # dependencies

  test 'project-team member can link A-123 to a B issue across home teams' do
    sign_in_as(@bob)
    assert_difference 'IssueDependency.count', 1 do
      post team_issue_issue_dependencies_path(@team_b, @issue),
           params: { target_issue_id: @b_issue.id, direction: 'blocking' }, as: :turbo_stream
    end
    assert IssueDependency.exists?(blocking_issue: @issue, blocked_issue: @b_issue)
  end

  test 'project-team member can unlink a cross-team link' do
    dep = IssueDependency.create!(blocking_issue: @issue, blocked_issue: @b_issue)
    sign_in_as(@bob)
    delete team_issue_issue_dependency_path(@team_b, @issue, dep), as: :turbo_stream
    assert_not IssueDependency.exists?(dep.id)
  end

  test 'a linked issue the viewer cannot open shows its identifier only' do
    IssueDependency.create!(blocking_issue: @b_issue, blocked_issue: @issue)
    sign_in_as(@alice)
    get team_issue_path(@team_a, @issue)
    assert_response :success
    assert_includes response.body, @b_issue.identifier
    assert_not_includes response.body, 'B issue'
  end

  test 'the dependency map walks into another team and mutes what the viewer cannot open' do
    IssueDependency.create!(blocking_issue: @b_issue, blocked_issue: @issue)
    sign_in_as(@alice)
    get team_issue_dependency_map_path(@team_a, @issue)
    assert_response :success
    assert_includes response.body, @b_issue.identifier
    assert_not_includes response.body, 'B issue'
    assert_not_includes response.body, team_issue_path(@team_b, @b_issue)
  end

  test 'the dependency map links a cross-team node through the viewers team' do
    IssueDependency.create!(blocking_issue: @b_issue, blocked_issue: @issue)
    sign_in_as(@bob)
    get team_issue_dependency_map_path(@team_b, @issue)
    assert_response :success
    assert_includes response.body, 'B issue'
    assert_includes response.body, team_issue_dependency_map_path(@team_b, @b_issue)
  end

  test 'project-team member can link to another issue in B projects' do
    sign_in_as(@bob)
    assert_difference 'IssueDependency.count', 1 do
      post team_issue_issue_dependencies_path(@team_b, @issue),
           params: { target_issue_id: @in_b_project.id, direction: 'blocks' }, as: :turbo_stream
    end
  end

  test 'project-team member cannot link to an A issue outside B projects' do
    sign_in_as(@bob)
    assert_no_difference 'IssueDependency.count' do
      post team_issue_issue_dependencies_path(@team_b, @issue),
           params: { target_issue_id: @plain_a.id, direction: 'blocks' }, as: :turbo_stream
    end
  end

  test 'bulk link only reaches issues the member can open' do
    sign_in_as(@bob)
    assert_difference 'IssueDependency.count', 2 do
      post bulk_create_team_issue_issue_dependencies_path(@team_b, @issue),
           params: { target_issue_ids: [@b_issue.id, @in_b_project.id, @plain_a.id], direction: 'blocks' },
           as: :turbo_stream
    end
  end

  test 'dependency search lists reachable issues only' do
    sign_in_as(@bob)
    get search_team_issue_issue_dependencies_path(@team_b, @issue, q: 'issue')
    assert_response :success
    assert_includes response.body, 'B issue'
    assert_not_includes response.body, 'Plain issue A'
  end
end
