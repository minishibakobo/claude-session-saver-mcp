require "test/unit"
require "digest"
require "socket"
require "sqlite3"
require "sqlite_vec"
require "tmpdir"
require_relative "../lib/embedder"
require_relative "fake_model"

# 本物の model との比較は model_check.rb (rake test:model)。
class TestEmbedder < Test::Unit::TestCase
  def setup
    @cache = Dir.mktmpdir
    FakeModel.install(@cache)
    @embedder = Embedder.new(cache: @cache)
  end

  def teardown
    FileUtils.remove_entry(@cache)
  end

  def test_embed_returns_float_array
    result = @embedder.embed("テスト文章です")
    assert_instance_of Array, result
    assert_equal Embedder::VECTOR_SIZE, result.size
    assert result.all? { |v| v.is_a?(Float) }, "全要素が Float であること"
  end

  def test_embed_different_texts_give_different_vectors
    v1 = @embedder.embed("りんご")
    v2 = @embedder.embed("コンピュータサイエンス")
    assert v1 != v2, "異なるテキストは異なるベクトルになること"
  end

  def test_vector_is_normalized
    v = @embedder.embed("正規化テスト")
    norm = Math.sqrt(v.sum { |x| x * x })
    assert_in_delta 1.0, norm, 1e-6
  end

  def test_gemma_tells_documents_from_queries_and_ruri_does_not
    assert_not_equal @embedder.embed("a"), @embedder.embed_query("a")
    ruri = Embedder.new(Embedder::LEGACY, cache: @cache)
    assert_equal ruri.embed("a"), ruri.embed_query("a")
  end

  def test_unknown_model_is_refused
    assert_raise(ArgumentError) { Embedder.new("something") }
  end

  def test_model_is_not_loaded_before_the_first_use
    empty = File.join(@cache, "empty")
    Embedder.new(cache: empty)
    assert_false File.exist?(empty)
  end

  # 1行の HTTP server。body を返し、受けた path を覚える。
  def serve(body, status: "200 OK")
    server = TCPServer.new("127.0.0.1", 0)
    thread = Thread.new do
      client = server.accept
      nil until client.gets.to_s.chomp.empty?
      client.write("HTTP/1.1 #{status}\r\nContent-Length: #{body.bytesize}\r\nConnection: close\r\n\r\n", body)
      client.close
    end
    yield "http://127.0.0.1:#{server.addr[1]}/file"
  ensure
    thread&.kill
    server&.close
  end

  def download(url, digest)
    file = File.join(@cache, "downloaded")
    @embedder.send(:download, url, file, digest)
  ensure
    @left = Dir.children(@cache).grep(/downloaded/)
  end

  def test_download_keeps_the_expected_file
    body = "model" * 50_000
    serve(body) { |url| download(url, Digest::SHA256.hexdigest(body)) }
    assert_equal ["downloaded"], @left
    assert_equal body, File.binread(File.join(@cache, "downloaded"))
  end

  def test_download_refuses_another_file
    assert_raise(RuntimeError) { serve("other") { |url| download(url, Digest::SHA256.hexdigest("model")) } }
    assert_equal [], @left
  end

  def test_download_refuses_an_error_page
    assert_raise(RuntimeError) { serve("not found", status: "404 Not Found") { |url| download(url, Digest::SHA256.hexdigest("not found")) } }
    assert_equal [], @left
  end

  def open_db
    db = SQLite3::Database.new(":memory:")
    db.enable_load_extension(true)
    SqliteVec.load(db)
    db.execute("CREATE VIRTUAL TABLE v USING vec0(id INTEGER PRIMARY KEY, embedding FLOAT[2])")
    yield db
  ensure
    db&.close
  end

  def test_model_of_a_new_an_old_and_a_recorded_db
    open_db do |db|
      assert_nil Embedder.model_of(db, "v")
      db.execute("INSERT INTO v(id, embedding) VALUES (1, ?)", [[1.0, 2.0].pack("f*")])
      assert_equal Embedder::LEGACY, Embedder.model_of(db, "v")
      Embedder.record_model_once(db, "v")
      db.execute("DELETE FROM v")
      assert_equal Embedder::LEGACY, Embedder.model_of(db, "v")
      Embedder.record_model(db, Embedder::DEFAULT)
      Embedder.record_model_once(db, "v", default: "other")
      assert_equal Embedder::DEFAULT, Embedder.model_of(db, "v")
      db.results_as_hash = true
      assert_equal Embedder::DEFAULT, Embedder.model_of(db, "v")
    end
  end
end
