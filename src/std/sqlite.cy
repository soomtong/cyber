use binary
use meta
use os
use pools 'pool'
use time

--| SQLite, built into Cyber (version 3.55). `open` opens a database file; `exec` runs a statement, and `query` reads
--| rows into a struct, a scalar or a `Row`, as the `postgres` and `mysql` modules do.
--|
--| ```cy
--| use sqlite
--|
--| db := sqlite.open('app.db')!
--| _ = db.exec('CREATE TABLE IF NOT EXISTS users(id INTEGER PRIMARY KEY, name TEXT NOT NULL, age INTEGER)')!
--| _ = db.exec('INSERT INTO users(name, age) VALUES (?, ?)', {.str('ann'), .int(31)})!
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
--| Arguments are bound apart from the statement, so a value never changes the SQL. A placeholder is `?`, which takes
--| the next argument, or `$1`, `$2`, ... as in `postgres`, which take one by its number. A failed statement is
--| `error.Server`, and `last_error()` tells why. A call runs to its end on the thread: SQLite reads a local file, and a
--| fiber that waits for a lock waits up to `Options.busy_timeout` with the thread.

--| The errors of the module.
type SqliteError error:
    --| SQLite reported an error for the statement, or could not open the database. `last_error()` tells which.
    case Server
    --| The database is locked by another connection, and stayed locked for `Options.busy_timeout`. `last_error()`
    --| has the code (5, or an extended code of it).
    case Busy
    --| `query_one` found no row.
    case NoRows
    --| A column does not convert to the type that was asked for, or a column of a struct field is missing.
    case Type
    --| The connection was closed.
    case Closed
    --| `Pool.get` found all connections lent, and none came back in `PoolOptions.wait`.
    case Exhausted
    --| `PoolOptions.size` is less than 1, a pool was asked for a database in memory, a path has a NUL byte, or a value
    --| is 4 GiB or more.
    case InvalidArgument

type Error = SqliteError

--| What SQLite said about the last error of a connection. `code` is the extended result code, such as 2067 for a
--| duplicate key (`SQLITE_CONSTRAINT_UNIQUE`) and 1 for a syntax error; `code && 0xff` is the primary one. It is 0 for
--| an error of this module, such as a column of the wrong type.
type ServerError:
    with Display
    code int = 0
    message str = ''
    --| Where in the SQL the error is, counting bytes from 0, when SQLite knows it.
    offset ?int = none

--| `message (code)`, such as `UNIQUE constraint failed: users.name (2067)`.
fn (&ServerError) text() -> str:
    if self.code == 0:
        return self.message
    return '%{self.message} (%{self.code})'

--| How `open` opens a database.
type Options:
    --| Opens the database for reading only.
    readonly bool = false
    --| Makes the file when it is not there. Off, a missing file is `error.Server` (code 14).
    create bool = true
    --| How long a statement waits for a lock that another connection holds before it is `error.Busy`. `none` does
    --| not wait.
    busy_timeout ?time.Duration = time.seconds(5)
    --| Checks the `REFERENCES` of tables (`PRAGMA foreign_keys = ON`). SQLite leaves it off by default; this module
    --| turns it on.
    foreign_keys bool = true
    --| Puts the database in WAL mode (`PRAGMA journal_mode = WAL`): readers do not wait for a writer, and a replicator
    --| such as Litestream can follow the changes. The mode stays in the file, which gets a `-wal` and a `-shm` file
    --| next to it. The connection also gets `PRAGMA synchronous = NORMAL`, which a power loss can cost the last commits
    --| (the database stays whole); it is a setting of the connection, so one opened without `wal` runs the WAL with
    --| `FULL`. A database that cannot use WAL (in memory, a temporary one, a `file:` URI with `immutable=1` or
    --| `nolock=1`) is `error.Server`. A read-only connection leaves the mode as it is. The first switch waits up to
    --| `busy_timeout` for other connections.
    wal bool = false

--| An argument of a statement. A `bool` is stored as 1 or 0, as SQLite has no boolean type.
type Param enum:
    case null
    case bool bool
    case int int
    case float float
    case str str
    case bytes []byte

--| A value of a column as SQLite stores it.
type Value enum:
    case null
    case int int
    case float float
    case text str
    case blob []byte

--| One row of a `query(Row, ...)`, with the names of the columns.
type Row:
    columns []str
    values []Value

--| Returns the value of the column `name`. Panics when there is no such column.
fn (&Row) get(name str) -> Value:
    for 0..self.columns.len() |i|:
        if self.columns[i] == name:
            return self.values[i]
    panic('The row has no column `%{name}`.')

--| The version of SQLite, such as `3.55.0`.
fn version() -> str:
    return _version()

-- The state of a connection, which a `Conn` holds in a box so that a pool can keep it.
-type Wire:
    with NoCopy
    -db int = 0
    -- The cleanup that closes `db` when the value is swept without `@deinit`.
    -guard int = 0
    -last ?ServerError = none
    -last_id int = 0
    -- No transaction is open, as SQLite said after the last call.
    -autocommit bool = true
    -- `transaction` begins with `BEGIN IMMEDIATE`, which a read-only connection cannot.
    -immediate bool = true
    -tx ^TxState = ^TxState{}
    -- When a pool opened it, by the monotonic clock.
    -born time.Duration = time.millis(0)

fn (&Wire) @deinit():
    self.close_db()

-- A wire is not sent: a pool that is sent is a new, empty one (`Pool.@send`). This is for the type to be sendable.
fn (&Wire) @send(dst Thread) -> Wire:
    return Wire{}

-fn (&Wire) close_db():
    if self.db == 0:
        return
    _unguard(self.guard)
    _close(self.db)
    self.db = 0
    self.guard = 0

-- For the pool: the connection was idle too long, is too old or came back unclean.
fn (&Wire) drop_connection():
    self.close_db()

--| A connection to a database, from `open` or lent by a `Pool`. One connection runs one statement at a time, on one
--| thread. It is closed when it goes out of scope, or goes back to its pool.
type Conn:
    with NoCopy
    -w ^Wire
    -home ?^PoolState = none

--| Opens the database file `path`, or makes it. `':memory:'` is a database in memory that ends with the connection,
--| and a `file:` URI takes the parameters of SQLite, such as `file:app.db?mode=ro`.
fn open(path str) -> Error!Conn:
    return open(path, {})

--| Opens `path` with `opts`.
fn open(path str, opts Options) -> Error!Conn:
    var why ServerError = {}
    return open(path, opts, &&why)

--| Opens `path` with `opts`. When it fails, `why` tells why.
fn open(path str, opts Options, why &&ServerError) -> Error!Conn:
    -- SQLITE_OPEN_READONLY, _READWRITE, _CREATE, _URI, _NOMUTEX and _EXRESCODE.
    var flags int = 0x40 || 0x8000 || 0x2000000
    if opts.readonly:
        flags = flags || 0x1
    else:
        flags = flags || 0x2
        if opts.create:
            flags = flags || 0x4
    var busy int = 0
    if opts.busy_timeout |d|:
        busy = d.millis()
    db := _open(path, flags, busy)
    if db == -1:
        why.* = ServerError{message: 'The path has a NUL byte.'}
        return error.InvalidArgument
    if db == 0:
        why.* = ServerError{code: 7, message: if (version() == '') 'This build of Cyber has no SQLite.' else 'out of memory'}
        return error.Server
    code := _errcode(db)
    if code != 0:
        why.* = ServerError{code: code, message: _errmsg(db)}
        _close(db)
        return error.Server
    c := Conn{w: ^Wire{db: db, guard: _guard(db), immediate: !opts.readonly}}
    if opts.foreign_keys:
        _ = c.exec('PRAGMA foreign_keys = ON') !else |err|:
            why.* = c.w.last ?else ServerError{message: 'The connection failed: %{err}.'}
            return err
    if opts.wal and !opts.readonly:
        mode := c.switch_wal(opts.busy_timeout) !else |err|:
            why.* = c.w.last ?else ServerError{message: 'The connection failed: %{err}.'}
            return err
        -- SQLite answers with the mode that it took. A database in memory keeps `memory`, silently.
        if mode.lower() != 'wal':
            why.* = ServerError{message: 'The database cannot use WAL: its journal mode stays `%{mode}`.'}
            return error.Server
        _ = c.exec('PRAGMA synchronous = NORMAL') !else |err|:
            why.* = c.w.last ?else ServerError{message: 'The connection failed: %{err}.'}
            return err
    return c

-- The switch to WAL needs the database to itself. SQLite does not call the busy handler when another connection is
-- writing, so it is tried again here until `timeout`.
-fn (&&Conn) switch_wal(timeout ?time.Duration) -> Error!str:
    end := time.monotonic() + (timeout ?else time.millis(0))
    while:
        mode := self.query_one(str, 'PRAGMA journal_mode = WAL') !else |err|:
            if err != error.Busy or time.monotonic() >= end:
                return err
            -- Like the busy handler of SQLite, the wait holds the thread.
            os.sleep(10 * 1000000) !else:
                pass
            continue
        return mode
    return error.Busy

--| Closes the connection. A call after it is `error.Closed`.
fn (&&Conn) close():
    self.w.*.close_db()

--| The error of the last call that failed with `error.Server`, `error.Busy` or `error.Type`.
fn (&Conn) last_error() -> ?ServerError:
    return self.w.last

--| Whether a transaction is open, by `transaction` or by `exec('BEGIN')`.
fn (&Conn) in_transaction() -> bool:
    return !self.w.autocommit

--| The `rowid` of the last row that an `INSERT` of this connection added, such as the `INTEGER PRIMARY KEY`. A
--| `RETURNING id` clause with `query_one` gives the same for one statement.
fn (&Conn) last_insert_id() -> int:
    return self.w.last_id

--| Runs `sql` and returns the number of rows it changed. Without arguments, `sql` may hold several statements
--| separated by `;`, as a schema does.
fn (&&Conn) exec(sql str) -> Error!int:
    res := self.w.*.run(sql, {}, 0)!
    return res.changes

--| Runs one statement with `args` for its placeholders and returns the number of rows it changed.
fn (&&Conn) exec(sql str, args [&const]Param) -> Error!int:
    res := self.w.*.run(sql, args, 1)!
    return res.changes

--| Runs one statement with `args` and reads the rows into values of `T`: a struct whose fields have the names of the
--| columns, a type of one column (`int`, `float`, `bool`, `str`, `[]byte`, `Value` or an option of one), or `Row`. A
--| field or a value of an option type takes NULL as `none`.
--|
--| SQLite keeps a type with each value, and a column converts only from its own: an `int` from an integer, a `float`
--| from a number, a `bool` from 0 or 1, a `str` from text and `[]byte` from a blob.
fn (&&Conn) query(%T type, sql str, args [&const]Param) -> Error![]T:
    res := self.w.*.run(sql, args, 2)!
    return self.w.*.rows(T, &res)

--| Runs `sql` without arguments and reads the rows into values of `T`.
fn (&&Conn) query(%T type, sql str) -> Error![]T:
    return self.query(T, sql, {})

--| Like `query`, for the first row. It is `error.NoRows` when there is none.
fn (&&Conn) query_one(%T type, sql str, args [&const]Param) -> Error!T:
    rows := self.query(T, sql, args)!
    if rows.len() == 0:
        self.w.last = ServerError{message: 'The query found no row.'}
        return error.NoRows
    return rows[0]

--| Like `query_one`, for a statement without arguments.
fn (&&Conn) query_one(%T type, sql str) -> Error!T:
    return self.query_one(T, sql, {})

--| Runs `f` in a transaction: `BEGIN`, then `f`, then `COMMIT`. When `f` returns an error, the transaction is rolled
--| back and the error is returned. A `transaction` inside `f` is a savepoint, which rolls back only its own part.
--|
--| Unlike PostgreSQL, a statement that failed in `f` does not end the transaction: when `f` handles its error and
--| returns well, the rest is committed. When SQLite rolled the transaction back by itself, as it does for some
--| errors, the result is `error.Server`.
--|
--| ```cy
--| id := db.transaction(fn(tx &&sqlite.Conn) -> !int:
--|     _ = tx.exec('INSERT INTO orders(total) VALUES (?)', {.int(30)})!
--|     id := tx.last_insert_id()
--|     _ = tx.exec('UPDATE stock SET n = n - 1 WHERE item = ?', {.int(7)})!
--|     return id)!
--| ```
fn (&&Conn) transaction(f &OpaqueFunc[fn(&&Conn) -> !%R]) -> !R:
    self.w.*.check_open()!
    -- A fiber that was cancelled in the function of a `transaction` left it open: roll it back, so that this one does
    -- not become a savepoint in it and commit nothing.
    if self.w.tx.abandoned and self.w.tx.depth == 0:
        self.w.tx.abandoned = false
        self.w.*.roll_back(false, '')
    -- Inside another `transaction`, or a transaction that `exec('BEGIN')` opened, this one is a savepoint.
    nested := self.w.tx.depth > 0 or !self.w.autocommit
    name := 'cyber_%{self.w.tx.depth}'
    -- `BEGIN IMMEDIATE` takes the write lock at once, so that `busy_timeout` applies: a deferred `BEGIN` that reads
    -- and then writes is `error.Busy` at once when another connection wrote in between.
    start := if (self.w.immediate) 'BEGIN IMMEDIATE' else 'BEGIN'
    _ = self.exec(if (nested) 'SAVEPOINT ' + name else start)!
    self.w.tx.depth += 1
    guard := TxGuard{st: self.w.tx}
    res := f(self) !else |err|:
        guard.done = true
        self.w.tx.depth -= 1
        self.w.*.roll_back(nested, name)
        return err
    guard.done = true
    self.w.tx.depth -= 1
    if self.w.autocommit:
        self.w.last = ServerError{message: 'The transaction ended before `transaction` could commit it: by `COMMIT` or `ROLLBACK` in the function, or by SQLite after an error.'}
        return error.Server
    -- SQLite keeps the transaction open when `COMMIT` fails, as for a deferred foreign key.
    _ = self.exec(if (nested) 'RELEASE ' + name else 'COMMIT') !else |err|:
        self.w.*.roll_back(nested, name)
        return err
    return res

-type TxState:
    depth int = 0
    abandoned bool = false

-- Marks the transaction of a fiber that was cancelled in the function of `transaction`, which runs no `!else`. The
-- connection then does not go back to a pool.
-type TxGuard:
    st ^TxState
    done bool = false

fn (&TxGuard) @deinit():
    if !self.done:
        self.st.depth -= 1
        self.st.abandoned = true

-- Rolls back a transaction or a savepoint whose function failed. An error of the rollback itself leaves the error of
-- the function to the caller.
-fn (&&Wire) roll_back(nested bool, name str):
    if self.db == 0 or self.autocommit:
        return
    last := self.last
    sql := if (nested) 'ROLLBACK TO %{name}; RELEASE %{name}' else 'ROLLBACK'
    _ = self.run(sql, {}, 0) !else:
        self.last = last
        return
    self.last = last

-fn (&Wire) check_open() -> Error!void:
    if self.db == 0:
        return error.Closed

-- The outcome of a call, read from the bytes of `_run`.
-type Result:
    changes int = 0
    names []str = {}
    cells []Value = {}

-- Runs `sql`: `mode` 0 runs each statement without arguments, 1 one statement, 2 one statement and its rows.
-fn (&&Wire) run(sql str, args [&const]Param, mode int) -> Error!Result:
    self.check_open()!
    var buf []byte = {}
    for args |a|:
        switch a:
            case .null:
                buf.append(byte(0))
            case .bool |b|:
                buf.append(byte(1))
                binary.append(&&buf, if (b) 1 else 0, .little)
            case .int |i|:
                buf.append(byte(1))
                binary.append(&&buf, i, .little)
            case .float |f|:
                buf.append(byte(2))
                binary.append(&&buf, f, .little)
            case .str |s|:
                if s.len() > 0xffffffff:
                    return self.type_arg()
                buf.append(byte(3))
                binary.append(&&buf, r32(s.len()), .little)
                buf.append(s.span())
            case .bytes |b|:
                if b.len() > 0xffffffff:
                    return self.type_arg()
                buf.append(byte(4))
                binary.append(&&buf, r32(b.len()), .little)
                buf.append(b.span())
    out := _run(self.db, sql, buf, mode)
    if out[0] == 1:
        code := binary.read(int, out, 1, .little)
        off := binary.read(int, out, 9, .little)
        self.autocommit = out[17] == 1
        n := int(binary.read(r32, out, 18, .little))
        self.last = ServerError{code: code, message: str(out[22..22 + n]), offset: if (off >= 0) off else none}
        -- SQLITE_BUSY, with its extended codes. SQLITE_LOCKED (6) is a conflict in the connection itself, which
        -- waiting does not end.
        if code && 0xff == 5:
            return error.Busy
        return error.Server
    var res Result = {}
    res.changes = binary.read(int, out, 1, .little)
    self.last_id = binary.read(int, out, 9, .little)
    self.autocommit = out[17] == 1
    ncols := int(binary.read(r32, out, 18, .little))
    at := 22
    for 0..ncols:
        n := int(binary.read(r32, out, at, .little))
        res.names.append(str(out[at + 4..at + 4 + n]))
        at += 4 + n
    while at < out.len():
        tag := out[at]
        at += 1
        switch tag:
            case 1:
                res.cells.append(Value.int(binary.read(int, out, at, .little)))
                at += 8
            case 2:
                res.cells.append(Value.float(binary.read(float, out, at, .little)))
                at += 8
            case 3, 4:
                n := int(binary.read(r32, out, at, .little))
                part := out[at + 4..at + 4 + n]
                if tag == 3:
                    res.cells.append(Value.text(str(part)))
                else:
                    res.cells.append(Value.blob(part.clone()))
                at += 4 + n
            else:
                res.cells.append(Value.null)
    return res

-fn (&&Wire) type_arg() -> Error:
    self.last = ServerError{message: 'A value of an argument is 4 GiB or more.'}
    return error.InvalidArgument

-fn (&&Wire) type_error(msg str) -> Error:
    self.last = ServerError{message: msg}
    return error.Type

-- The rows of `res` as values of `T`.
-fn (&&Wire) rows(%T type, res &Result) -> Error![]T:
    var out []T = {}
    ncols := res.names.len()
    if ncols == 0:
        return out
    nrows := res.cells.len() / ncols
    #if T == Row:
        for 0..nrows |r|:
            var vals []Value = {}
            for 0..ncols |c|:
                vals.append(res.cells[r * ncols + c])
            out.append(Row{columns: res.names, values: vals})
    #else T == str or T == []byte or T == Value:
        self.one_column(T, res, nrows, &&out)!
    #else:
        #switch type.info(T):
            #case .struct:
                cols := self.field_columns(T, res)!
                for 0..nrows |r|:
                    out.append(self.decode_struct(T, res, &cols, r * ncols)!)
            #else:
                self.one_column(T, res, nrows, &&out)!
    return out

-fn (&&Wire) one_column(%T type, res &Result, nrows int, out &&[]T) -> Error!void:
    if res.names.len() != 1:
        return self.type_error('Expected 1 column for `%{type.name(T)}`, found %{res.names.len()}.')
    for 0..nrows |r|:
        out.append(self.decode(T, res.names[0], &res.cells[r])!)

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

-fn (&&Wire) decode_struct(%T type, res &Result, cols &[]int, start int) -> Error!T:
    -- Fields are made one by one. When one fails, it and the rest get zero values, so that `row` is whole and is
    -- destructed as usual.
    var row T = undef
    #switch type.info(T):
        #case .struct |info|:
            #for 0..info.fields.len() |i|:
                begin:
                    #field := info.fields[i]
                    col := cols[i]
                    v := self.decode(field.type, res.names[col], &res.cells[start + col]) !else |err|:
                        #for i..info.fields.len() |j|:
                            #rest := info.fields[j]
                            @ptr_init(*meta.access(row, rest.name), zero_of(rest.type))
                        return err
                    @ptr_init(*meta.access(row, field.name), v)
        #else:
            meta.error('Expected a struct.')
    return row

-- A value of `T` from a cell of the column `name`.
-fn (&&Wire) decode(%T type, name str, v &Value) -> Error!T:
    #if T == Value:
        return v.*
    #else:
        #switch type.info(T):
            #case .option |info|:
                if is_null(v):
                    return none
                x := self.decode(info.child, name, v)!
                return x
            #else:
                if is_null(v):
                    return self.type_error('Column `%{name}` is NULL, which `%{type.name(T)}` cannot hold: use `?%{type.name(T)}`.')
                return self.decode_value(T, name, v)

-fn is_null(v &Value) -> bool:
    switch v.*:
        case .null: return true
        else: return false

-fn kind_of(v &Value) -> str:
    switch v.*:
        case .null: return 'NULL'
        case .int: return 'an integer'
        case .float: return 'a float'
        case .text: return 'text'
        case .blob: return 'a blob'

-fn (&&Wire) decode_value(%T type, name str, v &Value) -> Error!T:
    #if T == str:
        switch v.*:
            case .text |s|: return s
            else: pass
    #else T == []byte:
        switch v.*:
            case .blob |b|: return b
            else: pass
    #else T == float:
        switch v.*:
            case .float |f|: return f
            case .int |i|: return float(i)
            else: pass
    #else T == int:
        switch v.*:
            case .int |i|: return i
            else: pass
    #else T == bool:
        switch v.*:
            case .int |i|:
                if i == 0 or i == 1:
                    return i == 1
                return self.type_error('Column `%{name}` is %{i}, not a `bool` (0 or 1).')
            else: pass
    #else:
        meta.error('`sqlite` cannot read a column into `' + type.name(T) + '`.')
    return self.type_error('Column `%{name}` is %{kind_of(v)}, not a `%{type.name(T)}`.')

-fn zero_of(%T type) -> T:
    #if T == str:
        return ''
    #else T == []byte:
        return {}
    #else T == Value:
        return Value.null
    #else T == int:
        return 0
    #else T == float:
        return 0.0
    #else T == bool:
        return false
    #else:
        #switch type.info(T):
            #case .option:
                return none
            #else:
                meta.error('`sqlite` cannot read a column into `' + type.name(T) + '`.')

--| How a `Pool` lends its connections: `size`, `wait`, `idle_timeout` and `max_lifetime`, as in the `pool` module.
type PoolOptions = pools.Options

--| What a pool holds now, for a health check: `open` and `idle`.
type PoolStats = pools.Stats

--| Connections to one database for the fibers of a thread, as `postgres.Pool` has. SQLite runs a call to its end on
--| the thread, so on one thread a pool mostly keeps one open connection for each handler that holds one. A pool that
--| is sent to another thread is a new and empty pool there with the same options.
type Pool:
    -st ^PoolState

-type PoolState:
    path str
    opts Options
    core ^pools.Core[^Wire]
    -- Why the last `get` failed, or the last statement of the `Conn` that came back last.
    last ?ServerError = none

-- Gives a lent connection back, or closes it when it is not clean: in a transaction or left by a fiber that was
-- cancelled.
fn (&Conn) @deinit():
    st := self.home ?else return
    w := self.w
    clean := w.db != 0 and !w.tx.abandoned and w.tx.depth == 0 and w.autocommit
    if w.last |e|:
        st.last = e
    w.last = none
    pools.give_back(st.core, w, w.born, clean)

--| Returns a pool for the database `path`. It opens one connection at the start, so that a wrong path shows there,
--| and keeps it.
#[runs_script]
fn pool(path str) -> Error!Pool:
    return pool(path, {}, {})

--| A pool for `path` with `opts` for each connection and `pool_opts` for the pool.
#[runs_script]
fn pool(path str, opts Options, pool_opts PoolOptions) -> Error!Pool:
    var why ServerError = {}
    return pool(path, opts, pool_opts, &&why)

--| A pool for `path`. When its first connection fails, `why` tells why.
#[runs_script]
fn pool(path str, opts Options, pool_opts PoolOptions, why &&ServerError) -> Error!Pool:
    if pool_opts.size < 1:
        return error.InvalidArgument
    -- Each connection would have its own database, which goes when the pool closes the connection.
    if path == '' or path == ':memory:' or path.starts_with('file::memory:') or path.contains('mode=memory'):
        why.* = ServerError{message: 'A pool needs a database file: each connection to `%{path}` would have its own database.'}
        return error.InvalidArgument
    p := Pool{st: ^PoolState{path: path, opts: opts, core: ^pools.Core[^Wire]{opts: pool_opts}}}
    _ = p.get() !else |err|:
        why.* = p.st.last ?else ServerError{message: 'The connection failed: %{err}.'}
        return err
    return p

--| Lends a connection, as `postgres.Pool.get` does.
#[runs_script]
fn (&Pool) get() -> Error!Conn:
    st := self.st
    if pools.get(st.core)! |w|:
        st.last = none
        return Conn{w: w, home: st}
    slot := pools.Slot[^Wire]{core: st.core}
    var why ServerError = {}
    c := open(st.path, st.opts, &&why) !else |err|:
        st.last = why
        return err
    slot.kept = true
    c.w.born = time.monotonic()
    c.home = st
    st.last = none
    return c

--| Why the last `get` failed to open, or why the last statement of the `Conn` that came back last failed.
fn (&Pool) last_error() -> ?ServerError:
    return self.st.last

--| The connections that the pool holds now.
fn (&Pool) stats() -> PoolStats:
    return pools.stats(self.st.core)

--| Closes the idle connections, and each lent one when it comes back. `get` is `error.Closed` after it.
fn (&Pool) close():
    for pools.close(self.st.core) |w|:
        w.close_db()

--| A pool that is sent to another thread is a new, empty pool there with the same options.
fn (&Pool) @send(dst Thread) -> Pool:
    fresh := ^PoolState{path: self.st.path, opts: self.st.opts, core: ^pools.Core[^Wire]{opts: self.st.core.opts}}
    return Pool{st: dst.send(&fresh)}

#[bind] -fn _open(path str, flags int, busy_ms int) -> int
#[bind] -fn _close(db int)
#[bind] -fn _guard(db int) -> int
#[bind] -fn _unguard(id int)
#[bind] -fn _errcode(db int) -> int
#[bind] -fn _errmsg(db int) -> str
#[bind] -fn _run(db int, sql str, args [&const]byte, mode int) -> []byte
#[bind] -fn _version() -> str
