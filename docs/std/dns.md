# dns

DNS queries for the records that `net.resolve` does not give: mail servers (`mx`), text records (`txt`), services
(`srv`), aliases (`cname`), name servers (`ns`) and the names of an address (`reverse`).

```cy
use dns
use test

test.eq('4.3.2.1.in-addr.arpa', dns.reverse_name('1.2.3.4')!)
test.eq([]str{'10.0.0.1', '::1'}, dns.resolv_servers('nameserver 10.0.0.1\nnameserver ::1\n'))
test.assert(dns.servers().len() > 0)
```

A query needs a network, so the example above does not send one. With a network:

```cy
use dns

for dns.mx('gmail.com')! |m|:
    print('%{m.pref} %{m.host}')
print(dns.txt('example.com')!)
print(dns.reverse('8.8.8.8')!)
```

## API

| Name | What it does |
| --- | --- |
| `mx(name)` | `[]Mx{host, pref}`, by `pref`. |
| `txt(name)` | The text records, the strings of each joined. |
| `srv(name)` | `[]Srv{target, port, priority, weight}`, by `priority` and then by `weight` from high to low. |
| `cname(name)` | The name that `name` is an alias of, or `none`. |
| `ns(name)`, `a(name)`, `aaaa(name)` | Name servers, IPv4 and IPv6 addresses. |
| `reverse(ip)`, `reverse_name(ip)` | The names of an address, and the `in-addr.arpa` or `ip6.arpa` name that holds them. |
| `query(name, type)`, `query(name, code)` | Every record of the answer as `Record{name, kind, code, ttl, value}`, with `value` as `dig` writes it. A type this module does not know goes by its number (65 for HTTPS). |
| `servers()`, `resolv_servers(text)` | The servers of the system, and those of the text of a `resolv.conf`. |
| `Options{servers, timeout, attempts, tcp}` | The last argument of each query. |

`cyber doc --api dns` prints every signature.

## Gotchas

A name that does not exist is `error.HostNotFound`. A name that exists without records of the type gives an empty
list, and `cname` gives `none`.

A name is absolute. The search domains of `/etc/resolv.conf` are not added, so `dns.a('printer')` asks for the
top-level name `printer`. A name of another script needs its `xn--` form, or it is `error.InvalidName`.

`net.resolve` and `dns.a` can differ: `net.resolve` asks the system, which reads `/etc/hosts` and its cache. Use
`net.resolve` to connect to a host.

Names in answers have no final dot, and a byte that is not printable, or a dot inside a label, is written as `dig`
writes it (`\001`, `\.`). `txt` gives the bytes of a record as they are, which may not be UTF-8.

`Options.servers` takes addresses, not names: `'dns.example'` is `error.InvalidArgument`. A port other than 53 goes
after the address (`'127.0.0.1:5353'`, `'[::1]:5353'`).

The servers of Windows are the IPv4 and IPv6 servers of the adapters that are up, by the metric of the adapter as
Windows orders them, each once. A VPN adapter without a gateway, as WireGuard makes, counts too; Go leaves it out.
The `fec0::` addresses that Windows lists when no IPv6 server is set are left out, and a link-local server has the
number of its interface as its zone (`fe80::1%12`). With no servers, `127.0.0.1` and
`::1` are asked, as Go does.

A server that fails or does not answer passes the query to the next one. `timeout` is for each server each time, and
covers its UDP query, a second query without EDNS and one over TCP together, so the longest wait is
`timeout * attempts * servers`. When every server fails, the error is the answer of one that answered
(`error.ServerFailure`) rather than the silence of another (`error.TimedOut`).

A system server that cannot be read, such as `nameserver 10.0.0.1.55` of some macOS files, is left out. A link-local
server keeps its zone (`fe80::1%en0`).
