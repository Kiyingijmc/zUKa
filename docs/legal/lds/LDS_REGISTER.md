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

## How to read this

Each row names one instrument (or registration/annex) ZUKA will eventually issue.
`status` tells you whether it is drafted now (`NOW`), reserved behind a named trigger
that has not fired (`TRIGGERED`), frozen (`DORMANT`), watched but produced by someone
else — counsel, founder, or a counterparty (`TRACK`), or not a document at all but a
registration/build action (`ACT`). `counsel_status` tracks where the instrument sits in
the clearance pipeline; nothing with `requires_acceptance: true` may surface to a real
person until `counsel_status` reaches `CLEARED` (see `LDS_ACCEPTANCE_MODEL.md` §
clearance gate). `cl_matters` back-references the Counsel Clearance Dossier — every
document-shaped matter in `DOCUMENT_SHAPED_MATTERS.txt` must be covered by at least one
row here. `body_path` points at the drafted body once one exists; it is `-` until then.

```lds-register
# --- Person-facing ---
LDS-P-01 | person | NOW       | -                                   | DRAFT | true  | CL-DPPA-01,CL-DPPA-02,CL-DPPA-05,CL-DPPA-14,CL-IP-04,CL-IP-05,CL-CONSUMER-01,CL-CONSUMER-05,CL-CONSUMER-07,CL-STRAT-05 | docs/legal/lds/instruments/person/LDS-P-01_terms_of_service.md
LDS-P-02 | person | NOW       | -                                   | DRAFT | false | CL-DPPA-01,CL-DPPA-02,CL-DPPA-03,CL-DPPA-04,CL-DPPA-05,CL-DPPA-06,CL-DPPA-07,CL-DPPA-10,CL-DPPA-11,CL-DPPA-14,CL-IP-05,CL-STRAT-04 | docs/legal/lds/instruments/person/LDS-P-02_privacy_notice.md
LDS-P-06 | person | NOW       | -                                   | DRAFT | true  | CL-DPPA-05,CL-DPPA-14 | docs/legal/lds/instruments/person/LDS-P-06_signup_consent_age.md
LDS-P-0S | person | NOW       | -                                   | DRAFT | false | CL-DPPA-05 | docs/legal/lds/instruments/person/LDS-P-0S_plain_summary.md
LDS-P-03 | person | TRIGGERED | paid-flag-ON+subaccount-split-built | DRAFT | true  | CL-CONSUMER-02,CL-NPS-06 | -
LDS-P-04 | person | TRIGGERED | paid-flag-ON                        | DRAFT | true  | CL-CONSUMER-05,CL-CONSUMER-01,CL-CONSUMER-07,CL-DPPA-11 | -
LDS-P-07 | person | TRIGGERED | fcm-or-analytics-live               | DRAFT | false | CL-DPPA-06,CL-COMMS-06 | -
LDS-P-08 | person | TRIGGERED | first-live-outbound-sms+inbound-keyword-built | DRAFT | false | CL-COMMS-01,CL-COMMS-02,CL-COMMS-03,CL-DPPA-07 | -
LDS-P-09 | person | TRIGGERED | paid-flag-ON                        | DRAFT | false | CL-CONSUMER-01,CL-CONSUMER-03 | -
LDS-P-10 | person | NOW       | -                                   | DRAFT | false | CL-IP-04,CL-IP-05 | docs/legal/lds/instruments/person/LDS-P-10_notice_and_takedown.md
LDS-P-11 | person | TRIGGERED | media-capture-at-gatherings-live    | DRAFT | false | CL-LDS-02 | -
# --- Organiser-facing ---
LDS-O-01 | organiser | TRIGGERED | subaccount-split-built+ADR-026-cleared | DRAFT | true  | CL-CONSUMER-05,CL-NPS-01,CL-NPS-09,CL-STRAT-05,CL-IP-04,CL-DPPA-01,CL-TAX-05,CL-DPPA-14 | -
LDS-O-02 | organiser | TRIGGERED | subaccount-split-built              | DRAFT | true  | CL-NPS-09,CL-NPS-01,CL-NPS-02,CL-NPS-06,CL-TAX-05 | -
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
LDS-I-0A | internal | NOW       | -                                   | DRAFT | false | CL-DPPA-01,CL-DPPA-04,CL-DPPA-10 | docs/legal/lds/instruments/internal/LDS-I-0A_dppa_ops_annex.md
LDS-I-04 | internal | TRIGGERED | smile-kyc-or-biometric-live         | DRAFT | false | CL-DPPA-09,CL-DPPA-11,CL-DPPA-12 | -
LDS-I-07 | internal | TRIGGERED | first-real-fee                      | DRAFT | false | CL-TAX-01,CL-TAX-02,CL-TAX-03 | -
LDS-I-08 | internal | NOW       | -                                   | DRAFT | false | CL-IP-05,CL-STRAT-06 | docs/legal/lds/instruments/internal/LDS-I-08_legal_process_response.md
LDS-I-09 | internal | TRIGGERED | money-live                          | DRAFT | false | CL-LDS-01 | -
LDS-I-10 | internal | TRIGGERED | hosted-deploy                       | DRAFT | false | CL-DPPA-06 | -
LDS-I-11 | internal | ACT       | -                                   | DRAFT | false | CL-DPPA-01,CL-COMMS-01,CL-TAX-01,CL-TAX-02,CL-IP-06 | -
LDS-I-12 | internal | TRIGGERED | scale                               | DRAFT | false | CL-STRAT-05 | -
LDS-I-13 | internal | TRIGGERED | wind-down-contemplated              | DRAFT | false | CL-STRAT-02 | -
LDS-M-01 | internal | TRIGGERED | paid-flag-ON                        | DRAFT | false | CL-LDS-03 | -
# --- Employee / contractor ---
LDS-E-01 | corporate | TRIGGERED | first-hire                          | DRAFT | true  | CL-STRAT-02 | -
# --- Corporate (founder/counsel-produced; register tracks) ---
LDS-C-01 | corporate | ACT      | -                                   | DRAFT | false | CL-STRAT-02,CL-STRAT-01,CL-NPS-01,CL-IP-06,CL-NPS-06 | docs/legal/briefing/CL_STRAT_02_BRIEFING_PACK.md
LDS-C-02 | corporate | ACT      | -                                   | DRAFT | false | CL-STRAT-02 | -
LDS-C-03 | corporate | NOW      | -                                   | DRAFT | false | CL-CAP-01,CL-CAP-02,CL-CAP-03,CL-CAP-04 | docs/investor/ZUKA_Confidential_Information_Memorandum.md
LDS-C-04 | corporate | NOW      | -                                   | DRAFT | true  | CL-CAP-03,CL-CAP-01,CL-CAP-02,CL-CAP-04,CL-CAP-05,CL-STRAT-02 | docs/legal/lds/instruments/corporate/LDS-C-04_investor_mutual_nda.md
# --- Dormant (reserved, no drafting) ---
LDS-X-01 | person | DORMANT | wallet-thaw                            | DRAFT | false | CL-NPS-07 | -
LDS-X-02 | person | DORMANT | secondary-marketplace-build            | DRAFT | false | CL-NPS-08 | -
LDS-X-03 | person | DORMANT | streaming-build                        | DRAFT | false | CL-IP-01,CL-IP-02,CL-IP-03 | -
LDS-X-04 | internal | DORMANT | b2b-data-product-build                | DRAFT | false | CL-DPPA-13 | -
LDS-X-05 | person | TRIGGERED | regional-expansion                    | DRAFT | false | CL-STRAT-04 | -
```

