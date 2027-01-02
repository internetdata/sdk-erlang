%% The middleware half of the shared conformance corpus, which every framework
%% middleware in every language asserts, plus the Erlang-specific parts of it.
%%
%% The framework-shaped half - a Cowboy middleware, the request view it builds -
%% is asserted in the adapter against a real server. What is here is everything
%% a framework cannot change.
-module(internetdata_middleware_tests).

-include_lib("eunit/include/eunit.hrl").

%% The logger handler callback of `the_default_error_log_goes_to_the_logger_test'.
-export([log/2]).

-define(PUBLIC_IP, <<"45.83.91.1">>).

%%% ---------------------------------------------------------------- the corpus

corpus_conditions_test_() ->
    [{binary_to_list(Name), fun() -> assert_condition(Case) end}
     || #{<<"name">> := Name} = Case <- corpus(<<"conditions">>)].

assert_condition(#{<<"condition">> := Condition, <<"expect">> := Expect, <<"why">> := Why} = Case) ->
    {Ip, Routes} = fixture(Case),
    Stub = internetdata_stub:start(Routes),
    Warnings = collector(),
    {ok, Core} = internetdata_middleware:new(#{
        client => internetdata:new(#{http => internetdata_stub:http(Stub), cache => false,
                                     retries => 0}),
        ip_selector => fun(_View) -> Ip end,
        block_condition => Condition,
        on_warn => sink(Warnings)
    }),

    {ok, Found} = internetdata_middleware:evaluate(Core, view(undefined, #{})),

    ?assertEqual({maps:get(<<"blocked">>, Expect), Why}, {maps:get(blocked, Found), Why}),
    Missing = maps:get(<<"missing">>, Expect, []),
    Reported = [W || W <- seen(Warnings), binary:match(W, <<"can never match">>) =/= nomatch],
    ?assertEqual({min(length(Missing), 1), Why}, {length(Reported), Why}),
    [?assertNotEqual({M, nomatch}, {M, binary:match(hd(Reported), M)}) || M <- Missing],
    internetdata_stub:stop(Stub).

%% A capped answer is a failed lookup, so the request fails open with nothing attached, or is
%% refused under `fail_closed', and the failure is logged at error level, naming `quota_exceeded',
%% once however many requests fail open.
a_capped_lookup_fails_open_with_nothing_attached_and_closed_when_asked_test() ->
    #{<<"body">> := Body, <<"expect">> := Expect} = corpus(<<"capped">>),
    ?assertEqual(false, maps:get(<<"attached">>, Expect)),
    ?assertEqual({<<"next">>, <<"refuse">>},
                 {maps:get(<<"failOpen">>, Expect), maps:get(<<"failClosed">>, Expect)}),
    Ip = maps:get(<<"ip">>, Body),
    Stub = internetdata_stub:start(#{Ip => #{body => Body}}),
    Condition = #{is_vpn => true},
    Quiet = #{on_error => fun(_) -> ok end},
    {ok, Open} = capped_core(Stub, Ip, Quiet#{block_condition => Condition}),
    {ok, Found} = internetdata_middleware:evaluate(Open, view(undefined, #{})),
    ?assertMatch(#{blocked := false, ip := Ip, result := undefined,
                   error := #{kind := quota_exceeded, retryable := false, status := 200,
                              result := #{cap_reached := true}}}, Found),
    {ok, Closed} = capped_core(Stub, Ip, Quiet#{block_condition => Condition, fail_closed => true}),
    ?assertMatch({ok, #{blocked := true, result := undefined, error := #{kind := quota_exceeded}}},
                 internetdata_middleware:evaluate(Closed, view(undefined, #{}))),
    %% Without a condition it enriches only, and a capped lookup attaches nothing there too.
    {ok, Enriching} = capped_core(Stub, Ip, Quiet),
    ?assertMatch({ok, #{blocked := false, result := undefined, error := #{kind := quota_exceeded}}},
                 internetdata_middleware:evaluate(Enriching, view(undefined, #{}))),
    internetdata_stub:stop(Stub).

a_capped_lookup_is_logged_once_a_minute_at_error_level_test() ->
    #{<<"body">> := Body, <<"expect">> := #{<<"log">> := Log}} = corpus(<<"capped">>),
    ?assertEqual({<<"error">>, <<"quota_exceeded">>, 60},
                 {maps:get(<<"level">>, Log), maps:get(<<"names">>, Log), maps:get(<<"atMostPerSeconds">>, Log)}),
    Ip = maps:get(<<"ip">>, Body),
    Stub = internetdata_stub:start(#{Ip => #{body => Body}}),
    Errors = collector(),
    Warnings = collector(),
    {ok, Core} = capped_core(Stub, Ip, #{block_condition => #{is_vpn => true},
                                         on_error => sink(Errors), on_warn => sink(Warnings)}),
    [internetdata_middleware:evaluate(Core, view(undefined, #{})) || _ <- lists:seq(1, 25)],
    ?assertMatch([_], seen(Errors)),
    ?assertNotEqual(nomatch, binary:match(hd(seen(Errors)), <<"quota_exceeded">>)),
    ?assertEqual([], seen(Warnings)),

    %% A minute on, the next one says so again, and only the next one.
    #{capped_log := Logged} = Core,
    ok = atomics:sub(Logged, 1, 61000),
    [internetdata_middleware:evaluate(Core, view(undefined, #{})) || _ <- lists:seq(1, 25)],
    ?assertMatch([_, _], seen(Errors)),
    ok = atomics:sub(Logged, 1, 30000),
    internetdata_middleware:evaluate(Core, view(undefined, #{})),
    ?assertMatch([_, _], seen(Errors)),

    %% Each middleware has its own minute.
    Other = collector(),
    {ok, Second} = capped_core(Stub, Ip, #{on_error => sink(Other)}),
    internetdata_middleware:evaluate(Second, view(undefined, #{})),
    ?assertMatch([_], seen(Other)),
    ?assertMatch([_, _], seen(Errors)),
    internetdata_stub:stop(Stub).

%% A key past its quota is refused with a 429 `quota_exceeded', with no Retry-After and no answer to
%% carry. It fails the lookup as a capped answer does: nothing is attached, no condition is
%% evaluated, the request is let through (`fail_closed' refuses it), and it is logged at error
%% level, naming `quota_exceeded', at most once a minute per core.
corpus_a_spent_quota_fails_open_and_closed_only_when_asked_test() ->
    #{<<"status">> := Status, <<"headers">> := Headers, <<"body">> := Body, <<"condition">> := Condition,
      <<"expect">> := Expect} = Case = corpus(<<"quotaSpent">>),
    #{<<"failOpen">> := Open, <<"failClosed">> := Closed, <<"log">> := Log} = Expect,
    ?assertEqual(maps:get(<<"log">>, maps:get(<<"expect">>, corpus(<<"capped">>))), Log),
    ?assertEqual(429, Status),
    ?assertEqual(#{}, Headers),
    ?assertEqual([<<"error">>], maps:keys(Body)),
    ?assertEqual(60, maps:get(<<"atMostPerSeconds">>, Log)),
    ?assertEqual([<<"body">>, <<"condition">>, <<"expect">>, <<"headers">>, <<"status">>, <<"why">>],
                 lists:sort(maps:keys(Case))),
    Stub = internetdata_stub:start(#{?PUBLIC_IP => #{status => Status, headers => Headers, body => Body}}),
    Errors = collector(),
    {ok, Opened} = core(Stub, #{ip_selector => fixed(?PUBLIC_IP), block_condition => Condition,
                                on_error => sink(Errors)}),
    {ok, Found} = internetdata_middleware:evaluate(Opened, view(undefined, #{})),
    ?assertEqual(not maps:get(<<"passes">>, Open), maps:get(blocked, Found)),
    ?assertEqual(maps:get(<<"attached">>, Open), maps:get(result, Found) =/= undefined),
    ?assertMatch(#{kind := quota_exceeded, retryable := false, status := 429}, maps:get(error, Found)),
    ?assertEqual(error, maps:find(result, maps:get(error, Found))),

    {ok, Refusing} = core(Stub, #{ip_selector => fixed(?PUBLIC_IP), block_condition => Condition,
                                  fail_closed => true, on_error => sink(Errors)}),
    {ok, Blocked} = internetdata_middleware:evaluate(Refusing, view(undefined, #{})),
    ?assertEqual(not maps:get(<<"passes">>, Closed), maps:get(blocked, Blocked)),
    ?assertEqual(undefined, maps:get(result, Blocked)),

    %% One line per core: each of the two has logged once, naming what the corpus says.
    Lines = seen(Errors),
    ?assertEqual(2, length(Lines)),
    [?assertNotEqual(nomatch, binary:match(Line, maps:get(<<"names">>, Log))) || Line <- Lines],
    internetdata_stub:stop(Stub).

%% A middleware with no key spends its address's quota, not an organization's.
a_spent_quota_is_worded_for_a_key_or_an_address_test() ->
    Stub = spent_quota(),
    Errors = collector(),
    {ok, Core} = core(Stub, #{ip_selector => fixed(?PUBLIC_IP), on_error => sink(Errors)}),
    {ok, _} = internetdata_middleware:evaluate(Core, view(undefined, #{})),
    [Line] = seen(Errors),
    ?assertNotEqual(nomatch, binary:match(Line, <<"this key's or this address's quota is spent">>)),
    ?assertEqual(nomatch, binary:match(Line, <<"organization">>)),
    internetdata_stub:stop(Stub).

%% With no condition either: the lookup failed, so nothing is attached.
a_spent_quota_attaches_nothing_with_no_condition_test() ->
    Stub = spent_quota(),
    Errors = collector(),
    {ok, Core} = core(Stub, #{ip_selector => fixed(?PUBLIC_IP), on_error => sink(Errors)}),
    ?assertMatch({ok, #{blocked := false, ip := ?PUBLIC_IP, result := undefined,
                        error := #{kind := quota_exceeded, status := 429}}},
                 internetdata_middleware:evaluate(Core, view(undefined, #{}))),
    ?assertMatch([_], seen(Errors)),
    internetdata_stub:stop(Stub).

%% Many requests past the quota log once in the minute, naming no figure and no plan; a minute
%% later the next one logs again; a core of its own has its own minute.
a_spent_quota_logs_at_most_once_a_minute_per_core_test() ->
    Stub = spent_quota(),
    Errors = collector(),
    {ok, Core} = core(Stub, #{ip_selector => fixed(?PUBLIC_IP), block_condition => #{is_vpn => true},
                              on_error => sink(Errors)}),
    [{ok, _} = internetdata_middleware:evaluate(Core, view(undefined, #{})) || _ <- lists:seq(1, 25)],
    [Line] = seen(Errors),
    ?assertNotEqual(nomatch, binary:match(Line, <<"quota_exceeded">>)),
    ?assertEqual(nomatch, binary:match(Line, <<"plan">>)),
    ?assertEqual(nomatch, re:run(Line, "[0-9]", [{capture, none}])),

    Other = collector(),
    {ok, Second} = core(Stub, #{ip_selector => fixed(?PUBLIC_IP), block_condition => #{is_vpn => true},
                                on_error => sink(Other)}),
    {ok, _} = internetdata_middleware:evaluate(Second, view(undefined, #{})),
    ?assertMatch([_], seen(Other)),
    ?assertMatch([_], seen(Errors)),

    #{capped_log := Logged} = Core,
    Minute = maps:get(<<"atMostPerSeconds">>, maps:get(<<"log">>, maps:get(<<"expect">>, corpus(<<"quotaSpent">>)))) * 1000,
    ok = atomics:sub(Logged, 1, Minute - 1000),
    {ok, _} = internetdata_middleware:evaluate(Core, view(undefined, #{})),
    ?assertMatch([_], seen(Errors)),
    ok = atomics:sub(Logged, 1, 1000),
    {ok, _} = internetdata_middleware:evaluate(Core, view(undefined, #{})),
    ?assertMatch([_, _], seen(Errors)),
    internetdata_stub:stop(Stub).

%% The two ways a quota is spent share one minute: a capped answer and a 429 on one core are one line.
a_capped_answer_and_a_spent_quota_share_one_minute_test() ->
    #{<<"body">> := Capped} = corpus(<<"capped">>),
    CappedIp = maps:get(<<"ip">>, Capped),
    #{<<"status">> := Status, <<"body">> := Spent} = corpus(<<"quotaSpent">>),
    Refused = <<"45.83.91.2">>,
    Stub = internetdata_stub:start(#{CappedIp => #{body => Capped},
                                     Refused => #{status => Status, body => Spent}}),
    Select = fun(View) -> (maps:get(header, View))(<<"x-ip">>) end,
    Evaluate = fun(Core, Ip) ->
        {ok, _} = internetdata_middleware:evaluate(Core, view(undefined, #{<<"x-ip">> => Ip}))
    end,
    Errors = collector(),
    {ok, Core} = core(Stub, #{ip_selector => Select, block_condition => #{is_vpn => true},
                              on_error => sink(Errors)}),
    Evaluate(Core, Refused),
    ?assertMatch([_], seen(Errors)),
    [Evaluate(Core, Ip) || Ip <- [CappedIp, Refused, CappedIp]],
    ?assertMatch([_], seen(Errors)),

    Reverse = collector(),
    {ok, Other} = core(Stub, #{ip_selector => Select, block_condition => #{is_vpn => true},
                               on_error => sink(Reverse)}),
    Evaluate(Other, CappedIp),
    ?assertMatch([_], seen(Reverse)),
    [Evaluate(Other, Ip) || Ip <- [Refused, CappedIp, Refused]],
    ?assertMatch([_], seen(Reverse)),
    internetdata_stub:stop(Stub).

%% A failure that is no spent quota never writes the line: a 429 that carries a Retry-After is a
%% rate limit, and the rest are a server error, a refused key and a bad request. Only a refused
%% key has an error line of its own.
a_failure_that_is_no_spent_quota_writes_no_quota_line_test_() ->
    Failures = [{<<"a rate limit">>, 429, #{<<"Retry-After">> => <<"30">>}, rate_limited},
                {<<"a server error">>, 500, #{}, server_error},
                {<<"a refused key">>, 401, #{}, unauthorized},
                {<<"a forbidden key">>, 403, #{}, forbidden},
                {<<"a bad request">>, 400, #{}, bad_request}],
    [{binary_to_list(Name), fun() ->
        Stub = internetdata_stub:start(#{?PUBLIC_IP => #{status => Status, headers => Headers,
                                                       body => #{<<"error">> => <<"quota_exceeded">>}}}),
        Errors = collector(),
        {ok, Core} = core(Stub, #{ip_selector => fixed(?PUBLIC_IP), block_condition => #{is_vpn => true},
                                  on_error => sink(Errors)}),
        [?assertMatch({ok, #{error := #{kind := Kind}}},
                      internetdata_middleware:evaluate(Core, view(undefined, #{})))
         || _ <- lists:seq(1, 3)],
        Refused = [K || K <- [unauthorized, forbidden], K =:= Kind],
        ?assertEqual(length(Refused), length(seen(Errors))),
        ?assertEqual([], [Line || Line <- seen(Errors), binary:match(Line, <<"quota">>) =/= nomatch]),
        internetdata_stub:stop(Stub)
     end} || {Name, Status, Headers, Kind} <- Failures].

spent_quota() ->
    #{<<"body">> := Body, <<"status">> := Status, <<"headers">> := Headers} = corpus(<<"quotaSpent">>),
    internetdata_stub:start(#{?PUBLIC_IP => #{status => Status, headers => Headers, body => Body}}).

%% Nothing but a spent quota is logged as one: a failing lookup says nothing at error level
%% here, and a lookup with the full answer none.
only_a_capped_lookup_is_logged_at_error_level_test() ->
    Errors = collector(),
    Stub = internetdata_stub:start(#{?PUBLIC_IP => #{status => 500, body => #{<<"error">> => <<"boom">>}}}),
    {ok, Failing} = core(Stub, #{ip_selector => fixed(?PUBLIC_IP), on_error => sink(Errors)}),
    ?assertMatch({ok, #{error := #{kind := server_error}}},
                 internetdata_middleware:evaluate(Failing, view(undefined, #{}))),
    internetdata_stub:stop(Stub),
    {Served, Core} = serving(#{<<"cap_reached">> => false},
                             #{ip_selector => fixed(?PUBLIC_IP), on_error => sink(Errors)}),
    ?assertMatch({ok, #{error := undefined, result := #{cap_reached := false}}},
                 internetdata_middleware:evaluate(Core, view(undefined, #{}))),
    ?assertEqual([], seen(Errors)),
    internetdata_stub:stop(Served).

%% Left out, the error goes to the logger at error level.
the_default_error_log_goes_to_the_logger_test() ->
    #{<<"body">> := Body} = corpus(<<"capped">>),
    Ip = maps:get(<<"ip">>, Body),
    Stub = internetdata_stub:start(#{Ip => #{body => Body}}),
    Handler = capped_log_handler,
    ok = logger:add_handler(Handler, ?MODULE, #{config => #{to => self()}}),
    try
        {ok, Core} = capped_core(Stub, Ip, #{}),
        internetdata_middleware:evaluate(Core, view(undefined, #{})),
        receive
            {logged, Level, Text} ->
                ?assertEqual(error, Level),
                ?assertNotEqual(nomatch, binary:match(iolist_to_binary(Text), <<"quota_exceeded">>))
        after 2000 ->
            ?assert(false)
        end
    after
        logger:remove_handler(Handler),
        internetdata_stub:stop(Stub)
    end.

%% The handler callback: what was logged, to the test.
log(#{level := Level, msg := {string, Text}}, #{config := #{to := Pid}}) ->
    Pid ! {logged, Level, Text};
log(_Event, _Config) ->
    ok.

corpus_refuses_a_condition_that_constrains_nothing_test_() ->
    [{binary_to_list(Name),
      ?_assertMatch(
          {error, {constrains_nothing, _, _}},
          internetdata_middleware:new(#{block_condition => Condition}))}
     || #{<<"name">> := Name, <<"condition">> := Condition} <- corpus(<<"invalidConditions">>)].

%% An omitted condition, or one a config file or a framework left unset, refuses nobody.
an_unset_block_condition_lets_everyone_through_test_() ->
    [{atom_to_list(Unset), fun() ->
        {Stub, Core} = serving(#{<<"is_vpn">> => true},
                               #{ip_selector => fixed(?PUBLIC_IP), block_condition => Unset}),
        ?assertNot(internetdata_middleware:blocking(Core)),
        ?assertMatch({ok, #{blocked := false}}, internetdata_middleware:evaluate(Core, view(undefined, #{}))),
        internetdata_stub:stop(Stub)
     end} || Unset <- [undefined, null, nil]].

a_condition_that_is_null_says_it_blocks_nothing_test_() ->
    [{atom_to_list(Unset), fun() ->
        Warnings = collector(),
        {Stub, Core} = serving(#{}, #{block_condition => Unset, on_warn => sink(Warnings)}),
        ?assertMatch([<<"block_condition is ", _/binary>>],
                     [W || W <- seen(Warnings), binary:match(W, <<"block_condition">>) =/= nomatch]),
        ?assertNot(internetdata_middleware:blocking(Core)),
        internetdata_stub:stop(Stub)
     end} || Unset <- [null, nil]].

an_abuse_contact_says_what_sort_it_is_test() ->
    Abuse = #{<<"email">> => <<"abuse@example.com">>, <<"kind">> => <<"role">>},
    Result = internetdata_result:from_wire((internetdata_stub:answer(?PUBLIC_IP))#{<<"abuse">> => Abuse}),
    ?assertEqual(<<"role">>, maps:get(kind, maps:get(abuse, Result))),
    ?assertEqual(<<>>, maps:get(kind, maps:get(abuse, internetdata_result:bogon(<<"10.0.0.1">>)))).

%%% --------------------------------------------------- what a framework cannot

enriches_without_blocking_when_no_condition_is_configured_test() ->
    {Stub, Core} = serving(#{<<"is_vpn">> => true}, #{ip_selector => fixed(?PUBLIC_IP)}),

    {ok, Found} = internetdata_middleware:evaluate(Core, view(undefined, #{})),

    ?assertEqual(false, maps:get(blocked, Found)),
    ?assertEqual(?PUBLIC_IP, maps:get(ip, Found)),
    ?assertEqual(true, maps:get(is_vpn, maps:get(result, Found))),
    internetdata_stub:stop(Stub).

%% An upper bound is met by a zero, so only it tells an absent member from its zero
%% value: the basics carry no latitude and no resproxy.
an_upper_bound_on_a_member_the_answer_does_not_carry_never_matches_test() ->
    Result = internetdata_result:from_wire(internetdata_stub:answer(?PUBLIC_IP)),
    [?assertNot(internetdata_condition:matches(Condition, Result))
     || Condition <- [#{location => #{latitude => #{lt => 90}}},
                      #{resproxy => #{hits => #{lte => 7}}},
                      #{is_hosting => [true, false]}]].

a_condition_reaches_the_evidence_fields_test() ->
    {Stub, Other} = serving(
        #{<<"is_vpn">> => true, <<"vpn">> => #{<<"provider">> => <<"MULLVAD">>}},
        #{ip_selector => fixed(?PUBLIC_IP),
          block_condition => #{vpn => #{provider => <<"nordvpn">>}}}
    ),
    {ok, Missed} = internetdata_middleware:evaluate(Other, view(undefined, #{})),
    ?assertEqual(false, maps:get(blocked, Missed)),
    internetdata_stub:stop(Stub),

    {Stub2, Cased} = serving(
        #{<<"is_vpn">> => true, <<"vpn">> => #{<<"provider">> => <<"MULLVAD">>}},
        #{ip_selector => fixed(?PUBLIC_IP),
          block_condition => #{vpn => #{provider => <<"mullvad">>}}}
    ),
    {ok, Hit} = internetdata_middleware:evaluate(Cased, view(undefined, #{})),
    ?assertEqual(true, maps:get(blocked, Hit)),
    internetdata_stub:stop(Stub2).

fails_open_on_a_lookup_error_and_closed_only_when_asked_test() ->
    Routes = #{?PUBLIC_IP => #{status => 500, body => #{<<"error">> => <<"boom">>}}},

    Stub = internetdata_stub:start(Routes),
    {ok, Opened} = core(Stub, #{ip_selector => fixed(?PUBLIC_IP),
                                block_condition => #{is_vpn => true}}),
    {ok, Found} = internetdata_middleware:evaluate(Opened, view(undefined, #{})),
    ?assertEqual(false, maps:get(blocked, Found)),
    ?assertMatch(#{kind := server_error}, maps:get(error, Found)),
    ?assertEqual(undefined, maps:get(result, Found)),

    {ok, Closed} = core(Stub, #{ip_selector => fixed(?PUBLIC_IP),
                                block_condition => #{is_vpn => true},
                                fail_closed => true}),
    {ok, Blocked} = internetdata_middleware:evaluate(Closed, view(undefined, #{})),
    ?assertEqual(true, maps:get(blocked, Blocked)),
    internetdata_stub:stop(Stub).

a_private_client_address_warns_once_and_never_reaches_the_network_test() ->
    Stub = internetdata_stub:start(#{}),
    Warnings = collector(),
    {ok, Core} = core(Stub, #{ip_selector => fixed(<<"10.0.0.7">>),
                              block_condition => #{is_vpn => true},
                              on_warn => sink(Warnings)}),

    [begin
         {ok, Found} = internetdata_middleware:evaluate(Core, view(undefined, #{})),
         ?assertEqual(false, maps:get(blocked, Found)),
         ?assertEqual(true, maps:get(is_bogon, maps:get(result, Found)))
     end || _ <- [1, 2]],

    ?assertEqual(0, internetdata_stub:calls(Stub)),
    ?assertMatch([_], seen(Warnings)),
    ?assertNotEqual(nomatch, binary:match(hd(seen(Warnings)), <<"not a public address">>)),
    internetdata_stub:stop(Stub).

%% A header the visitor writes can name a new private address on every request, so
%% that warning is once per core, whatever the address. A warning of another kind
%% still comes out after it, and a missing member is still named once.
corpus_private_client_addresses_warn_once_however_many_there_are_test() ->
    #{<<"ips">> := Ips, <<"warnings">> := Want} = corpus(<<"bogonWarning">>),
    Warnings = collector(),
    {Stub, Core} = serving(#{<<"is_vpn">> => true},
                           #{ip_selector => internetdata_selectors:header(<<"x-real-ip">>),
                             block_condition => #{is_hosting => true},
                             on_warn => sink(Warnings)}),
    Evaluate = fun(Ip) -> from_header(Core, Ip) end,

    [?assertMatch(#{ip := Ip, result := #{is_bogon := true}}, Evaluate(Ip)) || Ip <- Ips],
    ?assertEqual(Want, length(seen(Warnings))),
    ?assertNotEqual(nomatch, binary:match(hd(seen(Warnings)), hd(Ips))),
    ?assertEqual(0, internetdata_stub:calls(Stub)),

    Evaluate(?PUBLIC_IP),
    Evaluate(?PUBLIC_IP),
    ?assertEqual(Want + 1, length(seen(Warnings))),
    ?assertNotEqual(nomatch, binary:match(lists:last(seen(Warnings)), <<"is_hosting">>)),
    internetdata_stub:stop(Stub).

%% The same with 20,000 addresses: one line, and one term held for the core.
twenty_thousand_private_addresses_cost_one_warning_and_one_entry_test_() ->
    {timeout, 60, fun() ->
        Warnings = collector(),
        {Stub, #{warned := Warned} = Core} =
            serving(#{}, #{ip_selector => internetdata_selectors:header(<<"x-real-ip">>),
                           on_warn => sink(Warnings)}),
        [from_header(Core, private(N)) || N <- lists:seq(1, 20000)],
        ?assertEqual(1, length(seen(Warnings))),
        ?assertEqual(1, length([Key || {{internetdata_middleware, Ref, _} = Key, _} <- persistent_term:get(),
                                       Ref =:= Warned])),
        ?assertEqual(0, internetdata_stub:calls(Stub)),
        internetdata_stub:stop(Stub)
    end}.

%% A zone is any text at all, so a header a visitor writes could otherwise put its
%% own words in the log. The answer keeps the address as it was selected.
corpus_the_private_address_warning_leaves_out_a_zone_test() ->
    #{<<"zoned">> := #{<<"ip">> := Zoned, <<"names">> := Named}} = corpus(<<"bogonWarning">>),
    Warnings = collector(),
    {Stub, Core} = serving(#{}, #{ip_selector => internetdata_selectors:header(<<"x-real-ip">>),
                                  on_warn => sink(Warnings)}),
    ?assertMatch(#{ip := Zoned, result := #{is_bogon := true}}, from_header(Core, Zoned)),
    [Warning] = seen(Warnings),
    ?assertNotEqual(nomatch, binary:match(Warning, <<"as ", Named/binary, ", which is not a public address">>)),
    ?assertEqual(nomatch, binary:match(Warning, <<"forged">>)),
    ?assertEqual(nomatch, binary:match(Warning, <<27>>)),
    ?assertEqual(0, internetdata_stub:calls(Stub)),
    internetdata_stub:stop(Stub).

%% A proxy may write a visitor's address with its port: the core reads it without, whatever
%% selector answered it.
corpus_an_address_a_proxy_wrote_with_its_port_is_read_without_it_test_() ->
    #{<<"cases">> := Cases, <<"condition">> := Condition, <<"expect">> := Expect} = corpus(<<"forwardedPort">>),
    [{binary_to_list(Name), fun() ->
        Stub = internetdata_stub:start(
            #{Asked => #{body => (internetdata_stub:answer(Asked))#{<<"is_vpn">> => true}}}),
        Selectors = [{internetdata_selectors:header(<<"x-real-ip">>), view(undefined, #{<<"x-real-ip">> => Sent})},
                     {internetdata_selectors:framework_ip(), view(Sent, #{})},
                     {fun(_) -> Sent end, view(undefined, #{})}],
        [begin
             {ok, Core} = core(Stub, #{ip_selector => Selector, block_condition => Condition}),
             {ok, Found} = internetdata_middleware:evaluate(Core, View),
             ?assertEqual({maps:get(<<"blocked">>, Expect), Asked},
                          {maps:get(blocked, Found), maps:get(ip, Found)}),
             internetdata_middleware:close(Core)
         end || {Selector, View} <- Selectors],
        ?assertEqual(length(Selectors) * maps:get(<<"requests">>, Expect), internetdata_stub:calls(Stub)),
        internetdata_stub:stop(Stub)
     end} || #{<<"name">> := Name, <<"address">> := Sent, <<"asked">> := Asked} <- Cases].

corpus_a_private_address_with_its_port_is_answered_here_test() ->
    #{<<"private">> := #{<<"address">> := Sent, <<"names">> := Named, <<"requests">> := Requests,
                         <<"warnings">> := Want}} = corpus(<<"forwardedPort">>),
    Warnings = collector(),
    {Stub, Core} = serving(#{}, #{ip_selector => internetdata_selectors:header(<<"x-real-ip">>),
                                  on_warn => sink(Warnings)}),
    ?assertMatch(#{ip := Named, result := #{is_bogon := true}}, from_header(Core, Sent)),
    ?assertEqual(Requests, internetdata_stub:calls(Stub)),
    ?assertEqual(Want, length(seen(Warnings))),
    ?assertNotEqual(nomatch, binary:match(hd(seen(Warnings)), <<"as ", Named/binary, ", which">>)),
    %% Only a proxy writes a port: the client's own lookup still refuses one.
    ?assertMatch({error, #{kind := bad_request}},
                 internetdata:lookup(maps:get(client, Core), <<"45.83.91.1:51234">>)),
    internetdata_stub:stop(Stub).

%% The PROXY header is trusted by the peer's address, a port on it or not.
a_balancer_s_address_with_its_port_is_still_trusted_test() ->
    {Stub, Core} = serving(#{<<"is_vpn">> => true},
                           #{ip_selector => internetdata_selectors:proxy_protocol([<<"10.0.0.0/8">>]),
                             block_condition => #{is_vpn => true}}),
    View = (view(<<"10.0.0.2:51234">>, #{}))#{proxy_address => fun() -> ?PUBLIC_IP end},
    ?assertMatch({ok, #{blocked := true, ip := ?PUBLIC_IP}}, internetdata_middleware:evaluate(Core, View)),
    internetdata_stub:stop(Stub).

only_the_forms_a_proxy_writes_are_cut_test() ->
    Long = <<"45.83.91.1:", (binary:copy(<<"1">>, 1000000))/binary>>,
    Kept = [<<"45.83.91.1:123456">>, <<"45.83.91.1:">>, <<"45.83.91.1:80:80">>, <<"45.83.91.1:8a">>,
            <<"[45.83.91.1]:80">>, <<"[2001:4860:4860::8888]443">>, <<"[2001:4860:4860::8888]:">>,
            <<"[2001:4860:4860::8888]:123456">>, <<"[2001:4860:4860::8888">>, <<"[]:80">>, <<"example.com:80">>,
            <<"2001:4860:4860::8888">>, <<"::1">>, <<"::ffff:45.83.91.1">>, Long],
    Cut = [{<<" 45.83.91.1:1 ">>, <<"45.83.91.1">>}, {<<"45.83.91.1:99999">>, <<"45.83.91.1">>},
           {<<"[::1]">>, <<"::1">>}, {<<"[fe80::1%eth0]:443">>, <<"fe80::1%eth0">>}],
    {Stub, Core} = serving(#{}, #{ip_selector => internetdata_selectors:header(<<"x-real-ip">>),
                                  on_warn => fun(_) -> ok end}),
    [?assertMatch(#{ip := Sent}, from_header(Core, Sent)) || Sent <- Kept],
    [?assertMatch({Sent, #{ip := Read}}, {Sent, from_header(Core, Sent)}) || {Sent, Read} <- Cut],
    internetdata_stub:stop(Stub).

%% A killed cache answers every read as a miss, so each request costs a lookup:
%% through 3.8.0 nothing said so (a core built in `start/2' links its cache to the
%% application master, which ignores the exit).
a_dead_cache_warns_once_and_lookups_still_answer_test() ->
    Stub = internetdata_stub:start(
        #{?PUBLIC_IP => #{status => 200,
                          body => (internetdata_stub:answer(?PUBLIC_IP))#{<<"is_vpn">> => true}}}
    ),
    Warnings = collector(),
    %% The cache is linked to the process that built the client, as it is to the
    %% application master, which traps exits and so outlives it.
    Trapping = process_flag(trap_exit, true),
    Client = internetdata:new(#{http => internetdata_stub:http(Stub), retries => 0}),
    {ok, Core} = internetdata_middleware:new(#{client => Client, ip_selector => fixed(?PUBLIC_IP),
                                               on_warn => sink(Warnings)}),
    {ok, _} = internetdata_middleware:evaluate(Core, view(undefined, #{})),
    ?assertEqual([], seen(Warnings)),

    #{cache := #{pid := Cache}} = Client,
    Monitor = erlang:monitor(process, Cache),
    exit(Cache, kill),
    receive {'DOWN', Monitor, process, Cache, _} -> ok end,

    [begin
         {ok, Found} = internetdata_middleware:evaluate(Core, view(undefined, #{})),
         ?assertEqual(true, maps:get(is_vpn, maps:get(result, Found)))
     end || _ <- [1, 2]],
    ?assertEqual(3, internetdata_stub:calls(Stub)),
    ?assertMatch([_], seen(Warnings)),
    ?assertNotEqual(nomatch, binary:match(hd(seen(Warnings)), <<"result cache has stopped">>)),
    receive {'EXIT', Cache, killed} -> ok after 0 -> ok end,
    process_flag(trap_exit, Trapping),
    internetdata_stub:stop(Stub).

a_missing_member_warns_once_or_fails_on_request_test() ->
    Warnings = collector(),
    {Stub, Warned} = serving(#{<<"is_vpn">> => true},
                             #{ip_selector => fixed(?PUBLIC_IP),
                               block_condition => #{is_hosting => true},
                               on_warn => sink(Warnings)}),
    [internetdata_middleware:evaluate(Warned, view(undefined, #{})) || _ <- [1, 2]],
    ?assertMatch([_], seen(Warnings)),
    ?assertNotEqual(nomatch, binary:match(hd(seen(Warnings)), <<"is_hosting">>)),

    {ok, Strict} = core(Stub, #{ip_selector => fixed(?PUBLIC_IP),
                                block_condition => #{is_hosting => true},
                                on_missing_field => error}),
    ?assertMatch({error, {missing_members, [<<"is_hosting">>], _}},
                 internetdata_middleware:evaluate(Strict, view(undefined, #{}))),
    internetdata_stub:stop(Stub).

%% `is_ispproxy' is a paid plan's: an answer that serves it is judged by it, a served false included, and
%% one without it, the basics', is a plan gap reported by its name, which never matches under `ignore'.
an_is_ispproxy_condition_judges_a_served_flag_and_reports_an_absent_one_test() ->
    Options = #{ip_selector => fixed(?PUBLIC_IP), block_condition => #{is_ispproxy => true},
                on_missing_field => error},
    {Paid, PaidCore} = serving(#{<<"is_ispproxy">> => true,
                                 <<"ispproxy">> => #{<<"confidence">> => <<"medium">>}}, Options),
    ?assertMatch({ok, #{blocked := true}}, internetdata_middleware:evaluate(PaidCore, view(undefined, #{}))),
    internetdata_stub:stop(Paid),
    {No, NoCore} = serving(#{<<"is_ispproxy">> => false, <<"ispproxy">> => #{}}, Options),
    ?assertMatch({ok, #{blocked := false}}, internetdata_middleware:evaluate(NoCore, view(undefined, #{}))),
    internetdata_stub:stop(No),
    {Free, FreeCore} = serving(#{}, Options),
    ?assertMatch({error, {missing_members, [<<"is_ispproxy">>], _}},
                 internetdata_middleware:evaluate(FreeCore, view(undefined, #{}))),
    {ok, Lenient} = core(Free, Options#{on_missing_field => ignore}),
    ?assertMatch({ok, #{blocked := false}}, internetdata_middleware:evaluate(Lenient, view(undefined, #{}))),
    internetdata_stub:stop(Free).

%% `is_place' and `place.category' are a paid plan's: an answer that serves a place, with its point or
%% with none, is judged by them from a public peer, a served false and an empty place never block, and one
%% without them, the basics', is a plan gap reported by name, which never matches under `ignore'.
an_is_place_and_a_place_category_condition_judge_a_served_place_and_report_an_absent_one_test() ->
    Place = #{<<"category">> => <<"airport">>, <<"name">> => <<"Heathrow Airport">>,
              <<"iata">> => <<"LHR">>, <<"latitude">> => 51.4775, <<"longitude">> => -0.46139},
    Served = [Place, Place#{<<"latitude">> => null, <<"longitude">> => null}],
    [begin
         Options = #{ip_selector => fixed(?PUBLIC_IP), block_condition => Condition, on_missing_field => error},
         [begin
              {Paid, PaidCore} = serving(#{<<"is_place">> => true, <<"place">> => Wire}, Options),
              ?assertMatch({ok, #{blocked := true, result := #{place := #{iata := <<"LHR">>}}}},
                           internetdata_middleware:evaluate(PaidCore, view(undefined, #{}))),
              internetdata_stub:stop(Paid)
          end || Wire <- Served],
         {No, NoCore} = serving(#{<<"is_place">> => false, <<"place">> => #{}}, Options),
         ?assertMatch({ok, #{blocked := false}}, internetdata_middleware:evaluate(NoCore, view(undefined, #{}))),
         internetdata_stub:stop(No),
         {Free, FreeCore} = serving(#{}, Options),
         ?assertMatch({error, {missing_members, [Member], _}},
                      internetdata_middleware:evaluate(FreeCore, view(undefined, #{}))),
         {ok, Lenient} = core(Free, Options#{on_missing_field => ignore}),
         ?assertMatch({ok, #{blocked := false}}, internetdata_middleware:evaluate(Lenient, view(undefined, #{}))),
         internetdata_stub:stop(Free)
     end || {Condition, Member} <- [{#{is_place => true}, <<"is_place">>},
                                    {#{place => #{category => <<"airport">>}}, <<"place">>}]].

%% The AS's `type' is a paid plan's: an answer that carries it is judged by it, and one without it,
%% the basics', is a plan gap reported by its path, whatever the condition names beside it.
an_asn_type_condition_judges_a_served_type_and_reports_an_absent_one_test() ->
    Options = #{ip_selector => fixed(?PUBLIC_IP), block_condition => #{asn => #{type => <<"hosting">>}},
                on_missing_field => error},
    Asn = (maps:get(<<"asn">>, internetdata_stub:answer(?PUBLIC_IP)))#{<<"type">> => <<"hosting">>},
    {Paid, PaidCore} = serving(#{<<"asn">> => Asn}, Options),
    ?assertMatch({ok, #{blocked := true}}, internetdata_middleware:evaluate(PaidCore, view(undefined, #{}))),
    internetdata_stub:stop(Paid),
    {Free, FreeCore} = serving(#{}, Options),
    ?assertMatch({error, {missing_members, [<<"asn.type">>], _}},
                 internetdata_middleware:evaluate(FreeCore, view(undefined, #{}))),
    {ok, Lenient} = core(Free, Options#{on_missing_field => ignore}),
    ?assertMatch({ok, #{blocked := false}}, internetdata_middleware:evaluate(Lenient, view(undefined, #{}))),
    internetdata_stub:stop(Free).

%% `company' and `abuse' are no part of the basics: an answer that carries one is judged by it, and one
%% the wire sent without it is a plan gap reported by the OBJECT's name, which never matches and never
%% throws under `ignore', the result having no such key.
a_condition_on_company_or_abuse_judges_a_served_object_and_reports_an_absent_one_test_() ->
    [{atom_to_list(Object), fun() ->
         Options = #{ip_selector => fixed(?PUBLIC_IP), block_condition => #{Object => Condition},
                     on_missing_field => error},
         {Paid, PaidCore} = serving(#{atom_to_binary(Object) => Served}, Options),
         ?assertMatch({ok, #{blocked := true}}, internetdata_middleware:evaluate(PaidCore, view(undefined, #{}))),
         internetdata_stub:stop(Paid),
         {Free, FreeCore} = serving(#{}, Options),
         ?assertMatch({error, {missing_members, [Name], _}},
                      internetdata_middleware:evaluate(FreeCore, view(undefined, #{}))),
         {ok, Lenient} = core(Free, Options#{on_missing_field => ignore}),
         {ok, #{blocked := false, result := Result}} = internetdata_middleware:evaluate(Lenient, view(undefined, #{})),
         ?assertEqual(error, maps:find(Object, Result)),
         internetdata_stub:stop(Free)
     end} || {Object, Condition, Served} <- [
                {company, #{type => <<"hosting">>},
                 #{<<"name">> => <<"M247">>, <<"domain">> => <<"m247.ro">>, <<"type">> => <<"hosting">>}},
                {abuse, #{phone => <<"+40 21 000 0000">>},
                 #{<<"email">> => <<"abuse@m247.ro">>, <<"phone">> => <<"+40 21 000 0000">>}}],
            Name <- [atom_to_binary(Object)]].

an_unresolvable_address_warns_and_does_not_block_test() ->
    Stub = internetdata_stub:start(#{}),
    Warnings = collector(),
    {ok, Core} = core(Stub, #{block_condition => #{is_vpn => true},
                              on_warn => sink(Warnings)}),

    {ok, Found} = internetdata_middleware:evaluate(Core, view(undefined, #{})),

    ?assertEqual(false, maps:get(blocked, Found)),
    ?assertMatch(#{kind := bad_request}, maps:get(error, Found)),
    ?assertNotEqual(nomatch, binary:match(hd(seen(Warnings)),
                                          <<"could not resolve a client address">>)),
    internetdata_stub:stop(Stub).

selectors_read_what_they_say_they_read_test() ->
    Chained = view(<<"10.0.0.1">>,
                   #{<<"x-forwarded-for">> => <<"203.0.113.9, 70.41.3.18, 150.172.238.178">>}),

    ?assertEqual(<<"10.0.0.1">>, run(internetdata_selectors:framework_ip(), Chained)),
    ?assertEqual(<<"203.0.113.9">>, run(internetdata_selectors:xff(0), Chained)),
    ?assertEqual(<<"150.172.238.178">>, run(internetdata_selectors:xff(1), Chained)),
    ?assertEqual(<<"70.41.3.18">>, run(internetdata_selectors:xff(2), Chained)),
    %% Past the chain's length the depth is meaningless, so this falls back to
    %% the left-most rather than indexing off the end.
    ?assertEqual(<<"203.0.113.9">>, run(internetdata_selectors:xff(9), Chained)),
    ?assertEqual(<<"10.0.0.1">>, run(internetdata_selectors:header(<<"CF-Connecting-IP">>),
                                     Chained)),

    Cloudflared = view(<<"10.0.0.1">>, #{<<"cf-connecting-ip">> => <<"198.51.100.4">>}),
    ?assertEqual(<<"198.51.100.4">>,
                 run(internetdata_selectors:header(<<"CF-Connecting-IP">>), Cloudflared)),
    ?assertEqual(<<"10.0.0.1">>,
                 run(internetdata_selectors:xff(0), view(<<"10.0.0.1">>, #{}))).

%% A condition decoded from JSON carries binary keys and binary values, which is
%% the shape an app whose policy lives in config gets for free.
a_condition_from_json_reads_the_same_as_one_written_in_erlang_test() ->
    Decoded = json:decode(<<"{\"is_vpn\":true,\"vpn\":{\"confidence\":[\"high\",\"medium\"]}}">>),
    {Stub, _} = serving(#{}, #{}),
    Client = internetdata:new(#{http => internetdata_stub:http(Stub), cache => false}),
    Result = internetdata_result:from_wire(
        (internetdata_stub:answer(?PUBLIC_IP))#{<<"is_vpn">> => true,
                                                <<"vpn">> => #{<<"confidence">> => <<"HIGH">>}}),

    ?assert(internetdata_condition:matches(Decoded, Result)),
    ?assert(internetdata_condition:matches(
        #{is_vpn => true, vpn => #{confidence => [<<"high">>, <<"medium">>]}}, Result)),
    internetdata:close(Client),
    internetdata_stub:stop(Stub).

%%% ------------------------------------------------------------------- helpers

fixture(#{<<"bogon">> := Ip}) ->
    %% Answered locally, so this needs no route and pins the synthesized shape
    %% rather than a fixture's idea of it.
    {Ip, #{}};
fixture(#{<<"body">> := Body}) ->
    Ip = maps:get(<<"ip">>, Body),
    {Ip, #{Ip => #{status => 200, body => Body}}}.

%% `os:getenv/1' answers `false' for a variable that is not set, which is what the
%% README's setup hands the core then: it runs with no key, and says so once.
an_unset_key_builds_a_keyless_client_and_warns_once_test() ->
    Warnings = collector(),
    {ok, Core} = internetdata_middleware:new(#{api_key => false, on_warn => sink(Warnings)}),

    ?assertEqual(undefined, maps:get(api_key, maps:get(client, Core))),
    ?assertMatch([_], seen(Warnings)),
    ?assertNotEqual(nomatch, binary:match(hd(seen(Warnings)), <<"os:getenv/1">>)),
    internetdata_middleware:close(Core),

    Quiet = collector(),
    {ok, Keyed} = internetdata_middleware:new(#{api_key => <<"k">>, on_warn => sink(Quiet)}),
    ?assertEqual([], seen(Quiet)),
    internetdata_middleware:close(Keyed).

%% Elixir's `System.get_env/1' answers `nil' instead, which crashed the core's
%% client until 3.6.0 and so the application that started it.
a_nil_key_builds_a_keyless_client_and_warns_once_test() ->
    Warnings = collector(),
    {ok, Core} = internetdata_middleware:new(#{api_key => nil, on_warn => sink(Warnings)}),
    ?assertEqual(undefined, maps:get(api_key, maps:get(client, Core))),
    ?assertMatch([_], seen(Warnings)),
    ?assertNotEqual(nomatch, binary:match(hd(seen(Warnings)), <<"System.get_env/1">>)),
    internetdata_middleware:close(Core).

%% A core over a stub that answers the capped body for its address, from a client of its own with
%% no cache, so every request reaches the stub.
capped_core(Stub, Ip, Options) ->
    internetdata_middleware:new(Options#{
        ip_selector => fixed(Ip),
        client => internetdata:new(#{http => internetdata_stub:http(Stub), cache => false, retries => 0})
    }).

%% A served answer carries every member the spec requires, so a test's own members
%% go over the basics' answer rather than standing alone.
serving(Body, Options) ->
    Stub = internetdata_stub:start(
        #{?PUBLIC_IP => #{status => 200, body => maps:merge(internetdata_stub:answer(?PUBLIC_IP), Body)}}
    ),
    {ok, Core} = core(Stub, Options),
    {Stub, Core}.

from_header(Core, Ip) ->
    {ok, Found} = internetdata_middleware:evaluate(Core, view(undefined, #{<<"x-real-ip">> => Ip})),
    Found.

private(N) ->
    iolist_to_binary(io_lib:format("10.~b.~b.~b", [N bsr 16, (N bsr 8) band 255, N band 255])).

core(Stub, Options) ->
    internetdata_middleware:new(Options#{
        client => internetdata:new(#{http => internetdata_stub:http(Stub), cache => false,
                                     retries => 0})
    }).

fixed(Ip) ->
    fun(_View) -> Ip end.

%% A PROXY header is the connecting peer's word, so only a trusted balancer's is
%% read: from anywhere else, or with no source in it, the socket peer answers.
proxy_protocol_reads_the_header_only_from_a_trusted_balancer_test() ->
    Via = fun(Peer, Source) ->
        (view(Peer, #{}))#{proxy_address => fun() -> Source end}
    end,
    Selector = internetdata_selectors:proxy_protocol([<<"10.0.0.0/8">>, "192.0.2.7", <<"2001:db8::/32">>]),
    ?assertEqual(<<"45.83.91.1">>, run(Selector, Via(<<"10.1.2.3">>, <<"45.83.91.1">>))),
    ?assertEqual(<<"45.83.91.1">>, run(Selector, Via(<<"192.0.2.7">>, <<"45.83.91.1">>))),
    ?assertEqual(<<"45.83.91.1">>, run(Selector, Via(<<"2001:db8::5">>, <<"45.83.91.1">>))),
    ?assertEqual(<<"45.83.91.1">>, run(Selector, Via(<<"::ffff:10.0.0.9">>, <<"45.83.91.1">>))),
    %% A forged header from a peer that is no balancer of yours.
    ?assertEqual(<<"203.0.113.9">>, run(Selector, Via(<<"203.0.113.9">>, <<"45.83.91.1">>))),
    ?assertEqual(<<"192.0.2.8">>, run(Selector, Via(<<"192.0.2.8">>, <<"45.83.91.1">>))),
    ?assertEqual(<<"11.0.0.1">>, run(Selector, Via(<<"11.0.0.1">>, <<"45.83.91.1">>))),
    %% A balancer's own health check carries no source; a framework with no
    %% PROXY support has no member to read.
    ?assertEqual(<<"10.1.2.3">>, run(Selector, Via(<<"10.1.2.3">>, undefined))),
    ?assertEqual(<<"10.1.2.3">>, run(Selector, view(<<"10.1.2.3">>, #{}))),
    ?assertEqual(<<"10.1.2.3">>, run(internetdata_selectors:proxy_protocol([]),
                                     Via(<<"10.1.2.3">>, <<"45.83.91.1">>))),
    [?assertError({badarg, {trusted, Bad}}, internetdata_selectors:proxy_protocol([Bad]))
     || Bad <- [<<"10.0.0.0/33">>, <<"10.0.0.0/x">>, <<"not an address">>, <<"10.0.0">>,
                <<"2001:db8::/129">>]].

view(Ip, Headers) ->
    #{header => fun(Name) -> maps:get(string:lowercase(Name), Headers, undefined) end,
      framework_ip => fun() -> Ip end}.

run(Selector, View) ->
    internetdata_selectors:resolve(Selector, View).

%% eunit runs each test in its own process, so a plain ref-counted collector
%% process is enough and needs no cleanup beyond the test's own lifetime.
collector() ->
    spawn_link(fun() -> collect([]) end).

collect(Seen) ->
    receive
        {warn, Message} -> collect(Seen ++ [Message]);
        {seen, From} ->
            From ! {seen, Seen},
            collect(Seen)
    end.

sink(Pid) ->
    fun(Message) -> Pid ! {warn, Message} end.

seen(Pid) ->
    Pid ! {seen, self()},
    receive
        {seen, Messages} -> Messages
    after 5000 -> erlang:error(timeout)
    end.

corpus(Section) ->
    {ok, Raw} = file:read_file(testdata_path()),
    maps:get(Section, maps:get(<<"middleware">>, json:decode(Raw))).

%% rebar3 runs from the project root, but a bare eunit run from anywhere else
%% would not, so fall back to walking up from the built application.
testdata_path() ->
    case filelib:is_regular("testdata/testdata.json") of
        true ->
            "testdata/testdata.json";
        false ->
            filename:join([code:lib_dir(internetdata), "..", "..", "..", "..",
                           "testdata", "testdata.json"])
    end.
