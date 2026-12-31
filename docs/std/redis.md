# redis

A client of Redis and of servers that speak its protocol, such as Valkey. Use it for the sessions, caches, counters,
locks, queues and channels of a backend, or to look at a server from a script. It speaks RESP3 and falls back to RESP2
for Redis before 6. A server lends connections to its handlers from a `Pool`.

```cy
use redis
use time

fn main() -> !void:
    r := redis.connect('redis://127.0.0.1:6379', {timeout: time.seconds(5)})!
    r.set('greeting', 'hello')!
    print(r.get('greeting')!.?)                          -- hello
    print(r.incr('visits')!)                             -- 1, then 2, ...
    _ = r.expire('visits', time.hours(24))!
    if r.set('lock:job', 'me', {nx: true, ttl: time.seconds(30)})!:
        print('got the lock')
    v := r.call({'ZADD', 'board', '12.5', 'ann'})!       -- Any command, with the reply as a `Value`.
    print(v.text())                                      -- (integer) 1
```

## API

| Name | What it does |
| --- | --- |
| `connect(url)`, `connect(url, opts)` | A `Client`: one connection. `opts` has `timeout`, `protocol` (3 or 2), `name` and `reconnect`. |
| `pool(url, opts)`, `pool.get()` | A `Pool` of connections for the fibers of a thread, and a `Client` lent until it goes out of scope. |
| `pool.stats()`, `pool.close()` | How many connections are open and idle, and closing them. |
| `get`, `get_bytes`, `set`, `del`, `exists`, `incr`, `expire`, `ttl` | Keys and counters, with Cyber types: `get` gives `?str`. |
| `hget`, `hset`, `hdel`, `hgetall` | Hashes. `hgetall` gives a `Map[str, str]`. |
| `lpush`, `rpush`, `lpop`, `rpop`, `lrange` | Lists. |
| `blpop(keys, wait)`, `brpop(keys, wait)` | The first element of a list, waiting on the server up to `wait`: `?Popped`. |
| `keys(pattern)`, `ping()`, `publish(channel, message)` | `keys` goes over the keys with `SCAN`. |
| `call(args)` | Any command, as `{'HSET', 'k', 'f', 'v'}`, with its reply as a `Value`. An error of the server is `Value.error`. |
| `call(args, timeout)` | A command with a time of its own for its reply, such as `XREAD BLOCK`. |
| `pipeline(cmds)`, `transaction(cmds)` | Commands together, or as one between `MULTI` and `EXEC`. |
| `subscribe`, `psubscribe`, `unsubscribe`, `punsubscribe`, `next_message` | Channels. |
| `Value.as_str()`, `as_int()`, `as_float()`, `as_map()`, `as_array()`, `text()` | Reading a reply of either protocol. |
| `last_error()`, `reconnect()`, `close()`, `protocol()` | The text of the last server error, and the connection. |

`cyber doc --api redis` prints every signature.

## Gotchas

The URL is `redis://[user:password@]host[:port][/db]` or `unix:///path?db=1&password=...`, with `%` escapes in the
password. There is no TLS: `rediss://` is `error.Unsupported`.

A function with a Cyber type turns an error of the server into a failure: `error.WrongType` for a key of another kind,
`error.Auth`, `error.NoPermission`, `error.NoScript`, `error.ReadOnly`, `error.Busy`, and `error.Reply` for the rest.
`r.last_error()` has the whole text. `call`, `pipeline` and `transaction` do not fail for it: the reply is
`Value.error`.

When the connection breaks, bytes come that are not a reply, or a reply is later than `timeout`, the command fails and
the next command connects again, with the subscriptions. A failed command is never sent again, since it may have run.
A break while a `WATCH` or a `MULTI` holds, or after `SELECT`, `AUTH` or `CLIENT SETNAME`, keeps the client closed
instead, since a new connection would lose that silently. So does `{reconnect: false}` after any break: every command
is then `error.Closed` until `r.reconnect()`. `timeout` counts for a whole reply. `blpop` and `brpop` add their `wait`
to it, and `call(args, timeout)` gives a command a time of its own. Without `timeout` the client waits as long as it
takes.

One client is one connection, used by one fiber at a time. The handlers of `http_server.serve` take one from a `Pool`
for each request:

```cy
use http_server
use net
use redis

fn handler(pool redis.Pool) -> http_server.Handler:
    return fn(req &http_server.Request) -> !http_server.Response:
        r := pool.get()!
        return http_server.text('%{r.incr('hits')!}')

fn main() -> !void:
    pool := redis.pool('redis://127.0.0.1', {size: 20})!
    http_server.serve(net.listen('127.0.0.1', 8080)!, handler(pool), {})!
```

`pool.get()` waits in a fiber for a connection when all `size` are lent, up to `wait`, then `error.Exhausted`. The
fibers that wait are served in the order they came, as soon as a connection comes back. Outside of a fiber it fails at
once. A connection after `SELECT`, `AUTH`, `CLIENT SETNAME`, an open `MULTI` or `WATCH`, or a subscription does not go
back to the pool, nor one whose reply was not read because its fiber was cancelled: it is closed, so the next request
never gets another database, user or reply. A pool sent to another thread (`serve_parallel`, `spawn`) is a new, empty
one there. `examples/api_cache.cy` is a gateway with a cache and a rate limit in Redis.

A reply differs between the protocols: a hash is a `map` in RESP3 and a flat `array` in RESP2, a score a `double` or
text. `as_map` and `as_float` read both, and so do the functions with Cyber types.

`call` does not take `SUBSCRIBE` and the other commands of channels, `HELLO`, `RESET`, `MONITOR`, `SYNC`, `PSYNC`,
`CLIENT REPLY`, `QUIT`, `CLIENT TRACKING` and `CLIENT CACHING`: `error.InvalidArgument`. With RESP2 a client that
subscribed takes no other commands (`error.Subscribed`), so keep one client for the channels.

`transaction` sends `MULTI` alone first. After `r.call({'WATCH', key})!` it is `error.Aborted` when another client
changed the key, and nothing ran.

`next_message` waits without `timeout`. `next_message(timeout)` returns `none` when nothing came, and the client stays
open. At most 10000 messages wait to be read, and the oldest is dropped past that.

WebAssembly has no sockets: `connect` is `error.Unsupported`.

## See also

[Redis](../docs.md#redis) in the manual, [net](net.md), [http_server](http_server.md) and [retry](retry.md).
