# When a Terminal last claimed the right to push, keyed by (host, terminal id). Deliberately not a
# column on HostTerminal: a report deletes that row when the Terminal drops out, which would reset
# the cap.
class TerminalPushClaim < ApplicationRecord
  PUSH_INTERVAL = 60.seconds

  belongs_to :host

  # Returns the subset of terminal_ids that won a claim. One atomic upsert, so racing jobs cannot
  # both win: an existing claim is only taken over once it is older than PUSH_INTERVAL.
  def self.claim(host, terminal_ids)
    return [] if terminal_ids.empty?

    now = Time.current
    values = terminal_ids.map { |id| sanitize_sql_array(['(?, ?, ?)', host.id, id, now]) }.join(', ')
    sql = <<~SQL.squish
      INSERT INTO terminal_push_claims (host_id, terminal_id, pushed_at) VALUES #{values}
      ON CONFLICT (host_id, terminal_id) DO UPDATE SET pushed_at = EXCLUDED.pushed_at
      WHERE terminal_push_claims.pushed_at <= #{connection.quote(now - PUSH_INTERVAL)}
      RETURNING terminal_id
    SQL
    connection.select_values(sql)
  end
end
