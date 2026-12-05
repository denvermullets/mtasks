require 'test_helper'

class IssueTeamMoverTest < ActiveSupport::TestCase
  setup do
    @user = User.create!(name: 'Mover', email: 'mover@example.com', password: 'password')
    @workspace = Workspace.create!(name: 'WS', owner: @user)

    @source = @workspace.teams.create!(name: 'Source', identifier: 'SRC')
    @source.team_memberships.create!(user: @user)
    @target = @workspace.teams.create!(name: 'Target', identifier: 'TGT')
    @target.team_memberships.create!(user: @user)

    @source_backlog = @source.lanes.find_by(name: 'Backlog')
    @project = @source.projects.create!(name: 'Source Project')
    @label = @source.labels.create!(name: 'bug', color: '#fff')

    @issue = @source.issues.create!(
      title: 'Movable', lane: @source_backlog, creator: @user,
      project: @project, assignee: @user
    )
    @issue.labels << @label
  end

  test 'renumbers from target team counter and changes identifier' do
    target_next = @target.issue_counter + 1

    assert IssueTeamMover.call(issue: @issue, target_team: @target, user: @user).success?

    @issue.reload
    assert_equal @target, @issue.team
    assert_equal target_next, @issue.team_number
    assert_equal "TGT-#{target_next}", @issue.identifier
  end

  test 'remaps lane by name and clears project and labels' do
    target_backlog = @target.lanes.find_by(name: 'Backlog')

    assert IssueTeamMover.call(issue: @issue, target_team: @target, user: @user).success?

    @issue.reload
    assert_equal target_backlog, @issue.lane
    assert_empty @issue.labels
  end

  test 'keeps a same-team project when the mover belongs to the project team' do
    assert IssueTeamMover.call(issue: @issue, target_team: @target, user: @user).success?

    assert_equal @project, @issue.reload.project
    assert_equal @target, @issue.team
  end

  test 'falls back to first lane when no name match exists' do
    @issue.update!(lane: @source.lanes.create!(name: 'Custom', position: 9))

    assert IssueTeamMover.call(issue: @issue, target_team: @target, user: @user).success?

    @issue.reload
    assert_equal @target.lanes.order(:position).first, @issue.lane
  end

  test 'keeps assignee when they are a member of the target team' do
    assert IssueTeamMover.call(issue: @issue, target_team: @target, user: @user).success?

    assert_equal @user, @issue.reload.assignee
  end

  test 'clears assignee when they are not a member of the target team' do
    other = User.create!(name: 'Other', email: 'other@example.com', password: 'password')
    @source.team_memberships.create!(user: other)
    @issue.update!(assignee: other, project: nil)

    assert IssueTeamMover.call(issue: @issue, target_team: @target, user: @user).success?

    assert_nil @issue.reload.assignee
  end

  test 'severs cross-team parent and child links' do
    parent = @source.issues.create!(title: 'Parent', lane: @source_backlog, creator: @user)
    child = @source.issues.create!(title: 'Child', lane: @source_backlog, creator: @user)
    @issue.update!(parent_issue: parent)
    child.update!(parent_issue: @issue)

    assert IssueTeamMover.call(issue: @issue, target_team: @target, user: @user).success?

    assert_nil @issue.reload.parent_issue
    assert_nil child.reload.parent_issue
  end

  test 'records a paper_trail activity describing the team move' do
    assert IssueTeamMover.call(issue: @issue, target_team: @target, user: @user).success?

    version = @issue.versions.last
    description = VersionDescriptionService.call(version)
    assert_includes description, 'moved from team'
    assert_includes description, 'Source'
    assert_includes description, 'Target'
    refute_includes description, 'changed status'
  end

  test 'fails when user does not belong to both teams' do
    stranger = User.create!(name: 'Stranger', email: 'stranger@example.com', password: 'password')

    mover = IssueTeamMover.call(issue: @issue, target_team: @target, user: stranger)

    assert_not mover.success?
    assert mover.error.present?
    assert_equal @source, @issue.reload.team
  end

  test 'fails when target team is the current team' do
    mover = IssueTeamMover.call(issue: @issue, target_team: @source, user: @user)

    assert_not mover.success?
    assert mover.error.present?
  end

  def cross_team_setup
    @carol = User.create!(name: 'Carol', email: 'carol@example.com', password: 'password')
    @team_b = @workspace.teams.create!(name: 'Bteam', identifier: 'BBB')
    @team_b.team_memberships.create!(user: @carol)
    @team_b.team_memberships.create!(user: @user)
    @team_c = @workspace.teams.create!(name: 'Cteam', identifier: 'CCC')
    @project_b = @team_b.projects.create!(name: 'B Project')
    @source.team_memberships.create!(user: @carol)
    @team_c.team_memberships.create!(user: @carol)
    @issue.update!(project: @project_b, assignee: nil)
  end

  test 'keeps a cross-team project when the mover belongs to the project team' do
    cross_team_setup

    assert IssueTeamMover.call(issue: @issue, target_team: @team_c, user: @carol).success?

    assert_equal @project_b, @issue.reload.project
    assert_equal @team_c, @issue.team
  end

  test 'clears a cross-team project when the mover is not in the project team' do
    cross_team_setup
    @team_b.team_memberships.find_by(user: @carol).destroy

    assert IssueTeamMover.call(issue: @issue, target_team: @team_c, user: @carol).success?

    assert_nil @issue.reload.project
  end

  test 'moving into the project team keeps the project and it stops being cross-team' do
    cross_team_setup

    assert IssueTeamMover.call(issue: @issue, target_team: @team_b, user: @user).success?

    @issue.reload
    assert_equal @project_b, @issue.project
    assert_equal @issue.team_id, @issue.project.team_id
  end

  test 'a clear is recorded in history authored by the mover and drops an assignee who loses access' do
    cross_team_setup
    @team_b.team_memberships.find_by(user: @carol).destroy
    dan = User.create!(name: 'Dan', email: 'dan@example.com', password: 'password')
    @team_b.team_memberships.create!(user: dan)
    @issue.update!(assignee: dan)

    mover = PaperTrail.request(whodunnit: @carol.id.to_s) do
      IssueTeamMover.call(issue: @issue, target_team: @team_c, user: @carol)
    end

    assert mover.success?
    version = @issue.reload.versions.last
    assert_equal @carol.id.to_s, version.whodunnit
    assert_includes VersionDescriptionService.call(version), 'removed from project'
    assert_nil @issue.assignee
  end

  test 'keeps an assignee who is only in the kept project team' do
    cross_team_setup
    dan = User.create!(name: 'Dan', email: 'dan@example.com', password: 'password')
    @team_b.team_memberships.create!(user: dan)
    @issue.update!(assignee: dan)

    assert IssueTeamMover.call(issue: @issue, target_team: @team_c, user: @carol).success?

    assert_equal dan, @issue.reload.assignee
  end

  test 'clears_project? is true only when the issue has a project the user is not a member of' do
    cross_team_setup
    @team_b.team_memberships.find_by(user: @carol).destroy

    assert IssueTeamMover.clears_project?(@issue, @carol)
    assert_not IssueTeamMover.clears_project?(@issue, @user)
    assert_not IssueTeamMover.clears_project?(
      @source.issues.create!(title: 'x', lane: @source_backlog, creator: @user), @carol
    )
  end
end
