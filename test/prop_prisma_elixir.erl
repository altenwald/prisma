-module(prop_prisma_elixir).

-include_lib("proper/include/proper.hrl").
-include("prisma.hrl").

-export([
    prop_elixir_inference_and_checks_agree_with_execution/0,
    prop_elixir_negative_and_compound_cases/0
]).

%%--------------------------------------------------------------------
%% Property: Elixir-compiled BEAMs match execution and catch mismatches
%%--------------------------------------------------------------------

prop_elixir_inference_and_checks_agree_with_execution() ->
    case ensure_elixir() of
        false ->
            true;
        true ->
            ?FORALL(Spec, gen_elixir_program(),
                begin
                    {Mod, HelperMod, Source} = build_elixir_source(Spec),
                    Compiled = compile_elixir(Source),
                    try
                        Beams = [Bin || {_M, Bin} <- Compiled],
                        {ok, Warnings} = prisma:analyze_beams(Beams, #{mode => hybrid, oxbow => false}),
                        Summaries = [begin {ok, S} = prisma_abstract:extract_beam(B), S end || B <- Beams],
                        NoPhantom = check_no_phantom_calls(Mod, Summaries),
                        ExecOk = check_execution_and_specs(Mod, Spec, Warnings, Summaries),
                        NoPhantom andalso ExecOk
                    after
                        cleanup_module(Mod),
                        cleanup_module(HelperMod)
                    end
                end)
    end.

%%--------------------------------------------------------------------
%% Generators
%%--------------------------------------------------------------------

gen_elixir_program() ->
    {
        elements([case_expr, cond_expr, with_expr, for_expr, try_after_expr,
                  receive_expr, bitstring_size_expr, zero_arg_remote_expr,
                  struct_vs_map_expr, open_struct_field_expr, range_for_expr,
                  guarded_with_nil_expr, tuple_subtract_expr, fun_any_args_expr,
                  nested_struct_pipe_enum_expr, for_map_into_expr, compound_guard_expr,
                  local_any_arith_pos_int_expr]),
        oneof([int_val, bin_val, atom_val]),
        boolean()
    }.

build_elixir_source({Kind, RetKind, BadSpec}) ->
    Id = integer_to_list(erlang:unique_integer([positive])),
    HelperMod = list_to_atom("Elixir.PropExHelper" ++ Id),
    Mod = list_to_atom("Elixir.PropExMod" ++ Id),
    HelperStr = atom_name(HelperMod),
    ModStr = atom_name(Mod),
    {ExpectedSpec, RuntimeVal, WrongSpec} = case RetKind of
        int_val -> {"integer()", "42", "atom()"};
        bin_val -> {"String.t()", "\"ok\"", "integer()"};
        atom_val -> {"atom()", ":good", "integer()"}
    end,
    UsedSpec = case BadSpec of
        true -> WrongSpec;
        false -> ExpectedSpec
    end,
    Body = case Kind of
        case_expr ->
            "    case Helper.val() do\n"
            "      :ok -> " ++ RuntimeVal ++ "\n"
            "      _ -> " ++ RuntimeVal ++ "\n"
            "    end\n";
        cond_expr ->
            "    cond do\n"
            "      Helper.val() == :ok -> " ++ RuntimeVal ++ "\n"
            "      true -> " ++ RuntimeVal ++ "\n"
            "    end\n";
        with_expr ->
            "    with :ok <- Helper.val() do\n"
            "      " ++ RuntimeVal ++ "\n"
            "    else\n"
            "      _ -> " ++ RuntimeVal ++ "\n"
            "    end\n";
        for_expr ->
            "    for _x <- [1], do: " ++ RuntimeVal ++ "\n";
        try_after_expr ->
            "    try do\n"
            "      " ++ RuntimeVal ++ "\n"
            "    after\n"
            "      :cleanup\n"
            "    end\n";
        receive_expr ->
            "    receive do\n"
            "      :never -> " ++ RuntimeVal ++ "\n"
            "    after\n"
            "      0 -> " ++ RuntimeVal ++ "\n"
            "    end\n";
        bitstring_size_expr ->
            "    _bits = <<7::size(Helper.width())>>\n"
            "    " ++ RuntimeVal ++ "\n";
        zero_arg_remote_expr ->
            "    _ = Helper.val()\n"
            "    m = %{k: " ++ RuntimeVal ++ "}\n"
            "    m.k\n";
        struct_vs_map_expr ->
            "    pick(%{k: " ++ RuntimeVal ++ "})\n";
        open_struct_field_expr ->
            "    case %__MODULE__{entry: 1, other: " ++ RuntimeVal ++ "} do\n"
            "      %__MODULE__{entry: _} = s -> s.other\n"
            "    end\n";
        range_for_expr ->
            "    for _i <- 0..2, do: " ++ RuntimeVal ++ "\n";
        guarded_with_nil_expr ->
            "    with v when not is_nil(v) <- (if Helper.val() == :ok, do: " ++ RuntimeVal ++ ", else: nil) do\n"
            "      v\n"
            "    else\n"
            "      nil -> " ++ RuntimeVal ++ "\n"
            "    end\n";
        tuple_subtract_expr ->
            "    case {if(Helper.val() == :ok, do: " ++ RuntimeVal ++ ", else: nil), if(Helper.val() == :ok, do: " ++ RuntimeVal ++ ", else: nil)} do\n"
            "      {nil, _} -> " ++ RuntimeVal ++ "\n"
            "      {_, nil} -> " ++ RuntimeVal ++ "\n"
            "      {v, _} -> v\n"
            "    end\n";
        fun_any_args_expr ->
            "    apply_cb(&replace_cb/2)\n";
        nested_struct_pipe_enum_expr ->
            "    (case (for %__MODULE__{} = item <- [%__MODULE__{entry: " ++ RuntimeVal ++ ", other: 1}], do: %__MODULE__{item | other: 2}) do [h | _] -> h end)\n"
            "    |> Map.fetch!(:entry)\n";
        for_map_into_expr ->
            "    for {k, v} <- %{a: " ++ RuntimeVal ++ "}, into: %{}, do: {k, v}\n";
        compound_guard_expr ->
            "    guard_pick(if(Helper.val() == :ok, do: 1, else: \"ok\"), " ++ RuntimeVal ++ ")\n";
        local_any_arith_pos_int_expr ->
            "    %{w: w} = Helper.dyn_map()\n"
            "    _ = w * 2\n"
            "    _ = div(w, 2)\n"
            "    {w, 1}\n"
    end,
    FinalSpec = case Kind of
        for_expr ->
            case BadSpec of
                true -> "atom()";
                false -> "[" ++ ExpectedSpec ++ "]"
            end;
        range_for_expr ->
            case BadSpec of
                true -> "atom()";
                false -> "[" ++ ExpectedSpec ++ "]"
            end;
        fun_any_args_expr ->
            case BadSpec of
                true -> "integer()";
                false -> "String.t()"
            end;
        for_map_into_expr ->
            case BadSpec of
                true -> "integer()";
                false -> "%{optional(atom()) => " ++ ExpectedSpec ++ "}"
            end;
        local_any_arith_pos_int_expr ->
            case BadSpec of
                true -> "atom()";
                false -> "{pos_integer(), pos_integer()}"
            end;
        _ ->
            UsedSpec
    end,
    ExtraFns = case Kind of
        struct_vs_map_expr ->
            "  defstruct [:entry]\n"
            "  @type t :: %__MODULE__{entry: term()}\n"
            "  @spec pick(t() | map() | list()) :: " ++ ExpectedSpec ++ "\n"
            "  def pick(%__MODULE__{}), do: " ++ RuntimeVal ++ "\n"
            "  def pick(%{k: _}), do: " ++ RuntimeVal ++ "\n"
            "  def pick(v) when is_map(v), do: " ++ RuntimeVal ++ "\n"
            "  def pick(v) when is_list(v), do: " ++ RuntimeVal ++ "\n";
        open_struct_field_expr ->
            "  defstruct [:entry, :other]\n";
        fun_any_args_expr ->
            "  @spec apply_cb((... -> String.t())) :: String.t()\n"
            "  defp apply_cb(f), do: f.(\"a\", \"b\")\n"
            "  defp replace_cb(_whole, cap), do: cap\n";
        nested_struct_pipe_enum_expr ->
            "  defstruct [:entry, :other]\n";
        compound_guard_expr ->
            "  defp guard_pick(x, v) when is_integer(x) and x > 0, do: v\n"
            "  defp guard_pick(x, v) when is_binary(x) or is_atom(x), do: v\n";
        _ ->
            ""
    end,
    Source = lists:flatten([
        "defmodule ", HelperStr, " do\n",
        "  @spec val() :: :ok | :error\n",
        "  def val() do\n",
        "    if :erlang.phash2(self()) == -1, do: :error, else: :ok\n",
        "  end\n",
        "  @spec width() :: pos_integer()\n",
        "  def width(), do: 8\n",
        "  @spec dyn_map() :: map()\n",
        "  def dyn_map(), do: %{w: 42}\n",
        "end\n\n",
        "defmodule ", ModStr, " do\n",
        "  alias ", HelperStr, ", as: Helper, warn: false\n",
        ExtraFns,
        "  @spec run() :: ", FinalSpec, "\n",
        "  def run() do\n",
        Body,
        "  end\n",
        "end\n"
    ]),
    {Mod, HelperMod, unicode:characters_to_binary(Source)}.

atom_name(Atom) ->
    "Elixir." ++ Rest = atom_to_list(Atom),
    Rest.

%%--------------------------------------------------------------------
%% Checks
%%--------------------------------------------------------------------

check_no_phantom_calls(Mod, Summaries) ->
    PhantomNames = ['try', 'receive', 'for', 'with', 'cond'],
    lists:all(
        fun(#module_summary{functions = Funcs}) ->
            lists:all(
                fun({_MFA, #func_contract{calls = Calls}}) ->
                    not lists:any(
                        fun({M, F, _A}) ->
                            (M =:= Mod andalso lists:member(F, PhantomNames))
                            orelse {M, F} =:= {erlang, size}
                        end,
                        Calls
                    )
                end,
                maps:to_list(Funcs)
            )
        end,
        Summaries
    ).

check_execution_and_specs(Mod, {Kind, _RetKind, BadSpec}, Warnings, Summaries) ->
    Result = Mod:run(),
    [Summary] = [S || #module_summary{module = M} = S <- Summaries, M =:= Mod],
    FC = maps:get({Mod, run, 0}, Summary#module_summary.functions),
    {fun_type, [], InferredRet} = FC#func_contract.inferred_type,
    MemberOk = prisma_oracle:member(Result, InferredRet),
    NoDiscrepancyOrDead = not lists:any(
        fun(#prisma_warning{kind = K}) -> K =:= discrepancy orelse K =:= dead_code end,
        Warnings
    ),
    HasGradual = lists:any(
        fun(#prisma_warning{kind = K, mfa = {M, run, 0}}) -> K =:= gradual_mismatch andalso M =:= Mod;
           (#prisma_warning{kind = K, mfa = {M, pick, 1}}) -> K =:= gradual_mismatch andalso M =:= Mod andalso Kind =:= struct_vs_map_expr;
           (_) -> false
        end,
        Warnings
    ),
    SpecOk = case BadSpec of
        true -> HasGradual;
        false -> not HasGradual
    end,
    MemberOk andalso NoDiscrepancyOrDead andalso SpecOk.

%%--------------------------------------------------------------------
%% Elixir runtime helpers
%%--------------------------------------------------------------------

ensure_elixir() ->
    case code:which('Elixir.Code') of
        non_existing ->
            case os:find_executable("elixir") of
                false ->
                    false;
                ElixirBin ->
                    Out = string:trim(os:cmd(ElixirBin ++ " -e \"IO.puts(:code.lib_dir(:elixir))\"")),
                    Ebin = filename:join(Out, "ebin"),
                    case filelib:is_dir(Ebin) of
                        true ->
                            true = code:add_patha(Ebin),
                            {ok, _} = application:ensure_all_started(elixir),
                            true;
                        false ->
                            false
                    end
            end;
        _ ->
            {ok, _} = application:ensure_all_started(elixir),
            true
    end.

compile_elixir(Source) ->
    'Elixir.Code':compile_string(Source).

cleanup_module(Mod) ->
    _ = code:purge(Mod),
    _ = code:delete(Mod),
    _ = code:purge(Mod),
    ok.

%%--------------------------------------------------------------------
%% Property: Negative & compound Elixir cases (#28-#34)
%%--------------------------------------------------------------------

prop_elixir_negative_and_compound_cases() ->
    case ensure_elixir() of
        false ->
            true;
        true ->
            ?FORALL(CaseKind, oneof([
                mod_var_call,
                mod_union_call,
                keyword_split_ok,
                with_multi_else,
                bad_bin_size,
                bad_binary_size_modifier,
                overloaded_branch_swap,
                overloaded_guarded_swap,
                overloaded_single_clause_case,
                missing_remote_call,
                private_remote_call,
                capture_missing_remote,
                fn_two_args_bad_call,
                fn_capture_bad_call,
                fn_closure_bad_spec,
                apply_bad_args,
                bin_pat_rest_arith,
                cons_multi_tail,
                bad_bin_comprehension,
                for_into_bad_map,
                for_reduce_bad_acc,
                map_update_bad_key,
                map_fetch_missing_key,
                map_get_bad_spec,
                keyword_get_bad_spec,
                keyword_fetch_missing,
                map_ops_bad_spec,
                access_missing_bad_spec,
                try_rescue_in_ex,
                for_into_bin_bad_spec,
                receive_bad_after,
                apply2_bad_arity,
                binary_part_oob,
                opaque_head_deconstruct,
                hd_empty_list,
                tl_empty_list,
                elem_oob,
                div_zero
            ]),
                begin
                    {Mod, HelperMod, Source} = build_negative_or_compound_source(CaseKind),
                    Compiled = compile_elixir(Source),
                    try
                        Beams = [Bin || {_M, Bin} <- Compiled],
                        {ok, Warnings} = prisma:analyze_beams(Beams, #{mode => hybrid, oxbow => false}),
                        check_negative_or_compound(CaseKind, Mod, HelperMod, Warnings)
                    after
                        cleanup_module(Mod),
                        cleanup_module(HelperMod)
                    end
                end
            )
    end.

build_negative_or_compound_source(CaseKind) ->
    Id = integer_to_list(erlang:unique_integer([positive])),
    HelperMod = list_to_atom("Elixir.PropExNegHelper" ++ Id),
    Mod = list_to_atom("Elixir.PropExNegMod" ++ Id),
    HStr = atom_name(HelperMod),
    MStr = atom_name(Mod),
    HelperSrc =
        "defmodule " ++ HStr ++ " do\n"
        "  @spec version() :: integer()\n"
        "  def version(), do: 7\n"
        "  @spec add_int(integer()) :: integer()\n"
        "  def add_int(x), do: x + 1\n"
        "  @spec first(boolean()) :: {:ok, integer()} | {:error, :first}\n"
        "  def first(true), do: {:ok, 7}\n"
        "  def first(false), do: {:error, :first}\n"
        "  @opaque box :: {:secret, integer()}\n"
        "  @spec make_box(integer()) :: box()\n"
        "  def make_box(n), do: {:secret, n}\n"
        "  defp secret(x), do: x\n"
        "  def keep_secret(), do: secret(1)\n"
        "end\n\n",
    ModBody = case CaseKind of
        mod_var_call ->
            "  @spec dispatch(" ++ HStr ++ ") :: integer()\n"
            "  def dispatch(mod), do: mod.version()\n"
            "  @spec field(%{version: integer()}) :: integer()\n"
            "  def field(map), do: map.version\n";
        mod_union_call ->
            "  @spec version() :: integer()\n"
            "  def version(), do: 9\n"
            "  @spec dispatch(" ++ HStr ++ " | " ++ MStr ++ ") :: integer()\n"
            "  def dispatch(mod), do: mod.version()\n";
        keyword_split_ok ->
            "  @spec split_names([{:name, atom()} | {:batch, pos_integer()}]) :: [{:name, atom()}]\n"
            "  def split_names(opts) do\n"
            "    {names, _rest} = Keyword.split(opts, [:name])\n"
            "    names\n"
            "  end\n";
        with_multi_else ->
            "  @spec run(boolean(), boolean()) :: {:ok, integer()} | {:error, :first | :second} | term()\n"
            "  def run(flag, allowed) do\n"
            "    with {:ok, n} <- " ++ HStr ++ ".first(flag),\n"
            "         true <- allowed do\n"
            "      {:ok, n}\n"
            "    else\n"
            "      false -> {:error, :second}\n"
            "      other -> other\n"
            "    end\n"
            "  end\n";
        bad_bin_size ->
            "  def invalid(), do: :bad\n"
            "  def run(v), do: <<v::size(invalid())>>\n";
        bad_binary_size_modifier ->
            "  def invalid(), do: :bad\n"
            "  def run(v), do: <<v::binary-size(invalid())>>\n";
        overloaded_branch_swap ->
            "  @spec enc(:integer) :: integer()\n"
            "  @spec enc(:binary) :: binary()\n"
            "  def enc(:integer), do: <<7>>\n"
            "  def enc(:binary), do: <<1>>\n";
        overloaded_guarded_swap ->
            "  @spec g(integer()) :: integer()\n"
            "  @spec g(atom()) :: atom()\n"
            "  def g(x) when is_integer(x), do: :wrong\n"
            "  def g(x) when is_atom(x), do: x\n";
        overloaded_single_clause_case ->
            "  @spec h(integer()) :: integer()\n"
            "  @spec h(atom()) :: atom()\n"
            "  def h(x) do\n"
            "    case x do\n"
            "      n when is_integer(n) -> :bad_atom\n"
            "      a when is_atom(a) -> 123\n"
            "    end\n"
            "  end\n";
        missing_remote_call ->
            "  def run(), do: " ++ HStr ++ ".missing(1)\n";
        private_remote_call ->
            "  def run(), do: " ++ HStr ++ ".secret(1)\n";
        capture_missing_remote ->
            "  def run(), do: &" ++ HStr ++ ".missing/1\n";
        fn_two_args_bad_call ->
            "  def run() do\n"
            "    f = fn x, y when is_integer(x) and is_integer(y) -> x + y end\n"
            "    f.(1, :bad)\n"
            "  end\n";
        fn_capture_bad_call ->
            "  def run() do\n"
            "    f = &" ++ HStr ++ ".add_int/1\n"
            "    f.(:bad)\n"
            "  end\n";
        fn_closure_bad_spec ->
            "  @spec run() :: integer()\n"
            "  def run() do\n"
            "    x = :not_int\n"
            "    f = fn -> x end\n"
            "    f.()\n"
            "  end\n";
        apply_bad_args ->
            "  def run(), do: :erlang.apply(" ++ HStr ++ ", :add_int, [:bad])\n";
        bin_pat_rest_arith ->
            "  def split_bin(<<x::8, rest::binary>>), do: {x, rest}\n"
            "  def run() do\n"
            "    {_x, rest} = split_bin(<<\"hello\">>)\n"
            "    rest + 1\n"
            "  end\n";
        cons_multi_tail ->
            "  def tail_after_two([1, 2 | t]), do: t\n"
            "  def run(), do: [1, 2 | tail_after_two([1, 2, 3])]\n";
        bad_bin_comprehension ->
            "  def run(), do: for(<<x::8 <- :not_a_binary>>, do: x)\n";
        for_into_bad_map ->
            "  @spec run() :: %{atom() => integer()}\n"
            "  def run(), do: for(x <- [1, 2], into: %{}, do: {x, :bad})\n";
        for_reduce_bad_acc ->
            "  @spec run() :: integer()\n"
            "  def run() do\n"
            "    for x <- [1, 2], reduce: :not_int do\n"
            "      acc -> acc + x\n"
            "    end\n"
            "  end\n";
        map_update_bad_key ->
            "  @spec run(%{a: integer()}) :: %{a: integer()}\n"
            "  def run(m), do: %{m | b: 2}\n";
        map_fetch_missing_key ->
            "  @spec run(%{a: integer()}) :: integer()\n"
            "  def run(m), do: Map.fetch!(m, :b)\n";
        map_get_bad_spec ->
            "  @spec run(%{a: integer()}) :: atom()\n"
            "  def run(m), do: Map.get(m, :a)\n";
        keyword_get_bad_spec ->
            "  @spec run([{:a, integer()}]) :: atom()\n"
            "  def run(kw), do: Keyword.get(kw, :a)\n";
        keyword_fetch_missing ->
            "  @spec run() :: integer()\n"
            "  def run(), do: Keyword.fetch!([a: 1], :b)\n";
        map_ops_bad_spec ->
            "  @spec run() :: %{a: integer()}\n"
            "  def run(), do: Map.delete(Map.put(%{a: 1}, :b, 2), :a)\n";
        access_missing_bad_spec ->
            "  @spec run() :: integer()\n"
            "  def run(), do: %{a: 1}[:b]\n";
        try_rescue_in_ex ->
            "  @spec run(any()) :: integer()\n"
            "  def run(x) do\n"
            "    try do\n"
            "      if x == :boom, do: raise(\"boom\"), else: 42\n"
            "    rescue\n"
            "      e in ArgumentError -> \"error: \" <> e.message\n"
            "    end\n"
            "  end\n";
        for_into_bin_bad_spec ->
            "  @spec run(binary()) :: integer()\n"
            "  def run(bin), do: for(<<x::8 <- bin>>, into: <<>>, do: <<x>>)\n";
        receive_bad_after ->
            "  def run() do\n"
            "    receive do\n"
            "      x -> x\n"
            "    after\n"
            "      :bad_timeout -> :timeout\n"
            "    end\n"
            "  end\n";
        apply2_bad_arity ->
            "  def run() do\n"
            "    f = fn x -> x + 1 end\n"
            "    :erlang.apply(f, [1, 2])\n"
            "  end\n";
        binary_part_oob ->
            "  @spec run() :: binary()\n"
            "  def run(), do: :binary.part(<<\"hi\">>, 0, 10)\n";
        opaque_head_deconstruct ->
            "  @spec leak(" ++ HStr ++ ".box()) :: integer()\n"
            "  def leak({:secret, n}), do: n\n";
        hd_empty_list ->
            "  def run(), do: hd([])\n";
        tl_empty_list ->
            "  def run(), do: tl([])\n";
        elem_oob ->
            "  def run(), do: elem({:a}, 2)\n";
        div_zero ->
            "  def run(), do: div(10, 0)\n"
    end,
    Source = lists:flatten([
        HelperSrc,
        "defmodule ", MStr, " do\n",
        ModBody,
        "end\n"
    ]),
    {Mod, HelperMod, unicode:characters_to_binary(Source)}.

check_negative_or_compound(mod_var_call, Mod, HelperMod, Warnings) ->
    Mod:dispatch(HelperMod) =:= 7 andalso
    Mod:field(#{version => 7}) =:= 7 andalso
    Warnings =:= [];
check_negative_or_compound(mod_union_call, Mod, HelperMod, Warnings) ->
    Mod:dispatch(HelperMod) =:= 7 andalso
    Mod:dispatch(Mod) =:= 9 andalso
    Warnings =:= [];
check_negative_or_compound(keyword_split_ok, _Mod, _HelperMod, Warnings) ->
    Warnings =:= [];
check_negative_or_compound(with_multi_else, Mod, _HelperMod, Warnings) ->
    Mod:run(true, true) =:= {ok, 7} andalso
    Mod:run(false, true) =:= {error, first} andalso
    Mod:run(true, false) =:= {error, second} andalso
    not lists:any(fun(#prisma_warning{kind = K}) -> K =:= dead_code end, Warnings);
check_negative_or_compound(cons_multi_tail, Mod, _HelperMod, Warnings) ->
    Mod:run() =:= [1, 2, 3] andalso Warnings =:= [];
check_negative_or_compound(Kind, _Mod, _HelperMod, Warnings)
  when Kind =:= bad_bin_size; Kind =:= bad_binary_size_modifier;
       Kind =:= hd_empty_list; Kind =:= tl_empty_list;
       Kind =:= elem_oob; Kind =:= div_zero;
       Kind =:= fn_two_args_bad_call; Kind =:= fn_capture_bad_call;
       Kind =:= apply_bad_args; Kind =:= bin_pat_rest_arith;
       Kind =:= bad_bin_comprehension; Kind =:= for_reduce_bad_acc;
       Kind =:= map_update_bad_key; Kind =:= map_fetch_missing_key;
       Kind =:= keyword_fetch_missing; Kind =:= receive_bad_after;
       Kind =:= apply2_bad_arity;
       Kind =:= binary_part_oob ->
    lists:any(fun(#prisma_warning{kind = K}) -> K =:= discrepancy end, Warnings);
check_negative_or_compound(Kind, _Mod, _HelperMod, Warnings)
  when Kind =:= overloaded_branch_swap; Kind =:= overloaded_guarded_swap;
       Kind =:= overloaded_single_clause_case; Kind =:= fn_closure_bad_spec;
       Kind =:= for_into_bad_map; Kind =:= map_get_bad_spec;
       Kind =:= keyword_get_bad_spec; Kind =:= map_ops_bad_spec;
       Kind =:= access_missing_bad_spec; Kind =:= try_rescue_in_ex;
       Kind =:= for_into_bin_bad_spec ->
    lists:any(fun(#prisma_warning{kind = K}) -> K =:= gradual_mismatch end, Warnings);
check_negative_or_compound(opaque_head_deconstruct, _Mod, _HelperMod, Warnings) ->
    lists:any(fun(#prisma_warning{kind = K}) -> K =:= opacity_violation end, Warnings);
check_negative_or_compound(Kind, _Mod, _HelperMod, Warnings)
  when Kind =:= missing_remote_call; Kind =:= private_remote_call;
       Kind =:= capture_missing_remote ->
    lists:any(fun(#prisma_warning{kind = K}) -> K =:= unknown_function end, Warnings).
