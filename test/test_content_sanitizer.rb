require_relative "test_helper"
require_relative "../lib/content_sanitizer"

class TestContentSanitizer < Test::Unit::TestCase
  BASE64 = "iVBORw0KGgo" + ("A" * 300) + "=="

  test "画像の base64 データを固定文字列に置き換える" do
    content = [{ "type" => "image", "source" => { "type" => "base64", "media_type" => "image/png", "data" => BASE64 } }].to_s
    result = ContentSanitizer.sanitize(content)
    assert_not_include result, BASE64
    assert_include result, %("data" => "#{ContentSanitizer::OMITTED}")
    assert_include result, %("media_type" => "image/png")
  end

  test "thinking の signature を空にする" do
    content = [{ "type" => "thinking", "thinking" => "考え中", "signature" => "EqQBCkgIBhABGAIiQ" + ("x" * 500) }].to_s
    result = ContentSanitizer.sanitize(content)
    assert_include result, %("signature" => "")
    assert_include result, "考え中"
  end

  test "短い data は base64 でも残す" do
    content = [{ "data" => "abcd" }].to_s
    assert_equal content, ContentSanitizer.sanitize(content)
  end

  test "置き換え済みの content は変わらない" do
    content = [{ "data" => BASE64, "signature" => "sig" * 100 }].to_s
    once = ContentSanitizer.sanitize(content)
    assert_equal once, ContentSanitizer.sanitize(once)
  end
end
