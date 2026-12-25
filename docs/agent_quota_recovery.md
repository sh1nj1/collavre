# Session quota recovery

Session recovery belongs to the server. A failed model does not need to call a
cron tool. This feature depends on the task suspend/resume foundation.

## CLI proxy contract

The inspected proxy release (`20260910T053758Z-602550`) maps `provider_quota` to
`insufficient_quota` and transient upstream failures to `rate_limit_exceeded`.
A structured `insufficient_quota` enters session recovery only for the
`cli_proxy` vendor; from other vendors it is ordinary API billing.

The Claude CLI session cap is recognized by its wording alone ("You've hit your
… limit · resets …", "You have reached your … limit", or the older
"Claude AI usage limit reached|<epoch>"), for every vendor, error code, HTTP
status and body shape, from the response body, RubyLLM's `provider_message` or
the exception message. Earlier fixes gated it on the vendor (#2069), the limit
name (#2035) and the error code, and each gate later missed a real failure. New
production wordings belong in the `CLAUDE_SESSION_CAPS` corpus in
`quota_exceeded_error_test.rb`, which checks each against all of those
combinations. "Rate limit", spending, token, context, input, budget and credit
limits are excluded so another provider's transient 429, billing cap or input
limit is not mistaken for a session cap. Generic wording with neither a
parseable "· resets" time nor "Claude" in the text (e.g. "You have reached your
usage limit." or "... limit - resets tomorrow.") is trusted only from the
`cli_proxy` vendor; the `AMBIGUOUS_SESSION_CAPS` corpus pins that split. All
three messages are scanned before deciding, so a parseable reset time in any of
them wins over an untimed match in an earlier one.
Explicit billing, credit-balance and account-disabled errors in any of the
three messages retain the normal failure path, even when they also carry
session-cap wording. General OpenAI API quota failures do not enter session recovery.

Non-streaming responses carry HTTP 429 and a `Retry-After` delta in seconds.
The installed proxy's streaming path already flushed HTTP 200 and sends an SSE
error envelope with `type`/`code`; it drops `retryAfterSeconds`. RubyLLM 2.2.3
preserves that envelope and derives a synthetic error status from its `code`
(429 for `insufficient_quota` and `rate_limit_exceeded`, 400 for unmapped
codes; 2.1 keyed on `type` and usually produced 400). Classification therefore
uses the structured error code rather than the HTTP status.

RubyLLM's transport retries are disabled for the `cli_proxy` vendor. Each
proxy request runs a whole CLI turn, so a replay is a second run, and a session
cap failed the first attempt and all three replays within seconds before the
quota path saw the error. A failure now reaches session recovery or the normal
failure path after one attempt. Direct model APIs keep RubyLLM's retries.

Valid delta seconds and HTTP-date headers schedule the original task for the
reset plus 5–30 seconds of positive jitter. Past, invalid, absent or more than
14-day resets use bounded 30/60/120-minute backoff. A replay of the original task
is the probe; the health endpoint does not prove model quota is available.
Three automatic attempts are allowed per agent until the elected probe succeeds
and clears the counter. Further quota failures block automatic retries, including new
scheduler requests. After a reset, users with feedback permission can retry a suspended quota
turn from its notice or the participant list in the same creative. The server
locks the agent and elects one turn, with a 30-second per-agent cooldown.
Manual attempts preserve the automatic retry budget, including exhaustion.
Repeated quota suspensions use this agent budget so the last probe remains
available for manual retry. Success makes all quota waiters due immediately.
If no suspended quota turn remains, there is no request to replay.

During a quota block, a direct human @mention creates a suspended task for
the original comment at the existing reset time. It consumes no extra probe.
The user can stop it like any other suspended turn. Ambient routing, agent
handoffs and loop pins still require an online agent.

The agent block and task suspension commit together. TaskResumer owns the
durable scheduled job, locks, task retry limit and recurring reconciliation.
New requests received during a block become suspended task rows. The execution
entry point checks again to cover jobs enqueued before the block.

A durable `quota_probe_task_id` elects one task per agent. Passing the reset
clock alone does not open the backlog: other topics stay suspended and new
scheduler requests remain parked. The elected execution records its generation
under the agent lock immediately before handoff. Only its successful provider
completion or Channel reply clears the block and queues an agent-wide resume.
A failed probe renews the bounded backoff; sibling failures do not spend another
retry. If a probe is cancelled, failed, escalated or deleted, the oldest remaining
active quota task becomes the candidate on the next sweep. If no candidate
remains when the reset deadline passes, the agent returns to its normal
connection status and the next provider handoff can claim the probe with the
existing retry count. Election and fencing survive worker restarts; old
generations cannot release a newer quota window.

## Provider capacity is not quota

A model that is at capacity or overloaded is an external, short-lived limit,
not an exhausted session and not a Collavre failure. After session-cap
classification, an agent turn whose provider answered RubyLLM 429/529, the
proxy's transient `rate_limit_exceeded` code, or overload wording ("at
capacity", "overloaded", "high demand") is suspended with reason
`provider_capacity` and retried after 60–90 seconds. The agent is not blocked
and no quota probe is spent. Billing and exhausted-quota wording keeps the
normal failure path. `TaskResumer::MAX_RESUMES` bounds the retries; the
escalation notice says the provider stayed at capacity. Proxy 5xx answers stay
ordinary failures because they can be the proxy's own fault. Only
`AiAgentService` opts in (`suspend_on_provider_capacity:`); judges, screening
and translation keep their "AI Error" result.

## Claude Channel

The repository plugin started at 0.1.0. The inspected CLI reports Claude Code
2.1.267. Its supported `StopFailure` event accepts the `rate_limit` matcher;
see the [official hook reference](https://code.claude.com/docs/en/hooks#stopfailure).
The inspected environment has no registered installation of the Collavre plugin;
its live installation on other machines was not inferred from source version.

The hook sends `POST /api/v1/agent/tasks/:id/suspend` with reason `quota` and the
execution generation from the dispatch. It uses the plugin's existing bearer
authentication; the server checks agent ownership, creative permission, task
state and generation under locks. Duplicate suspension requests do not extend
the deadline or spend another retry. Reply tools echo the original dispatch
generation too, rather than replacing an old reply's generation with the newest
one stored by the plugin.

Only a session/usage-cap message is classified as quota. Ordinary requests-per-
minute failures and billing errors are ignored. Reset timestamps must include a
date and timezone; ambiguous text such as "resets 5pm" uses bounded backoff.

The hook cannot identify the failing task when multiple dispatched tasks or
multiple live MCP sessions share one working directory. It refuses that
ambiguity. Older Claude versions, missing hooks, ambiguous attribution and
failed hook HTTP delivery cannot establish a quota reset; existing offline and
stuck-task recovery remain the fallback, without a promised quota-timed resume.
The CLI proxy server-side path does not have this hook dependency. To enable
Channel quota recovery, update the plugin, restart the Claude session, and use
one outstanding dispatched turn per working directory.


Before attributing a failure, the hook checks each recorded execution through
authenticated `GET /api/v1/agent/tasks/:id/quota_status`. Terminal tasks and
retired generations are excluded; failed lookups keep attribution ambiguous.
Only successfully forwarded Channel notifications enter quota tracking.
Dispatch and rejected replies also prune confirmed stale entries from the
process state. A transient network error does not discard a live turn, and a
late reply cannot delete the state of a newer generation.

If the session directory cannot be written, local quota tracking is disabled
with a stderr diagnostic. MCP initialization, dispatch and replies still work,
including with an explicit session ID and a read-only configuration directory.
Channel quota-timed recovery is unavailable in that environment.

## Rerouting

When a turn is suspended for quota, the server offers its request to another
agent before announcing the wait. Nobody has to act. An administrator can turn
this off under Admin > Settings > System ("Reroute automatically when a routed
agent cannot run", on by default). The suspension notice also carries a
"Route to another agent" button for anyone with feedback access, which is the
only way to reroute when the setting is off and a way to try again when the
automatic attempt found nobody.

Both paths apply to a public human comment that was routed ambiently, and the
original author must still have feedback access. Selection uses the current
routing policy, excludes agents already assigned to this comment and applies
the availability filter before arbitration. Topic pins remain exclusive.
Mentions, workflow turns, loop turns and merged requests stay with the
original agent.

The server locks the suspended task after selection and cancels it only if
the replacement dispatch is accepted. The new turn receives the original
comment and resume summary, without inheriting execution credentials or
tool approvals. After an automatic handover the topic shows a notice naming
both agents instead of the suspension notice. A rejected dispatch, an empty
selection or an error leaves the suspension, its notice and its scheduled
resume intact. Rerouting never clears the original agent's quota block.

## Runtime state rollout

User IDs, authentication and permission references stay on `users`. The nine
quota and endpoint health fields have a temporary second copy in
`agent_runtime_states`. Agents follow `User#ai_user?` (a nonblank vendor).
The user row remains the lock and write anchor. Recovery locks the agent
before the task. Recheck and probe election keep the same order. Inline login
and configuration invalidation use `update_columns`. The health probe uses
a guarded `update_all` to reject stale results without touching `updated_at`.
Any new bulk writer must explicitly sync affected users in the same transaction.
List readers should call `AgentRuntimeState.preload_for(users)` before iteration.

1. Migrate the database and deploy the dual writers to **all** web and worker
   processes. Reads default to `users`. Drain old writers before backfilling.
2. Run `bin/rails agent_runtime:backfill`. Each batch locks up to 500 users in
   ID order and skips existing keys. Reruns never repair or overwrite drift.
3. Run `bin/rails agent_runtime:verify`. Investigate missing, duplicate,
   unexpected or differing rows before continuing. Comparison includes nulls.
4. Run `bin/rails agent_runtime:enable` to verify again and switch reads.
   Missing rows fall back to user fields. Repeat verification during observation.
5. Run `bin/rails agent_runtime:rollback` to restore user reads without
   disabling writes. The setting is sampled per request or job. Processes
   with separate caches can retain the old setting for up to five minutes.
   Restart them for immediate rollback.

Keep legacy columns through the observation period. Remove them in a separate
change after parity is stable. Profile and preference storage are independent
decisions that require their own query cost measurements.
