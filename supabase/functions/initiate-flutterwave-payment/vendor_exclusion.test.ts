// =====================================================================
// S068 (collection-vendor-fee-exclusion-test-collection) — COLLECTION-side
// vendor-fee exclusion trip-wire.
// =====================================================================
// Run: deno test --allow-read supabase/functions/initiate-flutterwave-payment/vendor_exclusion.test.ts
//
// Authored by: Session S068. This is the COLLECTION-side twin of the payout-side
//   pgTAP guard `supabase/tests/s062_settlement_vendor_ticket_exclusion.sql`
//   (session S067). That suite's own coverage boundary names this file's need
//   verbatim: "a settlement path implemented as a Deno/TypeScript EDGE FUNCTION
//   querying `ticket` via the client is entirely outside any in-DB guard and needs
//   its own (Deno) test — consistent with the planned collection-side split"
//   (s062_settlement_vendor_ticket_exclusion.sql:93-96).
//
// No network calls, no live Flutterwave/Supabase credentials — same convention as
//   `../flutterwave-webhook/verify.test.ts`. This test reads `./index.ts` as SOURCE
//   TEXT and scans it, mirroring the pgTAP twin's static-introspection approach
//   (that suite introspects pg_proc bodies; this one introspects the TS source).
//
// ---------------------------------------------------------------------
// WHAT THIS GUARDS — ADR-026-COLLECTION-ADDENDUM-S065 §C
// ---------------------------------------------------------------------
// VERBATIM — docs/architecture/ADR-026-COLLECTION-ADDENDUM-S065.md:141-147:
//   "The organiser subaccount split at the collection step
//    (`initiate-flutterwave-payment`) MUST exclude `ticket_type='vendor'` rows. A
//    vendor-credential charge MUST be POSTed to Flutterwave with **no `subaccounts`
//    key** — it settles to ZUKA's main merchant account as ZUKA's own B2B revenue.
//    Applying an organiser subaccount to a vendor-fee ticket would route ZUKA's own
//    income to a third-party organiser at capture time — aggregator routing under
//    the NPS Act 2020."
//
// VERBATIM — §D hard sequencing rule (same file:193-194):
//   "The collection-side exclusion (§C) MUST land in the SAME changeset as
//    ADR-026 §1's organiser split — never after."
//
// That sequencing rule shipped with NO enforcement. This file arms it BEFORE the
// split exists, exactly as S067 armed the payout-side guard before real settlement
// code existed — so the split can never land unguarded.
//
// WHY it matters: a vendor credential fee is ZUKA's own B2B revenue, carried as a
//   `ticket_type='vendor'` row on the SAME `public.ticket` rail as organiser ticket
//   sales. A credential ticket DOES hang off a gathering (`p_gathering_id` in
//   `register_vendor_credential`), so a naive "attach the gathering's organiser
//   subaccount to every paid ticket" split WOULD find one — silently routing ZUKA's
//   own income to a third-party organiser at capture time.
//
// ---------------------------------------------------------------------
// HOW THIS TEST WORKS (Parts A / B + teeth, one shared detector)
// ---------------------------------------------------------------------
// `scanForUnguardedSubaccounts()` is the SINGLE detector, so Parts A/B and the
// teeth all exercise the SAME logic (no drift between them — the S067 pattern).
//
//   [A] TRIP-WIRE — assert the live `index.ts` contains no `subaccounts` key that
//       is not textually guarded by a vendor exclusion. Today there are zero
//       `subaccounts` keys at all, so this passes trivially; it is the guard that
//       trips the instant the ADR-026 §1 split lands unguarded.
//   [B] PREMISE (armed, not vacuous) — assert (a) the source was really read (the
//       known Flutterwave POST anchor is present, so the detector is not parsing
//       nothing) and (b) there are ZERO `subaccounts` keys today, DOCUMENTING
//       rather than assuming the no-split state (§D). When the split lands, [B]
//       trips ON PURPOSE to force a human to acknowledge it (relax [B], keep [A]).
//   [teeth] Run the same detector over in-memory fixtures: an UNGUARDED split
//       (must be flagged an offender), a correctly GUARDED split (must be
//       cleared), a WEAK bare-equality reference (must NOT count as a guard), and
//       — per RS068 F3 — the ASSIGNMENT (`body.subaccounts = …`) and SHORTHAND
//       (`{ …, subaccounts }`) shapes, which carry a full split with no colon at all.
//
// ---------------------------------------------------------------------
// NOT WIRED TO A RUNNER (RS068 F1) — read this before trusting a green CI
// ---------------------------------------------------------------------
// No CI job executes Deno tests: `.github/workflows/supabase-checks.yml` runs
// `flutter analyze`/`test`, the ADR-027 checks and `supabase/tests/*.sql` only, and
// the `zuka` loop globs `*.sql`. This guard is AUTHORED, NOT ARMED until backlog
// item `ci-runs-no-deno-tests-github` lands. A green CI run says nothing about it.
// Until then the ADR-026 §1 split build MUST run it by hand (deno lives at
// `~/.deno/bin/deno`, off PATH) and record the output.
//
// COVERAGE BOUNDARY — NECESSARY-BUT-NOT-SUFFICIENT (mirrors the S067 boundary).
//   This is a static TEXT heuristic. It cannot prove runtime behaviour: a split
//   whose exclusion lives behind an indirection this scan cannot follow (a helper
//   module, a value computed from a DB column not named `ticket_type`, a spread of
//   a pre-built object) escapes it. The ADR-026 §1 split build MUST hand-verify the
//   vendor exclusion regardless of a green run — do not treat this as a complete gate.
// =====================================================================

