defmodule Boxic.FEEL.SignaturesTest do
  use ExUnit.Case, async: true
  alias Boxic.FEEL

  # Independent examples of parameter spellings from Tables 73–81.
  # Each row is a function followed by its arguments in positional order.
  @examples ~S"""
  date|from:"2026-01-02"
  date|year:2026|month:1|day:2
  date and time|from:"2026-01-02T03:04:05"
  date and time|date:@"2026-01-02"|time:@"03:04:05"
  date and time|date:@"2026-01-02"|time:@"03:04:05"|timezone:"Europe/Paris"
  time|from:"03:04:05"
  time|hour:3|minute:4|second:5|offset:@"PT1H"
  number|from:"1,200.5"|grouping separator:","|decimal separator:"."
  number|from:2
  string|from:1
  duration|from:"P1D"
  years and months duration|from:@"2025-01-02"|to:@"2026-01-02"
  range|from:"[1..3]"
  not|negand:true
  substring|string:"abc"|start position:2|length:1
  string length|string:"abc"
  upper case|string:"ab"
  lower case|string:"AB"
  substring before|string:"abcd"|match:"c"
  substring after|string:"abcd"|match:"c"
  contains|string:"abcd"|match:"bc"
  starts with|string:"abcd"|match:"ab"
  ends with|string:"abcd"|match:"cd"
  split|string:"a,b"|delimiter:","
  replace|input:"ab"|pattern:"A"|replacement:"c"|flags:"i"
  matches|input:"ab"|pattern:"A"|flags:"i"
  string join|list:["a","b"]|delimiter:","
  list contains|list:[1,2]|element:1
  sublist|list:[1,2,3]|start position:2|length:1
  append|list:[1]|item:2
  concatenate|list:[1]
  insert before|list:[1,3]|position:2|newItem:2
  list replace|list:[1,3]|position:2|newItem:2
  list replace|list:[1,3]|match:function(a,b) a < b|newItem:2
  remove|list:[1,3]|position:1
  index of|list:[1,3]|match:3
  union|list:[1,1]
  all|list:[true,false]
  any|list:[true,false]
  sort|list:[3,2]|precedes:function(a,b) a < b
  modulo|dividend:7|divisor:4
  abs|n:-5
  is|value1:1|value2:2
  context|entries:[{key:"a",value:1}]
  context put|context:{x:1}|key:"y"|value:2
  context put|context:{x:1}|keys:["y"]|value:2
  context merge|contexts:[{x:1},{y:2}]
  get entries|m:{x:1}
  get value|m:{x:1}|key:"x"
  count|list:[1,2,3]
  sum|list:[1,2,3]
  min|list:[1,2,3]
  max|list:[1,2,3]
  mean|list:[1,2,3]
  product|list:[1,2,3]
  median|list:[1,2,3]
  stddev|list:[1,2,3]
  mode|list:[1,2,3]
  reverse|list:[1,2,3]
  distinct values|list:[1,2,3]
  flatten|list:[1,2,3]
  decimal|n:1.26|scale:1
  floor|n:1.26|scale:1
  ceiling|n:1.26|scale:1
  round up|n:1.26|scale:1
  round down|n:1.26|scale:1
  round half up|n:1.26|scale:1
  round half down|n:1.26|scale:1
  sqrt|number:4
  log|number:4
  exp|number:4
  even|number:4
  odd|number:4
  day of year|date:@"2026-01-02"
  day of week|date:@"2026-01-02"
  month of year|date:@"2026-01-02"
  week of year|date:@"2026-01-02"
  before|range1:[1..3]|range2:[2..5]
  after|range1:[1..3]|range2:[2..5]
  meets|range1:[1..3]|range2:[2..5]
  met by|range1:[1..3]|range2:[2..5]
  overlaps|range1:[1..3]|range2:[2..5]
  overlaps before|range1:[1..3]|range2:[2..5]
  overlaps after|range1:[1..3]|range2:[2..5]
  finishes|range1:[1..3]|range2:[2..5]
  finished by|range1:[1..3]|range2:[2..5]
  includes|range1:[1..3]|range2:[2..5]
  during|range1:[1..3]|range2:[2..5]
  starts|range1:[1..3]|range2:[2..5]
  started by|range1:[1..3]|range2:[2..5]
  coincides|range1:[1..3]|range2:[2..5]
  before|point1:1|point2:2
  after|point1:1|point2:2
  coincides|point1:1|point2:2
  during|point:2|range:[1..3]
  starts|point:2|range:[1..3]
  finishes|point:2|range:[1..3]
  includes|range:[1..3]|point:2
  started by|range:[1..3]|point:2
  finished by|range:[1..3]|point:2
  """

  test "reordered named calls agree with valid positional calls in both dialects" do
    for row <- String.split(@examples, "\n", trim: true), dialect <- [:feel, :b_feel] do
      [name | args] = String.split(row, "|")
      values = Enum.map_join(args, ",", &List.last(String.split(&1, ":", parts: 2)))
      named = Enum.join(Enum.reverse(args), ",")
      opts = [dialect: dialect, on_diagnostic: fn event -> flunk("#{row} #{inspect(event)}") end]
      assert {:ok, expected} = FEEL.evaluate("#{name}(#{values})", %{}, opts)
      refute is_nil(expected), row
      assert {:ok, expected} == FEEL.evaluate("#{name}(#{named})", %{}, opts), row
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
