# Call signaling relay — implementation blueprint

**Status:** design plus isolated request validator/tests prepared; no relay Edge Function, migration, or deployment.
**Scope:** direct and group WebRTC signaling; preserve current WebRTC/ICE behavior.

## Source and live schema facts checked (2026-12-04)

### Current Web transport

- `sendCall(uid, payload)` opens private topic `call-<uid>`, subscribes, sends Broadcast event `call`, then removes the channel.
- `setupCallChannel()` listens on the current user's own private topic `call-<me.id>`.
- Current outbound calls do not set `broadcast.ack: true`; a resolved `send()` promise is not reliable proof that the server accepted and delivered the event.
- Direct events: `invite`, `ringing`, `answer`, `decline`, `end`.
- Group events: `ginvite`, `gdecline`, `gjoined`, `gpresent`, `goffer`, `ganswer`, `gleft`.
- Group calls are mesh and allow **four participants total** (initiator plus up to three others).

See `call-signaling-protocol-matrix.md` for current payloads and handler behavior.

### Current database

Read-only live schema inspection confirmed:

- `public.conversations`: primary key `id`; `is_group` and `is_channel` flags.
- `public.conversation_members`: columns `conversation_id uuid`, `user_id uuid`; composite primary key `(conversation_id, user_id)`; foreign keys to `conversations.id` and `profiles.id`.
- `public.profiles.hide_calls`: nullable boolean, default false.
- Realtime provides `realtime.send(payload jsonb, event text, topic text, private boolean)`; it is not SECURITY DEFINER. The Edge Function should publish through the Supabase Realtime client authenticated with a server-only service credential, never expose that credential to Web.

### Realtime authorization finding

- `calls_receive_own`: authenticated SELECT is allowed only for topic `call-<auth.uid()>` and Broadcast.
- `calls_send_allowed`: authenticated INSERT permits the user's own topic OR any `call-%` topic when `privacy_blocks(topic UUID, 'hide_calls')` returns false.
- `public.privacy_blocks(uuid,text)` has no `hide_calls` branch and its EXECUTE ACL does not grant authenticated access.
- Do not grant authenticated EXECUTE on the generic helper. It accepts arbitrary target/field and could expose other users' privacy flags.
- Do not classify cross-topic spoofing as confirmed live exploit until the two-account probe is run. The policy/helper combination suggests cross-topic writes may be rejected.

Supabase Realtime's documented channel-join authorization allows a client to join when it has at least one read **or** write permission for the topic. Therefore the current `sendCall()` subscribe step does not isolate SELECT from INSERT: an allowed INSERT policy can be sufficient to join even when `calls_receive_own` denies SELECT. The updated live runbook uses the documented no-subscribe REST Broadcast send path to test INSERT authorization independently, while account B separately subscribes to its own topic to verify delivery.

## Required architecture

### Private server-owned tables

Use a private schema not exposed through the public Data API. Prefer normalized participant rows over a UUID array so each member's invite/accept/decline/leave state can be updated atomically.

Conceptual schema (not yet a migration):

```sql
private.call_sessions (
  id uuid primary key,
  kind text not null check (kind in ('direct', 'group')),
  conversation_id uuid null references public.conversations(id),
  initiator_id uuid not null references auth.users(id),
  video boolean not null default false,
  status text not null check (status in ('ringing', 'active', 'ended', 'declined', 'expired')),
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  expires_at timestamptz not null
);

private.call_participants (
  call_id uuid not null references private.call_sessions(id) on delete cascade,
  user_id uuid not null references auth.users(id),
  role text not null check (role in ('initiator', 'participant')),
  status text not null check (status in ('invited', 'ringing', 'joined', 'declined', 'left')),
  invited_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  primary key (call_id, user_id)
);
```

