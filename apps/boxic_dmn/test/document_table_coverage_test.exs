defmodule Boxic.DMN.DocumentTableCoverageTest do
  use ExUnit.Case, async: true

  alias Boxic.DMN.Document

  defp validate(inputs, rows, opts \\ []) do
    default = if opts[:default], do: "<defaultOutputEntry><text>2</text></defaultOutputEntry>"
    language = if opts[:language], do: ~s| expressionLanguage="#{opts[:language]}"|
    policy = if opts[:policy], do: ~s| hitPolicy="#{opts[:policy]}"|

    clauses =
      Enum.map_join(inputs, fn {expr, domain} ->
        values = if domain, do: "<inputValues><text>#{domain}</text></inputValues>"
        "<input><inputExpression><text>#{expr}</text></inputExpression>#{values}</input>"
      end)

    rules =
      Enum.map_join(rows, fn row ->
        entries = Enum.map_join(row, &"<inputEntry><text>#{&1}</text></inputEntry>")
        "<rule>#{entries}<outputEntry><text>1</text></outputEntry></rule>"
      end)

    Document.validate("""
    <definitions xmlns="https://www.omg.org/spec/DMN/20240513/MODEL/" name="Model" namespace="urn:m"#{language}>
      <decision id="d" name="D"><variable name="D" typeRef="number"/>
        <decisionTable#{policy}>#{clauses}<output>#{default}</output>#{rules}</decisionTable>
      </decision>
    </definitions>
    """)
  end

  test "a universal rule makes the table complete even without input clauses" do
    for {inputs, row} <- [
          {[], []},
          {[{"1", nil}], [" - "]},
          {[{"x", "1, 2"}, {"true", nil}], ["-", "-"]}
        ] do
      assert :ok = validate(inputs, [row])

      assert {:error, [%{code: :default_on_complete_table, clause: "10.3.2.10"}]} =
               validate(inputs, [row], default: true)
    end
  end

  test "overlapping universal rules violate only UNIQUE, including the implicit policy" do
    for {inputs, row} <- [{[], []}, {[{"1", nil}], ["-"]}] do
      for policy <- [nil, "UNIQUE"] do
        assert {:error, [%{code: :overlapping_unique_rules, clause: "8.2.11"}]} =
                 validate(inputs, [row, row], policy: policy)
      end

      assert :ok = validate(inputs, [row, row], policy: "FIRST")
    end
  end

  test "a dash can miss null without a domain and a partial row does not establish coverage" do
    for expr <- ["null", "x", "1 / 0"] do
      assert :ok = validate([{expr, nil}], [["-"]], default: true)
    end

    assert :ok = validate([{"x", "1, 2"}, {"y", "1, 2"}], [["-", "1"]], default: true)
    assert :ok = validate([{"x", "1, 2"}], [["1"], ["2"]])
    assert {:error, [%{code: :rule_width}]} = validate([{"1", nil}], [[]], default: true)
  end

  test "finite domains cover all combinations and compare numbers by FEEL value" do
    inputs = [{"x", "-1, 2"}, {"y", "true, false"}]
    rows = [["-1.0", "-"], ["2", "true"], ["2", "false"]]
    assert :ok = validate(inputs, rows)
    assert :ok = validate(inputs, tl(rows), default: true)
    assert {:error, [%{code: :default_on_complete_table}]} = validate(inputs, rows, default: true)

    assert {:error, [%{code: :overlapping_unique_rules}]} =
             validate(inputs, [["-1, 2", "true"], ["2.0", "true"]])
  end

  test "foreign languages and dynamic domains are not interpreted as literal FEEL" do
    assert :ok = validate([{"x", "1, 2"}], [["-"]], default: true, language: "urn:other")
    assert :ok = validate([{"x", "1, 1 / 0"}], [["1"]], default: true)
    assert :ok = validate([{"x", "1, 2"}], [["1"], ["f()"]], default: true)
  end

  test "open and closed interval boundaries separate completeness, gaps and overlap" do
    inputs = [{"x", "[-5..10]"}]
    adjacent = [["[-5..0)"], ["[0..10]"]]
    assert :ok = validate(inputs, adjacent)

    assert {:error, [%{code: :default_on_complete_table}]} =
             validate(inputs, adjacent, default: true)

    assert {:error, [%{code: :overlapping_unique_rules}]} =
             validate(inputs, [["&lt;= 0"], ["&gt;= 0"]])

    assert :ok = validate(inputs, [["&lt; 0"], ["&gt; 0"]], default: true)
    assert :ok = validate(inputs, [["&lt; 2"], ["&gt; 2.00001"]], default: true)

    assert {:error, [%{code: :overlapping_unique_rules}]} =
             validate(inputs, [["&lt; 2.00001"], ["&gt; 2"]])
  end

  test "restrict comparisons to the declared domain and negate the entire entry" do
    inputs = [{"x", "&gt;= 0"}, {"y", ~s|"a,b", "c"|}]
    rows = [["not(&lt; 0, &gt; 1)", "-"], ["&gt; 1", ~s|not("a,b")|], ["&gt; 1", ~s|"a,b"|]]
    assert :ok = validate(inputs, rows)
    assert {:error, [%{code: :default_on_complete_table}]} = validate(inputs, rows, default: true)
    assert :ok = validate(inputs, tl(rows), default: true)
    assert :ok = validate([{"x", "[1..3]"}], [["&lt; 1"], ["&lt; 2"]], default: true)
  end

  test "incomparable or null tests do not become matches through negation" do
    input = [{"x", "null, 1, 2"}]
    assert :ok = validate(input, [["not(&lt; 2)"], ["1"]], default: true)

    assert {:error, [%{code: :default_on_complete_table}]} =
             validate(input, [["not(&lt; 2)"], ["1, null"]], default: true)

    assert :ok = validate(input, [[~s|not(&gt; "x")|], ["1"]], default: true)
  end

  test "dynamic operands and decimal gaps without a safe midpoint do not prove coverage" do
    assert :ok = validate([{"x", "[1..5]"}], [["&lt; f()"], ["&gt;= f()"]], default: true)
    assert :ok = validate([{"x", "[1..5]"}], [["not(&lt; f())"], ["-"]])

    assert :ok =
             validate(
               [{"x", "[1..2]"}],
               [["&lt;= 1"], ["&gt;= 1.000000000000000000000000000000001"]],
               default: true
             )

    assert :ok = validate([{"x", "1, 2"}], [["not(1, account)"], ["2"]])
  end

  test "a large product is left undecided instead of checking only a prefix" do
    values = Enum.join(1..32, ", ")
    rows = [["&gt; 0", "&gt; 0"]]

    assert {:error, [%{code: :default_on_complete_table}]} =
             validate([{"x", values}, {"y", values}], rows, default: true)

    assert :ok = validate([{"x", values}, {"y", values <> ", 0"}], rows, default: true)
  end

  test "disconnected domains and alternate brackets keep excluded points out of the proof" do
    inputs = [{"x", "]-5..-1[, [1..3["}]

    assert {:error, [%{code: :default_on_complete_table}]} =
             validate(inputs, [["&lt; -1"], ["&gt;= 1"]], default: true)

    assert :ok = validate(inputs, [["&lt;= 0"], ["&gt;= 0"]])
    assert :ok = validate([{"x", "f()"}], [["-"]], default: true)
  end

  test "date partitions use actual calendar days including leap days and adjacent endpoints" do
    inputs = [{"x", ~s|[@"2024-01-01"..@"2024-12-31"]|}]
    before_march = ~s|&lt; @"2024-03-01"|
    from_march = ~s|&gt;= @"2024-03-01"|

    assert {:error, [%{code: :default_on_complete_table}]} =
             validate(inputs, [[before_march], [from_march]], default: true)

    assert :ok = validate(inputs, [[~s|&lt;= @"2024-02-28"|], [from_march]], default: true)

    assert {:error, [%{code: :overlapping_unique_rules}]} =
             validate(inputs, [[before_march], [~s|&gt; @"2024-02-28"|]])

    assert :ok = validate(inputs, [[before_march], [~s|&gt; @"2024-02-29"|]])
  end

  test "minimum and maximum FEEL date endpoints have no adjacent day beyond the domain" do
    inputs = [{"x", ~s|[@"-999999999-01-01"..@"999999999-12-31"]|}]

    assert {:error, [%{code: :default_on_complete_table}]} =
             validate(inputs, [[~s|&lt; @"0001-01-01"|], [~s|&gt;= @"0001-01-01"|]],
               default: true
             )
  end

  test "ordered string domains preserve prefix gaps, empty strings and Unicode" do
    inputs = [{"x", ~s|["".."🐎"]|}]

    # "a" followed by two NULs ties both bounds in order but equals
    # neither literal. Neither inclusive test matches it.
    assert :ok =
             validate(inputs, [[~s|&lt;= "a"|], [~S|&gt;= "a\u0000"|]], default: true)

    assert :ok = validate(inputs, [[~s|&lt;= "a"|], [~s|&gt;= "aa"|]], default: true)

    assert {:error, [%{code: :overlapping_unique_rules}]} =
             validate(inputs, [[~s|&gt; "a"|], [~s|&lt; "aa"|]])

    assert :ok = validate(inputs, [[~s|&gt; "🐎"|], [~s|&gt; "a"|]])
  end

  test "Boolean values can be enumerated but do not form an ordered domain" do
    assert :ok = validate([{"x", "&gt;= false"}], [["false"], ["true"]], default: true)

    assert {:error, [%{code: :default_on_complete_table}]} =
             validate([{"x", "false, true"}], [["false"], ["true"]], default: true)
  end
end
