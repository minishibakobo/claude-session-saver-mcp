require_relative "test_helper"
require "tmpdir"
require "json"
require "socket"
require_relative "../lib/session_store"
require_relative "../scripts/dump_sessions"

class TestDumpSessions < Test::Unit::TestCase
  def setup
    @tmpdir   = Dir.mktmpdir
    @db_path  = File.join(@tmpdir, "test.db")
    @dump_dir = File.join(@tmpdir, "dump")

    @store = SessionStore.new(@db_path, embedder: StubEmbedder.new)
    @store.store(
      content: "Session alpha",
      source: "claude_code",
      project: "proj-a",
      tags: ["ruby", "mcp"],
      started_at: "2026-04-14T10:00:00+09:00",
      last_interaction_at: "2026-04-14T11:00:00+09:00"
    )
    @store.store(
      content: "Session beta",
      source: "claude_desktop",
      started_at: "2026-04-14T12:00:00+09:00",
      last_interaction_at: "2026-04-14T13:30:00+09:00"
    )
    @store.close
  end

  def teardown
    FileUtils.remove_entry(@tmpdir)
  end

  test "writes ndjson file named {hostname}_{timestamp}.ndjson under dump_dir" do
    out = DumpSessions.run(db_path: @db_path, dump_dir: @dump_dir)

    assert File.exist?(out), "dump file should exist"
    hostname = Socket.gethostname
    basename = File.basename(out)
    assert_match(/\A#{Regexp.escape(hostname)}_\d{8}T\d{6}\.ndjson\z/, basename)
    assert_equal File.expand_path(@dump_dir), File.expand_path(File.dirname(out))
  end

  test "each ndjson line contains content, source, project, tags, started_at, last_interaction_at" do
    out = DumpSessions.run(db_path: @db_path, dump_dir: @dump_dir)
    lines = File.readlines(out).map { |l| JSON.parse(l) }

    assert_equal 2, lines.size
    first = lines[0]
    assert_equal "Session alpha", first["content"]
    assert_equal "claude_code", first["source"]
    assert_equal "proj-a", first["project"]
    assert_equal ["ruby", "mcp"], first["tags"]
    assert_equal "2026-04-14T10:00:00+09:00", first["started_at"]
    assert_equal "2026-04-14T11:00:00+09:00", first["last_interaction_at"]

    second = lines[1]
    assert_equal "Session beta", second["content"]
    assert_nil second["project"]
    assert_nil second["tags"]
    assert_equal "2026-04-14T12:00:00+09:00", second["started_at"]
    assert_equal "2026-04-14T13:30:00+09:00", second["last_interaction_at"]
  end

  test "creates dump_dir if not exists" do
    refute Dir.exist?(@dump_dir)
    DumpSessions.run(db_path: @db_path, dump_dir: @dump_dir)
    assert Dir.exist?(@dump_dir)
  end
end
