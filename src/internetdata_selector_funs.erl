%% @doc The selectors `internetdata_selectors' builds from a setting of yours, made here
%% so a middleware core kept while newer versions of the library are loaded can still
%% call them.
%%
%% Nothing else belongs in this module: a fun dies once two newer versions of the module
%% that made it are loaded, so this one has to compile the same from one release to the
%% next. What each selector does is in `internetdata_selectors', called by name.
%% @private
-module(internetdata_selector_funs).

-export([xff/1, header/1, proxy_protocol/1]).

-spec xff(non_neg_integer()) -> internetdata_selectors:selector().
xff(Depth) ->
    fun(View) -> internetdata_selectors:from_xff(Depth, View) end.

-spec header(binary()) -> internetdata_selectors:selector().
header(Name) ->
    fun(View) -> internetdata_selectors:from_header(Name, View) end.

-spec proxy_protocol([tuple()]) -> internetdata_selectors:selector().
proxy_protocol(Ranges) ->
    fun(View) -> internetdata_selectors:from_proxy_protocol(Ranges, View) end.
