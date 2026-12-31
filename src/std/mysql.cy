use binary
use hash
use meta
use net
use os
use time
use tls
use url

--| A MySQL client over the wire protocol (protocol 41, MySQL 8 and 9, MariaDB), without libmysqlclient. `connect`
--| opens one connection; `exec` runs a statement, and `query` reads rows into a struct, a scalar or a `Row`.
--|
--| ```cy
--| use mysql
--|
--| db := mysql.connect('mysql://app:secret@localhost/shop')!
--| _ = db.exec('INSERT INTO users(name, age) VALUES (?, ?)', {.str('ann'), .int(31)})!
--| id := db.last_insert_id()
--|
--| type User:
--|     id   int
--|     name str
--|     age  ?int
--|
--| for db.query(User, 'SELECT id, name, age FROM users WHERE age > ?', {.int(20)})! |u|:
--|     print('%{u.id} %{u.name}')
--| ```
--|
--| Arguments go to the server apart from the statement, as a prepared statement, so a value never changes the SQL.
--| The placeholder is `?`. A failed statement is `error.Server`, and `last_error()` tells why.

--| The port of `mysql` URLs without one.
const Port = 3306

-- Capabilities of the protocol.
const CapLongPassword = 0x1
const CapLongFlag = 0x4
const CapConnectWithDb = 0x8
const CapProtocol41 = 0x200
const CapSsl = 0x800
const CapTransactions = 0x2000
const CapSecureConnection = 0x8000
const CapMultiStatements = 0x10000
const CapMultiResults = 0x20000
const CapPsMultiResults = 0x40000
const CapPluginAuth = 0x80000
const CapPluginAuthLenenc = 0x200000
const CapDeprecateEof = 0x1000000

-- Status flags of the server.
const StatusInTrans = 0x1
const StatusAutocommit = 0x2
const StatusMoreResults = 0x8

-- utf8mb4_general_ci, which MySQL 5.5 and later and MariaDB know.
const Charset = 45

--| The errors of a connection besides those of `os.Error` (`ConnectionRefused`, `TimedOut`, ...).
type MysqlError error:
    --| The URL is not `mysql://...`, or one of its parameters is not known.
    case InvalidUrl
    --| The server refused the login, or asked for a way to log in that this client does not have or will not use.
    case Auth
    --| The server reported an error for the statement. `last_error()` tells which.
    case Server
    --| The server sent a packet that does not fit the protocol, or closed the connection.
    case Protocol
    --| `query_one` found no row.
    case NoRows
    --| A column does not convert to the type that was asked for, or a column of a struct field is missing.
    case Type
    --| The connection was closed, or broke in an earlier call.
    case Closed
    --| `Pool.get` found all connections lent, and none came back in `PoolOptions.wait`.
    case Exhausted

type Error = os.Error || MysqlError || tls.TlsError

--| What the server or the client said about the last error of a connection. `number` is the error number of MySQL,
--| such as 1062 for a duplicate key, and `code` its SQLSTATE, such as `23000`. Both are empty for an error of the
--| client, such as a column of the wrong type.
type ServerError:
    with Display
    number  int = 0
    code    str = ''
    message str = ''

--| `ERROR number (code): message`, as the `mysql` client prints it.
fn (&ServerError) text() -> str:
    if self.number == 0:
        return self.message
    if self.code == '':
        return 'ERROR %{self.number}: %{self.message}'
    return 'ERROR %{self.number} (%{self.code}): %{self.message}'

--| How to connect. `parse_url` makes one from a URL. It prints without its password.
type Config:
    with Display
    --| A name or an address. A path that starts with `/` is a Unix socket, such as `/tmp/mysql.sock`. `localhost` is
    --| TCP, unlike in the `mysql` client.
    host     str = 'localhost'
    port     int = Port
    --| `''` takes `USER`.
    user     str = ''
    password ?str = none
    database ?str = none
    --| The longest time to wait for the connection and the login. `none` waits as long as the OS does.
    connect_timeout ?time.Duration = none
    --| The longest time to wait for the server in a statement. Past it the call is `error.TimedOut` and the
    --| connection is given up, since the server may still be sending.
    read_timeout ?time.Duration = none
    --| Whether the connection uses TLS, as `--ssl-mode` of the `mysql` client. A Unix socket never does.
    ssl SslMode = .prefer
    --| The file of the PEM roots that `verify_ca` and `verify_full` trust, as `--ssl-ca`. `none` trusts the roots of the
    --| system. With `require` the chain is checked against them too, and with `prefer` they mean `verify_ca`, as for the
    --| `mysql` client.
    ssl_ca ?str = none
    --| Whether the password itself may go over TLS that checked no certificate (`prefer`, or `require` without
    --| `ssl_ca`), when the server asks for it: a server in the middle could read it. Without it such a login is
    --| `error.Auth`.
    allow_unverified_password bool = false

--| The config without its password, so that a log does not show it.
fn (&Config) text() -> str:
    pw := if (self.password != none) '***' else 'none'
    return 'Config{host: %{self.host}, port: %{self.port}, user: %{self.user}, password: %{pw}, database: %{self.database}, ssl: %{self.ssl}}'

--| Whether a connection over the network uses TLS.
type SslMode enum:
    --| Never (`DISABLED`).
    case disable
    --| TLS when the server has it, without checking its certificate (`PREFERRED`). The default.
    case prefer
    --| TLS, without checking the certificate (`REQUIRED`): private from onlookers, not from a server in the middle.
    case require
    --| TLS with a certificate that a trusted root signed, for any host name (`VERIFY_CA`).
    case verify_ca
    --| TLS with a certificate that a trusted root signed for the host name of `Config.host` (`VERIFY_IDENTITY`). Use
    --| it over a network you do not control.
    case verify_full

--| An argument of a statement.
type Param enum:
    case null
    case bool  bool
    case int   int
    case float float
    case str   str
    case bytes []byte

--| One row of a `query(Row, ...)`, with the names of the columns. A value is `none` for SQL NULL and otherwise the text
--| that MySQL gives for it, such as `2026-12-31 23:59:59` for a `DATETIME`.
type Row:
    columns []str
    values  []?str

--| Returns the text of the column `name`, or `none` for NULL. Panics when there is no such column.
fn (&Row) get(name str) -> ?str:
    for 0..self.columns.len() |i|:
        if self.columns[i] == name:
            return self.values[i]
    panic('The row has no column `%{name}`.')

-- The state of a connection, which a `Conn` holds in a box so that a pool can keep it.
-type Wire:
    with NoCopy
    -sock    net.Conn
    -buf     []byte
    -start   int = 0
    -end     int = 0
    -- The sequence number of the next packet of the command.
    -seq     int = 0
    -caps    int = 0
    -id      int = 0
    -version str = ''
    -status  int = 0
    -affected  int = 0
    -insert_id int = 0
    -broken  bool = false
    -- The monotonic time by which the login must end, while it goes on.
    -deadline ?time.Duration = none
    -last    ?ServerError = none
    -- A command was sent and its answer has not ended yet. A fiber that was cancelled in a command leaves it set, and
    -- the next call gives the connection up: the rest of the old answer is still on the way.
    -busy    bool = false
    -unix    bool = false
    -- The TLS session after `start_tls`, and the buffer of the records that come.
    -tls     ?^tls.Session = none
    -raw     []byte = {}
    -- The TLS handshake began, so a failure of `prefer` may try again without TLS.
    -tls_tried bool = false
    -- The `transaction` calls that are open. It is a reference so that the guard of a cancelled fiber can mark it.
    -tx      ^TxState = ^TxState{}
    -- What `cancel` logs in with: the `Config` of the connection.
    -cfg     ?Config = none
    -- When a pool opened it, by the monotonic clock.
    -born    time.Duration = time.millis(0)
    -- The autocommit of the session after the login, which a pool expects back.
    -login_autocommit bool = true
    -- The TLS session checked the certificate of the server.
    -tls_verified bool = false

-- A wire is not sent. This is for the type to be sendable.
fn (&Wire) @send(dst Thread) -> Wire:
    return Wire{sock: dst.send(&self.sock), buf: {}, broken: true}

--| A connection to a MySQL server, from `connect` or lent by a `Pool`. One connection runs one statement at a time.
--| `close` tells the server and closes it. One from `connect` that goes out of scope only closes its socket; a lent one
--| goes back to its pool, or is closed when it is not clean.
type Conn:
    with NoCopy
    -w    ^Wire
    -home ?^PoolState = none

--| Closes the connection, telling the server first.
fn (&&Conn) close():
    self.w.*.close()

