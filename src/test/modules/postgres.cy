use t 'test'
use binary
use encoding
use hash
use net
use pg 'postgres'
use time

-- `postgres` against a fake server on loopback. The server and the client are fibers of one thread. The server reads
-- what the client sends and checks it, then answers as PostgreSQL would.

-- parse_url.
cfg := pg.parse_url('postgres://ann:p%40ss@db.local:6543/shop%20x?application_name=app&connect_timeout=5')!
t.eq('db.local', cfg.host)
t.eq(6543, cfg.port)
t.eq('ann', cfg.user)
t.eq('p@ss', cfg.password.?)
t.eq('shop x', cfg.database.?)
t.eq('app', cfg.application_name.?)
t.eq(true, cfg.connect_timeout != none)
sock := pg.parse_url('postgresql:///shop?host=/tmp&user=bob&sslmode=disable')!
t.eq('/tmp', sock.host)
t.eq(5432, sock.port)
t.eq('bob', sock.user)
t.eq(error.InvalidUrl, pg.parse_url('mysql://a@b/c').unwrap_error())
t.eq(true, sock.ssl == .disable)
tls_cfg := pg.parse_url('postgres://a@b/c?sslmode=verify-full&sslrootcert=/etc/ca.pem')!
t.eq(true, tls_cfg.ssl == .verify_full)
t.eq('/etc/ca.pem', tls_cfg.ssl_root_cert.?)
t.eq(true, pg.parse_url('postgres://a@b/c?sslmode=allow')!.ssl == .prefer)
system := pg.parse_url('postgres://a@b/c?sslrootcert=system')!
t.eq(true, system.ssl_root_cert == none)
-- The system's roots ask for a checked server: `verify-full` by default, and a mode that does not check is refused.
t.eq(true, system.ssl == .verify_full)
t.eq(true, pg.parse_url('postgres://a@b/c?sslrootcert=system&sslmode=verify-ca')!.ssl == .verify_ca)
t.eq(error.InvalidUrl, pg.parse_url('postgres://a@b/c?sslmode=require&sslrootcert=system').unwrap_error())
t.eq(true, pg.parse_url('postgres://a@b/c')!.ssl == .prefer)
t.eq(error.InvalidUrl, pg.parse_url('postgres://a@b/c?sslmode=nope').unwrap_error())
t.eq(error.InvalidUrl, pg.parse_url('postgres://a@b/c?nosuch=1').unwrap_error())
t.eq(error.InvalidUrl, pg.parse_url('postgres://a@b/c?port=-1').unwrap_error())
t.eq(error.InvalidUrl, pg.parse_url('postgres://a@h1,h2/c').unwrap_error())
t.eq('/tmp', pg.parse_url('postgres://%2Ftmp/c')!.host)
t.eq(5432, pg.parse_url('postgres://h/c?host=&port=')!.port)
t.eq('h', pg.parse_url('postgres://h/c?host=')!.host)

-- A message of the server.
fn msg(kind byte, body [&const]byte) -> []byte:
    var out []byte = {kind}
    binary.append(&&out, i32(body.len() + 4), .big)
    out += body
    return out

fn cstr(s str) -> []byte:
    var out []byte = s.to_bytes()
    out.append(0)
    return out

fn auth(code int, rest [&const]byte) -> []byte:
    var body []byte = {}
    binary.append(&&body, i32(code), .big)
    body += rest
    return msg('R', body)

fn ready() -> []byte:
    return msg('Z', []byte{'I'})

fn row_desc(names [&const]str) -> []byte:
    var body []byte = {}
    binary.append(&&body, i16(names.len()), .big)
    for names |n|:
        body += cstr(n)
        body += []byte(18, 0)
    return msg('T', body)

fn data_row(vals [&const]?str) -> []byte:
    var body []byte = {}
    binary.append(&&body, i16(vals.len()), .big)
    for vals |v|:
        if v |s|:
            binary.append(&&body, i32(s.len()), .big)
            body += s.to_bytes()
        else:
            binary.append(&&body, i32(-1), .big)
    return msg('D', body)

