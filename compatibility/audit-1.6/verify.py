"""Reconcile saved results without the Boxic evaluator. Run with Python 3.9+."""
import collections
import csv
import gzip
import hashlib
import json
import re
import xml.etree.ElementTree as ET
from pathlib import Path

HERE = Path(__file__).resolve().parent
ROOT = HERE.parents[1]
summary = json.loads((HERE / "evidence.json").read_text())


def sha(b):
    return hashlib.sha256(b).hexdigest()


def read(name):
    raw = gzip.decompress((HERE / (name + ".json.gz")).read_bytes())
    assert sha(raw) == summary[name]["sha256"], name
    data = json.loads(raw)
    assert data["summary"] == summary[name]["summary"]
    rows = data["results"]
    counts = collections.Counter(r["status"] for r in rows)
    assert sum(counts.values()) == data["summary"]["total"]
    assert all(data["summary"][s] == n for s, n in counts.items())
    print(name, dict(counts))
    if name == "writer":
        return rows
    idx = {(r["case_file"], r["id"], r["decision"]): r for r in rows}
    assert len(idx) == len(rows)
    return idx


for schema in summary["schemas"]:
    path = ROOT / "apps/boxic_dmn/priv/schema" / ("dmn-" + schema["version"]) / schema["name"]
    assert sha(path.read_bytes()) == schema["packaged"]
    assert sha(path.read_bytes().replace(b"\r\n", b"\n")) == schema["normalized"]

pinned, upstream, derived, feel, dmn, writer = map(
    read, ("pinned", "upstream", "derived", "feel", "dmn", "writer")
)
assert not (feel.keys() & dmn.keys()) and pinned == {**feel, **dmn}
assert all(any(e["code"] == "lossy_serialization" for e in r["reason"]) for r in writer)
assert set(pinned) == set(derived)
assert all((r["actual"], r["status"]) == (derived[k]["actual"], derived[k]["status"])
           for k, r in pinned.items())
assert pinned.keys() <= upstream.keys()
assert len(upstream.keys() - pinned.keys()) == 34
assert sum(upstream[k]["status"] == "error" for k in pinned) == 12
errors = [(r["case_file"], r["id"], r["decision"], r["error"][0]["fields"]["code"]["value"])
          for r in upstream.values() if r["status"] == "error"]
assert errors == [tuple(s.split("\t")) for s in
                  (HERE / "upstream-errors.tsv").read_text().splitlines()[1:]]
assert sum(r["expected_error"] and r["status"] == "passed" and
           r["actual"] is None and r["error"] is None for r in pinned.values()) == 204
assert sum(not r["expected_error"] and r["status"] == "passed" and
           r["actual"] != r["expected"] for r in pinned.values()) == 80

vendor = ROOT / "vendor/dmn-tck"
assert (vendor / "PINNED_COMMIT").read_text().strip() == summary["pinned"]["metadata"]["dmn_tck_commit"]
models = list((vendor / "TestCases").rglob("*.dmn"))
assert len(models) == 160
for f in models:
    assert ET.parse(f).getroot().tag == "{https://www.omg.org/spec/DMN/20230324/MODEL/}definitions"
    assert b"B-FEEL" not in f.read_bytes()
documents = {}
for f in (vendor / "TestCases").rglob("*.xml"):
    node = ET.parse(f).getroot()
    if node.tag.endswith("testCases"):
        documents[f.relative_to(vendor).as_posix()] = len(node.findall(".//{*}resultNode"))
assert collections.Counter(k[0] for k in pinned) == documents

rows = [line.split("\t") for line in (HERE / "probes.tsv").read_text().splitlines()[1:]]
assert all(len(r) == 6 and r[-1] == '""' and ":raised" not in r[4] for r in rows)
outcomes = {(i, d, s, x): v for i, d, s, x, v, log in rows}
assert len(rows) == len(outcomes)
declared = (ROOT / "apps/boxic_feel/lib/boxic/feel/builtins.ex").read_text()
names = set(re.search(r"@builtins ~w\((.*?)\)", declared, re.S)[1].split())
for d in ("feel", "b_feel"):
    probed = {x.split("(")[0].replace("date and time", "date_time").replace(" ", "_")
              for i, dialect, s, x in outcomes if i == "F" and dialect == d}
    assert names == probed, names ^ probed
