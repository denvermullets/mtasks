# Checks on the project and parent a web issue form posts. Only members of the issue's own team may
# change its parent or pick a project; a project-team-only member may merely clear the project.
module IssueRelationGuards
  extend ActiveSupport::Concern

  private

  def render_invalid_new
    @issue.errors.add(:project_id, 'is not a project you can use') unless create_project_allowed?
    @team = current_team
    @return_to = navigation_return_path
    load_form_collections
    render :new, status: :unprocessable_entity
  end

  def require_home_team_member!
    return if @issue.home_team_member?(Current.user)

    redirect_to team_issue_path(current_team, @issue), alert: 'Only members of the issue\'s team can do that.'
  end

  # Project and parent changes are checked before anything is assigned. A project-team-only member
  # may only clear the project (take the issue out of their team's project); a home-team member
  # needs an eligible project and a parent from the issue's own team.
  def issue_params_refused?
    @issue.errors.add(:project_id, 'is not a project you can use') unless project_change_allowed?
    @issue.errors.add(:parent_issue_id, 'is not an issue you can use as a parent') unless parent_change_allowed?
    @issue.errors.any?
  end

  def create_project_allowed?
    project_id = issue_params[:project_id].presence
    project_id.nil? || Current.user.eligible_projects.exists?(id: project_id)
  end

  def project_change_allowed?
    return true unless issue_params.key?(:project_id)

    project_id = issue_params[:project_id].presence
    return true if project_id.nil? || project_id.to_i == @issue.project_id

    @issue.home_team_member?(Current.user) && Current.user.eligible_projects.exists?(id: project_id)
  end

  def parent_change_allowed?
    return true unless issue_params.key?(:parent_issue_id)

    parent_id = issue_params[:parent_issue_id].presence
    return true if parent_id.nil? || parent_id.to_i == @issue.parent_issue_id

    @issue.home_team_member?(Current.user) && @issue.team.issues.exists?(id: parent_id)
  end
end
