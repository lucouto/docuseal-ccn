# frozen_string_literal: true

# Settles a passport reading that did not finish in time (specs/004-passport-verification, research V10, W15): still
# queued 5 minutes after the upload, or still running 45 seconds after the reading job started, counts as a service
# failure — not against the signer. Scheduled by the upload (queue deadline) and by the read job (running deadline),
# so closing the browser tab never leaves an attempt hanging.
class CcnPassportDeadlineJob
  include Sidekiq::Job

  QUEUE_DEADLINE = 5.minutes
  RUNNING_DEADLINE = 45.seconds

  def perform(record_id, attempt_id)
    record = CcnPassportVerification.find_by(id: record_id)

    return unless record && record.state == 'reading' && record.current_attempt_id == attempt_id

    attempt = Array.wrap(record.data['attempts_log']).find { |a| a['id'] == attempt_id }

    return unless attempt && overdue?(attempt)

    config = begin
      Ccn::PassportVerification.load(record.submitter, create: false)&.last
    rescue Ccn::PassportConfig::Invalid
      nil
    end

    return Ccn::PassportVerification.abandon_attempt!(record, attempt_id) unless config

    Ccn::PassportVerification.service_failure!(record, config, attempt_id)
  end

  private

  def overdue?(attempt)
    if attempt['running_at']
      Time.zone.parse(attempt['running_at']) <= RUNNING_DEADLINE.ago
    else
      Time.zone.parse(attempt['started_at']) <= QUEUE_DEADLINE.ago
    end
  end
end
