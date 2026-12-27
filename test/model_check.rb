require "json"
require "test/unit"
require_relative "../lib/embedder"

# 本物の model を取り、公式の tokenizers gem と onnxruntime を CRuby で動かした答えと比べる。
# 大きい file を取るので、いつもの test には入れない。rake test:model で動かす。
class ModelCheck < Test::Unit::TestCase
  GOLDEN = JSON.parse(File.read(File.join(__dir__, "golden_models.json"), encoding: "UTF-8")).freeze

  Embedder::MODELS.each_key do |name|
    test "#{name}: tokenの番号が公式のtokenizerと同じ" do
      embedder = Embedder.new(name)
      embedder.embed("")
      tokenizer = embedder.instance_variable_get(:@tokenizer)
      GOLDEN.fetch(name).fetch("ids").each { |text, ids| assert_equal(ids, tokenizer.encode(text), text.inspect) }
    end

    # CPU の種類で最後の桁は変わるので、向きがそろっているかを見る。
    test "#{name}: ベクトルがCRubyと同じ" do
      embedder = Embedder.new(name)
      { "document" => :embed, "query" => :embed_query }.each do |kind, method|
        GOLDEN.fetch(name).fetch(kind).each do |text, encoded|
          expected = encoded.unpack1("m0").unpack("e*")
          assert_operator(embedder.public_send(method, text).zip(expected).sum { |a, b| a * b }, :>, 0.999)
        end
      end
    end
  end
end
