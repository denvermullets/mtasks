# issue[team_id] on the API's issue writes. On create it names the team the issue is made in,
# instead of the URL's; on update it moves the issue there first (as #move does, see
# IssueTeamMover) so the other fields are checked against and applied in that team. Expects
# Api::V1::IssuesController's @issue, accessible_teams and render helpers.
module ApiIssueTeamSwitching
  extend ActiveSupport::Concern

  included do
    before_action :use_requested_team, only: %i[create]
  end

  private

  def requested_team_id
    params.dig(:issue, :team_id).presence&.to_s
  end

  def use_requested_team
    return if requested_team_id.nil? || requested_team_id == current_team.id.to_s

    @current_team = accessible_teams.find_by(id: requested_team_id)
    render_not_found('Team not found or access denied') unless @current_team
  end

  # True when there is nothing to move or the move succeeded; otherwise renders why and is false.
  def move_to_requested_team?
    return true if requested_team_id.nil? || requested_team_id == @issue.team_id.to_s

    target_team = requested_move_target
    return false unless target_team

    mover = IssueTeamMover.call(issue: @issue, target_team: target_team, user: current_user)
    return @moved = true if mover.success?

    render_validation_message(mover.error || 'Could not move issue.')
    false
  end

  # The team to move to, or nil after rendering the refusal: moves need home-team membership and a
  # team the token can reach.
  def requested_move_target
    require_home_team_member!
    return if performed?

    target_team = accessible_teams.find_by(id: requested_team_id)
    render_not_found('Team not found or access denied') unless target_team
    target_team
  end

  # Applies the update in the issue's (possibly just changed) team. Renders why and is false
  # when a reference is foreign or the save fails.
  def apply_update?
    foreign = foreign_team_references(issue_params)
    if foreign.any?
      render_foreign_team_references(foreign)
      return false
    end

    @issue.assign_attributes_touching_labels(issue_params)
    @issue.apply_lane_timestamps!
    IssueAssigneeDrop.call(@issue)
    return true if @issue.save

    render_validation_errors(@issue)
    false
  end
end
