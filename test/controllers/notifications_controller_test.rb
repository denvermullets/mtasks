require 'test_helper'

class NotificationsControllerTest < ActionDispatch::IntegrationTest
  setup do
    @user = User.create!(name: 'Drawer User', email: 'drawer_user@example.com', password: 'password')
    @actor = User.create!(name: 'Ryan', email: 'drawer_actor@example.com', password: 'password')
    workspace = Workspace.create!(name: 'Drawer WS', owner: @user)
    @team = workspace.teams.create!(name: 'Drawer Team', identifier: 'DRW')
    @team.team_memberships.create!(user: @user)
    lane = @team.lanes.create!(name: 'Backlog', position: 0)
    @issue = @team.issues.create!(title: 'Thing', lane: lane, creator: @actor)
    sign_in_as(@user)
  end

  test 'drawer renders an individual issue_created notification linking to the issue' do
    @user.notifications.create!(actor: @actor, issue: @issue, action: 'issue_created',
                                message: "Ryan created #{@issue.identifier}")

    get notifications_path(format: :turbo_stream)

    assert_response :success
    assert_includes response.body, "Ryan created #{@issue.identifier}"
    assert_includes response.body, %(href="#{team_issue_path(@team, @issue)}")
  end

  test 'drawer renders an issues_created rollup linking to the team issue list' do
    @user.notifications.create!(actor: @actor, issue: @issue, action: 'issues_created', group_count: 3,
                                message: 'Ryan created 3 issues in Drawer Team')

    get notifications_path(format: :turbo_stream)

    assert_response :success
    assert_includes response.body, 'Ryan created 3 issues in Drawer Team'
    assert_includes response.body, %(href="#{team_issues_path(@team)}")
    assert_not_includes response.body, %(href="#{team_issue_path(@team, @issue)}")
    assert_includes response.body, 'cursor-pointer'
  end
end
