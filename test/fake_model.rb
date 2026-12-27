require "fileutils"

# 本物と同じ入口と出口を持つ、数 KB の model を cache に置く。本物を取らずに Embedder を動かすため。
# ベクトルは、token の番号の平均 m から sin(m * k) (k = 1..768) を並べた物。
module FakeModel
  FILES = { "embeddinggemma-2" => ["model_q4.onnx", 2, "<bos>", "<eos>"], "ruri-v3-310m" => ["model_quantized.onnx", 1, "<s>", "</s>"] }.freeze

  module_function

  def install(cache)
    FILES.each do |name, (onnx, algorithm, first, last)|
      directory = File.join(cache, name)
      FileUtils.mkdir_p(directory)
      File.binwrite(File.join(directory, "tokenizer.model"), tokenizer(algorithm, first, last))
      File.binwrite(File.join(directory, onnx), model)
      FileUtils.touch(File.join(directory, "model_q4.onnx_data"))
    end
  end

  def tokenizer(algorithm, first, last)
    pieces = [["<unk>", 0.0, 2], [first, 0.0, 3], [last, 0.0, 3]]
    pieces += Array.new(256) { |byte| ["<0x#{byte.to_s(16).upcase.rjust(2, "0")}>", 0.0, 6] }
    pieces += [["▁", -1.0, 1], ["a", -2.0, 1], ["b", -3.0, 1], ["c", -4.0, 1], ["bc", -5.0, 1], ["ab", -6.0, 1], ["日", -7.0, 1], ["本", -8.0, 1], ["日本", -9.0, 1]]
    pieces.map { |piece, score, type| bytes(1, bytes(1, piece) + tag(2, 5) + [score].pack("e") + integer(3, type)) }.join + bytes(2, integer(3, algorithm))
  end

  def model
    nodes = [
      node("Cast", ["input_ids"], "ids", bytes(1, "to") + integer(3, 1) + integer(20, 2)),
      node("ReduceMean", ["ids"], "mean", bytes(1, "axes") + integer(8, 1) + integer(20, 7)),
      node("Mul", %w[mean steps], "angles"),
      node("Sin", ["angles"], "sentence_embedding")
    ]
    steps = integer(1, 1) + integer(1, 768) + integer(2, 1) + bytes(8, "steps") + bytes(9, (1..768).map(&:to_f).pack("e*"))
    inputs = [value("input_ids", 7, [nil, nil]), value("attention_mask", 7, [nil, nil])] + %w[image video audio].map { |kind| value("#{kind}_features", 1, [nil, 512]) }
    graph = nodes.map { |item| bytes(1, item) }.join + bytes(2, "fake") + bytes(5, steps) +
            inputs.map { |item| bytes(11, item) }.join + bytes(12, value("sentence_embedding", 1, [nil, 768]))
    integer(1, 8) + bytes(7, graph) + bytes(8, bytes(1, "") + integer(2, 17))
  end

  def node(operator, inputs, output, attribute = nil)
    inputs.map { |input| bytes(1, input) }.join + bytes(2, output) + bytes(4, operator) + (attribute ? bytes(5, attribute) : "".b)
  end

  def value(name, type, dimensions)
    shape = dimensions.each_with_index.map { |size, index| bytes(1, size ? integer(1, size) : bytes(2, "#{name}_#{index}")) }.join
    bytes(1, name) + bytes(2, bytes(1, integer(1, type) + bytes(2, shape)))
  end

  # protobuf の書き方
  def tag(field, type) = varint(field << 3 | type)

  def integer(field, value) = tag(field, 0) + varint(value)

  def bytes(field, value) = tag(field, 2) + varint(value.bytesize) + value.b

  def varint(value)
    output = "".b
    while value > 0x7f
      output << (value & 0x7f | 0x80).chr.b
      value >>= 7
    end
    output << value.chr.b
  end
end
