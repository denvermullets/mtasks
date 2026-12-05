module Api
  module V1
    class IssuesController < BaseController
      before_action :set_current_team, except: [:by_identifier]
      before_action :set_issue, only: %i[show update destroy move]
      before_action :require_home_team_member!, only: %i[destroy move]

      # Below the before_action block on purpose: capture_tracked_label_ids has to run after
      # set_issue, because it reads label_ids before update rewrites them.
      include VektisApiIssueTracking
      include CrossTeamWriteGuards
      include IssueKeysetPagination

      FILTER_PARAMS = %i[lane_id assignee_id project_id priority].freeze

      def by_identifier
        team_identifier, number_str = params[:identifier].split('-', 2)
        issue, team = resolve_identifier(team_identifier, number_str.to_i)
        return render_not_found unless issue

        # This route resolves its own tenant rather than going through set_current_team; assigning
        # it here is what lets the read event be attributed instead of silently dropped.
        @current_team = team

        render json: IssueSerializer.new(issue, detailed: true, reader_team: current_team).as_json
      end

      def index
        set_server_time_header
        scope = filter_issues(index_base_scope)
        scope = ordered_scope(scope)
        return if performed?

        render_issue_list(scope)
      end

      def show
        render json: serialize(@issue, detailed: true)
      end

      def create
        foreign = foreign_team_references(issue_params)
        return render_foreign_team_references(foreign) if foreign.any?

        issue = current_team.issues.new(issue_params)
        issue.creator = current_user

        if issue.save
          HourglassOutboundEmitterJob.dispatch_create(issue, current_user)
          NotificationService.notify_assigned(issue: issue, actor: current_user)
          NotificationService.notify_issue_created(issue: issue, actor: current_user)
          track_api_issue_created(issue)
          render json: serialize(issue), status: :created
        else
          render_validation_errors(issue)
        end
      end

      def update
        foreign = foreign_team_references(issue_params)
        return render_foreign_team_references(foreign) if foreign.any?

        @issue.assign_attributes_touching_labels(issue_params)
        @issue.apply_lane_timestamps!
        IssueAssigneeDrop.call(@issue)

        if @issue.save
          @issue.enqueue_velocity_recalculation!
          IssueAfterUpdateJob.perform_later(
            issue_id: @issue.id, user_id: current_user.id, version_id: @issue.versions.last&.id
          )
          track_api_issue_updated
          render json: serialize(@issue)
        else
          render_validation_errors(@issue)
        end
      end

      # Mirrors the web destroy: any team member may delete, and the project's velocity is
      # recalculated afterwards. The write is tracked as issue-delete, the web's slug.
      def destroy
        project_id = @issue.project_id
        @issue.destroy
        return render_validation_errors(@issue) unless @issue.destroyed?

        track_api_feature('issue-delete', 'delete', **issue_shape(@issue))
        ProjectVelocityJob.perform_later(project_id) if project_id.present?
        head :no_content
      end

      def move
        target_team = accessible_teams.find_by(id: params[:target_team_id])
        return render_not_found('Team not found or access denied') unless target_team

        mover = IssueTeamMover.call(issue: @issue, target_team: target_team, user: current_user)
        return render_validation_message(mover.error || 'Could not move issue.') unless mover.success?

        track_api_feature('issue-transfer', 'move', entity: 'issue')
        render json: serialize(@issue, detailed: true)
      end

      private

      # Direct hit through an accessible team first; otherwise a cross-team issue resolves through
      # the accessible team that owns its project. Returns [issue, team] or nil.
      def resolve_identifier(team_identifier, number)
        team = accessible_teams.find_by(identifier: team_identifier)
        return [team.issues.find_by(team_number: number), team] if team

        issue = Issue.joins(:team, :project).where(teams: { identifier: team_identifier }, team_number: number)
                     .find_by(projects: { team_id: accessible_teams.select(:id) })
        [issue, issue&.project&.team]
      end

      # A project_id that belongs to the current team lists every issue in that project, including
      # other teams' cross-team issues. Any other project_id keeps the list team-only.
      def issue_list_base
        pid = params[:project_id]
        return current_team.issues unless pid.present? && current_team.projects.exists?(id: pid)

        Issue.where(team_id: current_team.id).or(Issue.where(project_id: pid))
      end

      def index_base_scope
        base = issue_list_base
        base = base.not_archived unless ActiveModel::Type::Boolean.new.cast(params[:include_archived]) == true
        base.includes(:lane, { project: :team }, :labels, :assignee, :creator)
      end

      def render_validation_message(message)
        render json: { error: 'Unprocessable Entity', errors: [message] }, status: :unprocessable_entity
      end

      def set_issue
        @issue = issue_scope.find(params[:id])
      rescue ActiveRecord::RecordNotFound
        render_not_found
      end

      # Every route reaches cross-team issues through the project's team. What a project-team-only
      # actor may then do is limited below, the same as on the web.
      def issue_scope
        current_team.reachable_issues
      end

      def updated_since_scope(scope)
        since = parse_time_param(:updated_since)
        return scope if performed?

        scope.where(issues: { updated_at: since.. }).order(updated_at: :asc, id: :asc)
      end

      def ordered_scope(scope)
        scope = params[:updated_since].present? ? updated_since_scope(scope) : scope.order(created_at: :desc)
        return scope if performed?

        paginate_scope(scope)
      end

      def render_issue_list(scope)
        scope = detail_preloads(scope) if detail_requested?
        issues = trim_page(scope.to_a)
        @tracked_result_count = issues.size
        access = IssueSerializer.related_access_for(issues, current_team) if detail_requested?
        render json: issues.map { |i| serialize(i, detailed: detail_requested?, related_access: access) }
      end

      def detail_requested?
        params[:include] == 'detail'
      end

      # Everything IssueSerializer(detailed: true) touches, loaded up front so the pull stays flat.
      def detail_preloads(scope)
        scope.includes(
          :team, { files_attachments: :blob }, { parent_issue: :team }, { sub_issues: %i[team lane] },
          outgoing_links: { blocked_issue: :team }, incoming_links: { blocking_issue: :team },
          blocked_dependencies: { blocking_issue: :team }, blocking_dependencies: { blocked_issue: :team }
        )
      end

      def render_not_found(message = 'Issue not found')
        render json: { error: 'Not Found', message: message }, status: :not_found
      end

      def issue_params
        params.require(:issue).permit(
          :title, :description, :lane_id, :priority, :estimate,
          :due_date, :assignee_id, :project_id,
          :parent_issue_id, label_ids: []
        )
      end

      def filter_issues(issues)
        FILTER_PARAMS.each do |key|
          issues = issues.where(key => params[key]) if params[key]
        end
        filter_by_parent(issues)
      end

      # parent_issue_id=<id> lists that issue's direct sub-issues; parent_issue_id=none lists
      # top-level issues only.
      def filter_by_parent(issues)
        return issues unless params.key?(:parent_issue_id)

        issues.where(parent_issue_id: params[:parent_issue_id] == 'none' ? nil : params[:parent_issue_id])
      end

      def serialize(issue, detailed: false, related_access: nil)
        IssueSerializer.new(issue, detailed: detailed, reader_team: current_team,
                                   related_access: related_access).as_json
      end
    end
  end
end
