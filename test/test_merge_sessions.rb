require_relative "test_helper"
require "tmpdir"
require "json"
require "fileutils"
require_relative "../lib/session_store"
require_relative "../scripts/merge_sessions"

class TestMergeSessions < Test::Unit::TestCase
  def setup
    @tmpdir   = Dir.mktmpdir
    @db_path  = File.join(@tmpdir, "test.db")
    @dump_dir = File.join(@tmpdir, "dump")
    FileUtils.mkdir_p(@dump_dir)
  end

  def teardown
    FileUtils.remove_entry(@tmpdir)
  end

  def write_dump(hostname, timestamp, records)
    path = File.join(@dump_dir, "#{hostname}_#{timestamp}.ndjson")
    File.open(path, "w") do |f|
      records.each { |r| f.puts JSON.generate(r) }
    end
    path
  end

  def record(content, started_at: "2026-04-14T10:00:00+09:00", last_interaction_at: "2026-04-14T11:00:00+09:00", source: "claude_code", project: nil, tags: nil)
    {
      "content"             => content,
      "source"              => source,
      "project"             => project,
      "tags"                => tags,
      "started_at"          => started_at,
      "last_interaction_at" => last_interaction_at
    }
  end

  test "imports records from ndjson into DB" do
    write_dump("mac-a", "20260414T100000", [record("alpha"), record("beta")])
    store = SessionStore.new(@db_path, embedder: StubEmbedder.new)

    result = MergeSessions.run(dump_dir: @dump_dir, store: store)

    assert_equal 2, result[:imported]
    assert_equal 0, result[:skipped]
    assert_equal 2, store.stats[:total]
    store.close
  end

  test "preserves started_at and last_interaction_at from ndjson" do
    write_dump("mac-a", "20260414T100000", [
      record("alpha", started_at: "2026-04-14T09:00:00+09:00", last_interaction_at: "2026-04-14T09:30:00+09:00")
    ])
    store = SessionStore.new(@db_path, embedder: StubEmbedder.new)
    MergeSessions.run(dump_dir: @dump_dir, store: store)

    row = store.db.execute("SELECT started_at, last_interaction_at FROM sessions").first
    assert_equal "2026-04-14T09:00:00+09:00", row["started_at"]
    assert_equal "2026-04-14T09:30:00+09:00", row["last_interaction_at"]
    store.close
  end

  test "when multiple dumps per hostname, reads only latest" do
    write_dump("mac-a", "20260414T100000", [record("old-1"), record("old-2")])
    write_dump("mac-a", "20260414T200000", [record("new-1"), record("new-2"), record("new-3")])
    store = SessionStore.new(@db_path, embedder: StubEmbedder.new)

    result = MergeSessions.run(dump_dir: @dump_dir, store: store)

    assert_equal 3, result[:imported]
    contents = store.db.execute("SELECT content FROM sessions").map { |r| r["content"] }
    assert_equal ["new-1", "new-2", "new-3"], contents
    store.close
  end

  test "content_hash dedup across hostnames" do
    write_dump("mac-a", "20260414T100000", [record("shared"), record("only-a")])
    write_dump("mac-b", "20260414T110000", [record("shared"), record("only-b")])
    store = SessionStore.new(@db_path, embedder: StubEmbedder.new)

    result = MergeSessions.run(dump_dir: @dump_dir, store: store)

    assert_equal 3, result[:imported]
    assert_equal 1, result[:skipped]
    assert_equal 3, store.stats[:total]
    store.close
  end

  test "skips empty lines gracefully" do
    path = File.join(@dump_dir, "mac-a_20260414T100000.ndjson")
    File.open(path, "w") do |f|
      f.puts JSON.generate(record("alpha"))
      f.puts ""
      f.puts JSON.generate(record("beta"))
    end
    store = SessionStore.new(@db_path, embedder: StubEmbedder.new)

    result = MergeSessions.run(dump_dir: @dump_dir, store: store)
    assert_equal 2, result[:imported]
    store.close
  end
end
