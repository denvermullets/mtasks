# A code is minted for either a narrow `device` token (the default) or a full `user` token for a
# phone that signs in as the user (ADR 0014). The kind is fixed at mint time, by the authenticated
# desktop, so the unauthenticated exchange can't choose its own scopes.
class AddKindToDeviceExchangeCodes < ActiveRecord::Migration[8.1]
  def change
    add_column :device_exchange_codes, :kind, :string, null: false, default: 'device'
  end
end
