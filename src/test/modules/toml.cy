use t 'test'
use time
use toml

-- A configuration file into structs: defaults, optionals, arrays of tables, dates, enums, a `Map`.
type Mode enum:
    case dev
    case prod

type Server:
    host str
    port int = 8080
    tls ?bool

type Backup:
    at time.DateTime
    keep i16

type Config:
    title str
    mode Mode
    born time.Date
    servers []Server
    backup Backup
    limits Map[str, int]
    note ?str

src := '''
# A sample.
title = "demo"
mode = "prod"
born = 2024-02-29

[[servers]]
host = "a.example"
port = 443
tls = true

[[servers]]
host = "b.example"
prot = 22

[backup]
at = 2026-12-08T09:30:00+09:00
keep = 7

[limits]
cpu = 2
mem = 1_024
'''
var diag toml.Diag = {}
cfg := toml.decode(Config, src, &&diag)!
t.eq('demo', cfg.title)
t.eq(Mode.prod, cfg.mode)
t.eq('2024-02-29', cfg.born.format())
t.eq(2, cfg.servers.len())
t.eq(443, cfg.servers[0].port)
t.eq(true, cfg.servers[0].tls.?)
t.eq(8080, cfg.servers[1].port)
t.eq(true, cfg.servers[1].tls == none)
t.eq('2026-12-08T09:30:00+09:00', cfg.backup.at.format())
t.eq(1024, cfg.limits['mem'])
t.eq(true, cfg.note == none)
-- A key that no field takes is listed, so that a misspelled setting can be refused.
t.eq({'$.servers[1].prot'}, diag.unknown)

-- `ignore_unknown: false` refuses it, at its path, once the rest converted; `diag.unknown` lists every one.
closed := toml.DecodeOptions{ignore_unknown: false}
t.eq(error.UnknownField, toml.decode(Config, src, closed, &&diag).unwrap_error())
t.eq('$.servers[1].prot', diag.path)
t.eq('No field of the struct takes the key.', diag.msg)
t.eq(0, diag.line)
two := src.replace('keep = 7', 'keep = 7\nkeeep = 8')
t.eq(error.UnknownField, toml.decode(Config, two, closed, &&diag).unwrap_error())
t.eq({'$.servers[1].prot', '$.backup.keeep'}, diag.unknown)
fixed := src.replace('prot = 22\n', '')
t.eq(8080, toml.decode(Config, fixed, closed)!.servers[1].port)
-- A type error comes first.
t.eq(error.Type, toml.decode(Config, src.replace('port = 443', 'port = "443"'), closed).unwrap_error())
t.eq(error.UnknownField, toml.to(Config, toml.Value.table(toml.parse(src)!), closed).unwrap_error())
-- A misspelled required key is listed also when the missing field is the error: the tables seen so far are.
t.eq(error.MissingField, toml.decode(Config, src.replace('title = "demo"', 'titel = "demo"'), closed, &&diag).unwrap_error())
t.eq({'$.titel'}, diag.unknown)
-- A table's own keys come before those of the tables inside it.
t.eq(error.UnknownField, toml.decode(Config, 'zzz = 1\n' + src, closed, &&diag).unwrap_error())
t.eq('$.zzz', diag.path)
t.eq('demo', toml.decode(Config, src, {})!.title)
-- In a struct that is a value of a `Map`.
type Item:
    n int

t.eq(error.UnknownField, toml.decode(Map[str, Item], '[a]\nn = 1\nq = 2', closed, &&diag).unwrap_error())
t.eq('$.a.q', diag.path)
-- A `Diag` used again starts empty.
_ = toml.to(Item, toml.Value.table(toml.parse('n = 1')!), &&diag)!
t.eq('', diag.msg)

-- Conversion errors tell where.
t.eq(error.Type, toml.decode(Config, src.replace('port = 443', 'port = "443"'), &&diag).unwrap_error())
t.eq('$.servers[0].port', diag.path)
t.eq('Expected an integer, found string.', diag.msg)
t.eq(error.MissingField, toml.decode(Server, 'port = 1', &&diag).unwrap_error())
t.eq(error.Overflow, toml.decode(Backup, 'at = 2026-01-01T00:00:00Z\nkeep = 40000', &&diag).unwrap_error())
t.eq('$.keep', diag.path)
-- `time.DateTime` leaves out the first and the last day of TOML's range: `toml.OffsetDateTime` holds them.
t.eq(error.Overflow, toml.decode(Backup, 'at = 0001-01-01T00:00:00Z\nkeep = 1', &&diag).unwrap_error())
edge := toml.parse('at = 0001-01-01T00:00:00Z')!
t.eq('0001-01-01T00:00:00Z', toml.to(toml.OffsetDateTime, edge.get('at').?)!.text())

