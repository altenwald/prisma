-module(prisma_type_tests).

-include_lib("eunit/include/eunit.hrl").
-include("prisma.hrl").

primitive_and_literal_types_test() ->
    ?assertEqual(any, prisma_type:from_abstract({type, 1, any, []})),
    ?assertEqual(any, prisma_type:from_abstract({type, 1, term, []})),
    ?assertEqual(none, prisma_type:from_abstract({type, 1, none, []})),
    ?assertEqual(none, prisma_type:from_abstract({type, 1, no_return, []})),
    ?assertEqual(integer, prisma_type:from_abstract({type, 1, integer, []})),
    ?assertEqual(pos_integer, prisma_type:from_abstract({type, 1, pos_integer, []})),
    ?assertEqual(non_neg_integer, prisma_type:from_abstract({type, 1, non_neg_integer, []})),
    ?assertEqual(neg_integer, prisma_type:from_abstract({type, 1, neg_integer, []})),
    ?assertEqual(float, prisma_type:from_abstract({type, 1, float, []})),
    ?assertEqual(number, prisma_type:from_abstract({type, 1, number, []})),
    ?assertEqual(atom, prisma_type:from_abstract({type, 1, atom, []})),
    ?assertEqual(atom, prisma_type:from_abstract({type, 1, module, []})),
    ?assertEqual(atom, prisma_type:from_abstract({type, 1, node, []})),
    ?assertEqual(boolean, prisma_type:from_abstract({type, 1, boolean, []})),
    ?assertEqual(pid, prisma_type:from_abstract({type, 1, pid, []})),
    ?assertEqual(port, prisma_type:from_abstract({type, 1, port, []})),
    ?assertEqual(reference, prisma_type:from_abstract({type, 1, reference, []})),
    ?assertEqual({int_range, 0, 255}, prisma_type:from_abstract({type, 1, byte, []})),
    ?assertEqual({int_range, 0, 255}, prisma_type:from_abstract({type, 1, arity, []})),
    ?assertEqual({int_range, 0, 16#10ffff}, prisma_type:from_abstract({type, 1, char, []})),
    ?assertEqual({union, [non_neg_integer, {atom_lit, infinity}]}, prisma_type:from_abstract({type, 1, timeout, []})),
    ?assertEqual({tuple, [atom, atom, {int_range, 0, 255}]}, prisma_type:from_abstract({type, 1, mfa, []})),
    ?assertEqual({list, {int_range, 0, 16#10ffff}}, prisma_type:from_abstract({type, 1, string, []})),
    ?assertEqual({nonempty_list, {int_range, 0, 16#10ffff}}, prisma_type:from_abstract({type, 1, nonempty_string, []})),
    ?assertEqual({union, [{list, any}, {binary, 0, 8}]}, prisma_type:from_abstract({type, 1, iodata, []})),
    ?assertEqual({list, any}, prisma_type:from_abstract({type, 1, iolist, []})),
    ?assertEqual({union, [pid, port, reference]}, prisma_type:from_abstract({type, 1, identifier, []})),
    ?assertEqual(any_fun, prisma_type:from_abstract({type, 1, function, []})),
    ?assertEqual({local_type, custom_t, [integer]}, prisma_type:from_abstract({type, 1, custom_t, [{type, 1, integer, []}]})),
    ?assertEqual({int_lit, 42}, prisma_type:from_abstract({integer, 1, 42})),
    ?assertEqual({int_lit, -7}, prisma_type:from_abstract({op, 1, '-', {integer, 1, 7}})),
    ?assertEqual({int_lit, $a}, prisma_type:from_abstract({char, 1, $a})),
    ?assertEqual({atom_lit, ok}, prisma_type:from_abstract({atom, 1, ok})),
    ?assertEqual(
        integer,
        prisma_type:from_abstract({ann_type, 1, [{var, 1, 'X'}, {paren_type, 1, [{type, 1, integer, []}]}]})
    ),
    ?assertEqual(
        {int_range, -5, pos_inf},
        prisma_type:from_abstract({type, 1, range, [{op, 1, '-', {integer, 1, 5}}, {atom, 1, inf}]})
    ),
    ?assertEqual(
        {int_range, $a, 0},
        prisma_type:from_abstract({type, 1, range, [{char, 1, $a}, {atom, 1, unknown}]})
    ),
    ?assertEqual({binary, 0, 8}, prisma_type:from_abstract({type, 1, binary, []})),
    ?assertEqual({binary, 0, 1}, prisma_type:from_abstract({type, 1, bitstring, []})),
    ?assertEqual({binary, 8, 8}, prisma_type:from_abstract({type, 1, nonempty_binary, []})),
    ?assertEqual({binary, 1, 1}, prisma_type:from_abstract({type, 1, nonempty_bitstring, []})),
    ?assertEqual({binary, 16, 8}, prisma_type:from_abstract({type, 1, binary, [{integer, 1, 16}, {integer, 1, 8}]})),
    ?assertEqual(any, prisma_type:from_abstract(unknown_ast)).

composite_types_test() ->
    ?assertEqual(any_tuple, prisma_type:from_abstract({type, 1, tuple, any})),
    ?assertEqual(
        {tuple, [{atom_lit, ok}, integer]},
        prisma_type:from_abstract({type, 1, tuple, [{atom, 1, ok}, {type, 1, integer, []}]})
    ),
    RecAst = {type, 1, record, [
        {atom, 1, user},
        {type, 1, field_type, [{atom, 1, id}, {type, 1, integer, []}]}
    ]},
    ?assertEqual({record, user, [{id, integer}]}, prisma_type:from_abstract(RecAst)),
    ?assertEqual(nil, prisma_type:from_abstract({type, 1, nil, []})),
    ?assertEqual({list, any}, prisma_type:from_abstract({type, 1, list, []})),
    ?assertEqual({list, integer}, prisma_type:from_abstract({type, 1, list, [{type, 1, integer, []}]})),
    ?assertEqual({nonempty_list, any}, prisma_type:from_abstract({type, 1, nonempty_list, []})),
    ?assertEqual({nonempty_list, atom}, prisma_type:from_abstract({type, 1, nonempty_list, [{type, 1, atom, []}]})),
    ?assertEqual({improper_list, any, any}, prisma_type:from_abstract({type, 1, maybe_improper_list, []})),
    ?assertEqual(
        {improper_list, integer, nil},
        prisma_type:from_abstract({type, 1, maybe_improper_list, [{type, 1, integer, []}, {type, 1, nil, []}]})
    ),
    ?assertEqual(
        {improper_list, atom, {binary, 0, 8}},
        prisma_type:from_abstract({type, 1, nonempty_improper_list, [{type, 1, atom, []}, {type, 1, binary, []}]})
    ),
    ?assertEqual(any_fun, prisma_type:from_abstract({type, 1, 'fun', []})),
    ?assertEqual(
        {fun_any_args, atom},
        prisma_type:from_abstract({type, 1, 'fun', [{type, 1, any}, {type, 1, atom, []}]})
    ),
    ?assertEqual(any_map, prisma_type:from_abstract({type, 1, map, any})),
    MapAst = {type, 1, map, [
        {type, 1, map_field_exact, [{atom, 1, id}, {type, 1, integer, []}]},
        {type, 1, map_field_assoc, [{atom, 1, name}, {type, 1, binary, []}]}
    ]},
    ?assertEqual(
        {map, [
            {exact, {atom_lit, id}, integer},
            {assoc, {atom_lit, name}, {binary, 0, 8}}
        ]},
        prisma_type:from_abstract(MapAst)
    ).

union_normalization_test() ->
    UnionAst = {type, 1, union, [
        {atom, 1, true},
        {atom, 1, false}
    ]},
    ?assertEqual(boolean, prisma_type:from_abstract(UnionAst)),
    ?assertEqual(none, prisma_type:normalize_union([none])),
    ?assertEqual(integer, prisma_type:normalize_union([integer, none])),
    NestedUnion = {type, 1, union, [
        {type, 1, integer, []},
        {type, 1, union, [{type, 1, atom, []}, {type, 1, integer, []}]},
        {type, 1, none, []}
    ]},
    ?assertEqual({union, [atom, integer]}, prisma_type:from_abstract(NestedUnion)),
    AnyUnion = {type, 1, union, [{type, 1, integer, []}, {type, 1, any, []}]},
    ?assertEqual(any, prisma_type:from_abstract(AnyUnion)).

polymorphic_substitute_and_bounded_fun_test() ->
    PolyFunAst = {type, 1, 'fun', [
        {type, 1, product, [{var, 1, 'T'}]},
        {var, 1, 'T'}
    ]},
    ?assertEqual(
        {fun_type, [{var, 'T'}], {var, 'T'}},
        prisma_type:from_abstract(PolyFunAst)
    ),
    EmptyBoundedAst = {type, 1, bounded_fun, [PolyFunAst, [invalid_constraint]]},
    ?assertEqual({fun_type, [{var, 'T'}], {var, 'T'}}, prisma_type:from_abstract(EmptyBoundedAst)),
    BoundedAst = {type, 1, bounded_fun, [
        {type, 1, 'fun', [
            {type, 1, product, [{var, 1, 'Key'}, {var, 1, '_'}]},
            {var, 1, 'Val'}
        ]},
        [
            {type, 1, constraint, [
                {atom, 1, is_subtype},
                [{var, 1, 'Key'}, {type, 1, atom, []}]
            ]},
            {type, 1, constraint, [
                {atom, 1, is_subtype},
                [{var, 1, 'Val'}, {type, 1, integer, []}]
            ]}
        ]
    ]},
    Bounded = prisma_type:from_abstract(BoundedAst),
    ?assertEqual(
        {bounded_fun, [{var, 'Key'}, any], {var, 'Val'}, #{'Key' => atom, 'Val' => integer}},
        Bounded
    ),
    ?assertEqual(
        {fun_type, [atom, any], integer},
        prisma_type:unfold_bounded_fun(Bounded)
    ),
    ?assertEqual(integer, prisma_type:unfold_bounded_fun(integer)),

    Env = #{'A' => integer, 'B' => atom},
    ?assertEqual({var, 'A'}, prisma_type:substitute({var, 'A'}, #{})),
    ?assertEqual({record, r, [{f, integer}]}, prisma_type:substitute({record, r, [{f, {var, 'A'}}]}, Env)),
    ?assertEqual({list, integer}, prisma_type:substitute({list, {var, 'A'}}, Env)),
    ?assertEqual({nonempty_list, atom}, prisma_type:substitute({nonempty_list, {var, 'B'}}, Env)),
    ?assertEqual({improper_list, integer, atom}, prisma_type:substitute({improper_list, {var, 'A'}, {var, 'B'}}, Env)),
    ?assertEqual({map, [{exact, atom, integer}]}, prisma_type:substitute({map, [{exact, {var, 'B'}, {var, 'A'}}]}, Env)),
    ?assertEqual({fun_any_args, integer}, prisma_type:substitute({fun_any_args, {var, 'A'}}, Env)),
    ?assertEqual({fun_type, [integer], atom}, prisma_type:substitute({fun_type, [{var, 'A'}], {var, 'B'}}, Env)),
    ?assertEqual(
        {bounded_fun, [{var, 'A'}], atom, #{'A' => integer}},
        prisma_type:substitute({bounded_fun, [{var, 'A'}], {var, 'B'}, #{'A' => {var, 'A'}}}, Env)
    ),
    ?assertEqual({local_type, t, [integer]}, prisma_type:substitute({local_type, t, [{var, 'A'}]}, Env)),
    ?assertEqual({remote_type, m, t, [atom]}, prisma_type:substitute({remote_type, m, t, [{var, 'B'}]}, Env)),
    ?assertEqual({opaque, m, t, [integer], atom}, prisma_type:substitute({opaque, m, t, [{var, 'A'}], {var, 'B'}}, Env)),
    ?assertEqual({recursive_ref, {m, t, 1}, [integer]}, prisma_type:substitute({recursive_ref, {m, t, 1}, [{var, 'A'}]}, Env)).

remote_opaque_and_recursive_types_in_pplt_test() ->
    FormsA = [
        {attribute, 1, module, mod_a},
        {attribute, 2, export_type, [{user_id, 0}, {secret_token, 0}, {tree, 1}]},
        {attribute, 3, type, {internal_tag, {atom, 3, internal}, []}},
        {attribute, 4, type, {user_id, {type, 4, pos_integer, []}, []}},
        {attribute, 5, opaque, {secret_token, {type, 5, binary, []}, []}},
        {attribute, 6, type, {tree,
            {type, 6, union, [
                {atom, 6, leaf},
                {type, 6, tuple, [
                    {atom, 6, node},
                    {var, 6, 'T'},
                    {user_type, 6, tree, [{var, 6, 'T'}]},
                    {user_type, 6, tree, [{var, 6, 'T'}]}
                ]}
            ]},
            [{var, 6, 'T'}]
        }},
        {attribute, 7, export, [{make_token, 1}]},
        {attribute, 8, spec, {{make_token, 1}, [
            {type, 8, 'fun', [
                {type, 8, product, [{user_type, 8, user_id, []}]},
                {user_type, 8, secret_token, []}
            ]}
        ]}},
        {function, 9, make_token, 1, [
            {clause, 9, [{var, 9, '_Id'}], [], [{bin, 9, []}]}
        ]}
    ],
    FormsB = [
        {attribute, 1, module, mod_b},
        {attribute, 2, export, [{verify, 2}]},
        {attribute, 3, spec, {{verify, 2}, [
            {type, 3, 'fun', [
                {type, 3, product, [
                    {remote_type, 3, [{atom, 3, mod_a}, {atom, 3, secret_token}, []]},
                    {remote_type, 3, [{atom, 3, mod_a}, {atom, 3, tree}, [{type, 3, integer, []}]]}
                ]},
                {type, 3, boolean, []}
            ]}
        ]}},
        {function, 4, verify, 2, [
            {clause, 4, [{var, 4, '_Tok'}, {var, 4, '_Tree'}], [], [{atom, 4, true}]}
        ]}
    ],
    {ok, mod_a, BeamA} = compile:forms(FormsA, [debug_info]),
    {ok, mod_b, BeamB} = compile:forms(FormsB, [debug_info]),

    {ok, PpltA} = prisma_pplt:from_beams([BeamA], #{package => <<"pkg_a">>, package_vsn => <<"1.0.0">>}),
    {ok, PpltB} = prisma_pplt:from_beams([BeamB], #{package => <<"pkg_b">>, package_vsn => <<"1.0.0">>}),
    MergedPplt = prisma_pplt:merge([PpltA, PpltB]),

    {ok, InternalDecl} = prisma_pplt:lookup_type({mod_a, internal_tag, 0}, MergedPplt),
    ?assertEqual(false, InternalDecl#type_decl.exported),
    {ok, OpaqueDecl} = prisma_pplt:lookup_type({mod_a, secret_token, 0}, MergedPplt),
    ?assertEqual(true, OpaqueDecl#type_decl.exported),
    ?assertEqual(opaque, OpaqueDecl#type_decl.kind),
    ?assertEqual(error, prisma_pplt:lookup_type({unknown_mod, t, 0}, MergedPplt)),

    ?assertEqual(
        {ok, {binary, 0, 8}},
        prisma_pplt:resolve_type(mod_a, {local_type, secret_token, []}, MergedPplt)
    ),
    ?assertEqual(
        {ok, {opaque, mod_a, secret_token, [], {binary, 0, 8}}},
        prisma_pplt:resolve_type(mod_b, {remote_type, mod_a, secret_token, []}, MergedPplt)
    ),

    {ok, ExpandedTree} = prisma_pplt:resolve_type(
        mod_b,
        {remote_type, mod_a, tree, [integer]},
        MergedPplt
    ),
    ?assertEqual(
        {union, [
            {atom_lit, leaf},
            {tuple, [
                {atom_lit, node},
                integer,
                {recursive_ref, {mod_a, tree, 1}, [integer]},
                {recursive_ref, {mod_a, tree, 1}, [integer]}
            ]}
        ]},
        ExpandedTree
    ),

    %% Expand nested composite types containing remote types
    ComplexType = {fun_type,
        [{list, {local_type, user_id, []}}, {nonempty_list, {local_type, user_id, []}}],
        {map, [{exact, {atom_lit, id}, {improper_list, {local_type, user_id, []}, nil}}]}
    },
    ?assertEqual(
        {ok, {fun_type,
            [{list, pos_integer}, {nonempty_list, pos_integer}],
            {map, [{exact, {atom_lit, id}, {improper_list, pos_integer, nil}}]}
        }},
        prisma_pplt:resolve_type(mod_a, ComplexType, MergedPplt)
    ),
    ?assertEqual(
        {error, {undefined_type, {mod_a, missing_type, 0}}},
        prisma_pplt:resolve_type(mod_a, {local_type, missing_type, []}, MergedPplt)
    ).

type_format_elixir_and_erlang_test() ->
    ElixirStruct = {map, [
        {exact, {atom_lit, '__struct__'}, {atom_lit, 'Elixir.MyApp.User'}},
        {exact, {atom_lit, id}, {binary, 0, 8}},
        {exact, {atom_lit, age}, pos_integer}
    ]},
    ?assertEqual(<<"%MyApp.User{age: pos_integer(), id: String.t()}">>, prisma_type:format(ElixirStruct, #{lang => elixir})),

    ElixirMap = {map, [
        {exact, {atom_lit, key}, {atom_lit, value}}
    ]},
    ?assertEqual(<<"%{key: :value}">>, prisma_type:format(ElixirMap, #{lang => elixir})),

    ErlangMap = {map, [
        {exact, {atom_lit, key}, integer}
    ]},
    ?assertEqual(<<"#{key := integer()}">>, prisma_type:format(ErlangMap, #{lang => erlang})),

    ElixirTuple = {tuple, [{atom_lit, ok}, {int_lit, 42}]},
    ?assertEqual(<<"{:ok, 42}">>, prisma_type:format(ElixirTuple, #{lang => elixir})),

    ElixirKeyword = {list, {tuple, [{atom_lit, timeout}, non_neg_integer]}},
    ?assertEqual(<<"[timeout: non_neg_integer()]">>, prisma_type:format(ElixirKeyword, #{lang => elixir})),

    ElixirUnion = {union, [{tuple, [{atom_lit, ok}, any]}, {tuple, [{atom_lit, error}, {atom_lit, not_found}]}]},
    ?assertEqual(<<"{:ok, term()} | {:error, :not_found}">>, prisma_type:format(ElixirUnion, #{lang => elixir})),

    ElixirFun = {fun_type, [integer, {binary, 0, 8}], boolean},
    ?assertEqual(<<"(integer(), String.t() -> boolean())">>, prisma_type:format(ElixirFun, #{lang => elixir})),

    ?assertEqual("MyApp.User", prisma_type:clean_module('Elixir.MyApp.User')),
    ?assertEqual("my_erlang_mod", prisma_type:clean_module(my_erlang_mod)).

%% normalize_union/1 is called on very short lists all the time: the shortcuts must give exactly what the general path gives.

normalize_union_shortcuts_agree_with_the_general_path_test() ->
    General = fun(Ts) ->
        Flat = lists:flatten([case T of {union, Ms} -> Ms; _ -> [T] end || T <- Ts]),
        prisma_type:normalize_union(Flat ++ [none])   %% the extra `none` keeps it off the shortcuts
    end,
    Samples = [any, none, boolean, integer, {atom_lit, true}, {atom_lit, false}, {atom_lit, a}, {int_lit, 1},
               {list, integer}, {union, [integer, atom]}, {union, [{atom_lit, true}, {atom_lit, false}]},
               {union, [{union, [integer, float]}, atom]}],
    [?assertEqual(General([T]), prisma_type:normalize_union([T])) || T <- Samples],
    [?assertEqual(General([A, B]), prisma_type:normalize_union([A, B])) || A <- Samples, B <- Samples],
    ?assertEqual(integer, prisma_type:normalize_union([integer, integer])),
    ?assertEqual(boolean, prisma_type:normalize_union([{atom_lit, true}, {atom_lit, false}])),
    ?assertEqual(none, prisma_type:normalize_union([])).

%% widen/1 bounds what is inferred (depth and members of a union) by replacing the excess with `any`: always a superset.

widen_leaves_small_types_alone_test_() ->
    Small = [any, none, integer, {int_lit, 3}, {atom_lit, ok}, boolean,
             {union, [{atom_lit, ok}, {tuple, [{atom_lit, error}, atom]}]},
             {list, {tuple, [integer, {list, atom}]}},
             {map, [{exact, {atom_lit, k}, integer}]},
             {fun_type, [integer], {union, [{atom_lit, a}, {atom_lit, b}]}},
             {improper_list, integer, atom}],
    [?_assertEqual(T, prisma_type:widen(T)) || T <- Small].

widen_cuts_deep_types_test() ->
    Deep = {tuple, [{tuple, [{tuple, [{tuple, [{tuple, [integer]}]}]}]}]},
    W = prisma_type:widen(Deep),
    ?assertEqual({tuple, [{tuple, [{tuple, [{tuple, [any]}]}]}]}, W),
    %% a union is not a level: the members of a union at the same depth keep theirs
    ?assertEqual({union, [{atom_lit, a}, {list, {list, {list, {list, any}}}}]},
                 prisma_type:widen({union, [{atom_lit, a}, {list, {list, {list, {list, {list, integer}}}}}]})).

widen_collapses_unions_with_too_many_members_test() ->
    Atoms = [{atom_lit, list_to_atom("a" ++ integer_to_list(N))} || N <- lists:seq(1, 2000)],
    ?assertEqual(atom, prisma_type:widen({union, Atoms})),
    Ints = [{int_lit, N} || N <- lists:seq(1, 2000)],
    ?assertEqual(integer, prisma_type:widen({union, Ints})),
    Tuples = [{tuple, [{atom_lit, list_to_atom("t" ++ integer_to_list(N))}, integer]} || N <- lists:seq(1, 30)],
    ?assertEqual(any, prisma_type:widen({union, Tuples})),
    %% a spec may list a couple of hundred method names: a flat union of literals is kept
    Names = [{atom_lit, list_to_atom("m" ++ integer_to_list(N))} || N <- lists:seq(1, 200)],
    ?assertEqual({union, lists:sort(Names)}, prisma_type:widen({union, Names})),
    %% a few atoms are kept as they are
    Few = [{atom_lit, a}, {atom_lit, b}, {atom_lit, c}],
    ?assertEqual({union, Few}, prisma_type:widen({union, Few})).

%% A tuple whose element is a union is a union of tuples: {ok, a | b} fits {ok, a} | {ok, b}.

tuple_with_a_union_element_fits_a_union_of_tuples_test_() ->
    Sub = {tuple, [{atom_lit, ok}, {union, [{atom_lit, a}, {atom_lit, b}, {atom_lit, c}]}, binary_type()]},
    Super = {union, [{tuple, [{atom_lit, ok}, {atom_lit, a}, binary_type()]},
                     {tuple, [{atom_lit, ok}, {union, [{atom_lit, b}, {atom_lit, c}]}, binary_type()]}]},
    [?_assert(prisma_type:consistent_subtype(Sub, Super)),
     %% not when one of the combinations is missing
     ?_assertNot(prisma_type:consistent_subtype(
                   {tuple, [{atom_lit, ok}, {union, [{atom_lit, a}, {atom_lit, z}]}, binary_type()]}, Super)),
     %% two unions in one tuple: every combination has to fit
     ?_assert(prisma_type:consistent_subtype(
                {tuple, [{union, [{atom_lit, x}, {atom_lit, y}]}, {union, [{atom_lit, a}, {atom_lit, b}]}]},
                {union, [{tuple, [{atom_lit, x}, atom]}, {tuple, [{atom_lit, y}, atom]}]})),
     ?_assertNot(prisma_type:consistent_subtype(
                   {tuple, [{union, [{atom_lit, x}, {atom_lit, y}]}, atom]},
                   {union, [{tuple, [{atom_lit, x}, atom]}, {tuple, [{atom_lit, w}, atom]}]}))].

binary_type() -> {binary, 0, 8}.

%% <<_:B, _:_*U>> is the set of sizes B + k*U: the meet keeps what both allow (a binary is a bitstring, not the reverse)
meet_of_binary_types_test_() ->
    [?_assertEqual({binary, 0, 8}, prisma_type:meet({binary, 0, 8}, {binary, 0, 1})),
     ?_assertEqual({binary, 0, 8}, prisma_type:meet({binary, 0, 1}, {binary, 0, 8})),
     ?_assertEqual({binary, 16, 8}, prisma_type:meet({binary, 16, 8}, {binary, 0, 1})),
     ?_assertEqual({binary, 0, 24}, prisma_type:meet({binary, 0, 8}, {binary, 0, 3})),
     ?_assertEqual(none, prisma_type:meet({binary, 0, 2}, {binary, 1, 2})),
     ?_assertEqual({binary, 24, 0}, prisma_type:meet({binary, 24, 0}, {binary, 0, 8})),
     ?_assertEqual(none, prisma_type:meet({binary, 20, 0}, {binary, 0, 8})),
     ?_assertEqual({binary, 8, 0}, prisma_type:meet({binary, 8, 0}, {binary, 8, 0})),
     ?_assertEqual(none, prisma_type:meet({binary, 8, 0}, {binary, 16, 0}))].

%% The meet of two chains whose tails are big unions of nested improper lists (what the inference builds for a parser that
%% conses onto unknown tails; the arguments are the first call that meets them in OTP's `calendar`, saved in
%% slow_meet_args.bin) used to answer something five times larger than its operands, and the inference that kept asking for
%% such meets did not end: building the PPLT of `calendar`, `uri_string`, `file_sorter` and `dist_util` took minutes.
%% Past a size the meet is a safe superset (the smaller operand), not an exact result at any cost.
meet_of_big_improper_unions_is_bounded_test() ->
    {ok, Bin} = file:read_file(filename:join(filename:dirname(?FILE), "slow_meet_args.bin")),
    {E1, T1, E2, T2} = binary_to_term(Bin),
    A = {improper_list, E1, T1},
    B = {improper_list, E2, T2},
    R = prisma_type:meet(A, B),
    ?assertNotEqual(none, R),
    ?assert(erts_debug:flat_size(R) =< erts_debug:flat_size(A) + erts_debug:flat_size(B)),
    %% a superset of the exact meet: every operand fits in it or it fits in the operands
    ?assert(prisma_type:consistent_subtype(R, A) orelse prisma_type:consistent_subtype(R, B)).

canonical_int_range_union_absorption_test_() ->
    [?_assertEqual(pos_integer, prisma_type:join({int_range, 1, pos_inf}, pos_integer)),
     ?_assertEqual(pos_integer, prisma_type:join(pos_integer, {int_range, 1, pos_inf})),
     ?_assertEqual(non_neg_integer, prisma_type:join({int_range, 0, pos_inf}, non_neg_integer)),
     ?_assertEqual(neg_integer, prisma_type:join({int_range, neg_inf, -1}, neg_integer)),
     ?_assertEqual(integer, prisma_type:join({int_range, neg_inf, pos_inf}, integer)),
     ?_assertEqual({int_lit, 5}, prisma_type:join({int_range, 5, 5}, {int_lit, 5})),
     ?_assertEqual(non_neg_integer,
         prisma_type:meet({int_range, 0, pos_inf}, {union, [{union, [integer]}, number]}))].

fixed_binary_subtyping_test_() ->
    [?_assert(prisma_type:consistent_subtype({binary, 8, 0}, {binary, 8, 8})),
     ?_assert(prisma_type:consistent_subtype({binary, 8, 0}, {binary, 0, 8})),
     ?_assertNot(prisma_type:consistent_subtype({binary, 8, 8}, {binary, 8, 0})),
     ?_assertNot(prisma_type:consistent_subtype({binary, 16, 0}, {binary, 8, 0})),
     ?_assert(prisma_type:consistent_subtype({binary, 8, 0}, {binary, 8, 0}))].

improper_iodata_subtyping_test_() ->
    Iodata = prisma_type:from_abstract({type, 1, iodata, []}),
    [?_assert(prisma_type:consistent_subtype({improper_list, any, {binary, 0, 8}}, Iodata)),
     ?_assert(prisma_type:consistent_subtype({improper_list, {int_range, 0, 255}, {binary, 8, 0}}, Iodata)),
     ?_assertNot(prisma_type:consistent_subtype({improper_list, any, atom}, Iodata))].

expand_remote_depth_cap_test() ->
    %% Deep mutual/chained remote type expansion terminates without blowing up
    Lookup = fun({m, t0, 0}) -> {ok, {type_decl, {m, t0, 0}, type, true, [], {remote_type, m, t1, []}}};
                ({m, t1, 0}) -> {ok, {type_decl, {m, t1, 0}, type, true, [], {remote_type, m, t2, []}}};
                ({m, t2, 0}) -> {ok, {type_decl, {m, t2, 0}, type, true, [], {remote_type, m, t3, []}}};
                ({m, t3, 0}) -> {ok, {type_decl, {m, t3, 0}, type, true, [], {remote_type, m, t4, []}}};
                ({m, t4, 0}) -> {ok, {type_decl, {m, t4, 0}, type, true, [], {remote_type, m, t5, []}}};
                ({m, t5, 0}) -> {ok, {type_decl, {m, t5, 0}, type, true, [], atom}};
                (_) -> error
             end,
    {ok, Res} = prisma_type:expand(m, m, {remote_type, m, t0, []}, Lookup),
    ?assertMatch({remote_type, m, t5, []}, Res).

meet_preserves_matching_opaque_test() ->
    Opaque = {opaque, other_mod, state, [], {map, [{exact, {atom_lit, id}, integer}]}},
    ?assertEqual(Opaque, prisma_type:meet(Opaque, Opaque)),
    ?assertEqual(Opaque, prisma_type:meet(any, Opaque)).

nominal_type_identity_and_transparency_test() ->
    Celsius = {nominal, temp, celsius, [], float},
    Fahrenheit = {nominal, temp, fahrenheit, [], float},
    ?assert(prisma_type:consistent_subtype(Celsius, Celsius)),
    ?assertNot(prisma_type:consistent_subtype(Celsius, Fahrenheit)),
    ?assert(prisma_type:consistent_subtype(Celsius, float)),
    ?assert(prisma_type:consistent_subtype(float, Celsius)),
    ?assertEqual(Celsius, prisma_type:meet(Celsius, Celsius)),
    ?assertEqual(none, prisma_type:meet(Celsius, Fahrenheit)),
    ?assertEqual(float, prisma_type:meet(Celsius, number)).

nominal_type_compiled_module_test() ->
    Src = <<
        "-module(nom_sample).\n"
        "-export([make_c/1, make_f/1, add_c/2, unpack_pair/1, bad_swap/1, bad_ret/1]).\n"
        "-nominal celsius() :: float().\n"
        "-nominal fahrenheit() :: float().\n"
        "-nominal pair() :: {integer(), integer()}.\n"
        "-spec make_c(float()) -> celsius().\n"
        "make_c(X) -> X.\n"
        "-spec make_f(float()) -> fahrenheit().\n"
        "make_f(X) -> X.\n"
        "-spec add_c(celsius(), float()) -> float().\n"
        "add_c(C, Delta) -> C + Delta.\n"
        "-spec unpack_pair(pair()) -> integer().\n"
        "unpack_pair({A, B}) -> A + B.\n"
        "-spec bad_swap(fahrenheit()) -> float().\n"
        "bad_swap(F) -> add_c(F, 1.0).\n"
        "-spec bad_ret(celsius()) -> fahrenheit().\n"
        "bad_ret(C) -> C.\n"
    >>,
    TmpDir = "/tmp/prisma_dev/tmp_nominal_test",
    ok = filelib:ensure_dir(filename:join(TmpDir, "x")),
    ErlFile = filename:join(TmpDir, "nom_sample.erl"),
    ok = file:write_file(ErlFile, Src),
    case compile:file(ErlFile, [debug_info, binary, {outdir, TmpDir}]) of
        {ok, nom_sample, Beam} ->
            {ok, Warnings} = prisma:analyze_beams([Beam], #{mode => hybrid, oxbow => false}),
            %% make_c, make_f, add_c, unpack_pair must be clean (structural transparency)
            ?assertNot(lists:any(
                fun(#prisma_warning{mfa = {nom_sample, F, _}}) ->
                    lists:member(F, [make_c, make_f, add_c, unpack_pair])
                end,
                Warnings
            )),
            %% bad_swap and bad_ret must report nominal_violation / discrepancy
            ?assert(lists:any(
                fun(#prisma_warning{kind = K, mfa = {nom_sample, bad_swap, 1}}) ->
                    K =:= discrepancy orelse K =:= nominal_violation;
                   (_) -> false
                end,
                Warnings
            )),
            ?assert(lists:any(
                fun(#prisma_warning{kind = K, mfa = {nom_sample, bad_ret, 1}}) ->
                    K =:= nominal_violation;
                   (_) -> false
                end,
                Warnings
            ));
        _ ->
            %% Older OTP without -nominal support
            ok
    end,
    os:cmd("rm -rf " ++ TmpDir).

meet_fun_type_with_fun_any_args_test() ->
    FunTy = {fun_type, [any, {binary, 0, 8}], any},
    AnyArgs = {fun_any_args, {binary, 0, 8}},
    ?assertEqual({fun_type, [any, {binary, 0, 8}], {binary, 0, 8}}, prisma_type:meet(FunTy, AnyArgs)),
    ?assertEqual({fun_type, [any, {binary, 0, 8}], {binary, 0, 8}}, prisma_type:meet(AnyArgs, FunTy)),
    ?assertEqual(none, prisma_type:meet({fun_type, [any], integer}, AnyArgs)),
    ?assertEqual({fun_any_args, {binary, 0, 8}}, prisma_type:meet({fun_any_args, any}, AnyArgs)),
    ?assertEqual({fun_type, [none], atom},
                 prisma_type:meet({fun_type, [none], atom}, {fun_type, [integer], atom})),
    ?assertEqual(none,
                 prisma_type:meet({fun_type, [binary], atom}, {fun_type, [integer], atom})).

native_record_algebra_test() ->
    PtA = {native_record, mod_a, pt, [{x, integer}, {y, float}]},
    PtB = {native_record, mod_b, pt, [{x, integer}, {y, float}]},
    ?assertEqual(none, prisma_type:meet(PtA, PtB)),
    ?assertEqual(none, prisma_type:meet(PtA, any_tuple)),
    ?assertEqual(none, prisma_type:meet(PtA, any_map)),
    ?assertEqual(none, prisma_type:meet(PtA, {record, pt, []})),
    ?assertNot(prisma_type:consistent_subtype(PtA, PtB)),
    ?assertNot(prisma_type:consistent_subtype(PtA, any_tuple)),
    PtAInt = {native_record, mod_a, pt, [{x, {int_lit, 1}}, {y, float}]},
    ?assertEqual(PtAInt, prisma_type:meet(PtA, PtAInt)),
    ?assert(prisma_type:consistent_subtype(PtAInt, PtA)).

native_record_compiled_module_and_mutants_test() ->
    case list_to_integer(erlang:system_info(otp_release)) >= 29 of
        false ->
            ok;
        true ->
            TmpDir = "/tmp/prisma_native_rec_test_" ++ integer_to_list(erlang:unique_integer([positive])),
            ok = filelib:ensure_dir(filename:join(TmpDir, "x")),
            DefSrc =
                "-module(nrec_def).\n"
                "-record #pt{x = 0 :: integer(), y :: float()}.\n"
                "-record #other{z = 0 :: integer()}.\n"
                "-export_record([pt, other]).\n"
                "-export([mk/0, upd/1, pat/1, guard_local/1]).\n"
                "-spec mk() -> #pt{}.\n"
                "mk() -> #pt{y = 1.5}.\n"
                "-spec upd(#pt{}) -> #pt{}.\n"
                "upd(R) -> R#pt{x = 5}.\n"
                "-spec pat(#pt{}) -> integer().\n"
                "pat(#pt{x = X}) -> X.\n"
                "-spec guard_local(term()) -> integer().\n"
                "guard_local(R) when is_record(R, pt) -> R#pt.x;\n"
                "guard_local(_) -> 0.\n",
            UserSrc =
                "-module(nrec_user).\n"
                "-export([ok_remote/0, ok_guard/1, mut_bad_field/0, mut_bad_upd/1,\n"
                "         mut_not_tuple/0, mut_bad_spec/1, mut_wrong_rec/0]).\n"
                "-spec ok_remote() -> float().\n"
                "ok_remote() ->\n"
                "    R = #nrec_def:pt{x = 2, y = 3.5},\n"
                "    R#nrec_def:pt.y.\n"
                "-spec ok_guard(term()) -> float().\n"
                "ok_guard(R) when is_record(R, nrec_def, pt) -> R#nrec_def:pt.y;\n"
                "ok_guard(_) -> 0.0.\n"
                "-spec mut_bad_field() -> #nrec_def:pt{}.\n"
                "mut_bad_field() -> #nrec_def:pt{x = bad, y = 1.0}.\n"
                "-spec mut_bad_upd(#nrec_def:pt{}) -> #nrec_def:pt{}.\n"
                "mut_bad_upd(R) -> R#nrec_def:pt{y = bad}.\n"
                "-spec mut_not_tuple() -> integer().\n"
                "mut_not_tuple() ->\n"
                "    T = {pt, 1, 2.0},\n"
                "    T#nrec_def:pt.x.\n"
                "-spec mut_bad_spec(#nrec_def:pt{}) -> float().\n"
                "mut_bad_spec(R) -> R#nrec_def:pt.x.\n"
                "-spec mut_wrong_rec() -> #nrec_def:pt{}.\n"
                "mut_wrong_rec() -> #nrec_def:other{z = 1}.\n",
            DefFile = filename:join(TmpDir, "nrec_def.erl"),
            UserFile = filename:join(TmpDir, "nrec_user.erl"),
            ok = file:write_file(DefFile, DefSrc),
            ok = file:write_file(UserFile, UserSrc),
            {ok, nrec_def, DefBin} = compile:file(DefFile, [binary, debug_info, return_errors]),
            {ok, nrec_user, UserBin} = compile:file(UserFile, [binary, debug_info, return_errors]),
            {ok, Warnings} = prisma:analyze_beams([DefBin, UserBin], #{mode => hybrid, oxbow => false}),
            %% Zero false positives on all valid functions
            ValidMFAs = [
                {nrec_def, mk, 0}, {nrec_def, upd, 1}, {nrec_def, pat, 1}, {nrec_def, guard_local, 1},
                {nrec_user, ok_remote, 0}, {nrec_user, ok_guard, 1}
            ],
            ?assertEqual([], [W || #prisma_warning{mfa = M} = W <- Warnings, lists:member(M, ValidMFAs)]),
            %% Every mutant must be caught
            Mutants = [
                {nrec_user, mut_bad_field, 0},
                {nrec_user, mut_bad_upd, 1},
                {nrec_user, mut_not_tuple, 0},
                {nrec_user, mut_bad_spec, 1},
                {nrec_user, mut_wrong_rec, 0}
            ],
            lists:foreach(
                fun(MutMFA) ->
                    ?assertMatch([_ | _], [W || #prisma_warning{mfa = M} = W <- Warnings, M =:= MutMFA])
                end,
                Mutants
            ),
            os:cmd("rm -rf " ++ TmpDir)
    end.
