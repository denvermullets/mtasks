module Api
  module V1
    # The Host's full, content-free snapshot. Only the fields below are accepted: anything else
    # (names, working directories, Tabs, the Mac name) is refused rather than silently dropped, so a
    # client can't believe it is sending content that Rails keeps.
    class HostStatesController < BaseController
      REPORT_KEYS = %w[host_id protocol_version status terminals notify].freeze
      TERMINAL_KEYS = %w[id state].freeze

      wrap_parameters false

      before_action :set_host

      def update
        raw = params.to_unsafe_h
        problems = shape_errors(raw)
        return render_errors(problems) if problems.any?

        result = Hosts::ApplyReport.call(
          host: @host, protocol_version: raw['protocol_version'], status: raw['status'],
          terminals: Array(raw['terminals']).map { |t| { id: t['id'], state: t['state'] } },
          notify: raw['notify']
        )
        return render_errors(result.errors) unless result.ok?

        head :no_content
      end

      private

      def required_scope
        'host'
      end

      # A host token reaches only the Host it is bound to.
      def set_host
        @host = Host.find_by(id: params[:id], api_token_id: @current_api_token.id)
        return if @host

        render json: { error: 'Not Found', message: 'Host not found' }, status: :not_found
      end

      def shape_errors(raw)
        extra = raw.keys - REPORT_KEYS - %w[controller action id format]
        [
          ("unknown fields: #{extra.join(', ')}" if extra.any?),
          ('host_id does not match the Host in the path' if raw['host_id'] && raw['host_id'].to_s != @host.id.to_s),
          ('notify must be a list' unless raw['notify'].nil? || raw['notify'].is_a?(Array)),
          terminals_shape_error(raw['terminals'])
        ].compact
      end

      def terminals_shape_error(terminals)
        return 'terminals must be a list' unless terminals.is_a?(Array)
        return if terminals.all? { |t| t.is_a?(Hash) && (t.keys - TERMINAL_KEYS).empty? }

        'each terminal accepts only id and state'
      end

      def render_errors(messages)
        render json: { error: 'Unprocessable Entity', errors: messages }, status: :unprocessable_entity
      end
    end
  end
end
