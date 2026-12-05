# What a user's team memberships open up: the team ids they belong to and the projects they may use.
module TeamAccess
  extend ActiveSupport::Concern

  # Ids of every team the user belongs to, loaded once per instance (a request's Current.user).
  def member_team_ids
    @member_team_ids ||= teams.pluck(:id)
  end

  # Projects this user may put an issue into: projects on any non-archived team they belong to.
  def eligible_projects
    Project.on_teams(teams.not_archived)
  end
end
