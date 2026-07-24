# Resource Templates T4b — User Upload (BYOD) Design (HARDENED)

> Status: **DESIGN — awaiting zuka-legal (DPPA) + zuka-security clearance before a build
> session; new tables/columns ⇒ a formal ADR is also required (SOUL red line 7).**
> Stacks on T1–T3 (all merged). Author: 2026-07-25. Domain: `schema_change` (careful) +
> storage + `legal_compliance` (DPPA) + upload-abuse security.

## 0 · What this is

The "bring-your-own design" door (ADR-037 T4): a Person uploads a finished image and uses
it as a **marketing** resource (poster/flyer/social card) for their Gathering — the
alternative to picking a ZUKA template. **Credential-bearing types (ticket_preview) can
NEVER be uploaded** — the T1 SQL split-rule CHECK already enforces
`is_credential_bearing ⇒ authorship = 'zuka'`.

This design is deliberately **hardened** (the founder asked for the robust/intelligent form,
2026-07-25): it is not "upload → live, hope for the best." It layers pre-validation, a
DPPA consent record, data-minimisation, and a report → **instant-quarantine** → human-review
moderation loop.

## 1 · Moderation posture — hardened Option A ("live + human, but auto-hide on report")

Base posture (founder pick): uploads **publish immediately** (ADR-014 "revocation is
human" — systems flag, people act). Hardening:

- **`moderation_state`** on the upload: `visible | quarantined | removed`.
- **Report path:** an authenticated Person can report an uploaded resource. **One report
  instantly flips the state to `quarantined`** (hidden from every public render) pending a
  human decision. This bounds "how long bad content is live" to seconds, without a
  pre-publish review queue that would break the fast path.
- **Human review** then `removed` (permanent) or `visible` (restored) — ADR-014: a person
  decides, the system only flagged/hid.
- **Anti-censorship tension (for zuka-security):** single-report-auto-quarantine is a
  censorship/DoS vector (a rival reports a legit poster to hide it). Mitigations to weigh:
  report requires an authenticated Person (not anon); a reporter rate-limit; restore is
  admin-only and fast; optionally a **trusted-reporter or count threshold** instead of
  N=1. **Open for zuka-security to rule** — N=1 is the safe-for-victims default; the
  abuse-resistance trade-off is theirs to set.

## 2 · DPPA (the compliance spine — for zuka-legal)

An uploaded image may contain **personal data** (faces, plates, identifiable people).

- **Consent capture:** upload is gated on a required **consent attestation** — the uploader
  affirms they hold the rights and the necessary consent of any identifiable person in the
  image. Stored as an **append-only consent record** (`person_id`, `basis`, `attested_at`,
  the resource id) — the DPPA consent basis, auditable, never mutated (ADR-015 spirit).
- **Data-minimisation:** the client **strips EXIF/GPS metadata** before upload (an uploaded
  photo's EXIF leaks location + device PII). Intelligent default; reduces the personal-data
  surface at source.
- **Data-subject rights:** the owner can **delete** their upload (right to erasure); the
  **report → quarantine → remove** path serves a third party's objection/erasure; deletion
  removes the Storage object + the row (append a tombstone event, don't silently lose the
  audit trail).
- **Breach readiness:** the consent + moderation records are append-only and queryable.
- zuka-legal to confirm: is uploader-attestation a sufficient consent basis for
  publishing third-party imagery under DPPA 2019, or is more needed (e.g. explicit
  age/rights language, a takedown SLA)? This is an input for qualified Ugandan counsel
  (§8), not final advice.

## 3 · Backend shape (for the ADR + zuka-backend)

- **Bucket** `resource-upload` — mirror the S057 `gathering-poster` posture: public-READ
  (zero-login discovery renders it), owner-only write/replace/delete, object path
  `<person_id>/<uuid>.<ext>`, `file_size_limit` backstop, `allowed_mime_types`
  jpeg/webp/png. **Do NOT grant anon table SELECT on storage.objects** (S057 lesson: it
  enables path enumeration of not-yet-visible uploads).
- **`resource_template`** gains: `object_path TEXT` (the uploaded image key, NULL for ZUKA
  templates), `moderation_state TEXT DEFAULT 'visible'`. A user-upload row =
  `authorship='user_upload'`, `owner_person_id`, `resource_type` ∈ marketing set
  (`allows_user_upload = true`), a minimal `spec` (`layout:"image.full_bleed"` + a locked
  deep-link QR slot — the T3 magnet still rides a BYOD poster).
- **`resource_upload_consent`** (append-only): `id, resource_template_id, person_id, basis,
  attested_at`.
- **`resource_report`** (append-only): `id, resource_template_id, reporter_person_id,
  reason, created_at`.
- **RPCs (all SECURITY DEFINER, REVOKE-from-PUBLIC/anon/authenticated then GRANT the one
  role; commit the has_function_privilege proof — the Supabase auto-grant trap bit T2):**
  - `create_upload_template(p_resource_type, p_object_path, p_consent_basis)` — owner-only;
    rejects credential types; inserts the template + the consent record atomically; enforces
    a **per-person active-upload cap** (`plan_min`/plan seam, default free) server-side.
  - `report_resource(p_resource_template_id, p_reason)` — authenticated; inserts a report
    and flips `moderation_state → quarantined`.
  - `moderate_resource(p_resource_template_id, p_decision)` — **service_role only** (admin);
    `visible | removed`.
  - `delete_upload_template(p_resource_template_id)` — owner-only; erasure.
- **Render read:** `gathering_detail` / the picker must only surface a user-upload template
  when `moderation_state = 'visible'` (quarantined/removed never render). Extend the T1/T3
  read predicates.
- **Client validation before upload:** MIME **sniffing** (magic bytes, not extension),
  dimension/aspect/size checks, EXIF strip, reuse the S057 compression ladder to the budget.

## 4 · Client shape (for zuka-designer, a later pass)

The poster editor's third door: "Upload your own." Pick → validate/strip/compress → the
**consent checkbox** (blocking, explicit copy) → upload → apply. A "Report this" affordance
on a rendered upload. A "My uploads" management surface (delete). Designer pass owed.

## 5 · What is EXPLICITLY out of T4b

- No credential-bearing upload (ticket) — split rule.
- No automated (vision-API) moderation — a new dependency + cost; revisit only if human
  takedown proves insufficient at scale.
- No paid plan tiers — T5 (own ADR + legal + security, NPS-frozen). T4b ships only the
  per-person cap **seam**.

## 6 · Clearance gates before build

1. **zuka-legal** — DPPA: is uploader-attestation a sufficient consent basis; data-subject
   rights coverage; takedown SLA; the append-only consent/report records; breach posture.
2. **zuka-security** — upload abuse (MIME/size/rate), bucket RLS + no-enumeration, the
   split-rule invariant end-to-end, and the **report-abuse/censorship** trade-off (N=1
   quarantine vs threshold/trusted-reporter), admin-only restore, quarantine un-bypassable.
3. **ADR** — new tables/columns (moderation_state, object_path, consent, report) + the
   bucket. Then the zuka-backend DDL + a build plan.
