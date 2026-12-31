use net
use os
use time
use url

--| A client of Redis and of servers that speak its protocol, such as Valkey, KeyDB and Dragonfly. It speaks RESP3 when
--| the server knows it (Redis 6 and later) and RESP2 otherwise.
--|
--| ```cy
--| use redis
--| use time
--|
--| r := redis.connect('redis://127.0.0.1:6379')!
--| r.set('greeting', 'hello')!
--| print(r.get('greeting')!.?)                       --> hello
--| n := r.incr('visits')!
--| _ = r.expire('visits', time.minutes(10))!
--| _ = r.set('lock', 'me', {nx: true, ttl: time.seconds(30)})!
--| v := r.call({'HSET', 'user:1', 'name', 'Ann'})!   -- Any command, with the reply as a `Value`.
--| ```
--|
--| A function such as `get` turns an error reply of the server into a failure: `error.WrongType` for a key of another
--| kind, `error.Reply` for most others. `last_error()` has the text of the server. `call`, `pipeline` and `transaction`
--| give error replies as `Value.error` instead, and fail only when the connection does.
--|
--| A `Client` is one connection. Commands go one after another, so two fibers cannot use one client together: a server
--| lends one to each request from a `Pool`. When the connection breaks (an `os.Error`, bytes that are not a reply, or a
--| reply that was too late), the command fails and the next one connects again (`Options.reconnect`). A command that
--| failed is not sent again, since it may have run. A command that waits on the server, such as `BLPOP`, must end
--| before `Options.timeout`.
--|
--| There is no TLS (`rediss://`): put the server on this computer or in a trusted network, or use a tunnel.

--| The port of a URL without one.
const Port = 6379

--| Replies stop with `error.BadReply` when arrays, maps and sets nest deeper than this.
const MaxDepth = 64

--| The longest string of a reply, in bytes: 512 MiB, the longest that Redis takes (`proto-max-bulk-len`). A longer one
--| is `error.BadReply`.
const MaxBulk = 512 * 1024 * 1024

--| The most messages that wait for `next_message`. Past it the oldest is dropped, as Redis drops a subscriber that
--| reads too slowly.
const MaxPushes = 10000

--| The errors besides those of `os.Error` (`ConnectionRefused`, `TimedOut`, ...).
type RedisError error:
    --| The URL is not `redis://...` or `unix://...`.
    case InvalidUrl
    --| The server answered with an error that none of the cases below name. `last_error()` has its text.
    case Reply
    --| `WRONGTYPE`: the key holds a value of another kind, such as a list for `get`.
    case WrongType
    --| `NOAUTH` or `WRONGPASS`: the server needs a password, or did not take the user and the password.
    case Auth
    --| `NOPERM`: the user may not run the command or use the key.
    case NoPermission
    --| `NOSCRIPT`: `EVALSHA` names a script that the server does not have.
    case NoScript
    --| `READONLY`: the server is a replica.
    case ReadOnly
    --| `BUSY`, `LOADING`, `MASTERDOWN` or `TRYAGAIN`: the server cannot answer now. Try again later.
    case Busy
    --| `Pool.get` waited `PoolOptions.wait` and no connection came free.
    case Exhausted
    --| `transaction` did not run: a key of `WATCH` changed.
    case Aborted
    --| The server sent bytes that are not a reply, or a reply of a kind that the function does not take.
    case BadReply
    --| The connection is closed: by `close`, or by a failure that the client does not mend itself (see
    --| `Options.reconnect`). `reconnect` opens it again.
    case Closed
    --| A function that gives `str` got bytes that are not UTF-8. Use `get_bytes` or `call`.
    case Unicode
    --| With RESP2, a client that subscribed takes only `subscribe`, `unsubscribe` and `next_message`.
    case Subscribed

type Error = os.Error || RedisError

--| How `connect` connects.
type Options:
    --| The longest time to wait for the connection, and for each whole reply after. A late reply closes the client.
    --| `none` waits as long as it takes. `next_message` waits without it.
    timeout   ?time.Duration = none
    --| 3 asks for RESP3 and falls back to RESP2 when the server does not have it. 2 keeps to RESP2.
    protocol  int = 3
    --| A name for the connection, which `CLIENT LIST` shows.
    name      str = ''
    --| After the connection broke, the next command connects again, with the subscriptions. The command that failed is
    --| not sent again, since it may have run. A break while a `WATCH` or a `MULTI` holds, or after `SELECT`, `AUTH` or
    --| `CLIENT SETNAME`, is not mended, since a new connection would lose that silently. With `false` no break is.
    --| Then every command is `error.Closed` until `reconnect`.
    reconnect bool = true

--| A reply. RESP2 has only `null`, `simple`, `error`, `int`, `bulk` and `array`. RESP3 adds the rest: a hash is then a
--| `map`, and a score a `double`. `as_map` and `as_float` read both forms.
type Value enum:
    case null
    --| A short status, such as `OK` or `PONG`.
    case simple str
    --| An error, such as `ERR unknown command 'FOO'`. Its first word is a code: `ERR`, `WRONGTYPE`, `NOSCRIPT`, ...
    case error  str
    case int    int
    --| Bytes, such as the value of a key.
    case bulk   []byte
    case array  []Value
    case double float
    case bool   bool
    --| An integer that does not fit `int`, in decimal digits.
    case big    str
    case map    []Pair
    case set    []Value
    --| A message that the server sent without a command, such as one of a channel.
    case push   []Value

--| A member of `Value.map`.
type Pair:
    key   Value
    value Value

--| Whether the value is `null`, as the reply of `GET` for a missing key.
fn (&Value) is_null() -> bool:
    switch self.*:
        case .null: return true
        else: return false

--| The text of `bulk` when it is UTF-8, of `simple` and of `big`.
fn (&Value) as_str() -> ?str:
    switch self.*:
        case .bulk |b|:
            return str.from_utf8(b) !else return none
        case .simple |s|: return s
        case .big |s|: return s
        else: return none

--| The bytes of `bulk` and of `simple`.
fn (&Value) as_bytes() -> ?[]byte:
    switch self.*:
        case .bulk |b|: return b
        case .simple |s|: return s.to_bytes()
        else: return none

--| An `int`, or `bulk` and `simple` that are an integer in decimal, as `INCRBY` stores it.
fn (&Value) as_int() -> ?int:
    switch self.*:
        case .int |n|: return n
        case .bulk |b|:
            return int.parse(str(b)) !else return none
        case .simple |s|:
            return int.parse(s) !else return none
        else: return none

--| A `double`, an `int`, or `bulk` that is a number, as RESP2 sends a score.
fn (&Value) as_float() -> ?float:
    switch self.*:
        case .double |f|: return f
        case .int |n|: return float(n)
        case .bulk |b|:
            return parse_double(str(b))
        else: return none

--| A `bool`, or the `int` 0 or 1 that RESP2 sends for one.
fn (&Value) as_bool() -> ?bool:
    switch self.*:
        case .bool |b|: return b
        case .int |n|:
            if n == 0 or n == 1:
                return n == 1
            return none
        else: return none

--| The elements of `array`, `set` and `push`.
fn (&Value) as_array() -> ?[]Value:
    switch self.*:
        case .array |a|: return a
        case .set |a|: return a
        case .push |a|: return a
        else: return none

