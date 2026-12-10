require 'test_helper'

module Api
  module V1
    # JAIT-378: Bob (team B only, B-scoped token) writes to A's issue that sits in B's project.
    class CrossTeamIssueWritesTest < ActionDispatch::IntegrationTest
      setup do
        setup_cross_team_api
        @a_label = @xt_team_a.labels.create!(name: 'A label', color: '#ff0000')
        @b_label = @xt_team_b.labels.create!(name: 'B label', color: '#00ff00')
        @a_lane2 = @xt_team_a.lanes.create!(name: 'Doing', position: 1)
        @b_lane = @xt_team_b.lanes.first
        @carol = User.create!(name: 'Carol', email: "xt_carol_#{SecureRandom.hex(4)}@example.com", password: 'password')
        @other_project = @xt_team_a.projects.create!(name: 'A project')
      end

      def update_issue(attrs, issue = @xt_issue, team = @xt_team_b)
        patch api_v1_team_issue_path(team, issue), params: { issue: attrs }.to_json, headers: @xt_bob_headers
      end

      test 'project-team member updates fields with the home team lane, labels and an A or B assignee' do
        update_issue(title: 'Retitled', lane_id: @a_lane2.id, label_ids: [@a_label.id], assignee_id: @xt_alice.id,
                     priority: 'high', estimate: 3, due_date: '2027-01-02')
        assert_response :ok
        @xt_issue.reload
        assert_equal ['Retitled', @a_lane2.id, [@a_label.id]], [@xt_issue.title, @xt_issue.lane_id, @xt_issue.label_ids]
        assert_equal [@xt_alice.id, 3], [@xt_issue.assignee_id, @xt_issue.estimate]
        assert_equal 'high', @xt_issue.priority
        assert_equal Date.new(2027, 1, 2), @xt_issue.due_date

        update_issue(assignee_id: @xt_bob.id)
        assert_response :ok
        assert_equal @xt_bob.id, @xt_issue.reload.assignee_id
      end

      test 'a B lane, B label or assignee in neither team is a 422' do
        [{ lane_id: @b_lane.id }, { label_ids: [@b_label.id] }, { assignee_id: @carol.id }].each do |attrs|
          update_issue(attrs)
          assert_response :unprocessable_entity, attrs.inspect
        end
        assert_equal @xt_lane_a.id, @xt_issue.reload.lane_id
      end

      test 'project-team member may clear the project but not pick another' do
        update_issue(project_id: @other_project.id)
        assert_response :unprocessable_entity
        assert_includes response.parsed_body['errors'], 'project_id is not a project you can use'
        assert_equal @xt_project_b.id, @xt_issue.reload.project_id

        update_issue(project_id: @xt_project_b.id, title: 'Same project')
        assert_response :ok

        update_issue(project_id: nil)
        assert_response :ok
        assert_nil @xt_issue.reload.project_id
      end

      test 'project-team member cannot reparent a cross-team issue' do
        update_issue(parent_issue_id: @xt_other.id)
        assert_response :unprocessable_entity
        assert_nil @xt_issue.reload.parent_issue_id
      end

      test 'delete and move are refused for the project-team member' do
        assert_no_difference 'Issue.count' do
          delete api_v1_team_issue_path(@xt_team_b, @xt_issue), headers: @xt_bob_headers
        end
        assert_response :forbidden

        patch move_api_v1_team_issue_path(@xt_team_b, @xt_issue),
              params: { target_team_id: @xt_team_b.id }.to_json, headers: @xt_bob_headers
        assert_response :forbidden
        assert_equal @xt_team_a.id, @xt_issue.reload.team_id
      end

      test 'writes to issues Bob cannot reach stay 404' do
        update_issue({ title: 'Nope' }, @xt_other)
        assert_response :not_found
        delete api_v1_team_issue_path(@xt_team_b, @xt_other), headers: @xt_bob_headers
        assert_response :not_found
        update_issue({ title: 'Nope' }, @xt_issue, @xt_team_a)
        assert_response :not_found
      end

      test 'creating a sub-issue under a cross-team parent from B is refused' do
        assert_no_difference 'Issue.count' do
          post api_v1_team_issues_path(@xt_team_b),
               params: { issue: { title: 'Child', lane_id: @b_lane.id, parent_issue_id: @xt_issue.id } }.to_json,
               headers: @xt_bob_headers
        end
        assert_response :unprocessable_entity
      end

      test 'project-team member links a cross-team issue to a B issue and unlinks it' do
        b_issue = @xt_team_b.issues.create!(title: 'B issue', lane: @b_lane, creator: @xt_bob)
        assert_difference 'IssueDependency.count', 1 do
          post api_v1_team_issue_issue_dependencies_path(@xt_team_b, @xt_issue),
               params: { target_issue_id: b_issue.id, direction: 'blocked_by' }.to_json, headers: @xt_bob_headers
        end
        assert_response :created
        dep = IssueDependency.find_by!(blocking_issue: b_issue, blocked_issue: @xt_issue)

        delete api_v1_team_issue_issue_dependency_path(@xt_team_b, @xt_issue, dep), headers: @xt_bob_headers
        assert_response :ok
        assert_not IssueDependency.exists?(dep.id)
      end

      test 'dependency target must be reachable' do
        unreachable = @xt_team_a.issues.create!(title: 'Hidden', lane: @xt_lane_a, creator: @xt_alice)
        post api_v1_team_issue_issue_dependencies_path(@xt_team_b, @xt_issue),
             params: { target_issue_id: unreachable.id }.to_json, headers: @xt_bob_headers
        assert_includes [403, 404], response.status
      end

      test 'a home-team member keeps full write access through the A route' do
        alice = ApiToken.generate_for(@xt_alice, name: 'A')
        headers = { 'Authorization' => "Bearer #{alice.raw_token}", 'Content-Type' => 'application/json' }
        patch api_v1_team_issue_path(@xt_team_a, @xt_issue),
              params: { issue: { project_id: @other_project.id } }.to_json, headers: headers
        assert_response :ok
        delete api_v1_team_issue_path(@xt_team_a, @xt_other), headers: headers
        assert_response :no_content
      end
    end
  end
end
