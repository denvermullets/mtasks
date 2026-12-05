require 'test_helper'

module Api
  module V1
    class IssueDependenciesControllerTest < ActionDispatch::IntegrationTest
      setup do
        setup_cross_team_api
        @user = User.create!(name: 'API User', email: 'api_deps@example.com', password: 'password')
        @workspace = Workspace.create!(name: 'API Workspace', owner: @user)
        @team = @workspace.teams.create!(name: 'API Team', identifier: 'APD')
        @team.team_memberships.create!(user: @user)

        @backlog = @team.lanes.create!(name: 'Backlog', position: 0)
        @issue_a = @team.issues.create!(title: 'Issue A', lane: @backlog, creator: @user)
        @issue_b = @team.issues.create!(title: 'Issue B', lane: @backlog, creator: @user)
        @headers = api_headers_for(@user)
      end

      # updated_since hygiene: a link change counts as a change to both issues
      test 'creating a dependency makes both issues appear in the next updated_since pull' do
        cursor = Time.utc(2026, 1, 1, 12)
        [@issue_a, @issue_b].each { |i| i.update_columns(updated_at: cursor - 1.day) }

        post api_v1_team_issue_issue_dependencies_path(@team, @issue_a),
             params: { target_issue_id: @issue_b.id, direction: 'blocking' }.to_json, headers: @headers
        assert_response :created

        get api_v1_team_issues_path(@team), params: { updated_since: cursor.iso8601 }, headers: @headers
        assert_equal [@issue_a.id, @issue_b.id].sort, JSON.parse(response.body).pluck('id').sort
      end

      test 'deleting a dependency makes both issues appear in the next updated_since pull' do
        dep = IssueDependency.create!(blocking_issue: @issue_a, blocked_issue: @issue_b, kind: 'blocks')
        cursor = Time.utc(2026, 1, 1, 12)
        [@issue_a, @issue_b].each { |i| i.update_columns(updated_at: cursor - 1.day) }

        delete api_v1_team_issue_issue_dependency_path(@team, @issue_a, dep), headers: @headers
        assert_response :success

        get api_v1_team_issues_path(@team), params: { updated_since: cursor.iso8601 }, headers: @headers
        assert_equal [@issue_a.id, @issue_b.id].sort, JSON.parse(response.body).pluck('id').sort
      end

      # Create - blocking direction
      test 'creates blocking dependency' do
        assert_difference 'IssueDependency.count', 1 do
          post api_v1_team_issue_issue_dependencies_path(@team, @issue_a),
               params: { target_issue_id: @issue_b.id, direction: 'blocking' }.to_json,
               headers: @headers
        end

        assert_response :created
        json = JSON.parse(response.body)
        assert_equal @issue_a.id, json['blocking_issue']['id']
        assert_equal @issue_b.id, json['blocked_issue']['id']
      end

      # Create - blocked_by direction
      test 'creates blocked_by dependency' do
        post api_v1_team_issue_issue_dependencies_path(@team, @issue_a),
             params: { target_issue_id: @issue_b.id, direction: 'blocked_by' }.to_json,
             headers: @headers

        assert_response :created
        json = JSON.parse(response.body)
        assert_equal @issue_b.id, json['blocking_issue']['id']
        assert_equal @issue_a.id, json['blocked_issue']['id']
      end

      # Create - self-block
      test 'returns error when blocking self' do
        post api_v1_team_issue_issue_dependencies_path(@team, @issue_a),
             params: { target_issue_id: @issue_a.id, direction: 'blocking' }.to_json,
             headers: @headers

        assert_response :unprocessable_entity
      end

      # Create - target not found
      test 'returns not found for missing target issue' do
        post api_v1_team_issue_issue_dependencies_path(@team, @issue_a),
             params: { target_issue_id: 999_999, direction: 'blocking' }.to_json,
             headers: @headers

        assert_response :not_found
      end

      # Index
      test 'lists dependencies for an issue with direction relative to it' do
        issue_c = @team.issues.create!(title: 'Issue C', lane: @backlog, creator: @user)
        blocking = IssueDependency.create!(blocking_issue: @issue_a, blocked_issue: @issue_b)
        blocked_by = IssueDependency.create!(blocking_issue: issue_c, blocked_issue: @issue_a)

        get api_v1_team_issue_issue_dependencies_path(@team, @issue_a), headers: @headers

        assert_response :success
        json = JSON.parse(response.body)
        assert_equal 2, json.length

        by_id = json.index_by { |d| d['id'] }
        assert_equal 'blocking', by_id[blocking.id]['direction']
        assert_equal 'blocked_by', by_id[blocked_by.id]['direction']
        assert_equal @issue_b.id, by_id[blocking.id]['blocked_issue']['id']
      end

      test 'index returns empty array when issue has no dependencies' do
        get api_v1_team_issue_issue_dependencies_path(@team, @issue_a), headers: @headers

        assert_response :success
        assert_equal [], JSON.parse(response.body)
      end

      # Destroy
      test 'destroys dependency' do
        dep = IssueDependency.create!(blocking_issue: @issue_a, blocked_issue: @issue_b)

        assert_difference 'IssueDependency.count', -1 do
          delete api_v1_team_issue_issue_dependency_path(@team, @issue_a, dep), headers: @headers
        end

        assert_response :success
        json = JSON.parse(response.body)
        assert_equal true, json['ok']
        assert_equal dep.id, json['id']
      end

      test 'returns not found for non-existent dependency' do
        delete api_v1_team_issue_issue_dependency_path(@team, @issue_a, 999_999), headers: @headers
        assert_response :not_found
      end

      # Issue show includes dependencies
      test 'issue show includes blocking and blocked issues' do
        IssueDependency.create!(blocking_issue: @issue_a, blocked_issue: @issue_b)

        get api_v1_team_issue_path(@team, @issue_a), headers: @headers

        json = JSON.parse(response.body)
        assert_equal 1, json['blocked_issues'].length
        assert_equal @issue_b.id, json['blocked_issues'].first['id']
        assert_equal 0, json['blocking_issues'].length
      end

      # Issue show exposes the dependency record id so it can be removed
      test 'issue show includes dependency_id on dependency entries' do
        dep = IssueDependency.create!(blocking_issue: @issue_a, blocked_issue: @issue_b)

        get api_v1_team_issue_path(@team, @issue_a), headers: @headers

        json = JSON.parse(response.body)
        assert_equal dep.id, json['blocked_issues'].first['dependency_id']
      end

      %w[relates duplicates duplicated_by].each do |direction|
        test "creates #{direction} dependency" do
          post api_v1_team_issue_issue_dependencies_path(@team, @issue_a),
               params: { target_issue_id: @issue_b.id, direction: direction }.to_json,
               headers: @headers

          assert_response :created
          json = JSON.parse(response.body)
          assert_equal direction, json['direction']
          assert_equal IssueDependency.last.kind, json['kind']
        end
      end

      test 'missing direction creates a blocking dependency' do
        post api_v1_team_issue_issue_dependencies_path(@team, @issue_a),
             params: { target_issue_id: @issue_b.id }.to_json,
             headers: @headers

        assert_response :created
        json = JSON.parse(response.body)
        assert_equal 'blocking', json['direction']
        assert_equal 'blocks', json['kind']
        assert_equal @issue_a.id, json['blocking_issue']['id']
      end

      test 'index lists every kind with kind on each row' do
        issue_c = @team.issues.create!(title: 'Issue C', lane: @backlog, creator: @user)
        IssueDependency.create!(blocking_issue: @issue_a, blocked_issue: @issue_b)
        IssueDependency.create!(blocking_issue: issue_c, blocked_issue: @issue_a, kind: :duplicates)

        get api_v1_team_issue_issue_dependencies_path(@team, @issue_a), headers: @headers

        json = JSON.parse(response.body)
        assert_equal([%w[blocks blocking], %w[duplicates duplicated_by]],
                     json.map { |row| [row['kind'], row['direction']] })
      end

      test 'returns 422 on a cycle' do
        issue_c = @team.issues.create!(title: 'Issue C', lane: @backlog, creator: @user)
        IssueDependency.create!(blocking_issue: @issue_a, blocked_issue: @issue_b)
        IssueDependency.create!(blocking_issue: @issue_b, blocked_issue: issue_c)

        post api_v1_team_issue_issue_dependencies_path(@team, issue_c),
             params: { target_issue_id: @issue_a.id, direction: 'blocking' }.to_json,
             headers: @headers

        assert_response :unprocessable_entity
        assert_includes JSON.parse(response.body)['errors'], 'Would create a circular dependency'
      end

      test 'destroys a relates dependency' do
        dep = IssueDependency.create!(blocking_issue: @issue_a, blocked_issue: @issue_b, kind: :relates)

        assert_difference 'IssueDependency.count', -1 do
          delete api_v1_team_issue_issue_dependency_path(@team, @issue_b, dep), headers: @headers
        end
        assert_response :success
      end

      test 'issue show includes related issues and duplicates' do
        issue_c = @team.issues.create!(title: 'Issue C', lane: @backlog, creator: @user)
        related = IssueDependency.create!(blocking_issue: @issue_b, blocked_issue: @issue_a, kind: :relates)
        IssueDependency.create!(blocking_issue: @issue_a, blocked_issue: issue_c, kind: :duplicates)

        get api_v1_team_issue_path(@team, @issue_a), headers: @headers

        json = JSON.parse(response.body)
        assert_equal [{ 'id' => @issue_b.id, 'identifier' => @issue_b.identifier, 'title' => 'Issue B',
                        'accessible' => true, 'dependency_id' => related.id, 'direction' => 'relates' }],
                     json['related_issues']
        assert_equal([[issue_c.id, 'duplicates']], json['duplicates'].map { |d| [d['id'], d['direction']] })
        assert_empty json['blocking_issues']
        assert_empty json['blocked_issues']
      end

      test 'B-scoped token lists dependencies of a cross-team issue' do
        get api_v1_team_issue_issue_dependencies_path(@xt_team_b, @xt_issue), headers: @xt_bob_headers
        assert_response :success
        get api_v1_team_issue_issue_dependencies_path(@xt_team_a, @xt_issue), headers: @xt_bob_headers
        assert_response :not_found
        get api_v1_team_issue_issue_dependencies_path(@xt_team_b, @xt_other), headers: @xt_bob_headers
        assert_response :not_found
        xt_remove_from_project_b
        get api_v1_team_issue_issue_dependencies_path(@xt_team_b, @xt_issue), headers: @xt_bob_headers
        assert_response :not_found
      end
    end
  end
end
