use binary
use encoding
use hash
use meta
use net
use os
use random
use time
use tls
use url

--| A PostgreSQL client over the wire protocol (version 3.0), without libpq. `connect` opens one connection; `exec`
--| runs a statement, and `query` reads rows into a struct, a scalar or a `Row`.
--|
--| ```cy
--| use pg 'postgres'
--|
--| db := pg.connect('postgres://app@localhost/shop')!
--| _ = db.exec('INSERT INTO users(name, age) VALUES ($1, $2)', {.str('ann'), .int(31)})!
--|
--| type User:
--|     id   int
--|     name str
--|     age  ?int
--|
--| for db.query(User, 'SELECT id, name, age FROM users WHERE age > $1', {.int(20)})! |u|:
--|     print('%{u.id} %{u.name}')
--| ```
--|
--| Arguments go to the server apart from the statement, so a value never changes the SQL. The placeholders are those
--| of PostgreSQL: `$1`, `$2`, ... A failed statement is `error.Server`, and `last_error()` tells why. Over the
--| network it uses TLS when the server has it (`Config.ssl`).

--| The port of `postgres` URLs without one.
const Port = 5432

--| The most rounds of SCRAM that `connect` does for a server. A server that asks for more is refused with
--| `error.Auth`: PostgreSQL asks for 4096 unless `scram_iterations` is set higher.
const MaxScramRounds = 1000000

--| The errors of a connection besides those of `os.Error` (`ConnectionRefused`, `TimedOut`, ...).
type PgError error:
    --| The URL is not `postgres://...` or `postgresql://...`, or one of its parameters is not known.
    case InvalidUrl
    --| The server refused the login, or asked for a way to log in that this client does not have.
    case Auth
    --| The server reported an error for the statement. `last_error()` tells which.
    case Server
    --| The server sent a message that does not fit the protocol, or closed the connection.
    case Protocol
    --| `query_one` found no row.
    case NoRows
    --| A column does not convert to the type that was asked for, or a column of a struct field is missing.
    case Type
    --| The connection was closed, or broke in an earlier call.
    case Closed
    --| `Pool.get` found all connections lent, and none came back in `PoolOptions.wait`.
    case Exhausted

type Error = os.Error || PgError || tls.TlsError

--| What the server or the client said about the last error of a connection. `code` is the SQLSTATE of the server,
--| such as `23505` for a duplicate key, and `''` for an error of the client, such as a column of the wrong type.
type ServerError:
    with Display
    severity str = ''
    code     str = ''
    message  str = ''
    detail   ?str = none
    hint     ?str = none
    --| Where in the statement the error is, counting characters from 1.
    position ?int = none

--| `severity code: message`, such as `ERROR 23505: duplicate key value violates unique constraint "users_pkey"`.
fn (&ServerError) text() -> str:
    var s str = ''
    if self.severity != '':
        s += self.severity + ' '
    if self.code != '':
        s += self.code + ': '
    return s + self.message

--| How to connect. `parse_url` makes one from a URL.
type Config:
    --| A name or an address. A path that starts with `/` is the directory of a Unix socket, as with libpq.
    host     str = 'localhost'
    port     int = Port
    --| `''` takes `PGUSER`, or else `USER`, as libpq does.
    user     str = ''
    password ?str = none
    database ?str = none
    --| The name that `pg_stat_activity` shows for the connection.
    application_name ?str = none
    --| The longest time to wait for the connection and the login. `none` waits as long as the OS does.
    connect_timeout ?time.Duration = none
    --| The longest time that the server runs a statement before it cancels it with SQLSTATE `57014`. It is the
    --| setting `statement_timeout` of the server for the connection, in whole milliseconds.
    statement_timeout ?time.Duration = none
    --| The longest time to wait for the server in a statement. Past it the call is `error.TimedOut` and the
    --| connection is given up, since the server may still be sending. Use it for a network that can drop, and
    --| `statement_timeout` for a slow statement.
    read_timeout ?time.Duration = none
    --| Whether the connection uses TLS, as `sslmode` of libpq. A Unix socket never does.
    ssl SslMode = .prefer
    --| The file of the PEM roots that `verify_ca` and `verify_full` trust, such as the CA of a database service, as
    --| `sslrootcert` of libpq. `none` trusts the roots of the system. With `require` the chain is checked against
    --| them too, as libpq does.
    ssl_root_cert ?str = none

--| Whether a connection over the network uses TLS.
type SslMode enum:
    --| Never.
    case disable
    --| TLS when the server has it, without checking its certificate. The default, as with libpq.
    case prefer
    --| TLS, without checking the certificate: private from onlookers, not from a server in the middle.
    case require
    --| TLS with a certificate that a trusted root signed, for any host name.
    case verify_ca
    --| TLS with a certificate that a trusted root signed for the host name of `Config.host`. Use it over a network
    --| you do not control.
    case verify_full

--| An argument of a statement. A `str` goes as text, which the server converts to the type of the column, such as a
--| date or a `numeric`.
type Param enum:
    case null
    case bool  bool
    case int   int
    case float float
    case str   str
    case bytes []byte

