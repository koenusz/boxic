defmodule Boxic.FEEL.Tokenizer do
  @moduledoc false
  alias Boxic.FEEL.{Duration, Error}
  alias Boxic.FEEL.DateTime, as: FeelDateTime
  alias Boxic.FEEL.Time, as: FeelTime

  # DMN 1.6 rules 28–29 and 61. U+180E is whitespace even though it also
  # falls in a name character interval.
  defguardp space(c)
            when c in 9..13 or c in 0x2000..0x200B or
                   c in [
                     32,
                     0x85,
                     0xA0,
                     0x1680,
                     0x180E,
                     0x2028,
                     0x2029,
                     0x202F,
                     0x205F,
                     0x3000,
                     0xFEFF
                   ]

  defguardp name_start(c)
            when c in [??, ?_] or c in ?a..?z or c in ?A..?Z or
                   c in 0xC0..0xD6 or c in 0xD8..0xF6 or c in 0xF8..0x2FF or c in 0x370..0x37D or
                   c in 0x37F..0x1FFF or c in 0x200C..0x200D or c in 0x2070..0x218F or
                   c in 0x2C00..0x2FEF or c in 0x3001..0xD7FF or c in 0xF900..0xFDCF or
                   c in 0xFDF0..0xFFFD or c in 0x10000..0xEFFFF

  def tokens(expression, context) when is_binary(expression) do
    if String.valid?(expression) do
      with {:ok, tokens} <- tokenize(expression, []) do
        resolved = Boxic.FEEL.Names.resolve(tokens, context)

        if Enum.any?(resolved, &match?({:qualified_name, _}, &1)),
          do: {:error, error(:invalid_syntax, "qualified name is not in scope")},
          else: {:ok, resolved}
      end
    else
      {:error, error(:invalid_syntax, "expression is not valid UTF-8")}
    end
  end

  def name_tokens(name) when is_binary(name) do
    if String.valid?(name), do: tokenize(name, []), else: :error
  end

  defp tokenize(<<>>, acc), do: {:ok, Enum.reverse(acc)}

  defp tokenize(<<"/*", rest::binary>>, acc) do
    case :binary.split(rest, "*/") do
      [_comment, remaining] -> tokenize(remaining, acc)
      _ -> {:error, error(:invalid_syntax, "unterminated block comment")}
    end
  end

  defp tokenize(<<"//", rest::binary>>, acc) do
    case :binary.split(rest, ["\n", "\r"]) do
      [_comment, remaining] -> tokenize(remaining, acc)
      [_comment] -> tokenize("", acc)
    end
  end

  defp tokenize(<<char::utf8, rest::binary>>, acc) when space(char) do
    tokenize(rest, acc)
  end

  defp tokenize(<<"\"", rest::binary>>, acc) do
    case take_string(rest, "") do
      {:ok, value, remaining} -> tokenize(remaining, [{:string, value} | acc])
      :error -> {:error, error(:invalid_syntax, "unterminated string literal")}
    end
  end

  defp tokenize(<<"@\"", rest::binary>>, acc) do
    case take_string(rest, "") do
      {:ok, value, remaining} ->
        case parse_at_literal(value) do
          {:ok, temporal} -> tokenize(remaining, [{:literal, temporal} | acc])
          _invalid -> {:error, error(:invalid_syntax, "invalid at-literal")}
        end

      :error ->
        {:error, error(:invalid_syntax, "unterminated at-literal")}
    end
  end

  defp tokenize(<<"...", rest::binary>>, acc), do: tokenize(rest, [:descendant | acc])
  defp tokenize(<<"..", rest::binary>>, acc), do: tokenize(rest, [:range_dots | acc])

  defp tokenize(<<".", digit::utf8, _rest::binary>> = input, acc)
       when digit >= ?0 and digit <= ?9 do
    tokenize_number(input, acc)
  end

  defp tokenize(<<".", rest::binary>>, acc), do: tokenize(rest, [:dot | acc])
  defp tokenize(<<"(", rest::binary>>, acc), do: tokenize(rest, [:lparen | acc])
  defp tokenize(<<")", rest::binary>>, acc), do: tokenize(rest, [:rparen | acc])
  defp tokenize(<<"[", rest::binary>>, acc), do: tokenize(rest, [:lbracket | acc])
  defp tokenize(<<"]", rest::binary>>, acc), do: tokenize(rest, [:rbracket | acc])
  defp tokenize(<<"{", rest::binary>>, acc), do: tokenize(rest, [:lbrace | acc])
  defp tokenize(<<"}", rest::binary>>, acc), do: tokenize(rest, [:rbrace | acc])
  defp tokenize(<<",", rest::binary>>, acc), do: tokenize(rest, [:comma | acc])
  defp tokenize(<<":", rest::binary>>, acc), do: tokenize(rest, [:colon | acc])
  defp tokenize(<<"+", rest::binary>>, acc), do: tokenize(rest, [:plus | acc])
  defp tokenize(<<"-", rest::binary>>, acc), do: tokenize(rest, [:minus | acc])
  defp tokenize(<<"**", rest::binary>>, acc), do: tokenize(rest, [:pow | acc])
  defp tokenize(<<"*", rest::binary>>, acc), do: tokenize(rest, [:mul | acc])
  defp tokenize(<<"/", rest::binary>>, acc), do: tokenize(rest, [:div | acc])
  defp tokenize(<<">=", rest::binary>>, acc), do: tokenize(rest, [:gte | acc])
  defp tokenize(<<"<=", rest::binary>>, acc), do: tokenize(rest, [:lte | acc])
  defp tokenize(<<"!=", rest::binary>>, acc), do: tokenize(rest, [:neq | acc])
  defp tokenize(<<">", rest::binary>>, acc), do: tokenize(rest, [:gt | acc])
  defp tokenize(<<"<", rest::binary>>, acc), do: tokenize(rest, [:lt | acc])
  # ASCII apostrophes occur in legacy models such as TCK 0088.
  defp tokenize(<<"'", rest::binary>>, acc), do: tokenize(rest, [:ascii_apostrophe | acc])
  defp tokenize(<<"’", rest::binary>>, acc), do: tokenize(rest, [:apostrophe | acc])
  defp tokenize(<<"=", rest::binary>>, acc), do: tokenize(rest, [:eq | acc])

  defp tokenize(<<char::utf8, _rest::binary>> = input, acc)
       when char in [?0, ?1, ?2, ?3, ?4, ?5, ?6, ?7, ?8, ?9] do
    tokenize_number(input, acc)
  end

  defp tokenize(<<char::utf8, _rest::binary>> = input, acc)
       when name_start(char) do
    {word, remaining} = take_while(input, &identifier_char?/1)

    # §10.3.3.3.3. Only a scoped XML-style name may absorb this token.
    # A dollar sign remains illegal in ordinary FEEL identifiers.
    case remaining do
      <<"$", c::utf8, _::binary>> when name_start(c) and c != ?? ->
        <<"$", suffix::binary>> = remaining
        {local, tail} = take_while(suffix, &identifier_char?/1)
        tokenize(tail, [{:qualified_name, word <> "$" <> local} | acc])

      _ ->
        tokenize(remaining, [word_token(word) | acc])
    end
  end

  defp tokenize(_input, _acc), do: {:error, error(:invalid_syntax, "invalid token")}

  defp word_token(word) do
    case word do
      "true" -> {:boolean, true}
      "false" -> {:boolean, false}
      "null" -> {:null, nil}
      "and" -> :and
      "or" -> :or
      "not" -> :not
      "for" -> :for
      "in" -> :in
      "between" -> :between
      "instance" -> :instance
      "of" -> :of
      "return" -> :return
      "some" -> :some
      "every" -> :every
      "satisfies" -> :satisfies
      "function" -> :function
      "if" -> :if
      "then" -> :then
      "else" -> :else
      _ -> {:identifier, word}
    end
  end

  defp parse_at_literal(value) do
    cond do
      String.starts_with?(value, "P") or String.starts_with?(value, "-P") ->
        Duration.parse_iso8601(value)

      Regex.match?(~r/^-?\d{4,9}-\d{2}-\d{2}T/, value) ->
        FeelDateTime.parse(value)

      String.contains?(value, ":") ->
        FeelTime.parse(value)

      true ->
        parse_at_date(value)
    end
  end

  defp parse_at_date(value) do
    case Regex.run(~r/^(-?(?:\d{4}|[1-9]\d{4,8}))-(\d{2})-(\d{2})$/, value,
           capture: :all_but_first
         ) do
      [year, month, day] ->
        case Date.new(String.to_integer(year), String.to_integer(month), String.to_integer(day)) do
          {:ok, date} -> {:ok, date}
          {:error, _reason} -> :error
        end

      _ ->
        :error
    end
  end

  defp identifier_char?(char) do
    not space(char) and
      (name_start(char) or char in ?0..?9 or char in 0x300..0x36F or
         char in [0xB7, 0x203F, 0x2040])
  end

  defp take_string(<<char, _::binary>>, _acc) when char in 10..13, do: :error
  defp take_string(<<"\\'", rest::binary>>, acc), do: take_string(rest, acc <> "'")
  defp take_string(<<"\"", rest::binary>>, acc), do: {:ok, acc, rest}

  defp take_string(<<"\\\"", rest::binary>>, acc), do: take_string(rest, acc <> "\"")
  defp take_string(<<"\\\\", rest::binary>>, acc), do: take_string(rest, acc <> "\\")
  defp take_string(<<"\\n", rest::binary>>, acc), do: take_string(rest, acc <> "\n")
  defp take_string(<<"\\r", rest::binary>>, acc), do: take_string(rest, acc <> "\r")
  defp take_string(<<"\\t", rest::binary>>, acc), do: take_string(rest, acc <> "\t")

  defp take_string(<<"\\u", hex::binary-size(4), rest::binary>>, acc) do
    with {:ok, codepoint} <- parse_hex(hex) do
      case {codepoint, rest} do
        {high, <<"\\u", low_hex::binary-size(4), remaining::binary>>}
        when high in 0xD800..0xDBFF ->
          with {:ok, low} when low in 0xDC00..0xDFFF <- parse_hex(low_hex) do
            combined = 0x10000 + (high - 0xD800) * 0x400 + low - 0xDC00
            take_string(remaining, acc <> <<combined::utf8>>)
          else
            _ -> :error
          end

        {value, _} when value in 0xD800..0xDFFF ->
          :error

        {value, _} ->
          take_string(rest, acc <> <<value::utf8>>)
      end
    end
  end

  defp take_string(<<"\\U", hex::binary-size(6), rest::binary>>, acc) do
    case parse_hex(hex) do
      {:ok, codepoint} when codepoint <= 0x10FFFF and codepoint not in 0xD800..0xDFFF ->
        take_string(rest, acc <> <<codepoint::utf8>>)

      _ ->
        :error
    end
  end

  defp take_string(<<"\\", char::utf8, rest::binary>>, acc),
    do: take_string(rest, acc <> "\\" <> <<char::utf8>>)

  defp take_string(<<char::utf8, rest::binary>>, acc),
    do: take_string(rest, acc <> <<char::utf8>>)

  defp take_string(<<>>, _acc), do: :error

  # Only hexadecimal digits: Integer.parse/2 would also accept a sign.
  defp parse_hex(hex) do
    if Regex.match?(~r/\A[0-9a-fA-F]+\z/, hex),
      do: {:ok, String.to_integer(hex, 16)},
      else: :error
  end

  defp take_while(binary, predicate), do: take_while(binary, predicate, "")

  defp take_number(binary) do
    case Regex.run(~r/^(?:\d+(?:\.\d+)?|\.\d+)(?:[eE][+-]?\d+)?/, binary) do
      [number] ->
        rest = binary_part(binary, byte_size(number), byte_size(binary) - byte_size(number))
        {number, rest}

      _ ->
        {"0", binary}
    end
  end

  defp take_while(<<char::utf8, rest::binary>>, predicate, acc) do
    if predicate.(char) do
      take_while(rest, predicate, acc <> <<char::utf8>>)
    else
      {acc, <<char::utf8, rest::binary>>}
    end
  end

  defp take_while(<<>>, _predicate, acc), do: {acc, ""}

  defp tokenize_number(input, acc) do
    {number, remaining} = take_number(input)

    case Boxic.FEEL.Numeric.parse(number) do
      {:ok, value} ->
        tokenize(remaining, [{:number, value} | acc])

      _ ->
        {:error, error(:invalid_syntax, "numeric literal out of range: #{preview(number)}")}
    end
  end

  defp preview(text) when byte_size(text) > 40, do: binary_part(text, 0, 40) <> "..."
  defp preview(text), do: text

  defp error(code, message), do: %Error{code: code, message: message}
end
