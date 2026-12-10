# A phone's APNs registration, owned by the token the phone calls with (device or user).
class PushDevice < ApplicationRecord
  belongs_to :user
  belongs_to :api_token
  has_many :push_device_hosts, dependent: :delete_all
  has_many :hosts, through: :push_device_hosts

  # Phones a push can actually reach: a registered APNs token on a still-active token.
  scope :deliverable, -> { joins(:api_token).merge(ApiToken.active).where.not(apns_token: [nil, '']) }

  validates :apns_token, presence: true, on: :register
end
