# Data model — 004 passport verification

Revised after review round 1 (research V1–V24): state in its own table (V7), configuration on the field (V12), pinned
identity (V1). One **additive** migration; the stock image still boots on the schema (Constitution III).

## 1. Configuration — the verification field's `preferences`

The template carries exactly one field per signer:
`{ "type": "verification", "readonly": true, "required": true, "preferences": { "ccn_method": "passport", "ccn_passport": { … } } }`
with an area on page 3 (the result PDF prints "Verified" there). Because it is part of the field, the configuration is
snapshotted into `submission.template_fields` with every submission (old forms keep their own copy — V12).

| Key in `ccn_passport` | Type | Example (template 10) | Rule |
|---|---|---|---|
| `fields.surname` | field name | `SURNAME` (FR: `NOM`) | exists, same submitter, `readonly: true`, no formula, no conditions |
| `fields.first_names` | field name | `First names` (FR: `Prénoms`) | idem |
| `fields.birth_date` | field name | `Date of birth` (FR: `Date de naissance`) | date field, idem |
| `fields.passport_number` | field name | `Passport number` (FR: `Numéro de passeport`) | idem |
| `fields.expiry` | field name | `Passport valid until` (FR: `Passeport valable jusqu au`) | date field, idem |
| `fields.nationality` | field name | `Nationality` (FR: `Nationalité`) | display only (FR-011) |
| `fields.passport_file` | field name | `Passport photo` (FR: `Photo du passeport`) | `file` field, `readonly: true` |
| `min_expiry` | ISO date | `2028-02-10` (Pack 1) / `2028-02-08` (Pack 2) | FR-019 |
| `max_birth_date` | ISO date | `2008-12-31` | FR-019 |
| `fail_threshold` | integer 1–50 | `3` | FR-020 |
| `max_attempts` | integer 1–50 | `10` | FR-022 |
| `test` | boolean | `true` on the test template only | n8n dry run (FR-026) |

Template-level validation (on `PUT /api/templates/{id}` through the fork's template hook, run **after** the fields
update): exactly one such field per signer; single-submitter template (V8); account `allow_to_delegate` not true (V4);
every rule in the table. Invalid → 422 translated.

## 2. Per-signer state — table `ccn_passport_verifications` (new, additive)

| Column | Type | Notes |
|---|---|---|
| `id` | bigint PK | |
| `submitter_id` | bigint, unique, FK `submitters` `ON DELETE CASCADE` (W10) | one row per signer; never copied by delegation/resubmit (V4, V19) |
| `account_id` | bigint, indexed | scoping, concurrency counter |
| `field_uuid` | string | the verification field |
| `state` | string | `pending reading verified corrections_proposed corrected blocked staff_validated` |
| `blocked_reason` | string, null | `refused unreadable service_unavailable expired too_young other_person attempts_exhausted needs_review` |
| `revision` | integer | +1 on every transition; checked under lock (V10) |
| `attempts` | integer | readings sent (service failures not counted) |
| `uploads_total` | integer | every upload incl. refunded ones; hard cap 15 (W9) |
| `failed_readings` | integer | consecutive unreadable readings |
| `service_failures` | integer | consecutive service failures |
| `current_attempt_id` | uuid, null | set while `reading` |
| `proposal_id` | uuid, null | set while `corrections_proposed` (V10) |
| `data` | text, `encrypts` | JSON: `reading`, `comparison`, `proposed`, `pinned` (identity snapshot, V1), `settled_attachment_uuids`, `attempts_log[]` (id, attachment_uuids, started_at, outcome, superseded_at) |
| `outcomes` | text, `encrypts` | JSON array `{event_id, revision, outcome, blocked_reason, payload (attachment **ids**, no URLs), deliveries{webhook_url_id → delivered_at}}` (V16, W8) |
| `validated_by_user_id` | bigint, null | staff validation actor from the API token (V9) |
| `validated_by_name`, `validation_note` | string, null | display name ≤ 100, note ≤ 500 |
| `decided_at`, `validated_at` | datetime, null | |
| timestamps | | |

Bounds before storage: strings ≤ 200 chars, ISO dates, confidences rounded to 3 decimals. No passport value in logs,
events or `submitter.preferences`.

### State transitions (all under `with_lock`, each checks the expected state, `revision` and attempt/proposal id)

```text
pending ──upload──▶ reading                                        (≥ 20 s since last upload, < max_attempts)
reading ──match─────────────────────────────────────────▶ verified           (complete_verification, method passport)
reading ──policy block: expired | too_young | other_person─▶ blocked (final)
reading ──any compared field unreadable or conflicting files─▶ pending (retake) | blocked(unreadable) at fail_threshold
reading ──clear differences only─────────────────────────▶ corrections_proposed (new proposal_id)
reading ──service error or deadline (45 s, scheduled job)─▶ pending | blocked(service_unavailable) at 2nd consecutive
corrections_proposed ──accept(proposal_id)──▶ corrected   (values written, pinned, reindex, complete_verification)
corrections_proposed ──refuse(proposal_id)──▶ blocked(refused) (final)
blocked(unreadable | service_unavailable) ──upload──▶ reading
any non-final ──the last allowed attempt settled without success──▶ blocked(attempts_exhausted) (final)
staff API (admin) ──▶ staff_validated   (refused when blocked_reason ∈ expired, too_young, other_person)
```

## 3. Pin (V1)

`Ccn::PassportPin` (concern included in `Submitter`): `before_save`, when the row's state ∈ `verified`, `corrected`,
`staff_validated`, sets `values[uuid]` of every mapped identity field back to `data.pinned`. `pinned` = the baseline at
verification (match), the corrected values (corrected), or the values at validation time (staff_validated); it also
holds the settled `Passport photo` value (W16) and, after an accepted correction, empty `signature`/`initials` values
until the signer saves new ones after `decided_at` (fresh signature — W11). Transitions lock the submitter row; a
re-pin job at +5 s and +60 s repairs any drift from a racing save (W1, residual window accepted).

## 4. Submission events (existing enum)

| Event | When | `data` |
|---|---|---|
| `start_verification` | each reading attempt settles | `{ method: 'passport', attempt, outcome }` — no personal values |
| `complete_verification` | verified, corrected, staff_validated | `{ method: 'passport'|'staff', corrected_fields: [...], validated_by_user_id?, validated_by_name? }` |

The audit trail prints "Identity verification: Verified" (upstream, unchanged — V20).

## 5. Submitter values written by the server

- `corrected`: `values[uuid(fields.X)] = reading.X` for each proposed field (date fields ISO), then pinned.
- any settled outcome: `values[uuid(fields.passport_file)] = settled_attachment_uuids`.
- The verification field's value is set by upstream at completion ("Verified"); signers cannot post it (read-only, V6).

## 6. Notion registration record (n8n side)

Existing: `Stage`, `Decision`, `Passport check`, `Passport fix` (incl. `confirmed`), `Notes`, `Signed PDF`.
Approved additions (Luciano 2026-11-28): Stage option **Blocked**; checkbox **Passport validated by staff**; option
**Corrected** on `Passport check`. Added by review round 1 (V15, plain text, inside the same approval scope of making
the flow work — confirm with Luciano at T047): **Blocked submitter** (DocuSeal submitter id) and **Replacement
submission** (id of the corrected form being sent).
