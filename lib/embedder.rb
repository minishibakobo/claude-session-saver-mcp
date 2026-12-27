require "digest"
require "fileutils"
require "net/http"
require "onnxruntime"
require_relative "sentence_piece"

# 文を 768 次元のベクトルに変える。model は最初に使う時に読み、file が無ければ取ってくる。
#
# ベクトルは同じ model どうしでしか比べられない。どの model で作った DB かは、DB の embedding_model に
# 記録する。記録の無い DB は、この記録を始める前の ruri-v3 で作った物。
class Embedder
  VECTOR_SIZE = 768
  DEFAULT = "embeddinggemma-2".freeze
  LEGACY = "ruri-v3-310m".freeze
  CACHE = File.join(ENV["XDG_CACHE_HOME"] || File.expand_path("~/.cache"), "picoruby-mcp-server", "models").freeze

  # files: 置く名前 => [Hugging Face の repo, commit, path, sha256]
  MODELS = {
    # Google の公式の model。tokenizer は公式の repo から、ONNX の形は onnx-community の変換を使う。
    "embeddinggemma-2" => {
      files: {
        "tokenizer.model" => ["google/embeddinggemma-2", "f9972ac22e696a105c482202646979e33e4b5a1e", "tokenizer.model", "e594c8a90eb08d8bda498ff4747977dc827ae0c3c56b5c0d41a605a22d02ef03"],
        "model_q4.onnx" => ["onnx-community/embeddinggemma-2-ONNX", "daa72c51243991dfcaf9f9137d2c573d8f7790c0", "onnx/model_q4.onnx", "f9eeba97acddf139b8ee2ddf04bc30dceafa88de93fadf74d7644e0d61a477a9"],
        "model_q4.onnx_data" => ["onnx-community/embeddinggemma-2-ONNX", "daa72c51243991dfcaf9f9137d2c573d8f7790c0", "onnx/model_q4.onnx_data", "c3975f2d1ab7a1878ae31a7d7a9b7804a827aff3800b60dfceafce21cac3df49"]
      },
      onnx: "model_q4.onnx",
      first: "<bos>", last: "<eos>",
      added: %w[<pad> <eos> <bos> <unk> <mask> <|tool> <tool|> <|tool_call> <tool_call|> <|tool_response> <tool_response|> <|"|> <|think|> <|channel> <channel|> <|turn> <turn|> <|image> <|audio> <|image|> <|audio|> <image|> <audio|> <|video|>],
      document: "title: none | text: ", query: "task: search result | query: ",
      # 文だけを渡す時も、画像・動画・音声の入力を空で渡す。
      empty: { "image_features" => 512, "video_features" => 512, "audio_features" => 512 }
    },
    "ruri-v3-310m" => {
      files: {
        "tokenizer.model" => ["mochiya98/ruri-v3-310m-onnx", "9dbfaec8258d50d6b3448313a17792df0f99b485", "tokenizer.model", "008293028e1a9d9a1038d9b63d989a2319797dfeaa03f171093a57b33a3a8277"],
        "model_quantized.onnx" => ["mochiya98/ruri-v3-310m-onnx", "9dbfaec8258d50d6b3448313a17792df0f99b485", "onnx/model_quantized.onnx", "b2b5af9b01ce0d5acdbb50d6d430fbe5266bb8d8c8f050ee1673d346e0a31380"]
      },
      onnx: "model_quantized.onnx",
      first: "<s>", last: "</s>",
      added: %w[<unk> <s> </s> <pad> <sep> <mask> <cls> <|system|> <|assistant|> <|user|> <|available_tools|> <|tool_calls|> <|tool_results|> <|code|> <|file|> <|prefix|> <|suffix|> <|middle|>],
      document: "", query: "",
      empty: {}
    }
  }.freeze

  # 同じ model を2度読まないよう、名前ごとに1つを使い回す。
  def self.for(name) = (@loaded ||= {})[name] ||= new(name)

  # この DB のベクトルを作った model。まだベクトルの無い DB は nil。
  def self.model_of(db, vector_table)
    recorded = db.get_first_value("SELECT name FROM embedding_model") if table?(db, "embedding_model")
    recorded || (LEGACY if table?(db, vector_table) && db.get_first_value("SELECT 1 FROM #{vector_table} LIMIT 1"))
  end

  # 書き込む側が DB を開く時に呼ぶ。記録の無い DB に、今のベクトルの model か default を記録する。
  def self.record_model_once(db, vector_table, default: DEFAULT)
    record_model(db, model_of(db, vector_table) || default) unless table?(db, "embedding_model")
  end

  def self.record_model(db, name)
    db.execute("CREATE TABLE IF NOT EXISTS embedding_model (name TEXT NOT NULL)")
    db.execute("DELETE FROM embedding_model")
    db.execute("INSERT INTO embedding_model (name) VALUES (?)", [name])
  end

  def self.table?(db, name) = !db.get_first_value("SELECT 1 FROM sqlite_master WHERE name = ?", [name]).nil?
  private_class_method :table?

  attr_reader :name

  def initialize(name = DEFAULT, cache: CACHE)
    @name = name
    @model = MODELS.fetch(name) { raise ArgumentError, "unknown embedding model: #{name}" }
    @directory = File.join(cache, name)
  end

  # 保存する文のベクトル。
  def embed(text) = run(@model[:document] + text)

  # 探す文のベクトル。
  def embed_query(text) = run(@model[:query] + text)

  # model の file をそろえる。
  def fetch
    FileUtils.mkdir_p(@directory)
    @model[:files].each do |name, (repository, commit, path, digest)|
      file = File.join(@directory, name)
      download("https://huggingface.co/#{repository}/resolve/#{commit}/#{path}", file, digest) unless File.exist?(file)
    end
  end

  private

  def run(text)
    load_model unless @session
    ids = @tokenizer.encode(text)
    inputs = @empty.merge("input_ids" => [ids], "attention_mask" => [[1] * ids.size])
    vector = @session.run(["sentence_embedding"], inputs)[0][0]
    norm = Math.sqrt(vector.sum { |value| value * value })
    vector.map { |value| value / norm }
  end

  def load_model
    fetch
    @tokenizer = SentencePiece.new(File.join(@directory, "tokenizer.model"), added: @model[:added], first: @model[:first], last: @model[:last])
    @empty = @model[:empty].transform_values { |size| OnnxRuntime::OrtValue.from_shape_and_type([0, size], :float) }
    @session = OnnxRuntime::InferenceSession.new(File.join(@directory, @model[:onnx]))
  end

  # 途中で止まった物や中身の違う物を使わないよう、確かめてから名前を付ける。
  def download(url, file, digest)
    temporary = "#{file}.#{Process.pid}"
    warn "downloading #{url}"
    sha256 = Digest::SHA256.new
    File.open(temporary, "wb") do |output|
      get(URI(url)) do |chunk|
        sha256 << chunk
        output.write(chunk)
      end
    end
    raise "#{url} is not the expected file (sha256 #{sha256.hexdigest})" unless sha256.hexdigest == digest
    File.rename(temporary, file)
  ensure
    FileUtils.rm_f(temporary)
  end

  def get(uri, redirects = 5, &block)
    raise "too many redirects" if redirects.zero?
    Net::HTTP.start(uri.host, uri.port, use_ssl: uri.scheme == "https") do |http|
      http.request(Net::HTTP::Get.new(uri)) do |response|
        case response
        when Net::HTTPSuccess then return response.read_body(&block)
        when Net::HTTPRedirection then uri = URI.join(uri.to_s, response["location"])
        else raise "#{uri.host} returned HTTP #{response.code}"
        end
      end
    end
    get(uri, redirects - 1, &block)
  end
end
