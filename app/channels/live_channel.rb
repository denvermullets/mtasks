# The phone's Live connection: one stream per user that tells the client *what changed*, never
# *what it says*. Every message is a type plus ids. Issue titles, comment text and Terminal names
# never go in a payload; the client refetches anything it needs over the authenticated REST API
# (ADR 0015).
#
# The stream is always the connection's own user. Subscribe params are ignored, so there is no
# way to ask for someone else's stream.
#
# Message schema (every message is a JSON object with a `type` and exactly these keys):
#
#   { "type": "notification.created",  "notification_id": 123 }
#   { "type": "notification.updated",  "notification_id": 123 }   # rollup changed an existing one
#   { "type": "notification.read",     "notification_id": 123 }
#   { "type": "notification.read_all" }                           # refetch the inbox
#   { "type": "needs_you",             "host_id": 7, "terminal_id": "abc" }
#   { "type": "needs_you.cleared",     "host_id": 7, "terminal_id": "abc" }
#
# host_id is the Host's integer id; terminal_id is the Host-assigned string id.
class LiveChannel < ApplicationCable::Channel
  MESSAGES = {
    'notification.created' => %i[notification_id],
    'notification.updated' => %i[notification_id],
    'notification.read' => %i[notification_id],
    'notification.read_all' => [],
    'needs_you' => %i[host_id terminal_id],
    'needs_you.cleared' => %i[host_id terminal_id]
  }.freeze

  # The one way to send on this channel, so a payload can't grow a stray field. Raises on an
  # unknown type or on keys that don't match the schema above.
  def self.deliver(user, type, **ids)
    broadcast_to(user, message(type, **ids))
  end

  def self.message(type, **ids)
    keys = MESSAGES.fetch(type) { raise ArgumentError, "unknown LiveChannel message type: #{type}" }
    unless ids.keys.sort == keys.sort && ids.values.none?(&:nil?)
      raise ArgumentError, "#{type} takes exactly #{keys.inspect}, got #{ids.keys.inspect}"
    end

    { type: type, **ids }
  end

  def subscribed
    reject and return unless current_user

    stream_for current_user
  end
end
