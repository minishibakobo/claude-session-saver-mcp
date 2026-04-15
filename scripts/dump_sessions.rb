$LOAD_PATH.unshift(File.expand_path("../../lib", __FILE__))
require "json"
require "socket"
require "fileutils"
require "sqlite3"

module DumpSessions
  DUMP_DIR = File.expand_path(
    "~/Library/Mobile Documents/com~apple~CloudDocs/chiebukuro-mcp/dump/claude-session-saver"
  ).freeze
  DB_PATH  = File.expand_path("../../db/claude-session.db", __FILE__).freeze

  def self.run(db_path: DB_PATH, dump_dir: DUMP_DIR)
    FileUtils.mkdir_p(dump_dir)
    hostname  = Socket.gethostname
    timestamp = Time.now.strftime("%Y%m%dT%H%M%S")
    out_path  = File.join(dump_dir, "#{hostname}_#{timestamp}.ndjson")

    db = SQLite3::Database.new(db_path)
    db.results_as_hash = true

    count = 0
    begin
      File.open(out_path, "w") do |f|
        sql = "SELECT content, source, project, tags, started_at, last_interaction_at " \
              "FROM sessions ORDER BY id"
        db.execute(sql).each do |row|
          tags = begin
            row["tags"] ? JSON.parse(row["tags"]) : nil
          rescue JSON::ParserError
            nil
          end
          f.puts JSON.generate({
            "content"             => row["content"],
            "source"              => row["source"],
            "project"             => row["project"],
            "tags"                => tags,
            "started_at"          => row["started_at"],
            "last_interaction_at" => row["last_interaction_at"]
          })
          count += 1
        end
      end
    ensure
      db.close
    end

    $stdout.puts "dumped: #{out_path} (#{count} records)"
    out_path
  end
end

if __FILE__ == $0
  dump_dir = ARGV.shift || DumpSessions::DUMP_DIR
  DumpSessions.run(dump_dir: dump_dir)
end
