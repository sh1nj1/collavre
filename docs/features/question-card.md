# Question card

An agent that needs several decisions before it can continue (while planning,
for example) asks them in one message with the `question_card` tool. The chat
shows the questions as a slide form: one question per card, the agent's
recommended answer marked, and the alternatives beside it.

## Asking (agent)

```json
{
  "title": "Release plan",
  "task_id": 123,
  "questions": [
    { "header": "Database", "question": "Which database should we use?",
      "options": [
        { "label": "PostgreSQL", "description": "Managed, scales well", "recommended": true },
        "SQLite"
      ] },
    { "question": "Which checks must pass?", "type": "multiple_choice", "options": ["Lint", "Tests"] },
    { "question": "Branch name?", "default": "main" },
    { "question": "How many workers?", "type": "number", "default": 4, "min": 1, "max": 32 },
    { "question": "Deploy right away?", "type": "confirm", "default": false }
  ]
}
```

| Type | Input | Recommended answer |
|------|-------|--------------------|
| `single_choice` | one option, or a typed "other" answer | `recommended: true` on one option |
| `multiple_choice` | any options, plus a typed "other" answer | `recommended: true` on any options |
| `text` | free text | `default` |
| `number` | number within `min` / `max` | `default` |
| `confirm` | yes / no | `default: true` or `false` |

`type` defaults to `single_choice` when `options` are given and to `text`
otherwise. Choice questions take 2 to 8 options and offer the typed answer
unless `allow_other` is `false`. A card holds 1 to 10 questions.
`Collavre::QuestionCard` validates and normalizes the questions; an invalid
card is refused with a message naming the question.

The tool posts the card as the agent's message in the task's topic
(`comments.question_card`, with a plain-text list of the questions as the
message body) and returns at once. It does not pause the turn: the agent ends
its turn and continues when the reply arrives. A native agent turn supplies its
task; a CLI agent passes the `task_id` from its prompt. The agent needs the
tool in its tool selection and feedback permission on the creative.

## Needs attention

The card also becomes a pending **question** in one person's Needs attention
list, even if they have the topic open. `Collavre::AiAgent::TaskRequester`
picks the first of these who can answer (a person with feedback permission):

1. the person the agent works for on this task,
2. the author of the message that started the task,
3. a person whose request led to it, when a cron or another agent started it,
4. the creative's owner.

Any public message from that person in the card's topic, or an inbox reply to the
notification, settles it. Other members with write access get the ordinary
notification. If nobody qualifies, the card is posted without a request.

## Answering (person)

**Answer questions** on the message opens the form over the chat, like a slash
command's parameter form.

- The arrows, the dots and the Left / Right keys move between cards. Digits
  pick an option, Enter goes to the next card and finishes on the last one.
- Every question is optional. **Done** finishes from any card.
- **Cancel**, Escape or a click outside closes the form without touching the
  chat input; the answers typed so far come back when the card is reopened.

Finishing puts the answers in the chat input as text: each answered question
as a quote, its answer below. Nothing is sent yet, so the text can be reworded
or extended before it goes out as an ordinary message:

```markdown
> **Database** — Which database should we use?

PostgreSQL

> Which checks must pass?

Tests, Docs build
```
