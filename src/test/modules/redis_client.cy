use net
use redis
use t 'test'
use time

-- The client against a server that answers each command with bytes from a script: RESP3 and RESP2 replies, replies
-- in pieces, pushes between replies, bytes that are not a reply, and connections that break. Then pools.

-- What the server does for one command: it checks that the command is `want` (its words joined by spaces) and sends
-- the pieces of `reply`, with `pause` milliseconds before each piece after the first. An empty `want` sends without
-- waiting for a command. `close` ends the connection after the reply. `*` answers the rest from a table (`free`).
type Step:
    want  str
    reply []str = {}
    pause int = 0
    close bool = false

type Peer:
    with NoCopy
    conn net.Conn
    -- The connection is the `id`th that the server accepted.
    id   int
    buf  []byte = {}

fn (&&Peer) line() -> !?str:
    while:
        if self.buf.len() > 0:
            if self.buf.span().index('\n') |at|:
                s := str(self.buf[0..at - 1])
                self.buf = self.buf[at + 1..]
                return s
        chunk := [4096]byte(0)
        n := self.conn.read(chunk[..])!
        if n == 0:
            return none
        self.buf += chunk[0..n]

-- The next command, its words joined by spaces, or `none` when the client closed the connection.
fn (&&Peer) command() -> !?str:
    head := self.line()! ?else return none
    n := int.parse(head[1..])!
    var words []str = {}
    for 0..n |i|:
        _ = self.line()!
        words += self.line()!.?
    return words.join(' ')

-- The server: the `i`th connection follows `scripts[i]`, and those after the last answer from the table. Each has a
-- fiber, so that a pool can hold several. `STOP` ends the server.
type Hub:
    listener net.Listener
    scripts  [][]Step
    group    ^Scope
    peers    []^Peer = {}
    stopping bool = false

fn serve(l net.Listener, scripts [][]Step) -> !void:
    hub := ^Hub{listener: move l, scripts: scripts, group: ^Scope.new()}
    hub.group.start(accept_all, {hub})
    hub.group.join()!

fn accept_all(hub ^Hub) -> !void:
    while !hub.stopping:
        conn := hub.listener.accept() !else |err|:
            if hub.stopping:
                return
            return err
        p := ^Peer{conn: move conn, id: hub.peers.len() + 1}
        hub.peers += p
        script := if (p.id <= hub.scripts.len()) hub.scripts[p.id - 1] else []Step{{want: '*'}}
        hub.group.start(session, {hub, p, script})

-- A client may close before the server is done with the script.
fn session(hub ^Hub, p ^Peer, script []Step):
    follow(hub, p, script) !else |err|:
        pass
    p.conn.close()

fn follow(hub ^Hub, p ^Peer, script []Step) -> !void:
    for script |step|:
        if step.want == '*':
            free(hub, p)!
            return
        if step.want != '':
            got := p.*.command()! ?else return
            if got != step.want:
                p.conn.write('-ERR test: want %{step.want}, got %{got}\r\n')!
                continue
        for step.reply |i, piece|:
            if i > 0 and step.pause > 0:
                time.sleep(time.millis(step.pause))
            p.conn.write(piece)!
        if step.close:
            return
    -- Waits for the client to close, so that it reads all.
    while p.*.command()! != none:
        pass

