# claude-session-saver-mcp

Claude Code / Claude Desktop との全セッション履歴を SQLite に保存する書き込み専用 MCP サーバー。

益体ないやりとりも含めて全量格納する。読み取りは [chiebukuro-mcp](https://github.com/bash0C7/chiebukuro-mcp) に DB を登録して委譲。

## 位置付け

- **全量セッションログ** → 本プロジェクト (`claude-session-saver-mcp`)
- **厳選された知識・記憶** → [long-term-memory](https://github.com/bash0C7/long-term-memory)

同じ Mac で両方走らせる想定。責務を分けてある。

## 複数 Mac で使うときの前提

**DB 本体は各 Mac ローカル、`chiebukuro.json` は iCloud で共有**というのが前提構成。以下の条件を全 Mac で揃えて初めて成立する。

| 要素 | 場所 | 同期 |
|------|------|------|
| DB (`claude-session.db`) | `~/dev/src/github.com/minishibakobo/claude-session-saver-mcp/db/` | 各 Mac ローカル（iCloud 外） |
| 設定 (`chiebukuro.json`) | `~/Library/Mobile Documents/com~apple~CloudDocs/dotfiles/chiebukuro-mcp/chiebukuro-mcp/` | iCloud 同期 |
| Hook (`~/.claude/settings.json`) | dotfiles → symlink | GNU stow + iCloud 同期 |

- `chiebukuro.json` は **1 ファイルで全 Mac 共有**
- そこに書く `path` は **全 Mac で同一ディレクトリ** を指す必要がある
- → 全 Mac で **同じユーザー名 + 同じ ghq convention (`~/dev/src/<domain>/<org>/<repo>/`)** で clone しておく

この制約さえ守れば、各 Mac で独立に hook が動いて各ローカル DB に保存される。Mac 間の session 内容は別々（cross-Mac 同期は自動では走らない）。

### Mac 間で session をマージしたいとき

long-term-memory と同じ **iCloud Drive 経由の NDJSON dump/merge** 方式で明示的に同期する。DB 本体は iCloud に乗せない（バイナリ同期は壊れやすいので）。

| 要素 | 場所 |
|------|------|
| dump NDJSON | `~/Library/Mobile Documents/com~apple~CloudDocs/chiebukuro-mcp/dump/claude-session-saver/{hostname}_{timestamp}.ndjson` |
| dump script | `scripts/dump_sessions.rb` |
| merge script | `scripts/merge_sessions.rb` |

**注意**: dump ディレクトリは `chiebukuro-mcp/dump/` を long-term-memory と共有するが、schema が違うので **`claude-session-saver/` サブディレクトリ配下に分離**している。

運用フロー:

1. 各 Mac で `.picoruby/bin/ruby -rbundler/setup scripts/dump_sessions.rb` → iCloud に NDJSON
2. iCloud 同期を待つ
3. 各 Mac で `.picoruby/bin/ruby -rbundler/setup scripts/merge_sessions.rb` → 他 Mac 分を取り込み（自 Mac 分も含めて冪等、`content_hash` で重複 skip）

Claude Code 内からは skill で実行:

- `/claude-session-saver-dump`
- `/claude-session-saver-sync`

### 新しい Mac でセットアップする流れ

1. 同じユーザー名 `bash` でログイン
2. `ghq get git@github.com:minishibakobo/claude-session-saver-mcp.git` で clone（path が前 Mac と同じになる）
3. `rake runtime && rake model`
4. dotfiles を stow で展開（`~/.claude/settings.json` が symlink で準備される）
5. Claude Code 再起動 → hooks 発火、SessionStart で scan が走って空の DB が初期化される
6. 以降、この Mac で使ったセッションが自動保存される

**`.claude/skills/claude-session-saver-register/SKILL.md` は hook・MCP 登録両方の面倒見。README / CLAUDE.md も必ず通読すること。**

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
ghq get git@github.com:minishibakobo/claude-session-saver-mcp.git
```

### 2. 依存インストール

```bash
cd ~/dev/src/github.com/minishibakobo/claude-session-saver-mcp
rake runtime   # PicoRuby と gem を用意する
rake model     # 埋め込みモデル（約180MB）を取っておく
```

PicoRuby の上で動く。CRuby 4.1.0（`.ruby-version`）、git、C compiler、OpenSSL、libffi は PicoRuby の build に使う。

### 3. テスト

```bash
rake
```

全部 pass で OK。

### 4. Claude Code hooks 登録

スキル `claude-session-saver-register` を使う。詳細は `.claude/skills/claude-session-saver-register/SKILL.md` 参照。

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
      "command": "/Users/<user>/dev/src/github.com/minishibakobo/claude-session-saver-mcp/scripts/start_mcp.sh"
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
      "path": "/Users/<user>/dev/src/github.com/minishibakobo/claude-session-saver-mcp/db/claude-session.db",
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
│   ├── embedder.rb             # embeddinggemma-2 の埋め込み
│   ├── sentence_piece.rb       # 埋め込みモデルの tokenizer
│   ├── keyword_extractor.rb    # summary / keywords 自動生成
│   └── session_store.rb        # SessionStore (core DB ops)
├── scripts/
│   ├── mcp_server.rb           # MCP サーバー本体
│   ├── start_mcp.sh            # MCP 起動スクリプト
│   ├── capture_session.rb      # SessionEnd hook
│   ├── recover_unsaved_sessions.rb  # SessionStart hook
│   ├── dump_sessions.rb        # iCloud へ NDJSON dump
│   ├── merge_sessions.rb       # iCloud 上の NDJSON を取り込み
│   └── rebuild_embeddings.rb   # 全件を新しい埋め込みモデルへ移す
├── test/
├── db/                         # claude-session.db (gitignored)
└── .claude/skills/
    ├── claude-session-saver-register/
    ├── claude-session-saver-dump/
    └── claude-session-saver-sync/
```

## 埋め込みモデルの切り替え

以前のモデル（`ruri-v3-310m`）で作った DB は、そのまま使える。`embeddinggemma-2` へ移すには、1回だけ実行する:

```bash
.picoruby/bin/ruby -rbundler/setup scripts/rebuild_embeddings.rb
```

先に全件のベクトルを作り、最後に一度で入れ替える。途中で止めても DB は変わらない。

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

- PicoRuby（build に CRuby 4.1.0）
- sqlite3, sqlite-vec, mcp, onnxruntime
- test-unit (test)

## ライセンス

個人用。
