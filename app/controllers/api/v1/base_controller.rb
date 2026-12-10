module Api
  module V1
    class BaseController < ActionController::API
      # Every API and MCP call passes through here, which is what makes this the one place that
      # can see agent traffic at all. See the concern for why the API is a catalogued surface now.
      include VektisApiTracking

      SAFE_METHODS = %w[GET HEAD].freeze

      before_action :authenticate_api_token!
      before_action :authorize_api_token_scope!
      before_action :configure_paper_trail_whodunnit

      private

      def authenticate_api_token!
        token_string = request.headers['Authorization']&.delete_prefix('Bearer ')&.strip
        api_token = ApiToken.authenticate(token_string)

        if api_token
          @current_api_token = api_token
          Current.user = api_token.user
          api_token.touch(:last_used_at)
        else
          render json: { error: 'Unauthorized', message: 'Invalid or missing API token' }, status: :unauthorized
        end
      end

      def authorize_api_token_scope!
        return unless @current_api_token

        return if @current_api_token.scopes.intersect?(accepted_scopes)

        render json: { error: 'Forbidden', message: 'Token lacks required scope' }, status: :forbidden
      end

      # A token passes when it carries any of these. Ordinary endpoints need read (GET/HEAD) or
      # write. The exclusive host/device scopes never satisfy that, so those tokens are refused
      # everywhere; the few endpoints that serve them override this to name the scopes they accept.
      def accepted_scopes
        [SAFE_METHODS.include?(request.method) ? 'read' : 'write']
      end

      def current_user
        Current.user
      end

      attr_reader :current_team

      # Idle-poll primitive: the ETag is derived from the serialized payload itself, so it changes
      # when anything the client would see changes and differs wherever the response differs
      # (per team, per token scope). A matching If-None-Match gets a 304 with no body.
      def render_conditional_json(payload)
        render json: payload if stale?(etag: payload)
      end

      # Every team-resolving lookup goes through this, so a team-scoped token never sees a team
      # outside its set — not even to learn that it exists.
      def accessible_teams
        @current_api_token.filter_teams(current_user.teams.not_archived)
      end

      def set_current_team
        @current_team = accessible_teams.find_by(id: params[:team_id])
        return if @current_team

        render_not_found('Team not found or access denied')
      end

      # Ids a client sends for related records are only checked by the database for existence, not
      # tenancy, so without this a token scoped to one team could hang its writes off another
      # team's projects, labels or issues. Run it before assign_attributes: label_ids writes its
      # join rows the moment it is assigned on a persisted record.
      def foreign_team_references(attrs)
        IssueReferenceCheck.violations(team_reference_scopes, attrs)
      end

      def team_reference_scopes
        {
          'lane_id' => current_team.lanes, 'project_id' => eligible_projects,
          'parent_issue_id' => current_team.issues, 'label_ids' => current_team.labels,
          'assignee_id' => current_team.users, 'lead_id' => current_team.users
        }
      end

      # The project-eligibility rule: a project is usable when the acting user belongs to its team
      # and, for a team-scoped token, the token's scope includes that team. accessible_teams already
      # encodes both. A project may be on a team other than the issue's home team.
      def eligible_projects
        Project.on_teams(accessible_teams)
      end

      # One message for every rejection so a scoped token learns nothing about teams it can't see.
      def foreign_reference_message(key)
        return 'project_id is not a project you can use' if key == 'project_id'

        "#{key} does not belong to this team"
      end

      def render_foreign_team_references(keys)
        render_unprocessable(keys.map { |k| foreign_reference_message(k) })
      end

      def configure_paper_trail_whodunnit
        ::PaperTrail.request.whodunnit = Current.user&.id&.to_s
      end

      # Sync clients store this as their next cursor, so it goes out on every response that takes a
      # time param, 422s included.
      def set_server_time_header
        response.set_header('X-Server-Time', Time.current.utc.iso8601(6))
      end

      # Parses an optional ISO8601 time param. Returns nil when the param is absent or blank; on
      # garbage it renders the 422 and returns nil too, so callers check `performed?` before going on.
      def parse_time_param(name)
        set_server_time_header
        value = params[name]
        return nil if value.blank?

        Time.iso8601(value.to_s)
      rescue ArgumentError
        render_unprocessable(["#{name} must be an ISO8601 timestamp"])
        nil
      end

      def render_validation_errors(record)
        render_unprocessable(record.errors.full_messages)
      end

      def render_unprocessable(messages)
        render json: { error: 'Unprocessable Entity', errors: Array(messages) }, status: :unprocessable_entity
      end

      def render_not_found(message = 'Not found')
        render json: { error: 'Not Found', message: message }, status: :not_found
      end
    end
  end
end