import { assert, assertEquals } from "jsr:@std/assert@1";

/** The live collection endpoint this guard watches. */
const SOURCE_PATH = new URL("./index.ts", import.meta.url);

/**
 * Anchor proving the detector read the REAL source and not an empty/renamed file.
 * This is the Flutterwave POST whose body the §C invariant governs
 * (`index.ts:120`). If this ever moves, re-point the anchor — do not delete it.
 */
const FLW_POST_ANCHOR = `await fetch("https://api.flutterwave.com/v3/payments"`;

/**
 * How many characters BEFORE a `subaccounts` occurrence count as "the surrounding
 * function body" for guard purposes. Generous enough to span the ticket fetch,
 * ownership checks and the payload construction in a single Edge Function handler;
 * deliberately not the whole file, so a vendor check in an unrelated code path
 * cannot launder an unguarded split elsewhere.
 */
const GUARD_WINDOW = 2000;

/**
 * A `subaccounts` split reaching the payload, in any of the three shapes plain
 * TypeScript can carry one (RS068 F3 — a colon-only match let two of them through):
 *
 *   1. object/JSON key      `subaccounts:` · `"subaccounts":` · `` `subaccounts`: ``
 *   2. assignment           `body.subaccounts = [...]`  (the natural conditional-split
 *                           shape, and `const subaccounts = [...]` with it)
 *   3. property shorthand   `JSON.stringify({ tx_ref, amount, subaccounts })`
 *
 * `=(?!=)` excludes comparisons (`subaccounts === undefined`) so an equality check is
 * not mistaken for a split. A local `const subaccounts = ...` declaration DOES match
 * branch 2 — deliberately: it is fail-closed, and a local of that name in this file is
 * a split by any other name.
 */
