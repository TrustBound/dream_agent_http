-module(dream_agent_http_sse_fixture).
-export([free_port/0, receive_events/3]).

free_port() ->
    {ok, Listener} = gen_tcp:listen(0, [{ip, {127,0,0,1}}]),
    {ok, Port} = inet:port(Listener),
    ok = gen_tcp:close(Listener),
    Port.

%% Read the real HTTP/1.1 chunk stream until the client disconnects after
%% the requested events, or until the server ends a refused subscription.
receive_events(Port, Request, Count) ->
    {ok, Socket} = gen_tcp:connect({127,0,0,1}, Port,
        [binary, {active,false}, {packet,line}], 2000),
    try
        ok = gen_tcp:send(Socket, Request),
        {ok, <<"HTTP/1.1 200 ", _/binary>>} = gen_tcp:recv(Socket, 0, 2000),
        headers(Socket),
        chunks(Socket, Count, <<>>)
    after
        gen_tcp:close(Socket)
    end.

headers(Socket) ->
    case gen_tcp:recv(Socket, 0, 2000) of
        {ok, <<"\r\n">>} -> ok;
        {ok, _Header} -> headers(Socket)
    end.

chunks(_Socket, {some, 0}, Bytes) -> Bytes;
chunks(Socket, Count, Bytes) ->
    case gen_tcp:recv(Socket, 0, 2000) of
        {error, closed} -> Bytes;
        {ok, <<"0\r\n">>} -> Bytes;
        {ok, Line} ->
            [Hex, <<>>] = binary:split(Line, <<"\r\n">>),
            Size = binary_to_integer(Hex, 16),
            ok = inet:setopts(Socket, [{packet,raw}]),
            {ok, <<Frame:Size/binary,"\r\n">>} = gen_tcp:recv(Socket, Size+2, 2000),
            ok = inet:setopts(Socket, [{packet,line}]),
            chunks(Socket, remaining(Count), <<Bytes/binary, Frame/binary>>)
    end.

remaining(none) -> none;
remaining({some, N}) -> {some, N-1}.
