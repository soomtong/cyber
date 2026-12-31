# net

TCP connections, Unix domain sockets, UDP and IP addresses. Use it for protocols of your own and for those without a
module. For web requests use [http](http.md), for a web server [http_server](http_server.md), and for CoAP
[coap](coap.md).

```cy
use net
use test
use time

fn echo(l net.Listener) -> !void:
    conn := l.accept()!
    conn.write(conn.read_all()!.span())!

fn client(port int) -> !void:
    conn := net.connect('127.0.0.1', port, {timeout: time.seconds(5)})!
    conn.set_timeout(time.seconds(5))!
    conn.write('hello')!
    conn.close_write()!              -- The other side now reads to the end, and can still answer.
    test.eq('hello', str(conn.read_all()!))

l := net.listen('127.0.0.1', 0)!     -- Port 0 picks a free port.
port := l.port()
scope |s|:
    s.start(echo, {move l})
    s.start(client, {port})
```

## API

| Name | What it does |
| --- | --- |
| `connect(host, port)`, `connect(host, port, {timeout: d})` | A TCP `Conn` to a name or an address. |
| `listen(host, port)` | A `Listener`. `accept()` returns a `Conn`, and `port()` the port. |
| `conn.read(buf)`, `conn.read_all()`, `conn.write(data)` | What has arrived, all until the end, and all of `data`. |
| `conn.try_read(buf)` | What has arrived without waiting: `none` when nothing has. |
| `conn.peer()` | The address of the other side, as a `HostPort`. |
| `conn.set_timeout(d)`, `conn.close_write()`, `conn.close()` | A limit for each wait, the end of writing, and close. |
| `connect_unix(path)`, `listen_unix(path)` | The same `Conn` and `Listener` over a Unix domain socket. |
| `udp_bind(host, port)` | A `UdpSocket` with `send_to`, `recv_from`, `join_group` and `set_multicast`. |
| `resolve(name)` | The IPv4 and IPv6 addresses of a host, as text. |
| `split_host_port(s)`, `join_host_port(host, port)` | Reads and writes `host:port`, with `[::1]:80` for IPv6. |
| `parse_ip(s)`, `parse_prefix(s)` | An `IpAddr` that compares and steps, and a network that `contains` it. |

`cyber doc --api net` prints every signature.

## Gotchas

There is no time limit unless you give one. `connect` waits as long as the system does, often more than a minute, and
`read`, `write` and `accept` wait without end.

`connect({timeout: d})` limits only the connecting. Set `conn.set_timeout(d)` too for the reads and writes. That limit
is for each wait, not for the whole exchange, so a peer that sends one byte at a time can keep `read_all` going.
`set_timeout` of zero is `error.InvalidArgument`.

`read` returns what has arrived, which can be less than the message that was sent. TCP has no message boundaries. Read
until your own delimiter or length, use `io.Scanner` for lines, or use `read_all` when the peer closes.

`read` returns 0 at the end of the connection. It is not an error.

```cy
use net
use test

l := net.listen('127.0.0.1', 0)!
conn := net.connect('127.0.0.1', l.port())!
peer := l.accept()!
peer.write('ab')!
peer.close()
buf := [16]byte(0)
test.eq(2, conn.read(buf[..])!)
test.eq(0, conn.read(buf[..])!)
```

`read_all` and an `io.Scanner` line without a limit have no size limit. For input from outside, pass a limit, such as
`lines.next_line(1000)`.

A write to a peer that is gone is `error.BrokenPipe` or `error.ConnectionReset`, and it can succeed once before that.
The program does not die of `SIGPIPE`.

A `close` while the peer's bytes are unread resets the connection, which can cut off what you wrote last. Call
`close_write` and read to the end first.

`Conn`, `Listener` and `UdpSocket` are `NoCopy`: hand one to a fiber with `move`. They close when they go out of
scope.

`'localhost'` in `listen` or `udp_bind` binds only one of its addresses, often `::1`. Use `'127.0.0.1'` for this
computer and `'0.0.0.0'` for every IPv4 network.

`listen_unix` fails with `error.AddressInUse` when the file is there, even from an earlier run, and `close` leaves the
file. Remove it with `os.remove_file`. A path is at most 103 bytes on macOS and 107 elsewhere.

UDP does not tell that nobody listens, and datagrams can be lost: give `recv_from` a time limit with `set_timeout`. A
datagram longer than the buffer is cut, which `truncated` tells, without an error. A buffer of 65535 bytes holds any.

For multicast, bind to `'0.0.0.0'` (IPv4) or `'::'` (IPv6) and name the interface in `join_group` on a computer with
several networks.

`parse_ip` rejects a zone (`fe80::1%en0`) and a leading zero (`01.2.3.4`) with `error.InvalidArgument`.

In a fiber, a wait on a socket or a name lets the other fibers run. A `spawn` gets a new handle to the same socket, and
`set_timeout` belongs to the handle.

WebAssembly has no sockets: the functions return `error.Unsupported`.

## Real programs

- [examples/whois.cy](../../examples/whois.cy): a TCP client with time limits, and a pretend server on a free port.
- [examples/port_scanner.cy](../../examples/port_scanner.cy): sorts connect errors into closed and filtered.
- [examples/ip_country.cy](../../examples/ip_country.cy): `IpAddr` ranges, prefixes and a binary search.
- [examples/site_checker.cy](../../examples/site_checker.cy): reads request lines from a `Conn` with `io.Scanner`.
- [examples/network/port_scanner.cy](../../examples/network/port_scanner.cy): the same scan with fibers.

From [examples/whois.cy](../../examples/whois.cy):
```cy
fn ask(server &net.HostPort, query str) -> !str:
    conn := net.connect(server.host, server.port, {timeout: Timeout})!
    conn.set_timeout(Timeout)!
    conn.write(query + '\r\n')!
    return str(conn.read_all()!)
```

From [examples/port_scanner.cy](../../examples/port_scanner.cy):
```cy
    conn := net.connect(address, port, {timeout: timeout}) !else |err|:
        state := switch err:
            case error.ConnectionRefused, error.ConnectionReset => State.closed
            case error.TimedOut, error.Unreachable => State.filtered
            else => State.failed
```

## See also

[TCP connections](../docs.md#tcp-connections), [Unix sockets and UDP](../docs.md#unix-sockets-and-udp),
[IP addresses](../docs.md#ip-addresses) and [Sockets in a fiber](../docs.md#sockets-in-a-fiber) in the manual,
[io](io.md) and [url](url.md).
