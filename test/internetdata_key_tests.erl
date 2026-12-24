%% A program keeps its client as state, and a crash report prints a process's
%% state: the API key must not be in what it prints.
-module(internetdata_key_tests).

-behaviour(gen_server).

-include_lib("eunit/include/eunit.hrl").

-export([init/1, handle_call/3, handle_cast/2]).

-define(KEY, <<"idk_kept-out-of-logs-5f2c">>).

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
        Originals = [hot_load_changed(Module) || Module <- [internetdata, internetdata_http]],
        try
            ?assertMatch({ok, #{ip := <<"45.83.91.1">>}}, internetdata:lookup(Client, <<"45.83.91.1">>)),
            receive
                {request, Request} ->
                    ?assertNotEqual(nomatch, binary:match(Request, <<"Bearer ", ?KEY/binary>>))
            after 5000 ->
                ?assert(false)
            end
        after
            [restore(Original) || Original <- Originals],
            gen_tcp:close(Listener)
        end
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

%% Load a version of the module that differs from the one running, twice, so the
%% version the client was built by is gone.
hot_load_changed(Module) ->
    {Module, Beam, File} = code:get_object_code(Module),
    {ok, {Module, [{abstract_code, {raw_abstract_v1, Forms}}]}} = beam_lib:chunks(Beam, [abstract_code]),
    Added = {function, 1, added_by_an_upgrade, 0, [{clause, 1, [], [], [{atom, 1, ok}]}]},
    {ok, Module, Changed} = compile:forms([F || F <- Forms, element(1, F) =/= eof] ++ [Added],
                                          [debug_info, export_all, nowarn_export_all]),
    [begin
         code:purge(Module),
         {module, Module} = code:load_binary(Module, File, Changed)
     end || _ <- [1, 2]],
    {Module, Beam, File}.

restore({Module, Beam, File}) ->
    code:purge(Module),
    {module, Module} = code:load_binary(Module, File, Beam),
    code:purge(Module).
