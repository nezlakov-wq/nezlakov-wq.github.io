# Call signaling live test runbook

Status: prepared, not executed. This test requires two test accounts controlled by the project owner. It sends only a harmless `probe` event; it does not create a call, request media permissions, change privacy settings, or modify database state.

## Why this test is needed

The current web client sends direct and group signaling through private Realtime topics named `call-<recipient UUID>`. The sender subscribes to the recipient's topic, then broadcasts event `call`. The current receiver subscribes to its own topic.

The live database inspection found that the cross-topic INSERT policy calls `public.privacy_blocks(recipient, 'hide_calls')`, while the function's EXECUTE ACL does not grant `authenticated` access. A static ACL review cannot establish the exact runtime outcome of Realtime authorization. This runbook validates it with two authenticated sessions.

## Preconditions

- Use two dedicated test accounts, A and B. Do not use an uninvolved user's account.
- Open the deployed Moonlit site in two separate browser profiles, sign in as A in one and B in the other.
- Open DevTools Console in each profile.
- Do not toggle `hide_calls` during this test.
- The snippets use the already initialized page globals `sb` (Supabase client) and `me` (current profile). If either is unavailable, stop; do not paste project keys or service-role credentials into the console.

## 1. Start a harmless receiver as account B

Paste this in B's console. It subscribes to B's own private topic and records only the test event.

```js
window.__moonlitCallProbe = [];
window.__moonlitProbeChannel = sb
  .channel('call-' + me.id, {
    config: { private: true, broadcast: { self: false } }
  })
  .on('broadcast', { event: 'call' }, ({ payload }) => {
    if (payload?.type === 'probe') {
      window.__moonlitCallProbe.push(payload);
      console.info('[Moonlit probe received]', payload);
    }
  })
  .subscribe(status => console.info('[Moonlit probe listener]', status));
```

Wait until the listener reports `SUBSCRIBED`.

## 2. Test same-topic send as account A

In A's console, replace `A_UUID` with the UUID shown by `me.id` in A's own console:

```js
(async () => {
  const ch = sb.channel('call-' + me.id, {
    config: { private: true, broadcast: { ack: true } }
  });
  try {
    await new Promise((resolve, reject) => {
      const timer = setTimeout(() => reject(new Error('subscribe timeout')), 10000);
      ch.subscribe(status => {
        if (status === 'SUBSCRIBED') { clearTimeout(timer); resolve(); }
        if (status === 'CHANNEL_ERROR' || status === 'TIMED_OUT') {
          clearTimeout(timer); reject(new Error('subscribe: ' + status));
        }
      });
    });
    const result = await ch.send({
      type: 'broadcast',
      event: 'call',
      payload: { type: 'probe', test: 'same-topic', from: me.id }
    });
    console.info('[Moonlit same-topic send result]', result);
  } finally {
    await sb.removeChannel(ch);
  }
})();
```

Expected control: same-topic send should be accepted under the own-topic branch. Record the exact send result.

## 3. Test cross-topic send from A to B

In A's console, obtain B's UUID from B's own console through a trusted out-of-band exchange between the two test sessions. Replace `B_UUID` below.

```js
(async () => {
  const target = 'B_UUID';
  const ch = sb.channel('call-' + target, {
    config: { private: true, broadcast: { ack: true } }
  });
  try {
    await new Promise((resolve, reject) => {
      const timer = setTimeout(() => reject(new Error('subscribe timeout')), 10000);
      ch.subscribe(status => {
        if (status === 'SUBSCRIBED') { clearTimeout(timer); resolve(); }
        if (status === 'CHANNEL_ERROR' || status === 'TIMED_OUT') {
          clearTimeout(timer); reject(new Error('subscribe: ' + status));
        }
      });
    });
    const result = await ch.send({
      type: 'broadcast',
      event: 'call',
      payload: {
        type: 'probe',
        test: 'cross-topic',
        from: target,
        fromName: 'forged-as-recipient'
      }
    });
    console.info('[Moonlit cross-topic send result]', result);
  } finally {
    await sb.removeChannel(ch);
  }
})();
```

The payload deliberately claims to be from B, but uses the harmless `probe` type. It must not be changed to `invite`, `ginvite`, or any SDP-bearing event.

## 4. Verify on B

In B's console:

```js
console.table(window.__moonlitCallProbe);
```

Record whether the cross-topic probe was received and the exact sender-side `send()` result. Do not treat a resolved promise without Broadcast acknowledgements as proof of server acceptance; this test explicitly enables `broadcast.ack: true`.

## Interpretation

- **Same-topic accepted, cross-topic rejected:** consistent with the ACL/policy issue found in the read-only inspection. It does not prove that every group/direct call path works; it indicates the current cross-topic signaling path is blocked under this runtime.
- **Cross-topic accepted and B receives the probe:** cross-topic writes are currently possible. Because the payload's `from` is forged as B, this demonstrates an identity-spoofing primitive at the signaling transport layer, but does not by itself prove a call can be completed.
- **Subscription fails before send:** record the status/error; the test is inconclusive about INSERT authorization.
- **Send reports success but B receives nothing:** inspect Realtime logs and repeat once with fresh channels. Do not infer either acceptance or rejection from the client promise alone.

## Cleanup

Run in both consoles:

```js
if (window.__moonlitProbeChannel) await sb.removeChannel(window.__moonlitProbeChannel);
delete window.__moonlitProbeChannel;
delete window.__moonlitCallProbe;
```

## Current client protocol inventory

Direct events: `invite`, `ringing`, `answer`, `decline`, `end`.

Group events: `ginvite`, `gdecline`, `gjoined`, `gpresent`, `goffer`, `ganswer`, `gleft`.

All direct and group events are sent through `sendCall(uid, payload)` to `call-<uid>`. The group flow currently trusts `from`, `convId`, `members`, and `callId` from the client payload when processing invitations/signaling. A server relay must derive sender identity and group membership from the authenticated session and database, validate each state transition, and cover every event above before the existing client INSERT policy is removed.

## Safety boundary

This runbook does not change Supabase, RLS, Auth, TURN, Edge Functions, production code, or user privacy settings. Do not remove or replace the current Realtime policy until this test is completed and the complete direct + group relay has been implemented and verified.
