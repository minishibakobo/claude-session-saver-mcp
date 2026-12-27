require_relative "test_helper"
require_relative "../lib/keyword_extractor"

class TestKeywordExtractor < Test::Unit::TestCase
  test "summarize truncates to 200 chars" do
    long_text = "a" * 300
    assert_equal 200, KeywordExtractor.summarize(long_text).length
  end

  test "summarize returns short text as-is" do
    assert_equal "hello", KeywordExtractor.summarize("hello")
  end

  test "extract returns keywords from English text" do
    text = "Ruby programming Ruby language Ruby gems"
    keywords = KeywordExtractor.extract(text)
    assert_include keywords, "Ruby"
  end

  test "extract returns keywords from Japanese text" do
    text = "セッション履歴を保存するセッション管理"
    keywords = KeywordExtractor.extract(text)
    assert_not_empty keywords
  end

  test "extract returns at most 6 keywords" do
    text = "alpha bravo charlie delta echo foxtrot golf hotel india"
    keywords = KeywordExtractor.extract(text)
    assert_operator keywords.length, :<=, 6
  end

  def test_words_of_the_same_count_keep_their_order
    assert_equal %w[zeta alpha mid beta], KeywordExtractor.extract("zeta alpha mid beta")
    assert_equal %w[beta zeta alpha], KeywordExtractor.extract("zeta beta alpha beta")
  end
end
