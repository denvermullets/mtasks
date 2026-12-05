require 'test_helper'

class IssueReferenceCheckTest < ActiveSupport::TestCase
  setup do
    @alice = User.create!(name: 'Alice Ref', email: 'ref_alice@example.com', password: 'password')
    @bob = User.create!(name: 'Bob Ref', email: 'ref_bob@example.com', password: 'password')
    @team_a = Workspace.create!(name: 'Ref WS A', owner: @alice).teams.create!(name: 'Team A', identifier: 'RFA')
    @team_b = Workspace.create!(name: 'Ref WS B', owner: @bob).teams.create!(name: 'Team B', identifier: 'RFB')
    @team_a.team_memberships.create!(user: @alice)
    @team_b.team_memberships.create!(user: @bob)
    @lane_a = @team_a.lanes.create!(name: 'A', position: 0)
    @lane_b = @team_b.lanes.create!(name: 'B', position: 0)
    @label_a = @team_a.labels.create!(name: 'a', color: '#ff0000')
    @label_b = @team_b.labels.create!(name: 'b', color: '#00ff00')
  end

  test 'lanes and labels come from the home team' do
    check = IssueReferenceCheck.new(home_team: @team_a, project_team: @team_b)

    assert_empty check.invalid_keys('lane_id' => @lane_a.id, 'label_ids' => [@label_a.id])
    assert_equal %w[lane_id label_ids], check.invalid_keys('lane_id' => @lane_b.id, 'label_ids' => [@label_b.id])
  end

  test 'the assignee may be on the home team or the project team' do
    check = IssueReferenceCheck.new(home_team: @team_a, project_team: @team_b)
    assert_empty check.invalid_keys('assignee_id' => @alice.id)
    assert_empty check.invalid_keys('assignee_id' => @bob.id)
  end

  test 'without a project team only home team members may be assigned' do
    check = IssueReferenceCheck.new(home_team: @team_a)
    assert_equal ['assignee_id'], check.invalid_keys('assignee_id' => @bob.id)
  end

  test 'blank values and unknown ids' do
    check = IssueReferenceCheck.new(home_team: @team_a)
    assert_empty check.invalid_keys('lane_id' => '', 'label_ids' => [''], 'assignee_id' => nil)
    assert_equal ['lane_id'], check.invalid_keys('lane_id' => 0)
  end
end