--| One row of a `query(Row, ...)`, with the names of the columns. A value is `none` for SQL NULL and otherwise the text
--| that PostgreSQL gives for it.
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
    -params  Map[str, str]
    -pid     int = 0
    -secret  int = 0
    -status  byte = 'I'
    -broken  bool = false
    -- The monotonic time by which the login must end, while it goes on.
    -deadline ?time.Duration = none
    -last    ?ServerError = none
    -host    str = ''
    -port    int = 0
    -- A statement was sent and its `ReadyForQuery` has not come yet. A fiber that was cancelled in a statement leaves
    -- it set, and the next call gives the connection up: the rest of the old answer is still on the way.
    -busy    bool = false
    -- The `transaction` calls that are open. It is a reference so that the guard of a cancelled fiber can mark it.
    -tx      ^TxState = ^TxState{}
    -- The TLS session after `start_tls`, and the buffer of the records that come.
    -tls     ?^tls.Session = none
    -raw     []byte = {}
    -- The server said `S` and the handshake began, so a failure of `prefer` may try again without TLS.
    -tls_tried bool = false
    -- How `cancel` reaches the server: with TLS and the same check when the connection has TLS.
    -cancel_ssl  SslMode = .disable
    -cancel_root ?str = none
    -- When a pool opened it, by the monotonic clock.
    -born    time.Duration = time.millis(0)

-- A wire is not sent: a pool that is sent is a new, empty one (`Pool.@send`). This is for the type to be sendable.
fn (&Wire) @send(dst Thread) -> Wire:
    return Wire{sock: dst.send(&self.sock), buf: {}, params: {}, broken: true}

--| A connection to a PostgreSQL server, from `connect` or lent by a `Pool`. One connection runs one statement at a
--| time. `close` tells the server and closes it. One from `connect` that goes out of scope only closes its socket,
--| which the server takes as a lost client; a lent one goes back to its pool, or is closed when it is not clean.
type Conn:
    with NoCopy
    -w    ^Wire
    -home ?^PoolState = none

--| Closes the connection, telling the server first.
fn (&&Conn) close():
    self.w.*.close()

--| The error of the last call that failed with `error.Server`, `error.Type`, `error.Protocol` or `error.InvalidArgument`.
fn (&Conn) last_error() -> ?ServerError:
    return self.w.*.last_error()

--| A parameter that the server reported, such as `server_version`, `TimeZone` or `client_encoding`.
fn (&Conn) parameter(name str) -> ?str:
    return self.w.*.parameter(name)

--| Whether a transaction is open: `'I'` for none, `'T'` in one and `'E'` in one that failed.
fn (&Conn) transaction_status() -> byte:
    return self.w.*.transaction_status()

--| Runs `sql` and returns the number of rows it changed, as the command tag of the server says (0 for a statement
--| without a count). Without arguments, `sql` may hold several statements separated by `;`.
fn (&&Conn) exec(sql str) -> Error!int:
    return self.w.*.exec(sql)

--| Runs `sql` with `args` for `$1`, `$2`, ... and returns the number of rows it changed.
fn (&&Conn) exec(sql str, args [&const]Param) -> Error!int:
    return self.w.*.exec(sql, args)

--| Runs `sql` with `args` and reads the rows into values of `T`: a struct whose fields have the names of the columns,
--| a type of one column (`int`, `float`, `bool`, `str`, `[]byte` or an option of one), or `Row`. A field or a value of
--| an option type takes SQL NULL as `none`.
fn (&&Conn) query(%T type, sql str, args [&const]Param) -> Error![]T:
    return self.w.*.query(T, sql, args)

--| Runs `sql` without arguments and reads the rows into values of `T`.
fn (&&Conn) query(%T type, sql str) -> Error![]T:
    return self.w.*.query(T, sql)

--| Like `query`, for the first row. It is `error.NoRows` when there is none.
fn (&&Conn) query_one(%T type, sql str, args [&const]Param) -> Error!T:
    return self.w.*.query_one(T, sql, args)

--| Like `query`, for the first row of a statement without arguments.
fn (&&Conn) query_one(%T type, sql str) -> Error!T:
    return self.w.*.query_one(T, sql)

--| Reads a URL such as `postgres://user:password@host:5432/database?application_name=x` into a `Config`. The user,
--| the password and the database may be percent-encoded. `host=/tmp` in the query is the directory of a Unix socket.
--| `sslmode` (`disable`, `allow`, `prefer`, `require`, `verify-ca`, `verify-full`) and `sslrootcert` set `Config.ssl`
--| and `Config.ssl_root_cert`; `allow` is `prefer`. `sslrootcert=system` makes the mode `verify-full`, and with a mode
--| that does not check the certificate it is `error.InvalidUrl`.
--| A list of hosts (`h1,h2`) is `error.InvalidUrl` too.
fn parse_url(text str) -> Error!Config:
    u := url.parse(text) !else return error.InvalidUrl
    if u.scheme != 'postgres' and u.scheme != 'postgresql':
        return error.InvalidUrl
    var cfg Config = {}
    mode_given := false
    system_roots := false
    if u.host |h|:
        if h.index(',') != none:
            -- More hosts to try in turn, as libpq takes them, are not supported.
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
                case 'host':
                    if e.value != '':
                        cfg.host = e.value
                case 'port':
                    if e.value != '':
                        cfg.port = int.parse(e.value) !else return error.InvalidUrl
                case 'user':
                    cfg.user = e.value
                case 'password':
                    cfg.password = e.value
                case 'dbname':
                    cfg.database = e.value
                case 'application_name':
                    cfg.application_name = e.value
                case 'connect_timeout':
                    secs := int.parse(e.value) !else return error.InvalidUrl
                    if secs > 0:
                        cfg.connect_timeout = time.seconds(secs)
                case 'sslmode':
                    mode_given = true
                    switch e.value:
                        case 'disable':
                            cfg.ssl = .disable
                        -- `allow` tries without TLS first in libpq; TLS when the server has it is no less safe.
                        case 'allow', 'prefer':
                            cfg.ssl = .prefer
                        case 'require':
                            cfg.ssl = .require
                        case 'verify-ca':
                            cfg.ssl = .verify_ca
                        case 'verify-full':
                            cfg.ssl = .verify_full
                        else:
                            return error.InvalidUrl
                case 'sslrootcert':
                    -- `system` names the roots of the system in libpq 16.
                    system_roots = e.value == 'system'
                    cfg.ssl_root_cert = if (system_roots) none else e.value
                else:
                    return error.InvalidUrl
    if cfg.port < 1 or cfg.port > 65535:
        return error.InvalidUrl
    -- Asking for the system's roots asks for a checked server, as in libpq 16: `verify-full` unless another mode that
    -- checks was named, and a mode that does not check is a mistake.
    if system_roots:
        if !mode_given:
            cfg.ssl = .verify_full
        else cfg.ssl != .verify_full and cfg.ssl != .verify_ca:
            return error.InvalidUrl
    return cfg

