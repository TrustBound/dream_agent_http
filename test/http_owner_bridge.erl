-module(http_owner_bridge).
-export([exchange/1]).

%% Private test channel to the PostgreSQL owner fixture.
exchange(Request) ->
    ok = io:format("~ts~n", [Request]),
    unicode:characters_to_binary(string:trim(io:get_line(""))).
