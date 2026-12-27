---
name: claude-session-saver-dump
description: claude-session-saver の DB を iCloud Drive へ NDJSON dump する
---

# claude-session-saver dump

現在の session DB を iCloud Drive へ NDJSON 形式でエクスポートする。
ファイル名は `{hostname}_{timestamp}.ndjson` — 複数 Mac 間で衝突しない。

dump 先は long-term-memory と共有する `chiebukuro-mcp/dump/` 配下の
`claude-session-saver/` サブディレクトリ。schema が違うので必ずサブディレクトリ分離する。

## dump 実行

```bash
cd /Users/bash/dev/src/github.com/minishibakobo/claude-session-saver-mcp
.picoruby/bin/ruby -rbundler/setup scripts/dump_sessions.rb
```

## 出力先確認

```bash
ls -lh "/Users/bash/Library/Mobile Documents/com~apple~CloudDocs/chiebukuro-mcp/dump/claude-session-saver/"
```

## 次のステップ

他の Mac でも同様に `/claude-session-saver-dump` を実行。
全台 dump 完了後、各 Mac で `/claude-session-saver-sync` を実行して取り込む。
