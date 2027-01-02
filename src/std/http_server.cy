use encoding
use hash
use json_ 'json'
use net
use os
use random
use time

--| An HTTP/1.1 server on top of `net`. `serve` and `serve_parallel` answer the requests of a listener with a function
--| from a `Request` to a `Response`. `serve` runs all handlers on one thread, where they share memory. `serve_parallel`
--| runs each on a thread of its own, for handlers that compute or may panic.
--|
--| ```cy
--| use http_server
--| use net
--|
--| fn handle(req &http_server.Request) -> !http_server.Response:
--|     if req.path == '/health':
--|         return http_server.text('ok')
--|     return http_server.text('not found', 404)
--|
--| http_server.serve(net.listen('127.0.0.1', 8080)!, handle, {signals: {.interrupt, .terminate}})!
--| ```
--|
--| The server is meant to run in a trusted network or behind a proxy such as nginx, which does TLS and HTTP/2. It has
--| limits on sizes, times and connections, and rejects requests that a proxy and the server could read differently.
--| A response can go on after its head: `Response.stream` writes the body in pieces, as `events` does for server-sent
--| events, and `Response.takeover` gets the connection after a 101, as `websocket.upgrade` does for a WebSocket. It
--| does not have chunked request bodies (501) or a router.

--| The limits of a server, and how it stops.
type Options:
    --| The most bytes of the request line and the headers together. A longer head is answered with 431.
    max_head_bytes int = 16 * 1024
    --| The most bytes of a request body. A longer one is answered with 413 and is not read.
    max_body_bytes int = 1024 * 1024
    --| The most connections at a time. The next ones wait in the queue of the listener until one ends.
    max_connections int = 1024
    --| For `serve_parallel`, the most handlers at a time. A request past it is answered with 503.
    max_requests int = 256
    --| The time for a whole head to arrive, from its first byte. For the first request of a connection it starts when
    --| the client connects. A late head is answered with 408.
    head_timeout time.Duration = time.seconds(10)
    --| The time for a whole body to arrive. A late one is answered with 408.
    body_timeout time.Duration = time.seconds(30)
    --| The longest that a client may take no more bytes of a response. The connection is closed then.
    write_timeout time.Duration = time.seconds(30)
    --| How long a connection stays open without a request after a response. Keep it longer than that of a proxy in
    --| front (60 seconds in nginx), so that the proxy closes the connection first.
    idle_timeout time.Duration = time.seconds(75)
    --| The signals that stop the server, such as `{.interrupt, .terminate}`. They are caught only while the server
    --| waits for them, so a second one ends the program at once.
    signals []os.Signal = {}
    --| A future that stops the server when it completes.
    stop ?Future[void] = none
    --| When the server stops, how long it waits for the requests that are being answered.
    shutdown_timeout time.Duration = time.seconds(10)

--| A request of a client.
type Request:
    --| `GET`, `POST`, ... as it was sent.
    method  str
    --| The path of the target without the query, such as `/items/a%20b`. It is not decoded: split it at `/` first, and
    --| then use `url.decode_component` for a part.
    path    str
    --| The part of the target after `?`, or `''`. `url.parse_query` reads it.
    query   str
    --| The headers, by name in lower case. A header that came more than once has its values joined with `, `, and
    --| `cookie` with `; `.
    headers Map[str, str]
    body    []byte = {}
    --| The address of the client: its IP address and port. Behind a proxy such as nginx it is the address of the
    --| proxy, which tells the client's in a header that it sets, such as `X-Real-IP` or `X-Forwarded-For`. Trust that
    --| header only from the proxy: a client can send it too.
    remote  net.HostPort = {host: '', port: 0}

--| The value of the header `name`, whatever its case.
fn (&Request) header(name str) -> ?str:
    return self.headers.get(name.lower())

--| The body as text, or `error.Unicode` when it is not UTF-8.
fn (&Request) text() -> Utf8Error!str:
    return str.from_utf8(self.body)

--| The value of the cookie `name` that the client sent, or `none`. A value in double quotes comes without them. When
--| the client sent the name twice, as for two cookies with other paths, the first counts: browsers send the one with the
--| longer path first. To read several, `cookies` reads the header once.
--|
--| A subdomain can set a cookie with the same name for the whole domain. A session cookie named `__Host-sid` cannot be
--| set that way.
fn (&Request) cookie(name str) -> ?str:
    header := self.headers.get('cookie') ?else return none
    for header.split(';') |part|:
        pair := part.trim()
        eq := pair.index('=') ?else continue
        if name.len() > 0 and pair[0..eq].trim() == name:
            return unquote(pair[eq + 1..].trim())
    return none

--| The cookies that the client sent, by name. When a name came twice, the first value counts, as in `cookie`.
fn (&Request) cookies() -> Map[str, str]:
    var out Map[str, str] = {}
    header := self.headers.get('cookie') ?else return out
    for header.split(';') |part|:
        pair := part.trim()
        eq := pair.index('=') ?else continue
        name := pair[0..eq].trim()
        if name.len() > 0 and !out.contains(name):
            out[name] = unquote(pair[eq + 1..].trim())
    return out

-fn unquote(v str) -> str:
    if v.len() >= 2 and v.starts_with('"') and v.ends_with('"'):
        return v[1..v.len() - 1]
    return v

--| Which requests from other sites carry a cookie: its `SameSite` attribute.
type SameSite enum:
    --| Only requests from the site itself.
    case strict
    --| Also a link from another site that the user follows (a `GET`). Browsers take this for a cookie without
    --| `SameSite`.
    case lax
    --| All requests, also a form or a script of another site. The cookie must be `secure`.
    case none

