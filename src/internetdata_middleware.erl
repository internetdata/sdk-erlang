%% @doc The framework-agnostic half of a web middleware: resolve a client
%% address, classify it, and decide whether the condition matched.
%%
%% An adapter - `internetdata_cowboy' is the one we publish - keeps only the
%% parts that are genuinely framework-shaped and shares everything here, so the
%% shared conformance corpus is asserted once for Erlang rather than once per
%% framework.
%%
%% Blocking is opt-in. Without a `block_condition' this only enriches: every
%% request carries a `lookup()' and what it means is the application's decision.
-module(internetdata_middleware).

-export([new/1, new/2, evaluate/2, blocking/1, close/1]).
-export([names_crawler/1, max_agents_per_address/0]).

-export_type([core/0, options/0, lookup/0]).

%% Defaults set for a request path rather than for a script: failing open
%% quickly beats holding a visitor while we try again.
-define(DEFAULT_TIMEOUT_MS, 2500).
-define(DEFAULT_RETRIES, 0).

%% Every option `new/1' reads, and so every key that does anything. Any other key
%% is warned of, naming the nearest of these, so a name added to the reads below
%% (`maps:get(Name, Options, ...)') is added here too, or its own users are warned
%% against it.
%% Longer than any address a proxy writes with its port, brackets and a zone included.
-define(MAX_PORTED_BYTES, 128).
-define(OPTIONS, [client, api_key, base_url, timeout_ms, retries, ip_selector, block_condition,
                  fail_closed, allow_bots, on_missing_field, on_warn, on_error]).

%% A key is named as a misspelling of the nearest option only at this similarity
%% (`string:jaro_similarity/2', 1.0 for the same name) or above: below it two names
%% share letters by chance, and `fail_open' is no `fail_closed'.
-define(SUGGEST_AT, 0.9).

%% A failed lookup is let through, so it is said: a spent quota, a refused key or a wrong
%% base URL, and a failure that passes by itself. Each fails request after request until
%% something changes, and saying so on each one would be an outage of its own, so each of
%% the three is said at most once a minute per middleware.
-define(LOG_MS, 60000).

%% The most crawler agents one address is looked up with while it is remembered:
%% its first agent's hour, whatever follows. At most `?AGENT_ADDRESSES' addresses
%% are remembered, least recently used first.
-define(MAX_AGENTS_PER_ADDRESS, 4).
%% The API reads an agent's first 1,024 bytes. A longer one can make the lookup's URL too
%% long to be served, so the lookup fails and the request passes a condition that should
%% have refused it.
-define(MAX_AGENT_BYTES, 1024).
-define(AGENTS_TTL_MS, 3600000).
-define(AGENT_ADDRESSES, 10000).

-type options() :: #{
    %% An existing client to use. Prefer this if you already hold one: two
    %% clients mean two caches, and a cache is per instance because two keys can
    %% be on different plans and entitled to different fields. A client passed
    %% in is NOT closed by close/1.
    client => internetdata:client(),
    api_key => binary() | string() | false | nil,
    base_url => binary() | string(),
    %% How long a lookup may hold the request, 2500 ms when left out or unset
    %% (`undefined', `null' or `nil'). Ignored when `client' is set.
    timeout_ms => pos_integer() | infinity | undefined | null | nil,
    %% Retry attempts for a transient failure, 0 when left out or unset. Ignored
    %% when `client' is set.
    retries => non_neg_integer() | undefined | null | nil,
    %% How the client address is decided. Defaults to the framework's own accessor.
    ip_selector => internetdata_selectors:selector(),
    %% What to block on. Leave it out to only enrich the request.
    block_condition => internetdata_condition:conditions(),
    %% Block when the lookup itself fails. Our outage should not become yours.
    %% Either way a failed lookup is logged by its kind, each at most once a minute:
    %% a refused key (`unauthorized', `forbidden'), a spent quota and a 404, which
    %% says the base URL is wrong, through `on_error', and a failure that passes by
    %% itself (`network', `server_error', `rate_limited') through `on_warn'. Any
    %% other `bad_request', which a visitor can cause, is not logged.
    fail_closed => boolean(),
    %% Send the request's own User-Agent with its lookup when it names a crawler,
    %% and never refuse a request whose answer's `user_agent' verdict is
    %% `verified', whatever the condition matches; the answer is still attached.
    %% Any other agent, an absent or an empty header sends none, since its verdict
    %% could only be `not_bot'. No more than the first 1,024 bytes of an agent are
    %% sent, all the API reads. One address is looked up with at most
    %% `max_agents_per_address()' crawler agents an hour: past those its lookup
    %% sends none, and a request passes as a crawler only where the answer's
    %% `bot' detail says `verified'. A lookup whose crawler's agent was not sent
    %% says so with `agent_withheld'. Off by default, so the cache holds one answer
    %% per address rather than one per agent.
    allow_bots => boolean(),
    on_missing_field => warn | error | ignore,
    %% Where warnings go. Defaults to logger:warning/1.
    on_warn => fun((binary()) -> any()),
    %% Where the error of a spent quota, a refused key or a wrong base URL goes, at
    %% most once a minute each, the last two on one clock. Defaults to
    %% logger:error/1.
    on_error => fun((binary()) -> any())
}.

%% What a middleware attached to the request, whether or not it succeeded.
-type lookup() :: #{
    %% Whether the condition matched. Always false when none was configured.
    blocked := boolean(),
    %% The address that was classified, as the selector resolved it, less the port and the
    %% brackets a proxy may have written around it.
    ip := binary() | undefined,
    %% The answer, or `undefined' when the lookup failed.
    result := internetdata_result:result() | undefined,
    %% Why the lookup failed, or `undefined' when it succeeded.
    error := internetdata_error:error() | undefined,
    %% `true' when `allow_bots' is on, the address is public and the request's
    %% User-Agent named a crawler, but the lookup went without it, whether or not
    %% it succeeded: the address was already past `max_agents_per_address()'
    %% crawler agents, or the crawler's name came after the 1,024 bytes an agent is
    %% cut to. Left out otherwise. Such an answer has no `user_agent' verdict, as on
    %% a plan that serves none, so check this before you read a missing one as your
    %% plan's.
    agent_withheld => true
}.

-opaque core() :: #{
    client := internetdata:client(),
    owns_client := boolean(),
    selector := internetdata_selectors:selector(),
    condition := internetdata_condition:conditions() | undefined,
    fail_closed := boolean(),
    allow_bots := boolean(),
    %% The crawler agents each address was looked up with, when `allow_bots' is on.
    agents := internetdata_cache:cache() | undefined,
    on_missing_field := warn | error | ignore,
    on_warn := fun((binary()) -> any()),
    warned := reference(),
    on_error := fun((binary()) -> any()),
    %% When a spent quota, a refused key and a passing failure were last logged, in
    %% milliseconds of `erlang:monotonic_time/1'.
    capped_log := atomics:atomics_ref(),
    refused_log := atomics:atomics_ref(),
    failed_log := atomics:atomics_ref()
}.

