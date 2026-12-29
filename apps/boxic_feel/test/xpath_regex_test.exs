defmodule Boxic.FEEL.XPathRegexTest do
  use ExUnit.Case, async: true
  alias Boxic.FEEL

  test "XML character classes work in both directions and nested subtractions preserve grouping" do
    for {input, pattern, result} <- [
          {"A:b-2", ~S|^\i\c*$|, true},
          {"1:Foo", ~S|^\i\c*$|, false},
          {"Ω", ~S|[\p{IsGreek}]|, true},
          {"Δ", ~S|\P{IsBasicLatin}|, true},
          {"🍎", ~S|\p{IsMiscellaneousSymbolsandPictographs}|, true},
          {"é", ~S|[\P{IsLatin-1Supplement}]|, false},
          {"_", ~S|\w|, false},
          {"$", ~S|\w|, true},
          {"\u00A0", ~S|\s|, false},
          {"\t", ~S|[\s]|, true},
          {"bby", "^[a-z-[aeiouy-[y]]]+$", true},
          {"bbya", "^[a-z-[aeiouy-[y]]]+$", false},
          {"a\n", "a$", false},
          {"a\n", "a[.]", false}
        ] do
      assert {:ok, ^result} = FEEL.evaluate("matches(s,p)", %{"s" => input, "p" => pattern}),
             pattern
    end
  end

  test "replacement handles escapes and the longest valid group reference" do
    for {template, expected} <- [
          {"$0", "ab"},
          {"$23", "b3"},
          {"$9", ""},
          {~S|\$1|, "$1"},
          {~S|\\|, "\\"},
          {~S|\q|, nil},
          {"$", nil}
        ] do
      assert {:ok, ^expected} = FEEL.evaluate(~s|replace("ab","(a)(b)",r)|, %{"r" => template})
    end
  end

  test "shared flags and patterns apply to split and replacement" do
    assert {:ok, "x"} = FEEL.evaluate(~s|replace("a\\rb","a.b","x","s")|)
    assert {:ok, "a"} = FEEL.evaluate(~s|replace("a","[. ]","x","x")|)
    assert {:ok, ["a", "e"]} = FEEL.evaluate(~s|split("abcde","[a-z-[aeiou]]+")|)
    assert {:ok, nil} = FEEL.evaluate(~s|matches("abc", "(?:abc)")|)
    assert {:ok, true} = FEEL.evaluate(~s|matches("abc","[ A-Z ]+","ix")|)
  end
end
