# CLAUDE.md — claude-session-saver-mcp

## 概要

Claude Code / Desktop の全セッション履歴を SQLite に保存する書き込み専用 MCP サーバー。
読み取りは chiebukuro-mcp に DB 登録して行う。

## テスト

bundle exec rake test

テスト用 DB はインメモリ SQLite。外部 DB 不要。

## 依存

- sqlite3, sqlite-vec, mcp, informers
- require 'sqlite_vec' (アンダースコア。ハイフンではない)
- MCP::Tool::Response は error: キーワード (is_error: ではない)

## Ruby

Ruby 4.0.1。frozen_string_literal マジックコメント不要。
