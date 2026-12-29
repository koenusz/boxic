"""Recheck native observations and enumerate every legacy comparator allowance."""
import collections
import gzip
import json
import re
import sys
from decimal import Decimal
from pathlib import Path

HERE = Path(__file__).resolve().parent


def require(condition, detail):
    if not condition:
        raise SystemExit(f"Level 3 regression: {detail}")


def probes(path):
    data = re.sub(r"\d\d:\d\d:\d\d\.\d{3} \[warning\] ", "", path.read_text())
    # CaptureLog truncates the 100 concurrent messages and their order varies.
    lines = [line.rsplit("\t", 1)[0] + "\t<parallel log omitted>" if line.startswith("P\tboth\tparallel\t")
             else line for line in data.splitlines()]
    require(len(lines) == 800, "expected 799 observations plus header")
    expected = (HERE / "probes.tsv").read_text().splitlines()
    require(len(expected) == len(lines), "probe count")
    for line, saved in zip(lines, expected):
        require(line == saved, f"{line} differs from {saved}")
        key, dialect, surface, arg, result, log = line.split("\t")
        require("{:raised," not in result, line)
        if key == "C3" and dialect == "feel":
            require(result == '{:ok, Decimal.new("3")}' and log == '""', line)
        if key == "C5" and dialect == "feel":
            require(result == '{:ok, [Decimal.new("2")]}' and log == '""', line)
        if key == "D":
            if dialect == "feel":
                strict = arg.endswith("strict")
                value = "nil" if strict else '[nil, nil, Decimal.new("3")]'
                require(result == "{:ok, " + value + "}", line)
                require(log.count("FEEL error") == (1 if strict else 2), line)
            else:
                require(log.count("FEEL warning") == 2, line)
        if key in ("I", "H", "UT", "A07"):
            value = {"I": 1, "H": 7, "UT": 8 if arg == "not(1,2)" else 7, "A07": 3}[key]
            require(result == '{:ok, Decimal.new("%s")}' % value, line)
        if key == "T":
            require(result == "{:ok, {:ok, nil}}" and "result_binding" in log, line)
        if key == "V":
            require('classification_output' in result and "typeRef" not in result and "name=" not in result, line)
        if key == "A08" and arg.endswith(("none", "default")):
            value = "nil" if arg.endswith("none") else 'Decimal.new("2")'
            require(result == "{:ok, " + value + "}", line)
    print("799 native observations match")


def classify(expected, actual, group):
    if expected == actual:
        return set()
    if isinstance(expected, list) and isinstance(actual, list):
        require(len(expected) == len(actual), group)
        return set().union(*(classify(x, y, group) for x, y in zip(expected, actual)))
    if isinstance(actual, dict) and actual.get("type") == "number":
        if isinstance(expected, str):
            require(group == "0019-flight-rebooking" and Decimal(expected) == Decimal(actual["value"]), group)
            return {"untyped number"}
        require(expected["type"] == "number", group)
        a, b = Decimal(expected["value"]), Decimal(actual["value"])
        if a == b:
            return {"scale or signed zero"}
        require(abs(a - b) <= max(abs(a), abs(b), 1) * Decimal("1e-12"), group)
        return {"decimal tolerance"}
    if isinstance(expected, dict) and isinstance(actual, dict):
        require(expected.keys() == actual.keys(), group)
        if actual.get("type") == "duration":
            require(Decimal(expected["seconds"]) == Decimal(actual["seconds"]), group)
            require(dict(expected, seconds=0) == dict(actual, seconds=0), group)
            return {"duration scale"}
        return set().union(*(classify(expected[k], actual[k], group) for k in expected))
    require(group == "0015-all-any" and isinstance(actual, bool) and expected == str(actual).lower(), group)
    return {"untyped boolean"}


def differences(report):
    rows = json.loads(report)["results"]
    return [(r["case_file"], r["id"], r["decision"], sorted(classes))
            for r in rows if r["status"] == "passed" and not r["expected_error"]
            if (classes := classify(r["expected"], r["actual"], r["group"]))]


if __name__ == "__main__":
    args = sys.argv[1:]
    probes(Path(args[0]) if args else HERE / "probes.tsv")
    require(len(args) <= 3, "usage: check.py [probes.tsv [pinned.json [comparison.json]]]")
    labels = ["pinned", "comparison"]
    for index, label in enumerate(labels[:len(args) - 1] if args else labels, start=1):
        archived = gzip.decompress((HERE / f"{label}.json.gz").read_bytes())
        baseline = differences(archived)
        if args:
            current = differences(Path(args[index]).read_bytes())
            require(current == baseline, f"{label} comparator allowances changed")
        print(label, len(baseline), collections.Counter(c for *_, classes in baseline for c in classes))