--| A cookie that a response sets with a `Set-Cookie` header (RFC 6265). Only `name` and `value` are needed:
--| ```cy
--| res.set_cookie({name: 'sid', value: id, secure: true, max_age: 7 * 24 * 3600})
--| ```
--| The defaults keep it from scripts (`http_only`) and from most requests of other sites (`same_site: .lax`). Give
--| `secure: true` when the site is on HTTPS, so that it is never sent without TLS.
type Cookie:
    --| A token: letters, digits and ``!#$%&'*+-.^_`|~``.
    name      str
    --| What the client sends back. It may not have spaces, `"`, `,`, `;`, `\\` or control characters: encode other
    --| text with `url.encode_component` or base64 (`encoding.base64_encode(x, {url: true})`).
    value     str
    --| The paths that get it: `/` is all of the site.
    path      str = '/'
    --| `''` keeps it to the host that set it. A domain such as `example.com` sends it to its subdomains too.
    domain    str = ''
    --| The seconds that it lasts. `none` ends it when the browser closes, and `0` removes it at once.
    max_age   ?int = none
    --| Only over HTTPS.
    secure    bool = false
    --| Not readable by scripts in the page (`document.cookie`).
    http_only bool = true
    same_site SameSite = .lax

--| The value of the `Set-Cookie` header: `sid=abc; Path=/; Max-Age=60; HttpOnly; SameSite=Lax`. It does not check
--| the cookie: the server does that when it sends a response.
fn (&Cookie) text() -> str:
    var parts []str = {'%{self.name}=%{self.value}'}
    if self.path.len() > 0:
        parts << 'Path=%{self.path}'
    if self.domain.len() > 0:
        parts << 'Domain=%{self.domain}'
    if self.max_age |age|:
        parts << 'Max-Age=%{age}'
    if self.secure:
        parts << 'Secure'
    if self.http_only:
        parts << 'HttpOnly'
    site := switch self.same_site:
        case .strict => 'Strict'
        case .lax => 'Lax'
        case .none => 'None'
    parts << 'SameSite=%{site}'
    return parts.join('; ')

-- Whether `d` is empty or a host name for `Domain`: letters, digits, `-` and `.`, with one `.` before it at most.
-fn is_cookie_domain(d str) -> bool:
    name := if (d.starts_with('.')) d[1..] else d
    if d.len() > 0 and name.len() == 0:
        return false
    for name |b|:
        if !((b >= 'a' and b <= 'z') or (b >= 'A' and b <= 'Z') or (b >= '0' and b <= '9') or b == '-' or b == '.'):
            return false
    return !name.starts_with('.') and !name.contains('..')

-- Why a cookie cannot be sent, as `bad_response` tells it.
-fn bad_cookie(c &Cookie) -> ?str:
    if !is_token(c.name):
        return 'a cookie name is not a token'
    for c.value |b|:
        if b <= ' ' or b >= 0x7f or b == '"' or b == ',' or b == ';' or b == '\\':
            return 'the value of the cookie `%{c.name}` has a character that a cookie cannot have'
    if c.path.len() > 0:
        if !c.path.starts_with('/'):
            return 'the path of the cookie `%{c.name}` does not start with `/`'
        for c.path |b|:
            if b < ' ' or b >= 0x7f or b == ';':
                return 'the path of the cookie `%{c.name}` has a character that a path of a cookie cannot have'
    if !is_cookie_domain(c.domain):
        return 'the domain of the cookie `%{c.name}` is not a host name'
    -- Browsers drop a cookie with one of these prefixes that does not keep their rules (RFC 6265bis, 4.1.3).
    lower := c.name.lower()
    if (lower.starts_with('__secure-') or lower.starts_with('__host-')) and !c.secure:
        return 'the cookie `%{c.name}` needs `secure` for its prefix'
    if lower.starts_with('__host-') and (c.path != '/' or c.domain.len() > 0):
        return 'the cookie `%{c.name}` needs `path: \'/\'` and no `domain` for its prefix `__Host-`'
    if c.max_age |age|:
        if age < 0:
            return 'the cookie `%{c.name}` has a `max_age` below 0'
    if c.same_site == .none and !c.secure:
        return 'the cookie `%{c.name}` has `same_site: .none` without `secure`, which browsers refuse'
    return none

--| What a handler answers. The server adds `Date`, `Content-Length` and `Connection`.
type Response:
    status  int = 200
    --| The headers to send. A name that is not a token, a value with a line break, and the headers that the server
    --| sets itself (`Content-Length`, `Transfer-Encoding`, `Connection`) make the response an error of the handler
    --| (500).
    headers Map[str, str] = {}
    body    []byte = {}
    --| The cookies to set, each with a `Set-Cookie` header of its own. A `Set-Cookie` in `headers` is an error of the
    --| handler: a header that comes more than once cannot be a key of the map.
    cookies []Cookie = {}
    --| A function that writes the body after the head, in pieces, instead of `body`: for a response that goes on, such
    --| as the server-sent events of `events`. The server sends it with `Transfer-Encoding: chunked` (to HTTP/1.0
    --| without a length, and closes the connection after it) and calls it in the fiber of the connection, also in
    --| `serve_parallel`, where its panic ends the server too. A `HEAD` request gets the head alone.
    stream  ?Func[fn(&&Stream) -> !void] = none
    --| For a response with the status 101: a function that gets the connection after the head, with the bytes that the
    --| client sent after its request. The server leaves the connection to it, and it runs in the fiber of the
    --| connection. The server writes `Connection: Upgrade`; the handler gives `Upgrade`. An HTTP/1.0 request gets 400
    --| instead. `websocket.upgrade` makes such a response. The function runs on the server thread also in
    --| `serve_parallel`, so its panic ends the server, and when the server stops it is cancelled after
    --| `Options.shutdown_timeout`. Its `Takeover` tells it that the server stops, so that it can end first.
    takeover ?Func[fn(sink net.Conn, []byte, Takeover) -> !void] = none