-- Answers whatever comes. `WHO` tells which connection it is, and `BLOCK` gets no answer.
fn free(hub ^Hub, p ^Peer) -> !void:
    queued := -1
    while p.*.command()! |cmd|:
        if queued >= 0 and cmd != 'EXEC':
            queued += 1
            p.conn.write('+QUEUED\r\n')!
            continue
        switch cmd:
            case 'MULTI':
                queued = 0
                p.conn.write('+OK\r\n')!
            case 'EXEC':
                p.conn.write('*%{queued}\r\n' + '+OK\r\n'.repeat(queued))!
                queued = -1
            case 'DISCARD':
                p.conn.write('-ERR DISCARD without MULTI\r\n')!
            case 'WATCH k':
                p.conn.write('+OK\r\n')!
            case 'BLOCK':
                pass
            case 'BLPOP q r 1':
                p.conn.write('*2\r\n$1\r\nr\r\n$1\r\nv\r\n')!
            case 'BRPOP q 0.250':
                time.sleep(time.millis(30))
                p.conn.write('*-1\r\n')!
            case 'HELLO 3':
                p.conn.write('%1\r\n$5\r\nproto\r\n:3\r\n')!
            case 'PING', 'SELECT 3':
                p.conn.write('+OK\r\n')!
            case 'WHO':
                who := 'c%{p.id}'
                p.conn.write('$%{who.len()}\r\n%{who}\r\n')!
            case 'STOP':
                hub.stopping = true
                hub.listener.close()
                for hub.peers |q|:
                    q.conn.close()
                return
            else:
                p.conn.write('-ERR test: no answer for %{cmd}\r\n')!

fn ok(want str) -> Step:
    return {want: want, reply: {'+OK\r\n'}}

fn says(want str, reply str) -> Step:
    return {want: want, reply: {reply}}

hello3 := says('HELLO 3', '%1\r\n$5\r\nproto\r\n:3\r\n')
msg := '>3\r\n$7\r\nmessage\r\n$2\r\nch\r\n$2\r\nhi\r\n'

