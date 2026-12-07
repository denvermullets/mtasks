class HostTerminal < ApplicationRecord
  STATES = %w[needs_you working idle stopped].freeze
  PUSH_INTERVAL = 60.seconds

  belongs_to :host

  validates :terminal_id, presence: true
  validates :state, inclusion: { in: STATES }

  # Claims the right to push for this Terminal. The conditional UPDATE is the rate cap and is atomic,
  # so two racing jobs cannot both win.
  def claim_push # rubocop:disable Naming/PredicateMethod
    now = Time.current
    self.class.where(id: id)
        .where('last_pushed_at IS NULL OR last_pushed_at <= ?', now - PUSH_INTERVAL)
        .update_all(last_pushed_at: now).positive?
  end
end
