module Api
  module V1
    # The Host's full, content-free snapshot. Shape and content validation lives in
    # Hosts::ApplyReport.
    class HostStatesController < BaseController
      PATH_PARAMS = %w[controller action id format].freeze

      wrap_parameters false

      before_action :set_host

      def update
        result = Hosts::ApplyReport.call(host: @host, report: params.to_unsafe_h.except(*PATH_PARAMS))
        return render_unprocessable(result.errors) unless result.ok?

        head :no_content
      end

      private

      def accepted_scopes
        %w[host]
      end

      # A host token reaches only the Host it is bound to.
      def set_host
        @host = Host.find_by(id: params[:id], api_token_id: @current_api_token.id)
        render_not_found('Host not found') unless @host
      end
    end
  end
end
