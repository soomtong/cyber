use binary
use encoding
use hash
use meta
use net
use os
use random
use time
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
--| of PostgreSQL: `$1`, `$2`, ... A failed statement is `error.Server`, and `last_error()` tells why. There is no TLS
--| yet: use it over a Unix socket or a network that you trust.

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
    --| `query_one` or `query_value` found no row.
    case NoRows
    --| A column does not convert to the type that was asked for, or a column of a struct field is missing.
    case Type
    --| The connection was closed, or broke in an earlier call.
    case Closed

type Error = os.Error || PgError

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

--| A connection. `close` tells the server and closes it; one that goes out of scope only closes its socket, which
--| the server takes as a lost client. One connection runs one statement at a time.
type Conn:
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

--| Reads a URL such as `postgres://user:password@host:5432/database?application_name=x` into a `Config`. The user,
--| the password and the database may be percent-encoded. `host=/tmp` in the query is the directory of a Unix socket.
--| `sslmode=disable`, `allow` and `prefer` are accepted; other modes are `error.InvalidUrl`, since there is no TLS yet.
--| A list of hosts (`h1,h2`) is `error.InvalidUrl` too.
fn parse_url(text str) -> Error!Config:
    u := url.parse(text) !else return error.InvalidUrl
    if u.scheme != 'postgres' and u.scheme != 'postgresql':
        return error.InvalidUrl
    var cfg Config = {}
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
                    if e.value != 'disable' and e.value != 'prefer' and e.value != 'allow':
                        return error.InvalidUrl
                else:
                    return error.InvalidUrl
    if cfg.port < 1 or cfg.port > 65535:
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
    c := Conn{sock: move sock, buf: []byte(16 * 1024, 0), params: {}}
    if cfg.connect_timeout |t|:
        c.deadline = time.monotonic() + t
    var login Config = cfg
    login.user = user
    c.startup(&login) !else |err|:
        why.* = c.last ?else ServerError{message: 'The connection failed: %{err}.'}
        return err
    c.deadline = none
    c.host = cfg.host
    c.port = cfg.port
    c.sock.set_timeout(cfg.read_timeout)!
    return move c

--| Closes the connection, telling the server first.
fn (&&Conn) close():
    if !self.broken:
        _ = self.sock.write([]byte{'X', 0, 0, 0, 4})
    self.broken = true
    self.sock.close()

--| The error of the last call that failed with `error.Server`, `error.Type`, `error.Protocol` or `error.InvalidArgument`.
fn (&Conn) last_error() -> ?ServerError:
    return self.last

--| A parameter that the server reported, such as `server_version`, `TimeZone` or `client_encoding`.
fn (&Conn) parameter(name str) -> ?str:
    return self.params.get(name)

--| Whether a transaction is open: `'I'` for none, `'T'` in one and `'E'` in one that failed.
fn (&Conn) transaction_status() -> byte:
    return self.status

--| Runs `sql` and returns the number of rows it changed, as the command tag of the server says (0 for a statement
--| without a count). Without arguments, `sql` may hold several statements separated by `;`.
fn (&&Conn) exec(sql str) -> Error!int:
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

--| Runs `sql` with `args` for `$1`, `$2`, ... and returns the number of rows it changed.
fn (&&Conn) exec(sql str, args [&const]Param) -> Error!int:
    res := self.run(sql, args)!
    return res.count

--| Runs `sql` with `args` and reads the rows into values of `T`: a struct whose fields have the names of the columns,
--| a type of one column (`int`, `float`, `bool`, `str`, `[]byte` or an option of one), or `Row`. A field or a value of
--| an option type takes SQL NULL as `none`.
fn (&&Conn) query(%T type, sql str, args [&const]Param) -> Error![]T:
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

-fn (&&Conn) decode_column(%T type, res &Result, out &&[]T) -> Error!void:
    if res.names.len() != 1:
        return self.type_error('Expected 1 column for `%{type.name(T)}`, found %{res.names.len()}.')
    for res.rows |vals|:
        out.append(self.decode(T, res, 0, vals[0])!)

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
    self.check_open()!
    if self.status == 'E':
        self.last = ServerError{severity: 'ERROR', code: '25P02',
            message: 'The transaction of the connection has failed: roll it back before a new one.'}
        return error.Server
    -- Inside another `transaction`, or a transaction that `exec('BEGIN')` opened, this one is a savepoint.
    nested := self.tx.depth > 0 or self.status == 'T'
    name := 'cyber_%{self.tx.depth}'
    _ = self.exec(if (nested) 'SAVEPOINT ' + name else 'BEGIN')!
    self.tx.depth += 1
    guard := TxGuard{st: self.tx}
    res := f(self) !else |err|:
        guard.done = true
        self.tx.depth -= 1
        self.roll_back(nested, name)
        return err
    guard.done = true
    self.tx.depth -= 1
    if self.status == 'I':
        self.last = ServerError{severity: 'ERROR', code: '25000',
            message: 'The function of `transaction` ended the transaction itself with `COMMIT` or `ROLLBACK`.'}
        return error.Server
    if self.status == 'E':
        self.roll_back(nested, name)
        self.last = ServerError{severity: 'ERROR', code: '25P02',
            message: 'A statement in the transaction failed, so it was rolled back instead of committed.'}
        return error.Server
    _ = self.exec(if (nested) 'RELEASE SAVEPOINT ' + name else 'COMMIT')!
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
-fn (&&Conn) roll_back(nested bool, name str):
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

