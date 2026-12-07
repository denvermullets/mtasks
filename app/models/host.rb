# A desktop Terminal Host as Rails knows it: content-free by design. No names, working directories,
# Tabs or Mac name are ever stored; only ids and Terminal states.
class Host < ApplicationRecord
  STATUSES = %w[online asleep offline].freeze
  # A Host that has not reported for this long reads as offline. Worked out at read time, never
  # written back, so there is no sweeper and no callback to keep honest.
  OFFLINE_AFTER = 25.minutes

  belongs_to :user
  belongs_to :api_token, optional: true
  has_many :host_terminals, dependent: :delete_all
  has_many :push_device_hosts, dependent: :delete_all
  has_many :push_devices, through: :push_device_hosts
  has_many :terminal_push_claims, dependent: :delete_all

  validates :status, inclusion: { in: STATUSES }

  def effective_status
    return 'offline' if reported_at.nil? || reported_at < OFFLINE_AFTER.ago

    status
  end

  # Revokes the credential before removing the row so a deleted Host's token is dead at once.
  def remove!
    transaction do
      api_token&.revoke!
      destroy!
    end
  end
end
