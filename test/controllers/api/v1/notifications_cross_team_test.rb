require 'test_helper'

module Api
  module V1
    class NotificationsCrossTeamTest < ActionDispatch::IntegrationTest
      setup do
        setup_cross_team_api
        @xt_issue.update!(assignee: @xt_bob)
        @notification = @xt_bob.notifications.create!(actor: @xt_alice, issue: @xt_issue, action: 'assigned',
                                                      message: 'assigned you')
      end

      def body
        JSON.parse(response.body)
      end

      test 'list and unread_count include notifications for issues in the token team projects' do
        get '/api/v1/notifications', headers: @xt_bob_headers
        assert_equal [@notification.id], body['notifications'].pluck('id')
        assert_equal 1, body['meta']['unread_count']

        get '/api/v1/notifications/unread_count', headers: @xt_bob_headers
        assert_equal 1, body['unread_count']
      end

      test 'read_all scoped to the project team marks them read' do
        patch "/api/v1/notifications/read_all?team_id=#{@xt_team_b.id}", headers: @xt_bob_headers
        assert_response :success
        assert_equal 1, body['marked']
        assert_not_nil @notification.reload.read_at
      end

      test 'notifications disappear once the issue leaves the project' do
        xt_remove_from_project_b
        get '/api/v1/notifications', headers: @xt_bob_headers
        assert_empty body['notifications']
        get '/api/v1/notifications/unread_count', headers: @xt_bob_headers
        assert_equal 0, body['unread_count']
        patch "/api/v1/notifications/read_all?team_id=#{@xt_team_b.id}", headers: @xt_bob_headers
        assert_equal 0, body['marked']
        assert_nil @notification.reload.read_at
      end
    end
  end
end
