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

---

## 7 · CLEARANCE (zuka-legal + zuka-security, 2026-07-25) — the build contract

Both passes returned **PASS-WITH-FIXES / shippable-with-follow-ups, NOT clean-to-build as
written.** The findings below are folded in as **hard build requirements** (blockers) and
**ship-with-tests**. The build session may not open until the BLOCKERS are in the ADR.

### 7a · BUILD-BLOCKERS (must be in the ADR + build; some need counsel)

**Legal (DPPA):**
- **B1 · Anonymous takedown + published SLA.** The person *in* the photo is not a logged-in
  Person, so data-subject objection/erasure (DPPA s.25) must be invokable **without sign-in**
  (an anon "report/objection" affordance on any rendered upload + a published takedown SLA in
  hours). My original login-gated report is the sharpest DPPA gap. *(Counsel-verify.)*
- **B2 · Server-side authoritative EXIF/GPS strip.** Client strip is untrusted UX; the
  minimiser must run server-side (Edge Function / on-ingest transform) as the control at the
  trust boundary. *(Counsel-verify.)*
- **B3 · Explicit versioned attestation.** Replace free-text `basis` with discrete booleans +
  `attestation_version` (exact copy shown): (a) holds reproduction rights; (b) every
  identifiable person consented to public marketing for THIS Gathering (purpose limitation);
  (c) **no identifiable minor without verifiable parental consent** (special-category); (d)
  consent is withdrawable. Block upload unless all affirmed. *(Counsel-verify.)*

**Security:**
- **C1 · `report_resource` scoped to `user_upload` only.** Hard-reject `authorship='zuka'`
  and `ticket_preview` targets, and only `visible → quarantined`. (Else one report hides an
  official A-09 style or a gathering's ticket-preview surface.) Commit a rejection test.
- **C2 · 4-way REVOKE + `has_function_privilege` proof on ALL FOUR RPCs** (the T2 auto-grant
  trap). `moderate_resource` = `service_role` only, provably `authenticated=FALSE`. Copy the
  `fn_tier_class_stamp.sql` pattern; commit the proofs.
- **C3 · Replace N=1-any-authenticated quarantine** (a censorship/DoS weapon: cheap sybils
  quarantine rivals during ticket-sales, ping-ponging admin restores). Required posture:
  trusted-reporter fast-path **or** distinct-reporter count threshold · `UNIQUE(resource,
  reporter)` dedup · reporter velocity rate-limit · **post-restore immunity cooldown** ·
  de-weight consistently-overturned reporters (ADR-014: system flags/de-weights, human
  removes). *(Note: the trusted-reporter signal may itself be DRL-gated — resolve at ADR.)*

### 7b · SHIP-WITH-TESTS (carry into the build, not blockers)
- **H1 · Quarantine must make the BYTES unreachable**, not just hide the DB reference (the
  public-bucket object stays fetchable by URL). Move/rename the object out of the public path
  on quarantine, or bind byte-deletion to `removed` + a tight SLA. Document residual for legal.
- **H2 · `create_upload_template` must bind `p_object_path` to the caller's own folder**
  (`(storage.foldername(path))[1] = caller person_id`) — else a confused-deputy erasure
  deletes a victim's object. Cross-owner rejection test.
- **H3 · Server-side content gate** (magic-byte + decoded-dimension check before `visible`;
  decompression-bomb DoS on 2GB viewers). Likely an Edge Function ⇒ **Deno/CI-unexecuted here**
  (known constraint) — decide at ADR: Edge gate vs. strict byte-cap + `nosniff` serving +
  moderation backstop. At minimum verify the bucket serves `X-Content-Type-Options: nosniff`.
- **H4 · Centralized `visible_user_upload` predicate** (one view/function every render path
  composes) so quarantine can't be forgotten in a WHERE. Test: a quarantined row is absent
  from `gathering_detail`.

### 7c · MEDIUM / defense-in-depth (ship-with-test)
- **M1** new tables `resource_upload_consent` + `resource_report`: `ENABLE RLS` + `REVOKE ALL
  … FROM anon, authenticated, service_role`, writes only via the DEFINER RPCs (table auto-grant
  trap). **M2** reporter identity NOT readable by the reported owner (retaliation) — admin-read
  only; owner sees "pending review." **M3** erasure must NOT `ON DELETE CASCADE` the consent/
  report records (they are the DPPA basis + objection audit; retain + tombstone). **M4** block
  owner self-delete while `quarantined` (evidence destruction) + rate-limit `create_upload_template`.
- **Defense-in-depth:** gate `create_upload_template` on `resource_type.allows_user_upload =
  TRUE` (not merely non-credential), and re-review the actual RPC/RLS DDL at build.

### 7d · IMPORTANT legal shaping + counsel follow-ups
- I1 write down the indirect-collection (s.13) compensating-control theory (attestation-warranty
  + open rapid takedown) — it is the load-bearing legal basis. I2 access/correction rights
  ("My uploads" = access; remove-and-reupload = correction; third-party served by takedown).
  I3 lock the consent/report tables as the true breach surface (M1). I4 state a bounded
  retention window for the append-only records.
- Counsel: N1 biometric/special-category boundary of face images; N2 purpose-limitation / NO
  secondary use (not into the B2B data products or any training pipeline) — one ADR line;
  N3 controller registration (PDPO/NITA-U) at scale; N4 uploader's own-data basis via the ToS.

### 7e · Net gating (what opens the build)
1. **ADR** for the new entities (bucket, `object_path`/`moderation_state` columns,
   `resource_upload_consent`, `resource_report`, 4 RPCs, the moderation model) — folding
   B1–C3 + H/M as its decision + test list.
2. **Founder + qualified Ugandan counsel** sign-off on B1–B3 (the legal blockers explicitly
   say "verify with counsel before proceeding").
3. **A founder/ADR decision on C3's trusted-reporter signal** (is it DRL-permitted now?) and
   **H3's server-side gate** (Edge Function despite the Deno/CI-unexecuted constraint, vs. the
   byte-cap+nosniff+backstop alternative).
Only then does zuka-backend write the DDL and the build begins.
