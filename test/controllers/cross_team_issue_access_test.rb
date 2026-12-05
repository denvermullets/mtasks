require 'test_helper'

# A-123 lives on team A but sits in a project owned by team B. Bob (B only) reaches it at his own
# team's URL; Alice (A only) keeps the home-team URL. Bob has no other access to A.
class CrossTeamIssueAccessTest < ActionDispatch::IntegrationTest
  setup do
    @alice = User.create!(name: 'Alice', email: 'xt_alice@example.com', password: 'password')
    @bob = User.create!(name: 'Bob', email: 'xt_bob@example.com', password: 'password')
    @team_a = Workspace.create!(name: 'XT WS A', owner: @alice).teams.create!(name: 'Team A', identifier: 'XTA')
    @team_b = Workspace.create!(name: 'XT WS B', owner: @bob).teams.create!(name: 'Team B', identifier: 'XTB')
    @team_a.team_memberships.create!(user: @alice)
    @team_b.team_memberships.create!(user: @bob)
    @lane_a = @team_a.lanes.create!(name: 'Backlog', position: 0)
    @team_b.lanes.create!(name: 'Backlog', position: 0)
    @project_b = @team_b.projects.create!(name: 'B project')
    @issue = @team_a.issues.create!(title: 'Cross-team', lane: @lane_a, creator: @alice, project: @project_b)
    @other = @team_a.issues.create!(title: 'Plain A issue', lane: @lane_a, creator: @alice)
  end

  test 'project-team member opens the issue at their own team URL' do
    sign_in_as(@bob)
    get team_issue_path(@team_b, @issue)
    assert_response :success
    assert_includes response.body, "#{@team_a.identifier}-#{@issue.team_number}"
  end

  test 'project-team member can open the card' do
    sign_in_as(@bob)
    get card_team_issue_path(@team_b, @issue)
    assert_response :success
  end

  test 'project-team member can comment at their own team URL' do
    sign_in_as(@bob)
    assert_difference -> { @issue.comments.count }, 1 do
      post team_issue_comments_path(@team_b, @issue), params: { comment: { body: 'From B' } }
    end
  end

  test 'project-team member can attach files via a comment' do
    sign_in_as(@bob)
    file = Rack::Test::UploadedFile.new(StringIO.new('hello'), 'text/plain', original_filename: 'note.txt')
    assert_difference -> { ActiveStorage::Attachment.count }, 1 do
      post team_issue_comments_path(@team_b, @issue), params: { comment: { body: 'With file', files: [file] } }
    end
  end

  test 'project-team member can open the dependency map' do
    sign_in_as(@bob)
    get team_issue_dependency_map_path(@team_b, @issue)
    assert_response :success
  end

  test 'issues outside the project are not found for a project-team member' do
    sign_in_as(@bob)
    get team_issue_path(@team_b, @other)
    assert_redirected_to root_path
    assert_no_difference 'Comment.count' do
      post team_issue_comments_path(@team_b, @other), params: { comment: { body: 'nope' } }
    end
  end

  test 'project-team member cannot use the home team URL' do
    sign_in_as(@bob)
    get team_issue_path(@team_a, @issue)
    assert_not_equal 200, response.status
  end

  test 'home-team member keeps full access at the home URL' do
    sign_in_as(@alice)
    get team_issue_path(@team_a, @issue)
    assert_response :success
  end

  test 'access ends once the issue leaves the project' do
    @issue.update!(project: nil)
    sign_in_as(@bob)
    get team_issue_path(@team_b, @issue)
    assert_redirected_to root_path
  end

  # JAIT-354: edit/update/destroy/comment must respect the issue's reachability.
  test 'project-team member can link a dependency between two issues they can reach' do
    second = @team_a.issues.create!(title: 'A in B', lane: @lane_a, creator: @alice, project: @project_b)
    sign_in_as(@bob)
    assert_difference 'IssueDependency.count', 1 do
      post team_issue_issue_dependencies_path(@team_b, second),
           params: { target_issue_id: @issue.id, direction: 'related' }
    end
  end

  test 'project-team member cannot reach the dependencies of a foreign issue' do
    sign_in_as(@bob)
    post team_issue_issue_dependencies_path(@team_b, @other),
         params: { target_issue_id: @issue.id, direction: 'related' }
    assert_response :not_found
  end

  test 'edit update destroy and comment on a foreign issue are rejected' do
    sign_in_as(@bob)
    get edit_team_issue_path(@team_b, @other)
    assert_redirected_to root_path
    patch team_issue_path(@team_b, @other), params: { issue: { title: 'hacked' } }
    assert_equal 'Plain A issue', @other.reload.title
    assert_no_difference 'Issue.count' do
      delete team_issue_path(@team_b, @other)
    end
    assert_no_difference 'Comment.count' do
      post team_issue_comments_path(@team_b, @other), params: { comment: { body: 'nope' } }
    end
  end
end
