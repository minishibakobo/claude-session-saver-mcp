$LOAD_PATH.unshift(File.expand_path("../../lib", __FILE__))
require "json"
require "time"
require "session_store"
require "embedder"

module CaptureSession
  DB_PATH = File.expand_path("../../db/claude-session.db", __FILE__).freeze
  LOG_PATH = File.expand_path("~/.claude/session-saver-hook.log").freeze

  def self.log(message)
    File.open(LOG_PATH, "a") do |f|
      f.puts "[#{Time.now.iso8601}] [capture_session] #{message}"
    end
  rescue StandardError
  end

  def self.parse_hook_input(json_str)
    data = JSON.parse(json_str)
    cwd = data["cwd"] || ""
    project = File.basename(cwd)
    {
      session_id: data["session_id"],
      cwd: cwd,
      project: project,
      transcript_path: data["transcript_path"]
    }
  end

  def self.read_transcript(transcript_path)
    return [] unless transcript_path && File.exist?(transcript_path)
    File.readlines(transcript_path, chomp: true)
      .reject(&:empty?)
      .filter_map do |line|
        JSON.parse(line)
      rescue JSON::ParserError => e
        warn "capture_session: skipping malformed line: #{e.message}"
        nil
      end
  rescue => e
    warn "capture_session: failed to read transcript: #{e.message}"
    []
  end

  def self.build_content(messages)
    filtered = messages.select do |msg|
      role = msg.dig("message", "role")
      role == "user" || role == "assistant"
    end
    return nil if filtered.empty?
    filtered.map do |msg|
      role = msg.dig("message", "role")
      content = msg.dig("message", "content")
      content = content.is_a?(String) ? content : content.to_s
      "[#{role}] #{content}"
    end.join("\n")
  end

  def self.extract_timestamps(messages)
    timestamps = messages.filter_map { |m| m["timestamp"] }.sort
    return [Time.now.iso8601, Time.now.iso8601] if timestamps.empty?
    [timestamps.first, timestamps.last]
  end

  def self.run(json_str, store: nil)
    parsed = parse_hook_input(json_str)
    log "fired session_id=#{parsed[:session_id]} project=#{parsed[:project]} transcript=#{parsed[:transcript_path]}"
    messages = read_transcript(parsed[:transcript_path])
    if messages.empty?
      log "skip: transcript empty or unreadable"
      return
    end

    content = build_content(messages)
    if content.nil? || content.strip.empty?
      log "skip: no user/assistant content"
      return
    end

    started_at, last_interaction_at = extract_timestamps(messages)

    store ||= SessionStore.new(DB_PATH)
    id = store.store(
      content: content,
      source: "claude_code",
      project: parsed[:project],
      tags: ["session", parsed[:session_id]].compact,
      started_at: started_at,
      last_interaction_at: last_interaction_at
    )
    log "stored id=#{id} content_len=#{content.length} session_id=#{parsed[:session_id]}"
    id
  rescue => e
    log "error: #{e.class}: #{e.message}"
    warn "capture_session error: #{e.message}"
  end
end

if __FILE__ == $0
  input = $stdin.read
  CaptureSession.log "hook invoked pid=#{Process.pid} parent=#{Process.ppid} input_bytes=#{input.bytesize}"
  if Process.respond_to?(:fork) && (pid = Process.fork)
    # parent exits immediately so hook does not wait
    CaptureSession.log "parent exiting, detached child pid=#{pid}"
    exit 0
  end
  # child continues detached
  begin
    Process.setsid
  rescue StandardError
  end
  $stdin.reopen(File::NULL)
  $stdout.reopen(CaptureSession::LOG_PATH, "a")
  $stderr.reopen(CaptureSession::LOG_PATH, "a")
  CaptureSession.run(input)
end
