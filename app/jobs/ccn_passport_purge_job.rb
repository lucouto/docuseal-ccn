# frozen_string_literal: true

# Removes the files of superseded passport attempts (specs/004-passport-verification, FR-009, research V16, W8):
# only once the attempt has been superseded for RETENTION and every outcome that references its files was answered
# 2xx by every subscribed webhook URL. Scheduled when an attempt is superseded; re-schedules itself while an
# outcome is still undelivered.
class CcnPassportPurgeJob
  include Sidekiq::Job

  RETENTION = 7.days

  def perform(record_id)
    record = CcnPassportVerification.find_by(id: record_id)

    return unless record

    keep = Array.wrap(record.data['settled_attachment_uuids'])
    log = Array.wrap(record.data['attempts_log'])
    due = log.select { |a| a['superseded_at'] && Time.zone.parse(a['superseded_at']) <= RETENTION.ago }
    uuids = due.flat_map { |a| Array.wrap(a['attachment_uuids']) } - keep

    return if uuids.empty?
    return self.class.perform_in(1.day, record_id) if undelivered?(record, uuids)

    record.submitter.attachments.where(uuid: uuids).find_each(&:purge_later)
  end

  private

  def undelivered?(record, uuids)
    Array.wrap(record.outcomes).any? do |outcome|
      Array.wrap(outcome.dig('payload', 'attachment_uuids')).intersect?(uuids) &&
        outcome['deliveries'].to_h.values.any?(&:nil?)
    end
  end
end
