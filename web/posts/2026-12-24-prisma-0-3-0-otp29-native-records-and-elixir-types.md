id              : prisma-0-3-0-otp29-native-records-and-elixir-types
date            : 2026-12-24
updated         : 2026-12-24
title           : Prisma v0.3.0: OTP 29 Native Records, Algebraic Testing, and Prisma's Mission Alongside Elixir's Type System
subtitle        : Why we bumped to v0.3.0, how Prisma verifies native records and Ecto's `none()` specs, and where Prisma fits as Elixir's compiler grows its own gradual type checker
author          : Manuel Rubio
category        : Releases
group           : releases
tags            : erlang, elixir, prisma, release, v0.3.0, otp-29, native-records, gradual-typing, proper, ecto
project         : prisma
repo            : https://github.com/altenwald/prisma
summary         : Introducing Prisma v0.3.0 with OTP 29 native records, the Ecto none() fix from v0.2.15, expanded algebraic PropEr checks, and a clear reflection on Prisma's role alongside Elixir's evolving set-theoretic type system.

We are releasing **Prisma `v0.3.0`**. Moving from the `0.2.x` line to **`0.3.0`** marks a clear feature milestone: Prisma now supports **Erlang/OTP 29 native records** (`-record #name{}`, `-export_record`, `#mod:name{}`, and `is_record/2-3`) alongside **EEP-69 `-nominal` types**, closes the Ecto `none()` argument false positive from `v0.2.15`, and expands our algebraic PropEr + mutant test suite (`320` EUnit tests, `21/21` PropEr properties).

It is also a good moment to step back and ask an honest question: **as Elixir builds its own set-theoretic type system directly into the compiler, do we still need Prisma—and what is Prisma's mission?**

<!--more-->

---

## 1. What Shipped in `v0.3.0` (and `v0.2.15`)

### OTP 29 Native Records (`#name{}`, `-export_record`, `is_record/2-3`)

Unlike traditional Erlang records—which `erl_expand_records` desugars into tagged tuples before `debug_info`—**OTP 29 native records** keep their own runtime identity `{Mod, Name}` in the BEAM abstract code (`native_record` and `export_record` attributes). At runtime, `is_tuple/1` is `false` on a native record.

Prisma now models `{native_record, Mod, Name, Fields}` as a first-class type:
- **Typed creation, update, pattern matching, and field access** (`#pt{y = 1.5}`, `R#pt{x = 5}`, `R#nrec_def:pt.y`), catching unknown fields, invalid field types, and attempts to treat tuples or maps as native records.
- **Guard and BIF narrowing** for both `is_record(R, pt)` and the 3-argument OTP 29 form `is_record(R, nrec_def, pt)`.
- **Cross-module `.pplt` storage**: native record definitions are stored in `Summary#module_summary.types` under `{Mod, Name, native_record}`, preserving binary compatibility with existing `.pplt` files.

### Ecto's `none()` Arguments & Algebraic Property Testing

Running Prisma against a full Phoenix + Ecto + LiveView + Oban codebase (`altenwaldbooks`) exposed a subtle gap in `meet_non_numeric/2`: macro-generated `@spec`s in Ecto can place the bottom type `none()` in a function's *parameter* position. Prisma already treated `none()` (`no_return()`) as compatible in return position, but still flagged `none` in argument meets as a clash. Treating `none()` symmetrically in both argument and return positions brought `altenwaldbooks` down to **0 warnings**.

To catch that entire class of asymmetries automatically instead of one bug at a time, we added `rich_stype/0` and `prop_fun_and_nominal_algebra_is_consistent/0` to `prop_prisma_type.erl` (covering `none`, `any`, `fun_type`, `fun_any_args`, `nominal`, `native_record`, and open/closed maps). On its very first run, that property caught another bug in `meet_map_fields/2`—which was concatenating `F1 ++ F2` instead of intersecting shared `{exact, K, V}` keys.

---

## 2. Do We Still Need Prisma With Elixir's New Types?

Elixir's gradual set-theoretic type system is one of the most important advances in the BEAM ecosystem. Over recent Elixir releases, more and more type inference and mismatch warnings are moving directly into `mix compile`. That raises a fair question: *what gap does Prisma fill?*

The answer comes down to **four things the Elixir compiler does not aim to do alone**:

1. **One analyzer for Erlang, Elixir, and mixed BEAM codebases**
   Elixir's type checker analyzes Elixir code. Dialyzer analyzes BEAM bytecode with monolithic PLTs. Eqwalizer targets Erlang only. Modern BEAM systems—and especially libraries that depend on Erlang/OTP internals, `erl` dependencies, or mixed apps—need a single tool that understands **both** Erlang (`-nominal`, OTP 29 native records, `-spec`, `leex`/`yecc`) and Elixir (`Dbgi` ASTs, structs, `@spec`, `Range`, `with`) in the same check.

2. **Modular, sub-second `.pplt` dependency summaries**
   Instead of rebuilding monolithic PLTs on CI or across branches, Prisma keeps one isolated `.pplt` per locked dependency and per OTP/Elixir release. Analyzing a 234-module RabbitMQ core takes **~2.1 s**, and a full Phoenix + Ecto app checks against prebuilt dependency `.pplt`s in seconds.

3. **Zero-execution static LSP (`prisma_ls`)**
   Prisma's built-in Language Server (`prisma lsp`, `rebar3 prisma lsp`, `mix prisma.lsp`) inspects ASTs in memory without ever loading BEAM modules into the code server or firing `-on_load` NIFs.

4. **Contract enforcement + dead/oxbow code in one pass**
   Combining Success Typing (`discrepancy`), Gradual Subtyping (`gradual_mismatch`), unreachable-clause detection (`dead_code`), and unused private function/parameter detection (`oxbow_code`) gives teams—and AI coding workflows—fast, deterministic feedback with a strict low-false-positive bar.

---

## 3. Prisma's Mission

Prisma is **not** here to compete with Elixir's built-in compiler warnings. As Elixir's native type system matures, Prisma can lean on the exact same `@spec`s and `Dbgi` chunks while focusing on its core mission:

> **Be the fast, portable, cross-language static companion for the entire BEAM—bridging Erlang and Elixir with modular `.pplt`s, strict contract checks, and zero-execution editor diagnostics.**

`v0.3.0` is live on GitHub (`320/320` EUnit tests, `21/21` PropEr properties, `0` `ex_doc` warnings, and `0` warnings on self-check).
