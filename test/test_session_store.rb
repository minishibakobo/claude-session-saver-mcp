require_relative "test_helper"
require_relative "../lib/session_store"

class TestSessionStore < Test::Unit::TestCase
  def setup
    @store = SessionStore.new(":memory:", embedder: StubEmbedder.new)
  end

  def teardown
    @store.close
  end

  test "store inserts a session and returns id" do
    id = @store.store(
      content: "Hello world session",
      source: "claude_code",
      started_at: "2026-04-14T10:00:00+09:00",
      last_interaction_at: "2026-04-14T11:00:00+09:00"
    )
    assert_kind_of Integer, id
    assert_operator id, :>, 0
  end

  test "store with all optional fields" do
    id = @store.store(
      content: "Full session",
      source: "claude_desktop",
      project: "chiebukuro-mcp",
      tags: ["design", "brainstorming"],
      started_at: "2026-04-14T10:00:00+09:00",
      last_interaction_at: "2026-04-14T11:00:00+09:00"
    )
    assert_kind_of Integer, id
  end

  test "store is idempotent via content_hash" do
    args = {
      content: "Duplicate check",
      source: "claude_code",
      started_at: "2026-04-14T10:00:00+09:00",
      last_interaction_at: "2026-04-14T11:00:00+09:00"
    }
    id1 = @store.store(**args)
    id2 = @store.store(**args)
    assert_equal id1, id2
  end

  test "store generates summary and keywords" do
    @store.store(
      content: "Ruby programming session about chiebukuro MCP server design",
      source: "claude_code",
      started_at: "2026-04-14T10:00:00+09:00",
      last_interaction_at: "2026-04-14T11:00:00+09:00"
    )
    row = @store.db.execute("SELECT summary, keywords FROM sessions WHERE id = 1").first
    assert_not_nil row["summary"]
    assert_not_nil row["keywords"]
  end

  test "stats returns correct structure" do
    @store.store(
      content: "Session 1",
      source: "claude_code",
      started_at: "2026-04-14T10:00:00+09:00",
      last_interaction_at: "2026-04-14T11:00:00+09:00"
    )
    @store.store(
      content: "Session 2",
      source: "claude_desktop",
      started_at: "2026-04-14T12:00:00+09:00",
      last_interaction_at: "2026-04-14T13:00:00+09:00"
    )
    stats = @store.stats
    assert_equal 2, stats[:total]
    assert_equal 1, stats[:by_source]["claude_code"]
    assert_equal 1, stats[:by_source]["claude_desktop"]
    assert_not_nil stats[:oldest_at]
    assert_not_nil stats[:newest_at]
  end

  test "stats on empty db returns zero total" do
    stats = @store.stats
    assert_equal 0, stats[:total]
  end
  test "store は画像の base64 を除いた content を保存し、除く前と後で同じ行とみなす" do
    raw = [{ "type" => "image", "source" => { "data" => "A" * 300 } }].to_s
    args = { source: "claude_code", started_at: "2026-04-14T10:00:00+09:00", last_interaction_at: "2026-04-14T11:00:00+09:00" }
    id = @store.store(content: raw, **args)
    stored = @store.db.execute("SELECT content FROM sessions WHERE id = ?", [id]).first["content"]
    assert_not_include stored, "A" * 300
    assert_equal id, @store.store(content: ContentSanitizer.sanitize(raw), **args)
  end

  def save(content, id = "s1", tags: ["session", id])
    @store.store(content: content, source: "claude_code", tags: tags, started_at: "2026-01-01T00:00:00Z", last_interaction_at: "2026-01-01T00:00:00Z")
  end

  def saved = @store.db.execute("SELECT content FROM sessions ORDER BY id").map { it["content"] }

  # 続きのある会話は、途中で保存した物が後の物に丸ごと入っている
  def test_a_longer_save_replaces_the_shorter_one
    save("[user] こんにちは")
    save("[user] こんばんは", "s2")
    id = save("[user] こんにちは\n[assistant] はい", tags: ["session", "recovered", "s1"])
    assert_equal ["[user] こんばんは", "[user] こんにちは\n[assistant] はい"], saved
    assert_equal [2, 2], ["sessions_vec", "sessions"].map { @store.db.execute("SELECT count(*) c FROM #{it}").first["c"] }
    assert_equal [], @store.db.execute("SELECT rowid FROM sessions_fts WHERE sessions_fts MATCH 'こんにちは' AND rowid NOT IN (SELECT id FROM sessions)")
    assert_equal id, save("[user] こんにちは")
    assert_equal 2, saved.size
  end

  def test_a_save_with_other_text_is_kept
    save("[user] 前の話")
    save("[user] 別の話で、もっと長い")
    assert_equal ["[user] 前の話", "[user] 別の話で、もっと長い"], saved
  end

  def test_notes_with_the_same_tag_are_kept
    save("メモ", tags: ["note", "ruby"])
    save("メモの続き", tags: ["note", "ruby"])
    assert_equal 2, saved.size
  end
end
