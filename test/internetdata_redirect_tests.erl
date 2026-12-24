%% A download answers a redirect to the file. One with no link in it is the
%% server's fault, retried, and never a link handed back.
-module(internetdata_redirect_tests).

-include_lib("eunit/include/eunit.hrl").

a_redirect_with_no_location_is_a_retried_server_fault_test_() ->
    [{Name, fun() ->
        Stub = internetdata_stub:start(#{<<"/api/v2/database/download">> =>
                                             #{status => 302, headers => Headers, body => #{}}}),
        Client = internetdata:new(#{http => internetdata_stub:http(Stub), retries => 1, cache => false}),
        ?assertMatch({error, #{kind := server_error, retryable := true, status := 302}},
                     internetdata:database_download_url(Client, <<"bogon_ip_v1">>, csvgz)),
        ?assertEqual(2, internetdata_stub:calls(Stub)),
        internetdata_stub:stop(Stub)
     end} || {Name, Headers} <- [{"no Location", #{}}, {"an empty one", #{<<"location">> => <<>>}}]].
