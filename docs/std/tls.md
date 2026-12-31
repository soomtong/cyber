# tls

A TLS 1.3 and 1.2 client session that works on bytes, with the TLS of Zig's standard library. It owns no socket: the
program sends what the session gives and gives it what comes. So a fiber waits for its own socket as it does without
TLS, and a protocol that starts in clear text, such as PostgreSQL's `SSLRequest`, can turn private midway. Most
programs use it through a module: [postgres](postgres.md) does with `sslmode`, and [http](http.md) has its own HTTPS.

```cy
use net
use tls

fn main() -> !void:
    sock := net.connect('example.com', 443)!
    s := tls.client('example.com', {})!
    var got []byte = {}
    buf := []byte(16384, 0)
    while:
        step := s.handshake(got)!
        sock.write(step.out)!
        if step.done:
            break
        got = buf[0..sock.read(buf)!]
    sock.write(s.encrypt('GET / HTTP/1.1\r\nHost: example.com\r\nConnection: close\r\n\r\n'.to_bytes())!)!
    plain := s.decrypt(buf[0..sock.read(buf)!])!
    print(str(plain.data).split('\r\n')[0])          -- HTTP/1.1 200 OK
```

## API

| Name | What it does |
| --- | --- |
| `client(host, opts)` | A `Session` with the server `host`. `opts.verify` is `.full` (the default), `.ca` or `.none`; `opts.roots` is PEM text of the roots to trust instead of the system's. |
| `handshake(input)` | Adds the bytes from the server and goes on: a `Step` with the bytes to send and `done`. The first call takes none. |
| `encrypt(data)` | The records to send for `data`. |
| `decrypt(input)` | The plaintext of the whole records among the bytes so far, and whether the server closed the session. |
| `connected()`, `last_error()` | Whether the handshake ended, and the name of the last error. |

## Gotchas

A certificate that is not trusted, has expired or names another host is `error.Certificate`; an alert of the server is
`error.Alert`; bytes that are not TLS are `error.Protocol`. `last_error()` names the cause, such as
`CertificateHostMismatch`. `.ca` checks the chain but not the name, and `.none` checks nothing: the traffic is then
hidden from onlookers, not from a server in the middle.

The system's roots load once, at the first session that needs them. `roots` without a certificate is
`error.Unsupported`, never the system's roots. Windows does not take roots of its own yet: a chain that they do not sign
would fall to the system's trust there. TLS 1.2 takes only servers with RSA certificates
(ECDHE-RSA). There are no client certificates, no session resumption and no ALPN.

`decrypt` keeps the bytes of a record that is not whole for the next call, so give it what the socket read, as it
came. A failed handshake or decrypt leaves the session unusable.

WebAssembly has no TLS: `client` is `error.Unsupported`.

## See also

[postgres](postgres.md), [net](net.md) and [http](http.md).
