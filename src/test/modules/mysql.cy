use t 'test'
use binary
use hash
use mysql
use net

-- `mysql` against a fake server on loopback. The server and the client are fibers of one thread. The server reads the
-- packets that the client sends and checks them, then answers as MySQL would.

-- parse_url.
cfg := mysql.parse_url('mysql://ann:p%40ss@db.local:3307/shop%20x?connect-timeout=5&ssl-mode=VERIFY_IDENTITY&ssl-ca=/etc/ca.pem')!
t.eq('db.local', cfg.host)
t.eq(3307, cfg.port)
t.eq('ann', cfg.user)
t.eq('p@ss', cfg.password.?)
t.eq('shop x', cfg.database.?)
t.eq(true, cfg.connect_timeout != none)
t.eq(true, cfg.ssl == .verify_full)
t.eq('/etc/ca.pem', cfg.ssl_ca.?)
t.eq(3306, mysql.parse_url('mysql://h')!.port)
t.eq(true, mysql.parse_url('mysql://h')!.ssl == .prefer)
t.eq(true, mysql.parse_url('mysql://h?ssl-mode=disabled')!.ssl == .disable)
t.eq(true, mysql.parse_url('mysql://h?ssl-mode=Required')!.ssl == .require)
t.eq(true, mysql.parse_url('mysql://h?ssl-mode=verify_ca')!.ssl == .verify_ca)
t.eq('/tmp/mysql.sock', mysql.parse_url('mysql://u@h/db?socket=/tmp/mysql.sock')!.host)
t.eq('/tmp/mysql.sock', mysql.parse_url('mysql://u@%2Ftmp%2Fmysql.sock/db')!.host)
t.eq(error.InvalidUrl, mysql.parse_url('postgres://a@b/c').unwrap_error())
t.eq(error.InvalidUrl, mysql.parse_url('mysql://a@b/c?ssl-mode=nope').unwrap_error())
t.eq(error.InvalidUrl, mysql.parse_url('mysql://a@b/c?nosuch=1').unwrap_error())
t.eq(error.InvalidUrl, mysql.parse_url('mysql://a@b/c?socket=rel.sock').unwrap_error())
t.eq(error.InvalidUrl, mysql.parse_url('mysql://a@h1,h2/c').unwrap_error())
-- Roots ask for a checked server: `VERIFY_CA` unless a mode was named, and a mode that checks nothing is a mistake.
t.eq(true, mysql.parse_url('mysql://h?ssl-ca=/ca.pem')!.ssl == .verify_ca)
t.eq(true, mysql.parse_url('mysql://h?ssl-ca=/ca.pem&ssl-mode=REQUIRED')!.ssl == .require)
t.eq(error.InvalidUrl, mysql.parse_url('mysql://h?ssl-ca=/ca.pem&ssl-mode=PREFERRED').unwrap_error())
t.eq(error.InvalidUrl, mysql.parse_url('mysql://h?ssl-mode=DISABLED&ssl-ca=/ca.pem').unwrap_error())
t.eq(false, mysql.parse_url('mysql://h')!.allow_unverified_password)
t.eq(true, mysql.parse_url('mysql://h?allow-unverified-password=true')!.allow_unverified_password)
t.eq(error.InvalidUrl, mysql.parse_url('mysql://h?allow-unverified-password=yes').unwrap_error())

t.eq('ERROR 1062 (23000): Duplicate', mysql.ServerError{number: 1062, code: '23000', message: 'Duplicate'}.text())
t.eq('no', mysql.ServerError{message: 'no'}.text())

-- Packets of the server: a length of 3 bytes, a sequence number and the payload.
fn pkt(seq int, payload [&const]byte) -> []byte:
    var out []byte = {byte(payload.len() && 0xff), byte((payload.len() >> 8) && 0xff), byte(payload.len() >> 16), byte(seq)}
    out += payload
    return out

fn lenenc(n int) -> []byte:
    var out []byte = {}
    if n < 0xfb:
        out.append(byte(n))
    else:
        out.append(0xfc)
        binary.append(&&out, r16(n), .little)
    return out

fn lstr(s str) -> []byte:
    return lenenc(s.len()) + s.to_bytes()

fn cstr(s str) -> []byte:
    var out []byte = s.to_bytes()
    out.append(0)
    return out

const Caps = 0x1 || 0x4 || 0x8 || 0x200 || 0x2000 || 0x8000 || 0x10000 || 0x20000 || 0x40000 || 0x80000 || 0x200000 ||
    0x1000000

