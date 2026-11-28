# Contract — signer endpoints (used by the signing page)

Public, authorised by the submitter slug exactly like upstream `POST /api/attachments`
(`Api::AttachmentsController`): same `can_upload?` checks (not declined, not completed, submission not archived or
expired, template not archived) plus `Submitters::AuthorizedForForm` (2FA/e-mail verification when the template
requires it). Every error is a translated JSON 422 (`{ "error": "<i18n message>", "code": "<code>" }`), never a 500.
Documented in `docs/openapi-ccn.json` under tag `ccn-signer`.

Base: `/api/ccn/passport_verification`

## GET `/api/ccn/passport_verification?submitter_slug=…&field_uuid=…`

Returns the signer's current state (polled every 2 s while `reading`).

```json
{
  "state": "corrections_proposed",
  "attempts": 2, "max_attempts": 10,
  "comparison": [
    { "field": "surname", "label": "SURNAME", "form_value": "DUPONT", "passport_value": "DUPONT", "status": "match" },
    { "field": "first_names", "label": "First names", "form_value": "Marie", "passport_value": "Marie Claire", "status": "differs" },
    { "field": "passport_number", "label": "Passport number", "form_value": "12AB3456", "passport_value": "12AB34567", "status": "differs" }
  ],
  "nationality": "FRA",
  "blocked_reason": null,
  "message": "<translated text for the current state>"
}
```

`comparison` and `nationality` are present only after a successful reading. Passport values are returned only to the
holder of the slug (they are the signer's own data, already on the form).

## POST `/api/ccn/passport_verification/attachments` (multipart)

The path ends in `/attachments` on purpose: `ApiPathConsiderJsonMiddleware` forces every other `/api` request to
JSON, which would break multipart (research V5).

Fields: `submitter_slug`, `field_uuid`, `files[]` (1–3 files). Starts a reading.

| Check (in order) | Failure code |
|---|---|
| field is a `verification` field with `ccn_method: passport` of this submitter | `invalid_field` |
| state allows an upload (not verified / corrected / staff_validated / final block) | `not_allowed` |
| attempts < max_attempts | `attempts_exhausted` |
| no reading already running | `reading_in_progress` |
| request `CONTENT_LENGTH` ≤ 25 MB (checked before the body is parsed) | `file_too_large` |
| ≥ 20 s since the signer's previous upload | `too_soon` |
| each file: type in JPEG, PNG, HEIC/HEIF, PDF (by content, Marcel); size ≤ 15 MB; image ≤ 40 MP; PDF ≤ 10 pages | `invalid_file` / `file_too_large` |

Success `202 { "state": "reading", "attempt_id": "…" }`. Files are stored with `Submitters.create_attachment!`
(unchanged upstream helper); the reading job and a deadline job (`perform_in 45 s`) are enqueued. At most 3 readings run
per account at once; others wait in the queue (state stays `reading`).

## POST `/api/ccn/passport_verification/decision`

Body: `{ "submitter_slug", "field_uuid", "proposal_id", "decision": "accept" | "refuse" }`. Allowed only in
`corrections_proposed` with the current `proposal_id` (a stale tab gets `not_allowed`). The body carries **no values**: on `accept` the server writes `proposed` from its own stored
reading (FR-016). Concurrent calls: the first wins (`with_lock`); later ones get `not_allowed`.

- `accept` → `200 { "state": "corrected" }`; the page reloads to show the new values.
- `refuse` → `200 { "state": "blocked", "blocked_reason": "refused" }`.

## Client contract with `form.vue`

The component implements `submit()` returning a promise that resolves only when GET reports `verified`, `corrected`
or `staff_validated`. It renders **no** `values[<field_uuid>]` input: the verification field is `readonly: true`, so
upstream's `validate_value!` rejects any posted value and only the `complete_verification` event satisfies the gate
(research V6). GET also returns `proposal_id` while `corrections_proposed`.
