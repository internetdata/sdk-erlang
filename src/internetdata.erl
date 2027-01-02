%% @doc The official Erlang client for the InternetData API.
%%
%% Build a client once with {@link new/1}, pass the term around, and release it
%% with {@link close/1}. Every call answers `{ok, Term}' or `{error, Error}';
%% nothing here raises for a failure the API can report.
%%
%% <b>Absent is not false.</b> A lookup answer is a map whose plan-gated keys are
%% simply MISSING when your plan does not include them, which is a different
%% answer from the key being present and `false'. Use `maps:get(is_hosting,
%% Result, undefined)' or `maps:find(is_hosting, Result)' when the distinction
%% matters, and `maps:get(is_hosting, Result, false)' when it does not.
%%
%% Results are maps keyed by ATOMS for the fields the API documents, and by
%% BINARIES for anything the server names: the format keys under `schema',
%% `sample' and `size', the dataset column names inside a sample row, and an AS
%% answer's `whois'. See {@link internetdata_result} for why.
-module(internetdata).

-export([new/0, new/1, build/1, close/1]).
-export([is_bogon/1, is_bogon/2]).
-export([lookup/2, lookup/3, lookup_batch/2, lookup_batch/3, lookup_asn/2, lookup_asn/3,
         lookup_domain/2, lookup_domain/3]).
-export([my_ip/1, my_ip/2, my_entitlement/1, my_entitlement/2]).
-export([database_list/1, database_metadata/2, database_checksums/3,
         database_downloads/1, database_downloads/2, database_download_url/3,
         database_download_url/4, database_download/4, database_download/5,
         database_download_bytes/3, database_download_bytes/4]).
-export([database_formats/0, standings/0, license_types/0]).
-export([oauth_metadata/1, oauth_metadata/2, oauth_device_authorization/2,
         oauth_device_authorization/3, oauth_exchange_device_code/3, oauth_exchange_device_code/4,
         oauth_exchange_refresh_token/3, oauth_exchange_refresh_token/4, oauth_revoke/3, oauth_revoke/4,
         oauth_poll_device_token/3, oauth_poll_device_token/4]).
-export([oauth_authorization_url/4, oauth_authorization_url/5, oauth_exchange_authorization_code/5,
         oauth_exchange_authorization_code/6, oauth_create_pkce/0, oauth_pkce_challenge/1]).
-export([oauth_register/2, oauth_register/3]).

-export_type([client/0, options/0, address/0, lookup_options/0, call_options/0, batch_options/0,
              downloads_options/0,
              download_url_options/0, download_options/0, format/0]).
-export_type([oauth_options/0, device_authorization_options/0, authorization_url_options/0,
              register_options/0]).

-define(DEFAULT_BASE_URL, <<"https://api.internetdata.io">>).
-define(DEFAULT_CONCURRENCY, 8).
-define(DEFAULT_RETRIES, 2).
-define(DEFAULT_CACHE_MAX, 10000).
-define(DEFAULT_CACHE_TTL_MS, 3600000).
-define(DEFAULT_TIMEOUT_MS, 30000).
%% The longest `timeout_ms' the transport can wait on: httpc's timer and a
%% `receive ... after' both raise `timeout_value' past 2^32 - 1 ms (~49.7 days).
-define(MAX_TIMEOUT_MS, 4294967295).
-define(BATCH_TAG, '$internetdata_batch').
%% The most addresses POST /batch takes in one call; a larger batch is sent in
%% chunks of this size.
-define(BATCH_MAX, 1000).
%% The longest body POST /batch reads: a longer one is refused whole, with a 413.
-define(BATCH_MAX_BYTES, 524288).
%% What a lookup answer must be, whatever the plan: the members every plan
%% answers, and every other member typed wherever it is present.
-define(LOOKUP, {whole, lookup_shape()}).

-opaque client() :: #{
    %% Never holds a login: `login' does, as a fun, so that printing the client shows neither.
    base_url := binary(),
    login => fun(() -> binary()) | undefined,
    %% A fun, so that printing the client never shows the key.
    api_key := fun(() -> binary()) | undefined,
    cache := internetdata_cache:cache() | undefined,
    concurrency := pos_integer(),
    retries := non_neg_integer(),
    timeout_ms := pos_integer() | infinity,
    user_agent := binary(),
    http := internetdata_http:http_fun()
}.

-type options() :: #{
    api_key => binary() | string() | false | nil,
    base_url => binary() | string(),
    cache => #{max => pos_integer(), ttl_ms => pos_integer()} | false,
    concurrency => pos_integer(),
    retries => non_neg_integer(),
    timeout_ms => pos_integer() | infinity,
    http => internetdata_http:http_fun()
}.

%% An address as text, or as the tuple `inet' and Cowboy hand one over as.
-type address() :: binary() | string() | inet:ip_address().
%% `user_agent' is the `User-Agent' of the request you are deciding on; an empty
%% one is none.
-type lookup_options() :: #{retries => non_neg_integer(), timeout_ms => pos_integer() | infinity,
                            user_agent => binary() | string()}.
