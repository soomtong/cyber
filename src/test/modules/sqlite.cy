use os
use sqlite
use time
use t 'test'

t.eq(true, sqlite.version().starts_with('3.'))

db := sqlite.open(':memory:')!
-- Several statements without arguments, as a schema.
t.eq(0, db.exec('''CREATE TABLE users(id INTEGER PRIMARY KEY, name TEXT NOT NULL UNIQUE, age INTEGER, score REAL,
    ok INTEGER, pic BLOB);
    CREATE TABLE pets(id INTEGER PRIMARY KEY, owner INTEGER REFERENCES users(id), name TEXT);''')!)
t.eq(0, db.exec('')!)

-- `?` takes the next argument, `$1` one by its number.
t.eq(1, db.exec('INSERT INTO users(name, age, score, ok, pic) VALUES (?, ?, ?, ?, ?)',
    {.str('ann'), .int(31), .float(1.5), .bool(true), .bytes({1, 2, 0})})!)
t.eq(1, db.last_insert_id())
t.eq(1, db.exec('INSERT INTO users(name, age) VALUES ($2, $1)', {.int(40), .str('bob')})!)
t.eq(2, db.last_insert_id())
t.eq(1, db.exec('INSERT INTO users(name, age) VALUES (?, ?)', {.str('cy'), .null})!)

type User:
    id int
    name str
    age ?int
    score ?float
    ok ?bool

users := db.query(User, 'SELECT id, name, age, score, ok FROM users ORDER BY id')!
t.eq(3, users.len())
t.eq('ann', users[0].name)
t.eq(31, users[0].age.?)
t.eq(1.5, users[0].score.?)
t.eq(true, users[0].ok.?)
t.eq(true, users[1].score == none)
t.eq(true, users[2].age == none)

-- One column, and an integer is a float too.
t.eq(3, db.query_one(int, 'SELECT count(*) FROM users')!)
t.eq(40.0, db.query_one(float, 'SELECT age FROM users WHERE id = 2')!)
t.eq_slice([]str{'ann', 'bob', 'cy'}, db.query(str, 'SELECT name FROM users ORDER BY id')!)
pic := db.query_one([]byte, 'SELECT pic FROM users WHERE id = 1')!
t.eq_slice([]byte{1, 2, 0}, pic)
t.eq(true, db.query_one(?int, 'SELECT age FROM users WHERE id = 3')! == none)
switch db.query_one(sqlite.Value, 'SELECT score FROM users WHERE id = 1')!:
    case .float |f|: t.eq(1.5, f)
    else: panic('not a float')

-- `Row` keeps the names and the values as SQLite stores them.
r := db.query_one(sqlite.Row, 'SELECT id, name, age FROM users WHERE id = ?', {.int(3)})!
t.eq_slice([]str{'id', 'name', 'age'}, r.columns)
switch r.get('name'):
    case .text |s|: t.eq('cy', s)
    else: panic('not text')
switch r.get('age'):
    case .null: pass
    else: panic('not null')

-- A column converts only from its own type.
t.eq(error.Type, db.query(int, 'SELECT name FROM users').unwrap_error())
t.eq('Column `name` is text, not a `int`.', db.last_error().?.message)
t.eq(0, db.last_error().?.code)
t.eq(error.Type, db.query(str, 'SELECT age FROM users WHERE id = 1').unwrap_error())
t.eq(error.Type, db.query(int, 'SELECT age FROM users WHERE id = 3').unwrap_error())
t.eq('Column `age` is NULL, which `int` cannot hold: use `?int`.', db.last_error().?.message)
t.eq(error.Type, db.query(bool, 'SELECT age FROM users WHERE id = 1').unwrap_error())
t.eq('Column `age` is 31, not a `bool` (0 or 1).', db.last_error().?.message)
t.eq(error.Type, db.query(int, 'SELECT id, age FROM users').unwrap_error())
type Missing:
    id int
    email str

t.eq(error.Type, db.query(Missing, 'SELECT id, name FROM users').unwrap_error())
t.eq('The result has no column `email` for the field of `Missing`.', db.last_error().?.message)
t.eq(error.NoRows, db.query_one(int, 'SELECT id FROM users WHERE id = 99').unwrap_error())

