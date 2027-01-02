%% A download is checked against the SHA-256 the redirect carries: the shared
%% `downloadDigest' cases through both calls that transfer a file, over httpc and
%% a real socket.
-module(internetdata_checked_download_tests).

-include_lib("eunit/include/eunit.hrl").

-define(KEY, <<"idk_test-key">>).
-define(LINK_MARK, "signature=s3cret").

the_corpus_cases_to_a_path_test_() ->
    [{binary_to_list(maps:get(<<"name">>, Case)), {timeout, 30, fun() -> to_path(Case, #{}) end}}
     || Case <- cases()].

the_corpus_cases_to_bytes_test_() ->
    [{binary_to_list(maps:get(<<"name">>, Case)), {timeout, 30, fun() -> to_bytes(Case, #{}) end}}
     || Case <- cases()].

a_named_build_is_checked_the_same_way_test_() ->
    [{binary_to_list(maps:get(<<"name">>, Case)),
      {timeout, 30, fun() ->
           Options = #{build => <<"20261105.0t53s5">>},
           to_path(Case, Options),
           to_bytes(Case, Options)
       end}}
     || Case <- cases()].

the_link_alone_needs_no_digest_test_() ->
    [{binary_to_list(maps:get(<<"name">>, Case)),
      {timeout, 30, fun() ->
           with_origin(Case, fun(Client, Counts) ->
               ?assertMatch({ok, <<"http://127.0.0.1:", _/binary>>},
                            internetdata:database_download_url(Client, <<"dataset">>, csvgz)),
               ?assertEqual({1, 0}, Counts())
           end)
       end}}
     || Case <- cases()].

%% Each writes a file of its own beside the destination, so neither takes the other's.
downloads_to_one_path_at_once_all_end_with_a_whole_file_test_() ->
    {timeout, 60, fun() ->
        Case = named(<<"digest-matches">>),
        Body = maps:get(<<"body">>, Case),
        with_origin(Case, fun(Client, _Counts) ->
            Path = scratch(),
            Self = self(),
            Results = [begin
                           Pids = [spawn(fun() ->
                                       Self ! {self(), internetdata:database_download(Client, <<"dataset">>,
                                                                                      csvgz, Path)}
                                   end) || _ <- lists:seq(1, 8)],
                           [receive {Pid, Result} -> Result end || Pid <- Pids]
                       end || _ <- lists:seq(1, 10)],
            ?assertEqual([{ok, byte_size(Body)}], lists:usort(lists:append(Results))),
            ?assertEqual({ok, Body}, file:read_file(Path)),
            ?assertEqual([], partials(Path)),
            ok = file:delete(Path)
        end)
    end}.

a_caller_killed_in_the_middle_leaves_no_partial_file_test() ->
    Path = scratch(),
    ok = file:write_file(Path, <<"old">>),
    Self = self(),
    Http = fun(#{sink := _}) -> Self ! transferring, timer:sleep(infinity);
              (_Link) ->
                   {ok, #{status => 302, body => <<>>,
                          headers => [{<<"location">>, <<"https://storage.example/f">>},
                                      {<<"x-internetdata-sha256">>, binary:copy(<<"a">>, 64)}]}}
           end,
    Client = internetdata:new(#{api_key => ?KEY, http => Http, cache => false}),
    {Pid, Monitor} = spawn_monitor(fun() -> internetdata:database_download(Client, <<"dataset">>, csvgz, Path) end),
    receive transferring -> ok after 5000 -> erlang:error(no_transfer) end,
    ?assertMatch([_], partials(Path)),
    exit(Pid, kill),
    receive {'DOWN', Monitor, process, Pid, killed} -> ok end,
    ?assertEqual([], gone(Path, 500)),
    ?assertEqual({ok, <<"old">>}, file:read_file(Path)),
    ok = file:delete(Path).

a_destination_with_a_long_name_still_downloads_test_() ->
    {timeout, 30, fun() ->
        Case = named(<<"digest-matches">>),
        with_origin(Case, fun(Client, _Counts) ->
            Long = binary:copy(<<"n">>, 250),
            Path = <<(list_to_binary(os:getenv("TMPDIR", "/tmp")))/binary, "/", Long/binary>>,
            Got = internetdata:database_download(Client, <<"dataset">>, csvgz, Path),
            ?assertEqual({ok, byte_size(maps:get(<<"body">>, Case))}, Got),
            ?assertEqual({ok, maps:get(<<"body">>, Case)}, file:read_file(Path)),
            ok = file:delete(Path)
        end)
    end}.

a_transport_that_raises_leaves_no_partial_file_test() ->
    Path = scratch(),
    ok = file:write_file(Path, <<"old">>),
    Http = fun(#{sink := _}) -> erlang:error(boom);
              (_Link) ->
                   {ok, #{status => 302, body => <<>>,
                          headers => [{<<"location">>, <<"https://storage.example/f">>},
                                      {<<"x-internetdata-sha256">>, binary:copy(<<"a">>, 64)}]}}
           end,
    Client = internetdata:new(#{api_key => ?KEY, http => Http, cache => false}),
    ?assertError(boom, internetdata:database_download(Client, <<"dataset">>, csvgz, Path)),
    ?assertEqual({ok, <<"old">>}, file:read_file(Path)),
    ?assertEqual([], partials(Path)),
    ok = file:delete(Path).

%%% ------------------------------------------------------------------- helpers

to_path(#{<<"body">> := Body, <<"expect">> := Expect} = Case, Options) ->
    Old = maps:get(<<"old">>, corpus()),
    with_origin(Case, fun(Client, Counts) ->
        Path = scratch(),
        ok = file:write_file(Path, Old),
        Got = internetdata:database_download(Client, <<"dataset">>, csvgz, Path, Options),
        case Expect of
            #{<<"saved">> := true} ->
                ?assertEqual({ok, byte_size(Body)}, Got),
                ?assertEqual({ok, Body}, file:read_file(Path)),
                ?assertEqual({1, 1}, Counts());
            _ ->
                refused(Case, Got, Counts()),
                ?assertEqual({ok, Old}, file:read_file(Path))
        end,
        ?assertEqual([], partials(Path)),
        ok = file:delete(Path)
    end).

to_bytes(#{<<"body">> := Body, <<"expect">> := Expect} = Case, Options) ->
    with_origin(Case, fun(Client, Counts) ->
        Got = internetdata:database_download_bytes(Client, <<"dataset">>, csvgz, Options),
        case Expect of
            #{<<"saved">> := true} ->
                ?assertEqual({ok, Body}, Got),
                ?assertEqual({1, 1}, Counts());
            _ ->
                refused(Case, Got, Counts())
        end
    end).

%% The client retries twice: a mismatch is sent once, and an answer with no
%% readable digest asks for the link three times.
refused(#{<<"body">> := Body, <<"headers">> := Headers, <<"expect">> := Expect}, Got, Counts) ->
    ?assertMatch({error, _}, Got),
    {error, #{kind := Kind, retryable := Retryable, message := Message} = Error} = Got,
    ?assertEqual(maps:get(<<"kind">>, Expect), atom_to_binary(Kind)),
    ?assertEqual(maps:get(<<"retryable">>, Expect), Retryable),
    Transfers = maps:get(<<"transfers">>, Expect),
    case Kind of
        network ->
            ?assertEqual({1, Transfers}, Counts),
            [Expected] = maps:values(Headers),
            Arrived = binary:encode_hex(crypto:hash(sha256, Body), lowercase),
            [?assertNotEqual(nomatch, binary:match(Message, Digest)) || Digest <- [Expected, Arrived]];
        server_error ->
            ?assertEqual({3, Transfers}, Counts),
            ?assertEqual(maps:get(<<"status">>, Expect), maps:get(status, Error)),
            ?assertNotEqual(nomatch, binary:match(Message, <<"no SHA-256">>))
    end,
    [?assertEqual(nomatch, binary:match(Message, Secret))
     || Secret <- [<<?LINK_MARK>>, <<"127.0.0.1">>, ?KEY]].

%% `Run' is handed a client and a fun answering how many times the link and the file were asked for.
with_origin(#{<<"body">> := Body, <<"headers">> := Headers}, Run) ->
    {ok, Listen} = gen_tcp:listen(0, [binary, {active, false}, {ip, {127, 0, 0, 1}}, {backlog, 128}]),
    {ok, Port} = inet:port(Listen),
    Counter = counters:new(2, []),
    Redirect = ["HTTP/1.1 302 Found\r\nlocation: http://127.0.0.1:", integer_to_list(Port),
                "/file?" ?LINK_MARK "\r\n",
                [[Name, ": ", Value, "\r\n"] || {Name, Value} <- maps:to_list(Headers)],
                "content-length: 0\r\nconnection: close\r\n\r\n"],
    File = ["HTTP/1.1 200 OK\r\ncontent-length: ", integer_to_list(byte_size(Body)),
            "\r\nconnection: close\r\n\r\n", Body],
    Acceptor = spawn(fun() -> accept(Listen, Counter, Redirect, File) end),
    Client = internetdata:new(#{api_key => ?KEY, retries => 2, cache => false, timeout_ms => 5000,
                                base_url => "http://127.0.0.1:" ++ integer_to_list(Port)}),
    try
        Run(Client, fun() -> {counters:get(Counter, 1), counters:get(Counter, 2)} end)
    after
        exit(Acceptor, kill),
        gen_tcp:close(Listen)
    end.

