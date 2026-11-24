# content は message 配列を to_s した文字列なので、構造ではなく文字列のパターンで置き換える。
# 既存 DB の行も同じ関数で置き換えられ、hash の計算元が一致する。
module ContentSanitizer
  OMITTED = "[base64 omitted]"
  BASE64_DATA = /"data" => "[A-Za-z0-9+\/=]{200,}"/
  SIGNATURE = /"signature" => "[^"]+"/

  def self.sanitize(content)
    content
      .gsub(BASE64_DATA, %("data" => "#{OMITTED}"))
      .gsub(SIGNATURE, %("signature" => ""))
  end
end