fn complete(tag str) -> []byte:
    return msg('C', cstr(tag))

fn err_resp(code str, text str) -> []byte:
    var body []byte = {}
    body += cstr('SERROR')
    body += cstr('VERROR')
    body += cstr('C' + code)
    body += cstr('M' + text)
    body += cstr('P7')
    body.append(0)
    return msg('E', body)

-- What the client sent: the messages after the startup, each as its kind and body.
type Sent:
    kind byte
    body []byte

type Reader:
    conn ^net.Conn
    buf  []byte = {}

fn (&&Reader) need(n int) -> !void:
    chunk := [256]byte(0)
    while self.buf.len() < n:
        k := self.conn.read(chunk[..])!
        if k == 0:
            return error.ConnectionReset
        self.buf += chunk[0..k]

fn (&&Reader) take(n int) -> ![]byte:
    self.need(n)!
    out := self.buf[0..n]
    self.buf = self.buf[n..]
    return out

-- The startup message: its length comes first, without a kind.
fn (&&Reader) startup() -> ![]byte:
    head := self.take(4)!
    body := self.take(int(binary.read(i32, head, 0, .big)) - 4)!
    -- A client asks for TLS first unless `ssl` is `.disable`; this server has none, as a server with `ssl = off`.
    if body.len() == 4 and int(binary.read(i32, body, 0, .big)) == 80877103:
        self.conn.write([]byte{'N'})!
        head2 := self.take(4)!
        return self.take(int(binary.read(i32, head2, 0, .big)) - 4)!
    return body

fn (&&Reader) next() -> !Sent:
    head := self.take(5)!
    body := self.take(int(binary.read(i32, head, 1, .big)) - 4)!
    return Sent{kind: head[0], body: body}

-- The C strings of `body` from `at`.
fn words(body [&const]byte, at int) -> []str:
    var out []str = {}
    var start int = at
    for at..body.len() |i|:
        if body[i] == 0:
            out.append(str(body[start..i]))
            start = i + 1
    return out

fn hello(r &&Reader) -> !void:
    st := r.startup()!
    t.eq(196608, int(binary.read(i32, st, 0, .big)))
    w := words(st, 4)
    t.eq('user', w[0])
    t.eq('ann', w[1])
    t.eq('database', w[2])
    t.eq('shop', w[3])
    out := auth(0, {})
    out += msg('S', cstr('server_version') + cstr('18.6'))
    out += msg('K', []byte{0, 0, 0, 7, 0, 0, 0, 9})
    out += ready()
    r.conn.write(out)!