scripts := [][]Step{
    -- RESP3, with a password, a name and a database.
    {
        says('HELLO 3 AUTH ann pw SETNAME me', '%1\r\n$5\r\nproto\r\n:3\r\n'),
        ok('SELECT 2'),
        {want: 'GET a', reply: {'$5\r\nhe', 'llo', '\r', '\n'}, pause: 5},
        -- An attribute is skipped.
        says('T double', '|1\r\n+ttl\r\n:3\r\n,1.5\r\n'),
        says('T verbatim', '=8\r\ntxt:abcd\r\n'),
        says('T big', '(12345678901234567890\r\n'),
        says('T bool', '#t\r\n'),
        says('T null', '_\r\n'),
        says('T set', '~2\r\n:1\r\n+two\r\n'),
        says('T blob error', '!9\r\nERR oops!\r\n'),
        says('HGETALL h', '%2\r\n$1\r\na\r\n$1\r\n1\r\n$1\r\nb\r\n$1\r\n2\r\n'),
        -- A push before the reply is kept for `next_message`.
        says('T push', msg + ':7\r\n'),
        says('GET w', '-WRONGTYPE Operation against a key holding the wrong kind of value\r\n'),
        says('GET ro', '-READONLY You can\'t write against a read only replica.\r\n'),
        says('T inf', ',-inf\r\n'),
        says('T nested', '*2\r\n*1\r\n$0\r\n\r\n%1\r\n:1\r\n_\r\n'),
        -- A pipeline: the commands come together and each gets its reply.
        says('INCR a', ':1\r\n'),
        says('NOPE', '-ERR unknown command\r\n'),
        says('GET a', '$1\r\n1\r\n'),
        -- A transaction that the server rejects before it runs.
        ok('MULTI'),
        says('INCR a', '+QUEUED\r\n'),
        says('NOPE', '-ERR unknown command \'NOPE\'\r\n'),
        says('EXEC', '-EXECABORT Transaction discarded because of previous errors.\r\n'),
        -- One that a `WATCH` aborts.
        ok('MULTI'),
        says('INCR a', '+QUEUED\r\n'),
        says('EXEC', '_\r\n'),
        -- One that runs, with an error inside.
        ok('MULTI'),
        says('INCR a', '+QUEUED\r\n'),
        says('INCR l', '+QUEUED\r\n'),
        says('EXEC', '*2\r\n:2\r\n-WRONGTYPE no\r\n'),
        -- A `MULTI` that fails keeps the commands from being sent: the next command is `PING`.
        says('MULTI', '-NOPERM this user has no permissions to run the \'multi\' command\r\n'),
        ok('PING'),
        -- An error before `EXEC` that does not keep the others from running.
        ok('MULTI'),
        says('NOPE x', '-ERR odd\r\n'),
        says('EXEC', '*0\r\n'),
        says('SET k v PX 1', '+OK\r\n'),
        -- `keys` follows the cursor and drops a key that comes twice.
        says('SCAN 0 MATCH k:* COUNT 1000', '*2\r\n$2\r\n17\r\n*2\r\n$3\r\nk:1\r\n$3\r\nk:2\r\n'),
        says('SCAN 17 MATCH k:* COUNT 1000', '*2\r\n$1\r\n0\r\n*2\r\n$3\r\nk:2\r\n$3\r\nk:3\r\n'),
        says('SET k v PX 1500 NX', '_\r\n'),
        says('SET k v KEEPTTL XX', '+OK\r\n'),
        says('PTTL k', ':-1\r\n'),
        says('PTTL k', ':2500\r\n'),
        -- Bytes that are not a reply close the client.
        says('GET bad', '?what\r\n'),
    },
    -- A server without `HELLO`: RESP2.
    {
        says('HELLO 3 AUTH default pw SETNAME me', '-ERR unknown command \'HELLO\', with args beginning with: \'3\'\r\n'),
        ok('AUTH pw'),
        ok('CLIENT SETNAME me'),
        says('HGETALL h', '*4\r\n$1\r\na\r\n$1\r\n1\r\n$1\r\nb\r\n$1\r\n2\r\n'),
        says('GET x', '$-1\r\n'),
        says('BLPOP l 1', '*-1\r\n'),
        says('ZSCORE z m', '$3\r\n2.5\r\n'),
        says('EXISTS k', ':1\r\n'),
        -- With RESP2 the confirmations and the messages are arrays.
        says('SUBSCRIBE a b', '*3\r\n$9\r\nsubscribe\r\n$1\r\na\r\n:1\r\n*3\r\n$7\r\nmessage\r\n$1\r\na\r\n$1\r\nx\r\n' +
            '*3\r\n$9\r\nsubscribe\r\n$1\r\nb\r\n:2\r\n'),
        says('UNSUBSCRIBE', '*3\r\n$11\r\nunsubscribe\r\n$1\r\na\r\n:1\r\n*3\r\n$11\r\nunsubscribe\r\n$1\r\nb\r\n:0\r\n'),
        says('GET x', '$1\r\ny\r\n'),
        -- Arrays deeper than `MaxDepth`.
        says('T deep', '*1\r\n'.repeat(redis.MaxDepth + 2) + ':1\r\n'),
    },
    -- A server without RESP3, and no password.
    {
        says('HELLO 3', '-NOPROTO unsupported protocol version\r\n'),
        ok('SELECT 1'),
        ok('PING'),
    },
    -- `HELLO` that does not take the password.
    {
        says('HELLO 3 AUTH default bad', '-WRONGPASS invalid username-password pair or user is disabled.\r\n'),
    },
    -- `protocol: 2` does not send `HELLO`.
    {
        ok('PING'),
    },
    -- A message that comes in pieces, around the end of a wait.
    {
        hello3,
        says('SUBSCRIBE ch', '>3\r\n$9\r\nsubscribe\r\n$2\r\nch\r\n:1\r\n'),
        {want: '', reply: {'>3\r\n$7\r\nmessage\r\n$2\r\nch', '\r\n$2\r\nhi\r\n'}, pause: 150},
        says('PSUBSCRIBE n.*', '>3\r\n$10\r\npsubscribe\r\n$3\r\nn.*\r\n:2\r\n'),
        {want: '', reply: {'>4\r\n$8\r\npmessage\r\n$3\r\nn.*\r\n$3\r\nn.a\r\n$1\r\nz\r\n'}},
        -- With RESP3 other commands go on while subscribed.
        says('GET k', '>3\r\n$7\r\nmessage\r\n$2\r\nch\r\n$1\r\nq\r\n$1\r\nv\r\n'),
        -- A reply that no command waits for.
        {want: '', reply: {':1\r\n'}},
    },
    -- The server closes the connection in the middle of a reply.
    {
        hello3,
        {want: 'GET a', reply: {'$10\r\nabc'}, close: true},
    },
    -- A reply that comes a byte at a time is late as a whole, though each byte comes in time.
    {
        hello3,
        {want: 'GET slow', reply: {'$', '1', '\r', '\n', 'x', '\r', '\n'}, pause: 40},
    },
    -- A length that does not fit.
    {
        hello3,
        says('GET huge', '$9223372036854775807\r\n'),
    },
    -- A break in the `MULTI` of a transaction does not keep the client closed.
    {
        hello3,
        {want: 'MULTI', close: true},
    },
    {
        hello3,
        ok('PING'),
    },
    -- A break: the next command connects again and is answered by the next script.
    {
        hello3,
        {want: 'GET a', reply: {'$10\r\nabc'}, close: true},
    },
    {
        hello3,
        says('GET a', '$1\r\nx\r\n'),
        ok('WATCH k'),
        {want: 'GET k', close: true},
    },
    -- The `WATCH` is lost, so the client stays closed until `reconnect`. Then a subscription that breaks.
    {
        hello3,
        ok('PING'),
        {want: 'SUBSCRIBE ch', reply: {'>3\r\n$9\r\nsubscribe\r\n$2\r\nch\r\n:1\r\n'}, close: true},
    },
    -- A try to connect again that fails keeps the subscription for the next one.
    {
        {want: 'HELLO 3', reply: {'-WRONGPASS invalid username-password pair\r\n'}},
    },
    -- It is made again when the client connects again.
    {
        hello3,
        says('SUBSCRIBE ch', '>3\r\n$9\r\nsubscribe\r\n$2\r\nch\r\n:1\r\n' +
            '>3\r\n$7\r\nmessage\r\n$2\r\nch\r\n$5\r\nagain\r\n'),
        says('UNSUBSCRIBE', '>3\r\n$11\r\nunsubscribe\r\n$2\r\nch\r\n:0\r\n'),
        -- The server closes an idle connection, as its `timeout` does.
        {want: 'PING', reply: {'+OK\r\n'}, close: true},
    },
    {
        hello3,
        ok('PING'),
    },
}

