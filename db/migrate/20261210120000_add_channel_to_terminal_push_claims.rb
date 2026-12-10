# The 60 s per-Terminal cap now covers two independent paths: the iOS APNs push and the Android
# LiveChannel `needs_you` broadcast. Each keeps its own claim so one path never uses up the other's
# slot. Existing rows are APNs claims.
class AddChannelToTerminalPushClaims < ActiveRecord::Migration[8.1]
  def change
    add_column :terminal_push_claims, :channel, :string, null: false, default: 'apns'
    remove_index :terminal_push_claims, %i[host_id terminal_id], unique: true
    add_index :terminal_push_claims, %i[host_id terminal_id channel], unique: true
  end
end