--| Connects to the URL of `parse_url` and logs in.
fn connect(text str) -> Error!Conn:
    var why ServerError = {}
    return connect(parse_url(text)!, &&why)

--| Connects to the URL of `parse_url`. When the login fails, `why` tells why, as `last_error()` does for a statement.
fn connect(text str, why &&ServerError) -> Error!Conn:
    return connect(parse_url(text)!, why)

--| Connects with `cfg` and logs in. It logs in with the password in clear text, MD5 or SCRAM-SHA-256, as the server
--| asks.
fn connect(cfg Config) -> Error!Conn:
    var why ServerError = {}
    return connect(cfg, &&why)

--| Connects with `cfg`. When the login fails, `why` tells why: the error of the server, such as `28P01` for a wrong
--| password or `3D000` for a database that does not exist, or a message of the client.
fn connect(cfg Config, why &&ServerError) -> Error!Conn:
    var user str = cfg.user
    if user == '':
        user = os.get_env('PGUSER') ?else os.get_env('USER') ?else ''
    if has_nul(user) or has_nul(cfg.database ?else '') or has_nul(cfg.application_name ?else '') or
        has_nul(cfg.password ?else ''):
        why.* = ServerError{message: 'The user, the database, the application name or the password holds a 0 byte.'}
        return error.InvalidArgument
    if cfg.statement_timeout |st|:
        if st < time.millis(0) or st.millis() > 0x7fffffff:
            why.* = ServerError{message: 'The `statement_timeout` is %{st}, out of 0 to 24 days.'}
            return error.InvalidArgument
    sock := if (cfg.host.starts_with('/')) net.connect_unix('%{cfg.host}/.s.PGSQL.%{cfg.port}', {timeout: cfg.connect_timeout}) !else |err|:
            why.* = ServerError{message: 'The connection failed: %{err}.'}
            return err
        else net.connect(cfg.host, cfg.port, {timeout: cfg.connect_timeout}) !else |err|:
            why.* = ServerError{message: 'The connection failed: %{err}.'}
            return err
    c := Wire{sock: move sock, buf: []byte(16 * 1024, 0), params: {}}
    if cfg.connect_timeout |t|:
        c.deadline = time.monotonic() + t
    if cfg.ssl != .disable and !cfg.host.starts_with('/'):
        c.start_tls(&cfg) !else |err|:
            -- As libpq, `prefer` connects again without TLS when the handshake fails. A server in the middle could
            -- as well answer `N`, so this weakens nothing that `prefer` kept.
            if cfg.ssl == .prefer and c.tls_tried and err != error.TimedOut:
                tls_why := c.last ?else ServerError{message: 'The TLS of the connection failed: %{err}.'}
                c.close()
                var plain Config = cfg
                plain.ssl = .disable
                -- The second try has what is left of `connect_timeout`.
                if c.deadline |d|:
                    left := d - time.monotonic()
                    if left <= time.millis(0):
                        why.* = tls_why
                        return error.TimedOut
                    plain.connect_timeout = left
                return connect(plain, why) !else |err2|:
                    why.message = '%{tls_why.message} Without TLS: %{why.message}'
                    return err2
            why.* = c.last ?else ServerError{message: 'The TLS of the connection failed: %{err}.'}
            return err
    var login Config = cfg
    login.user = user
    c.startup(&login) !else |err|:
        why.* = c.last ?else ServerError{message: 'The connection failed: %{err}.'}
        return err
    c.deadline = none
    c.host = cfg.host
    c.port = cfg.port
    if c.tls != none:
        -- The server took TLS, so the cancel asks for it too: `prefer` becomes `require`, which checks nothing
        -- without roots, as `prefer` did.
        c.cancel_ssl = if (cfg.ssl == .prefer) .require else cfg.ssl
        c.cancel_root = if (cfg.ssl == .prefer) none else cfg.ssl_root_cert
    c.sock.set_timeout(cfg.read_timeout)!
    return Conn{w: ^(move c)}

-fn (&&Wire) close():
    if !self.broken:
        _ = self.send([]byte{'X', 0, 0, 0, 4})
    if !self.broken:
        if self.tls |session|:
            -- close_notify, so that the server sees the end of the session and not a cut.
            out := session.*.close() !else []byte{}
            if out.len() > 0:
                _ = self.sock.write(out)
    self.broken = true
    self.sock.close()

