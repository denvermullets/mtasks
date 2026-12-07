class PushDeviceHost < ApplicationRecord
  belongs_to :push_device
  belongs_to :host
end
