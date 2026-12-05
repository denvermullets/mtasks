require 'test_helper'

class TeamDeletedFeedTest < ActiveSupport::TestCase
  setup do
    @user = User.create!(name: 'Feed User', email: 'feed_svc@example.com', password: 'password')
    @workspace = Workspace.create!(name: 'WS', owner: @user)
    @b = @workspace.teams.create!(name: 'B', identifier: 'FSB')
    @a = @workspace.teams.create!(name: 'A', identifier: 'FSA')
    @a_lane = @a.lanes.create!(name: 'Backlog', position: 0)
    @project = @b.projects.create!(name: 'BP')
  end

  def pairs(team)
    TeamDeletedFeed.new(team).entries.map { |e| [e[:record_type], e[:record_id]] }
  end

  test 'includes issue and comment tombstones for issues that sat in the team project' do
    issue = @a.issues.create!(title: 'X', lane: @a_lane, creator: @user, project: @project)
    comment = issue.comments.create!(body: 'hi', user: @user)
    issue.destroy!

    assert_includes pairs(@b), ['Issue', issue.id]
    assert_includes pairs(@b), ['Comment', comment.id]
    assert_includes pairs(@a), ['Issue', issue.id]
  end

  test 'includes a comment deleted on a live cross-team issue' do
    issue = @a.issues.create!(title: 'X', lane: @a_lane, creator: @user, project: @project)
    comment = issue.comments.create!(body: 'hi', user: @user)
    comment.destroy!

    assert_equal [['Comment', comment.id]], pairs(@b)
  end

  test 'includes an issue whose project was deleted in the same cascade as the issue version' do
    issue = @a.issues.create!(title: 'X', lane: @a_lane, creator: @user, project: @project)
    issue.destroy!
    @project.destroy!

    assert_includes pairs(@b), ['Issue', issue.id]
    assert_includes pairs(@b), ['Project', @project.id]
  end

  test 'excludes issues that never sat in the team project' do
    issue = @a.issues.create!(title: 'X', lane: @a_lane, creator: @user)
    issue.comments.create!(body: 'hi', user: @user)
    issue.destroy!

    assert_empty pairs(@b)
  end
end
