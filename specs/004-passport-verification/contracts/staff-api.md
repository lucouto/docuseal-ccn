# Contract — staff endpoint (n8n, admin API token)

Header `X-Auth-Token` (account admin, same as every `/api` call). Documented in `docs/openapi-ccn.json`.

## POST `/api/ccn/submitters/{id}/passport_verification`

Marks the signer's passport step as validated by staff (US7, FR-029–FR-031).

```json
{ "status": "staff_validated", "origin_submitter_id": 412, "origin_revision": 7,
  "validated_by": "Agnès M.", "note": "Passport checked in Drive against Notion" }
```

| Rule | Failure |
|---|---|
| request authenticated by `X-Auth-Token` (not a session) and the token's user has role `admin` exactly (editors, viewers, integration, superadmin → 403; research V9, W17) | 403 |
| origin submitter (the blocked one) not blocked for a policy reason and still at `origin_revision` (W4) | 422 `final_policy_block` / `stale_origin` |
| submitter belongs to the token's account | 404 |
| state not blocked for a policy reason (`expired`, `too_young`, `other_person`) | 422 `final_policy_block` |
| submitter's template has a `ccn_method: passport` verification field | 422 `no_passport_step` |
| submitter not completed | 422 `form_completed` |
| `validated_by` (display name) ≤ 100 chars, `note` ≤ 500 | 422 `invalid_value` |
| `origin_submitter_id` given and ≠ this signer: it exists in the account, is `blocked`, and its revision equals `origin_revision` (required) | 422 `stale_origin` |

Effect: state `staff_validated`; `validated_by_user_id` = the token's user (the authenticated actor, not the caller's
claim), `validated_by_name`, `validation_note`, `validated_at` stored in `ccn_passport_verifications`; identity pinned
with the current values; `complete_verification` event `{ method: 'staff', validated_by_user_id, validated_by_name }`;
no webhook. The audit trail shows "Identity verification: Verified" (upstream; the actor is in the staff GET, not in
the signed audit — research V20).
Idempotent: a second call returns 200 with the existing state.

Response `200 { "state": "staff_validated", "validated_at": "…" }`.

## GET `/api/ccn/submitters/{id}/passport_verification`

Not the signer payload: `outcome`, `state`, `revision`, `blocked_reason`, `attempts`, `max_attempts`, plus `reading`, `blocked_reason`, `pinned` (identity confirmed by the outcome = `Passport fix.confirmed` for WF2), `validated_by_user_id`, `validated_by_name`, `validated_at`, history of attempts (outcome only); `outcome: "none"` when the signer has no verification yet (WF2 alert, W13). For
support tooling and the gate scripts.

## Template configuration

No new endpoint: the configuration lives in the verification **field's** `preferences.ccn_passport` (data-model §1), set with GET → modify → PUT of the full `fields` list of `PUT /api/templates/{id}`; validated on the final field list before save.
