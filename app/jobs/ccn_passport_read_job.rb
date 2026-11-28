# frozen_string_literal: true

# Reads one passport attempt (specs/004-passport-verification, research R6, W15): every file of the attempt goes to
# Azure Document Intelligence (Ccn::PassportReader), the results are compared with the form (Ccn::PassportComparison)
# and the attempt is settled. At most LEASES readings run per account at once (expiring Redis leases); a busy
# account re-enqueues in 10 s. A job that comes back after its attempt was settled, timed out or replaced does
# nothing: settlement re-checks the attempt id under lock.
class CcnPassportReadJob
  include Sidekiq::Job

  LEASES = 3
  LEASE_TTL = 60
  RUNNING_DEADLINE = 45.seconds

  def perform(record_id, attempt_id)
    record = CcnPassportVerification.find_by(id: record_id)

    return unless record && record.state == 'reading' && record.current_attempt_id == attempt_id

    lease = acquire_lease(record.account_id)

    return self.class.perform_in(10.seconds, record_id, attempt_id) unless lease

    begin
      read(record, attempt_id)
    ensure
      release_lease(lease)
    end
  end

  private

  def read(record, attempt_id)
    submitter = record.submitter
    config = load_config(submitter)

    return Ccn::PassportVerification.abandon_attempt!(record, attempt_id) unless config

    deadline = Time.current + RUNNING_DEADLINE

    mark_running(record, attempt_id)
    CcnPassportDeadlineJob.perform_in(RUNNING_DEADLINE + 5.seconds, record.id, attempt_id)

    results = attempt_attachments(record, submitter, attempt_id).map do |attachment|
      Ccn::PassportReader.call(attachment.download, content_type: attachment.content_type, deadline:)
    rescue Ccn::PassportReader::FileTooLarge, Ccn::PassportReader::InvalidImage
      nil
    end

    result = Ccn::PassportComparison.call(analyze_results: results.compact,
                                          baseline: Ccn::PassportVerification.baseline(submitter, config),
                                          config: { min_expiry: config.min_expiry,
                                                    max_birth_date: config.max_birth_date })

    Ccn::PassportVerification.settle!(record, config, attempt_id, result)
  rescue Ccn::PassportReader::ServiceUnavailable
    Ccn::PassportVerification.service_failure!(record, config, attempt_id)
  rescue Ccn::PassportVerification::Stale
    nil
  end

  def load_config(submitter)
    Ccn::PassportVerification.load(submitter, create: false)&.last
  rescue Ccn::PassportConfig::Invalid
    nil
  end

  def attempt_attachments(record, submitter, attempt_id)
    attempt = Array.wrap(record.data['attempts_log']).find { |a| a['id'] == attempt_id }

    submitter.attachments.where(uuid: Array.wrap(attempt&.dig('attachment_uuids'))).preload(:blob)
  end

  def mark_running(record, attempt_id)
    record.with_lock do
      log = Array.wrap(record.data['attempts_log']).map(&:dup)
      entry = log.find { |a| a['id'] == attempt_id }
      entry['running_at'] = Time.current.iso8601 if entry

      record.update!(data: record.data.merge('attempts_log' => log))
    end
  end

  def acquire_lease(account_id)
    token = SecureRandom.hex(8)

    LEASES.times do |slot|
      key = "ccn:passport:lease:#{account_id}:#{slot}"

      return [key, token] if Sidekiq.redis { |redis| redis.set(key, token, nx: true, ex: LEASE_TTL) }
    end

    nil
  end

  def release_lease((key, token))
    Sidekiq.redis do |redis|
      redis.call('EVAL', "if redis.call('get', KEYS[1]) == ARGV[1] then return redis.call('del', KEYS[1]) end " \
                         'return 0', 1, key, token)
    end
  end
end
