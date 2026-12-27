# SentencePiece の tokenizer.model を読み、文を token の番号に変える。
#
# Gemma (BPE) と、ruri-v3 (Unigram) の2つの形を読む。答えは tokenizers gem と同じになる。
class SentencePiece
  UNKNOWN_PENALTY = 10.0

  # added: 文の中に現れたら、分けずに1つの token にする物。
  def initialize(path, added:, first:, last:)
    @ids = {}
    @scores = []
    model_type = read(File.binread(path))
    @algorithm = { 1 => :unigram, 2 => :bpe }.fetch(model_type)
    @bytes = Array.new(256) { |byte| @ids.fetch("<0x#{byte.to_s(16).upcase.rjust(2, "0")}>") }
    @added = Regexp.union(added.sort_by { |piece| -piece.length })
    @first = @ids.fetch(first)
    @last = @ids.fetch(last)
    return unless @algorithm == :unigram
    @longest = @ids.each_key.map(&:length).max
    @unknown_score = @scores.min - UNKNOWN_PENALTY
  end

  def encode(text, limit: 8192)
    ids = []
    position = 0
    while (match = @added.match(text, position))
      ids.concat(send(@algorithm, characters(text[position...match.begin(0)])))
      ids << @ids.fetch(match[0])
      position = match.end(0)
    end
    ids.concat(send(@algorithm, characters(text[position..])))
    [@first, *ids.first(limit - 2), @last]
  end

  private

  def characters(text) = text.tr(" ", "▁").chars

  def ids_of(piece) = @ids[piece] || piece.bytes.map { |byte| @bytes[byte] }

  # 隣り合う2つのうち、つないだ物の点が一番高い所からつなぐ。
  def bpe(parts)
    following = (1..parts.size).to_a
    previous = (-1...parts.size - 1).to_a
    heap = []
    add = lambda do |left|
      right = following[left]
      next if right >= parts.size
      piece = parts[left] + parts[right]
      id = @ids[piece]
      push(heap, [-@scores[id], left, piece.length]) if id
    end
    parts.each_index { |index| add.(index) }
    until heap.empty?
      _, left, length = pop(heap)
      next unless parts[left]
      right = following[left]
      next if right >= parts.size || parts[left].length + parts[right].length != length
      parts[left] += parts[right]
      parts[right] = nil
      after = following[left] = following[right]
      previous[after] = left if after < parts.size
      add.(left)
      add.(previous[left]) if previous[left] >= 0
    end
    parts.compact.flat_map { |part| ids_of(part) }
  end

  # 点の合計が一番高い分け方を選ぶ (Viterbi)。
  def unigram(characters)
    size = characters.size
    best = Array.new(size + 1)
    from = Array.new(size + 1)
    best[0] = 0.0
    size.times do |start|
      piece = +""
      known = false
      (start + 1).upto([size, start + @longest].min) do |finish|
        piece << characters[finish - 1]
        next unless (id = @ids[piece])
        known = true if finish == start + 1
        total = best[start] + @scores[id]
        best[finish], from[finish] = total, start if best[finish].nil? || total > best[finish]
      end
      next if known
      total = best[start] + @unknown_score
      best[start + 1], from[start + 1] = total, start if best[start + 1].nil? || total > best[start + 1]
    end
    pieces = []
    finish = size
    while finish > 0
      pieces.unshift(ids_of(characters[from[finish]...finish].join))
      finish = from[finish]
    end
    pieces.flatten
  end

  def push(heap, item)
    index = heap.size
    heap << item
    while index > 0
      parent = (index - 1) / 2
      break unless (item <=> heap[parent]) < 0
      heap[index] = heap[parent]
      index = parent
    end
    heap[index] = item
  end

  def pop(heap)
    top = heap[0]
    last = heap.pop
    return top if heap.empty?
    index = 0
    while (child = index * 2 + 1) < heap.size
      child += 1 if child + 1 < heap.size && (heap[child + 1] <=> heap[child]) < 0
      break unless (heap[child] <=> last) < 0
      heap[index] = heap[child]
      index = child
    end
    heap[index] = last
    top
  end

  # ModelProto: 1 が pieces (1 文字列, 2 点, 3 種類)、2 が trainer_spec (3 が model_type)。
  def read(bytes)
    model_type = 1
    position = 0
    while position < bytes.bytesize
      key = bytes.getbyte(position)
      size, position = varint(bytes, position + 1)
      finish = position + size
      case key
      when 0x0a
        length, start = varint(bytes, position + 1)
        @ids[bytes.byteslice(start, length).force_encoding("UTF-8")] = @scores.size
        rest = start + length
        @scores << (rest < finish && bytes.getbyte(rest) == 0x15 ? bytes.byteslice(rest + 1, 4).unpack1("e") : 0.0)
      when 0x12 then model_type = trainer(bytes.byteslice(position, size))
      end
      position = finish
    end
    model_type
  end

  def trainer(bytes)
    position = 0
    while position < bytes.bytesize
      key, position = varint(bytes, position)
      value, position = varint(bytes, position) if key & 7 == 0 || key & 7 == 2
      return value if key == 0x18
      position += value if key & 7 == 2
      position += 4 if key & 7 == 5
      position += 8 if key & 7 == 1
    end
    1
  end

  def varint(bytes, position)
    value = shift = 0
    loop do
      byte = bytes.getbyte(position)
      position += 1
      value |= (byte & 0x7f) << shift
      return [value, position] if byte < 0x80
      shift += 7
    end
  end
end