--| What the function of `Response.takeover` gets with the connection: a way to learn that the server stops.
--| `websocket.upgrade` closes its WebSocket with 1001 (Going Away) then.
type Takeover:
    -server ^Server
    -id     int

--| Whether the server is stopping.
fn (&Takeover) stopping() -> bool:
    return self.server.stopping

--| Calls `f` when the server starts to stop, in a fiber of its own, and soon when it is stopping already. A later
--| call replaces `f`. The function should not wait for long: it is cancelled with the others after
--| `Options.shutdown_timeout`. It is not called once the function of `takeover` returned, and not when the fiber of
--| `serve` is cancelled instead of stopped.
fn (&Takeover) on_stop(f Func[fn() -> void]):
    s := self.server
    s.stop_hooks[self.id] = f
    if s.stopping:
        s.group.start(run_hook, {s, self.id})

-- Calls the function of the takeover `id`, unless the takeover returned (and took it away) since the fiber started.
-fn run_hook(s ^Server, id int) -> void:
    f := s.stop_hooks.get(id) ?else return
    f()

--| The body of a response that `Response.stream` writes. Each `write` goes out at once as a chunk, within
--| `Options.write_timeout`. A write fails when the client left, and the function should return that error.
type Stream:
    with NoCopy
    -server  ^Server
    -client  ^Client
    -chunked bool
    -broken  bool = false

--| Writes `text` to the client.
fn (&&Stream) write(text str) -> !void:
    self.write(text.span())!

--| Writes `data` to the client. Empty data writes nothing.
fn (&&Stream) write(data [&const]byte) -> !void:
    if data.len() == 0:
        return
    if self.broken:
        return error.Closed
    var out []byte = {}
    if self.chunked:
        out += '%{data.len().fmt(.hex)}\r\n'.to_bytes()
    out += data
    if self.chunked:
        out += '\r\n'.to_bytes()
    self.put(out.span()) !else |err|:
        self.broken = true
        return err

-fn (&Stream) put(data [&const]byte) -> !void:
    self.client.conn.set_timeout(self.server.opts.write_timeout)!
    self.client.conn.write(data)!

--| Whether the server is stopping. A function that writes until the client leaves can return then; after
--| `Options.shutdown_timeout` it is cancelled where it waits.
fn (&Stream) stopping() -> bool:
    return self.server.stopping

--| A server-sent event, for `Stream.event`.
type Event:
    --| The data. Each line of it becomes a `data:` line, and the client joins them with `\n`.
    data  str
    --| The type of the event (`event:`), which the `addEventListener` of a browser takes. `''` is `message`.
    event str = ''
    --| The id (`id:`), which a client that connects again sends back in `Last-Event-ID`.
    id    ?str = none
    --| How long a client waits before it connects again (`retry:`).
    retry ?time.Duration = none

--| Writes a server-sent event with `data`, of the type `message`.
fn (&&Stream) event(data str) -> !void:
    self.event(Event{data: data})!

--| Writes a server-sent event. An `event` or `id` with a line break or a NUL, and a negative `retry`, are
--| `error.InvalidArgument`, and nothing is written.
fn (&&Stream) event(e Event) -> !void:
    var out []str = {}
    if e.event.len() > 0:
        check_field(e.event)!
        out << 'event: %{e.event}\n'
    if e.id |id|:
        check_field(id)!
        out << 'id: %{id}\n'
    if e.retry |retry|:
        if retry < time.millis(0):
            return error.InvalidArgument
        out << 'retry: %{retry.millis()}\n'
    for lines_of(e.data) |line|:
        out << 'data: %{line}\n'
    out << '\n'
    self.write(out.join(''))!

--| Writes a comment, which clients drop: a keep-alive for a proxy that closes idle connections, with `comment('')`.
fn (&&Stream) comment(text str) -> !void:
    var out []str = {}
    for lines_of(text) |line|:
        out << if (line.len() > 0) ': %{line}\n' else ':\n'
    self.write(out.join(''))!

-- A line break would begin another field, and a NUL is dropped by clients.
-fn check_field(value str) -> !void:
    if value.contains('\r') or value.contains('\n') or value.contains('\x00'):
        return error.InvalidArgument

-- The lines of `text`, split at `\r\n`, `\r` and `\n` as a client of server-sent events splits them.
-fn lines_of(text str) -> []str:
    return text.replace('\r\n', '\n').replace('\r', '\n').split('\n')

--| A response of server-sent events (`text/event-stream`): `handler` writes them with `Stream.event` until the client
--| leaves or it returns. The response is not cached, and `X-Accel-Buffering: no` keeps nginx from holding it back. A
--| client that connects again sends the id of the last event in the header `Last-Event-ID`.
fn events(handler Func[fn(&&Stream) -> !void]) -> Response:
    var headers Map[str, str] = {
        'Content-Type': 'text/event-stream',
        'Cache-Control': 'no-cache',
        'X-Accel-Buffering': 'no',
    }
    return Response{headers: move headers, stream: handler}

--| Adds `cookie` to the cookies that the response sets.
fn (&&Response) set_cookie(cookie Cookie):
    self.cookies << cookie

--| Tells the client to remove the cookie `name` of the whole site (`path: '/'`). A cookie with another path or a
--| domain needs a `set_cookie` with those and `max_age: 0`.
fn (&&Response) delete_cookie(name str):
    self.cookies << Cookie{name: name, value: '', max_age: 0}

--| A response with a text (`text/plain`).
fn text(body str) -> Response:
    return text(body, 200)

fn text(body str, status int) -> Response:
    return with_type('text/plain; charset=utf-8', body, status)

--| A response with `value` as JSON, encoded by `json.encode`.
fn json(value %T) -> Response:
    return json(value, 200)

fn json(value %T, status int) -> Response:
    return with_type('application/json', json_.encode(value), status)