--| The pairs of `map`, or of an `array` of keys and values one after another, as RESP2 sends a hash.
fn (&Value) as_map() -> ?[]Pair:
    switch self.*:
        case .map |m|: return m
        case .array |a|:
            if a.len() % 2 != 0:
                return none
            var pairs []Pair = {}
            for 0..a.len() / 2 |i|:
                pairs += Pair{key: a[2 * i], value: a[2 * i + 1]}
            return pairs
        else: return none

--| The value as `redis-cli` prints it, on one line: `"hello"`, `(integer) 3`, `(nil)`, `["a", "b"]`.
fn (&Value) text() -> str:
    switch self.*:
        case .null: return '(nil)'
        case .simple |s|: return s
        case .error |s|: return '(error) %{s}'
        case .int |n|: return '(integer) %{n}'
        case .bulk |b|: return quote(b)
        case .double |f|: return '(double) %{f}'
        case .bool |b|: return '(boolean) %{b}'
        case .big |s|: return '(big number) %{s}'
        case .array |a|: return '[%{join(a)}]'
        case .set |a|: return '{%{join(a)}}'
        case .push |a|: return '>[%{join(a)}]'
        case .map |m|:
            var parts []str = {}
            for m |&p|:
                parts += '%{p.key.text()}: %{p.value.text()}'
            return '{%{parts.join(', ')}}'

-fn join(a []Value) -> str:
    var parts []str = {}
    for a |&v|:
        parts += v.text()
    return parts.join(', ')

-- Bytes in double quotes, with `\"`, `\\` and `\xHH` for the bytes that do not print.
-fn quote(b []byte) -> str:
    var out []byte = {'"'}
    for b |c|:
        if c == '"' or c == '\\':
            out += '\\'
            out += c
        else c >= 0x20 and c < 0x7f:
            out += c
        else:
            out += '\\x%{int(c).fmt(.hex, {pad: '0', width: 2})}'.to_bytes().span()
    out += '"'
    return str(out)

--| What `set` does besides storing the value.
type SetOptions:
    --| The time until the key expires. Without it, the key keeps no time, unless `keep_ttl`.
    ttl      ?time.Duration = none
    --| Keeps the time of the key that is replaced.
    keep_ttl bool = false
    --| Sets the key only when it is missing (`NX`).
    nx       bool = false
    --| Sets the key only when it is there (`XX`).
    xx       bool = false

--| A message of a channel, which `next_message` gives.
type Message:
    channel str
    --| The pattern of `psubscribe` that the channel matched, or `''` for one of `subscribe`.
    pattern str = ''
    payload []byte

--| The payload as text, or `error.Unicode` when it is not UTF-8.
fn (&Message) text() -> Utf8Error!str:
    return str.from_utf8(self.payload)

--| One connection to a server, from `connect`, or lent by a `Pool` (`Pool.get`) until it goes out of scope.
type Client:
    with NoCopy
    -w       ^Wire
    -target  Target
    -opts    Options
    -failure str = ''
    -- `close` was called: no command connects again until `reconnect`.
    -closed  bool = false
    -- The pool that lent the client, which takes the connection back.
    -home    ?^PoolCore = none

-- The connection of a client and what it knows of the state of the server for it. A pool keeps it between the clients
-- that it lends.
-type Wire:
    with NoCopy
    conn     net.Conn
    -- 2 or 3, after `HELLO`.
    proto    int = 2
    -- The bytes that were read, and where the next reply begins in them.
    buf      []byte = {}
    pos      int = 0
    broken   bool = false
    -- A command was sent and its replies were not all read, as when the fiber was cancelled while it waited.
    busy     bool = false
    -- When the reply that is being read must have come, by the monotonic clock.
    deadline ?time.Duration = none
    -- When the last reply came, by the monotonic clock.
    used     time.Duration = time.monotonic()
    -- Pushes that came while a reply was awaited.
    pushes   []Value = {}
    channels Map[str, bool] = {}
    patterns Map[str, bool] = {}
    -- What a command started on the server and did not end: `WATCH`, `MULTI`, and changes such as `SELECT` or `AUTH`
    -- after which another client must not get the connection, and a new connection would not be the same.
    watching bool = false
    multi    bool = false
    dirty    bool = false

-- A wire is not sent: a pool that is sent is a new, empty one (`Pool.@send`). This is for the type to be sendable.
fn (&Wire) @send(dst Thread) -> Wire:
    return Wire{conn: dst.send(&self.conn), broken: true}

-type Target:
    host     str = ''
    port     int = Port
    -- The path of a Unix domain socket, or `''`.
    unix     str = ''
    user     ?str = none
    password ?str = none
    db       int = 0

--| Connects to the server of `url`, and logs in and selects the database that it names:
--| - `redis://host`, `redis://host:6380`, `redis://[::1]`
--| - `redis://:password@host` and `redis://user:password@host` for a password, with `%` escapes in it
--| - `redis://host/2` for database 2
--| - `unix:///run/redis.sock`, with `?db=2`, `?user=...` and `?password=...` when needed
--|
--| `rediss://` is `error.Unsupported`.
fn connect(url str) -> Error!Client:
    return connect(url, {})

fn connect(url str, opts Options) -> Error!Client:
    check_options(&opts)!
    target := parse_target(url)!
    return open_client(&target, &opts)

-fn check_options(opts &Options) -> Error!void:
    if opts.protocol != 2 and opts.protocol != 3:
        return error.InvalidArgument

-fn open_client(t &Target, opts &Options) -> Error!Client:
    var c Client = {w: ^Wire{conn: dial(t, opts)!}, target: t.*, opts: opts.*}
    c.hello()!
    return c

-- A client of a pool gives its connection back when it can be lent again: not broken, nothing started on the server
-- (`WATCH`, `MULTI`, `SELECT`, subscriptions), no reply awaited, and nothing left to read.
fn (&Client) @deinit():
    core := self.home ?else return
    w := self.w
    clean := !self.closed and !w.broken and !w.busy and !w.watching and !w.multi and !w.dirty and w.pos == w.buf.len() and
        w.pushes.len() == 0 and w.channels.size() + w.patterns.size() == 0
    if clean and !core.closed and core.idle.len() < core.opts.size:
        core.idle += Idle{w: w, at: time.monotonic()}
    else:
        w.conn.close()
        core.open -= 1
    wake(core)

--| Connections to one server for the fibers of a thread, such as the handlers of `http_server.serve`. `get` lends a
--| `Client`, which gives the connection back when it goes out of scope. A `Pool` is a handle: copies of it, as in the
--| closures of handlers, share the connections.
--|
--| ```cy
--| use http_server
--| use net
--| use redis
--|
--| fn handler(pool redis.Pool) -> http_server.Handler:
--|     return fn(req &http_server.Request) -> !http_server.Response:
--|         r := pool.get()!
--|         return http_server.text('%{r.incr('hits')!}')
--|
--| fn main() -> !void:
--|     pool := redis.pool('redis://127.0.0.1', {size: 20})!
--|     http_server.serve(net.listen('127.0.0.1', 8080)!, handler(pool), {signals: {.interrupt}})!
--| ```
--|
--| A pool that is sent to another thread, as by `spawn` or in a handler of `http_server.serve_parallel`, is a new and
--| empty pool there with the same options: each thread has its own connections.
type Pool:
    -core ^PoolCore

