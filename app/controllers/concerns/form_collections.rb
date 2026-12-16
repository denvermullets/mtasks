module FormCollections
  extend ActiveSupport::Concern

  FORM_REFERENCE_MESSAGES = {
    'lane_id' => "isn't a lane of the issue's team",
    'label_ids' => 'include a label from another team',
    'assignee_id' => "isn't on the issue's teams"
  }.freeze

  private

  # Lanes and labels belong to the issue's home team, which differs from current_team when a
  # project-team member edits a cross-team issue. Without a persisted @issue (new/create) the
  # current team is the home team. A form switching the issue to another team sets @form_team, which
  # then stands in as the home team.
  def load_form_collections
    home_team = form_home_team
    @lanes = home_team.lanes
    @team_members = assignable_users_for(@issue)
    @labels = home_team.labels
    @projects = (@form_team || current_team).projects.not_completed
    @visible_properties = UserPreference.for_user_and_team(Current.user, current_team).visible_properties_array
  end

  def form_home_team
    return @form_team if @form_team

    @issue&.persisted? ? @issue.team : current_team
  end

  # Home team members plus the project's team members, the same for every editor.
  def assignable_users_for(issue)
    home_team = form_home_team
    team_ids = [home_team.id, issue&.project_team&.id].compact.uniq
    User.where(id: TeamMembership.where(team_id: team_ids).select(:user_id))
  end

  # Lane and labels must come from the home team, the assignee from home team plus project's team.
  # Checked against raw params because assigning label_ids on a persisted issue writes join rows at once.
  def form_references_valid?(issue, attrs)
    invalid = IssueReferenceCheck.new(home_team: form_home_team, project_team: issue.project_team).invalid_keys(attrs)
    invalid.each { |key| issue.errors.add(key.to_sym, FORM_REFERENCE_MESSAGES.fetch(key)) }
    issue.errors.empty?
  end
end
