# One-time code the desktop mints for the pairing QR. Only its digest is stored.
class DeviceExchangeCode < ApplicationRecord
  TTL = 5.minutes

  belongs_to :user

  # Returns [record, raw_code].
  def self.mint_for(user)
    raw = SecureRandom.base58(24)
    [create!(user: user, code_digest: digest(raw), expires_at: TTL.from_now), raw]
  end

  # Atomically burns a live code and returns its user, or nil. The conditional UPDATE makes
  # single-use hold under concurrent exchanges.
  def self.redeem(raw)
    return nil if raw.blank?

    now = Time.current
    scope = where(code_digest: digest(raw.to_s), used_at: nil).where('expires_at > ?', now)
    record = scope.first
    return nil unless record && scope.where(id: record.id).update_all(used_at: now) == 1

    record.user
  end

  def self.digest(raw)
    Digest::SHA256.hexdigest(raw)
  end
end
