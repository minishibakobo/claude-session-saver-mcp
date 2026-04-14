$LOAD_PATH.unshift(File.expand_path("../../lib", __FILE__))
require "json"
require "digest"
require "time"
require "session_store"
require "embedder"

module RecoverUnsavedSessions
  DB_PATH = File.expand_path("../../db/claude-session.db", __FILE__).freeze
  DEFAULT_PROJECTS_DIR = File.expand_path("~/.claude/projects").freeze
  LOG_PATH = File.expand_path("~/.claude/session-saver-hook.log").freeze

  def self.log(message)
    File.open(LOG_PATH, "a") do |f|
      f.puts "[#{Time.now.iso8601}] [recover_unsaved_sessions] #{message}"
    end
  rescue StandardError
  end

  def self.find_transcript_files(projects_dir)
    Dir.glob(File.join(projects_dir, "**", "*.jsonl")).sort
  end

  def self.already_saved?(content, store)
    content_hash = Digest::SHA256.hexdigest(content)
    row = store.db.execute(
      "SELECT id FROM sessions WHERE content_hash = ?", [content_hash]
    ).first
    !row.nil?
  end

  def self.extract_project_from_path(transcript_path)
    dir_name = File.basename(File.dirname(transcript_path))
    # "-Users-bash-dev-project" → "project"
    dir_name.split("-").last
  end

  def self.recover(projects_dir: DEFAULT_PROJECTS_DIR, store: nil)
    store ||= SessionStore.new(DB_PATH)
    transcripts = find_transcript_files(projects_dir)
    log "scanning #{transcripts.size} transcript file(s) under #{projects_dir}"
    recovered = 0
    skipped = 0

    transcripts.each do |path|
      messages = read_transcript(path)
      if messages.empty?
        skipped += 1
        next
      end

      content = build_content(messages)
      if content.nil? || content.strip.empty?
        skipped += 1
        next
      end
      if already_saved?(content, store)
        skipped += 1
        next
      end

      started_at, last_interaction_at = extract_timestamps(messages)
      session_id = File.basename(path, ".jsonl")
      project = extract_project_from_path(path)

      store.store(
        content: content,
        source: "claude_code",
        project: project,
        tags: ["session", "recovered", session_id].compact,
        started_at: started_at,
        last_interaction_at: last_interaction_at
      )
      recovered += 1
    rescue => e
      log "error processing #{path}: #{e.class}: #{e.message}"
      warn "recover_unsaved_sessions: error processing #{path}: #{e.message}"
    end

    log "done: recovered=#{recovered} skipped=#{skipped} total_scanned=#{transcripts.size}"
    recovered
  end

  def self.read_transcript(transcript_path)
    return [] unless File.exist?(transcript_path)
    File.readlines(transcript_path, chomp: true)
      .reject(&:empty?)
      .filter_map do |line|
        JSON.parse(line)
      rescue JSON::ParserError
        nil
      end
  rescue => e
    warn "recover: failed to read #{transcript_path}: #{e.message}"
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
end

if __FILE__ == $0
  RecoverUnsavedSessions.log "hook invoked pid=#{Process.pid} parent=#{Process.ppid}"
  if Process.respond_to?(:fork) && (pid = Process.fork)
    # parent exits immediately so hook does not wait
    RecoverUnsavedSessions.log "parent exiting, detached child pid=#{pid}"
    exit 0
  end
  begin
    Process.setsid
  rescue StandardError
  end
  $stdin.reopen(File::NULL)
  $stdout.reopen(RecoverUnsavedSessions::LOG_PATH, "a")
  $stderr.reopen(RecoverUnsavedSessions::LOG_PATH, "a")
  count = RecoverUnsavedSessions.recover
  RecoverUnsavedSessions.log "exit: recovered #{count} session(s)"
end
