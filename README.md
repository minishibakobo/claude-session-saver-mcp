# claude-session-saver-mcp

Claude Code / Claude Desktop との全セッション履歴を SQLite に保存する書き込み専用 MCP サーバー。

益体ないやりとりも含めて全量格納する。読み取りは [chiebukuro-mcp](https://github.com/bash0C7/chiebukuro-mcp) に DB を登録して委譲。

## 位置付け

- **全量セッションログ** → 本プロジェクト (`claude-session-saver-mcp`)
- **厳選された知識・記憶** → [long-term-memory](https://github.com/bash0C7/long-term-memory)

同じ Mac で両方走らせる想定。責務を分けてある。

## 動作の流れ

### Claude Code（自動）

```
セッション終了
  ↓ SessionEnd hook
capture_session.rb
  ↓
sessions テーブル + sessions_fts + sessions_vec に INSERT
```

```
セッション起動
  ↓ SessionStart hook
recover_unsaved_sessions.rb
  ↓
~/.claude/projects/ 走査 → content_hash で未保存のみ追加
```

### Claude Desktop（手動）

人間が「このセッション保存して」と頼む → LLM が MCP ツール `claude_session_save` を呼ぶ。

## MCP ツール

| ツール | 用途 |
|--------|------|
| `claude_session_save` | セッション全文 + メタデータを受け取って保存 |
| `claude_session_stats` | 総件数 / source 別 / 最古・最新日時 |

`delete` は作ってない（全量保存方針なので）。

## セットアップ

### 1. リポジトリ取得

```bash
ghq get git@github.com:bash0C7/claude-session-saver-mcp.git
```

### 2. 依存インストール

```bash
cd ~/dev/src/github.com/bash0C7/claude-session-saver-mcp
bundle config set --local path 'vendor/bundle'
bundle install
```

Ruby 4.0.1 / rbenv 前提。

### 3. テスト

```bash
bundle exec rake test
```

全 24 tests pass で OK。

### 4. Claude Code hooks 登録

スキル `claude-session-saver-install-hooks` を使う。詳細は `.claude/skills/claude-session-saver-install-hooks/SKILL.md` 参照。

要点:

- `~/.claude/settings.json`（`.local` 無しの方）に `SessionEnd` / `SessionStart` を追加
- `async: true`
- Ruby 側での fork 禁止（ObjC fork safety でクラッシュする）

### 5. Claude Desktop MCP 登録（任意）

`claude_desktop_config.json` に以下を追加:

```json
{
  "mcpServers": {
    "claude-session-saver": {
      "command": "/Users/<user>/dev/src/github.com/bash0C7/claude-session-saver-mcp/scripts/start_mcp.sh"
    }
  }
}
```

### 6. chiebukuro-mcp への DB 登録（読み取り側）

chiebukuro.json に以下を追加:

```json
{
  "databases": {
    "claude_session": {
      "path": "/Users/<user>/dev/src/github.com/bash0C7/claude-session-saver-mcp/db/claude-session.db",
      "description": "Claude Code / Desktop の全セッション履歴",
      "semantic_search": {
        "vec_table": "sessions_vec",
        "content_table": "sessions",
        "content_column": "content",
        "source_column": "source",
        "join_key": "session_id"
      }
    }
  }
}
```

登録後、`chiebukuro_query_claude_session` と `chiebukuro_semantic_search_claude_session` が使えるようになる。

## スキーマ

```sql
CREATE TABLE sessions (
  id                  INTEGER PRIMARY KEY,
  content             TEXT    NOT NULL,          -- セッション全文
  source              TEXT    NOT NULL,          -- "claude_code" / "claude_desktop"
  project             TEXT,                      -- プロジェクト名（cwd basename）
  tags                TEXT,                      -- JSON array
  content_hash        TEXT    NOT NULL UNIQUE,   -- SHA256 idempotency key
  started_at          TEXT    NOT NULL,          -- ISO8601
  last_interaction_at TEXT    NOT NULL,          -- ISO8601
  summary             TEXT,                      -- KeywordExtractor 自動生成
  keywords            TEXT                       -- JSON array 自動生成
);

CREATE VIRTUAL TABLE sessions_fts USING fts5(...);        -- trigram
CREATE VIRTUAL TABLE sessions_vec USING vec0(...);        -- 768-dim
```

## 主要ファイル

```
claude-session-saver-mcp/
├── lib/
│   ├── embedder.rb             # ruri-v3-310m ONNX embedder
│   ├── keyword_extractor.rb    # summary / keywords 自動生成
│   └── session_store.rb        # SessionStore (core DB ops)
├── scripts/
│   ├── mcp_server.rb           # MCP サーバー本体
│   ├── start_mcp.sh            # MCP 起動スクリプト
│   ├── capture_session.rb      # SessionEnd hook
│   └── recover_unsaved_sessions.rb  # SessionStart hook
├── test/
├── db/                         # claude-session.db (gitignored)
└── .claude/skills/
    └── claude-session-saver-install-hooks/
```

## 設計判断

- **1 セッション = 1 レコード**: メッセージ単位分割しない。大きい transcript (数百KB〜MB) でも SQLite は余裕
- **content_hash による idempotency**: 同じ transcript を何度保存しても重複しない
- **embedding は summary + keywords から生成**: content 全体を embed すると時間もメモリもかかる。summary / keywords で十分
- **hook の非同期化は Claude Code 任せ** (`async: true`): Ruby 側 fork は ObjC と相性悪くクラッシュする

## Hooks 周りの落とし穴

（skills にも詳細あり）

1. `~/.claude/settings.local.json` に書いた hook は発火しない。公式階層は `~/.claude/settings.json` のみ
2. Ruby 側 `fork + setsid` は macOS ObjC fork safety で crash する。`async: true` だけで十分
3. `Stop` hook は毎ターン発火して冗長。`SessionEnd` が正解

## ログ

hook の実行状況は `~/.claude/session-saver-hook.log` に出る。問題調査時はここを見る。

## 依存

- Ruby 4.0.1 (rbenv)
- sqlite3, sqlite-vec, mcp, informers
- test-unit (test)

## ライセンス

個人用。