l := net.listen('127.0.0.1', 0)!
port := l.port()
base := 'redis://127.0.0.1:%{port}'
server := spawn serve(move l, scripts)

-- RESP3.
-- `reconnect: false` keeps a client closed after a failure, as these checks want.
r := redis.connect('redis://ann:pw@127.0.0.1:%{port}/2', {name: 'me', reconnect: false})!
t.eq(3, r.protocol())
t.eq('hello', r.get('a')!.?)
t.eq(1.5, r.call({'T', 'double'})!.as_float().?)
t.eq('"abcd"', r.call({'T', 'verbatim'})!.text())
t.eq('(big number) 12345678901234567890', r.call({'T', 'big'})!.text())
t.eq(true, r.call({'T', 'bool'})!.as_bool().?)
t.eq(true, r.call({'T', 'null'})!.is_null())
t.eq('{(integer) 1, two}', r.call({'T', 'set'})!.text())
t.eq('(error) ERR oops!', r.call({'T', 'blob', 'error'})!.text())
h := r.hgetall('h')!
t.eq('1 2', '%{h['a']} %{h['b']}')
t.eq(7, r.call({'T', 'push'})!.as_int().?)
m := r.next_message()!
t.eq('ch  hi', '%{m.channel} %{m.pattern} %{m.text()!}')
t.eq(error.WrongType, r.get('w').unwrap_error())
t.eq('WRONGTYPE Operation against a key holding the wrong kind of value', r.last_error())
t.eq(error.ReadOnly, r.get('ro').unwrap_error())
t.eq(true, r.call({'T', 'inf'})!.as_float().? < 0.0)
t.eq('[[""], {(integer) 1: (nil)}]', r.call({'T', 'nested'})!.text())
replies := r.pipeline({{'INCR', 'a'}, {'NOPE'}, {'GET', 'a'}})!
t.eq('(integer) 1|(error) ERR unknown command|"1"', '%{replies[0].text()}|%{replies[1].text()}|%{replies[2].text()}')
t.eq(error.Reply, r.transaction({{'INCR', 'a'}, {'NOPE'}}).unwrap_error())
t.eq('ERR unknown command \'NOPE\'', r.last_error())
t.eq(error.Aborted, r.transaction({{'INCR', 'a'}}).unwrap_error())
tx := r.transaction({{'INCR', 'a'}, {'INCR', 'l'}})!
t.eq('(integer) 2|(error) WRONGTYPE no', '%{tx[0].text()}|%{tx[1].text()}')
t.eq(error.NoPermission, r.transaction({{'SET', 'a', '1'}}).unwrap_error())
r.ping()!
t.eq(0, r.transaction({{'NOPE', 'x'}})!.len())
t.eq(error.InvalidArgument, r.transaction({{'WATCH', 'a'}}).unwrap_error())
t.eq(error.InvalidArgument, r.transaction({{'multi'}}).unwrap_error())
-- Less than a millisecond is rounded up, not down to 0.
t.eq(true, r.set('k', 'v', {ttl: time.micros(500)})!)
t.eq(error.InvalidArgument, r.expire('k', time.millis(0)).unwrap_error())
t.eq('k:1,k:2,k:3', r.keys('k:*')!.join(','))
t.eq(false, r.set('k', 'v', {ttl: time.millis(1500), nx: true})!)
t.eq(true, r.set('k', 'v', {keep_ttl: true, xx: true})!)
t.eq(true, r.ttl('k')! == none)
t.eq(2500, r.ttl('k')!.?.millis())
t.eq(error.BadReply, r.get('bad').unwrap_error())
t.eq(error.Closed, r.get('bad').unwrap_error())
-- Refused before anything is sent.
t.eq(error.InvalidArgument, r.call({'subscribe', 'x'}).unwrap_error())
t.eq(error.InvalidArgument, r.call([]str{}).unwrap_error())
t.eq(error.InvalidArgument, r.pipeline({{'GET', 'a'}, {'MONITOR'}}).unwrap_error())
for {'HELLO 2', 'RESET', 'client reply off', 'SYNC', 'PSYNC ? -1'} |cmd|:
    t.eq(error.InvalidArgument, r.call(cmd.split(' ')).unwrap_error())
