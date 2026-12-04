/**
 * Strict, side-effect-free request validation for the planned call-signaling relay.
 *
 * This module validates only the wire envelope. It does NOT authenticate users,
 * authorize participants, check privacy, rate-limit, or validate call state.
 * Those checks must remain server-side in the Edge Function/database.
 */

export const MAX_CALL_SIGNAL_BODY_BYTES = 16 * 1024;
export const MAX_SDP_BYTES = 12 * 1024;

const UUID_RE = /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i;

export type CallSignalAction =
  | "invite" | "ringing" | "answer" | "decline" | "end"
  | "ginvite" | "gdecline" | "gjoined" | "gpresent" | "goffer" | "ganswer" | "gleft";

export type SessionDescription = { type: "offer" | "answer"; sdp: string };

type BaseRequest = { action: CallSignalAction };
export type CallSignalRequest =
  | (BaseRequest & { action: "invite"; call_id: string; to: string; video: boolean; sdp: SessionDescription })
  | (BaseRequest & { action: "ringing" | "decline" | "end" | "gdecline" | "gjoined" | "gleft"; call_id: string })
  | (BaseRequest & { action: "answer"; call_id: string; sdp: SessionDescription })
  | (BaseRequest & { action: "ginvite"; call_id: string; conversation_id: string; video: boolean })
  | (BaseRequest & { action: "gpresent"; call_id: string; to: string })
  | (BaseRequest & { action: "goffer"; call_id: string; to: string; sdp: SessionDescription })
  | (BaseRequest & { action: "ganswer"; call_id: string; to: string; sdp: SessionDescription });

export type ValidationResult =
  | { ok: true; value: CallSignalRequest }
  | { ok: false; reason: "body_too_large" | "invalid_json" | "invalid_shape" | "unknown_action" | "invalid_field" | "invalid_sdp" };

function isRecord(value: unknown): value is Record<string, unknown> {
  return typeof value === "object" && value !== null && !Array.isArray(value);
}

function hasExactKeys(value: Record<string, unknown>, allowed: string[]): boolean {
  const keys = Object.keys(value);
  return keys.length === allowed.length && keys.every((key) => allowed.includes(key));
}

function isUuid(value: unknown): value is string {
  return typeof value === "string" && UUID_RE.test(value);
}

function isSdp(value: unknown, expectedType: "offer" | "answer"): value is SessionDescription {
  if (!isRecord(value) || !hasExactKeys(value, ["type", "sdp"])) return false;
  if (value.type !== expectedType || typeof value.sdp !== "string" || value.sdp.length === 0) return false;
  return new TextEncoder().encode(value.sdp).byteLength <= MAX_SDP_BYTES;
}

function fail(reason: Exclude<ValidationResult, { ok: true }>["reason"]): ValidationResult {
  return { ok: false, reason };
}

/** Parse an untrusted JSON body. Unknown keys are rejected, not silently forwarded. */
export function parseCallSignalRequest(rawBody: string): ValidationResult {
  if (new TextEncoder().encode(rawBody).byteLength > MAX_CALL_SIGNAL_BODY_BYTES) {
    return fail("body_too_large");
  }

  let parsed: unknown;
  try {
    parsed = JSON.parse(rawBody);
  } catch {
    return fail("invalid_json");
  }
  if (!isRecord(parsed) || typeof parsed.action !== "string") return fail("invalid_shape");

  const action = parsed.action;
  switch (action) {
    case "invite":
      if (!hasExactKeys(parsed, ["action", "call_id", "to", "video", "sdp"])) return fail("invalid_shape");
      if (!isUuid(parsed.call_id) || !isUuid(parsed.to) || typeof parsed.video !== "boolean") return fail("invalid_field");
      if (!isSdp(parsed.sdp, "offer")) return fail("invalid_sdp");
      return { ok: true, value: parsed as CallSignalRequest };

    case "ringing":
    case "decline":
    case "end":
    case "gdecline":
    case "gjoined":
    case "gleft":
      if (!hasExactKeys(parsed, ["action", "call_id"])) return fail("invalid_shape");
      if (!isUuid(parsed.call_id)) return fail("invalid_field");
      return { ok: true, value: parsed as CallSignalRequest };

    case "answer":
      if (!hasExactKeys(parsed, ["action", "call_id", "sdp"])) return fail("invalid_shape");
      if (!isUuid(parsed.call_id)) return fail("invalid_field");
      if (!isSdp(parsed.sdp, "answer")) return fail("invalid_sdp");
      return { ok: true, value: parsed as CallSignalRequest };

    case "ginvite":
      if (!hasExactKeys(parsed, ["action", "call_id", "conversation_id", "video"])) return fail("invalid_shape");
      if (!isUuid(parsed.call_id) || !isUuid(parsed.conversation_id) || typeof parsed.video !== "boolean") return fail("invalid_field");
      return { ok: true, value: parsed as CallSignalRequest };

    case "gpresent":
      if (!hasExactKeys(parsed, ["action", "call_id", "to"])) return fail("invalid_shape");
      if (!isUuid(parsed.call_id) || !isUuid(parsed.to)) return fail("invalid_field");
      return { ok: true, value: parsed as CallSignalRequest };

    case "goffer":
    case "ganswer":
      if (!hasExactKeys(parsed, ["action", "call_id", "to", "sdp"])) return fail("invalid_shape");
      if (!isUuid(parsed.call_id) || !isUuid(parsed.to)) return fail("invalid_field");
      if (!isSdp(parsed.sdp, action === "goffer" ? "offer" : "answer")) return fail("invalid_sdp");
      return { ok: true, value: parsed as CallSignalRequest };

    default:
      return fail("unknown_action");
  }
}
