# Prisma Type System & Soundness Invariants

This document specifies Prisma's type representation, denotational semantics, lattice operations, analysis modes, widening/termination bounds, and soundness invariants. Empirical corpus results against RabbitMQ are documented separately in [`DISCREPANCIES.md`](DISCREPANCIES.md) and [`GRADUAL.md`](GRADUAL.md).

---

## 1. Denotational Semantics (`stype()`)

Every normalized type term `prisma_type:stype()` denotes a set of runtime BEAM values, formalized in tests by `prisma_oracle:member/2`:

| Type AST (`stype()`) | Denotation (Set of BEAM Values) |
| :--- | :--- |
| `any` | All BEAM terms ($\top$) |
| `none` | Empty set ($\bot$) |
| `pid`, `port`, `reference`, `float`, `integer`, `number`, `atom`, `boolean` | Built-in primitive sets (`number` = `integer` $\cup$ `float`, `boolean` = `'true'` $\cup$ `'false'`) |
| `pos_integer`, `non_neg_integer`, `neg_integer` | Integer subsets $> 0$, $\ge 0$, $< 0$ |
| `{int_lit, N}`, `{atom_lit, A}`, `nil` | Singletons (`N`, `A`, `[]`) |
| `{int_range, Lo, Hi}` | Closed integer interval `[Lo, Hi]` (with `neg_inf` / `pos_inf` bounds) |
| `{binary, Base, Unit}` | Bitstrings of size `Base + k * Unit` bits (`k >= 0`); `binary()` is `{binary, 0, 8}`, `bitstring()` is `{binary, 0, 1}` |
| `{list, T}`, `{nonempty_list, T}` | Proper lists (possibly empty vs at least 1 element) with elements in `T` |
| `{improper_list, H, T}` | Lists `[h \| t]` with elements in `H` and tail in `T` (note: in Prisma's representation, `maybe_improper_list` also admits `[]`) |
| `{tuple, [T1, ..., Tn]}`, `any_tuple` | Fixed-arity tuples / all tuples |
| `{record, Name, Fields}` | Tagged tuple `#Name{}` with `{Field, Type}` constraints |
| `{map, [{exact \| assoc, K, V}]}`, `any_map` | Maps with required (`exact`) and optional (`assoc`) key-value pairs; Elixir structs carry `{exact, {atom_lit, '__struct__'}, {atom_lit, Mod}}` |
| `{fun_type, Args, Ret}`, `{fun_any_args, Ret}`, `any_fun` | Functions with arity/argument/return contracts |
| `{bounded_fun, Args, Ret, Constraints}` | Polymorphic function specs (`when Var :: Bound`) instantiated at call sites |
| `{union, [T1, ..., Tk]}` | Flat, normalized union $T_1 \cup \dots \cup T_k$ |
| `{opaque, Mod, Name, Args, Body}` | Module-encapsulated abstract type (`Mod` sees `Body`; callers see an opaque barrier) |
| `{nominal, Mod, Name, Args, Body}` | EEP-69 nominal type (`Body` is structurally transparent; distinct `{Mod, Name, Args}` identities are disjoint) |
| `{recursive_ref, Key, Args}` | Bounded recursion marker for self-referential types |

---

## 2. Analysis Modes: Success Typing vs. Gradual Subtyping

Prisma runs two complementary checks in `prisma_checker` (`--mode hybrid` by default):

### 2.1 `discrepancy` (Success Typing)
* **Rule:** A call or operation is flagged **only if it is guaranteed to fail** on every execution—i.e., `prisma_type:meet(Actual, Expected) =:= none` (with `Actual =/= none`, `Expected =/= none`).
* **Goal:** Zero false positives from missing specs or wide inferred types (`any` meets any non-empty type without error).
* **Also checked:** unreachable clauses/guards (`dead_code`), missing/private remote calls (`unknown_function`), unexported/protected traps (`handled_undef`), and unused private functions/parameters (`oxbow_code`).

### 2.2 `gradual` & `hybrid` (Gradual Subtyping)
* **Rule:** Declared `@spec` / `-spec` contracts are checked via `accepts(Actual, Expected)` (`prisma_checker`):
  1. `prisma_type:consistent_subtype(Actual, Expected)` holds, **or**
  2. `unproven_gap(Actual, Expected)` applies—for example, when `Actual` is a wider sound inference (`integer()`, `number()`, `[T]`, or an open struct map with `assoc` fields) and `Expected` is a narrower contract (`non_neg_integer()`, `pos_integer()`, `[T, ...]`, or a concrete struct) that overlaps `Actual` (`meet(Actual, Expected) =/= none`).
* **Per-branch overloaded specs:** When a function has multiple `@spec` / `-spec` clauses with distinct return types, `verify_overloaded_clauses/3` checks each function clause (and single-clause `case` dispatches) against the overload(s) whose parameter types intersect that branch's inputs.
* **Bounded polymorphism:** `instantiate_bounded_clause/3` binds type variables in `bounded_fun` clauses to `meet(ActualArg, Bound)` at call sites before unfolding the return type.

---

## 3. Opaque vs. Nominal Types (`-opaque` vs. `-nominal`)

Prisma distinguishes Erlang/Elixir's two abstraction mechanisms:

| Property | `-opaque` / `@opaque` | `-nominal` (EEP-69, OTP 28+) |
| :--- | :--- | :--- |
| **AST wrapper** | `{opaque, Mod, Name, Args, Body}` (only when `CallerMod =/= Mod`) | `{nominal, Mod, Name, Args, Body}` (always, inside and outside `Mod`) |
| **Pattern matching / operations** | **Forbidden** outside `Mod` (`opacity_violation`) | **Allowed** everywhere (structurally transparent via `Body`) |
| **Mixing two distinct types with same `Body`** | Incompatible (`opacity_violation`) | Incompatible (`nominal_violation` / `discrepancy`) |
| **Structural value vs. wrapper** | Disallowed outside `Mod` (`opacity_violation`) | Allowed via `Body` (e.g. constructors `-spec make(float()) -> celsius()`) |

---

## 4. Widening, Termination & Demand-Driven Specialization

To keep module analysis sub-second and guarantee fixpoint termination:

1. **Structural widening (`widen/1`):** Nested types beyond `WIDEN_DEPTH` collapse to `any`, and flat literal unions are preserved up to `1024` members before widening to their base type (`atom()`, `integer()`, etc.).
2. **Bounded fixpoint loop:** `prisma_infer` runs at most `MAX_FIXPOINT_PASSES = 4` dirty-propagated passes per module.
3. **Bounded recursive type expansion:** `expand_remote/6` caps recursion at `map_size(Visited) >= 5` (emitting `{recursive_ref, Key, Args}` or `{remote_type, ...}`), and `meet_improper` cuts nested improper-list chains at `MAX_IMPROPER_MEET_DEPTH = 2` returning a safe superset.
4. **Demand-driven specialization (`$prisma_spec_cache`):** Un-specced local/wrapper calls with concrete (`=/= any`) arguments are specialized on demand and memoized per pass, with depth `2` for single-clause wrappers and depth `1` for multi-clause functions.

---

## 5. Soundness Invariants & Verification

Prisma's type algebra and inference are continuously checked by **20 PropEr properties** across three suites:
* **`prop_prisma_type`:** Subtyping reflexivity, transitivity, and soundness against `prisma_oracle:member/2`; `join` as upper bound; `meet` soundness and commutativity/idempotence; `normalize_union` idempotence; `widen` soundness and idempotence.
* **`prop_prisma_infer`:** Generated Erlang modules are compiled, executed, and checked so runtime values are members of inferred types and `discrepancy`/`gradual_mismatch` agree with execution; guard narrowing soundness.
* **`prop_prisma_elixir`:** Real Elixir modules are compiled with `'Elixir.Code':compile_string/1`, executed, and verified across `case`, `cond`, `with`, `for`, `try/rescue/after`, `receive/after`, bitstrings, maps/structs, closures/captures, and 37 negative/compound failure scenarios.