--| The error of the last call that failed with `error.Server`, `error.Type`, `error.Protocol` or `error.InvalidArgument`.
fn (&Conn) last_error() -> ?ServerError:
    return self.w.last

--| The version of the server, such as `9.7.4` or `11.4.2-MariaDB`.
fn (&Conn) server_version() -> str:
    return self.w.version

--| The id of the connection on the server, which `KILL` takes.
fn (&Conn) connection_id() -> int:
    return self.w.id

--| The id that the last statement gave to a row of an `AUTO_INCREMENT` column, or 0.
fn (&Conn) last_insert_id() -> int:
    return self.w.insert_id

--| Whether a transaction is open, as the server reported after the last statement.
fn (&Conn) in_transaction() -> bool:
    return self.w.status && StatusInTrans != 0

--| Runs `sql` and returns the number of rows it changed. Without arguments, `sql` may hold several statements
--| separated by `;`, and the count is that of the last one.
fn (&&Conn) exec(sql str) -> Error!int:
    return self.w.*.exec(sql)

--| Runs `sql` with `args` for its `?` placeholders and returns the number of rows it changed.
fn (&&Conn) exec(sql str, args [&const]Param) -> Error!int:
    res := self.w.*.run(sql, args, false)!
    return res.count

--| Runs `sql` with `args` and reads the rows into values of `T`: a struct whose fields have the names of the columns,
--| a type of one column (`int`, `float`, `bool`, `str`, `[]byte` or an option of one), or `Row`. A field or a value of
--| an option type takes SQL NULL as `none`. A `bool` reads `0` and `1`, as `BOOLEAN` columns hold.
fn (&&Conn) query(%T type, sql str, args [&const]Param) -> Error![]T:
    res := self.w.*.run(sql, args, true)!
    return self.w.*.rows_of(T, &res)

--| Runs `sql` without arguments and reads the rows of its first result into values of `T`.
fn (&&Conn) query(%T type, sql str) -> Error![]T:
    res := self.w.*.text_query(sql, true)!
    return self.w.*.rows_of(T, &res)

--| Like `query`, for the first row. It is `error.NoRows` when there is none.
fn (&&Conn) query_one(%T type, sql str, args [&const]Param) -> Error!T:
    rows := self.query(T, sql, args)!
    if rows.len() == 0:
        return error.NoRows
    return rows[0]

--| Like `query`, for the first row of a statement without arguments.
fn (&&Conn) query_one(%T type, sql str) -> Error!T:
    rows := self.query(T, sql)!
    if rows.len() == 0:
        return error.NoRows
    return rows[0]

--| Runs `f` in a transaction: `START TRANSACTION`, then `f`, then `COMMIT`. When `f` returns an error, the
--| transaction is rolled back and the error is returned. A `transaction` inside `f` is a savepoint, which rolls back
--| only its own part. A statement that the server refused does not end the transaction, unless it was a deadlock
--| (1213), after which the server rolled back all of it. A transaction that ended before its `COMMIT`, by a deadlock,
--| by a statement that commits by itself such as `CREATE TABLE`, or by a `COMMIT` in `f`, is `error.Server` with the
--| number 0 and a message that says so: the work of `f` may not be one whole.
--|
--| ```cy
--| id := db.transaction(fn(tx &&mysql.Conn) -> !int:
--|     _ = tx.exec('INSERT INTO orders(total) VALUES (?)', {.int(30)})!
--|     id := tx.last_insert_id()
--|     _ = tx.exec('UPDATE stock SET n = n - 1 WHERE item = ?', {.int(7)})!
--|     return id)!
--| ```
fn (&&Conn) transaction(f &OpaqueFunc[fn(&&Conn) -> !%R]) -> !R:
    self.w.*.check_open()!
    -- Inside another `transaction`, or a transaction that `exec('START TRANSACTION')` opened, this one is a savepoint.
    nested := self.w.tx.depth > 0 or self.w.status && StatusInTrans != 0
    name := 'cyber_%{self.w.tx.depth}'
    _ = self.w.*.exec(if (nested) 'SAVEPOINT ' + name else 'START TRANSACTION')!
    self.w.tx.depth += 1
    guard := TxGuard{st: self.w.tx}
    res := f(self) !else |err|:
        guard.done = true
        self.w.tx.depth -= 1
        self.w.*.roll_back(nested, name)
        return err
    guard.done = true
    self.w.tx.depth -= 1
    if self.w.status && StatusInTrans == 0:
        self.w.last = ServerError{message: 'The transaction ended before its `COMMIT`: the server rolled it back (a deadlock), a statement committed it by itself (such as `CREATE TABLE`), or the function ran `COMMIT` or `ROLLBACK`.'}
        return error.Server
    _ = self.w.*.exec(if (nested) 'RELEASE SAVEPOINT ' + name else 'COMMIT')!
    return res

-type TxState:
    depth     int = 0
    abandoned bool = false

-- Marks the transaction of a fiber that was cancelled in the function of `transaction`, which runs no `!else`. The
-- server still holds the transaction, so the next call gives the connection up.
-type TxGuard:
    st   ^TxState
    done bool = false

fn (&TxGuard) @deinit():
    if !self.done:
        self.st.depth -= 1
        self.st.abandoned = true

-- Rolls back a transaction or a savepoint whose function failed. An error of the rollback itself leaves the error of
-- the function to the caller; a connection that broke cannot roll back and is given up anyway. A savepoint that a
-- deadlock took with the whole transaction is gone, so its rollback fails, which changes nothing.
-fn (&&Wire) roll_back(nested bool, name str):
    if self.broken or (nested and self.status && StatusInTrans == 0):
        return
    last := self.last
    sql := if (nested) 'ROLLBACK TO SAVEPOINT %{name}' else 'ROLLBACK'
    _ = self.exec(sql) !else |err|:
        self.last = last
        return
    if nested:
        _ = self.exec('RELEASE SAVEPOINT %{name}') !else 0
    self.last = last

--| What `cancel` needs to stop the statement that a connection runs: the id of the connection on the server and how
--| to log in, since MySQL cancels with `KILL QUERY` on another connection. It holds the password of the connection.
type CancelKey:
    with Display
    -id  int
    -cfg Config

--| `CancelKey(id)`, without the login that it holds.
fn (&CancelKey) text() -> str:
    return 'CancelKey(%{self.id})'

--| The key that cancels the statements of this connection.
fn (&Conn) cancel_key() -> CancelKey:
    return CancelKey{id: self.w.id, cfg: self.w.cfg ?else Config{}}

--| Asks the server to stop the statement that the connection of `key` runs: it logs in again and sends
--| `KILL QUERY id`. The statement then fails with `error.Server` and the number 1317. A statement that already ended
--| is not an error, and the cancel can come too late; the connection goes on.
fn cancel(key CancelKey) -> Error!void:
    cancel(key, time.seconds(10))!

--| `cancel` that waits at most `timeout` in all, for the new connection, its login and the `KILL QUERY`. `cancel(key)`
--| waits at most 10 seconds. The new login counts against `max_connections` of the server; behind a proxy that sends
--| logins to several servers, it may reach another server, where the id names another connection.
fn cancel(key CancelKey, timeout time.Duration) -> Error!void:
    end := time.monotonic() + timeout
    var cfg Config = key.cfg
    cfg.connect_timeout = timeout
    c := connect(cfg)!
    left := end - time.monotonic()
    if left <= time.millis(0):
        c.close()
        return error.TimedOut
    c.w.sock.set_timeout(left)!
    _ = c.exec('KILL QUERY %{key.id}') !else |err|:
        -- 1094: the connection is gone, so it runs nothing.
        if err == error.Server and (c.last_error().?.number == 1094):
            c.close()
            return
        c.close()
        return err
    c.close()

--| Asks the server whether the connection is alive.
fn (&&Conn) ping() -> Error!void:
    self.w.*.ping()!