-- A session: the login, a simple statement, a statement with arguments, a failed one and one after it.
fn server_basic(l &net.Listener) -> !void:
    r := Reader{conn: ^l.accept()!}
    hello(&&r)!

    q := r.next()!
    t.eq(q.kind, 'Q')
    t.eq('CREATE TABLE x(); INSERT 1', words(q.body, 0)[0])
    r.conn.write(complete('CREATE TABLE') + complete('INSERT 0 3') + ready())!

    p := r.next()!
    t.eq(p.kind, 'P')
    t.eq(words(p.body, 0)[0..2], {'', 'SELECT $1, $2, $3, $4, $5, $6'})
    b := r.next()!
    t.eq(b.kind, 'B')
    br := binary.Reader(b.body)
    _ = br.take(2)!
    t.eq(0, int(br.read(i16, .big)!))
    t.eq(6, int(br.read(i16, .big)!))
    var args []?str = {}
    for 0..6:
        n := int(br.read(i32, .big)!)
        if n < 0:
            args.append(none)
        else:
            args.append(str(br.take(n)!))
    t.eq(args, {'31', 't', none, '\\x01ff', 'é', '-1.5'})
    t.eq(r.next()!.kind, 'D')
    t.eq(r.next()!.kind, 'E')
    t.eq(r.next()!.kind, 'S')
    var out []byte = msg('1', {}) + msg('2', {})
    out += row_desc({'id', 'name', 'age', 'ok', 'score', 'data'})
    out += data_row({'1', 'ann', '31', 't', '1.5', '\\x01ff'})
    out += data_row({'2', 'bob', none, 'f', 'NaN', none})
    out += complete('SELECT 2') + ready()
    r.conn.write(out)!

    for 0..5:
        _ = r.next()!
    r.conn.write(msg('1', {}) + err_resp('42P01', 'relation "nope" does not exist') + ready())!

    for 0..5:
        _ = r.next()!
    r.conn.write(msg('1', {}) + msg('2', {}) + row_desc({'n'}) + data_row({'x'}) + complete('SELECT 1') + ready())!

    for 0..5:
        _ = r.next()!
    r.conn.write(msg('1', {}) + msg('2', {}) + row_desc({'n'}) + data_row({none}) + complete('SELECT 1') + ready())!

    -- A parameter that changes in a statement, a COPY that the client refuses, a row with too few values.
    _ = r.next()!
    r.conn.write(msg('S', cstr('TimeZone') + cstr('UTC')) + msg('G', []byte{0, 0, 0}) )!
    f := r.next()!
    t.eq(f.kind, 'f')
    r.conn.write(err_resp('57014', 'COPY from stdin failed') + ready())!

    for 0..5:
        _ = r.next()!
    r.conn.write(msg('1', {}) + msg('2', {}) + row_desc({'a', 'a'}) + data_row({'1', '2'}) + complete('SELECT 1') + ready())!

    for 0..5:
        _ = r.next()!
    r.conn.write(msg('1', {}) + msg('2', {}) + row_desc({'a', 'b'}) + data_row({'1'}) + complete('SELECT 1') + ready())!

    -- The client gave the connection up on the bad row, so `close` sends nothing more.
    _ = r.next() !else |err|:
        t.eq(error.ConnectionReset, err)
        return
    panic('Expected the connection to end.')

type A:
    a int

type User:
    id    int
    name  str
    age   ?int
    ok    bool
    score float
    data  ?[]byte

fn client_basic(port int) -> !void:
    db := pg.connect(pg.Config{port: port, host: '127.0.0.1', user: 'ann', database: 'shop'})!
    t.eq('18.6', db.parameter('server_version').?)
    t.eq(3, db.exec('CREATE TABLE x(); INSERT 1')!)
    users := db.query(User, 'SELECT $1, $2, $3, $4, $5, $6',
        {.int(31), .bool(true), .null, .bytes({1, 255}), .str('é'), .float(-1.5)})!
    t.eq(2, users.len())
    t.eq('ann', users[0].name)
    t.eq(31, users[0].age.?)
    t.eq(users[0].data.?, {1, 255})
    t.eq(true, users[1].age == none)
    t.eq(false, users[1].ok)
    t.eq(true, users[1].score != users[1].score)

    t.eq(error.Server, db.exec('SELECT * FROM nope', {}).unwrap_error())
    e := db.last_error().?
    t.eq('42P01', e.code)
    t.eq('ERROR', e.severity)
    t.eq(7, e.position.?)
    t.eq('ERROR 42P01: relation "nope" does not exist', e.text())

    t.eq(error.Type, db.query(int, 'SELECT n', {}).unwrap_error())
    t.eq('Column `n` is `x`, not an `int`.', db.last_error().?.message)
    t.eq(error.Type, db.query(str, 'SELECT n', {}).unwrap_error())

    t.eq(error.Server, db.exec('COPY x FROM STDIN').unwrap_error())
    t.eq('UTC', db.parameter('TimeZone').?)
    t.eq(error.Type, db.query(A, 'SELECT 1 AS a, 2 AS a', {}).unwrap_error())
    t.eq(error.Protocol, db.query(A, 'SELECT a, b', {}).unwrap_error())
    db.close()

fn session(server fn(&net.Listener) -> !void, client fn(int) -> !void) -> !void:
    l := net.listen('127.0.0.1', 0)!
    port := l.port()
    scope |s|:
        s.start(server, {&l})
        s.start(client, {port})

session(server_basic, client_basic)!