-fn (&Wire) last_error() -> ?ServerError:
    return self.last

-fn (&Wire) parameter(name str) -> ?str:
    return self.params.get(name)

-fn (&Wire) transaction_status() -> byte:
    return self.status

-fn (&&Wire) exec(sql str) -> Error!int:
    self.check_open()!
    self.last = none
    self.check_sql(sql)!
    self.busy = true
    msg := []byte{'Q', 0, 0, 0, 0}
    msg += sql.to_bytes()
    msg.append(0)
    set_len(&&msg)
    self.send(msg)!
    var count int = 0
    var failed bool = false
    while:
        m := self.read_message()!
        kind := m.kind
        body := m.body
        switch kind:
            case 'C':
                count = tag_count(cstr(body, 0))
            case 'E':
                self.last = parse_error(body)
                failed = true
            case 'Z':
                if body.len() < 1:
                    return self.protocol_error(kind)
                self.status = body[0]
                self.busy = false
                break
            case 'T', 'D', 'I':
                pass
            else:
                self.other_message(kind, body)!
    if failed:
        return error.Server
    return count

-fn (&&Wire) exec(sql str, args [&const]Param) -> Error!int:
    res := self.run(sql, args)!
    return res.count

-fn (&&Wire) query(%T type, sql str, args [&const]Param) -> Error![]T:
    res := self.run(sql, args)!
    var out []T = {}
    #if T == Row:
        for res.rows |vals|:
            out.append(Row{columns: res.names, values: vals})
    #else T == str or T == []byte:
        self.decode_column(T, &res, &&out)!
    #else:
        #switch type.info(T):
            #case .struct:
                cols := self.field_columns(T, &res)!
                for res.rows |vals|:
                    out.append(self.decode_struct(T, &res, &cols, &vals)!)
            #else:
                self.decode_column(T, &res, &&out)!
    return out

-fn (&&Wire) decode_column(%T type, res &Result, out &&[]T) -> Error!void:
    if res.names.len() != 1:
        return self.type_error('Expected 1 column for `%{type.name(T)}`, found %{res.names.len()}.')
    for res.rows |vals|:
        out.append(self.decode(T, res, 0, vals[0])!)

--| The key that cancels the statements of this connection.
fn (&Conn) cancel_key() -> CancelKey:
    return self.w.*.cancel_key()

--| Runs `f` in a transaction: `BEGIN`, then `f`, then `COMMIT`. When `f` returns an error, the transaction is rolled
--| back and the error is returned. A `transaction` inside `f` is a savepoint, which rolls back only its own part. A
--| statement that failed in `f` aborts the transaction even when `f` handled its error: then `COMMIT` cannot happen,
--| and the result is `error.Server` with SQLSTATE `25P02`.
--|
--| ```cy
--| id := db.transaction(fn(tx &&pg.Conn) -> !int:
--|     id := tx.query_one(int, 'INSERT INTO orders(total) VALUES ($1) RETURNING id', {.int(30)})!
--|     _ = tx.exec('UPDATE stock SET n = n - 1 WHERE item = $1', {.int(7)})!
--|     return id)!
--| ```
fn (&&Conn) transaction(f &OpaqueFunc[fn(&&Conn) -> !%R]) -> !R:
    self.w.*.check_open()!
    if self.w.status == 'E':
        self.w.last = ServerError{severity: 'ERROR', code: '25P02',
            message: 'The transaction of the connection has failed: roll it back before a new one.'}
        return error.Server
    -- Inside another `transaction`, or a transaction that `exec('BEGIN')` opened, this one is a savepoint.
    nested := self.w.tx.depth > 0 or self.w.status == 'T'
    name := 'cyber_%{self.w.tx.depth}'
    _ = self.w.*.exec(if (nested) 'SAVEPOINT ' + name else 'BEGIN')!
    self.w.tx.depth += 1
    guard := TxGuard{st: self.w.tx}
    res := f(self) !else |err|:
        guard.done = true
        self.w.tx.depth -= 1
        self.w.*.roll_back(nested, name)
        return err
    guard.done = true
    self.w.tx.depth -= 1
    if self.w.status == 'I':
        self.w.last = ServerError{severity: 'ERROR', code: '25000',
            message: 'The function of `transaction` ended the transaction itself with `COMMIT` or `ROLLBACK`.'}
        return error.Server
    if self.w.status == 'E':
        self.w.*.roll_back(nested, name)
        self.w.last = ServerError{severity: 'ERROR', code: '25P02',
            message: 'A statement in the transaction failed, so it was rolled back instead of committed.'}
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
-- the function to the caller; a connection that broke cannot roll back and is given up anyway.
-fn (&&Wire) roll_back(nested bool, name str):
    if self.broken:
        return
    last := self.last
    sql := if (nested) 'ROLLBACK TO SAVEPOINT %{name}; RELEASE SAVEPOINT %{name}' else 'ROLLBACK'
    _ = self.exec(sql) !else |err|:
        self.last = last
        return
    self.last = last

--| What `cancel` needs to stop the statement that a connection runs. It is a plain value, so another fiber or a
--| thread can keep it while the connection waits.
type CancelKey:
    host   str
    port   int
    -pid    int
    -secret int
    -ssl    SslMode = .disable
    -ssl_root_cert ?str = none

-fn (&Wire) cancel_key() -> CancelKey:
    return CancelKey{host: self.host, port: self.port, pid: self.pid, secret: self.secret, ssl: self.cancel_ssl,
        ssl_root_cert: self.cancel_root}