-- Syntax errors tell the line and the first definition.
t.eq(error.Syntax, toml.parse('a = 1\n[t]\nb = 2\n[t]\n', &&diag).unwrap_error())
t.eq(4, diag.line)
t.eq('`t` is already a table defined at line 2.', diag.msg)
t.eq(error.Syntax, toml.parse('a = 1\na = 2', &&diag).unwrap_error())
t.eq('`a` is already a value defined at line 1.', diag.msg)
t.eq(error.Syntax, toml.parse('x = {a = 1}\n[x.b]\n', &&diag).unwrap_error())
t.eq(error.Syntax, toml.parse('n = 9223372036854775808', &&diag).unwrap_error())
t.eq('`9223372036854775808` is not a valid number.', diag.msg)
t.eq(error.Unicode, toml.parse('a = 1\nb = "\xff"', &&diag).unwrap_error())
t.eq(2, diag.line)
t.eq(6, diag.col)
-- A table that a header made on the way (`a.b` of `[a.b.c]`) and a dotted key then extended can not get a header.
t.eq(error.Syntax, toml.parse('[a.b.c]\n[a]\nb.x = 1\n[a.b]\ny = 2\n', &&diag).unwrap_error())
t.eq(4, diag.line)
-- Messages name the whole path of a dotted key.
t.eq(error.Syntax, toml.parse('[a.b.c]\n[a]\nb.c.x = 1', &&diag).unwrap_error())
t.eq('`a.b.c` is a table defined at line 1: a dotted key cannot add to it here.', diag.msg)
-- A `Diag` is cleared by each call.
_ = toml.parse('ok = 1', &&diag)!
t.eq('', diag.msg)
t.eq(0, diag.line)
-- A byte order mark at the start is left out.
t.eq(1, toml.parse('\xef\xbb\xbfa = 1')!.get('a').?.as_int().?)

-- TOML 1.1: inline tables over lines with a trailing comma, `\x` and `\e`, times without seconds.
doc := toml.parse('''
point = {
    x = 1, # first
    y = 2,
}
esc = "\\x41\\e"
at = 07:30
''')!
v := toml.Value.table(doc)
t.eq(2, v['point']['y'].as_int().?)
t.eq('A\x1b', v['esc'].as_str().?)
t.eq('07:30:00', toml.to(toml.LocalTime, v['at'])!.text())

-- Value access: kinds and lookups.
t.eq('time-local', v['at'].kind())
t.eq(true, v.get('none') == none)
t.eq(true, v['point'].at(0) == none)

-- encode: plain keys first, then sections; `none` fields are left out; keys that are not bare are quoted.
type Out:
    name str
    sizes []int
    ratio float
    owner ?str
    server Server
    extra Map[str, str]

out := Out{name: 'a "b"', sizes: {1, 2}, ratio: 1.0, owner: none, server: {host: 'h', port: 1, tls: none}, extra: {'two words': 'x'}}
text := toml.encode(out)!
t.eq('''name = "a \\"b\\""
sizes = [1, 2]
ratio = 1.0

[server]
host = "h"
port = 1

[extra]
"two words" = "x"
''', text)

-- encode and decode go round.
back := toml.decode(Config, toml.encode(&cfg)!)!
t.eq(cfg.servers[1].host, back.servers[1].host)
t.eq(cfg.backup.at, back.backup.at)
t.eq(cfg.born, back.born)
t.eq(cfg.limits['cpu'], back.limits['cpu'])

-- Floats are written so that they read back as floats.
fl := toml.parse(toml.stringify(toml.parse('a = 1e300\nb = -0.0\nc = inf\nd = nan\ne = 2.0\nf = 1e-7')!)!)!
t.eq('a = 1e+300\nb = -0.0\nc = inf\nd = nan\ne = 2.0\nf = 1e-7\n', toml.stringify(fl)!)

-- A value made by hand that a document can not hold is refused.
var bad toml.Table = {}
bad.entries.append({key: 't', value: toml.Value.local_time({hour: 24, minute: 0})})
t.eq(error.Type, toml.stringify(bad).unwrap_error())
var twice toml.Table = {}
twice.entries.append({key: 'a', value: toml.Value.int(1)})
twice.entries.append({key: 'a', value: toml.Value.int(2)})
t.eq(error.Type, toml.stringify(twice).unwrap_error())
t.eq('01:02:03+25:00', toml.OffsetDateTime{local: {date: time.date(2026, 1, 1)!, time: {hour: 1, minute: 2, second: 3}}, offset: 1500}.text()[11..])

-- TOML has no null: `none` in an array, and a document that is not a table, are refused.
t.eq(error.Type, toml.encode(3).unwrap_error())
nums := []?int{1, none}
t.eq(error.Type, toml.from(nums).unwrap_error())

--cytest: pass