-- SCRAM-SHA-256: the server checks the proof of the client, and the client checks the signature of the server.
-- How the fake SCRAM server ends: as it should, with a wrong signature, or with no signature at all.
type ScramEnd enum:
    case good
    case bad_sig
    case no_sig

fn scram_server(l &net.Listener, end ScramEnd) -> !void:
    r := Reader{conn: ^l.accept()!}
    _ = r.startup()!
    r.conn.write(auth(10, cstr('SCRAM-SHA-256-PLUS') + cstr('SCRAM-SHA-256') + []byte{0}))!
    first := r.next()!
    t.eq(first.kind, 'p')
    t.eq('SCRAM-SHA-256', words(first.body, 0)[0])
    client_first := str(first.body[18..])
    t.eq(true, client_first.starts_with('n,,n=,r='))
    bare := client_first[3..]
    nonce := bare[5..] + 'srv'
    salt := 'saltsalt'.to_bytes()
    server_first := 'r=%{nonce},s=%{encoding.base64_encode(salt)},i=4096'
    r.conn.write(auth(11, server_first.to_bytes()))!

    final := str(r.next()!.body)
    without := 'c=biws,r=' + nonce
    t.eq(true, final.starts_with(without + ',p='))
    salted := hash.pbkdf2(.sha256, 'pw', salt, 4096, 32)
    client_key := hash.hmac(.sha256, salted.bytes, 'Client Key')
    stored := hash.digest(.sha256, client_key.bytes)
    auth_msg := bare + ',' + server_first + ',' + without
    sig := hash.hmac(.sha256, stored.bytes, auth_msg)
    proof := encoding.base64_decode(final[without.len() + 3..])!
    for 0..32 |i|:
        t.eq(client_key.bytes[i], proof[i] ~ sig.bytes[i])
    server_key := hash.hmac(.sha256, salted.bytes, 'Server Key')
    var server_sig []byte = hash.hmac(.sha256, server_key.bytes, auth_msg).bytes
    switch end:
        case .good:
            r.conn.write(auth(12, ('v=' + encoding.base64_encode(server_sig)).to_bytes()) + auth(0, {}) + ready())!
        case .bad_sig:
            server_sig[0] = server_sig[0] ~ 1
            r.conn.write(auth(12, ('v=' + encoding.base64_encode(server_sig)).to_bytes()))!
        case .no_sig:
            r.conn.write(auth(0, {}) + ready())!

fn scram_good(l &net.Listener) -> !void:
    scram_server(l, .good)!

fn scram_bad(l &net.Listener) -> !void:
    scram_server(l, .bad_sig)!

fn scram_skip(l &net.Listener) -> !void:
    scram_server(l, .no_sig)!

-- A server that asks for more rounds than `MaxScramRounds`.
fn scram_slow(l &net.Listener) -> !void:
    r := Reader{conn: ^l.accept()!}
    _ = r.startup()!
    r.conn.write(auth(10, cstr('SCRAM-SHA-256') + []byte{0}))!
    first := r.next()!
    nonce := str(first.body[18..])[8..] + 'srv'
    r.conn.write(auth(11, 'r=%{nonce},s=c2FsdA==,i=%{pg.MaxScramRounds + 1}'.to_bytes()))!

fn scram_client(port int) -> !void:
    db := pg.connect(pg.Config{port: port, host: '127.0.0.1', user: 'ann', password: 'pw'})!
    t.eq(db.transaction_status(), 'I')

fn scram_client_bad(port int) -> !void:
    var why pg.ServerError = {}
    t.eq(error.Auth, pg.connect(pg.Config{port: port, host: '127.0.0.1', user: 'ann', password: 'pw'}, &&why).unwrap_error())
    t.eq('The server did not prove that it knows the password.', why.message)

fn scram_client_skip(port int) -> !void:
    var why pg.ServerError = {}
    t.eq(error.Auth, pg.connect(pg.Config{port: port, host: '127.0.0.1', user: 'ann', password: 'pw'}, &&why).unwrap_error())
    t.eq('The server ended the SCRAM login without proving that it knows the password.', why.message)