--| How a `Pool` lends its connections.
type PoolOptions:
    --| The most connections at a time, lent and idle together.
    size         int = 10
    --| How long `get` waits for a connection when all of them are lent, before `error.Exhausted`. `none` waits as long
    --| as it takes. Only a fiber waits: on a thread without fibers nothing could give one back, so `get` fails at once.
    wait         ?time.Duration = time.seconds(5)
    --| An idle connection that waited longer than this is closed instead of lent.
    idle_timeout time.Duration = time.minutes(5)
    --| How each connection connects.
    client       Options = {}

--| What a pool holds now, for a health check.
type PoolStats:
    --| The connections that are lent or idle.
    open int
    idle int

-type PoolCore:
    target   Target
    opts     PoolOptions
    idle     []Idle = {}
    -- The connections that are lent or idle.
    open     int = 0
    closed   bool = false
    waiters  Waiters = {}
    -- The fibers that were woken for a connection and did not take it yet. The others leave one for each.
    promised int = 0

-- The fibers that wait for a connection, in the order they came.
-type Waiters:
    list []Waiter = {}
    next int = 0

-type Waiter:
    id   int
    wake FutureResolver[void]

-- A pool that is sent has no waiters (`Pool.@send`).
fn (&Waiters) @send(dst Thread) -> Waiters:
    return Waiters{}

-- The connections that can be lent now: the idle ones and the room for new ones.
-fn free(core ^PoolCore) -> int:
    -- The idle connections that waited too long are under the newer ones.
    while core.idle.len() > 0 and time.monotonic() - core.idle[0].at > core.opts.idle_timeout:
        core.idle[0].w.conn.close()
        core.idle = core.idle[1..]
        core.open -= 1
    return core.idle.len() + core.opts.size - core.open

-- Wakes the fibers that wait, first come first, while there is a connection for each, or all when the pool closed.
-fn wake(core ^PoolCore):
    while core.waiters.list.len() > 0 and (core.closed or free(core) > core.promised):
        first := core.waiters.list[0]
        core.waiters.list = core.waiters.list[1..]
        core.promised += 1
        first.wake.complete()

-- The place of a fiber in the queue of a pool. However `get` ends, also when the fiber is cancelled, the fiber leaves
-- the queue, and a connection that was left for it goes to the next one.
-type Turn:
    with NoCopy
    core    ^PoolCore
    id      int
    settled bool = false

fn (&Turn) @deinit():
    if self.settled:
        return
    core := self.core
    list := core.waiters.list
    for list |i, w|:
        if w.id == self.id:
            core.waiters.list = list[0..i] + list[i + 1..]
            return
    core.promised -= 1
    wake(core)

-- A connection that a pool counts while it connects, and stops counting when that fails or is cancelled.
-type Slot:
    with NoCopy
    core ^PoolCore
    kept bool = false

fn (&Slot) @deinit():
    if !self.kept:
        self.core.open -= 1
        wake(self.core)

-type Idle:
    w  ^Wire
    -- When it came back, by the monotonic clock.
    at time.Duration

--| Returns a pool for the server of `url`, which is as for `connect`. It connects once at the start, so that a wrong
--| address or password shows there, and keeps that connection.
fn pool(url str) -> Error!Pool:
    return pool(url, {})

fn pool(url str, opts PoolOptions) -> Error!Pool:
    check_options(&opts.client)!
    if opts.size < 1:
        return error.InvalidArgument
    p := Pool{core: ^PoolCore{target: parse_target(url)!, opts: opts}}
    _ = p.get()!
    return p

--| Lends a client. When all connections are lent, it waits for one to come back, up to `PoolOptions.wait`, and the
--| fibers that wait get one in the order they came, as soon as one comes back. A connection that broke while it was idle is opened again by the
--| first command. A fiber that holds all connections and asks for one more waits for itself.
fn (&Pool) get() -> Error!Client:
    core := self.core
    if core.closed:
        return error.Closed
    if core.waiters.list.len() == 0 and free(core) > core.promised:
        return lend(core)
    if !time._in_fiber():
        return error.Exhausted
    var end ?time.Duration = none
    if core.opts.wait |wait|:
        end = time.monotonic() + wait
    turn := Turn{core: core, id: core.waiters.next}
    core.waiters.next += 1
    first := true
    while:
        r := FutureResolver.new(void)
        me := Waiter{id: turn.id, wake: r}
        if first:
            core.waiters.list += me
        else:
            -- Woken, and the connection was gone: it waits at the front again.
            core.waiters.list = []Waiter{me} + core.waiters.list
        first = false
        if end |e|:
            time.await_timeout(r.future(), e - time.monotonic()) !else:
                return error.Exhausted
        else:
            r.future().await()
        if core.closed:
            return error.Closed
        core.promised -= 1
        turn.settled = true
        if free(core) > core.promised:
            return lend(core)
        turn.settled = false

-- The newest idle connection, which is the likeliest to be open, or a new one.
-fn lend(core ^PoolCore) -> Error!Client:
    if core.idle.pop() |idle|:
        return Client{w: idle.w, target: core.target, opts: core.opts.client, home: core}
    slot := Slot{core: core}
    core.open += 1
    c := open_client(&core.target, &core.opts.client)!
    slot.kept = true
    c.home = core
    return c

--| The connections that the pool holds now.
fn (&Pool) stats() -> PoolStats:
    return {open: self.core.open, idle: self.core.idle.len()}

--| Closes the idle connections, and each lent one when it comes back. `get` is `error.Closed` after it, also for the
--| fibers that wait.
fn (&Pool) close():
    core := self.core
    core.closed = true
    for core.idle |&idle|:
        idle.w.conn.close()
    core.open -= core.idle.len()
    core.idle = {}
    wake(core)

--| A pool that is sent to another thread is a new, empty pool there with the same options. A connection cannot be used
--| by two threads at once.
fn (&Pool) @send(dst Thread) -> Pool:
    fresh := ^PoolCore{target: self.core.target, opts: self.core.opts}
    return Pool{core: dst.send(&fresh)}

-fn parse_target(text str) -> Error!Target:
    u := url.parse(text) !else return error.InvalidUrl
    if u.scheme == 'rediss':
        return error.Unsupported
    if u.fragment != none:
        return error.InvalidUrl
    var t Target = {}
    if u.user |user|:
        if user != '':
            t.user = url.decode_component(user) !else return error.InvalidUrl
    if u.password |pw|:
        t.password = url.decode_component(pw) !else return error.InvalidUrl
    switch u.scheme:
        case 'redis':
            host := u.host ?else return error.InvalidUrl
            if host == '':
                return error.InvalidUrl
            t.host = url.decode_component(host) !else return error.InvalidUrl
            t.port = u.port ?else Port
            if u.path != '' and u.path != '/':
                t.db = int.parse(u.path[1..]) !else return error.InvalidUrl
        case 'unix':
            if (u.host ?else '') != '' or u.port != none or u.path == '':
                return error.InvalidUrl
            t.unix = url.decode_component(u.path) !else return error.InvalidUrl
        else:
            return error.InvalidUrl
    if u.query |q|:
        query := url.parse_query(q) !else return error.InvalidUrl
        for query.params |&p|:
            switch p.name:
                case 'db':
                    t.db = int.parse(p.value) !else return error.InvalidUrl
                case 'user':
                    t.user = p.value
                case 'password':
                    t.password = p.value
                else:
                    return error.InvalidUrl
    -- A user without a password would be dropped: `AUTH` takes both.
    if t.db < 0 or (t.user != none and t.password == none):
        return error.InvalidUrl
    return t

