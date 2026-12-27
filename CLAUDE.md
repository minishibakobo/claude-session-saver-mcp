# CLAUDE.md — claude-session-saver-mcp

## 概要

Claude Code / Desktop の全セッション履歴を SQLite に保存する書き込み専用 MCP サーバー。
読み取りは chiebukuro-mcp に DB 登録して行う。

long-term-memory が「厳選された記憶」を扱うのに対し、本プロジェクトは「益体ないやりとり含む全量ログ」を格納する。責務分離。

詳細は README.md 参照。

## テスト

```
rake
```

静的検査の後、PicoRuby で test を回す。テスト用 DB はインメモリ SQLite。外部 DB もモデルも不要。本物のモデルとの比較は `rake test:model`。

## 依存

- sqlite3, sqlite-vec, mcp, onnxruntime
- `require 'sqlite_vec'` (アンダースコア。ハイフンではない)
- `MCP::Tool::Response` は `error:` キーワード (`is_error:` ではない)

## Ruby

PicoRuby の上で動く。CRuby 4.1.0 は PicoRuby の build と静的検査にだけ使う（用意は `rake runtime`）。script は `.picoruby/bin/ruby -rbundler/setup scripts/...` で実行する。

frozen_string_literal マジックコメント不要（Ruby 4.0 からデフォルト有効）。

## 例外ハンドリング

- 空の `rescue StandardError` と broad `rescue => e` で握りつぶすのは禁止
- 想定外例外はそのままクラッシュさせる（silent failure 厳禁）
- 具体的な既知例外だけ名指しで rescue（`rescue JSON::ParserError => e` など）

## 埋め込みモデル

- Google の `embeddinggemma-2`（768 次元）。最初に使う時に取り、読む
- どのモデルで作った DB かは `embedding_model` テーブルに記録する。記録の無い DB は `ruri-v3-310m` で作った物で、そのモデルのまま使い続ける
- 新しいモデルへ移すのは `scripts/rebuild_embeddings.rb` だけ。全件を1つの transaction で入れ替える

## Hook 周りのナレッジ

### 設定ファイルの位置

- hook は **`~/.claude/settings.json`** に置く（`.local` 無しの方）
- `~/.claude/settings.local.json` はプロジェクト local 用で、user level hook として発火しない
- 公式 docs の hook 階層に `~/.claude/settings.local.json` は載ってない

### Ruby 側で fork してはいけない

- macOS の **ObjC fork safety** により、`onnxruntime` が load された後の子プロセスで `dlopen` するとクラッシュする
- エラー: `objc[PID]: +[__NSCFConstantString initialize] may have been in progress in another thread when fork() was called. We cannot safely call it or ignore it in the fork() child process. Crashing instead.`
- 解決: Ruby 側で `Process.fork` を使わず、Claude Code hook の `async: true` に任せる

### Hook イベントの選び方

- `Stop`: 毎ターン（応答完了ごと）発火。セッション保存には冗長
- `SessionEnd`: セッション終了時に 1 回だけ発火。本プロジェクトはこれを採用
- `SessionStart`: セッション開始時。未保存 transcript の自動回収に使う

### 取りこぼし対策

- SessionEnd が発火しないケース（クラッシュ、強制終了、Claude Code 自体のバグ）に備えて、SessionStart hook で `~/.claude/projects/` 配下の transcript を全 scan
- `content_hash` (SHA256) で idempotent。何度 scan しても重複は起きない

## 外部連携の扱い

chiebukuro.json への DB 追記や Claude Code hook 登録など外部連携は、実装・動作確認が全て完了してから**最後の最後**に行う。実装中に触らない。

Hook 登録・Claude Desktop MCP 登録は `.claude/skills/claude-session-saver-register/` スキル参照。

## 複数 Mac で使うときの前提

- DB (`claude-session.db`) は **各 Mac ローカル**（iCloud 外、git 外）
- `chiebukuro.json` は **iCloud 同期**（dotfiles 経由）
- → `chiebukuro.json` に書く `path` は全 Mac で同一ディレクトリを指す必要がある
- → 全 Mac で同じユーザー名 + 同じ ghq convention (`~/dev/src/<domain>/<org>/<repo>/`) で clone しておく
- Mac 間の session 内容は別々（hook では cross-Mac 同期しない）
- マージしたいときは `scripts/dump_sessions.rb` / `scripts/merge_sessions.rb` を使う（long-term-memory と同じ iCloud NDJSON パターン）
- dump 先は `chiebukuro-mcp/dump/claude-session-saver/` （long-term-memory と schema が違うのでサブディレクトリ分離）
- skill: `/claude-session-saver-dump`, `/claude-session-saver-sync`

詳細は README.md の「複数 Mac で使うときの前提」セクション参照。新規 Mac セットアップ手順もそこにある。

## ログ

hook 実行ログ: `~/.claude/session-saver-hook.log`

- 各 hook の fire / stored / recovered を記録
- 問題調査時はここを見る
