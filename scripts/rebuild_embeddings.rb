$LOAD_PATH.unshift(File.expand_path("../../lib", __FILE__))
require "json"
require "session_store"

# 全件のベクトルを、今の既定の model で作り直す。先に全部作り、1つの transaction で入れ替えるので、
# 途中で止まっても、2つの model のベクトルが混ざることは無い。
module RebuildEmbeddings
  DB_PATH = File.expand_path("../../db/claude-session.db", __FILE__).freeze

  def self.run(store: nil, embedder: nil, &on_progress)
    store ||= SessionStore.new(DB_PATH)
    embedder ||= Embedder.new
    blobs = {}
    embed = lambda do
      ids = store.db.execute("SELECT id FROM sessions ORDER BY id").map { |row| row["id"] }
      (ids - blobs.keys).each do |id|
        row = store.db.execute("SELECT summary, keywords FROM sessions WHERE id = ?", [id]).first or next
        blobs[id] = embedder.embed("#{row["summary"]} #{JSON.parse(row["keywords"] || "[]").join(" ")}").pack("f*")
        on_progress&.call("rebuilt embedding: id=#{id}")
      end
      ids
    end

    embed.call
    store.db.transaction(:immediate) do
      ids = embed.call # 作る間に増えた分
      store.db.execute("DELETE FROM sessions_vec")
      ids.each { |id| store.db.execute("INSERT INTO sessions_vec(session_id, embedding) VALUES (?, ?)", [id, blobs.fetch(id)]) }
      Embedder.record_model(store.db, embedder.name)
    end
    blobs.size
  end
end

if __FILE__ == $0
  count = RebuildEmbeddings.run { |message| warn message }
  puts "rebuilt #{count} session(s) with #{Embedder::DEFAULT}"
end
