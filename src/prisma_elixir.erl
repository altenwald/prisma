%% @doc Extracts types, structs, specs, and AST clauses from Elixir BEAM debug_info.
%%
%% Translates `{elixir_v1, Map, Specs}' chunks directly into Erlang Abstract Format
%% so Elixir modules can be analyzed even without the Elixir runtime loaded.
-module(prisma_elixir).

-include("prisma.hrl").

-export([
    from_elixir_dbgi/4,
    from_elixir_dbgi/5,
    to_abstract_forms/3,
    spec_and_type_forms/2
]).

%% @doc Builds a `#module_summary{}' from an Elixir `debug_info_v1' chunk.
-spec from_elixir_dbgi(module(), term(), [{atom(), arity()}], #module_summary{}) ->
    #module_summary{}.
from_elixir_dbgi(Mod, Dbgi, Exports, Summary) ->
    from_elixir_dbgi(Mod, Dbgi, Exports, Summary, #{}).

%% @doc Like `from_elixir_dbgi/4', passing `Opts' (such as `external_specs' and `external_types').
-spec from_elixir_dbgi(module(), term(), [{atom(), arity()}], #module_summary{}, map()) ->
    #module_summary{}.
from_elixir_dbgi(Mod, {debug_info_v1, elixir_erl, {elixir_v1, Map, SpecsForms}}, Exports, Summary, Opts)
  when is_map(Map), is_list(SpecsForms) ->
    Forms = to_abstract_forms(Mod, Map, SpecsForms),
    prisma_abstract:parse_abstract_forms(Forms, Exports, Summary, Opts);
from_elixir_dbgi(_Mod, _Dbgi, Exports, #module_summary{module = Mod} = Summary, _Opts) ->
    Funcs = maps:from_list([
        {{Mod, F, A}, #func_contract{mfa = {Mod, F, A}, exported = true}}
        || {F, A} <- Exports
    ]),
    Summary#module_summary{functions = Funcs}.

%% @doc Extracts `@spec', `@type', `@opaque', and generated struct `t()' forms from an `elixir_v1' map and specs list.
-spec spec_and_type_forms(module(), {map(), [term()]}) -> [term()].
spec_and_type_forms(Mod, {Map, SpecsForms}) ->
    SpecsForms ++ extract_struct_forms(Mod, maps:get(struct, Map, nil), SpecsForms).

%% @doc Converts an Elixir `elixir_v1' metadata map and specs list into Erlang Abstract Format forms.
-spec to_abstract_forms(module(), map(), [term()]) -> [term()].
to_abstract_forms(Mod, Map, SpecsForms) ->
    AttrForms = [
        {attribute, 0, behaviour, BMod}
        || {K, BMod} <- maps:get(attributes, Map, []),
           K =:= behaviour orelse K =:= behavior,
           is_atom(BMod)
    ],
    StructForms = extract_struct_forms(Mod, maps:get(struct, Map, nil), SpecsForms),
    Defs = maps:get(definitions, Map, []),
    GenAttrs = [
        {attribute, 0, compiler_generated, {F, A}}
        || {{F, A}, Kind, Meta, _Clauses} <- Defs,
           Kind =:= def orelse Kind =:= defp,
           is_list(Meta),
           lists:any(
               fun({context, CtxMod}) when is_atom(CtxMod), CtxMod =/= Mod ->
                       lists:prefix("Elixir.", atom_to_list(CtxMod));
                  (_) ->
                       false
               end,
               Meta
           )
    ],
    FunForms = lists:append([
        translate_definition(Def)
        || {{_F, _A}, Kind, _Meta, _Clauses} = Def <- Defs,
           Kind =:= def orelse Kind =:= defp orelse Kind =:= defmacro orelse Kind =:= defmacrop
    ]),
    AttrForms ++ GenAttrs ++ SpecsForms ++ StructForms ++ FunForms.

extract_struct_forms(Mod, StructFields, SpecsForms) when is_list(StructFields) ->
    HasExplicitT = lists:any(
        fun
            ({attribute, _, Kind, {t, _, []}}) when Kind =:= type; Kind =:= opaque -> true;
            (_) -> false
        end,
        SpecsForms
    ),
    case HasExplicitT of
        true ->
            [];
        false ->
            Anno = erl_anno:new(1),
            FieldAsts = lists:filtermap(
                fun
                    (#{field := '__struct__'}) ->
                        false;
                    (#{field := FieldName}) when is_atom(FieldName) ->
                        {true, {type, Anno, map_field_exact, [{atom, Anno, FieldName}, {type, Anno, any, []}]}};
                    ({FieldName, _Default}) when is_atom(FieldName), FieldName =/= '__struct__' ->
                        {true, {type, Anno, map_field_exact, [{atom, Anno, FieldName}, {type, Anno, any, []}]}};
                    (_) ->
                        false
                end,
                StructFields
            ),
            StructTagAst = {type, Anno, map_field_exact, [{atom, Anno, '__struct__'}, {atom, Anno, Mod}]},
            MapTypeAst = {type, Anno, map, [StructTagAst | FieldAsts]},
            [
                {attribute, Anno, export_type, [{t, 0}]},
                {attribute, Anno, type, {t, MapTypeAst, []}}
            ]
    end;
extract_struct_forms(_Mod, _Struct, _SpecsForms) ->
    [].

translate_definition({{Name, Arity}, Kind, Meta, Clauses}) when is_list(Clauses) ->
    Anno = meta_anno(Meta),
    {ErlName, ErlArity, ExtraArg} = case Kind of
        K when K =:= defmacro; K =:= defmacrop ->
            {list_to_atom("MACRO-" ++ atom_to_list(Name)), Arity + 1, [{var, Anno, '_@CALLER'}]};
        _ ->
            {Name, Arity, []}
    end,
    ErlClauses = [begin
        {clause, CAnno, Pats, Guards, Body} = translate_clause(C, Name),
        {clause, CAnno, ExtraArg ++ Pats, Guards, Body}
    end || C <- Clauses],
    FunForm = {function, Anno, ErlName, ErlArity, ErlClauses},
    case is_elixir_generated(Name, Meta) of
        true ->
            [{attribute, Anno, compiler_generated, {ErlName, ErlArity}}, FunForm];
        false ->
            [FunForm]
    end.

is_elixir_generated(Name, Meta) ->
    case atom_to_list(Name) of
        "__" ++ _ -> true;
        Str ->
            string:str(Str, "overridable") > 0 orelse
            proplists:get_value(context, Meta) =:= elixir_def orelse
            proplists:get_value(generated, Meta) =:= true
    end.

translate_clause({Meta, Args, Guards, Body}, CurrentFun) when is_list(Args), is_list(Guards) ->
    Anno = meta_anno(Meta),
    PatArgs = [translate_pattern(A) || A <- Args],
    ErlGuards = [[translate_guard(G)] || G <- Guards],
    ErlBody = translate_body(Body, CurrentFun),
    {clause, Anno, PatArgs, ErlGuards, ErlBody};
translate_clause(_, _CurrentFun) ->
    Anno = erl_anno:new(1),
    {clause, Anno, [], [], [{atom, Anno, ok}]}.

translate_body(Body) ->
    translate_body(Body, undefined).

translate_body({'__block__', _Meta, Exprs}, CurrentFun) when is_list(Exprs), Exprs =/= [] ->
    [translate_expr_with_fun(E, CurrentFun) || E <- Exprs];
translate_body(SingleExpr, CurrentFun) ->
    [translate_expr_with_fun(SingleExpr, CurrentFun)].

translate_expr_with_fun({super, Meta, Args}, CurrentFun) when is_atom(CurrentFun), is_list(Args) ->
    Anno = meta_anno(Meta),
    {call, Anno, {atom, Anno, CurrentFun}, [translate_expr(A) || A <- Args]};
translate_expr_with_fun(Other, _CurrentFun) ->
    translate_expr(Other).

translate_pattern({'_', Meta, Ctx}) when is_atom(Ctx) ->
    {var, meta_anno(Meta), '_'};
translate_pattern({VarName, Meta, Ctx}) when is_atom(VarName), is_atom(Ctx) ->
    {var, meta_anno(Meta), elixir_var(VarName, Meta, Ctx)};
translate_pattern({'^', _Meta, [Inner]}) ->
    translate_pattern(Inner);
translate_pattern({'=', Meta, [P1, P2]}) ->
    {match, meta_anno(Meta), translate_pattern(P1), translate_pattern(P2)};
translate_pattern({'%', Meta, [{'_', _, _}, {'%{}', _, Pairs}]}) when is_list(Pairs) ->
    Anno = meta_anno(Meta),
    TagField = {map_field_exact, Anno, {atom, Anno, '__struct__'}, {var, Anno, '_'}},
    {map, Anno, [TagField | translate_map_pat_pairs(Anno, Pairs)]};
translate_pattern({'%', Meta, [StructModAst, {'%{}', _, Pairs}]}) when is_list(Pairs) ->
    Anno = meta_anno(Meta),
    TagVal = case StructModAst of
        Mod when is_atom(Mod) -> {atom, Anno, Mod};
        {'__aliases__', _, _} -> {atom, Anno, unwrap_atom(StructModAst)};
        _ -> translate_pattern(StructModAst)
    end,
    TagField = {map_field_exact, Anno, {atom, Anno, '__struct__'}, TagVal},
    {map, Anno, [TagField | translate_map_pat_pairs(Anno, Pairs)]};
translate_pattern({'%{}', Meta, Pairs}) when is_list(Pairs) ->
    Anno = meta_anno(Meta),
    {map, Anno, translate_map_pat_pairs(Anno, Pairs)};
translate_pattern({'{}', Meta, Elems}) when is_list(Elems) ->
    {tuple, meta_anno(Meta), [translate_pattern(E) || E <- Elems]};
translate_pattern({A, B}) ->
    Anno = erl_anno:new(1),
    {tuple, Anno, [translate_pattern(A), translate_pattern(B)]};
translate_pattern(List) when is_list(List) ->
    translate_pattern_list(List);
translate_pattern(Int) when is_integer(Int) ->
    {integer, erl_anno:new(1), Int};
translate_pattern(Float) when is_float(Float) ->
    {float, erl_anno:new(1), Float};
translate_pattern(Atom) when is_atom(Atom) ->
    {atom, erl_anno:new(1), Atom};
translate_pattern({'<<>>', Meta, Segments}) when is_list(Segments) ->
    Anno = meta_anno(Meta),
    {bin, Anno, [translate_bin_pat_segment(Anno, S) || S <- Segments]};
translate_pattern(Bin) when is_binary(Bin) ->
    Anno = erl_anno:new(1),
    {bin, Anno, [{bin_element, Anno, {string, Anno, binary_to_list(Bin)}, default, default}]};
translate_pattern(_) ->
    {var, erl_anno:new(1), '_'}.

translate_map_pat_pairs(Anno, Pairs) when is_list(Pairs) ->
    lists:flatmap(
        fun
            ({'|', _, [_Base, InnerPairs]}) when is_list(InnerPairs) ->
                translate_map_pat_pairs(Anno, InnerPairs);
            ({K, V}) ->
                [{map_field_exact, Anno, translate_pattern(K), translate_pattern(V)}];
            (_) ->
                []
        end,
        Pairs
    );
translate_map_pat_pairs(_Anno, _) ->
    [].

translate_guard(Expr) ->
    translate_expr(Expr).

translate_expr({'__block__', _Meta, [Single]}) ->
    translate_expr(Single);
translate_expr({is_nil, Meta, [Arg]}) ->
    Anno = meta_anno(Meta),
    {op, Anno, '==', translate_expr(Arg), {atom, Anno, nil}};
translate_expr({'__block__', Meta, Exprs}) when is_list(Exprs), Exprs =/= [] ->
    {'block', meta_anno(Meta), [translate_expr(E) || E <- Exprs]};
translate_expr({'=', Meta, [Pat, Rhs]}) ->
    {match, meta_anno(Meta), translate_pattern(Pat), translate_expr(Rhs)};
translate_expr({'case', Meta, [Scrutinee, Blocks]}) when is_list(Blocks) ->
    Anno = meta_anno(Meta),
    DoClauses = case proplists:get_value(do, Blocks, []) of
        L when is_list(L) -> L;
        _ -> []
    end,
    {'case', Anno, translate_expr(Scrutinee), [translate_case_clause(C) || C <- DoClauses]};
translate_expr({'cond', Meta, [Blocks]}) when is_list(Blocks) ->
    Anno = meta_anno(Meta),
    DoClauses = case proplists:get_value(do, Blocks, []) of
        L when is_list(L) -> L;
        _ -> []
    end,
    translate_cond_clauses(DoClauses, Anno);
translate_expr({'with', Meta, Args}) when is_list(Args), Args =/= [] ->
    Anno = meta_anno(Meta),
    case lists:last(Args) of
        Blocks when is_list(Blocks) ->
            Clauses = lists:droplast(Args),
            DoAst = proplists:get_value(do, Blocks, nil),
            ElseClauses = case proplists:get_value('else', Blocks, []) of
                EL when is_list(EL) -> EL;
                _ -> []
            end,
            translate_with_clauses(Clauses, DoAst, ElseClauses, Anno);
        _ ->
            {atom, Anno, nil}
    end;
translate_expr({'for', Meta, Args}) when is_list(Args), Args =/= [] ->
    Anno = meta_anno(Meta),
    case lists:last(Args) of
        Opts when is_list(Opts) ->
            translate_for(Anno, lists:droplast(Args), Opts);
        _ ->
            {nil, Anno}
    end;
translate_expr({'receive', Meta, [Blocks]}) when is_list(Blocks) ->
    Anno = meta_anno(Meta),
    DoClauses = case proplists:get_value(do, Blocks, []) of
        L when is_list(L) -> [translate_case_clause(C) || C <- L];
        _ -> []
    end,
    case proplists:get_value('after', Blocks, undefined) of
        [{'->', _, [[TimeoutAst], AfterBody]} | _] ->
            {'receive', Anno, DoClauses, translate_expr(TimeoutAst), translate_body(AfterBody)};
        _ ->
            {'receive', Anno, DoClauses}
    end;
translate_expr({'try', Meta, [Blocks]}) when is_list(Blocks) ->
    Anno = meta_anno(Meta),
    BodyExprs = case proplists:get_value(do, Blocks, undefined) of
        undefined -> [{atom, Anno, nil}];
        DoAst -> translate_body(DoAst)
    end,
    ElseClauses = case proplists:get_value('else', Blocks, []) of
        EL when is_list(EL) -> [translate_case_clause(C) || C <- EL];
        _ -> []
    end,
    RescueClauses = case proplists:get_value(rescue, Blocks, []) of
        RL when is_list(RL) -> [translate_try_catch_clause(error, C) || C <- RL];
        _ -> []
    end,
    CatchClauses = case proplists:get_value('catch', Blocks, []) of
        CL when is_list(CL) -> [translate_try_catch_clause(throw, C) || C <- CL];
        _ -> []
    end,
    AfterExprs = case proplists:get_value('after', Blocks, undefined) of
        undefined -> [];
        AfterAst -> translate_body(AfterAst)
    end,
    {'try', Anno, BodyExprs, ElseClauses, RescueClauses ++ CatchClauses, AfterExprs};
translate_expr({'<<>>', Meta, Segments}) when is_list(Segments) ->
    Anno = meta_anno(Meta),
    {bin, Anno, [translate_bin_segment(Anno, S) || S <- Segments]};
translate_expr({'%', Meta, [_StructModAst, {'%{}', _, [{'|', _, [Base, Pairs]}]}]}) when is_list(Pairs) ->
    Anno = meta_anno(Meta),
    {map, Anno, translate_expr(Base), translate_map_expr_pairs(Anno, Pairs)};
translate_expr({'%', Meta, [StructModAst, {'%{}', _, Pairs}]}) when is_list(Pairs) ->
    Anno = meta_anno(Meta),
    StructMod = unwrap_atom(StructModAst),
    TagField = {map_field_exact, Anno, {atom, Anno, '__struct__'}, {atom, Anno, StructMod}},
    {map, Anno, [TagField | translate_map_expr_pairs(Anno, Pairs)]};
translate_expr({'%{}', Meta, [{'|', _, [Base, Pairs]}]}) when is_list(Pairs) ->
    Anno = meta_anno(Meta),
    {map, Anno, translate_expr(Base), translate_map_expr_pairs(Anno, Pairs)};
translate_expr({'%{}', Meta, Pairs}) when is_list(Pairs) ->
    Anno = meta_anno(Meta),
    {map, Anno, translate_map_expr_pairs(Anno, Pairs)};
translate_expr({'{}', Meta, Elems}) when is_list(Elems) ->
    {tuple, meta_anno(Meta), [translate_expr(E) || E <- Elems]};
translate_expr({{'.', _, [erlang, Op]}, Meta, [L, R]}) ->
    case is_erl_binop(Op) of
        true ->
            {op, meta_anno(Meta), Op, translate_expr(L), translate_expr(R)};
        false ->
            Anno = meta_anno(Meta),
            {call, Anno, {remote, Anno, {atom, Anno, erlang}, {atom, Anno, Op}}, [translate_expr(L), translate_expr(R)]}
    end;
translate_expr({{'.', _, [erlang, Op]}, Meta, [Arg]}) ->
    case is_erl_unop(Op) of
        true ->
            {op, meta_anno(Meta), Op, translate_expr(Arg)};
        false ->
            Anno = meta_anno(Meta),
            {call, Anno, {remote, Anno, {atom, Anno, erlang}, {atom, Anno, Op}}, [translate_expr(Arg)]}
    end;
translate_expr({{'.', _, [{FunVar, FunMeta, Ctx}]}, Meta, Args}) when is_atom(FunVar), is_atom(Ctx), is_list(Args) ->
    Anno = meta_anno(Meta),
    {call, Anno, {var, Anno, elixir_var(FunVar, FunMeta, Ctx)}, [translate_expr(A) || A <- Args]};
translate_expr({{'.', _, [Target]}, Meta, Args}) when is_list(Args) ->
    Anno = meta_anno(Meta),
    {call, Anno, translate_expr(Target), [translate_expr(A) || A <- Args]};
translate_expr({{'.', _, [Target, Field]}, Meta, []}) when is_atom(Field) ->
    Anno = meta_anno(Meta),
    case Target of
        Mod when is_atom(Mod) ->
            {call, Anno, {remote, Anno, {atom, Anno, Mod}, {atom, Anno, Field}}, []};
        {'__aliases__', _, _} ->
            {call, Anno, {remote, Anno, {atom, Anno, unwrap_atom(Target)}, {atom, Anno, Field}}, []};
        _ ->
            case proplists:get_bool(no_parens, Meta) of
                true ->
                    {call, Anno, {remote, Anno, {atom, Anno, erlang}, {atom, Anno, map_get}}, [{atom, Anno, Field}, translate_expr(Target)]};
                false ->
                    {call, Anno, {remote, Anno, translate_expr(Target), {atom, Anno, Field}}, []}
            end
    end;
translate_expr({{'.', _, [ModAst, FunAtom]}, Meta, Args}) when is_atom(FunAtom), is_list(Args) ->
    Anno = meta_anno(Meta),
    {call, Anno, {remote, Anno, translate_expr(ModAst), {atom, Anno, FunAtom}}, [translate_expr(A) || A <- Args]};
translate_expr({fn, Meta, Clauses}) when is_list(Clauses) ->
    Anno = meta_anno(Meta),
    ErlClauses = [translate_case_clause(C) || C <- Clauses],
    {'fun', Anno, {clauses, ErlClauses}};
translate_expr({'/', Meta, [{Fun, _FunMeta, Ctx}, Arity]})
  when is_atom(Fun), is_atom(Ctx), is_integer(Arity) ->
    Anno = meta_anno(Meta),
    {'fun', Anno, {function, Fun, Arity}};
translate_expr({'&', Meta, [{'/', _, [{Fun, _FunMeta, Ctx}, Arity]}]})
  when is_atom(Fun), is_atom(Ctx), is_integer(Arity) ->
    Anno = meta_anno(Meta),
    {'fun', Anno, {function, Fun, Arity}};
translate_expr({'/', Meta, [{{'.', _, [Mod, Fun]}, _, []}, Arity]})
  when is_atom(Fun), is_integer(Arity) ->
    Anno = meta_anno(Meta),
    {'fun', Anno, {function, translate_expr(Mod), {atom, Anno, Fun}, {integer, Anno, Arity}}};
translate_expr({'&', Meta, [{'/', _, [{{'.', _, [Mod, Fun]}, _, []}, Arity]}]})
  when is_atom(Fun), is_integer(Arity) ->
    Anno = meta_anno(Meta),
    {'fun', Anno, {function, translate_expr(Mod), {atom, Anno, Fun}, {integer, Anno, Arity}}};
translate_expr({'&', Meta, [{Fun, FunMeta, Ctx}]}) when is_atom(Fun), is_atom(Ctx) ->
    Anno = meta_anno(Meta),
    {var, Anno, elixir_var(Fun, FunMeta, Ctx)};
translate_expr({'&', Meta, [{{'.', _, [Mod, Fun]}, _, []}, Arity]}) when is_integer(Arity) ->
    Anno = meta_anno(Meta),
    {'fun', Anno, {function, translate_expr(Mod), {atom, Anno, Fun}, {integer, Anno, Arity}}};
translate_expr({'_', Meta, Ctx}) when is_atom(Ctx) ->
    {var, meta_anno(Meta), '_'};
translate_expr({VarName, Meta, Ctx}) when is_atom(VarName), is_atom(Ctx) ->
    {var, meta_anno(Meta), elixir_var(VarName, Meta, Ctx)};
translate_expr({Op, Meta, [L, R]}) when is_atom(Op) ->
    case is_erl_binop(Op) of
        true ->
            {op, meta_anno(Meta), Op, translate_expr(L), translate_expr(R)};
        false ->
            Anno = meta_anno(Meta),
            {call, Anno, {atom, Anno, Op}, [translate_expr(L), translate_expr(R)]}
    end;
translate_expr({Op, Meta, [Arg]}) when is_atom(Op) ->
    case is_erl_unop(Op) of
        true ->
            {op, meta_anno(Meta), Op, translate_expr(Arg)};
        false ->
            Anno = meta_anno(Meta),
            {call, Anno, {atom, Anno, Op}, [translate_expr(Arg)]}
    end;
translate_expr({FunAtom, Meta, Args}) when is_atom(FunAtom), is_list(Args) ->
    Anno = meta_anno(Meta),
    {call, Anno, {atom, Anno, FunAtom}, [translate_expr(A) || A <- Args]};
translate_expr({A, B}) ->
    Anno = erl_anno:new(1),
    {tuple, Anno, [translate_expr(A), translate_expr(B)]};
translate_expr(List) when is_list(List) ->
    translate_expr_list(List);
translate_expr(Int) when is_integer(Int) ->
    {integer, erl_anno:new(1), Int};
translate_expr(Float) when is_float(Float) ->
    {float, erl_anno:new(1), Float};
translate_expr(Atom) when is_atom(Atom) ->
    {atom, erl_anno:new(1), Atom};
translate_expr(Bin) when is_binary(Bin) ->
    Anno = erl_anno:new(1),
    {bin, Anno, [{bin_element, Anno, {string, Anno, binary_to_list(Bin)}, default, default}]};
translate_expr(_) ->
    {atom, erl_anno:new(1), ok}.

translate_case_clause({'->', Meta, [[{'when', _, ArgsAndGuard}], Body]})
  when is_list(ArgsAndGuard), length(ArgsAndGuard) >= 2 ->
    Pats = lists:droplast(ArgsAndGuard),
    Guard = lists:last(ArgsAndGuard),
    {clause, meta_anno(Meta), [translate_pattern(P) || P <- Pats], [[translate_guard(Guard)]], translate_body(Body)};
translate_case_clause({'->', Meta, [[Pat], Body]}) ->
    {clause, meta_anno(Meta), [translate_pattern(Pat)], [], translate_body(Body)};
translate_case_clause({'->', Meta, [Pats, Body]}) when is_list(Pats) ->
    {clause, meta_anno(Meta), [translate_pattern(P) || P <- Pats], [], translate_body(Body)};
translate_case_clause(_) ->
    Anno = erl_anno:new(1),
    {clause, Anno, [{var, Anno, '_'}], [], [{atom, Anno, ok}]}.

translate_try_catch_clause(DefaultKind, {'->', Meta, [[KindPat, ValPat], Body]}) ->
    Anno = meta_anno(Meta),
    _ = DefaultKind,
    CatchPat = {tuple, Anno, [translate_pattern(KindPat), translate_pattern(ValPat), {var, Anno, '_'}]},
    {clause, Anno, [CatchPat], [], translate_body(Body)};
translate_try_catch_clause(error, {'->', Meta, [[{'in', _, [VarAst, ExModAst]}], Body]}) ->
    Anno = meta_anno(Meta),
    MsgField = {map_field_exact, Anno, {atom, Anno, message}, {bin, Anno, []}},
    StructFields = case ExModAst of
        [SingleMod] -> [{map_field_exact, Anno, {atom, Anno, '__struct__'}, {atom, Anno, unwrap_atom(SingleMod)}}, MsgField];
        L when is_list(L) -> [MsgField];
        _ -> [{map_field_exact, Anno, {atom, Anno, '__struct__'}, {atom, Anno, unwrap_atom(ExModAst)}}, MsgField]
    end,
    ExPat = {match, Anno, translate_pattern(VarAst), {map, Anno, StructFields}},
    CatchPat = {tuple, Anno, [{atom, Anno, error}, ExPat, {var, Anno, '_'}]},
    {clause, Anno, [CatchPat], [], translate_body(Body)};
translate_try_catch_clause(DefaultKind, {'->', Meta, [[Pat], Body]}) ->
    Anno = meta_anno(Meta),
    CatchPat = {tuple, Anno, [{atom, Anno, DefaultKind}, translate_pattern(Pat), {var, Anno, '_'}]},
    {clause, Anno, [CatchPat], [], translate_body(Body)};
translate_try_catch_clause(_DefaultKind, Other) ->
    translate_case_clause(Other).

body_to_expr(_Anno, [Expr]) ->
    Expr;
body_to_expr(Anno, Exprs) when is_list(Exprs) ->
    {'block', Anno, Exprs}.

translate_cond_clauses([], Anno) ->
    {atom, Anno, nil};
translate_cond_clauses([{'->', CMeta, [[true], Body]} | _], _Anno) ->
    CAnno = meta_anno(CMeta),
    body_to_expr(CAnno, translate_body(Body));
translate_cond_clauses([{'->', CMeta, [[CondExpr], Body]} | Rest], Anno) ->
    CAnno = meta_anno(CMeta),
    RestExpr = translate_cond_clauses(Rest, Anno),
    CondVar = {var, CAnno, '_cond_val'},
    FalsyGuard = [[{op, CAnno, 'orelse',
                    {op, CAnno, '=:=', CondVar, {atom, CAnno, false}},
                    {op, CAnno, '=:=', CondVar, {atom, CAnno, nil}}}]],
    {'case', CAnno, translate_expr(CondExpr), [
        {clause, CAnno, [CondVar], FalsyGuard, [RestExpr]},
        {clause, CAnno, [{var, CAnno, '_'}], [], translate_body(Body)}
    ]};
translate_cond_clauses([_ | Rest], Anno) ->
    translate_cond_clauses(Rest, Anno).

translate_with_clauses(Clauses, DoAst, [], Anno) ->
    translate_with_unwrapped(Clauses, DoAst, Anno);
translate_with_clauses(Clauses, DoAst, ElseClauses, Anno) ->
    Inner = translate_with_tagged(Clauses, DoAst, Anno),
    OkClause = {clause, Anno,
                [{tuple, Anno, [{atom, Anno, '__with_ok__'}, {var, Anno, '_with_ok_val'}]}],
                [],
                [{var, Anno, '_with_ok_val'}]},
    ElseCase = {'case', Anno, {var, Anno, '_with_fail_val'}, [translate_case_clause(C) || C <- ElseClauses]},
    ErrClause = {clause, Anno,
                 [{tuple, Anno, [{atom, Anno, '__with_else__'}, {var, Anno, '_with_fail_val'}]}],
                 [],
                 [ElseCase]},
    {'case', Anno, Inner, [OkClause, ErrClause]}.

translate_with_unwrapped([], DoAst, Anno) ->
    body_to_expr(Anno, translate_body(DoAst));
translate_with_unwrapped([{'<-', CMeta, [Pat, Rhs]} | Rest], DoAst, Anno) ->
    CAnno = meta_anno(CMeta),
    RestExpr = translate_with_unwrapped(Rest, DoAst, Anno),
    {ErlPat, Guards} = split_guarded_pattern(Pat),
    FailClause = {clause, CAnno, [{var, CAnno, '_with_fail'}], [], [{var, CAnno, '_with_fail'}]},
    {'case', CAnno, translate_expr(Rhs), [
        {clause, CAnno, [ErlPat], Guards, [RestExpr]},
        FailClause
    ]};
translate_with_unwrapped([Other | Rest], DoAst, Anno) ->
    {'block', Anno, [translate_expr(Other), translate_with_unwrapped(Rest, DoAst, Anno)]}.

translate_with_tagged([], DoAst, Anno) ->
    {tuple, Anno, [{atom, Anno, '__with_ok__'}, body_to_expr(Anno, translate_body(DoAst))]};
translate_with_tagged([{'<-', CMeta, [Pat, Rhs]} | Rest], DoAst, Anno) ->
    CAnno = meta_anno(CMeta),
    RestExpr = translate_with_tagged(Rest, DoAst, Anno),
    {ErlPat, Guards} = split_guarded_pattern(Pat),
    FailTuple = {tuple, CAnno, [{atom, CAnno, '__with_else__'}, {var, CAnno, '_with_fail'}]},
    FailClause = {clause, CAnno, [{var, CAnno, '_with_fail'}], [], [FailTuple]},
    {'case', CAnno, translate_expr(Rhs), [
        {clause, CAnno, [ErlPat], Guards, [RestExpr]},
        FailClause
    ]};
translate_with_tagged([Other | Rest], DoAst, Anno) ->
    {'block', Anno, [translate_expr(Other), translate_with_tagged(Rest, DoAst, Anno)]}.

split_guarded_pattern({'when', _, [Pat, Guard]}) ->
    {translate_pattern(Pat), [[translate_guard(Guard)]]};
split_guarded_pattern(Pat) ->
    {translate_pattern(Pat), []}.

translate_for(Anno, QualArgs, Opts) ->
    Qualifiers = [translate_for_qualifier(Q) || Q <- QualArgs],
    case proplists:get_value(reduce, Opts, undefined) of
        undefined ->
            DoAst = proplists:get_value(do, Opts, nil),
            LcExpr = {lc, Anno, body_to_expr(Anno, translate_body(DoAst)), Qualifiers},
            case proplists:get_value(into, Opts, []) of
                [] ->
                    LcExpr;
                {'%{}', _, []} ->
                    {call, Anno, {remote, Anno, {atom, Anno, maps}, {atom, Anno, from_list}}, [LcExpr]};
                {'<<>>', _, []} ->
                    {call, Anno, {remote, Anno, {atom, Anno, erlang}, {atom, Anno, iolist_to_binary}}, [LcExpr]};
                IntoAst ->
                    {'block', Anno, [LcExpr, translate_expr(IntoAst)]}
            end;
        InitAst ->
            Vars = lists:usort(lists:flatmap(fun collect_qualifier_vars/1, Qualifiers)),
            VarTuple = {tuple, Anno, [{var, Anno, V} || V <- Vars]},
            ElemList = {lc, Anno, VarTuple, Qualifiers},
            DoClauses = case proplists:get_value(do, Opts, []) of
                L when is_list(L) -> L;
                _ -> []
            end,
            FunClauses = [
                begin
                    CAnno = meta_anno(CMeta),
                    {clause, CAnno, [VarTuple, translate_pattern(AccPat)], [], translate_body(Body)}
                end
                || {'->', CMeta, [[AccPat], Body]} <- DoClauses
            ],
            FunAst = case FunClauses of
                [] -> {'fun', Anno, {clauses, [{clause, Anno, [VarTuple, {var, Anno, '_acc'}], [], [{var, Anno, '_acc'}]}]}};
                _ -> {'fun', Anno, {clauses, FunClauses}}
            end,
            {call, Anno, {remote, Anno, {atom, Anno, lists}, {atom, Anno, foldl}}, [FunAst, translate_expr(InitAst), ElemList]}
    end.

translate_for_qualifier({'<-', Meta, [Pat, ListExpr]}) ->
    {generate, meta_anno(Meta), translate_pattern(Pat), translate_expr(ListExpr)};
translate_for_qualifier({'<<>>', Meta, [{'<-', _, [Pat, BinExpr]}]}) ->
    {b_generate, meta_anno(Meta), translate_pattern(Pat), translate_expr(BinExpr)};
translate_for_qualifier(FilterExpr) ->
    translate_expr(FilterExpr).

collect_qualifier_vars({generate, _, Pat, _}) ->
    collect_pat_vars(Pat);
collect_qualifier_vars({b_generate, _, Pat, _}) ->
    collect_pat_vars(Pat);
collect_qualifier_vars(_) ->
    [].

collect_pat_vars({var, _, '_'}) ->
    [];
collect_pat_vars({var, _, Name}) ->
    [Name];
collect_pat_vars(T) when is_tuple(T) ->
    collect_pat_vars(tuple_to_list(T));
collect_pat_vars(L) when is_list(L) ->
    lists:flatmap(fun collect_pat_vars/1, L);
collect_pat_vars(_) ->
    [].

translate_bin_segment(_DefaultAnno, {'::', Meta, [Expr, Spec]}) ->
    Anno = meta_anno(Meta),
    {bin_element, Anno, translate_expr(Expr), extract_bin_size(Spec), extract_bin_tsl(Spec)};
translate_bin_segment(Anno, Expr) ->
    {bin_element, Anno, translate_expr(Expr), default, default}.

translate_bin_pat_segment(_DefaultAnno, {'::', Meta, [Expr, Spec]}) ->
    Anno = meta_anno(Meta),
    {bin_element, Anno, translate_pattern(Expr), extract_bin_size(Spec), extract_bin_tsl(Spec)};
translate_bin_pat_segment(Anno, Expr) ->
    {bin_element, Anno, translate_pattern(Expr), default, default}.

extract_bin_tsl({'-', _, [L, R]}) ->
    merge_tsl(extract_bin_tsl(L), extract_bin_tsl(R));
extract_bin_tsl({TypeAtom, _, Ctx})
  when is_atom(Ctx),
       (TypeAtom =:= binary orelse TypeAtom =:= bytes orelse
        TypeAtom =:= bitstring orelse TypeAtom =:= bits orelse
        TypeAtom =:= integer orelse TypeAtom =:= float orelse
        TypeAtom =:= utf8 orelse TypeAtom =:= utf16 orelse TypeAtom =:= utf32 orelse
        TypeAtom =:= signed orelse TypeAtom =:= unsigned) ->
    [TypeAtom];
extract_bin_tsl(_) ->
    default.

merge_tsl(default, R) -> R;
merge_tsl(L, default) -> L;
merge_tsl(L, R) -> L ++ R.

translate_pattern_list([]) ->
    {nil, erl_anno:new(1)};
translate_pattern_list([{'|', Meta, [H, T]}]) ->
    {cons, meta_anno(Meta), translate_pattern(H), translate_pattern(T)};
translate_pattern_list([H | T]) ->
    Anno = erl_anno:new(1),
    {cons, Anno, translate_pattern(H), translate_pattern_list(T)}.

translate_expr_list([]) ->
    {nil, erl_anno:new(1)};
translate_expr_list([{'|', Meta, [H, T]}]) ->
    {cons, meta_anno(Meta), translate_expr(H), translate_expr(T)};
translate_expr_list([H | T]) ->
    Anno = erl_anno:new(1),
    {cons, Anno, translate_expr(H), translate_expr_list(T)}.

extract_bin_size({'-', _, [L, R]}) ->
    case extract_bin_size(L) of
        default -> extract_bin_size(R);
        SizeAst -> SizeAst
    end;
extract_bin_size({size, _, [SizeExpr]}) ->
    translate_expr(SizeExpr);
extract_bin_size(_) ->
    default.

translate_map_expr_pairs(Anno, Pairs) when is_list(Pairs) ->
    lists:flatmap(
        fun
            ({'|', _, [_Base, InnerPairs]}) when is_list(InnerPairs) ->
                translate_map_expr_pairs(Anno, InnerPairs);
            ({K, V}) ->
                [{map_field_exact, Anno, translate_expr(K), translate_expr(V)}];
            (_) ->
                []
        end,
        Pairs
    );
translate_map_expr_pairs(_Anno, _) ->
    [].

is_erl_binop('+') -> true;
is_erl_binop('-') -> true;
is_erl_binop('*') -> true;
is_erl_binop('/') -> true;
is_erl_binop('div') -> true;
is_erl_binop('rem') -> true;
is_erl_binop('andalso') -> true;
is_erl_binop('orelse') -> true;
is_erl_binop('and') -> true;
is_erl_binop('or') -> true;
is_erl_binop('xor') -> true;
is_erl_binop('>') -> true;
is_erl_binop('>=') -> true;
is_erl_binop('<') -> true;
is_erl_binop('=<') -> true;
is_erl_binop('=:=') -> true;
is_erl_binop('==') -> true;
is_erl_binop('++') -> true;
is_erl_binop('--') -> true;
is_erl_binop(_) -> false.

is_erl_unop('not') -> true;
is_erl_unop('-') -> true;
is_erl_unop('+') -> true;
is_erl_unop(_) -> false.

unwrap_atom(Atom) when is_atom(Atom) -> Atom;
unwrap_atom({'__aliases__', _, Parts}) when is_list(Parts) ->
    ModBins = [atom_to_binary(P, utf8) || P <- Parts, is_atom(P)],
    binary_to_atom(iolist_to_binary(lists:join(<<".">>, [<<"Elixir">> | ModBins])), utf8);
unwrap_atom(_) -> 'Elixir.Any'.

elixir_var(VarName, Meta, Ctx) ->
    VerSuffix = case is_list(Meta) of
        true ->
            case proplists:get_value(version, Meta) of
                Ver when is_integer(Ver) -> <<"@", (integer_to_binary(Ver))/binary>>;
                _ -> <<>>
            end;
        false ->
            <<>>
    end,
    CtxSuffix = case Ctx of
        nil -> <<>>;
        _ when is_atom(Ctx) -> <<"@", (atom_to_binary(Ctx, utf8))/binary>>
    end,
    binary_to_atom(
        <<(atom_to_binary(VarName, utf8))/binary, VerSuffix/binary, CtxSuffix/binary>>,
        utf8
    ).

meta_anno(Meta) when is_list(Meta) ->
    case proplists:get_value(line, Meta, 1) of
        Line when is_integer(Line), Line >= 0 -> erl_anno:new(Line);
        _ -> erl_anno:new(1)
    end;
meta_anno(Line) when is_integer(Line), Line >= 0 ->
    erl_anno:new(Line);
meta_anno(_) ->
    erl_anno:new(1).