fn nonce() -> []byte:
    var out []byte = {}
    for 1..21 |i|:
        out.append(byte(i))
    return out

-- HandshakeV10 with `plugin` and the nonce 1..20.
fn greeting(plugin str) -> []byte:
    n := nonce()
    var p []byte = {10}
    p += cstr('9.7.4-fake')
    binary.append(&&p, r32(42), .little)
    p += n[0..8]
    p.append(0)
    binary.append(&&p, r16(Caps && 0xffff), .little)
    p.append(255)
    binary.append(&&p, r16(2), .little)
    binary.append(&&p, r16(Caps >> 16), .little)
    p.append(21)
    p += []byte(10, 0)
    p += n[8..20]
    p.append(0)
    p += cstr(plugin)
    return pkt(0, p)

fn ok(seq int, affected int, id int, status int) -> []byte:
    var p []byte = {0}
    p += lenenc(affected)
    p += lenenc(id)
    binary.append(&&p, r16(status), .little)
    binary.append(&&p, r16(0), .little)
    return pkt(seq, p)

-- The OK that ends the rows when the client has `CLIENT_DEPRECATE_EOF`.
fn eof(seq int, status int) -> []byte:
    var p []byte = {0xfe, 0, 0}
    binary.append(&&p, r16(status), .little)
    binary.append(&&p, r16(0), .little)
    return pkt(seq, p)

fn err(seq int, number int, state str, msg str) -> []byte:
    var p []byte = {0xff}
    binary.append(&&p, r16(number), .little)
    p.append('#')
    p += state.to_bytes()
    p += msg.to_bytes()
    return pkt(seq, p)

fn coldef(seq int, name str, kind int, flags int) -> []byte:
    var p []byte = lstr('def') + lstr('shop') + lstr('t') + lstr('t') + lstr(name) + lstr(name)
    p.append(0x0c)
    binary.append(&&p, r16(45), .little)
    binary.append(&&p, r32(80), .little)
    p.append(byte(kind))
    binary.append(&&p, r16(flags), .little)
    p.append(0)
    p += []byte{0, 0}
    return pkt(seq, p)

fn text_row(seq int, vals [&const]?str) -> []byte:
    var p []byte = {}
    for vals |v|:
        if v |s|:
            p += lstr(s)
        else:
            p.append(0xfb)
    return pkt(seq, p)

-- What the client sent: a packet and its sequence number.
type Got:
    seq  int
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

fn (&&Reader) packet() -> !Got:
    head := self.take(4)!
    n := int(head[0]) || int(head[1]) << 8 || int(head[2]) << 16
    return Got{seq: int(head[3]), body: self.take(n)!}

fn xor(a [&const]byte, b [&const]byte) -> []byte:
    var out []byte = {}
    for 0..a.len() |i|:
        out.append(a[i] ~ b[i])
    return out

-- The answer of caching_sha2_password to `nonce()`.
fn sha2_scramble(pw str) -> []byte:
    p1 := hash.digest(.sha256, pw).bytes
    var m []byte = hash.digest(.sha256, p1).bytes
    m += nonce()
    return xor(p1, hash.digest(.sha256, m).bytes)

-- The HandshakeResponse41: the user, the answer, the database and the plugin.
type Login:
    caps   int
    user   str
    auth   []byte
    db     str
    plugin str

fn (&&Reader) login() -> !Login:
    g := self.packet()!
    t.eq(1, g.seq)
    r := binary.Reader(g.body)
    caps := int(r.read(r32, .little)!)
    _ = r.read(r32, .little)!
    t.eq(45, int(r.read(byte)!))
    _ = r.take(23)!
    user := str(r.take_until(0)!)
    auth := r.take(int(r.read(byte)!))!
    db := if (caps && 0x8 != 0) str(r.take_until(0)!) else ''
    plugin := str(r.take_until(0)!)
    return Login{caps: caps, user: user, auth: auth, db: db, plugin: plugin}

-- A login with the fast path of caching_sha2_password.
fn hello(r &&Reader) -> !void:
    r.conn.write(greeting('caching_sha2_password'))!
    l := r.login()!
    t.eq('ann', l.user)
    t.eq('shop', l.db)
    t.eq('caching_sha2_password', l.plugin)
    t.eq(sha2_scramble('secret'), l.auth)
    -- No TLS, which this server does not offer, and no local files.
    t.eq(0, l.caps && 0x800)
    t.eq(0, l.caps && 0x80)
    r.conn.write(pkt(2, {0x01, 0x03}) + ok(3, 0, 0, 2))!