t.eq(error.InvalidArgument, r.call([][]byte{'Client'.to_bytes(), 'Reply'.to_bytes(), 'SKIP'.to_bytes()}).unwrap_error())
t.eq(error.Closed, r.next_message().unwrap_error())
t.eq(error.Closed, r.next_message(time.millis(10)).unwrap_error())
r.close()

-- RESP2.
r2 := redis.connect('redis://:pw@127.0.0.1:%{port}', {name: 'me'})!
t.eq(2, r2.protocol())
h2 := r2.hgetall('h')!
t.eq('1 2', '%{h2['a']} %{h2['b']}')
t.eq(true, r2.get('x')! == none)
t.eq(true, r2.call({'BLPOP', 'l', '1'})!.is_null())
t.eq(2.5, r2.call({'ZSCORE', 'z', 'm'})!.as_float().?)
t.eq(true, r2.exists('k')!)
r2.subscribe({'a', 'b'})!
t.eq(error.Subscribed, r2.get('x').unwrap_error())
m2 := r2.next_message()!
t.eq('a x', '%{m2.channel} %{m2.text()!}')
r2.unsubscribe({})!
t.eq('y', r2.get('x')!.?)
t.eq(error.BadReply, r2.call({'T', 'deep'}).unwrap_error())
r2.close()

