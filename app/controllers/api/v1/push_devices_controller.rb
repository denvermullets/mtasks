module Api
  module V1
    # The phone's own push registration: its APNs token and the Hosts it follows. Keyed by the
    # calling token (a device token, or a write user token on Android), so each paired phone has
    # exactly one registration.
    class PushDevicesController < BaseController
      def update
        ids = Array(params[:host_ids]).uniq
        hosts = current_user.hosts.where(id: ids)
        return render_unprocessable('host_ids must be your own hosts') if hosts.size != ids.size

        device = registration
        return render_validation_errors(device) unless device.valid?(:register)

        PushDevice.transaction do
          device.save!
          device.hosts = hosts
        end
        head :no_content
      rescue ActiveRecord::RecordNotUnique
        # Two first registrations for one token raced; the loser now finds the winner's row.
        raise if @retried

        @retried = true
        retry
      end

      private

      def registration
        PushDevice.find_or_initialize_by(api_token: @current_api_token).tap do |device|
          device.assign_attributes(user: current_user, apns_token: params[:apns_token].to_s.presence)
        end
      end

      def accepted_scopes
        %w[device write]
      end
    end
  end
end
