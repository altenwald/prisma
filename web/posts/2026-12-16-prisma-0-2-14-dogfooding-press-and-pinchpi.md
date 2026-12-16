id              : prisma-0-2-14-dogfooding-press-and-pinchpi
date            : 2026-12-16
updated         : 2026-12-16
title           : Dogfooding Prisma v0.2.14: Turning 48 Elixir False Positives into Zero on Press (and Auditing PinchPi)
subtitle        : What running Prisma against two real-world BEAM codebases revealed about open struct patterns, guarded `with`, `any` narrowing, and property-based testing
author          : Manuel Rubio
category        : Releases
group           : releases
tags            : erlang, elixir, prisma, release, v0.2.14, proper, gradual-typing, dogfooding
project         : prisma
repo            : https://github.com/altenwald/prisma
summary         : How dogfooding Prisma on Press (Elixir) and PinchPi (Erlang) uncovered six real analyzer bugs, how expanding prop_prisma_elixir caught a seventh bug on the spot, and what shipped in v0.2.14.

Unit tests and synthetic property generators are great at catching the bugs you already know how to imagine. Real codebases are much better at catching the idioms you forgot to model.

Over the last week, we released **Prisma `v0.2.13` and `v0.2.14`** after putting the analyzer through two very different real-world BEAM projects:

- **[Press](https://github.com/altenwald/press)**: an Elixir HTML/CSS-to-PDF rendering engine full of structs, `with` chains, `Range` comprehensions, regex callbacks, and binary PNG/PDF parsing.
- **[PinchPi](https://github.com/altenwald/pinchpi)**: an Erlang PHP interpreter with heavy pattern matching across AST structs and gradual `-spec` contracts.

Running Prisma on **Press** initially triggered **~48 false positives** in `hybrid` mode. By the time **`v0.2.14`** shipped, Press ran cleanly with **0 warnings in 1.07 seconds**, and **PinchPi** confirmed 15 genuine `-spec` mismatches, unreachable tuple clauses, and unused parameters.

<!--more-->

---

## 1. Six Root-Cause Bugs Exposed by Press

Every single false positive on Press traced back to six concrete gaps in how Prisma modeled Elixir and Erlang patterns:

1. **Open struct patterns (`bind_map_pat_fields`):**
   In Elixir, matching `%Box{} = b` or `%Node{element: %{tag: "table"}} = node` only asserts the `__struct__` tag and the matched fields—any other fields on the struct still exist at runtime. Prisma was building a **closed** map `{map, [{exact, '__struct__', ...}]}` without `{assoc, any, any}`, causing every subsequent `b.children` or `node.computed` (`erlang:map_get/2`) to fail with *"key is not present in map"*.

2. **`fun_type` vs. `fun_any_args` in `meet_non_numeric/2`:**
   Elixir specs like `Regex.replace/3` accept `(... -> String.t())`. Prisma already knew how to subtype `{fun_type, Args, Ret1} <: {fun_any_args, Ret2}`, but `meet_non_numeric/2` was missing the symmetric clause and returned `none` whenever a known-arity callback like `&decode_match/2` was passed.

3. **`for` comprehensions over `Enumerable` (`Range`, maps, structs):**
   In Erlang, `[X || X <- Src]` requires a `list()`. In Elixir, `for i <- 0..n` iterates over `%Range{}` (and any `Enumerable` such as maps or structs). Prisma now accepts `any_map` in Elixir `for` generators and infers `integer()` as the element type for `%Range{}`.

4. **Guarded `with` patterns and `is_nil/1`:**
   `with tv when not is_nil(tv) <- expr do ... else nil -> ... end` was dropping the `'when'` guard during Elixir AST translation and lacked `is_nil/1` / `not (X == nil)` refinement, leaving `tv` un-narrowed (`float() | nil`) and triggering false `dead_code` warnings on the `else` branch.

5. **Positional tuple subtraction in `case`:**
   Given `{float() | nil, float() | nil}`, matching `{nil, _}` and `{_, nil}` before `{wv, hv}` left `wv` and `hv` as `float() | nil`. Teaching `subtract_covered/2` to subtract a single non-`any` tuple position turns `{wv, hv}` into `{float(), float()}` automatically.

6. **Local `any` narrowing in `constrain_ast_var/3`:**
   In `Press.Image.PNG`, a local variable `w` extracted from an untyped map (`any`) was multiplied in `w * bpp`. `constrain_ast_var/3` narrowed `w` from `any` to `number()` (`integer() | float()`), introducing `float()` and breaking `gradual_mismatch` against `pos_integer()`—and the exact same issue applied to `integer()`, `boolean()`, and `list()`. Narrowing `any` from operator constraints is now restricted to direct parameters of un-specced functions, keeping local `any` variables gradually consistent.

---

## 2. Turning Every Finding into Property-Based Tests (Which Caught Bug #7)

Fixing six bugs by hand isn't enough if the property suite can't prevent regressions. We expanded `prop_prisma_elixir:prop_elixir_inference_and_checks_agree_with_execution/0` with nine new real-world Elixir generators—compiling each random module with Elixir, running it on the BEAM, and verifying both **0 false positives** on valid `@spec`s and **mismatch detection** on invalid `@spec`s:

- `open_struct_field_expr`, `range_for_expr`, `guarded_with_nil_expr`, `tuple_subtract_expr`, `fun_any_args_expr`
- `nested_struct_pipe_enum_expr`, `for_map_into_expr`, `compound_guard_expr`, `local_any_arith_pos_int_expr`

That expansion paid off immediately: `nested_struct_pipe_enum_expr` caught a **seventh bug** in `map_get_return_type/2`, which was mixing `{assoc, any, any}` with exact `{exact, K, V}` keys and diluting known struct field types back to `any`.

---

## 3. Also in `v0.2.14`: Focused Docs

Alongside the analyzer fixes, we rewrote [`README.md`](https://github.com/altenwald/prisma/blob/main/README.md) from ~390 lines down to a concise, focused quick-start and reference, and moved editor-specific LSP configurations (VS Code/Cursor, Zed, Emacs, Neovim) into [`LSP.md`](https://github.com/altenwald/prisma/blob/main/LSP.md).

Prisma `v0.2.14` is live on GitHub and ready for Hex (`318/318` EUnit tests, `20/20` PropEr properties, `0` `ex_doc` warnings, and `0` warnings on self-check).
