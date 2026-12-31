# sqlite

SQLite, built into Cyber: no library to install, the same version (3.55) on macOS, Linux and Windows. Use it for the
data of a script or a tool, a cache, or the database of a small server. Its API is that of `postgres` and `mysql`: rows
come back as structs, single columns or `Row`s, and arguments go apart from the SQL.

```cy
use sqlite

type User:
    id   int
    name str
    age  ?int

fn main() -> !void:
    db := sqlite.open('app.db')!
    _ = db.exec('CREATE TABLE IF NOT EXISTS users(id INTEGER PRIMARY KEY, name TEXT NOT NULL, age INTEGER)')!
    _ = db.exec('INSERT INTO users(name, age) VALUES (?, ?)', {.str('ann'), .int(31)})!
    print(db.last_insert_id())
    for db.query(User, 'SELECT id, name, age FROM users WHERE age > ?', {.int(30)})! |u|:
        print('%{u.id} %{u.name}')
```

## API

| Name | What it does |
| --- | --- |
| `open(path)`, `open(path, opts)`, `open(path, opts, &&why)` | A `Conn`. `':memory:'` is a database in memory; `file:` URIs work. |
| `Options{readonly, create, busy_timeout, foreign_keys}` | How to open. `busy_timeout` is 5 s and `foreign_keys` on by default. |
| `exec(sql)`, `exec(sql, args)` | Runs a statement and returns the rows it changed. Without arguments `sql` may hold several. |
| `query(T, sql, args)`, `query_one(T, sql, args)` | Rows into structs (by column name), a single column type, `Value` or `Row`. |
| `transaction(f)` | Runs `f` between `BEGIN` and `COMMIT`, rolls back on an error. Inside, a savepoint. |
| `pool(path)`, `pool(path, opts, pool_opts)`, `pool.get()` | A `Pool` for the fibers of a thread, as in `postgres`. |
| `last_insert_id()`, `in_transaction()` | The `rowid` of the last `INSERT`, and whether a transaction is open. |
| `last_error()`, `close()` | The `ServerError` of the last failure (`code`, `message`, `offset`), and the connection. |
| `version()` | The version of SQLite. |

`cyber doc --api sqlite` prints every signature.

## Gotchas

A placeholder is `?`, which takes the next argument, or `$1`, `$2`, ... which take one by its number, so SQL written for
`postgres` runs as it is. A named one (`:x`, `@x`), a mix of `?` and numbered ones, and a number of arguments other than
that of the placeholders are `error.Server`, found before the statement runs. A statement with arguments, and every
`query`, is one statement; `exec(sql)` without arguments runs all of them, one after the other, so the statements before
one that fails stay done. `exec` counts the rows that the statement changed, without those that triggers or `ON DELETE
CASCADE` changed.

SQLite keeps a type with each value, and a column converts only from its own: `int` from an integer, `float` from a
number, `bool` from 0 or 1, `str` from text, `[]byte` from a blob. Anything else is `error.Type`, such as text in an
`int` field. `sqlite.Value` and `Row` take any value as it is.

A statement that SQLite refuses is `error.Server`, and `db.last_error()` has the extended `code` (2067 for a duplicate
key, 787 for a foreign key, 1 for a syntax error; `code && 0xff` is the primary one) and, for a syntax error, the
`offset` in the SQL. A database that another connection keeps locked past `busy_timeout` is `error.Busy` (code 5).

A call runs to its end on the thread: it does not let other fibers run while it waits for the disk or a lock. A server
that writes from many handlers keeps statements short, or uses `PRAGMA journal_mode = WAL` so that readers do not wait
for a writer. One process writes at a time; for a backend of many processes use `postgres`.

`transaction` begins with `BEGIN IMMEDIATE`, which takes the write lock at once, so that it waits up to `busy_timeout`
for another writer (a read-only connection uses `BEGIN`). A failed statement does not end a `transaction`: the function
may handle the error and go on, and the rest is committed. When SQLite rolled the transaction back by itself, the result
is `error.Server`; a `COMMIT` that fails, as for a deferred foreign key, rolls it back.

A pool needs a database file: `sqlite.pool(':memory:')` is `error.InvalidArgument`, since each connection would have a
database of its own.

The wasm build of Cyber has no SQLite: `open` is `error.Server`.
