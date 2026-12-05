# Checks on the project and parent a web issue form posts. Only members of the issue's own team may
# change its parent or pick a project; a project-team-only member may merely clear the project.
module IssueRelationGuards
  extend ActiveSupport::Concern

  private

  # Collections are already loaded by `create`, which needs them to check the references.
  def render_invalid_new
    @team = current_team
    @return_to = navigation_return_path
    render_invalid_form(:new)
  end

  # A form post re-renders its template; a request limited to turbo_stream (the template has no
  # such format) gets the errors as an alert in the flash container instead. Either way it is a 422.
  def render_invalid_form(template)
    if request.formats.include?(Mime[:html])
      render template, status: :unprocessable_entity
    else
      render turbo_stream: turbo_stream.append(
        'flash_messages', partial: 'shared/flash',
                          locals: { message: @issue.errors.full_messages.to_sentence, type: 'alert' }
      ), status: :unprocessable_entity
    end
  end

  # A new issue's lane, labels and assignee come from its home team (the current team) plus the
  # chosen project's team, and its project and parent must be ones the user can use. Every problem
  # is recorded so the form shows them all.
  def create_references_valid?
    @issue.errors.add(:project_id, 'is not a project you can use') unless create_project_allowed?
    @issue.errors.add(:parent_issue_id, 'is not an issue you can use as a parent') unless create_parent_allowed?
    form_references_valid?(@issue, issue_params)
  end

  def create_parent_allowed?
    parent_id = issue_params[:parent_issue_id].presence
    parent_id.nil? || current_team.issues.exists?(id: parent_id)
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
