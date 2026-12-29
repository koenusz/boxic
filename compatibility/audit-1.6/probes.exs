# Run from the Boxic umbrella root with MIX_ENV=test mix run path/to/probes.exs
ExUnit.start(autorun: false)

defmodule Audit do
  alias Boxic.{FEEL, DMN}
  @uri "https://www.omg.org/spec/DMN/20240513/"
  def doc(body, dialect) do
    suffix = if dialect == :b_feel, do: "B-FEEL/", else: "FEEL/"

    ~s|<definitions xmlns="#{@uri}MODEL/" id="d" name="audit" namespace="urn:audit" expressionLanguage="#{@uri}#{suffix}">#{body}</definitions>|
  end

  def decision(source, type \\ "") do
    text = source |> String.replace("&", "&amp;") |> String.replace("<", "&lt;")

    ~s|<decision id="dec" name="Result"><variable name="Result" #{type}/><literalExpression><text>#{text}</text></literalExpression></decision>|
  end

  def measure(id, dialect, surface, input, fun) do
    key = make_ref()

    log =
      ExUnit.CaptureLog.capture_log(fn ->
        result =
          try do
            fun.()
          rescue
            e -> {:raised, Exception.message(e)}
          catch
            kind, reason -> {kind, reason}
          end

        Process.put(key, result)
      end)

    value = Process.delete(key)

    IO.puts(
      Enum.join(
        [
          id,
          dialect,
          surface,
          input,
          inspect(value, limit: :infinity, printable_limit: :infinity),
          String.trim(log) |> inspect()
        ],
        "\t"
      )
    )
  end

  def table(policy, outputs, default, dialect) do
    rules =
      for {test, output} <- outputs,
          into: "",
          do:
            ~s|<rule><inputEntry><text>#{test}</text></inputEntry><outputEntry><text>#{output}</text></outputEntry></rule>|

    fallback =
      if default, do: "<defaultOutputEntry><text>#{default}</text></defaultOutputEntry>", else: ""

    priority =
      if policy in ["OUTPUT ORDER", "PRIORITY"],
        do: "<outputValues><text>2,1</text></outputValues>",
        else: ""

    attr =
      if policy in ~w(SUM MIN MAX COUNT),
        do: ~s|hitPolicy="COLLECT" aggregation="#{policy}"|,
        else: ~s|hitPolicy="#{policy}"|

    xml =
      doc(
        """
        <decision id="dec" name="Result"><variable name="Result"/>
        <decisionTable #{attr}><input><inputExpression><text>1</text></inputExpression></input>
        <output>#{priority}#{fallback}</output>#{rules}</decisionTable></decision>
        """,
        dialect
      )

    with {:ok, m} <- DMN.load_xml(xml), do: DMN.evaluate(m, "Result")
  end

  def run do
    IO.puts("id\tdialect\tsurface\tinput\tresult\tlogger")

    measure("V", :both, "writer", "single output", fn ->
      with {:ok, m} <-
             DMN.load_file("apps/boxic_dmn/test/fixtures/interchange/decision_table.dmn"),
           {:ok, xml} <- DMN.encode_xml(m, target_version: "1.6") do
        {DMN.validate(m), DMN.validate_xml_schema(xml), Regex.run(~r/<output [^>]*>/, xml)}
      end
    end)

    for d <- [:feel, :b_feel] do
      # Exercise every built-in with a null argument or a zero-argument type check.
      for {arity, names} <- [
            {0, ~w(now today)},
            {1,
             ~w(string_length upper_case lower_case string_join get_entries context context_merge day_of_year day_of_week month_of_year week_of_year count all any sum min max mean reverse distinct_values flatten abs sqrt exp log even odd product median mode stddev floor ceiling string number date time date_time duration range)},
            {2,
             ~w(substring substring_before substring_after contains ends_with starts_with split matches get_value is years_and_months_duration before after meets met_by overlaps_before overlaps_after finishes finished_by includes during starts started_by coincides overlaps list_contains append concatenate remove sort index_of union sublist modulo round decimal round_up round_down round_half_up round_half_down)},
            {3, ~w(replace context_put list_replace insert_before)}
          ],
          name <- names do
        token = if name == "date_time", do: "date and time", else: String.replace(name, "_", " ")
        expr = token <> "(" <> Enum.join(List.duplicate("null", arity), ", ") <> ")"

        measure("F", d, "builtin", expr, fn ->
          case FEEL.evaluate(expr, %{}, dialect: d) do
            {:ok, %Date{}} -> :date
            {:ok, %DateTime{}} -> :date_time
            {:ok, %Boxic.FEEL.DateTime{}} -> :date_time
            result -> result
          end
        end)
      end

      for {name, rule} <- [{"first", "1"}, {"inactive", "2"}] do
        measure("H", d, "table", name, fn ->
          table("FIRST", [{"1", "7"}, {rule, ~S|date("bad")|}], nil, d)
        end)
      end

      for {id, expr} <- [
            {"missing", "amount + 1"},
            {"null", "amount + 1"},
            {"space", "first name"}
          ] do
        name = if id == "space", do: "first name", else: "amount"

        body =
          ~s|<inputData id="inp" name="#{name}"><variable name="#{name}"/></inputData>| <>
            String.replace(
              decision(expr),
              "<literalExpression>",
              ~s|<informationRequirement><requiredInput href="#inp"/></informationRequirement><literalExpression>|
            )

        context =
          case id do
            "missing" -> %{}
            "null" -> %{"amount" => nil}
            _ -> %{"first name" => "Jo"}
          end

        measure("M", d, "decision", id, fn ->
          with {:ok, m} <- DMN.load_xml(doc(body, d)), do: DMN.evaluate(m, "Result", context)
        end)
      end

      for {id, s} <- [
            {"A01", "missing + 1"},
            {"A02", "missing > 0"},
            {"A03", "1 / 0"},
            {"A04", ~S|date("bad")|},
            {"A05", ~S|sum([10,"bad",5])|},
            {"A06", "if true then 5 else 1 / 0"},
            {"A06b", "if false then 5 else 1 / 0"},
            {"A07", "{a: b + 1, b: 2}.a"},
            {"A07b", "{b: 2, a: b + 1}.a"},
            {"A07c", "{a: b, b: a}.a"},
            {"N0", "sum(list: [10,5])"},
            {"N0p", "sum([10,5])"},
            {"N0f", "(function(x,y) x)(y: 2,x: 4)"},
            {"Q1", "some i in [1,2] satisfies i = 2"},
            {"Q2", "every i in [1,2], j in [3,4] satisfies i + j > 0"},
            {"Q3", "for i in [1,2], j in [3,4] return i+j"},
            {"Q4", "for i in 0..3 return if i = 0 then 1 else i * partial[-1]"},
            {"S1", ~s|string length("é")|},
            {"S2", ~s|substring("éx", 2, 1)|},
            {"S3", ~s|string length("é")|},
            {"S4", ~s|string length("🐎ab")|},
            {"S5", ~s|string length("a👋🏽")|},
            {"S6", ~s|string length("a👋")|},
            {"Y1", ~S|duration("P1Y") * null|},
            {"Y2", ~S|date("2024-02-29") + duration("P1Y")|},
            {"Y3", "sum([])"},
            {"Y4", "1 + 1"},
            {"Y5", "[1,2,3][-1]"},
            {"Y6", "some i in [] satisfies true"},
            {"Y7", "every i in [] satisfies false"},
            {"Y8", "(function(x) x+1)(2)"},
            {"Y9", "1 instance of number"},
            {"Y10", "1 + 9999999999999999999999999999999999"},
            {"Y11", "[1,2] = [2,1]"},
            {"Y12", "[1,2] = [1,2]"},
            {"Y13", "1 in [1..3]"},
            {"Y14", "1 / 2"},
            {"Y15", "1 - null"},
            {"Y16", ~S|"n=" + 1|},
            {"Y17", ~S|"a" - 1|},
            {"Y18", ~S|time("12:00:00+02:00").value|},
            {"Y19", ~S|time("10:00:00Z").value|},
            {"Y20",
             ~S|date and time("2024-06-01T12:00:00+02:00") = date and time("2024-06-01T10:00:00Z")|},
            {"N1", ~S|sum(list: [10,"bad",5])|},
            {"N2", "(function(x,y) x)(x: 4)"},
            {"N3", "(function(x,y) y)(x: 4)"},
            {"N4", "(function(x,y) x)(4)"},
            {"N5", "substring(string: \"test\", start position: 2)"},
            {"B1", ~S|matches("abc","[")|},
            {"B2", ~S|lower case(12)|},
            {"B3", ~S|duration("bad")|},
            {"B4", ~S|split("abc",22)|},
            {"B5", ~S|0 in range("bad")|},
            {"B6", ~S|"2" ** "3"|},
            {"B7", ~S|mode(list: [1,1,"bad"])|},
            {"B8", ~S|mean(list: [1,"bad",3])|},
            {"B9", "null != 1"},
            {"B10", "1 + null"},
            {"B11", "0 / 0"},
            {"B12", "null / 22"},
            {"C1", "[1 / 0, 2 / 0, 3]"},
            {"C2", "{x:1, x:2}"},
            {"C3", "if 1 then 2 else 3"},
            {"C4", "some i in [1,2], j in [3,4] satisfies i+j = 5"},
            {"C5", "[{price:2}][price>1].price"},
            {"C6", "for x in [1,2] return (function(y) x+y)(1)"},
            {"C7", "0.1+0.2"},
            {"C8", "1 in (1..3]"},
            {"C9", ~S|time("12:00:00+02:00") = time("10:00:00Z")|},
            {"C10", ~S|date("1970-01-01")|},
            {"C11", "0"},
            {"C12", "false"},
            {"C13", "1 +"},
            {"C14", "1 / 3"},
            {"C15", "null"},
            {"C16", ~S|"a" != 1|},
            {"C17", ~S|"a" = 1|},
            {"C18", "true and null"},
            {"C19", "1 + true"},
            {"C20", "(function(n) if n=0 then 1 else n * factorial(n - 1))(3)"},
            {"C21",
             "{factorial: function(n) if n=0 then 1 else n * factorial(n - 1), result: factorial(3)}.result"}
          ] do
        measure(id, d, "source", s, fn -> FEEL.evaluate(s, %{}, dialect: d) end)

        measure(id, d, "ast", s, fn ->
          with {:ok, ast} <- FEEL.parse(s), do: FEEL.evaluate_ast(ast, %{}, dialect: d)
        end)

        if id in ~w(A01 A02 A03 A04 A05 A06 A06b A07 C1 C2 C3 C13 C16 C17 N0 N1 N2 Q2 S1) do
          body =
            ~s|<businessKnowledgeModel id="bk" name="Fn"><variable name="Fn"/><encapsulatedLogic><literalExpression><text>#{String.replace(s, "<", "&lt;")}</text></literalExpression></encapsulatedLogic></businessKnowledgeModel>| <>
              decision(s) <>
              ~s|<decisionService id="svc" name="Svc"><variable name="Svc"/><outputDecision href="#dec"/></decisionService>|

          model = DMN.load_xml(doc(body, d))

          for surface <- [:decision, :service, :bkm] do
            measure(id, d, surface, s, fn ->
              with {:ok, m} <- model do
                case surface do
                  :decision -> DMN.evaluate(m, "Result")
                  :service -> DMN.evaluate_service(m, "Svc", [])
                  :bkm -> DMN.evaluate_bkm(m, "Fn", [])
                end
              end
            end)
          end
        end
      end

      for {id, s, ctx} <- [
            {"A01n", "missing + 1", %{"missing" => nil}},
            {"A02n", "missing > 0", %{"missing" => nil}},
            {"A07d", "{a: b + 1, b: 2}.a", %{"b" => Decimal.new(8)}}
          ] do
        measure(id, d, "source", s, fn -> FEEL.evaluate(s, ctx, dialect: d) end)
      end

      for {s, v} <- [
            {"< 5", nil},
            {"< 5", Decimal.new(3)},
            {"[1..3]", Decimal.new(3)},
            {"not(1,2)", Decimal.new(1)},
            {"not(1, 2)", Decimal.new(3)},
            {"not(1)", Decimal.new(1)},
            {"not(< 2, > 5)", Decimal.new(3)},
            {"1, 2", Decimal.new(1)},
            {"< 5", Decimal.new(6)},
            {"-", nil}
          ] do
        measure("U", d, "unary", s <> " on " <> inspect(v), fn ->
          FEEL.evaluate_unary_test(s, v, %{}, dialect: d)
        end)
      end

      for test <- ["1, 2", "not(1,2)", "not(2,3)", "max([1, 0])", "not(2)", "1"] do
        measure("UT", d, "table", test, fn -> table("UNIQUE", [{test, "7"}], "8", d) end)
      end

      for policy <-
            ~w(UNIQUE FIRST ANY PRIORITY COLLECT SUM COUNT MAX MIN) ++
              ["RULE ORDER", "OUTPUT ORDER"] do
        for {kind, rules, default} <- [
              {"none", [{"2", "1"}], nil},
              {"default", [{"2", "1"}], "2"},
              {"two", [{"-", "1"}, {"-", "2"}], nil}
            ] do
          measure("A08", d, "table", policy <> " " <> kind, fn ->
            table(policy, rules, default, d)
          end)
        end
      end

      for values <- [[~s|"bad"|], ["10", ~s|"bad"|, "5"]] do
        measure("A08", d, "table", "SUM " <> inspect(values), fn ->
          table("SUM", Enum.map(values, &{"-", &1}), nil, d)
        end)
      end

      for {name, body} <- [
            {"scalar",
             ~s|<itemDefinition name="Positive"><typeRef>number</typeRef><typeConstraint><text>&gt;0</text></typeConstraint></itemDefinition>|},
            {"legacy",
             ~s|<itemDefinition name="Positive"><typeRef>number</typeRef><allowedValues><text>&gt;0</text></allowedValues></itemDefinition>|},
            {"collection",
             ~s|<itemDefinition name="Positive" isCollection="true"><typeRef>number</typeRef><typeConstraint><text>count(?) &gt; 1</text></typeConstraint></itemDefinition>|}
          ] do
        src = if name == "collection", do: "[1]", else: "-1"

        measure("T", d, "decision", name, fn ->
          with {:ok, m} <- DMN.load_xml(doc(body <> decision(src, ~s|typeRef="Positive"|), d)),
               do: {DMN.validate(m), DMN.evaluate(m, "Result")}
        end)
      end

      for {fn_name, values} <- [
            {"sum", "1,3"},
            {"mean", "1,3"},
            {"mode", "1,1,2"},
            {"count", "1,3"},
            {"product", "2,3"},
            {"median", "1,3"},
            {"stddev", "1,3"},
            {"min", "1,3"},
            {"max", "1,3"}
          ],
          form <- ["", "list: "] do
        expression = "#{fn_name}(#{form}[#{values}])"

        measure("L", d, "source", expression, fn -> FEEL.evaluate(expression, %{}, dialect: d) end)
      end

      for {name, alias_name} <- [
            {"no clash", "lib"},
            {"named clash", "lib"},
            {"default clash", ""}
          ] do
        other =
          doc(decision("2"), d)
          |> String.replace("urn:audit", "urn:other")
          |> String.replace(~s|id="dec"|, ~s|id="other"|)

        local =
          if name == "no clash",
            do: String.replace(decision("1"), "Result", "Local"),
            else: decision("1")

        xml =
          doc(
            ~s|<import name="#{alias_name}" namespace="urn:other" importType="#{@uri}MODEL/"/>| <>
              local,
            d
          )

        measure("I", d, "load", name, fn ->
          case DMN.load_xml(xml, imports: %{"urn:other" => other}) do
            {:ok, m} -> DMN.evaluate(m, if(name == "no clash", do: "Local", else: "Result"))
            {:error, ds} -> {:error, Enum.map(ds, & &1.code)}
          end
        end)
      end

      for kind <- ["same", "override"] do
        nested =
          ~s|<decision id="upstream" name="Earlier"><variable name="Earlier"/><literalExpression><text>1 / 0</text></literalExpression></decision>|

        earlier =
          if kind == "same",
            do: nested,
            else:
              String.replace(
                nested,
                "<literalExpression>",
                ~s|<literalExpression expressionLanguage="#{@uri}#{if d == :feel, do: "B-FEEL", else: "FEEL"}/">|
              )

        later =
          decision("[Earlier, 1 / 0]")
          |> String.replace(
            "<literalExpression>",
            ~s|<informationRequirement><requiredDecision href="#upstream"/></informationRequirement><literalExpression>|
          )

        measure("G", d, "dependency", kind, fn ->
          with {:ok, m} <- DMN.load_xml(doc(earlier <> later, d)),
               {:ok, xml} <- DMN.encode_xml(m),
               {:ok, r} <- DMN.load_xml(xml) do
            {DMN.evaluate(m, "Result"), DMN.evaluate(r, "Result")}
          end
        end)
      end

      for {expr, key} <- [
            {"[1 / 0, 2 / 0, 3]", "div"},
            {"[1 + true, 2 + false, 3]", "type"},
            {~S|[date("bad"),date("bad2"),3]|, "dates"}
          ],
          mode <- [:strict, :lenient] do
        measure("D", d, "decision", key <> " " <> Atom.to_string(mode), fn ->
          with {:ok, m} <- DMN.load_xml(doc(decision(expr), d)),
               do: DMN.evaluate(m, "Result", %{}, error_mode: mode)
        end)
      end
    end

    measure("P", :both, "parallel", "100 interleaved calls", fn ->
      1..100
      |> Task.async_stream(fn i ->
        d = if rem(i, 2) == 0, do: :feel, else: :b_feel
        {d, FEEL.evaluate("1 / 0", %{}, dialect: d)}
      end)
      |> Enum.frequencies()
    end)

    for {a, b} <- [
          {true, "true"},
          {Decimal.new(1), "1"},
          {Decimal.new(1), Decimal.new("1.0000000000001")},
          {[1, 2], [2, 1]},
          {nil, "null"}
        ] do
      measure("R", :both, "comparator", inspect({a, b}), fn ->
        Boxic.DMN.TCK.Comparator.semantic_equal?(a, b)
      end)
    end
  end
end

Audit.run()
