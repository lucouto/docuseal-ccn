# frozen_string_literal: true

module Ccn
  # The `ccn.passport_verification` payload (contracts/webhook-ccn-passport-verification.md). `build` is called at the
  # transition and stored with the outcome; `for_delivery` adds the event id, revision and freshly minted file URLs at
  # each send (research V16, W8). No signing slug, no URL in the stored payload.
  module PassportWebhookPayload
    FILE_URL_TTL = 24.hours

    module_function

    def build(record, submitter, outcome, blocked_reason)
      submission = submitter.submission
      template = submission.template
      config = Ccn::PassportVerification.load(submitter, create: false)&.last
      reading = record.data['reading']
      message_state = outcome == 'unverified_pass' ? outcome : record.state

      {
        'outcome' => outcome,
        'doubtful_fields' => record.doubtful_fields,
        'blocked_reason' => blocked_reason,
        'submitter' => submitter.as_json(only: %i[id external_id email name]),
        'submission_id' => submission.id,
        'template' => { 'id' => template&.id, 'name' => template&.name, 'test' => config&.test == true },
        'attempts' => record.attempts,
        'comparison' => record.data['comparison'],
        'corrected' => outcome == 'corrected' ? record.data['proposed'] : nil,
        'reading' => reading.presence && reading.except('confidence', 'clear'),
        'signer_message' => signer_message(message_state, blocked_reason, config&.min_expiry),
        'attachment_uuids' => Array.wrap(record.data['settled_attachment_uuids'])
      }.compact
    end

    def for_delivery(outcome_entry, submitter)
      payload = outcome_entry['payload'].dup
      uuids = Array.wrap(payload.delete('attachment_uuids'))
      attachments = submitter.attachments.where(uuid: uuids).preload(:blob)

      payload.merge(
        'event_id' => outcome_entry['event_id'],
        'revision' => outcome_entry['revision'],
        'passport_files' => attachments.map do |attachment|
          { 'name' => attachment.filename.to_s,
            'url' => ActiveStorage::Blob.proxy_url(attachment.blob, expires_at: FILE_URL_TTL.from_now.to_i) }
        end
      )
    end

    # What the signer was shown, in both languages of the WYD forms.
    def signer_message(state, blocked_reason, min_expiry)
      key = blocked_reason ? "ccn_passport_msg_blocked_#{blocked_reason}" : "ccn_passport_msg_#{state}"
      date = min_expiry&.strftime('%d/%m/%Y').to_s

      %w[en fr].index_with { |locale| I18n.t(key, locale:, date:, default: '') }
    end
  end
end