-fn dial(t &Target, opts &Options) -> Error!net.Conn:
    copts := net.ConnectOptions{timeout: opts.timeout}
    conn := (if (t.unix != '') net.connect_unix(t.unix, copts) else net.connect(t.host, t.port, copts))!
    return conn

-- Picks the protocol, logs in, names the connection and selects the database.
-fn (&&Client) hello() -> Error!void:
    self.w.proto = 2
    named := false
    authed := false
    if self.opts.protocol == 3:
        args := []str{'HELLO', '3'}
        if self.target.password |pw|:
            args += {'AUTH', self.target.user ?else 'default', pw}
        if self.opts.name != '':
            args += {'SETNAME', self.opts.name}
        switch self.raw(args)!:
            case .map:
                self.w.proto = 3
                named, authed = true, true
            case .error |msg|:
                -- Redis before 6 does not know `HELLO`, and a server without RESP3 answers `NOPROTO`. Servers and
                -- proxies word that differently, so any error but one of the password falls back to RESP2.
                switch self.fail(msg):
                    case error.Auth, error.NoPermission: return self.fail(msg)
                    else: self.failure = ''
            else:
                return error.BadReply
    if !authed:
        if self.target.password |pw|:
            if self.target.user |user|:
                self.raw_ok({'AUTH', user, pw})!
            else:
                self.raw_ok({'AUTH', pw})!
    if !named and self.opts.name != '':
        self.raw_ok({'CLIENT', 'SETNAME', self.opts.name})!
    if self.target.db != 0:
        self.raw_ok({'SELECT', '%{self.target.db}'})!

-- Sends a command without the checks of `call`, for the client itself.
-fn (&&Client) raw(args []str) -> Error!Value:
    self.send(encode(args))!
    return self.answer()

-- The reply of the one command that was sent.
-fn (&&Client) answer() -> Error!Value:
    return self.answer(self.opts.timeout)

-fn (&&Client) answer(timeout ?time.Duration) -> Error!Value:
    v := self.reply(timeout)!
    self.w.busy = false
    return v

-fn (&&Client) raw_ok(args []str) -> Error!void:
    switch self.raw(args)!:
        case .error |msg|: return self.fail(msg)
        else: return

--| The protocol of the connection: 3 for RESP3 and 2 for RESP2.
fn (&Client) protocol() -> int:
    return self.w.proto

--| The text of the last error reply that a function turned into a failure, such as
--| `WRONGTYPE Operation against a key holding the wrong kind of value`.
fn (&Client) last_error() -> str:
    return self.failure

--| Closes the connection. Commands fail with `error.Closed` after it, until `reconnect`. A client of a pool does not go
--| back to it then.
fn (&&Client) close():
    self.closed = true
    self.lose()

--| Connects again, as `connect` did, and subscribes again. A command does that itself after the connection broke
--| (`Options.reconnect`), so this is for after `close`, or after a break that the client does not mend itself: one
--| while a `WATCH` or a `MULTI` held, or after a command that changed the connection, such as `SELECT`.
fn (&&Client) reconnect() -> Error!void:
    self.closed = false
    self.redial()!

-- Opens a new connection in place of the one that broke, with its subscriptions. When that fails, or the fiber is
-- cancelled, the subscriptions are kept for the next try.
-fn (&&Client) redial() -> Error!void:
    self.lose()
    w := self.w
    keep := Resubscribe{w: w, channels: w.channels.keys(), patterns: w.patterns.keys()}
    self.dial_again(keep.channels, keep.patterns)!
    keep.done = true

-type Resubscribe:
    with NoCopy
    w        ^Wire
    channels []str
    patterns []str
    done     bool = false

fn (&Resubscribe) @deinit():
    if self.done:
        return
    w := self.w
    w.broken = true
    w.conn.close()
    w.channels.clear()
    w.patterns.clear()
    for self.channels |name|:
        w.channels[name] = true
    for self.patterns |name|:
        w.patterns[name] = true

-fn (&&Client) dial_again(channels []str, patterns []str) -> Error!void:
    w := self.w
    w.conn = dial(&self.target, &self.opts)!
    w.buf = {}
    w.pos = 0
    w.pushes = {}
    w.channels.clear()
    w.patterns.clear()
    w.watching, w.multi, w.dirty, w.busy = false, false, false, false
    w.used = time.monotonic()
    w.broken = false
    self.hello()!
    if channels.len() > 0:
        self.change('SUBSCRIBE', 'subscribe', channels, false, true)!
    if patterns.len() > 0:
        self.change('PSUBSCRIBE', 'psubscribe', patterns, true, true)!

-- Closes the connection after a failure. The next command connects again, when `Options.reconnect` lets it.
-fn (&&Client) lose():
    self.w.broken = true
    self.w.conn.close()

-- The longest that a connection may wait unused before a command looks whether the server closed it.
-const ProbeAfterMs = 1000

-- Makes the connection ready for a command: it connects again after a failure, and after a pause looks whether the
-- server closed it meanwhile (its `timeout`, a restart), so that the command does not fail for that.
--
-- A new connection would silently lose a `WATCH` or a `MULTI`, or what a command such as `SELECT` changed: after
-- those, a break keeps the client closed until `reconnect`.
-fn (&&Client) usable() -> Error!void:
    if self.closed:
        return error.Closed
    w := self.w
    if !w.broken:
        if w.busy:
            -- A reply that nobody reads would come for the next command.
            self.lose()
        else w.channels.size() + w.patterns.size() == 0 and w.pos == w.buf.len() and
            time.monotonic() - w.used > time.millis(ProbeAfterMs):
            if w.still_open():
                w.used = time.monotonic()
            else:
                self.lose()
    if w.broken:
        if !self.opts.reconnect or w.watching or w.multi or w.dirty:
            return error.Closed
        self.redial()!

-- Whether the server has not closed an idle connection. Bytes that nobody asked for are as bad as the end: the
-- connection is out of step.
-fn (&Wire) still_open() -> bool:
    one := [1]byte(0)
    got := self.conn.try_read(one[..]) !else return false
    return got == none

--| Sends a command and returns its reply. The arguments are the name and its arguments, as `redis-cli` takes them:
--| `{'EXPIRE', 'k', '60'}`. An error of the server is `Value.error`, not a failure.
--|
--| Some commands are `error.InvalidArgument` here, and so is an empty command:
--| - `SUBSCRIBE` and the other commands of channels, which have their own functions: `subscribe`, `psubscribe`,
--|   `unsubscribe` and `punsubscribe`.
--| - `HELLO` and `RESET`, which change the protocol and the state that the client keeps. Use `connect` and
--|   `reconnect`.
--| - `MONITOR`, `SYNC`, `PSYNC` and `CLIENT REPLY`, whose replies do not come one per command.
--| - `QUIT`, which ends the connection: use `close`. `CLIENT TRACKING` and `CLIENT CACHING`, whose pushes the client
--|   does not read.
fn (&&Client) call(args []str) -> Error!Value:
    check_command(args)!
    self.ready()!
    self.note(args)
    self.send(encode(args))!
    return self.answer()

