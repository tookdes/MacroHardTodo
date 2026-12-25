# macrohard-todo-mcp

MCP server (`macrohard-todo-mcp` / `todo-mcp`) and CLI (`todo`) for [**MacroHard Todo**](https://github.com/tookdes/MacroHardTodo) — an open-source, local-first alternative to Microsoft To Do.

Let **Claude Code**, **Cursor**, **Claude Desktop**, or cloud AI agents read and maintain your tasks over **WebDAV** (`data.json`), syncing seamlessly with the MacroHard Todo desktop and mobile apps using entity-level last-writer-wins merge and `If-Match` conflict retry.

## Prerequisites

1. Enable **Settings → WebDAV Multi-Device Sync** in MacroHard Todo (desktop or mobile) and sync once so `MacroHardTodo/data.json` exists on your WebDAV server (Jianguoyun, Nextcloud, Synology NAS, etc.).
2. Node.js 20 or higher.

## Quick Start: MCP Server (Claude Code / Cursor)

Add the following to `.mcp.json` or your MCP client config (zero install required):

```json
{
  "mcpServers": {
    "macrohard-todo": {
      "command": "npx",
      "args": [
        "-y",
        "macrohard-todo-mcp"
      ],
      "env": {
        "TODO_WEBDAV_URL": "https://dav.jianguoyun.com/dav/Todo",
        "TODO_WEBDAV_USER": "you@example.com",
        "TODO_WEBDAV_PASSWORD": "<YOUR_WEBDAV_APP_PASSWORD>",
        "TODO_AGENT_ID": "agent:claude-code"
      }
    }
  }
}
```

Or register with Claude Code CLI:

```bash
claude mcp add macrohard-todo \
  --env TODO_WEBDAV_URL='https://dav.jianguoyun.com/dav/Todo' \
  --env TODO_WEBDAV_USER='you@example.com' \
  --env TODO_WEBDAV_PASSWORD='<YOUR_WEBDAV_APP_PASSWORD>' \
  --env TODO_AGENT_ID='agent:claude-code' \
  -- npx -y macrohard-todo-mcp
```

### Streamable HTTP Mode (Cloud Agents)

```bash
export TODO_MCP_TOKEN='<STRONG_BEARER_TOKEN>'
npx -y macrohard-todo-mcp --http --port 8787
```

## Quick Start: CLI (`todo`)

Install globally to use `todo` and `todo-mcp` directly from your terminal:

```bash
npm install -g macrohard-todo-mcp

export TODO_WEBDAV_URL='https://dav.jianguoyun.com/dav/Todo'
export TODO_WEBDAV_USER='you@example.com'
export TODO_WEBDAV_PASSWORD='<YOUR_WEBDAV_APP_PASSWORD>'

todo tasks --myday --json
todo tasks --kind event --tag work --json
todo add "Review Q4 roadmap" --due tomorrow --importance high --myday
todo add "Weekly review" --due 2026-12-20 --repeat weekly --repeat-weekday 5 --tag work
todo add "Deep work" --due 2026-12-18 --timeblock-date 2026-12-18 --timeblock-start 09:00 --timeblock-end 11:00
todo add "Call Mom" --remind-in 30m
todo add "Bill" --reminders '[{"kind":"dayOffset","days":-1,"time":"09:00"}]'
todo step rename <taskId> <stepId> "New title"
todo --help
```

## Task Fields & Platform Notes

The CLI and MCP server stay aligned with the desktop baseline for the `Task` model:

- Create/update: `kind` (create only), start/end date & time, `isAllDay`, `importance`, `myDay`, `notes`, `tags`, `recurrence` (todos only), `timeblock` (todos only), multi-reminder `reminders`, steps (add/rename/toggle/delete), and attachment metadata (read-only).
- Filters: `todo tasks --kind todo|event --tag <tag>` (MCP `todo_list_tasks` accepts `kind` and `tag`).
- MCP tools: 17 total, including `todo_update_step`.
- Invariants: task `kind` is immutable after creation; events require a start date and cannot carry `recurrence` or `timeblock`; todos cannot carry a start date/time; recurring todos without a due date anchor to today; empty `tags` / `recurrence` / `timeblock` / `reminders` are cleared with `null`.
- Platform exception: the AI bridge does **not** upload attachment files (binary upload needs local filesystem access); existing `attachments` data is returned as read-only. Attachment management stays in the desktop/mobile apps.

## Environment Variables

| Variable | Required | Description |
| --- | --- | --- |
| `TODO_WEBDAV_URL` | Yes | WebDAV directory URL or full `data.json` URL |
| `TODO_WEBDAV_USER` | Yes | WebDAV username |
| `TODO_WEBDAV_PASSWORD` | Yes | WebDAV app password |
| `TODO_AGENT_ID` | No | Agent identifier recorded in `updatedBy` (default `agent:unknown`) |
| `TODO_TIMEZONE` | No | IANA timezone for wall-clock reminders (e.g. `Asia/Shanghai`) |
| `TODO_MCP_TOKEN` | HTTP mode | Bearer token required when running with `--http` |
| `TODO_HTTP_PORT` | HTTP mode | Port for `--http` mode (default `8787`) |

## Documentation & Source

- Beginner onboarding guide: [docs/ai-setup.md](https://github.com/tookdes/MacroHardTodo/blob/master/docs/ai-setup.md) ([简体中文](https://github.com/tookdes/MacroHardTodo/blob/master/docs/ai-setup.zh-CN.md))
- Full MCP & CLI reference (all 17 tools, confirmation policies, error codes): [docs/mcp-setup.md](https://github.com/tookdes/MacroHardTodo/blob/master/docs/mcp-setup.md) ([简体中文](https://github.com/tookdes/MacroHardTodo/blob/master/docs/mcp-setup.zh-CN.md))
- Downloads: [GitHub Releases](https://github.com/tookdes/MacroHardTodo/releases)
- License: MIT
