// Edge Function: initiate-flutterwave-payment
// Session: S007 (payments-flutterwave)
//
// Capability: The only place ZUKA holds a Flutterwave SECRET key. Takes a
// ticket_id already created by the initiate_ticket_purchase RPC (PAYMENT_PENDING
// status, server-derived price, tx_ref stored on the ticket) and calls
// Flutterwave's v3 Standard Checkout API to get a hosted payment link, which the
// Flutter client opens in the device's external browser (ADR-034 §7.2 — never
// an embedded WebView; entering MoMo PINs inside our own app chrome is exactly
// the phishing surface we must not normalise).
//
// Why this is a separate Edge Function from the RPC (see S007 session record /
// 20260630180001_fn_initiate_ticket_purchase.sql header): plain Postgres cannot
// make a safe synchronous outbound HTTPS call from inside a SECURITY DEFINER
// transaction. Edge Functions are ZUKA's designated external-HTTP + secrets
// boundary (Infrastructure Guide) — the Flutterwave secret key lives only in
// Supabase Edge Function secrets, never in the database or the client.
//
// Auth: verify_jwt = true (see supabase/config.toml [functions.initiate-flutterwave-payment]).
// The Supabase Edge Runtime rejects unauthenticated requests before this code
// runs. We additionally re-verify the caller owns the ticket (defense-in-depth —
// a valid JWT for person A must not fetch a payment link for person B's ticket).
//
// Flutterwave v3 API (sourced — see S007 zuka-researcher report):
//   POST https://api.flutterwave.com/v3/payments
//   Auth: `Authorization: Bearer <FLW_SECRET_KEY>`
//   UGX is natively supported for Uganda MTN/Airtel mobile money + card.
//   Response: data.link — the hosted checkout URL.

import { createClient } from "jsr:@supabase/supabase-js@2";

const FLW_SECRET_KEY = Deno.env.get("FLW_SECRET_KEY");
const SUPABASE_URL = Deno.env.get("SUPABASE_URL")!;
const SUPABASE_SERVICE_ROLE_KEY = Deno.env.get("SUPABASE_SERVICE_ROLE_KEY")!;
// zukaapp.com is ZUKA's registered domain (2026-07-25). The previous default
// named `zuka.app`, which ZUKA has never owned — a post-payment redirect (and
// the synthetic customer email below) pointing at a third party's host.
const FLW_CHECKOUT_REDIRECT_URL =
  Deno.env.get("FLW_CHECKOUT_REDIRECT_URL") ?? "https://zukaapp.com/checkout/return";

interface TicketRow {
  id: string;
  status: string;
  price_ugx: number;
  owner_id: string | null;
  attributes: { tx_ref?: string; tier_id?: string };
}

