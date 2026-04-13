require_relative "test_helper"
require_relative "../lib/session_store"
require_relative "../scripts/capture_session"
require "tmpdir"
require "json"

class TestCaptureSession < Test::Unit::TestCase
  def setup
    @store = SessionStore.new(":memory:", embedder: StubEmbedder.new)
  end

  def teardown
    @store.close
  end

  test "parse_hook_input extracts fields" do
    input = JSON.generate({
      "session_id" => "abc-123",
      "cwd" => "/Users/bash/dev/src/github.com/bash0C7/chiebukuro-mcp",
      "transcript_path" => "/tmp/transcript.jsonl"
    })
    parsed = CaptureSession.parse_hook_input(input)
    assert_equal "abc-123", parsed[:session_id]
    assert_equal "chiebukuro-mcp", parsed[:project]
    assert_equal "/tmp/transcript.jsonl", parsed[:transcript_path]
  end

  test "build_content filters user and assistant messages" do
    messages = [
      { "type" => "user", "message" => { "role" => "user", "content" => "Hello" } },
      { "type" => "system", "subtype" => "init" },
      { "type" => "user", "message" => { "role" => "assistant", "content" => "Hi there" } }
    ]
    content = CaptureSession.build_content(messages)
    assert_match "[user] Hello", content
    assert_match "[assistant] Hi there", content
  end

  test "build_content returns nil for empty messages" do
    assert_nil CaptureSession.build_content([])
  end

  test "extract_timestamps gets first and last timestamps" do
    messages = [
      { "timestamp" => "2026-04-14T10:00:00.000Z", "type" => "user" },
      { "timestamp" => "2026-04-14T10:30:00.000Z", "type" => "user" },
      { "timestamp" => "2026-04-14T11:00:00.000Z", "type" => "user" }
    ]
    started, last = CaptureSession.extract_timestamps(messages)
    assert_equal "2026-04-14T10:00:00.000Z", started
    assert_equal "2026-04-14T11:00:00.000Z", last
  end

  test "run stores session in db" do
    Dir.mktmpdir do |dir|
      transcript = File.join(dir, "transcript.jsonl")
      File.write(transcript, [
        JSON.generate({ "type" => "user", "timestamp" => "2026-04-14T10:00:00.000Z", "message" => { "role" => "user", "content" => "Hello" } }),
        JSON.generate({ "type" => "user", "timestamp" => "2026-04-14T11:00:00.000Z", "message" => { "role" => "assistant", "content" => "World" } })
      ].join("\n"))

      input = JSON.generate({
        "session_id" => "test-session",
        "cwd" => "/Users/bash/dev/project",
        "transcript_path" => transcript
      })
      CaptureSession.run(input, store: @store)

      stats = @store.stats
      assert_equal 1, stats[:total]
    end
  end
end
