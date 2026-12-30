require "test_helper"

class NFDTest < TestCase
  test "gives the same result as Ruby does" do
    characters = [*0x80..0xD7FF, *0xE000..0x10FFFF].pack("U*").chars
    assert_equal [], characters.reject { |c| ZipKit::NFD.call(c) == c.unicode_normalize(:nfd) }

    # Older Rubies do not sort the marks these consist of
    unsorted_by_ruby = ["\u0344", "\u0F73", "\u0F75", "\u0F81"]
    assert_equal "a\u0F71\u0F74\u0301", ZipKit::NFD.call("a\u0301\u0F75")

    random = Random.new(42)
    interesting = (characters - unsorted_by_ruby).select { |c| c != c.unicode_normalize(:nfd) || c.match?(/\p{M}/) } + ["a", "e", "/"]
    2000.times do
      string = Array.new(8) { interesting.sample(random: random) }.join
      assert_equal string.unicode_normalize(:nfd), ZipKit::NFD.call(string), string.dump
    end
  end
end
