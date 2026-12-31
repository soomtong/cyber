use t 'test'
use binary
use mysql
use net
use time

-- Transactions, the pool and `cancel` of `mysql`, against a fake server on loopback. The server plays a script: for
-- each `COM_QUERY` it expects the text and sends the reply.

type Boom error:
    case Boom

fn pkt(seq int, payload [&const]byte) -> []byte:
    var out []byte = {byte(payload.len() && 0xff), byte((payload.len() >> 8) && 0xff), byte(payload.len() >> 16), byte(seq)}
    out += payload
    return out

-- The status flags: autocommit, and in a transaction.
const Idle = 2
const InTx = 3

-- The OK of a statement: the rows changed, the id and the status.
fn ok(affected int, id int, status int) -> []byte:
    var p []byte = {0, byte(affected), byte(id)}
    binary.append(&&p, r16(status), .little)
    binary.append(&&p, r16(0), .little)
    return pkt(1, p)

fn err(number int, msg str) -> []byte:
    var p []byte = {0xff}
    binary.append(&&p, r16(number), .little)
    p += '#HY000'.to_bytes()
    p += msg.to_bytes()
    return pkt(1, p)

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

fn (&&Reader) packet() -> ![]byte:
    head := self.take(4)!
    return self.take(int(head[0]) || int(head[1]) << 8 || int(head[2]) << 16)!

-- A greeting of a server without TLS, for the connection `id`, and the OK of a login without a password.
fn login(r &&Reader, id int) -> !void:
    var p []byte = {10}
    p += '9.7.4'.to_bytes()
    p.append(0)
    binary.append(&&p, r32(id), .little)
    p += []byte(8, 1)
    p.append(0)
    caps := 0x200 || 0x2000 || 0x8000 || 0x10000 || 0x20000 || 0x80000 || 0x200000 || 0x1000000
    binary.append(&&p, r16(caps && 0xffff), .little)
    p.append(255)
    binary.append(&&p, r16(Idle), .little)
    binary.append(&&p, r16(caps >> 16), .little)
    p.append(21)
    p += []byte(10, 0)
    p += []byte(12, 2)
    p.append(0)
    p += 'caching_sha2_password'.to_bytes()
    p.append(0)
    r.conn.write(pkt(0, p))!
    _ = r.packet()!
    var okp []byte = {0, 0, 0}
    binary.append(&&okp, r16(Idle), .little)
    binary.append(&&okp, r16(0), .little)
    r.conn.write(pkt(2, okp))!

-- The text of the next `COM_QUERY`.
fn (&&Reader) query() -> !str:
    p := self.packet()!
    t.eq(0x03, p[0])
    return str(p[1..])

-- Serves connections one after another, each with its part of `steps`: a step with the SQL `''` ends the connection.
-- The connections have the ids 42, 43, ...
fn scripted(l &net.Listener, steps []Step) -> !void:
    var i int = 0
    var id int = 42
    while i < steps.len():
        r := Reader{conn: ^l.accept()!}
        login(&&r, id)!
        id += 1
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

fn cfg(port int) -> mysql.Config:
    return {host: '127.0.0.1', port: port, user: 'ann', ssl: .disable}

-- A transaction that commits, one whose function fails, a savepoint that fails inside one that commits, one that a
-- statement ended by itself, and a `transaction` inside one that `exec` opened.
fn tx_client(port int) -> !void:
    db := mysql.connect(cfg(port))!
    id := db.transaction(fn(tx &&mysql.Conn) -> !int:
        _ = tx.exec('INSERT 1')!
        return tx.last_insert_id())!
    t.eq(7, id)
    t.eq(false, db.in_transaction())

    t.eq(error.Boom, db.transaction(fn(tx &&mysql.Conn) -> !int:
        _ = tx.exec('INSERT 2')!
        return error.Boom).unwrap_error())

    _ = db.transaction(fn(tx &&mysql.Conn) -> !int:
        r := tx.transaction(fn(tx2 &&mysql.Conn) -> !int:
            _ = tx2.exec('INSERT 3')!
            return error.Boom)
        t.eq(error.Boom, r.unwrap_error())
        return 0)!

    t.eq(error.Server, db.transaction(fn(tx &&mysql.Conn) -> !int:
        _ = tx.exec('CREATE TABLE y(a INT)')!
        return 0).unwrap_error())
    t.eq(true, db.last_error().?.message.starts_with('The transaction ended before its `COMMIT`'))

    _ = db.exec('START TRANSACTION')!
    _ = db.transaction(fn(tx &&mysql.Conn) -> !int:
        _ = tx.exec('INSERT 4')!
        return 0)!
    t.eq(true, db.in_transaction())
    _ = db.exec('COMMIT')!