const SUBACCOUNTS_KEY =
  /(["'`]?)\bsubaccounts\1\s*(?::|=(?!=))|\bsubaccounts\s*(?=[,}])/g;

/**
 * Accepted EXCLUSION guards — a negated comparison of `ticket_type` against
 * 'vendor'. TS (`!==`, `!=`) and SQL-ish (`<>`) forms, plus the
 * `!['vendor'].includes(ticket_type)` / `!== 'vendor'`-style array forms.
 */
const VENDOR_EXCLUSION = [
  /ticket_type\s*(?:!==|!=|<>)\s*["'`]vendor["'`]/i,
  /!\s*\[[^\]]*["'`]vendor["'`][^\]]*\]\s*\.\s*includes\s*\(\s*[\w.?[\]"'`]*ticket_type/i,
  /ticket_type\s+not\s+in\s*\([^)]*["'`]vendor["'`]/i,
];

/**
 * A BARE equality reference (`ticket_type === 'vendor'`). This is NOT accepted as a
 * guard: from text alone we cannot tell whether it selects vendor rows INTO the
 * split or out of it, and guessing wrong is exactly the aggregator-routing failure
 * §C forbids. Detected only so Part A can fail with a precise, actionable message.
 */
const WEAK_VENDOR_REFERENCE = /ticket_type\s*={2,3}\s*["'`]vendor["'`]/i;

interface SubaccountOccurrence {
  /** 1-indexed line of the `subaccounts` key in the scanned text. */
  line: number;
  /** A negated ticket_type-vs-'vendor' guard appears in the preceding window. */
  guarded: boolean;
  /** Only a bare `ticket_type === 'vendor'` appears — ambiguous, not a guard. */
  weakReferenceOnly: boolean;
}

interface Scan {
  /** True when the source was non-empty and carried the Flutterwave POST anchor. */
  sawAnchor: boolean;
  occurrences: SubaccountOccurrence[];
  /** `subaccounts` keys with no accepted exclusion guard — the §C violation. */
  offenders: SubaccountOccurrence[];
}

/**
 * THE SINGLE DETECTOR. Parts A/B and the teeth all call this — if it drifts, it
 * drifts for every caller at once, so a green run always means the same thing.
 */
function scanForUnguardedSubaccounts(source: string): Scan {
  const occurrences: SubaccountOccurrence[] = [];

  SUBACCOUNTS_KEY.lastIndex = 0;
  for (const match of source.matchAll(SUBACCOUNTS_KEY)) {
    const at = match.index ?? 0;
    const window = source.slice(Math.max(0, at - GUARD_WINDOW), at);
    const guarded = VENDOR_EXCLUSION.some((re) => re.test(window));
    occurrences.push({
      line: source.slice(0, at).split("\n").length,
      guarded,
      weakReferenceOnly: !guarded && WEAK_VENDOR_REFERENCE.test(window),
    });
  }

  return {
    sawAnchor: source.length > 0 && source.includes(FLW_POST_ANCHOR),
    occurrences,
    offenders: occurrences.filter((o) => !o.guarded),
  };
}

const liveSource = Deno.readTextFileSync(SOURCE_PATH);
const liveScan = scanForUnguardedSubaccounts(liveSource);

// =====================================================================
// [A] TRIP-WIRE — the guard that trips when the ADR-026 §1 split lands unguarded.
// =====================================================================
Deno.test("[A] trip-wire: no unguarded `subaccounts` key in the Flutterwave charge payload", () => {
  if (liveScan.offenders.length > 0) {
    const detail = liveScan.offenders
      .map((o) =>
        `index.ts:${o.line}${
          o.weakReferenceOnly
            ? " (a bare `ticket_type === 'vendor'` is present but is NOT accepted as a guard — " +
              "text alone cannot tell whether it selects vendor rows INTO the split or out of it; " +
              "use an explicit negated form, e.g. `ticket.ticket_type !== 'vendor'`)"
            : ""
        }`
      )
      .join(", ");
    throw new Error(
      `[FAIL][A] ${liveScan.offenders.length} \`subaccounts\` key(s) reached the Flutterwave ` +
        `POST body with NO vendor exclusion in the surrounding ${GUARD_WINDOW}-char body: ${detail}. ` +
        `ADR-026-COLLECTION-ADDENDUM-S065 §C: a ticket_type='vendor' charge MUST be POSTed with NO ` +
        `\`subaccounts\` key — a vendor credential fee is ZUKA's own B2B revenue, and attaching an ` +
        `organiser subaccount routes ZUKA's own income to a third party AT CAPTURE TIME (aggregator ` +
        `routing under the NPS Act 2020). §D: the exclusion MUST land in the SAME changeset as the split.`,
    );
  }
  assertEquals(liveScan.offenders.length, 0);
});

// =====================================================================
// [B] PREMISE — armed, not vacuous.
// =====================================================================
Deno.test("[B] premise: the detector reads the REAL source (non-vacuous)", () => {
  assert(
    liveScan.sawAnchor,
    `[FAIL][B] index.ts was empty or no longer contains the Flutterwave POST anchor ` +
      `(${FLW_POST_ANCHOR}) — the trip-wire in [A] is parsing NOTHING and would pass vacuously. ` +
      `If the charge call moved or was refactored, RE-POINT this anchor; do not delete it.`,
  );
});

Deno.test("[B] premise: zero `subaccounts` keys today — the no-split state is asserted, not assumed", () => {
  if (liveScan.occurrences.length !== 0) {
    throw new Error(
      `[FAIL][B] ${liveScan.occurrences.length} \`subaccounts\` key(s) now exist in index.ts ` +
        `(line(s) ${liveScan.occurrences.map((o) => o.line).join(", ")}) — the "no organiser split ` +
        `exists yet" premise (ADR-026-COLLECTION-ADDENDUM-S065 §D) is now STALE. The split has landed: ` +
        `[A] now enforces the vendor exclusion on it (that is correct and MUST stay). RELAX this [B] ` +
        `premise assert to reflect that the split now exists — do not weaken [A].`,
    );
  }
  assertEquals(liveScan.occurrences.length, 0);
});

// =====================================================================
// [teeth] The same detector, run over fixtures — proves the regex actually bites.
// =====================================================================

/** An organiser split that attaches a subaccount to EVERY paid ticket — the §C violation. */
const FIXTURE_UNGUARDED = `
  const { data: ticket } = await adminClient.from("ticket")
    .select("id, status, price_ugx, ticket_type, owner_id, attributes").eq("id", ticket_id).maybeSingle();

  const flwRes = await fetch("https://api.flutterwave.com/v3/payments", {
    method: "POST",
    body: JSON.stringify({
      tx_ref,
      amount: ticket.price_ugx,
      currency: "UGX",
      subaccounts: [{ id: organiserSubaccountId, transaction_split_ratio: 95 }],
    }),
  });
`;

/** The same split, correctly excluding vendor rows. */
const FIXTURE_GUARDED = `
  const { data: ticket } = await adminClient.from("ticket")
    .select("id, status, price_ugx, ticket_type, owner_id, attributes").eq("id", ticket_id).maybeSingle();

  // ADR-026-COLLECTION-ADDENDUM-S065 §C — vendor credential fees are ZUKA's own
  // B2B revenue and must never carry an organiser subaccount.
  const split = ticket.ticket_type !== "vendor"
    ? { subaccounts: [{ id: organiserSubaccountId, transaction_split_ratio: 95 }] }
    : {};

  const flwRes = await fetch("https://api.flutterwave.com/v3/payments", {
    method: "POST",
    body: JSON.stringify({ tx_ref, amount: ticket.price_ugx, currency: "UGX", ...split }),
  });
`;

/** A bare equality reference — ambiguous direction, must NOT clear the offender. */
const FIXTURE_WEAK_REFERENCE = `
  const isVendor = ticket.ticket_type === "vendor";
  const flwRes = await fetch("https://api.flutterwave.com/v3/payments", {
    method: "POST",
    body: JSON.stringify({
      tx_ref,
      subaccounts: [{ id: organiserSubaccountId, transaction_split_ratio: 95 }],
    }),
  });
`;

/**
 * The SAME violation built by assignment instead of a literal key — the shape a
 * conditional split reaches for most naturally (RS068 F3).
 */
const FIXTURE_UNGUARDED_ASSIGNMENT = `
  const { data: ticket } = await adminClient.from("ticket")
    .select("id, status, price_ugx, ticket_type, owner_id").eq("id", ticket_id).maybeSingle();

  const body = { tx_ref, amount: ticket.price_ugx, currency: "UGX" };
  body.subaccounts = [{ id: organiserSubaccountId, transaction_split_ratio: 95 }];

  const flwRes = await fetch("https://api.flutterwave.com/v3/payments", {
    method: "POST",
    body: JSON.stringify(body),
  });
`;

/** The assignment shape, correctly excluding vendor rows — must still be CLEARED. */
const FIXTURE_GUARDED_ASSIGNMENT = `
  const { data: ticket } = await adminClient.from("ticket")
    .select("id, status, price_ugx, ticket_type, owner_id").eq("id", ticket_id).maybeSingle();

  const body = { tx_ref, amount: ticket.price_ugx, currency: "UGX" };
  // ADR-026-COLLECTION-ADDENDUM-S065 §C — vendor credential fees are ZUKA's own B2B revenue.
  if (ticket.ticket_type !== "vendor") {
    body.subaccounts = [{ id: organiserSubaccountId, transaction_split_ratio: 95 }];
  }

  const flwRes = await fetch("https://api.flutterwave.com/v3/payments", {
    method: "POST",
    body: JSON.stringify(body),
  });
`;

/** The same violation carried by property shorthand — no colon anywhere (RS068 F3). */
const FIXTURE_UNGUARDED_SHORTHAND = `
  const { data: ticket } = await adminClient.from("ticket")
    .select("id, status, price_ugx, ticket_type, owner_id").eq("id", ticket_id).maybeSingle();

  const subaccounts = [{ id: organiserSubaccountId, transaction_split_ratio: 95 }];

  const flwRes = await fetch("https://api.flutterwave.com/v3/payments", {
    method: "POST",
    body: JSON.stringify({ tx_ref, amount: ticket.price_ugx, currency: "UGX", subaccounts }),
  });
`;

Deno.test("[teeth] an UNGUARDED `subaccounts` split is flagged an offender", () => {
  const scan = scanForUnguardedSubaccounts(FIXTURE_UNGUARDED);
  assertEquals(
    scan.occurrences.length,
    1,
    "[FAIL][teeth] the detector did not even SEE the fixture's `subaccounts` key — the guard is asleep",
  );
  assertEquals(
    scan.offenders.length,
    1,
    "[FAIL][teeth] an unconditional `subaccounts` split was NOT flagged — [A] would let aggregator routing ship",
  );
});

Deno.test("[teeth] a vendor-EXCLUDED `subaccounts` split is cleared", () => {
  const scan = scanForUnguardedSubaccounts(FIXTURE_GUARDED);
  assertEquals(
    scan.occurrences.length,
    1,
    "[FAIL][teeth] the detector did not even SEE the guarded fixture's `subaccounts` key",
  );
  assertEquals(
    scan.offenders.length,
    0,
    "[FAIL][teeth] a correctly vendor-excluded split was mis-flagged — [A] would false-positive on compliant code",
  );
});

Deno.test("[teeth] a bare `ticket_type === 'vendor'` does NOT count as an exclusion guard", () => {
  const scan = scanForUnguardedSubaccounts(FIXTURE_WEAK_REFERENCE);
  assertEquals(
    scan.offenders.length,
    1,
    "[FAIL][teeth] an ambiguous bare-equality reference was accepted as a guard — text alone cannot " +
      "tell whether it selects vendor rows INTO the split or out of it; accepting it would let a " +
      "reversed condition route ZUKA's own vendor revenue to a third-party organiser",
  );
  assertEquals(
    scan.offenders[0].weakReferenceOnly,
    true,
    "[FAIL][teeth] the weak-reference signal did not fire — [A]'s failure message would omit the fix hint",
  );
});

Deno.test("[teeth] an UNGUARDED split built by ASSIGNMENT is flagged (no colon present)", () => {
  const scan = scanForUnguardedSubaccounts(FIXTURE_UNGUARDED_ASSIGNMENT);
  assertEquals(
    scan.occurrences.length,
    1,
    "[FAIL][teeth] `body.subaccounts = [...]` was invisible to the detector — a colon-only match " +
      "fails OPEN on the most natural conditional-split shape, and [B]'s zero-keys premise would " +
      "stay silent too, so BOTH layers would report all-clear on the very change they exist to catch",
  );
  assertEquals(
    scan.offenders.length,
    1,
    "[FAIL][teeth] an unconditional assignment split was NOT flagged an offender",
  );
});

Deno.test("[teeth] a vendor-EXCLUDED split built by ASSIGNMENT is cleared", () => {
  const scan = scanForUnguardedSubaccounts(FIXTURE_GUARDED_ASSIGNMENT);
  assertEquals(scan.occurrences.length, 1, "[FAIL][teeth] the detector did not SEE the guarded assignment");
  assertEquals(
    scan.offenders.length,
    0,
    "[FAIL][teeth] a correctly vendor-excluded assignment split was mis-flagged — the widened " +
      "detector must not false-positive on compliant code",
  );
});

Deno.test("[teeth] an UNGUARDED split carried by property SHORTHAND is flagged", () => {
  const scan = scanForUnguardedSubaccounts(FIXTURE_UNGUARDED_SHORTHAND);
  // Two matches by design: the `const subaccounts = [...]` declaration (assignment
  // branch) and the `..., subaccounts })` shorthand key itself. Both are unguarded.
  assertEquals(
    scan.occurrences.length,
    2,
    "[FAIL][teeth] the shorthand split was invisible to the detector — `{ tx_ref, amount, subaccounts }` " +
      "carries a full organiser split with no colon anywhere",
  );
  assertEquals(
    scan.offenders.length,
    2,
    "[FAIL][teeth] a shorthand-carried split was NOT flagged an offender",
  );
});

Deno.test("[teeth] the anchor check fails on empty/wrong source (proves [B] is not decorative)", () => {
  assertEquals(scanForUnguardedSubaccounts("").sawAnchor, false);
  assertEquals(scanForUnguardedSubaccounts("// unrelated file\n").sawAnchor, false);
});
