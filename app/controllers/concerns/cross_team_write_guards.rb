# What an API caller may write to an issue reached through a project's team (a cross-team issue).
# The home team owns lanes, labels, parent, deletion and moves; a project-team-only actor edits
# the rest and may only clear the issue's project. Expects @issue and current_team, and
# Api::V1::BaseController's team_reference_scopes / foreign_team_references.
module CrossTeamWriteGuards
  extend ActiveSupport::Concern

  private

  # Delete, team moves and dependency writes belong to the issue's home team.
  def require_home_team_member!
    return if @issue.home_team_member?(current_user)

    render json: { error: 'Forbidden', message: "Only members of the issue's team can do that" },
           status: :forbidden
  end

  # Updates check lanes and labels against the issue's home team, and the assignee against home
  # team plus the project's team. Creates have no issue yet, so they use the base rules.
  def team_reference_scopes
    return super unless @issue&.persisted?

    home = @issue.team
    team_ids = [home.id, @issue.project_team&.id].compact
    super.merge(
      'lane_id' => home.lanes, 'label_ids' => home.labels, 'parent_issue_id' => home.issues,
      'assignee_id' => User.where(id: TeamMembership.where(team_id: team_ids).select(:user_id))
    )
  end

  # A project-team-only actor may clear the project or keep it, but not pick another one or
  # move the issue under a different parent.
  def foreign_team_references(attrs)
    keys = super
    return keys if @issue.nil? || @issue.home_team_member?(current_user)

    keys | restricted_keys(attrs)
  end

  def restricted_keys(attrs)
    { 'project_id' => @issue.project_id, 'parent_issue_id' => @issue.parent_issue_id }.filter_map do |key, current|
      value = attrs[key].presence
      key unless value.nil? || value.to_i == current
    end
  end
end
