defmodule Boxic.FEEL.DateStringTest do
  use ExUnit.Case, async: true
  alias Boxic.FEEL

  test "Table 73 accepts XML Schema dates with an optional timezone" do
    for year <- [-999_999_999, -10_000, 2024, 10_000, 999_999_999],
        suffix <- ["", "Z", "-00:00", "+05:30", "+14:00", "-14:00"] do
      text = "#{year}-01-01#{suffix}"
      expected = Date.new!(year, 1, 1)
      assert FEEL.evaluate("date(d)", %{"d" => text}) == {:ok, expected}
      assert FEEL.evaluate(~s|@"#{text}"|) == {:ok, expected}
    end
  end

  test "standalone date suffixes do not permit two offsets or malformed values" do
    for invalid <- ~w(2025-01-01+14:01 2025-01-01-15:00 2025-01-01+01:60 2025-01-01ZZ
                      2025-01-01Z+01:00 2025-02-29Z 1000000000-01-01 00123-01-01) do
      assert {:ok, nil} = FEEL.evaluate("date(d)", %{"d" => invalid})
      assert :error = FEEL.DateTime.parse_date(invalid)
    end

    assert :error = FEEL.DateTime.parse("2025-01-01ZT00:00:00Z")
  end
end
