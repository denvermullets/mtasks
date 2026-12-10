# When a Terminal last claimed the right to alert the user, keyed by (host, terminal id, channel).
# Deliberately not a column on HostTerminal: a report deletes that row when the Terminal drops out,
# which would reset the cap.
#
# Each channel has its own cap so the paths stay independent: `apns` is the iOS push
# (HostNeedsYouPushJob), `live` is the LiveChannel `needs_you` broadcast.
class TerminalPushClaim < ApplicationRecord
  PUSH_INTERVAL = 60.seconds
  CHANNELS = %w[apns live].freeze

  belongs_to :host

  validates :channel, inclusion: { in: CHANNELS }

  # Returns the subset of terminal_ids that won a claim. One atomic upsert, so racing callers cannot
  # both win: an existing claim is only taken over once it is older than PUSH_INTERVAL.
  def self.claim(host, terminal_ids, channel: 'apns')
    raise ArgumentError, "unknown claim channel: #{channel}" unless CHANNELS.include?(channel)
    return [] if terminal_ids.empty?

    now = Time.current
    sql = sanitize_sql_array([<<~SQL.squish, host.id, terminal_ids.map(&:to_s), channel, now, now - PUSH_INTERVAL])
      INSERT INTO terminal_push_claims (host_id, terminal_id, channel, pushed_at)
      SELECT ?, unnest(ARRAY[?]::varchar[]), ?, ?
      ON CONFLICT (host_id, terminal_id, channel) DO UPDATE SET pushed_at = EXCLUDED.pushed_at
      WHERE terminal_push_claims.pushed_at <= ?
      RETURNING terminal_id
    SQL
    connection.select_values(sql)
  end
end
