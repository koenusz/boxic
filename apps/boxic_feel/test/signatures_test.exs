defmodule Boxic.FEEL.SignaturesTest do
  use ExUnit.Case, async: true
  alias Boxic.FEEL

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
