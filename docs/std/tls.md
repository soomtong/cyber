# tls

A TLS 1.3 and 1.2 client session that works on bytes, with the TLS client of Zig's standard library. It owns no socket: the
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
    -- The first records may hold no data, such as the tickets of TLS 1.3.
    var plain tls.Plain = s.decrypt({})!
    while plain.data.len() == 0 and !plain.closed:
        plain = s.decrypt(buf[0..sock.read(buf)!])!
    print(str(plain.data).split('\r\n')[0])          -- HTTP/1.1 200 OK
```

## API

| Name | What it does |
| --- | --- |
| `client(host, opts)` | A `Session` with the server `host`. `opts.verify` is `.full` (the default), `.ca` or `.none`; `opts.roots` is PEM text of the roots to trust instead of the system's. |
| `handshake(input)` | Adds the bytes from the server and goes on: a `Step` with the bytes to send and `done`. The first call takes none. |
| `encrypt(data)` | The records to send for `data`. |
| `decrypt(input)` | The plaintext of the whole records among the bytes so far, and whether the server closed the session. |
| `close()` | The close_notify alert to send before the socket closes. |
| `connected()`, `last_error()` | Whether the handshake ended, and the name of the last error, such as `TlsAlert(handshake_failure)`. |

## Gotchas

A certificate that is not trusted, has expired or names another host is `error.Certificate`; an alert of the server is
`error.Alert`; bytes that are not TLS are `error.Protocol`. `last_error()` names the cause, such as
`CertificateHostMismatch`. `.ca` checks the chain but not the name, and `.none` checks nothing: the traffic is then
hidden from onlookers, not from a server in the middle.

The system's roots load once, at the first session that needs them. `roots` without a certificate is
`error.Unsupported`, never the system's roots. A chain that roots of its own do not sign fails, on Windows too, where
a chain that the system's roots do not sign goes on to the system's trust. TLS 1.2 takes only servers with RSA certificates
(ECDHE-RSA). There are no client certificates: a server that asks for one,
as MySQL does, gets an empty Certificate message, which it takes unless it requires one. There is no session resumption
and no ALPN.

`decrypt` keeps the bytes of a record that is not whole for the next call, so give it what the socket read, as it
came. Records that came with the end of the handshake wait in the session: call `decrypt({})` before reading the socket
when the server speaks first. After an error, or after `close`, the session takes nothing more (`error.Protocol`). A
handshake longer than 256 KiB or than 64 attempts (a call that completes a record runs the handshake again from the start),
or with an empty record, is `error.Protocol`, and `handshake` after the end gives nothing to send.

A malformed certificate is `error.Certificate`, like one that is not trusted: Cyber keeps a copy of Zig's client and
certificate parser whose DER reader checks its bounds, and that takes as an issuer only a CA (basicConstraints, with
its path length). A leaf whose extKeyUsage leaves out serverAuth, a certificate with a critical extension that the
client does not apply, and an issuer with nameConstraints, which it does not apply either, are `error.Certificate` (with
`.none` all of them connect). A root must be a CA too, unless it is of version
1 or the very certificate of the server, pinned as its own root; its path length and extKeyUsage apply as well, and an
issuer whose extKeyUsage leaves out serverAuth signs no server. An alert without a name shows its number, such as `TlsAlert(99)`. A call after an error keeps the
first cause in `last_error()`. The name of `client` goes in SNI with every `verify`, except an
IP address, which RFC 6066 leaves out.

WebAssembly has no TLS: `client` is `error.Unsupported`.

## See also

[postgres](postgres.md), [net](net.md) and [http](http.md).
