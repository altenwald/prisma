id              : prisma-nominal-types-and-type-system
date            : 2026-12-09
updated         : 2026-12-09
title           : Opaque vs. Nominal Types in Erlang: Why EEP-69 Matters and How Prisma Checks Them
subtitle        : Supporting -nominal types with structural transparency and nominal identity, alongside our new TYPESYSTEM.md reference
author          : Manuel Rubio
category        : Type Systems
group           : internals
tags            : erlang, elixir, prisma, type-systems, nominal-types, opaque-types, eep-69, otp-28, otp-29
project         : prisma
repo            : https://github.com/altenwald/prisma
summary         : Explaining the practical difference between -opaque and -nominal types (EEP-69), why nominal types eliminate wrapper boilerplate while preventing domain mix-ups, and how Prisma now verifies them alongside TYPESYSTEM.md.

For years, BEAM developers who wanted the type checker to prevent mixing up two values with the same underlying representation—say, `celsius()` and `fahrenheit()`, or `user_id()` and `order_id()`—had only one tool: **`-opaque`**.

It worked, *at a cost*. Making a type opaque hides its structure from every other module. You cannot pattern-match on it, add `1.0` to it, or inspect its tuple fields outside the defining module without wrapping everything in accessor functions.

Erlang/OTP 28 introduced a much sharper tool via **EEP-69**: **`-nominal` types**. Starting today on `main`, **Prisma now supports and verifies `-nominal` types**, and we have also published [`TYPESYSTEM.md`](https://github.com/altenwald/prisma/blob/main/TYPESYSTEM.md) to document our type algebra and soundness invariants in one place.

<!--more-->

---

## 1. `-opaque` vs. `-nominal`: Encapsulation vs. Identity

Both `-opaque` and `-nominal` prevent accidental confusion between two distinct domain types that share the same representation. Where they differ is **encapsulation**:

| Aspect | `-opaque` / `@opaque` | `-nominal` (EEP-69, OTP 28+) |
| :--- | :--- | :--- |
| **Goal** | Information hiding (abstract data type) | Distinct domain identity without hiding structure |
| **Pattern matching outside defining module** | **Forbidden** (`opacity_violation`) | **Allowed** (structurally transparent) |
| **Arithmetic / structural ops** | Only inside defining module | **Allowed everywhere** via underlying body |
| **Mixing `celsius()` and `fahrenheit()`** | Rejected (`opacity_violation`) | Rejected (`nominal_violation` / `discrepancy`) |
| **Protection scope** | Cross-module (`CallerMod =/= DefMod`) | **Everywhere** (even inside the same module) |

Think of OTP 29's own `stdlib/src/erl_anno.erl`:

```erlang
-nominal line() :: non_neg_integer().
-nominal location() :: line() | {line(), column()}.
```

A `line()` *is* a `non_neg_integer()`—you want callers to be able to compare line numbers or pass them where an integer is expected without paying for wrapper tuples or getter calls. Yet you still want the type checker to flag mixing up `line()` with a completely different nominal type like `column_offset()` or `byte_size()`.

---

## 2. Why Nominal Types Are a Big Win in Practice

1. **Zero runtime or API boilerplate:** No `{celsius, V}` wrapper tuples, no `unwrap/1` helpers just to pattern-match a pair `{A, B}` or compute `C + Delta`.
2. **Safer intra-module code:** Unlike `-opaque`, which only triggers at module boundaries, `-nominal` enforces identity **even inside the same module**:
   ```erlang
   -module(temp).
   -export([make_c/1, add_c/2, unpack_pair/1, bad_swap/1, bad_ret/1]).

   -nominal celsius() :: float().
   -nominal fahrenheit() :: float().
   -nominal pair() :: {integer(), integer()}.

   -spec make_c(float()) -> celsius().
   make_c(X) -> X.

   -spec add_c(celsius(), float()) -> float().
   add_c(C, Delta) -> C + Delta.

   -spec unpack_pair(pair()) -> integer().
   unpack_pair({A, B}) -> A + B.

   -spec bad_swap(fahrenheit()) -> float().
   bad_swap(F) -> add_c(F, 1.0).  %% discrepancy / nominal_violation!

   -spec bad_ret(celsius()) -> fahrenheit().
   bad_ret(C) -> C.               %% nominal_violation!
   ```
3. **Clearer diagnostics:** Mixing up two nominal types reports `nominal_violation` (or `discrepancy` on a failing call), separate from `opacity_violation` (which specifically means someone broke abstraction encapsulation).

---

## 3. How Prisma Implements `-nominal`

Previously, `prisma_abstract` parsed `-nominal` declarations into `#type_decl{kind = nominal}`, but `prisma_type:expand_remote/6` only wrapped `Kind =:= opaque`, expanding nominal types straight to their underlying body and erasing their identity.

Now:

* `prisma_type` represents nominal types as **`{nominal, Mod, Name, Args, Body}`** both inside and outside `Mod`.
* **`meet/2` and `consistent_subtype/2`:**
  * Two nominal types with matching `{Mod, Name, Args}` unify/subtype normally.
  * Two **distinct** nominal types (`{M1, N1} =/= {M2, N2}`) have `meet = none` and `consistent_subtype = false`, even when their bodies are identical (`float()`).
  * Against structural types (`float()`, `{integer(), integer()}`, `number()`), `{nominal, ..., Body}` delegates to `Body`—preserving full structural transparency for arithmetic, constructors, and pattern matching (`bind_pattern/3`).
* `prisma_infer` skips `opacity_violation` checks on `{nominal, ...}` patterns (so `unpack_pair({A, B})` checks cleanly).
* `prisma_checker` classifies incompatible nominal types as **`nominal_violation`**.

---

## 4. `TYPESYSTEM.md`: Documenting the Full Model

Alongside nominal types, we added [`TYPESYSTEM.md`](https://github.com/altenwald/prisma/blob/main/TYPESYSTEM.md) to the repository and wired it into `rebar3 ex_doc`. It documents Prisma's denotational semantics (`prisma_oracle:member/2`), how `discrepancy` (Success Typing) and `gradual` / `hybrid` subtyping interact, the `-opaque` vs. `-nominal` rules, widening and fixpoint termination bounds, and the 20 PropEr properties that continuously test the engine.

Next up on the roadmap: OTP 29 native records (`-record #name{}`, EEP-79), bounded type difference (`A \ B`), and function intersection types.
