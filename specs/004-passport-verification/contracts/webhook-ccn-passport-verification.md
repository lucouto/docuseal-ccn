# Contract — webhook event `ccn.passport_verification`

Sent by `Ccn::SendPassportWebhookJob` through upstream `SendWebhookRequest.call`: same body envelope, headers
(secret headers of the webhook URL, `X-Docuseal-Signature` HMAC), 15 s read timeout as `form.*` events; the retry policy is the feature's own (below). Delivered to the **owning account's** webhook URLs (`WebhookUrl.where(account_id:)`, no linked-account fallback) whose
`events` contain `ccn.passport_verification` (configured through `POST /api/ccn/webhooks`). Retry budget: attempts
0–10, at most 11 sends, `2**attempt` minutes apart. Manual replay from the settings page is not supported for `ccn.*`
events. The payload is built and stored when the outcome happens; the job sends that stored payload, so a later
attempt never changes what an earlier event says (research V16).

One event per outcome: `verified`, `match_with_doubts`, `unverified_pass`, `corrected`, `blocked` (once per
`blocked_reason` per signer). Staff validation and retake advice do not emit a webhook.

```json
{
  "event_type": "ccn.passport_verification",
  "timestamp": "2026-12-03T10:15:00Z",
  "data": {
    "event_id": "6f1c…",
    "revision": 7,
    "outcome": "blocked",
    "doubtful_fields": [],
    "blocked_reason": "refused",
    "submitter": { "id": 412, "external_id": "34567891", "email": "…", "name": "DUPONT Marie" },
    "submission_id": 160,
    "template": { "id": 12, "name": "TEST — Registration form WYD 2027 — Pack 1 (EN)", "test": true },
    "attempts": 2,
    "comparison": [ { "field": "first_names", "form_value": "Marie", "passport_value": "Marie Claire", "status": "differs" } ],
    "corrected": { "first_names": "Marie Claire" },
    "reading": { "surname": "DUPONT", "first_names": "Marie Claire", "birth_date": "2004-05-17",
                 "passport_number": "12AB34567", "expiry": "2031-09-01", "nationality": "FRA" },
    "signer_message": { "en": "<what the signer saw>", "fr": "<ce que la personne a vu>" },
    "passport_files": [ { "name": "IMG_1234.HEIC", "url": "<signed storage URL, expires in 24 h>" } ]
  }
}
```

- Delivery states per webhook URL: a timestamp (2xx), `dropped` (URL removed or unsubscribed since), `failed`
  (11 sends without 2xx) — all final for the file purge.
- `corrected` present only for `outcome: corrected` (the values written to the form = the values n8n writes to
  Billetweb).
- `doubtful_fields` lists the unconfirmed comparison field names on a `match_with_doubts` or `unverified_pass` outcome. Other outcomes carry an empty list.
- `reading` is absent when nothing could be read.
- `submitter.external_id` = Billetweb attendee id set by WF1 (lookup key of the Notion record). No signing slug.
- `event_id` is the idempotency key: WF5 ignores an `event_id` it has already processed; a `revision` lower than the
  last one processed for that submitter is ignored for Notion/Billetweb writes.
- `passport_files` URLs are minted at each send (valid 24 h from that send; the stored payload keeps attachment ids — W8); the files themselves are kept at least 7 days after supersession and never
  purged before every subscribed URL answered 2xx. WF5 answers only after Drive and Notion are written, so a 2xx means
  filed. Manual resend of `ccn.*` events: `/api/ccn/webhooks/.../resend` returns 422 `{error}`; do not use the
  settings page Resend for them (upstream handler, W19).

## n8n handling (WF5 "Passport outcomes")

| outcome | Drive | Notion | Billetweb | Support |
|---|---|---|---|---|
| `verified` | — | `Passport check = Match`, note | — | — |
| `corrected` | — | `Passport check = Corrected`, Name, note with the corrections | `update_order` with `corrected` (**dry run** when `template.test`) | — |
| `blocked` | file `passport_files` into the person's folder | `Stage = Blocked`, `Passport check`, `Passport fix`, reason in Notes | — | Brevo e-mail to contact@wyd2027.org (full details + Notion and Drive links) and one line in #registrations (no passport values) |

Order for `blocked`: Drive → Notion → e-mail/Slack (FR-028).