--| Sends a command and waits up to `timeout` for its reply, in place of `Options.timeout`: for a command that waits on
--| the server, such as `XREAD BLOCK 5000` or `WAIT`. `none` waits as long as it takes. A reply that is late closes the
--| connection as for `Options.timeout`. A `timeout` that is not positive is `error.InvalidArgument`.
fn (&&Client) call(args []str, timeout ?time.Duration) -> Error!Value:
    if timeout |t|:
        if t <= time.millis(0):
            return error.InvalidArgument
    check_command(args)!
    self.ready()!
    self.note(args)
    self.send(encode(args))!
    return self.answer(timeout)

--| Sends a command whose arguments are bytes, such as a value that is not text.
fn (&&Client) call(args [][]byte) -> Error!Value:
    var head []str = {}
    for args[0..min(2, args.len())] |a|:
        head += str(a)
    check_command(head)!
    self.ready()!
    self.note(head)
    self.send(encode(args))!
    return self.answer()

--| Sends the commands together and returns their replies, in the same order. It saves the time of a round trip per
--| command. Other clients may run commands between them: use `transaction` for that.
fn (&&Client) pipeline(cmds [][]str) -> Error![]Value:
    var out []byte = {}
    for cmds |args|:
        check_command(args)!
        out += encode(args).span()
    if cmds.len() == 0:
        return {}
    self.ready()!
    for cmds |args|:
        self.note(args)
    self.send(out)!
    var replies []Value = {}
    for 0..cmds.len() |i|:
        replies += self.reply()!
    self.w.busy = false
    return replies

--| Runs the commands as one, between `MULTI` and `EXEC`, and returns their replies. No other client runs a command
--| between them. A command that fails as it runs, such as `INCR` of a list, is `Value.error` in the replies, and the
--| others still run. A command that the server rejects before (a wrong name or number of arguments) keeps all from
--| running: its error is the failure.
--|
--| After `call({'WATCH', ...})`, it fails with `error.Aborted` and runs nothing when another client changed a watched
--| key. When the connection broke since the `WATCH`, it is `error.Closed` until `reconnect`. `MULTI`, `EXEC`, `DISCARD`
--| and `WATCH` among the commands are `error.InvalidArgument`.
fn (&&Client) transaction(cmds [][]str) -> Error![]Value:
    var out []byte = {}
    for cmds |args|:
        check_command(args)!
        switch args[0].upper():
            case 'MULTI', 'EXEC', 'DISCARD', 'WATCH':
                return error.InvalidArgument
            else: pass
        out += encode(args).span()
    out += encode([]str{'EXEC'}).span()
    -- `MULTI` goes first and alone: when it fails, as for a user that may not run it, the commands would run outside
    -- of a transaction.
    was := self.w.multi
    _ = self.run({'MULTI'}) !else |err|:
        self.w.multi = was
        return err
    for cmds |args|:
        self.note(args)
    return self.exec(out, cmds.len()) !else |err|:
        -- The connection broke, and the `MULTI` with it. A `WATCH` is still lost.
        self.w.multi = false
        return err

-fn (&&Client) exec(out []byte, n int) -> Error![]Value:
    self.send(out)!
    -- The first command that the server rejected. `EXEC` tells whether it kept the others from running: an error such
    -- as that of `WATCH` inside `MULTI` does not.
    var rejected ?str = none
    for 0..n |i|:
        v := self.reply()!
        switch v:
            case .error |msg|:
                if rejected == none:
                    rejected = msg
            else: pass
    exec := self.reply()!
    self.w.multi, self.w.watching, self.w.busy = false, false, false
    switch exec:
        case .null:
            return error.Aborted
        case .array |a|:
            return a
        case .error |msg|:
            return self.fail(rejected ?else msg)
        else:
            return error.BadReply

-- Notes what a command starts on the server that a pool must know before it lends the connection again.
-fn (&&Client) note(args []str):
    w := self.w
    switch args[0].upper():
        case 'WATCH':
            w.watching = true
        case 'UNWATCH':
            w.watching = false
        case 'MULTI':
            w.multi = true
        case 'EXEC', 'DISCARD':
            -- Without a `MULTI` they are errors, and a `WATCH` holds.
            if w.multi:
                w.multi, w.watching = false, false
        case 'AUTH', 'SELECT', 'READONLY', 'READWRITE':
            w.dirty = true
        case 'CLIENT':
            if args.len() > 1:
                switch args[1].upper():
                    case 'SETNAME', 'SETINFO', 'NO-EVICT', 'NO-TOUCH':
                        w.dirty = true
                    else: pass
        else: pass

-- Rejects an empty command, and those whose replies do not come one per command, or that change the state that the
-- client keeps.
-fn check_command(args []str) -> Error!void:
    if args.len() == 0:
        return error.InvalidArgument
    switch args[0].upper():
        case 'SUBSCRIBE', 'PSUBSCRIBE', 'SSUBSCRIBE', 'UNSUBSCRIBE', 'PUNSUBSCRIBE', 'SUNSUBSCRIBE', 'MONITOR', 'HELLO',
            'RESET', 'SYNC', 'PSYNC', 'QUIT':
            return error.InvalidArgument
        case 'CLIENT':
            if args.len() > 1:
                switch args[1].upper():
                    case 'REPLY', 'TRACKING', 'CACHING': return error.InvalidArgument
                    else: pass
        else: pass

-- Makes the client ready for a command, and fails when it subscribed with RESP2.
-fn (&&Client) ready() -> Error!void:
    self.usable()!
    if self.w.proto == 2 and self.w.channels.size() + self.w.patterns.size() > 0:
        return error.Subscribed

-- A command in the form of the protocol: `*2\r\n$3\r\nGET\r\n$1\r\nk\r\n`.
-fn encode(args []str) -> []byte:
    var out []byte = {}
    out += '*%{args.len()}\r\n'.to_bytes().span()
    for args |a|:
        out += '$%{a.len()}\r\n'.to_bytes().span()
        out += a.to_bytes().span()
        out += '\r\n'.to_bytes().span()
    return out

-fn encode(args [][]byte) -> []byte:
    var out []byte = {}
    out += '*%{args.len()}\r\n'.to_bytes().span()
    for args |a|:
        out += '$%{a.len()}\r\n'.to_bytes().span()
        out += a.span()
        out += '\r\n'.to_bytes().span()
    return out

-fn (&&Client) send(data []byte) -> Error!void:
    self.w.busy = true
    self.w.conn.set_timeout(self.opts.timeout) !else |err|:
        self.lose()
        return err
    self.w.conn.write(data) !else |err|:
        self.lose()
        return err

