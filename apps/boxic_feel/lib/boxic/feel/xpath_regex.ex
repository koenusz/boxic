defmodule Boxic.FEEL.XPathRegex do
  @moduledoc false
  alias Boxic.FEEL.XPathCharacters

  # Table 75 refers all three functions to XPath 2.0 F&O §7.6. Translate
  # before compiling so PCRE-only options cannot change the language.
  def matches(input, pattern, flags) do
    with {:ok, regex, _} <- compile(pattern, flags), do: {:ok, Regex.match?(regex, input)}
  end

  def split(input, pattern) do
    with {:ok, regex, _} <- compile(pattern, ""),
         :ok <- nonempty(regex) do
      {:ok, Regex.split(regex, input, trim: false)}
    end
  end

  def replace(input, pattern, replacement, flags) do
    with {:ok, regex, groups} <- compile(pattern, flags),
         :ok <- nonempty(regex),
         {:ok, template} <- template(replacement, groups, []) do
      {:ok, Regex.replace(regex, input, template)}
    end
  end

  defp nonempty(regex) do
    if Regex.match?(regex, ""), do: error("pattern matches empty text"), else: :ok
  end

  defp compile(pattern, flags) do
    if Regex.match?(~r/\A[smix]*\z/, flags) do
      options =
        flags |> String.replace("x", "") |> String.codepoints() |> Enum.uniq() |> Enum.join()

      mode = %{
        open: [],
        dotall: String.contains?(flags, "s"),
        multiline: String.contains?(flags, "m")
      }

      pattern = if String.contains?(flags, "x"), do: compact(pattern, 0, []), else: pattern

      with {:ok, source, groups} <- translate(pattern, mode, [], 0),
           {:ok, regex} <- Regex.compile(source, options <> "u") do
        {:ok, regex, groups}
      else
        _ -> error("invalid regular expression")
      end
    else
      error("invalid regular expression flags")
    end
  end

  # XPath x strips XML whitespace outside brackets. Do this before
  # recognizing escapes and quantifiers, without enabling PCRE comments.
  defp compact("", _, out), do: join(out)
  defp compact(<<c, tail::binary>>, 0, out) when c in [9, 10, 13, 32], do: compact(tail, 0, out)

  defp compact(<<"\\", c, tail::binary>>, depth, out) when c not in [9, 10, 13, 32],
    do: compact(tail, depth, [c, ?\\ | out])

  defp compact(<<"[", tail::binary>>, depth, out), do: compact(tail, depth + 1, [?[ | out])

  defp compact(<<"]", tail::binary>>, depth, out),
    do: compact(tail, max(0, depth - 1), [?] | out])

  defp compact(<<c, tail::binary>>, depth, out), do: compact(tail, depth, [c | out])

  defp translate("", _, acc, groups), do: {:ok, join(acc), groups}
  defp translate(<<"(?", _::binary>>, _, _, _), do: :error
  defp translate(<<"(*", _::binary>>, _, _, _), do: :error
  defp translate(<<q, "+", _::binary>>, _, _, _) when q in ~c"*+?}", do: :error

  defp translate(<<c, _::binary>>, _, _, _) when c in [?], ?}], do: :error

  defp translate(<<"{", rest::binary>>, mode, acc, groups) do
    with [quantity, tail] <- :binary.split(rest, "}"),
         true <- Regex.match?(~r/\A[0-9]+(?:,[0-9]*)?\z/, quantity),
         false <- String.starts_with?(tail, "+") do
      translate(tail, mode, [["{", quantity, "}"] | acc], groups)
    else
      _ -> :error
    end
  end

  defp translate(<<"(", tail::binary>>, mode, acc, groups),
    do: translate(tail, %{mode | open: [groups + 1 | mode.open]}, [?( | acc], groups + 1)

  defp translate(<<")", tail::binary>>, %{open: [_ | stack]} = mode, acc, groups),
    do: translate(tail, %{mode | open: stack}, [?) | acc], groups)

  defp translate(<<"[", rest::binary>>, mode, acc, groups) do
    with {:ok, expression, tail} <- character_class(rest, []) do
      translate(tail, mode, [expression | acc], groups)
    end
  end

  defp translate(<<"\\", rest::binary>>, mode, acc, groups) do
    with {:ok, token, tail} <- escape(rest, mode, groups) do
      translate(tail, mode, [outside(token) | acc], groups)
    end
  end

  defp translate(<<c, rest::binary>>, mode, acc, groups) do
    case c do
      ?. when not mode.dotall -> translate(rest, mode, ["[^\\r\\n]" | acc], groups)
      ?$ when not mode.multiline -> translate(rest, mode, ["\\z" | acc], groups)
      _ -> translate(rest, mode, [c | acc], groups)
    end
  end

  defp outside({:class, text}), do: ["[", text, "]"]
  defp outside(text), do: text
  defp inside({:class, text}), do: text
  defp inside(text), do: text

  defp escape(<<c, rest::binary>>, _, _) when c in ~c"sSiIcCwWdD",
    do: {:ok, {:class, XPathCharacters.shorthand(c)}, rest}

  defp escape(<<c, "{", rest::binary>>, _, _) when c in ~c"pP" do
    case :binary.split(rest, "}") do
      [property, tail] ->
        property_token(c, property, tail)

      _ ->
        :error
    end
  end

  defp escape(<<c, rest::binary>>, mode, groups) when c in ?1..?9 and c - ?0 <= groups do
    {index, tail} = capture(c - ?0, rest, groups)
    # A missing capture matches empty text. An unfinished group is an error.
    if index in mode.open do
      :error
    else
      n = Integer.to_string(index)
      {:ok, ["(?(", n, ")\\g{", n, "}|)"], tail}
    end
  end

  defp escape(<<c, rest::binary>>, _, _) when c in ~c"nrt\\|.-^?*+{}()[]$",
    do: {:ok, [?\\, c], rest}

  defp escape(_, _, _), do: :error

  defp property_token(c, "Is" <> name, tail) do
    with {:ok, range} <- XPathCharacters.block(name, c == ?P), do: {:ok, {:class, range}, tail}
  end

  defp property_token(c, name, tail) do
    if Regex.match?(~r/\A[LMNPSZC][a-z]?\z/, name),
      do: {:ok, ["\\", c, "{", name, "}"], tail},
      else: :error
  end

  # A subtraction consumes one character of the base class only if the
  # subtracted set does not match at the same position. Keep it one atom.
  defp character_class(<<"-[", rest::binary>>, [_ | _] = acc) do
    with {:ok, excluded, <<"]", tail::binary>>} <- character_class(rest, []) do
      {:ok, ["(?:(?!", excluded, ")[", join_class(acc), "])"], tail}
    else
      _ -> :error
    end
  end

  defp character_class(<<"]", _::binary>>, [?^]), do: :error

  defp character_class(<<"]", rest::binary>>, [_ | _] = acc),
    do: {:ok, ["[", join_class(acc), "]"], rest}

  defp character_class(<<"\\", rest::binary>>, acc) do
    with {:ok, token, tail} <- escape(rest, %{}, 0) do
      character_class(tail, [inside(token) | acc])
    end
  end

  # XML Schema Part 2 §F.1 permits a literal hyphen only first or last.
  defp character_class(<<"-", rest::binary>>, acc) when acc in [[], [?^]],
    do: character_class(rest, [:dash | acc])

  defp character_class(<<"-]", rest::binary>>, acc),
    do: character_class(<<"]", rest::binary>>, [:dash | acc])

  defp character_class(<<"-", _::binary>>, [:dash | _]), do: :error
  defp character_class(<<"-", _::binary>>, [{:range_end, _} | _]), do: :error

  defp character_class(<<"-\\", rest::binary>>, acc) do
    with {:ok, token, tail} when is_list(token) <- escape(rest, %{}, 0) do
      character_class(tail, [{:range_end, token}, ?- | acc])
    else
      _ -> :error
    end
  end

  defp character_class(<<"-", c::utf8, tail::binary>>, acc) when c != ?-,
    do: character_class(tail, [{:range_end, <<c::utf8>>}, ?- | acc])

  defp character_class(<<"-", _::binary>>, _), do: :error

  defp character_class(<<c, rest::binary>>, acc) when c not in ~c"[]",
    do: character_class(rest, [c | acc])

  defp character_class(_, _), do: :error

  defp join_class(acc) do
    acc
    |> Enum.map(fn
      :dash -> "\\-"
      {:range_end, c} -> c
      other -> other
    end)
    |> join()
  end

  # §7.6.3 permits only escaped dollar/backslash and numbered captures.
  # Use an explicit \g{} boundary so trailing digits remain literal.
  defp template("", _, acc), do: {:ok, join(acc)}
  defp template(<<"\\$", rest::binary>>, n, acc), do: template(rest, n, [?$ | acc])
  defp template(<<"\\\\", rest::binary>>, n, acc), do: template(rest, n, ["\\\\" | acc])

  defp template(<<"$", c, rest::binary>>, n, acc) when c in ?0..?9 do
    {number, tail} = capture(c - ?0, rest, n)
    ref = if number <= n, do: ["\\g{", Integer.to_string(number), "}"], else: ""
    template(tail, n, [ref | acc])
  end

  defp template(<<c, _::binary>>, _, _) when c in [?$, ?\\], do: error("invalid replacement")
  defp template(<<c, rest::binary>>, n, acc), do: template(rest, n, [c | acc])

  defp capture(value, <<d, rest::binary>>, n) when d in ?0..?9 and value * 10 + d - ?0 <= n,
    do: capture(value * 10 + d - ?0, rest, n)

  defp capture(value, rest, _), do: {value, rest}

  defp join(acc), do: acc |> Enum.reverse() |> IO.iodata_to_binary()
  defp error(message), do: {:error, %Boxic.FEEL.Error{code: :evaluation_error, message: message}}
end
