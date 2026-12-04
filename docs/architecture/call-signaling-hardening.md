# Moonlit — hardening call signaling

**Date:** 2026-12-04  
**Status:** implementation specification; no production changes  
**Scope:** WebRTC signaling over Supabase Realtime Broadcast

## Confirmed current behavior

1. The Web client sends call events directly to `call-<recipient UUID>` using a private Realtime channel.
2. The current INSERT policy `calls_send_allowed` allows an authenticated user to write to any `call-%` topic, subject only to `privacy_blocks(recipient, 'hide_calls')`.
3. The current SELECT policy limits receiving to the caller's own `call-<auth.uid()>` topic.
4. The current `public.privacy_blocks(uuid,text)` function handles `hide_messages`, `hide_groups`, `hide_voice`, and `hide_forward`, but has no `hide_calls` branch. For `hide_calls`, it returns false. Therefore the policy's apparent privacy check is currently ineffective.
5. Supabase Realtime authorization policies are evaluated when a client joins a channel and cached for that connection; they are not a per-Broadcast-message authorization hook. A policy cannot safely validate each changing event payload's `from` field at send time.

## Security consequence

A signed-in user can publish to another user's call topic and choose arbitrary values for payload fields such as `from` and `fromName`. The receiver currently trusts these values when displaying an incoming call and when sending a response. This supports call-invite spoofing and unwanted incoming-call spam. It does **not** by itself grant access to the recipient's private topic or call media.

## Required target design

Move client-originated call signaling behind an authenticated server relay. Keep Realtime as the delivery transport, not the authorization boundary for sender identity.

### Edge Function: `call-signaling`

- Require a valid Supabase user JWT at the gateway and independently resolve the caller with `auth.getUser(token)`; never trust a caller UUID in JSON.
- Accept a strict allowlist of event types and fields. Reject unknown event types, oversized SDP, malformed UUIDs, invalid booleans, and unexpected properties.
- Derive `from` and `fromName` on the server from the authenticated user and profile row; ignore or reject client-supplied identity fields.
- Validate `to` and any conversation/group identifier against actual membership and applicable privacy/block settings.
- For a direct call, publish only to `call-<validated recipient UUID>`.
- For group signaling, validate the conversation and each target against current membership; do not accept an arbitrary recipient list from the client.
- Validate call state and `callId` for answer/decline/end/ringing events. A user must be a participant in the server-tracked call session before sending follow-up events.
- Apply persistent per-user and per-recipient rate limits. Do not rely only on in-memory Edge Function state.
- Use the service-role key only inside the Edge Function. Never return it or embed it in Web/Android.
- Return a generic rejection response that does not reveal whether a target account exists or has blocked calls.

### Client migration

- Replace direct client `channel.send()` for outbound call signaling with `functions.invoke('call-signaling', ...)`.
- Continue subscribing to the existing private `call-<my UID>` channel for inbound events.
- Treat inbound payload identity as server-authored, but still validate schema, call ID, event transition, and expected peer locally.
- Keep existing WebRTC offer/answer and ICE behavior unchanged in this first migration. Do not change TURN configuration.

### Privacy helper correction

Before relying on the existing privacy policy, add an explicit `hide_calls` branch to `privacy_blocks` and test all supported field values. This is a separate, narrowly scoped database fix and should be shipped with a migration only after checking every existing caller of the helper.

## Acceptance tests

Run against a disposable Supabase project or isolated test environment before production rollout.

| Scenario | Expected result |
|---|---|
| User A sends an invite to B | Relay overwrites identity with A's authenticated ID |
| User A submits `from = B` | Field ignored or request rejected; B cannot be impersonated |
| User A sends to malformed or unknown target | Rejected without account enumeration |
| User A sends to B while B blocks calls | Rejected |
| User A sends to arbitrary group topic | Rejected |
| Non-member sends group signaling | Rejected |
| Non-participant sends answer/end for a call ID | Rejected |
| Repeated invites exceed configured rate | Throttled |
| Missing/expired JWT | Rejected |
| Client tries direct Broadcast to another user's topic | Denied after direct-write policy is removed |
| Recipient subscribes to own private call topic | Continues to receive server-relayed events |
| Existing audio/video call handshake | Works without changing ICE/TURN |

## Rollout sequence

1. Implement the Edge Function and persistent rate-limit/call-session storage in a non-production environment.
2. Add integration tests for direct and group signaling, identity spoofing, privacy, and abuse limits.
3. Deploy the Edge Function.
4. Switch Web clients to the relay while the old policy remains temporarily available for rollback.
5. Verify client adoption and logs.
6. Remove broad direct INSERT access from `calls_send_allowed`; retain only the necessary private receive policy.
7. Verify the policy and run the acceptance suite.
8. Only then port the same relay contract to Android.

## Explicit non-goals

- No changes to TURN/ICE settings.
- No changes to WebRTC media encryption or SDP semantics in this phase.
- No broad revoke of Realtime permissions.
- No production database, Edge Function, Auth, or client changes as part of this document.
- No claim that WebRTC signaling itself makes the media identity-bound E2EE; that remains a separate design requirement.


## ACL caveat — do not label spoofing as confirmed yet

Live ACL verification on 2026-12-04 found that `public.privacy_blocks(uuid,text)` is executable only by `service_role`, not by `authenticated` or `anon`. The current `calls_send_allowed` policy invokes this function on cross-topic INSERTs. Under normal RLS execution this should cause cross-topic writes to fail with a permission error, rather than authorize them. The own-topic OR branch may still work. An integration test with two real authenticated users is required to determine the exact Realtime behavior. Do not remove the policy or grant EXECUTE broadly before that test. The `hide_calls` branch is still missing, and `profiles.hide_calls` does exist.
