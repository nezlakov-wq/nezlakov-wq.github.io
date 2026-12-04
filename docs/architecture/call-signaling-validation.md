# Call-signaling request validation

This folder contains a pure request-envelope validator for the planned call-signaling Edge Function.

## What it does

- Accepts only the 12 currently inventoried direct/group event names, preserving the client-generated call ID for session binding.
- Enforces event-specific required fields (including call_id on session creation) and rejects unknown fields.
- Validates UUID-shaped identifiers and boolean video flags.
- Requires SDP offer/answer type to match the event.
- Caps SDP at 12 KiB and the full UTF-8 request body at 16 KiB.
- Rejects client-supplied identity fields and arbitrary group member arrays.

## What it deliberately does not do

This is **not** an authorization layer or a deployable relay. It does not authenticate JWTs, read hide_calls, check call participants or group membership, validate state transitions, rate-limit, or publish Realtime events. The Edge Function must perform all of those checks server-side before delivery. A request passing this parser is not thereby authorized.

The relay remains disconnected from the current Web client. Do not configure or deploy it until the two-account Realtime probe is complete and the session/rate-limit schema plus integration tests are ready.

## Tests

Run with Deno:

    deno test supabase/functions/tests/call-signaling/validation.test.ts