Deno.serve(async (req: Request) => {
  if (req.method !== "POST") {
    return new Response(JSON.stringify({ error: "method_not_allowed" }), { status: 405 });
  }
  if (!FLW_SECRET_KEY) {
    console.error("FLW_SECRET_KEY not configured");
    return new Response(JSON.stringify({ error: "server_misconfigured" }), { status: 500 });
  }

  const authHeader = req.headers.get("Authorization");
  const bearerToken = authHeader?.replace(/^Bearer\s+/i, "");
  if (!bearerToken) {
    return new Response(JSON.stringify({ error: "unauthenticated" }), { status: 401 });
  }

  let ticket_id: string;
  try {
    const body = await req.json();
    ticket_id = body.ticket_id;
    if (!ticket_id) throw new Error("missing ticket_id");
  } catch {
    return new Response(JSON.stringify({ error: "invalid_request_body" }), { status: 400 });
  }

  // service_role client for all DB access — the ticket/person tables have no
  // client SELECT grant at all (20260630150000_harden_table_grants.sql), so
  // ownership below is verified explicitly in code, not via RLS. auth.getUser()
  // accepts the caller's bearer token directly to verify identity without a
  // second user-scoped client instance.
  const adminClient = createClient(SUPABASE_URL, SUPABASE_SERVICE_ROLE_KEY);

  const { data: userData, error: userErr } = await adminClient.auth.getUser(bearerToken);
  if (userErr || !userData?.user) {
    return new Response(JSON.stringify({ error: "unauthenticated" }), { status: 401 });
  }

  const { data: personRow, error: personErr } = await adminClient
    .from("person")
    .select("id")
    .eq("auth_user_id", userData.user.id)
    .single();
  if (personErr || !personRow) {
    return new Response(JSON.stringify({ error: "no_person_record" }), { status: 403 });
  }

  const { data: ticket, error: ticketErr } = await adminClient
    .from("ticket")
    .select("id, status, price_ugx, owner_id, attributes")
    .eq("id", ticket_id)
    .maybeSingle<TicketRow>();

  if (ticketErr || !ticket) {
    return new Response(JSON.stringify({ error: "ticket_not_found" }), { status: 404 });
  }
  if (ticket.owner_id !== personRow.id) {
    return new Response(JSON.stringify({ error: "forbidden" }), { status: 403 });
  }
  if (ticket.status !== "PAYMENT_PENDING") {
    return new Response(
      JSON.stringify({ error: "ticket_not_payable", status: ticket.status }),
      { status: 409 },
    );
  }
  const tx_ref = ticket.attributes?.tx_ref;
  if (!tx_ref) {
    console.error(`Ticket ${ticket.id} has no tx_ref in attributes`);
    return new Response(JSON.stringify({ error: "server_misconfigured" }), { status: 500 });
  }

  // Customer email/phone/name are required by Flutterwave checkout — DPPA 2019
  // flag (S007 zuka-legal pass): this is personal data reaching a third-party
  // processor. Minimal fields only; no extra profile data forwarded.
  const { data: authUser } = await adminClient.auth.admin.getUserById(userData.user.id);
  // Synthetic fallback when the Person has no auth email. MUST stay on a domain
  // ZUKA owns: this value is handed to Flutterwave as the customer email, so a
  // receipt sent to it on an unowned domain would deliver a person's payment
  // details to whoever runs that domain (DPPA 2019).
  const email = authUser?.user?.email ?? `${personRow.id}@zukaapp.com`;
  const phone = authUser?.user?.phone ?? "";

  const flwRes = await fetch("https://api.flutterwave.com/v3/payments", {
    method: "POST",
    headers: {
      Authorization: `Bearer ${FLW_SECRET_KEY}`,
      "Content-Type": "application/json",
    },
    body: JSON.stringify({
      tx_ref,
      amount: ticket.price_ugx,
      currency: "UGX",
      redirect_url: FLW_CHECKOUT_REDIRECT_URL,
      customer: { email, phonenumber: phone, name: email },
      payment_options: "mobilemoneyuganda,card",
      meta: { ticket_id: ticket.id },
    }),
  });

  if (!flwRes.ok) {
    // zuka-security fix (S007 review): never log the raw response body — the
    // request we just sent included customer email/phone (DPPA 2019), and
    // Flutterwave error bodies commonly echo the request back. Log status +
    // tx_ref only; the tx_ref is enough to look the failure up in the
    // Flutterwave dashboard if needed.
    console.error(`Flutterwave /v3/payments failed: status=${flwRes.status} tx_ref=${tx_ref}`);
    return new Response(JSON.stringify({ error: "flutterwave_request_failed" }), { status: 502 });
  }

  const flwJson = await flwRes.json();
  const link = flwJson?.data?.link;
  if (!link) {
    console.error(`Flutterwave response missing data.link tx_ref=${tx_ref}`);
    return new Response(JSON.stringify({ error: "flutterwave_unexpected_response" }), { status: 502 });
  }

  return new Response(JSON.stringify({ link, tx_ref }), {
    status: 200,
    headers: { "Content-Type": "application/json" },
  });
});
