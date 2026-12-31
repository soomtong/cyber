use t 'test'
use binary
use net
use pg 'postgres'
use time

-- Transactions, the pool, `cancel` and the timeouts of `postgres`, against a fake server on loopback. The server
-- plays a script: for each simple query it expects the text and sends the reply.

fn msg(kind byte, body [&const]byte) -> []byte:
    var out []byte = {kind}
    binary.append(&&out, i32(body.len() + 4), .big)
    out += body
    return out

fn cstr(s str) -> []byte:
    var out []byte = s.to_bytes()
    out.append(0)
    return out

fn ready(status byte) -> []byte:
    return msg('Z', []byte{status})

fn done(tag str, status byte) -> []byte:
    return msg('C', cstr(tag)) + ready(status)

fn failed(code str, status byte) -> []byte:
    var body []byte = cstr('SERROR') + cstr('C' + code) + cstr('Mfailed')
    body.append(0)
    return msg('E', body) + ready(status)

type Step:
    sql   str
    reply []byte

type Reader:
    conn ^net.Conn
    buf  []byte = {}

fn (&&Reader) take(n int) -> ![]byte:
    chunk := [256]byte(0)
    while self.buf.len() < n:
        k := self.conn.read(chunk[..])!
        if k == 0:
            return error.ConnectionReset
        self.buf += chunk[0..k]
    out := self.buf[0..n]
    self.buf = self.buf[n..]
    return out

-- The startup message, with its parameters.
fn (&&Reader) startup() -> ![]str:
    head := self.take(4)!
    body := self.take(int(binary.read(i32, head, 0, .big)) - 4)!
    var out []str = {}
    var start int = 4
    for 4..body.len() |i|:
        if body[i] == 0:
            out.append(str(body[start..i]))
            start = i + 1
    return out

-- The text of the next simple query.
fn (&&Reader) query() -> !str:
    head := self.take(5)!
    body := self.take(int(binary.read(i32, head, 1, .big)) - 4)!
    t.eq(head[0], 'Q')
    return str(body[0..body.len() - 1])

fn login(r &&Reader) -> ![]str:
    params := r.startup()!
    r.conn.write(msg('R', []byte{0, 0, 0, 0}) + msg('K', []byte{0, 0, 0, 7, 0, 0, 0, 9}) + ready('I'))!
    return params

-- Serves `conns` connections one after another, each with its part of `steps`: a step with the SQL `''` ends the
-- connection.
fn scripted(l &net.Listener, steps []Step) -> !void:
    var i int = 0
    while i < steps.len():
        r := Reader{conn: ^l.accept()!}
        _ = login(&&r)!
        while i < steps.len() and steps[i].sql != '':
            t.eq(steps[i].sql, r.query()!)
            r.conn.write(steps[i].reply)!
            i += 1
        i += 1

fn session(steps []Step, client fn(int) -> !void) -> !void:
    l := net.listen('127.0.0.1', 0)!
    port := l.port()
    scope |s|:
        s.start(scripted, {&l, steps})
        s.start(client, {port})

fn cfg(port int) -> pg.Config:
    return pg.Config{host: '127.0.0.1', port: port, user: 'ann'}

-- A transaction that commits, one whose function fails, a savepoint that fails inside one that commits, and one
-- whose statement failed although its function handled the error.
fn tx_client(port int) -> !void:
    db := pg.connect(cfg(port))!
    n := db.transaction(fn(tx &&pg.Conn) -> !int:
        return tx.exec('INSERT 1'))!
    t.eq(1, n)
    t.eq(db.transaction_status(), 'I')

    t.eq(error.Boom, db.transaction(fn(tx &&pg.Conn) -> !int:
        _ = tx.exec('INSERT 2')!
        return error.Boom).unwrap_error())

    seen := ^int(0)
    _ = db.transaction(fn(tx &&pg.Conn) -> !int:
        r := tx.transaction(fn(tx2 &&pg.Conn) -> !int:
            return error.Inner)
        t.eq(error.Inner, r.unwrap_error())
        seen.* += 1
        return 0)!
    t.eq(1, seen.*)

    t.eq(error.Server, db.transaction(fn(tx &&pg.Conn) -> !int:
        r := tx.exec('INSERT dup')
        t.eq(error.Server, r.unwrap_error())
        return 0).unwrap_error())
    t.eq('25P02', db.last_error().?.code)
    t.eq(db.transaction_status(), 'I')