r3 := redis.connect(base + '/1')!
t.eq(2, r3.protocol())
r3.ping()!
r3.close()

t.eq(error.Auth, redis.connect('redis://:bad@127.0.0.1:%{port}').unwrap_error())

r4 := redis.connect(base, {protocol: 2})!
r4.ping()!
r4.close()

-- A wait that ends in the middle of a message keeps its first part for the next read.
r5 := redis.connect(base, {reconnect: false})!
r5.subscribe({'ch'})!
t.eq(true, r5.next_message(time.millis(50))! == none)
m5 := r5.next_message(time.seconds(5))!.?
t.eq('ch hi', '%{m5.channel} %{m5.text()!}')
r5.psubscribe({'n.*'})!
m6 := r5.next_message()!
t.eq('n.a n.* z', '%{m6.channel} %{m6.pattern} %{m6.text()!}')
t.eq('v', r5.get('k')!.?)
t.eq('q', r5.next_message()!.text()!)
t.eq(error.BadReply, r5.next_message().unwrap_error())
t.eq(error.Closed, r5.get('k').unwrap_error())
r5.close()

r6 := redis.connect(base, {reconnect: false})!
t.eq(error.Closed, r6.get('a').unwrap_error())
t.eq(error.Closed, r6.ping().unwrap_error())
r6.close()

r7 := redis.connect(base, {timeout: time.millis(100), reconnect: false})!
t.eq(error.TimedOut, r7.get('slow').unwrap_error())
t.eq(error.Closed, r7.get('slow').unwrap_error())
r7.close()

r8 := redis.connect(base)!
t.eq(error.BadReply, r8.get('huge').unwrap_error())
r8.close()

b := redis.connect(base)!
t.eq(error.Closed, b.transaction({{'PING'}}).unwrap_error())
b.ping()!
b.close()

-- After a break the next command connects again. The command that failed is not sent again.
a := redis.connect(base)!
t.eq(error.Closed, a.get('a').unwrap_error())
t.eq('x', a.get('a')!.?)
_ = a.call({'WATCH', 'k'})!
t.eq(error.Closed, a.get('k').unwrap_error())
t.eq(error.Closed, a.transaction({{'INCR', 'k'}}).unwrap_error())
t.eq(error.Closed, a.ping().unwrap_error())
a.reconnect()!
a.ping()!
-- A subscription that breaks: `next_message` tells it, and then subscribes again on a new connection.
a.subscribe({'ch'})!
t.eq(error.Closed, a.next_message().unwrap_error())
t.eq(error.Auth, a.next_message().unwrap_error())
t.eq('again', a.next_message()!.text()!)
a.unsubscribe({})!
-- A connection that the server closed while it was idle is opened again before the command.
a.ping()!
time.sleep(time.millis(1100))
a.ping()!
a.close()
t.eq(error.Closed, a.ping().unwrap_error())
a.reconnect()!
t.eq('c%{scripts.len() + 1}', a.call({'WHO'})!.as_str().?)
a.close()

-- Pools. Connections after the scripts answer from the table, and `WHO` names each.
fn stats(p redis.Pool) -> str:
    s := p.stats()
    return '%{s.open} %{s.idle}'

fn who(c &&redis.Client) -> !str:
    return c.call({'WHO'})!.as_str().?

fn two(p redis.Pool) -> !void:
    c1 := p.get()!
    c2 := p.get()!
    t.eq('2 0', stats(p))
    -- Nothing could give one back on a thread without fibers.
    t.eq(error.Exhausted, p.get().unwrap_error())
    t.eq(true, who(&&c1)! != who(&&c2)!)

