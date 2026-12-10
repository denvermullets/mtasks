class Notification < ApplicationRecord
  belongs_to :user
  belongs_to :actor, class_name: 'User'
  belongs_to :issue
  belongs_to :comment, optional: true

  scope :unread, -> { where(read_at: nil) }
  scope :recent, -> { order(created_at: :desc).limit(50) }

  # Marks every unread notification in the current scope read and returns how many changed. It sets
  # updated_at as well because update_all skips timestamps, and the API inbox's ETag and
  # `updated_since` feed both key off it. `before` leaves anything created after that time unread.
  #
  # update_all fires no callbacks, so this tells each affected user's Live connection itself.
  def self.mark_all_read!(before: nil)
    now = Time.current
    pending = unread
    pending = pending.where(created_at: ..before) if before
    user_ids = pending.distinct.pluck(:user_id)
    marked = pending.update_all(read_at: now, updated_at: now)
    User.where(id: user_ids).find_each { |user| deliver_live(user, 'notification.read_all') } if marked.positive?
    marked
  end

  # Sends a LiveChannel message once the surrounding transaction (if any) commits, so the phone
  # never refetches a row it can't see yet.
  def self.deliver_live(user, type, **ids)
    ActiveRecord.after_all_transactions_commit { LiveChannel.deliver(user, type, **ids) }
  end

  def read?
    read_at.present?
  end

  def mark_as_read!
    return if read?

    update!(read_at: Time.current)
    deliver_live('notification.read')
  end

  # type is one of LiveChannel's notification.* messages that carry a notification_id.
  def deliver_live(type)
    self.class.deliver_live(user, type, notification_id: id)
  end
end
