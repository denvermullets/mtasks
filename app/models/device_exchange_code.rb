# One-time code the desktop mints for the pairing QR. Only its digest is stored.
class DeviceExchangeCode < ApplicationRecord
  TTL = 5.minutes

  # device: the narrow `device` token. user: a full read+write token on all teams, for a phone that
  # signs in as the user (ADR 0014).
  KINDS = %w[device user].freeze

  belongs_to :user

  validates :kind, inclusion: { in: KINDS }

  # Returns [record, raw_code].
  def self.mint_for(user, kind: 'device')
    raw = SecureRandom.base58(24)
    [create!(user: user, kind: kind, code_digest: digest(raw), expires_at: TTL.from_now), raw]
  end

  # Atomically burns a live code and returns the code record, or nil. The conditional UPDATE makes
  # single-use hold under concurrent exchanges.
  def self.redeem(raw)
    return nil if raw.blank?

    now = Time.current
    scope = where(code_digest: digest(raw.to_s), used_at: nil).where('expires_at > ?', now)
    record = scope.first
    return nil unless record && scope.where(id: record.id).update_all(used_at: now) == 1

    record
  end

  def self.digest(raw)
    Digest::SHA256.hexdigest(raw)
  end
end