-- Reads the reply of a command. Pushes before it are kept for `next_message`. A failure closes the connection, since
-- the rest of the reply may still come.
-fn (&&Client) reply() -> Error!Value:
    return self.reply(self.opts.timeout)

-fn (&&Client) reply(timeout ?time.Duration) -> Error!Value:
    end := end_of(timeout)
    while:
        v := self.w.*.read_reply(end) !else |err|:
            self.lose()
            return err
        self.w.used = time.monotonic()
        switch v:
            case .push:
                self.keep(v)!
            else:
                return v

-- When a reply that is awaited from now must have come: a timeout counts for the whole reply, so that a server that
-- sends a byte at a time cannot draw it out.
-fn end_of(timeout ?time.Duration) -> ?time.Duration:
    if timeout |t|:
        return time.monotonic() + t
    return none

-- Reads one reply, from the bytes that were read and more from the connection, until `end` of the monotonic clock. On
-- a failure, `pos` stays at the start of the reply.
-fn (&&Wire) read_reply(end ?time.Duration) -> Error!Value:
    self.deadline = end
    if self.pos == self.buf.len():
        self.buf = {}
        self.pos = 0
    else self.pos >= 65536:
        var rest []byte = {}
        rest += self.buf[self.pos..].span()
        self.buf = rest
        self.pos = 0
    start := self.pos
    v := self.read_value(0) !else |err|:
        self.pos = start
        return err
    return v

-fn (&&Wire) read_value(depth int) -> Error!Value:
    if depth > MaxDepth:
        return error.BadReply
    while:
        line := self.read_line()!
        if line.len() == 0:
            return error.BadReply
        rest := str(line[1..])
        switch line[0]:
            case '+':
                return Value.simple(str.from_utf8_lossy(line[1..]))
            case '-':
                return Value.error(str.from_utf8_lossy(line[1..]))
            case ':':
                return Value.int(int.parse(rest) !else return error.BadReply)
            case '$':
                n := length(rest)!
                if n < 0:
                    return Value.null
                return Value.bulk(self.read_bytes(n)!)
            case '*':
                n := length(rest)!
                if n < 0:
                    return Value.null
                return Value.array(self.read_values(n, depth)!)
            case '_':
                if rest != '':
                    return error.BadReply
                return Value.null
            case '#':
                switch rest:
                    case 't': return Value.bool(true)
                    case 'f': return Value.bool(false)
                    else: return error.BadReply
            case ',':
                return Value.double(parse_double(rest) ?else return error.BadReply)
            case '(':
                if rest == '' or rest == '-':
                    return error.BadReply
                for 0..rest.len() |i|:
                    c := rest[i]
                    if (c < '0' or c > '9') and !(i == 0 and (c == '-' or c == '+')):
                        return error.BadReply
                return Value.big(rest)
            case '=':
                n := length(rest)!
                b := self.read_bytes(n)!
                -- The text after its format: `txt:` or `mkd:`.
                if b.len() < 4 or b[3] != ':':
                    return error.BadReply
                return Value.bulk(b[4..])
            case '!':
                n := length(rest)!
                return Value.error(str.from_utf8_lossy(self.read_bytes(n)!))
            case '%':
                n := length(rest)!
                return Value.map(self.read_pairs(n, depth)!)
            case '~':
                n := length(rest)!
                return Value.set(self.read_values(n, depth)!)
            case '>':
                n := length(rest)!
                return Value.push(self.read_values(n, depth)!)
            case '|':
                -- Attributes describe the reply after them. They are skipped.
                n := length(rest)!
                _ = self.read_pairs(n, depth)!
            else:
                return error.BadReply

-fn (&&Wire) read_values(n int, depth int) -> Error![]Value:
    if n < 0:
        return error.BadReply
    var out []Value = {}
    for 0..n |i|:
        out += self.read_value(depth + 1)!
    return out

-fn (&&Wire) read_pairs(n int, depth int) -> Error![]Pair:
    if n < 0:
        return error.BadReply
    var out []Pair = {}
    for 0..n |i|:
        key := self.read_value(depth + 1)!
        out += Pair{key: key, value: self.read_value(depth + 1)!}
    return out

-- The length of a bulk string or an aggregate: -1 for the null of RESP2.
-fn length(text str) -> Error!int:
    n := int.parse(text) !else return error.BadReply
    if n < -1 or (text.len() > 1 and text[0] == '0'):
        return error.BadReply
    return n

-- A double of RESP3, or a score of RESP2: `1.5`, `inf`, `-inf`, `nan`.
-fn parse_double(text str) -> ?float:
    return float.parse(text) !else return none

-- The longest line of a reply: a simple string, an error, or a number.
-const MaxLine = 1024 * 1024

-- Reads up to `\r\n` and returns the line without it.
-fn (&&Wire) read_line() -> Error![]byte:
    from := self.pos
    while:
        if self.buf.len() > from:
            if self.buf[from..].span().index('\n') |at|:
                end := from + at
                if end == self.pos or self.buf[end - 1] != '\r':
                    return error.BadReply
                line := self.buf[self.pos..end - 1]
                self.pos = end + 1
                return line
            from = self.buf.len()
        if from - self.pos > MaxLine:
            return error.BadReply
        self.fill()!

-- Reads `n` bytes and the `\r\n` after them.
-fn (&&Wire) read_bytes(n int) -> Error![]byte:
    if n < 0 or n > MaxBulk:
        return error.BadReply
    while self.buf.len() - self.pos < n + 2:
        self.fill()!
    if self.buf[self.pos + n] != '\r' or self.buf[self.pos + n + 1] != '\n':
        return error.BadReply
    b := self.buf[self.pos..self.pos + n]
    self.pos += n + 2
    return b

-fn (&&Wire) fill() -> Error!void:
    var left ?time.Duration = none
    if self.deadline |end|:
        rest := end - time.monotonic()
        if rest <= time.millis(0):
            return error.TimedOut
        left = rest
    self.conn.set_timeout(left)!
    chunk := [16384]byte(0)
    n := self.conn.read(chunk[..])!
    if n == 0:
        return error.Closed
    self.buf += chunk[0..n]

-- The failure for an error reply. The first word of the text is its code.
-fn (&&Client) fail(msg str) -> RedisError:
    self.failure = msg
    code := msg
    if msg.split_once(' ') |s|:
        code = s.before
    switch code:
        case 'WRONGTYPE': return error.WrongType
        case 'NOAUTH', 'WRONGPASS': return error.Auth
        case 'NOPERM': return error.NoPermission
        case 'NOSCRIPT': return error.NoScript
        case 'READONLY': return error.ReadOnly
        case 'BUSY', 'LOADING', 'MASTERDOWN', 'TRYAGAIN': return error.Busy
        else: return error.Reply

-- The reply of a command, with an error reply as a failure.
-fn (&&Client) run(args []str) -> Error!Value:
    v := self.call(args)!
    switch v:
        case .error |msg|: return self.fail(msg)
        else: return v

-fn (&&Client) ok(args []str) -> Error!void:
    _ = self.run(args)!

-fn text_of(v Value) -> Error!str:
    switch v:
        case .bulk |b|:
            return str.from_utf8(b) !else return error.Unicode
        case .simple |s|: return s
        else: return error.BadReply

