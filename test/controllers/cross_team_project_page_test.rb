require 'test_helper'

class CrossTeamProjectPageTest < ActionDispatch::IntegrationTest
  setup do
    @bob = User.create!(name: 'Bob', email: 'xpp_bob@example.com', password: 'password')
    @carol = User.create!(name: 'Carol', email: 'xpp_carol@example.com', password: 'password')
    ws_a = Workspace.create!(name: 'WS A', owner: @carol)
    ws_b = Workspace.create!(name: 'WS B', owner: @bob)
    @team_a = ws_a.teams.create!(name: 'Alpha', identifier: 'AAA')
    @team_b = ws_b.teams.create!(name: 'Bravo', identifier: 'BBB')
    @team_b.team_memberships.create!(user: @bob)
    @team_b.team_memberships.create!(user: @carol)
    @team_a.team_memberships.create!(user: @carol)
    @lane_a = @team_a.lanes.create!(name: 'Todo A', position: 0)
    @lane_b = @team_b.lanes.create!(name: 'Todo B', position: 0)
    @project = @team_b.projects.create!(name: 'Shared Proj', status: 'started')
    @b_issue = @team_b.issues.create!(title: 'B own work', lane: @lane_b, creator: @bob, project: @project)
    @a_issue = @team_a.issues.create!(title: 'A cross work', lane: @lane_a, creator: @carol)
    @a_issue.update_columns(project_id: @project.id)
  end

  test 'project page lists the cross-team issue by its home identifier' do
    sign_in_as(@bob)
    get team_project_path(@team_b, @project)
    assert_response :success
    assert_includes response.body, @a_issue.identifier
    assert_includes response.body, 'A cross work'
    assert_includes response.body, @b_issue.identifier
  end

  test 'a project-team-only member links the row through their own team' do
    sign_in_as(@bob)
    get team_project_path(@team_b, @project)
    assert_includes response.body, %(href="#{team_issue_path(@team_b, @a_issue)}")
    assert_not_includes response.body, %(href="#{team_issue_path(@team_a, @a_issue)}")
  end

  test 'a member of the home team links the row to the home team URL' do
    sign_in_as(@carol)
    get team_project_path(@team_b, @project)
    assert_includes response.body, %(href="#{team_issue_path(@team_a, @a_issue)}")
  end

  test 'sort by ID orders by team identifier, then number' do
    second_a = @team_a.issues.create!(title: 'A second', lane: @lane_a, creator: @carol)
    second_a.update_columns(project_id: @project.id)
    sign_in_as(@bob)
    get team_project_path(@team_b, @project, sort: 'id')
    positions = [@a_issue, second_a, @b_issue].map do |i|
      response.body.index("data-issue-identifier=\"#{i.identifier}\"")
    end
    assert positions.all?
    assert_equal positions.sort, positions
  end

  test 'project counts include cross-team issues' do
    @project.recalculate_velocity!
    assert_equal 2, @project.total_issues_count
    @a_issue.update_columns(completed_at: Time.current)
    @project.recalculate_velocity!
    assert_equal 1, @project.completed_issues_count
    assert_equal 50, @project.progress_percentage
  end

  test 'a viewer in neither team gets no link for the row' do
    outsider = User.create!(name: 'Out', email: 'xpp_out@example.com', password: 'password')
    helper = Object.new.extend(ProjectsHelper)
    assert_nil helper.project_row_issue_path(@a_issue, viewer: outsider, project_team: @team_b)
  end
end
