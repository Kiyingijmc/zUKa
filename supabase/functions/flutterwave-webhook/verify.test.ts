// Deno unit tests for verify.ts — signature comparison and payload parsing in
// isolation, no network calls, no live Flutterwave credentials required.
// Run: deno test supabase/functions/flutterwave-webhook/verify.test.ts
//
// NOTE: parseChargeCompletedPayload is tested against Flutterwave's
// *documented* v3 shape only (see the FIELD NAMES UNVERIFIED flag in verify.ts
// and index.ts). Passing here does NOT confirm the parser matches a real
// sandbox event — that verification is still outstanding (S007 watch-outs).

import { assertEquals } from "jsr:@std/assert@1";
import { parseChargeCompletedPayload, verifySignature } from "./verify.ts";

Deno.test("verifySignature: matching hash returns true", () => {
  assertEquals(verifySignature("my-secret-hash", "my-secret-hash"), true);
});

Deno.test("verifySignature: mismatched hash returns false", () => {
  assertEquals(verifySignature("wrong-hash", "my-secret-hash"), false);
});

Deno.test("verifySignature: different-length strings return false (no length leak crash)", () => {
  assertEquals(verifySignature("short", "much-longer-secret-hash"), false);
});

Deno.test("verifySignature: null header returns false", () => {
  assertEquals(verifySignature(null, "my-secret-hash"), false);
});

Deno.test("verifySignature: empty expected hash returns false (never treat unconfigured as valid)", () => {
  assertEquals(verifySignature("anything", ""), false);
});

const DOCUMENTED_SHAPE_FIXTURE = {
  event: "charge.completed",
  data: {
    id: 7788321,
    tx_ref: "ZKA-ABC123",
    flw_ref: "FLW-REF-XYZ",
    status: "successful",
    amount: 15000,
    currency: "UGX",
  },
};

Deno.test("parseChargeCompletedPayload: extracts fields from the documented v3 shape", () => {
  const parsed = parseChargeCompletedPayload(DOCUMENTED_SHAPE_FIXTURE);
  assertEquals(parsed, {
    event: "charge.completed",
    flwTxId: "7788321",
    txRef: "ZKA-ABC123",
    status: "successful",
    amountUgx: 15000,
    currency: "UGX",
  });
});

Deno.test("parseChargeCompletedPayload: non-charge.completed event returns null", () => {
  assertEquals(
    parseChargeCompletedPayload({ event: "transfer.completed", data: {} }),
    null,
  );
});

Deno.test("parseChargeCompletedPayload: missing data object returns null", () => {
  assertEquals(parseChargeCompletedPayload({ event: "charge.completed" }), null);
});

Deno.test("parseChargeCompletedPayload: missing required field returns null (fails safe, not silently)", () => {
  assertEquals(
    parseChargeCompletedPayload({
      event: "charge.completed",
      data: { id: 1, status: "successful", amount: 100, currency: "UGX" }, // no tx_ref
    }),
    null,
  );
});

Deno.test("parseChargeCompletedPayload: non-object input returns null", () => {
  assertEquals(parseChargeCompletedPayload("not an object"), null);
  assertEquals(parseChargeCompletedPayload(null), null);
});