session({
    Step{sql: 'BEGIN', reply: done('BEGIN', 'T')},
    Step{sql: 'INSERT 1', reply: done('INSERT 0 1', 'T')},
    Step{sql: 'COMMIT', reply: done('COMMIT', 'I')},
    Step{sql: 'BEGIN', reply: done('BEGIN', 'T')},
    Step{sql: 'INSERT 2', reply: done('INSERT 0 1', 'T')},
    Step{sql: 'ROLLBACK', reply: done('ROLLBACK', 'I')},
    Step{sql: 'BEGIN', reply: done('BEGIN', 'T')},
    Step{sql: 'SAVEPOINT cyber_1', reply: done('SAVEPOINT', 'T')},
    Step{sql: 'ROLLBACK TO SAVEPOINT cyber_1; RELEASE SAVEPOINT cyber_1', reply: done('ROLLBACK', 'T')},
    Step{sql: 'COMMIT', reply: done('COMMIT', 'I')},
    Step{sql: 'BEGIN', reply: done('BEGIN', 'T')},
    Step{sql: 'INSERT dup', reply: failed('23505', 'E')},
    Step{sql: 'ROLLBACK', reply: done('ROLLBACK', 'I')},
}, tx_client)!

-- A pool of one connection: two fibers share it, one after the other.
fn pool_user(p pg.Pool, log ^ArrayStore[int]) -> !void:
    log << p.exec('SELECT 1')!

fn pool_client(port int) -> !void:
    p := pg.pool(cfg(port), {max: 1})!
    log := ^ArrayStore[int]{}
    scope |s|:
        s.start(pool_user, {p, log})
        s.start(pool_user, {p, log})
    t.eq(2, log.len())
    t.eq(1, p.open())

    -- A connection that a function left in a transaction is rolled back before it goes back.
    _ = p.with(fn(db &&pg.Conn) -> !int:
        return db.exec('BEGIN'))!
    t.eq(1, p.open())

    -- A connection that broke is closed, and the next call opens a new one.
    t.eq(error.Protocol, p.exec('SELECT 2').unwrap_error())
    t.eq(0, p.open())
    t.eq(5, p.exec('SELECT 3')!)
    p.close()
    t.eq(error.Closed, p.exec('SELECT 4').unwrap_error())

session({
    Step{sql: 'SELECT 1', reply: done('SELECT 1', 'I')},
    Step{sql: 'SELECT 1', reply: done('SELECT 1', 'I')},
    Step{sql: 'BEGIN', reply: done('BEGIN', 'T')},
    Step{sql: 'ROLLBACK', reply: done('ROLLBACK', 'I')},
    Step{sql: 'SELECT 2', reply: msg('?', {})},
    Step{sql: '', reply: {}},
    Step{sql: 'SELECT 3', reply: done('SELECT 5', 'I')},
}, pool_client)!

-- A pool whose connections stay busy: a second call waits only `wait_timeout`.
fn hold(p pg.Pool) -> !void:
    _ = p.with(fn(db &&pg.Conn) -> !int:
        time.sleep(time.millis(150))
        return 0)!

fn wait_out(p pg.Pool) -> !void:
    time.sleep(time.millis(20))
    t.eq(error.TimedOut, p.exec('SELECT 1').unwrap_error())

fn busy_client(port int) -> !void:
    p := pg.pool(cfg(port), {max: 1, wait_timeout: time.millis(50)})!
    scope |s|:
        s.start(hold, {p})
        s.start(wait_out, {p})

session({Step{sql: '', reply: {}}}, busy_client)!