--| The key that cancels the statements of this connection.
fn (&Conn) cancel_key() -> CancelKey:
    return CancelKey{host: self.host, port: self.port, pid: self.pid, secret: self.secret}

--| Asks the server to cancel the statement that the connection of `key` runs, over a new connection. The statement
--| then fails with `error.Server` and SQLSTATE `57014`. The server gives no answer, so a statement that already ended
--| is not an error, and the cancel can come too late.
fn cancel(key CancelKey) -> Error!void:
    cancel(key, none)!

--| `cancel` that waits at most `timeout` for the new connection.
fn cancel(key CancelKey, timeout ?time.Duration) -> Error!void:
    sock := if (key.host.starts_with('/')) net.connect_unix('%{key.host}/.s.PGSQL.%{key.port}', {timeout: timeout})!
        else net.connect(key.host, key.port, {timeout: timeout})!
    sock.set_timeout(timeout)!
    var out []byte = {}
    binary.append(&&out, i32(16), .big)
    binary.append(&&out, i32(80877102), .big)
    binary.append(&&out, i32(key.pid), .big)
    binary.append(&&out, i32(key.secret), .big)
    sock.write(out)!
    sock.close()

--| Runs `sql` without arguments and reads the rows into values of `T`.
fn (&&Conn) query(%T type, sql str) -> Error![]T:
    return self.query(T, sql, {})

--| Like `query`, for the first row. It is `error.NoRows` when there is none.
fn (&&Conn) query_one(%T type, sql str, args [&const]Param) -> Error!T:
    rows := self.query(T, sql, args)!
    if rows.len() == 0:
        return error.NoRows
    return rows[0]

--| Like `query`, for the first row of a statement without arguments.
fn (&&Conn) query_one(%T type, sql str) -> Error!T:
    return self.query_one(T, sql, {})

-- What a statement of the extended protocol gave back.
-type Result:
    names []str
    oids  []int
    rows  [][]?str
    count int = 0

-fn (&&Conn) run(sql str, args [&const]Param) -> Error!Result:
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
-fn (&&Conn) other_message(kind byte, body []byte) -> Error!void:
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
-fn (&&Conn) startup(cfg &Config) -> Error!void:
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

-fn (&&Conn) send_password(pw [&const]byte) -> Error!void:
    var msg []byte = {}
    at_msg := begin_msg(&&msg, 'p')
    msg += pw
    msg.append(0)
    end_msg(&&msg, at_msg)
    self.send(msg)!

-- The statement goes as a C string, so a 0 byte would end it early.
-fn (&&Conn) check_sql(sql str) -> Error!void:
    if has_nul(sql):
        self.last = ServerError{message: 'The statement holds a 0 byte.'}
        return error.InvalidArgument

-fn (&&Conn) check_open() -> Error!void:
    if self.busy or self.tx.abandoned:
        self.broken = true
    if self.broken:
        return error.Closed

-fn (&&Conn) send(data [&const]byte) -> Error!void:
    self.sock.write(data) !else |err|:
        self.broken = true
        return err

-- A message of the server.
-type Msg:
    kind byte
    body []byte

-- Reads one message: its kind and its body.
-fn (&&Conn) read_message() -> Error!Msg:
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
-fn (&&Conn) fill(n int) -> Error!void:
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
        -- During the login every read waits only for what is left of `connect_timeout`, so a server that sends a
        -- byte at a time cannot draw it out.
        if self.deadline |d|:
            left := d - time.monotonic()
            if left <= time.millis(0):
                self.broken = true
                return error.TimedOut
            self.sock.set_timeout(left) !else |err|:
                self.broken = true
                return err
        got := self.sock.read(self.buf[self.end..]) !else |err|:
            self.broken = true
            return err
        if got == 0:
            self.broken = true
            return error.Protocol
        self.end += got

