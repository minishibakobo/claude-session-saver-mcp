$LOAD_PATH.unshift(File.expand_path("../../lib", __FILE__))
require "mcp"
require "json"
require "session_store"
require "embedder"

DB_PATH = File.expand_path("../../db/claude-session.db", __FILE__).freeze

class ClaudeSessionSave < MCP::Tool
  description "Claude Code / Desktop のセッション履歴を保存する。summary と keywords を自動生成する。"

  input_schema(
    additionalProperties: false,
    properties: {
      content:             { type: "string", description: "セッション全文テキスト" },
      source:              { type: "string", description: "claude_code | claude_desktop" },
      project:             { type: "string", description: "プロジェクト名（省略可）" },
      tags:                { type: "array", items: { type: "string" }, description: "タグ（省略可）" },
      started_at:          { type: "string", description: "セッション開始日時 ISO8601" },
      last_interaction_at: { type: "string", description: "最後のやりとり日時 ISO8601" }
    },
    required: ["content", "source", "started_at", "last_interaction_at"]
  )

  class << self
    def call(content:, source:, started_at:, last_interaction_at:, project: nil, tags: nil, server_context:)
      store = server_context[:session_store]
      id = store.store(
        content: content,
        source: source,
        project: project,
        tags: tags,
        started_at: started_at,
        last_interaction_at: last_interaction_at
      )
      MCP::Tool::Response.new([{ type: "text", text: JSON.generate({ id: id, status: "stored" }) }])
    rescue => e
      MCP::Tool::Response.new([{ type: "text", text: JSON.generate({ error: e.message }) }], error: true)
    end
  end
end

class ClaudeSessionStats < MCP::Tool
  description "セッション履歴 DB の統計情報（総件数・source 別・最古/最新日時）を返す"

  input_schema(properties: {}, additionalProperties: false)

  class << self
    def call(server_context:)
      store = server_context[:session_store]
      stats = store.stats
      MCP::Tool::Response.new([{ type: "text", text: JSON.pretty_generate(stats) }])
    rescue => e
      MCP::Tool::Response.new([{ type: "text", text: JSON.generate({ error: e.message }) }], error: true)
    end
  end
end

if __FILE__ == $0
  # 既定の trap のままだと、PicoRuby は $stdin.gets が戻るまで signal を処理しない。
  %w[INT TERM].each { |signal| Signal.trap(signal, "SYSTEM_DEFAULT") }

  store  = SessionStore.new(DB_PATH)
  server = MCP::Server.new(
    name:    "claude-session-saver",
    version: "1.0.0",
    tools:   [ClaudeSessionSave, ClaudeSessionStats],
    server_context: { session_store: store }
  )
  transport = MCP::Server::Transports::StdioTransport.new(server)
  transport.open
end
