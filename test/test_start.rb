require "test/unit"
require_relative "started_server"

# start_mcp.sh と hook の script を、MCP の client と Claude Code と同じ呼び方で動かす。
class TestStart < Test::Unit::TestCase
  include StartedServer

  SESSION = { content: "[user] こんにちは", source: "claude_desktop", started_at: "2026-01-01T00:00:00Z", last_interaction_at: "2026-01-01T01:00:00Z" }.freeze

  def results(replies) = replies.map { |reply| [reply.dig("result", "isError"), JSON.parse(reply.dig("result", "content", 0, "text"))] }

  def test_save_and_stats_from_any_directory
    replies, errors, status = converse([
      request("initialize", { protocolVersion: "2025-06-18", capabilities: {}, clientInfo: { name: "test", version: "0" } }),
      { jsonrpc: "2.0", method: "notifications/initialized" },
      request("tools/list"),
      tool("claude_session_save", SESSION), tool("claude_session_save", SESSION), tool("claude_session_stats", {})
    ])
    assert_equal ["", 0], [errors, status.exitstatus]
    assert_equal "claude-session-saver", replies[0].dig("result", "serverInfo", "name")
    assert_equal %w[claude_session_save claude_session_stats], replies[1].dig("result", "tools").map { |tool| tool["name"] }
    *writes, stats = results(replies.drop(2))
    assert_equal [[false, { "id" => 1, "status" => "stored" }]] * 2, writes
    assert_equal [1, { "claude_desktop" => 1 }, "2026-01-01T00:00:00Z", "2026-01-01T01:00:00Z"], stats[1].values_at("total", "by_source", "oldest_at", "newest_at")
  end

  def test_unknown_and_missing_arguments_are_refused
    replies, = converse([tool("claude_session_save", SESSION.merge(tag: ["x"])), tool("claude_session_save", { content: "a" }), tool("claude_session_stats", {})])
    assert_equal [true, true, false], replies.map { |reply| reply.dig("result", "isError") }
    assert_equal 0, JSON.parse(replies[2].dig("result", "content", 0, "text"))["total"]
  end

  def test_without_picoruby
    replies, errors, status = converse([request("ping")], built: false)
    assert_equal [[], "ERROR: PicoRuby is not built. Run: rake runtime\n", 1], [replies, errors, status.exitstatus]
  end

  # SessionEnd と SessionStart の hook。README にある command の形で動かす。
  def test_hooks_save_a_session_once
    line = ->(role, text) { JSON.generate({ timestamp: "2026-01-01T00:00:00Z", message: { role: role, content: text } }) }
    replies, = converse([tool("claude_session_stats", {})]) do |directory|
      projects = File.join(directory, ".claude/projects/-Users-someone-app")
      FileUtils.mkdir_p(projects)
      { "ended" => "保存する会話", "crashed" => "取りこぼした会話" }.each { |name, text| File.write(File.join(projects, "#{name}.jsonl"), "#{line.("user", text)}\n#{line.("assistant", "はい")}\n") }
      environment = { "HOME" => directory, "XDG_CACHE_HOME" => File.join(directory, "cache") }
      input = JSON.generate({ session_id: "ended", cwd: "/Users/someone/app", transcript_path: File.join(projects, "ended.jsonl") })
      hook = ->(script, stdin) { Open3.capture2e(environment, "/bin/sh", "-c", "cd #{directory} && .picoruby/bin/ruby -rbundler/setup scripts/#{script}", stdin_data: stdin) }
      [hook.("capture_session.rb", input), hook.("recover_unsaved_sessions.rb", ""), hook.("recover_unsaved_sessions.rb", "")].each { |output, status| assert_equal ["", true], [output, status.success?] }
      log = File.read(File.join(directory, ".claude/session-saver-hook.log"), encoding: "UTF-8")
      assert_equal [["recovered=1", "skipped=1"], ["recovered=0", "skipped=2"]], log.scan(/done: (recovered=\d+) (skipped=\d+)/)
    end
    assert_equal 2, JSON.parse(replies[0].dig("result", "content", 0, "text"))["total"]
  end
end