-- What SQLite says, with the extended code and the place in the SQL.
t.eq(error.Server, db.exec('INSERT INTO users(name) VALUES (?)', {.str('ann')}).unwrap_error())
t.eq(2067, db.last_error().?.code)
t.eq('UNIQUE constraint failed: users.name (2067)', db.last_error().?.text())
t.eq(error.Server, db.exec('SELEC 1').unwrap_error())
t.eq(1, db.last_error().?.code)
t.eq(0, db.last_error().?.offset.?)
t.eq(error.Server, db.exec('SELECT 1; SELEC 2').unwrap_error())
t.eq(10, db.last_error().?.offset.?)
-- Arguments that do not match the placeholders.
t.eq(error.Server, db.exec('SELECT ?, ?', {.int(1)}).unwrap_error())
t.eq('The statement has more placeholders than arguments.', db.last_error().?.message)
t.eq(error.Server, db.exec('SELECT ?', {.int(1), .int(2)}).unwrap_error())
t.eq('The statement has fewer placeholders than arguments.', db.last_error().?.message)
t.eq(error.Server, db.exec('SELECT :x', {.int(1)}).unwrap_error())
t.eq(error.Server, db.exec('SELECT ?').unwrap_error())
-- A statement with arguments or rows is one statement.
t.eq(error.Server, db.query(int, 'SELECT 1; SELECT 2').unwrap_error())
t.eq(error.Server, db.exec('DELETE FROM pets; DELETE FROM pets', {}).unwrap_error())
t.eq(error.Server, db.query(int, '  ').unwrap_error())
-- A value never changes the SQL.
t.eq(0, db.query(int, 'SELECT id FROM users WHERE name = ?', {.str("x' OR 1=1 --")})!.len())

-- Placeholders that name no argument, or a mix of kinds.
t.eq(error.Server, db.query(int, 'SELECT $0', {.int(1)}).unwrap_error())
t.eq('The placeholder `$0` names no argument: they start at `$1`.', db.last_error().?.message)
t.eq(error.Server, db.query(int, 'SELECT $1_0', {.int(1)}).unwrap_error())
t.eq(error.Server, db.query(int, 'SELECT $1 + ?', {.int(1), .int(2)}).unwrap_error())
t.eq('The statement mixes `?` with numbered placeholders: use one kind.', db.last_error().?.message)
t.eq(error.Server, db.query(int, 'SELECT ?3', {.int(1), .int(2), .int(3)}).unwrap_error())
t.eq('The statement has fewer placeholders than arguments.', db.last_error().?.message)
t.eq(5, db.query_one(int, 'SELECT ?2 - ?1 + ?2', {.int(1), .int(3)})!)
t.eq(4, db.query_one(int, 'SELECT $2 * $2 + $1', {.int(0), .int(2)})!)
-- An error found before the statement runs leaves the database as it was.
t.eq(error.Server, db.exec('INSERT INTO users(name) VALUES (?); DELETE FROM users', {.str('dan')}).unwrap_error())
t.eq(error.Server, db.exec('INSERT INTO users(name) VALUES (?)', {.str('dan'), .int(1)}).unwrap_error())
t.eq(3, db.query_one(int, 'SELECT count(*) FROM users')!)

t.eq(error.Server, db.exec('INSERT INTO pets(owner, name) VALUES (?, ?)', {.int(99), .str('rex')}).unwrap_error())
t.eq(787, db.last_error().?.code)

-- A transaction commits what its function did, and rolls it back on an error.
n := db.transaction(fn(tx &&sqlite.Conn) -> !int:
    _ = tx.exec('INSERT INTO pets(owner, name) VALUES (?, ?)', {.int(1), .str('rex')})!
    t.eq(true, tx.in_transaction())
    return tx.last_insert_id())!
t.eq(1, n)
t.eq(false, db.in_transaction())
res := db.transaction(fn(tx &&sqlite.Conn) -> !int:
    _ = tx.exec('INSERT INTO pets(owner, name) VALUES (?, ?)', {.int(1), .str('max')})!
    return error.Interrupted)