fn (&&Reader) command(code byte) -> ![]byte:
    g := self.packet()!
    t.eq(0, g.seq)
    t.eq(code, g.body[0])
    return g.body[1..]

-- A session: the login, statements in text and prepared, errors, and a broken packet.
fn server_basic(l &net.Listener) -> !void:
    r := Reader{conn: ^l.accept()!}
    hello(&&r)!

    t.eq('CREATE TABLE x(a INT); INSERT INTO x VALUES (1), (2), (3)', str(r.command(0x03)!))
    r.conn.write(ok(1, 0, 0, 2 || 8) + ok(2, 3, 7, 2))!

    t.eq('SELECT name, age FROM x', str(r.command(0x03)!))
    var out []byte = pkt(1, lenenc(2)) + coldef(2, 'name', 0xfd, 0) + coldef(3, 'age', 0x03, 0)
    out += text_row(4, {'ann', '31'}) + text_row(5, {'bob', none}) + eof(6, 2)
    r.conn.write(out)!

    -- A prepared statement: prepare, execute with the arguments in binary, close.
    t.eq('SELECT ?, ?, ?, ?, ?, ?', str(r.command(0x16)!))
    var prep []byte = {0}
    binary.append(&&prep, r32(5), .little)
    binary.append(&&prep, r16(3), .little)
    binary.append(&&prep, r16(6), .little)
    prep += []byte{0, 0, 0}
    out = pkt(1, prep)
    for 0..6 |i|:
        out += coldef(2 + i, '?', 0xfd, 0)
    out += coldef(8, 'id', 0x08, 0) + coldef(9, 'name', 0xfd, 0) + coldef(10, 'age', 0x03, 0)
    r.conn.write(out)!
    ex := r.command(0x17)!
    er := binary.Reader(ex)
    t.eq(5, int(er.read(r32, .little)!))
    t.eq(0, int(er.read(byte)!))
    t.eq(1, int(er.read(r32, .little)!))
    t.eq(0b10, int(er.read(byte)!))
    t.eq(1, int(er.read(byte)!))
    t.eq([]byte{0x08, 0, 0x06, 0, 0xfe, 0, 0xfc, 0, 0x01, 0, 0x05, 0}, er.take(12)!)
    t.eq(31, er.read(int, .little)!)
    t.eq('é', str(er.take(int(er.read(byte)!))!))
    t.eq([]byte{1, 255}, er.take(int(er.read(byte)!))!)
    t.eq(1, int(er.read(byte)!))
    t.eq(-1.5, er.read(float, .little)!)
    t.eq(0, er.rest().len())
    out = pkt(1, lenenc(3)) + coldef(2, 'id', 0x08, 0) + coldef(3, 'name', 0xfd, 0) + coldef(4, 'age', 0x03, 0)
    var row1 []byte = {0, 0}
    binary.append(&&row1, 1, .little)
    row1 += lstr('ann')
    binary.append(&&row1, i32(31), .little)
    -- The NULL bitmap of a binary row starts at bit 2: `age`, the third column, is bit 4.
    var row2 []byte = {0, 0x10}
    binary.append(&&row2, 2, .little)
    row2 += lstr('bob')
    out += pkt(5, row1) + pkt(6, row2) + eof(7, 2)
    r.conn.write(out)!
    t.eq([]byte{5, 0, 0, 0}, r.command(0x19)!)

    -- An error of the server, after which the connection goes on.
    _ = r.command(0x03)!
    r.conn.write(err(1, 1054, '42S22', "Unknown column 'nope'"))!
    _ = r.command(0x0e)!
    r.conn.write(ok(1, 0, 0, 2))!

    -- An error of the prepare: no statement to close.
    _ = r.command(0x16)!
    r.conn.write(err(1, 1064, '42000', 'You have an error in your SQL syntax'))!

    -- Fewer arguments than placeholders: the client closes the statement and executes nothing.
    _ = r.command(0x16)!
    prep = {0}
    binary.append(&&prep, r32(6), .little)
    binary.append(&&prep, r16(0), .little)
    binary.append(&&prep, r16(2), .little)
    prep += []byte{0, 0, 0}
    r.conn.write(pkt(1, prep) + coldef(2, '?', 0xfd, 0) + coldef(3, '?', 0xfd, 0))!
    t.eq([]byte{6, 0, 0, 0}, r.command(0x19)!)

    -- A NULL for a field that cannot hold one.
    _ = r.command(0x03)!
    r.conn.write(pkt(1, lenenc(2)) + coldef(2, 'name', 0xfd, 0) + coldef(3, 'age', 0x03, 0) + text_row(4, {none, '1'}) + eof(5, 2))!

    -- LOAD DATA LOCAL: the client sends no file, only the empty packet that ends it.
    _ = r.command(0x03)!
    r.conn.write(pkt(1, []byte{0xfb} + '/etc/passwd'.to_bytes()))!
    g := r.packet()!
    t.eq(2, g.seq)
    t.eq(0, g.body.len())
    r.conn.write(err(3, 2068, 'HY000', 'LOAD DATA LOCAL INFILE file request rejected'))!

    -- A packet out of sequence breaks the connection.
    _ = r.command(0x03)!
    r.conn.write(ok(5, 0, 0, 2))!
    _ = r.packet() !else |e|:
        t.eq(error.ConnectionReset, e)
        return
    panic('Expected the connection to end.')

