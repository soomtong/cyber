# mysql

A MySQL client that speaks the wire protocol itself, without libmysqlclient. It works with MySQL 8 and 9 and with
MariaDB. Use it for the database of a backend or to query one from a script. Rows come back as structs, single columns
or `Row`s, and arguments go apart from the SQL as a prepared statement.

```cy
use mysql

type User:
    id   int
    name str
    age  ?int

fn main() -> !void:
    db := mysql.connect('mysql://app:secret@localhost/shop')!
    _ = db.exec('INSERT INTO users(name, age) VALUES (?, ?)', {.str('ann'), .int(31)})!
    print(db.last_insert_id())
    for db.query(User, 'SELECT id, name, age FROM users WHERE age > ?', {.int(30)})! |u|:
        print('%{u.id} %{u.name}')
    n := db.query_one(int, 'SELECT COUNT(*) FROM users')!
    print('%{n} users')
```

## API

| Name | What it does |
| --- | --- |
| `connect(url)`, `connect(cfg)` | A `Conn`: one connection. `connect(url, &&why)` fills a `ServerError` when the login fails. |
| `parse_url(url)` | The `Config` of a URL, to change before `connect`. |
| `exec(sql)`, `exec(sql, args)` | Runs a statement and returns the rows it changed. Without arguments `sql` may hold several. |
| `query(T, sql, args)`, `query_one(T, sql, args)` | Rows into structs (by column name), a single column type, or `Row`. |
| `last_insert_id()`, `in_transaction()` | The `AUTO_INCREMENT` id of the last statement, and whether a transaction is open. |
| `ping()`, `server_version()`, `connection_id()` | Checks the connection, and what the server told at the login. |
| `last_error()`, `close()` | The `ServerError` of the last failure, and the connection. |

`cyber doc --api mysql` prints every signature.

## Gotchas

The URL is `mysql://user:password@host:port/database` with `%` escapes. The query takes `socket=/tmp/mysql.sock` for a
Unix socket, `ssl-mode` (`DISABLED`, `PREFERRED`, `REQUIRED`, `VERIFY_CA`, `VERIFY_IDENTITY`), `ssl-ca` and
`connect-timeout`; an unknown key is `error.InvalidUrl`. `localhost` is TCP, unlike in the `mysql` client. A user of `''`
takes `USER`.

A statement that the server refuses is `error.Server`, and `db.last_error()` has its error `number` (1062 for a
duplicate key), SQLSTATE `code` and `message`. A column that does not convert to the type asked for is `error.Type`.
`query_one` without a row is `error.NoRows`. Values come as the text that MySQL gives for them: `DATETIME`, `DECIMAL`
and `JSON` read as `str`, `BOOLEAN` reads as `bool` (0 or 1) or `int`, and `BLOB` as `[]byte` or `str`.

The login takes `caching_sha2_password`, the default of MySQL 8 and 9, and `mysql_native_password`. When the server has
not cached the password, as after a restart, it asks for the password itself, which this client sends only over a Unix
socket or over TLS that checked the certificate; otherwise that login is `error.Auth`. `allow-unverified-password=true`
sends it over TLS that checked nothing, as the `mysql` client does, where a server in the middle could read it. TLS: over the network `ssl-mode=PREFERRED` is the default, as
with the `mysql` client: TLS when the server has it, without checking its certificate. Use `VERIFY_IDENTITY` over a
network you do not control, with `ssl-ca=ca.pem` for the CA of the server; without it the roots of the system are
trusted. `ssl-ca` alone means `VERIFY_CA`. The certificates that MySQL makes itself name no host, so they pass `VERIFY_CA` with their `ca.pem` and not
`VERIFY_IDENTITY`.

`LOAD DATA LOCAL INFILE` is refused: the client sends no file.

WebAssembly has no sockets: `connect` is `error.Unsupported`.

## See also

[MySQL](../docs.md#mysql) in the manual, [postgres](postgres.md) and [tls](tls.md).
