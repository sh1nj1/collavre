# Comment action state

A comment can carry an action: a JSON payload that a person approves, denies, or
executes. The payload, the execution record, and the recovery state have a
different lifecycle from the message, so they live in `comment_actions`, at most
one row per comment. Ordinary messages have no row.

| `comments` | `comment_actions` | Meaning |
|---|---|---|
| `action` | `payload` | Action JSON, including the recorded decision and `resume_task_id` |
| `action_executed_at` | `executed_at` | When it was executed, approved, denied, or cancelled |
| `action_executed_by_id` | `executed_by_id` | Who did that |
| `async_approval_recovery_pending` | `recovery_pending` | A committed decision still owes the agent a continuation |
| `async_approval_task_id` | `approval_task_id` | Task that raised an asynchronous approval |

`approver_id`, `review_type`, and the Needs attention rows stay where they are.
They decide who can see a private comment and who is asked, not execution.

## Kinds of action

| Payload | Created by | Undecided → decided |
|---|---|---|
| `create_creative`, `update_creative`, `delete_creative`, or an `actions` list | Comment actions | `ActionExecutor` runs it and stamps the execution in one transaction. A failure rolls both back, so it can be retried. |
| `approve_tool` | `McpService` | As above, for system administrators only |
| `execute_tool` | `AiAgent::ApprovalHandler` | As above, then the paused task resumes |
| `approval_gate` | `ApprovalGateHandler` | `ApprovalGateDecision` records approved, denied, or cancelled on the comment and the task |
| `approval_gate` with `mode: async` | `Tools::AsyncApprovalRequest` | `AsyncApprovalDecision` also sets the recovery flag. `AsyncApprovalSweepJob` clears it once the continuation has started or can no longer start. |
| `claude_channel_permission` | Claude Channel prompts | The decision is relayed to the session. An `approval_request` may later gain `turn_finished` and `resume_task_id`. |

A decided action is never decided again.

## Writing and reading

`Comment::ActionState` is the only door. Assign the `comments` attributes as
usual. When one of them changes, the same save copies the stored row to
`comment_actions`, inside the same transaction and under the comment row lock
that the update holds. `update_columns` and `update_all` bypass the copy; do not
use them on these attributes.

Query through the scopes (`with_approval_action`, `action_undecided`,
`action_decided`, `async_recovery_pending`, `for_async_approval_task`,
`action_mentioning`) rather than the columns. They, and the attribute readers,
use one side, chosen by `COMMENT_ACTIONS_READ_ENABLED` (default `false`, which
reads `comments`). Recovery is a single job reading that one side.

Before deciding, take the comment lock and ask `action_decided?`. It checks both
sides, so a decision missing from one of them is refused rather than repeated.

## Switching reads

1. Deploy with the switch off. The migration creates the table and copies
   existing rows. It never executes an action or enqueues a job.
2. The previous release may still write during the deployment. Once it has
   stopped, run `bin/rails collavre:comment_actions:reconcile`, which copies
   `comments` over missing or differing rows.
3. Run `bin/rails collavre:comment_actions:verify`. It compares every column and
   prints the undecided, executed, and recovery totals of both sides. It exits
   with an error unless every difference is zero.
4. Set `COMMENT_ACTIONS_READ_ENABLED=true` and deploy.

**Rollback:** set it back to `false` and deploy. Both sides are always written, so
no data has to move. If a release without this table served in between, repeat
steps 2 and 3 before switching on again.

The `comments` columns are removed in a later release, after the new reads have
been stable. On SQLite, dropping a column rebuilds `comments`, and the cascading
foreign key can then delete `comment_actions` rows; that migration must keep
foreign keys disabled for the rebuild.