-type call_options() :: #{retries => non_neg_integer(), timeout_ms => pos_integer() | infinity}.
%% `user_agents' maps an address, written as it is in the list, to its agent.
-type batch_options() :: #{retries => non_neg_integer(), concurrency => pos_integer(),
                           timeout_ms => pos_integer() | infinity,
                           user_agents => #{address() => binary() | string()}}.
-type downloads_options() :: #{limit => pos_integer(), timeout_ms => pos_integer() | infinity}.
%% `build' names one build of a database, as a `database.updated' webhook gives
%% it; absent or empty, a download fetches the build that is live.
-type download_url_options() :: #{build => binary() | string(), timeout_ms => pos_integer() | infinity}.
-type download_options() :: #{build => binary() | string()}.
-type format() :: csvgz | mmdb.
%% The same set at runtime, because `format()' checks nothing once compiled.
-define(FORMATS, [csvgz, mmdb]).

-type oauth_options() :: #{timeout_ms => pos_integer() | infinity}.
-type device_authorization_options() :: #{scope => binary() | string(),
                                          resource => binary() | string(),
                                          timeout_ms => pos_integer() | infinity}.
-type authorization_url_options() :: #{scope => binary() | string(), state => binary() | string(),
                                       resource => binary() | string()}.
-type register_options() :: #{client_name => binary() | string(),
                              timeout_ms => pos_integer() | infinity}.

%% @doc Build a client against production, with the default options.
-spec new() -> client().
new() ->
    new(#{}).

%% @doc Build a client.
%%
%% `api_key' is your API key: create a free one in the console at
%% https://app.internetdata.io. A free key answers the basics on its organization's
%% quota, and past the quota each lookup is the `quota_exceeded' error until the
%% quota resets. A paid plan answers more. A batch needs a key on a paid
%% plan, and the database endpoints a key with the `db.download' scope. The
%% `oauth_*' functions never send the key. An empty or blank key is read as unset,
%% and so are `false', which is what `os:getenv/1' answers for a variable that is
%% not set, and `nil', Elixir's `System.get_env/1' answer for one. The key is
%% trimmed, so one read from a file with its newline works; one still holding a
%% control character raises `{badarg, {api_key, control_character}}', naming the
%% cause and not the key, and one that is no text raises `{badarg, {api_key,
%% not_text}}', without it. An `api_key' that is given and reads as unset logs one
%% warning through `logger'; leaving it out logs nothing. The client holds the key as a fun, so printing a client,
%% or the crash report of a process that keeps one as its state, never shows it.
%%
%% `base_url' defaults to `https://api.internetdata.io', where every call but the
%% `oauth_*' ones goes. Those go to the apex it sits under, `api.' dropped and
%% `api-<env>.' becoming `<env>.', and to any other base URL as given. A login in it
%% (`https://user:password@host') is sent as httpc sends one, as Basic auth (none at all
%% for a password holding a `:'), by a client with no API key: with one, every API
%% request carries the key and no login. It is left out of a printed client and of
%% {@link oauth_authorization_url/5}'s link, and it does not go to the apex. One the
%% default transport cannot send (holding a space, say) raises `{badarg, {base_url,
%% unsendable_login}}' here, without showing it; a transport of your own takes it. A port past
%% 65535 raises `{badarg, {base_url, port_out_of_range}}'.
%%
%% An `@' anywhere past the host, a path's included, raises `{badarg, {base_url,
%% at_sign_not_written_as_percent_40}}', with a transport of your own too: a password holding
%% a raw `/', `?' or `#' ends the host early, and the API key would go to what is left. So does
%% one in an `http' or `https' URL written without `//' (`http:user:password@host'), which
%% names no host. Write
%% such a password's characters, and a path's `@', percent-encoded (`%40' for `@').
%%
%% `timeout_ms' is milliseconds from 1 to 4294967295, or `infinity' for no bound,
%% `retries' an integer of 0 or more, `concurrency' an integer of 1 or more, and
%% `cache' `false' or a map whose `max' and `ttl_ms' are integers of 1 or more;
%% anything else raises `badarg' here rather than failing every call. `Options'
%% that are no map, a proplist say, raise `{badarg, {options, not_a_map}}',
%% which does not show them.
%%
%% The cache is per client and never shared, because two clients holding
%% different keys are on different plans and so entitled to different fields.
%% Unless `cache' is `false' this starts a process linked to the caller, which
%% ends when the caller does, so build clients somewhere long lived and `close/1'
%% them when you are done.
-spec new(options()) -> client().
new(Options) ->
    Client = build(Options),
    warn_unset_key(Options, Client),
    Client.

%% A key that was given and reads as none is a variable that never reached the
%% deploy, and the client would work on with the basic fields alone. Leaving the
%% option out is a choice, and says nothing.
warn_unset_key(#{api_key := _}, #{api_key := undefined}) ->
    logger:warning(<<"api_key is empty or unset, so no API key is sent and the answers hold the "
                     "basic fields alone">>);
warn_unset_key(_Options, _Client) ->
    ok.

%% @private
%% `new/1' without its warning, for the middleware core, which warns of an unset
%% key through its own `on_warn'.
-spec build(options()) -> client().
build(Options) when not is_map(Options) ->
    %% Without the value: a proplist holds the API key, which a `badmap' would print.
    erlang:error({badarg, {options, not_a_map}});
build(Options) ->
    TimeoutMs = maps:get(timeout_ms, Options, ?DEFAULT_TIMEOUT_MS),
    case valid_timeout(TimeoutMs) of
        true -> ok;
        false -> erlang:error({badarg, {timeout_ms, TimeoutMs}})
    end,
    Retries = maps:get(retries, Options, ?DEFAULT_RETRIES),
    case valid_retries(Retries) of
        true -> ok;
        false -> erlang:error({badarg, {retries, Retries}})
    end,
    Concurrency = maps:get(concurrency, Options, ?DEFAULT_CONCURRENCY),
    case is_integer(Concurrency) andalso Concurrency >= 1 of
        true -> ok;
        false -> erlang:error({badarg, {concurrency, Concurrency}})
    end,
    CacheOptions = maps:get(cache, Options, #{}),
    check_cache(CacheOptions),
    Key = api_key(Options),
    {BaseUrl, Login} = base_url(Options),
    case maps:is_key(http, Options) of
        false -> internetdata_http:ensure_ready();
        true -> ok
    end,
    #{
        base_url => BaseUrl,
        login => Login,
        api_key => Key,
        cache => cache(CacheOptions),
        concurrency => Concurrency,
        retries => Retries,
        timeout_ms => TimeoutMs,
        user_agent => user_agent(),
        http => maps:get(http, Options, internetdata_http:httpc_fun())
    }.

%% @doc Release the client's cache. Safe to call on a client that has none.
-spec close(client()) -> ok.
close(#{cache := undefined}) ->
    ok;
close(#{cache := Cache}) ->
    internetdata_cache:stop(Cache).

%% @doc Whether an address is private, loopback, link-local, documentation,
%% multicast or otherwise not routable, including the IPv6 equivalents and the
%% 6to4 and Teredo ranges.
%%
%% These are the addresses {@link lookup/2} answers locally, so they cost no
%% request and no quota. Usable without a client.
-spec is_bogon(binary() | string()) -> boolean().
is_bogon(Ip) ->
    internetdata_bogon:is_bogon(Ip).

%% @doc {@link is_bogon/1}, reachable from a client you already hold.
-spec is_bogon(client(), binary() | string()) -> boolean().
is_bogon(_Client, Ip) ->
    internetdata_bogon:is_bogon(Ip).

-spec lookup(client(), address()) ->
    {ok, internetdata_result:result()} | {error, internetdata_error:error()}.
lookup(Client, Ip) ->
    lookup(Client, Ip, #{}).

%% @doc What every database says about one address.
%%
%% `Ip' is text, or a tuple as `inet:peername/1' and Cowboy's `peer' give it. A
%% bogon is answered locally and never reaches the network. Everything else is
%% served, then cached for this client alone. Text that is no IP address is a
%% `bad_request' with nothing sent, and its message names {@link lookup_asn/2}
%% and {@link lookup_domain/2}, which look an AS and a domain up, and never
%% holds the text.
%%
%% `Options' overrides the client's `retries' and `timeout_ms' for this call
%% alone. `timeout_ms' bounds each attempt, so a retried call can take longer in
%% total.
%%
%% An IPv6 address is cached and sent in its canonical text (RFC 5952), so its
%% spellings (`2A00:1450:0:0:0:0:0:1', `2a00:1450::1') are one entry and one
%% request; an IPv4-mapped address is the IPv4 address it carries. A zone
%% (`fe80::1%eth0') is no part of the address: a zoned bogon is answered locally,
%% and any other zoned address is sent as passed.
%%
%% `user_agent' in `Options' sends the `User-Agent' of the request you are
%% deciding on. On a paid plan that includes it the answer then
%% carries `user_agent': the agent it names, its kind, and whether this address
%% bears it out (`verdict' is `verified', `spoofed', `unverifiable' or
%% `not_bot'). An empty agent is none, and one past 1024 characters is sent
%% whole, since the API cuts it there and answers. The answer is cached apart
%% from the address's plain answer and from another agent's. A bogon is still
%% answered locally, with no `user_agent'.
%%
%% <b>A spent quota is an error.</b> A lookup past a spent quota is refused with a
%% 429, here
%% `{error, #{kind := quota_exceeded}}', never retried: it lasts until the quota
%% resets. An answer whose `cap_reached' is true (none is today)
%% is `{error, #{kind := quota_exceeded, retryable := false, status := 200,
%% result := Result}}' too, so an application never runs on without the fields it
%% was built on: `result' holds that answer, and matching on the error is the one
%% way to carry on. A cached capped answer is that error again, for at most a
%% minute.
-spec lookup(client(), address(), lookup_options()) ->
    {ok, internetdata_result:result()} | {error, internetdata_error:error()}.
lookup(Client, Ip, Options) ->
    checked(Options, fun() ->
        %% Judged, cached and sent as the address it carries.
        Addr = carried(address(Ip)),
        case {is_address(Addr), internetdata_bogon:is_bogon(Addr)} of
            {false, _} -> not_an_address();
            {true, true} -> {ok, internetdata_result:bogon(Addr)};
            {true, false} -> capped(served(Client, Addr, agent(Options), Options))
        end
    end).

-spec lookup_asn(client(), 0..4294967295) ->
    {ok, internetdata_result:asn_result()} | {error, internetdata_error:error()}.
lookup_asn(Client, Asn) ->
    lookup_asn(Client, Asn, #{}).

%% @doc What InternetData knows about one autonomous system: its registration on
%% every plan, and on a paid plan that includes them its ASN Whois record, the
%% prefixes it announces, its rank, Tier 1 flag, upstreams, peers and
%% downstreams, and the domains it hosts.
%%
%% `Asn' is the AS number, sent as given; one the API cannot read is a
%% `bad_request'. Never cached. `Options' is {@link lookup/3}'s, and so is its
%% rule for a capped answer: `{error, #{kind := quota_exceeded, result := Result}}'.
-spec lookup_asn(client(), 0..4294967295, call_options()) ->
    {ok, internetdata_result:asn_result()} | {error, internetdata_error:error()}.
lookup_asn(Client, Asn, Options) ->
    checked(Options, fun() ->
        Path = <<"/asn/", (integer_to_binary(Asn))/binary>>,
        Retries = maps:get(retries, Options, maps:get(retries, Client)),
        case internetdata_http:get_json(bound(Client, Options), Path, [], Retries, {whole, asn_shape()}) of
            {ok, Body} -> capped({ok, internetdata_result:asn(Body)});
            {error, Error} -> {error, Error}
        end
    end).

-spec lookup_domain(client(), binary() | string()) ->
    {ok, internetdata_result:domain_result()} | {error, internetdata_error:error()}.
lookup_domain(Client, Domain) ->
    lookup_domain(Client, Domain, #{}).

%% @doc What InternetData knows about one domain: whether it is registered and
%% which record types it has on every plan, and on a paid plan that includes them
%% the records, the network announcing each address, the other domains on its first
%% IPv4 address, its organization's IP ranges and the domains they are listed under,
%% whether it is disposable, what its home page says and links to, and the domains
%% whose home page redirects or links to it.
%%
%% `Domain' is sent as given, and the API normalizes it; one it cannot read is a
%% `bad_request'. Never cached. `Options' is {@link lookup/3}'s, and so is its
%% rule for a capped answer: `{error, #{kind := quota_exceeded, result := Result}}'.
-spec lookup_domain(client(), binary() | string(), call_options()) ->
    {ok, internetdata_result:domain_result()} | {error, internetdata_error:error()}.
lookup_domain(Client, Domain, Options) ->
    checked(Options, fun() ->
        Path = <<"/domain/", (internetdata_http:escape(bin(Domain)))/binary>>,
        Retries = maps:get(retries, Options, maps:get(retries, Client)),
        case internetdata_http:get_json(bound(Client, Options), Path, [], Retries, {whole, domain_shape()}) of
            {ok, Body} -> capped({ok, internetdata_result:domain(Body)});
            {error, Error} -> {error, Error}
        end
    end).

-spec my_ip(client()) ->
    {ok, internetdata_result:result()} | {error, internetdata_error:error()}.
my_ip(Client) ->
    my_ip(Client, #{}).

%% @doc What every database says about the address this client is calling from.
%%
%% The same answer {@link lookup/2} would give for that address, counted the same
%% against your quota. The address is the one our edge observed, so a call
%% made through a proxy or a VPN reports the exit it left through - usually the
%% point of asking.
%%
%% Deliberately NOT cached. The cache is keyed by address, and which address this
%% is IS the question: a machine that moves between networks would otherwise be
%% told where it used to be. `user_agent' in `Options' is sent as {@link lookup/3}
%% sends it, and a capped answer is its `quota_exceeded' error as there.
-spec my_ip(client(), lookup_options()) ->
    {ok, internetdata_result:result()} | {error, internetdata_error:error()}.
my_ip(Client, Options) ->
    checked(Options, fun() ->
        Retries = maps:get(retries, Options, maps:get(retries, Client)),
        Query = agent_query(agent(Options)),
        case internetdata_http:get_json(bound(Client, Options), <<"/myip">>, Query, Retries, ?LOOKUP) of
            {ok, Body} -> capped({ok, internetdata_result:from_wire(Body)});
            {error, Error} -> {error, Error}
        end
    end).

-spec my_entitlement(client()) ->
    {ok, internetdata_result:entitlement()} | {error, internetdata_error:error()}.
my_entitlement(Client) ->
    my_entitlement(Client, #{}).

%% @doc What this client's key is entitled to, and how much of it has been used.
%%
%% Named for what it answers rather than `me', which sits one letter from
%% {@link my_ip/1} and means something quite different: one is which address you
%% are calling FROM, the other is what the key you are calling WITH may spend.
%%
%% It needs an API key: without one the call is an `unauthorized' error.
%%
%% Usage counts against the organization's quota, from `window_start' to
%% `window_end', and it is the same number a lookup is gated on. `hard_limit' is
%% where answers stop (on the free plan, the quota); `null' means never, the
%% normal state of a paid plan with no overage cap, which is not the same as zero.
%%
%% Deliberately NOT cached: the whole point is what has been spent, and a cached
%% answer is a wrong one within seconds of the next request.
-spec my_entitlement(client(), call_options()) ->
    {ok, internetdata_result:entitlement()} | {error, internetdata_error:error()}.
my_entitlement(Client, Options) ->
    checked(Options, fun() ->
        Retries = maps:get(retries, Options, maps:get(retries, Client)),
        Shape = {whole, entitlement_shape()},
        case internetdata_http:get_json(bound(Client, Options), <<"/api/v1/entitlement">>, [], Retries,
                                        Shape) of
            {ok, Body} -> {ok, internetdata_result:entitlement(Body)};
            {error, Error} -> {error, Error}
        end
    end).

-spec lookup_batch(client(), [address()]) ->
    #{binary() => {ok, internetdata_result:result()} | {error, internetdata_error:error()}}.
lookup_batch(Client, Ips) ->
    lookup_batch(Client, Ips, #{}).

%% @doc Look many addresses up in as few requests as possible.
%%
%% Bogons are answered locally and cached answers are reused; everything else
%% goes to the batch endpoint in chunks of up to 1000 addresses and 512 KB of
%% body, so an over-long line never fails the others, with at most
%% `concurrency' chunks in flight. Keyed by address rather than positional, so
%% duplicates in the input collapse to a single entry and the caller never has
%% to line two lists up. An address that fails carries its `{error, Error}' as
%% its value, so one bad entry cannot lose the rest of the answers: the API
%% reports a per-entry failure with the status the single lookup would have
%% answered, and a chunk that fails as a whole marks every address in it. The
%% batch endpoint needs a paid plan: a free-plan key's request of two or more is
%% a `bad_request' (HTTP 402). A request of one address is answered as its lookup
%% would be. An address the quota did not cover is a `quota_exceeded' error, a 429
%% the API puts in the batch's `errors', never retried.
%% Erlang maps have no insertion order, so the result is a set of keys rather
%% than a sequence. An address given as a tuple is keyed by its text.
%%
%% `concurrency', `retries' and `timeout_ms' are overridable here, per call, so
%% one large batch does not need a second client built to widen it. There is no
%% cap on how many addresses one call takes; chunking them is this function's job.
%%
%% `user_agents' maps an address, written as it is in `Ips', to the `User-Agent'
%% to send with it, as {@link lookup/3}'s `user_agent' per address. A chunk
%% sends them only when one of its addresses has one, keyed by the address as
%% sent, so an IPv4-mapped address's agent is keyed by the IPv4 address it
%% carries, and any other IPv6 address's by its canonical text. An address with
%% none, or an empty one, is sent with none. Spellings of one address are one address
%% and take one agent, the one given under its canonical text where there is one: look
%% each agent up on its own with {@link lookup/3} to judge several from one address.
%%
%% An address whose answer has `cap_reached' true (none does today), fresh or from the cache, is
%% `{error, #{kind := quota_exceeded, result := Result}}' as {@link lookup/3}
%% answers it, and the other addresses are answered as usual.
-spec lookup_batch(client(), [address()], batch_options()) ->
    #{binary() => {ok, internetdata_result:result()} | {error, internetdata_error:error()}}.
lookup_batch(Client, Ips, Options) ->
    Asked = lists:uniq([address(Ip) || Ip <- Ips]),
    %% An address is sent as the address it carries, once however many of its
    %% spellings were asked, and answered under each one asked.
    Unique = lists:uniq([carried(Ip) || Ip <- Asked]),
    case {maps:get(concurrency, Options, maps:get(concurrency, Client)), check_options(Options)} of
        %% A timeout no attempt can meet, or retries that are no count, fail every
        %% address the same way, before any request.
        {_, {error, Error}} ->
            maps:from_list([{Ip, {error, Error}} || Ip <- Asked]);
        {Concurrency, ok} when is_integer(Concurrency), Concurrency >= 1 ->
            Answers = batch(Client, Unique, agents(Options), Options, Concurrency),
            maps:from_list([{Ip, capped(maps:get(carried(Ip), Answers))} || Ip <- Asked]);
        %% A dispatcher that may run nothing waits for ever, so this is the
        %% caller's mistake to hear about at once.
        {Refused, ok} ->
            Message = iolist_to_binary(io_lib:format("concurrency must be at least 1, not ~p", [Refused])),
            Error = #{kind => bad_request, retryable => false, message => Message},
            maps:from_list([{Ip, {error, Error}} || Ip <- Asked])
    end.

%% @doc Every format a database file is published in: the values `format()' takes,
%% for checking one that came from a flag or a config file.
-spec database_formats() -> [format()].
database_formats() ->
    ?FORMATS.

%% @doc Every `standing' the pinned spec publishes for a family in
%% {@link database_list/1}. A value added later still reads through as a binary.
-spec standings() -> [binary()].
standings() ->
    [<<"licensed">>, <<"expired">>, <<"unlicensed">>].

%% @doc Every `license_type' the pinned spec publishes when it is not `null'.
-spec license_types() -> [binary()].
license_types() ->
    [<<"evaluation">>, <<"standard">>, <<"redistribute">>].

%% @doc Every dataset FAMILY your organization may see, and where each one
%% stands.
%%
%% The whole published catalog, not only what you license: `standing' says
%% whether a family is yours today (`&lt;&lt;"licensed"&gt;&gt;'), was
%% (`&lt;&lt;"expired"&gt;&gt;'), or has never been bought
%% (`&lt;&lt;"unlicensed"&gt;&gt;'). An `open' family is free under CC BY-SA 4.0,
%% and every organization holds a `standard' license to it from the start, which
%% `standing' and `license_type' report like any other.
%%
%% A license covers a family (`base'), while a download names one of its
%% versions, so the IDs the other calls take come from a family's `versions'
%% rather than from the family itself.
-spec database_list(client()) -> {ok, [map()]} | {error, internetdata_error:error()}.
database_list(Client) ->
    case get_json(Client, <<"/api/v2/database/list">>, [], {<<"databases">>, {list, database()}}) of
        {ok, Databases} -> {ok, internetdata_result:databases(Databases)};
        {error, Error} -> {error, Error}
    end.

%% @doc What is inside one dataset: column schema and sample rows per format, the
%% row count, the byte size of each artifact, and the day it was built.
%%
%% Answered from the top level of the response rather than from an envelope, and
%% cheap enough to poll: `updated' and `entries' say whether today's build is
%% worth fetching without moving any of it. `size' is what to check a transfer
%% against before starting one - the catalog spans five orders of magnitude.
-spec database_metadata(client(), binary() | string()) ->
    {ok, map()} | {error, internetdata_error:error()}.
database_metadata(Client, Id) ->
    case get_json(Client, <<"/api/v2/database/metadata">>, [{<<"id">>, bin(Id)}], {whole, metadata()}) of
        {ok, Body} -> {ok, internetdata_result:metadata(Body)};
        {error, Error} -> {error, Error}
    end.

%% @doc Every digest published for one dataset file, always of the build your
%% license gets now. A download checks the file it fetches by itself, against the
%% digest sent with its link.
%%
%% The whole set, not one algorithm: which digests a dataset publishes is the
%% API's choice rather than ours, and they arrive nested under `checksums'.
-spec database_checksums(client(), binary() | string(), format()) ->
    {ok, map()} | {error, internetdata_error:error()}.
database_checksums(Client, Id, Format) ->
    case format_name(Format) of
        {ok, Name} ->
            Query = [{<<"id">>, bin(Id)}, {<<"format">>, Name}],
            case get_json(Client, <<"/api/v2/database/checksum">>, Query, {whole, checksum()}) of
                {ok, Answer} -> {ok, internetdata_result:checksums(maps:get(<<"checksums">>, Answer))};
                {error, Error} -> {error, Error}
            end;
        {error, Error} ->
            {error, Error}
    end.

-spec database_downloads(client()) -> {ok, [map()]} | {error, internetdata_error:error()}.
database_downloads(Client) ->
    database_downloads(Client, #{}).

%% @doc Your organization's recent download attempts, newest first.
%%
%% Refusals are listed too: a denial is what answers "it stopped working", and
%% its absence answers nothing. `limit' defaults to 50 and the API clamps it
%% to 200. `timeout_ms' bounds each attempt of this call alone, so a retried
%% call can take longer in total.
-spec database_downloads(client(), downloads_options()) ->
    {ok, [map()]} | {error, internetdata_error:error()}.
database_downloads(Client, Options) ->
    case maps:find(limit, Options) of
        error ->
            downloads(Client, Options, []);
        {ok, Limit} when is_integer(Limit), Limit >= 1 ->
            downloads(Client, Options, [{<<"limit">>, integer_to_binary(Limit)}]);
        {ok, Limit} ->
            refused(io_lib:format("limit must be an integer of 1 or more, not ~p", [Limit]))
    end.

downloads(Client, Options, Query) ->
    Path = <<"/api/v2/database/downloads">>,
    case check_timeout(Options) of
        ok ->
            case get_json(bound(Client, Options), Path, Query, {<<"downloads">>, {list, download()}}) of
                {ok, Downloads} -> {ok, internetdata_result:downloads(Downloads)};
                {error, Error} -> {error, Error}
            end;
        {error, Error} ->
            {error, Error}
    end.

%% @doc The time-limited URL for one dataset file.
%%
%% The API answers a 302 straight to object storage and this reads the `Location'
%% without following it, so what comes back is a link that carries NO credential
%% of yours and can be handed to whatever does the transfer. The link only has to
%% be valid when a transfer starts, so one already running isn't cut off when it
%% lapses.
-spec database_download_url(client(), binary() | string(), format()) ->
    {ok, binary()} | {error, internetdata_error:error()}.
database_download_url(Client, Id, Format) ->
    database_download_url(Client, Id, Format, #{}).

%% @doc {@link database_download_url/3} for the build `build' in `Options' names,
%% as a `database.updated' webhook gives it (`<<"20261105.0t53s5">>'), so the file
%% is the one whose `sha256' the webhook carries. Absent or empty, the build that
%% is live. A build is kept 7 days; past that the call answers `bad_request' with
%% the message `<<"BUILD_GONE">>'. `timeout_ms' bounds each attempt of this call
%% alone.
-spec database_download_url(client(), binary() | string(), format(), download_url_options()) ->
    {ok, binary()} | {error, internetdata_error:error()}.
database_download_url(Client, Id, Format, Options) ->
    download_link(Client, Id, Format, Options, fun internetdata_http:get_redirect/4).

%% The download endpoint's redirect, read by `Read': the link alone, or the link
%% and the digest of the file it names.
download_link(Client, Id, Format, Options, Read) ->
    case {format_name(Format), build_query(Options), check_timeout(Options)} of
        {{ok, Name}, {ok, Build}, ok} ->
            Query = [{<<"id">>, bin(Id)}, {<<"format">>, Name} | Build],
            Read(bound(Client, Options), <<"/api/v2/database/download">>, Query, maps:get(retries, Client));
        {{error, Error}, _, _} ->
            {error, Error};
        {_, {error, Error}, _} ->
            {error, Error};
        {_, _, {error, Error}} ->
            {error, Error}
    end.

%% @doc Download one dataset file to `Path', and answer how many bytes landed.
%%
%% The transfer is streamed, so nothing beyond a single chunk is ever held in
%% memory whatever the dataset weighs. The bytes are checked against the SHA-256
%% the API sends with the link, and go to a neighboring `.part' file of a name of
%% its own, which replaces `Path' only once they match. A transfer that fails, or
%% whose bytes do not match, leaves the file already at `Path' as it was and no
%% `.part' behind; only a VM stopped in the middle of one can leave its `.part'. A mismatch is a `network' error, `retryable', and the file is
%% not fetched again by itself. An answer with no readable digest is a
%% `server_error' with status 302, and nothing is downloaded.
%%
%% The client's `timeout_ms' bounds the wait between chunks here rather than the
%% whole transfer, because a deadline that suits a listing is the wrong one for a
%% gigabyte while a stalled transfer is stalled at any size.
-spec database_download(client(), binary() | string(), format(), binary() | string()) ->
    {ok, non_neg_integer()} | {error, internetdata_error:error()}.
database_download(Client, Id, Format, Path) ->
    database_download(Client, Id, Format, Path, #{}).

%% @doc {@link database_download/4} for the build `build' in `Options' names, as
%% {@link database_download_url/4} takes it. A transfer takes no `timeout_ms'.
-spec database_download(client(), binary() | string(), format(), binary() | string(),
                        download_options()) ->
    {ok, non_neg_integer()} | {error, internetdata_error:error()}.
database_download(Client, Id, Format, Path, Options) ->
    case check_transfer_options(Options) of
        ok ->
            Dest = bin(Path),
            Partial = partial(Dest),
            Watcher = watch(Partial),
            try
                case file:open(Partial, [write, exclusive, binary, raw]) of
                    {ok, Fd} -> to_file(Client, Id, Format, Options, Dest, Partial, Fd);
                    {error, Reason} -> {error, io_error(Partial, Reason)}
                end
            after
                Watcher ! done
            end;
        {error, Error} ->
            {error, Error}
    end.

%% @doc Download one dataset file and hand back its bytes.
%%
%% This holds the ENTIRE file in memory, and the published catalog runs from a
%% few hundred bytes to several gigabytes, so reach for it at the small end and
%% use {@link database_download/4} for anything you have not checked
%% {@link database_metadata/2} for first. It transfers over exactly the same
%% streamed path, so the bytes are the ones {@link database_download/4} would
%% have written, checked against the file's SHA-256 as it checks them: bytes that
%% do not match are an error and are not returned.
-spec database_download_bytes(client(), binary() | string(), format()) ->
    {ok, binary()} | {error, internetdata_error:error()}.
database_download_bytes(Client, Id, Format) ->
    database_download_bytes(Client, Id, Format, #{}).

%% @doc {@link database_download_bytes/3} for the build `build' in `Options'
%% names, as {@link database_download_url/4} takes it. A transfer takes no
%% `timeout_ms'.
-spec database_download_bytes(client(), binary() | string(), format(), download_options()) ->
    {ok, binary()} | {error, internetdata_error:error()}.
database_download_bytes(Client, Id, Format, Options) ->
    Sink = #{fold => fun(Chunk, Chunks) -> {ok, [Chunk | Chunks]} end, acc => []},
    case check_transfer_options(Options) of
        ok ->
            case transfer(Client, Id, Format, Options, Sink) of
                {ok, #{acc := Chunks}} -> {ok, iolist_to_binary(lists:reverse(Chunks))};
                {error, Error} -> {error, Error}
            end;
        {error, Error} ->
            {error, Error}
    end.

-spec oauth_metadata(client()) ->
    {ok, internetdata_oauth:metadata()} | {error, internetdata_error:error()}.
oauth_metadata(Client) ->
    oauth_metadata(Client, #{}).

%% @doc The authorization server's discovery document.
%%
%% Every `oauth_*' call sends NO credential, whatever the client was built with.
%% `timeout_ms' in `Options'
%% bounds each attempt of this call alone.
-spec oauth_metadata(client(), oauth_options()) ->
    {ok, internetdata_oauth:metadata()} | {error, internetdata_error:error()}.
oauth_metadata(Client, Options) ->
    case check_timeout(Options) of
        ok -> internetdata_oauth:metadata(Client, Options);
        {error, Error} -> {error, Error}
    end.

-spec oauth_device_authorization(client(), binary() | string()) ->
    {ok, internetdata_oauth:device_authorization()} | {error, internetdata_error:error()}.
oauth_device_authorization(Client, ClientId) ->
    oauth_device_authorization(Client, ClientId, #{}).

%% @doc Start a device sign-in: show the person `user_code' and
%% `verification_uri', then call {@link oauth_poll_device_token/3}.
%%
%% Only a client InternetData registered, such as its CLI, can use the device
%% flow. Any other app uses the authorization code flow
%% ({@link oauth_authorization_url/4}), and its client ID is the https URL of a
%% client metadata document it serves, or the ID that {@link oauth_register/2}
%% returns. `scope' is one space-delimited string, sent as given; the server grants
%% what the client may ask for and silently drops the rest.
-spec oauth_device_authorization(client(), binary() | string(), device_authorization_options()) ->
    {ok, internetdata_oauth:device_authorization()} | {error, internetdata_error:error()}.
oauth_device_authorization(Client, ClientId, Options) ->
    Extra = [{atom_to_binary(Name), bin(Value)} || Name <- [scope, resource],
                                                   {ok, Value} <- [maps:find(Name, Options)]],
    case check_timeout(Options) of
        ok -> internetdata_oauth:device_authorization(Client, bin(ClientId), Extra, Options);
        {error, Error} -> {error, Error}
    end.

-spec oauth_exchange_device_code(client(), binary() | string(), binary() | string()) ->
    {ok, internetdata_oauth:token_response()} | {error, internetdata_error:error()}.
oauth_exchange_device_code(Client, ClientId, DeviceCode) ->
    oauth_exchange_device_code(Client, ClientId, DeviceCode, #{}).

%% @doc Exchange a device code for tokens, once. Until the person approves, this
%% answers `{error, #{error_code := <<"authorization_pending">>}}';
%% {@link oauth_poll_device_token/3} is the loop that waits for them.
%%
%% Never retried: the server spends the code when it answers, so a retry after a
%% lost success could only fail and lose the tokens. The answer carries
%% `apikey_id' and `apikey' when the person picked a key.
-spec oauth_exchange_device_code(client(), binary() | string(), binary() | string(), oauth_options()) ->
    {ok, internetdata_oauth:token_response()} | {error, internetdata_error:error()}.
oauth_exchange_device_code(Client, ClientId, DeviceCode, Options) ->
    case check_timeout(Options) of
        ok -> internetdata_oauth:exchange_device_code(Client, bin(ClientId), bin(DeviceCode), Options);
        {error, Error} -> {error, Error}
    end.

-spec oauth_exchange_refresh_token(client(), binary() | string(), binary() | string()) ->
    {ok, internetdata_oauth:token_response()} | {error, internetdata_error:error()}.
oauth_exchange_refresh_token(Client, ClientId, RefreshToken) ->
    oauth_exchange_refresh_token(Client, ClientId, RefreshToken, #{}).

%% @doc Exchange a refresh token for a new pair. The token presented is spent, so
%% keep the `refresh_token' this answers. Never retried; the answer may name the
%% key in `apikey_id' but never carries `apikey'.
-spec oauth_exchange_refresh_token(client(), binary() | string(), binary() | string(),
                                   oauth_options()) ->
    {ok, internetdata_oauth:token_response()} | {error, internetdata_error:error()}.
oauth_exchange_refresh_token(Client, ClientId, RefreshToken, Options) ->
    case check_timeout(Options) of
        ok -> internetdata_oauth:exchange_refresh_token(Client, bin(ClientId), bin(RefreshToken), Options);
        {error, Error} -> {error, Error}
    end.

-spec oauth_revoke(client(), binary() | string(), binary() | string()) ->
    ok | {error, internetdata_error:error()}.
oauth_revoke(Client, ClientId, Token) ->
    oauth_revoke(Client, ClientId, Token, #{}).

%% @doc Revoke an access or a refresh token. A refresh token ends the whole grant
%% and every token it issued, which is how a machine signs out.
-spec oauth_revoke(client(), binary() | string(), binary() | string(), oauth_options()) ->
    ok | {error, internetdata_error:error()}.
oauth_revoke(Client, ClientId, Token, Options) ->
    case check_timeout(Options) of
        ok -> internetdata_oauth:revoke(Client, bin(ClientId), bin(Token), Options);
        {error, Error} -> {error, Error}
    end.

-spec oauth_poll_device_token(client(), binary() | string(), internetdata_oauth:device_authorization()) ->
    {ok, internetdata_oauth:token_response()} | {error, internetdata_error:error()}.
oauth_poll_device_token(Client, ClientId, Device) ->
    oauth_poll_device_token(Client, ClientId, Device, #{}).

%% @doc Wait for the person to approve a device sign-in, and answer its tokens.
%%
%% Waits the device's `interval' seconds before EVERY exchange, the first
%% included, and five seconds longer for good each time the server answers
%% `slow_down'. A refusal answers `error_code' `<<"access_denied">>'; an expired
%% code `<<"expired_token">>', with no `status' when the device's `expires_in'
%% ran out here first. Any other failure, a timeout or an outage included, ends
%% the wait unchanged; calling again with the same device is safe until it expires.
%%
%% It blocks the calling process until one of those outcomes. There is no
%% cancellation handle, so run it in a process you can kill. `timeout_ms' bounds
%% each exchange, never the whole wait.
-spec oauth_poll_device_token(client(), binary() | string(), internetdata_oauth:device_authorization(),
                              oauth_options()) ->
    {ok, internetdata_oauth:token_response()} | {error, internetdata_error:error()}.
oauth_poll_device_token(Client, ClientId, Device, Options) ->
    case check_timeout(Options) of
        ok -> internetdata_oauth:poll_device_token(Client, bin(ClientId), Device, Options);
        {error, Error} -> {error, Error}
    end.

-spec oauth_authorization_url(client(), binary() | string(), binary() | string(), binary() | string()) ->
    {ok, binary()} | {error, internetdata_error:error()}.
oauth_authorization_url(Client, ClientId, RedirectUri, CodeChallenge) ->
    oauth_authorization_url(Client, ClientId, RedirectUri, CodeChallenge, #{}).

%% @doc The URL to open in the person's browser for the authorization code flow,
%% from the `challenge' of {@link oauth_create_pkce/0}. Makes no request.
%%
%% Once they decide, the server redirects to `RedirectUri' with a `code' for
%% {@link oauth_exchange_authorization_code/5} and the `state' given here, or with
%% an `error'. `scope', `state' and `resource' are left out when not given or
%% empty. Every value is percent-encoded over UTF-8, leaving only
%% `A-Z a-z 0-9 - . _ ~' literal; an empty required value, or one with no UTF-8
%% form, answers `bad_request'. The client ID can also be the https URL of a
%% client metadata document the app serves.
-spec oauth_authorization_url(client(), binary() | string(), binary() | string(), binary() | string(),
                              authorization_url_options()) ->
    {ok, binary()} | {error, internetdata_error:error()}.
oauth_authorization_url(Client, ClientId, RedirectUri, CodeChallenge, Options) ->
    Required = [{<<"client_id">>, ClientId}, {<<"redirect_uri">>, RedirectUri},
                {<<"code_challenge">>, CodeChallenge}],
    Optional = [{atom_to_binary(Name), Value} || Name <- [scope, state, resource],
                                                 {ok, Value} <- [maps:find(Name, Options)]],
    internetdata_oauth:authorization_url(Client, Required, Optional).

-spec oauth_exchange_authorization_code(client(), binary() | string(), binary() | string(),
                                        binary() | string(), binary() | string()) ->
    {ok, internetdata_oauth:token_response()} | {error, internetdata_error:error()}.
oauth_exchange_authorization_code(Client, ClientId, Code, CodeVerifier, RedirectUri) ->
    oauth_exchange_authorization_code(Client, ClientId, Code, CodeVerifier, RedirectUri, #{}).

%% @doc Exchange the `code' a sign-in's redirect brought back for tokens, once.
%% `CodeVerifier' is the `verifier' whose challenge went into the authorization
%% URL, and `RedirectUri' that URL's, exactly.
%%
%% Never retried: the server spends the code on first read, before it checks the
%% verifier, so a retry could only be refused.
-spec oauth_exchange_authorization_code(client(), binary() | string(), binary() | string(),
                                        binary() | string(), binary() | string(), oauth_options()) ->
    {ok, internetdata_oauth:token_response()} | {error, internetdata_error:error()}.
oauth_exchange_authorization_code(Client, ClientId, Code, CodeVerifier, RedirectUri, Options) ->
    case check_timeout(Options) of
        ok -> internetdata_oauth:exchange_authorization_code(Client, bin(ClientId), bin(Code),
                                                             bin(CodeVerifier), bin(RedirectUri), Options);
        {error, Error} -> {error, Error}
    end.

-spec oauth_register(client(), [binary() | string()]) ->
    {ok, internetdata_oauth:client_registration()} | {error, internetdata_error:error()}.
oauth_register(Client, RedirectUris) ->
    oauth_register(Client, RedirectUris, #{}).

%% @doc Register a client for the authorization code flow, for an app that cannot
%% serve a Client ID Metadata Document, and get its `client_id' for
%% {@link oauth_authorization_url/5} and {@link oauth_exchange_authorization_code/6}.
%%
%% Each redirect URI must be https on a public host name, or http on a loopback
%% address, which then matches on any port; the server refuses any other with
%% `#{error_code := <<"invalid_redirect_uri">>}'. `client_name' is shown to the
%% person as the client's own claim. Nothing is kept until a person approves the
%% client, so registering again costs nothing, and this is retried like a read.
%% No URI at all, or an empty one, is `bad_request' with nothing sent.
-spec oauth_register(client(), [binary() | string()], register_options()) ->
    {ok, internetdata_oauth:client_registration()} | {error, internetdata_error:error()}.
oauth_register(Client, RedirectUris, Options) ->
    case check_timeout(Options) of
        ok -> internetdata_oauth:register(Client, RedirectUris, maps:get(client_name, Options, undefined),
                                          Options);
        {error, Error} -> {error, Error}
    end.

%% @doc A fresh PKCE pair for one sign-in: 32 bytes from `crypto''s secure random
%% source as a 43-character base64url `verifier', its `S256' `challenge', and the
%% `method'. The challenge goes into the authorization URL, the verifier only to
%% the exchange.
-spec oauth_create_pkce() -> internetdata_oauth:pkce().
oauth_create_pkce() ->
    internetdata_oauth:create_pkce().

%% @doc The `S256' challenge for a PKCE verifier: its SHA-256, as unpadded base64url.
-spec oauth_pkce_challenge(binary() | string()) -> binary().
oauth_pkce_challenge(Verifier) ->
    internetdata_oauth:pkce_challenge(bin(Verifier)).

to_file(Client, Id, Format, Options, Dest, Partial, Fd) ->
    Sink = #{acc => Fd, fold => fun(Chunk, Handle) ->
        case file:write(Handle, Chunk) of
            ok -> {ok, Handle};
            {error, Reason} -> {error, message(Partial, Reason)}
        end
    end},
    Transferred = try
        transfer(Client, Id, Format, Options, Sink)
    catch
        Class:Raised:Stack ->
            _ = file:close(Fd),
            discard(Partial),
            erlang:raise(Class, Raised, Stack)
    end,
    Closed = file:close(Fd),
    case {Transferred, Closed} of
        {{ok, #{written := Written}}, ok} ->
            rename(Partial, Dest, Written);
        %% A close that fails is a write that failed: with the file gone the
        %% count says nothing, so this is a failure rather than a short success.
        {{ok, _}, {error, Reason}} ->
            discard(Partial),
            {error, io_error(Dest, Reason)};
        {{error, Error}, _} ->
            discard(Partial),
            {error, Error}
    end.

%% A name of its own beside the destination, so two downloads to one path never write one file.
%% A destination whose own name leaves no room for the suffix lends none of it.
partial(Dest) ->
    Suffix = binary:encode_hex(crypto:strong_rand_bytes(6), lowercase),
    case byte_size(filename:basename(Dest)) > 200 of
        true -> filename:join(filename:dirname(Dest), <<"download.", Suffix/binary, ".part">>);
        false -> <<Dest/binary, ".", Suffix/binary, ".part">>
    end.

%% Removes the temporary file when the caller is killed, which no `catch' sees: each attempt has a
%% name of its own, so no later one would write over it.
watch(Partial) ->
    Caller = self(),
    spawn(fun() ->
        Monitor = erlang:monitor(process, Caller),
        receive
            done -> ok;
            {'DOWN', Monitor, process, Caller, _Reason} -> discard(Partial)
        end
    end).

%% The 302 is followed as a SECOND request that carries no credential: the
%% presigned link authorizes itself, and forwarding the API key would hand it to
%% a host with no business holding it.
transfer(Client, Id, Format, Options, Sink) ->
    case download_link(Client, Id, Format, Options, fun internetdata_http:get_file_redirect/4) of
        {ok, {Url, Expected}} -> checked_stream(Client, Url, Expected, Sink);
        {error, Error} -> {error, Error}
    end.

%% The stream into `Sink', hashed as it arrives, and an error unless the digest
%% of what arrived is `Expected'.
checked_stream(Client, Url, Expected, #{fold := Fold, acc := Acc}) ->
    Hashed = #{acc => {crypto:hash_init(sha256), Acc}, fold => fun(Chunk, {Hash, Inner}) ->
        case Fold(Chunk, Inner) of
            {ok, Next} -> {ok, {crypto:hash_update(Hash, Chunk), Next}};
            {error, Reason} -> {error, Reason}
        end
    end},
    case internetdata_http:get_stream(Client, Url, Hashed, maps:get(retries, Client)) of
        {ok, #{written := Written, acc := {Hash, Inner}}} ->
            case binary:encode_hex(crypto:hash_final(Hash), lowercase) of
                Expected -> {ok, #{written => Written, acc => Inner}};
                Got -> {error, mismatch(Got, Expected)}
            end;
        {error, Error} ->
            {error, Error}
    end.

%% Without the link, which is a credential for the file.
mismatch(Got, Expected) ->
    #{kind => network, retryable => true,
      message => <<"the downloaded file's SHA-256 is ", Got/binary, ", not the ", Expected/binary,
                   " the API sent for it">>}.

rename(Partial, Dest, Written) ->
    case file:rename(Partial, Dest) of
        ok ->
            {ok, Written};
        {error, Reason} ->
            discard(Partial),
            {error, io_error(Dest, Reason)}
    end.

discard(Partial) ->
    _ = file:delete(Partial),
    ok.

io_error(Path, Reason) ->
    #{kind => io, retryable => false, message => message(Path, Reason)}.

message(Path, Reason) ->
    iolist_to_binary([Path, ": ", file:format_error(Reason)]).

%% Without a cache nothing is shared, since every lookup is then served.
served(#{cache := undefined} = Client, Addr, Agent, Options) ->
    fetch(Client, Addr, Agent, Options);
served(#{cache := Cache} = Client, Addr, Agent, Options) ->
    case internetdata_cache:get(Cache, key(Addr, Agent)) of
        {ok, Result} -> {ok, Result};
        miss -> shared(Client, Cache, Addr, Agent, Options)
    end.

%% Concurrent misses for one address share one request, a lookup's or the batch
%% chunk carrying it: the first to board the address leads, under its own
%% options, and every other caller awaits its answer. A leader that dies before
%% answering sends its waiters back to ask again rather than failing them.
shared(Client, Cache, Addr, Agent, Options) ->
    Ref = make_ref(),
    Key = key(Addr, Agent),
    case internetdata_cache:board(Cache, [Key], Ref) of
        [{Key, {ok, Result}}] ->
            {ok, Result};
        [{Key, lead}] ->
            Answer = leading(Cache, [Key], fun() -> fetch(Client, Addr, Agent, Options) end),
            %% Errors are never cached: a 500 or a rate limit says nothing about the address.
            internetdata_cache:land(Cache, [{Key, Answer}]),
            Answer;
        [{Key, wait}] ->
            case internetdata_cache:await(Cache, Ref, [Key]) of
                #{Key := retry} -> shared(Client, Cache, Addr, Agent, Options);
                #{Key := Answer} -> Answer
            end
    end.

%% Runs a leader's requests, taking what it leads off the board if they raise,
%% so a caller that catches the exception cannot leave its waiters hanging.
leading(Cache, Led, Send) ->
    try
        Send()
    catch
        Class:Reason:Stack ->
            internetdata_cache:abandon(Cache, Led),
            erlang:raise(Class, Reason, Stack)
    end.

%% An answer whose `cap_reached' is true (none is today) is the call failing. It is cached whole, for
%% at most a minute, and each read of it fails again, so the error is made here,
%% where an answer leaves the client, and never stored.
capped({ok, #{cap_reached := true} = Result}) ->
    {error, internetdata_error:capped(Result)};
capped(Answer) ->
    Answer.

fetch(Client, Addr, Agent, Options) ->
    Path = <<"/", (internetdata_http:escape(Addr))/binary>>,
    Retries = maps:get(retries, Options, maps:get(retries, Client)),
    case internetdata_http:get_json(bound(Client, Options), Path, agent_query(Agent), Retries, ?LOOKUP) of
        {ok, Body} -> {ok, internetdata_result:from_wire(Body)};
        {error, Error} -> {error, Error}
    end.

cached(#{cache := undefined}, _Key) ->
    miss;
cached(#{cache := Cache}, Key) ->
    internetdata_cache:get(Cache, Key).

%% What the cache and the board key an answer on: the address, and the agent sent
%% with it, since that answer carries a verdict the address's plain one lacks.
key(Addr, undefined) -> Addr;
key(Addr, Agent) -> {Addr, Agent}.

batch(Client, Unique, Agents, Options, Concurrency) ->
    {Answered, Pending} = lists:foldl(fun(Ip, {Acc, Rest}) ->
        case utf8(Ip) =:= Ip andalso local(Client, Ip, maps:get(Ip, Agents, undefined)) of
            {ok, Result} -> {Acc#{Ip => {ok, Result}}, Rest};
            miss -> {Acc, [Ip | Rest]};
            %% No JSON body can carry it, and it is no address: its own error, never
            %% the error of the addresses sent beside it.
            false -> {Acc#{Ip => not_an_address()}, Rest}
        end
    end, {#{}, []}, Unique),
    maps:merge(Answered, rounds(Client, lists:reverse(Pending), Agents, Options, Concurrency, #{})).

%% Every address the batch must ask is boarded BEFORE its chunks are built: the
%% ones it leads are sent, landing chunk by chunk, so a lookup arriving meanwhile
%% awaits the chunk carrying its address; the ones a lookup already has in the
%% air are awaited rather than sent again. An address whose leader died is
%% boarded again in the next round.
rounds(_Client, [], _Agents, _Options, _Concurrency, Acc) ->
    Acc;
rounds(#{cache := undefined} = Client, Ips, Agents, Options, Concurrency, Acc) ->
    maps:merge(Acc, send(Client, Ips, Agents, Options, Concurrency, fun(_Chunk, _Answers) -> ok end));
rounds(#{cache := Cache} = Client, Ips, Agents, Options, Concurrency, Acc) ->
    Ref = make_ref(),
    KeyOf = fun(Ip) -> key(Ip, maps:get(Ip, Agents, undefined)) end,
    IpOf = maps:from_list([{KeyOf(Ip), Ip} || Ip <- Ips]),
    Boarded = [{maps:get(Key, IpOf), Outcome}
               || {Key, Outcome} <- internetdata_cache:board(Cache, [KeyOf(Ip) || Ip <- Ips], Ref)],
    Hits = maps:from_list([{Ip, Hit} || {Ip, {ok, _} = Hit} <- Boarded]),
    Led = [Ip || {Ip, lead} <- Boarded],
    Land = fun(Chunk, Answers) ->
        internetdata_cache:land(Cache, [{KeyOf(Ip), maps:get(Ip, Answers)} || Ip <- Chunk])
    end,
    Sent = leading(Cache, [KeyOf(Ip) || Ip <- Led],
                   fun() -> send(Client, Led, Agents, Options, Concurrency, Land) end),
    Awaited = internetdata_cache:await(Cache, Ref, [KeyOf(Ip) || {Ip, wait} <- Boarded]),
    {Again, Answers} = maps:fold(fun
        (Key, retry, {A, D}) -> {[maps:get(Key, IpOf) | A], D};
        (Key, Answer, {A, D}) -> {A, D#{maps:get(Key, IpOf) => Answer}}
    end, {[], #{}}, Awaited),
    rounds(Client, lists:reverse(Again), Agents, Options, Concurrency,
           maps:merge(maps:merge(maps:merge(Acc, Hits), Sent), Answers)).

%% The addresses sent as chunks, each chunk handed to `Land' as it completes.
send(Client, Ips, Agents, Options, Concurrency, Land) ->
    ByChunk = dispatch(fun(Chunk) -> lookup_chunk(Client, Chunk, Agents, Options) end, Land,
                       chunks(Ips, Agents), Concurrency, #{}, #{}, #{}),
    maps:fold(fun(_Chunk, Answers, Acc) -> maps:merge(Acc, Answers) end, #{}, ByChunk).

%% Bounded fan-out. At most `Limit' workers are alive at any moment, so the
%% concurrency setting is the number of requests actually in flight rather than
%% a hint. spawn_monitor rather than spawn, rather than waiting on results alone,
%% so a worker that dies without answering cannot hang the batch.
dispatch(Fun, Land, [Item | Rest], Limit, Pending, Done, Acc) when map_size(Pending) < Limit ->
    Parent = self(),
    {Pid, _Mon} = spawn_monitor(fun() -> Parent ! {?BATCH_TAG, self(), Fun(Item)} end),
    dispatch(Fun, Land, Rest, Limit, Pending#{Pid => Item}, Done, Acc);
dispatch(_Fun, _Land, [], _Limit, Pending, _Done, Acc) when map_size(Pending) =:= 0 ->
    Acc;
dispatch(Fun, Land, Queue, Limit, Pending, Done, Acc) ->
    receive
        {?BATCH_TAG, Pid, Result} ->
            dispatch(Fun, Land, Queue, Limit, Pending, Done#{Pid => Result}, Acc);
        %% Only a worker's: the caller's own monitors are not this batch's to consume.
        {'DOWN', _Mon, process, Pid, Reason} when is_map_key(Pid, Pending) ->
            %% Signals between a pair of processes keep their order, so a result
            %% sent before the worker exited is already in Done by now.
            Item = maps:get(Pid, Pending),
            Answers = case maps:find(Pid, Done) of
                {ok, Result} -> Result;
                error -> maps:from_list([{Ip, {error, worker_died(Reason)}} || Ip <- Item])
            end,
            Land(Item, Answers),
            dispatch(Fun, Land, Queue, Limit, maps:remove(Pid, Pending), maps:remove(Pid, Done),
                     Acc#{Item => Answers})
    end.

worker_died(Reason) ->
    #{kind => network, retryable => false,
      message => iolist_to_binary(io_lib:format("lookup worker exited: ~p", [Reason]))}.

%% A bogon or a cached answer costs no request; `miss' is what goes to the API.
local(Client, Ip, Agent) ->
    case internetdata_bogon:is_bogon(Ip) of
        true -> {ok, internetdata_result:bogon(Ip)};
        false -> cached(Client, key(Ip, Agent))
    end.

%% The requests a batch is sent in: at most ?BATCH_MAX addresses each, and a body the API reads,
%% so over-long lines never take the rest down with them. One too long on its own is sent alone,
%% and the API's 413 is its error. Measured entry by entry, never by encoding a whole chunk.
chunks(Ips, Agents) ->
    Empty = byte_size(<<"{\"ips\":[],\"user_agents\":{}}">>),
    {Last, _Count, _Bytes, Full} = lists:foldl(fun(Ip, {Chunk, Count, Bytes, Done}) ->
        Entry = entry_bytes(Ip, maps:get(Ip, Agents, undefined)),
        case Count =:= ?BATCH_MAX orelse (Count > 0 andalso Bytes + Entry > ?BATCH_MAX_BYTES) of
            true -> {[Ip], 1, Empty + Entry, [lists:reverse(Chunk) | Done]};
            false -> {[Ip | Chunk], Count + 1, Bytes + Entry, Done}
        end
    end, {[], 0, Empty, []}, Ips),
    lists:reverse([lists:reverse(Last) || Last =/= []] ++ Full).

%% An entry's share of a body: its text and a comma in `ips', and with an agent the text again
%% beside the agent in `user_agents'.
entry_bytes(Ip, undefined) -> json_bytes(Ip) + 1;
entry_bytes(Ip, Agent) -> 2 * json_bytes(Ip) + json_bytes(utf8(Agent)) + 3.

%% A string longer than any body is not encoded to be measured.
json_bytes(Text) when byte_size(Text) > ?BATCH_MAX_BYTES -> byte_size(Text);
json_bytes(Text) -> iolist_size(json:encode(Text)).

%% One POST /batch, mapped back onto the addresses it was asked about. A
%% chunk-level failure - the call refused, the transport failing, the retries
%% exhausted - becomes every address's error, exactly as it would have been had
%% each been looked up alone. `user_agents' goes only with a chunk one of whose
%% addresses has an agent, never as an empty object.
lookup_chunk(Client, Chunk, Agents, Options) ->
    Retries = maps:get(retries, Options, maps:get(retries, Client)),
    Payload = case maps:with(Chunk, Agents) of
        None when map_size(None) =:= 0 -> #{<<"ips">> => Chunk};
        Sent -> #{<<"ips">> => Chunk, <<"user_agents">> => maps:map(fun(_Ip, Agent) -> utf8(Agent) end, Sent)}
    end,
    Body = iolist_to_binary(json:encode(Payload)),
    case internetdata_http:post_json(bound(Client, Options), <<"/batch">>, Body, Retries, chunk) of
        {ok, Answer} ->
            Results = object(maps:get(<<"results">>, Answer, #{})),
            Errors = object(maps:get(<<"errors">>, Answer, #{})),
            Shape = lookup_shape(),
            maps:from_list([{Ip, batch_answer(Ip, Shape, Results, Errors)} || Ip <- Chunk]);
        {error, Error} ->
            maps:from_list([{Ip, {error, Error}} || Ip <- Chunk])
    end.

object(Value) when is_map(Value) -> Value;
object(_) -> #{}.

%% Text a JSON body can carry: each byte that is no UTF-8 becomes U+FFFD. A visitor
%% writes any byte in a `User-Agent', and one such agent failed its whole chunk.
utf8(Text) ->
    case unicode:characters_to_binary(Text) of
        Valid when is_binary(Valid) ->
            Valid;
        {_, Valid, Rest} ->
            <<_, After/binary>> = iolist_to_binary(Rest),
            <<Valid/binary, 16#FFFD/utf8, (utf8(After))/binary>>
    end.

%% Every address lands in exactly one of `results' and `errors'; an address in
%% neither is the server breaking its own contract, and is reported as such
%% rather than lost.
batch_answer(Ip, Shape, Results, Errors) ->
    case {Results, Errors} of
        {#{Ip := Served}, _} when is_map(Served) ->
            case internetdata_http:conforms(Shape, Served) of
                ok -> {ok, internetdata_result:from_wire(Served)};
                {error, Message} ->
                    {error, #{kind => server_error, retryable => false, status => 200, message => Message}}
            end;
        {_, #{Ip := #{<<"status">> := Status, <<"error">> := Message}}}
          when is_integer(Status), is_binary(Message) ->
            {error, internetdata_error:from_entry(Status, Message)};
        _ ->
            {error, #{kind => server_error, retryable => false, status => 200,
                      message => <<"the batch answer did not include ", Ip/binary>>}}
    end.

get_json(Client, Path, Query, Member) ->
    internetdata_http:get_json(Client, Path, Query, maps:get(retries, Client), Member).

%% Each answer's shape, from the pinned spec's schemas: a member the spec
%% requires and never sends as null is required, a nullable or optional one
%% may be absent or null, and every one present has the spec's type, a date
%% RFC 3339's form as its `format' names, on a day that exists. `standing',
%% `license_type', `format' and `outcome' stay strings, since a value the spec
%% gains later must still read, and a sample row is an object whatever its columns.
database() ->
    {object, [{<<"base">>, string, true}, {<<"name">>, string, true}, {<<"summary">>, string, true},
              {<<"standing">>, string, true}, {<<"open">>, boolean, true},
              {<<"license_type">>, string, false}, {<<"starts">>, date_time, false},
              {<<"expires">>, date_time, false}, {<<"renews_at">>, date_time, false},
              {<<"notice_due_at">>, date_time, false}, {<<"versions">>, {list, version()}, true}]}.

version() ->
    {object, [{<<"id">>, string, true}, {<<"version">>, integer, true}, {<<"summary">>, string, true},
              {<<"formats">>, {list, string}, true}, {<<"sample_formats">>, {list, string}, false}]}.

metadata() ->
    Column = {object, [{<<"name">>, string, true}, {<<"type">>, string, true},
                       {<<"description">>, string, false}]},
    {object, [{<<"id">>, string, true}, {<<"update_freq">>, string, false}, {<<"updated">>, date, true},
              {<<"entries">>, integer, true}, {<<"schema">>, {map_of, {list, Column}}, true},
              {<<"sample">>, {map_of, {list, object}}, false}, {<<"size">>, {map_of, integer}, true},
              {<<"sample_size">>, {map_of, integer}, false}, {<<"sample_entries">>, integer, false}]}.

%% The answer's `id' and `format' are required though only its digests are
%% handed back: through 1.11.3 an answer without either came back as one.
checksum() ->
    {object, [{<<"id">>, string, true}, {<<"format">>, string, true}, {<<"checksums">>, checksums(), true}]}.

checksums() ->
    {object, [{<<"md5">>, string, true}, {<<"sha1">>, string, true}, {<<"sha256">>, string, true},
              {<<"sha512">>, string, true}]}.

download() ->
    {object, [{<<"dataset_id">>, string, true}, {<<"format">>, string, true}, {<<"outcome">>, string, true},
              {<<"sample">>, boolean, true}, {<<"open">>, boolean, true}, {<<"bytes">>, integer, false},
              {<<"http_status">>, integer, false}, {<<"apikey_id">>, string, false},
              {<<"client_ip">>, string, false}, {<<"user_agent">>, string, false},
              {<<"created">>, date_time, true}]}.

%% The lookup answers' shapes. A detail is `{}' under a false flag, and the spec
%% requires none of its members; a plan's own members are optional within the
%% objects every answer carries, which are always whole. A member the API leaves
%% out is never null: `never_null/1' holds each optional one to that, bar those
%% marked `nullable', a place's two coordinates.
%% Every seen day is a `date' (spec 2026.11.23) but three that may be empty:
%% `pubproxy.last_usable', `bittorrent.last_reachable' and a domain's `web.last_seen'.
lookup_shape() ->
    Class = {object, [{<<"provider">>, string, false}, {<<"provider_name">>, string, false},
                      {<<"confidence">>, string, false}, {<<"last_seen">>, date, false}]},
    Proxy = {object, [{<<"match">>, string, false},
                      {<<"provider">>, string, false}, {<<"provider_name">>, string, false},
                      {<<"first_seen">>, date, false}, {<<"last_seen">>, date, false},
                      {<<"hits">>, integer, false}, {<<"hits_days_pct">>, integer, false},
                      {<<"providers_num">>, integer, false}]},
    Ispproxy = {object, [{<<"provider">>, string, false}, {<<"provider_name">>, string, false},
                         {<<"first_seen">>, date, false}, {<<"last_seen">>, date, false},
                         {<<"confidence">>, string, false}]},
    Place = {object, [{<<"category">>, string, false}, {<<"name">>, string, false},
                      {<<"brand">>, string, false}, {<<"latitude">>, number, nullable},
                      {<<"longitude">>, number, nullable}, {<<"city">>, string, false},
                      {<<"country">>, string, false}, {<<"iata">>, string, false},
                      {<<"confidence">>, string, false}, {<<"region">>, string, false},
                      {<<"coord_precision">>, string, false}]},
    Pubproxy = {object, [{<<"entry">>, boolean, false}, {<<"exit">>, boolean, false},
                         {<<"protocols">>, {list, string}, false}, {<<"num_ports">>, integer, false},
                         {<<"num_proxies">>, integer, false}, {<<"last_seen">>, date, false},
                         {<<"last_usable">>, string, false}]},
    Carrier = {object, [{<<"name">>, string, false}, {<<"mcc">>, string, false}, {<<"mnc">>, string, false},
                        {<<"country">>, string, false}, {<<"confidence">>, string, false}]},
    Satellite = {object, [{<<"provider">>, string, false}, {<<"provider_name">>, string, false},
                          {<<"orbit">>, string, false}, {<<"segment">>, string, false},
                          {<<"country">>, string, false}, {<<"asn">>, integer, false},
                          {<<"confidence">>, string, false}]},
    Ssh = {object, [{<<"port">>, integer, false}, {<<"banner">>, string, false},
                    {<<"host_key_fp">>, string, false}, {<<"session_ok">>, boolean, false},
                    {<<"first_seen">>, date, false}, {<<"last_seen">>, date, false}]},
    Smtp = {object, [{<<"port">>, integer, false}, {<<"banner">>, string, false},
                     {<<"session_ok">>, boolean, false}, {<<"first_seen">>, date, false},
                     {<<"last_seen">>, date, false}]},
    Web = {object, [{<<"port">>, integer, true}, {<<"tls_ok">>, boolean, true},
                    {<<"session_ok">>, boolean, true}, {<<"status_code">>, integer, true},
                    {<<"server">>, string, true}, {<<"location">>, string, true},
              {<<"user_agent">>, {object, [{<<"agent">>, string, true}, {<<"kind">>, string, true},
                                           {<<"verdict">>, string, true}]}, false},
                    {<<"title">>, string, true}, {<<"cert_subject_cn">>, string, true},
                    {<<"cert_subject_o">>, string, true}, {<<"cert_issuer_dn">>, string, true},
                    {<<"cert_browser_trusted">>, boolean, true}, {<<"tls_version">>, string, true},
                    {<<"first_seen">>, date, true}, {<<"last_seen">>, date, true}]},
    DnsResolver = {object, [{<<"port">>, integer, false}, {<<"recursion_available">>, boolean, false},
                            {<<"rcode">>, integer, false}, {<<"answer_correct">>, boolean, false},
                            {<<"first_seen">>, date, false}, {<<"last_seen">>, date, false}]},
    BitTorrent = {object, [{<<"verified">>, boolean, false}, {<<"id_matches_ip">>, boolean, false},
                           {<<"first_seen">>, date, false}, {<<"last_seen">>, date, false},
                           {<<"last_reachable">>, string, false}, {<<"days_seen">>, integer, false},
                           {<<"num_ports">>, integer, false}, {<<"peak_num_ports">>, integer, false},
                           {<<"indexer">>, boolean, false}, {<<"clients">>, {list, string}, false}]},
    Bot = {object, [{<<"provider">>, string, false}, {<<"provider_name">>, string, false},
                    {<<"agents">>, {list, string}, false}, {<<"categories">>, {list, string}, false},
                    {<<"verified">>, boolean, false}, {<<"identity">>, string, false},
                    {<<"verified_by">>, string, false}, {<<"confidence">>, string, false},
                    {<<"first_seen">>, date, false}, {<<"last_seen">>, date, false}]},
    UserAgent = {object, [{<<"agent">>, string, true}, {<<"kind">>, string, true},
                          {<<"verdict">>, string, true}]},
    Location = {object, [{<<"continent">>, string, true}, {<<"continent_name">>, string, true},
                         {<<"country">>, string, true}, {<<"country_name">>, string, true},
                         {<<"timezone">>, string, true}, {<<"currency_code">>, string, true},
                         {<<"currency_name">>, string, true}, {<<"currency_symbol">>, string, true},
                         {<<"flag_emoji">>, string, true}, {<<"flag_unicode">>, string, true},
                         {<<"region">>, string, false}, {<<"region_code">>, string, false},
                         {<<"city">>, string, false}, {<<"postal_code">>, string, false},
                         {<<"latitude">>, number, false}, {<<"longitude">>, number, false},
                         {<<"accuracy_radius">>, integer, false}, {<<"geoname_id">>, string, false},
                         {<<"dma_code">>, string, false}, {<<"last_changed">>, string, false}]},
    Asn = asn_member_shape(),
    Company = {object, [{<<"name">>, string, true}, {<<"domain">>, string, true},
                        {<<"type">>, string, false}, {<<"country">>, string, false}]},
    Abuse = {object, [{<<"email">>, string, true}, {<<"name">>, string, false},
                      {<<"phone">>, string, false}, {<<"address">>, string, false},
                      {<<"country">>, string, false}, {<<"network">>, string, false},
                      {<<"validated">>, boolean, false}, {<<"unvalidated_since">>, string, false},
                      {<<"kind">>, string, false}]},
    Whois = {object, [{<<"id">>, string, true}, {<<"name">>, string, true}, {<<"org">>, string, true},
                      {<<"country">>, string, true}, {<<"status">>, string, true},
                      {<<"source">>, string, true}, {<<"domain">>, string, true},
                      {<<"abuse_email">>, string, true}, {<<"asn">>, integer, true}]},
    Rwhois = {object, [{<<"id">>, string, true}, {<<"name">>, string, true}, {<<"country">>, string, true},
                       {<<"source">>, string, true}, {<<"domain">>, string, true},
                       {<<"abuse_email">>, string, true}]},
    %% `reverse_ip' has the shape of the `hosted_domains' it replaces, which is served beside it.
    Hosted = {object, [{<<"total">>, integer, true}, {<<"domains">>, {list, string}, false}]},
    never_null({object, [{<<"ip">>, string, true}, {<<"is_bogon">>, boolean, true},
              {<<"is_vpn">>, boolean, false},
              {<<"is_tor">>, boolean, true}, {<<"is_relay">>, boolean, true},
              {<<"is_resproxy">>, boolean, false}, {<<"is_dcproxy">>, boolean, false},
              {<<"is_mobproxy">>, boolean, false}, {<<"is_ispproxy">>, boolean, false},
              {<<"is_pubproxy">>, boolean, false},
              {<<"is_hosting">>, boolean, false}, {<<"is_cdn">>, boolean, false},
              {<<"is_bot">>, boolean, plan}, {<<"is_place">>, boolean, false},
              {<<"is_anycast">>, boolean, true},
              {<<"is_carrier">>, boolean, plan}, {<<"is_satellite">>, boolean, plan},
              {<<"is_ssh">>, boolean, plan}, {<<"is_smtp">>, boolean, plan}, {<<"is_web">>, boolean, plan},
              {<<"is_dns_resolver">>, boolean, plan}, {<<"is_bittorrent">>, boolean, plan},
              {<<"vpn">>, Class, false}, {<<"tor">>, Class, true}, {<<"relay">>, Class, true},
              {<<"resproxy">>, Proxy, false}, {<<"dcproxy">>, Proxy, false}, {<<"mobproxy">>, Proxy, false},
              {<<"ispproxy">>, Ispproxy, false}, {<<"pubproxy">>, Pubproxy, false},
              {<<"hosting">>, Class, false}, {<<"cdn">>, Class, false},
              {<<"bot">>, Bot, false}, {<<"place">>, Place, false}, {<<"carrier">>, Carrier, false}, {<<"satellite">>, Satellite, false}, {<<"ssh">>, Ssh, false},
              {<<"smtp">>, Smtp, false}, {<<"web">>, {list, Web}, false},
              {<<"dns_resolver">>, DnsResolver, false}, {<<"bittorrent">>, BitTorrent, false},
              {<<"location">>, Location, true}, {<<"asn">>, Asn, true}, {<<"company">>, Company, plan},
              {<<"hostname">>, string, true}, {<<"abuse">>, Abuse, plan}, {<<"whois">>, Whois, false},
              {<<"rwhois">>, Rwhois, false}, {<<"hosted_domains">>, Hosted, false},
              {<<"reverse_ip">>, Hosted, false}, {<<"user_agent">>, UserAgent, false},
              {<<"cap_reached">>, boolean, false}]}).

asn_shape() ->
    %% `reverse_asn' has the shape of the `hosted_domains' it replaces, which is served beside it.
    Hosted = {object, [{<<"total">>, integer, true}, {<<"domains">>, {list, string}, false}]},
    Prefix = {object, [{<<"prefix">>, string, true}, {<<"peer_count">>, integer, true},
                       {<<"rpki_status">>, string, true}, {<<"first_seen">>, date, true},
                       {<<"country">>, string, true}, {<<"size">>, integer, true},
                       {<<"other_origins">>, {list, integer}, true}]},
    never_null({object, [{<<"asn">>, integer, true}, {<<"name">>, string, true},
              {<<"country">>, string, true},
              {<<"registry">>, string, true}, {<<"allocated">>, string, true}, {<<"domain">>, string, true},
              {<<"type">>, string, false}, {<<"num_ips">>, integer, false},
              {<<"num_prefixes4">>, integer, false}, {<<"num_prefixes6">>, integer, false},
              {<<"rpki_valid">>, integer, false}, {<<"rpki_invalid">>, integer, false},
              {<<"rpki_not_found">>, integer, false}, {<<"whois">>, {map_of, string}, false},
              {<<"prefixes">>, {list, Prefix}, false}, {<<"rank">>, integer, false},
              {<<"tier1">>, boolean, false}, {<<"num_upstreams">>, integer, false},
              {<<"upstreams">>, {list, integer}, false}, {<<"num_peers">>, integer, false},
              {<<"peers">>, {list, integer}, false}, {<<"num_downstreams">>, integer, false},
              {<<"downstreams">>, {list, integer}, false},
              {<<"hosted_domains">>, Hosted, false}, {<<"reverse_asn">>, Hosted, false},
              {<<"cap_reached">>, boolean, false}]}).

domain_shape() ->
    Address = {object, [{<<"ip">>, string, true}, {<<"last_seen">>, date, true}]},
    Mx = {object, [{<<"priority">>, integer, true}, {<<"host">>, string, true},
                   {<<"last_seen">>, date, true}]},
    Ns = {object, [{<<"host">>, string, true}, {<<"last_seen">>, date, true}]},
    Cname = {object, [{<<"target">>, string, true}, {<<"last_seen">>, date, true}]},
    Dns = {object, [{<<"a">>, {list, Address}, true}, {<<"aaaa">>, {list, Address}, true},
                    {<<"mx">>, {list, Mx}, true}, {<<"ns">>, {list, Ns}, true},
                    {<<"cname">>, {list, Cname}, true}]},
    Range = {object, [{<<"range">>, string, true}, {<<"name">>, string, true}, {<<"country">>, string, true},
                      {<<"domain">>, string, false}]},
    RangeDomain = {object, [{<<"domain">>, string, true}, {<<"total">>, integer, true},
                            {<<"ipv4">>, integer, true}]},
    Ranges = {object, [{<<"domain">>, string, true}, {<<"redirects_to">>, string, true},
                       {<<"total">>, integer, true}, {<<"ipv4">>, integer, true},
                       {<<"domains">>, {list, RangeDomain}, false}, {<<"ranges">>, {list, Range}, true}]},
    Disposable = {object, [{<<"confidence">>, string, false}, {<<"providers">>, {list, string}, false},
                           {<<"first_seen">>, date, false}, {<<"last_seen">>, date, false}]},
    Host = {object, [{<<"ip">>, string, true}, {<<"asn">>, asn_member_shape(), true}]},
    Cohosted = {object, [{<<"ip">>, string, true}, {<<"total">>, integer, true},
                         {<<"domains">>, {list, string}, true}]},
    Web = {object, [{<<"url">>, string, true}, {<<"title">>, string, true}, {<<"description">>, string, true},
                    {<<"last_seen">>, string, true},
                    {<<"links">>, {object, [{<<"total">>, integer, true}, {<<"hosts">>, {list, string}, true}]},
                     true}]},
    Referrers = {object, [{<<"total">>, integer, true}, {<<"domains">>, {list, string}, true}]},
    Company = {object, [{<<"name">>, string, true}, {<<"domain">>, string, true}, {<<"type">>, string, true},
                        {<<"country">>, string, true}]},
    never_null({object, [{<<"domain">>, string, true}, {<<"is_registered">>, boolean, true},
              {<<"is_disposable">>, boolean, false}, {<<"has_a">>, boolean, true},
              {<<"has_aaaa">>, boolean, true}, {<<"has_mx">>, boolean, true}, {<<"has_ns">>, boolean, true},
              {<<"has_cname">>, boolean, true}, {<<"dns">>, Dns, false}, {<<"hosting">>, {list, Host}, false},
              {<<"cohosted_domains">>, Cohosted, false}, {<<"ip_ranges">>, Ranges, false},
              {<<"disposable">>, Disposable, false}, {<<"web">>, Web, false},
              {<<"redirects">>, Referrers, false}, {<<"backlinks">>, Referrers, false},
              %% `reverse_ip' has the shape of the `cohosted_domains' it replaces, which is served beside it.
              {<<"reverse_ip">>, Cohosted, false}, {<<"reverse_ns">>, Referrers, false},
              {<<"reverse_mx">>, Referrers, false}, {<<"company">>, Company, false},
              {<<"cap_reached">>, boolean, false}]}).

%% An address answer's `asn', which a domain answer's `hosting' carries for each
%% of its addresses. Its `type' is a paid plan's.
asn_member_shape() ->
    {object, [{<<"asn">>, integer, true}, {<<"name">>, string, true}, {<<"domain">>, string, true},
              {<<"type">>, string, plan}, {<<"prefix">>, string, true},
              {<<"country">>, string, true}, {<<"rpki_status">>, string, true}]}.

%% A lookup answer's shape with each optional member held to `plan', absent and never
%% null: a null would read as a member the plan does not include, or as an empty one.
never_null({object, Members}) ->
    {object, [{Key, never_null(Shape), held(Required)} || {Key, Shape, Required} <- Members]};
never_null({list, Shape}) ->
    {list, never_null(Shape)};
never_null({map_of, Shape}) ->
    {map_of, never_null(Shape)};
never_null(Shape) ->
    Shape.

held(true) -> true;
held(nullable) -> false;
held(_Optional) -> plan.

entitlement_shape() ->
    Apikey = {object, [{<<"id">>, string, true}, {<<"expires">>, date_time, false},
                       {<<"allowed_cidrs">>, {list, string}, true}]},
    Plan = {object, [{<<"key">>, string, true}, {<<"name">>, string, true}, {<<"tier">>, string, true}]},
    Usage = {object, [{<<"requests">>, integer, true}, {<<"quota">>, integer, true},
                      {<<"hard_limit">>, integer, false}, {<<"window_start">>, date_time, true},
                      {<<"window_end">>, date_time, true}]},
    {object, [{<<"org_id">>, string, true}, {<<"apikey">>, Apikey, true}, {<<"plan">>, Plan, true},
              {<<"usage">>, Usage, true}]}.

%% The client with this call's `timeout_ms' in place of its own, which is the one
%% the transport reads for every request it builds.
bound(Client, Options) ->
    Client#{timeout_ms := maps:get(timeout_ms, Options, maps:get(timeout_ms, Client))}.

%% The `build' query parameter, none for an absent or empty one, so a value read
%% from an unset setting downloads the live build.
build_query(#{build := Build}) when is_binary(Build); is_list(Build) ->
    case bin(Build) of
        <<>> -> {ok, []};
        Name -> {ok, [{<<"build">>, Name}]}
    end;
build_query(#{build := Build}) ->
    Message = io_lib:format("build must be a build's name, a binary or a string, not ~p", [Build]),
    {error, #{kind => bad_request, retryable => false, message => iolist_to_binary(Message)}};
build_query(_Options) ->
    {ok, []}.

%% A transfer refuses a `timeout_ms' rather than spending it on the link call
%% alone, where a caller would read it as bounding the transfer, which nothing
%% does; and a bad `build' before a `.part' file is opened.
check_transfer_options(#{timeout_ms := _}) ->
    {error, #{kind => bad_request, retryable => false,
              message => <<"a transfer takes no timeout_ms: it runs as long as the file does">>}};
check_transfer_options(Options) ->
    case build_query(Options) of
        {ok, _} -> ok;
        {error, Error} -> {error, Error}
    end.

%% Refused here rather than sent: httpc fails a call at once on zero, runs it with
%% no bound on a value it ignores, and raises in the caller past ?MAX_TIMEOUT_MS.
check_timeout(#{timeout_ms := TimeoutMs}) ->
    case valid_timeout(TimeoutMs) of
        true ->
            ok;
        false ->
            refused(io_lib:format("timeout_ms must be infinity or an integer from 1 to ~b, not ~p",
                                  [?MAX_TIMEOUT_MS, TimeoutMs]))
    end;
check_timeout(_Options) ->
    ok.

%% A lookup with a timeout no attempt can meet, or retries that are no count, is
%% refused before any request: Erlang orders every atom above every number, so
%% `infinity' retries would retry an outage for ever.
checked(Options, Call) ->
    case check_options(Options) of
        ok -> Call();
        {error, Error} -> {error, Error}
    end.

check_options(Options) ->
    Retries = maps:get(retries, Options, 0),
    Agent = maps:get(user_agent, Options, undefined),
    Agents = maps:get(user_agents, Options, #{}),
    case {check_timeout(Options), valid_retries(Retries), agent_text(Agent), valid_agents(Agents)} of
        {ok, true, {ok, _}, true} ->
            ok;
        {{error, Error}, _, _, _} ->
            {error, Error};
        {ok, false, _, _} ->
            refused(io_lib:format("retries must be an integer of 0 or more, not ~p", [Retries]));
        {ok, true, error, _} ->
            refused(io_lib:format("user_agent must be a binary or a string, not ~p", [Agent]));
        {ok, true, {ok, _}, false} ->
            refused(io_lib:format("user_agents must be a map of address to agent, not ~p", [Agents]))
    end.

%% The agent to send, `undefined' for none: an empty one is none, as the API
%% reads `user_agent='. One past the spec's 1024 characters is sent whole, since
%% the API cuts it there and answers.
agent_text(undefined) ->
    {ok, undefined};
agent_text(<<>>) ->
    {ok, undefined};
agent_text(Agent) when is_binary(Agent) ->
    {ok, Agent};
agent_text(Agent) when is_list(Agent) ->
    try unicode:characters_to_binary(Agent) of
        Text when is_binary(Text) -> agent_text(Text);
        _ -> error
    catch
        error:_ -> error
    end;
agent_text(_) ->
    error.

valid_agents(Agents) when is_map(Agents) ->
    lists:all(fun({Ip, Agent}) ->
        (is_binary(Ip) orelse is_list(Ip) orelse is_tuple(Ip)) andalso agent_text(Agent) =/= error
    end, maps:to_list(Agents));
valid_agents(_) ->
    false.

%% A call's own agent, once `check_options/1' has passed it.
agent(Options) ->
    {ok, Agent} = agent_text(maps:get(user_agent, Options, undefined)),
    Agent.

agent_query(undefined) -> [];
agent_query(Agent) -> [{<<"user_agent">>, Agent}].

%% Each address's agent, keyed by the address as sent: an IPv4-mapped address's
%% by the IPv4 address it carries, any other IPv6 address's by its canonical text.
%% The address as sent wins over another spelling of it, so its own entry is the
%% one kept.
agents(Options) ->
    Given = [{address(Ip), Agent} || {Ip, Value} <- maps:to_list(maps:get(user_agents, Options, #{})),
                                     {ok, Agent} <- [agent_text(Value)], Agent =/= undefined],
    Respelled = [{carried(Ip), Agent} || {Ip, Agent} <- Given, carried(Ip) =/= Ip],
    maps:merge(maps:from_list(Respelled), maps:from_list([{Ip, Agent} || {Ip, Agent} <- Given,
                                                          carried(Ip) =:= Ip])).

%% The address a call judges, caches and sends for the one it was handed: the
%% IPv4 address a mapped one carries, and an IPv6 address in its canonical text,
%% which the API answers it in whatever the spelling. A bogon is answered locally
%% and stays as passed, bar the unmapping, so its answer's `ip' is what it always
%% was.
carried(Ip) ->
    Unmapped = internetdata_bogon:unmapped(Ip),
    case internetdata_bogon:is_bogon(Unmapped) of
        true -> Unmapped;
        false -> internetdata_bogon:canonical(Unmapped)
    end.

refused(Message) ->
    {error, #{kind => bad_request, retryable => false, message => iolist_to_binary(Message)}}.

valid_timeout(infinity) -> true;
valid_timeout(Ms) -> is_integer(Ms) andalso Ms >= 1 andalso Ms =< ?MAX_TIMEOUT_MS.

valid_retries(Retries) -> is_integer(Retries) andalso Retries >= 0.

%% An unpublished format is refused here rather than sent, where it would cost a
%% round trip and come back a 400 naming nothing the caller can act on.
format_name(Format) ->
    case lists:member(Format, ?FORMATS) of
        true ->
            {ok, atom_to_binary(Format)};
        false ->
            Message = io_lib:format("~p is not a published format; expected one of ~p",
                                    [Format, ?FORMATS]),
            {error, #{kind => bad_request, retryable => false,
                      message => iolist_to_binary(Message)}}
    end.

%% A TTL that is no count crashed the cache's process, and with it the caller it
%% is linked to, on the first answer it stored; a `max' below 1 crashed its
%% eviction, and 0 for either cached nothing.
check_cache(false) ->
    ok;
check_cache(Options) when is_map(Options) ->
    lists:foreach(fun(Name) ->
        case maps:find(Name, Options) of
            {ok, V} when not is_integer(V); V < 1 -> erlang:error({badarg, {cache, {Name, V}}});
            _ -> ok
        end
    end, [max, ttl_ms]);
check_cache(Other) ->
    erlang:error({badarg, {cache, Other}}).

cache(false) ->
    undefined;
cache(Options) ->
    {ok, Cache} = internetdata_cache:start_link(maps:get(max, Options, ?DEFAULT_CACHE_MAX),
                                                maps:get(ttl_ms, Options, ?DEFAULT_CACHE_TTL_MS)),
    Cache.

%% Blank counts as absent: it is what an unset `${{ secrets.X }}' interpolates
%% to, and sent, `Bearer' with nothing after it reads as a wrong key rather than
%% as none. httpc writes a header value out as given, so a control character
%% left inside would reach the wire with every call, and a CR LF would start a
%% header of its own. A key read from a file ends with a newline, which the trim
%% takes.
api_key(Options) ->
    case maps:get(api_key, Options, undefined) of
        Absent when Absent =:= undefined; Absent =:= false; Absent =:= nil ->
            undefined;
        Key ->
            Trimmed = trim_blank(key_text(Key)),
            case {Trimmed, lists:any(fun(C) -> C < 32 orelse C =:= 127 end, binary_to_list(Trimmed))} of
                {<<>>, _} -> undefined;
                {_, false} -> internetdata_key:wrap(Trimmed);
                {_, true} -> erlang:error({badarg, {api_key, control_character}})
            end
    end.

%% The base URL apart from its login, which is held as the key is. A login httpc cannot send
%% would fail every call, so it is refused here, without the URL.
base_url(Options) ->
    Url = try
        trim_slashes(bin(maps:get(base_url, Options, ?DEFAULT_BASE_URL)))
    catch
        %% The stack of a failed conversion holds the URL, and so any login.
        error:_ -> erlang:error({badarg, {base_url, not_text}})
    end,
    case internetdata_http:at_past_host(Url) of
        true -> erlang:error({badarg, {base_url, at_sign_not_written_as_percent_40}});
        false -> ok
    end,
    %% Before the login is judged: one with a port of six digits does not parse,
    %% which would read as a login the transport cannot send.
    case maps:is_key(http, Options) orelse internetdata_http:port_fits(Url) of
        true -> ok;
        false -> erlang:error({badarg, {base_url, port_out_of_range}})
    end,
    {Plain, Login, Sendable} = internetdata_http:split_login(Url),
    case Sendable orelse maps:is_key(http, Options) of
        false -> erlang:error({badarg, {base_url, unsendable_login}});
        true when Login =:= undefined -> {Plain, undefined};
        true -> {Plain, internetdata_key:wrap(Login)}
    end.

%% Refused here without the value: the `function_clause' or `badarg' of converting one that
%% is no text carries it into the crash report.
key_text(Key) ->
    try
        bin(Key)
    catch
        error:_ -> erlang:error({badarg, {api_key, not_text}})
    end.

trim_blank(<<C, Rest/binary>>) when C =:= $\s; C >= $\t, C =< $\r ->
    trim_blank(Rest);
trim_blank(Value) ->
    Size = byte_size(Value),
    case Size > 0 andalso binary:last(Value) of
        C when C =:= $\s; C >= $\t, C =< $\r -> trim_blank(binary:part(Value, 0, Size - 1));
        _ -> Value
    end.

%% Every one, not only the last: each path appended starts with its own `/', and
%% `//api/...' is another path, one the API answers with a redirect.
trim_slashes(<<>>) ->
    <<>>;
trim_slashes(Url) ->
    case binary:last(Url) of
        $/ -> trim_slashes(binary:part(Url, 0, byte_size(Url) - 1));
        _ -> Url
    end.

%% Loaded first: a library is seldom started, and an application that is not
%% loaded has no `vsn' to read.
user_agent() ->
    _ = application:load(internetdata),
    Version = case application:get_key(internetdata, vsn) of
        {ok, Vsn} -> list_to_binary(Vsn);
        undefined -> <<"dev">>
    end,
    <<"internetdata-erlang/", Version/binary>>.

bin(Value) when is_binary(Value) -> Value;
bin(Value) when is_list(Value) -> list_to_binary(Value).

%% The API answers an AS or a domain at an address's path, in a shape a lookup
%% cannot read, so anything else is refused before it costs three requests. A zone
%% is no part of the address, and OTP reads one on a link-local address alone.
is_address(Addr) ->
    case internetdata_bogon:strict(binary_to_list(internetdata_bogon:unzoned(Addr))) of
        {ok, _} -> true;
        {error, _} -> false
    end.

%% The text stays out of the message, which a visitor may have written into a forwarded header.
not_an_address() ->
    refused(<<"not an IP address: look up an AS with lookup_asn, and a domain with lookup_domain">>).

%% A tuple that is no address raises `badarg' naming it, as a malformed option
%% does in `new/1'.
address(Ip) when is_tuple(Ip) ->
    case inet:ntoa(Ip) of
        {error, einval} -> erlang:error({badarg, {ip, Ip}});
        Text -> list_to_binary(Text)
    end;
address(Ip) ->
    bin(Ip).
