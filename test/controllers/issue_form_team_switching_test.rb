require 'test_helper'

# The new/edit issue forms' team picker: create in, or move on save to, another of the user's teams.
class IssueFormTeamSwitchingTest < ActionDispatch::IntegrationTest
  setup do
    @user = User.create!(name: 'Switcher', email: 'form_switcher@example.com', password: 'password')
    @workspace = Workspace.create!(name: 'Switch WS', owner: @user)
    @team_a = build_team('Alpha', 'ALP')
    @team_b = build_team('Bravo', 'BRV')
    @lane_a = @team_a.lanes.first
    @lane_b = @team_b.lanes.first
    @doing_b = @team_b.lanes.find_by!(name: 'In Progress')
    @issue = @team_a.issues.create!(title: 'Wrong team', lane: @lane_a, creator: @user)
    sign_in_as(@user)
  end

  def build_team(name, identifier)
    team = @workspace.teams.create!(name: name, identifier: identifier)
    team.team_memberships.create!(user: @user)
    team
  end

  def assert_team_field(team)
    assert_match(/name="issue\[team_id\]"[^>]*value="#{team.id}"/, response.body)
  end

  def turbo_stream_headers
    { 'Accept' => 'text/vnd.turbo-stream.html' }
  end

  test 'new form offers the other teams to switch to' do
    get new_team_issue_path(@team_a)

    assert_response :success
    assert_select '#issue_form_team button[data-switch-url=?]', new_team_issue_path(@team_b)
    assert_select 'input[name="issue[team_id]"][value=?]', @team_a.id.to_s
  end

  test "switching the new form streams in the chosen team's fields" do
    get new_team_issue_path(@team_b), headers: turbo_stream_headers

    assert_response :success
    assert_equal 'text/vnd.turbo-stream.html', response.media_type
    assert_includes response.body, 'target="issue_form_lane"'
    assert_includes response.body, %(data-lane-id="#{@doing_b.id}")
    assert_not_includes response.body, %(data-lane-id="#{@lane_a.id}")
    assert_team_field(@team_b)
  end

  test 'create makes the issue in the chosen team' do
    assert_difference -> { @team_b.issues.count }, 1 do
      post team_issues_path(@team_a),
           params: { issue: { title: 'Belongs in B', team_id: @team_b.id, lane_id: @doing_b.id } }
    end

    issue = @team_b.issues.find_by!(title: 'Belongs in B')
    assert_equal @doing_b, issue.lane
    assert_equal 'BRV-1', issue.identifier
  end

  test "create refuses a team the user isn't on" do
    outside = @workspace.teams.create!(name: 'Outside', identifier: 'OUT')

    assert_no_difference -> { Issue.count } do
      post team_issues_path(@team_a), params: { issue: { title: 'Nope', team_id: outside.id } }
    end
    assert_redirected_to new_team_issue_path(@team_a)
  end

  test "create checks the lane against the chosen team, not the URL's" do
    assert_no_difference -> { Issue.count } do
      post team_issues_path(@team_a), params: { issue: { title: 'Mixed', team_id: @team_b.id, lane_id: @lane_a.id } }
    end
    assert_response :unprocessable_entity
  end

  test 'edit form offers a switch that streams the target team fields' do
    get edit_team_issue_path(@team_a, @issue)
    assert_select '#issue_form_team button[data-switch-url=?]',
                  edit_team_issue_path(@team_a, @issue, target_team_id: @team_b.id)

    get edit_team_issue_path(@team_a, @issue, target_team_id: @team_b.id), headers: turbo_stream_headers
    assert_response :success
    assert_team_field(@team_b)
    assert_includes response.body, %(data-lane-id="#{@doing_b.id}")
    assert_includes response.body, 'Moves to Bravo on save'
  end

  test 'update moves the issue and applies the form in the new team' do
    patch team_issue_path(@team_a, @issue),
          params: { issue: { title: 'Right team', team_id: @team_b.id, lane_id: @doing_b.id } }

    @issue.reload
    assert_equal @team_b, @issue.team
    assert_equal 'Right team', @issue.title
    assert_equal @doing_b, @issue.lane
    assert_redirected_to team_issue_path(@team_b, @issue)
  end

  test 'a failed update leaves the issue on its team' do
    patch team_issue_path(@team_a, @issue), params: { issue: { title: '', team_id: @team_b.id, lane_id: @lane_b.id } }

    assert_response :unprocessable_entity
    @issue.reload
    assert_equal @team_a, @issue.team
    assert_equal 'Wrong team', @issue.title
  end

  test "update refuses a team the user isn't on" do
    outside = @workspace.teams.create!(name: 'Outside', identifier: 'OUT')

    patch team_issue_path(@team_a, @issue), params: { issue: { team_id: outside.id } }

    assert_redirected_to team_issue_path(@team_a, @issue)
    assert_equal @team_a, @issue.reload.team
  end
end
