# A phone's APNs registration, owned by one device-scoped token.
class PushDevice < ApplicationRecord
  belongs_to :user
  belongs_to :api_token
  has_many :push_device_hosts, dependent: :delete_all
  has_many :hosts, through: :push_device_hosts

  validates :apns_token, presence: true, on: :register
end
