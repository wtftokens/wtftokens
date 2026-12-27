# Individual session controls

Away Mode is a local observation feature. Treat these as future
integration options. None are called by the watcher.

| Scope | Supported operation | Limitation |
| --- | --- | --- |
| [Codex App Server](https://learn.chatgpt.com/docs/app-server) | On a connection to the server running the turn, verify the loaded thread and current turn. Call `turn/interrupt` with both IDs and await `turn/completed` with interrupted status. Reopen saved context with `thread/resume` and start a new turn when requested. | Opening another server or reading a transcript does not establish ownership of the desktop turn. Resuming a thread continues conversation history. |
| [Claude Code background sessions](https://code.claude.com/docs/en/agent-view) | Identify a managed background session in the provider's live list. The installed Claude Code 2.1.337 exposes `claude stop <id>` and `claude attach <id>`. A saved conversation can also be [resumed by session ID](https://code.claude.com/docs/en/cli-reference). | The background handle and conversation ID have different roles. Never substitute a filename or title. Saved history may expire. Restarting can replay work. |
| [Claude Agent SDK](https://code.claude.com/docs/en/agent-sdk/python) | For an owned streaming client, interrupt the active query and drain its result before submitting another prompt. | This requires a live client. A transcript cannot provide one. |

## Opt-in reminders

Autonomous mode uses [Codex hooks](https://learn.chatgpt.com/docs/hooks)
and [Claude Code hooks](https://code.claude.com/docs/en/hooks). On
`PostToolUse` or `UserPromptSubmit`, Autonomous can return one
`hookSpecificOutput.additionalContext` message for the matching chat.
It supplies no permission decision, prompt submission or stop instruction.
If the provider does not run a compatible hook, the reminder cannot
reach the model. The AI can ignore the reminder. It may not appear as
a visible chat message. Shadow does not install hooks or send reminders.
Codex users need to review both commands under Settings → Hooks or
`/hooks` in the CLI. wtftokens never changes trust settings.

## Decision

Keep Shadow as the default for desktop and terminal chats. None of these
paths establishes reversible suspension of in-flight tools. For a future
controlled trial, require an explicit user action and a verified live
provider handle. Refuse ambiguous mappings, changed turns, unresolved
helpers and active side-effecting tools. Recheck identity immediately
before the operation. If the result is uncertain, show unknown status and
do not retry. Require explicit continuation after reviewing external
side effects. Do not kill processes, send simulated keys, automatically
replay prompts or edit transcripts. Test with two disposable sessions
and verify that the other continues. No live interruption was tested.

## Can we tell when approval is pending?

Treat the approval state as unknown in saved transcripts. A tool invocation
may spend time in automatic policy checks, execution or result delivery.
A permission decision on the result cannot date the start of the prompt.
An instruction to wait is also different from a real permission dialog.

A future, opt-in observational trial could use the live
[Codex app server](https://developers.openai.com/codex/app-server/)
approval request and matching `serverRequest/resolved` on the owning
connection. [Claude Code hooks](https://code.claude.com/docs/en/hooks)
expose `PermissionRequest` and a delayed `permission_prompt` notification.
Require a reliable decision or pending-state signal as well. A completed
tool result can arrive long after approval.

For a shadow trial, require a confirmed open prompt and multiple distinct
responses started after it opened, with new non-cached work attributed to
the same agent. Exclude the request that triggered the prompt, delayed
accounting, parallel helpers and unrelated chats. Invalidate on resolution,
turn end, disconnect or ambiguous ownership. Overlap alone does not prove
a loop. No hook installation, live attachment or prompt handling is enabled.

## Budget intervention decision

Session budgets compare local activity with recorded weekly readings. A threshold crossing is historical
evidence, never permission to interrupt a later turn. Treat missing logs,
delayed responses, changed ownership and shared account limits as reasons
to withhold automatic action. A single response can exceed the remaining
budget before any usage reading arrives.

For a future opt-in trial, prefer a client that owns the execution. Bind
the provider and verified root to the live turn or streaming query at
arming time. Revalidate that binding and all helper/tool state immediately
before requesting cancellation. If an operation is in progress or a helper
could continue independently, offer manual review instead. Confirm the
matching terminal event, check the other chat continues and prove no new
turn is launched. A timeout is an unknown outcome. Never retry it blindly.

Codex cancellation applies to a particular turn. Claude Agent SDK interrupts
apply to the owning stream. Claude Code's background stop ends a managed
session and has a wider effect, so reserve it for explicit manual action
after validating the current background handle. No automatic resume or hard
percentage ceiling is supported. The links above document these scopes.
