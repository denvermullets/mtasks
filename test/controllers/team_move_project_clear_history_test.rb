require 'test_helper'

# Moving a cross-team issue to a team the mover shares with neither the project's team nor the
# project clears the project. The history entry for that is authored by the mover.
class TeamMoveProjectClearHistoryTest < ActionDispatch::IntegrationTest
  setup do
    @mover = User.create!(name: 'Mover Carol', email: 'mv_carol@example.com', password: 'password')
    @owner = User.create!(name: 'Owner Bob', email: 'mv_bob@example.com', password: 'password')
    workspace = Workspace.create!(name: 'MV WS', owner: @mover)
    @team_a = workspace.teams.create!(name: 'Team A', identifier: 'MVA')
    @team_b = workspace.teams.create!(name: 'Team B', identifier: 'MVB')
    @team_c = workspace.teams.create!(name: 'Team C', identifier: 'MVC')
    [@team_a, @team_c].each { |team| team.team_memberships.create!(user: @mover) }
    @team_b.team_memberships.create!(user: @owner)
    lane = @team_a.lanes.create!(name: 'Backlog', position: 0)
    @team_c.lanes.create!(name: 'Backlog', position: 0)
    @project_b = @team_b.projects.create!(name: 'B project')
    @issue = @team_a.issues.create!(title: 'Cross-team', lane: lane, creator: @owner, project: @project_b)
  end

  def assert_clear_recorded_for_mover
    @issue.reload
    assert_equal @team_c, @issue.team
    assert_nil @issue.project
    version = @issue.versions.last
    assert_equal @mover.id.to_s, version.whodunnit
    assert_includes VersionDescriptionService.call(version), 'removed from project'
  end

  test 'the web move writes a history entry authored by the mover' do
    sign_in_as(@mover)
    patch team_issue_move_path(@team_a, @issue), params: { target_team_id: @team_c.id }

    assert_clear_recorded_for_mover
  end

  test 'the API move writes a history entry authored by the mover' do
    headers = api_headers_for(@mover)
    patch move_api_v1_team_issue_path(@team_a, @issue),
          params: { target_team_id: @team_c.id }.to_json, headers: headers

    assert_response :success
    assert_clear_recorded_for_mover
  end
end
