---
name: claude-session-saver-sync
description: iCloud Drive 上の全 Mac dump を取り込んで claude-session DB を同期する
---

# claude-session-saver sync（取り込み）

iCloud Drive 上の各 Mac の最新 NDJSON dump を読み込み、本 Mac の DB へ取り込む。
`content_hash` による冪等処理で重複は自動スキップ。自 Mac 分も含めて取り込んでよい（ゼロからの再構築に対応）。

## 前提

全台で `/claude-session-saver-dump` 完了済みであること。

## dump 対象ファイルを確認

```bash
ls -lh "/Users/bash/Library/Mobile Documents/com~apple~CloudDocs/chiebukuro-mcp/dump/claude-session-saver/"
```

## sync 実行

```bash
cd /Users/bash/dev/src/github.com/minishibakobo/claude-session-saver-mcp
.picoruby/bin/ruby -rbundler/setup scripts/merge_sessions.rb
```

## 取り込み後の件数確認

```bash
.picoruby/bin/ruby -rbundler/setup -e "
require_relative 'lib/session_store'
s = SessionStore.new('db/claude-session.db')
st = s.stats
puts \"総件数: #{st[:total]}\"
st[:by_source].each { |src, cnt| puts \"  #{src}: #{cnt}\" }
puts \"期間: #{st[:oldest_at]} 〜 #{st[:newest_at]}\"
s.close
"
```
