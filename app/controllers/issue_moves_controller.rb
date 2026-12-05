# Relocates an issue to another team the current user belongs to. Lives in its
# own controller because a move renumbers the issue and remaps team-scoped
# associations (see IssueTeamMover) rather than being a normal issue update.
class IssueMovesController < ApplicationController
  before_action :require_team!
  before_action :set_issue
  before_action :require_home_team_member!

  def update
    target_team = user_teams.find_by(id: params[:target_team_id])
    unless target_team
      return redirect_to team_issue_path(issue.team, issue), alert: "You don't have access to that team."
    end

    finish_move(IssueTeamMover.call(issue: issue, target_team: target_team, user: Current.user), target_team)
  end

  private

  attr_reader :issue

  def finish_move(mover, target_team)
    if mover.success?
      track_feature('issue-transfer', 'move', entity: 'issue')
      redirect_to team_issue_path(target_team, issue), notice: "Issue moved to #{target_team.name}."
    else
      redirect_to team_issue_path(issue.team, issue), alert: mover.error || 'Could not move issue.'
    end
  end

  def set_issue
    @issue = current_team.reachable_issues.find(params[:issue_id])
  end

  def require_home_team_member!
    return if @issue.home_team_member?(Current.user)

    redirect_to team_issue_path(current_team, @issue), alert: "Only members of the issue's team can move it."
  end
end
