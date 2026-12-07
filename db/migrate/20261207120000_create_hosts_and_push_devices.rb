class CreateHostsAndPushDevices < ActiveRecord::Migration[8.1]
  def change
    create_hosts
    create_push_devices
    create_device_exchange_codes
  end

  private

  def create_hosts
    create_table :hosts do |t|
      t.references :user, null: false, foreign_key: true
      t.references :api_token, foreign_key: true
      t.integer :protocol_version
      t.string :status, null: false, default: 'offline'
      t.datetime :reported_at
      t.timestamps
    end

    create_table :host_terminals do |t|
      t.references :host, null: false, foreign_key: true
      t.string :terminal_id, null: false
      t.string :state, null: false
      t.datetime :last_pushed_at
      t.timestamps
      t.index %i[host_id terminal_id], unique: true
    end
  end

  def create_push_devices
    create_table :push_devices do |t|
      t.references :user, null: false, foreign_key: true
      t.references :api_token, null: false, foreign_key: true, index: { unique: true }
      t.string :apns_token
      t.timestamps
    end

    create_table :push_device_hosts do |t|
      t.references :push_device, null: false, foreign_key: true
      t.references :host, null: false, foreign_key: true
      t.timestamps
      t.index %i[push_device_id host_id], unique: true
    end
  end

  def create_device_exchange_codes
    create_table :device_exchange_codes do |t|
      t.references :user, null: false, foreign_key: true
      t.string :code_digest, null: false, index: { unique: true }
      t.datetime :expires_at, null: false
      t.datetime :used_at
      t.timestamps
    end
  end
end
