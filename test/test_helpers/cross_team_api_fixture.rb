# A cross-team issue for API tests: @xt_issue lives on team A but sits in a project owned by team B.
# Bob belongs to B only and holds a B-scoped token (@xt_bob_headers); Alice belongs to A only.
# Call `setup_cross_team_api` from a test's setup block.
module CrossTeamApiFixture
  def setup_cross_team_api # rubocop:disable Metrics/AbcSize
    @xt_alice = User.create!(name: 'Alice', email: "xt_alice_#{SecureRandom.hex(4)}@example.com", password: 'password')
    @xt_bob = User.create!(name: 'Bob', email: "xt_bob_#{SecureRandom.hex(4)}@example.com", password: 'password')
    @xt_team_a = Workspace.create!(name: 'XT WS A', owner: @xt_alice).teams.create!(name: 'XT A', identifier: 'XTA')
    @xt_team_b = Workspace.create!(name: 'XT WS B', owner: @xt_bob).teams.create!(name: 'XT B', identifier: 'XTB')
    @xt_team_a.team_memberships.create!(user: @xt_alice)
    @xt_team_b.team_memberships.create!(user: @xt_bob)
    @xt_lane_a = @xt_team_a.lanes.create!(name: 'Backlog', position: 0)
    @xt_team_b.lanes.create!(name: 'Backlog', position: 0)
    @xt_project_b = @xt_team_b.projects.create!(name: 'B project')
    @xt_issue = @xt_team_a.issues.create!(title: 'Cross-team', lane: @xt_lane_a, creator: @xt_alice,
                                          project: @xt_project_b)
    @xt_other = @xt_team_a.issues.create!(title: 'Plain A issue', lane: @xt_lane_a, creator: @xt_alice)
    token = ApiToken.generate_for(@xt_bob, name: 'B only', teams: [@xt_team_b])
    @xt_bob_headers = { 'Authorization' => "Bearer #{token.raw_token}", 'Content-Type' => 'application/json' }
  end

  # Takes the issue out of B's project, as moving it elsewhere would.
  def xt_remove_from_project_b
    @xt_issue.update!(project: nil)
  end
end

ActiveSupport.on_load(:action_dispatch_integration_test) do
  include CrossTeamApiFixture
end
