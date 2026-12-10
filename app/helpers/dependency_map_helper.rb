# Dependency map page: lays a DependencyGraphQuery result out as depth columns and list rows.
module DependencyMapHelper
  RELATED_TAGS = { 'duplicates' => 'Duplicates', 'duplicated_by' => 'Duplicated by' }.freeze

  # Upstream deepest-first, then downstream nearest-first, as [{ side:, depth:, issues: }].
  # The focus card sits between the two halves.
  def dependency_map_columns(graph, side)
    buckets = side == :upstream ? graph.upstream : graph.downstream
    depths = buckets.keys.sort
    depths.reverse! if side == :upstream
    depths.map { |depth| { side: side, depth: depth, issues: buckets[depth] } }
  end

  def dependency_map_empty?(graph)
    graph.upstream.empty? && graph.downstream.empty? && graph.related.empty?
  end

  # Links between the focus and its related issues are drawn as a static stub under the focus
  # card, so the connector layer only gets the rest.
  def dependency_map_edges(graph)
    focus_id = graph.issue.id
    graph.edges.reject do |edge|
      edge[:kind] != 'blocks' && (edge[:from_id] == focus_id || edge[:to_id] == focus_id)
    end
  end

  def dependency_map_related_rows(graph)
    graph.related.map do |entry|
      { issue: entry[:issue], kind: entry[:kind], tag: RELATED_TAGS[entry[:direction]] }
    end
  end

  def dependency_node_closed?(issue)
    issue.closed?
  end

  # Issue map node link rule: the current team's URL when it reaches the issue, else nil (muted,
  # identifier-only node). Links can cross teams, so a node may be one the viewer can't open.
  def dependency_map_node_team_id(issue, access)
    current_team.id if access.openable?(issue)
  end

  # Project map node link rule: the issue's own team URL when the viewer is on that team, else
  # the project's team URL when that team reaches the issue, else nil (muted, identifier only).
  # `access` is RelatedIssueAccess for the project's team.
  def project_map_node_team_id(issue, project, access)
    return issue.team_id if Current.user.member_team_ids.include?(issue.team_id)

    project.team_id if access.openable?(issue)
  end
end