type Person:
    name str
    age  ?int

type Rec:
    id   int
    name str
    age  ?int

fn client_basic(port int) -> !void:
    db := mysql.connect('mysql://ann:secret@127.0.0.1:%{port}/shop')!
    t.eq('9.7.4-fake', db.server_version())
    t.eq(42, db.connection_id())
    t.eq(3, db.exec('CREATE TABLE x(a INT); INSERT INTO x VALUES (1), (2), (3)')!)
    t.eq(7, db.last_insert_id())

    people := db.query(Person, 'SELECT name, age FROM x')!
    t.eq(2, people.len())
    t.eq('ann', people[0].name)
    t.eq(31, people[0].age.?)
    t.eq(true, people[1].age == none)

    recs := db.query(Rec, 'SELECT ?, ?, ?, ?, ?, ?', {.int(31), .null, .str('é'), .bytes({1, 255}), .bool(true), .float(-1.5)})!
    t.eq(2, recs.len())
    t.eq(1, recs[0].id)
    t.eq('ann', recs[0].name)
    t.eq(31, recs[0].age.?)
    t.eq(2, recs[1].id)
    t.eq(true, recs[1].age == none)

    t.eq(error.Server, db.exec('SELECT nope').unwrap_error())
    e := db.last_error().?
    t.eq(1054, e.number)
    t.eq('42S22', e.code)
    t.eq("ERROR 1054 (42S22): Unknown column 'nope'", e.text())
    db.ping()!
    t.eq(true, db.last_error() == none)

    t.eq(error.Server, db.query(int, 'SELEC ?', {.int(1)}).unwrap_error())
    t.eq(1064, db.last_error().?.number)

    t.eq(error.InvalidArgument, db.exec('SELECT ?, ?', {.int(1)}).unwrap_error())
    t.eq('The statement has 2 placeholders, and 1 arguments were given.', db.last_error().?.message)

    t.eq(error.Type, db.query(Person, 'SELECT name, age FROM x').unwrap_error())
    t.eq('Column `name` is NULL, which `str` cannot hold: use `?str`.', db.last_error().?.message)

    t.eq(error.Server, db.exec("LOAD DATA LOCAL INFILE '/etc/passwd' INTO TABLE x").unwrap_error())
    t.eq(2068, db.last_error().?.number)

    t.eq(error.Protocol, db.exec('SELECT 1').unwrap_error())
    t.eq(error.Closed, db.exec('SELECT 1').unwrap_error())

fn session(server fn(&net.Listener) -> !void, client fn(int) -> !void) -> !void:
    l := net.listen('127.0.0.1', 0)!
    port := l.port()
    scope |s|:
        s.start(server, {&l})
        s.start(client, {port})

session(server_basic, client_basic)!

-- The server has no cached password and asks for it: over clear TCP the client refuses.
fn full_auth_server(l &net.Listener) -> !void:
    r := Reader{conn: ^l.accept()!}
    r.conn.write(greeting('caching_sha2_password'))!
    _ = r.login()!
    r.conn.write(pkt(2, {0x01, 0x04}))!
    _ = r.packet() !else |e|:
        t.eq(error.ConnectionReset, e)
        return
    panic('Expected the connection to end.')

