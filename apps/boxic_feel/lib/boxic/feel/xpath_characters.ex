defmodule Boxic.FEEL.XPathCharacters do
  @moduledoc false

  # XML 1.0 §2.3 productions 4 and 4a. Build complements explicitly so
  # escapes work inside a character class as well as standalone.
  @name_start [
    {?:, ?:},
    {?A, ?Z},
    {?_, ?_},
    {?a, ?z},
    {0xC0, 0xD6},
    {0xD8, 0xF6},
    {0xF8, 0x2FF},
    {0x370, 0x37D},
    {0x37F, 0x1FFF},
    {0x200C, 0x200D},
    {0x2070, 0x218F},
    {0x2C00, 0x2FEF},
    {0x3001, 0xD7FF},
    {0xF900, 0xFDCF},
    {0xFDF0, 0xFFFD},
    {0x10000, 0xEFFFF}
  ]
  @name_char Enum.sort(
               @name_start ++ [{?-, ?.}, {?0, ?9}, {0xB7, 0xB7}, {0x300, 0x36F}, {0x203F, 0x2040}]
             )
  @space [{9, 10}, {13, 13}, {32, 32}]

  @block_path Path.join(__DIR__, "unicode/Blocks.txt")
  @external_resource @block_path
  @blocks (for line <- File.stream!(@block_path),
               [_, first, last, name] <- [Regex.run(~r/^([0-9A-F]+)\.\.([0-9A-F]+); (.+)$/, line)],
               into: %{} do
             {String.replace(name, " ", ""),
              [{String.to_integer(first, 16), String.to_integer(last, 16)}]}
           end)
  @aliases %{
    "Greek" => "GreekandCoptic",
    "CombiningMarksforSymbols" => "CombiningDiacriticalMarksforSymbols",
    "PrivateUse" => "PrivateUseArea"
  }

  def block(name, negative) do
    case Map.fetch(@blocks, Map.get(@aliases, name, name)) do
      {:ok, ranges} -> {:ok, render(ranges, negative)}
      :error -> :error
    end
  end

  def shorthand(c) when c in [?s, ?S], do: render(@space, c == ?S)
  def shorthand(c) when c in [?i, ?I], do: render(@name_start, c == ?I)
  def shorthand(c) when c in [?c, ?C], do: render(@name_char, c == ?C)
  def shorthand(?w), do: "\\p{L}\\p{M}\\p{N}\\p{S}"
  def shorthand(?W), do: "\\p{P}\\p{Z}\\p{C}"
  def shorthand(?d), do: "\\p{Nd}"
  def shorthand(?D), do: "\\P{Nd}"

  defp render(ranges, true) do
    {gaps, _} =
      Enum.map_reduce(ranges ++ [{0x110000, 0x110000}], 0, fn {first, last}, start ->
        {{start, first - 1}, last + 1}
      end)

    render(gaps, false)
  end

  defp render(ranges, false) do
    for {first, last} <- ranges, first <= last, into: "" do
      "\\x{" <> Integer.to_string(first, 16) <> "}-\\x{" <> Integer.to_string(last, 16) <> "}"
    end
  end
end
