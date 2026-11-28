# frozen_string_literal: true

# Delivers one stored `ccn.passport_verification` outcome (contracts/webhook-ccn-passport-verification.md) through
# upstream's SendWebhookRequest (envelope, secret headers, HMAC signature, webhook event log — unchanged).
# First run fans out to the owning account's subscribed URLs (no linked-account fallback, research V16); each URL
# then retries on its own: attempts 0–10, at most 11 sends, 2**attempt minutes apart (W19).
class CcnSendPassportWebhookJob
  include Sidekiq::Job

  sidekiq_options queue: :webhooks

  EVENT_TYPE = 'ccn.passport_verification'
  MAX_ATTEMPT = 10

  def perform(params = {})
    record = CcnPassportVerification.find_by(id: params['record_id'])

    return unless record

    if params['webhook_url_id']
      deliver(record, params)
    else
      fan_out(record, params['event_id'])
    end
  end

  private

  def fan_out(record, event_id)
    urls = WebhookUrl.where(account_id: record.account_id).select { |url| url.events.include?(EVENT_TYPE) }

    update_deliveries(record, event_id) { |deliveries| urls.each { |url| deliveries[url.id.to_s] ||= nil } }

    urls.each do |url|
      self.class.perform_async('record_id' => record.id, 'event_id' => event_id, 'webhook_url_id' => url.id,
                               'attempt' => 0)
    end
  end

  def deliver(record, params)
    webhook_url = WebhookUrl.find_by(id: params['webhook_url_id'], account_id: record.account_id)
    entry = Array.wrap(record.outcomes).find { |o| o['event_id'] == params['event_id'] }

    return if entry.nil?

    # A URL removed or unsubscribed since the fan-out will never answer: a final state, so the purge job does not
    # keep the files forever waiting for it (review A, item 4).
    if webhook_url.nil? || webhook_url.url.blank? || webhook_url.events.exclude?(EVENT_TYPE)
      return mark_delivery(record, entry, params['webhook_url_id'], 'dropped')
    end

    attempt = params['attempt'].to_i

    ActiveStorage::Current.url_options = Docuseal.default_url_options

    resp = SendWebhookRequest.call(webhook_url, event_type: EVENT_TYPE, event_uuid: entry['event_id'],
                                                record: record.submitter, attempt:,
                                                data: Ccn::PassportWebhookPayload.for_delivery(entry, record.submitter))

    if (resp && resp.status.to_i < 400) || already_delivered?(webhook_url, entry)
      mark_delivery(record, entry, webhook_url.id, Time.current.iso8601)
    elsif attempt < MAX_ATTEMPT
      self.class.perform_in((2**attempt).minutes, params.merge('attempt' => attempt + 1))
    else
      mark_delivery(record, entry, webhook_url.id, 'failed')
    end
  end

  # SendWebhookRequest returns nil for an automated retry of an event it already delivered (review A, item 8).
  def already_delivered?(webhook_url, entry)
    WebhookEvent.exists?(webhook_url:, uuid: entry['event_id'], status: 'success')
  end

  def mark_delivery(record, entry, webhook_url_id, value)
    update_deliveries(record, entry['event_id']) { |deliveries| deliveries[webhook_url_id.to_s] = value }
  end

  def update_deliveries(record, event_id)
    record.with_lock do
      outcomes = Array.wrap(record.outcomes).map(&:dup)
      entry = outcomes.find { |o| o['event_id'] == event_id }

      next unless entry

      entry['deliveries'] = entry['deliveries'].to_h.dup
      yield entry['deliveries']
      record.update!(outcomes:)
    end
  end
end
