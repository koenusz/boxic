# Run from the repository root with MIX_ENV=test mix run --no-start scripts/check_level3_views.exs
# Only this temporary test page includes JavaScript. View.html/1 remains script-free.
defmodule ViewCheck do
  def run do
    chrome =
      System.get_env("CHROME") ||
        Enum.find_value(~w(google-chrome chromium chromium-browser), &System.find_executable/1) ||
        raise "Set CHROME to a local Chromium executable"

    dir =
      Path.join(
        System.tmp_dir!(),
        "boxic-view-" <> Base.url_encode64(:crypto.strong_rand_bytes(12))
      )

    File.mkdir!(dir)

    try do
      imported = """
      <definitions xmlns="https://www.omg.org/spec/DMN/20240513/MODEL/" namespace="urn:partner" name="Partner">
        <decision name="Foreign price" id="p"><variable name="Foreign price"/></decision>
      </definitions>
      """

      {:ok, page} = Boxic.DMN.View.html(model(), imports: %{"urn:partner" => imported})
      path = Path.join(dir, "view.html")
      # Chrome enforces a minimum outer window width. Use an iframe to
      # measure the actual layout at phone widths, independent of that limit.
      src = page |> String.replace("&", "&amp;") |> String.replace("'", "&#39;")

      for width <- [390, 768, 1280] do
        File.write!(
          path,
          "<!doctype html><iframe width=#{width} height=900 srcdoc='#{src}'></iframe>" <> probe()
        )

        args = [
          "--headless",
          "--disable-background-networking",
          "--no-first-run",
          "--user-data-dir=#{dir}/profile",
          "--window-size=#{width},900",
          "--dump-dom",
          "file://" <> URI.encode(path)
        ]

        {dom, status} = System.cmd(chrome, args)

        unless status == 0 and String.contains?(dom, "<output>PASS #{width}</output>") do
          raise "View failed at #{width}px: #{inspect(Regex.run(~r/<output>.*?<\/output>/s, dom))}"
        end

        IO.puts("DMN view passed at #{width}px")
      end
    after
      File.rm_rf!(dir)
    end
  end

  defp model do
    """
    <definitions xmlns="https://www.omg.org/spec/DMN/20240513/MODEL/" namespace="urn:pricing" name="Pricing">
      <import name="Partner" namespace="urn:external" importType="https://www.omg.org/spec/DMN/20240513/MODEL/"/>
      <import name="Catalog" namespace="urn:partner" importType="https://www.omg.org/spec/DMN/20240513/MODEL/"/>
      <inputData name="Age" id="x"/>
      <businessKnowledgeModel name="Category" id="c">
        <encapsulatedLogic><formalParameter name="age"/><literalExpression><text>age &gt; 18</text></literalExpression></encapsulatedLogic>
      </businessKnowledgeModel>
      <knowledgeSource name="Guidelines" id="g"/>
      <decision name="Price" id="p">
        <informationRequirement id="info"><requiredInput href="#x"/></informationRequirement>
        <knowledgeRequirement><requiredKnowledge href="#c"/></knowledgeRequirement>
        <authorityRequirement><requiredAuthority href="#g"/></authorityRequirement>
        <decisionTable hitPolicy="FIRST">
          <input><inputExpression><text>Age</text></inputExpression><inputValues><text>[0..100]</text></inputValues></input>
          <output name="Rate"><outputValues><text>1, 2</text></outputValues><defaultOutputEntry><text>2</text></defaultOutputEntry></output>
          <output name="Code"/>
          <annotation name="Basis"/>
          <rule><inputEntry><text>&lt;18</text></inputEntry><outputEntry><text>1</text></outputEntry>
            <outputEntry><text>"A"</text></outputEntry><annotationEntry><text>Reduced</text></annotationEntry></rule>
          <rule><inputEntry><text>-</text></inputEntry><outputEntry><text>2</text></outputEntry>
            <outputEntry><text>"B"</text></outputEntry><annotationEntry><text>Regular</text></annotationEntry></rule>
        </decisionTable>
      </decision>
      <decision name="Total" id="total">
        <informationRequirement><requiredDecision href="urn:external#p"/></informationRequirement>
        <context>
          <contextEntry><variable name="selected"/>
            <filter>
              <in><list><literalExpression><text>1</text></literalExpression><literalExpression><text>2</text></literalExpression></list></in>
              <match><literalExpression><text>item &gt; 1</text></literalExpression></match>
            </filter>
          </contextEntry>
          <contextEntry>
            <conditional>
              <if><decisionTable outputLabel="if"><output/><rule><outputEntry><text>true</text></outputEntry></rule></decisionTable></if>
              <then><invocation><literalExpression><text>Category</text></literalExpression>
                <binding><parameter name="age"/><literalExpression><text>Age</text></literalExpression></binding>
              </invocation></then>
              <else><literalExpression><text>false</text></literalExpression></else>
            </conditional>
          </contextEntry>
        </context>
      </decision>
      <decisionService name="Quote" id="s"><outputDecision href="#total"/><encapsulatedDecision href="#p"/></decisionService>
      <decisionService name="Simple"><outputDecision href="#p"/></decisionService>
      <decisionService name="Combined"><outputDecision href="urn:partner#p"/><encapsulatedDecision href="#p"/></decisionService>
      <decision name="Report"><knowledgeRequirement><requiredKnowledge href="#s"/></knowledgeRequirement></decision>
      <decision name="Whitespace"><variable name="Whitespace" typeRef="number"/>
        <decisionTable>
          <input><inputExpression><text>"A  B"</text></inputExpression></input><output/>
          <rule><inputEntry><text>"A  B"</text></inputEntry><outputEntry><text>2</text></outputEntry></rule>
          <rule><inputEntry><text>"A B"</text></inputEntry><outputEntry><text>3</text></outputEntry></rule>
        </decisionTable>
      </decision>
      <dmndi:DMNDI xmlns:dmndi="https://www.omg.org/spec/DMN/20230324/DMNDI/">
        <dmndi:DMNDiagram>
          <dmndi:DMNEdge dmnElementRef="info"><dmndi:DMNLabel><dmndi:Text>Years at start date</dmndi:Text></dmndi:DMNLabel></dmndi:DMNEdge>
          <dmndi:DMNShape dmnElementRef="p"><dmndi:DMNLabel><dmndi:Text>Retail price</dmndi:Text></dmndi:DMNLabel></dmndi:DMNShape>
        </dmndi:DMNDiagram>
        <dmndi:DMNDiagram><dmndi:DMNShape dmnElementRef="p"><dmndi:DMNLabel><dmndi:Text>Alternate</dmndi:Text></dmndi:DMNLabel></dmndi:DMNShape></dmndi:DMNDiagram>
      </dmndi:DMNDI>
    </definitions>
    """
  end

  defp probe do
    ~S"""
    <output></output><script>
    window.addEventListener("load", () => {
    const frame = document.querySelector("iframe").contentWindow;
    const one = selector => frame.document.querySelector(selector);
    const all = selector => Array.from(frame.document.querySelectorAll(selector));
    const box = el => el.getBoundingClientRect();
    function check(ok, label) { if (!ok) throw Error(label); }
    try {
      check(frame.document.documentElement.scrollWidth <= frame.innerWidth, "page width");
      for (const el of all("figure, .shape, .logic")) {
        check(el.scrollWidth <= el.clientWidth + 1, "overflow " + el.innerText);
      }
      check(all(".edge").length === 4 && one("figcaption").innerText === "Years at start date", "edge count or caption");
      for (const arrow of all(".edge .arrow")) {
        const a = box(arrow), b = box(arrow.previousElementSibling), c = box(arrow.nextElementSibling);
        check(Math.abs(b.right - a.left) <= 1 && Math.abs(a.right - c.left) <= 1, "disconnected edge");
      }
      check(one(".single .decision").innerText.includes("Total") && one(".single + p").innerText.includes("urn:external#p"), "foreign reference");
      const [quote, simple, combined] = all(".service");
      const [remote, local] = combined.querySelectorAll(".decision");
      const boundary = box(combined.querySelector("hr"));
      check(remote.innerText === "Foreign price" && !remote.querySelector("a") && local.innerText.includes("Retail price"), "service namespace");
      check(box(remote).bottom < boundary.top && box(local).top > boundary.bottom, "imported partition");
      const divider = box(quote.querySelector("hr"));
      const [output, internal] = Array.from(quote.querySelectorAll(".decision"), box);
      check(output.bottom < divider.top && internal.top > divider.bottom && !simple.querySelector("hr"), "partition");
      check(one(".edge .decisionService i").innerText === "+" && !one(".service .decisionService"), "collapse");
      const link = one(".edge .decision a");
      check(link.innerText === "Retail price" && one(link.hash).innerText === "Price", "logic link");
      for (const title of all(".title")) {
        check(Math.abs(box(title).bottom - box(title.nextElementSibling).top) <= 1, "name box");
      }
      const [table, nested, whitespace] = all(".rules");
      const [heading, first, second] = Array.from(whitespace.querySelectorAll(".in"), el => el.innerText);
      check(heading === '"A  B"' && first === heading && second === '"A B"', "literal whitespace");
      check(table.rows[0].cells[0].rowSpan === 2 && table.querySelector("u").innerText === "2", "domains");
      for (const el of table.querySelectorAll(".in+.out,.out+.note")) {
        check(getComputedStyle(el).borderLeftStyle === "double", "column boundary");
      }
      check(getComputedStyle(table.rows[1].cells[0]).borderBottomStyle === "double", "rule boundary");
      check(nested.closest("tr").cells[0].innerText === "if" && nested.closest("tr").nextElementSibling.querySelector("table").rows[1].cells[0].innerText === "age", "conditional and invocation");
      check(one(".function th").innerText === "F" && one(".function tr+tr td").colSpan === 2, "function");
      check(getComputedStyle(one(".items tr+tr td")).borderTopStyle === "double", "list divider");
      check(all(".filter th").map(el => el.innerText).join("") === "[]", "filter brackets");
      document.querySelector("output").textContent = "PASS " + frame.innerWidth;
    } catch (error) { document.querySelector("output").textContent = error.message; }
    });
    </script>
    """
  end
end

ViewCheck.run()
