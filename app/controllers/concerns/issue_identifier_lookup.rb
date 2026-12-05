# Resolves an issue identifier (TEAM-12) for the API, through the caller's accessible teams.
module IssueIdentifierLookup
  extend ActiveSupport::Concern

  private

  # Direct hit through an accessible team first; otherwise a cross-team issue resolves through
  # the accessible team that owns its project. Returns [issue, team] or nil.
  def resolve_identifier(team_identifier, number)
    team = accessible_teams.find_by(identifier: team_identifier)
    return [team.issues.find_by(team_number: number), team] if team

    issue = Issue.joins(:team, :project).where(teams: { identifier: team_identifier }, team_number: number)
                 .find_by(projects: { team_id: accessible_teams.select(:id) })
    [issue, issue&.project_team]
  end
end
