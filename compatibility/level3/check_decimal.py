"""Cross-check decimal functions against an independent high-precision implementation."""
from decimal import Decimal as D, localcontext
import subprocess


def witnesses():
    with localcontext() as ctx:
        ctx.prec = 100
        for n in range(-27, 28):
            x = D(n) / 8
            yield f"exp({x})", x.exp()
        for scale in [-6176, -6144, -401, -1, 0, 1, 400, 6144]:
            for coef in ["1", "3", "9"]:
                x = D(coef + "e" + str(scale))
                yield f"log({x})", x.ln()
                yield f"sqrt({x})", x.sqrt()
        for x in [
            D("0.9999999999999999999999999999999999"),
            D("1.000000000000000000000000000000001"),
            D("1.5"),
            D("0.125"),
            D("1e400"),
        ]:
            yield f"log({x})", x.ln()
            for y in [D("-1.5"), D("0.25"), D("3.01"), D("1e-400")]:
                yield f"{x} ** ({y})", x**y


cases = list(witnesses())
runner = """
for line <- IO.stream(:stdio, :line) do
  {:ok, %Decimal{} = value} = Boxic.FEEL.evaluate(String.trim(line))
  IO.puts(Decimal.to_string(value, :scientific))
end
"""
result = subprocess.run(
    ["mix", "run", "--no-compile", "-e", runner],
    input="".join(expr + "\n" for expr, _ in cases),
    text=True,
    stdout=subprocess.PIPE,
    check=True,
)
lines = result.stdout.splitlines()
if len(lines) != len(cases):
    raise SystemExit(result.stdout[:300])
with localcontext() as ctx:
    ctx.prec = 34
    for (expr, expected), line in zip(cases, lines):
        if +expected != D(line):
            raise SystemExit(f"{expr} produced {line}, expected {+expected}")
print(f"Verified {len(cases)} decimal results")
