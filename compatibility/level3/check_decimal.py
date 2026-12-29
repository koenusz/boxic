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

        # Table 76. Use analytic cancellation and exact integer ratios
        # rather than rounding the intermediate sum in the reference code.
        for scale in [100, 400, 3100, 5000, 6143, 6144]:
            x = D(f"9e{scale}")
            for n in [1, 3, 7, 11]:
                yield f"sum([{x},{n},-{x}])", D(n)
                yield f"mean([{x},{n},-{x}])", D(n) / 3
                yield f"median([0,{x},{x},{x}])", x
                yield f"product([1e{scale},1e{scale},1e-{scale},{n},1e-{scale}])", D(n)
            for exponent in [scale, -scale]:
                unit = D(f"1e{exponent}")
                for a, b, c in [(1, 2, 3), (2, 3, 7), (0, 0, 5), (1, 4, 9)]:
                    # Sample variance from pairwise differences.
                    squares = (a-b)**2 + (b-c)**2 + (c-a)**2
                    yield f"stddev([{a*unit},{b*unit},{c*unit}])", (D(squares) / 6).sqrt() * unit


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
    ctx.Emin, ctx.Emax = -6143, 6144
    for (expr, expected), line in zip(cases, lines):
        if +expected != D(line):
            raise SystemExit(f"{expr} produced {line}, expected {+expected}")
print(f"Verified {len(cases)} decimal results")
