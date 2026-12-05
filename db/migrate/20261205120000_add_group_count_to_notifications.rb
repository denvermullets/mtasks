class AddGroupCountToNotifications < ActiveRecord::Migration[8.1]
  def change
    add_column :notifications, :group_count, :integer, default: 1, null: false
  end
end
