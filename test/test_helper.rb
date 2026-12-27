require "test/unit"
require "sqlite3"
require "sqlite_vec"
require_relative "../lib/embedder"

class StubEmbedder
  VECTOR_SIZE = Embedder::VECTOR_SIZE

  def name = "stub"

  def embed_query(text) = embed(text)

  def embed(text)
    seed = text.each_char.each_with_index.sum { |c, i| c.ord * (i + 1) }
    Array.new(VECTOR_SIZE) { |i| Math.sin(seed + i) }
  end
end