## Instrument gloss (reading aid — the fenced block above is the machine truth)

| lds_id | What it is |
|---|---|
| LDS-P-01 | Terms of Service |
| LDS-P-02 | Privacy Notice |
| LDS-P-06 | Sign-up consent + age copy |
| LDS-P-0S | Plain summary (EN + Luganda) shown at sign-up |
| LDS-P-03 | Refund & cancellation terms (standalone) |
| LDS-P-04 | Ticket terms (role decided by counsel — see drafting standard §2) |
| LDS-P-07 | Cookie/SDK tracking notice |
| LDS-P-08 | SMS terms incl. STOP/HELP |
| LDS-P-09 | Fee disclosure |
| LDS-P-10 | Notice-and-takedown + repeat-infringer policy |
| LDS-P-11 | Attendee image-rights clause + door signage copy |
| LDS-O-01 | Organiser terms |
| LDS-O-02 | Organiser payout/settlement terms |
| LDS-O-03 | Organiser cancellation/refund obligations |
| LDS-V-01 | Vendor onboarding terms |
| LDS-V-02 | Vendor per-event terms |
| LDS-V-03 | Vendor credential-fee terms |
| LDS-V-04 | Vendor settlement / anti-dodge terms |
| LDS-V-05 | Vendor fingerprint (VS-1) data-subject notice |
| LDS-V-06 | Vendor fingerprint removal route |
| LDS-N-01 | Venue listing terms + verified-badge disclaimer |
| LDS-R-01 | Scanner-operator undertaking |
| LDS-D-00 | ZUKA controller-side DPA / processing-instructions addendum |
| LDS-D-09 | Organiser data roles & sharing arrangement |
| LDS-I-0A | DPPA ops annex (ROPA · retention · breach runbook) |
| LDS-I-04 | DPIA/PIA templates |
| LDS-I-07 | EFRIS receipt template |
| LDS-I-08 | Law-enforcement / legal-process response procedure |
| LDS-I-09 | AML/CFT & suspicious-activity posture |
| LDS-I-10 | Information Security Policy |
| LDS-I-11 | Registrations & licences register (PDPO · UCC sender ID · URA TIN/VAT/EFRIS · URSB · **trade mark**) |
| LDS-I-12 | Insurance register |
| LDS-I-13 | Wind-down / data-exit plan |
| LDS-M-01 | Chargeback / payment-dispute policy |
| LDS-E-01 | Employee/contractor agreement + IP assignment + NDA |
| LDS-C-01 | **Incorporation act**: MEMARTS (advocate-drafted), name reservation, statutory-officer consents — the body path holds the preparatory counsel briefing pack, not the instruments themselves |
| LDS-C-02 | **Founder IP assignment**: code, brand assets, marks, domain → the company |
| LDS-C-03 | Investor Confidential Information Memorandum + disclaimer set |
| LDS-C-04 | **Investor mutual NDA** — gates the CIM; clears counsel *before* it |
| LDS-X-01…05 | Dormant/reserved: wallet · secondary marketplace · streaming IP · B2B data export · regional expansion |