--| Asks the server to cancel the statement that the connection of `key` runs, over a new connection. The statement
--| then fails with `error.Server` and SQLSTATE `57014`. The server gives no answer, so a statement that already ended
--| is not an error, and the cancel can come too late. The new connection has TLS, checked the same way, when the
--| connection of `key` has TLS.
fn cancel(key CancelKey) -> Error!void:
    cancel(key, none)!

--| `cancel` that waits at most `timeout` in all: for the new connection, its TLS and the end from the server.
fn cancel(key CancelKey, timeout ?time.Duration) -> Error!void:
    var deadline ?time.Duration = none
    if timeout |t|:
        deadline = time.monotonic() + t
    sock := if (key.host.starts_with('/')) net.connect_unix('%{key.host}/.s.PGSQL.%{key.port}', {timeout: timeout})!
        else net.connect(key.host, key.port, {timeout: timeout})!
    sock.set_timeout(timeout)!
    c := Wire{sock: move sock, buf: []byte(1024, 0), params: {}, deadline: deadline}
    -- The key goes as the connection went: over TLS, checked the same way, when the connection had TLS. Anyone who
    -- reads the key could cancel its statements.
    if key.ssl != .disable:
        cfg := Config{host: key.host, port: key.port, ssl: key.ssl, ssl_root_cert: key.ssl_root_cert}
        c.start_tls(&cfg) !else |err|:
            c.sock.close()
            return err
    var out []byte = {}
    binary.append(&&out, i32(16), .big)
    binary.append(&&out, i32(80877102), .big)
    binary.append(&&out, i32(key.pid), .big)
    binary.append(&&out, i32(key.secret), .big)
    c.send(out)!
    if c.tls |session|:
        end := session.*.close() !else []byte{}
        if end.len() > 0:
            _ = c.sock.write(end)
    -- As libpq, it waits for the server to close, so that the cancel cannot hit a later statement. Closing with bytes
    -- unread, such as a session ticket of TLS 1.3, would also cut the connection before the server read the key.
    raw := []byte(1024, 0)
    while:
        _ = read_sock(&c.sock, c.deadline, raw) !else break
    c.sock.close()

-fn (&&Wire) query(%T type, sql str) -> Error![]T:
    return self.query(T, sql, {})

-fn (&&Wire) query_one(%T type, sql str, args [&const]Param) -> Error!T:
    rows := self.query(T, sql, args)!
    if rows.len() == 0:
        return error.NoRows
    return rows[0]

-fn (&&Wire) query_one(%T type, sql str) -> Error!T:
    return self.query_one(T, sql, {})

-- What a statement of the extended protocol gave back.
-type Result:
    names []str
    oids  []int
    rows  [][]?str
    count int = 0

-fn (&&Wire) run(sql str, args [&const]Param) -> Error!Result:
    self.check_open()!
    self.last = none
    self.check_sql(sql)!
    self.busy = true
    var out []byte = {}
    -- Parse: an unnamed statement, the types of the parameters left to the server.
    p_at := begin_msg(&&out, 'P')
    out.append(0)
    out += sql.to_bytes()
    out.append(0)
    binary.append(&&out, i16(0), .big)
    end_msg(&&out, p_at)
    -- Bind: all parameters and results as text.
    b_at := begin_msg(&&out, 'B')
    out.append(0)
    out.append(0)
    binary.append(&&out, i16(0), .big)
    if args.len() > 0xffff:
        panic('A statement takes at most 65535 arguments, found %{args.len()}.')
    binary.append(&&out, r16(args.len()), .big)
    for args |a|:
        if param_text(a) |text|:
            binary.append(&&out, i32(text.len()), .big)
            out += text
        else:
            binary.append(&&out, i32(-1), .big)
    binary.append(&&out, i16(0), .big)
    end_msg(&&out, b_at)
    -- Describe the portal, execute it to the end, and sync.
    d_at := begin_msg(&&out, 'D')
    out.append('P')
    out.append(0)
    end_msg(&&out, d_at)
    e_at := begin_msg(&&out, 'E')
    out.append(0)
    binary.append(&&out, i32(0), .big)
    end_msg(&&out, e_at)
    out += []byte{'S', 0, 0, 0, 4}
    self.send(out)!

    var res Result = {names: {}, oids: {}, rows: {}}
    var failed bool = false
    while:
        m := self.read_message()!
        kind := m.kind
        body := m.body
        switch kind:
            case 'T':
                r := binary.Reader(body)
                n := int(r.read(i16, .big) !else return self.protocol_error(kind))
                for 0..n:
                    name := r.take_until(0) !else return self.protocol_error(kind)
                    r.skip(6) !else return self.protocol_error(kind)
                    oid := r.read(i32, .big) !else return self.protocol_error(kind)
                    r.skip(8) !else return self.protocol_error(kind)
                    res.names.append(str(name))
                    res.oids.append(int(oid))
            case 'D':
                r := binary.Reader(body)
                n := int(r.read(i16, .big) !else return self.protocol_error(kind))
                if n != res.names.len():
                    return self.protocol_error(kind)
                var vals []?str = {}
                for 0..n:
                    len := int(r.read(i32, .big) !else return self.protocol_error(kind))
                    if len < 0:
                        vals.append(none)
                    else:
                        vals.append(str(r.take(len) !else return self.protocol_error(kind)))
                res.rows.append(vals)
            case 'C':
                res.count = tag_count(cstr(body, 0))
            case 'E':
                self.last = parse_error(body)
                failed = true
            case 'Z':
                if body.len() < 1:
                    return self.protocol_error(kind)
                self.status = body[0]
                self.busy = false
                break
            case '1', '2', 'n', 'I', 's':
                pass
            else:
                self.other_message(kind, body)!
    if failed:
        return error.Server
    return res

