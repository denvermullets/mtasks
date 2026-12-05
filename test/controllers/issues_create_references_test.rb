require 'test_helper'

# Forged lane / label / assignee / parent ids on the web create form, and how invalid form
# submissions answer a turbo_stream-only request.
class IssuesCreateReferencesTest < ActionDispatch::IntegrationTest
  setup do
    @alice = User.create!(name: 'Alice Create', email: 'cr_alice@example.com', password: 'password')
    @bob = User.create!(name: 'Bob Create', email: 'cr_bob@example.com', password: 'password')
    @team_a = Workspace.create!(name: 'CR WS A', owner: @alice).teams.create!(name: 'Team A', identifier: 'CRA')
    @team_b = Workspace.create!(name: 'CR WS B', owner: @bob).teams.create!(name: 'Team B', identifier: 'CRB')
    @team_a.team_memberships.create!(user: @alice)
    @team_b.team_memberships.create!(user: @bob)
    @lane_a = @team_a.lanes.create!(name: 'A Backlog', position: 0)
    @lane_b = @team_b.lanes.create!(name: 'B Backlog', position: 0)
    @label_a = @team_a.labels.create!(name: 'a-label', color: '#ff0000')
    @label_b = @team_b.labels.create!(name: 'b-label', color: '#00ff00')
    @issue_b = @team_b.issues.create!(title: 'B issue', lane: @lane_b, creator: @bob)
    @issue_a = @team_a.issues.create!(title: 'A issue', lane: @lane_a, creator: @alice)
    sign_in_as(@alice)
  end

  def create_with(attrs, options = {})
    post team_issues_path(@team_a, options), params: { issue: { title: 'Forged', lane_id: @lane_a.id }.merge(attrs) }
  end

  test 'a valid create still succeeds' do
    assert_difference -> { @team_a.issues.count }, 1 do
      create_with(label_ids: [@label_a.id], assignee_id: @alice.id, parent_issue_id: @issue_a.id)
    end
    assert_response :redirect
  end

  test 'create rejects a lane from another team' do
    assert_no_difference -> { Issue.count } do
      create_with(lane_id: @lane_b.id)
    end
    assert_response :unprocessable_entity
  end

  test 'create rejects a label from another team' do
    assert_no_difference -> { Issue.count } do
      create_with(label_ids: [@label_b.id])
    end
    assert_response :unprocessable_entity
  end

  test 'create rejects an assignee outside the issue teams' do
    assert_no_difference -> { Issue.count } do
      create_with(assignee_id: @bob.id)
    end
    assert_response :unprocessable_entity
  end

  test 'create rejects a parent from another team' do
    assert_no_difference -> { Issue.count } do
      create_with(parent_issue_id: @issue_b.id)
    end
    assert_response :unprocessable_entity
  end

  test 'create rejects a project the user cannot use' do
    project = @team_b.projects.create!(name: 'B project')
    assert_no_difference -> { Issue.count } do
      create_with(project_id: project.id)
    end
    assert_response :unprocessable_entity
  end

  test 'an invalid create answers a turbo_stream-only request with a 422 stream' do
    assert_no_difference -> { Issue.count } do
      create_with({ lane_id: @lane_b.id }, { format: :turbo_stream })
    end
    assert_response :unprocessable_entity
    assert_equal 'text/vnd.turbo-stream.html', response.media_type
    assert_includes response.body, 'flash_messages'
  end

  test 'an invalid update answers a turbo_stream-only request with a 422 stream' do
    patch team_issue_path(@team_a, @issue_a, format: :turbo_stream), params: { issue: { lane_id: @lane_b.id } }
    assert_response :unprocessable_entity
    assert_equal 'text/vnd.turbo-stream.html', response.media_type
    assert_includes response.body, 'flash_messages'
  end

  test 'an update that fails validation answers a turbo_stream-only request with a 422 stream' do
    patch team_issue_path(@team_a, @issue_a, format: :turbo_stream), params: { issue: { title: '' } }
    assert_response :unprocessable_entity
    assert_equal 'text/vnd.turbo-stream.html', response.media_type
  end

  test 'an invalid update still renders the edit form for an html request' do
    patch team_issue_path(@team_a, @issue_a), params: { issue: { lane_id: @lane_b.id } }
    assert_response :unprocessable_entity
    assert_equal 'text/html', response.media_type
  end
end
