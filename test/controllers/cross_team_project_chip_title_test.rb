require 'test_helper'

# A-123 lives on team A inside team B's project. Alice (A only) can't open that project, so every
# place its chip renders explains why with the same tooltip.
class CrossTeamProjectChipTitleTest < ActionDispatch::IntegrationTest
  TITLE = 'Project of Team B. Only members of that team can open it.'.freeze

  setup do
    @alice = User.create!(name: 'Alice Chip', email: 'chip_alice@example.com', password: 'password')
    @bob = User.create!(name: 'Bob Chip', email: 'chip_bob@example.com', password: 'password')
    @team_a = Workspace.create!(name: 'Chip WS A', owner: @alice).teams.create!(name: 'Team A', identifier: 'CPA')
    @team_b = Workspace.create!(name: 'Chip WS B', owner: @bob).teams.create!(name: 'Team B', identifier: 'CPB')
    @team_a.team_memberships.create!(user: @alice)
    @team_b.team_memberships.create!(user: @bob)
    @lane_a = @team_a.lanes.create!(name: 'Backlog', position: 0)
    @project_b = @team_b.projects.create!(name: 'B project')
    @issue = @team_a.issues.create!(title: 'Cross-team', lane: @lane_a, creator: @alice, project: @project_b,
                                    due_date: Time.current.in_time_zone(@alice.time_zone).to_date)
    sign_in_as(@alice)
  end

  test 'the issues list row carries the tooltip' do
    get team_issues_path(@team_a)
    assert_response :success
    assert_select '[title=?]', TITLE
  end

  test 'the hover card carries the tooltip' do
    get card_team_issue_path(@team_a, @issue)
    assert_response :success
    assert_select '[title=?]', TITLE
  end

  test 'the dashboard row carries the tooltip' do
    dashboard = @alice.dashboards.create!(name: 'Today')
    group = dashboard.groups.create!(name: 'G')
    group.sources.create!(source: @team_a, include_all: true)

    get dashboard_path(dashboard)
    assert_response :success
    assert_select '[title=?]', TITLE
  end

  test 'a same-team project chip has no tooltip' do
    own = @team_a.projects.create!(name: 'Own project')
    @issue.update!(project: own)

    get team_issues_path(@team_a)
    assert_select '[title=?]', TITLE, count: 0
  end
end
