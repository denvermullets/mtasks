require 'test_helper'

class IssueTest < ActiveSupport::TestCase
  setup do
    @user = User.create!(name: 'Test User', email: 'issue_model@example.com', password: 'password')
    @workspace = Workspace.create!(name: 'Test Workspace', owner: @user)
    @team = @workspace.teams.create!(name: 'Test Team', identifier: 'IST')
    @team.team_memberships.create!(user: @user)
    @backlog = @team.lanes.create!(name: 'Backlog', position: 0, category: 'backlog')
    @done = @team.lanes.create!(name: 'Done', position: 1, category: 'completed')
  end

  test 'title is required' do
    issue = @team.issues.new(title: '', lane: @backlog, creator: @user)
    assert_not issue.valid?
  end

  test 'assigns team_number on create' do
    issue = @team.issues.create!(title: 'First', lane: @backlog, creator: @user)
    assert_not_nil issue.team_number
  end

  test 'identifier combines team identifier and number' do
    issue = @team.issues.create!(title: 'Test', lane: @backlog, creator: @user)
    assert_equal "IST-#{issue.team_number}", issue.identifier
  end

  # Blocking relationships
  test 'blocked_issues returns issues this one blocks' do
    issue_a = @team.issues.create!(title: 'A', lane: @backlog, creator: @user)
    issue_b = @team.issues.create!(title: 'B', lane: @backlog, creator: @user)
    IssueDependency.create!(blocking_issue: issue_a, blocked_issue: issue_b)

    assert_includes issue_a.blocked_issues, issue_b
  end

  test 'blocking_issues returns issues that block this one' do
    issue_a = @team.issues.create!(title: 'A', lane: @backlog, creator: @user)
    issue_b = @team.issues.create!(title: 'B', lane: @backlog, creator: @user)
    IssueDependency.create!(blocking_issue: issue_a, blocked_issue: issue_b)

    assert_includes issue_b.blocking_issues, issue_a
  end

  test 'remove_blocking_dependencies! removes blocking deps when completed' do
    issue_a = @team.issues.create!(title: 'A', lane: @backlog, creator: @user)
    issue_b = @team.issues.create!(title: 'B', lane: @backlog, creator: @user)
    IssueDependency.create!(blocking_issue: issue_a, blocked_issue: issue_b)

    issue_a.update!(completed_at: Time.current)
    issue_a.remove_blocking_dependencies!
    assert_equal 0, issue_a.reload.blocking_dependencies.count
  end

  test 'remove_blocking_dependencies! does not remove blocked_by dependencies' do
    issue_a = @team.issues.create!(title: 'A', lane: @backlog, creator: @user)
    issue_b = @team.issues.create!(title: 'B', lane: @backlog, creator: @user)
    IssueDependency.create!(blocking_issue: issue_b, blocked_issue: issue_a)

    issue_a.update!(completed_at: Time.current)
    issue_a.remove_blocking_dependencies!
    assert_equal 1, issue_a.reload.blocked_dependencies.count
  end

  # Project association
  test 'can belong to a project' do
    project = @team.projects.create!(name: 'My Project')
    issue = @team.issues.create!(title: 'Test', lane: @backlog, creator: @user, project: project)

    assert_equal project, issue.project
    assert_includes project.issues, issue
  end

  # Scopes
  test 'not_archived excludes archived issues' do
    issue = @team.issues.create!(title: 'Archived', lane: @backlog, creator: @user, archived_at: Time.current)
    assert_not_includes @team.issues.not_archived, issue
  end

  test 'not_completed excludes completed issues' do
    issue = @team.issues.create!(title: 'Completed', lane: @backlog, creator: @user, completed_at: Time.current)
    assert_not_includes @team.issues.not_completed, issue
  end

  test 'apply_lane_timestamps! sets canceled_at when moving to a Cancelled lane' do
    cancelled = @team.lanes.create!(name: 'Cancelled', position: 2, category: 'canceled')
    issue = @team.issues.create!(title: 'A', lane: @backlog, creator: @user)

    issue.lane_id = cancelled.id
    issue.apply_lane_timestamps!

    assert_not_nil issue.canceled_at
    assert_nil issue.completed_at
  end

  test 'apply_lane_timestamps! follows the category, not the lane name' do
    preview = @team.lanes.create!(name: 'Preview', position: 2, category: 'completed')
    issue = @team.issues.create!(title: 'A', lane: @backlog, creator: @user)

    issue.lane_id = preview.id
    issue.apply_lane_timestamps!

    assert_not_nil issue.completed_at
  end

  test 'apply_lane_timestamps! keeps completed_at when moving between completed lanes' do
    verified = @team.lanes.create!(name: 'QA Verified', position: 2, category: 'completed')
    completed_at = 2.days.ago.change(usec: 0)
    issue = @team.issues.create!(title: 'A', lane: verified, creator: @user, completed_at: completed_at)

    issue.lane_id = @done.id
    issue.apply_lane_timestamps!

    assert_equal completed_at, issue.completed_at
  end

  test 'apply_lane_timestamps! sets started_at once and keeps it across started lanes' do
    doing = @team.lanes.create!(name: 'In Progress', position: 2, category: 'started')
    qa = @team.lanes.create!(name: 'Deployed QA', position: 3, category: 'started')
    issue = @team.issues.create!(title: 'A', lane: @backlog, creator: @user)

    issue.lane_id = doing.id
    issue.apply_lane_timestamps!
    issue.save!
    started_at = issue.started_at

    issue.lane_id = qa.id
    issue.apply_lane_timestamps!

    assert_not_nil started_at
    assert_equal started_at, issue.started_at
  end

  test 'apply_lane_timestamps! sets started_at when finishing straight from backlog' do
    issue = @team.issues.create!(title: 'A', lane: @backlog, creator: @user)

    issue.lane_id = @done.id
    issue.apply_lane_timestamps!

    assert_not_nil issue.started_at
    assert_equal issue.completed_at, issue.started_at
  end

  test 'apply_lane_timestamps! leaves started_at empty when cancelling from backlog' do
    cancelled = @team.lanes.create!(name: 'Cancelled', position: 2, category: 'canceled')
    issue = @team.issues.create!(title: 'A', lane: @backlog, creator: @user)

    issue.lane_id = cancelled.id
    issue.apply_lane_timestamps!

    assert_not_nil issue.canceled_at
    assert_nil issue.started_at
  end

  test 'apply_lane_timestamps! clears canceled_at when moving away from a Cancelled lane' do
    cancelled = @team.lanes.create!(name: 'Cancelled', position: 2, category: 'canceled')
    issue = @team.issues.create!(
      title: 'A', lane: cancelled, creator: @user, canceled_at: 1.day.ago
    )

    issue.lane_id = @backlog.id
    issue.apply_lane_timestamps!

    assert_nil issue.canceled_at
  end

  test 'matching_search finds an issue by its identifier, case insensitively' do
    issue = @team.issues.create!(title: 'Searchable', lane: @backlog, creator: @user)

    assert_equal [issue], @team.issues.matching_search(issue.identifier).to_a
    assert_equal [issue], @team.issues.matching_search(issue.identifier.downcase).to_a
  end

  test 'matching_search finds an issue by a bare team number' do
    issue = @team.issues.create!(title: 'Searchable', lane: @backlog, creator: @user)

    assert_equal [issue], @team.issues.matching_search(issue.team_number.to_s).to_a
  end

  test 'matching_search ignores an identifier whose prefix belongs to another team' do
    issue = @team.issues.create!(title: 'Searchable', lane: @backlog, creator: @user)

    assert_empty @team.issues.matching_search("ZZZ-#{issue.team_number}").to_a
  end

  test 'matching_search falls back to title, and to description only when asked' do
    issue = @team.issues.create!(
      title: 'Unique Title', description: 'Unique Body', lane: @backlog, creator: @user
    )

    assert_equal [issue], @team.issues.matching_search('unique tit').to_a
    assert_empty @team.issues.matching_search('unique bod').to_a
    assert_equal [issue], @team.issues.matching_search('unique bod', include_description: true).to_a
  end

  test 'matching_search returns the full scope for a blank term' do
    @team.issues.create!(title: 'A', lane: @backlog, creator: @user)

    assert_equal @team.issues.count, @team.issues.matching_search('  ').count
  end

  # Dashboard scopes
  test 'unresolved excludes archived, completed and canceled issues' do
    open_issue = @team.issues.create!(title: 'Open', lane: @backlog, creator: @user)
    archived = @team.issues.create!(title: 'Archived', lane: @backlog, creator: @user)
    completed = @team.issues.create!(title: 'Completed', lane: @backlog, creator: @user)
    canceled = @team.issues.create!(title: 'Canceled', lane: @backlog, creator: @user)
    archived.update_columns(archived_at: Time.current)
    completed.update_columns(completed_at: Time.current)
    canceled.update_columns(canceled_at: Time.current)

    assert_equal [open_issue], @team.issues.unresolved.to_a
  end

  test 'due_on_or_before includes past and same-day dates and excludes nil and later dates' do
    today = Date.new(2026, 9, 23)
    overdue = @team.issues.create!(title: 'Overdue', lane: @backlog, creator: @user, due_date: today - 3)
    due_today = @team.issues.create!(title: 'Today', lane: @backlog, creator: @user, due_date: today)
    @team.issues.create!(title: 'Tomorrow', lane: @backlog, creator: @user, due_date: today + 1)
    @team.issues.create!(title: 'No date', lane: @backlog, creator: @user)

    assert_equal [overdue, due_today].sort_by(&:id), @team.issues.due_on_or_before(today).order(:id).to_a
  end

  test 'due_between includes both ends of the range' do
    from = Date.new(2026, 9, 23)
    to = from + 7
    first = @team.issues.create!(title: 'First', lane: @backlog, creator: @user, due_date: from)
    last = @team.issues.create!(title: 'Last', lane: @backlog, creator: @user, due_date: to)
    @team.issues.create!(title: 'Before', lane: @backlog, creator: @user, due_date: from - 1)
    @team.issues.create!(title: 'After', lane: @backlog, creator: @user, due_date: to + 1)
    @team.issues.create!(title: 'No date', lane: @backlog, creator: @user)

    assert_equal [first, last], @team.issues.due_between(from, to).order(:id).to_a
  end

  test 'hot returns only urgent and high priority issues' do
    urgent = @team.issues.create!(title: 'Urgent', lane: @backlog, creator: @user, priority: :urgent)
    high = @team.issues.create!(title: 'High', lane: @backlog, creator: @user, priority: :high)
    @team.issues.create!(title: 'Medium', lane: @backlog, creator: @user, priority: :medium)
    @team.issues.create!(title: 'Low', lane: @backlog, creator: @user, priority: :low)
    @team.issues.create!(title: 'None', lane: @backlog, creator: @user, priority: :no_priority)

    assert_equal [urgent, high], @team.issues.hot.order(:id).to_a
  end

  test 'sub-issues can nest to any depth' do
    root = @team.issues.create!(title: 'Root', lane: @backlog, creator: @user)
    child = @team.issues.create!(title: 'Child', lane: @backlog, creator: @user, parent_issue: root)
    grandchild = @team.issues.create!(title: 'Grandchild', lane: @backlog, creator: @user, parent_issue: child)
    great = @team.issues.new(title: 'Great', lane: @backlog, creator: @user, parent_issue: grandchild)

    assert great.valid?
  end

  test 'an issue cannot be its own parent' do
    issue = @team.issues.create!(title: 'Solo', lane: @backlog, creator: @user)
    issue.parent_issue_id = issue.id

    assert_not issue.valid?
    assert_includes issue.errors[:parent_issue], 'cannot be the issue itself'
  end

  test 'parent issue must be in the same team' do
    other_team = @workspace.teams.create!(name: 'Other', identifier: 'OTH')
    other_lane = other_team.lanes.create!(name: 'Backlog', position: 0)
    other_parent = other_team.issues.create!(title: 'Other', lane: other_lane, creator: @user)
    issue = @team.issues.new(title: 'Child', lane: @backlog, creator: @user, parent_issue: other_parent)

    assert_not issue.valid?
    assert_includes issue.errors[:parent_issue], 'must be in the same team'
  end

  test 'parenting an issue under its own descendant is rejected' do
    root = @team.issues.create!(title: 'Root', lane: @backlog, creator: @user)
    child = @team.issues.create!(title: 'Child', lane: @backlog, creator: @user, parent_issue: root)
    grandchild = @team.issues.create!(title: 'Grandchild', lane: @backlog, creator: @user, parent_issue: child)
    root.parent_issue = grandchild

    assert_not root.valid?
    assert_includes root.errors[:parent_issue], 'would create a circular sub-issue chain'
  end

  test 'parent validation is skipped when the parent does not change' do
    root = @team.issues.create!(title: 'Root', lane: @backlog, creator: @user)
    child = @team.issues.create!(title: 'Child', lane: @backlog, creator: @user, parent_issue: root)

    assert child.update(title: 'Renamed')
  end

  test 'opening_team prefers the home team, then the project team, then nil' do
    project_team = @workspace.teams.create!(name: 'Project Team', identifier: 'IPT')
    issue = @team.issues.create!(title: 'Cross', lane: @backlog, creator: @user,
                                 project: project_team.projects.create!(name: 'P'))

    assert_equal @team, issue.opening_team([@team.id, project_team.id])
    assert_equal project_team, issue.opening_team([project_team.id])
    assert_nil issue.opening_team([])
    assert_equal project_team, issue.project_team
  end
end
