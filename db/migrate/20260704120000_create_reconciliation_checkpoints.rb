class CreateReconciliationCheckpoints < ActiveRecord::Migration[7.2]
  def change
    create_table :reconciliation_checkpoints, id: :uuid do |t|
      t.references :account, null: false, foreign_key: true, type: :uuid
      t.date :date, null: false
      t.decimal :balance, precision: 19, scale: 4, null: false
      t.string :currency, null: false
      t.string :note

      t.timestamps
    end

    add_index :reconciliation_checkpoints, [ :account_id, :date ], unique: true
  end
end