--| Reads a URL such as `mysql://user:password@host:3306/database?ssl-mode=VERIFY_IDENTITY` into a `Config`. The user,
--| the password and the database may be percent-encoded. A host that decodes to a path, such as `%2Ftmp%2Fmysql.sock`,
--| or `socket=/tmp/mysql.sock` in the query is a Unix socket. `ssl-mode` takes the values of the `mysql` client
--| (`DISABLED`, `PREFERRED`, `REQUIRED`, `VERIFY_CA`, `VERIFY_IDENTITY`, in any case), `ssl-ca` the file of the roots,
--| and `connect-timeout` seconds.
fn parse_url(text str) -> Error!Config:
    u := url.parse(text) !else return error.InvalidUrl
    if u.scheme != 'mysql':
        return error.InvalidUrl
    var cfg Config = {}
    mode_given := false
    if u.host |h|:
        if h.index(',') != none:
            return error.InvalidUrl
        if h != '':
            cfg.host = url.decode_component(h) !else return error.InvalidUrl
    if u.port |p|:
        cfg.port = p
    if u.user |name|:
        cfg.user = url.decode_component(name) !else return error.InvalidUrl
    if u.password |pw|:
        cfg.password = url.decode_component(pw) !else return error.InvalidUrl
    if u.path.len() > 1:
        cfg.database = url.decode_component(u.path[1..]) !else return error.InvalidUrl
    if u.query != none:
        q := u.params() !else return error.InvalidUrl
        for q.params |e|:
            switch e.name:
                case 'socket':
                    if !e.value.starts_with('/'):
                        return error.InvalidUrl
                    cfg.host = e.value
                case 'connect-timeout':
                    secs := int.parse(e.value) !else return error.InvalidUrl
                    if secs > 0:
                        cfg.connect_timeout = time.seconds(secs)
                case 'ssl-mode':
                    mode_given = true
                    switch e.value.lower():
                        case 'disabled':
                            cfg.ssl = .disable
                        case 'preferred':
                            cfg.ssl = .prefer
                        case 'required':
                            cfg.ssl = .require
                        case 'verify_ca':
                            cfg.ssl = .verify_ca
                        case 'verify_identity':
                            cfg.ssl = .verify_full
                        else:
                            return error.InvalidUrl
                case 'ssl-ca':
                    cfg.ssl_ca = e.value
                case 'allow-unverified-password':
                    switch e.value:
                        case 'true', '1':
                            cfg.allow_unverified_password = true
                        case 'false', '0':
                            cfg.allow_unverified_password = false
                        else:
                            return error.InvalidUrl
                else:
                    return error.InvalidUrl
    if cfg.port < 1 or cfg.port > 65535:
        return error.InvalidUrl
    -- Roots ask for a checked server, as `--ssl-ca` does for the `mysql` client: `VERIFY_CA` unless another mode that
    -- uses TLS was named, and a mode without TLS or without a check is a mistake.
    if cfg.ssl_ca != none:
        if !mode_given:
            cfg.ssl = .verify_ca
        else cfg.ssl == .disable or cfg.ssl == .prefer:
            return error.InvalidUrl
    return cfg

--| Connects to the URL of `parse_url` and logs in.
fn connect(text str) -> Error!Conn:
    var why ServerError = {}
    return connect(parse_url(text)!, &&why)

--| Connects to the URL of `parse_url`. When the login fails, `why` tells why, as `last_error()` does for a statement.
fn connect(text str, why &&ServerError) -> Error!Conn:
    return connect(parse_url(text)!, why)

--| Connects with `cfg` and logs in, with `caching_sha2_password` or `mysql_native_password` as the server asks.
fn connect(cfg Config) -> Error!Conn:
    var why ServerError = {}
    return connect(cfg, &&why)

--| Connects with `cfg`. When the login fails, `why` tells why: the error of the server, such as 1045 for a wrong
--| password or 1049 for a database that does not exist, or a message of the client.
fn connect(cfg Config, why &&ServerError) -> Error!Conn:
    var user str = cfg.user
    if user == '':
        user = os.get_env('USER') ?else ''
    if has_nul(user) or has_nul(cfg.database ?else '') or has_nul(cfg.password ?else ''):
        why.* = ServerError{message: 'The user, the database or the password holds a 0 byte.'}
        return error.InvalidArgument
    unix := cfg.host.starts_with('/')
    sock := if (unix) net.connect_unix(cfg.host, {timeout: cfg.connect_timeout}) !else |err|:
            why.* = ServerError{message: 'The connection failed: %{err}.'}
            return err
        else net.connect(cfg.host, cfg.port, {timeout: cfg.connect_timeout}) !else |err|:
            why.* = ServerError{message: 'The connection failed: %{err}.'}
            return err
    c := Wire{sock: move sock, buf: []byte(16 * 1024, 0), unix: unix}
    if cfg.connect_timeout |t|:
        c.deadline = time.monotonic() + t
    var login Config = cfg
    login.user = user
    if login.ssl == .prefer and login.ssl_ca != none:
        login.ssl = .verify_ca
    c.login(&login) !else |err|:
        -- As with `postgres`, `prefer` connects again without TLS when the handshake fails. A server in the middle
        -- could as well leave TLS out of its capabilities, so this weakens nothing that `prefer` kept.
        if login.ssl == .prefer and c.tls_tried and c.tls == none and err != error.TimedOut:
            tls_why := c.last ?else ServerError{message: 'The TLS of the connection failed: %{err}.'}
            c.close()
            var plain Config = cfg
            plain.ssl = .disable
            if c.deadline |d|:
                left := d - time.monotonic()
                if left <= time.millis(0):
                    why.* = tls_why
                    return error.TimedOut
                plain.connect_timeout = left
            conn := connect(plain, why) !else |err2|:
                why.message = '%{tls_why.message} Without TLS: %{why.message}'
                return err2
            -- `cancel` logs in with the whole `connect_timeout`, not what was left of it here.
            if conn.w.cfg |c2|:
                var whole Config = c2
                whole.connect_timeout = cfg.connect_timeout
                conn.w.cfg = whole
            return conn
        why.* = c.last ?else ServerError{message: 'The connection failed: %{err}.'}
        return err
    c.deadline = none
    c.sock.set_timeout(cfg.read_timeout)!
    c.cfg = login
    c.login_autocommit = c.status && StatusAutocommit != 0
    return Conn{w: ^(move c)}

-fn (&&Wire) close():
    if !self.broken:
        self.seq = 0
        _ = self.write_packet([]byte{0x01})
    if !self.broken:
        if self.tls |session|:
            -- close_notify, so that the server sees the end of the session and not a cut.
            out := session.*.close() !else []byte{}
            if out.len() > 0:
                _ = self.sock.write(out)
    self.broken = true
    self.sock.close()

-- The handshake of the server, TLS when asked for, and the login.
-fn (&&Wire) login(cfg &Config) -> Error!void:
    p := self.read_packet()!
    if p.len() > 0 and p[0] == 0xff:
        return self.login_error(p)
    r := binary.Reader(p)
    proto := r.read(byte) !else return self.bad('handshake')
    if proto != 10:
        self.broken = true
        self.last = ServerError{message: 'The server speaks version %{int(proto)} of the protocol, not 10.'}
        return error.Unsupported
    self.version = str(r.take_until(0) !else return self.bad('handshake'))
    self.id = int(r.read(r32, .little) !else return self.bad('handshake'))
    var nonce []byte = r.take(8) !else return self.bad('handshake')
    r.skip(1) !else return self.bad('handshake')
    var server_caps int = int(r.read(r16, .little) !else return self.bad('handshake'))
    var nonce_len int = 0
    if left(r) > 0:
        r.skip(3) !else return self.bad('handshake')
        server_caps = server_caps || int(r.read(r16, .little) !else return self.bad('handshake')) << 16
        nonce_len = int(r.read(byte) !else return self.bad('handshake'))
        r.skip(10) !else return self.bad('handshake')
    if server_caps && CapProtocol41 == 0 or server_caps && CapSecureConnection == 0:
        self.broken = true
        self.last = ServerError{message: 'The server is older than MySQL 4.1, which this client does not support.'}
        return error.Unsupported
    -- The second part of the nonce: at least 13 bytes, the last a 0.
    var n2 int = nonce_len - 8
    if n2 < 13:
        n2 = 13
    if n2 > left(r):
        n2 = left(r)
    nonce += r.take(n2) !else return self.bad('handshake')
    if nonce.len() > 20:
        nonce = nonce[0..20]
    var plugin str = 'mysql_native_password'
    if server_caps && CapPluginAuth != 0 and left(r) > 0:
        plugin = cstr(r.rest(), 0)
    -- A default plugin of the server that this client does not answer, or the clear one before any check: answer as
    -- caching_sha2_password, and the server switches to the plugin of the account if it needs another.
    if plugin != 'caching_sha2_password' and plugin != 'mysql_native_password':
        plugin = 'caching_sha2_password'

    var caps int = CapLongPassword || CapLongFlag || CapProtocol41 || CapTransactions || CapSecureConnection ||
        CapMultiStatements || CapMultiResults || CapPsMultiResults || CapPluginAuth || CapPluginAuthLenenc ||
        CapDeprecateEof
    if cfg.database != none:
        caps = caps || CapConnectWithDb
    caps = caps && (server_caps || CapConnectWithDb)
    if cfg.ssl != .disable and !self.unix:
        if server_caps && CapSsl != 0:
            caps = caps || CapSsl
            self.caps = caps
            self.start_tls(cfg)!
        else cfg.ssl != .prefer:
            self.broken = true
            self.last = ServerError{message: 'The server does not take TLS, which the `ssl` of the connection asks for.'}
            return error.Unsupported
    self.caps = caps

    pw := cfg.password ?else ''
    auth := self.scramble(cfg, plugin, pw, nonce)!
    var out []byte = {}
    binary.append(&&out, r32(caps), .little)
    binary.append(&&out, r32(0x1000000), .little)
    out.append(byte(Charset))
    out += []byte(23, 0)
    add_cstr(&&out, cfg.user)
    if caps && CapPluginAuthLenenc != 0:
        add_lenenc(&&out, auth.len())
    else auth.len() > 255:
        return self.auth_error('The answer to the login is longer than 255 bytes, which the server cannot take.')
    else:
        out.append(byte(auth.len()))
    out += auth
    if caps && CapConnectWithDb != 0:
        add_cstr(&&out, cfg.database ?else '')
    if caps && CapPluginAuth != 0:
        add_cstr(&&out, plugin)
    self.write_packet(out)!

    var switches int = 0
    while:
        a := self.read_packet()!
        if a.len() == 0:
            return self.bad('login')
        switch a[0]:
            case 0x00:
                self.read_ok(a)!
                return
            case 0xff:
                return self.login_error(a)
            case 0xfe:
                -- The server asks for another way to log in, with a new nonce.
                switches += 1
                if switches > 2 or a.len() < 2:
                    return self.bad('login')
                plugin = cstr(a, 1)
                if plugin.len() + 2 > a.len():
                    return self.bad('login')
                var data []byte = a[plugin.len() + 2..]
                if data.len() > 0 and data[data.len() - 1] == 0:
                    data = data[0..data.len() - 1]
                nonce = data
                self.write_packet(self.scramble(cfg, plugin, pw, nonce)!)!
            case 0x01:
                if plugin != 'caching_sha2_password' or a.len() < 2:
                    return self.bad('login')
                switch a[1]:
                    case 3:
                        -- The server had the password in its cache: the OK comes next.
                        pass
                    case 4:
                        -- Full authentication: the password itself, which only a secure connection may carry.
                        self.check_secure(cfg, 'caching_sha2_password')!
                        var clear []byte = pw.to_bytes()
                        clear.append(0)
                        self.write_packet(clear)!
                    else:
                        return self.bad('login')
            else:
                return self.bad('login')

