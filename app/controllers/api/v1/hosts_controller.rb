module Api
  module V1
    # Registration and removal are user-token (write) actions; the phone reads through a device token.
    # The Host reports through HostStatesController with its own host token.
    class HostsController < BaseController
      def index
        hosts = current_user.hosts.includes(:host_terminals).order(:id)
        render_conditional_json({ hosts: hosts.map { |h| host_json(h) } })
      end

      # No host_id registers a new Host; an owned host_id rotates that Host's token.
      def create
        host = params[:host_id].present? ? current_user.hosts.find_by(id: params[:host_id]) : current_user.hosts.new
        return render_not_found unless host

        status = host.persisted? ? :ok : :created
        token = Hosts::IssueToken.call(host: host)
        render json: { host: { id: host.id }, token: token.raw_token }, status: status
      end

      def destroy
        host = current_user.hosts.find_by(id: params[:id])
        return render_not_found unless host

        host.remove!
        head :no_content
      end

      private

      def render_not_found
        render json: { error: 'Not Found', message: 'Host not found' }, status: :not_found
      end

      def required_scope
        action_name == 'index' ? 'device' : super
      end

      def host_json(host)
        {
          id: host.id,
          status: host.effective_status,
          protocol_version: host.protocol_version,
          reported_at: host.reported_at&.utc&.iso8601,
          terminals: host.host_terminals.sort_by(&:terminal_id).map { |t| { id: t.terminal_id, state: t.state } }
        }
      end
    end
  end
end
