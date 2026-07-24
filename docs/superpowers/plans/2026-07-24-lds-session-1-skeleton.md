# LDS Session 1 — Skeleton Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Stand up the ZUKA Legal Document System skeleton — the three governing
documents, the machine-checkable register, and a fail-closed CI guard that enforces
the spec's §9 invariants — with zero instrument bodies drafted yet.

**Architecture:** The register is a pipe-delimited machine block inside
`LDS_REGISTER.md` (the same "markdown-is-the-registry, a script is the mechanical
diff" pattern as `scripts/registry/check_event_registry.sh`). A dependency-free
bash+awk guard parses that block and enforces id-uniqueness, back-reference, status
discipline, the fail-closed CLEARED rules, coverage against the dossier's
document-shaped matters, and manifest purity. The guard runs in CI beside the existing
registry guard. No Dart YAML dependency is introduced (that would require an ADR).

**Tech Stack:** Markdown, bash + awk (POSIX-ish, matching the repo's existing guards),
GitHub Actions (`.github/workflows/supabase-checks.yml`).

**Source spec:** `docs/superpowers/specs/2026-07-24-legal-document-system-design.md` (v2).

## Global Constraints

- **Documents only, zero code beyond the guard.** No schema, no Flutter, no RPC.
- **No new dependency.** The guard is bash+awk; adding a Dart/JS parser needs an ADR
  (SOUL red line 7 / CLAUDE §3).
- **Posture wrapper** verbatim at the top of every instrument and governing file:
  *ZUKA's own preparatory work product; not legal advice; no instrument in force until
  counsel clears it.*
- **Status vocabulary (exact):** `NOW | TRIGGERED | DORMANT | TRACK | ACT`.
- **counsel_status vocabulary (exact):** `DRAFT | WITH-COUNSEL | INTERIM | CLEARED | SUPERSEDED`.
- **Fail-closed:** nothing with `requires_acceptance=true` and `counsel_status != CLEARED`
  may enter the manifest; no unresolved `[[...]]` placeholder may survive into a
  `CLEARED` instrument; `INTERIM` may never carry `requires_acceptance=true`.
- **Register is the single source of truth** for instrument metadata; the manifest is
  derived and contains only `CLEARED` rows. In Session 1 there are zero `CLEARED` rows,
  so the manifest is `[]`.
- **Commit convention:** stage by explicit path; no AI co-author trailer; session/doc
  commits go straight to `main` (per founder convention).

---

## File Structure

- Create: `docs/legal/lds/LDS_REGISTER.md` — human prose + the authoritative
  ` ```lds-register ` machine block (all instruments from spec §4).
- Create: `docs/legal/lds/LDS_DRAFTING_STANDARD.md` — posture, party-role-stated-once,
  language (EN governing + Luganda summary), length/screen budget, structure.
- Create: `docs/legal/lds/LDS_ACCEPTANCE_MODEL.md` — one `SubjectAcceptedDocument`
  event, bundled-asset delivery, server-write-is-acceptance, re-acceptance-never-blocks
  invariants, hash canonicalisation.
- Create: `docs/legal/lds/DOCUMENT_SHAPED_MATTERS.txt` — one `CL-*` id per line: the
  dossier matters that MUST map to an instrument (the coverage oracle).
- Create: `docs/legal/lds/manifest/legal_manifest.json` — `[]` for now.
- Create: `scripts/registry/check_lds_register.sh` — the guard.
- Create: `scripts/registry/fixtures/lds/*.block` — good/bad register fixtures for TDD.
- Modify: `.github/workflows/supabase-checks.yml` — add a guard step after the existing
  `check_event_registry.sh` step (currently around line 55).

---

### Task 1: Governing documents + authoritative register

**Files:**
- Create: `docs/legal/lds/LDS_REGISTER.md`
- Create: `docs/legal/lds/LDS_DRAFTING_STANDARD.md`
- Create: `docs/legal/lds/LDS_ACCEPTANCE_MODEL.md`
- Create: `docs/legal/lds/DOCUMENT_SHAPED_MATTERS.txt`
- Create: `docs/legal/lds/manifest/legal_manifest.json`

**Interfaces:**
- Produces: the ` ```lds-register ` machine block, whose row grammar every later task
  and the guard depend on:
  `lds_id | audience | status | trigger | counsel_status | requires_acceptance | cl_matters | body_path`
  — exactly 8 `|`-separated fields; `trigger`/`body_path` use `-` when empty;
  `cl_matters` is comma-separated; whitespace around fields is ignored.

- [ ] **Step 1: Create the register with the machine block**

Create `docs/legal/lds/LDS_REGISTER.md`. Open with the posture wrapper, then a short
"How to read this" note, then the authoritative block. Populate every row from spec §4
(NOW / TRIGGERED / DORMANT / TRACK / ACT). New instruments that need a new dossier
matter use a `CL-LDS-*` id (assigned here so the back-reference invariant holds).

````markdown
# ZUKA Legal Document System — Register

> **POSTURE:** ZUKA's own preparatory work product; **not legal advice**; no instrument
> is in force until a qualified Ugandan advocate clears it. See `LDS_DRAFTING_STANDARD.md`.

This register is the single source of truth for every legal instrument ZUKA will issue.
The fenced `lds-register` block below is machine-checked by
`scripts/registry/check_lds_register.sh`. Edit the block; the prose tables elsewhere are
derived by hand for reading. Row grammar (8 fields):

`lds_id | audience | status | trigger | counsel_status | requires_acceptance | cl_matters | body_path`

- `status`: NOW | TRIGGERED | DORMANT | TRACK | ACT
- `counsel_status`: DRAFT | WITH-COUNSEL | INTERIM | CLEARED | SUPERSEDED
- `trigger`, `body_path`: `-` when none. `cl_matters`: comma-separated, ≥1.

```lds-register
# --- Person-facing ---
LDS-P-01 | person | NOW       | -                                   | DRAFT | true  | CL-DPPA-02,CL-IP-05,CL-CONSUMER-05 | -
LDS-P-02 | person | NOW       | -                                   | DRAFT | false | CL-DPPA-02,CL-DPPA-03,CL-DPPA-06,CL-DPPA-07,CL-DPPA-11,CL-DPPA-14 | -
LDS-P-06 | person | NOW       | -                                   | DRAFT | true  | CL-DPPA-05,CL-DPPA-14 | -
LDS-P-0S | person | NOW       | -                                   | DRAFT | false | CL-DPPA-05 | -
LDS-P-03 | person | TRIGGERED | paid-flag-ON+subaccount-split-built | DRAFT | true  | CL-CONSUMER-02,CL-NPS-06 | -
LDS-P-04 | person | TRIGGERED | paid-flag-ON                        | DRAFT | true  | CL-CONSUMER-05,CL-CONSUMER-01,CL-CONSUMER-07,CL-DPPA-11 | -
LDS-P-07 | person | TRIGGERED | fcm-or-analytics-live               | DRAFT | false | CL-DPPA-06,CL-COMMS-06 | -
LDS-P-08 | person | TRIGGERED | first-live-outbound-sms+inbound-keyword-built | DRAFT | false | CL-COMMS-01,CL-COMMS-02,CL-COMMS-03,CL-DPPA-07 | -
LDS-P-09 | person | TRIGGERED | paid-flag-ON                        | DRAFT | false | CL-CONSUMER-01,CL-CONSUMER-03 | -
LDS-P-10 | person | NOW       | -                                   | DRAFT | false | CL-IP-04,CL-IP-05 | -
LDS-P-11 | person | TRIGGERED | media-capture-at-gatherings-live    | DRAFT | false | CL-LDS-02 | -
# --- Organiser-facing ---
LDS-O-01 | organiser | TRIGGERED | subaccount-split-built+ADR-026-cleared | DRAFT | true  | CL-CONSUMER-05,CL-NPS-01,CL-NPS-09,CL-STRAT-05,CL-IP-04,CL-DPPA-01,CL-TAX-05,CL-DPPA-14 | -
LDS-O-02 | organiser | TRIGGERED | subaccount-split-built              | DRAFT | true  | CL-NPS-09,CL-NPS-01,CL-NPS-06,CL-TAX-05 | -
LDS-O-03 | organiser | TRIGGERED | subaccount-split-built              | DRAFT | true  | CL-CONSUMER-02 | -
# --- Vendor-facing ---
LDS-V-01 | vendor | TRIGGERED | vendor-onboarding-reachable          | DRAFT | true  | CL-CONSUMER-08 | -
LDS-V-02 | vendor | TRIGGERED | vendor-onboarding-reachable          | DRAFT | true  | CL-CONSUMER-08 | -
LDS-V-03 | vendor | TRIGGERED | vendor-credential-fees-seeded        | DRAFT | true  | CL-NPS-03,CL-CONSUMER-04 | -
LDS-V-04 | vendor | TRIGGERED | vendor-credential-fees-seeded        | DRAFT | true  | CL-NPS-04,CL-NPS-05,CL-CONSUMER-04,CL-TAX-01 | -
LDS-V-05 | vendor | TRIGGERED | vs1-fingerprint-live                 | DRAFT | false | CL-DPPA-08,CL-CONSUMER-06 | -
LDS-V-06 | vendor | TRIGGERED | vs1-fingerprint-live                 | DRAFT | false | CL-DPPA-08 | -
# --- Venue / operator (new audiences) ---
LDS-N-01 | venue    | TRIGGERED | venue-self-service-at-scale         | DRAFT | false | CL-STRAT-05 | -
LDS-R-01 | operator | TRIGGERED | operator-door-live-to-third-parties | DRAFT | true  | CL-CONSUMER-07,CL-DPPA-01 | -
# --- Processor DPAs ---
LDS-D-00 | processor | TRACK   | -                                   | DRAFT | false | CL-DPPA-06,CL-DPPA-07 | -
LDS-D-09 | processor | TRIGGERED | hosted-deploy                      | DRAFT | false | CL-DPPA-06,CL-DPPA-13 | -
# --- Internal governance / tax ---
LDS-I-0A | internal | NOW       | -                                   | DRAFT | false | CL-DPPA-01,CL-DPPA-04,CL-DPPA-10 | -
LDS-I-04 | internal | TRIGGERED | smile-kyc-or-biometric-live         | DRAFT | false | CL-DPPA-09,CL-DPPA-11,CL-DPPA-12 | -
LDS-I-07 | internal | TRIGGERED | first-real-fee                      | DRAFT | false | CL-TAX-01,CL-TAX-02,CL-TAX-03 | -
LDS-I-08 | internal | NOW       | -                                   | DRAFT | false | CL-IP-05,CL-STRAT-06 | -
LDS-I-09 | internal | TRIGGERED | money-live                          | DRAFT | false | CL-LDS-01 | -
LDS-I-10 | internal | TRIGGERED | hosted-deploy                       | DRAFT | false | CL-DPPA-06 | -
LDS-I-11 | internal | ACT       | -                                   | DRAFT | false | CL-DPPA-01,CL-COMMS-01,CL-TAX-01,CL-TAX-02 | -
LDS-I-12 | internal | TRIGGERED | scale                               | DRAFT | false | CL-STRAT-05 | -
LDS-I-13 | internal | TRIGGERED | wind-down-contemplated              | DRAFT | false | CL-STRAT-02 | -
LDS-M-01 | internal | TRIGGERED | paid-flag-ON                        | DRAFT | false | CL-LDS-03 | -
# --- Employee / contractor ---
LDS-E-01 | corporate | TRIGGERED | first-hire                          | DRAFT | true  | CL-STRAT-02 | -
# --- Corporate (founder/counsel-produced; register tracks) ---
LDS-C-01 | corporate | ACT      | -                                   | DRAFT | false | CL-STRAT-02,CL-STRAT-01 | -
LDS-C-02 | corporate | ACT      | -                                   | DRAFT | false | CL-STRAT-02 | -
# --- Dormant (reserved, no drafting) ---
LDS-X-01 | person | DORMANT | wallet-thaw                            | DRAFT | false | CL-NPS-07 | -
LDS-X-02 | person | DORMANT | secondary-marketplace-build            | DRAFT | false | CL-NPS-08 | -
LDS-X-03 | person | DORMANT | streaming-build                        | DRAFT | false | CL-IP-01,CL-IP-02,CL-IP-03 | -
LDS-X-04 | internal | DORMANT | b2b-data-product-build                | DRAFT | false | CL-DPPA-13 | -
LDS-X-05 | person | TRIGGERED | regional-expansion                    | DRAFT | false | CL-STRAT-04 | -
```
````

- [ ] **Step 2: Create `DOCUMENT_SHAPED_MATTERS.txt` (the coverage oracle)**

One `CL-*` id per line — the dossier matters that MUST have an instrument (spec §9.1).
Comment lines start with `#`. Include only genuinely document-shaped matters; a matter
that is purely a build/registration is out.

```text
# Coverage oracle: every id here must be referenced by >=1 register row.
# Derived by hand from the Counsel Clearance Dossier (document-shaped matters only).
CL-DPPA-01
CL-DPPA-02
CL-DPPA-03
CL-DPPA-04
CL-DPPA-05
CL-DPPA-06
CL-DPPA-07
CL-DPPA-08
CL-DPPA-14
CL-NPS-01
CL-NPS-06
CL-NPS-09
CL-CONSUMER-01
CL-CONSUMER-02
CL-CONSUMER-04
CL-CONSUMER-05
CL-CONSUMER-07
CL-CONSUMER-08
CL-IP-04
CL-IP-05
CL-TAX-01
CL-STRAT-05
CL-STRAT-06
```

- [ ] **Step 3: Create the empty manifest**

```bash
mkdir -p docs/legal/lds/manifest
printf '[]\n' > docs/legal/lds/manifest/legal_manifest.json
```

- [ ] **Step 4: Write `LDS_DRAFTING_STANDARD.md`**

Prose. Must contain, each as its own short section (content from spec §6): the posture
wrapper; **party-role stated once** (with `[[TICKET_CONTRACT_ROLE]]`, never baked into
an instrument name); traceability `[CL-xxx]` tags; **language** — English governs, a
~150-word plain summary in EN+Luganda is the sign-up surface, governing text one tap
away, translate one artefact not three; **length/screen budget** — external instruments
<2,500 words, the unbundling-costs-screen tension named, the smallest-shape consent
(one required affirmation + one optional marketing tick + 18+ on the required line,
pending counsel); the standard clause structure; the **placeholder vocabulary** (§5.3);
and the **lawful-basis note** from research F1/F2 (core processing rests on
contract-necessity, consent reserved for optional processing).

- [ ] **Step 5: Write `LDS_ACCEPTANCE_MODEL.md`**

Prose. Must contain (content from spec §7): the single `SubjectAcceptedDocument` event
shape with fields; **bundled-asset delivery** (manifest + CLEARED bodies ship in the
APK, version check is local, network only writes the acceptance); **the server write IS
the acceptance** (offline accept-then-sync explicitly ruled out); **re-acceptance never
blocks Go Live / ticket display / check-in** (money-taking actions only); the
MAJOR/MINOR/PATCH semantics with "entity change is always MAJOR"; **hash
canonicalisation** (body only, frontmatter excluded, LF, trailing-ws stripped, single
trailing newline, UTF-8 NFC); and the `INTERIM` rule (never `requires_acceptance`).

- [ ] **Step 6: Commit**

```bash
git add docs/legal/lds/
git commit -m "legal(LDS s1): governing documents + authoritative register

Register machine block (spec section 4), drafting standard, acceptance model,
coverage oracle, empty manifest. No instrument bodies drafted yet.
Not legal advice; nothing in force until counsel clears it."
```

---

### Task 2: The register guard (`check_lds_register.sh`)

**Files:**
- Create: `scripts/registry/check_lds_register.sh`
- Create: `scripts/registry/fixtures/lds/good.block`
- Create: `scripts/registry/fixtures/lds/dup_id.block`
- Create: `scripts/registry/fixtures/lds/triggered_no_trigger.block`
- Create: `scripts/registry/fixtures/lds/dormant_with_body.block`
- Create: `scripts/registry/fixtures/lds/bad_arity.block`

**Interfaces:**
- Consumes: the row grammar from Task 1.
- Produces: `check_lds_register.sh [REGISTER_PATH] [MATTERS_PATH] [MANIFEST_PATH]` —
  exit 0 if all invariants hold, exit 1 (with `LDS-GUARD FAIL: ...` on stderr)
  otherwise. Paths default to the real files. Fixtures are minimal `LDS_REGISTER.md`
  files wrapping a block; the runner passes them as `REGISTER_PATH` and a throwaway
  empty matters file so coverage doesn't interfere with per-row fixtures.

- [ ] **Step 1: Write the failing fixtures + a dup-id fixture**

`scripts/registry/fixtures/lds/good.block` — a valid 2-row register file:

````markdown
```lds-register
LDS-P-01 | person | NOW | - | DRAFT | true | CL-DPPA-02 | -
LDS-X-01 | person | DORMANT | wallet-thaw | DRAFT | false | CL-NPS-07 | -
```
````

`scripts/registry/fixtures/lds/dup_id.block` — same but two rows share `LDS-P-01`:

````markdown
```lds-register
LDS-P-01 | person | NOW | - | DRAFT | true | CL-DPPA-02 | -
LDS-P-01 | person | NOW | - | DRAFT | true | CL-DPPA-03 | -
```
````

`scripts/registry/fixtures/lds/triggered_no_trigger.block` — a TRIGGERED row with `-`
trigger:

````markdown
```lds-register
LDS-P-03 | person | TRIGGERED | - | DRAFT | true | CL-CONSUMER-02 | -
```
````

`scripts/registry/fixtures/lds/dormant_with_body.block` — a DORMANT row with a non-`-`
body_path:

````markdown
```lds-register
LDS-X-01 | person | DORMANT | wallet-thaw | DRAFT | false | CL-NPS-07 | docs/legal/lds/instruments/person/LDS-X-01.md
```
````

`scripts/registry/fixtures/lds/bad_arity.block` — a row with 7 fields (missing
`body_path`):

````markdown
```lds-register
LDS-P-01 | person | NOW | - | DRAFT | true | CL-DPPA-02
```
````

- [ ] **Step 2: Run the guard to confirm it fails (script absent)**

Run: `bash scripts/registry/check_lds_register.sh scripts/registry/fixtures/lds/good.block /dev/null docs/legal/lds/manifest/legal_manifest.json`
Expected: FAIL — `bash: scripts/registry/check_lds_register.sh: No such file or directory`.

- [ ] **Step 3: Implement the guard**

Create `scripts/registry/check_lds_register.sh`:

```bash
#!/usr/bin/env bash
# ZUKA — LDS register completeness + fail-closed guard (LDS Session 1).
#
# WHY: the Legal Document System register (docs/legal/lds/LDS_REGISTER.md) governs
# every legal instrument ZUKA issues. The spec's section 9 invariants must hold
# mechanically, or a launch-blocking gap (an uncovered matter, an uncleared document
# leaking into the manifest, an unresolved placeholder) ships silently. This is a
# grep/awk diff guard, NOT a table/engine (ADR-027 Rule-of-Three + DRL floor), exactly
# like scripts/registry/check_event_registry.sh.
#
# Usage: bash scripts/registry/check_lds_register.sh [REGISTER] [MATTERS] [MANIFEST]
# Exit 0 = all invariants hold. Exit 1 = a violation (message says which).
set -uo pipefail
REPO_ROOT="$(git rev-parse --show-toplevel 2>/dev/null || pwd)"
cd "$REPO_ROOT" || exit 1

REGISTER="${1:-docs/legal/lds/LDS_REGISTER.md}"
MATTERS="${2:-docs/legal/lds/DOCUMENT_SHAPED_MATTERS.txt}"
MANIFEST="${3:-docs/legal/lds/manifest/legal_manifest.json}"

fail() { echo "LDS-GUARD FAIL: $*" >&2; exit 1; }
[ -f "$REGISTER" ] || fail "register not found: $REGISTER"

# Extract the machine block between ```lds-register and the next ```
block="$(awk '/^```lds-register$/{f=1;next} /^```$/{if(f){f=0}} f' "$REGISTER")"
[ -n "$block" ] || fail "no lds-register block in $REGISTER"

# Drop comments (# ...) and blank lines
rows="$(printf '%s\n' "$block" | grep -vE '^[[:space:]]*#' | grep -vE '^[[:space:]]*$')"
[ -n "$rows" ] || fail "register block is empty"

# Self-check: every row is exactly 8 pipe-fields (a malformed row fails loudly)
bad_arity="$(printf '%s\n' "$rows" | awk -F'|' 'NF!=8{print NR": "$0}')"
[ -z "$bad_arity" ] || fail "row(s) not 8 fields:
$bad_arity"

# Invariant 1: id uniqueness
dupes="$(printf '%s\n' "$rows" | awk -F'|' '{gsub(/[[:space:]]/,"",$1); print $1}' | sort | uniq -d)"
[ -z "$dupes" ] || fail "duplicate lds_id: $dupes"

# Per-row invariants
printf '%s\n' "$rows" | while IFS='|' read -r id aud status trig cstat reqacc matters body; do
  id="${id//[[:space:]]/}"; status="${status//[[:space:]]/}"; cstat="${cstat//[[:space:]]/}"
  reqacc="${reqacc//[[:space:]]/}"; trig="$(echo "$trig" | sed -E 's/^ +| +$//g')"
  matters="${matters//[[:space:]]/}"; body="$(echo "$body" | sed -E 's/^ +| +$//g')"

  # Invariant 2: back-reference (>=1 cl matter)
  { [ -n "$matters" ] && [ "$matters" != "-" ]; } || fail "$id: no cl_matters"
  # Invariant 3: vocab
  case "$status" in NOW|TRIGGERED|DORMANT|TRACK|ACT) ;; *) fail "$id: bad status '$status'";; esac
  case "$cstat" in DRAFT|WITH-COUNSEL|INTERIM|CLEARED|SUPERSEDED) ;; *) fail "$id: bad counsel_status '$cstat'";; esac
  # Invariant 4: TRIGGERED => a trigger
  if [ "$status" = "TRIGGERED" ] && { [ -z "$trig" ] || [ "$trig" = "-" ]; }; then
    fail "$id: TRIGGERED without a trigger"
  fi
  # Invariant 5: DORMANT => no drafted body
  if [ "$status" = "DORMANT" ] && [ "$body" != "-" ]; then
    fail "$id: DORMANT must not have a drafted body ($body)"
  fi
  # Invariant 6: INTERIM may never require acceptance
  if [ "$cstat" = "INTERIM" ] && [ "$reqacc" = "true" ]; then
    fail "$id: INTERIM may never requires_acceptance"
  fi
  # Invariant 7: CLEARED => body exists, no placeholder, present in manifest
  if [ "$cstat" = "CLEARED" ]; then
    { [ "$body" != "-" ] && [ -f "$body" ]; } || fail "$id: CLEARED but body missing"
    grep -q '\[\[' "$body" && fail "$id: CLEARED body has unresolved [[placeholder]]"
    grep -q "\"$id\"" "$MANIFEST" 2>/dev/null || fail "$id: CLEARED but absent from manifest"
  fi
done || exit 1

# Invariant 8: coverage — every document-shaped matter is referenced by >=1 row
if [ -f "$MATTERS" ] && [ -s "$MATTERS" ]; then
  all_matters="$(printf '%s\n' "$rows" | awk -F'|' '{print $7}' | tr ',' '\n' | tr -d '[:space:]' | sort -u)"
  while IFS= read -r m; do
    m="${m//[[:space:]]/}"
    [ -z "$m" ] && continue
    case "$m" in \#*) continue;; esac
    printf '%s\n' "$all_matters" | grep -qx "$m" || fail "coverage: matter $m has no instrument"
  done < "$MATTERS"
fi

# Invariant 9: manifest purity — every manifest id is a CLEARED row
if [ -f "$MANIFEST" ]; then
  cleared="$(printf '%s\n' "$rows" | awk -F'|' '{gsub(/[[:space:]]/,"",$1);gsub(/[[:space:]]/,"",$5); if($5=="CLEARED")print $1}')"
  man_ids="$(grep -oE '"LDS-[A-Z0-9-]+"' "$MANIFEST" 2>/dev/null | tr -d '"' | sort -u)"
  while IFS= read -r mid; do
    [ -z "$mid" ] && continue
    printf '%s\n' "$cleared" | grep -qx "$mid" || fail "manifest holds non-CLEARED id: $mid"
  done <<< "$man_ids"
fi

echo "LDS-GUARD OK: $(printf '%s\n' "$rows" | wc -l | tr -d ' ') rows; all invariants hold."
```

Then make it executable:

```bash
chmod +x scripts/registry/check_lds_register.sh
```

- [ ] **Step 4: Assert good passes and each bad fails**

Run and check exit codes (use an empty matters file so per-row fixtures aren't tripped
by coverage):

```bash
E="/dev/null"; M="docs/legal/lds/manifest/legal_manifest.json"
bash scripts/registry/check_lds_register.sh scripts/registry/fixtures/lds/good.block "$E" "$M"; echo "good=$?"
bash scripts/registry/check_lds_register.sh scripts/registry/fixtures/lds/dup_id.block "$E" "$M"; echo "dup=$?"
bash scripts/registry/check_lds_register.sh scripts/registry/fixtures/lds/triggered_no_trigger.block "$E" "$M"; echo "trig=$?"
bash scripts/registry/check_lds_register.sh scripts/registry/fixtures/lds/dormant_with_body.block "$E" "$M"; echo "dorm=$?"
bash scripts/registry/check_lds_register.sh scripts/registry/fixtures/lds/bad_arity.block "$E" "$M"; echo "arity=$?"
```

Expected: `good=0`, and `dup / trig / dorm / arity` all `=1`.

- [ ] **Step 5: Commit**

```bash
git add scripts/registry/check_lds_register.sh scripts/registry/fixtures/lds/
git commit -m "legal(LDS s1): fail-closed register guard + TDD fixtures

bash+awk guard (no new dep) enforcing spec section 9: id-uniqueness,
back-reference, status/counsel vocab, TRIGGERED-has-trigger, DORMANT-has-no-body,
INTERIM-never-accepts, CLEARED-cleared-and-in-manifest, coverage, manifest purity."
```

---

### Task 3: Prove the guard on the real register, then wire CI

**Files:**
- Modify: `.github/workflows/supabase-checks.yml` (after the `check_event_registry.sh`
  step, ~line 55)

**Interfaces:**
- Consumes: `check_lds_register.sh` (Task 2) and the real register (Task 1).

- [ ] **Step 1: Run the guard against the REAL register (no args = real paths)**

Run: `bash scripts/registry/check_lds_register.sh`
Expected: either `LDS-GUARD OK: N rows; all invariants hold.` OR a `coverage:` failure
naming a `CL-*` id in `DOCUMENT_SHAPED_MATTERS.txt` with no instrument.

- [ ] **Step 2: If coverage fails, fix the register — not the oracle**

A coverage failure means a document-shaped matter has no home. Add or extend a row in
the `lds-register` block so that matter is referenced (per spec §4.3). Do **not** delete
the id from `DOCUMENT_SHAPED_MATTERS.txt` to make it pass — that defeats the invariant.
Re-run Step 1 until it prints `LDS-GUARD OK`.

- [ ] **Step 3: Add the CI step**

In `.github/workflows/supabase-checks.yml`, immediately after the existing step that
runs `bash scripts/registry/check_event_registry.sh`, add:

```yaml
      - name: LDS register guard
        run: bash scripts/registry/check_lds_register.sh
```

- [ ] **Step 4: Confirm the workflow parses and the step is wired**

Run: `grep -n "check_lds_register.sh" .github/workflows/supabase-checks.yml`
Expected: one match, inside a `run:` step after the event-registry guard.

- [ ] **Step 5: Commit**

```bash
git add .github/workflows/supabase-checks.yml docs/legal/lds/LDS_REGISTER.md
git commit -m "legal(LDS s1): wire the register guard into CI + close coverage

Guard runs beside check_event_registry.sh. Real register passes all section 9
invariants; every document-shaped dossier matter now has an instrument."
```

---

## Follow-on (NOT this plan)

- **Session 2 — Person core:** draft `LDS-P-01` ToS + `LDS-P-02` Privacy Notice +
  `LDS-P-0S` summary (EN+Luganda), on research findings F1-F8, with `[[...]]`
  placeholders for the OWED items. Sets `body_path` and (only at counsel clearance)
  `counsel_status: CLEARED` — at which point the guard's invariant 7 starts biting.
- **Session 3 — DPPA ops annex** (`LDS-I-0A`) + `LDS-I-08`.
- **Session 4 — sign-up delta + ADR** (proposed *LDS + acceptance ledger* ADR).
- **Dossier v1.2:** assign `CL-LDS-01/02/03` real matter blocks (AML, image rights,
  chargeback) and add CL↔LDS back-links. Until then those ids exist only in the register.
- **Deferred gated builds:** `document_acceptance` schema (S-track), consent surfaces
  (F-track), `lds-version-delta-engine`.

## Notes for the implementer

- The guard is **pure bash+awk on purpose** — do not "improve" it into a Dart/JS tool;
  that needs an ADR (Global Constraints).
- `set -uo pipefail` is intentionally **not** `-e`: the guard controls its own exit via
  `fail()`, and the per-row `while` runs in a pipe subshell whose `exit 1` is propagated
  by the trailing `|| exit 1`. If you refactor the loop out of the pipe, preserve that
  propagation or a per-row failure will be swallowed.
- Fixtures are `.block` files that are themselves valid mini-`LDS_REGISTER.md` files
  (they contain the fenced block). Passing `/dev/null` as the matters path skips the
  coverage invariant so a per-row fixture tests exactly one rule.
