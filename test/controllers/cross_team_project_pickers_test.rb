require 'test_helper'

class CrossTeamProjectPickersTest < ActionDispatch::IntegrationTest
  setup do
    @bob = User.create!(name: 'Bob', email: 'xpk_bob@example.com', password: 'password')
    @carol = User.create!(name: 'Carol', email: 'xpk_carol@example.com', password: 'password')
    ws_a = Workspace.create!(name: 'WS A', owner: @carol)
    ws_b = Workspace.create!(name: 'WS B', owner: @bob)
    @team_a = ws_a.teams.create!(name: 'Alpha', identifier: 'AAA')
    @team_b = ws_b.teams.create!(name: 'Bravo', identifier: 'BBB')
    @team_b.team_memberships.create!(user: @bob)
    @team_a.team_memberships.create!(user: @carol)
    @lane_a = @team_a.lanes.create!(name: 'Todo A', position: 0)
    @lane_a2 = @team_a.lanes.create!(name: 'Doing A', position: 1)
    @lane_b = @team_b.lanes.create!(name: 'Todo B', position: 0)
    @label_a = @team_a.labels.create!(name: 'alpha-label', color: '#ff0000')
    @label_b = @team_b.labels.create!(name: 'bravo-label', color: '#00ff00')
    @project = @team_b.projects.create!(name: 'Shared Proj', status: 'started')
    @b_issue = @team_b.issues.create!(title: 'B own work', lane: @lane_b, creator: @bob, project: @project)
    @a_issue = @team_a.issues.create!(title: 'A cross work', lane: @lane_a, creator: @carol)
    @a_issue.update_columns(project_id: @project.id)
  end

  def picker_html(kind, team)
    css = %(div[data-shared-picker="#{kind}"][data-home-team-id="#{team.id}"])
    assert_select css, 1
    css_select(css).first.to_s
  end

  test 'rows are bound to their home team pickers' do
    sign_in_as(@bob)
    get team_project_path(@team_b, @project)
    assert_select %(div[data-issue-id="#{@a_issue.id}"][data-home-team-id="#{@team_a.id}"])
    assert_select %(div[data-issue-id="#{@b_issue.id}"][data-home-team-id="#{@team_b.id}"])
  end

  test 'lane picker for the cross-team row offers the home team lanes' do
    sign_in_as(@bob)
    get team_project_path(@team_b, @project)
    html = picker_html('lane', @team_a)
    assert_includes html, 'Todo A'
    assert_includes html, 'Doing A'
    assert_not_includes html, 'Todo B'
  end

  test 'label picker for the cross-team row offers the home team labels' do
    sign_in_as(@bob)
    get team_project_path(@team_b, @project)
    html = picker_html('label', @team_a)
    assert_includes html, 'alpha-label'
    assert_not_includes html, 'bravo-label'
  end

  test 'own-team row keeps the project team lanes and labels' do
    sign_in_as(@bob)
    get team_project_path(@team_b, @project)
    assert_includes picker_html('lane', @team_b), 'Todo B'
    assert_includes picker_html('label', @team_b), 'bravo-label'
  end

  test 'pickers save through the project team URL' do
    sign_in_as(@bob)
    get team_project_path(@team_b, @project)
    home = %([data-home-team-id="#{@team_a.id}"])
    assert_select %(div[data-shared-picker="lane"]#{home}[data-lane-picker-team-id-value="#{@team_b.id}"])
    assert_select %(div[data-shared-picker="label"]#{home}[data-label-picker-team-id-value="#{@team_b.id}"])
  end

  test 'a project-team member changes the lane of a cross-team issue from the row' do
    sign_in_as(@bob)
    patch team_issue_path(@team_b, @a_issue), params: { issue: { lane_id: @lane_a2.id } },
                                              headers: { 'Accept' => 'text/vnd.turbo-stream.html' }
    assert_response :success
    assert_equal @lane_a2.id, @a_issue.reload.lane_id
  end

  test 'a project-team member cannot move the issue into their own lane' do
    sign_in_as(@bob)
    patch team_issue_path(@team_b, @a_issue), params: { issue: { lane_id: @lane_b.id } }
    assert_response :unprocessable_entity
    assert_equal @lane_a.id, @a_issue.reload.lane_id
  end

  test 'a project-team member adds and removes a home team label from the row' do
    sign_in_as(@bob)
    post team_issue_issue_labels_path(@team_b, @a_issue), params: { label_id: @label_a.id },
                                                          headers: { 'Accept' => 'text/vnd.turbo-stream.html' }
    assert_response :success
    assert_equal [@label_a.id], @a_issue.reload.label_ids
    delete team_issue_issue_label_path(@team_b, @a_issue, @label_a),
           headers: { 'Accept' => 'text/vnd.turbo-stream.html' }
    assert_empty @a_issue.reload.label_ids
  end

  test 'a viewer who is not on the project team gets no pickers' do
    sign_in_as(@carol)
    get team_project_path(@team_b, @project)
    assert_no_match(/data-shared-picker/, response.body)
  end

  test 'row picker bindings need an openable row' do
    outsider = User.create!(name: 'Out', email: 'xpk_out@example.com', password: 'password')
    helper = Object.new.extend(ProjectsHelper)
    assert_nil helper.project_row_issue_path(@a_issue, viewer: outsider, project_team: @team_b)
  end
end