for (i, d, s, x), v in outcomes.items():
    if s == "ast":
        assert outcomes[i, d, "source", x] == v
print(len(rows), "observations,", len(names), "built-ins per dialect")

# Independent expectations for selected deviations. Fail on changed outcomes
# so remediations prompt a fresh review instead of silently rewriting history.
def number(n):
    return '{:ok, Decimal.new("' + str(n) + '")}'


for d in ("feel", "b_feel"):
    for policy in ("RULE ORDER", "OUTPUT ORDER"):
        assert outcomes["A08", d, "table", policy + " default"] != number(2)
        assert outcomes["A08", d, "table", policy + " none"] != "{:ok, nil}"
    for arg in ("named clash", "default clash"):
        assert "duplicate_name" in outcomes["I", d, "load", arg]
    assert outcomes["I", d, "load", "no clash"] == number(1)
    for x, expected in (("not(1,2)", 8), ("not(2,3)", 7), ("max([1, 0])", 7)):
        assert outcomes["UT", d, "table", x] != number(expected)
    for i, x, expected in (("S1", "é", 2), ("S5", "a👋🏽", 3)):
        assert len(x) == expected
        assert outcomes[i, d, "source", 'string length("' + x + '")'] != number(len(x))
    for surface in ("source", "ast", "decision", "service", "bkm"):
        assert outcomes["N0", d, surface, "sum(list: [10,5])"] != number(sum([10, 5]))
    for fn in ("sum", "count", "mean", "max", "min"):
        assert outcomes["L", d, "source", fn + "(list: [1,3])"] != outcomes["L", d, "source", fn + "([1,3])"]
    assert outcomes["N0p", d, "source", "sum([10,5])"] == number(15)
    for key in ("dates", "type", "div"):
        assert outcomes["D", d, "decision", key+" strict"] == outcomes["D", d, "decision", key+" lenient"]
    assert outcomes["A06", d, "source", "if true then 5 else 1 / 0"] == number(5)
    assert outcomes["A08", d, "table", "SUM default"] == number(2)
    assert outcomes["A08", d, "table", "SUM none"] == "{:ok, nil}"


# These counts describe the selected obligations, not the size of the standard.

with (HERE / "register.tsv").open() as source:
    register = list(csv.DictReader(source, delimiter="\t"))
assert all(None not in r and all(r.values()) for r in register)
assert [r["id"] for r in register] == [f"R{n:02}" for n in range(1, 78)]
statuses = ("verified", "deviation", "unverified", "interpretation open", "inapplicable")
assert all(r["status"] in statuses for r in register)
for field in ("clause", "owner"):
    groups = collections.defaultdict(collections.Counter)
    for r in register:
        groups[r[field].split(".")[0]][r["status"]] += 1
    print(field, *statuses)
    for group, counts in groups.items():
        print(group, *(counts[s] for s in statuses))
assert all(outcomes["T", d, "decision", "scalar"] == '{:ok, {:ok, Decimal.new("-1")}}'
           for d in ("feel", "b_feel"))
assert all("arity_error" in v for (i,d,s,x), v in outcomes.items() if i in ("N2","N3"))
assert all("invalid_syntax" in v for (i,d,s,x), v in outcomes.items() if i in ("Q2","C4"))
assert all(outcomes["M", d, "decision", "missing"] == '{:error, {:missing_input, "amount"}}'
           for d in ("feel", "b_feel"))

with (HERE / "tables.tsv").open() as source:
    tables = list(csv.DictReader(source, delimiter="\t"))
assert [int(t["table"]) for t in tables] == list(range(1, 112))
assert all(set(t["related_reviews"].split()) <= {r["id"] for r in register} for t in tables)
export = outcomes["V", "both", "writer", "single output"]
assert export.startswith("{:ok, :ok,") and " name=" in export and " typeRef=" in export
assert len(rows) == 799
print(collections.Counter(r["status"] for r in register))
print("Snapshot checks passed. These checks reproduce known deviations.")