-- Whether the password itself may go to the server: over a Unix socket, over TLS that checked the certificate, or
-- over TLS that did not when `allow_unverified_password` says so.
-fn (&&Wire) check_secure(cfg &Config, plugin str) -> Error!void:
    if self.unix or self.tls_verified:
        return
    if self.tls == none:
        return self.auth_error('The server asks for the password itself (%{plugin}), which this client does not send in clear text. Connect over TLS with `ssl-mode=VERIFY_IDENTITY` or `ssl-ca`, or over a Unix socket, or log in once over one so that the server caches the password.')
    if cfg.allow_unverified_password:
        return
    return self.auth_error('The server asks for the password itself (%{plugin}), and the TLS of the connection checked no certificate, so a server in the middle could read it. Use `ssl-mode=VERIFY_IDENTITY` or `ssl-ca`, a Unix socket, or `allow-unverified-password=true`.')

-- The answer to the nonce for `plugin`.
-fn (&&Wire) scramble(cfg &Config, plugin str, pw str, nonce [&const]byte) -> Error![]byte:
    switch plugin:
        case 'caching_sha2_password':
            if pw == '':
                return {}
            -- SHA256(pw) XOR SHA256(SHA256(SHA256(pw)), nonce)
            p1 := hash.digest(.sha256, pw).bytes
            var m []byte = hash.digest(.sha256, p1).bytes
            m += nonce
            return xor(p1, hash.digest(.sha256, m).bytes)
        case 'mysql_native_password':
            if pw == '':
                return {}
            -- SHA1(pw) XOR SHA1(nonce, SHA1(SHA1(pw)))
            p1 := hash.digest(.sha1, pw).bytes
            var m []byte = {}
            m += nonce
            m += hash.digest(.sha1, p1).bytes
            return xor(p1, hash.digest(.sha1, m).bytes)
        case 'mysql_clear_password':
            self.check_secure(cfg, plugin)!
            var clear []byte = pw.to_bytes()
            clear.append(0)
            return clear
        else:
            return self.auth_error('The server asks for a way to log in that this client does not have (%{plugin}).')

-fn xor(a [&const]byte, b [&const]byte) -> []byte:
    var out []byte = {}
    for 0..a.len() |i|:
        out.append(a[i] ~ b[i])
    return out

-fn (&&Wire) login_error(p [&const]byte) -> Error:
    err := parse_err(p)
    self.last = err
    self.broken = true
    -- Access denied for a user, to a database, or with a plugin that is not loaded.
    if err.number == 1044 or err.number == 1045 or err.number == 1698 or err.number == 1251 or err.number == 1524:
        return error.Auth
    return error.Server

-- Asks for TLS (`SSLRequest`) and makes the handshake.
-fn (&&Wire) start_tls(cfg &Config) -> Error!void:
    -- Bytes after the handshake came before the TLS, so anyone on the way could have put them there.
    if self.end > self.start:
        return self.bad('handshake')
    var req []byte = {}
    binary.append(&&req, r32(self.caps), .little)
    binary.append(&&req, r32(0x1000000), .little)
    req.append(byte(Charset))
    req += []byte(23, 0)
    self.write_packet(req)!
    var opts tls.Options = {verify: .none}
    -- `require` with roots of its own checks the chain, as `postgres` does with a root file.
    if cfg.ssl == .verify_ca or cfg.ssl == .verify_full or (cfg.ssl == .require and cfg.ssl_ca != none):
        opts.verify = if (cfg.ssl == .verify_full) .full else .ca
        if cfg.ssl_ca |path|:
            pem := os.read_file_bytes(path) !else |err|:
                self.last = ServerError{message: 'The roots of `ssl_ca` (%{path}) do not read: %{err}.'}
                return err
            opts.roots = str(pem)
    session := ^(tls.client(cfg.host, opts) !else |err|:
        self.last = ServerError{message: 'The roots of `ssl_ca` do not load.'}
        return err)
    -- `.ca` against the roots of the system takes any public certificate, for any host, so only roots of its own count.
    self.tls_verified = opts.verify == .full or (opts.verify == .ca and cfg.ssl_ca != none)
    self.tls_tried = true
    var got []byte = {}
    raw := []byte(16 * 1024, 0)
    while:
        step := session.*.handshake(got) !else |err|:
            self.broken = true
            self.last = ServerError{message: 'The TLS handshake failed: %{session.last_error()}.'}
            return err
        if step.out.len() > 0:
            self.sock.write(step.out) !else |err|:
                self.broken = true
                return err
        if step.done:
            break
        n := read_sock(&self.sock, self.deadline, raw) !else |err|:
            self.broken = true
            return err
        got = raw[0..n]
    self.tls = session

-fn (&&Wire) exec(sql str) -> Error!int:
    res := self.text_query(sql, false)!
    return res.count

-fn (&&Wire) ping() -> Error!void:
    self.check_open()!
    self.last = none
    self.busy = true
    self.seq = 0
    self.write_packet([]byte{0x0e})!
    p := self.read_packet()!
    if p.len() == 0:
        return self.bad('ping')
    if p[0] == 0xff:
        return self.server_error(p)
    if p[0] != 0x00:
        return self.bad('ping')
    self.read_ok(p)!
    self.busy = false

-- What a statement gave back.
-type Column:
    name     str
    kind     int
    flags    int
    decimals int
    -- The width of the column, which `ZEROFILL` pads to.
    length   int = 0

-type Result:
    columns []Column = {}
    rows    [][]?str = {}
    count   int = 0

-- `COM_QUERY`: rows in text, several statements allowed.
-fn (&&Wire) text_query(sql str, keep bool) -> Error!Result:
    self.check_open()!
    self.last = none
    self.busy = true
    self.seq = 0
    var msg []byte = {0x03}
    msg += sql.to_bytes()
    self.write_packet(msg)!
    var res Result = {}
    self.read_results(false, keep, &&res)!
    return res

