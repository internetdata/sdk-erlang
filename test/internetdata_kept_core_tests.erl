%% A middleware core is built once and kept, so a release upgrade loads new versions of
%% the library's modules under it. A fun made in a module dies with the second such load
%% unless it names an exported function, and each request then raised `badfun'.
-module(internetdata_kept_core_tests).

-include_lib("eunit/include/eunit.hrl").

-define(IP, <<"45.83.91.1">>).

a_core_kept_across_two_hot_loads_still_judges_requests_test_() ->
    {timeout, 60, fun() ->
        Stub = internetdata_stub:start(#{?IP => #{body => internetdata_stub:answer(?IP)}}),
        Selectors = [{"the default selector", #{}},
                     {"xff", #{ip_selector => internetdata_selectors:xff(1)}},
                     {"header", #{ip_selector => internetdata_selectors:header(<<"X-Real-IP">>)}},
                     {"proxy_protocol", #{ip_selector => internetdata_selectors:proxy_protocol([?IP])}}],
        Cores = [begin
                     Client = internetdata:new(#{http => internetdata_stub:http(Stub), cache => false}),
                     {ok, Core} = internetdata_middleware:new(Options#{client => Client}),
                     {Name, Core}
                 end || {Name, Options} <- Selectors],
        Loaded = upgrade([internetdata, internetdata_http, internetdata_middleware, internetdata_selectors]),
        try
            [?assertMatch({Name, {ok, #{ip := ?IP, result := #{ip := ?IP}}}},
                          {Name, internetdata_middleware:evaluate(Core, view(?IP))})
             || {Name, Core} <- Cores],
            %% No address on the request: the default `on_warn' says so.
            [?assertMatch({Name, {ok, #{ip := undefined}}},
                          {Name, internetdata_middleware:evaluate(Core, view(undefined))})
             || {Name, Core} <- Cores]
        after
            [internetdata_upgrade:restore(Original) || Original <- Loaded],
            internetdata_stub:stop(Stub)
        end
    end}.

%% Every module changed, bar the one that only makes selectors, which a release leaves
%% as it is.
upgrade(Changed) ->
    [internetdata_upgrade:load_changed(Module) || Module <- Changed]
        ++ [internetdata_upgrade:load_unchanged(internetdata_selector_funs)
            || code:which(internetdata_selector_funs) =/= non_existing].

%% A request whose address is `Ip' however a selector reads it.
view(Ip) ->
    Headers = case Ip of
        undefined -> #{};
        _ -> #{<<"x-forwarded-for">> => Ip, <<"x-real-ip">> => Ip}
    end,
    #{header => fun(Name) -> maps:get(Name, Headers, undefined) end,
      framework_ip => fun() -> Ip end,
      proxy_address => fun() -> Ip end}.
