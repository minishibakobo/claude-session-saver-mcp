---
name: claude-session-saver-install-hooks
description: Use when the user asks to install/register/setup Claude Code hooks for claude-session-saver-mcp — configures SessionEnd (auto save on session end) and SessionStart (recover unsaved sessions on startup) in ~/.claude/settings.json.
---

# claude-session-saver-install-hooks

Installs the two hooks needed to auto-capture Claude Code sessions into claude-session-saver-mcp's SQLite DB.

## MANDATORY FIRST STEP

**Before doing anything, read both of these files in full:**

1. `README.md` — project overview, multi-Mac deployment constraints, setup flow
2. `CLAUDE.md` — hook-related pitfalls (settings.json vs .local, ObjC fork-safety, event selection)

These contain the authoritative current constraints. This SKILL.md may lag behind; the repo-level docs are the source of truth. If this skill and those files disagree, the files win.

Do not skip this step. Hook installation without reading the multi-Mac deployment constraints in README.md leads to broken chiebukuro.json references across machines.

## When to use

- User says: "session-saver の hook いれて" / "install hooks" / "セッション保存 hook 登録"
- After cloning the repo to a new Mac
- After `~/.claude/settings.json` was reset

## Hooks to install

| Event | Script | Purpose |
|-------|--------|---------|
| `SessionEnd` | `scripts/capture_session.rb` | Save session transcript on every session end |
| `SessionStart` | `scripts/recover_unsaved_sessions.rb` | Recover any unsaved transcripts on startup |

## Critical rules

1. **Location is `~/.claude/settings.json`** (NOT `~/.claude/settings.local.json`). The docs only list the non-local user settings as an official hook location — `.local.json` stopped firing hooks in recent Claude Code versions.

2. **Use `async: true`**. The hooks run background via Claude Code itself — do NOT add Ruby-side `fork + setsid`. On macOS, `fork` after `onnxruntime` (used by embedder) loads ObjC state triggers crashes. Rely on the Claude Code hook runner instead.

3. **Do not register the same hook in both settings.json and settings.local.json** — causes double-fire.

4. **Path is absolute**. Hook commands run without user shell init, so `~` expansion and rbenv shims may not be in PATH. Use `/Users/<user>/.rbenv/shims/bundle` if `bundle` fails.

## Steps

### 1. Verify location

Check if `~/.claude/settings.json` exists and is writable. If symlinked to dotfiles (typical for bash0C7), edit the dotfiles target directly via the symlink.

### 2. Add hooks entry

Merge this into `~/.claude/settings.json` under the top-level `"hooks"` key (create if missing):

```json
{
  "hooks": {
    "SessionEnd": [
      {
        "hooks": [
          {
            "type": "command",
            "command": "cd /Users/bash/dev/src/github.com/bash0C7/claude-session-saver-mcp && bundle exec ruby scripts/capture_session.rb",
            "async": true
          }
        ]
      }
    ],
    "SessionStart": [
      {
        "hooks": [
          {
            "type": "command",
            "command": "cd /Users/bash/dev/src/github.com/bash0C7/claude-session-saver-mcp && bundle exec ruby scripts/recover_unsaved_sessions.rb",
            "async": true
          }
        ]
      }
    ]
  }
}
```

Replace `/Users/bash/` with the actual user's home if different.

### 3. Remove duplicates from settings.local.json

If `~/.claude/settings.local.json` has `SessionEnd` or `SessionStart` entries for claude-session-saver-mcp, remove them. They either don't fire (user-level `.local.json` is not an official hook location) or they duplicate.

### 4. Verify JSON is valid

```bash
jq '.hooks | keys' ~/.claude/settings.json
# Expected: ["SessionEnd", "SessionStart"] (plus any existing keys)
```

### 5. Restart Claude Code

Hooks are read at startup. Fully quit Claude Code (not just `/exit`) and relaunch for changes to take effect.

### 6. Test

After a new Claude Code session fires SessionStart / SessionEnd:

```bash
tail ~/.claude/session-saver-hook.log
```

Expected lines:
- `[capture_session] hook invoked pid=...`
- `[capture_session] stored id=N content_len=N`
- `[recover_unsaved_sessions] hook invoked pid=...`
- `[recover_unsaved_sessions] done: recovered=N skipped=N`

### 7. DB row count sanity check

```bash
sqlite3 /Users/bash/dev/src/github.com/bash0C7/claude-session-saver-mcp/db/claude-session.db \
  "SELECT COUNT(*) FROM sessions;"
```

Count should grow on each SessionEnd.

## Failure modes and fixes

| Symptom | Cause | Fix |
|---------|-------|-----|
| No log entries at all | Hooks not fired by Claude Code | Confirm settings.json (not .local); restart Claude Code |
| `objc[...] fork()` crash dump | Ruby-side fork+onnxruntime | Ensure scripts do NOT fork — rely on `async: true` only |
| `bundle: command not found` in log | PATH missing rbenv | Replace `bundle` with `/Users/<user>/.rbenv/shims/bundle` in the hook command |
| `hook invoked` but no `stored` | Exception during store | Check log for Ruby backtrace after the `fired` line |
| `skip: transcript empty` | `transcript_path` missing in hook input | Expected for test runs with empty transcript; normal |

## Non-goals

- This skill does **not** install the MCP server itself in Claude Desktop — that's a separate chiebukuro.json task, left to the user.
- This skill does **not** touch the actual Ruby scripts; it only configures hooks.
