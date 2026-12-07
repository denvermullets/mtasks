# The 60 s per-Terminal push cap used to live on host_terminals, which a report deletes and
# recreates when a Terminal drops out and returns. Claims live in their own table that reports
# never touch.
class MovePushCapToTerminalPushClaims < ActiveRecord::Migration[8.1]
  def change
    create_table :terminal_push_claims do |t|
      t.references :host, null: false, foreign_key: true
      t.string :terminal_id, null: false
      t.datetime :pushed_at, null: false
      t.index %i[host_id terminal_id], unique: true
    end

    remove_column :host_terminals, :last_pushed_at, :datetime
  end
end