fn with_select(p redis.Pool) -> !void:
    c := p.get()!
    _ = c.call({'SELECT', '3'})!

fn selected(p redis.Pool) -> !void:
    c := p.get()!
    t.eq(2, c.transaction({{'SELECT', '3'}, {'PING'}})!.len())

fn watched(p redis.Pool) -> !void:
    c := p.get()!
    _ = c.call({'WATCH', 'k'})!
    t.eq('(error) ERR DISCARD without MULTI', c.call({'DISCARD'})!.text())

-- A transaction ends what it started.
fn fine(p redis.Pool) -> !void:
    c := p.get()!
    t.eq(1, c.transaction({{'PING'}})!.len())
    t.eq(error.InvalidArgument, c.call({'QUIT'}).unwrap_error())
    t.eq(error.InvalidArgument, c.call({'client', 'tracking', 'on'}).unwrap_error())

fn closed(p redis.Pool) -> !void:
    c := p.get()!
    c.close()

fn who_of(p redis.Pool) -> !str:
    c := p.get()!
    return who(&&c)

pool := redis.pool(base, {size: 2, wait: time.millis(200)})!
t.eq('1 1', stats(pool))
two(pool)!
t.eq('2 2', stats(pool))
-- The connections go round: the one that came back last goes out first.
t.eq(who_of(pool)!, who_of(pool)!)
-- A connection that a command changed (`SELECT`), also in a transaction, or that was closed, does not go back. Nor
-- does one with a `WATCH` that an `EXEC` or a `DISCARD` without `MULTI` did not end.
with_select(pool)!
t.eq('1 1', stats(pool))
selected(pool)!
t.eq('0 0', stats(pool))
watched(pool)!
t.eq('0 0', stats(pool))
closed(pool)!
t.eq('0 0', stats(pool))
fine(pool)!
t.eq('1 1', stats(pool))

-- Fibers wait for a connection to come back, up to `wait`.
fn hold(p redis.Pool, log ^[]str, ms int) -> !void:
    c := p.get()!
    log.* += 'a got'
    time.sleep(time.millis(ms))
    log.* += 'a done'
    c.ping()!

fn take(p redis.Pool, log ^[]str) -> !void:
    c := p.get() !else |err|:
        log.* += 'b %{err}'
        return
    log.* += 'b got'
    c.ping()!

fn turns(p redis.Pool, ms int) -> !str:
    log := ^[]str{}
    scope |s|:
        s.start(hold, {p, log, ms})
        s.start(take, {p, log})
    return log.join('|')

one := redis.pool(base, {size: 1, wait: time.seconds(5)})!
t.eq('a got|a done|b got', turns(one, 50)!)

-- Those that wait get a connection in the order they came.
fn queue(p redis.Pool) -> !str:
    log := ^[]str{}
    scope |s|:
        s.start(hold, {p, log, 30})
        s.start(take, {p, log})
        s.start(late, {p, log})
    return log.join('|')

fn late(p redis.Pool, log ^[]str) -> !void:
    time.sleep(time.millis(5))
    c := p.get()!
    log.* += 'c got'
    time.sleep(time.millis(5))

t.eq('a got|a done|b got|c got', queue(one)!)

-- A fiber that is cancelled while it waits leaves the queue, and the next one gets the connection.
fn give_up(p redis.Pool, log ^[]str) -> !void:
    g := Scope.new()
    g.start(take, {p, log})
    g.cancel_after(time.millis(5))
    g.join()!
    log.* += 'b gone'

fn skipped(p redis.Pool) -> !str:
    log := ^[]str{}
    scope |s|:
        s.start(hold, {p, log, 30})
        s.start(give_up, {p, log})
        s.start(late, {p, log})
    return log.join('|')

t.eq('a got|b gone|a done|c got', skipped(one)!)

