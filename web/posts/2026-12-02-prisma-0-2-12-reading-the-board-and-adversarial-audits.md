id              : prisma-0-2-12-reading-the-board-and-adversarial-audits
date            : 2026-12-02
updated         : 2026-12-02
title           : Reading the Board for v0.2.12: From Reactive Fixes to Adversarial Audits
subtitle        : How a second wave of nine sharp bug reports pushed us to anticipate the next moves with three internal soundness audits and a 37-scenario Elixir property suite
author          : Manuel Rubio
category        : Type Systems
group           : internals
tags            : erlang, elixir, prisma, type-systems, gradual-typing, proper, testing, diagnostics, security
project         : prisma
repo            : https://github.com/altenwald/prisma
summary         : The story behind Prisma v0.2.12—how nine new community issues (#26–#34) revealed a pattern, why we ran three adversarial audit rounds to anticipate the next round of edge cases, and what changed in the analyzer.

Every codebase eventually meets a reviewer who tests it the way a strong chess player tests an opening: not with random moves, but with quiet, forcing questions that probe the exact boundary between what you *claim* to check and what you actually verify.

Shortly after publishing `v0.2.11`—which had already resolved an earlier wave of nine issues (`#17`–`#25`)—a second wave of nine issues (`#26`–`#34`) arrived from the same reviewer. Once again, we want to start by **thanking our reviewer**: every single report was minimal, reproducible, fair, and grounded in real Elixir and Erlang semantics. That kind of feedback is rare, and it makes Prisma meaningfully stronger with every round.

<!--more-->

This time, though, fixing the nine issues one by one wasn't enough. Looking at both waves side by side, it was clear we had been playing reactively—responding to each move after it landed on the board. For **`v0.2.12`**, we decided to change our approach: **read the pattern, step back, and try to see two or three moves ahead.**

---

## 1. Reading the Pattern Behind `#26`–`#34`

When you line up `#17`–`#25` next to `#26`–`#34`, the reviewer's strategy jumps off the page. Each issue tests a clean **`good` vs `bad` pair** across four pillars of Prisma's public contract:

1. **PPLT Cache & CLI Integrity (`#26`, `#27`):**
   - In `v0.2.11` (`#20`), recompiling a dependency's code invalidated its cached `.pplt`. In `#26`, the reviewer kept the function body identical and changed **only `@spec`**—exposing that `:beam_lib.md5/1` ignores `debug_info` chunks.
   - In `v0.2.11` (`#25`), Mix gained `--otp-app`. In `#27`, passing an unavailable `--otp-app` silently fell back to an empty table in `prisma:resolve_lock_pplt/1` instead of failing with an error.
2. **Direct `elixir_v1` AST Lowering (`#28`, `#30`, `#31`):**
   - `#17` separated `Helper.val()` from `m.k`. `#28` asked what happens when the module is in a **variable** (`mod.version()` with parentheses vs `map.version` with `no_parens: true`).
   - `v0.2.11` added `with` support. `#30` tested a **two-generator `with/else`** where the first and second generators fail differently into a shared `else` clause—catching a false `dead_code` caused by duplicating `else` in each generator's `case`.
   - `#22` fixed valid `<<x::size(eight())>>`. `#31` flipped the width to `:bad` (`<<x::size(invalid())>>`) and caught that segment widths weren't type-checked against `integer()`.
3. **Always-Failing BIFs (`#34`):**
   - `hd([])` passed even with OTP tables loaded because `{improper_list, any, any}` in Prisma's type lattice is consistent with `nil`.
4. **Overloaded Specs, Missing Functions, and Stdlib Precision (`#29`, `#32`, `#33`):**
   - `#23` caught overloaded `@spec` returns outside the union of all branches. `#32` swapped the returns *between* the two branches (`:integer` returning `<<7>>` while `:binary` returned `<<1>>`).
   - `#33` called a missing function in another analyzed Elixir module and passed cleanly because `unknown_function_warnings/4` skipped `elixir` modules altogether.
   - `#29` showed `Keyword.split(opts, [:name])` losing `{:name, atom()}` before `GenServer.start_link/3`.

Fixing these nine was straightforward—**`beam_fingerprint/1`** hashing full `.beam` bytes (`#26`), propagating `resolve_project_pplts/2` errors (`#27`), checking `no_parens` + module-typed receivers (`#28`), routing `with` failures to a single shared `else` `case` (`#30`), checking bitstring segment sizes (`#31`), per-branch overload checking (`#32`), Elixir `exports` verification (`#33`), explicit `hd([])`/`tl([])` checks (`#34`), and specializing `Keyword.split/2` (`#29`).

The real question was: **if we stop here, what would `#35`–`#43` look like?**

---

## 2. Turning the Tables: Three Rounds of Adversarial Audits

Instead of waiting for a third wave of reports, we turned the problem around. We ran **three consecutive adversarial audit rounds**, instructing a dedicated soundness-analyst pass to probe compiled `prisma` binaries with minimal Erlang and Elixir reproducers—specifically trying to break our own fixes and explore untouched corners of the AST and type engine.

At the same time, we expanded [`test/prop_prisma_elixir.erl`](https://github.com/altenwald/prisma/blob/main/test/prop_prisma_elixir.erl) from testing only valid/invalid `@spec`s on 9 constructs into a **37-scenario negative and compound property suite** (`prop_elixir_negative_and_compound_cases/0`) that compiles real Elixir modules with `'Elixir.Code':compile_string/1`, runs them, and asserts the exact expected diagnostic (`discrepancy`, `gradual_mismatch`, `unknown_function`, `opacity_violation`, or zero `dead_code`).

Here is what the three audit rounds uncovered before shipping `v0.2.12`:

### Round 1: Functions, Captures, Binary Patterns, and Multi-Element Cons
* **Anonymous `fn`/`fun` and captures (`&Mod.fun/n`, `fun m:f/a`):** `{'fun', ...}` previously returned `any`, so `f.(1, :bad)` or calling a 1-arg `fun` with 2 args produced zero warnings—and in Elixir, `fn x, y when ... -> ... end` dropped intermediate parameters (`Pat = hd(ArgsAndGuard)`). Now `infer_fun_expr` types `fun`s as `{fun_type, Args, Ret}` and validates call arity and arguments; remote captures register call sites so missing or private targets emit `unknown_function`.
* **`erlang:apply/3` with static MFA and arg list:** now resolves directly to the target call.
* **Elixir binary patterns `<<x::8, rest::binary>>`:** `translate_pattern({'<<>>', ...})` previously returned an empty `{bin, Anno, []}`, typing `rest` as `any`. It now translates every segment and type specifier.
* **Elixir `[a, b | tail]`:** `translate_expr` and `translate_pattern` only matched 1-element cons (`[{'|', _, [H, T]}]`), emitting phantom `'|'/2` calls on `[1, 2 | t]` and dropping `t` in patterns. Both now lower recursively.
* **`case` opaque deconstruction, BIFs, and comprehensions:** added `opacity_violation` checks to `infer_case`, caught `binary_part/2,3`, `bnot`, right-hand operands of `--`, `length([1 | 2])`, `map_get` on closed exact maps, and validated list/bitstring generators in comprehensions (`for` / `lc` / `bc`).
* **`otp_apps` without `project_root`:** `prisma:analyze_beams/2` now resolves `otp_apps` even when `project_root` is omitted.

### Round 2: Closures, `named_fun`, Exact Map Updates, `for`, and `path:` Deps
* **Closures and recursive `named_fun`s:** `infer_fun_expr` now preserves the enclosing `Env` (`X = :not_int, f = fn -> X end`), and `infer_named_fun_expr` runs a two-pass seed so recursive `fun Loop(0) -> ok; Loop(X) -> Loop(X - 1) end` doesn't collapse `ok | any` to `any`.
* **`@opaque` in function heads and structs:** `infer_clause` now checks opaque deconstruction on head patterns against `SeedArgs`, and `find_opaque_deconstruction` descends into `{map, _, Fields}`.
* **Exact map updates (`%{m | b: 2}` / `M#{b := 2}`):** `exact_map_update_warnings/4` flags `badkey` when updating a non-existent key on a closed non-struct map.
* **`for` with `into: %{}` and `reduce:`:** comprehensions now propagate element types (and `nonempty_list` when all generators are non-empty with irrefutable patterns and no filters), `maps:from_list/1` infers `{map, ...}`, and `lists:foldl/3` propagates `InitType` and element types into the reducer.
* **Mix `path:` dependencies:** `discover_local_path_deps/3` discovers and caches local dependencies in `_build/<env>/lib/` even when they have no `mix.lock` entry.
* **`Map.fetch!/2`, `Map.get/2,3`, `Keyword.get/2,3`, and `binary:part/3` bounds:** specialized value lookup and out-of-bounds literal slice detection (including Elixir's nested `<<"hi">>` AST).

### Round 3: Last Checks on the Endgame
By Round 3, **zero critical issues** remained, and five final medium/low gaps were closed cleanly:
* **`Map.put/3`, `Map.merge/2`, `Map.delete/2`, `Keyword.fetch!/2`, and `Access.get/2` (`m[:k]`).**
* **`try/rescue e in ExceptionMod`:** `translate_try_catch_clause/2` binds `e` to the exception struct with `message :: binary()`.
* **`iolist_to_binary/1` (`for <<...>>, into: <<>>`), `erlang:apply/2`, and `receive ... after Timeout` validation (`non_neg_integer() | infinity`).**

---

## 3. Keeping the Clock Under Control: Verification & Benchmarks

Adding deeper inference (especially typing `fun` closures and `lists:foldl/3`) meant we also had to check the clock. After a first benchmark run showed extra overhead from double-passing `fun` bodies and doing an extra module lookup on every Erlang remote call, we unified `infer_fun_expr` into a single pass and restricted the private-export lookup to `Elixir.*` callees.

Measuring `v0.2.12` against `v0.2.11` with `hyperfine --runs 5 --warmup 1`:

| Corpus | `v0.2.11` | `v0.2.12` | Delta |
| :--- | :---: | :---: | :---: |
| **`prisma`** (17 modules, `from_beams` + `check_pplt`) | 195 ms | **192 ms** | **~0%** |
| **`rabbit`** (234 modules, CLI `prisma check`) | 1.722 s / 379.8 MiB | **2.139 s** / **353.5 MiB** | **+24% time** / **-6.7% RAM** |

On the 234-module `rabbit` corpus, `v0.2.12` uses **6.7% less peak memory** than `v0.2.11` and remains **~3.2× faster than Dialyzer** (6.75 s), while catching an entire class of Elixir and Erlang bugs that previously slipped through silently.

And the test and documentation checks for `v0.2.12`:
* `rebar3 eunit`: **314/314 tests passing**
* `rebar3 proper`: **20/20 properties passing** (`100/100` on both Elixir properties)
* `rebar3 ex_doc`: **0 warnings** (after fixing EDoc `` `...' `` inline quotes and doc references)
* Self-check (`prisma check _build/default/lib/prisma/ebin`): **0.398 s, 0 warnings**

Once again, thank you to our reviewer for pushing Prisma to become much sharper—this release is as much a product of that scrutiny as of our own audit loop. If you hit anything new on `v0.2.12`, keep the moves coming!