--| A response that sends the client to `location`, with status 302 or another 3xx status. After a 303 the client sends
--| a `GET`. With 307 and 308 it repeats the request.
fn redirect(location str) -> Response:
    return redirect(location, 302)

fn redirect(location str, status int) -> Response:
    var headers Map[str, str] = {}
    headers['Location'] = location
    return Response{status: status, headers: move headers}

-fn with_type(content_type str, body str, status int) -> Response:
    var headers Map[str, str] = {}
    headers['Content-Type'] = content_type
    return Response{status: status, headers: move headers, body: body.to_bytes()}

--| What answers a request. A function, or a closure that captures the state of the server. In `serve_parallel` the
--| thread of each request gets a copy of what the closure captured, so a change that a handler makes to it is not seen
--| by the others.
type Handler = Func[fn(&Request) -> !Response]

--| Answers the requests that come to `listener` with `handler` until the server is stopped (`Options.signals`,
--| `Options.stop`). Without either it runs on.
--|
--| Each connection has a fiber on this thread, and the handler runs in it. So handlers share the memory of the program
--| without locks. While a handler waits (`net`, `http`, `os.cmd`, `time.sleep`, the `await` of a `spawn`), the others
--| go on. A handler that computes keeps all of them waiting, and a panic in a handler ends the server.
--|
--| An error that a handler returns is written to stderr and answered with 500, without its name.
--|
--| To stop, the server closes the listener and the connections without a request, waits up to
--| `Options.shutdown_timeout` for the requests being answered, and returns. Handlers that are not done by then are
--| cancelled where they wait.
--|
--| The errors are `error.InvalidArgument` for a limit that is not positive, and those of the listener.
fn serve(listener net.Listener, handler Handler, opts Options) -> !void:
    serve_with(move listener, Runner.shared(handler), move opts)!

--| Answers the requests that come to `listener` like `serve`, but runs `handler` on a thread of its own for each
--| request (`spawn`). So handlers that compute use all CPUs. A panic of a handler is written to stderr and answered
--| with 500, and the server goes on.
--|
--| About as many handlers compute at a time as there are CPUs, and the next ones wait for their turn. Handlers that
--| wait do not count. There is no time limit for a handler: one that never ends keeps its CPU until the program ends.
--|
--| The request and the response are copied between the threads, which costs more than the call of `serve` for a
--| handler that answers at once. A closure is copied for each request with what it captured, such as a table of
--| routes: keep that small, because the server copies it before it reads the next request. The handlers share no
--| lists, strings or maps, also not through a `global` or a captured `^T`: a counter in a capture does not add up. Use
--| `serve` for those. A closure that captured something that cannot be sent, such as a `^FutureResolver` or a
--| `^Func[...]`, panics at once, before the server takes a request.
--|
--| At most `Options.max_requests` handlers run at a time. The next requests are answered with 503.
--|
--| To stop, it does the same as `serve`. A handler that is not done after `Options.shutdown_timeout` loses its
--| connection. Its thread is not stopped before the program ends, and one that had no turn yet can still start.
fn serve_parallel(listener net.Listener, handler Handler, opts Options) -> !void:
    -- What a closure captured is known only at runtime. Sent once here, a capture that cannot be sent panics now and
    -- not at the first request.
    (spawn probe(handler)).await()
    serve_with(move listener, Runner.parallel(handler), move opts)!

-fn probe(handler Handler):
    pass

-- Where a handler runs. The rest of the server is the same for both.
-type Runner enum:
    case shared   Handler
    case parallel Handler

-fn serve_with(listener net.Listener, runner Runner, opts Options) -> !void:
    check(&opts)!
    signals := opts.signals
    group := ^Scope.new()
    server := ^Server{listener: move listener, runner: runner, opts: move opts, group: group}
    server.group.start(accept_all, {server})
    if signals.len() > 0 or server.opts.stop != none:
        server.group.start(wait_stop, {server})
    _ending := Ending{server: server}
    server.group.join()!

-- Ends the server when `serve` returns, and also when the fiber that runs `serve` is cancelled: the listener and the
-- connections close, and a trap is freed.
-type Ending:
    with NoCopy
    server ^Server

fn (&Ending) @deinit():
    s := self.server
    s.stopping = true
    s.group.abort()
    s.listener.close()
    for s.clients.values() |c|:
        c.conn.close()
    s.clients = {}
    s.stop_hooks = {}
    s.slot = none
    -- The scope and its fibers refer to the server and the server to the scope.
    s.group = ^Scope.new()

-fn check(opts &Options) -> !void:
    if opts.max_head_bytes <= 0 or opts.max_body_bytes < 0 or opts.max_connections <= 0 or
        opts.max_requests <= 0:
        return error.InvalidArgument
    zero := time.millis(0)
    for {opts.head_timeout, opts.body_timeout, opts.write_timeout, opts.idle_timeout} |d|:
        if d <= zero:
            return error.InvalidArgument
    if opts.shutdown_timeout < zero:
        return error.InvalidArgument

-- The connections.

-type Server:
    listener net.Listener
    runner   Runner
    opts     Options
    group    ^Scope
    stopping bool = false
    clients  Map[int, ^Client] = {}
    next_id  int = 0
    -- The handlers of `serve_parallel` that run now.
    running  int = 0
    -- Set while `accept_all` waits for a connection to end.
    slot     ?FutureResolver[void] = none
    -- The functions that `Takeover.on_stop` gave, by the id of their takeover.
    stop_hooks Map[int, Func[fn() -> void]] = {}
    next_takeover int = 0
    -- The `Date` header of the second `date_sec`.
    date     str = ''
    date_sec int = -1

-type Client:
    conn    net.Conn
    -- The address of the other side, or `''` and 0 when the system could not tell.
    remote  net.HostPort
    -- The bytes that arrived and were not read as a request yet.
    pending []byte = {}
    -- From the first byte of a request to the end of its response.
    busy bool = false

