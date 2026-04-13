require_relative "test_helper"
require_relative "../lib/session_store"

$LOAD_PATH.unshift(File.expand_path("../../lib", __FILE__))
require_relative "../scripts/mcp_server"

class TestMcpTools < Test::Unit::TestCase
  def setup
    @store = SessionStore.new(":memory:", embedder: StubEmbedder.new)
    @ctx = { session_store: @store }
  end

  def teardown
    @store.close
  end

  test "ClaudeSessionSave stores a session" do
    response = ClaudeSessionSave.call(
      content: "Test session content",
      source: "claude_code",
      started_at: "2026-04-14T10:00:00+09:00",
      last_interaction_at: "2026-04-14T11:00:00+09:00",
      server_context: @ctx
    )
    result = JSON.parse(response.content.first[:text])
    assert_equal "stored", result["status"]
    assert_kind_of Integer, result["id"]
  end

  test "ClaudeSessionSave with optional fields" do
    response = ClaudeSessionSave.call(
      content: "Test session",
      source: "claude_desktop",
      project: "chiebukuro-mcp",
      tags: ["design"],
      started_at: "2026-04-14T10:00:00+09:00",
      last_interaction_at: "2026-04-14T11:00:00+09:00",
      server_context: @ctx
    )
    result = JSON.parse(response.content.first[:text])
    assert_equal "stored", result["status"]
  end

  test "ClaudeSessionStats returns stats" do
    @store.store(
      content: "A session",
      source: "claude_code",
      started_at: "2026-04-14T10:00:00+09:00",
      last_interaction_at: "2026-04-14T11:00:00+09:00"
    )
    response = ClaudeSessionStats.call(server_context: @ctx)
    result = JSON.parse(response.content.first[:text])
    assert_equal 1, result["total"]
  end
end
