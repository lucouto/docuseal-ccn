# frozen_string_literal: true

module Ccn
  # The passport step's state machine (specs/004-passport-verification, data-model §2). Every transition locks the
  # submitter row and the record, re-checks the expected state, revision and attempt/proposal id (research V10), and
  # bumps the revision. Passport values live only in the encrypted record; events carry outcomes, never values.
  #
  # Upstream's own gate does the enforcement: a required `verification` field without a `complete_verification`
  # event makes completion fail with "ID Not Verified" (lib/submitters/submit_values.rb, unchanged).
  module PassportVerification
    Stale = Class.new(StandardError)
    NotAllowed = Class.new(StandardError)

    SIGNATURE_TYPES = %w[signature initials].freeze
    RETRYABLE_VERDICTS = %i[unreadable not_passport].freeze
    LENIENT_OUTCOMES = %i[match_with_doubts unverified_pass].freeze

    module_function

    # [record, config] for a signer whose form carries a passport field; nil when it has none.
    def load(submitter, create: true)
      fields = submitter.submission.template_fields || submitter.submission.template&.fields
      field = Ccn::PassportConfig.field_for_submitter(fields, submitter.uuid)

      return unless field

      config = Ccn::PassportConfig.build(field, fields)
      record = CcnPassportVerification.find_by(submitter_id: submitter.id)
      record ||= create_record!(submitter, config) if create

      [record, config] if record
    end

    def create_record!(submitter, config)
      CcnPassportVerification.create!(submitter:, account_id: submitter.account_id, field_uuid: config.field_uuid)
    rescue ActiveRecord::RecordNotUnique
      CcnPassportVerification.find_by!(submitter_id: submitter.id)
    end

    # Runs the block inside the submitter and record locks once the expectations hold; bumps the revision.
    def transition!(record, from:, revision: nil, attempt_id: nil, proposal_id: nil)
      submitter = record.submitter

      submitter.with_lock do
        record.lock!

        raise Stale if Array.wrap(from).exclude?(record.state)
        raise Stale if revision && record.revision != revision
        raise Stale if attempt_id && record.current_attempt_id != attempt_id
        raise Stale if proposal_id && record.proposal_id != proposal_id

        yield record, submitter

        record.revision += 1
        record.save!
        submitter.save! if submitter.changed?
      end

      record
    end

    # The form's identity values without any side effect (research V18, W14): the snapshot's default values
    # overridden by what the signer's row holds — never Submitters::SubmitValues.merge_default_values.
    def baseline(submitter, config)
      fields = submitter.submission.template_fields || submitter.submission.template.fields
      by_uuid = fields.index_by { |f| f['uuid'] }

      config.field_uuids.transform_values do |uuid|
        value = submitter.values.key?(uuid) ? submitter.values[uuid] : by_uuid.dig(uuid, 'default_value')

        value.to_s
      end.symbolize_keys
    end

    # A new reading attempt: the files are already attached; the read job and the queue deadline are enqueued after
    # commit by the caller.
    def start_attempt!(record, config, attachment_uuids)
      attempt_id = SecureRandom.uuid

      transition!(record, from: %w[pending blocked]) do |r, submitter|
        raise NotAllowed if r.final_block?

        # A resubmitted signer starts with the previous signer's passport file values copied over (research W16).
        submitter.values = submitter.values.except(config.file_field_uuid) if r.uploads_total.zero?

        r.state = 'reading'
        r.blocked_reason = nil if r.blocked_reason.in?(%w[unreadable service_unavailable])
        r.current_attempt_id = attempt_id
        r.attempts += 1
        r.uploads_total += 1
        r.last_upload_at = Time.current
        r.data = r.data.merge('attempts_log' => attempts_log(r) + [{ 'id' => attempt_id,
                                                                     'attachment_uuids' => attachment_uuids,
                                                                     'started_at' => Time.current.iso8601 }])
      end

      attempt_id
    end

    # Applies a Ccn::PassportComparison::Result to the attempt it was computed for.
    def settle!(record, config, attempt_id, result)
      transition!(record, from: 'reading', attempt_id:) do |r, submitter|
        r.current_attempt_id = nil
        r.service_failures = 0
        outcome = settle_reading!(r, submitter, config, attempt_id, result)
        log_attempt!(r, submitter, attempt_id, result.verdict.to_s)
        record_outcome!(r, submitter, *outcome) if outcome
      end
    end

    def settle_reading!(record, submitter, config, attempt_id, result)
      reading = { 'reading' => result.reading&.deep_stringify_keys,
                  'comparison' => Array.wrap(result.comparison).map(&:deep_stringify_keys) }

      return unreadable!(record, submitter, config, attempt_id, reading) if RETRYABLE_VERDICTS.include?(result.verdict)

      record.data = record.data.except('best_unreadable').merge(reading)
      settle_files!(record, submitter, config, attempt_id)
      apply_verdict!(record, submitter, config, result)
    end

    def apply_verdict!(record, submitter, config, result)
      case result.verdict
      when :match, :match_with_doubts
        record.state = 'verified'
        outcome = result.verdict == :match ? :verified : :match_with_doubts
        verify!(record, submitter, config, outcome:, doubtful_fields: Array.wrap(result.doubtful_fields))
      when :differs
        record.state = 'corrections_proposed'
        record.proposal_id = SecureRandom.uuid
        record.data = record.data.merge('proposed' => result.proposed)
        nil
      when :expired, :too_young, :other_person, :needs_review then block!(record, result.verdict.to_s)
      else raise ArgumentError, "Unknown passport verdict: #{result.verdict}"
      end
    end

    def unreadable!(record, submitter, config, attempt_id, reading)
      current = reading.merge('attempt_id' => attempt_id)
      best = [current, best_unreadable(record)].compact.max_by do |candidate|
        [matched_fields(candidate).size, candidate.fetch('comparison').size]
      end

      record.failed_readings += 1
      record.data = record.data.merge(reading, 'best_unreadable' => best)
      outcome = retry_or_pass!(record, submitter, config, attempt_id, failures: record.failed_readings, best:,
                                                                      reason: 'unreadable')

      settle_files!(record, submitter, config, outcome ? attempt_id : best.fetch('attempt_id')) unless record.settled?

      outcome
    end

    def best_unreadable(record)
      return record.data['best_unreadable'] if record.data.key?('best_unreadable')
      return if record.data['comparison'].blank?

      # On an upgrade, reuse the last saved unreadable reading and its files.
      attempt = attempts_log(record).rfind do |entry|
        entry['outcome'] == 'unreadable' && entry['attachment_uuids'] == record.data['settled_attachment_uuids']
      end
      record.data.slice('reading', 'comparison').merge('attempt_id' => attempt['id']) if attempt
    end

    def passport_recognised?(reading)
      Array.wrap(reading&.dig('comparison')).any?
    end

    def matched_fields(reading)
      Array.wrap(reading&.dig('comparison')).select { |row| row['status'] == 'match' }.pluck('field')
    end

    def retry_or_pass!(record, submitter, config, attempt_id, failures:, best:, reason:)
      record.state = 'pending'
      capped = cap!(record, config)
      if capped
        record.data = record.data.except('best_unreadable')
        return capped
      end
      return if failures < config.fail_threshold

      # Only a document recognised as a passport may pass leniently (Luciano, 2026-12-05: « bloquer tout ce qui n'est
      # pas un passeport »). No passport ever recognised (other document, nothing read, service down) => block.
      unless passport_recognised?(best)
        record.data = record.data.except('best_unreadable')
        return block!(record, reason)
      end

      record.state = 'verified'
      reading = { 'reading' => best&.dig('reading'), 'comparison' => Array.wrap(best&.dig('comparison')) }
      record.data = record.data.except('best_unreadable').merge(reading)
      settle_files!(record, submitter, config, best&.dig('attempt_id') || attempt_id)
      doubtful_fields = Ccn::PassportConfig::COMPARED_KEYS - matched_fields(best)
      verify!(record, submitter, config, outcome: :unverified_pass, method: 'lenient', doubtful_fields:)
    end

    # The last allowed attempt settled without success (research V23): final block.
    def cap!(record, config)
      return if record.settled? || record.state == 'corrections_proposed' || record.final_block?
      return if record.attempts < config.max_attempts && record.uploads_total < max_uploads

      block!(record, 'attempts_exhausted')
    end

    def max_uploads
      15
    end

    def block!(record, reason)
      record.state = 'blocked'
      record.blocked_reason = reason

      [:blocked, reason]
    end

    def verify!(record, submitter, config, outcome:, corrected_fields: [], method: 'passport', doubtful_fields: [],
                extra: {})
      only = Ccn::PassportConfig::COMPARED_KEYS - doubtful_fields if LENIENT_OUTCOMES.include?(outcome)
      pin!(record, submitter, config, keep_blank: method == 'staff', only:)
      record.data = record.data.merge('doubtful_fields' => doubtful_fields)
      SubmissionEvent.create!(submitter:, event_type: 'complete_verification',
                              data: { method:, outcome:, corrected_fields:, doubtful_fields: }.merge(extra))

      [outcome, nil]
    end

    # The identity the outcome confirmed, restored on every later save (Ccn::PassportPin, research V1).
    # keep_blank: after a staff validation, a blank identity field stays blank (review C) — the signer cannot fill it.
    def pin!(record, submitter, config, keep_blank: false, only: nil)
      # The effective values: a pre-filled identity may live only in the snapshot's default values.
      values = baseline(submitter, config)
      values = values.slice(*only.map(&:to_sym)) if only
      identity = values.to_h { |key, value| [config.mapped_uuid(key), value] }
      pinned = identity.merge(config.file_field_uuid => submitter.values[config.file_field_uuid])
      pinned = keep_blank ? pinned.transform_values(&:to_s) : pinned.compact_blank

      record.data = record.data.merge('pinned' => pinned)

      ActiveRecord.after_all_transactions_commit do
        CcnPassportRepinJob.perform_in(5.seconds, record.id)
        CcnPassportRepinJob.perform_in(60.seconds, record.id)
      end
    end

    def settle_files!(record, submitter, config, attempt_id)
      log = attempts_log(record)
      current = log.find { |a| a['id'] == attempt_id }
      uuids = Array.wrap(current&.dig('attachment_uuids'))

      log.each { |a| a['superseded_at'] ||= Time.current.iso8601 unless a['id'] == attempt_id }

      record.data = record.data.merge('attempts_log' => log, 'settled_attachment_uuids' => uuids)
      submitter.values = submitter.values.merge(config.file_field_uuid => uuids)

      return if log.size < 2

      ActiveRecord.after_all_transactions_commit do
        CcnPassportPurgeJob.perform_in(CcnPassportPurgeJob::RETENTION + 1.hour, record.id)
      end
    end

    # accept / refuse a proposal (contracts/signer-api.md). Values come from the stored reading, never the request.
    def decide!(record, config, proposal_id, decision)
      transition!(record, from: 'corrections_proposed', proposal_id:) do |r, submitter|
        r.decided_at = Time.current
        r.proposal_id = nil

        if decision == 'accept'
          apply_corrections!(r, submitter, config)
        else
          record_outcome!(r, submitter, *block!(r, 'refused'))
        end
      end
    end

    def apply_corrections!(record, submitter, config)
      proposed = record.data['proposed'].to_h
      values = proposed.to_h { |key, value| [config.mapped_uuid(key), value] }.compact

      submitter.values = clear_signatures(submitter).merge(values)
      record.state = 'corrected'
      verify!(record, submitter, config, outcome: :corrected, corrected_fields: proposed.keys)
      record_outcome!(record, submitter, :corrected, nil)
      ActiveRecord.after_all_transactions_commit { SearchEntries.enqueue_reindex(submitter) }
    end

    # A signature drawn before the corrections must not end up on the corrected document (research W11).
    def clear_signatures(submitter)
      fields = submitter.submission.template_fields || submitter.submission.template.fields
      uuids = fields.select { |f| f['submitter_uuid'] == submitter.uuid && SIGNATURE_TYPES.include?(f['type']) }
                    .pluck('uuid')

      submitter.values.except(*uuids)
    end

    # The reading service failed or the attempt ran past its deadline: not counted against the signer (FR-021).
    def service_failure!(record, config, attempt_id)
      transition!(record, from: 'reading', attempt_id:) do |r, submitter|
        r.current_attempt_id = nil
        r.attempts -= 1
        r.service_failures += 1
        log_attempt!(r, submitter, attempt_id, 'service_unavailable')

        best = best_unreadable(r)
        best = nil if best&.dig('comparison').blank?
        outcome = retry_or_pass!(r, submitter, config, attempt_id, failures: r.service_failures, best:,
                                                                   reason: 'service_unavailable')
        record_outcome!(r, submitter, *outcome) if outcome
      end
    rescue Stale
      record
    end

    # The configuration cannot be read any more (no snapshot and the live template changed — review A, item 7):
    # the attempt is dropped without counting against the signer instead of staying in `reading` for ever.
    def abandon_attempt!(record, attempt_id)
      transition!(record, from: 'reading', attempt_id:) do |r|
        r.current_attempt_id = nil
        r.attempts -= 1
        r.state = 'pending'
      end
    rescue Stale
      record
    end

    # Staff validation after "Needs review" (contracts/staff-api.md, research V9, W4, W17).
    def staff_validate!(record, config, user:, name:, note:)
      return record if record.state == 'staff_validated'

      transition!(record, from: CcnPassportVerification::STATES - %w[staff_validated]) do |r, submitter|
        raise NotAllowed if r.policy_block?

        r.state = 'staff_validated'
        r.blocked_reason = nil
        r.current_attempt_id = nil
        r.proposal_id = nil
        r.validated_by_user_id = user.id
        r.validated_by_name = name.to_s.first(100).presence
        r.validation_note = note.to_s.first(500).presence
        r.validated_at = Time.current
        verify!(r, submitter, config, outcome: :staff_validated, method: 'staff',
                                      extra: { validated_by_user_id: user.id, validated_by_name: r.validated_by_name })
      end
    end

    def log_attempt!(record, submitter, attempt_id, outcome)
      log = attempts_log(record)
      entry = log.find { |a| a['id'] == attempt_id }
      entry['outcome'] = outcome if entry

      record.data = record.data.merge('attempts_log' => log)
      SubmissionEvent.create!(submitter:, event_type: 'start_verification',
                              data: { method: 'passport', attempt: record.attempts, outcome: })
    end

    # Stores the webhook payload at the transition (research V16, W8); the job sends exactly this. One blocked
    # outcome per reason per signer (FR-023).
    def record_outcome!(record, submitter, outcome, blocked_reason)
      outcomes = Array.wrap(record.outcomes)

      return if outcome == :blocked && outcomes.any? { |o| o['blocked_reason'] == blocked_reason }

      event_id = SecureRandom.uuid

      record.outcomes = outcomes + [{ 'event_id' => event_id, 'revision' => record.revision + 1,
                                      'outcome' => outcome.to_s, 'blocked_reason' => blocked_reason,
                                      'payload' => Ccn::PassportWebhookPayload.build(record, submitter, outcome.to_s,
                                                                                     blocked_reason),
                                      'deliveries' => {} }]

      ActiveRecord.after_all_transactions_commit do
        CcnSendPassportWebhookJob.perform_async('record_id' => record.id, 'event_id' => event_id)
      end
    end

    def attempts_log(record)
      Array.wrap(record.data['attempts_log']).map(&:dup)
    end
  end
end
