require 'test_helper'

class ProjectDependencyMapsControllerTest < ActionDispatch::IntegrationTest
  setup do
    @user = User.create!(name: 'Project Map User', email: 'project_dependency_maps@example.com', password: 'password')
    @workspace = Workspace.create!(name: 'Project Map Workspace', owner: @user)
    @team = @workspace.teams.create!(name: 'Project Map Team', identifier: 'PMP')
    @team.team_memberships.create!(user: @user)
    @backlog = @team.lanes.create!(name: 'Backlog', position: 0)
    @project = @team.projects.create!(name: 'Launch')

    sign_in_as(@user)
  end

  test 'renders every linked issue with its edges and tags outside issues' do
    other = @team.projects.create!(name: 'Infra')
    a = create_issue('Alpha')
    b = create_issue('Bravo')
    outside = create_issue('Outside', project: other)
    IssueDependency.create!(blocking_issue: a, blocked_issue: b, kind: 'blocks')
    IssueDependency.create!(blocking_issue: outside, blocked_issue: a, kind: 'blocks')

    get team_project_dependency_map_path(@team, @project)

    assert_response :success
    assert_select "#dep_node_#{a.id}[href=?]", team_issue_dependency_map_path(@team, a)
    assert_select "#dep_node_#{b.id}"
    assert_select "#dep_node_#{outside.id}", text: /Infra/
    assert_select "#dep_node_#{a.id}", text: /Infra/, count: 0

    graph = css_select('[data-controller="dependency-map"]').first
    edges = JSON.parse(graph['data-dependency-map-edges-value'])
    assert_equal [[outside.id, a.id], [a.id, b.id]].sort, edges.map { |e| [e['from_id'], e['to_id']] }.sort
  end

  test "cross-team nodes link to the viewer's team URL, or the home team's when the viewer is in it" do
    a_team = @workspace.teams.create!(name: 'Alpha Team', identifier: 'ALP')
    a_lane = a_team.lanes.create!(name: 'Backlog', position: 0)
    foreign = a_team.issues.create!(title: 'Foreign', lane: a_lane, creator: @user, project: @project)
    second = a_team.issues.create!(title: 'Second', lane: a_lane, creator: @user, project: @project)
    own = create_issue('Own')
    IssueDependency.create!(blocking_issue: foreign, blocked_issue: second, kind: 'blocks')

    get team_project_dependency_map_path(@team, @project)
    assert_select "#dep_node_#{foreign.id}[href=?]", team_issue_dependency_map_path(@team, foreign)

    a_team.team_memberships.create!(user: @user)
    get team_project_dependency_map_path(@team, @project)
    assert_select "#dep_node_#{foreign.id}[href=?]", team_issue_dependency_map_path(a_team, foreign)
    assert_select "#dep_node_#{own.id}[href=?]", team_issue_dependency_map_path(@team, own)
  end

  test 'shows unlinked issues alongside linked ones' do
    loner = create_issue('Loner')

    get team_project_dependency_map_path(@team, @project)

    assert_response :success
    assert_select "#dep_node_#{loner.id}"
  end

  test 'hides closed issues unless showing all' do
    done = @team.lanes.create!(name: 'Done', position: 1, category: 'completed')
    shipped = create_issue('Shipped', lane: done)
    open_issue = create_issue('Open')

    get team_project_dependency_map_path(@team, @project)
    assert_select "#dep_node_#{open_issue.id}"
    assert_select "#dep_node_#{shipped.id}", count: 0

    get team_project_dependency_map_path(@team, @project, show: 'all')
    assert_select "#dep_node_#{shipped.id}"
  end

  test 'shows the empty state when the project has no active issues' do
    get team_project_dependency_map_path(@team, @project)

    assert_response :success
    assert_match 'No active issues in this project.', response.body
  end

  test "another team's project is not found" do
    other_team = @workspace.teams.create!(name: 'Other Team', identifier: 'PMO')
    foreign = other_team.projects.create!(name: 'Foreign')

    get team_project_dependency_map_path(other_team, foreign)
    assert_response :not_found
  end

  private

  def create_issue(title, project: @project, lane: @backlog)
    @team.issues.create!(title: title, lane: lane, creator: @user, project: project)
  end
end
