# The issue form's team picker. On new/create it picks the team the issue is made in; on edit/update
# it picks a team the issue moves to on save (see IssueTeamMover). The form sends issue[team_id];
# its live switch asks edit for target_team_id's fields as turbo streams.
module IssueFormTeamSwitching
  extend ActiveSupport::Concern

  included do
    before_action :use_chosen_team, only: %i[create]
    before_action :set_form_team, only: %i[edit update]
  end

  private

  # Stands in for the URL's team so every check and collection of create uses the chosen one.
  def use_chosen_team
    team_id = params.dig(:issue, :team_id).presence
    return if team_id.nil? || team_id.to_s == current_team.id.to_s

    team = user_teams.find_by(id: team_id)
    return @current_team = team if team

    redirect_to new_team_issue_path(current_team), alert: "You don't have access to that team."
  end

  # A team other than the issue's own is the one it moves to on save; the form's lanes, labels and
  # members come from it. Moves need home-team membership, as on the sidebar.
  def set_form_team
    team_id = (params[:target_team_id] || params.dig(:issue, :team_id)).presence
    return if team_id.nil? || team_id.to_s == @issue.team_id.to_s

    team = user_teams.find_by(id: team_id)
    if team && @issue.home_team_member?(Current.user)
      @form_team = team
    else
      redirect_to team_issue_path(current_team, @issue), alert: "You can't move this issue to that team."
    end
  end

  # Moves the issue first when the form picked another team, then saves the rest of the form, all
  # or nothing. The move remaps the lane and clears the labels; the form's own picks, already
  # checked against the new team, are applied after it.
  def move_and_save?
    original_team = @issue.team
    original_number = @issue.team_number
    saved = Issue.transaction do
      move_to_form_team? || raise(ActiveRecord::Rollback)
      assign_update_attributes
      @issue.save || raise(ActiveRecord::Rollback)
    end
    unless saved
      restore_team(original_team, original_number)
      return false
    end

    track_feature('issue-transfer', 'move', entity: 'issue') if @form_team
    true
  end

  def move_to_form_team?
    return true unless @form_team

    mover = IssueTeamMover.call(issue: @issue, target_team: @form_team, user: Current.user)
    @issue.errors.add(:base, mover.error || 'Could not move issue.') unless mover.success?
    mover.success?
  end

  # The rolled-back move left the in-memory issue on the new team; the re-rendered form posts to the old one.
  def restore_team(team, team_number)
    @issue.assign_attributes(team: team, team_number: team_number)
  end

  # After a move the issue's old URL (and a return_to on the old team) no longer leads to it.
  def after_update_path
    return team_issue_path(@issue.team, @issue) if @form_team

    return_to_path || [@issue.team, @issue]
  end
end
