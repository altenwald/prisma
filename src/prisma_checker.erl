%% @doc Hybrid static analyzer combining Success Typing and Gradual Typing.
-module(prisma_checker).

-include("prisma.hrl").

-export([
    check_module/2,
    check_module/3,
    check_pplt/2,
    check_pplt/3,
    format_warning/1,
    format_warning/2,
    severity/1,
    report/2,
    format_warnings/1,
    format_warnings/2,
    should_color/1,
    colorize/3
]).

%% The kind as it is written in the text formats: a warning says so, an error is just its kind.
kind_label(Kind) ->
    case severity(Kind) of
        warning -> "warning: " ++ atom_to_list(Kind);
        _ -> atom_to_list(Kind)
    end.

%% @doc How serious a finding is: `error' (it fails when the code runs), `warning' (certain or handled, but it does not fail: dead code, an unused
%% parameter, a failure that a `try' swallows) or `note' (something that was not checked: it is counted and not listed).
-spec severity(atom()) -> error | warning | note.
severity(handled_undef) -> warning;
severity(dead_code) -> warning;
severity(oxbow_code) -> warning;
severity(system_branch) -> note;
severity(_) -> error.

%% @doc What a command prints and whether it fails. Errors fail; warnings do not unless `warnings_as_errors', and `no_warnings' leaves
%% them out; notes are only counted (`unchecked'). `output' is what goes to stdout and `unchecked' what the caller says on stderr.
-spec report([#prisma_warning{}], map()) ->
    #{output := iodata(), failed := boolean(), errors := non_neg_integer(), warnings := non_neg_integer(), unchecked := non_neg_integer()}.
report(All, Opts) ->
    Unchecked = length([W || W <- All, severity(W#prisma_warning.kind) =:= note]),
    Errors = [W || W <- All, severity(W#prisma_warning.kind) =:= error],
    Warnings = case maps:get(no_warnings, Opts, false) of
        true -> [];
        false -> [W || W <- All, severity(W#prisma_warning.kind) =:= warning]
    end,
    Shown = [W || W <- All, lists:member(W, Errors) orelse lists:member(W, Warnings)],
    Output = case Shown of
        [] ->
            case maps:get(format, Opts, human) of
                json -> <<"[]\n">>;
                _ ->
                    [
                        format_timing(Opts),
                        colorize("Prisma: 0 warnings found.", "\e[1;32m", should_color(Opts)),
                        $\n
                    ]
            end;
        _ ->
            case maps:get(format, Opts, human) of
                json ->
                    [format_warnings(Shown, Opts), $\n];
                _ ->
                    Timing = case format_timing(Opts) of
                        [] -> [];
                        T -> ["\n", T]
                    end,
                    [format_warnings(Shown, Opts), $\n, Timing]
            end
    end,
    Failed = Errors =/= [] orelse (maps:get(warnings_as_errors, Opts, false) andalso Warnings =/= []),
    #{output => Output, failed => Failed, errors => length(Errors), warnings => length(Warnings), unchecked => Unchecked}.

format_timing(Opts) ->
    case maps:get(format, Opts, human) of
        human ->
            case maps:find(elapsed_us, Opts) of
                {ok, Us} when is_integer(Us), Us >= 0 ->
                    Secs = Us / 1000000,
                    io_lib:format("Finished in ~.3f seconds~n", [Secs]);
                _ ->
                    []
            end;
        _ ->
            []
    end.

%% @doc Analyzes all modules in `TargetPplt' against `DepsPplt' in hybrid mode.
-spec check_pplt(#prisma_pplt{}, #prisma_pplt{}) -> [#prisma_warning{}].
check_pplt(TargetPplt, DepsPplt) ->
    check_pplt(TargetPplt, DepsPplt, #{mode => hybrid}).

%% @doc Analyzes all modules in `TargetPplt' against `DepsPplt' with `Opts'.
-spec check_pplt(#prisma_pplt{}, #prisma_pplt{}, map()) -> [#prisma_warning{}].
check_pplt(#prisma_pplt{modules = TargetMods} = TargetPplt, DepsPplt, Opts) ->
    CombinedPplt = prisma_pplt:merge(DepsPplt, TargetPplt),
    lists:flatmap(
        fun({_Mod, Summary}) ->
            check_module(Summary, CombinedPplt, Opts)
        end,
        lists:sort(maps:to_list(TargetMods))
    ).

%% @doc Analyzes a `#module_summary{}' in hybrid mode.
-spec check_module(#module_summary{}, #prisma_pplt{}) -> [#prisma_warning{}].
check_module(Summary, Pplt) ->
    check_module(Summary, Pplt, #{mode => hybrid}).

%% @doc Analyzes a `#module_summary{}' using the configured mode (`hybrid', `gradual', `discrepancy').
-spec check_module(#module_summary{}, #prisma_pplt{}, map()) -> [#prisma_warning{}].
check_module(#module_summary{file = File, functions = Funcs, behaviours = Behaviours} = Summary, Pplt, Opts) ->
    Mode = maps:get(mode, Opts, hybrid),
    ContractWarnings = lists:flatmap(
        fun({_MFA, Contract}) ->
            check_contract(Contract, Behaviours, Pplt, Mode)
        end,
        lists:sort(maps:to_list(Funcs))
    ),
    OxbowWarnings = case maps:get(oxbow, Opts, true) of
        true -> prisma_oxbow:check_module(Summary, Opts);
        false -> []
    end,
    AllWarns = lists:usort(ContractWarnings ++ OxbowWarnings),
    attach_file_to_warnings(AllWarns, File).

attach_file_to_warnings(Warns, undefined) ->
    Warns;
attach_file_to_warnings(Warns, File) ->
    [case W#prisma_warning.file of
        undefined -> W#prisma_warning{file = File};
        _ -> W
     end || W <- Warns].

check_contract(#func_contract{compiler_generated = true}, _Behaviours, _Pplt, _Mode) ->
    [];
check_contract(Contract, Behaviours, Pplt, Mode) ->
    DiscrepancyWarnings =
        case Mode of
            gradual -> [];
            _ -> collect_discrepancies(Contract, Pplt)
        end,
    GradualWarnings =
        case Mode of
            discrepancy ->
                [];
            _ ->
                SpecBodyWarnings = case Contract#func_contract.declared_specs of
                    [] ->
                        lists:flatmap(
                            fun({BMod, CBSpecs}) ->
                                verify_gradual_spec(
                                    Contract#func_contract.mfa,
                                    BMod,
                                    CBSpecs,
                                    Contract#func_contract.inferred_type,
                                    Contract#func_contract.line,
                                    Pplt
                                )
                            end,
                            callback_specs_for(Contract#func_contract.mfa, Behaviours, Pplt)
                        );
                    DeclaredSpecs ->
                        case verify_gradual_spec(
                            Contract#func_contract.mfa,
                            DeclaredSpecs,
                            Contract#func_contract.inferred_type,
                            Contract#func_contract.line,
                            Pplt
                        ) of
                            [] -> verify_overloaded_clauses(Contract, DeclaredSpecs, Pplt);
                            SpecWs -> SpecWs
                        end
                end,
                CallWarnings = verify_gradual_calls(Contract, Pplt),
                SpecBodyWarnings ++ CallWarnings
        end,
    DiscrepancyCallKeys = maps:from_list([
        {{W#prisma_warning.mfa, W#prisma_warning.line, W#prisma_warning.callee, W#prisma_warning.arg_idx}, true}
        || W <- DiscrepancyWarnings,
           W#prisma_warning.callee =/= undefined,
           W#prisma_warning.arg_idx =/= undefined
    ]),
    FilteredGradual = [
        W || W <- GradualWarnings,
        (W#prisma_warning.kind =/= gradual_mismatch andalso W#prisma_warning.kind =/= discrepancy) orelse
            not maps:is_key(
                {W#prisma_warning.mfa, W#prisma_warning.line, W#prisma_warning.callee, W#prisma_warning.arg_idx},
                DiscrepancyCallKeys
            )
    ],
    lists:usort(DiscrepancyWarnings ++ FilteredGradual).

callback_specs_for({_Mod, F, A}, Behaviours, #prisma_pplt{modules = Mods}) ->
    lists:filtermap(
        fun(BMod) ->
            case maps:find(BMod, Mods) of
                {ok, #module_summary{callbacks = CBs}} ->
                    case maps:find({F, A}, CBs) of
                        {ok, [_ | _] = Specs} -> {true, {BMod, Specs}};
                        _ -> false
                    end;
                _ ->
                    false
            end
        end,
        Behaviours
    ).

collect_discrepancies(#func_contract{mfa = {CallerMod, _, _} = CallerMFA, local_warnings = LocalWarns, call_sites = Sites}, Pplt) ->
    InterModWarns = lists:flatmap(
        fun(Site) ->
            {Line, {CalleeMod, _, _} = CalleeMFA, ActualArgs, Tag} = site_parts(Site),
            case CalleeMod =:= CallerMod orelse Tag =:= environment of
                true ->
                    [];
                false ->
                    check_remote_discrepancy_call(CallerMFA, Line, CalleeMFA, ActualArgs, Pplt, Tag)
            end
        end,
        Sites
    ),
    LocalKeys = maps:from_list([
        {{W#prisma_warning.mfa, W#prisma_warning.line, W#prisma_warning.callee, W#prisma_warning.arg_idx}, true}
        || W <- LocalWarns,
           W#prisma_warning.callee =/= undefined,
           W#prisma_warning.arg_idx =/= undefined
    ]),
    FilteredInterMod = [
        W || W <- InterModWarns,
        W#prisma_warning.kind =/= discrepancy orelse
            not maps:is_key(
                {W#prisma_warning.mfa, W#prisma_warning.line, W#prisma_warning.callee, W#prisma_warning.arg_idx},
                LocalKeys
            )
    ],
    LocalWarns ++ FilteredInterMod.

%% A site is `{Line, MFA, Args}' or has a fourth element that says how the code protects the call (see prisma.hrl).
site_parts({Line, MFA, Args}) -> {Line, MFA, Args, none};
site_parts({Line, MFA, Args, Tag}) -> {Line, MFA, Args, Tag}.

check_remote_discrepancy_call({CallerMod, _, _} = CallerMFA, Line, {CalleeMod, F, A} = CalleeMFA, ActualArgs, Pplt, Tag) ->
    case prisma_pplt:lookup_mfa(CalleeMFA, Pplt) of
        {ok, #func_contract{declared_specs = Specs, inferred_type = Inferred}} ->
            IsPrivateElixir = CallerMod =/= CalleeMod andalso
                not provided_by_the_compiler(CalleeMod, F, A) andalso
                case atom_to_binary(CalleeMod, utf8) of
                    <<"Elixir.", _/binary>> ->
                        case prisma_pplt:lookup_module(CalleeMod, Pplt) of
                            {ok, #module_summary{exports = [_ | _] = Exports}} ->
                                not lists:member({F, A}, Exports);
                            _ ->
                                false
                        end;
                    _ ->
                        false
                end,
            case IsPrivateElixir of
                true ->
                    handled(Tag, unknown_function_warnings(CallerMFA, Line, CalleeMFA, Pplt));
                false ->
                    case resolve_expected_arg_vectors(CallerMod, CalleeMod, Specs, Inferred, Pplt) of
                        {ok, Vectors} ->
                            check_vectors(Vectors, ActualArgs,
                                          fun(Zipped) -> prisma_infer:check_call_site(CallerMFA, Line, CalleeMFA, Zipped) end);
                        _ ->
                            []
                    end
            end;
        error ->
            handled(Tag, unknown_function_warnings(CallerMFA, Line, CalleeMFA, Pplt))
    end.

%% A missing function that the code protects with a `try': `error:undef' is the author saying so; a catch of every error also handles it, but would
%% hide a misspelled name for good, so it is a warning of its own (`handled_undef'), not an error for.
handled(undef_handled, _Warnings) -> [];
handled(any_handled, Warnings) ->
    [W#prisma_warning{kind = handled_undef,
                      message = <<(W#prisma_warning.message)/binary, " (it is handled by a try that catches every error)">>} || W <- Warnings];
handled(_, Warnings) -> Warnings.

%% A call to a function that does not exist in a module the PPLT knows. A module that is not in the PPLT proves nothing (it may just
%% not have been analyzed), a module that is not Erlang (Elixir's generated functions) is left alone, `erlang' is the BIFs, and
%% the compiler adds `module_info/0,1' and `behaviour_info/1' without them being in the code. A function that exists without being
%% exported is not reported either: a module can export everything with a compile attribute.
unknown_function_warnings({CallerMod, _, _} = CallerMFA, Line, {Mod, F, A} = CalleeMFA, Pplt) ->
    case provided_by_the_compiler(Mod, F, A) of
        true ->
            [];
        false ->
            case prisma_pplt:lookup_module(Mod, Pplt) of
                {ok, #module_summary{language = Language, exports = Exports, functions = Funcs}} ->
                    Exists = case CallerMod =/= Mod andalso Language =:= elixir andalso Exports =/= [] of
                        true -> lists:member({F, A}, Exports);
                        false -> lists:member({F, A}, Exports) orelse maps:is_key({Mod, F, A}, Funcs)
                    end,
                    case Exists of
                        true ->
                            [];
                        false ->
                            Arities = lists:sort([FA || {M, Fn, FA} <- maps:keys(Funcs), M =:= Mod, Fn =:= F]),
                            Msg = iolist_to_binary(io_lib:format(
                                "Call to ~s:~s/~B: ~s has no such function~s",
                                [Mod, F, A, Mod, case Arities of
                                                     [] -> "";
                                                     _ -> io_lib:format(" (it has ~s/~s)", [F, lists:join(", ", [integer_to_list(X) || X <- Arities])])
                                                 end])),
                            [#prisma_warning{kind = unknown_function, mfa = CallerMFA, line = Line, message = Msg, callee = CalleeMFA}]
                    end;
                _ ->
                    []
            end
    end.

provided_by_the_compiler(erlang, _, _) -> true;
provided_by_the_compiler(_, '__info__', 1) -> true;
provided_by_the_compiler(_, module_info, 0) -> true;
provided_by_the_compiler(_, module_info, 1) -> true;
provided_by_the_compiler(_, behaviour_info, 1) -> true;
provided_by_the_compiler(_, _, _) -> false.

verify_gradual_calls(#func_contract{mfa = {CallerMod, _, _} = CallerMFA, call_sites = Sites}, Pplt) ->
    lists:flatmap(
        fun(Site) ->
            {Line, {CalleeMod, _, _} = CalleeMFA, ActualArgs, Tag} = site_parts(Site),
            case Tag =:= environment orelse prisma_pplt:lookup_mfa(CalleeMFA, Pplt) of
                true ->
                    [];
                {ok, #func_contract{declared_specs = [ _ | _ ] = Specs, inferred_type = Inferred}} ->
                    case resolve_expected_arg_vectors(CallerMod, CalleeMod, Specs, Inferred, Pplt) of
                        {ok, Vectors} ->
                            check_vectors(Vectors, ActualArgs,
                                          fun(Zipped) -> check_gradual_args(CallerMFA, Line, CalleeMFA, Zipped) end);
                        _ ->
                            []
                    end;
                _ ->
                    []
            end
        end,
        Sites
    ).

%% A value known only by its wide type (`integer()', `number()', `[T]') against a narrower contract is a gap in what is proven, not a
%% contradiction: it is not reported. What is proven to fall outside the contract (a literal, a range, another type) still is.
-spec accepts(term(), term()) -> boolean().
accepts(Actual, Expected) ->
    prisma_type:consistent_subtype(Actual, Expected) orelse unproven_gap(Actual, Expected).

unproven_gap({union, Members}, Expected) ->
    lists:all(fun(M) -> accepts(M, Expected) end, Members);
unproven_gap(Actual, {union, Members}) ->
    lists:any(fun(M) -> unproven_gap(Actual, M) end, Members);
unproven_gap({tuple, As}, {tuple, Es}) when length(As) =:= length(Es) ->
    lists:all(fun({A, E}) -> accepts(A, E) end, lists:zip(As, Es));
unproven_gap(integer, Expected) ->
    narrower_integer(Expected);
unproven_gap(number, Expected) ->
    Expected =:= integer orelse narrower_integer(Expected);
unproven_gap(non_neg_integer, {int_range, 0, _}) ->
    true;
%% a binary known only as `binary()' or `bitstring()' against `<<_:8, _:_*8>>' (a non-empty binary) or `<<_:_*16>>': it may well be one
unproven_gap({binary, _, _} = Actual, {binary, _, _} = Expected) ->
    prisma_type:meet(Actual, Expected) =/= none;
unproven_gap({list, Elem}, {nonempty_list, ExpectedElem}) ->
    prisma_type:consistent_subtype(Elem, ExpectedElem);
unproven_gap({map, ActualFields} = Actual, {map, _} = Expected) ->
    lists:any(fun({assoc, _, _}) -> true; (_) -> false end, ActualFields) andalso
        prisma_type:consistent_subtype(Expected, Actual) andalso
        prisma_type:meet(Actual, Expected) =/= none;
unproven_gap(_, _) ->
    false.

narrower_integer(non_neg_integer) -> true;
narrower_integer(pos_integer) -> true;
narrower_integer(neg_integer) -> true;
narrower_integer({int_range, _, _}) -> true;
narrower_integer(_) -> false.

check_gradual_args(CallerMFA, Line, {CM, CF, CA}, ZipArgs) ->
    {Warns, _} = lists:foldl(
        fun({Actual, Expected}, {WAcc, Idx}) ->
            case accepts(Actual, Expected) of
                true ->
                    {WAcc, Idx + 1};
                false ->
                    Kind = classify_gradual_failure(Actual, Expected),
                    Msg = iolist_to_binary(
                        io_lib:format(
                            "Call to ~s:~s/~B: argument #~B of type ~p is not a gradual subtype of ~p",
                            [CM, CF, CA, Idx, Actual, Expected]
                        )
                    ),
                    W = #prisma_warning{
                        kind = Kind,
                        mfa = CallerMFA,
                        line = Line,
                        message = Msg,
                        callee = {CM, CF, CA},
                        arg_idx = Idx,
                        actual = Actual,
                        expected = Expected
                    },
                    {[W | WAcc], Idx + 1}
            end
        end,
        {[], 1},
        ZipArgs
    ),
    lists:reverse(Warns).

classify_gradual_failure({opaque, _, _, _, _}, _) -> opacity_violation;
classify_gradual_failure(_, {opaque, _, _, _, _}) -> opacity_violation;
classify_gradual_failure({nominal, _, _, _, _}, {nominal, _, _, _, _}) -> nominal_violation;
classify_gradual_failure(_, _) -> gradual_mismatch.

%% The argument types a call may use: one vector per clause of an overloaded -spec (or the inferred ones when there is no
%% spec). A call is acceptable when ANY vector accepts it as a whole, so clauses are never mixed position by position.
resolve_expected_arg_vectors(CallerMod, CalleeMod, [_ | _] = SpecClauses, _Inferred, Pplt) ->
    Vectors = lists:filtermap(
        fun(SpecClause) ->
            case prisma_type:unfold_bounded_fun(SpecClause) of
                {fun_type, SpecArgs, _Ret} ->
                    {true, [
                        case prisma_pplt:resolve_type(CallerMod, CalleeMod, A, Pplt) of
                            {ok, R} -> R;
                            _ -> A
                        end
                        || A <- SpecArgs
                    ]};
                _ ->
                    false
            end
        end,
        SpecClauses
    ),
    case Vectors of
        [] -> error;
        _ -> {ok, Vectors}
    end;
resolve_expected_arg_vectors(_CallerMod, _CalleeMod, [], {fun_type, InferredArgs, _Ret}, _Pplt) ->
    {ok, [InferredArgs]};
resolve_expected_arg_vectors(_, _, _, _, _) ->
    error.

%% No warnings if some vector accepts the call; otherwise the warnings against the first vector.
check_vectors(Vectors, ActualArgs, Check) ->
    Results = [Check(lists:zip(ActualArgs, V)) || V <- Vectors, length(V) =:= length(ActualArgs)],
    case lists:any(fun(Warnings) -> Warnings =:= [] end, Results) of
        true -> [];
        false ->
            case Results of
                [First | _] -> First;
                [] -> []
            end
    end.

verify_gradual_spec({Mod, _, _} = MFA, SpecClauses, Inferred, Line, Pplt) ->
    verify_gradual_spec(MFA, Mod, SpecClauses, Inferred, Line, Pplt).

verify_gradual_spec(_MFA, _SpecMod, [], _Inferred, _Line, _Pplt) ->
    [];
verify_gradual_spec(MFA, SpecMod, [_ | _] = SpecClauses, {fun_type, _InferredArgs, InferredRet}, Line, Pplt) ->
    DeclaredReturns = lists:filtermap(
        fun(Clause) ->
            case extract_spec_return(SpecMod, Clause, Pplt) of
                {ok, Ret} -> {true, Ret};
                error -> false
            end
        end,
        SpecClauses
    ),
    case DeclaredReturns of
        [] ->
            [];
        _ ->
            DeclaredUnion = prisma_type:normalize_union(DeclaredReturns),
            case accepts(InferredRet, DeclaredUnion) of
                true ->
                    [];
                false ->
                    Kind = classify_gradual_failure(InferredRet, DeclaredUnion),
                    Msg = iolist_to_binary(
                        io_lib:format(
                            "Gradual spec mismatch: declared return type ~p is incompatible with inferred return type ~p",
                            [DeclaredUnion, InferredRet]
                        )
                    ),
                    [#prisma_warning{
                        kind = Kind,
                        mfa = MFA,
                        line = Line,
                        message = Msg,
                        declared = DeclaredUnion,
                        actual = InferredRet
                    }]
            end
    end;
verify_gradual_spec(_MFA, _SpecMod, _Specs, _Inferred, _Line, _Pplt) ->
    [].

verify_overloaded_clauses(#func_contract{mfa = {Mod, _, _} = MFA, clauses = [_ | _] = Clauses}, SpecClauses, Pplt)
  when length(SpecClauses) >= 2 ->
    ExpandedClauses = lists:filtermap(
        fun(SpecClause) ->
            case prisma_type:unfold_bounded_fun(SpecClause) of
                {fun_type, SpecArgs, SpecRet} ->
                    case prisma_type:expand(Mod, Mod, SpecRet, fun(K) -> prisma_pplt:lookup_type(K, Pplt) end) of
                        {ok, ExpRet} ->
                            ExpArgs = [case prisma_type:expand(Mod, Mod, A, fun(K) -> prisma_pplt:lookup_type(K, Pplt) end) of
                                           {ok, EA} -> EA;
                                           _ -> A
                                       end || A <- SpecArgs],
                            {true, {ExpArgs, ExpRet}};
                        _ ->
                            false
                    end;
                _ ->
                    false
            end
        end,
        SpecClauses
    ),
    UniqueRets = lists:usort([R || {_, R} <- ExpandedClauses]),
    case length(UniqueRets) >= 2 of
        true ->
            AllContracts = case prisma_pplt:lookup_module(Mod, Pplt) of
                {ok, #module_summary{functions = Funcs}} -> Funcs;
                _ -> #{}
            end,
            EffectiveClauses = case Clauses of
                [{clause, _, [{var, _, V}], [], [{'case', _, {var, _, V}, CaseClauses}]}]
                  when is_list(CaseClauses), CaseClauses =/= [] ->
                    CaseClauses;
                _ ->
                    Clauses
            end,
            ClauseResults = prisma_infer:infer_clause_contracts(Mod, MFA, EffectiveClauses, AllContracts),
            lists:flatmap(
                fun({CLine, CArgs, CRet}) ->
                    MatchingRets = [
                        SRet || {SArgs, SRet} <- ExpandedClauses,
                        length(SArgs) =:= length(CArgs),
                        lists:all(fun({CA, SA}) -> prisma_type:meet(CA, SA) =/= none end, lists:zip(CArgs, SArgs))
                    ],
                    case MatchingRets of
                        [] ->
                            [];
                        _ ->
                            ExpectedUnion = prisma_type:normalize_union(MatchingRets),
                            case accepts(CRet, ExpectedUnion) of
                                true ->
                                    [];
                                false ->
                                    Kind = classify_gradual_failure(CRet, ExpectedUnion),
                                    Msg = iolist_to_binary(
                                        io_lib:format(
                                            "Gradual spec mismatch: overloaded branch return type ~p is incompatible with inferred ~p",
                                            [ExpectedUnion, CRet]
                                        )
                                    ),
                                    [#prisma_warning{
                                        kind = Kind,
                                        mfa = MFA,
                                        line = CLine,
                                        message = Msg,
                                        declared = ExpectedUnion,
                                        actual = CRet
                                    }]
                            end
                    end
                end,
                ClauseResults
            );
        _ ->
            []
    end;
verify_overloaded_clauses(_Contract, _SpecClauses, _Pplt) ->
    [].

extract_spec_return(Mod, SpecClause, Pplt) ->
    case prisma_type:unfold_bounded_fun(SpecClause) of
        {fun_type, _Args, RetType} ->
            case prisma_pplt:resolve_type(Mod, Mod, RetType, Pplt) of
                {ok, Resolved} -> {ok, Resolved};
                {error, _} -> {ok, RetType}
            end;
        _ ->
            error
    end.

%% @doc Formats a single `#prisma_warning{}' using default options.
-spec format_warning(#prisma_warning{}) -> binary().
format_warning(Warning) ->
    format_warning(Warning, #{}).

%% @doc Formats a `#prisma_warning{}' according to `Opts' (`human', `oneline', `json', colors).
-spec format_warning(#prisma_warning{}, map()) -> binary().
format_warning(#prisma_warning{} = W, Opts) ->
    Format = maps:get(format, Opts, human),
    Color = should_color(Opts),
    case Format of
        json ->
            encode_warning_json(W);
        oneline ->
            format_oneline(W, Color);
        _ ->
            format_human(W, Color)
    end.

%% @doc Formats a list of `#prisma_warning{}' with default options.
-spec format_warnings([#prisma_warning{}]) -> binary().
format_warnings(Warnings) ->
    format_warnings(Warnings, #{}).

%% @doc Formats a list of `#prisma_warning{}' according to `Opts'.
-spec format_warnings([#prisma_warning{}], map()) -> binary().
format_warnings(Warnings, Opts) ->
    Format = maps:get(format, Opts, human),
    case Format of
        json ->
            Items = [encode_warning_json(W) || W <- Warnings],
            iolist_to_binary([<<"[\n">>, lists:join(<<",\n">>, Items), <<"\n]">>]);
        oneline ->
            Lines = [format_oneline(W, should_color(Opts)) || W <- Warnings],
            iolist_to_binary(lists:join(<<"\n">>, Lines));
        _ ->
            Blocks = [format_human(W, should_color(Opts)) || W <- Warnings],
            iolist_to_binary(lists:join(<<"\n\n">>, Blocks))
    end.

-spec should_color(map()) -> boolean().
should_color(Opts) ->
    case maps:get(color, Opts, auto) of
        always -> true;
        never -> false;
        auto ->
            case os:getenv("NO_COLOR") of
                Val when is_list(Val), Val =/= "" -> false;
                _ ->
                    case io:columns() of
                        {ok, _} -> true;
                        _ -> false
                    end
            end
    end.

-spec colorize(iodata(), string(), boolean()) -> iodata().
colorize(Text, Ansi, true) -> [Ansi, Text, "\e[0m"];
colorize(Text, _Ansi, false) -> Text.

format_human(#prisma_warning{
    kind = Kind,
    mfa = {Mod, Fun, Arity},
    line = Line,
    message = Msg,
    declared = Declared,
    actual = Actual,
    expected = Expected,
    callee = Callee,
    arg_idx = ArgIdx,
    file = File
}, Color) ->
    CleanMod = prisma_type:clean_module(Mod),
    Lang = case atom_to_binary(Mod, utf8) of
        <<"Elixir.", _/binary>> -> elixir;
        _ -> erlang
    end,
    KindStr = kind_label(Kind),
    KindColor = case Kind of
        discrepancy -> "\e[1;31m";       %% bold red
        dead_code -> "\e[1;33m";         %% bold yellow
        oxbow_code -> "\e[1;33m";        %% bold yellow
        gradual_mismatch -> "\e[1;35m";  %% bold magenta
        opacity_violation -> "\e[1;31m"; %% bold red
        nominal_violation -> "\e[1;31m"; %% bold red
        handled_undef -> "\e[2m";        %% dim: the code handles it
        _ -> "\e[1;31m"
    end,
    Tag = colorize("[" ++ KindStr ++ "]", KindColor, Color),
    Loc = colorize(CleanMod ++ ":" ++ atom_to_list(Fun) ++ "/" ++ integer_to_list(Arity), "\e[1m", Color),
    LineStr = colorize("(line " ++ integer_to_list(Line) ++ ")", "\e[2m", Color),
    FileLoc = case File of
        undefined -> [];
        _ ->
            FilePathStr = File ++ ":" ++ integer_to_list(Line),
            ["\n  ", colorize(FilePathStr, "\e[2m\e[90m", Color)]
    end,
    Header = [Tag, " ", Loc, " ", LineStr, FileLoc],

    Details = case {Declared, Actual, Expected} of
        {Decl, Act, undefined} when Decl =/= undefined, Act =/= undefined ->
            DeclStr = prisma_type:format(Decl, #{lang => Lang}),
            ActStr = prisma_type:format(Act, #{lang => Lang}),
            {PathLine, ShowDecl, ShowAct} = maybe_narrow_pair(Act, Decl, ActStr, DeclStr, Lang, Color),
            [
                PathLine,
                "\n  ", colorize("Declared:", "\e[1;36m", Color), "  ", ShowDecl,
                "\n  ", colorize("Inferred:", "\e[1;31m", Color), "  ", ShowAct
            ];
        {undefined, Act, Exp} when Exp =/= undefined, Act =/= undefined ->
            ExpStr = prisma_type:format(Exp, #{lang => Lang}),
            ActStr = prisma_type:format(Act, #{lang => Lang}),
            CalleeLines = case Callee of
                {CM, CF, CA} ->
                    CleanCM = prisma_type:clean_module(CM),
                    TargetStr = CleanCM ++ ":" ++ atom_to_list(CF) ++ "/" ++ integer_to_list(CA),
                    ArgStr = case ArgIdx of undefined -> ""; N -> io_lib:format(" (argument #~B)", [N]) end,
                    ["\n  ", colorize("Call to:", "\e[1m", Color), "   ", TargetStr, ArgStr];
                _ ->
                    []
            end,
            {PathLine, ShowExp, ShowAct} = maybe_narrow_pair(Act, Exp, ActStr, ExpStr, Lang, Color),
            [
                CalleeLines,
                PathLine,
                "\n  ", colorize("Expected:", "\e[1;32m", Color), "  ", ShowExp,
                "\n  ", colorize("Actual:  ", "\e[1;31m", Color), "  ", ShowAct
            ];
        _ ->
            CleanMsg = clean_message_text(Msg),
            ["\n  ", CleanMsg]
    end,
    iolist_to_binary([Header, Details]).

maybe_narrow_pair(Act, Exp, ActStr, ExpStr, Lang, Color) ->
    case iolist_size(ExpStr) > 140 orelse iolist_size(ActStr) > 140 of
        false ->
            {[], ExpStr, ActStr};
        true ->
            case narrow_mismatch(Act, Exp, []) of
                {[], _, _} ->
                    {[], ExpStr, ActStr};
                {Path, NarrowAct, NarrowExp} ->
                    PathStr = format_mismatch_path(lists:reverse(Path), Lang),
                    PathLine = ["\n  ", colorize("At:      ", "\e[1;33m", Color), "  ", PathStr],
                    {PathLine,
                     prisma_type:format(NarrowExp, #{lang => Lang}),
                     prisma_type:format(NarrowAct, #{lang => Lang})}
            end
    end.

narrow_mismatch({union, AM}, Exp, Path) when length(AM) > 1 ->
    Bad = [M || M <- AM, not prisma_type:consistent_subtype(M, Exp)],
    case Bad of
        [] -> {Path, {union, AM}, Exp};
        [_] -> narrow_mismatch(hd(Bad), Exp, Path);
        _ when length(Bad) < length(AM) -> narrow_mismatch(prisma_type:normalize_union(Bad), Exp, Path);
        _ -> {Path, {union, AM}, Exp}
    end;
narrow_mismatch({LTag1, A}, {LTag2, E}, Path)
  when (LTag1 =:= list orelse LTag1 =:= nonempty_list),
       (LTag2 =:= list orelse LTag2 =:= nonempty_list) ->
    case {keyword_entries(A), keyword_entries(E)} of
        {{ok, AEntries}, {ok, EEntries}} ->
            narrow_keyword_entries(AEntries, EEntries, E, Path);
        _ ->
            narrow_mismatch(A, E, [elem | Path])
    end;
narrow_mismatch({tuple, AE}, {tuple, EE}, Path) when length(AE) =:= length(EE) ->
    BadIdx = [I || {I, {A, E}} <- lists:zip(lists:seq(1, length(AE)), lists:zip(AE, EE)),
                   not prisma_type:consistent_subtype(A, E)],
    case BadIdx of
        [I] ->
            Step = case AE of
                [{atom_lit, K}, _] when I =:= 2 -> {kw, K};
                _ -> {elem, I}
            end,
            narrow_mismatch(lists:nth(I, AE), lists:nth(I, EE), [Step | Path]);
        _ ->
            {Path, {tuple, AE}, {tuple, EE}}
    end;
narrow_mismatch({map, AFields}, {map, EFields}, Path) ->
    EMap = #{{Kind, K} => V || {Kind, K, V} <- EFields},
    Bad = [
        {K, AV, EV}
     || {exact, K, AV} <- AFields,
        EV <- [maps:get({exact, K}, EMap, maps:get({assoc, K}, EMap, not_found))],
        EV =/= not_found,
        not prisma_type:consistent_subtype(AV, EV)
    ],
    case Bad of
        [{K, AV, EV}] -> narrow_mismatch(AV, EV, [{map_key, K} | Path]);
        _ -> {Path, {map, AFields}, {map, EFields}}
    end;
narrow_mismatch(Act, Exp, Path) ->
    {Path, Act, Exp}.

narrow_keyword_entries(AEntries, EEntries, EUnion, Path) ->
    EMap = maps:from_list([{K, V} || {K, V} <- EEntries]),
    Bad = [
        {K, AV}
     || {K, AV} <- AEntries,
        not prisma_type:consistent_subtype({tuple, [{atom_lit, K}, AV]}, EUnion)
    ],
    case Bad of
        [{K, AV}] ->
            case maps:find(K, EMap) of
                {ok, EV} ->
                    narrow_mismatch(AV, EV, [{kw, K} | Path]);
                error ->
                    {[{kw, K} | Path], {tuple, [{atom_lit, K}, AV]}, EUnion}
            end;
        _ when Bad =/= [] ->
            BadTypes = [{tuple, [{atom_lit, K}, AV]} || {K, AV} <- Bad],
            {[{kw_keys, [K || {K, _} <- Bad]} | Path],
             {list, prisma_type:normalize_union(BadTypes)},
             {list, EUnion}};
        [] ->
            {Path, {list, union_of_kw(AEntries)}, {list, EUnion}}
    end.

union_of_kw(Entries) ->
    prisma_type:normalize_union([{tuple, [{atom_lit, K}, V]} || {K, V} <- Entries]).

keyword_entries({union, Members}) ->
    collect_kw_entries(Members, []);
keyword_entries({tuple, [{atom_lit, K}, V]}) ->
    {ok, [{K, V}]};
keyword_entries(_) ->
    error.

collect_kw_entries([], Acc) ->
    {ok, lists:reverse(Acc)};
collect_kw_entries([{tuple, [{atom_lit, K}, V]} | Rest], Acc) ->
    collect_kw_entries(Rest, [{K, V} | Acc]);
collect_kw_entries(_, _Acc) ->
    error.

format_mismatch_path(Steps, Lang) ->
    lists:map(
        fun({kw, K}) when Lang =:= elixir -> [$[, $:, atom_to_list(K), $]];
           ({kw, K}) -> [$[, atom_to_list(K), $]];
           ({kw_keys, Ks}) when Lang =:= elixir ->
               Strs = [":" ++ atom_to_list(K) || K <- Ks],
               [$[, string:join(Strs, ", "), $]];
           ({kw_keys, Ks}) ->
               Strs = [atom_to_list(K) || K <- Ks],
               [$[, string:join(Strs, ", "), $]];
           ({map_key, K}) -> [$[, prisma_type:format(K, #{lang => Lang}), $]];
           ({elem, I}) -> [$#, integer_to_list(I)];
           (elem) -> "[]"
        end,
        Steps
    ).

format_oneline(#prisma_warning{
    kind = Kind,
    mfa = {Mod, Fun, Arity},
    line = Line,
    message = Msg,
    declared = Declared,
    actual = Actual,
    expected = Expected,
    callee = Callee,
    arg_idx = ArgIdx,
    file = File
}, Color) ->
    CleanMod = prisma_type:clean_module(Mod),
    Lang = case atom_to_binary(Mod, utf8) of
        <<"Elixir.", _/binary>> -> elixir;
        _ -> erlang
    end,
    Tag = colorize("[" ++ kind_label(Kind) ++ "]", "\e[1m", Color),
    SourcePrefix = case File of
        undefined -> CleanMod;
        _ -> File
    end,
    Loc = io_lib:format("~s:~B: ~s ~s:~s/~B", [SourcePrefix, Line, Tag, CleanMod, atom_to_list(Fun), Arity]),
    Desc = case {Declared, Actual, Expected} of
        {Decl, Act, undefined} when Decl =/= undefined, Act =/= undefined ->
            io_lib:format("declared ~s is incompatible with inferred ~s", [
                prisma_type:format(Decl, #{lang => Lang}),
                prisma_type:format(Act, #{lang => Lang})
            ]);
        {undefined, Act, Exp} when Exp =/= undefined, Act =/= undefined ->
            Target = case Callee of
                {CM, CF, CA} -> io_lib:format("to ~s:~s/~B ", [prisma_type:clean_module(CM), atom_to_list(CF), CA]);
                _ -> ""
            end,
            ArgStr = case ArgIdx of undefined -> ""; N -> io_lib:format("arg #~B ", [N]) end,
            io_lib:format("call ~s~sof type ~s does not match expected ~s", [
                Target, ArgStr,
                prisma_type:format(Act, #{lang => Lang}),
                prisma_type:format(Exp, #{lang => Lang})
            ]);
        _ ->
            clean_message_text(Msg)
    end,
    iolist_to_binary([Loc, ": ", Desc]).

encode_warning_json(#prisma_warning{
    kind = Kind,
    mfa = {Mod, Fun, Arity},
    line = Line,
    message = Msg,
    declared = Declared,
    actual = Actual,
    expected = Expected,
    callee = Callee,
    arg_idx = ArgIdx,
    file = File
}) ->
    CleanMod = prisma_type:clean_module(Mod),
    Lang = case atom_to_binary(Mod, utf8) of <<"Elixir.", _/binary>> -> elixir; _ -> erlang end,
    Base = [
        <<"  {\n">>,
        <<"    \"kind\": \"">>, atom_to_binary(Kind, utf8), <<"\",\n">>,
        <<"    \"severity\": \"">>, atom_to_binary(severity(Kind), utf8), <<"\",\n">>,
        <<"    \"module\": \"">>, json_escape(CleanMod), <<"\",\n">>,
        <<"    \"function\": \"">>, json_escape(atom_to_list(Fun)), <<"\",\n">>,
        <<"    \"arity\": ">>, integer_to_binary(Arity), <<",\n">>,
        <<"    \"line\": ">>, integer_to_binary(Line), <<",\n">>,
        <<"    \"message\": \"">>, json_escape(clean_message_text(Msg)), <<"\"">>
    ],
    ExtraFile = case File of
        undefined -> [];
        _ -> [<<",\n    \"file\": \"">>, json_escape(File), <<"\"">>]
    end,
    ExtraDeclared = case Declared of
        undefined -> [];
        _ -> [<<",\n    \"declared\": \"">>, json_escape(prisma_type:format(Declared, #{lang => Lang})), <<"\"">>]
    end,
    ExtraActual = case Actual of
        undefined -> [];
        _ -> [<<",\n    \"actual\": \"">>, json_escape(prisma_type:format(Actual, #{lang => Lang})), <<"\"">>]
    end,
    ExtraExpected = case Expected of
        undefined -> [];
        _ -> [<<",\n    \"expected\": \"">>, json_escape(prisma_type:format(Expected, #{lang => Lang})), <<"\"">>]
    end,
    ExtraArgIdx = case ArgIdx of
        undefined -> [];
        _ -> [<<",\n    \"arg_idx\": ">>, integer_to_binary(ArgIdx)]
    end,
    ExtraCallee = case Callee of
        {CM, CF, CA} ->
            [
                <<",\n    \"callee\": {\"module\": \"">>, json_escape(prisma_type:clean_module(CM)),
                <<"\", \"function\": \"">>, json_escape(atom_to_list(CF)),
                <<"\", \"arity\": ">>, integer_to_binary(CA), <<"}">>
            ];
        _ -> []
    end,
    iolist_to_binary([Base, ExtraFile, ExtraDeclared, ExtraActual, ExtraExpected, ExtraArgIdx, ExtraCallee, <<"\n  }">>]).

clean_message_text(Msg) when is_binary(Msg) ->
    binary:replace(Msg, <<"Elixir.">>, <<>>, [global]);
clean_message_text(Msg) ->
    binary:replace(iolist_to_binary(Msg), <<"Elixir.">>, <<>>, [global]).

json_escape(Bin) when is_binary(Bin) ->
    json_escape(binary_to_list(Bin));
json_escape(Str) when is_list(Str) ->
    lists:flatmap(
        fun
            ($") -> "\\\"";
            ($\\) -> "\\\\";
            ($\n) -> "\\n";
            ($\r) -> "\\r";
            ($\t) -> "\\t";
            (C) when C < 32 -> io_lib:format("\\u~4.16.0B", [C]);
            (C) -> [C]
        end,
        Str
    ).
