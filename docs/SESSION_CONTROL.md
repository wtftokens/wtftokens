# Individual session controls

Away Mode is a local observation feature. Treat these as future
integration options. None are called by the watcher.

| Scope | Supported operation | Limitation |
| --- | --- | --- |
| [Codex App Server](https://learn.chatgpt.com/docs/app-server) | On a connection to the server running the turn, verify the loaded thread and current turn. Call `turn/interrupt` with both IDs and await `turn/completed` with interrupted status. Reopen saved context with `thread/resume` and start a new turn when requested. | Opening another server or reading a transcript does not establish ownership of the desktop turn. Resuming a thread continues conversation history. |
| [Claude Code background sessions](https://code.claude.com/docs/en/agent-view) | Identify a managed background session in the provider's live list. The installed Claude Code 2.1.337 exposes `claude stop <id>` and `claude attach <id>`. A saved conversation can also be [resumed by session ID](https://code.claude.com/docs/en/cli-reference). | The background handle and conversation ID have different roles. Never substitute a filename or title. Saved history may expire. Restarting can replay work. |
| [Claude Agent SDK](https://code.claude.com/docs/en/agent-sdk/python) | For an owned streaming client, interrupt the active query and drain its result before submitting another prompt. | This requires a live client. A transcript cannot provide one. |

## Decision

Keep shadow mode for arbitrary desktop and terminal chats. None of these
paths establishes reversible suspension of in-flight tools. For a future
controlled trial, require an explicit user action and a verified live
provider handle. Refuse ambiguous mappings, changed turns, unresolved
helpers and active side-effecting tools. Recheck identity immediately
before the operation. If the result is uncertain, show unknown status and
do not retry. Require explicit continuation after reviewing external
side effects. Do not kill processes, send simulated keys, automatically
replay prompts or edit transcripts. Test with two disposable sessions
and verify that the other continues. No live interruption was tested.
