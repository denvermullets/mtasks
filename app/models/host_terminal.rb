class HostTerminal < ApplicationRecord
  STATES = %w[needs_you working idle stopped].freeze

  belongs_to :host

  validates :terminal_id, presence: true
  validates :state, inclusion: { in: STATES }
end