-fn (&&Conn) protocol_error(kind byte) -> Error:
    self.broken = true
    self.last = ServerError{message: 'The server sent a message of kind `%{str([]byte{kind})}` out of turn.'}
    return error.Protocol

-fn (&&Conn) auth_error(msg str) -> Error:
    self.broken = true
    self.last = ServerError{message: msg}
    return error.Auth

-fn (&&Conn) type_error(msg str) -> Error:
    self.last = ServerError{message: msg}
    return error.Type

-- The column of each field of `T`.
-fn (&&Conn) field_columns(%T type, res &Result) -> Error![]int:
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

-fn (&&Conn) decode_struct(%T type, res &Result, cols &[]int, vals &[]?str) -> Error!T:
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
-fn (&&Conn) decode(%T type, res &Result, col int, text ?str) -> Error!T:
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

-fn (&&Conn) decode_text(%T type, res &Result, col int, t str) -> Error!T:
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

--| How a `Pool` keeps its connections.
type PoolOptions:
    --| The most connections open at once. A call that finds them all busy waits for one.
    max int = 10
    --| The longest time to wait for a free connection, `error.TimedOut` past it. `none` waits as long as it takes.
    wait_timeout ?time.Duration = time.seconds(30)
    --| A connection that waited this long without a call is closed instead of used.
    idle_timeout ?time.Duration = time.minutes(10)
    --| A connection this old is closed instead of used, so that the server can be changed under the pool.
    max_lifetime ?time.Duration = none

--| Connections to one server that the fibers of a thread share. `pool` makes one; it connects only when a call needs
--| a connection and none is free. A copy of a `Pool` is the same pool, so give it to each fiber. A pool belongs to its
--| thread: each thread makes its own.
type Pool:
    -st ^PoolState

-type PoolIdle:
    conn    ^Conn
    created time.Duration
    used    time.Duration

-- A connection that is out of the pool. When its fiber is cancelled it is destructed without `release`, and the pool
-- counts it as closed: its socket closes with it.
-type Lease:
    with NoCopy
    st      ^PoolState
    conn    ^Conn
    created time.Duration
    done    bool = false

fn (&Lease) @deinit():
    if !self.done:
        self.st.open -= 1

-- A connection that `acquire` is opening, counted in `open` before it is there.
-type Opening:
    st   ^PoolState
    done bool = false

fn (&Opening) @deinit():
    if !self.done:
        self.st.open -= 1

-- A place in the line of the calls that wait for a connection. A call takes one only when nobody waits before it.
-type Waiting:
    st ^PoolState
    id int = -1

fn (&Waiting) @deinit():
    self.leave()

-- Leaves the line, if this call is in it.
-fn (&Waiting) leave():
    if self.id < 0:
        return
    var rest []int = {}
    for self.st.waiters |w|:
        if w != self.id:
            rest.append(w)
    self.st.waiters = rest

-type PoolState:
    cfg    Config
    opts   PoolOptions
    idle   []PoolIdle = {}
    open   int = 0
    closed bool = false
    last   ?ServerError = none
    -- The tickets of the calls that wait, in their order, and the next ticket.
    waiters []int = {}
    ticket  int = 0

--| A pool for the URL of `parse_url`.
fn pool(text str) -> Error!Pool:
    return pool(parse_url(text)!, {})

--| A pool for the URL of `parse_url` with `opts`.
fn pool(text str, opts PoolOptions) -> Error!Pool:
    return pool(parse_url(text)!, opts)

--| A pool for `cfg` with `opts`.
fn pool(cfg Config, opts PoolOptions) -> Error!Pool:
    if opts.max < 1:
        panic('A pool needs a `max` of 1 or more, found %{opts.max}.')
    return Pool{st: ^PoolState{cfg: cfg, opts: opts}}

--| Runs `f` with a connection of the pool, and gives the connection back when `f` returns. A connection that `f` left
--| in a transaction is rolled back first; one that broke is closed.
#[runs_script]
fn (&Pool) with(f &OpaqueFunc[fn(&&Conn) -> !%R]) -> !R:
    lease := self.acquire()!
    res := f(&&lease.conn.*) !else |err|:
        self.release(&&lease)
        return err
    self.release(&&lease)
    return res

--| Runs `f` in a transaction on a connection of the pool, as `Conn.transaction` does.
#[runs_script]
fn (&Pool) transaction(f &OpaqueFunc[fn(&&Conn) -> !%R]) -> !R:
    lease := self.acquire()!
    res := lease.conn.*.transaction(f) !else |err|:
        self.release(&&lease)
        return err
    self.release(&&lease)
    return res

