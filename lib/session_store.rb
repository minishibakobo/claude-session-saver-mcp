require "sqlite3"
require "sqlite_vec"
require "json"
require "digest"
require "time"
require_relative "embedder"
require_relative "keyword_extractor"
require_relative "content_sanitizer"

class SessionStore
  attr_reader :db

  def initialize(db_path, embedder: nil)
    @db = SQLite3::Database.new(db_path)
    @db.results_as_hash = true
    @db.busy_timeout = 5000
    @embedder = embedder || Embedder.new
    setup_extensions
    setup_pragmas
    create_schema
  end

  def close
    @db.close
  end

  def store(content:, source:, started_at:, last_interaction_at:, project: nil, tags: nil)
    content      = ContentSanitizer.sanitize(content)
    content_hash = Digest::SHA256.hexdigest(content)

    existing = @db.execute(
      "SELECT id FROM sessions WHERE content_hash = ?", [content_hash]
    ).first
    return existing["id"] if existing

    summary       = KeywordExtractor.summarize(content)
    keywords      = KeywordExtractor.extract(content)
    keywords_json = JSON.generate(keywords)
    tags_json     = tags ? JSON.generate(tags) : nil

    @db.execute(
      "INSERT INTO sessions (content, source, project, tags, content_hash, started_at, last_interaction_at, summary, keywords) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?)",
      [content, source, project, tags_json, content_hash, started_at, last_interaction_at, summary, keywords_json]
    )
    id = @db.last_insert_row_id

    embed_text     = "#{summary} #{keywords.join(' ')}"
    embedding      = @embedder.embed(embed_text)
    embedding_blob = embedding.pack("f*")
    @db.execute(
      "INSERT INTO sessions_vec(session_id, embedding) VALUES (?, ?)",
      [id, embedding_blob]
    )

    id
  end

  def stats
    @db.transaction(:deferred) do
      total = @db.execute("SELECT COUNT(*) as c FROM sessions").first["c"]
      by_source = @db.execute("SELECT source, COUNT(*) as c FROM sessions GROUP BY source")
        .each_with_object({}) { |r, h| h[r["source"]] = r["c"] }
      oldest = @db.execute("SELECT MIN(started_at) as t FROM sessions").first["t"]
      newest = @db.execute("SELECT MAX(last_interaction_at) as t FROM sessions").first["t"]
      { total: total, by_source: by_source, oldest_at: oldest, newest_at: newest }
    end
  end

  private

  def setup_extensions
    @db.enable_load_extension(true)
    SqliteVec.load(@db)
    @db.enable_load_extension(false)
  end

  def setup_pragmas
    @db.execute("PRAGMA journal_mode=WAL")
    @db.execute("PRAGMA synchronous=NORMAL")
  end

  def create_schema
    @db.execute(<<~SQL)
      CREATE TABLE IF NOT EXISTS sessions (
        id                  INTEGER PRIMARY KEY,
        content             TEXT    NOT NULL,
        source              TEXT    NOT NULL,
        project             TEXT,
        tags                TEXT,
        content_hash        TEXT,
        started_at          TEXT    NOT NULL,
        last_interaction_at TEXT    NOT NULL,
        summary             TEXT,
        keywords            TEXT
      )
    SQL

    @db.execute(<<~SQL)
      CREATE UNIQUE INDEX IF NOT EXISTS uix_content_hash
        ON sessions(content_hash)
        WHERE content_hash IS NOT NULL
    SQL

    @db.execute(<<~SQL)
      CREATE VIRTUAL TABLE IF NOT EXISTS sessions_fts USING fts5(
        content,
        tags,
        summary,
        content='sessions',
        content_rowid='id',
        tokenize='trigram'
      )
    SQL

    vector_size = @embedder.class::VECTOR_SIZE
    @db.execute(<<~SQL)
      CREATE VIRTUAL TABLE IF NOT EXISTS sessions_vec USING vec0(
        session_id INTEGER PRIMARY KEY,
        embedding FLOAT[#{vector_size}]
      )
    SQL

    @db.execute(<<~SQL)
      CREATE TRIGGER IF NOT EXISTS sessions_ai
        AFTER INSERT ON sessions BEGIN
          INSERT INTO sessions_fts(rowid, content, tags, summary)
            VALUES (new.id, new.content, COALESCE(new.tags, ''), COALESCE(new.summary, ''));
        END
    SQL

    @db.execute(<<~SQL)
      CREATE TRIGGER IF NOT EXISTS sessions_ad
        AFTER DELETE ON sessions BEGIN
          INSERT INTO sessions_fts(sessions_fts, rowid, content, tags, summary)
            VALUES ('delete', old.id, old.content, COALESCE(old.tags, ''), COALESCE(old.summary, ''));
        END
    SQL
  end
end