Requirements:
- No client grants; service-role-only access through the Edge Function.
- Do not store SDP, ICE candidates, or media payloads in these tables.
- Direct session has exactly two participants.
- Group session participant list is derived from current `conversation_members`, not accepted from client input. Enforce four participants total.
- Group conversation must be `is_group = true` and `is_channel = false`; initiator must be a current member.
- Use conditional updates / row locks for transitions, expiry, and concurrent duplicate requests.
- Expire ringing sessions and cap active sessions per user.

### Privacy and membership checks

- Read `profiles.hide_calls` on the server when creating direct and group invitations. Treat true as blocked; decide and test null behavior explicitly (recommended fail closed only if product's existing semantics intend null as enabled; current column default is false).
- Confirmed client-side limitation: `peerBlocks(uid, field)` directly selects the other user's `profiles.<field>`, but the live `profiles` SELECT policy permits authenticated users to read only `id = auth.uid()`. The helper catches query errors and returns false. Thus the current preflight check for another user's `hide_calls` fails open; do not rely on it as enforcement.
- The owner can update their own `hide_calls`: live column privileges include authenticated UPDATE for this column, and the profile UPDATE policy is scoped to `auth.uid() = id`. The setting itself can persist, but current peer-side enforcement is not proven. The relay must read it server-side with service credentials.
- The current web helper named `peerBlocks(uid, field)` only reads the target profile's boolean privacy field; it is not a user-block check. Read-only schema search found `contacts` and `privacy_rules`, but no end-user block table/field. Do not invent a block relation. If Moonlit has a separate block feature outside this schema, identify its authoritative source before adding that rule.
- For group invitations, query `conversation_members` by `conversation_id`; never accept a client `members` list.
- Re-check membership before accepting a new participant and before relaying every group SDP exchange. Removed members must not continue signaling.
- Do not reveal whether a target exists or has blocked calls; use generic authorization errors.

## Edge Function contract

Function name: `call-signaling`, JWT verification enabled.

Strict request envelope:

- `action`: allowlisted event.
- `call_id`: UUID on session creation and follow-up events. Preserve the current client's generated UUID for compatibility, but bind it to the authenticated initiator in the database; it is an identifier, never proof of identity.
- `to`: UUID only for starting a direct call or for an explicit peer-to-peer signal within a verified group session.
- `conversation_id`: UUID only for starting a group call.
- `video`: boolean only on call creation.
- `sdp`: object with `type` in `offer|answer` and bounded `sdp` string only on offer/answer events.
- Reject unknown fields and oversized request bodies.

Server behavior:
1. Resolve caller using Auth `getUser(accessToken)`; never trust JSON sender IDs.
2. Start direct session: validate recipient, privacy/block rules, create session and participants, derive sender name from profile.
3. Start group session: validate group conversation, derive member set from DB, enforce max four total, validate privacy for each recipient, create session/participant rows.
4. Follow-up: lock session/participant rows, verify caller and recipient roles, expiry, state transition, and current group membership.
5. Derive recipient topic server-side as `call-<recipient UUID>`; never accept arbitrary topic strings.
6. Publish only to the intended participant topic using a server-only service credential. Emit the legacy Broadcast envelope `event: 'call'` and legacy payload shape while migrating Web.
7. Reconstruct `from` and `fromName` from authenticated identity/profile. Never forward client-supplied values.
8. Return generic authorization errors; do not expose target existence or privacy state.
9. Use persistent/shared rate limits by sender, recipient, conversation, and event type; never rely on in-memory Edge Function counters.

### Legal transitions

Direct:
- `invite`: create session; caller is initiator, callee becomes invited/ringing.
- `ringing`: only callee, only while pending.
- `answer`: only callee, only while pending; transition to active.
- `decline`: only callee, only while pending; terminal declined.
- `end`: either participant; terminal ended; idempotent.

Group:
- `ginvite`: initiator creates session; DB-derived participants become invited.
- `gdecline`: only invited recipient; participant becomes declined.
- `gjoined`: only invited participant; transition to joined.
- `gpresent`: only another joined participant in same active group session.
- `goffer`: only joined participant to another joined participant; verify peer relationship.
- `ganswer`: only the intended peer participant with a matching pending offer.
- `gleft`: only joined participant; mark left; idempotent.

The relay must validate offer/answer ordering per peer pair, not only session-wide status. Duplicate and replayed terminal events must not reopen sessions.

### Prepared request validator (not an authorization layer)\n\nThe branch now contains `supabase/functions/_shared/call-signaling-validation.ts` and Deno tests at `supabase/functions/tests/call-signaling/validation.test.ts`. The pure parser allowlists the 12 direct/group actions, requires the event-specific fields (including the existing client-generated `call_id` on `invite` and `ginvite`), rejects unknown fields such as client-supplied `from`/`fromName`/ `members`, validates UUIDs and SDP offer/answer type, and caps SDP/body sizes. It does not authenticate, authorize, check privacy/membership/state, rate-limit, or publish. The relay must do those checks independently.\n\nThe Deno test file contains eight test groups. A local Node 22 harness using a small `Deno.test` shim passed all eight groups; the Deno CLI itself was not available in the execution environment, so run the documented `deno test` command before merging.\n\n## Client changes

- Replace the outbound body of `sendCall(uid, payload)` with a typed `functions.invoke('call-signaling', ...)` wrapper.
- Convert every direct and group event path. No remaining client-originated Broadcast INSERT for call signaling after cutover.
- Continue listening to the user's own `call-<my UID>` topic during compatibility migration.
- Validate inbound event schema and active call/session IDs before applying SDP.
- Treat sender ID/name as server-authored, not client proof.
- Preserve ICE gathering, `RTCPeerConnection`, codecs, TURN and media setup unchanged in this phase.

## Cutover order

1. Run `call-signaling-live-test-runbook.md` with two dedicated authenticated accounts. Record subscription status, send acknowledgement and actual receiver delivery.
2. Inspect exact authoritative block relation and current group conversation semantics.
3. Implement SQL migration and Edge Function on a disposable Supabase development branch, not production.
4. Add unit tests for input validation and transition matrix; add integration tests for direct and group signaling.
5. Deploy function only to non-production and test with two or more accounts/devices.
6. Update Web client to route every outbound event through relay.
7. Verify no remaining direct outbound Broadcast send call exists.
8. Only then prepare a separate SQL migration to remove/restrict direct client INSERT. Review and approve it independently; do not combine with unrelated RLS cleanup.
9. Verify RLS, logs, Advisors, and full call regression suite.
10. Port the same contract to Android.

## Required tests

- Sender identity spoofing (`from`, `fromName`) is ignored/rejected.
- Direct target not found or `hide_calls=true`: generic rejection. Verify this using two accounts; current client-side peer preflight is confirmed fail-open due profiles RLS. No end-user block relation was identified in the current schema, so do not claim block enforcement exists until a source is found.
- User outside a call session cannot send answer/end/ringing.
- A session participant cannot signal a nonparticipant.
- Group initiator cannot inject a user into `members`, omit a real member, or exceed four total participants.
- Non-member cannot create or join a group call by forging `conversation_id`.
- Nonparticipant cannot send `gjoined`, `goffer`, `ganswer`, or `gleft`.
- Member removed during a call cannot continue signaling.
- Replayed, expired, duplicate, and out-of-order signals are rejected or handled idempotently.
- `hide_calls` and block settings are enforced server-side.
- SDP type mismatch, invalid JSON shape, and oversized SDP are rejected.
- Rate limits hold under concurrent requests.
- Web and Android can subscribe to their own private receive topic.
- Direct audio/video and group calls work with current TURN settings.
- No service-role key appears in client bundles, logs, or responses.

## Explicit non-goals

No production change, deploy, TURN change, media encryption change, or client cutover is included. Current Realtime policies remain active until the complete relay is deployed and verified.

## Current decision

The protocol and database membership keys are now inventoried. The two-account runtime probe is still pending. Do not write or apply the migration, deploy the Edge Function, or remove the current client INSERT policy until that probe and a non-production end-to-end relay test are complete.
