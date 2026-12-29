defmodule Boxic.FEEL.SignaturesTest do
  use ExUnit.Case, async: true
  alias Boxic.FEEL

  # Independent examples of parameter spellings from Tables 73–81.
  # The right side is a fixed literal, never a call to the function under test.
  @examples ~S"""
  date|from:"2026-01-02" => @"2026-01-02"
  date|year:2026|month:1|day:2 => @"2026-01-02"
  date and time|from:"2026-01-02T03:04:05" => @"2026-01-02T03:04:05"
  date and time|date:@"2026-01-02"|time:@"03:04:05" => @"2026-01-02T03:04:05"
  date and time|date:@"2026-01-02"|time:@"03:04:05"|timezone:"Europe/Paris" => @"2026-01-02T03:04:05@Europe/Paris"
  time|from:"03:04:05" => @"03:04:05"
  time|hour:3|minute:4|second:5|offset:@"PT1H" => @"03:04:05+01:00"
  number|from:"1,200.5"|grouping separator:","|decimal separator:"." => 1200.5
  number|from:2 => 2
  string|from:1 => "1"
  duration|from:"P1D" => @"P1D"
  years and months duration|from:@"2025-01-02"|to:@"2026-01-02" => @"P1Y"
  range|from:"[1..3]" => [1..3]
  not|negand:true => false
  substring|string:"abc"|start position:2|length:1 => "b"
  string length|string:"abc" => 3
  upper case|string:"ab" => "AB"
  lower case|string:"AB" => "ab"
  substring before|string:"abcd"|match:"c" => "ab"
  substring after|string:"abcd"|match:"c" => "d"
  contains|string:"abcd"|match:"bc" => true
  starts with|string:"abcd"|match:"ab" => true
  ends with|string:"abcd"|match:"cd" => true
  split|string:"a,b"|delimiter:"," => ["a","b"]
  replace|input:"ab"|pattern:"A"|replacement:"c"|flags:"i" => "cb"
  matches|input:"ab"|pattern:"A"|flags:"i" => true
  string join|list:["a","b"]|delimiter:"," => "a,b"
  list contains|list:[1,2]|element:1 => true
  sublist|list:[1,2,3]|start position:2|length:1 => [2]
  append|list:[1]|item:2 => [1,2]
  concatenate|list:[1] => [1]
  insert before|list:[1,3]|position:2|newItem:2 => [1,2,3]
  list replace|list:[1,3]|position:2|newItem:2 => [1,2]
  list replace|list:[1,3]|match:function(a,b) a < b|newItem:2 => [2,3]
  remove|list:[1,3]|position:1 => [3]
  index of|list:[1,3]|match:3 => [2]
  union|list:[1,1] => [1]
  all|list:[true,false] => false
  any|list:[true,false] => true
  sort|list:[3,2]|precedes:function(a,b) a < b => [2,3]
  modulo|dividend:7|divisor:4 => 3
  abs|n:-5 => 5
  is|value1:1|value2:2 => false
  context|entries:[{key:"a",value:1}] => {a:1}
  context put|context:{x:1}|key:"y"|value:2 => {x:1,y:2}
  context put|context:{x:1}|keys:["y"]|value:2 => {x:1,y:2}
  context merge|contexts:[{x:1},{y:2}] => {x:1,y:2}
  get entries|m:{x:1} => [{key:"x",value:1}]
  get value|m:{x:1}|key:"x" => 1
  count|list:[1,2,3] => 3
  sum|list:[1,2,3] => 6
  min|list:[1,2,3] => 1
  max|list:[1,2,3] => 3
  mean|list:[1,2,3] => 2
  product|list:[1,2,3] => 6
  median|list:[1,2,3] => 2
  stddev|list:[1,2,3] => 1
  mode|list:[1,2,3] => [1,2,3]
  reverse|list:[1,2,3] => [3,2,1]
  distinct values|list:[1,2,3] => [1,2,3]
  flatten|list:[1,2,3] => [1,2,3]
  decimal|n:1.26|scale:1 => 1.3
  floor|n:1.26|scale:1 => 1.2
  ceiling|n:1.26|scale:1 => 1.3
  round up|n:1.26|scale:1 => 1.3
  round down|n:1.26|scale:1 => 1.2
  round half up|n:1.26|scale:1 => 1.3
  round half down|n:1.26|scale:1 => 1.3
  sqrt|number:4 => 2
  log|number:4 => 1.386294361119890618834464242916353
  exp|number:4 => 54.59815003314423907811026120286088
  even|number:4 => true
  odd|number:4 => false
  day of year|date:@"2026-01-02" => 2
  day of week|date:@"2026-01-02" => "Friday"
  month of year|date:@"2026-01-02" => "January"
  week of year|date:@"2026-01-02" => 1
  before|range1:[1..3]|range2:[2..5] => false
  after|range1:[1..3]|range2:[2..5] => false
  meets|range1:[1..3]|range2:[2..5] => false
  met by|range1:[1..3]|range2:[2..5] => false
  overlaps|range1:[1..3]|range2:[2..5] => true
  overlaps before|range1:[1..3]|range2:[2..5] => true
  overlaps after|range1:[1..3]|range2:[2..5] => false
  finishes|range1:[1..3]|range2:[2..5] => false
  finished by|range1:[1..3]|range2:[2..5] => false
  includes|range1:[1..3]|range2:[2..5] => false
  during|range1:[1..3]|range2:[2..5] => false
  starts|range1:[1..3]|range2:[2..5] => false
  started by|range1:[1..3]|range2:[2..5] => false
  coincides|range1:[1..3]|range2:[2..5] => false
  before|point1:1|point2:2 => true
  after|point1:1|point2:2 => false
  coincides|point1:1|point2:2 => false
  during|point:2|range:[1..3] => true
  starts|point:2|range:[1..3] => false
  finishes|point:2|range:[1..3] => false
  includes|range:[1..3]|point:2 => true
  started by|range:[1..3]|point:2 => false
  finished by|range:[1..3]|point:2 => false
  """

  test "reordered named calls agree with valid positional calls in both dialects" do
    for row <- String.split(@examples, "\n", trim: true), dialect <- [:feel, :b_feel] do
      [call, literal] = String.split(row, " => ")
      [name | args] = String.split(call, "|")
      values = Enum.map_join(args, ",", &List.last(String.split(&1, ":", parts: 2)))
      named = Enum.join(Enum.reverse(args), ",")
      opts = [dialect: dialect, on_diagnostic: fn event -> flunk("#{row} #{inspect(event)}") end]
      assert {:ok, expected} = FEEL.evaluate(literal)

      for parameters <- [values, named] do
        assert {:ok, actual} = FEEL.evaluate("#{name}(#{parameters})", %{}, opts)
        assert FEEL.Semantics.equal?(actual, expected), "#{row} gave #{inspect(actual)}"
      end
    end
  end

  test "Table 76 positions and lengths after integer conversion" do
    for expr <- [
          "insert before([1,3],0,2)",
          "insert before([1,3],3,2)",
          "insert before([1,3],-3,2)",
          "insert before([],1,2)",
          "sublist([1,2],1,0)",
          "sublist([1,2],2,0.9)",
          "sublist([1,2],-1,2)"
        ] do
      assert {:ok, nil} = FEEL.evaluate(expr, %{}, on_diagnostic: &send(self(), &1))
      assert_received %{severity: :error}
    end

    for {expr, expected} <- [
          {"insert before([1,3],-1,2)", [1, 2, 3]},
          {"insert before([1,3],-2,2)", [2, 1, 3]},
          {"sublist([1,2,3],-2.9,2.1)", [2, 3]},
          {"remove([1,2,3],-1)", [1, 2]},
          {"list replace([1,2,3],-2,0)", [1, 0, 3]}
        ] do
      assert {:ok, Enum.map(expected, &Decimal.new/1)} == FEEL.evaluate(expr)
    end
  end

  test "named arguments bind before execution, including the Table 81 comparator" do
    for dialect <- [:feel, :b_feel],
        {expr, expected} <- [
          {"sort(precedes: function(x,y) x < y, list: [3,1,2])",
           [Decimal.new(1), Decimal.new(2), Decimal.new(3)]},
          {"not(negand: false)", true},
          {~s|number(from: "3,2", decimal separator: ",")|, Decimal.new("3.2")},
          {"before(point2: 2, point1: 1)", true},
          {"meets(range2: [2..4], range1: [1..2])", true},
          {"during(range: [1..3], point: 2)", true},
          {"includes(point: 2, range: [1..3])", true},
          {"union(list: [1,1])", [Decimal.new(1)]},
          {"concatenate(list: [1])", [Decimal.new(1)]},
          {"time(hour: 1, minute: 2, second: 3).hour", Decimal.new(1)}
        ] do
      assert {:ok, ^expected} = FEEL.evaluate(expr, %{}, dialect: dialect)
    end
  end
end