--| `exec` on a connection of the pool.
#[runs_script]
fn (&Pool) exec(sql str) -> Error!int:
    lease := self.acquire()!
    res := lease.conn.*.exec(sql) !else |err|:
        self.release(&&lease)
        return err
    self.release(&&lease)
    return res

--| `exec` with arguments on a connection of the pool.
#[runs_script]
fn (&Pool) exec(sql str, args [&const]Param) -> Error!int:
    lease := self.acquire()!
    res := lease.conn.*.exec(sql, args) !else |err|:
        self.release(&&lease)
        return err
    self.release(&&lease)
    return res

--| `query` on a connection of the pool. A server error leaves its `ServerError` in `last_error()`.
#[runs_script]
fn (&Pool) query(%T type, sql str, args [&const]Param) -> Error![]T:
    lease := self.acquire()!
    res := lease.conn.*.query(T, sql, args) !else |err|:
        self.release(&&lease)
        return err
    self.release(&&lease)
    return res

--| `query` without arguments on a connection of the pool.
#[runs_script]
fn (&Pool) query(%T type, sql str) -> Error![]T:
    return self.query(T, sql, {})

--| `query_one` on a connection of the pool.
#[runs_script]
fn (&Pool) query_one(%T type, sql str, args [&const]Param) -> Error!T:
    rows := self.query(T, sql, args)!
    if rows.len() == 0:
        return error.NoRows
    return rows[0]

--| `query_one` without arguments on a connection of the pool.
#[runs_script]
fn (&Pool) query_one(%T type, sql str) -> Error!T:
    return self.query_one(T, sql, {})

--| The error of the last call of the pool that failed, from the server, the login or the client.
fn (&Pool) last_error() -> ?ServerError:
    return self.st.last

--| The number of open connections, busy or not.
fn (&Pool) open() -> int:
    return self.st.open

--| Closes the free connections and makes later calls `error.Closed`. A connection in use is closed when it comes
--| back.
fn (&Pool) close():
    st := self.st
    st.closed = true
    -- The list and the count change before the sockets are written to, which a cancelled fiber may not finish.
    idle := st.idle
    st.idle = {}
    st.open -= idle.len()
    for idle |e|:
        e.conn.*.close()

#[runs_script]
-fn (&Pool) acquire() -> Error!Lease:
    st := self.st
    start := time.monotonic()
    wait := Waiting{st: st}
    while:
        if st.closed:
            return error.Closed
        now := time.monotonic()
        if st.waiters.len() == 0 or (wait.id >= 0 and st.waiters[0] == wait.id):
            if st.idle.pop() |e|:
                if self.expired(&e, now):
                    st.open -= 1
                    e.conn.*.close()
                    continue
                return Lease{st: st, conn: e.conn, created: e.created}
            if st.open < st.opts.max:
                st.open += 1
                opening := Opening{st: st}
                -- The calls behind may take a connection that comes back while this one opens.
                wait.leave()
                var why ServerError = {}
                c := connect(st.cfg, &&why) !else |err|:
                    st.last = why
                    return err
                opening.done = true
                return Lease{st: st, conn: ^(move c), created: now}
        if wait.id < 0:
            wait.id = st.ticket
            st.ticket += 1
            st.waiters.append(wait.id)
        if st.opts.wait_timeout |t|:
            if now - start >= t:
                st.last = ServerError{message: 'All %{st.opts.max} connections of the pool stayed busy for %{t}.'}
                return error.TimedOut
        -- There is no event to wait on: look again soon, and let the other fibers run meanwhile.
        time.sleep(time.millis(2))

-fn (&Pool) expired(e &PoolIdle, now time.Duration) -> bool:
    if self.st.opts.idle_timeout |t|:
        if now - e.used >= t:
            return true
    if self.st.opts.max_lifetime |t|:
        if now - e.created >= t:
            return true
    return false

-fn (&Pool) release(lease &&Lease):
    st := self.st
    c := lease.conn
    -- Only a failure is kept, so that `last_error()` tells the last error even after calls that went well. It is
    -- taken once, so that a later call on this connection does not bring it back.
    if c.last |err|:
        st.last = err
        c.last = none
    if !c.broken and c.status != 'I':
        -- A failed rollback leaves the status as it was, so the connection is closed below. Until the lease is done,
        -- a fiber that is cancelled in the rollback still counts the connection as closed.
        _ = c.*.exec('ROLLBACK') !else -1
    lease.done = true
    if c.broken or st.closed or c.status != 'I' or c.busy or c.tx.abandoned:
        st.open -= 1
        c.*.close()
        return
    st.idle.append(PoolIdle{conn: c, created: lease.created, used: time.monotonic()})