-fn opt_text(v Value) -> Error!?str:
    if v.is_null():
        return none
    return text_of(v)!

-fn int_of(v Value) -> Error!int:
    switch v:
        case .int |n|: return n
        else: return error.BadReply

-fn bool_of(v Value) -> Error!bool:
    return v.as_bool() ?else return error.BadReply

-fn texts_of(v Value) -> Error![]str:
    a := v.as_array() ?else return error.BadReply
    var out []str = {}
    for a |e|:
        out += text_of(e)!
    return out

-- A time in milliseconds for the server, rounded up: 0.5 ms is 1 ms, not 0, which would remove the key at once. A time
-- that is not positive is `error.InvalidArgument`.
-fn millis(d time.Duration) -> Error!int:
    if d <= time.millis(0):
        return error.InvalidArgument
    ms := d.millis()
    return if (time.millis(ms) < d) ms + 1 else ms

--| Sends `PING`, to see that the server answers.
fn (&&Client) ping() -> Error!void:
    self.ok({'PING'})!

--| The value of `key` as text, or `none` when it is missing.
fn (&&Client) get(key str) -> Error!?str:
    return opt_text(self.run({'GET', key})!)

--| The value of `key` as bytes, or `none` when it is missing.
fn (&&Client) get_bytes(key str) -> Error!?[]byte:
    v := self.run({'GET', key})!
    if v.is_null():
        return none
    return v.as_bytes() ?else return error.BadReply

--| Sets `key` to `value`. The key loses the time that it had until it expires.
fn (&&Client) set(key str, value str) -> Error!void:
    self.ok({'SET', key, value})!

fn (&&Client) set(key str, value []byte) -> Error!void:
    v := self.call([][]byte{'SET'.to_bytes(), key.to_bytes(), value})!
    switch v:
        case .error |msg|: return self.fail(msg)
        else: return

--| Sets `key` to `value` as `opts` asks, and returns whether it was set: `false` when `nx` or `xx` kept it from that.
fn (&&Client) set(key str, value str, opts SetOptions) -> Error!bool:
    return self.set(key, value.to_bytes(), opts)

fn (&&Client) set(key str, value []byte, opts SetOptions) -> Error!bool:
    var args [][]byte = {'SET'.to_bytes(), key.to_bytes(), value}
    if opts.ttl |ttl|:
        args += 'PX'.to_bytes()
        args += '%{millis(ttl)!}'.to_bytes()
    if opts.keep_ttl:
        args += 'KEEPTTL'.to_bytes()
    if opts.nx:
        args += 'NX'.to_bytes()
    if opts.xx:
        args += 'XX'.to_bytes()
    v := self.call(args)!
    switch v:
        case .error |msg|: return self.fail(msg)
        else: return !v.is_null()

--| Removes `key`, and returns whether it was there.
fn (&&Client) del(key str) -> Error!bool:
    return int_of(self.run({'DEL', key})!)! > 0

--| Removes the keys, and returns how many were there.
fn (&&Client) del(keys []str) -> Error!int:
    if keys.len() == 0:
        return 0
    args := []str{'DEL'}
    args += keys
    return int_of(self.run(args)!)

--| Whether `key` is there.
fn (&&Client) exists(key str) -> Error!bool:
    return int_of(self.run({'EXISTS', key})!)! > 0

--| Adds 1 to the integer in `key`, from 0 when it is missing, and returns the sum.
fn (&&Client) incr(key str) -> Error!int:
    return int_of(self.run({'INCR', key})!)

--| Adds `by`, which may be negative, to the integer in `key`, from 0 when it is missing, and returns the sum.
fn (&&Client) incr(key str, by int) -> Error!int:
    return int_of(self.run({'INCRBY', key, '%{by}'})!)

--| Makes `key` expire after `ttl`, to the millisecond. It returns `false` when there is no such key.
fn (&&Client) expire(key str, ttl time.Duration) -> Error!bool:
    return int_of(self.run({'PEXPIRE', key, '%{millis(ttl)!}'})!)! == 1

--| The time until `key` expires, or `none` when it does not expire or is missing.
fn (&&Client) ttl(key str) -> Error!?time.Duration:
    ms := int_of(self.run({'PTTL', key})!)!
    if ms < 0:
        return none
    return time.millis(ms)

--| The field `field` of the hash in `key`, or `none` when it is missing.
fn (&&Client) hget(key str, field str) -> Error!?str:
    return opt_text(self.run({'HGET', key, field})!)

--| Sets the field `field` of the hash in `key`, and returns whether the field is new.
fn (&&Client) hset(key str, field str, value str) -> Error!bool:
    return int_of(self.run({'HSET', key, field, value})!)! == 1

--| Removes the field `field` of the hash in `key`, and returns whether it was there.
fn (&&Client) hdel(key str, field str) -> Error!bool:
    return int_of(self.run({'HDEL', key, field})!)! == 1

--| All the fields of the hash in `key`. A missing key is an empty hash.
fn (&&Client) hgetall(key str) -> Error!Map[str, str]:
    v := self.run({'HGETALL', key})!
    pairs := v.as_map() ?else return error.BadReply
    var out Map[str, str] = {}
    for pairs |p|:
        out[text_of(p.key)!] = text_of(p.value)!
    return out

--| Puts `value` at the front of the list in `key`, and returns the length of the list.
fn (&&Client) lpush(key str, value str) -> Error!int:
    return int_of(self.run({'LPUSH', key, value})!)

--| Puts `value` at the back of the list in `key`, and returns the length of the list.
fn (&&Client) rpush(key str, value str) -> Error!int:
    return int_of(self.run({'RPUSH', key, value})!)

--| Takes the first element of the list in `key`, or `none` when it is empty.
fn (&&Client) lpop(key str) -> Error!?str:
    return opt_text(self.run({'LPOP', key})!)

--| Takes the last element of the list in `key`, or `none` when it is empty.
fn (&&Client) rpop(key str) -> Error!?str:
    return opt_text(self.run({'RPOP', key})!)

--| An element that `blpop` or `brpop` took, and the list that it came from.
type Popped:
    key   str
    value str

--| Takes the first element of the first list of `keys` that has one, and waits up to `wait` for one when all are empty:
--| `none` then. The server waits, so a worker can wait for jobs without asking again and again. The reply may take
--| `wait` longer than `Options.timeout`. Redis before 6 takes whole seconds, so give it a `wait` of whole seconds.
fn (&&Client) blpop(keys []str, wait time.Duration) -> Error!?Popped:
    return self.pop_waiting('BLPOP', keys, wait)

--| Takes the last element of the first list of `keys` that has one, as `blpop` does.
fn (&&Client) brpop(keys []str, wait time.Duration) -> Error!?Popped:
    return self.pop_waiting('BRPOP', keys, wait)

-fn (&&Client) pop_waiting(cmd str, keys []str, wait time.Duration) -> Error!?Popped:
    if keys.len() == 0:
        return error.InvalidArgument
    ms := millis(wait)!
    args := []str{cmd}
    args += keys
    args += if (ms % 1000 == 0) '%{ms / 1000}' else '%{ms / 1000}.%{(ms % 1000).fmt(.dec, {pad: '0', width: 3})}'
    var limit ?time.Duration = none
    if self.opts.timeout |t|:
        limit = t + time.millis(ms)
    v := self.call(args, limit)!
    switch v:
        case .null:
            return none
        case .error |msg|:
            return self.fail(msg)
        else: pass
    parts := v.as_array() ?else return error.BadReply
    if parts.len() != 2:
        return error.BadReply
    key := text_of(parts[0])!
    value := text_of(parts[1])!
    return Popped{key: key, value: value}