session({
    Step{sql: 'START TRANSACTION', reply: ok(0, 0, InTx)},
    Step{sql: 'INSERT 1', reply: ok(1, 7, InTx)},
    Step{sql: 'COMMIT', reply: ok(0, 0, Idle)},
    Step{sql: 'START TRANSACTION', reply: ok(0, 0, InTx)},
    Step{sql: 'INSERT 2', reply: ok(1, 8, InTx)},
    Step{sql: 'ROLLBACK', reply: ok(0, 0, Idle)},
    Step{sql: 'START TRANSACTION', reply: ok(0, 0, InTx)},
    Step{sql: 'SAVEPOINT cyber_1', reply: ok(0, 0, InTx)},
    Step{sql: 'INSERT 3', reply: ok(1, 9, InTx)},
    Step{sql: 'ROLLBACK TO SAVEPOINT cyber_1', reply: ok(0, 0, InTx)},
    Step{sql: 'RELEASE SAVEPOINT cyber_1', reply: ok(0, 0, InTx)},
    Step{sql: 'COMMIT', reply: ok(0, 0, Idle)},
    Step{sql: 'START TRANSACTION', reply: ok(0, 0, InTx)},
    Step{sql: 'CREATE TABLE y(a INT)', reply: ok(0, 0, Idle)},
    Step{sql: 'START TRANSACTION', reply: ok(0, 0, InTx)},
    Step{sql: 'SAVEPOINT cyber_0', reply: ok(0, 0, InTx)},
    Step{sql: 'INSERT 4', reply: ok(1, 10, InTx)},
    Step{sql: 'RELEASE SAVEPOINT cyber_0', reply: ok(0, 0, InTx)},
    Step{sql: 'COMMIT', reply: ok(0, 0, Idle)},
}, tx_client)!

-- `cancel` logs in again and kills the statement of the connection by its id. A connection that is gone (1094) is
-- not an error.
fn cancel_client(port int) -> !void:
    db := mysql.connect(cfg(port))!
    t.eq(42, db.connection_id())
    -- The fake server serves one connection after another, so the statement comes first here.
    t.eq(error.Server, db.exec('SELECT 1').unwrap_error())
    t.eq(1317, db.last_error().?.number)
    mysql.cancel(db.cancel_key())!
    mysql.cancel(db.cancel_key(), time.seconds(5))!

session({
    Step{sql: 'SELECT 1', reply: err(1317, 'Query execution was interrupted')},
    Step{sql: '', reply: {}},
    Step{sql: 'KILL QUERY 42', reply: ok(0, 0, Idle)},
    Step{sql: '', reply: {}},
    Step{sql: 'KILL QUERY 42', reply: err(1094, 'Unknown thread id: 42')},
}, cancel_client)!

-- Runs one statement on a connection that the pool lends.
fn exec_on(p mysql.Pool, sql str) -> !int:
    db := p.get()!
    return db.exec(sql)

fn pool_user(p mysql.Pool, log ^ArrayStore[int]) -> !void:
    log << exec_on(p, 'SELECT 1')!

fn begin_on(p mysql.Pool) -> !void:
    db := p.get()!
    _ = db.exec('START TRANSACTION')!

-- A pool of one connection: two fibers share it, one after the other. One that comes back in a transaction, or broken,
-- is closed.
fn pool_client(port int) -> !void:
    p := mysql.pool(cfg(port), {size: 1})!
    log := ^ArrayStore[int]{}
    scope |s|:
        s.start(pool_user, {p, log})
        s.start(pool_user, {p, log})
    t.eq(2, log.len())
    t.eq(1, p.stats().open)
    t.eq(1, p.stats().idle)

    begin_on(p)!
    t.eq(0, p.stats().open)

    t.eq(error.Protocol, exec_on(p, 'SELECT 2').unwrap_error())
    t.eq(0, p.stats().open)
    t.eq(5, exec_on(p, 'SELECT 3')!)
    p.close()
    t.eq(0, p.stats().open)
    t.eq(error.Closed, exec_on(p, 'SELECT 4').unwrap_error())

session({
    Step{sql: 'SELECT 1', reply: ok(0, 0, Idle)},
    Step{sql: 'SELECT 1', reply: ok(0, 0, Idle)},
    Step{sql: 'START TRANSACTION', reply: ok(0, 0, InTx)},
    Step{sql: '', reply: {}},
    Step{sql: 'SELECT 2', reply: pkt(7, {0})},
    Step{sql: '', reply: {}},
    Step{sql: 'SELECT 3', reply: ok(5, 0, Idle)},
}, pool_client)!