fn scram_client_slow(port int) -> !void:
    var why pg.ServerError = {}
    t.eq(error.Auth, pg.connect(pg.Config{port: port, host: '127.0.0.1', user: 'ann', password: 'pw'}, &&why).unwrap_error())
    t.eq('The server sent a SCRAM message that does not fit the exchange.', why.message)

session(scram_good, scram_client)!
session(scram_bad, scram_client_bad)!
session(scram_skip, scram_client_skip)!
session(scram_slow, scram_client_slow)!

-- A server that is ready before any login, and one that never answers within `connect_timeout`.
fn ready_early(l &net.Listener) -> !void:
    r := Reader{conn: ^l.accept()!}
    _ = r.startup()!
    r.conn.write(ready())!

fn early(port int) -> !void:
    t.eq(error.Protocol, pg.connect(pg.Config{port: port, host: '127.0.0.1', user: 'ann'}).unwrap_error())

session(ready_early, early)!

fn silent(l &net.Listener) -> !void:
    r := Reader{conn: ^l.accept()!}
    _ = r.startup()!
    _ = r.next() !else |err|:
        return

fn timed_out(port int) -> !void:
    t.eq(error.TimedOut, pg.connect(pg.Config{port: port, host: '127.0.0.1', user: 'ann',
        connect_timeout: time.millis(100)}).unwrap_error())

session(silent, timed_out)!

-- A 0 byte would end a C string of the protocol early, so it is refused before anything is sent.
var nul_why pg.ServerError = {}
t.eq(error.InvalidArgument, pg.connect(pg.Config{port: 1, host: '127.0.0.1', user: 'ann\0x'}, &&nul_why).unwrap_error())
t.eq('The user, the database, the application name or the password holds a 0 byte.', nul_why.message)

-- A server that asks for a password when none was given, and one that closes the connection in a statement.
fn refuse(l &net.Listener) -> !void:
    r := Reader{conn: ^l.accept()!}
    _ = r.startup()!
    r.conn.write(err_resp('3D000', 'database "shop" does not exist'))!

fn refused(port int) -> !void:
    var why pg.ServerError = {}
    t.eq(error.Server, pg.connect(pg.Config{port: port, host: '127.0.0.1', user: 'ann'}, &&why).unwrap_error())
    t.eq('3D000', why.code)

session(refuse, refused)!

fn scram_then_clear(l &net.Listener) -> !void:
    r := Reader{conn: ^l.accept()!}
    _ = r.startup()!
    r.conn.write(auth(10, cstr('SCRAM-SHA-256') + []byte{0}))!
    _ = r.next()!
    r.conn.write(auth(3, {}))!

fn no_clear(port int) -> !void:
    t.eq(error.Auth, pg.connect(pg.Config{port: port, host: '127.0.0.1', user: 'ann', password: 'pw'}).unwrap_error())

session(scram_then_clear, no_clear)!

fn ask_password(l &net.Listener) -> !void:
    r := Reader{conn: ^l.accept()!}
    _ = r.startup()!
    r.conn.write(auth(3, {}))!

fn no_password(port int) -> !void:
    t.eq(error.Auth, pg.connect(pg.Config{port: port, host: '127.0.0.1', user: 'ann'}).unwrap_error())

session(ask_password, no_password)!

fn hang_up(l &net.Listener) -> !void:
    r := Reader{conn: ^l.accept()!}
    _ = r.startup()!
    r.conn.write(auth(0, {}) + ready())!
    _ = r.next()!
    r.conn.close()

fn broken(port int) -> !void:
    db := pg.connect(pg.Config{port: port, host: '127.0.0.1', user: 'ann'})!
    t.eq(error.InvalidArgument, db.exec('SELECT 1\0; DROP TABLE x').unwrap_error())
    t.eq(error.InvalidArgument, db.exec('SELECT 1\0', {}).unwrap_error())
    t.eq(error.Protocol, db.exec('SELECT 1').unwrap_error())
    t.eq(error.Closed, db.exec('SELECT 1').unwrap_error())

session(hang_up, broken)!

--cytest: pass