t.eq(error.Interrupted, res.unwrap_error())
t.eq(1, db.query_one(int, 'SELECT count(*) FROM pets')!)
-- A nested one is a savepoint.
_ = db.transaction(fn(tx &&sqlite.Conn) -> !void:
    _ = tx.exec('INSERT INTO pets(owner, name) VALUES (1, ?)', {.str('a')})!
    inner := tx.transaction(fn(tx2 &&sqlite.Conn) -> !void:
        _ = tx2.exec('INSERT INTO pets(owner, name) VALUES (1, ?)', {.str('b')})!
        return error.Interrupted)
    t.eq(error.Interrupted, inner.unwrap_error())
    return)!
t.eq_slice([]str{'rex', 'a'}, db.query(str, 'SELECT name FROM pets ORDER BY id')!)
-- A failed statement that the function handles does not end it.
_ = db.transaction(fn(tx &&sqlite.Conn) -> !void:
    t.eq(error.Server, tx.exec('INSERT INTO users(name) VALUES (?)', {.str('ann')}).unwrap_error())
    _ = tx.exec('INSERT INTO pets(owner, name) VALUES (1, ?)', {.str('c')})!
    return)!
t.eq(3, db.query_one(int, 'SELECT count(*) FROM pets')!)
-- The function may not end the transaction itself.
ended := db.transaction(fn(tx &&sqlite.Conn) -> !void:
    _ = tx.exec('COMMIT')!
    return)
t.eq(error.Server, ended.unwrap_error())
t.eq(false, db.in_transaction())

-- The changes count the rows of the statement, not those of a cascade, and 0 for a schema statement.
_ = db.exec('CREATE TABLE p(id INTEGER PRIMARY KEY); CREATE TABLE ch(p INTEGER REFERENCES p(id) ON DELETE CASCADE)')!
_ = db.exec('INSERT INTO p VALUES (1), (2); INSERT INTO ch VALUES (1), (1), (1)')!
t.eq(1, db.exec('DELETE FROM p WHERE id = ?', {.int(1)})!)
t.eq(0, db.exec('CREATE TABLE q(x)')!)
t.eq(0, db.query_one(int, 'SELECT count(*) FROM ch')!)

-- A `COMMIT` that fails, here for a deferred foreign key, rolls the transaction back.
_ = db.exec('CREATE TABLE d(p INTEGER REFERENCES p(id) DEFERRABLE INITIALLY DEFERRED)')!
bad := db.transaction(fn(tx &&sqlite.Conn) -> !void:
    _ = tx.exec('INSERT INTO d VALUES (99)')!
    return)
t.eq(error.Server, bad.unwrap_error())
t.eq(787, db.last_error().?.code)
t.eq(false, db.in_transaction())
_ = db.transaction(fn(tx &&sqlite.Conn) -> !void:
    _ = tx.exec('INSERT INTO d VALUES (2)')!
    return)!
t.eq(false, db.in_transaction())
t.eq(1, db.query_one(int, 'SELECT count(*) FROM d')!)

-- A closed connection.
db.close()
t.eq(error.Closed, db.exec('SELECT 1').unwrap_error())
db.close()

-- Files: a missing one without `create`, a read-only one, and a lock that another connection holds.
path := os.temp_dir() + '/cyber_sqlite_%{os.pid()}.db'
if os.file_exists(path):
    os.remove_file(path)!
var why2 sqlite.ServerError = {}
t.eq(error.Server, sqlite.open(path, {create: false}, &&why2).unwrap_error())
t.eq(14, why2.code)
a := sqlite.open(path)!
_ = a.exec('CREATE TABLE kv(k TEXT PRIMARY KEY, v TEXT)')!
ro := sqlite.open(path, {readonly: true})!
t.eq(error.Server, ro.exec('INSERT INTO kv VALUES (?, ?)', {.str('a'), .str('b')}).unwrap_error())
t.eq(8, ro.last_error().?.code && 0xff)
_ = a.exec('BEGIN IMMEDIATE')!
b := sqlite.open(path, {busy_timeout: none})!
t.eq(error.Busy, b.exec('INSERT INTO kv VALUES (?, ?)', {.str('a'), .str('b')}).unwrap_error())
t.eq(5, b.last_error().?.code && 0xff)
slow := sqlite.open(path, {busy_timeout: time.millis(50)})!
start := time.monotonic()
t.eq(error.Busy, slow.exec('INSERT INTO kv VALUES (?, ?)', {.str('a'), .str('b')}).unwrap_error())
t.eq(true, (time.monotonic() - start).millis() >= 40)
_ = a.exec('COMMIT')!
t.eq(1, b.exec('INSERT INTO kv VALUES (?, ?)', {.str('a'), .str('b')})!)
t.eq('b', ro.query_one(str, 'SELECT v FROM kv WHERE k = ?', {.str('a')})!)

