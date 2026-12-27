%% A lookup that fails lets the request through, so a middleware whose key was
%% refused runs with no check at all unless something says so, and one built with
%% no key runs on the little an address with no key is answered.
-module(internetdata_failed_lookup_tests).

-include_lib("eunit/include/eunit.hrl").

-define(IP, <<"45.83.91.1">>).

%%% ------------------------------------------------------------ a failed lookup

corpus_a_failed_lookup_is_told_once_a_minute_by_its_kind_test_() ->
    #{<<"cases">> := Cases, <<"condition">> := Condition, <<"expect">> := Expect} = corpus(<<"failedLookups">>),
    [{lists:flatten(io_lib:format("~s, ~s", [Name, Side])),
      fun() -> assert_told(Case, Condition, Side, maps:get(Side, Expect)) end}
     || #{<<"name">> := Name} = Case <- Cases, Side <- [<<"failOpen">>, <<"failClosed">>]].

assert_told(#{<<"status">> := Status, <<"headers">> := Headers, <<"body">> := Body, <<"log">> := Log},
            Condition, Side, #{<<"passes">> := Passes}) ->
    Stub = internetdata_stub:start(#{?IP => #{status => Status, headers => Headers, body => Body}}),
    {Errors, Warnings, Core} = core(Stub, #{block_condition => Condition,
                                            fail_closed => Side =:= <<"failClosed">>}),
    [begin
         Found = evaluate(Core),
         ?assertEqual(not Passes, maps:get(blocked, Found)),
         ?assertEqual(undefined, maps:get(result, Found))
     end || _ <- lists:seq(1, 25)],
    case Log of
        null ->
            ?assertEqual({[], []}, {seen(Errors), seen(Warnings)});
        #{<<"level">> := Level, <<"names">> := Kind, <<"atMostPerSeconds">> := 60} ->
            {Told, Silent, Clock} = case Level of
                <<"error">> -> {Errors, Warnings, refused_log};
                <<"warn">> -> {Warnings, Errors, failed_log}
            end,
            ?assertMatch([_], seen(Told)),
            ?assertEqual([], seen(Silent)),
            [Line] = seen(Told),
            Outcome = case Passes of true -> <<"let through">>; false -> <<"refused">> end,
            [?assertNotEqual({Want, nomatch}, {Want, binary:match(Line, Want)})
             || Want <- [<<"a lookup raised ", Kind/binary>>, Outcome, <<"at most once a minute">>]],
            %% No line holds a word the answer or the request wrote.
            [?assertEqual({Text, nomatch}, {Text, binary:match(Line, Text)})
             || Text <- [?IP | maps:values(Body)]],
            %% A minute on, the next one says so again, past any warn-once.
            ok = atomics:sub(maps:get(Clock, Core), 1, 61000),
            [evaluate(Core) || _ <- lists:seq(1, 25)],
            ?assertMatch([_, _], seen(Told)),
            %% Each middleware has its own minute.
            {OtherErrors, OtherWarnings, Other} = core(Stub, #{}),
            evaluate(Other),
            ?assertEqual(1, length(seen(OtherErrors) ++ seen(OtherWarnings)))
    end,
    internetdata_stub:stop(Stub).

the_lines_are_worded_for_what_became_of_the_request_test() ->
    Refused = internetdata_stub:start(#{?IP => #{status => 401, body => #{<<"error">> => <<"no">>}}}),
    {Errors, _, Open} = core(Refused, #{}),
    evaluate(Open),
    ?assertEqual([<<"a lookup raised unauthorized: the API refused this API key, so requests are not being "
                    "checked. This one was let through, with nothing attached. Set a key that works (logged "
                    "at most once a minute).">>], seen(Errors)),
    Failing = internetdata_stub:start(#{?IP => #{status => 500, body => #{}}}),
    {_, Warnings, Closed} = core(Failing, #{fail_closed => true}),
    evaluate(Closed),
    ?assertEqual([<<"a lookup raised server_error, so this request was refused without being checked "
                    "(logged at most once a minute).">>], seen(Warnings)),
    internetdata_stub:stop(Refused),
    internetdata_stub:stop(Failing).

a_failure_to_connect_is_told_as_a_warning_test() ->
    {Errors, Warnings, Core} = core_over(fun(_Request) -> {error, econnrefused} end, #{}),
    ?assertMatch(#{error := #{kind := network}}, evaluate(Core)),
    ?assertMatch([<<"a lookup raised network,", _/binary>>], seen(Warnings)),
    ?assertEqual([], seen(Errors)).

%% A zone is free text a visitor may write into a header they are trusted with, and a gateway may
%% answer the path it makes 404: that says nothing of the base URL.
a_404_to_a_zoned_address_is_not_logged_test() ->
    Test = self(),
    Http = fun(#{url := Url}) ->
        Test ! {sent, Url},
        {ok, #{status => 404, headers => [], body => <<"404 page not found">>}}
    end,
    Selecting = fun(Ip) -> core_over(Http, #{ip_selector => fun(_) -> Ip end}) end,
    {Errors, Warnings, Zoned} = Selecting(<<"2606:4700:4700::1111%x/y">>),
    ?assertMatch(#{blocked := false, result := undefined, error := #{status := 404}}, evaluate(Zoned)),
    receive {sent, Sent} -> ?assertNotEqual(nomatch, binary:match(Sent, <<"%25x%2Fy">>)) end,
    ?assertEqual({[], []}, {seen(Errors), seen(Warnings)}),
    {Told, _, Plain} = Selecting(<<"2606:4700:4700::1111">>),
    evaluate(Plain),
    receive {sent, _} -> ok end,
    ?assertMatch([<<"a lookup raised bad_request: the API answered 404", _/binary>>], seen(Told)).

%% A refused key, a passing failure and a spent quota each keep a minute of their own.
each_kind_of_failure_has_a_minute_of_its_own_test() ->
    Stub = internetdata_stub:start(#{<<"45.83.91.1">> => #{status => 403, body => #{}},
                                     <<"45.83.91.2">> => #{status => 503, body => #{}},
                                     <<"45.83.91.3">> => #{status => 429,
                                                           body => #{<<"error">> => <<"quota_exceeded">>}}}),
    {Errors, Warnings, Core} = core(Stub, #{ip_selector => internetdata_selectors:header(<<"x-ip">>)}),
    [internetdata_middleware:evaluate(Core, view(#{<<"x-ip">> => <<"45.83.91.", N>>}))
     || N <- "123123"],
    ?assertEqual(2, length(seen(Errors))),
    ?assertEqual(1, length(seen(Warnings))),
    internetdata_stub:stop(Stub).

left_out_the_lines_go_to_the_logger_at_their_levels_test() ->
    Handler = internetdata_failed_lookup_log,
    ok = logger:add_handler(Handler, internetdata_log_handler, #{level => all, config => #{pid => self()}}),
    try
        [begin
             Stub = internetdata_stub:start(#{?IP => #{status => Status, body => #{}}}),
             {ok, Core} = internetdata_middleware:new(#{client => client(internetdata_stub:http(Stub)),
                                                        ip_selector => fun(_) -> ?IP end}),
             evaluate(Core),
             receive
                 {logged, Got, Line} ->
                     ?assertEqual(Level, Got),
                     ?assertNotEqual(nomatch, binary:match(Line, <<"a lookup raised ">>))
             after 2000 ->
                 ?assert(false)
             end,
             internetdata_stub:stop(Stub)
         end || {Status, Level} <- [{401, error}, {500, warning}]]
    after
        logger:remove_handler(Handler)
    end.

%%% ------------------------------------------------------------------- no key

corpus_a_middleware_built_with_no_key_warns_once_test_() ->
    #{<<"keys">> := Keys, <<"warnings">> := Want, <<"names">> := Names} = corpus(<<"noKey">>),
    [{lists:flatten(io_lib:format("~0p", [Options])), fun() ->
        Warnings = collector(),
        {ok, Core} = internetdata_middleware:new(Options#{on_warn => sink(Warnings)}),
        ?assertEqual(Want, length([L || L <- seen(Warnings), binary:match(L, Names) =/= nomatch])),
        ?assertEqual(Want, length(seen(Warnings))),
        internetdata_middleware:close(Core)
     end} || Options <- [#{}, #{api_key => undefined} | [#{api_key => Key} || Key <- Keys]]].

a_missing_key_is_told_how_to_be_set_test() ->
    Warnings = collector(),
    {ok, Core} = internetdata_middleware:new(#{on_warn => sink(Warnings)}),
    ?assertEqual([<<"no API key is set, so addresses are looked up on the small quota this server's own "
                    "address has, with the basic fields alone. Pass api_key, or a client of your own: "
                    "https://app.internetdata.io">>], seen(Warnings)),
    internetdata_middleware:close(Core).

a_client_of_the_callers_is_warned_of_no_key_test() ->
    Warnings = collector(),
    {ok, _} = internetdata_middleware:new(#{client => internetdata:new(#{cache => false}),
                                            on_warn => sink(Warnings)}),
    ?assertEqual([], seen(Warnings)).

%%% ------------------------------------------------------------------- helpers

core(Stub, Options) ->
    core_over(internetdata_stub:http(Stub), Options).

core_over(Http, Options) ->
    Errors = collector(),
    Warnings = collector(),
    Defaults = #{client => client(Http), ip_selector => fun(_) -> ?IP end,
                 on_error => sink(Errors), on_warn => sink(Warnings)},
    {ok, Core} = internetdata_middleware:new(maps:merge(Defaults, Options)),
    {Errors, Warnings, Core}.

client(Http) ->
    internetdata:new(#{http => Http, cache => false, retries => 0}).

evaluate(Core) ->
    {ok, Found} = internetdata_middleware:evaluate(Core, view(#{})),
    Found.

view(Headers) ->
    #{header => fun(Name) -> maps:get(string:lowercase(Name), Headers, undefined) end,
      framework_ip => fun() -> ?IP end}.

collector() ->
    spawn_link(fun() -> collect([]) end).

collect(Seen) ->
    receive
        {line, Line} -> collect(Seen ++ [Line]);
        {seen, From} ->
            From ! {seen, Seen},
            collect(Seen)
    end.

sink(Pid) ->
    fun(Line) -> Pid ! {line, Line} end.

seen(Pid) ->
    Pid ! {seen, self()},
    receive
        {seen, Lines} -> Lines
    after 5000 -> erlang:error(timeout)
    end.

corpus(Section) ->
    {ok, Raw} = file:read_file("testdata/testdata.json"),
    maps:get(Section, maps:get(<<"middleware">>, json:decode(Raw))).
