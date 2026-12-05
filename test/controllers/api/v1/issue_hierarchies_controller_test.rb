require 'test_helper'

module Api
  module V1
    class IssueHierarchiesControllerTest < ActionDispatch::IntegrationTest
      setup do
        setup_cross_team_api
        @user = User.create!(name: 'API User', email: 'api_hierarchy@example.com', password: 'password')
        @workspace = Workspace.create!(name: 'API Workspace', owner: @user)
        @team = @workspace.teams.create!(name: 'API Team', identifier: 'AHT')
        @team.team_memberships.create!(user: @user)
        @backlog = @team.lanes.create!(name: 'Backlog', position: 0)

        @root = create_issue('Root')
        @child = create_issue('Child', parent: @root)
        @grandchild = create_issue('Grandchild', parent: @child)
        @headers = api_headers_for(@user)
      end

      test 'returns the nested tree from the top-level issue' do
        IssueDependency.create!(blocking_issue: @child, blocked_issue: @grandchild)

        get api_v1_team_issue_hierarchy_path(@team, @grandchild), headers: @headers

        assert_response :success
        body = JSON.parse(response.body)
        assert_equal @grandchild.id, body['issue_id']
        assert_equal @root.id, body['root_id']
        assert_equal [@root.id, @child.id], body['ancestor_ids']
        assert_not body['truncated']

        tree = body['tree']
        assert_equal @root.identifier, tree['identifier']
        assert_equal 1, tree['sub_issue_count']
        assert_equal [@grandchild.id], tree['sub_issues'].first['sub_issues'].pluck('id')
        assert_equal [{ 'blocking_issue_id' => @child.id, 'blocked_issue_id' => @grandchild.id }], body['blocks']
      end

      test 'max_depth bounds the walk and reports truncation' do
        get api_v1_team_issue_hierarchy_path(@team, @root), params: { max_depth: 1 }, headers: @headers

        body = JSON.parse(response.body)
        assert body['truncated']
        assert_empty body['tree']['sub_issues'].first['sub_issues']
      end

      test 'returns not found for an issue on another team' do
        other_user = User.create!(name: 'Other', email: 'other_hierarchy@example.com', password: 'password')
        other_team = Workspace.create!(name: 'Other', owner: other_user).teams.create!(name: 'O', identifier: 'OHT')
        other_issue = other_team.issues.create!(title: 'X', lane: other_team.lanes.create!(name: 'B', position: 0),
                                                creator: other_user)

        get api_v1_team_issue_hierarchy_path(@team, other_issue), headers: @headers

        assert_response :not_found
      end

      test 'B-scoped token sees nodes it cannot open as inaccessible stubs' do
        hidden_parent = @xt_team_a.issues.create!(title: 'Hidden parent', lane: @xt_lane_a, creator: @xt_alice)
        @xt_issue.update!(parent_issue: hidden_parent)
        open_child = @xt_team_a.issues.create!(title: 'Open child', lane: @xt_lane_a, creator: @xt_alice,
                                               project: @xt_project_b, parent_issue: @xt_issue)

        get api_v1_team_issue_hierarchy_path(@xt_team_b, @xt_issue), headers: @xt_bob_headers

        tree = response.parsed_body['tree']
        assert_equal({ 'id' => hidden_parent.id, 'identifier' => hidden_parent.identifier, 'title' => nil,
                       'accessible' => false }, tree.except('sub_issues'))
        middle = tree['sub_issues'].first
        assert_equal true, middle['accessible']
        assert_equal 'Cross-team', middle['title']
        leaf = middle['sub_issues'].first
        assert_equal open_child.id, leaf['id']
        assert_equal true, leaf['accessible']
        assert_equal 'Backlog', leaf['lane']['name']
      end

      test 'home team reader gets accessible true on every hierarchy node' do
        get api_v1_team_issue_hierarchy_path(@team, @root), headers: @headers

        nodes = [response.parsed_body['tree']]
        nodes.each { |n| nodes.concat(n['sub_issues']) }
        assert_equal 3, nodes.size
        assert(nodes.all? { |n| n['accessible'] == true })
      end

      private

      def create_issue(title, parent: nil)
        @team.issues.create!(title: title, lane: @backlog, creator: @user, parent_issue: parent)
      end

      test 'B-scoped token reads hierarchy of a cross-team issue' do
        get api_v1_team_issue_hierarchy_path(@xt_team_b, @xt_issue), headers: @xt_bob_headers
        assert_response :success
        get api_v1_team_issue_hierarchy_path(@xt_team_a, @xt_issue), headers: @xt_bob_headers
        assert_response :not_found
        get api_v1_team_issue_hierarchy_path(@xt_team_b, @xt_other), headers: @xt_bob_headers
        assert_response :not_found
        xt_remove_from_project_b
        get api_v1_team_issue_hierarchy_path(@xt_team_b, @xt_issue), headers: @xt_bob_headers
        assert_response :not_found
      end
    end
  end
end
