# url

Reads a URL into its parts, resolves a link against a page, and percent-encodes text. Use it to build a query string
or a path segment safely. It does not send anything: see [http](http.md) for requests.

```cy
use test
use url

u := url.parse('https://user@example.com:8080/docs/a%20b?q=cyber+lang&page=2#top')!
test.eq('https', u.scheme)
test.eq('example.com', u.host.?)
test.eq(8080, u.port.?)
test.eq('/docs/a%20b', u.path)
test.eq('cyber lang', u.params()!.get('q').?)
test.eq('https://user@example.com:8080/img/logo.png', str(u.join('../img/logo.png')!))

var q url.Query = {}
q.add('q', 'rock & roll')
test.eq('q=rock+%26+roll', q.text())
test.eq('a%2Fb%20c', url.encode_component('a/b c'))
```

## API

| Name | What it does |
| --- | --- |
| `parse(text)` | A `Url`: `scheme`, `user`, `password`, `host`, `port`, `path`, `query`, `fragment`. |
| `u.text()`, `print(u)` | The URL as text. A `Url{...}` literal builds one. |
| `u.join(ref)` | Follows a link from `u`, as a browser does. |
| `u.port_or_default()` | The port, or 80, 443 or 21 from the scheme. |
| `u.params()`, `parse_query(text)` | The pairs of a query, decoded. |
| `Query` | `get`, `get_all`, `has`, `add`, `set`, `remove`, `text`. |
| `encode_component(s)`, `decode_component(s)` | `%XX` for one part of a URL. |

`cyber doc --api url` prints every signature.

## Gotchas

`parse` accepts references without a scheme, so it does not check that you have a URL. Without `//`, the text before
the first `:` is a scheme: `localhost:8080` has the scheme `localhost` and no host, and `example.com/x` is only a path.

```cy
use test
use url

a := url.parse('localhost:8080')!
test.eq('localhost', a.scheme)
test.eq(true, a.host == none)
b := url.parse('example.com/x')!
test.eq(true, b.host == none)
test.eq('example.com/x', b.path)
```

The parts stay percent-encoded, unlike `params()`. Decode `path` with `decode_component`, segment by segment, so that
`%2F` does not turn into a separator.

`+` means a space only in a query. `params()` and `parse_query` decode it, and `decode_component` leaves it as it is.

`encode_component` encodes `/`, `?`, `&` and `=` too. Use it on one segment or value, not on a whole URL or path.
`Query.text()` writes a space as `+`, and `encode_component` writes `%20`.

A field of a `Url` literal is written as it is. Encode what comes from outside first: `query: q.text()` and
`path: '/items/' + url.encode_component(name)`.

`parse` rejects a space or a control character with `error.InvalidCharacter`. Unlike a browser, it does not encode it.

The scheme is made lower case, and the host is not. Compare hosts with `lower()`.

`port` is `none` when the URL names none, so use `port_or_default()` to connect. An IPv6 `host` has no brackets:
`net.join_host_port` adds them.

`Query.get` returns the first value of a name. Use `get_all` for a name that is there more than once. `add`, `set` and
`remove` change a `var` query.

`join` with a base that has no `/` at the end replaces the last segment: `join('c')` on `/a/b` is `/a/c`.

`params()` decodes, so it can fail with `error.InvalidEscape` for a `%` without two hex digits or for bytes that are
not UTF-8. `parse` itself does not look at the escapes.

## Real programs

- [examples/sensor_gateway.cy](../../examples/sensor_gateway.cy): decodes a segment of a request path into a sensor
  name.

From [examples/sensor_gateway.cy](../../examples/sensor_gateway.cy):
```cy
        if req.path.strip_prefix('/sensors/') |part|:
            name := url.decode_component(part) !else part
            if board.sensors.get(name) |sensor|:
                return http_server.json(sensor)
```

## See also

[URLs](../docs.md#urls) in the manual, [http](http.md), [http_server](http_server.md) and [net](net.md).