-- The fibers that wait when the pool closes get `error.Closed`.
fn close_soon(p redis.Pool) -> !void:
    time.sleep(time.millis(10))
    p.close()

fn closing(base str) -> !str:
    p := redis.pool(base, {size: 1})!
    log := ^[]str{}
    scope |s|:
        s.start(hold, {p, log, 30})
        s.start(take, {p, log})
        s.start(close_soon, {p})
    return '%{log.join('|')} %{stats(p)}'

t.eq('a got|b error.Closed|a done 0 0', closing(base)!)

-- Commands that wait on the server: their reply may be later than `Options.timeout`.
fn waiting(p redis.Pool) -> !void:
    c := p.get()!
    t.eq(error.TimedOut, c.call({'BLOCK'}, time.millis(20)).unwrap_error())
    t.eq(error.InvalidArgument, c.call({'PING'}, time.millis(0)).unwrap_error())

fn popping(base str) -> !void:
    c := redis.connect(base, {timeout: time.millis(10)})!
    got := c.blpop({'q', 'r'}, time.seconds(1))!.?
    t.eq('r v', '%{got.key} %{got.value}')
    t.eq(true, c.brpop({'q'}, time.millis(250))! == none)
    t.eq(error.InvalidArgument, c.blpop({}, time.seconds(1)).unwrap_error())
    t.eq(error.InvalidArgument, c.blpop({'q'}, time.millis(0)).unwrap_error())

waiting(one)!
popping(base)!

-- A fiber that is cancelled while it waits for a reply does not give the connection back: the reply would come to
-- the next client.
fn block(p redis.Pool) -> !void:
    c := p.get()!
    _ = c.call({'BLOCK'})!

g := Scope.new()
g.start(block, {one})
g.cancel_after(time.millis(30))
g.join()!
t.eq('0 0', stats(one))
short := redis.pool(base, {size: 1, wait: time.millis(20)})!
t.eq('a got|b error.Exhausted|a done', turns(short, 100)!)

-- A pool that is sent to another thread is a new, empty one there.
fn in_thread(p redis.Pool) -> !str:
    before := stats(p)
    c := p.get()!
    return '%{before} %{who(&&c)!}'

t.eq(true, (spawn in_thread(one)).await()!.starts_with('0 0 c'))
t.eq('0 0', stats(one))

-- An idle connection older than `idle_timeout` is closed instead of lent.
aging := redis.pool(base, {idle_timeout: time.millis(5)})!
was := who_of(aging)!
time.sleep(time.millis(20))
t.eq(true, who_of(aging)! != was)
t.eq('1 1', stats(aging))

pool.close()
t.eq(error.Closed, pool.get().unwrap_error())
for {one, short, aging} |p|:
    p.close()
    t.eq('0 0', stats(p))
t.eq(error.InvalidArgument, redis.pool(base, {size: 0}).unwrap_error())
t.eq(error.InvalidArgument, redis.pool(base, {client: {protocol: 4}}).unwrap_error())

stopper := net.connect('127.0.0.1', port)!
stopper.write('*1\r\n$4\r\nSTOP\r\n')!
server.await()!

-- URLs that are refused before connecting.
t.eq(error.Unsupported, redis.connect('rediss://h').unwrap_error())
t.eq(error.InvalidUrl, redis.connect('http://h').unwrap_error())
t.eq(error.InvalidUrl, redis.connect('redis://h/x').unwrap_error())
t.eq(error.InvalidUrl, redis.connect('redis://h/-1').unwrap_error())
t.eq(error.InvalidUrl, redis.connect('redis://h?color=red').unwrap_error())
t.eq(error.InvalidUrl, redis.connect('unix://h/run/r.sock').unwrap_error())
t.eq(error.InvalidUrl, redis.connect('redis://ann@h').unwrap_error())
t.eq(error.InvalidArgument, redis.connect('redis://h', {protocol: 4}).unwrap_error())

--cytest: pass
