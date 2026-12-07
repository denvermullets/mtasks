# Sends "A Terminal needs you" to every phone following the Host, directly to APNs. The text is
# fixed and the payload is host_id + terminal_id only. A Terminal is pushed at most once per 60 s;
# the rest are dropped, not queued.
class HostNeedsYouPushJob < ApplicationJob
  queue_as :default

  def perform(host_id, terminal_ids)
    host = Host.find_by(id: host_id)
    return unless host && Apns::Client.configured?

    devices = host.push_devices.deliverable.to_a
    return if devices.empty?

    reported = host.host_terminals.where(terminal_id: terminal_ids).pluck(:terminal_id)
    TerminalPushClaim.claim(host, reported).each do |terminal_id|
      devices.each { |device| push(device, host, terminal_id) }
    end
  end

  private

  # One phone failing must not stop the rest, and must not fail the job: a retry would find the
  # cap already claimed and push nothing.
  def push(device, host, terminal_id)
    response = Apns::Client.deliver(apns_token: device.apns_token, host_id: host.id, terminal_id: terminal_id)
    device.update!(apns_token: nil) if Apns::Client.dead_token?(response)
  rescue StandardError => e
    Rails.logger.error("[HostNeedsYouPushJob] push to device #{device.id} failed: #{e.class}: #{e.message}")
  end
end