-- A prepared statement: prepare, execute with `args`, close. Rows come in binary and are turned into their text.
-fn (&&Wire) run(sql str, args [&const]Param, keep bool) -> Error!Result:
    self.check_open()!
    self.last = none
    if args.len() > 0xffff:
        panic('A statement takes at most 65535 arguments, found %{args.len()}.')
    self.busy = true
    self.seq = 0
    var msg []byte = {0x16}
    msg += sql.to_bytes()
    self.write_packet(msg)!
    p := self.read_packet()!
    if p.len() > 0 and p[0] == 0xff:
        return self.server_error(p)
    if p.len() < 12 or p[0] != 0x00:
        return self.bad('prepare')
    id := int(binary.read(r32, p, 1, .little))
    ncols := int(binary.read(r16, p, 5, .little))
    nparams := int(binary.read(r16, p, 7, .little))
    -- The columns of the parameters and of the result: the result's come again with the rows.
    for 0..nparams:
        _ = self.read_packet()!
    if nparams > 0 and self.caps && CapDeprecateEof == 0:
        _ = self.read_packet()!
    for 0..ncols:
        _ = self.read_packet()!
    if ncols > 0 and self.caps && CapDeprecateEof == 0:
        _ = self.read_packet()!
    if nparams != args.len():
        self.close_stmt(id)!
        self.busy = false
        self.last = ServerError{message: 'The statement has %{nparams} placeholders, and %{args.len()} arguments were given.'}
        return error.InvalidArgument

    self.seq = 0
    var ex []byte = {0x17}
    binary.append(&&ex, r32(id), .little)
    ex.append(0)
    binary.append(&&ex, r32(1), .little)
    if nparams > 0:
        var nulls []byte = []byte((nparams + 7) / 8, 0)
        for args |i, a|:
            if a == .null:
                nulls[i / 8] = nulls[i / 8] || byte(1 << (i % 8))
        ex += nulls
        ex.append(1)
        for args |a|:
            ex.append(param_type(a))
            ex.append(0)
        for args |a|:
            add_param(&&ex, a)
    self.write_packet(ex)!
    var res Result = {}
    self.read_results(true, keep, &&res) !else |err|:
        if err == error.Server:
            self.close_stmt(id)!
        return err
    self.close_stmt(id)!
    return res

-- `COM_STMT_CLOSE`, which has no answer.
-fn (&&Wire) close_stmt(id int) -> Error!void:
    self.seq = 0
    var msg []byte = {0x19}
    binary.append(&&msg, r32(id), .little)
    self.write_packet(msg)!

-- Reads the answer of a command: an OK, an error, or result sets, until the server says that no more come. It keeps
-- the rows of the first result set when `keep`.
-fn (&&Wire) read_results(binary_rows bool, keep bool, res &&Result) -> Error!void:
    var kept bool = false
    while:
        p := self.read_packet()!
        if p.len() == 0:
            return self.bad('result')
        switch p[0]:
            case 0x00:
                self.read_ok(p)!
                res.count = self.affected
            case 0xff:
                return self.server_error(p)
            case 0xfb:
                -- `LOAD DATA LOCAL INFILE` asks for a file of the client. This client sends none: the empty packet
                -- ends the transfer, and the server answers with an error or an OK.
                if binary_rows:
                    return self.bad('result')
                self.write_packet({})!
                continue
            else:
                self.read_result_set(p, binary_rows, keep and !kept, res)!
                kept = true
        if self.status && StatusMoreResults == 0:
            break
    self.busy = false

-fn (&&Wire) read_result_set(first []byte, binary_rows bool, keep bool, res &&Result) -> Error!void:
    r := binary.Reader(first)
    n := lenenc(&&r) !else return self.bad('result')
    if n < 1 or n > 4096:
        return self.bad('result')
    var cols []Column = {}
    for 0..n:
        p := self.read_packet()!
        cols.append(parse_column(p) ?else return self.bad('column'))
    deprecate := self.caps && CapDeprecateEof != 0
    if !deprecate:
        p := self.read_packet()!
        if p.len() == 0 or p[0] != 0xfe or p.len() >= 9:
            return self.bad('result')
    var rows [][]?str = {}
    while:
        p := self.read_packet()!
        if p.len() == 0:
            return self.bad('row')
        if p[0] == 0xfe and p.len() < (if (deprecate) 0xffffff else 9):
            if deprecate:
                self.read_ok(p)!
            else:
                self.status = 0
                if p.len() >= 5:
                    self.status = int(binary.read(r16, p, 3, .little))
            break
        if p[0] == 0xff:
            return self.server_error(p)
        if keep:
            row := (if (binary_rows) binary_row(p, &cols) else text_row(p, n)) ?else return self.bad('row')
            rows.append(row)
    if keep:
        res.columns = cols
        res.rows = rows

-- An OK packet: the rows changed, the id of an inserted row and the status.
-fn (&&Wire) read_ok(p []byte) -> Error!void:
    r := binary.Reader(p)
    r.skip(1) !else return self.bad('OK')
    self.affected = lenenc(&&r) !else return self.bad('OK')
    self.insert_id = lenenc(&&r) !else return self.bad('OK')
    -- A status that does not come is none, so that an old `SERVER_MORE_RESULTS_EXISTS` does not wait for more.
    self.status = 0
    if left(r) >= 2:
        self.status = int(r.read(r16, .little) !else return self.bad('OK'))

-- An ERR packet of a statement. It carries no status, so the errors that roll back the whole transaction (a deadlock,
-- a full lock table, an XA deadlock) end it here, as the server did.
-fn (&&Wire) server_error(p [&const]byte) -> Error:
    err := parse_err(p)
    self.last = err
    self.busy = false
    if err.number == 1213 or err.number == 1206 or err.number == 1614:
        self.status = self.status && ~StatusInTrans
    return error.Server

-fn (&&Wire) check_open() -> Error!void:
    if self.busy or self.tx.abandoned:
        self.broken = true
    if self.broken:
        return error.Closed

-- Writes `payload` as packets of at most 16 MiB - 1, the last one shorter.
-fn (&&Wire) write_packet(payload [&const]byte) -> Error!void:
    var out []byte = {}
    var at int = 0
    while:
        var n int = payload.len() - at
        if n > 0xffffff:
            n = 0xffffff
        out.append(byte(n && 0xff))
        out.append(byte((n >> 8) && 0xff))
        out.append(byte(n >> 16))
        out.append(byte(self.seq))
        self.seq = (self.seq + 1) && 0xff
        out += payload[at..at + n]
        at += n
        if n < 0xffffff:
            break
    self.send(out)!

-- Reads one packet, joining the parts of one longer than 16 MiB - 1. The bytes are valid until the next read.
-fn (&&Wire) read_packet() -> Error![]byte:
    var whole []byte = {}
    var parts int = 0
    while:
        self.fill(4)!
        s := self.start
        n := int(self.buf[s]) || int(self.buf[s + 1]) << 8 || int(self.buf[s + 2]) << 16
        seq := int(self.buf[s + 3])
        if seq != self.seq:
            return self.bad('packet')
        self.seq = (seq + 1) && 0xff
        self.start += 4
        self.fill(n)!
        part := self.buf[self.start..self.start + n]
        self.start += n
        if n < 0xffffff and parts == 0:
            return part
        parts += 1
        whole += part
        if whole.len() > 1 << 30:
            return self.bad('packet')
        if n < 0xffffff:
            return whole

-fn (&&Wire) send(data [&const]byte) -> Error!void:
    if self.tls |session|:
        out := session.*.encrypt(data) !else |err|:
            self.broken = true
            return err
        self.sock.write(out) !else |err|:
            self.broken = true
            return err
        return
    self.sock.write(data) !else |err|:
        self.broken = true
        return err

-- Reads what the socket has into `into`, waiting during the login only for what is left of `connect_timeout`. The
-- end of the socket is `error.Protocol`. The caller gives the connection up on an error.
-fn read_sock(sock &net.Conn, deadline ?time.Duration, into [&]byte) -> Error!int:
    if deadline |d|:
        left := d - time.monotonic()
        if left <= time.millis(0):
            return error.TimedOut
        sock.set_timeout(left)!
    got := sock.read(into)!
    if got == 0:
        return error.Protocol
    return got

