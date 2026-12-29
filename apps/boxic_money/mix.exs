defmodule BoxicMoney.MixProject do
  use Mix.Project

  def project do
    [
      app: :boxic_money,
      version: "0.1.0",
      build_path: "../../_build",
      config_path: "../../config/config.exs",
      deps_path: "../../deps",
      lockfile: "../../mix.lock",
      elixir: "~> 1.20.0",
      description: "Optional ex_money values and operators for Boxic FEEL and DMN.",
      source_url: "https://github.com/koenusz/boxic",
      package: [
        files: ~w(lib mix.exs README.md LICENSE CHANGELOG.md),
        licenses: ["Apache-2.0"],
        links: %{"GitHub" => "https://github.com/koenusz/boxic"}
      ],
      docs: [
        main: "readme",
        source_ref: "boxic_money-v0.1.0",
        extras: ["README.md", "CHANGELOG.md"]
      ],
      deps: deps()
    ]
  end

  defp deps do
    local =
      File.dir?(Path.expand("../boxic_feel", __DIR__)) and
        System.get_env("BOXIC_MONEY_HEX_BUILD") not in ["1", "true"]

    [
      if(local, do: {:boxic_feel, in_umbrella: true}, else: {:boxic_feel, "~> 0.5.1"}),
      {:ex_money, "~> 6.3"},
      {:decimal, "~> 3.2"},
      {:ex_doc, "~> 0.38", only: :dev, runtime: false}
    ] ++ if(local, do: [{:boxic_dmn, in_umbrella: true, only: :test}], else: [])
  end
end
