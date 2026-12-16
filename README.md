<p align="center">
  <img src="https://raw.githubusercontent.com/altenwald/prisma/main/assets/prisma.png" alt="Prisma Logo" width="160">
</p>

# Prisma

> *"If a static analysis tool produces false positives, developers lose confidence and stop using it or disable the checks. When code is flagged as dead, you should be able to kill it with fire with absolute certainty."*
> — **Fernando "Brujo" Benavides & Laura M. Castro** (*Detecting Oxbow Code in Erlang Codebases with the Highest Degree of Certainty*)

Prisma is a static type analyzer for Erlang and Elixir. It combines success typing, gradual contract checking against `-spec` / `@spec` (including EEP-69 `-nominal` types), oxbow code detection, and modular `.pplt` (Prisma Persistent Lookup Table) files so dependencies are never re-analyzed on every build.

## Installation & Quick Start

### Rebar3 (Erlang)

Add Prisma to `rebar.config` and run `rebar3 prisma`:

```erlang
{project_plugins, [
    {prisma, "~> 0.2.15"}
]}.
```

```bash
rebar3 prisma
```

### Mix (Elixir)

Add Prisma to `mix.exs` and run `mix prisma`:

```elixir
def deps do
  [
    {:prisma, "~> 0.2.15", only: [:dev, :test], runtime: false}
  ]
end
```

```bash
mix prisma
```

### Standalone CLI

```bash
git clone https://github.com/altenwald/prisma.git
cd prisma
rebar3 escriptize
./_build/default/bin/prisma check
```

## Options & Configuration

CLI flags work across `rebar3 prisma`, `mix prisma`, and `prisma check`, and override project config:

| Flag | Config value | Description |
| :--- | :--- | :--- |
| `--mode` | `hybrid` \| `gradual` \| `discrepancy` | Analysis mode (default: `hybrid`) |
| `--format` | `human` \| `oneline` \| `json` | Output format (default: `human`) |
| `--no-color` / `--color` | `auto` \| `always` \| `never` | ANSI color control (respects `NO_COLOR`) |
| `--no-oxbow` | `true` \| `false` | Disable unused private function / parameter checks |
| `--pplt PATH` | `["custom.pplt"]` | Extra `.pplt` files to load |
| `--no-warnings` | — | Show errors only |
| `--warnings-as-errors` | — | Exit non-zero on warnings too |
| `--env ENV` | — | Target Mix environment (`mix prisma` only) |

Defaults can be configured in `rebar.config`:

```erlang
{prisma, [
    {mode, hybrid},
    {format, human},
    {oxbow, true},
    {color, auto},
    {pplts, ["custom.pplt"]}
]}.
```

Or in `mix.exs` under `project/0`:

```elixir
prisma: [
  mode: :hybrid,
  format: :human,
  oxbow: true,
  color: :auto,
  pplts: []
]
```

## Diagnostics & Exit Codes

- **Errors** (non-zero exit code `1`):
  - `discrepancy`: a call or clause that cannot succeed.
  - `unknown_function`: a call to a missing or unexported function.
  - `gradual_mismatch`: an implementation that contradicts its `-spec` / `@spec`.
  - `nominal_violation`: mixing incompatible `-nominal` types.
- **Warnings** (exit code `0` unless `--warnings-as-errors` is set):
  - `dead_code`: unreachable clauses or impossible guards.
  - `oxbow_code`: unused private functions or ignored parameters.
  - `handled_undef`: a call to a missing function inside a catch-all `try`.
- **Notes**:
  - Branches guarded by system checks (`erlang:function_exported/3`, `erlang:system_info(otp_release)`) only check the active branch on the host OTP version; skipped branches are counted on `stderr` (`prisma: N branches that depend on the system were not checked`). Calls inside a `try` catching `error:undef` or guarded by `code:ensure_loaded/1` / `os:type/0` are not flagged.

## Modular `.pplt` Files

Instead of a single monolithic PLT, Prisma keeps one `.pplt` per dependency and one per system release (`_build/otp_<release>.pplt`, `_build/elixir_<version>.pplt`).

For each locked dependency in `rebar.lock` or `mix.lock`, Prisma searches in order:
1. Any `*.pplt` shipped at the root of the dependency package (`deps/<app>/*.pplt` or `_build/*/lib/<app>/*.pplt`).
2. A cached `_build/<app>_<vsn>.pplt`.
3. Otherwise, it builds one from the dependency's BEAM files in `_build` and caches it there.

Shipped `.pplt` files include a source hash and OTP release tag. If the dependency sources on disk do not match or the OTP release is outside the current ±2 release window, Prisma ignores the stale `.pplt` with a notice and rebuilds it locally.

### Publishing a `.pplt` with a Library

Run the build command before publishing so your package ships `<app>_<vsn>.pplt` at its root:

```bash
rebar3 prisma build      # Erlang: compiles and writes <app>_<vsn>.pplt
mix prisma.build         # Elixir: compiles and writes <app>_<vsn>.pplt
prisma build             # Standalone: builds from compiled beams in _build
```

Include `my_lib_*.pplt` in your Hex package files:

```erlang
%% src/my_lib.app.src
{files, ["src", "include", "rebar.config", "README.md", "my_lib_*.pplt"]}
```

```elixir
# mix.exs
defp package, do: [files: ~w(lib mix.exs README* LICENSE* my_lib_*.pplt)]
defp aliases, do: ["hex.publish": ["prisma.build", "hex.publish"]]
```

## Language Server (`prisma_ls`)

Prisma ships a built-in LSP server (`prisma lsp`, `rebar3 prisma lsp`, `mix prisma.lsp`) that analyzes `.erl`, `.hrl`, `.ex`, and `.exs` ASTs in memory without loading bytecode or executing `-on_load` hooks.

See [LSP.md](LSP.md) for VS Code, Cursor, Zed, Emacs, and Neovim configuration.

## Documentation & Benchmarks

Measured on RabbitMQ (438,000+ lines of Erlang, 440 core modules, `hyperfine 2.0.0`, Apple M1, Erlang/OTP 29):

| Suite | Prisma | Dialyzer | Speedup | Peak RAM (Prisma vs Dialyzer) |
| :--- | :---: | :---: | :---: | :---: |
| **Broker Core** (`rabbit`, 234 modules) | **1.08 s** | 6.75 s | **6.3x** | **295.5 MiB** vs 405.1 MiB |
| **Full Core** (440 modules, 7 apps) | **3.02 s** | 17.27 s | **5.7x** | **536.0 MiB** vs 1,456.7 MiB |

- [TYPESYSTEM.md](TYPESYSTEM.md): type lattice, subtyping, opaque vs. nominal types, and soundness invariants.
- [DISCREPANCIES.md](DISCREPANCIES.md): correctness review, Dialyzer comparison, and benchmark telemetry.
- [GRADUAL.md](GRADUAL.md): gradual contract checking comparison against Gradualizer.

## Testing

```bash
rebar3 eunit
rebar3 proper
rebar3 cover
```

## License

Apache 2.0 — see [LICENSE](LICENSE).