--| The elements of the list in `key` from `start` to `stop`, both included. A negative index counts from the end:
--| `lrange(k, 0, -1)` is the whole list.
fn (&&Client) lrange(key str, start int, stop int) -> Error![]str:
    return texts_of(self.run({'LRANGE', key, '%{start}', '%{stop}'})!)

--| Sends `message` to the clients that subscribed to `channel`, and returns how many got it.
fn (&&Client) publish(channel str, message str) -> Error!int:
    return int_of(self.run({'PUBLISH', channel, message})!)

--| The keys that match `pattern`, such as `'user:*'`, in no order. It goes over the keys with `SCAN` and does not block
--| the server as `KEYS` does. A key that is added or removed meanwhile may be left out.
fn (&&Client) keys(pattern str) -> Error![]str:
    var seen Map[str, bool] = {}
    var out []str = {}
    cursor := '0'
    while:
        v := self.run({'SCAN', cursor, 'MATCH', pattern, 'COUNT', '1000'})!
        parts := v.as_array() ?else return error.BadReply
        if parts.len() != 2:
            return error.BadReply
        cursor = text_of(parts[0])!
        for texts_of(parts[1])! |k|:
            if !seen.contains(k):
                seen[k] = true
                out += k
        if cursor == '0':
            return out

--| Subscribes to the channels. Their messages come from `next_message`. With RESP2 the client then takes no other
--| commands until it unsubscribes from all (`error.Subscribed`). With RESP3 it does.
fn (&&Client) subscribe(channels []str) -> Error!void:
    self.change('SUBSCRIBE', 'subscribe', channels, false, true)!

--| Subscribes to the channels whose names match the patterns, such as `'news.*'`.
fn (&&Client) psubscribe(patterns []str) -> Error!void:
    self.change('PSUBSCRIBE', 'psubscribe', patterns, true, true)!

--| Unsubscribes from the channels, or from all channels when `channels` is empty.
fn (&&Client) unsubscribe(channels []str) -> Error!void:
    self.change('UNSUBSCRIBE', 'unsubscribe', channels, false, false)!

--| Unsubscribes from the patterns, or from all patterns when `patterns` is empty.
fn (&&Client) punsubscribe(patterns []str) -> Error!void:
    self.change('PUNSUBSCRIBE', 'punsubscribe', patterns, true, false)!

-- Sends a command of channels and reads one confirmation per name. When `names` is empty for an unsubscribe, the
-- server confirms each name that it drops, or sends one confirmation when there are none.
-fn (&&Client) change(cmd str, kind str, names []str, patterns bool, add bool) -> Error!void:
    if add and names.len() == 0:
        return error.InvalidArgument
    if !add and self.w.broken and !self.closed:
        -- Nothing to tell the server: the next connection does not subscribe to them. So a subscription that the server
        -- now refuses can be dropped.
        self.forget(names, patterns)
        return
    self.usable()!
    args := []str{cmd}
    args += names
    self.send(encode(args))!
    count := if (patterns) self.w.patterns.size() else self.w.channels.size()
    left := if (names.len() > 0) names.len() else max(1, count)
    while left > 0:
        v := self.w.*.read_reply(end_of(self.opts.timeout)) !else |err|:
            self.lose()
            return err
        parts := v.as_array() ?else:
            -- With RESP3 an error reply is not a push.
            if v.as_str() == none:
                switch v:
                    case .error |msg|:
                        self.w.busy = false
                        return self.fail(msg)
                    else: pass
            self.lose()
            return error.BadReply
        head := (if (parts.len() > 0) parts[0].as_str() else none) ?else ''
        if head == kind and parts.len() == 3:
            if parts[1].as_str() |name|:
                if patterns:
                    if add:
                        self.w.patterns[name] = true
                    else:
                        _ = self.w.patterns.try_remove(name)
                else add:
                    self.w.channels[name] = true
                else:
                    _ = self.w.channels.try_remove(name)
            left -= 1
        else:
            self.keep(v)!
    self.w.busy = false

-fn (&&Client) forget(names []str, patterns bool):
    w := self.w
    if names.len() == 0:
        if patterns:
            w.patterns.clear()
        else:
            w.channels.clear()
        return
    for names |name|:
        if patterns:
            _ = w.patterns.try_remove(name)
        else:
            _ = w.channels.try_remove(name)

--| Waits for a message of a channel that the client subscribed to, as long as it takes: `Options.timeout` does not
--| count here.
fn (&&Client) next_message() -> Error!Message:
    while:
        if self.take_message() |m|:
            return m
        -- After a break the client connects again and subscribes again. Messages sent meanwhile are lost.
        self.usable()!
        v := self.w.*.read_reply(none) !else |err|:
            self.lose()
            return err
        self.keep(v)!

--| Waits up to `timeout` for a message, and returns `none` when none came. The connection stays open then.
fn (&&Client) next_message(timeout time.Duration) -> Error!?Message:
    end := time.monotonic() + timeout
    while:
        if self.take_message() |m|:
            return m
        self.usable()!
        if end - time.monotonic() <= time.millis(0):
            return none
        v := self.w.*.read_reply(end) !else |err|:
            -- The bytes of a reply that came in part stay in the buffer for the next read.
            if err == error.TimedOut:
                return none
            self.lose()
            return err
        self.keep(v)!

-- Keeps a push for `next_message`, up to `MaxPushes`: past it the oldest is dropped. Anything else where only a push
-- can come is a reply that nobody waits for, so the client closes.
-fn (&&Client) keep(v Value) -> Error!void:
    fits := false
    switch v:
        case .push: fits = true
        case .array: fits = self.w.proto == 2
        else: pass
    if !fits:
        self.lose()
        return error.BadReply
    if self.w.pushes.len() >= MaxPushes:
        self.w.pushes = self.w.pushes[1..]
    self.w.pushes += v

-- Takes the first message out of the pushes, and drops the pushes before it that are not messages.
-fn (&&Client) take_message() -> ?Message:
    while self.w.pushes.len() > 0:
        v := self.w.pushes[0]
        self.w.pushes = if (self.w.pushes.len() == 1) []Value{} else self.w.pushes[1..]
        if message_of(v) |m|:
            return m
    return none

-fn message_of(v Value) -> ?Message:
    parts := v.as_array() ?else return none
    kind := (if (parts.len() > 0) parts[0].as_str() else none) ?else return none
    if kind == 'message' and parts.len() == 3:
        channel := parts[1].as_str() ?else return none
        return Message{channel: channel, payload: parts[2].as_bytes() ?else return none}
    if kind == 'pmessage' and parts.len() == 4:
        pattern := parts[1].as_str() ?else return none
        channel := parts[2].as_str() ?else return none
        return Message{channel: channel, pattern: pattern, payload: parts[3].as_bytes() ?else return none}
    return none
