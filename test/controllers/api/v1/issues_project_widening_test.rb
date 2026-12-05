require 'test_helper'

module Api
  module V1
    class IssuesProjectWideningTest < ActionDispatch::IntegrationTest
      setup do
        setup_cross_team_api
        @xt_own = @xt_team_b.issues.create!(title: 'B own', lane: @xt_team_b.lanes.first, creator: @xt_bob,
                                            project: @xt_project_b, assignee: @xt_bob)
      end

      def ids_for(path)
        get path, headers: @xt_bob_headers
        assert_response :success
        JSON.parse(response.body).pluck('identifier')
      end

      test 'project_id lists own and cross-team issues in the project' do
        ids = ids_for("/api/v1/teams/#{@xt_team_b.id}/issues?project_id=#{@xt_project_b.id}")

        assert_includes ids, @xt_issue.identifier
        assert_includes ids, @xt_own.identifier
        row = JSON.parse(response.body).find { |r| r['id'] == @xt_issue.id }
        assert_equal @xt_team_a.id, row['team_id']
      end

      test 'updated_since with project_id includes the cross-team issue after it changes' do
        since = Time.current.iso8601(6)
        @xt_issue.update!(title: 'Changed')

        ids = ids_for("/api/v1/teams/#{@xt_team_b.id}/issues?project_id=#{@xt_project_b.id}&updated_since=#{since}")

        assert_includes ids, @xt_issue.identifier
      end

      test 'without project_id the list is team-only' do
        assert_not_includes ids_for("/api/v1/teams/#{@xt_team_b.id}/issues"), @xt_issue.identifier
      end

      test 'assignee_id only stays team-only' do
        ids = ids_for("/api/v1/teams/#{@xt_team_b.id}/issues?assignee_id=#{@xt_bob.id}")

        assert_not_includes ids, @xt_issue.identifier
        assert_includes ids, @xt_own.identifier
      end

      test 'another team project_id returns only that team issues' do
        alice_token = ApiToken.generate_for(@xt_alice, name: 'A', teams: [@xt_team_a])
        headers = { 'Authorization' => "Bearer #{alice_token.raw_token}", 'Content-Type' => 'application/json' }
        @xt_team_a.issues.create!(title: 'A in B', lane: @xt_lane_a, creator: @xt_alice, project: @xt_project_b)

        get "/api/v1/teams/#{@xt_team_a.id}/issues?project_id=#{@xt_project_b.id}", headers: headers

        assert_response :success
        rows = JSON.parse(response.body)
        assert_equal [@xt_team_a.id], rows.pluck('team_id').uniq
        assert_not_includes rows.pluck('id'), @xt_own.id
      end

      test 'keyset pagination works on the widened list' do
        url = "/api/v1/teams/#{@xt_team_b.id}/issues?project_id=#{@xt_project_b.id}&limit=1"
        get url, headers: @xt_bob_headers
        first = JSON.parse(response.body).pluck('id')
        after = response.headers['X-Next-After-Id']
        assert_predicate after, :present?

        get "#{url}&after_id=#{after}", headers: @xt_bob_headers
        assert_response :success
        second = JSON.parse(response.body).pluck('id')

        assert_equal [@xt_issue.id, @xt_own.id].sort, (first + second).sort
      end
    end
  end
end