-- Makes `n` bytes ready from `start`.
-fn (&&Wire) fill(n int) -> Error!void:
    if self.end - self.start >= n:
        return
    if self.start > 0:
        rest := self.end - self.start
        for 0..rest |i|:
            self.buf[i] = self.buf[self.start + i]
        self.start = 0
        self.end = rest
    if n > self.buf.len():
        self.buf += []byte(n - self.buf.len(), 0)
    while self.end < n:
        if self.tls |session|:
            if self.raw.len() == 0:
                self.raw = []byte(16 * 1024 + 64, 0)
            got := read_sock(&self.sock, self.deadline, self.raw) !else |err|:
                self.broken = true
                return err
            plain := session.*.decrypt(self.raw[0..got]) !else |err|:
                self.broken = true
                return err
            if plain.closed:
                self.broken = true
                return error.Protocol
            if self.end + plain.data.len() > self.buf.len():
                self.buf += []byte(self.end + plain.data.len() - self.buf.len(), 0)
            for plain.data |i, b|:
                self.buf[self.end + i] = b
            self.end += plain.data.len()
        else:
            self.end += read_sock(&self.sock, self.deadline, self.buf[self.end..]) !else |err|:
                self.broken = true
                return err

-fn (&&Wire) bad(what str) -> Error:
    self.broken = true
    self.last = ServerError{message: 'The server sent a %{what} packet that does not fit the protocol.'}
    return error.Protocol

-fn (&&Wire) auth_error(msg str) -> Error:
    self.broken = true
    self.last = ServerError{message: msg}
    return error.Auth

-fn (&&Wire) type_error(msg str) -> Error:
    self.last = ServerError{message: msg}
    return error.Type

-fn (&&Wire) rows_of(%T type, res &Result) -> Error![]T:
    var out []T = {}
    #if T == Row:
        var names []str = {}
        for res.columns |c|:
            names.append(c.name)
        for res.rows |vals|:
            out.append(Row{columns: names, values: vals})
    #else T == str or T == []byte:
        self.decode_column(T, res, &&out)!
    #else:
        #switch type.info(T):
            #case .struct:
                cols := self.field_columns(T, res)!
                for res.rows |vals|:
                    out.append(self.decode_struct(T, res, &cols, &vals)!)
            #else:
                self.decode_column(T, res, &&out)!
    return out

-fn (&&Wire) decode_column(%T type, res &Result, out &&[]T) -> Error!void:
    if res.columns.len() != 1:
        return self.type_error('Expected 1 column for `%{type.name(T)}`, found %{res.columns.len()}.')
    for res.rows |vals|:
        out.append(self.decode(T, res, 0, vals[0])!)

