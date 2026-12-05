# frozen_string_literal: true

# CCN fork — 004 passport verification (specs/004-passport-verification, data-model §2): one row per signer whose
# form carries a passport verification field. Kept out of `submitters.preferences` on purpose: those are copied into
# every form webhook and API response (research V7). `data` and `outcomes` hold passport values: encrypted.
#
# == Schema Information
#
# Table name: ccn_passport_verifications
#
#  id                   :bigint           not null, primary key
#  account_id           :bigint           not null
#  attempts             :integer          default(0), not null
#  blocked_reason       :string
#  current_attempt_id   :string
#  data                 :text             not null
#  decided_at           :datetime
#  failed_readings      :integer          default(0), not null
#  field_uuid           :string           not null
#  last_upload_at       :datetime
#  outcomes             :text             not null
#  proposal_id          :string
#  revision             :integer          default(0), not null
#  service_failures     :integer          default(0), not null
#  state                :string           default("pending"), not null
#  submitter_id         :bigint           not null
#  uploads_total        :integer          default(0), not null
#  validated_at         :datetime
#  validated_by_name    :string
#  validated_by_user_id :bigint
#  validation_note      :string(500)
#  created_at           :datetime         not null
#  updated_at           :datetime         not null
#
class CcnPassportVerification < ApplicationRecord
  STATES = %w[pending reading verified corrections_proposed corrected blocked staff_validated].freeze
  BLOCKED_REASONS = %w[refused unreadable service_unavailable expired too_young other_person attempts_exhausted
                       needs_review].freeze
  FINAL_REASONS = %w[refused expired too_young other_person attempts_exhausted needs_review].freeze
  POLICY_REASONS = %w[expired too_young other_person].freeze
  SETTLED_STATES = %w[verified corrected staff_validated].freeze

  belongs_to :submitter

  # Defaults first, then encryption, then JSON (as EncryptedUserConfig): declaring `attribute` after `serialize`
  # would replace the serialized type with a plain string.
  attribute :data, :string, default: -> { {} }
  attribute :outcomes, :string, default: -> { [] }

  encrypts :data, :outcomes

  serialize :data, coder: JSON
  serialize :outcomes, coder: JSON

  validates :state, inclusion: { in: STATES }
  validates :blocked_reason, inclusion: { in: BLOCKED_REASONS }, allow_nil: true
  validates :validated_by_name, length: { maximum: 100 }
  validates :validation_note, length: { maximum: 500 }

  def settled?
    SETTLED_STATES.include?(state)
  end

  def outcome
    return 'none' unless settled?

    state == 'verified' ? (outcomes.last&.dig('outcome') || state) : state
  end

  def doubtful_fields
    Array.wrap(data['doubtful_fields'])
  end

  def final_block?
    state == 'blocked' && FINAL_REASONS.include?(blocked_reason)
  end

  def policy_block?
    state == 'blocked' && POLICY_REASONS.include?(blocked_reason)
  end
end
