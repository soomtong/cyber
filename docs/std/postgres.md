# postgres

A PostgreSQL client that speaks the wire protocol itself, without libpq. Use it for the database of a backend or to
query one from a script. Rows come back as structs, single columns or `Row`s, and arguments go apart from the SQL. A
server lends connections to its handlers from a `Pool`.

```cy
use pg 'postgres'

type User:
    id   int
    name str
    age  ?int

fn main() -> !void:
    db := pg.connect('postgres://app:secret@localhost/shop')!
    _ = db.exec('INSERT INTO users(name, age) VALUES ($1, $2)', {.str('ann'), .int(31)})!
    for db.query(User, 'SELECT id, name, age FROM users WHERE age > $1', {.int(30)})! |u|:
        print('%{u.id} %{u.name}')
    n := db.query_one(int, 'SELECT count(*) FROM users')!
    id := db.transaction(fn(tx &&pg.Conn) -> !int:
        id := tx.query_one(int, 'INSERT INTO orders(total) VALUES ($1) RETURNING id', {.int(30)})!
        _ = tx.exec('UPDATE stock SET n = n - 1 WHERE item = $1', {.int(7)})!
        return id)!
    print('%{n} users, order %{id}')
```

## API

| Name | What it does |
| --- | --- |
| `connect(url)`, `connect(cfg)` | A `Conn`: one connection. `connect(url, &&why)` fills a `ServerError` when the login fails. |
| `parse_url(url)` | The `Config` of a URL, to change before `connect`. |
| `exec(sql)`, `exec(sql, args)` | Runs a statement and returns the rows it changed. Without arguments `sql` may hold several. |
| `query(T, sql, args)`, `query_one(T, sql, args)` | Rows into structs (by column name), a single column type, or `Row`. |
| `transaction(f)` | Runs `f` between `BEGIN` and `COMMIT`, rolls back on an error. Inside, a savepoint. |
| `pool(url, opts)`, `pool(cfg, opts, &&why)`, `pool.get()` | A `Pool` for the fibers of a thread, and a `Conn` lent until it goes out of scope. |
| `pool.stats()`, `pool.close()`, `pool.last_error()` | Open and idle connections, closing them, and why the last connect, or the last statement of a `Conn` that came back, failed. |
| `cancel_key()`, `cancel(key)` | Asks the server, over a new connection, to cancel what a connection runs. |
| `last_error()`, `parameter(name)`, `transaction_status()`, `close()` | The `ServerError` of the last failure, and the connection. |

`cyber doc --api postgres` prints every signature.

## Gotchas

The URL is `postgres://user:password@host:port/database` with `%` escapes, and `?host=/tmp` for the directory of a
Unix socket. The query takes `application_name`, `connect_timeout`, `sslmode` and `sslrootcert`; an unknown key is
`error.InvalidUrl`. A user of `''` takes `PGUSER`, or else `USER`.

A statement that the server refuses is `error.Server`, and `db.last_error()` has its SQLSTATE `code`, `message`,
`detail`, `hint` and `position`. A column that does not convert to the type asked for is `error.Type`. `query_one`
without a row is `error.NoRows`. Values travel as text: `timestamptz`, `numeric` and `json` read as `str`.

A statement that failed in a `transaction` aborts it on the server, even when `f` handled the error: the transaction
rolls back and the result is `error.Server` with `25P02`. An `f` that runs `COMMIT` or `ROLLBACK` itself gets `25000`.

TLS: over the network `sslmode=prefer` is the default, as with libpq: TLS when the server has it, without checking its
certificate, and clear text when the server has none or the handshake fails. Use `verify-full` over a network you do not control, with `sslrootcert=ca.pem` for the CA of a database
service; without it the roots of the system are trusted. `require` with `sslrootcert` checks the chain too, and
`sslrootcert=system` means `verify-full`, as with libpq. A Unix socket never uses TLS. TLS 1.2 needs a server with an
RSA certificate; TLS 1.3 takes any.

`pool.get()` waits in a fiber for a connection when all `size` are lent, up to `wait`, then `error.Exhausted`. A
connection in a transaction, broken, closed with `close()`, or left by a fiber that was cancelled in a statement goes
back closed, not to the pool. The pool does not reset a connection: `SET`, `LISTEN`, temporary tables and advisory
locks stay for the next fiber that borrows it, so undo them before the `Conn` goes out of scope. An idle connection
that the server dropped is lent as it is, and its first statement fails; the next `get` opens a new one.

A fiber that is cancelled in a statement leaves the rest of its answer on the way, so a `Conn` from `connect` is
`error.Closed` after it: connect again. `Config.read_timeout` bounds each wait for the server, and
`Config.statement_timeout` makes the server cancel a slow statement with `57014`.

WebAssembly has no sockets: `connect` is `error.Unsupported`.

## See also

[PostgreSQL](../docs.md#postgresql) in the manual, [tls](tls.md), [redis](redis.md) and [http_server](http_server.md).
