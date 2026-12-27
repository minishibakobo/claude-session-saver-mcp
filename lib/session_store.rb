require "sqlite3"
require "sqlite_vec"
require "json"
require "digest"
require "time"
require_relative "embedder"
require_relative "keyword_extractor"
require_relative "content_sanitizer"

class SessionStore
  # tags は ["session", ..., 会話の id]
  SESSION_TAG  = "json_extract(tags, '$[#-1]')".freeze
  IS_SESSION   = "json_extract(tags, '$[0]') = 'session'".freeze
  SAME_SESSION = "SELECT id FROM sessions WHERE #{IS_SESSION} AND #{SESSION_TAG} = ?".freeze

  attr_reader :db

  def initialize(db_path, embedder: nil)
    @db = SQLite3::Database.new(db_path)
    @db.results_as_hash = true
    @db.busy_timeout = 5000
    @embedder = embedder
    @embedders = {}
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

    session = tags[-1] if tags && tags.size > 1 && tags[0] == "session"
    longer  = @db.execute("#{SAME_SESSION} AND instr(content, ?) > 0", [session, content]).first if session
    return longer["id"] if longer

    summary       = KeywordExtractor.summarize(content)
    keywords      = KeywordExtractor.extract(content)
    keywords_json = JSON.generate(keywords)
    tags_json     = tags ? JSON.generate(tags) : nil
    embed_text    = "#{summary} #{keywords.join(' ')}"

    # ベクトルを作れなければ session も残さない。作る間に rebuild が model を替えたら、作り直す。
    loop do
      embedder       = current_embedder
      embedding_blob = embedder.embed(embed_text).pack("f*")
      id = @db.transaction(:immediate) do
        next unless embedder.equal?(current_embedder)
        @db.execute(
          "INSERT INTO sessions (content, source, project, tags, content_hash, started_at, last_interaction_at, summary, keywords) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?)",
          [content, source, project, tags_json, content_hash, started_at, last_interaction_at, summary, keywords_json]
        )
        session_id = @db.last_insert_row_id
        @db.execute("INSERT INTO sessions_vec(session_id, embedding) VALUES (?, ?)", [session_id, embedding_blob])
        delete_shorter(session, content, session_id) if session
        session_id
      end
      return id if id
    end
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

  # DB のベクトルを作った model を使う。model は最初に使う時に読まれる。
  def current_embedder
    return @embedder if @embedder
    name = Embedder.model_of(@db, "sessions_vec")
    @embedders[name] ||= Embedder.new(name)
  end

  # 同じ会話の、content に丸ごと入っている保存を消す
  def delete_shorter(session, content, except)
    @db.execute("#{SAME_SESSION} AND id <> ? AND instr(?, content) > 0", [session, except, content]).each do |row|
      @db.execute("DELETE FROM sessions_vec WHERE session_id = ?", [row["id"]])
      @db.execute("DELETE FROM sessions WHERE id = ?", [row["id"]])
    end
  end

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

    @db.execute("CREATE INDEX IF NOT EXISTS ix_session ON sessions(#{SESSION_TAG}) WHERE #{IS_SESSION}")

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

    @db.execute(<<~SQL)
      CREATE VIRTUAL TABLE IF NOT EXISTS sessions_vec USING vec0(
        session_id INTEGER PRIMARY KEY,
        embedding FLOAT[#{Embedder::VECTOR_SIZE}]
      )
    SQL
    Embedder.record_model_once(@db, "sessions_vec", default: @embedder ? @embedder.name : Embedder::DEFAULT)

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
