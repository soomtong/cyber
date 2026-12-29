# http

Sends HTTP and HTTPS requests: `get` a page, `request` with another method, headers and a body, or `download` to a
file. To answer requests, use [http_server](http_server.md). To take a URL apart or build a query, use [url](url.md).

```cy
use http
use http_server
use net
use test

fn handle(req &http_server.Request) -> !http_server.Response:
    if req.path == '/hello':
        return http_server.text('hi')
    return http_server.text('not found', 404)

fn serve(l net.Listener, stop Future[void]) -> !void:
    http_server.serve(move l, handle, {stop: stop})!

fn client(base str, stop FutureResolver[void]) -> !void:
    res := http.get(base + '/hello')!
    test.eq(200, res.status)
    test.eq('hi', res.text()!)
    test.eq('text/plain; charset=utf-8', res.header('Content-Type').?)

    -- A 404 is a response, not an error.
    gone := http.get(base + '/gone')!
    test.eq(404, gone.status)
    test.eq(false, gone.ok())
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
| `get(url)`, `get(url, opts)` | Sends a `GET` and returns a `Response`. |
| `request(method, url, opts)` | `GET`, `POST`, `PUT`, `DELETE`, `HEAD`, `PATCH` or `OPTIONS`, in upper case. |
| `download(url, path, opts)` | Writes the body of a 2xx response to `path` without holding it in memory. |
| `Options` | `timeout`, `headers`, `body`, `redirects` (10), `proxy`. |
| `res.status`, `res.ok()`, `res.reason` | The status code, whether it is 2xx, and its text. |
| `res.body`, `res.text()`, `res.header(name)` | The bytes, the body as UTF-8 text, and one header. |
| `res.url`, `res.redirects` | Where the response came from, and the redirects on the way. |

`cyber doc --api http` prints every signature.

## Gotchas

There is no time limit unless you give one. A server that never answers keeps the program waiting. Set
`{timeout: time.seconds(10)}`. It covers the whole request, from connecting to the end of the body.

There is no size limit on the body of `get` and `request`. A large body, or a small compressed one that unpacks to a
large one, is all held in memory. For a large file, use `download`.

A 404 or a 500 is not an error, as in Python's `requests`, unlike `urllib`. Check `res.ok()`. An error means that no
usable response came, such as `error.ConnectionRefused`, `error.TimedOut` or `error.TlsFailed`.

`download` also returns a 404 as a `Response` and leaves the file alone. Check `res.ok()` before you read the file.

A request without `body` has no `Content-Length`, also a `POST`. A server that insists on one answers 411, so pass
`body: ''`.

A request with a body does not follow redirects: the 3xx comes back as the response. Without a body, a `POST` that
gets a 301, 302 or 303 goes on as a `GET`.

`Authorization`, `Proxy-Authorization` and `Cookie` are dropped after a redirect to another scheme, host or port. A
header of your own, such as `X-Api-Key`, is sent to wherever the redirects lead. Use `redirects: 0` when it must not.

The URL must be encoded. A space or a control character is `error.InvalidUrl`, so build a query with `url.Query`.
A URL without `http://` or `https://` is also `error.InvalidUrl`, and so is an IPv6 address (`http://[::1]/`), which
is not supported yet.

Requests use the proxy of the environment (`https_proxy`, `http_proxy`, `all_proxy`, `no_proxy`), except for
`localhost` and loopback addresses. `HTTP_PROXY` in capitals is not read. `proxy: ''` turns the proxy off.

There is no option to skip the check of a certificate. A certificate that is not trusted is `error.TlsFailed`.

A response head over 8 KiB, for example with very large cookies, is `error.BadResponse`.

Each request opens a new connection. There is no session, cookie jar or connection reuse.

To send several requests at once, `spawn http.get(url)` each one and `await` the futures.

## Real programs

- [examples/site_checker.cy](../../examples/site_checker.cy): checks sites at once, times them and names the errors.
- [examples/ip_country.cy](../../examples/ip_country.cy): downloads five large files in parallel with a time limit.
- [examples/sensor_gateway.cy](../../examples/sensor_gateway.cy): asks its own HTTP server from a fiber.
- [examples/network/site_checker.cy](../../examples/network/site_checker.cy): the same monitor with `scope` fibers.

From [examples/site_checker.cy](../../examples/site_checker.cy):
```cy
fn check(url str, timeout time.Duration) -> Check:
    start := time.monotonic()
    res := http.get(url, {timeout: timeout}) !else |err|:
        return Check{url: url, took: time.monotonic() - start, status: 0, reason: failure(err), redirects: {}}
    return Check{url: url, took: time.monotonic() - start, status: res.status, reason: res.reason,
        redirects: res.redirects}
```

## See also

[HTTP requests](../docs.md#http-requests) in the manual, [http_server](http_server.md), [url](url.md),
[json](json.md) and [retry](retry.md).
