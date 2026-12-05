# Answers "can this reader open this related issue?" for a batch of issues linked to the one being
# viewed (parent, sub-issues, dependency links). The rule is membership in the reader's team's
# Team#reachable_issues; anything else is shown as its identifier only. One query per batch.
# Shared by the web issue page and (JAIT-382) the API.
class RelatedIssueAccess
  def initialize(team, issues)
    ids = Array(issues).compact.map(&:id).uniq
    @openable_ids = ids.empty? ? Set.new : team.reachable_issues.where(id: ids).pluck(:id).to_set
  end

  def openable?(issue)
    @openable_ids.include?(issue.id)
  end
end