-- A message that can come in any statement: a parameter that changed, a notice, a notification, or the messages of a
-- `COPY`, which is not supported. A `COPY ... FROM STDIN` is ended with CopyFail, so the server reports an error and
-- the connection goes on; the data of a `COPY ... TO STDOUT` is dropped.
-fn (&&Wire) other_message(kind byte, body []byte) -> Error!void:
    switch kind:
        case 'S':
            name := cstr(body, 0)
            if name.len() < body.len():
                self.params[name] = cstr(body, name.len() + 1)
        case 'N', 'A', 'H', 'W', 'd', 'c':
            pass
        case 'G':
            var msg []byte = {}
            at := begin_msg(&&msg, 'f')
            add_cstr(&&msg, 'COPY is not supported by the Cyber postgres module.')
            end_msg(&&msg, at)
            self.send(msg)!
        else:
            return self.protocol_error(kind)

-- The startup message and the login.
-fn (&&Wire) startup(cfg &Config) -> Error!void:
    var out []byte = {0, 0, 0, 0}
    binary.append(&&out, i32(196608), .big)
    add_cstr(&&out, 'user')
    add_cstr(&&out, cfg.user)
    if cfg.database |db|:
        add_cstr(&&out, 'database')
        add_cstr(&&out, db)
    if cfg.application_name |name|:
        add_cstr(&&out, 'application_name')
        add_cstr(&&out, name)
    if cfg.statement_timeout |st|:
        add_cstr(&&out, 'statement_timeout')
        -- 0 turns the limit off, so a time under a millisecond is one millisecond.
        ms := st.millis()
        add_cstr(&&out, str(if (ms == 0 and st > time.millis(0)) 1 else ms))
    add_cstr(&&out, 'client_encoding')
    add_cstr(&&out, 'UTF8')
    out.append(0)
    binary.write(out.span(), 0, i32(out.len()), .big)
    self.send(out)!

    var scram ?Scram = none
    var scram_done bool = false
    var auth_ok bool = false
    while:
        m := self.read_message()!
        kind := m.kind
        body := m.body
        switch kind:
            case 'R':
                if body.len() < 4 or auth_ok:
                    return self.protocol_error(kind)
                code := int(binary.read(i32, body, 0, .big))
                switch code:
                    case 0:
                        -- A server that ends SCRAM without its signature has not shown that it knows the password.
                        if scram != none and !scram_done:
                            return self.auth_error('The server ended the SCRAM login without proving that it knows the password.')
                        auth_ok = true
                    case 3:
                        if scram != none:
                            return self.auth_error('The server asked for a clear password in the middle of a SCRAM login.')
                        pw := cfg.password ?else return self.auth_error('The server asks for a password, and none was given.')
                        self.send_password(pw.to_bytes())!
                    case 5:
                        if body.len() < 8:
                            return self.protocol_error(kind)
                        if scram != none:
                            return self.auth_error('The server asked for an MD5 password in the middle of a SCRAM login.')
                        pw := cfg.password ?else return self.auth_error('The server asks for a password, and none was given.')
                        inner := hash.digest(.md5, pw + cfg.user).hex()
                        var salted []byte = inner.to_bytes()
                        salted += body[4..8]
                        self.send_password(('md5' + hash.digest(.md5, salted).hex()).to_bytes())!
                    case 10:
                        if scram != none:
                            return self.protocol_error(kind)
                        pw := cfg.password ?else return self.auth_error('The server asks for a password, and none was given.')
                        if !has_mechanism(body[4..], 'SCRAM-SHA-256'):
                            return self.auth_error('The server offers no SASL mechanism that this client has.')
                        s := Scram{password: pw, nonce: encoding.base64_encode(random.secure_bytes(18))}
                        first := s.client_first()
                        var msg []byte = {}
                        at_msg := begin_msg(&&msg, 'p')
                        add_cstr(&&msg, 'SCRAM-SHA-256')
                        binary.append(&&msg, i32(first.len()), .big)
                        msg += first.to_bytes()
                        end_msg(&&msg, at_msg)
                        self.send(msg)!
                        scram = s
                    case 11:
                        s := scram ?else return self.protocol_error(kind)
                        final := s.client_final(str(body[4..])) ?else:
                            return self.auth_error('The server sent a SCRAM message that does not fit the exchange.')
                        var msg []byte = {}
                        at_msg := begin_msg(&&msg, 'p')
                        msg += final.to_bytes()
                        end_msg(&&msg, at_msg)
                        self.send(msg)!
                        scram = s
                    case 12:
                        s := scram ?else return self.protocol_error(kind)
                        if scram_done or !s.verify_server(str(body[4..])):
                            return self.auth_error('The server did not prove that it knows the password.')
                        scram_done = true
                    else:
                        return self.auth_error('The server asks for a way to log in that this client does not have (%{code}).')
            case 'S':
                name := cstr(body, 0)
                if name.len() >= body.len():
                    return self.protocol_error(kind)
                self.params[name] = cstr(body, name.len() + 1)
            case 'K':
                if body.len() < 8:
                    return self.protocol_error(kind)
                self.pid = int(binary.read(i32, body, 0, .big))
                self.secret = int(binary.read(i32, body, 4, .big))
            case 'E':
                err := parse_error(body)
                self.last = err
                self.broken = true
                if err.code.starts_with('28'):
                    return error.Auth
                return error.Server
            case 'N':
                pass
            case 'Z':
                if !auth_ok or body.len() < 1:
                    return self.protocol_error(kind)
                self.status = body[0]
                return
            else:
                return self.protocol_error(kind)

