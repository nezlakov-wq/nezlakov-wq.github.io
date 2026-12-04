# Call signaling relay — implementation blueprint

**Status:** implementation design, not deployed  
**Scope:** direct and group WebRTC signaling; preserve current WebRTC/ICE behavior.

## Why the first relay must cover every event

The current client sends the following signaling events through `sendCall(uid, payload)`:

- Direct: `invite` (includes SDP offer), `ringing`, `answer` (includes SDP answer), `decline`, `end`.
- Group: event names beginning with `g`, dispatched to `onGroupMsg`; group offers/answers and membership events also travel through the same transport.

A partial migration that relays only `invite` would leave SDP answers and group signaling on the insecure direct-Broadcast path. Removing the broad INSERT policy before all event paths move would break calls. Therefore the policy cutover must be atomic with full client adoption or use a short, monitored compatibility window.

## Verified database facts

- Realtime policy `calls_receive_own`: authenticated SELECT is allowed only when topic is exactly `call-<auth.uid()>` and extension is Broadcast.
- Realtime policy `calls_send_allowed`: authenticated INSERT permits the user's own topic OR any `call-%` topic when `privacy_blocks(topic UUID, 'hide_calls')` returns false.
- `public.privacy_blocks(uuid,text)` has no `hide_calls` branch and returns false for that field.
- The current web client trusts `payload.from` and `payload.fromName` for inbound direct invites and uses `payload.sdp` to establish the peer connection.

## Database migration requirements

Do not execute until the schema and all client flows have been reviewed.

### 1. Fix privacy helper

Add a `hide_calls` branch reading `profiles.hide_calls`. Confirm that the column exists and that the setting is actually persisted by the current UI before writing the migration. Test true, false, NULL, unknown field, and missing profile.

### 2. Add server-owned call session state

Create a private schema table (not exposed via Data API), conceptually:

```sql
private.call_sessions (
  call_id uuid primary key,
  kind text not null check (kind in ('direct', 'group')),
  conversation_id uuid null,
  initiator_id uuid not null,
  participant_ids uuid[] not null,
  status text not null check (status in ('ringing', 'active', 'ended', 'declined', 'expired')),
  created_at timestamptz not null default now(),
  expires_at timestamptz not null,
  updated_at timestamptz not null default now()
)
```

Requirements:
- No client grants; service-role-only access through the Edge Function.
- Direct call participant list contains exactly initiator and validated recipient.
- Group list is derived from current `conversation_members`, not accepted from client input; enforce current product limit (currently up to four peers) and group type.
- State transitions are conditional updates to prevent replay and race conditions.
- Expire ringing sessions; cap active sessions per user.
- Do not persist SDP or media payloads in the database.

### 3. Persistent rate limit

Use a private rate-limit table or an atomic SQL RPC, not Edge Function memory. Rate-limit by authenticated sender and recipient; include a global per-sender ceiling for group invitations. Ensure concurrent requests cannot bypass limits.

## Edge Function contract

Function name: `call-signaling`, JWT verification enabled.

Request body (strict schema; no arbitrary passthrough):

- `action`: allowlisted event name.
- `call_id`: UUID for follow-up events.
- `to`: UUID only for starting a direct call.
- `conversation_id`: UUID only for starting a group call.
- `video`: boolean only for invite.
- `sdp`: object with `type` in offer/answer and bounded string `sdp`; reject oversized bodies.
- Group-specific target/member data is never accepted as authoritative client input.

Server behavior:
1. Resolve caller using Auth `getUser(accessToken)`; never trust JSON sender IDs.
2. Validate target membership and privacy setting.
3. For `invite`, create a server-owned session and derive sender identity/name from Auth/profile.
4. For follow-up events, load the session and verify caller is a participant, recipient is another participant, session is not expired, and transition is allowed.
5. For group events, verify the conversation membership still matches the session; reject removed members.
6. Send Broadcast using service credentials only to the intended participant topic(s).
7. Never echo a client-provided `from` or `fromName`; server authors those fields.
8. Return generic authorization errors; do not reveal whether a target exists or has blocked calls.

Use the project's pinned Supabase JS version if one exists. If no version is pinned in the Edge Function setup, pin it before adding a new dependency.

## Client changes

- Replace `sendCall(uid, payload)` with a typed `functions.invoke('call-signaling', ...)` wrapper.
- Convert every direct and group event path; no remaining direct outbound Broadcast calls.
- Continue subscribing to `call-<my UID>` for inbound Broadcast.
- Validate inbound event schema and active call/session IDs before applying SDP.
- Treat sender ID/name as server-authored, not client proof.
- Keep ICE gathering, `RTCPeerConnection`, codecs, TURN and media setup unchanged in this phase.

## Cutover order

1. Confirm `profiles.hide_calls` exists and inspect current group event names/payloads.
2. Implement migration and private RPC/table in a disposable Supabase branch.
3. Implement Edge Function and Deno tests for schema validation/state transitions.
4. Add integration tests for direct and group calls.
5. Deploy function to non-production and test with two or more accounts/devices.
6. Update Web client to route every outbound event through relay.
7. Verify no remaining direct outbound Broadcast send call exists.
8. Only then replace `calls_send_allowed` with a receive-only-safe policy / remove direct INSERT.
9. Verify RLS, logs, Advisors, and full call regression suite.
10. Port the same contract to Android.

## Required tests

- Sender identity spoofing (`from`, `fromName`) is ignored/rejected.
- Direct call recipient not found, blocked, or hide_calls=true: generic rejection.
- User outside a call session cannot send answer/end/ringing.
- A session participant cannot send an event to a nonparticipant.
- Expired, declined, ended, and replayed call IDs are rejected.
- Concurrent duplicate invites do not create multiple active sessions.
- Group initiator must be a current member of a group conversation.
- Group recipient list is server-derived; forged participant IDs are rejected.
- Member removed during a call cannot continue signaling.
- SDP type mismatch and oversized SDP are rejected.
- Rate limits hold under concurrent requests.
- Both Web and Android can subscribe to their own private receive topic.
- Direct audio/video and group calls work with current TURN settings.
- No service-role key appears in client bundles, logs, or responses.

## Explicit non-goals

No production change, deploy, TURN change, media encryption change, or client cutover is included in this blueprint. The current Realtime policies remain active until the complete relay is deployed and verified.


## ACL verification correction (2026-12-04)

Do not treat arbitrary cross-topic spoofing as a confirmed live exploit yet. The live ACL for `public.privacy_blocks(uuid,text)` grants EXECUTE to `service_role` only; authenticated cannot execute it. The current INSERT policy calls this function for cross-topic writes, so such writes should be rejected under ordinary RLS evaluation. Confirm with a two-user integration test. The `profiles.hide_calls` column exists as nullable boolean, but the helper has no matching branch. Avoid granting EXECUTE on the generic helper to authenticated: it accepts arbitrary target/field and could expose other users' privacy flags. Prefer a narrowly scoped server-side relay and a dedicated authorization path.