-fn accept_all(s ^Server) -> !void:
    while !s.stopping:
        if s.clients.size() >= s.opts.max_connections:
            slot := FutureResolver.new(void)
            s.slot = slot
            slot.future().await()
            continue
        conn := s.listener.accept() !else |err|:
            if s.stopping:
                return
            if err == error.InvalidArgument or err == error.Unsupported:
                return err
            -- Such as too many open files, or a client that left before it was accepted. The server goes on.
            log('accept: %{err}')
            time.sleep(time.millis(100))
            continue
        id := s.next_id
        s.next_id += 1
        remote := conn.peer() !else net.HostPort{host: '', port: 0}
        client := ^Client{conn: move conn, remote: remote}
        s.clients[id] = client
        s.group.start(serve_client, {s, client, id})

-fn serve_client(s ^Server, c ^Client, id int):
    -- An error of the socket ends this connection only.
    answer_all(s, c) !else |err|:
        pass
    c.conn.close()
    _ = s.clients.remove(id)
    if s.slot |slot|:
        s.slot = none
        slot.complete()

-- Waits for a signal or for the future, and stops the server.
-fn wait_stop(s ^Server) -> void:
    wait_reason(s)
    s.stopping = true
    s.listener.close()
    for s.clients.values() |c|:
        if !c.busy:
            c.conn.close()
    if s.slot |slot|:
        s.slot = none
        slot.complete()
    -- Each in its own fiber, so that one that waits does not hold the others or the deadline.
    for s.stop_hooks.keys() |id|:
        s.group.start(run_hook, {s, id})
    s.group.cancel_after(s.opts.shutdown_timeout)

-fn wait_reason(s ^Server):
    if s.opts.signals.len() == 0:
        if s.opts.stop |stop|:
            stop.await()
        return
    trap := os.trap(s.opts.signals)
    stop := s.opts.stop ?else:
        _ = trap.wait()
        return
    while trap.try_wait() == none:
        time.await_timeout(stop, time.millis(20)) !else:
            continue
        return

-- Answers the requests of a connection until it ends.
-fn answer_all(s ^Server, c ^Client) -> !void:
    first := true
    while !s.stopping:
        head := read_head(s, c, first) !else |err|:
            refuse(s, c, err)!
            return
        first = false
        body := read_body(s, c, &head) !else |err|:
            refuse(s, c, err)!
            return
        keep := head.keep
        is_head := head.method == 'HEAD'
        is_11 := head.is_11
        name := '%{head.method} %{head.path}'
        req := Request{method: head.method, path: head.path, query: head.query, headers: move head.headers, body: body,
            remote: c.remote}
        res := run(s, move req)
        if res.takeover != none and !is_11:
            -- HTTP/1.0 has no upgrade (RFC 9110, 7.8).
            res = text('Bad Request', 400)
        -- A client that sends requests without a pause would keep the other fibers waiting, because its socket is
        -- always ready. This also lets a handler that stopped the server see it stop here.
        suspend
        keep = keep and !s.stopping
        if res.stream != none and !is_11:
            -- Without chunks, the end of the body is the end of the connection.
            keep = false
        send(s, c, &res, is_head, keep, is_11)!
        if res.takeover |take|:
            conn := c.conn.take()
            pending := c.pending
            c.pending = {}
            id := s.next_takeover
            s.next_takeover += 1
            res_take := take(move conn, pending, Takeover{server: s, id: id})
            if s.stop_hooks.contains(id):
                s.stop_hooks.remove(id)
            res_take !else |err|:
                log('%{name}: %{str(err).escape()}')
            return
        if res.stream |stream|:
            if !is_head:
                w := Stream{server: s, client: c, chunked: is_11}
                stream(&&w) !else |err|:
                    -- The client left, or the function failed. The connection ends without the last chunk, so that
                    -- the client knows that the body was cut.
                    if !w.broken:
                        log('%{name}: %{str(err).escape()}')
                    return
                if is_11:
                    w.put('0\r\n\r\n'.span())!
        -- The server may have been stopped while the response was sent.
        if !keep or s.stopping:
            finish(c)!
            return
        c.busy = false

-- Reads up to the empty line that ends a head and parses it. The bytes after it stay in `c.pending`.
-fn read_head(s ^Server, c ^Client, first bool) -> !Head:
    c.busy = false
    idle_end := time.monotonic() + (if (first) s.opts.head_timeout else s.opts.idle_timeout)
    deadline := idle_end
    -- Where the search for the end of the head goes on.
    from := 0
    while:
        -- An empty line before the request line is skipped (RFC 9112, 2.2). It does not begin a request.
        while c.pending.len() >= 2 and c.pending[0] == '\r' and c.pending[1] == '\n':
            drop(c, 2)
            from = 0
        busy := c.pending.len() > 0
        if busy != c.busy:
            c.busy = busy
            deadline = if (busy and !first) time.monotonic() + s.opts.head_timeout else idle_end
        if head_end(&c.pending, from) |end|:
            if end > s.opts.max_head_bytes:
                return error.HeadTooLarge
            text := str.from_utf8(c.pending[0..end]) !else:
                return error.BadRequest
            drop(c, end + 4)
            return parse_head(text)
        if c.pending.len() > s.opts.max_head_bytes:
            return error.HeadTooLarge
        from = max(0, c.pending.len() - 3)
        fill(c, deadline)!

-- The index of the empty line that ends the head.
-fn head_end(buf &[]byte, from int) -> ?int:
    i := from
    n := buf.len()
    while i + 3 < n:
        at := buf[i..].span().index('\r') ?else return none
        i += at
        if i + 3 < n and buf[i + 1] == '\n' and buf[i + 2] == '\r' and buf[i + 3] == '\n':
            return i
        i += 1
    return none