-fn (&&Wire) send_password(pw [&const]byte) -> Error!void:
    var msg []byte = {}
    at_msg := begin_msg(&&msg, 'p')
    msg += pw
    msg.append(0)
    end_msg(&&msg, at_msg)
    self.send(msg)!

-- The statement goes as a C string, so a 0 byte would end it early.
-fn (&&Wire) check_sql(sql str) -> Error!void:
    if has_nul(sql):
        self.last = ServerError{message: 'The statement holds a 0 byte.'}
        return error.InvalidArgument

-fn (&&Wire) check_open() -> Error!void:
    if self.busy or self.tx.abandoned:
        self.broken = true
    if self.broken:
        return error.Closed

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

-- Reads what the socket has into `into`, waiting during the login only for what is left of `connect_timeout`, so
-- that a server that sends a byte at a time cannot draw it out. The end of the socket is `error.Protocol`. The caller
-- gives the connection up on an error.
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

-- Asks the server for TLS (`SSLRequest`) and makes the handshake. A server without TLS answers `N`, which is
-- enough for `prefer`.
-fn (&&Wire) start_tls(cfg &Config) -> Error!void:
    var req []byte = {}
    binary.append(&&req, i32(8), .big)
    binary.append(&&req, i32(80877103), .big)
    self.send(req)!
    self.fill(1)!
    answer := self.buf[self.start]
    self.start += 1
    -- Bytes after the answer came before the TLS, so anyone on the way could have put them there (CVE-2021-23222).
    if self.end > self.start:
        return self.protocol_error(answer)
    if answer == 'N':
        if cfg.ssl == .prefer:
            return
        self.last = ServerError{message: 'The server does not take TLS, which the `ssl` of the connection asks for.'}
        return error.Unsupported
    if answer != 'S':
        return self.protocol_error(answer)
    var opts tls.Options = {verify: .none}
    -- `require` with roots of its own checks the chain, as libpq does with a root file.
    if cfg.ssl == .verify_ca or cfg.ssl == .verify_full or (cfg.ssl == .require and cfg.ssl_root_cert != none):
        opts.verify = if (cfg.ssl == .verify_full) .full else .ca
        if cfg.ssl_root_cert |path|:
            pem := os.read_file_bytes(path) !else |err|:
                self.last = ServerError{message: 'The roots of `ssl_root_cert` (%{path}) do not read: %{err}.'}
                return err
            opts.roots = str(pem)
    session := ^(tls.client(cfg.host, opts) !else |err|:
        self.last = ServerError{message: 'The roots of `ssl_root_cert` do not load.'}
        return err)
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

-- A message of the server.
-type Msg:
    kind byte
    body []byte

-- Reads one message: its kind and its body.
-fn (&&Wire) read_message() -> Error!Msg:
    self.fill(5)!
    kind := self.buf[self.start]
    len := int(binary.read(i32, self.buf, self.start + 1, .big))
    if len < 4 or len > 1 << 30:
        self.broken = true
        return error.Protocol
    self.start += 5
    self.fill(len - 4)!
    body := self.buf[self.start..self.start + len - 4]
    self.start += len - 4
    return Msg{kind: kind, body: body}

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

-fn (&&Wire) protocol_error(kind byte) -> Error:
    self.broken = true
    self.last = ServerError{message: 'The server sent a message of kind `%{str([]byte{kind})}` out of turn.'}
    return error.Protocol

-fn (&&Wire) auth_error(msg str) -> Error:
    self.broken = true
    self.last = ServerError{message: msg}
    return error.Auth

-fn (&&Wire) type_error(msg str) -> Error:
    self.last = ServerError{message: msg}
    return error.Type

-- The column of each field of `T`.
-fn (&&Wire) field_columns(%T type, res &Result) -> Error![]int:
    var cols []int = {}
    #switch type.info(T):
        #case .struct |info|:
            #for 0..info.fields.len() |i|:
                begin:
                    #field := info.fields[i]
                    var at int = -1
                    for 0..res.names.len() |j|:
                        if res.names[j] == #{field.name}:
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
                return self.type_error('Column `%{res.names[col]}` is NULL, which `%{type.name(T)}` cannot hold: use `?%{type.name(T)}`.')
            return self.decode_text(T, res, col, t)

-fn (&&Wire) decode_text(%T type, res &Result, col int, t str) -> Error!T:
    #if T == str:
        return t
    #else T == bool:
        if t == 't':
            return true
        if t == 'f':
            return false
        return self.type_error('Column `%{res.names[col]}` is `%{t}`, not a `bool`.')
    #else T == int:
        return int.parse(t) !else:
            return self.type_error('Column `%{res.names[col]}` is `%{t}`, not an `int`.')
    #else T == float:
        return parse_float(t) ?else:
            return self.type_error('Column `%{res.names[col]}` is `%{t}`, not a `float`.')
    #else T == []byte:
        if !t.starts_with('\\x'):
            return self.type_error('Column `%{res.names[col]}` is not `bytea` in hex.')
        return encoding.hex_decode(t[2..]) !else:
            return self.type_error('Column `%{res.names[col]}` is not `bytea` in hex.')
    #else:
        meta.error('`postgres` cannot read a column into `' + type.name(T) + '`.')

