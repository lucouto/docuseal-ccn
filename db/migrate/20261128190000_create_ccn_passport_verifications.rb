# frozen_string_literal: true

# CCN fork — 004 passport verification (specs/004-passport-verification, data-model §2). Additive only: the stock
# image boots on this schema and ignores the table. Deleting a submitter (or its submission) deletes its row.
class CreateCcnPassportVerifications < ActiveRecord::Migration[8.1]
  def change
    create_table :ccn_passport_verifications do |t|
      t.references :submitter, null: false, index: { unique: true }, foreign_key: { on_delete: :cascade }
      t.bigint :account_id, null: false, index: true
      t.string :field_uuid, null: false
      t.string :state, null: false, default: 'pending'
      t.string :blocked_reason
      t.integer :revision, null: false, default: 0
      t.integer :attempts, null: false, default: 0
      t.integer :uploads_total, null: false, default: 0
      t.integer :failed_readings, null: false, default: 0
      t.integer :service_failures, null: false, default: 0
      t.string :current_attempt_id
      t.string :proposal_id
      t.text :data, null: false
      t.text :outcomes, null: false
      t.bigint :validated_by_user_id
      t.string :validated_by_name
      t.string :validation_note, limit: 500
      t.datetime :last_upload_at
      t.datetime :decided_at
      t.datetime :validated_at
      t.timestamps
    end
  end
end