%% @doc Build a core, refusing a condition that constrains nothing and an
%% option no request could use: `{error, {bad_option, Name, Value, Message}}'.
%%
%% A key that is none of `options()' does nothing, so a misspelling such as
%% `block_conditon' or `allow_bot' would leave a VPN visitor unblocked or a crawler
%% blocked without a word. Each is warned of once, through `on_warn' as every
%% other warning is, naming the key and the nearest option; the core still builds,
%% so an application carrying a stray key keeps starting. A bound operator spelled
%% another way (`gtee', `GTE'), or a key that is none of them beside one (`eq' beside
%% `gte'), is warned of the same way, naming the nearest operator: the object is no
%% bound then, and blocks nothing.
-spec new(options()) -> {ok, core()} | {error, term()}.
new(Options) ->
    new(Options, []).

%% @doc `new/1' for an adapter that reads options of its own: `Known' names them
%% (`internetdata_cowboy' passes `[on_blocked, skip]'), so they are no strays to
%% warn of, and a misspelling of one is named with them as the nearest.
-spec new(options(), [atom()]) -> {ok, core()} | {error, term()}.
new(Options, _Known) when not is_map(Options) ->
    %% Without the value: a proplist holds the API key, which a `badmap' would print.
    {error, {bad_option, options, not_a_map, <<"options must be a map, such as #{api_key => Key}">>}};
new(Options0, Known) ->
    Options = unset_dropped(Options0),
    case bad_option(Options) of
        ok -> warn_no_key(Options0, build(Options, Known));
        {Name, Value, Message} -> {error, {bad_option, Name, Value, Message}}
    end.

%% Each of these used to build: an unknown `on_missing_field' warned, a
%% `fail_closed' that is no boolean failed open, and a condition that is no map, or
%% a selector or sink that is no fun, raised in the requests that reached it.
bad_option(Options) ->
    Checks = [{on_missing_field, warn, fun(V) -> lists:member(V, [warn, error, ignore]) end,
               <<"on_missing_field must be warn, error or ignore">>},
              {fail_closed, false, fun is_boolean/1, <<"fail_closed must be true or false">>},
              {allow_bots, false, fun is_boolean/1, <<"allow_bots must be true or false">>},
              {ip_selector, fun(_View) -> undefined end, fun(Selector) -> is_function(Selector, 1) end,
               <<"ip_selector must be a fun of one argument, the request's view">>},
              {on_warn, fun(_Message) -> ok end, fun(OnWarn) -> is_function(OnWarn, 1) end,
               <<"on_warn must be a fun of one argument, the warning">>},
              {on_error, fun(_Message) -> ok end, fun(OnError) -> is_function(OnError, 1) end,
               <<"on_error must be a fun of one argument, the error">>},
              {block_condition, undefined, fun condition_shaped/1,
               <<"block_condition must be a map of members, or a list of them">>},
              {block_condition, undefined, fun numeric_limits/1,
               <<"block_condition's bounds (gte, gt, lte, lt) must be numbers">>}],
    Bad = [{Name, V, Message} || {Name, Default, Valid, Message} <- Checks,
                                 V <- [maps:get(Name, Options, Default)], not Valid(V)],
    case Bad of
        [] -> ok;
        [First | _] -> First
    end.

condition_shaped(undefined) -> true;
condition_shaped(Condition) when is_map(Condition) -> true;
condition_shaped(Condition) when is_list(Condition) -> lists:all(fun is_map/1, Condition);
condition_shaped(_) -> false.

%% A condition of another shape is condition_shaped/1's to refuse.
numeric_limits(Condition) when is_map(Condition); is_list(Condition) ->
    internetdata_condition:bad_limit(Condition) =:= none;
numeric_limits(_) ->
    true.

build(Options, Known) ->
    Condition = maps:get(block_condition, Options, undefined),
    case internetdata_condition:validate(Condition) of
        {error, {constrains_nothing, []}} ->
            {error,
                {constrains_nothing, [],
                    <<"an empty list of conditions blocks nothing; leave block_condition out "
                        "to only enrich the request">>}};
        {error, {constrains_nothing, One}} ->
            {error,
                {constrains_nothing, One,
                    <<"a block condition that constrains nothing would block every request; "
                        "a member set to false or null is ignored, so state the positive "
                        "signals you act on">>}};
        ok ->
            case client(Options) of
                {error, _} = Error -> Error;
                {ok, Client, Owns} -> core(Options, Known, Condition, Client, Owns)
            end
    end.

core(Options, Known, Condition, Client, Owns) ->
    AllowBots = maps:get(allow_bots, Options, false),
    %% Named by module, as the default selector is, so a core kept across code upgrades
    %% keeps working.
    OnWarn = maps:get(on_warn, Options, fun logger:warning/1),
    unset_key(Options, Client, OnWarn),
    unknown_options(Options, ?OPTIONS ++ Known, OnWarn),
    unknown_operators(Condition, OnWarn),
    {ok, #{
        client => Client,
        owns_client => Owns,
        selector => maps:get(
            ip_selector, Options, internetdata_selectors:framework_ip()
        ),
        condition => Condition,
        fail_closed => maps:get(fail_closed, Options, false),
        allow_bots => AllowBots,
        agents => agents(AllowBots),
        on_missing_field => maps:get(on_missing_field, Options, warn),
        on_warn => OnWarn,
        warned => make_ref(),
        on_error => maps:get(on_error, Options, fun logger:error/1),
        capped_log => never_logged(),
        refused_log => never_logged(),
        failed_log => never_logged()
    }}.

%% Set a minute back, so the first failure is logged.
never_logged() ->
    Ref = atomics:new(1, [{signed, true}]),
    ok = atomics:put(Ref, 1, erlang:monotonic_time(millisecond) - ?LOG_MS),
    Ref.

%% @doc Whether a condition was configured at all.
-spec blocking(core()) -> boolean().
blocking(#{condition := undefined}) -> false;
blocking(_Core) -> true.

%% @doc Release the client this core built, and the agents it remembers. A
%% client PASSED IN stays open, because its owner is whoever passed it.
-spec close(core()) -> ok.
close(#{agents := Agents} = Core) ->
    ok = stop_agents(Agents),
    close_client(Core).

close_client(#{owns_client := true, client := Client}) -> internetdata:close(Client);
close_client(_Core) -> ok.

stop_agents(undefined) -> ok;
stop_agents(Agents) -> internetdata_cache:stop(Agents).

agents(true) ->
    {ok, Agents} = internetdata_cache:start_link(?AGENT_ADDRESSES, ?AGENTS_TTL_MS),
    Agents;
agents(false) ->
    undefined.

%% @doc The most crawler agents one address is looked up with an hour.
-spec max_agents_per_address() -> pos_integer().
max_agents_per_address() -> ?MAX_AGENTS_PER_ADDRESS.

%% @doc Whether a `User-Agent' names a crawler, the only kind of agent whose
%% verdict can be `verified' or `spoofed': its ASCII-lowercased form (`A' to `Z'
%% only, never a Unicode lowercase) contains one of the corpus's terms. It errs
%% toward a match, which costs a lookup.
-spec names_crawler(binary()) -> boolean().
names_crawler(Agent) ->
    Lower = << <<(ascii_lower(C))>> || <<C>> <= Agent >>,
    binary:match(Lower, crawler_pattern()) =/= nomatch.

ascii_lower(C) when C >= $A, C =< $Z -> C + 32;
ascii_lower(C) -> C.

%% The terms, compiled once: a constant that never changes is what
%% `persistent_term' is for.
crawler_pattern() ->
    Key = {?MODULE, crawler_pattern},
    case persistent_term:get(Key, undefined) of
        undefined ->
            Pattern = binary:compile_pattern(internetdata_crawlers:terms()),
            persistent_term:put(Key, Pattern),
            Pattern;
        Pattern ->
            Pattern
    end.

%% @doc Classify one request.
%%
%% A failed LOOKUP is not an error here: it lands on the `error' key and the
%% request is let through (`fail_closed' refuses it), with nothing attached. A spent quota's
%% `quota_exceeded' (the 429, or an answer carrying `cap_reached' true, which none does today),
%% a refused key, a wrong base URL (a 404), a network failure, a server fault and a rate
%% limit are logged by kind, each at most once a minute per core. What CAN fail is a
%% misconfiguration - a condition naming a member the plan does not serve, or `allow_bots'
%% sending an agent that is answered no verdict, with `on_missing_field' set to `error'.
-spec evaluate(core(), internetdata_selectors:view()) ->
    {ok, lookup()} | {error, {missing_members, [binary()], binary()}}.
evaluate(Core, View) ->
    case address(Core, View) of
        undefined ->
            warn(
                Core,
                <<"could not resolve a client address from this request; pass an ip_selector "
                    "that knows where yours comes from">>
            ),
            {ok, #{
                blocked => maps:get(fail_closed, Core),
                ip => undefined,
                result => undefined,
                error => #{
                    kind => bad_request,
                    message => <<"no client address on the request">>,
                    retryable => false
                }
            }};
        Ip ->
            classify(Core, Ip, claim(Core, Ip, View))
    end.

