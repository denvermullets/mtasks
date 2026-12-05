require 'test_helper'

# A-123 sits in B's project with Bob (B only) or Carol (A and B) assigned. When the issue leaves the
# project, an assignee who can no longer reach it is cleared, silently.
class AssigneeDropTest < ActionDispatch::IntegrationTest
  setup do
    @alice = User.create!(name: 'Alice', email: 'ad_alice@example.com', password: 'password')
    @bob = User.create!(name: 'Bob', email: 'ad_bob@example.com', password: 'password')
    @carol = User.create!(name: 'Carol', email: 'ad_carol@example.com', password: 'password')
    @team_a = Workspace.create!(name: 'AD WS A', owner: @alice).teams.create!(name: 'Team A', identifier: 'ADA')
    @team_b = Workspace.create!(name: 'AD WS B', owner: @bob).teams.create!(name: 'Team B', identifier: 'ADB')
    @team_c = Workspace.create!(name: 'AD WS C', owner: @alice).teams.create!(name: 'Team C', identifier: 'ADC')
    @team_a.team_memberships.create!(user: @alice)
    @team_a.team_memberships.create!(user: @carol)
    @team_b.team_memberships.create!(user: @bob)
    @team_b.team_memberships.create!(user: @carol)
    @team_c.team_memberships.create!(user: @alice)
    @lane = @team_a.lanes.create!(name: 'Backlog', position: 0)
    @project_b = @team_b.projects.create!(name: 'B project')
    @project_c = @team_c.projects.create!(name: 'C project')
    @issue = @team_a.issues.create!(title: 'Cross-team', lane: @lane, creator: @alice, project: @project_b)
  end

  def update_web(project_id)
    sign_in_as(@alice)
    patch team_issue_path(@team_a, @issue), params: { issue: { project_id: project_id } }
  end

  def update_api(project_id)
    patch api_v1_team_issue_path(@team_a, @issue), params: { issue: { project_id: project_id } },
                                                   headers: api_headers_for(@alice), as: :json
  end

  %i[web api].each do |via|
    test "#{via}: removing the issue from the project clears an assignee who loses access" do
      @issue.update!(assignee: @bob)
      assert_no_difference 'Notification.count' do
        send("update_#{via}", nil)
      end
      assert_nil @issue.reload.assignee_id
      assert_nil @issue.project_id
    end

    test "#{via}: an assignee in the home team stays" do
      @issue.update!(assignee: @carol)
      send("update_#{via}", nil)
      assert_equal @carol.id, @issue.reload.assignee_id
    end

    test "#{via}: switching to another project clears an assignee outside it and the home team" do
      @issue.update!(assignee: @bob)
      send("update_#{via}", @project_c.id)
      assert_nil @issue.reload.assignee_id
      assert_equal @project_c.id, @issue.project_id
    end

    test "#{via}: switching to a project whose team the assignee belongs to keeps them" do
      @team_c.team_memberships.create!(user: @bob)
      @issue.update!(assignee: @bob)
      send("update_#{via}", @project_c.id)
      assert_equal @bob.id, @issue.reload.assignee_id
    end
  end
end
