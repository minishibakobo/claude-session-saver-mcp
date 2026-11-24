require_relative "test_helper"
require_relative "../lib/session_store"
require_relative "../scripts/recover_unsaved_sessions"
require "tmpdir"
require "json"
require "fileutils"

class TestRecoverUnsavedSessions < Test::Unit::TestCase
  def setup
    @store = SessionStore.new(":memory:", embedder: StubEmbedder.new)
    @tmpdir = Dir.mktmpdir
  end

  def teardown
    @store.close
    FileUtils.rm_rf(@tmpdir)
  end

  test "find_transcript_files returns jsonl files" do
    project_dir = File.join(@tmpdir, "-Users-bash-dev-project")
    FileUtils.mkdir_p(project_dir)
    File.write(File.join(project_dir, "abc-123.jsonl"), "")
    File.write(File.join(project_dir, "def-456.jsonl"), "")
    File.write(File.join(project_dir, "memory"), "")  # non-jsonl

    files = RecoverUnsavedSessions.find_transcript_files(@tmpdir)
    assert_equal 2, files.length
    assert(files.all? { |f| f.end_with?(".jsonl") })
  end

  test "already_saved? returns true for stored content" do
    @store.store(
      content: "[user] Hello",
      source: "claude_code",
      started_at: "2026-04-14T10:00:00+09:00",
      last_interaction_at: "2026-04-14T11:00:00+09:00"
    )
    assert RecoverUnsavedSessions.already_saved?("[user] Hello", @store)
  end

  test "already_saved? は base64 を含む元の content でも保存済みと判定する" do
    raw = "[user] " + [{ "data" => "A" * 300 }].to_s
    @store.store(content: raw, source: "claude_code", started_at: "2026-04-14T10:00:00+09:00", last_interaction_at: "2026-04-14T11:00:00+09:00")
    assert RecoverUnsavedSessions.already_saved?(raw, @store)
  end

  test "already_saved? returns false for new content" do
    assert_false RecoverUnsavedSessions.already_saved?("[user] New content", @store)
  end

  test "recover processes unsaved transcripts" do
    project_dir = File.join(@tmpdir, "-Users-bash-dev-project")
    FileUtils.mkdir_p(project_dir)
    transcript = File.join(project_dir, "session-1.jsonl")
    File.write(transcript, [
      JSON.generate({ "type" => "user", "timestamp" => "2026-04-14T10:00:00.000Z", "message" => { "role" => "user", "content" => "Test" } }),
      JSON.generate({ "type" => "user", "timestamp" => "2026-04-14T11:00:00.000Z", "message" => { "role" => "assistant", "content" => "Reply" } })
    ].join("\n"))

    count = RecoverUnsavedSessions.recover(projects_dir: @tmpdir, store: @store)
    assert_equal 1, count
    assert_equal 1, @store.stats[:total]
  end

  test "recover skips already saved sessions" do
    project_dir = File.join(@tmpdir, "-Users-bash-dev-project")
    FileUtils.mkdir_p(project_dir)
    transcript = File.join(project_dir, "session-1.jsonl")
    File.write(transcript, [
      JSON.generate({ "type" => "user", "timestamp" => "2026-04-14T10:00:00.000Z", "message" => { "role" => "user", "content" => "Already saved" } })
    ].join("\n"))

    # First run
    RecoverUnsavedSessions.recover(projects_dir: @tmpdir, store: @store)
    # Second run — should skip
    count = RecoverUnsavedSessions.recover(projects_dir: @tmpdir, store: @store)
    assert_equal 0, count
    assert_equal 1, @store.stats[:total]
  end
end