-- Takes `n` bytes off the front. An empty slice would still hold the buffer, such as that of a large body, while the
-- connection is idle.
-fn drop(c ^Client, n int):
    c.pending = if (n == c.pending.len()) []byte{} else c.pending[n..]

-- Reads more bytes into `c.pending`, up to `deadline` of the monotonic clock.
-fn fill(c ^Client, deadline time.Duration) -> !void:
    -- A client that sends without a pause has a socket that is always ready, so `read` alone would never let another
    -- fiber run. This comes before the read, so that a stop finds `busy` set for all bytes that were read.
    suspend
    left := deadline - time.monotonic()
    if left <= time.millis(0):
        return error.TimedOut
    c.conn.set_timeout(left)!
    buf := [4096]byte(0)
    n := c.conn.read(buf[..])!
    if n == 0:
        return error.Closed
    c.pending += buf[0..n]

-fn read_body(s ^Server, c ^Client, head &Head) -> ![]byte:
    if head.length > s.opts.max_body_bytes:
        return error.BodyTooLarge
    if head.length == 0:
        return {}
    if head.expects and c.pending.len() < head.length:
        c.conn.set_timeout(s.opts.write_timeout)!
        c.conn.write('HTTP/1.1 100 Continue\r\n\r\n')!
    deadline := time.monotonic() + s.opts.body_timeout
    while c.pending.len() < head.length:
        fill(c, deadline)!
    body := c.pending[0..head.length]
    drop(c, head.length)
    return body

-- Runs the handler. Its error is logged, and the client gets a 500 that does not tell what went wrong.
-fn run(s ^Server, req Request) -> Response:
    name := '%{req.method} %{req.path}'
    switch s.runner:
        case .shared |handler|:
            return checked(name, handler(&req))
        case .parallel |handler|:
            if s.running >= s.opts.max_requests:
                return text('Service Unavailable', 503)
            s.running += 1
            -- Not a thread of the scope: its panic would end the server where the scope joins, and a handler that never
            -- ends would keep the server from stopping.
            how := (spawn call(handler, move req)).outcome()
            s.running -= 1
            switch how:
                case .done:
                    return checked(name, move how.!done)
                case .panicked |msg|:
                    return failed(name, 'panic: %{msg}')
                case .cancelled:
                    return failed(name, 'the thread was cancelled')

-- The thread of a request.
-fn call(handler Handler, req Request) -> !Response:
    return handler(&req)

-fn checked(name str, answer !Response) -> Response:
    res := (move answer) !else |err|:
        return failed(name, str(err))
    if bad_response(&res) |why|:
        return failed(name, why)
    return res

-fn failed(name str, why str) -> Response:
    -- A panic message can have bytes of the request. Escaped, it stays on its line of the log.
    log('%{name}: %{why.escape()}')
    return text('Internal Server Error', 500)

-- Why a response cannot be sent. A line break in a header would let a value from outside write a response of its own.
-fn bad_response(res &Response) -> ?str:
    if res.takeover != none:
        if res.status != 101:
            return 'a response with `takeover` has the status 101, found %{res.status}'
        if res.stream != none or res.body.len() > 0:
            return 'a response with `takeover` has no body'
        has_upgrade := false
        for res.headers |e|:
            if e.key.lower() == 'upgrade':
                has_upgrade = true
        if !has_upgrade:
            return 'a response with `takeover` needs an `Upgrade` header'
    else res.status < 200 or res.status > 599:
        return 'the status %{res.status} is not one of a response'
    if res.stream != none:
        if res.body.len() > 0:
            return 'a response with `stream` has no `body`'
        if res.status == 204 or res.status == 205 or res.status == 304:
            return 'a response with the status %{res.status} has no body to stream'
    var names Set[str] = {}
    for res.headers |e|:
        if !is_token(e.key):
            return 'a header name is not a token'
        if names.contains(e.key.lower()):
            return 'the header `%{e.key}` is there twice, in upper and lower case'
        names.add(e.key.lower())
        if has_control(e.value):
            return 'the value of the header `%{e.key}` has a control character'
        switch e.key.lower():
            case 'content-length', 'transfer-encoding', 'connection':
                return 'the server sets the header `%{e.key}`'
            case 'set-cookie':
                return 'a `Set-Cookie` goes in `cookies`, not in `headers`'
            else:
                pass
    for res.cookies |c|:
        if bad_cookie(&c) |why|:
            return why
    return none

-fn send(s ^Server, c ^Client, res &Response, is_head bool, keep bool) -> !void:
    send(s, c, res, is_head, keep, true)!

-fn send(s ^Server, c ^Client, res &Response, is_head bool, keep bool, is_11 bool) -> !void:
    var head []str = {'HTTP/1.1 %{res.status} %{reason(res.status)}\r\n'}
    has_date := false
    for res.headers |e|:
        if e.key.lower() == 'date':
            has_date = true
        head << '%{e.key}: %{e.value}\r\n'
    for res.cookies |cookie|:
        head << 'Set-Cookie: %{cookie.text()}\r\n'
    if !has_date:
        head << 'Date: %{now_date(s)}\r\n'
    -- A 204, a 205 and a 304 have no body. Only the 205 tells its length then (RFC 9110, 8.6 and 15.3.6).
    empty := res.status == 204 or res.status == 205 or res.status == 304
    if res.takeover != none:
        head << 'Connection: Upgrade\r\n\r\n'
    else:
        if res.status == 205:
            head << 'Content-Length: 0\r\n'
        else res.stream != none:
            if is_11:
                head << 'Transfer-Encoding: chunked\r\n'
        else !empty:
            head << 'Content-Length: %{res.body.len()}\r\n'
        head << if (keep) 'Connection: keep-alive\r\n\r\n' else 'Connection: close\r\n\r\n'
    out := head.join('').to_bytes()
    if !empty and !is_head:
        out += res.body
    c.conn.set_timeout(s.opts.write_timeout)!
    c.conn.write(out.span())!

