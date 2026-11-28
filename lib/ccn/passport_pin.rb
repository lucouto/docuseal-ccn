# frozen_string_literal: true

module Ccn
  # Keeps a verified identity in place (specs/004-passport-verification, data-model §3, research V1): once the
  # passport step is verified, corrected or validated by staff, every save of the signer restores the pinned
  # values of the mapped identity fields and of the passport file field — a stale form save from another tab, or an
  # API edit, cannot undo them. Included in Submitter with one line (CCN-CHANGES.md).
  module PassportPin
    extend ActiveSupport::Concern

    included do
      has_one :ccn_passport_verification, dependent: :delete

      before_save :ccn_restore_pinned_passport_values
    end

    private

    def ccn_restore_pinned_passport_values
      return if new_record?

      record = CcnPassportVerification.find_by(submitter_id: id)

      return unless record&.settled?

      pinned = record.data['pinned'].to_h

      return if pinned.empty? || pinned.all? { |uuid, value| values[uuid] == value }

      self.values = values.merge(pinned)
    end
  end
end
