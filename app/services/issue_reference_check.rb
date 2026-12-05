# The tenancy rule for the ids an issue write carries, shared by the web form and the API: lanes and
# labels belong to the issue's home team, the assignee to the home team or the project's team.
# Callers turn the offending keys into their own messages (model errors on the web, a 422 on the API).
class IssueReferenceCheck
  def initialize(home_team:, project_team: nil)
    @home_team = home_team
    @project_team = project_team
  end

  # The records each key may point at.
  def scopes
    {
      'lane_id' => @home_team.lanes,
      'label_ids' => @home_team.labels,
      'assignee_id' => User.where(id: TeamMembership.where(team_id: [@home_team.id, @project_team&.id].compact)
                                                    .select(:user_id))
    }
  end

  # Keys of `attrs` whose ids fall outside their scope. Blank values are ignored.
  def invalid_keys(attrs)
    self.class.violations(scopes, attrs)
  end

  def self.violations(scopes, attrs)
    scopes.filter_map do |key, scope|
      ids = Array(attrs[key]).compact_blank.map(&:to_s).uniq
      key if ids.any? && scope.where(id: ids).count != ids.size
    end
  end
end