-- The column of each field of `T`.
-fn (&&Wire) field_columns(%T type, res &Result) -> Error![]int:
    var cols []int = {}
    #switch type.info(T):
        #case .struct |info|:
            #for 0..info.fields.len() |i|:
                begin:
                    #field := info.fields[i]
                    var at int = -1
                    for 0..res.columns.len() |j|:
                        if res.columns[j].name == #{field.name}:
                            if at >= 0:
                                return self.type_error('The result has two columns `' + #{field.name} + '` for the field of `%{type.name(T)}`. Name them apart with `AS`.')
                            at = j
                    if at < 0:
                        return self.type_error('The result has no column `' + #{field.name} + '` for the field of `%{type.name(T)}`.')
                    cols.append(at)
        #else:
            meta.error('Expected a struct.')
    return cols

-fn (&&Wire) decode_struct(%T type, res &Result, cols &[]int, vals &[]?str) -> Error!T:
    -- Fields are made one by one. When one fails, it and the rest get zero values, so that `row` is whole and is
    -- destructed as usual.
    var row T = undef
    #switch type.info(T):
        #case .struct |info|:
            #for 0..info.fields.len() |i|:
                begin:
                    #field := info.fields[i]
                    v := self.decode(field.type, res, cols[i], vals[cols[i]]) !else |err|:
                        #for i..info.fields.len() |j|:
                            #rest := info.fields[j]
                            @ptr_init(*meta.access(row, rest.name), zero_of(rest.type))
                        return err
                    @ptr_init(*meta.access(row, field.name), v)
        #else:
            meta.error('Expected a struct.')
    return row

-- A value of `T` from the text of column `col`, or from NULL.
-fn (&&Wire) decode(%T type, res &Result, col int, text ?str) -> Error!T:
    #switch type.info(T):
        #case .option |info|:
            if text |t|:
                v := self.decode(info.child, res, col, t)!
                return v
            return none
        #else:
            t := text ?else:
                return self.type_error('Column `%{res.columns[col].name}` is NULL, which `%{type.name(T)}` cannot hold: use `?%{type.name(T)}`.')
            return self.decode_text(T, res, col, t)

-fn (&&Wire) decode_text(%T type, res &Result, col int, t str) -> Error!T:
    #if T == str:
        return t
    #else T == bool:
        if t == '1':
            return true
        if t == '0':
            return false
        return self.type_error('Column `%{res.columns[col].name}` is `%{t}`, not a `bool` (0 or 1).')
    #else T == int:
        return int.parse(t) !else:
            return self.type_error('Column `%{res.columns[col].name}` is `%{t}`, not an `int`.')
    #else T == float:
        return float.parse(t) !else:
            return self.type_error('Column `%{res.columns[col].name}` is `%{t}`, not a `float`.')
    #else T == []byte:
        return t.to_bytes()
    #else:
        meta.error('`mysql` cannot read a column into `' + type.name(T) + '`.')

-- A value of `T` to fill a struct that failed part way.
-fn zero_of(%T type) -> T:
    #if T == str:
        return ''
    #else T == bool:
        return false
    #else T == int:
        return 0
    #else T == float:
        return 0.0
    #else T == []byte:
        return {}
    #else:
        #switch type.info(T):
            #case .option:
                return none
            #else:
                meta.error('`mysql` cannot read a column into `' + type.name(T) + '`.')

-- The bytes that `r` has not read yet.
-fn left(r binary.Reader) -> int:
    var c binary.Reader = r
    return c.rest().len()

-- A length-encoded integer. 0xfb, the NULL of a row, is not one: `lenenc_text` takes it.
-fn lenenc(r &&binary.Reader) -> binary.Error!int:
    b := int(r.read(byte)!)
    if b < 0xfb:
        return b
    if b == 0xfc:
        return int(r.read(r16, .little)!)
    if b == 0xfd:
        lo := int(r.read(r16, .little)!)
        return lo || int(r.read(byte)!) << 16
    if b == 0xfe:
        -- 2^63 and more come out below 0, as an unsigned id in an `int`. A length below 0 does not fit, as callers check.
        return r.read(int, .little)!
    return error.EndOfData

-fn add_lenenc(out &&[]byte, n int):
    if n < 0xfb:
        out.append(byte(n))
    else n < 0x10000:
        out.append(0xfc)
        binary.append(out, r16(n), .little)
    else n < 0x1000000:
        out.append(0xfd)
        binary.append(out, r16(n && 0xffff), .little)
        out.append(byte(n >> 16))
    else:
        out.append(0xfe)
        binary.append(out, n, .little)

-- A length-encoded string, or `none` for the NULL of a row.
-fn lenenc_text(r &&binary.Reader) -> binary.Error!?str:
    if int(r.read(byte)!) == 0xfb:
        return none
    r.pos -= 1
    n := lenenc(r)!
    return str(r.take(n)!)

-- The definition of a column (`ColumnDefinition41`).
-fn parse_column(p []byte) -> ?Column:
    r := binary.Reader(p)
    for 0..4:
        _ = lenenc_text(&&r) !else return none
    name := (lenenc_text(&&r) !else return none) ?else return none
    _ = lenenc_text(&&r) !else return none
    _ = lenenc(&&r) !else return none
    r.skip(2) !else return none
    length := int(r.read(r32, .little) !else return none)
    kind := int(r.read(byte) !else return none)
    flags := int(r.read(r16, .little) !else return none)
    decimals := int(r.read(byte) !else return none)
    return Column{name: name, kind: kind, flags: flags, decimals: decimals, length: length}

-- A row of `COM_QUERY`: a length-encoded string or 0xfb for each column.
-fn text_row(p []byte, n int) -> ?[]?str:
    r := binary.Reader(p)
    var vals []?str = {}
    for 0..n:
        vals.append(lenenc_text(&&r) !else return none)
    if r.rest().len() != 0:
        return none
    return vals

-- A row of `COM_STMT_EXECUTE`: 0x00, a bitmap of the NULL columns from bit 2, and the values in binary.
-fn binary_row(p []byte, cols &[]Column) -> ?[]?str:
    n := cols.len()
    nb := (n + 9) / 8
    if p.len() < 1 + nb or p[0] != 0x00:
        return none
    r := binary.Reader(p[1 + nb..])
    var vals []?str = {}
    for 0..n |i|:
        bit := i + 2
        if p[1 + bit / 8] && byte(1 << (bit % 8)) != 0:
            vals.append(none)
        else:
            vals.append(binary_text(&&r, &cols[i]) !else return none)
    if r.rest().len() != 0:
        return none
    return vals

-- The text of a binary value, as `COM_QUERY` would give it. `ZEROFILL` pads a number to the width of its column.
-fn binary_text(r &&binary.Reader, c &Column) -> binary.Error!str:
    t := binary_text2(r, c)!
    if c.flags && 0x40 != 0 and c.kind != 0x0d and c.length <= 255:
        switch c.kind:
            case 0x01, 0x02, 0x03, 0x08, 0x09, 0x04, 0x05:
                if t.len() < c.length:
                    return '0'.repeat(c.length - t.len()) + t
            else:
                pass
    return t

-fn binary_text2(r &&binary.Reader, c &Column) -> binary.Error!str:
    unsigned := c.flags && 0x20 != 0
    switch c.kind:
        case 0x01:
            return if (unsigned) str(int(r.read(byte)!)) else str(int(r.read(i8)!))
        case 0x0d:
            return pad(int(r.read(r16, .little)!), 4)
        case 0x02:
            return if (unsigned) str(int(r.read(r16, .little)!)) else str(int(r.read(i16, .little)!))
        case 0x03, 0x09:
            return if (unsigned) str(int(r.read(r32, .little)!)) else str(int(r.read(i32, .little)!))
        case 0x08:
            v := r.read(int, .little)!
            return if (unsigned) u64_text(v) else str(v)
        case 0x04:
            v := r.read(f32, .little)!
            -- A column with a fixed number of decimals, such as `FLOAT(7,2)`, shows that many. Otherwise MySQL shows a
            -- `FLOAT` with 6 significant digits.
            if c.decimals < 31:
                return v.fmt({places: c.decimals})
            return float_text(str(v), 6)
        case 0x05:
            v := r.read(float, .little)!
            if c.decimals < 31:
                return v.fmt({places: c.decimals})
            return float_text(str(v), 17)
        case 0x07, 0x0a, 0x0c:
            return date_text(r, c.kind, c.decimals)
        case 0x0b:
            return time_text(r, c.decimals)
        else:
            n := lenenc(r)!
            if n < 0:
                return error.EndOfData
            return str(r.take(n)!)

-- A `DATE`, `DATETIME` or `TIMESTAMP`: a length of 0, 4, 7 or 11, then the parts.
-fn date_text(r &&binary.Reader, kind int, decimals int) -> binary.Error!str:
    n := int(r.read(byte)!)
    if n != 0 and n != 4 and n != 7 and n != 11:
        return error.EndOfData
    var y int = 0
    var mo int = 0
    var d int = 0
    var h int = 0
    var mi int = 0
    var s int = 0
    var us int = 0
    if n >= 4:
        y = int(r.read(r16, .little)!)
        mo = int(r.read(byte)!)
        d = int(r.read(byte)!)
    if n >= 7:
        h = int(r.read(byte)!)
        mi = int(r.read(byte)!)
        s = int(r.read(byte)!)
    if n >= 11:
        us = int(r.read(r32, .little)!)
    date := pad(y, 4) + '-' + pad(mo, 2) + '-' + pad(d, 2)
    if kind == 0x0a:
        return date
    return date + ' ' + pad(h, 2) + ':' + pad(mi, 2) + ':' + pad(s, 2) + frac(us, decimals)

-- A `TIME`: a length of 0, 8 or 12, then the sign, the days and the parts.
-fn time_text(r &&binary.Reader, decimals int) -> binary.Error!str:
    n := int(r.read(byte)!)
    if n == 0:
        return '00:00:00' + frac(0, decimals)
    if n != 8 and n != 12:
        return error.EndOfData
    neg := int(r.read(byte)!) != 0
    days := int(r.read(r32, .little)!)
    h := int(r.read(byte)!)
    mi := int(r.read(byte)!)
    s := int(r.read(byte)!)
    var us int = 0
    if n == 12:
        us = int(r.read(r32, .little)!)
    t := pad(days * 24 + h, 2) + ':' + pad(mi, 2) + ':' + pad(s, 2) + frac(us, decimals)
    return if (neg) '-' + t else t

-- The fraction of a second with as many digits as the column has (`decimals`), or all six when it has no fixed number.
-fn frac(us int, decimals int) -> str:
    var digits int = decimals
    if digits > 6:
        if us == 0:
            return ''
        digits = 6
    if digits <= 0:
        return ''
    return '.' + pad(us, 6)[0..digits]

-- A float as MySQL writes it: at most `sig` significant digits, and an exponent when it is 15 or more or below -15,
-- such as `1e15`, `1.5e-20` or `0.000001`. `text` is the decimal text of Cyber, such as `-32500000000.0`.
-fn float_text(text str, sig int) -> str:
    neg := text.starts_with('-')
    body := if (neg) text[1..] else text
    if body.index('.') == none or body.index('n') != none or body.index('N') != none:
        return text
    dot := body.index('.') ?else body.len()
    all := body[0..dot] + body[dot + 1..]
    var first int = 0
    while first < all.len() and all[first] == '0':
        first += 1
    if first == all.len():
        return if (neg) '-0' else '0'
    var exp int = dot - first - 1
    var digits []byte = all[first..].to_bytes()
    if digits.len() > sig:
        up := digits[sig] >= '5'
        digits = digits[0..sig]
        if up:
            var i int = sig - 1
            while i >= 0:
                if digits[i] == '9':
                    digits[i] = '0'
                    i -= 1
                else:
                    digits[i] += 1
                    break
            if i < 0:
                digits = []byte{'1'} + digits[0..sig - 1]
                exp += 1
    var n int = digits.len()
    while n > 1 and digits[n - 1] == '0':
        n -= 1
    ds := str(digits[0..n])
    sign := if (neg) '-' else ''
    if exp >= 15 or exp < -15:
        mant := if (n == 1) ds else ds[0..1] + '.' + ds[1..]
        return '%{sign}%{mant}e%{exp}'
    if exp < 0:
        return sign + '0.' + '0'.repeat(-exp - 1) + ds
    if n <= exp + 1:
        return sign + ds + '0'.repeat(exp + 1 - n)
    return sign + ds[0..exp + 1] + '.' + ds[exp + 1..]

-fn pad(n int, width int) -> str:
    var s str = str(n)
    while s.len() < width:
        s = '0' + s
    return s

-- The decimal text of an unsigned 64-bit value that an `int` holds in two's complement.
-fn u64_text(v int) -> str:
    if v >= 0:
        return str(v)
    var hi int = (v >> 32) && 0xffffffff
    var lo int = v && 0xffffffff
    var digits str = ''
    while hi > 0 or lo > 0:
        rem := hi % 10
        hi = hi / 10
        cur := rem << 32 || lo
        lo = cur / 10
        digits = str(cur % 10) + digits
    return digits

-- The type of an argument in `COM_STMT_EXECUTE`.
-fn param_type(p Param) -> byte:
    switch p:
        case .null:
            return 0x06
        case .bool:
            return 0x01
        case .int:
            return 0x08
        case .float:
            return 0x05
        case .str:
            return 0xfe
        case .bytes:
            return 0xfc

-fn add_param(out &&[]byte, p Param):
    switch p:
        case .null:
            pass
        case .bool |b|:
            out.append(if (b) 1 else 0)
        case .int |i|:
            binary.append(out, i, .little)
        case .float |f|:
            binary.append(out, f, .little)
        case .str |s|:
            add_lenenc(out, s.len())
            out.* += s.to_bytes()
        case .bytes |b|:
            add_lenenc(out, b.len())
            out.* += b

-- An ERR packet: 0xff, the error number, `#` and the SQLSTATE, and the message.
-fn parse_err(p [&const]byte) -> ServerError:
    if p.len() < 3:
        return ServerError{message: 'The server sent an error without a number.'}
    number := int(p[1]) || int(p[2]) << 8
    if p.len() >= 9 and p[3] == '#':
        return ServerError{number: number, code: str(p[4..9]), message: str(p[9..])}
    return ServerError{number: number, message: str(p[3..])}

-- Whether `s` holds a 0 byte, which would end a C string of the protocol early.
-fn has_nul(s str) -> bool:
    return s.index(byte(0)) != none

-fn add_cstr(out &&[]byte, s str):
    out.* += s.to_bytes()
    out.append(0)

-- The text up to the next 0 byte from `at`.
-fn cstr(body [&const]byte, at int) -> str:
    if at >= body.len():
        return ''
    for at..body.len() |i|:
        if body[i] == 0:
            return str(body[at..i])
    return str(body[at..])

--| How a `Pool` lends its connections.
type PoolOptions:
    --| The most connections at a time, lent and idle together.
    size         int = 10
    --| How long `get` waits for a connection when all of them are lent, before `error.Exhausted`. `none` waits as long
    --| as it takes. Only a fiber waits: on a thread without fibers nothing could give one back, so `get` fails at once.
    wait         ?time.Duration = time.seconds(5)
    --| An idle connection that waited longer than this is closed instead of lent.
    idle_timeout time.Duration = time.minutes(5)
    --| A connection older than this is closed instead of lent, so that the server can be changed under the pool.
    max_lifetime ?time.Duration = none

--| What a pool holds now, for a health check.
type PoolStats:
    --| The connections that are lent or idle.
    open int
    idle int

--| Connections to one server for the fibers of a thread, such as the handlers of `http_server.serve`. `get` lends a
--| `Conn`, which goes back to the pool when it goes out of scope. A `Pool` is a handle: copies of it, as in the
--| closures of handlers, share the connections.
--|
--| A pool that is sent to another thread, as by `spawn` or in a handler of `http_server.serve_parallel`, is a new and
--| empty pool there with the same options: each thread has its own connections.
type Pool:
    -st ^PoolState

-type PoolState:
    cfg      Config
    opts     PoolOptions
    idle     []PoolIdle = {}
    -- The connections that are lent or idle.
    open     int = 0
    closed   bool = false
    -- Why the last connection that the pool opened failed.
    last     ?ServerError = none
    waiters  Waiters = {}
    -- The fibers that were woken for a connection and did not take it yet. The others leave one for each.
    promised int = 0

-type PoolIdle:
    w  ^Wire
    -- When it came back, by the monotonic clock.
    at time.Duration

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

-- Gives a lent connection back, or closes it when it is not clean: in a transaction, in the middle of an answer, left
-- by a fiber that was cancelled, broken, or too old. It writes nothing to the socket, since it may run in a fiber that
-- is being cancelled; the server sees the end of the socket.
fn (&Conn) @deinit():
    st := self.home ?else return
    w := self.w
    clean := !w.broken and !w.busy and !w.tx.abandoned and w.tx.depth == 0 and w.status && StatusInTrans == 0 and
        (w.status && StatusAutocommit != 0) == w.login_autocommit and
        w.start == w.end and !st.closed and !too_old(st, w)
    -- A statement that failed just before stays readable from `pool.last_error()`.
    if w.last |e|:
        st.last = e
    if clean and st.idle.len() < st.opts.size:
        w.last = none
        st.idle += PoolIdle{w: w, at: time.monotonic()}
    else:
        w.broken = true
        w.sock.close()
        st.open -= 1
    wake(st)

-fn too_old(st ^PoolState, w ^Wire) -> bool:
    if st.opts.max_lifetime |life|:
        return time.monotonic() - w.born > life
    return false

-- The connections that can be lent now: the idle ones and the room for new ones.
-fn free(st ^PoolState) -> int:
    -- The idle connections that waited too long are under the newer ones.
    while st.idle.len() > 0 and time.monotonic() - st.idle[0].at > st.opts.idle_timeout:
        st.idle[0].w.sock.close()
        st.idle = st.idle[1..]
        st.open -= 1
    return st.idle.len() + st.opts.size - st.open

-- Wakes the fibers that wait, first come first, while there is a connection for each, or all when the pool closed.
-fn wake(st ^PoolState):
    while st.waiters.list.len() > 0 and (st.closed or free(st) > st.promised):
        first := st.waiters.list[0]
        st.waiters.list = st.waiters.list[1..]
        st.promised += 1
        first.wake.complete()

-- The place of a fiber in the queue of a pool. However `get` ends, also when the fiber is cancelled, the fiber leaves
-- the queue, and a connection that was left for it goes to the next one.
-type Turn:
    with NoCopy
    st      ^PoolState
    id      int
    settled bool = false

fn (&Turn) @deinit():
    if self.settled:
        return
    st := self.st
    list := st.waiters.list
    for list |i, w|:
        if w.id == self.id:
            st.waiters.list = list[0..i] + list[i + 1..]
            return
    st.promised -= 1
    wake(st)

-- A connection that a pool counts while it connects, and stops counting when that fails or is cancelled.
-type Slot:
    with NoCopy
    st   ^PoolState
    kept bool = false

fn (&Slot) @deinit():
    if !self.kept:
        self.st.open -= 1
        wake(self.st)

--| Returns a pool for the server of `text`, a URL of `parse_url`. It connects once at the start, so that a wrong
--| address or password shows there, and keeps that connection.
#[runs_script]
fn pool(text str) -> Error!Pool:
    return pool(parse_url(text)!, {})

--| A pool for the URL `text` with `opts`.
#[runs_script]
fn pool(text str, opts PoolOptions) -> Error!Pool:
    return pool(parse_url(text)!, opts)

--| A pool that connects with `cfg`.
#[runs_script]
fn pool(cfg Config, opts PoolOptions) -> Error!Pool:
    var why ServerError = {}
    return pool(cfg, opts, &&why)

--| A pool that connects with `cfg`. When its first connection fails, `why` tells why, as with `connect(cfg, why)`.
#[runs_script]
fn pool(cfg Config, opts PoolOptions, why &&ServerError) -> Error!Pool:
    if opts.size < 1:
        return error.InvalidArgument
    p := Pool{st: ^PoolState{cfg: cfg, opts: opts}}
    _ = p.get() !else |err|:
        why.* = p.st.last ?else ServerError{message: 'The connection failed: %{err}.'}
        return err
    return p

--| Lends a connection. When all connections are lent, it waits for one to come back, up to `PoolOptions.wait`, and
--| the fibers that wait get one in the order they came, as soon as one comes back. A fiber that holds all connections
--| and asks for one more waits for itself.
#[runs_script]
fn (&Pool) get() -> Error!Conn:
    st := self.st
    if st.closed:
        return error.Closed
    if st.waiters.list.len() == 0 and free(st) > st.promised:
        return lend(st)
    if !time._in_fiber():
        return error.Exhausted
    var end ?time.Duration = none
    if st.opts.wait |wait|:
        end = time.monotonic() + wait
    turn := Turn{st: st, id: st.waiters.next}
    st.waiters.next += 1
    first := true
    while:
        r := FutureResolver.new(void)
        me := Waiter{id: turn.id, wake: r}
        if first:
            st.waiters.list += me
        else:
            -- Woken, and the connection was gone: it waits at the front again.
            st.waiters.list = []Waiter{me} + st.waiters.list
        first = false
        if end |e|:
            time.await_timeout(r.future(), e - time.monotonic()) !else:
                return error.Exhausted
        else:
            r.future().await()
        if st.closed:
            return error.Closed
        st.promised -= 1
        turn.settled = true
        if free(st) > st.promised:
            return lend(st)
        turn.settled = false

-- The newest idle connection, which is the likeliest to be open, or a new one.
-fn lend(st ^PoolState) -> Error!Conn:
    while st.idle.pop() |idle|:
        if too_old(st, idle.w):
            st.open -= 1
            idle.w.sock.close()
            continue
        -- A failure from before this loan is not this borrower's.
        st.last = none
        return Conn{w: idle.w, home: st}
    slot := Slot{st: st}
    st.open += 1
    var why ServerError = {}
    c := connect(st.cfg, &&why) !else |err|:
        st.last = why
        return err
    slot.kept = true
    c.w.born = time.monotonic()
    c.home = st
    st.last = none
    return c

--| Why the last `get` failed to connect or to log in, or why the last statement of the `Conn` that came back last
--| failed. `none` when that `Conn` came back after a statement that went well, or `get` lent one since. A handler that
--| got `error.Server` after its `Conn` went out of scope reads the reason here, before it waits for anything.
fn (&Pool) last_error() -> ?ServerError:
    return self.st.last

--| The connections that the pool holds now.
fn (&Pool) stats() -> PoolStats:
    return {open: self.st.open, idle: self.st.idle.len()}

--| Closes the idle connections, and each lent one when it comes back. `get` is `error.Closed` after it, also for the
--| fibers that wait.
fn (&Pool) close():
    st := self.st
    st.closed = true
    idle := st.idle
    st.idle = {}
    st.open -= idle.len()
    for idle |e|:
        w := e.w
        w.*.close()
    wake(st)

--| A pool that is sent to another thread is a new, empty pool there with the same options. A connection cannot be used
--| by two threads at once.
fn (&Pool) @send(dst Thread) -> Pool:
    fresh := ^PoolState{cfg: self.st.cfg, opts: self.st.opts}
    return Pool{st: dst.send(&fresh)}