-- `cancel` sends the key of `BackendKeyData` on a new connection.
fn cancel_server(l &net.Listener) -> !void:
    r := Reader{conn: ^l.accept()!}
    params := login(&&r)!
    t.eq({'user', 'ann', 'statement_timeout', '1500', 'client_encoding', 'UTF8'}, params[0..6])
    c := Reader{conn: ^l.accept()!}
    req := c.take(16)!
    t.eq(16, int(binary.read(i32, req, 0, .big)))
    t.eq(80877102, int(binary.read(i32, req, 4, .big)))
    t.eq(7, int(binary.read(i32, req, 8, .big)))
    t.eq(9, int(binary.read(i32, req, 12, .big)))

fn cancel_client(port int) -> !void:
    var c pg.Config = cfg(port)
    c.statement_timeout = time.millis(1500)
    db := pg.connect(c)!
    pg.cancel(db.cancel_key())!

fn with_listener(server fn(&net.Listener) -> !void, client fn(int) -> !void) -> !void:
    l := net.listen('127.0.0.1', 0)!
    port := l.port()
    scope |s|:
        s.start(server, {&l})
        s.start(client, {port})

with_listener(cancel_server, cancel_client)!

-- `read_timeout`: a server that does not answer a statement.
fn mute(l &net.Listener) -> !void:
    r := Reader{conn: ^l.accept()!}
    _ = login(&&r)!
    _ = r.query()!
    time.sleep(time.millis(200))

fn impatient(port int) -> !void:
    var c pg.Config = cfg(port)
    c.read_timeout = time.millis(50)
    db := pg.connect(c)!
    t.eq(error.TimedOut, db.exec('SELECT 1').unwrap_error())
    t.eq(error.Closed, db.exec('SELECT 1').unwrap_error())

with_listener(mute, impatient)!

-- A function that ends the transaction itself, a `transaction` inside one that `exec('BEGIN')` opened, and a
-- `statement_timeout` under a millisecond.
fn self_end(port int) -> !void:
    var c pg.Config = cfg(port)
    c.statement_timeout = time.micros(500)
    db := pg.connect(c)!
    t.eq(error.Server, db.transaction(fn(tx &&pg.Conn) -> !int:
        return tx.exec('ROLLBACK')).unwrap_error())
    t.eq('25000', db.last_error().?.code)
    _ = db.exec('BEGIN')!
    t.eq(error.Boom, db.transaction(fn(tx &&pg.Conn) -> !int:
        return error.Boom).unwrap_error())
    t.eq(db.transaction_status(), 'T')

fn self_end_server(l &net.Listener) -> !void:
    r := Reader{conn: ^l.accept()!}
    params := login(&&r)!
    t.eq({'statement_timeout', '1'}, params[2..4])
    for {
        Step{sql: 'BEGIN', reply: done('BEGIN', 'T')},
        Step{sql: 'ROLLBACK', reply: done('ROLLBACK', 'I')},
        Step{sql: 'BEGIN', reply: done('BEGIN', 'T')},
        Step{sql: 'SAVEPOINT cyber_0', reply: done('SAVEPOINT', 'T')},
        Step{sql: 'ROLLBACK TO SAVEPOINT cyber_0; RELEASE SAVEPOINT cyber_0', reply: done('ROLLBACK', 'T')},
    } |step|:
        t.eq(step.sql, r.query()!)
        r.conn.write(step.reply)!

with_listener(self_end_server, self_end)!

-- A fiber that is cancelled runs no `!else`, only destructors. The connection it used must not be used again as if
-- nothing happened: in the middle of a statement the rest of the answer is still to come, and in a transaction the
-- server still holds it.
fn stuck_statement(db &&pg.Conn) -> !void:
    _ = db.exec('SELECT slow')!

fn stuck_transaction(db &&pg.Conn) -> !void:
    _ = db.transaction(fn(tx &&pg.Conn) -> !int:
        _ = tx.exec('INSERT 1')!
        time.sleep(time.seconds(5))
        return 0)!

