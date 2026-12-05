# Moves an issue from its current team to another team the user belongs to.
#
# Because an issue's identifier is "#{team.identifier}-#{team_number}" and
# team_number is a per-team sequential counter, the move renumbers the issue
# from the destination team's counter (the identifier changes). Team-scoped
# associations are remapped: lane is matched by name (falling back to the
# team's first lane), labels and cross-team parent/child links are cleared, and
# the project is kept only when the mover belongs to the project's team (otherwise
# it is cleared). The assignee is kept only while they can still reach the issue:
# a member of the destination team or of the kept project's team.
class IssueTeamMover < Service
  attr_reader :error

  # True when moving this issue as +user+ would clear its project (the confirmation warns first).
  def self.clears_project?(issue, user)
    issue.project.present? && !user.teams.exists?(id: issue.project.team_id)
  end

  def initialize(issue:, target_team:, user:)
    @issue = issue
    @target_team = target_team
    @user = user
    @error = nil
  end

  def call
    @success = false
    return self unless authorized?

    Issue.transaction do
      remap_associations
      @issue.team = @target_team
      @issue.team_number = @target_team.next_issue_number
      @issue.issue_labels.destroy_all
      @issue.save!
    end

    @issue.enqueue_velocity_recalculation!
    @success = true
    self
  rescue ActiveRecord::RecordInvalid => e
    @error = e.record.errors.full_messages.to_sentence
    self
  end

  def success? = @success

  private

  def authorized?
    if @target_team == @issue.team
      @error = 'Issue is already in that team.'
      return false
    end

    unless member?(@issue.team) && member?(@target_team)
      @error = 'You must belong to both teams to move this issue.'
      return false
    end

    true
  end

  def remap_associations
    @issue.lane = target_lane
    @issue.project = nil if self.class.clears_project?(@issue, @user)
    drop_unreachable_assignee
    sever_cross_team_hierarchy
  end

  def drop_unreachable_assignee
    assignee = @issue.assignee
    return unless assignee

    if @issue.project_id_changed?
      @issue.team = @target_team
      IssueAssigneeDrop.call(@issue)
    elsif !(member?(@target_team, assignee) || (@issue.project && member?(@issue.project.team, assignee)))
      @issue.assignee = nil
    end
  end

  def target_lane
    @target_team.lanes.find_by('LOWER(name) = ?', @issue.lane.name.downcase) ||
      @target_team.lanes.order(:position).first
  end

  def sever_cross_team_hierarchy
    @issue.parent_issue = nil if @issue.parent_issue && @issue.parent_issue.team_id != @target_team.id
    @issue.sub_issues.update_all(parent_issue_id: nil, updated_at: Time.current)
  end

  def member?(team, user = @user)
    team.users.include?(user)
  end
end
