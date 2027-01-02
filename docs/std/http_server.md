# http_server

An HTTP/1.1 server for a script: a gateway, a webhook receiver, a local test server. A handler is a function from a
`Request` to a `Response`. It is meant for a trusted network or to run behind a proxy that does TLS, such as nginx.
To send requests, use [http](http.md).

```cy
use http
use http_server
use net
use test
use url

fn handle(req &http_server.Request) -> !http_server.Response:
    if req.path == '/fail':
        return error.Broken
    q := url.parse_query(req.query)!
    return http_server.text('%{req.method} %{req.path} %{q.get('name') ?else 'nobody'}')

fn serve(l net.Listener, stop Future[void]) -> !void:
    http_server.serve(move l, handle, {stop: stop})!

fn client(base str, stop FutureResolver[void]) -> !void:
    -- The path arrives as it was sent: %20 is the URL encoding of a space. The query is one string.
    test.eq('GET /a%20b Ada L', http.get(base + '/a%20b?name=Ada+L')!.text()!)
    -- An error of the handler is logged to stderr and answered with 500.
    test.eq(500, http.get(base + '/fail')!.status)
    stop.complete()

l := net.listen('127.0.0.1', 0)!
base := 'http://127.0.0.1:%{l.port()}'
stop := FutureResolver.new(void)
scope |s|:
    s.start(serve, {move l, stop.future()})
    s.start(client, {base, stop})
```

## API

| Name | What it does |
| --- | --- |
| `serve(listener, handler, opts)` | Runs handlers as fibers on one thread. They can share state without locks. |
| `serve_parallel(listener, handler, opts)` | Runs each handler on a thread. For work that computes or may panic. |
| `Request` | `method`, `path`, `query`, `headers`, `body`, `remote` (the client's address), `header(name)`, `text()`, `cookie(name)`, `cookies()`. |
| `Response` | `status` (200), `headers`, `body` (bytes), `cookies`, `set_cookie(cookie)`, `delete_cookie(name)`, `stream`, `takeover` (`fn(conn, pending, Takeover)`). |
| `events(fn)`, `Stream`, `Event` | Server-sent events: `w.event(data)`, `w.event(Event{data, event, id, retry})`, `w.comment(text)`, `w.write(bytes)`, `w.stopping()`. |
| `Cookie`, `SameSite` | A cookie to set: `name`, `value`, `path`, `domain`, `max_age`, `secure`, `http_only`, `same_site`. |
| `csrf_token(secret, session)`, `csrf_verify(token, secret, session)` | A signed token against cross-site request forgery. |
| `text(body)`, `text(body, status)` | A `text/plain` response. |
| `json(value)`, `json(value, status)` | A JSON response. |
| `redirect(location)`, `redirect(location, status)` | A 302, or another 3xx. |
| `Options` | `signals`, `stop`, and limits on sizes, times and connections. |
| `mime.from_path(path)`, `encoding.escape_html(s)` | The type of a file to send, and text made safe for HTML. |

`cyber doc --api http_server` prints every signature.

## Gotchas

The server runs until something stops it. Pass `{signals: {.interrupt, .terminate}}` to finish the requests in
progress on Ctrl-C, or `stop` to end it from the program.

In `serve`, a panic in any handler ends the server, and a handler that computes for long keeps every request waiting.
`serve_parallel` answers a panic with 500 and goes on. Its handler cannot read a managed `global`. A closure works,
and the thread of each request gets a copy of what it captured, such as a table of routes in a `^Map`. A change to a
capture stays on that thread, so a counter in a capture does not add up.

Behind nginx, `req.remote` is the address of nginx. Read the client's from the header that nginx sets, such as
`X-Real-IP`, and only when `req.remote` is nginx: a client can send that header too. One process of `serve` uses one
CPU, so run one for each port and list them in an nginx `upstream` (the manual's [HTTP server](../docs.md#http-server)
has a systemd template).

To run `serve` and a client in one program, start both with `s.start` in a `scope`. The fibers of a `scope` run after
its body ends, so a `serve` written in the body keeps them from running.

`path` is not percent-decoded, and `query` is one string. Split the path at `/` first and then decode each part with
`url.decode_component`. Read the query with `url.parse_query`.

Header names in `req.headers` are lower case. `req.header(name)` accepts any case.

A `HEAD` request reaches the handler with `method` `'HEAD'`. The server leaves out the body of the response, but a
handler that answers only `'GET'` must accept `'HEAD'` itself.

`Response.body` is bytes. When you fill in a `Response` yourself, write `body: 'text'.to_bytes()`. A response that
sets `Content-Length`, `Transfer-Encoding` or `Connection`, or has a line break in a header, becomes a 500. `headers`
is a map, so a response has only one `Set-Cookie`.

The limits are on by default: a request body over 1 MiB is a 413 (`max_body_bytes`), a head over 16 KiB a 431, a body
that takes over 30 s a 408. A chunked request body is a 501. There is no TLS or router.

A response with `stream` is written as chunks after its head, by a function that runs in the fiber of the connection,
also in `serve_parallel`. `events(fn)` is one of server-sent events. A write fails when the client left; return that
error, and the server does not log it. A `HEAD` request gets the head alone. An event `id` or `event` with a line
break is `error.InvalidArgument`. The function runs on the server thread also in `serve_parallel`, so its panic ends
the server. For a WebSocket, use `websocket.upgrade`,
which answers with 101 and `takeover`. A `takeover` function gets a `Takeover` with the connection:
`stopping()`, and `on_stop(fn)`, which the server calls in a fiber of its own when it starts to stop.

`'127.0.0.1'` takes connections from this computer only. `'0.0.0.0'` exposes the server to the network, and nothing
checks who is calling unless the handler does.

## Real programs

- [examples/sensor_gateway.cy](../../examples/sensor_gateway.cy): answers from state that other fibers keep, and
  stops the other fibers of its scope when the server stops.

From [examples/sensor_gateway.cy](../../examples/sensor_gateway.cy):
```cy
fn handler(board ^Board) -> http_server.Handler:
    return fn(req &http_server.Request) -> !http_server.Response:
        if req.method != 'GET':
            return http_server.text('Only GET is allowed.\n', 405)
        if req.path == '/sensors':
            return http_server.json(&board.sensors)
        if req.path.strip_prefix('/sensors/') |part|:
            name := url.decode_component(part) !else part
            if board.sensors.get(name) |sensor|:
                return http_server.json(sensor)
        return http_server.text('Not found.\n', 404)
```

## See also

[HTTP server](../docs.md#http-server) in the manual, [http](http.md), [net](net.md), [url](url.md) and
[json](json.md).
