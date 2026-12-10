class DependencyMapsController < ApplicationController
  include TeamScoped

  DEFAULT_DEPTH = DependencyGraphQuery::DEFAULT_MAX_DEPTH
  MAX_DEPTH = 5

  def show
    # current_team is nil when the URL names a team the user isn't on.
    raise ActiveRecord::RecordNotFound unless current_team

    @issue = current_team.reachable_issues.find(params[:issue_id])
    @lanes = current_team.lanes.order(:position)
    @view = params[:view] == 'hierarchy' ? 'hierarchy' : 'dependencies'

    if @view == 'hierarchy'
      @hierarchy = IssueHierarchyQuery.call(issue: @issue)
    else
      load_graph
    end
  end

  private

  def load_graph
    @depth = params.fetch(:depth, DEFAULT_DEPTH).to_i.clamp(1, MAX_DEPTH)
    @graph = DependencyGraphQuery.call(issue: @issue, max_depth: @depth)
    # The walk crosses teams; nodes the current team can't reach render muted, identifier only.
    @access = RelatedIssueAccess.new(current_team, @graph.issues_by_id.values)
  end
end
