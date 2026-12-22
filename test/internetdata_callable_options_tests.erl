%% A selector, a warning sink or an error sink that cannot be called raised `badfun' or `badarity'
%% in the request that reached it, so a core built with one failed every request.
%% It is refused when the core is built.
-module(internetdata_callable_options_tests).

-include_lib("eunit/include/eunit.hrl").

an_option_that_cannot_be_called_is_refused_when_the_core_is_built_test_() ->
    Wrong = [5, undefined, null, <<"selector">>, "selector", {mod, fun_name}, fun() -> <<"8.8.8.8">> end,
             fun(_View, _More) -> <<"8.8.8.8">> end],
    [{lists:flatten(io_lib:format("~s => ~0p", [Name, Value])), fun() ->
        ?assertMatch({error, {bad_option, Name, Value, _}},
                     internetdata_middleware:new(#{Name => Value}))
     end} || Name <- [ip_selector, on_warn, on_error], Value <- Wrong].

a_fun_of_one_argument_still_builds_test_() ->
    [{"ip_selector", fun() ->
        {ok, Core} = internetdata_middleware:new(#{ip_selector => fun(_View) -> <<"45.83.91.1">> end}),
        internetdata_middleware:close(Core)
     end},
     {"the built-in selectors", fun() ->
        [begin {ok, Core} = internetdata_middleware:new(#{ip_selector => Selector}),
               internetdata_middleware:close(Core)
         end || Selector <- [internetdata_selectors:framework_ip(), internetdata_selectors:xff(0),
                             internetdata_selectors:header(<<"cf-connecting-ip">>),
                             internetdata_selectors:proxy_protocol([<<"10.0.0.0/8">>])]]
     end},
     {"on_warn and on_error", fun() ->
        {ok, Core} = internetdata_middleware:new(#{on_warn => fun(_Message) -> ok end,
                                                   on_error => fun(_Message) -> ok end}),
        internetdata_middleware:close(Core)
     end}].
