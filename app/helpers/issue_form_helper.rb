# What the new/edit issue form shows selected for a team's lane, assignee, project and labels.
module IssueFormHelper
  # On the issue's own team that is what the issue has; when the form switches a saved issue to
  # another team it previews what the move keeps (see IssueTeamMover).
  def issue_form_selection(issue, team:, lanes:, members:)
    if issue.persisted? && issue.team_id != team.id
      moved_form_selection(issue, lanes, members)
    else
      same_team_form_selection(issue, lanes)
    end
  end

  private

  def same_team_form_selection(issue, lanes)
    {
      lane: lanes.find { |lane| lane.id == issue.lane_id } || lanes.first,
      assignee: (issue.assignee if issue.persisted?),
      project: issue.project,
      labels: issue.persisted? ? issue.labels.to_a : []
    }
  end

  # The lane matched by name, an assignee who can still reach the issue, the project unless the
  # move clears it, and no labels.
  def moved_form_selection(issue, lanes, members)
    {
      lane: lanes.find { |lane| lane.name.casecmp?(issue.lane.name) } || lanes.first,
      assignee: (issue.assignee if members.include?(issue.assignee)),
      project: (issue.project unless IssueTeamMover.clears_project?(issue, Current.user)),
      labels: []
    }
  end
end