%% What the request's User-Agent comes to, with `allow_bots' on: `{agent, A}' to
%% send, `past' for a crawler's agent an address has no room left to send,
%% `cut_off' for one whose crawler's name the cut took, and `none' for no claim at
%% all (off, an absent or empty header, an agent naming no crawler). A `cut_off'
%% one is judged as `none' is, by the condition alone.
claim(#{allow_bots := true, agents := Agents}, Ip, View) ->
    case (maps:get(header, View))(<<"user-agent">>) of
        undefined ->
            none;
        Value ->
            claim_agent(Agents, Ip, internetdata_selectors:trim(Value))
    end;
claim(_Core, _Ip, _View) ->
    none.

claim_agent(_Agents, _Ip, <<>>) ->
    none;
claim_agent(Agents, Ip, Whole) ->
    Agent = cut(Whole),
    %% The whole agent is read only where the cut dropped some of it.
    Sendable = names_crawler(Agent),
    Named = Sendable orelse (byte_size(Agent) < byte_size(Whole) andalso names_crawler(Whole)),
    case Named andalso internetdata_bogon:public(Ip) of
        false ->
            none;
        %% A bogon is answered here and text that is no address by a refusal, so
        %% an agent of theirs earns no verdict and none is held for them.
        undefined ->
            none;
        Address when Sendable ->
            %% Held as a digest, so what an address costs the cache does not
            %% grow with the agents it sends, and under the address's one text,
            %% so a header's spellings of it, or zones, share one bound.
            case internetdata_cache:claim(Agents, Address, crypto:hash(sha256, Agent),
                                          ?MAX_AGENTS_PER_ADDRESS) of
                sent -> {agent, Agent};
                past -> past
            end;
        _Address ->
            cut_off
    end.

%% Cut between two characters: a UTF-8 continuation byte (10xxxxxx) never starts one, and
%% no character has more than three of them.
cut(Agent) when byte_size(Agent) =< ?MAX_AGENT_BYTES ->
    Agent;
cut(Agent) ->
    binary:part(Agent, 0, boundary(Agent, ?MAX_AGENT_BYTES, 3)).

boundary(Agent, At, Left) when Left > 0 ->
    case binary:at(Agent, At) band 16#C0 of
        16#80 -> boundary(Agent, At - 1, Left - 1);
        _ -> At
    end;
boundary(_Agent, At, 0) ->
    At.

address(Core, View) ->
    case internetdata_selectors:resolve(maps:get(selector, Core), View) of
        undefined -> undefined;
        Value -> empty_to_undefined(without_port(internetdata_selectors:trim(Value)))
    end.

empty_to_undefined(<<>>) -> undefined;
empty_to_undefined(Ip) -> Ip.

%% Some proxies write the address they saw with its port, `45.83.91.1:51234' or
%% `[2001:db8::1]:443', which is no address: its lookup failed and the request was let
%% through. Only these forms are cut, so a bare IPv6 address is read whole, and a longer
%% text is left alone unread, since a visitor writes these headers.
without_port(Value) when byte_size(Value) > ?MAX_PORTED_BYTES ->
    Value;
without_port(<<$[, Bracketed/binary>> = Value) ->
    case binary:split(Bracketed, <<"]">>) of
        [V6, After] ->
            case (After =:= <<>> orelse is_port_suffix(After)) andalso is_ipv6(V6) of
                true -> internetdata_bogon:unmapped(V6);
                false -> Value
            end;
        _ ->
            Value
    end;
without_port(Value) ->
    case binary:split(Value, <<":">>) of
        [V4, Port] ->
            case is_port_number(Port) andalso is_ipv4(V4) of
                true -> V4;
                false -> Value
            end;
        _ ->
            Value
    end.

is_port_suffix(<<$:, Port/binary>>) -> is_port_number(Port);
is_port_suffix(_) -> false.

is_port_number(Digits) ->
    byte_size(Digits) >= 1 andalso byte_size(Digits) =< 5
        andalso lists:all(fun(C) -> C >= $0 andalso C =< $9 end, binary_to_list(Digits)).

is_ipv4(Text) ->
    element(1, inet:parse_ipv4strict_address(binary_to_list(Text))) =:= ok.

is_ipv6(Text) ->
    element(1, inet:parse_ipv6strict_address(binary_to_list(internetdata_bogon:unzoned(Text)))) =:= ok.

classify(Core, Ip, Claim) ->
    maybe_warn_bogon(Core, Ip),
    maybe_warn_dead_cache(Core),
    Options = case Claim of
        {agent, Agent} -> #{user_agent => Agent};
        _ -> #{}
    end,
    case internetdata:lookup(maps:get(client, Core), Ip, Options) of
        {error, Error} ->
            report_failure(Core, Ip, Error),
            {ok, withheld(Claim, #{
                blocked => maps:get(fail_closed, Core),
                ip => Ip,
                result => undefined,
                error => Error
            })};
        {ok, Result} ->
            case report_verdict(Core, Claim, Result) of
                {error, _} = Error -> Error;
                ok -> decide(Core, Ip, Claim, Result)
            end
    end.

%% A failed lookup is one nobody sees fail: the request goes on without what the lookup was
%% for. So its kind and what became of the request are logged, and nothing else, since a
%% message, an address or a header could hold anything. A spent quota, a refused key and a
%% wrong base URL stay until someone acts, so they are errors, and the rest pass by
%% themselves. Any other `bad_request' is not logged, since a visitor can cause one. Of
%% everyone failing at once, one process wins the minute and logs.
report_failure(#{on_error := OnError, capped_log := Logged}, _Ip, #{kind := quota_exceeded}) ->
    _ = due(Logged) andalso
        OnError(<<"a lookup failed with quota_exceeded: this key's or this address's quota is spent, "
                  "so requests carry no lookup result until it resets or its overage cap is "
                  "raised (logged at most once a minute)">>),
    ok;
report_failure(#{on_error := OnError, refused_log := Logged} = Core, _Ip, #{kind := Kind})
  when Kind =:= unauthorized; Kind =:= forbidden ->
    _ = due(Logged) andalso
        OnError(<<"a lookup raised ", (atom_to_binary(Kind))/binary, ": the API refused this API key, "
                  "so requests are not being checked. This one was ", (outcome(Core))/binary,
                  ", with nothing attached. Set a key that works (logged at most once a minute).">>),
    ok;
%% The API answers no address with a 404, so one says the base URL is wrong and nobody is being
%% checked: an error, on the refused key's clock. Not for an address holding a zone, which is sent
%% with it: free text a visitor may write, whose path a gateway may answer 404.
report_failure(#{on_error := OnError, refused_log := Logged} = Core, Ip, #{kind := bad_request, status := 404}) ->
    _ = binary:match(Ip, <<"%">>) =:= nomatch andalso due(Logged) andalso
        OnError(<<"a lookup raised bad_request: the API answered 404, which it never does for an address, "
                  "so check the base URL. This request was ", (outcome(Core))/binary,
                  " without being checked (logged at most once a minute).">>),
    ok;
report_failure(#{on_warn := OnWarn, failed_log := Logged} = Core, _Ip, #{kind := Kind})
  when Kind =:= network; Kind =:= server_error; Kind =:= rate_limited ->
    _ = due(Logged) andalso
        OnWarn(<<"a lookup raised ", (atom_to_binary(Kind))/binary, ", so this request was ",
                 (outcome(Core))/binary, " without being checked (logged at most once a minute).">>),
    ok;
report_failure(_Core, _Ip, _Error) ->
    ok.

outcome(#{fail_closed := true}) -> <<"refused">>;
outcome(#{fail_closed := false}) -> <<"let through">>.

%% Whether a line's minute has passed, taking it if so.
due(Logged) ->
    Now = erlang:monotonic_time(millisecond),
    Last = atomics:get(Logged, 1),
    Now - Last >= ?LOG_MS andalso atomics:compare_exchange(Logged, 1, Last, Now) =:= ok.

decide(#{condition := undefined}, Ip, Claim, Result) ->
    {ok, withheld(Claim, #{blocked => false, ip => Ip, result => Result, error => undefined})};
decide(Core, Ip, Claim, Result) ->
    Condition = maps:get(condition, Core),
    case report_missing(Core, Claim, Condition, Result) of
        {error, _} = Error ->
            Error;
        ok ->
            Blocked = not verified(Claim, Result) andalso internetdata_condition:matches(Condition, Result),
            {ok, withheld(Claim, #{blocked => Blocked, ip => Ip, result => Result, error => undefined})}
    end.

%% An answer to a lookup sent without a crawler's agent has no verdict, just as on a
%% plan that serves none, so the lookup says which it was.
withheld(Claim, Lookup) when Claim =:= past; Claim =:= cut_off ->
    Lookup#{agent_withheld => true};
withheld(_Claim, Lookup) ->
    Lookup.

%% A crawler its operator vouches for, which `allow_bots' never refuses: by the
%% verdict on the agent sent, or, where an address was past its agents, by the
%% answer's own `bot' detail. A request with no claim never passes as one.
verified({agent, _}, #{user_agent := #{verdict := <<"verified">>}}) -> true;
verified(past, #{bot := #{verified := true}}) -> true;
verified(_Claim, _Result) -> false.

%% An agent was sent and a served answer carries no verdict: only a paid plan's answer
%% carries one, so nothing is let through. A bogon is answered locally, with none, and a
%% capped answer never gets here, since it is a failed lookup.
report_verdict(_Core, {agent, _}, #{user_agent := _}) ->
    ok;
report_verdict(_Core, {agent, _}, #{is_bogon := true}) ->
    ok;
report_verdict(Core, {agent, _}, _Result) ->
    report(Core, [<<"user_agent">>],
           <<"allow_bots sent the request's user agent, and the answer carries no user_agent verdict, "
             "so no crawler is let through: only a paid plan's answer carries one">>);
report_verdict(_Core, _Claim, _Result) ->
    ok.

report_missing(#{on_missing_field := ignore}, _Claim, _Condition, _Result) ->
    ok;
report_missing(Core, Claim, Condition, Result) ->
    case internetdata_condition:missing_members(Condition, Result) -- unsent(Core, Claim) of
        [] ->
            ok;
        Missing ->
            Message = iolist_to_binary([
                "block_condition names ",
                lists:join(", ", Missing),
                ", which your plan does not include, so those terms can never match. "
                "An absent member means \"not in your plan\", not \"checked, and no\"."
            ]),
            report(Core, Missing, Message)
    end.

%% With `allow_bots' on, a request that sent no agent has no verdict to lack,
%% whatever the plan serves. Off, a condition naming it can never match.
unsent(#{allow_bots := true}, {agent, _}) -> [];
unsent(#{allow_bots := true}, _Claim) -> [<<"user_agent">>];
unsent(_Core, _Claim) -> [].

%% What the plan does not serve, said as `on_missing_field' asks: an error, a
%% warning once, or nothing.
report(#{on_missing_field := ignore}, _Missing, _Message) ->
    ok;
report(#{on_missing_field := error}, Missing, Message) ->
    {error, {missing_members, Missing, Message}};
report(Core, _Missing, Message) ->
    warn(Core, Message).

%% Expected in local development. Anywhere else it means a proxy sits in front
%% and its own address is what reached us.
maybe_warn_bogon(Core, Ip) ->
    case internetdata_bogon:is_bogon(Ip) of
        false ->
            ok;
        true ->
            %% Once per core whatever the address, which a visitor can write, and named
            %% without its zone, which may be any text: it would go to the log.
            warn(Core, not_public, <<
                "resolved the client address as ",
                (internetdata_bogon:unzoned(Ip))/binary,
                ", which is not a public address. If this application runs behind a proxy or "
                "load balancer, pass an ip_selector that reads the address your edge forwards: "
                "the socket peer is the proxy's own."
            >>)
    end.

%% A cache whose process has exited answers every read as a miss, so each request
%% costs a lookup and nothing else says so: a core built in an application's
%% `start/2' links its cache to the application master, which ignores the exit.
maybe_warn_dead_cache(#{client := #{cache := #{pid := _} = Cache}} = Core) ->
    case internetdata_cache:alive(Cache) of
        true ->
            ok;
        false ->
            warn(Core, <<
                "the result cache has stopped, so every request now costs a lookup. Build the "
                "core again to restore it, in a process that outlives it"
            >>)
    end;
maybe_warn_dead_cache(_Core) ->
    ok.

%% A misconfiguration is the same on every request, so saying so once is a
%% warning and saying so a million times is an outage of its own.
%%
%% The seen-set is in `persistent_term' keyed by the core's own reference: this
%% module hands out a plain map with no process behind it, and a term written
%% once and then only read is exactly what persistent_term is for. An ets table
%% would need an owner to outlive every request, which a map cannot promise.
%%
%% A warning is once per text. One whose text holds what a visitor writes is once
%% per `Kind' instead, or each new value would add a line and a term.
warn(Core, Message) ->
    warn(Core, erlang:phash2(Message), Message).

warn(Core, Kind, Message) ->
    Key = {?MODULE, maps:get(warned, Core), Kind},
    case persistent_term:get(Key, false) of
        true ->
            ok;
        false ->
            persistent_term:put(Key, true),
            _ = (maps:get(on_warn, Core))(Message),
            ok
    end.

%% `false' is what `os:getenv/1' answers for a variable that is not set, so a core
%% built from one has no key: said once, here, because every lookup then goes out
%% without one. An empty or blank key is the same variable read from a file or a
%% shell's `${VAR}', and the client judges what is blank (it trims the key as it
%% takes it), so the core warns where the client it built holds none.
unset_key(#{client := _}, _Client, _OnWarn) ->
    ok;
unset_key(#{api_key := false}, _Client, OnWarn) ->
    _ = OnWarn(<<"api_key is false, which os:getenv/1 answers for an unset variable, so no API key "
                 "is set: create a free one at https://app.internetdata.io">>),
    ok;
unset_key(#{api_key := nil}, _Client, OnWarn) ->
    _ = OnWarn(<<"api_key is nil, which Elixir's System.get_env/1 answers for an unset variable, so "
                 "no API key is set: create a free one at https://app.internetdata.io">>),
    ok;
unset_key(#{api_key := null}, _Client, OnWarn) ->
    _ = OnWarn(<<"api_key is null, which is what an unset key in a JSON config decodes to, so no API "
                 "key is set: create a free one at https://app.internetdata.io">>),
    ok;
unset_key(#{api_key := Key}, #{api_key := undefined}, OnWarn) when Key =/= undefined ->
    _ = OnWarn(<<"api_key is empty or blank, which is what an unset variable interpolates to, so "
                 "no API key is set: create a free one at https://app.internetdata.io">>),
    ok;
unset_key(_Options, _Client, _OnWarn) ->
    ok.

%% One warning per key that names no option, in key order: it did nothing, and a
%% visitor got the page where `block_condition' would have refused them.
unknown_options(Options, Names, OnWarn) ->
    lists:foreach(
        fun(Key) ->
            case lists:member(Key, Names) of
                true -> ok;
                false -> _ = OnWarn(unknown_option(Key, Names)), ok
            end
        end,
        lists:sort(maps:keys(Options))
    ).

unknown_option(Key, Names) ->
    unicode:characters_to_binary(
        io_lib:format("unknown option ~tp, which does nothing. ~ts", [Key, hint(Key, Names, "options")])
    ).

hint(Key, Names, Noun) ->
    case nearest(Key, Names) of
        {atom, Name} ->
            io_lib:format("Option names are atoms: write ~ts.", [Name]);
        {near, Name} ->
            io_lib:format("Did you mean ~ts?", [Name]);
        none ->
            io_lib:format("The ~ts are ~ts.", [Noun, lists:join(", ", [atom_to_list(N) || N <- Names])])
    end.

%% A bound is an object whose keys are all operators. One with a key that is none,
%% beside an operator or a key spelled like one (`gtee', `GTE', `eq' beside `gte'),
%% reads as a nested condition on a number's members: it never matches, and blocks
%% nothing. Warned of at build, one line for each such key, in key order, naming the
%% nearest operator where there is one. An object with neither is a nested condition
%% on members, and says nothing.
unknown_operators(undefined, _OnWarn) ->
    ok;
unknown_operators(Condition, OnWarn) ->
    Operators = internetdata_condition:operators(),
    lists:foreach(fun({Path, Object}) -> stray_operators(Path, Object, Operators, OnWarn) end,
                  internetdata_condition:objects(Condition)).

stray_operators(Path, Object, Operators, OnWarn) ->
    Keys = lists:sort(maps:keys(Object)),
    case lists:any(fun(Key) -> operator_like(Key, Operators) end, Keys) of
        true ->
            lists:foreach(fun(Key) -> OnWarn(unknown_operator(Path, Key, Operators)) end,
                          [Key || Key <- Keys, not operator(Key, Operators)]);
        false ->
            ok
    end.

%% Spelled as an operator, as an atom, a binary or a string, which each reads as one.
operator(Key, Operators) ->
    lists:member(text(Key), [atom_to_list(Operator) || Operator <- Operators]).

%% An operator, or one spelled so near it that a typo is the likelier reading.
operator_like(Key, Operators) ->
    operator(Key, Operators) orelse
        case nearest(Key, Operators) of
            {near, _} -> true;
            _ -> false
        end.

unknown_operator(Path, Key, Operators) ->
    Spelled = case text(Key) of
        undefined -> io_lib:format("~tp", [Key]);
        Text -> Text
    end,
    unicode:characters_to_binary(
        io_lib:format("block_condition's ~ts.~ts is no bound operator, so the object holding it is "
                      "read as a nested condition, never as a bound, and its terms never match "
                      "a number. ~ts",
                      [Path, Spelled, hint(Key, Operators, "bound operators")])
    ).

%% The option `Key' is nearest, or none: the same text written as a binary or a
%% string, which names no option though its spelling is right, or the likeliest
%% misspelling at or above `?SUGGEST_AT'. Ties go to the first named.
nearest(Key, Names) ->
    case text(Key) of
        undefined ->
            none;
        Text ->
            case [N || N <- Names, atom_to_list(N) =:= Text, not is_atom(Key)] of
                [Same | _] ->
                    {atom, Same};
                [] ->
                    Lower = string:lowercase(Text),
                    Scored = [{string:jaro_similarity(Lower, atom_to_list(N)), N} || N <- Names],
                    {Score, Name} = lists:foldl(fun({S, _} = Next, {Best, _} = Kept) ->
                                                    case S > Best of true -> Next; false -> Kept end
                                                end, hd(Scored), tl(Scored)),
                    case Score >= ?SUGGEST_AT of
                        true -> {near, Name};
                        false -> none
                    end
            end
    end.

%% A key's spelling, where it has one.
text(Key) when is_atom(Key) ->
    atom_to_list(Key);
text(Key) when is_binary(Key) ->
    case unicode:characters_to_list(Key) of
        Text when is_list(Text) -> Text;
        _ -> undefined
    end;
text(Key) when is_list(Key) ->
    case io_lib:printable_unicode_list(Key) of
        true -> Key;
        false -> undefined
    end;
text(_Key) ->
    undefined.

%% The client the core uses: the one passed in, or one built here on the middleware's
%% own defaults. A `timeout_ms' or `retries' that is `undefined', `null' or `nil' is
%% left unset, as a config file or a missing key leaves it, so it reads as the default
%% and never as the client's own (30 s, two retries). A value that is no timeout or no
%% count is refused as every other option no request could use is, the client being the
%% judge of what one is.
client(#{client := Client}) ->
    {ok, Client, false};
client(Options) ->
    Base = #{
        timeout_ms => set(timeout_ms, Options, ?DEFAULT_TIMEOUT_MS),
        retries => set(retries, Options, ?DEFAULT_RETRIES)
    },
    %% `null' is a config file's unset key, which the client takes for a value.
    Carried = maps:filter(fun(Name, Value) -> {Name, Value} =/= {api_key, null} end,
                          maps:with([api_key, base_url], Options)),
    try internetdata:new(maps:merge(Base, Carried)) of
        Client ->
            {ok, Client, true}
    catch
        error:{badarg, {timeout_ms, Value}} ->
            {error, {bad_option, timeout_ms, Value,
                     <<"timeout_ms must be infinity or an integer of milliseconds from 1 to 4294967295">>}};
        error:{badarg, {retries, Value}} ->
            {error, {bad_option, retries, Value, <<"retries must be an integer of 0 or more">>}};
        %% The reason stands for the value: the URL may hold a password.
        error:{badarg, {base_url, not_text}} ->
            {error, {bad_option, base_url, not_text, <<"base_url must be a binary or a string">>}};
        error:{badarg, {base_url, at_sign_not_written_as_percent_40}} ->
            {error, {bad_option, base_url, at_sign_not_written_as_percent_40,
                     <<"base_url holds an @ past its host: write it as %40, and a password's /, ? and # "
                       "percent-encoded too">>}};
        error:{badarg, {base_url, unsendable_login}} ->
            {error, {bad_option, base_url, unsendable_login,
                     <<"base_url holds a user and password the default transport cannot send">>}};
        error:{badarg, {base_url, port_out_of_range}} ->
            {error, {bad_option, base_url, port_out_of_range, <<"base_url's port is past 65535">>}}
    end.

%% A `client' or a `base_url' that is `undefined', `null' or `nil' is left out as if
%% never written: each raised, at build or on every request. An unset `api_key' stays,
%% for `unset_key/3' to warn of.
unset_dropped(Options) ->
    maps:filter(fun(Name, Value) ->
                    not ((Name =:= client orelse Name =:= base_url)
                         andalso (Value =:= undefined orelse Value =:= null orelse Value =:= nil))
                end, Options).

%% A core built with no key and no client of the caller's looks addresses up as nobody, which
%% an unset variable reads the same as, so it is said once. `false', `nil', `null' and a blank
%% key have their own lines (`unset_key/3'). A `client' that was looked up and not found leaves
%% the core to build its own the same way, and says that instead.
warn_no_key(#{client := Unset} = Options, {ok, #{client := #{api_key := undefined}} = Core} = Built)
  when Unset =:= undefined; Unset =:= null; Unset =:= nil ->
    case maps:get(api_key, Options, undefined) of
        undefined ->
            _ = (maps:get(on_warn, Core))(<<"client is ", (atom_to_binary(Unset))/binary, ", so the middleware "
                                            "built its own with no API key: pass the client you built, or set "
                                            "api_key">>),
            Built;
        _Warned ->
            Built
    end;
warn_no_key(#{client := _}, Built) ->
    Built;
warn_no_key(Options, {ok, Core} = Built) ->
    case maps:get(api_key, Options, undefined) of
        undefined ->
            _ = (maps:get(on_warn, Core))(<<"no API key is set, so addresses are looked up on the small "
                                            "quota this server's own address has, with the basic fields "
                                            "alone. Pass api_key, or a client of your own: "
                                            "https://app.internetdata.io">>),
            Built;
        _Warned ->
            Built
    end;
warn_no_key(_Options, Built) ->
    Built.

%% An option's value, or its default when it is left out or unset.
set(Name, Options, Default) ->
    case maps:get(Name, Options, undefined) of
        Unset when Unset =:= undefined; Unset =:= null; Unset =:= nil -> Default;
        Value -> Value
    end.