Titles derive from the LDS design spec (`docs/superpowers/specs/2026-07-24-legal-document-system-design.md` §7–§8); if a title and that spec ever disagree, the spec wins and this table is corrected.

## Matters introduced by this register

Three rows above reference `CL-LDS-*` ids that originated here rather than in the
Counsel Clearance Dossier. They were defined in the dossier at **v1.2** and the dossier
now stands at **v1.3 (57 matters)**; the register carries no dangling references.

- `CL-LDS-01` — AML/CFT & suspicious-activity posture (accountable-person question, FIA
  route, sanctions/PEP) for `LDS-I-09`.
- `CL-LDS-02` — attendee image-rights / media-capture-at-gatherings basis for `LDS-P-11`.
- `CL-LDS-03` — chargeback / payment-dispute question for `LDS-M-01`.

## Status vocabulary

- `NOW` — trigger has fired or fires at the pilot; draft in this effort.
- `TRIGGERED` — reserved, with a named trigger that has not fired; do not draft yet.
- `DORMANT` — frozen capability; no drafting.
- `TRACK` — register watches it; counsel, founder, or a counterparty produces it.
- `ACT` — not a document at all: a registration or a build action.

## counsel_status vocabulary

`DRAFT` → `WITH-COUNSEL` → `INTERIM` → `CLEARED` → `SUPERSEDED`. `INTERIM` may never
carry `requires_acceptance: true` (see `LDS_ACCEPTANCE_MODEL.md`).
