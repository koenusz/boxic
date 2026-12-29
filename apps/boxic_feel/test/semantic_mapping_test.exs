defmodule Boxic.FEEL.SemanticMappingTest do
  use ExUnit.Case, async: true
  alias Boxic.FEEL

  defp check(expression) do
    assert {:ok, true} =
             FEEL.evaluate(expression, %{}, error_mode: :strict, on_diagnostic: &send(self(), &1)),
           expression

    refute_received %{severity: :error}
  end

  test "Table 50 textual conditions select else for every value except true" do
    for value <- ~w(1 false null [] {} [true]) do
      check("if #{value} then 1 / 0 else true")
    end

    check(~S|(function() if 1 then "dead" else 4) instance of function<> -> number|)
  end

  test "equal contexts have independent order and callbacks receive plain nested maps" do
    check(
      ~S|{a:{z:1,b:2}, b:{b:2,z:1}, same:a=b, ok:same and get entries(a).key=["z","b"] and get entries(b).key=["b","z"]}.ok|
    )

    registry =
      FEEL.ExternalFunctions.new([
        {"inspectarg",
         fn x ->
           send(self(), {:observed, x})
           true
         end, ["x"]}
      ])

    assert {:ok, true} =
             FEEL.evaluate("inspectarg([{z:1,b:{y:2,x:3}}])", %{}, external_functions: registry)

    assert_received {:observed, [map]}
    assert map == %{"z" => Decimal.new(1), "b" => %{"y" => Decimal.new(2), "x" => Decimal.new(3)}}
  end

  test "Table 74 not applies singleton invocation conversions" do
    check("not instance of function<boolean> -> boolean")
    check("(function(f) f(false))(not)")
    check("{f:not}.f(negand:false)")
    check("not([false])")
    check("not(negand: [false])")
    check("not([true]) = false")
    assert {:ok, nil} = FEEL.evaluate("not([true, false])")
    # Tables 58 and 60 require the listed operand types.
    assert {:ok, nil} = FEEL.evaluate("[1] + 1")
    assert {:ok, nil} = FEEL.evaluate("[1] * 2")
  end

  test "Table 69 excludes a null source and keeps a null item inside an actual list" do
    check("null[true] = null")
    check("[null][true] = [null]")
  end

  test "Table 67 explicitly permits absent components from the other duration kind" do
    check(~S|@"P1D".years = null|)
    check(~S|@"P1Y".minutes = null|)
  end

  test "Table 67 normalized duration components retain the total including negative fractions" do
    check(~S|{d: @"-PT0.5S", ok: [d.days,d.hours,d.minutes,d.seconds] = [-1,23,59,59.5]}.ok|)
    check(~S|{d: @"-P1M", ok: [d.years,d.months] = [-1,11]}.ok|)

    check(
      ~S|{d: @"-P1DT3H12M1.5S", ok: d.days * 86400 + d.hours * 3600 + d.minutes * 60 + d.seconds = d.value}.ok|
    )
  end

  test "Table 73 lower-case UTC designator" do
    check(~S|time("23:59:00z") + duration("PT2M") = time("00:01:00@Etc/UTC")|)
    check(~S|time("23:59:00z") = time(23,59,0,duration("PT0H"))|)
  end

  test "numeric and date iteration preserve interval inclusivity and partial results" do
    check("(for i in (1..4) return i) = [2,3]")
    check("(for i in (1..1] return i) = []")
    check(~S|(for i in (@"2024-02-28"..@"2024-03-01"] return i.day) = [29,1]|)
    check("(for i in 3..1 return count(partial)) = [0,1,2]")
  end
end