-- Answers a request that could not be read, and ends the connection. A connection that closed, or that had no request
-- when its time was up, gets no answer.
-fn refuse(s ^Server, c ^Client, err error) -> !void:
    status := switch err:
        case error.BadRequest => 400
        case error.BodyTooLarge => 413
        case error.HeadTooLarge => 431
        case error.NotSupported => 501
        case error.BadVersion => 505
        case error.TimedOut => 408
        else => return
    if !c.busy:
        return
    res := text(reason(status), status)
    send(s, c, &res, false, false)!
    finish(c)!

-- Ends a connection after its last response. What the client still sends is read until it closes, for a moment at most.
-- If the socket closed with bytes that were not read, the client would get a reset, which can cut off the response.
-fn finish(c ^Client) -> !void:
    c.conn.close_write()!
    deadline := time.monotonic() + time.seconds(1)
    read := 0
    while read < 1024 * 1024:
        c.pending = {}
        fill(c, deadline)!
        read += c.pending.len()

-- The text of the `Date` header, made once a second.
-fn now_date(s ^Server) -> str:
    now := time.now()
    sec := now.unix()
    if sec != s.date_sec:
        s.date = now.utc().format('%a, %d %b %Y %H:%M:%S GMT') !else ''
        s.date_sec = sec
    return s.date

-fn log(msg str):
    _ = os.stderr().write('http_server: %{msg}\n')

-- The head of a request.

-type HeadError error:
    case BadRequest
    case NotSupported
    case BadVersion

-type Head:
    method  str
    path    str
    query   str
    headers Map[str, str]
    -- Whether the connection stays open after the response.
    keep    bool
    -- The length of the body.
    length  int
    -- Whether the client waits for `100 Continue` before it sends the body.
    expects bool
    -- Whether the request is HTTP/1.1, which takes a chunked response.
    is_11   bool

-- Reads the text of a head without the empty line at its end. What a proxy could read in another way is refused, so
-- that no request hides in the body of another one (request smuggling, RFC 9112 11.2).
-fn parse_head(text_ str) -> HeadError!Head:
    lines := text_.split('\r\n')
    words := lines[0].split(' ')
    if words.len() != 3 or !is_token(words[0]):
        return error.BadRequest
    version := words[2]
    if version != 'HTTP/1.1' and version != 'HTTP/1.0':
        if version.len() == 8 and version.starts_with('HTTP/') and version[6] == '.':
            return error.BadVersion
        return error.BadRequest
    target := read_target(words[0], words[1])!

    var headers Map[str, str] = {}
    for lines[1..] |line|:
        colon := line.index(':') ?else:
            return error.BadRequest
        name := line[0..colon]
        -- This also refuses a space before the colon and a line that continues the one before.
        if !is_token(name) or has_control(line):
            return error.BadRequest
        name = name.lower()
        value := line[colon + 1..].trim()
        if headers.get(name) |before|:
            if name == 'content-length' or name == 'host' or name == 'transfer-encoding':
                return error.BadRequest
            value = before + (if (name == 'cookie') '; ' else ', ') + value
        headers[name] = value

    is_11 := version == 'HTTP/1.1'
    if headers.get('host') |host|:
        if host != '' and !is_host(host):
            return error.BadRequest
    else is_11:
        return error.BadRequest
    -- The host of a whole URL counts, and not that of the header (RFC 9112, 3.2.2).
    if target.host |host|:
        headers['host'] = host
    length := 0
    if headers.get('content-length') |text|:
        length = read_length(text)!
    if headers.contains('transfer-encoding'):
        if !is_11 or headers.contains('content-length'):
            return error.BadRequest
        return error.NotSupported
    options := (headers.get('connection') ?else '').lower().split(',')
    close := false
    keep_alive := false
    for options |opt|:
        switch opt.trim():
            case 'close': close = true
            case 'keep-alive': keep_alive = true
            else: pass
    expects := is_11 and (headers.get('expect') ?else '').lower() == '100-continue'
    return Head{
        method: words[0],
        path: target.path,
        query: target.query,
        headers: move headers,
        -- HTTP/1.0 closes the connection unless the client asks to keep it.
        keep: !close and (is_11 or keep_alive),
        length: length,
        expects: expects,
        is_11: is_11,
    }

-type Target:
    path  str
    query str
    -- The host of a whole URL.
    host  ?str = none

-- The target is a path, `*` for `OPTIONS`, or a whole URL as a proxy gets it.
-fn read_target(method str, text str) -> HeadError!Target:
    if has_control(text) or text.contains('\t') or text.contains('#'):
        return error.BadRequest
    if text == '*' and method == 'OPTIONS':
        return Target{path: '*', query: ''}
    rest := text
    var host ?str = none
    if text.lower().starts_with('http://'):
        rest = text[7..]
        at := min(rest.index('/') ?else rest.len(), rest.index('?') ?else rest.len())
        if !is_host(rest[0..at]):
            return error.BadRequest
        host = rest[0..at]
        rest = rest[at..]
        if rest == '' or rest[0] == '?':
            rest = '/' + rest
    if rest == '' or rest[0] != '/':
        return error.BadRequest
    at := rest.index('?') ?else:
        return Target{path: rest, query: '', host: host}
    return Target{path: rest[0..at], query: rest[at + 1..], host: host}

