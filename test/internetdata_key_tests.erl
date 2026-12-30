%% A program keeps its client as state, and a crash report prints a process's
%% state: the API key must not be in what it prints.
-module(internetdata_key_tests).

-behaviour(gen_server).

-include_lib("eunit/include/eunit.hrl").

-export([init/1, handle_call/3, handle_cast/2]).

-define(KEY, <<"idk_kept-out-of-logs-5f2c">>).
-define(TOKEN, <<"token_kept-out-of-logs-91ab">>).
-define(SIGNATURE, "signature_kept-out-of-logs-3e07").

a_client_and_a_middleware_core_print_without_the_key_test() ->
    Client = internetdata:new(#{api_key => ?KEY, cache => false}),
    {ok, Core} = internetdata_middleware:new(#{api_key => ?KEY}),
    [begin
         Text = unicode:characters_to_binary(io_lib:format("~0p", [Term])),
         ?assertNotEqual(nomatch, binary:match(Text, <<"api_key">>)),
         ?assertEqual(nomatch, binary:match(Text, ?KEY))
     end || Term <- [Client, Core]],
    internetdata_middleware:close(Core).

a_crash_report_of_a_server_holding_the_client_has_no_key_test() ->
    Handler = internetdata_key_log,
    ok = logger:add_handler(Handler, internetdata_log_handler, #{level => all, config => #{pid => self()}}),
    Logged = try
        {ok, Pid} = gen_server:start(?MODULE, internetdata:new(#{api_key => ?KEY, cache => false}), []),
        Monitor = erlang:monitor(process, Pid),
        ok = gen_server:cast(Pid, crash),
        receive {'DOWN', Monitor, process, Pid, _} -> ok after 5000 -> ?assert(false) end,
        logged(500)
    after
        logger:remove_handler(Handler)
    end,
    Text = iolist_to_binary(Logged),
    ?assertNotEqual(nomatch, binary:match(Text, <<"crashed_on_purpose">>)),
    ?assertNotEqual(nomatch, binary:match(Text, <<"api_key">>)),
    ?assertEqual(nomatch, binary:match(Text, ?KEY)).

%% A client a release upgrade carried over from 2.7.1 holds the key's text.
a_client_built_before_the_key_was_a_fun_still_sends_it_test() ->
    Stub = internetdata_stub:start(#{<<"45.83.91.1">> => #{body => internetdata_stub:answer(<<"45.83.91.1">>)}}),
    Client = internetdata:new(#{http => internetdata_stub:http(Stub), cache => false}),
    ?assertMatch({ok, _}, internetdata:lookup(Client#{api_key := ?KEY}, <<"45.83.91.1">>)),
    [Headers] = internetdata_stub:headers_seen(Stub),
    ?assertEqual({<<"authorization">>, <<"Bearer ", ?KEY/binary>>},
                 lists:keyfind(<<"authorization">>, 1, Headers)),
    internetdata_stub:stop(Stub).

%% Refused without the value, which a crash report would print.
a_key_that_is_no_text_is_refused_without_printing_it_test_() ->
    [{Name, fun() ->
        Raised = try internetdata:new(#{api_key => Key, cache => false}) of
            _ -> built
        catch
            Class:Reason:Stack -> {Class, Reason, Stack}
        end,
        ?assertMatch({error, {badarg, {api_key, not_text}}, _}, Raised),
        Text = unicode:characters_to_binary(io_lib:format("~0p", [Raised])),
        ?assertEqual(nomatch, binary:match(Text, <<"kept-out">>))
     end} || {Name, Key} <- [{"a tuple", {ok, ?KEY}},
                             {"a character past U+00FF", binary_to_list(?KEY) ++ [16#4E2D]}]].

%% A release upgrade loads new versions of the library's modules under a client
%% that lives on: two such loads purge the code its funs were made in.
a_client_kept_across_two_hot_loads_still_sends_its_key_test_() ->
    {timeout, 60, fun() ->
        {ok, Listener} = gen_tcp:listen(0, [binary, {active, false}]),
        {ok, Port} = inet:port(Listener),
        Self = self(),
        spawn(fun() -> serve(Listener, Self) end),
        Client = internetdata:new(#{api_key => ?KEY, cache => false, retries => 0,
                                    base_url => "http://127.0.0.1:" ++ integer_to_list(Port)}),
        Originals = [internetdata_upgrade:load_changed(Module) || Module <- [internetdata, internetdata_http]],
        try
            ?assertMatch({ok, #{ip := <<"45.83.91.1">>}}, internetdata:lookup(Client, <<"45.83.91.1">>)),
            receive
                {request, Request} ->
                    ?assertNotEqual(nomatch, binary:match(Request, <<"Bearer ", ?KEY/binary>>))
            after 5000 ->
                ?assert(false)
            end
        after
            [internetdata_upgrade:restore(Original) || Original <- Originals],
            gen_tcp:close(Listener)
        end
    end}.

%% httpc raises rather than answers when a process of inets it calls is not there, and what it
%% raises quotes the request: the Authorization header, a token in a form, a link's signature.
%% Each call runs as a server's request does, so that a raise is a crash report in the log.
a_call_while_inets_is_stopped_is_a_network_error_without_the_key_test_() ->
    {timeout, 60, fun() ->
        ok = internetdata_http:ensure_ready(),
        Options = #{api_key => ?KEY, base_url => "http://127.0.0.1:1", cache => false, retries => 0},
        Client = internetdata:new(Options),
        Test = self(),
        Counted = fun(Request) -> Test ! attempt, internetdata_http:send(Request) end,
        Retrying = internetdata:new(Options#{retries := 2, http => Counted}),
        Link = <<"http://127.0.0.1:1/file?signature=" ?SIGNATURE>>,
        Sink = #{acc => [], fold => fun(Chunk, Chunks) -> {ok, [Chunk | Chunks]} end},
        Path = filename:join(os:getenv("TMPDIR", "/tmp"), "internetdata_inets_stopped.csv.gz"),
        Calls = [
            {lookup, fun() -> internetdata:lookup(Client, <<"45.83.91.1">>) end},
            {batch, fun() ->
                maps:get(<<"45.83.91.1">>, internetdata:lookup_batch(Client, [<<"45.83.91.1">>]))
            end},
            {database_list, fun() -> internetdata:database_list(Client) end},
            {download, fun() -> internetdata:database_download(Client, <<"bogon_ip_v1">>, csvgz, Path) end},
            {transfer, fun() -> internetdata_http:get_stream(Client, Link, Sink, 0) end},
            {token, fun() -> internetdata:oauth_exchange_refresh_token(Client, <<"client">>, ?TOKEN) end},
            {retried, fun() -> internetdata:lookup(Retrying, <<"45.83.91.1">>) end}
        ],
        {Outcomes, Text} = logging(fun() ->
            ok = application:stop(inets),
            try
                [{Name, in_a_request_process(Call)} || {Name, Call} <- Calls]
            after
                {ok, _} = application:ensure_all_started(inets),
                ok = internetdata_http:ensure_ready()
            end
        end),
        assert_secrets_nowhere([Outcomes, Text]),
        Stopped = {error, #{kind => network, retryable => true, message => <<"{httpc_failed,noproc}">>}},
        ?assertEqual([{Name, Stopped} || {Name, _} <- Calls], Outcomes),
        ?assertEqual(false, filelib:is_file(Path ++ ".part")),
        %% Retried as any other network error is.
        ?assertEqual(3, attempts())
    end}.

%% inets comes back from a restart without the profile `new/1' started for the client.
a_client_kept_across_a_restart_of_inets_looks_up_again_test_() ->
    {timeout, 60, fun() ->
        {ok, Listener} = gen_tcp:listen(0, [binary, {active, false}]),
        {ok, Port} = inet:port(Listener),
        Self = self(),
        spawn(fun() -> serve(Listener, Self) end),
        Client = internetdata:new(#{api_key => ?KEY, cache => false, retries => 0,
                                    base_url => "http://127.0.0.1:" ++ integer_to_list(Port)}),
        ok = application:stop(inets),
        {ok, _} = application:ensure_all_started(inets),
        try
            ?assertMatch({ok, #{ip := <<"45.83.91.1">>}}, internetdata:lookup(Client, <<"45.83.91.1">>)),
            ?assertEqual({ok, [{max_keep_alive_length, 0}]},
                         httpc:get_options([max_keep_alive_length], internetdata_httpc))
        after
            ok = internetdata_http:ensure_ready(),
            gen_tcp:close(Listener)
        end
    end}.

%% A client built by 2.10.0 and kept across a hot upgrade has no record of who started the profile.
a_client_kept_across_an_upgrade_and_a_restart_of_inets_looks_up_again_test_() ->
    {timeout, 60, fun() ->
        {ok, Listener} = gen_tcp:listen(0, [binary, {active, false}]),
        {ok, Port} = inet:port(Listener),
        Self = self(),
        spawn(fun() -> serve(Listener, Self) end),
        Client = internetdata:new(#{api_key => ?KEY, cache => false, retries => 0,
                                    base_url => "http://127.0.0.1:" ++ integer_to_list(Port)}),
        _ = [persistent_term:erase({internetdata_http, Key}) || Key <- [own_profile, their_profile]],
        %% A client built since the upgrade finds the profile running, and it is still the library's.
        _ = internetdata:new(#{cache => false}),
        ok = application:stop(inets),
        {ok, _} = application:ensure_all_started(inets),
        try
            ?assertMatch({ok, #{ip := <<"45.83.91.1">>}}, internetdata:lookup(Client, <<"45.83.91.1">>))
        after
            ok = internetdata_http:ensure_ready(),
            gen_tcp:close(Listener)
        end
    end}.

%% A profile the application started may hold its proxy, which a restart of inets drops: the client
%% does not start one without the proxy in the application's place.
a_profile_the_application_started_is_not_started_again_for_it_test_() ->
    {timeout, 60, fun() ->
        %% As in a node whose application started the profile before any client was built.
        ok = application:stop(inets),
        {ok, _} = application:ensure_all_started(inets),
        _ = [persistent_term:erase({internetdata_http, Key}) || Key <- [own_profile, their_profile]],
        {ok, _} = inets:start(httpc, [{profile, internetdata_httpc}]),
        Client = internetdata:new(#{api_key => ?KEY, base_url => "http://127.0.0.1:1", cache => false,
                                    retries => 0}),
        ok = application:stop(inets),
        {ok, _} = application:ensure_all_started(inets),
        try
            ?assertEqual({error, #{kind => network, retryable => true, message => <<"{httpc_failed,noproc}">>}},
                         internetdata:lookup(Client, <<"45.83.91.1">>)),
            ?assertEqual(undefined, whereis(httpc_internetdata_httpc))
        after
            ok = internetdata_http:ensure_ready()
        end
    end}.

%% The same whatever the application set, a proxy or not: one started afresh would lack it. A
%% client kept from a release that recorded nothing finds that out at its first request.
a_profile_the_application_set_up_is_not_started_again_without_its_settings_test_() ->
    [{lists:flatten(io_lib:format("~0p ~0p", [Set, Record])), {timeout, 60, fun() ->
        ok = application:stop(inets),
        {ok, _} = application:ensure_all_started(inets),
        Keys = [{internetdata_http, Key} || Key <- [own_profile, seen_profile, their_profile]],
        _ = [persistent_term:erase(Key) || Key <- Keys],
        {ok, _} = inets:start(httpc, [{profile, internetdata_httpc}]),
        ok = httpc:set_options([{max_keep_alive_length, 0} | Set], internetdata_httpc),
        Client = internetdata:new(#{api_key => ?KEY, base_url => "http://127.0.0.1:1", cache => false,
                                    retries => 0}),
        _ = Record =:= none andalso [persistent_term:erase(Key) || Key <- Keys],
        {error, _} = internetdata:lookup(Client, <<"45.83.91.1">>),
        ok = application:stop(inets),
        {ok, _} = application:ensure_all_started(inets),
        try
            ?assertEqual({error, #{kind => network, retryable => true, message => <<"{httpc_failed,noproc}">>}},
                         internetdata:lookup(Client, <<"45.83.91.1">>)),
            ?assertEqual(undefined, whereis(httpc_internetdata_httpc))
        after
            ok = internetdata_http:ensure_ready()
        end
    end}} || Set <- [[{socket_opts, [{recbuf, 65536}]}], [{ipfamily, inet6fb4}], [{keep_alive_timeout, 1000}],
                     [{max_sessions, 10}]],
             Record <- [kept, none]].

%% An application may also start the profile after a restart of inets, in place of the one this
%% library started. That one is its own, so the next restart is no reason to start another, which
%% would send the request without the application's proxy.
a_profile_the_application_took_over_is_not_started_again_without_its_proxy_test_() ->
    {timeout, 60, fun() ->
        {ok, Origin} = gen_tcp:listen(0, [binary, {active, false}]),
        {ok, OriginPort} = inet:port(Origin),
        {ok, Proxy} = gen_tcp:listen(0, [binary, {active, false}]),
        {ok, ProxyPort} = inet:port(Proxy),
        Self = self(),
        spawn(fun() -> serve(Proxy, Self) end),
        ok = application:stop(inets),
        {ok, _} = application:ensure_all_started(inets),
        _ = [persistent_term:erase({internetdata_http, Key})
             || Key <- [own_profile, seen_profile, their_profile]],
        %% The library starts the profile.
        Client = internetdata:new(#{api_key => ?KEY, cache => false, retries => 0,
                                    base_url => "http://127.0.0.1:" ++ integer_to_list(OriginPort)}),
        ok = application:stop(inets),
        {ok, _} = application:ensure_all_started(inets),
        {ok, _} = inets:start(httpc, [{profile, internetdata_httpc}]),
        ok = httpc:set_options([{proxy, {{"127.0.0.1", ProxyPort}, []}}], internetdata_httpc),
        try
            ?assertMatch({ok, _}, internetdata:lookup(Client, <<"45.83.91.1">>)),
            ok = application:stop(inets),
            {ok, _} = application:ensure_all_started(inets),
            ?assertEqual({error, #{kind => network, retryable => true, message => <<"{httpc_failed,noproc}">>}},
                         internetdata:lookup(Client, <<"45.83.91.1">>)),
            ?assertEqual(undefined, whereis(httpc_internetdata_httpc)),
            %% Nothing reached the origin but by the proxy.
            ?assertEqual({error, timeout}, gen_tcp:accept(Origin, 200))
        after
            _ = inets:stop(httpc, internetdata_httpc),
            ok = internetdata_http:ensure_ready(),
            gen_tcp:close(Origin),
            gen_tcp:close(Proxy)
        end
    end}.

%% Two callers at once: one finds the profile the other has only just started, and marks it as the
%% application's. Its next lookup must not settle that, or it replaces the other's record, and no
%% kept client works after a restart of inets.
a_lookup_on_a_profile_marked_mid_start_leaves_the_record_to_its_starter_test_() ->
    {timeout, 60, fun() ->
        {ok, Listener} = gen_tcp:listen(0, [binary, {active, false}]),
        {ok, Port} = inet:port(Listener),
        Self = self(),
        spawn(fun() -> serve(Listener, Self) end),
        Client = internetdata:new(#{api_key => ?KEY, cache => false, retries => 0,
                                    base_url => "http://127.0.0.1:" ++ integer_to_list(Port)}),
        Own = {internetdata_http, own_profile},
        Their = {internetdata_http, their_profile},
        _ = persistent_term:erase(Own),
        ok = persistent_term:put(Their, true),
        try
            ?assertMatch({ok, #{ip := <<"45.83.91.1">>}}, internetdata:lookup(Client, <<"45.83.91.1">>)),
            ?assertEqual(unset, persistent_term:get(Own, unset))
        after
            _ = persistent_term:erase(Their),
            ok = persistent_term:put(Own, whereis(httpc_profile_sup)),
            gen_tcp:close(Listener)
        end
    end}.

%% The first clients of a node, built at once: the library's own profile is never taken for the
%% application's, or nothing would start it again after a restart of inets.
first_clients_built_at_once_leave_the_profile_the_librarys_own_test_() ->
    {timeout, 60, fun() ->
        ok = internetdata_http:ensure_ready(),
        Test = self(),
        Keys = [{internetdata_http, Key} || Key <- [own_profile, seen_profile, their_profile]],
        Taken = [Round || Round <- lists:seq(1, 200),
                          begin
                              _ = inets:stop(httpc, internetdata_httpc),
                              _ = [persistent_term:erase(Key) || Key <- Keys],
                              [spawn(fun() -> _ = internetdata:new(#{cache => false}), Test ! built end)
                               || _ <- lists:seq(1, 16)],
                              [receive built -> ok after 30000 -> error(not_built) end
                               || _ <- lists:seq(1, 16)],
                              not is_pid(persistent_term:get(hd(Keys), unset))
                          end],
        ?assertEqual([], Taken)
    end}.

%% A client built by a release that recorded nothing for a profile the application had started,
%% kept across a hot upgrade: the profile's proxy says whose it is.
a_proxied_profile_with_no_record_is_not_started_again_test_() ->
    {timeout, 60, fun() ->
        with_proxy(fun(Proxy) ->
            Client = proxied_client(),
            ok = httpc:set_options([{proxy, Proxy}], internetdata_httpc),
            _ = [persistent_term:erase({internetdata_http, Key})
                 || Key <- [own_profile, seen_profile, their_profile]],
            Client
        end)
    end}.

%% 2.10.1 recorded `true' for a profile it had started, which the application may have given a proxy.
a_proxied_profile_recorded_by_2_10_1_is_not_started_again_test_() ->
    {timeout, 60, fun() ->
        with_proxy(fun(Proxy) ->
            Client = proxied_client(),
            ok = httpc:set_options([{proxy, Proxy}], internetdata_httpc),
            persistent_term:put({internetdata_http, own_profile}, true),
            Client
        end)
    end}.

%% A client of an origin that must only be reached by the proxy.
proxied_client() ->
    Origin = get(origin_port),
    internetdata:new(#{api_key => ?KEY, cache => false, retries => 0,
                       base_url => "http://127.0.0.1:" ++ integer_to_list(Origin)}).

%% `Setup' answers a client whose profile holds the proxy it is handed: it looks up through the
%% proxy, and after a restart of inets sends nothing rather than go without it.
with_proxy(Setup) ->
    {ok, Origin} = gen_tcp:listen(0, [binary, {active, false}]),
    {ok, OriginPort} = inet:port(Origin),
    {ok, Proxy} = gen_tcp:listen(0, [binary, {active, false}]),
    {ok, ProxyPort} = inet:port(Proxy),
    Self = self(),
    spawn(fun() -> serve(Proxy, Self) end),
    put(origin_port, OriginPort),
    ok = application:stop(inets),
    {ok, _} = application:ensure_all_started(inets),
    try
        Client = Setup({{"127.0.0.1", ProxyPort}, []}),
        ?assertMatch({ok, _}, internetdata:lookup(Client, <<"45.83.91.1">>)),
        ok = application:stop(inets),
        {ok, _} = application:ensure_all_started(inets),
        ?assertEqual({error, #{kind => network, retryable => true, message => <<"{httpc_failed,noproc}">>}},
                     internetdata:lookup(Client, <<"45.83.91.1">>)),
        ?assertEqual(undefined, whereis(httpc_internetdata_httpc)),
        %% Nothing reached the origin but by the proxy.
        ?assertEqual({error, timeout}, gen_tcp:accept(Origin, 200))
    after
        _ = inets:stop(httpc, internetdata_httpc),
        ok = internetdata_http:ensure_ready(),
        gen_tcp:close(Origin),
        gen_tcp:close(Proxy)
    end.

%% Building a client takes no lock, which callers would wait on for seconds.
many_clients_built_at_once_do_not_wait_on_each_other_test_() ->
    {timeout, 60, fun() ->
        _ = internetdata:new(#{cache => false}),
        Test = self(),
        Started = erlang:monotonic_time(millisecond),
        [spawn(fun() -> _ = internetdata:new(#{cache => false}), Test ! built end) || _ <- lists:seq(1, 1000)],
        [receive built -> ok after 30000 -> error(not_built) end || _ <- lists:seq(1, 1000)],
        ?assert(erlang:monotonic_time(millisecond) - Started < 3000)
    end}.

%% httpc's connection handler crashes on this `Retry-After' and answers the stack it crashed with,
%% whose top frame holds the arguments of the call that failed: after another crash, the request.
a_crash_in_httpc_is_named_without_its_stack_test_() ->
    {timeout, 60, fun() ->
        {ok, Listener} = gen_tcp:listen(0, [binary, {active, false}]),
        {ok, Port} = inet:port(Listener),
        spawn(fun() -> [refuse_badly(Listener) || _ <- [lookup, transfer]] end),
        Base = <<"http://127.0.0.1:", (integer_to_binary(Port))/binary>>,
        Client = internetdata:new(#{api_key => ?KEY, base_url => Base, cache => false, retries => 0}),
        Sink = #{acc => [], fold => fun(Chunk, Chunks) -> {ok, [Chunk | Chunks]} end},
        Named = {error, #{kind => network, retryable => true, message => <<"{httpc_failed,badarg}">>}},
        try
            ?assertEqual(Named, internetdata:lookup(Client, <<"45.83.91.1">>)),
            ?assertEqual(Named, internetdata_http:get_stream(Client, <<Base/binary, "/file">>, Sink, 0))
        after
            gen_tcp:close(Listener)
        end
    end}.

%% A process of inets dying under the call raises the same way.
a_call_whose_httpc_manager_dies_under_it_is_a_network_error_without_the_key_test_() ->
    {timeout, 60, fun() ->
        Client = internetdata:new(#{api_key => ?KEY, base_url => "http://127.0.0.1:1", cache => false,
                                    retries => 0}),
        Manager = whereis(httpc_internetdata_httpc),
        {Outcome, Text} = logging(fun() ->
            ok = sys:suspend(Manager),
            spawn(fun() -> await_request(Manager), exit(Manager, kill) end),
            try
                in_a_request_process(fun() -> internetdata:lookup(Client, <<"45.83.91.1">>) end)
            after
                ok = internetdata_http:ensure_ready()
            end
        end),
        assert_secrets_nowhere([Outcome, Text]),
        ?assertEqual({error, #{kind => network, retryable => true, message => <<"{httpc_failed,killed}">>}},
                     Outcome)
    end}.

%%% ------------------------------------------------------------------- helpers

init(Client) ->
    {ok, Client}.

handle_call(_Request, _From, Client) ->
    {reply, ok, Client}.

handle_cast(crash, _Client) ->
    error(crashed_on_purpose).

logged(Wait) ->
    receive
        {logged, _Level, Line} -> [Line, $\n | logged(Wait)]
    after Wait ->
        []
    end.

%% `Run', and everything logged while it ran and just after.
logging(Run) ->
    Handler = internetdata_key_log,
    ok = logger:add_handler(Handler, internetdata_log_handler, #{level => all, config => #{pid => self()}}),
    try
        Outcome = Run(),
        {Outcome, iolist_to_binary(logged(500))}
    after
        logger:remove_handler(Handler)
    end.

%% The answer of `Call' run in a `proc_lib' process, as a web server's request is.
in_a_request_process(Call) ->
    Test = self(),
    {Pid, Monitor} = proc_lib:spawn_opt(fun() -> Test ! {answered, self(), Call()} end, [monitor]),
    receive
        {answered, Pid, Answer} ->
            erlang:demonitor(Monitor, [flush]),
            Answer;
        {'DOWN', Monitor, process, Pid, Reason} ->
            {crashed, Reason}
    after 10000 ->
        error(no_answer)
    end.

%% `~p' breaks a long string over lines, as `"Bearer idk_" "..."', so quotes and whitespace go
%% before the search, which no secret here holds.
assert_secrets_nowhere(Terms) ->
    Text = iolist_to_binary([case Term of
                                 _ when is_binary(Term) -> Term;
                                 _ -> io_lib:format("~p", [Term])
                             end || Term <- Terms]),
    Squeezed = re:replace(Text, "[\"\\s]+", "", [global, {return, binary}]),
    [?assertEqual({Secret, nomatch}, {Secret, binary:match(Squeezed, Secret)})
     || Secret <- [?KEY, ?TOKEN, <<?SIGNATURE>>]].

attempts() ->
    receive
        attempt -> 1 + attempts()
    after 0 ->
        0
    end.

%% Wait until the call to httpc's suspended manager is in its mailbox.
await_request(Manager) ->
    {messages, Messages} = process_info(Manager, messages),
    case [Request || {'$gen_call', _, {request, Request}} <- Messages] of
        [] -> timer:sleep(5), await_request(Manager);
        _ -> ok
    end.

%% One request, answered. A test that fails before sending one closes the listener.
serve(Listener, Test) ->
    case gen_tcp:accept(Listener, 10000) of
        {ok, Socket} -> answer(Socket, Test, gen_tcp:recv(Socket, 0, 10000));
        {error, _} -> ok
    end.

answer(Socket, Test, {ok, Request}) ->
    Test ! {request, Request},
    Body = iolist_to_binary(json:encode(internetdata_stub:answer(<<"45.83.91.1">>))),
    ok = gen_tcp:send(Socket, ["HTTP/1.1 200 OK\r\ncontent-type: application/json\r\nconnection: close\r\n"
                               "content-length: ", integer_to_list(byte_size(Body)), "\r\n\r\n", Body]),
    gen_tcp:close(Socket);
answer(Socket, _Test, {error, _}) ->
    gen_tcp:close(Socket).

refuse_badly(Listener) ->
    {ok, Socket} = gen_tcp:accept(Listener, 10000),
    {ok, _} = gen_tcp:recv(Socket, 0, 10000),
    ok = gen_tcp:send(Socket, "HTTP/1.1 503 Service Unavailable\r\nretry-after: 1x\r\ncontent-length: 0\r\n"
                              "connection: close\r\n\r\n"),
    gen_tcp:close(Socket).