-- A pool lends connections and keeps the clean ones.
p := sqlite.pool(path)!
begin:
    c := p.get()!
    t.eq(1, c.query_one(int, 'SELECT count(*) FROM kv')!)
t.eq(1, p.stats().idle)
begin:
    c := p.get()!
    -- One in a transaction is closed, not kept.
    _ = c.exec('BEGIN')!
t.eq(0, p.stats().open)
begin:
    c := p.get()!
    t.eq(error.Server, c.exec('SELEC').unwrap_error())
t.eq(1, p.last_error().?.code)
-- Each thread has its own.
fn count_in(pl sqlite.Pool) -> int:
    c := pl.get() !else panic('get')
    return c.query_one(int, 'SELECT count(*) FROM kv') !else panic('query')

t.eq(1, (spawn count_in(p)).await())
p.close()
t.eq(error.Closed, p.get().unwrap_error())
t.eq(error.InvalidArgument, sqlite.pool(path, {}, {size: 0}).unwrap_error())
t.eq(error.InvalidArgument, sqlite.pool(':memory:').unwrap_error())
t.eq(error.InvalidArgument, sqlite.open('a\0b').unwrap_error())

a.close()
b.close()
ro.close()
slow.close()
if os.file_exists(path):
    os.remove_file(path)!

-- WAL: the mode stays in the file, and a reader does not wait for a writer.
wal_path := os.temp_dir() + '/cyber_sqlite_wal_%{os.pid()}.db'
for {'', '-wal', '-shm'} |ext|:
    if os.file_exists(wal_path + ext):
        os.remove_file(wal_path + ext)!
w := sqlite.open(wal_path, {wal: true})!
t.eq('wal', w.query_one(str, 'PRAGMA journal_mode')!)
-- 1 is NORMAL.
t.eq(1, w.query_one(int, 'PRAGMA synchronous')!)
_ = w.exec('CREATE TABLE t(x INTEGER)')!
_ = w.exec('INSERT INTO t VALUES (1)')!
reader := sqlite.open(wal_path, {readonly: true, wal: true})!
-- A writer commits while a reader is in a transaction, which the rollback journal would refuse; the reader keeps its
-- snapshot until it ends.
_ = reader.exec('BEGIN')!
t.eq(1, reader.query_one(int, 'SELECT count(*) FROM t')!)
eager := sqlite.open(wal_path, {busy_timeout: none})!
t.eq(1, eager.exec('INSERT INTO t VALUES (2)')!)
t.eq(1, reader.query_one(int, 'SELECT count(*) FROM t')!)
_ = reader.exec('COMMIT')!
t.eq(2, reader.query_one(int, 'SELECT count(*) FROM t')!)
eager.close()
-- A later connection without the option finds the mode in the file.
later := sqlite.open(wal_path)!
t.eq('wal', later.query_one(str, 'PRAGMA journal_mode')!)
later.close()
reader.close()
w.close()
for {'', '-wal', '-shm'} |ext|:
    if os.file_exists(wal_path + ext):
        os.remove_file(wal_path + ext)!

-- A read-only connection leaves a database in the rollback journal as it is.
plain_path := os.temp_dir() + '/cyber_sqlite_plain_%{os.pid()}.db'
begin:
    made := sqlite.open(plain_path)!
    _ = made.exec('CREATE TABLE t(x INTEGER)')!
    ro2 := sqlite.open(plain_path, {readonly: true, wal: true})!
    t.eq('delete', ro2.query_one(str, 'PRAGMA journal_mode')!)
os.remove_file(plain_path)!

-- A database in memory cannot use WAL.
var why3 sqlite.ServerError = {}
t.eq(error.Server, sqlite.open(':memory:', {wal: true}, &&why3).unwrap_error())
t.eq('The database cannot use WAL: its journal mode stays `memory`.', why3.message)

--cytest: pass
