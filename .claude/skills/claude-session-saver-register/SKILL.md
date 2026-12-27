---
name: claude-session-saver-register
description: Use when the user asks to install/register/setup claude-session-saver-mcp — configures both Claude Code hooks (SessionEnd/SessionStart in ~/.claude/settings.json) and Claude Desktop MCP server (claude_desktop_config.json).
---

# claude-session-saver-register

Claude Code hooks と Claude Desktop MCP サーバーを両方セットアップする。

## MANDATORY FIRST STEP

**Before doing anything, read both of these files in full:**

1. `README.md` — project overview, multi-Mac deployment constraints, setup flow
2. `CLAUDE.md` — hook-related pitfalls (settings.json vs .local, ObjC fork-safety, event selection)

These contain the authoritative current constraints. This SKILL.md may lag behind; the repo-level docs are the source of truth. If this skill and those files disagree, the files win.

Do not skip this step. Hook installation without reading the multi-Mac deployment constraints in README.md leads to broken chiebukuro.json references across machines.

## When to use

- User says: "session-saver の hook いれて" / "install hooks" / "セッション保存 hook 登録"
- User says: "MCP 登録して" / "Claude Desktop に登録" / "register MCP"
- After cloning the repo to a new Mac
- After `~/.claude/settings.json` was reset
- After `claude_desktop_config.json` was reset

---

## Part 1: Claude Code Hooks

### Hooks to install

| Event | Script | Purpose |
|-------|--------|---------|
| `SessionEnd` | `scripts/capture_session.rb` | Save session transcript on every session end |
| `SessionStart` | `scripts/recover_unsaved_sessions.rb` | Recover any unsaved transcripts on startup |

### Critical rules

1. **Location is `~/.claude/settings.json`** (NOT `~/.claude/settings.local.json`). The docs only list the non-local user settings as an official hook location — `.local.json` stopped firing hooks in recent Claude Code versions.

2. **Use `async: true`**. The hooks run background via Claude Code itself — do NOT add Ruby-side `fork + setsid`. On macOS, `fork` after `onnxruntime` (used by embedder) loads ObjC state triggers crashes. Rely on the Claude Code hook runner instead.

3. **Do not register the same hook in both settings.json and settings.local.json** — causes double-fire.

4. **Path is absolute**. Hook commands run without user shell init, so `~` expansion may not work. The command runs the PicoRuby in the repo, so it needs nothing from PATH.

### Steps

#### 1. Verify location

Check if `~/.claude/settings.json` exists and is writable. If symlinked to dotfiles (typical for bash0C7), edit the dotfiles target directly via the symlink.

#### 2. Add hooks entry

Merge this into `~/.claude/settings.json` under the top-level `"hooks"` key (create if missing):

```json
{
  "hooks": {
    "SessionEnd": [
      {
        "hooks": [
          {
            "type": "command",
            "command": "cd /Users/bash/dev/src/github.com/minishibakobo/claude-session-saver-mcp && .picoruby/bin/ruby -rbundler/setup scripts/capture_session.rb",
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
            "command": "cd /Users/bash/dev/src/github.com/minishibakobo/claude-session-saver-mcp && .picoruby/bin/ruby -rbundler/setup scripts/recover_unsaved_sessions.rb",
            "async": true
          }
        ]
      }
    ]
  }
}
```

Replace `/Users/bash/` with the actual user's home if different.

#### 3. Remove duplicates from settings.local.json

If `~/.claude/settings.local.json` has `SessionEnd` or `SessionStart` entries for claude-session-saver-mcp, remove them. They either don't fire (user-level `.local.json` is not an official hook location) or they duplicate.

#### 4. Verify JSON is valid

```bash
jq '.hooks | keys' ~/.claude/settings.json
# Expected: ["SessionEnd", "SessionStart"] (plus any existing keys)
```

#### 5. Restart Claude Code

Hooks are read at startup. Fully quit Claude Code (not just `/exit`) and relaunch for changes to take effect.

#### 6. Test

After a new Claude Code session fires SessionStart / SessionEnd:

```bash
tail ~/.claude/session-saver-hook.log
```

Expected lines:
- `[capture_session] hook invoked pid=...`
- `[capture_session] stored id=N content_len=N`
- `[recover_unsaved_sessions] hook invoked pid=...`
- `[recover_unsaved_sessions] done: recovered=N skipped=N`

#### 7. DB row count sanity check

```bash
sqlite3 /Users/bash/dev/src/github.com/minishibakobo/claude-session-saver-mcp/db/claude-session.db \
  "SELECT COUNT(*) FROM sessions;"
```

Count should grow on each SessionEnd.

---

## Part 2: Claude Desktop MCP Registration

### MCP tools provided

| Tool | Purpose |
|------|---------|
| `claude_session_save` | セッション全文 + メタデータを受け取って保存 |
| `claude_session_stats` | 総件数 / source 別 / 最古・最新日時 |

### Steps

#### 1. Check current config

```bash
cat ~/Library/Application\ Support/Claude/claude_desktop_config.json
```

Check if `claude-session-saver` already exists under `mcpServers`. If so, skip to verification.

#### 2. Add MCP server entry

Add `claude-session-saver` under `mcpServers` in `~/Library/Application Support/Claude/claude_desktop_config.json`:

```json
{
  "mcpServers": {
    "claude-session-saver": {
      "command": "/Users/bash/dev/src/github.com/minishibakobo/claude-session-saver-mcp/scripts/start_mcp.sh"
    }
  }
}
```

Merge with existing `mcpServers` entries — do NOT overwrite other servers.

Replace `/Users/bash/` with the actual user's home if different.

#### 3. Verify JSON is valid

```bash
jq '.mcpServers | keys' ~/Library/Application\ Support/Claude/claude_desktop_config.json
# Expected: includes "claude-session-saver"
```

#### 4. Restart Claude Desktop

Fully quit Claude Desktop and relaunch. MCP servers are loaded at startup.

#### 5. Test

In Claude Desktop, ask:
> 「claude session の stats を見せて」

`claude_session_stats` が応答すれば登録成功。

---

## Failure modes and fixes

| Symptom | Cause | Fix |
|---------|-------|-----|
| No log entries at all | Hooks not fired by Claude Code | Confirm settings.json (not .local); restart Claude Code |
| `objc[...] fork()` crash dump | Ruby-side fork+onnxruntime | Ensure scripts do NOT fork — rely on `async: true` only |
| `.picoruby/bin/ruby: No such file` | PicoRuby not built | Run `rake runtime` in repo root |
| `Could not find gem` / `bundle exec` in the hook command | Hook registered before the move to PicoRuby | Replace `bundle exec ruby` with `.picoruby/bin/ruby -rbundler/setup` in `~/.claude/settings.json` |
| `hook invoked` but no `stored` | Exception during store | Check log for Ruby backtrace after the `fired` line |
| `skip: transcript empty` | `transcript_path` missing in hook input | Expected for test runs with empty transcript; normal |
| MCP tool not found in Claude Desktop | Server not registered or not restarted | Verify claude_desktop_config.json, restart Claude Desktop |
| MCP server crash on startup | PicoRuby not built | Run `rake runtime` in repo root |
