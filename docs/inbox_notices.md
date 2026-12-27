# Inbox notices

When a message is posted, everyone who can write in its Creative gets a notice in
their Inbox and a push notification, unless they are looking at the Creative.
`InboxNotices::Gate` keeps routine automated messages out of that stream. The
messages always stay in their own topic.

## Rules

The first matching rule wins.

| Message | Notice |
|---|---|
| Mentions a person, or asks an approver to approve | Sent to that person, outside the gate |
| Written by the Channel bot (CI, merges, reviews, previews) | Not sent |
| Automatic "finished the delegated work" and "Approval decision" messages | Not sent, not even for mentions they quote |
| Written by a person | Sent |
| Question card, action request or AI error | Sent |
| An agent's answer to a person's request | Sent |
| Any other agent message | Decided by the judge |

`InboxNotices::PersonRequest` decides whether a person asked for the work. It reads
the messages that started the turn, including merged ones. A turn that continues
after a delegation or an approval names the turn it continues in
`continued_task_id`, and an automatic loop step names the previous turn as its
source task; the search follows both. A message that an agent, a schedule or a
workflow wrote under a person's name does not count as the person's request.

## The judge

`InboxNotices::DecisionJudge` asks the screening model (`screening_model`, with the
Typesafe credentials) for the probability that a person must decide, answer or act.
At `Gate::THRESHOLD` (0.3) or above, the notice is sent. The threshold is low
because a missed request costs more than a needless notice.

- One request, no retries, 30 second timeout. Usage is billed to the system.
- The notice is sent when the judge fails, times out or has no credentials.
- Nothing is asked when nobody would be notified.

An administrator chooses the mode under **Admin > AI** (`inbox_notice_judge`):

| Mode | Notices | Judge |
|---|---|---|
| `disabled` | All sent | Not asked |
| `trial` (default) | All sent | Asked after sending; the decision is only recorded |
| `enabled` | Sent when a person is needed | Asked before sending |

The mode does not affect Channel messages or the automatic messages.

## Reviewing a trial

Each decision is an `ActivityLog` row named `inbox_notice_decision`, also shown in
the message's activity log. It holds `notify`, `probability`, `threshold`, `mode`,
the message `revision`, and `error` (class name only) when the judge failed.
Before choosing `enabled`, read the messages it would have kept back:

```ruby
Collavre::ActivityLog.where(activity: "inbox_notice_decision").includes(:comment)
  .reject { |entry| entry.log["notify"] }
  .each { |entry| puts entry.log["probability"], entry.comment.content.truncate(300), "" }
```