fn full_auth_client(port int) -> !void:
    var why mysql.ServerError = {}
    t.eq(error.Auth, mysql.connect('mysql://ann:secret@127.0.0.1:%{port}/shop', &&why).unwrap_error())
    t.eq(true, why.message.starts_with('The server asks for the password itself'))

session(full_auth_server, full_auth_client)!

-- The server switches to mysql_native_password with a new nonce.
fn switch_server(l &net.Listener) -> !void:
    r := Reader{conn: ^l.accept()!}
    r.conn.write(greeting('caching_sha2_password'))!
    _ = r.login()!
    var n2 []byte = {}
    for 0..20 |i|:
        n2.append(byte(100 + i))
    r.conn.write(pkt(2, []byte{0xfe} + cstr('mysql_native_password') + n2 + []byte{0}))!
    g := r.packet()!
    t.eq(3, g.seq)
    p1 := hash.digest(.sha1, 'secret').bytes
    var m []byte = n2
    m += hash.digest(.sha1, p1).bytes
    t.eq(xor(p1, hash.digest(.sha1, m).bytes), g.body)
    r.conn.write(ok(4, 0, 0, 2))!
    _ = r.command(0x01)!

fn switch_client(port int) -> !void:
    db := mysql.connect('mysql://ann:secret@127.0.0.1:%{port}/shop')!
    db.close()

session(switch_server, switch_client)!

-- A wrong password: the error of the server, as `error.Auth`.
fn denied_server(l &net.Listener) -> !void:
    r := Reader{conn: ^l.accept()!}
    r.conn.write(greeting('caching_sha2_password'))!
    _ = r.login()!
    r.conn.write(err(2, 1045, '28000', "Access denied for user 'ann'@'localhost' (using password: YES)"))!

fn denied_client(port int) -> !void:
    var why mysql.ServerError = {}
    t.eq(error.Auth, mysql.connect('mysql://ann:wrong@127.0.0.1:%{port}/shop', &&why).unwrap_error())
    t.eq(1045, why.number)
    t.eq('28000', why.code)

session(denied_server, denied_client)!

-- A server that asks for TLS when it has none: `REQUIRED` refuses, and the client sends nothing more.
fn plain_server(l &net.Listener) -> !void:
    r := Reader{conn: ^l.accept()!}
    r.conn.write(greeting('caching_sha2_password'))!
    _ = r.packet() !else |e|:
        t.eq(error.ConnectionReset, e)
        return
    panic('Expected the connection to end.')

fn require_client(port int) -> !void:
    var why mysql.ServerError = {}
    t.eq(error.Unsupported, mysql.connect('mysql://ann:secret@127.0.0.1:%{port}/shop?ssl-mode=REQUIRED', &&why).unwrap_error())
    t.eq(true, why.message.starts_with('The server does not take TLS'))

session(plain_server, require_client)!

-- An empty password sends an empty answer.
fn nopw_server(l &net.Listener) -> !void:
    r := Reader{conn: ^l.accept()!}
    r.conn.write(greeting('caching_sha2_password'))!
    li := r.login()!
    t.eq(0, li.auth.len())
    t.eq('', li.db)
    r.conn.write(ok(2, 0, 0, 2))!

fn nopw_client(port int) -> !void:
    var c mysql.Config = {host: '127.0.0.1', port: port, user: 'ann'}
    _ = mysql.connect(c)!

session(nopw_server, nopw_client)!

-- A default plugin that the client does not have: it answers as caching_sha2_password. An id of 2^63 or more, as of a
-- `BIGINT UNSIGNED` column, comes out below 0.
fn odd_server(l &net.Listener) -> !void:
    r := Reader{conn: ^l.accept()!}
    r.conn.write(greeting('sha256_password'))!
    li := r.login()!
    t.eq('caching_sha2_password', li.plugin)
    t.eq(sha2_scramble('secret'), li.auth)
    r.conn.write(pkt(2, {0x01, 0x03}) + ok(3, 0, 0, 2))!
    _ = r.command(0x03)!
    var p []byte = {0, 1, 0xfe}
    p += []byte(8, 0xff)
    p += []byte{2, 0, 0, 0}
    r.conn.write(pkt(1, p))!

fn odd_client(port int) -> !void:
    db := mysql.connect('mysql://ann:secret@127.0.0.1:%{port}/shop')!
    t.eq(1, db.exec('INSERT INTO big VALUES ()')!)
    t.eq(-1, db.last_insert_id())

session(odd_server, odd_client)!

--cytest: pass
