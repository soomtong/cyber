# websocket

WebSocket clients (RFC 6455): `connect` to a `ws://` or `wss://` URL, `send` text or bytes, and `recv` messages until
the server closes.

```cy
use websocket
use test

var diag websocket.Diag = {}
res := websocket.connect('ftp://example.com/', {}, &&diag)
test.eq(error.InvalidUrl, res.unwrap_error())
test.eq('Expected a `ws://` or `wss://` URL, found the scheme `ftp`.', diag.msg)
```

With a server:

```cy
use websocket

ws := websocket.connect('wss://echo.example.com/socket', {protocols: {'chat'}})!
ws.send('hello')!
while ws.recv()! |msg|:
    print(msg.text())
print(ws.close_code())
```

## API

| Name | What it does |
| --- | --- |
| `connect(url)`, `connect(url, opts)`, `connect(url, opts, &&diag)` | Opens a connection. `diag.msg` tells why a handshake failed. |
| `Options{headers, protocols, timeout, max_message, tls}` | Headers, subprotocols, the time to connect, the largest message (16 MiB), TLS trust. |
| `ws.send(text)`, `ws.send(bytes)` | A text or a binary message. |
| `ws.recv()` | The next `Message{kind, data}`, or `none` when the server closed. `msg.text()` gives the data as text. |
| `ws.ping()`, `ws.ping(bytes)` | A ping. `recv` drops the pong. |
| `ws.close()`, `ws.close(code, reason)` | A close frame, then the socket. |
| `ws.set_timeout(t)` | How long `recv` waits before `error.TimedOut`. |
| `ws.protocol()`, `ws.close_code()`, `ws.close_reason()` | The chosen subprotocol, and the close of the server. |
| `upgrade(req, handler)`, `upgrade(req, handler, opts)` | The side of a server: answers an `http_server` request and gives `handler` the connection. |
| `UpgradeOptions{protocols, max_message, origins, write_timeout}` | The subprotocols of the server in order of preference, the largest message, the origins that may connect, the time of a `send`. |

`cyber doc --api websocket` prints every signature.

A server:

```cy
use http_server
use websocket

fn chat(ws &&websocket.WebSocket) -> !void:
    while ws.recv()! |msg|:
        ws.send('echo ' + msg.text())!

fn handle(req &http_server.Request) -> !http_server.Response:
    return websocket.upgrade(req, chat)
```

## Gotchas

`recv` answers pings of the server, so a script that does not call `recv` for a long time does not answer them, and a
server may drop it. One connection is used by one fiber at a time: a fiber waiting in `recv` holds it, so another
cannot `send` meanwhile. To send and receive in turn, bound `recv` with `set_timeout` and send between the calls; a
message in pieces goes on after `error.TimedOut`.

`recv` gives `none` after a close frame of the server, and `error.Closed` when the connection ended without one
(`close_code()` is then 1006). When the client closes the connection for an error of the server (`error.Protocol`,
`error.TooLarge`), it sends the server a code such as 1002 and `close_code()` is also 1006. After an error, `recv` and
`send` give `error.Closed`.

`send(str)` sends text, which must be UTF-8; send bytes for binary data. A text message that the server sends is
checked to be UTF-8, and one that is not closes the connection with code 1007.

A message longer than `max_message` closes the connection with code 1009 and gives `error.TooLarge`. Raise it for
large messages; the limit keeps a server from filling the memory.

`close` takes 1000 or a code from 3000 to 4999. Sending its frame and waiting for that of the server take up to 2
seconds.

`set_timeout` is for `recv` alone; `send` waits as long as the OS lets it. The connection stays usable after
`error.TimedOut`.

Redirects are not followed, and extensions such as compression are not offered. A server that chooses a subprotocol
or an extension that the request did not offer fails the handshake.

On the side of a server, the handler runs in the fiber of the connection. When it returns the connection is closed
with 1000, and when it fails while the connection is open, with 1011 and a line in the log of the server. A client
frame without a mask closes the connection with 1002. A request that is not a WebSocket request gets 400, one of
another version 426, and one with an `Origin` of another site 403 unless `origins` lists it. `send` takes
`write_timeout` (30 s) at most. The handler runs on the server thread also in `serve_parallel`, so its panic ends the
server. When the server stops, it closes each open WebSocket with 1001 (Going Away): a `recv` that waits gets
`none` once the client answers, and a `send` is `error.Closed`, which ends the handler without a log line. A
handler that waits for something else is cancelled after `shutdown_timeout`.

The headers that the handshake sets (`Host`, `Upgrade`, `Connection`, `Sec-WebSocket-*`) cannot be in
`Options.headers`. The user and password of the URL become `Authorization: Basic`.