-- A SCRAM-SHA-256 exchange (RFC 5802, RFC 7677) without channel binding. The user name is empty: PostgreSQL takes
-- the one of the startup message.
-type Scram:
    password    str
    nonce       str
    first_bare  str = ''
    auth        str = ''
    server_key  []byte = {}

-fn (&&Scram) client_first() -> str:
    self.first_bare = 'n=,r=' + self.nonce
    return 'n,,' + self.first_bare

-- The client's final message for the server's first, or `none` when that does not fit.
-fn (&&Scram) client_final(server_first str) -> ?str:
    var nonce str = ''
    var salt str = ''
    var iters int = 0
    for server_first.split(',') |part|:
        if part.starts_with('r='):
            nonce = part[2..]
        else part.starts_with('s='):
            salt = part[2..]
        else part.starts_with('i='):
            iters = int.parse(part[2..]) !else return none
            -- A server could ask for so many rounds that the login never ends. PostgreSQL uses 4096.
            if iters > MaxScramRounds:
                return none
    if !nonce.starts_with(self.nonce) or nonce.len() == self.nonce.len() or salt == '' or iters < 1:
        return none
    salt_bytes := encoding.base64_decode(salt) !else return none
    salted := hash.pbkdf2(.sha256, self.password, salt_bytes, iters, 32)
    client_key := hash.hmac(.sha256, salted.bytes, 'Client Key')
    stored_key := hash.digest(.sha256, client_key.bytes)
    without_proof := 'c=biws,r=' + nonce
    self.auth = self.first_bare + ',' + server_first + ',' + without_proof
    sig := hash.hmac(.sha256, stored_key.bytes, self.auth)
    proof := []byte(32, 0)
    for 0..32 |i|:
        proof[i] = client_key.bytes[i] ~ sig.bytes[i]
    self.server_key = hash.hmac(.sha256, salted.bytes, 'Server Key').bytes
    return without_proof + ',p=' + encoding.base64_encode(proof)

-fn (&Scram) verify_server(server_final str) -> bool:
    if !server_final.starts_with('v=') or self.auth == '':
        return false
    want := hash.hmac(.sha256, self.server_key, self.auth)
    got := encoding.base64_decode(server_final[2..].trim()) !else return false
    return hash.equal(want.bytes, got)

-fn has_mechanism(list [&const]byte, name str) -> bool:
    var start int = 0
    for 0..list.len() |i|:
        if list[i] == 0:
            if i == start:
                return false
            if str(list[start..i]) == name:
                return true
            start = i + 1
    return false

-- Starts a message of `kind` with room for its length, and returns where it starts for `end_msg`.
-fn begin_msg(out &&[]byte, kind byte) -> int:
    at := out.len()
    out.append(kind)
    binary.append(out, i32(0), .big)
    return at

-- Writes the length of the message that starts at `at`.
-fn end_msg(out &&[]byte, at int):
    binary.write(out.span(), at + 1, i32(out.len() - at - 1), .big)

-- Writes the length of a message that starts at 0 with its kind.
-fn set_len(msg &&[]byte):
    binary.write(msg.span(), 1, i32(msg.len() - 1), .big)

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

-- The count at the end of a command tag such as `INSERT 0 3` or `UPDATE 2`, 0 for a tag without one.
-fn tag_count(tag str) -> int:
    sp := tag.index_rune(' ') ?else return 0
    var last int = sp
    for sp..tag.len() |i|:
        if tag[i] == ' ':
            last = i
    return int.parse(tag[last + 1..]) !else 0

-fn parse_error(body [&const]byte) -> ServerError:
    var e ServerError = {}
    var at int = 0
    while at < body.len() and body[at] != 0:
        code := body[at]
        value := cstr(body, at + 1)
        at += value.len() + 2
        switch code:
            case 'V':
                e.severity = value
            case 'S':
                if e.severity == '':
                    e.severity = value
            case 'C':
                e.code = value
            case 'M':
                e.message = value
            case 'D':
                e.detail = value
            case 'H':
                e.hint = value
            case 'P':
                e.position = int.parse(value) !else none
            else:
                pass
    return e

-- The text of an argument, or `none` for NULL.
-fn param_text(p Param) -> ?[]byte:
    switch p:
        case .null:
            return none
        case .bool |b|:
            return (if (b) 't' else 'f').to_bytes()
        case .int |i|:
            return str(i).to_bytes()
        case .float |f|:
            if f != f:
                return 'NaN'.to_bytes()
            if f == 1.0 / 0.0:
                return 'Infinity'.to_bytes()
            if f == -1.0 / 0.0:
                return '-Infinity'.to_bytes()
            return f.fmt().to_bytes()
        case .str |s|:
            return s.to_bytes()
        case .bytes |b|:
            return ('\\x' + encoding.hex_encode(b)).to_bytes()

-fn parse_float(t str) -> ?float:
    switch t:
        case 'NaN':
            return 0.0 / 0.0
        case 'Infinity':
            return 1.0 / 0.0
        case '-Infinity':
            return -1.0 / 0.0
        else:
            return float.parse(t) !else none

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
                meta.error('`postgres` cannot read a column into `' + type.name(T) + '`.')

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
    clean := !w.broken and !w.busy and !w.tx.abandoned and w.tx.depth == 0 and w.status == 'I' and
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