-- Whether `text` is a host with or without a port: a name, an IPv4 address or an IPv6 address in brackets.
-fn is_host(text str) -> bool:
    if !text.is_ascii() or has_control(text) or text.index_any(NotHost.span()) != none:
        return false
    name := text
    port := ''
    -- The colons of an IPv6 address are inside its brackets.
    if text.last_index(':') |at|:
        if at > (text.last_index(']') ?else -1):
            name = text[0..at]
            port = text[at + 1..]
    if name == '' or port.len() > 5:
        return false
    if port != '':
        n := read_length(port) !else 65536
        if n > 65535:
            return false
    if name[0] == '[':
        return name.index(']') == name.len() - 1 and name.last_index('[') == 0 and name.count(':') >= 2
    return !name.contains(':') and !name.contains('[') and !name.contains(']')

-const NotHost = "\t \"#,/<>?@\\^`{|}"

-- A `Content-Length` is digits only: no sign, no list.
-fn read_length(text str) -> HeadError!int:
    if text == '':
        return error.BadRequest
    n := 0
    for text.to_bytes() |b|:
        if b < '0' or b > '9':
            return error.BadRequest
        -- A length that does not fit stays larger than any limit.
        n = if (n > MaxLength) n else n * 10 + int(b - '0')
    return n

-const MaxLength = 1_000_000_000_000_000

-- The control characters but the tab.
-const Controls = '\x00\x01\x02\x03\x04\x05\x06\x07\x08\x0a\x0b\x0c\x0d\x0e\x0f\x10\x11\x12\x13\x14\x15\x16\x17\x18\x19\x1a\x1b\x1c\x1d\x1e\x1f\x7f'
-- With the characters above, the ASCII characters that a token does not have.
-const Separators = "\t \"(),/:;<=>?@[\\]{}"

-fn has_control(text str) -> bool:
    return text.index_any(Controls.span()) != none

-- Whether `s` is a token of RFC 9110, such as a method or the name of a header.
-fn is_token(s str) -> bool:
    return s.len() > 0 and s.is_ascii() and !has_control(s) and s.index_any(Separators.span()) == none

-- The text after the status code (RFC 9110, 15).
-fn reason(status int) -> str:
    return switch status:
        case 101 => 'Switching Protocols'
        case 200 => 'OK'
        case 201 => 'Created'
        case 202 => 'Accepted'
        case 204 => 'No Content'
        case 206 => 'Partial Content'
        case 301 => 'Moved Permanently'
        case 302 => 'Found'
        case 303 => 'See Other'
        case 304 => 'Not Modified'
        case 307 => 'Temporary Redirect'
        case 308 => 'Permanent Redirect'
        case 400 => 'Bad Request'
        case 401 => 'Unauthorized'
        case 403 => 'Forbidden'
        case 404 => 'Not Found'
        case 405 => 'Method Not Allowed'
        case 408 => 'Request Timeout'
        case 409 => 'Conflict'
        case 410 => 'Gone'
        case 413 => 'Content Too Large'
        case 415 => 'Unsupported Media Type'
        case 422 => 'Unprocessable Content'
        case 426 => 'Upgrade Required'
        case 429 => 'Too Many Requests'
        case 431 => 'Request Header Fields Too Large'
        case 500 => 'Internal Server Error'
        case 501 => 'Not Implemented'
        case 502 => 'Bad Gateway'
        case 503 => 'Service Unavailable'
        case 504 => 'Gateway Timeout'
        case 505 => 'HTTP Version Not Supported'
        else => ''

--| Returns a token against cross-site request forgery (CSRF) for the session `session`, signed with `secret` by
--| HMAC-SHA-256, like Bun's `CSRF.generate`. Put it in a hidden field of each form (or a header that a script sends),
--| and check it with `csrf_verify` when the form comes back. A page of another site cannot read it, so it cannot send
--| a request that has it.
--|
--| `session` binds the token to one user: the id of the session, or a random value that the server keeps in a cookie
--| of its own. A token of one session does not pass for another, and an empty `session` panics. A token can be used
--| again until it is too old: it is not spent by `csrf_verify`. `secret` is a key of at least 16 bytes that only the
--| server knows, such as `os.get_env('CSRF_SECRET')`; it panics when it is shorter.
--| ```cy
--| token := http_server.csrf_token(secret, sid)
--| page := '<input type="hidden" name="csrf" value="%{token}">'
--| ```
fn csrf_token(secret str, session str) -> str:
    check_secret(secret)
    if session.len() == 0:
        panic('Expected a session for the CSRF token, found an empty one.')
    nonce := encoding.base64_encode(random.secure_bytes(12), {url: true, pad: false})
    body := '%{nonce}.%{time.now().unix()}'
    return '%{body}.%{csrf_sign(secret, session, body)}'

--| Returns whether `token` is one that `csrf_token` made with `secret` for `session` in the last 24 hours.
fn csrf_verify(token str, secret str, session str) -> bool:
    return csrf_verify(token, secret, session, time.hours(24))

--| Returns whether `token` is one that `csrf_token` made with `secret` for `session`, no longer than `max_age` ago. The
--| time of the comparison does not depend on where the signature differs.
fn csrf_verify(token str, secret str, session str, max_age time.Duration) -> bool:
    check_secret(secret)
    dot := token.last_index('.') ?else return false
    body := token[0..dot]
    if !hash.equal(token[dot + 1..].span(), csrf_sign(secret, session, body).span()):
        return false
    at := body.index('.') ?else return false
    sec := int.parse(body[at + 1..]) !else return false
    now := time.now().unix()
    if sec < 0:
        return false
    -- A token from the future: a clock that moved back, by a minute at most.
    if sec > now + 60:
        return false
    return time.seconds(now - sec) <= max_age

-fn check_secret(secret str):
    if secret.len() < 16:
        panic('Expected a CSRF secret of 16 bytes or more, found %{secret.len()}.')

-fn csrf_sign(secret str, session str, body str) -> str:
    -- The length of `session` first, so that no other session and body give the same message.
    d := hash.hmac(.sha256, secret, '%{session.len()}:%{session}:%{body}')
    return encoding.base64_encode(d.bytes, {url: true, pad: false})
