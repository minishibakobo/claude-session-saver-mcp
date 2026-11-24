$LOAD_PATH.unshift(File.expand_path("../../lib", __FILE__))
require "sqlite3"
require "digest"
require "content_sanitizer"

# 既存行の content から base64 と signature を除き、content_hash を計算し直す。
# sessions_fts には UPDATE trigger が無いので、最後に rebuild で索引を作り直す。
module SanitizeExistingSessions
  DB_PATH = File.expand_path("../../db/claude-session.db", __FILE__).freeze
  BATCH = 200

  def self.run(db_path = DB_PATH)
    db = SQLite3::Database.new(db_path)
    db.busy_timeout = 60_000
    ids = db.execute("SELECT id FROM sessions ORDER BY id").flatten
    updated = 0
    duplicated = []
    before = after = 0

    ids.each_slice(BATCH) do |batch|
      db.transaction do
        batch.each do |id|
          content = db.get_first_value("SELECT content FROM sessions WHERE id = ?", [id])
          sanitized = ContentSanitizer.sanitize(content)
          before += content.bytesize
          after += sanitized.bytesize
          next if sanitized == content

          hash = Digest::SHA256.hexdigest(sanitized)
          other = db.get_first_value("SELECT id FROM sessions WHERE content_hash = ? AND id <> ?", [hash, id])
          if other
            duplicated << [id, other]
            next
          end
          db.execute("UPDATE sessions SET content = ?, content_hash = ? WHERE id = ?", [sanitized, hash, id])
          updated += 1
        end
      end
      warn "processed up to id=#{batch.last} updated=#{updated}"
    end

    warn "rebuilding sessions_fts"
    db.execute("INSERT INTO sessions_fts(sessions_fts) VALUES('rebuild')")
    db.close
    { rows: ids.size, updated: updated, duplicated: duplicated, before_mb: before / 1_048_576, after_mb: after / 1_048_576 }
  end
end

if __FILE__ == $0
  p SanitizeExistingSessions.run(ARGV[0] || SanitizeExistingSessions::DB_PATH)
end
