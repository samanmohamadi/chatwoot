class CreateChannelBale < ActiveRecord::Migration[7.1]
  def change
    create_table :channel_bale do |t|
      t.string :bot_name
      t.integer :account_id, null: false
      t.string :bot_token, null: false
      t.string :webhook_token, null: false
      t.timestamps
    end
    add_index :channel_bale, :bot_token, unique: true
    add_index :channel_bale, :webhook_token, unique: true
  end
end
