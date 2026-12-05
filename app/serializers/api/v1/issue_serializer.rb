module Api
  module V1
    class IssueSerializer
      # One access check for a whole list of issues (a single query), to pass as related_access: to each
      # serializer so list endpoints don't query per issue.
      def self.related_access_for(issues, reader_team)
        RelatedIssueAccess.new(reader_team, issues.flat_map { |issue| related_issues_of(issue) })
      end

      def self.related_issues_of(issue)
        [issue.parent_issue, *issue.sub_issues, *issue.blocked_dependencies.map(&:blocking_issue),
         *issue.blocking_dependencies.map(&:blocked_issue), *issue.outgoing_links.map(&:blocked_issue),
         *issue.incoming_links.map(&:blocking_issue)]
      end

      # reader_team is the team whose reachable issues the reader may open. Related issues outside
      # it are reduced to a stub (see #related_entry). Without one, every entry is accessible.
      def initialize(issue, detailed: false, reader_team: nil, related_access: nil)
        @issue = issue
        @detailed = detailed
        @reader_team = reader_team
        @related_access = related_access
      end

      def as_json
        base_json.merge(@detailed ? detail_json : {})
      end

      private

      def base_json
        identity_json.merge(
          title: @issue.title,
          priority: @issue.priority,
          estimate: @issue.estimate,
          due_date: @issue.due_date,
          lane: serialize_record(@issue.lane, :name),
          assignee: serialize_record(@issue.assignee, :name),
          creator: serialize_record(@issue.creator, :name),
          project: serialize_project,
          labels: @issue.labels.map { |l| { id: l.id, name: l.name } },
          created_at: @issue.created_at,
          updated_at: @issue.updated_at,
          **sync_json
        )
      end

      def sync_json
        # parent_issue_id on every row (it's a column, no extra query) so clients syncing the
        # list can rebuild the sub-issue tree without fetching each issue's detail.
        { archived_at: @issue.archived_at, recurring_issue_id: @issue.recurring_issue_id,
          parent_issue_id: @issue.parent_issue_id }
      end

      def identity_json
        { id: @issue.id, identifier: @issue.identifier, team_id: @issue.team_id, team_number: @issue.team_number }
      end

      def detail_json
        {
          description: @issue.description,
          parent_issue: serialize_parent,
          # Direct sub-issues only; GET .../issues/:id/hierarchy returns the whole tree.
          sub_issues: serialize_sub_issues,
          # Each entry carries the IssueDependency record id (dependency_id) so it can be removed.
          # blocking_issues = issues that block this one (via blocked_dependencies -> blocking_issue)
          # blocked_issues  = issues this one blocks (via blocking_dependencies -> blocked_issue)
          blocking_issues: @issue.blocked_dependencies.map { |d| serialize_dependency_issue(d, d.blocking_issue) },
          blocked_issues: @issue.blocking_dependencies.map { |d| serialize_dependency_issue(d, d.blocked_issue) },
          # related_issues / duplicates carry `direction` relative to this issue
          # (relates, or duplicates / duplicated_by).
          related_issues: serialize_links(:relates),
          duplicates: serialize_links(:duplicates),
          started_at: @issue.started_at,
          completed_at: @issue.completed_at,
          canceled_at: @issue.canceled_at,
          files: @issue.files_attachments.map { |a| AttachmentSerializer.new(a).as_json }
        }
      end

      def serialize_record(record, attribute)
        return nil unless record

        { id: record.id, attribute => record.public_send(attribute) }
      end

      # The project's team (not the issue's) so clients can tell other teams' projects apart.
      def serialize_project
        project = @issue.project
        return nil unless project

        { id: project.id, name: project.name, team: { id: project.team_id, key: project.team.identifier } }
      end

      def serialize_parent
        parent = @issue.parent_issue
        return nil unless parent

        related_entry(parent) { { id: parent.id, identifier: parent.identifier, title: parent.title } }
      end

      # Related issues the reader can't open collapse to identity only (no title, no lane).
      def related_entry(issue)
        return { id: issue.id, identifier: issue.identifier, title: nil, accessible: false } unless openable?(issue)

        yield.merge(accessible: true)
      end

      def openable?(issue)
        return true unless @reader_team

        related_access.openable?(issue)
      end

      def related_access
        @related_access ||= self.class.related_access_for([@issue], @reader_team)
      end

      def serialize_sub_issues
        # show/by_identifier don't go through detail_preloads; the preloader is a no-op when the
        # list endpoint already loaded these. Filter and sort in Ruby to keep it one query.
        ActiveRecord::Associations::Preloader.new(records: [@issue], associations: { sub_issues: %i[team lane] }).call
        @issue.sub_issues.reject(&:archived_at).sort_by(&:team_number).map do |sub_issue|
          related_entry(sub_issue) do
            { id: sub_issue.id, identifier: sub_issue.identifier, title: sub_issue.title,
              lane: serialize_record(sub_issue.lane, :name) }
          end
        end
      end

      def serialize_dependency_issue(dependency, issue)
        related_entry(issue) { { id: issue.id, identifier: issue.identifier, title: issue.title } }
          .merge(dependency_id: dependency.id)
      end

      def links_of(links, kind)
        links.select { |d| d.kind == kind.to_s }
      end

      def serialize_links(kind)
        # Filter in Ruby over the (preloadable) associations so list endpoints don't N+1.
        outgoing = links_of(@issue.outgoing_links, kind).map { |d| [d, d.blocked_issue] }
        incoming = links_of(@issue.incoming_links, kind).map { |d| [d, d.blocking_issue] }

        (outgoing + incoming).sort_by { |d, _| d.id }.map do |dependency, other|
          serialize_dependency_issue(dependency, other)
            .merge(direction: IssueDependencies::Link.direction_for(dependency, @issue))
        end
      end
    end
  end
end
