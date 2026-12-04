# Call signaling protocol matrix and relay validation rules

Source reviewed: `index.html` on `feature/unified-architecture` (2026-12-04).
Scope: static source analysis only. No live call, Realtime write, or production mutation was performed.

## Transport facts

- `sendCall(uid, payload)` opens private topic `call-<uid>`, subscribes, sends Broadcast event `call`, then removes the channel.
- `setupCallChannel()` listens on the current user's own private topic `call-<me.id>`.
- Therefore each outbound signal is addressed to one recipient topic. Group calls fan out separate messages to each peer.
- The current sender payload is client-authored. Receivers use `p.from` as peer identity; the transport does not attach an authenticated sender identity to the application payload.
- Current outbound calls do not request Broadcast acknowledgement (`ack: true` is absent in `sendCall`). The sender therefore must not interpret a resolved send promise as proof that an authorized recipient received a signal.

## Direct-call protocol

| Event | Sender → recipient | Current payload fields | Receiver action | Relay rule |
|---|---|---|---|---|
| `invite` | caller → callee | `callId, from, fromName, video, sdp` | sets pending call, sends ringing | Derive `from` from JWT; derive display name from profile; validate callee and privacy; validate offer SDP shape/size; create or verify session |
| `ringing` | callee → caller | `callId` | updates caller status | Only callee in pending session |
| `answer` | callee → caller | `callId, sdp` | applies remote SDP | Only callee; session must be ringing; validate answer SDP |
| `decline` | callee → caller | `callId` | closes pending invite | Only callee; only pending/ringing state |
| `end` | either participant → other | `callId` | closes matching pending/active call | Only a participant; idempotent terminal transition |

Additional observed behavior:
- Outgoing caller creates UUID `callId`, opens local media, creates SDP offer, then sends `invite`.
- Incoming callee applies offer only after user accepts and sends `answer`.
- Caller applies answer only when local `callState.id` matches.
- Existing code does not send ICE candidates incrementally; it waits for ICE gathering and sends SDP once.

## Group-call protocol

| Event | Sender → recipient | Current payload fields | Receiver action | Relay rule |
|---|---|---|---|---|
| `ginvite` | initiator → each group member | `callId, convId, from, fromName, video, members` | stores pending invite | Sender must be current conversation member; derive participant set from DB, never trust `members`; enforce max 4 total; check privacy for each target |
| `gdecline` | busy recipient → initiator | `callId` | currently ignored | Only invited participant; record/ignore as an explicit decline |
| `gjoined` | accepted participant → other members | `callId, from` | sends `gpresent` back | Only invited/accepted participant in that call |
| `gpresent` | participant → joining participant | `callId, from` | starts peer offer | Only current call participant |
| `goffer` | one participant → another | `callId, from, sdp` | applies offer and sends answer | Both users must be active participants; enforce offer/answer role and SDP bounds |
| `ganswer` | offer recipient → offer sender | `callId, from, sdp` | applies answer | Only expected answerer for the pending peer connection |
| `gleft` | participant → each member | `callId, from` | removes peer | Only active participant; idempotent leave |

Additional observed behavior:
- Initiator gets `members` from client-side `conv.members`, then sends a separate `ginvite` to each member with `members: [me.id, ...members]`.
- Callee accepts by filtering its own ID out of the supplied `p.members` and sends `gjoined` to all remaining IDs.
- The receiver uses `p.from` as peer identity and `p.sdp` as a WebRTC description without server-derived identity binding.
- Group calls are mesh, maximum 4 participants total (initiator rejects more than 3 other members).
- `gdecline` is currently ignored by the initiator; a relay can record it but the client UX may need a later explicit product decision.

## Trust boundaries and concrete client risks

These are source-level trust-boundary findings, not claims that an unauthenticated attacker can currently deliver these messages through live Realtime:

1. `from` is supplied in every signaling payload and treated as the peer UID.
2. `fromName` is supplied by the sender (rendered with `textContent`, so this specific display path is not HTML injection).
3. `ginvite.members` is client supplied and controls whom the callee attempts to contact after acceptance.
4. `convId` is client supplied and must be checked against actual conversation membership server-side.
5. `callId` is client supplied; it must be scoped to the authenticated participants and conversation and must not permit cross-session signaling.
6. SDP is client supplied and passed to WebRTC; enforce JSON shape and a conservative size limit at relay boundary.
7. Group handlers accept events based mainly on matching `callId` and payload `from`; the relay must bind both to authenticated participant records.

## Relay contract required before migration

