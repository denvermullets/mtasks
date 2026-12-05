# Clears an issue's assignee when the issue has left a project and the assignee can no longer reach
# it: not a member of the home team, nor of the team owning the project the issue ends up in.
#
# Call it on an issue whose attributes are already assigned but not yet saved, so the clear is
# persisted by the same save (no callback, no notification). Returns true when it dropped someone.
# Team moves can call it too once the issue's team and project are set.
class IssueAssigneeDrop < Service
  def initialize(issue)
    @issue = issue
  end

  def call
    return false unless @issue.assignee_id && @issue.project_id_was && @issue.project_id_changed?
    return false if reachable?

    @issue.assignee = nil
    true
  end

  private

  def reachable?
    team_ids = [@issue.team_id, @issue.project&.team_id].compact
    TeamMembership.exists?(user_id: @issue.assignee_id, team_id: team_ids)
  end
end
