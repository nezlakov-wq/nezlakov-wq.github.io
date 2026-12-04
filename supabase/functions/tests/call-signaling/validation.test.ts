import { parseCallSignalRequest, MAX_CALL_SIGNAL_BODY_BYTES, MAX_SDP_BYTES } from "../../_shared/call-signaling-validation.ts";

const A = "11111111-1111-4111-8111-111111111111";
const B = "22222222-2222-4222-8222-222222222222";
const CALL = "33333333-3333-4333-8333-333333333333";
const SDP_OFFER = { type: "offer", sdp: "v=0" };
const SDP_ANSWER = { type: "answer", sdp: "v=0" };

function assert(condition: unknown, message = "assertion failed"): asserts condition {
  if (!condition) throw new Error(message);
}
function expectOk(value: unknown) {
  const result = parseCallSignalRequest(JSON.stringify(value));
  assert(result.ok, "expected valid request");
}
function expectFail(value: unknown, reason?: string) {
  const result = parseCallSignalRequest(JSON.stringify(value));
  assert(!result.ok, "expected invalid request");
  if (reason) assert(result.reason === reason, "expected " + reason + ", got " + result.reason);
}

Deno.test("accepts every supported direct and group event shape", () => {
  const valid = [
    { action: "invite", call_id: CALL, to: B, video: false, sdp: SDP_OFFER },
    { action: "ringing", call_id: CALL },
    { action: "answer", call_id: CALL, sdp: SDP_ANSWER },
    { action: "decline", call_id: CALL },
    { action: "end", call_id: CALL },
    { action: "ginvite", call_id: CALL, conversation_id: A, video: true },
    { action: "gdecline", call_id: CALL },
    { action: "gjoined", call_id: CALL },
    { action: "gpresent", call_id: CALL, to: B },
    { action: "goffer", call_id: CALL, to: B, sdp: SDP_OFFER },
    { action: "ganswer", call_id: CALL, to: B, sdp: SDP_ANSWER },
    { action: "gleft", call_id: CALL },
  ];
  for (const request of valid) expectOk(request);
});

Deno.test("rejects malformed JSON and non-object envelopes", () => {
  assert(parseCallSignalRequest("{").ok === false);
  assert(parseCallSignalRequest("null").ok === false);
  assert(parseCallSignalRequest("[]").ok === false);
  assert(parseCallSignalRequest('"invite"').ok === false);
});

Deno.test("rejects unknown actions and unknown top-level fields", () => {
  expectFail({ action: "probe" }, "unknown_action");
  expectFail({ action: "ringing", call_id: CALL, from: A }, "invalid_shape");
  expectFail({ action: "invite", call_id: CALL, to: B, video: false, sdp: SDP_OFFER, from: A }, "invalid_shape");
});

Deno.test("rejects malformed identifiers and non-boolean video flags", () => {
  expectFail({ action: "invite", call_id: "bad", to: B, video: false, sdp: SDP_OFFER }, "invalid_field");
  expectFail({ action: "ginvite", call_id: CALL, conversation_id: A, video: "false" }, "invalid_field");
  expectFail({ action: "answer", call_id: "bad", sdp: SDP_ANSWER }, "invalid_field");
});

Deno.test("binds SDP type to the action", () => {
  expectFail({ action: "invite", call_id: CALL, to: B, video: false, sdp: SDP_ANSWER }, "invalid_sdp");
  expectFail({ action: "answer", call_id: CALL, sdp: SDP_OFFER }, "invalid_sdp");
  expectFail({ action: "goffer", call_id: CALL, to: B, sdp: SDP_ANSWER }, "invalid_sdp");
  expectFail({ action: "ganswer", call_id: CALL, to: B, sdp: SDP_OFFER }, "invalid_sdp");
});

Deno.test("rejects empty and oversized SDP", () => {
  expectFail({ action: "invite", call_id: CALL, to: B, video: false, sdp: { type: "offer", sdp: "" } }, "invalid_sdp");
  expectFail({ action: "invite", call_id: CALL, to: B, video: false, sdp: { type: "offer", sdp: "x".repeat(MAX_SDP_BYTES + 1) } }, "invalid_sdp");
});

Deno.test("rejects oversized UTF-8 request bodies", () => {
  const result = parseCallSignalRequest(JSON.stringify({ action: "ringing", call_id: CALL, padding: "x".repeat(MAX_CALL_SIGNAL_BODY_BYTES) }));
  assert(!result.ok && result.reason === "body_too_large");
});

Deno.test("does not accept client-authored identity or recipient lists", () => {
  expectFail({ action: "ginvite", call_id: CALL, conversation_id: A, video: false, members: [A, B] }, "invalid_shape");
  expectFail({ action: "invite", call_id: CALL, to: B, video: false, sdp: SDP_OFFER, fromName: "admin" }, "invalid_shape");
});
