# coap

CoAP (RFC 7252) is the HTTP of small devices, over UDP. Use it to read and control sensors, to follow a resource that
changes, or to serve such devices. For web servers use [http](http.md).

```cy
use coap
use net
use test

fn handle(req &coap.Request) -> !coap.Response:
    if req.method == 'GET' and req.path == '/temp':
        return coap.text('21.5')
    return coap.Response{status: 404}

fn serve(sock net.UdpSocket, stop Future[void]) -> !void:
    coap.serve(move sock, handle, {stop: stop})!

fn client(base str, stop FutureResolver[void]) -> !void:
    res := coap.get(base + '/temp')!
    test.eq(205, res.status)        -- 2.05 Content, not 200.
    test.eq('21.5', res.text()!)
    test.eq(404, coap.get(base + '/none')!.status)
    stop.complete()

sock := net.udp_bind('127.0.0.1', 0)!
base := 'coap://127.0.0.1:%{sock.port()}'
stop := FutureResolver.new(void)
scope |s|:
    s.start(serve, {move sock, stop.future()})
    s.start(client, {base, stop})
```

## API

| Name | What it does |
| --- | --- |
| `get(url)`, `request(method, url, opts)` | One request. `GET`, `POST`, `PUT`, `DELETE`, `FETCH`, `PATCH`, `IPATCH`. |
| `connect(url)` | A `Client` with one socket, to send more than one request to a server. |
| `observe(url)` | An `Observation`. `next()` returns each new state of a resource. |
| `res.status`, `res.ok()`, `res.text()`, `res.cbor(T[, opts])` | The status, whether it is 2.xx, and the payload. |
| `serve(sock, handler, opts)` | A server: a function from a `Request` to a `Response`. |
| `req.text()`, `req.cbor(T)`, `req.cbor(T, opts, &&diag)` | The payload of a request; `opts` as for `cbor.decode`. |
| `text(body)`, `text(body, 400)`, `cbor(value)` | Responses with their content format. |
| `Notifier.new(paths)`, `news.changed(path)` | Lets clients observe the paths of a server. |
| `decode(data)`, `msg.encode()` | The messages alone, for your own socket. |

`cyber doc --api coap` prints every signature.

## Gotchas

`status` is the class and the detail as one number: 205 (Content), 204 (Changed), 404. There is no 200, so test
`res.ok()` or the number you expect. A response of a handler is 205 unless you set `status`.

Any status is a `Response`, also 404 and 500. An error means that no usable response came.

A server that is not there is `error.TimedOut`, never `error.ConnectionRefused`, after up to 93 seconds by default.
Give `{timeout: time.seconds(10)}`. A lost message is sent again, up to 4 times.

`payload` is bytes: write `{payload: 'on'.to_bytes()}`, or `cbor.encode(value)!` with `content_format: coap.Cbor`.

A large response comes in blocks, which are joined up to 1 MiB (`max_payload`), then `error.TooLarge`.

The messages are not encrypted, and anyone in the network can answer in place of the server. `coaps`, multicast
addresses and `255.255.255.255` are `error.Unsupported` in a request. Query a multicast group with `net` and `decode`.

The URL is `coap://host[:port]/path?query`, with port 5683 by default. A name uses the first of its addresses.

A handler runs in a fiber on one thread, as in `http_server.serve`: a panic ends the server, and computing keeps every
request waiting. A large `GET` goes out in blocks and runs the handler once for each block.

To be found on the local network, the server socket must join the group: `sock.join_group('224.0.1.187')!` on a socket
bound to `'0.0.0.0'`.

`observe` returns `none` from `next` when the server does not let the resource be observed, or after an error response.
It can skip states that change faster than the program reads. A server offers observation only with a `notifier`, and
`news.changed(path)` panics for a path that the `Notifier` was not made with.

In a `scope`, start `coap.serve` with `s.start`, not in the body of the block, or the other fibers never run.

WebAssembly has no UDP: requests are `error.Unsupported`.

## Real programs

- [examples/sensor_gateway.cy](../../examples/sensor_gateway.cy): observes sensors that send CBOR, retries after a
  failure, and serves their state over HTTP. It also has a pretend sensor with a `Notifier`.

From [examples/sensor_gateway.cy](../../examples/sensor_gateway.cy):
```cy
fn follow(board ^Board, name str, uri str) -> !void:
    obs := coap.observe(uri, {accept: coap.Cbor, timeout: time.seconds(20)})!
    while obs.next()! |res|:
        if !res.ok():
            eprint('%{name}: the sensor answered with %{res.status}')
            board.sensors[name].online = false
            return
        board.sensors[name] = {climate: res.cbor(Climate)!, online: true}
```

## See also

[CoAP](../docs.md#coap) in the manual, [cbor](cbor.md), [net](net.md) and [http_server](http_server.md).
