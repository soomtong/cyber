# mime

Media types (MIME types) of files by their extension. Use it for the `Content-Type` of a file that a server sends or
that a request uploads.

```cy
use mime
use test

test.eq('text/html; charset=utf-8', mime.from_path('site/index.html'))
test.eq('image/png', mime.from_path('logo.PNG'))
test.eq('font/woff2', mime.from_ext('.woff2'))
test.eq('application/octet-stream', mime.from_path('data.bin'))
```

## API

| Name | What it does |
| --- | --- |
| `from_path(p)` | The type by the extension of the last part of `p`. |
| `from_ext(ext)` | The type of an extension, with or without its `.`. |

`cyber doc --api mime` prints every signature.

## Gotchas

`from_path` takes a path, not a URL. A query is part of the extension, so take it off first:

```cy
use mime
use test

test.eq('application/octet-stream', mime.from_path('/a.css?v=3'))
test.eq('text/css; charset=utf-8', mime.from_path('/a.css?v=3'.split_once('?').?.before))
```

Text types have `; charset=utf-8`, so the result goes into a header as it is. `application/json` has no charset, as
RFC 8259 defines none.

The table is in the module and does not read `/etc/mime.types`, so every machine gives the same answer. An unknown
extension is `application/octet-stream`, which a browser downloads. `.ts` is unknown, since TypeScript and MPEG
transport streams share it.

A server that sends files that users uploaded also sends `X-Content-Type-Options: nosniff`, and should not send an
upload as `.html` or `.svg` from its own origin: those run scripts in the browser.

## Real programs

No program in [examples](../../examples) uses `mime` yet.

## See also

[HTTP server](../docs.md#http-server) in the manual, [http_server](http_server.md), [http](http.md) and
[encoding](encoding.md) for `escape_html`.
