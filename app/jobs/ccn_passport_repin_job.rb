# frozen_string_literal: true

# Re-applies a pinned passport identity a few seconds after it was pinned (specs/004-passport-verification, research
# W1): a form save that raced the correction's transaction can have written older values; the next save of the
# signer restores them (Ccn::PassportPin), this job makes that save happen. The drift is logged, never the values.
class CcnPassportRepinJob
  include Sidekiq::Job

  def perform(record_id)
    record = CcnPassportVerification.find_by(id: record_id)

    return unless record&.settled?

    submitter = record.submitter

    submitter.with_lock do
      pinned = record.reload.data['pinned'].to_h
      drift = pinned.keys.reject { |uuid| submitter.values[uuid] == pinned[uuid] }

      next if drift.empty?

      Rails.logger.warn("[ccn passport] restored #{drift.size} pinned value(s) for submitter #{submitter.id}")
      submitter.save!
    end
  end
end