-- A pool whose connection stays lent: another `get` waits only `wait`, and outside a fiber does not wait.
fn hold(p mysql.Pool, d time.Duration) -> !void:
    db := p.get()!
    time.sleep(d)

fn wait_out(p mysql.Pool) -> !void:
    time.sleep(time.millis(20))
    t.eq(error.Exhausted, exec_on(p, 'SELECT 1').unwrap_error())

fn busy_client(port int) -> !void:
    p := mysql.pool(cfg(port), {size: 1, wait: time.millis(50)})!
    scope |s|:
        s.start(hold, {p, time.millis(150)})
        s.start(wait_out, {p})
    db := p.get()!
    t.eq(error.Exhausted, p.get().unwrap_error())

session({Step{sql: '', reply: {}}}, busy_client)!

-- A fiber that is cancelled in the function of a `transaction` runs no `!else`: the server still holds the
-- transaction, so the next call gives the connection up.
fn stuck_transaction(db &&mysql.Conn) -> !void:
    _ = db.transaction(fn(tx &&mysql.Conn) -> !int:
        _ = tx.exec('INSERT 1')!
        time.sleep(time.seconds(5))
        return 0)!

fn cancelled(port int) -> !void:
    db := mysql.connect(cfg(port))!
    scope |s|:
        s.cancel_after(time.millis(50))
        s.start(stuck_transaction, {&&db})
    t.eq(error.Closed, db.exec('SELECT 1').unwrap_error())

session({
    Step{sql: 'START TRANSACTION', reply: ok(0, 0, InTx)},
    Step{sql: 'INSERT 1', reply: ok(1, 1, InTx)},
}, cancelled)!

-- A deadlock (1213) rolls back the whole transaction; its ERR has no status, so the client ends the transaction
-- itself: a function that handled the error gets `error.Server`, and no `COMMIT` goes out.
fn deadlock_client(port int) -> !void:
    db := mysql.connect(cfg(port))!
    t.eq(error.Server, db.transaction(fn(tx &&mysql.Conn) -> !int:
        _ = tx.exec('UPDATE a')!
        _ = tx.exec('UPDATE b') !else 0
        return 7).unwrap_error())
    t.eq(true, db.last_error().?.message.starts_with('The transaction ended before its `COMMIT`'))
    t.eq(false, db.in_transaction())
    t.eq(0, db.exec('SELECT 1')!)

session({
    Step{sql: 'START TRANSACTION', reply: ok(0, 0, InTx)},
    Step{sql: 'UPDATE a', reply: ok(1, 0, InTx)},
    Step{sql: 'UPDATE b', reply: err(1213, 'Deadlock found when trying to get lock')},
    Step{sql: 'SELECT 1', reply: ok(0, 0, Idle)},
}, deadlock_client)!

-- A connection that comes back with autocommit turned off is closed: the next borrower's writes would wait for a
-- `COMMIT` that never comes.
fn autocommit_off(p mysql.Pool) -> !void:
    db := p.get()!
    _ = db.exec('SET autocommit=0')!

fn autocommit_client(port int) -> !void:
    p := mysql.pool(cfg(port), {size: 1})!
    autocommit_off(p)!
    t.eq(0, p.stats().open)

session({Step{sql: 'SET autocommit=0', reply: ok(0, 0, 0)}}, autocommit_client)!

-- A statement that failed on a lent connection: the handler reads why from the pool, after the `Conn` came back.
fn failing(p mysql.Pool) -> !void:
    db := p.get()!
    _ = db.exec('SELECT nope')!

fn pool_error_client(port int) -> !void:
    p := mysql.pool(cfg(port), {size: 1})!
    t.eq(error.Server, failing(p).unwrap_error())
    t.eq(1054, p.last_error().?.number)
    t.eq(1, p.stats().idle)
    -- A pool whose first connection fails tells why.
    var why mysql.ServerError = {}
    t.eq(error.ConnectionRefused, mysql.pool(cfg(1), {}, &&why).unwrap_error())
    t.eq('The connection failed: error.ConnectionRefused.', why.message)

session({Step{sql: 'SELECT nope', reply: err(1054, "Unknown column 'nope'")}}, pool_error_client)!

-- A key and a config print without the password.
key_cfg := mysql.parse_url('mysql://ann:secret@h/db')!
t.eq(false, '%{key_cfg}'.index('secret') != none)
t.eq(true, '%{key_cfg}'.index('password: ***') != none)

--cytest: pass