fn cancelled(port int) -> !void:
    db := pg.connect(cfg(port))!
    scope |s|:
        s.cancel_after(time.millis(50))
        s.start(stuck_statement, {&&db})
    t.eq(error.Closed, db.query_one(int, 'SELECT 42').unwrap_error())

    db2 := pg.connect(cfg(port))!
    scope |s|:
        s.cancel_after(time.millis(50))
        s.start(stuck_transaction, {&&db2})
    t.eq(error.Closed, db2.exec('SELECT 1').unwrap_error())

fn slow_server(l &net.Listener) -> !void:
    r := Reader{conn: ^l.accept()!}
    _ = login(&&r)!
    t.eq('SELECT slow', r.query()!)
    time.sleep(time.millis(150))
    r.conn.write(done('SELECT 1', 'I'))!
    r2 := Reader{conn: ^l.accept()!}
    _ = login(&&r2)!
    t.eq('BEGIN', r2.query()!)
    r2.conn.write(done('BEGIN', 'T'))!
    t.eq('INSERT 1', r2.query()!)
    r2.conn.write(done('INSERT 0 1', 'T'))!

with_listener(slow_server, cancelled)!

-- A pool whose fiber is cancelled with a connection out: the pool counts it as closed and opens another.
fn holder(p pg.Pool) -> !void:
    _ = p.with(fn(db &&pg.Conn) -> !int:
        time.sleep(time.seconds(5))
        return 0)!

fn pool_cancel(port int) -> !void:
    p := pg.pool(cfg(port), {max: 1, wait_timeout: time.millis(500)})!
    scope |s|:
        s.cancel_after(time.millis(50))
        s.start(holder, {p})
    t.eq(0, p.open())
    t.eq(1, p.exec('SELECT 1')!)

session({Step{sql: '', reply: {}}, Step{sql: 'SELECT 1', reply: done('SELECT 1', 'I')}}, pool_cancel)!

-- A fiber that is cancelled while the pool rolls back the connection it gave back: the pool still counts it as closed.
fn begins(p pg.Pool) -> !void:
    _ = p.with(fn(db &&pg.Conn) -> !int:
        return db.exec('BEGIN'))!

fn release_cancel(port int) -> !void:
    p := pg.pool(cfg(port), {max: 1, wait_timeout: time.millis(500)})!
    scope |s|:
        s.cancel_after(time.millis(50))
        s.start(begins, {p})
    t.eq(0, p.open())
    t.eq(1, p.exec('SELECT 1')!)

fn mute_rollback_server(l &net.Listener) -> !void:
    r := Reader{conn: ^l.accept()!}
    _ = login(&&r)!
    t.eq('BEGIN', r.query()!)
    r.conn.write(done('BEGIN', 'T'))!
    t.eq('ROLLBACK', r.query()!)
    r2 := Reader{conn: ^l.accept()!}
    _ = login(&&r2)!
    t.eq('SELECT 1', r2.query()!)
    r2.conn.write(done('SELECT 1', 'I'))!

with_listener(mute_rollback_server, release_cancel)!

-- One fiber that runs statements one after another does not starve another one that waits for the connection: the
-- greedy one keeps at it for 400 ms, and the patient one may wait only 200 ms.
fn greedy(p pg.Pool) -> !void:
    start := time.monotonic()
    while time.monotonic() - start < time.millis(400):
        _ = p.exec('SELECT 1')!

fn patient(p pg.Pool, log ^ArrayStore[int]) -> !void:
    time.sleep(time.millis(5))
    log << p.exec('SELECT 1')!

fn fair(port int) -> !void:
    p := pg.pool(cfg(port), {max: 1, wait_timeout: time.millis(200)})!
    log := ^ArrayStore[int]{}
    scope |s|:
        s.start(greedy, {p})
        s.start(patient, {p, log})
    t.eq(1, log.len())

fn many_server(l &net.Listener) -> !void:
    r := Reader{conn: ^l.accept()!}
    _ = login(&&r)!
    while:
        q := r.query() !else |err|:
            return
        t.eq('SELECT 1', q)
        r.conn.write(done('SELECT 1', 'I'))!

with_listener(many_server, fair)!

--cytest: pass