### Authentication and routing
- Require a valid Supabase user JWT at the Edge Function gateway and resolve it with `auth.getUser(token)`; never trust a user ID in JSON.
- Input should identify an event and target/session, not an arbitrary Realtime topic.
- Relay chooses the recipient topic itself. Never allow arbitrary topic names or recipient arrays from client payload.
- Strip client-supplied `from`, `fromName`, `members`, and any sender identity aliases. Reconstruct them from authenticated identity and database records only where the legacy client still requires those fields.
- Publish through server-side Realtime credentials; keep service-role and relay secrets server-side.

### Session state
- Direct session: caller, callee, call ID, video flag, state, created/updated timestamps, expiry.
- Group session: conversation ID, initiator, derived participant set, per-participant invitation/acceptance/decline/leave state, expiry.
- Never store SDP in a durable table. SDP should be relayed transiently after validation.
- Every event must validate a legal transition and participant role. Terminal transitions must be idempotent.
- Expire abandoned sessions; rate limit per user, recipient, conversation, and IP/network signal as appropriate. Rate-limit counters must be persistent/shared, not process memory.

### Privacy and membership
- Re-check caller/callee block and `hide_calls` at invitation time.
- For group invitations, fetch membership from the authoritative conversation membership table and verify sender membership.
- Do not let the initiator choose a custom `members` list.
- Re-check membership before accepting new participants or relaying group SDP.
- Do not expose a generic privacy helper as an authenticated RPC; the prior ACL review showed that would create a privacy-flag oracle risk.

### Compatibility migration
1. Keep current inbound listener on `call-<my UID>` while the first relay implementation emits the legacy event envelope.
2. Change all outbound paths to call the relay: direct five events and group eight events.
3. Keep the existing client INSERT policy until direct and group flows have been migrated and verified on two or more test accounts.
4. Test current Web client against relay, then test Android client using the same event contract.
5. Only after successful tests, prepare a separate SQL migration to remove/restrict direct client INSERT. Review and approve it independently; do not combine it with unrelated RLS cleanup.

## Required tests

- Caller cannot invite arbitrary non-contact/non-conversation user if product policy forbids it.
- Caller cannot impersonate another user by forging `from` or `fromName`.
- Callee cannot answer, decline, or end a session belonging to another user.
- A user cannot send SDP to a third party by changing the target UID.
- Group initiator cannot inject a user into `members`, omit a real member, or exceed four total participants.
- Non-member cannot create or join a group call by forging `convId`.
- A non-participant cannot send `gjoined`, `goffer`, `ganswer`, or `gleft`.
- Replayed, expired, duplicate, and out-of-order signals are rejected or handled idempotently.
- `hide_calls` and block settings are enforced server-side.
- Existing direct and group calls still work; TURN/ICE configuration remains unchanged.

## Current decision

Do not implement the relay's database schema or deploy an Edge Function yet. The safe two-account Realtime probe in `call-signaling-live-test-runbook.md` is still not executed. The protocol is now sufficiently inventoried to implement the relay after the runtime test and a final read-only inspection of conversation membership keys and the Realtime broadcast publishing mechanism.


## Authoritative group membership schema checked

Read-only live schema inspection confirms:

- `public.conversations.id` is the conversation UUID primary key.
- `public.conversations.is_group` and `is_channel` identify the conversation type.
- `public.conversation_members` has `conversation_id uuid` and `user_id uuid`, with composite primary key `(conversation_id, user_id)`.
- `conversation_members.conversation_id` references `conversations.id`; `user_id` references `profiles.id`.

The relay can therefore derive the participant list with a membership query on `conversation_members` after verifying `conversations.is_group = true` and `is_channel = false`. Do not trust the client-supplied `members` array. The exact block/relationship source remains to be inspected before implementation.


## Privacy check currently used by the Web client

The current helper `peerBlocks(uid, field)` is a misleadingly named privacy lookup: it reads only `profiles.<field>` and returns its boolean value. The direct-call entry point uses it for `hide_calls`. It does not check a user-to-user block list. A read-only schema search found `contacts` and `privacy_rules` (the latter currently contains per-viewer `hide_avatar` and `hide_gifts` fields), but no end-user block table or block flag. The relay should enforce `profiles.hide_calls`; it must not pretend that `contacts` is a block list.


## Confirmed `hide_calls` preflight limitation

The live `profiles` SELECT policy for authenticated users is `id = auth.uid()` only. However, the Web helper `peerBlocks(uid, field)` selects `profiles.<field>` for the other user's UUID, then catches errors and returns false. Therefore its `hide_calls` check fails open under the inspected RLS policy. The owner's `hide_calls` setting can be updated on their own row (authenticated column UPDATE privilege and own-row UPDATE policy are present), but the caller-side preflight cannot reliably read another user's setting. Server-side relay enforcement must read the flag with server credentials. This is a confirmed code/RLS mismatch; whether it is exploitable end-to-end depends on the still-pending Realtime publish test.
