%% A capped answer ends with the UTC day, a plan change or a raised cap, so it is cached for a
%% minute at most rather than for the client's TTL, and each read of it is the call's
%% `quota_exceeded' error again.
-module(internetdata_cache_life_tests).

-include_lib("eunit/include/eunit.hrl").

flags() ->
    #{<<"45.83.91.1">> => #{},
      <<"45.83.91.2">> => #{<<"cap_reached">> => false},
      <<"45.83.91.3">> => #{<<"cap_reached">> => true}}.

cases() ->
    [{<<"45.83.91.1">>, 3600, 3600},
     {<<"45.83.91.2">>, 3600, 3600},
     {<<"45.83.91.3">>, 3600, 60},
     {<<"45.83.91.3">>, 5, 5},
     {<<"45.83.91.1">>, 5, 5}].

stub() ->
    Routes = maps:fold(fun(Ip, Flags, Acc) ->
                           Acc#{<<"/", Ip/binary>> => #{body => maps:merge(internetdata_stub:answer(Ip), Flags)}}
                       end, #{}, flags()),
    internetdata_stub:start(Routes).

each_looked_up_answer_is_cached_as_long_as_its_flags_allow_test() ->
    assert_lives(fun(Client, Ip) -> answered(internetdata:lookup(Client, Ip)) end).

each_batch_entry_is_cached_as_long_as_its_flags_allow_test() ->
    assert_lives(fun(Client, Ip) ->
        #{Ip := Answer} = internetdata:lookup_batch(Client, [Ip, <<"45.83.91.1">>]),
        answered(Answer)
    end).

%% A capped answer is the error, whole: the call raises it on the first read and on every one after.
answered({ok, _}) -> ok;
answered({error, #{kind := quota_exceeded, result := #{cap_reached := true}}}) -> ok.

a_capped_answer_is_still_cached_so_a_repeat_sends_nothing_and_raises_again_test() ->
    Stub = stub(),
    Client = internetdata:new(#{api_key => <<"k">>, http => internetdata_stub:http(Stub)}),
    {error, First} = internetdata:lookup(Client, <<"45.83.91.3">>),
    {error, Again} = internetdata:lookup(Client, <<"45.83.91.3">>),
    ?assertMatch(#{kind := quota_exceeded, retryable := false, status := 200,
                   result := #{cap_reached := true}}, Again),
    ?assertEqual(First, Again),
    ?assertEqual(1, internetdata_stub:calls(Stub)),
    internetdata:close(Client),
    internetdata_stub:stop(Stub).

assert_lives(Call) ->
    Stub = stub(),
    lists:foreach(
        fun({Ip, TtlS, WantS}) ->
            Client = internetdata:new(#{api_key => <<"k">>, http => internetdata_stub:http(Stub),
                                        cache => #{max => 100, ttl_ms => TtlS * 1000}}),
            Before = erlang:monotonic_time(millisecond),
            Call(Client, Ip),
            After = erlang:monotonic_time(millisecond),
            #{cache := #{entries := Entries}} = Client,
            [{Ip, _Result, ExpiresAt, _Seq}] = ets:lookup(Entries, Ip),
            Label = {Ip, TtlS},
            ?assertEqual({Label, true}, {Label, ExpiresAt >= Before + WantS * 1000}),
            ?assertEqual({Label, true}, {Label, ExpiresAt =< After + WantS * 1000}),
            internetdata:close(Client)
        end, cases()),
    internetdata_stub:stop(Stub).
