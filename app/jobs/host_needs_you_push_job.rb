# Sends "A Terminal needs you" to every phone following the Host, directly to APNs. The text is
# fixed and the payload is host_id + terminal_id only. A Terminal is pushed at most once per 60 s;
# the rest are dropped, not queued.
class HostNeedsYouPushJob < ApplicationJob
  queue_as :default

  def perform(host_id, terminal_ids)
    host = Host.find_by(id: host_id)
    return unless host

    devices = PushDevice.joins(:push_device_hosts).where(push_device_hosts: { host_id: host.id })
                        .where.not(apns_token: [nil, '']).distinct.to_a
    return if devices.empty?

    host.host_terminals.where(terminal_id: terminal_ids).find_each do |terminal|
      next unless terminal.claim_push

      devices.each { |device| push(device, host, terminal) }
    end
  end

  private

  def push(device, host, terminal)
    response = Apns::Client.deliver(apns_token: device.apns_token, host_id: host.id, terminal_id: terminal.terminal_id)
    device.update!(apns_token: nil) if response && Apns::Client::BAD_TOKEN_STATUSES.include?(response.status.to_s)
  end
end