accept(Listen, Counter, Redirect, File) ->
    case gen_tcp:accept(Listen) of
        {ok, Socket} ->
            Pid = spawn(fun() -> receive go -> serve(Socket, Counter, Redirect, File, <<>>) end end),
            ok = gen_tcp:controlling_process(Socket, Pid),
            Pid ! go,
            accept(Listen, Counter, Redirect, File);
        {error, closed} ->
            ok
    end.

serve(Socket, Counter, Redirect, File, Seen) ->
    case binary:match(Seen, <<"\r\n\r\n">>) of
        nomatch ->
            case gen_tcp:recv(Socket, 0, 5000) of
                {ok, Data} -> serve(Socket, Counter, Redirect, File, <<Seen/binary, Data/binary>>);
                {error, _} -> gen_tcp:close(Socket)
            end;
        _ ->
            case binary:match(Seen, <<"GET /file?">>) of
                {0, _} ->
                    counters:add(Counter, 2, 1),
                    ok = gen_tcp:send(Socket, File);
                _ ->
                    counters:add(Counter, 1, 1),
                    ok = gen_tcp:send(Socket, Redirect)
            end,
            gen_tcp:close(Socket)
    end.

corpus() ->
    {ok, Raw} = file:read_file("testdata/testdata.json"),
    maps:get(<<"downloadDigest">>, json:decode(Raw)).

cases() ->
    maps:get(<<"cases">>, corpus()).

named(Name) ->
    [Case] = [C || #{<<"name">> := N} = C <- cases(), N =:= Name],
    Case.

%% The partial files still there once the watcher has had its turn.
gone(Path, Tries) ->
    case partials(Path) of
        [_ | _] when Tries > 0 -> timer:sleep(10), gone(Path, Tries - 1);
        Left -> Left
    end.

partials(Path) ->
    filelib:wildcard(binary_to_list(Path) ++ "*.part").

scratch() ->
    Dir = list_to_binary(os:getenv("TMPDIR", "/tmp")),
    Unique = integer_to_binary(erlang:unique_integer([positive])),
    <<Dir/binary, "/internetdata-checked-", Unique/binary, ".csv.gz">>.
