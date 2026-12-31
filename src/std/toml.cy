use math
use meta
use time

--| TOML 1.1 documents: parser, conversion to and from Cyber values, and serializer.
--| Sample usage:
--| ```cy
--| use toml
--|
--| type Server:
--|     host str
--|     port int = 8080
--|
--| type Config:
--|     title  str
--|     server Server
--|
--| src := '''
--| title = "demo"
--|
--| [server]
--| host = "example.com"
--| '''
--| cfg := toml.decode(Config, src)!
--| print(cfg.server.port)          --> 8080
--| print(toml.encode(cfg)!)
--| ```

--| Parsing stops with `error.Syntax` when arrays and inline tables nest deeper than this.
const MaxDepth = 256

--| The errors of `parse`. `diag` tells where and why.
type ParseError error:
    --| The input is not valid TOML, or arrays and inline tables nest deeper than `MaxDepth`.
    case Syntax
    --| The input is not valid UTF-8.
    case Unicode

--| The errors of `to`. `diag` tells why and where in the value.
type ConvertError error:
    --| A value of another kind, or a name that is not a case of the enum or choice.
    case Type
    --| A required struct field is missing: one that has no default value and is not an optional.
    case MissingField
    --| A number does not fit the target type, or a date and time is out of the range of `time`.
    case Overflow
    --| A key that no struct field takes, with `DecodeOptions.ignore_unknown` off.
    case UnknownField

--| The errors of `decode`: `ParseError || ConvertError`.
type Error error:
    case Syntax
    case Unicode
    case Type
    case MissingField
    case Overflow
    case UnknownField

--| How `decode` and `to` convert. TOML is typed, so the rules are already strict: a string is not a number, a float is
--| not an integer, and a key does not come twice. Only an integer converts to a float, rounded to the nearest one when it
--| has more digits than the float holds.
type DecodeOptions:
    --| Leaves out a key that no struct field takes and lists it in `diag.unknown`. Off, such a key is
    --| `error.UnknownField` once everything else converted: `diag.path` is the first of `diag.unknown`, which lists all
    --| of them, the keys of a table before those of the tables inside it.
    ignore_unknown bool = true

--| The errors of `encode` and `from`.
type EncodeError error:
    --| TOML cannot hold the value. It is one of these:
    --| - `none` outside a struct field or a `Map`
    --| - an `r64` of 2^63 or more
    --| - a document that is not a table
    --| - in `stringify`, a key twice in a table, or a time or an offset out of range
    case Type

--| A time of day without an offset. `nsec` is below 1 second.
type LocalTime:
    with Display
    hour   int
    minute int
    second int = 0
    nsec   int = 0

--| A date and time of day without an offset.
type LocalDateTime:
    with Display
    date time.Date
    time LocalTime

--| A date and time of day at an offset in minutes east of UTC. TOML's range is wider than the range of
--| `time.DateTime` at both ends, see `to_time`.
type OffsetDateTime:
    with Display
    local  LocalDateTime
    offset int

--| A TOML value.
type Value enum:
    case str    str
    case int    int
    case float  float
    case bool   bool
    case datetime       OffsetDateTime
    case local_datetime LocalDateTime
    case local_date     time.Date
    case local_time     LocalTime
    case array  []Value
    case table  Table

--| A key and its value.
type Entry:
    key   str
    value Value

--| A TOML table. Entries keep the order of the document and keys are unique.
type Table:
    entries []Entry = {}

--| Where and why parsing or a conversion failed. `line` and `col` start at 1, and `col` counts bytes.
--| `to` and `decode` set two more fields:
--| - `path` is the place of the value that did not convert, such as `$.servers[1].port`.
--| - `unknown` lists the keys of the document that no struct field took, such as `$.server.prot`. With it, a script
--|   can refuse a misspelled setting.
type Diag:
    msg     str = ''
    line    int = 0
    col     int = 0
    pos     int = 0
    path    str = ''
    unknown []str = {}

-- Values.

fn (&LocalTime) text() -> str:
    var buf []byte = {}
    put2(&&buf, self.hour)
    buf.append(byte(':'))
    put2(&&buf, self.minute)
    buf.append(byte(':'))
    put2(&&buf, self.second)
    if self.nsec > 0 and self.nsec < 1000000000:
        frac := (1000000000 + self.nsec).fmt()[1..].trim_right('0')
        buf.append(byte('.'))
        buf.append(frac.span())
    return str(buf)

fn (&LocalDateTime) text() -> str:
    return self.date.format() + 'T' + self.time.text()

fn (&OffsetDateTime) text() -> str:
    if self.offset == 0:
        return self.local.text() + 'Z'
    var buf []byte = {}
    buf.append(self.local.text().span())
    buf.append(byte(if (self.offset < 0) '-' else '+'))
    a := if (self.offset < 0) -self.offset else self.offset
    put2(&&buf, a / 60)
    buf.append(byte(':'))
    put2(&&buf, a % 60)
    return str(buf)

--| Returns the instant as a `time.DateTime` at the same offset. Returns `error.Range` on the first and the last day
--| of TOML's range, which `time` leaves out.
fn (&OffsetDateTime) to_time() -> time.RangeError!time.DateTime:
    d := self.local.date
    t := self.local.time
    return time.datetime(d.year(), d.month(), d.day(), t.hour, t.minute, t.second, t.nsec, self.offset)

--| Returns the `OffsetDateTime` of a `time.DateTime`, at the same offset.
fn offset_datetime(d time.DateTime) -> OffsetDateTime:
    return {local: {date: d.date(), time: {hour: d.hour(), minute: d.minute(), second: d.second(), nsec: d.nanosecond()}}, offset: d.offset()}

--| Returns the number of entries.
fn (&Table) len() -> int:
    return self.entries.len()

--| Returns the position of `key` in `entries`.
fn (&Table) index_of(key str) -> ?int:
    for 0..self.entries.len() |i|:
        if self.entries[i].key == key:
            return i
    return none

fn (&Table) contains(key str) -> bool:
    if self.index_of(key) |i|:
        return true
    return false

fn (&Table) get(key str) -> ?Value:
    if self.index_of(key) |i|:
        return self.entries[i].value
    return none

--| Sets the value of `key`. An existing key keeps its position.
fn (&&Table) set(key str, value Value):
    if self.index_of(key) |i|:
        self.entries[i].value = value
        return
    self.entries.append(Entry{key: key, value: value})

--| Removes `key` and returns whether it was present.
fn (&&Table) remove(key str) -> bool:
    if self.index_of(key) |i|:
        self.entries.remove(i)
        return true
    return false

fn (&Table) keys() -> []str:
    var res []str = {}
    for self.entries |e|:
        res.append(e.key)
    return res

--| Returns the value of `key` in a table. Panics when the value is not a table or has no such key. Use `get` for a key
--| that may be missing.
fn (&Value) @index(key str) -> Value:
    if self.get(key) |v|:
        return v
    panic('No key `%{key}` in %{self.kind()}.')

--| Returns the element at `idx` of an array. Panics when the value is not an array or `idx` is out of bounds.
fn (&Value) @index(idx int) -> Value:
    if self.at(idx) |v|:
        return v
    panic('No element %{idx} in %{self.kind()}.')

--| Returns the value of `key` in a table.
fn (&Value) get(key str) -> ?Value:
    switch self.*:
        case .table |t|:
            return t.get(key)
        else:
            return none

--| Returns the element at `idx` of an array.
fn (&Value) at(idx int) -> ?Value:
    switch self.*:
        case .array |a|:
            if idx >= 0 and idx < a.len():
                return a[idx]
            return none
        else:
            return none

--| Returns the number of elements of an array or entries of a table, otherwise 0.
fn (&Value) len() -> int:
    switch self.*:
        case .array |a|:
            return a.len()
        case .table |t|:
            return t.len()
        else:
            return 0

fn (&Value) as_str() -> ?str:
    switch self.*:
        case .str |s|:
            return s
        else:
            return none

--| Returns an `int` value. A `float` is not converted.
fn (&Value) as_int() -> ?int:
    switch self.*:
        case .int |i|:
            return i
        else:
            return none

--| Returns a number as a `float`, converting an `int`.
fn (&Value) as_float() -> ?float:
    switch self.*:
        case .int |i|:
            return float(i)
        case .float |f|:
            return f
        else:
            return none

fn (&Value) as_bool() -> ?bool:
    switch self.*:
        case .bool |b|:
            return b
        else:
            return none

fn (&Value) as_array() -> ?[]Value:
    switch self.*:
        case .array |a|:
            return a
        else:
            return none

fn (&Value) as_table() -> ?Table:
    switch self.*:
        case .table |t|:
            return t
        else:
            return none

--| Returns the TOML type name: `string`, `integer`, `float`, `bool`, `datetime`, `datetime-local`, `date-local`,
--| `time-local`, `array` or `table`. These are the names of the `toml-test` suite.
fn (&Value) kind() -> str:
    switch self.*:
        case .str: return 'string'
        case .int: return 'integer'
        case .float: return 'float'
        case .bool: return 'bool'
        case .datetime: return 'datetime'
        case .local_datetime: return 'datetime-local'
        case .local_date: return 'date-local'
        case .local_time: return 'time-local'
        case .array: return 'array'
        case .table: return 'table'

--| Returns whether two values are equal. They must have the same kind (`1` is not `1.0`) and the same value.
--| Tables compare by their key sets and values, regardless of key order. Arrays compare element by element.
--| Two `nan` are equal here.
fn (&Value) eq(other Value) -> bool:
    if self.kind() != other.kind():
        return false
    switch self.*:
        case .str |s|:
            return s == other.as_str().?
        case .int |i|:
            return i == other.as_int().?
        case .float |f|:
            o := other.as_float().?
            if math.is_nan(f):
                return math.is_nan(o)
            return f == o
        case .bool |b|:
            return b == other.as_bool().?
        case .datetime |d|:
            switch other:
                case .datetime |o|:
                    return d.text() == o.text()
                else:
                    return false
        case .local_datetime |d|:
            switch other:
                case .local_datetime |o|:
                    return d.text() == o.text()
                else:
                    return false
        case .local_date |d|:
            switch other:
                case .local_date |o|:
                    return d == o
                else:
                    return false
        case .local_time |t|:
            switch other:
                case .local_time |o|:
                    return t.text() == o.text()
                else:
                    return false
        case .array |a|:
            o := other.as_array().?
            if a.len() != o.len():
                return false
            for 0..a.len() |i|:
                if !a[i].eq(o[i]):
                    return false
            return true
        case .table |a|:
            o := other.as_table().?
            if a.len() != o.len():
                return false
            if a.len() <= 16:
                for a.entries |e|:
                    ov := o.get(e.key) ?else:
                        return false
                    if !e.value.eq(ov):
                        return false
                return true
            -- With many keys, look them up in an index of the other table, so that the comparison is not quadratic.
            var at Map[str, int] = {}
            for o.entries |i, e|:
                at[e.key] = i
            for a.entries |e|:
                i := at.get(e.key) ?else:
                    return false
                if !e.value.eq(o.entries[i].value):
                    return false
            return true

-- Parsing.

--| Parses a TOML document. Returns `error.Syntax` for a malformed document and `error.Unicode` for input that is not
--| UTF-8.
fn parse(src str) -> ParseError!Table:
    var diag Diag = {}
    return parse(src, &&diag)

--| Parses a TOML document. On failure, `diag` tells where and why.
fn parse(src str, diag &&Diag) -> ParseError!Table:
    diag.* = {}
    if !str.is_utf8(src.span()):
        p := Parser{src: src, pos: bad_utf8_at(src)}
        p.msg = 'The input is not valid UTF-8.'
        p.report(diag)
        return error.Unicode
    -- Skip a byte order mark at the start. Editors on Windows may write one.
    p := Parser{src: src, pos: if (src.starts_with('\xef\xbb\xbf')) 3 else 0}
    p.document() !else |err|:
        p.report(diag)
        return err
    return p.build_table(0)

--| Returns the position of the first byte that is not part of a UTF-8 character.
-fn bad_utf8_at(src str) -> int:
    i := 0
    while i < src.len():
        c := src[i]
        n := if (c < 0x80) 1 else if (c >> 5 == 6) 2 else if (c >> 4 == 14) 3 else if (c >> 3 == 30) 4 else 0
        if n == 0 or i + n > src.len() or !str.is_utf8(src[i..i+n].span()):
            return i
        i += n
    return src.len()

-- A node of the document being built. While the parser walks keys, it looks up and extends tables by their index in
-- `nodes`. The `Value` tree is made at the end.
-const KTable = 0
-const KArrayOfTables = 1
-const KArray = 2
-const KLeaf = 3

-type Node:
    kind     int
    leaf     Value = Value.bool(false)
    keys     []str = {}
    kids     []int = {}
    -- Set for a table defined by a header, or by the dotted keys of a section that has ended. No header or dotted key
    -- in another place can define it again.
    explicit bool = false
    -- Set for an inline table or an array value, and for everything in it. Nothing can be added to it.
    frozen   bool = false
    -- Where it was defined, for messages.
    pos      int = 0

-type Parser:
    src     str
    pos     int = 0
    msg     str = ''
    nodes   []Node = {}
    -- The tables made by the dotted keys of the current section.
    pending []int = {}
    depth   int = 0
    -- The keys of the tables that are too large for a linear search, as `table:key`.
    index   Map[str, int] = {}
    -- The header of the current section, for messages.
    section str = ''

fn (&Parser) line_of(pos int) -> int:
    line := 1
    for 0..pos |i|:
        if self.src[i] == '\n':
            line += 1
    return line

fn (&&Parser) report(diag &&Diag):
    diag.msg = self.msg
    diag.pos = self.pos
    line := 1
    line_start := 0
    for 0..self.pos |i|:
        if self.src[i] == '\n':
            line += 1
            line_start = i + 1
    diag.line = line
    diag.col = self.pos - line_start + 1

fn (&&Parser) fail(msg str) -> ParseError:
    self.msg = msg
    return error.Syntax

fn (&&Parser) fail_at(pos int, msg str) -> ParseError:
    self.pos = pos
    self.msg = msg
    return error.Syntax

fn (&Parser) peek() -> byte:
    if self.pos < self.src.len():
        return self.src[self.pos]
    return 0

fn (&Parser) peek_at(off int) -> byte:
    if self.pos + off < self.src.len():
        return self.src[self.pos + off]
    return 0

fn (&Parser) at_end() -> bool:
    return self.pos >= self.src.len()

fn (&Parser) found() -> str:
    if self.pos < self.src.len():
        return describe(self.src[self.pos])
    return 'the end of input'

fn (&&Parser) skip_ws():
    while self.pos < self.src.len():
        c := self.src[self.pos]
        if c == ' ' or c == '\t':
            self.pos += 1
        else:
            return

--| Consumes a line break, `\n` or `\r\n`, and returns whether there was one.
fn (&&Parser) newline() -> ParseError!bool:
    c := self.peek()
    if c == '\n':
        self.pos += 1
        return true
    if c == '\r':
        if self.peek_at(1) == '\n':
            self.pos += 2
            return true
        return self.fail('A carriage return must be followed by a line feed.')
    return false

--| Skips a comment at `#` up to the end of its line.
fn (&&Parser) comment() -> ParseError!void:
    self.pos += 1
    while self.pos < self.src.len():
        c := self.src[self.pos]
        if c == '\n' or (c == '\r' and self.peek_at(1) == '\n'):
            return
        if is_control(c):
            return self.fail('A comment cannot contain %{describe(c)}.')
        self.pos += 1

--| Skips white space, comments and line breaks, as arrays and inline tables allow.
fn (&&Parser) skip_space() -> ParseError!void:
    while:
        self.skip_ws()
        if self.peek() == '#':
            self.comment()!
        if !self.newline()!:
            return

--| Ends a line after a key/value pair or a header. White space and a comment may come before the line break or the end
--| of the input.
fn (&&Parser) end_line(what str) -> ParseError!void:
    self.skip_ws()
    if self.peek() == '#':
        self.comment()!
    if self.at_end():
        return
    if !self.newline()!:
        return self.fail('Expected the end of the line after %{what}, found %{self.found()}.')

fn (&&Parser) document() -> ParseError!void:
    self.nodes.append(Node{kind: KTable, explicit: true})
    cur := 0
    while:
        self.skip_ws()
        if self.at_end():
            return
        c := self.peek()
        if c == '#':
            self.comment()!
            if !self.at_end():
                _ = self.newline()!
            continue
        if self.newline()!:
            continue
        if c == '[':
            cur = self.header()!
            self.end_line('a table header')!
        else:
            self.keyval(cur, false)!
            self.end_line('a value')!

-- Tables.

fn (&Parser) find(t int, key str) -> ?int:
    node := &self.nodes[t]
    if node.keys.len() >= 16:
        return self.index.get('%{t}:%{key}')
    for 0..node.keys.len() |i|:
        if node.keys[i] == key:
            return node.kids[i]
    return none

fn (&&Parser) add_node(n Node) -> int:
    self.nodes.append(n)
    return self.nodes.len() - 1

fn (&&Parser) add_kid(t int, key str, kid int):
    n := self.nodes[t].keys.len()
    self.nodes[t].keys.append(key)
    self.nodes[t].kids.append(kid)
    if n == 15:
        for 0..16 |i|:
            self.index['%{t}:%{self.nodes[t].keys[i]}'] = self.nodes[t].kids[i]
    else n > 15:
        self.index['%{t}:%{key}'] = kid

--| Freezes a node and what is in it. An inner array or inline table was already frozen when it closed. It is not
--| walked again, since that would cost the size of the inner values at each level of nesting.
fn (&&Parser) freeze(i int):
    self.nodes[i].frozen = true
    for 0..self.nodes[i].kids.len() |k|:
        kid := self.nodes[i].kids[k]
        if !self.nodes[kid].frozen:
            self.freeze(kid)

--| Describes what a node is, for a message about defining it again.
fn (&Parser) what(i int) -> str:
    n := &self.nodes[i]
    line := self.line_of(n.pos)
    switch n.kind:
        case KTable:
            if n.frozen:
                return 'an inline table defined at line %{line}'
            return 'a table defined at line %{line}'
        case KArrayOfTables:
            return 'an array of tables defined at line %{line}'
        case KArray:
            return 'an array defined at line %{line}'
        else:
            return 'a value defined at line %{line}'

--| Marks the tables in `pending` as defined. The dotted keys of the section that now ends made them.
fn (&&Parser) end_section():
    for self.pending |i|:
        self.nodes[i].explicit = true
    self.pending = {}

--| Parses `[a.b]` or `[[a.b]]` and returns the table that the following pairs go to.
fn (&&Parser) header() -> ParseError!int:
    self.end_section()
    start := self.pos
    aot := self.peek_at(1) == '['
    self.pos += if (aot) 2 else 1
    self.skip_ws()
    keys := self.key()!
    self.skip_ws()
    if aot:
        if self.peek() != ']' or self.peek_at(1) != ']':
            return self.fail('Expected `]]` to end the header, found %{self.found()}.')
        self.pos += 2
    else:
        if self.peek() != ']':
            return self.fail('Expected `]` to end the header, found %{self.found()}.')
        self.pos += 1
    name := join_keys(keys)
    self.section = name
    t := 0
    for 0..keys.len() - 1 |i|:
        if self.find(t, keys[i]) |idx|:
            kind := self.nodes[idx].kind
            if self.nodes[idx].frozen:
                return self.fail_at(start, '`%{join_keys(keys[0..i+1])}` is %{self.what(idx)}, which cannot be extended.')
            if kind == KTable:
                t = idx
            else kind == KArrayOfTables:
                t = self.nodes[idx].kids[self.nodes[idx].kids.len() - 1]
            else:
                return self.fail_at(start, '`%{join_keys(keys[0..i+1])}` is %{self.what(idx)}, not a table.')
        else:
            idx := self.add_node(Node{kind: KTable, pos: start})
            self.add_kid(t, keys[i], idx)
            t = idx
    last := keys[keys.len() - 1]
    if aot:
        if self.find(t, last) |idx|:
            if self.nodes[idx].kind != KArrayOfTables:
                return self.fail_at(start, '`%{name}` is %{self.what(idx)}, not an array of tables.')
            elem := self.add_node(Node{kind: KTable, explicit: true, pos: start})
            self.nodes[idx].kids.append(elem)
            return elem
        arr := self.add_node(Node{kind: KArrayOfTables, explicit: true, pos: start})
        self.add_kid(t, last, arr)
        elem := self.add_node(Node{kind: KTable, explicit: true, pos: start})
        self.nodes[arr].kids.append(elem)
        return elem
    if self.find(t, last) |idx|:
        if self.nodes[idx].kind != KTable or self.nodes[idx].frozen or self.nodes[idx].explicit:
            return self.fail_at(start, '`%{name}` is already %{self.what(idx)}.')
        self.nodes[idx].explicit = true
        self.nodes[idx].pos = start
        return idx
    idx := self.add_node(Node{kind: KTable, explicit: true, pos: start})
    self.add_kid(t, last, idx)
    return idx

--| Parses `key = value` into the table `t`. In an inline table (`inline`), the tables made by dotted keys are not added
--| to the `pending` tables of the section.
fn (&&Parser) keyval(t int, inline bool) -> ParseError!void:
    start := self.pos
    keys := self.key()!
    self.skip_ws()
    if self.peek() != '=':
        return self.fail('Expected `=` after a key, found %{self.found()}.')
    self.pos += 1
    self.skip_ws()
    -- Messages name a table by its whole path: the section's header and the key.
    prefix := if (inline or self.section.len() == 0) '' else self.section + '.'
    cur := t
    for 0..keys.len() - 1 |i|:
        if self.find(cur, keys[i]) |idx|:
            if self.nodes[idx].kind != KTable or self.nodes[idx].frozen:
                return self.fail_at(start, '`%{prefix}%{join_keys(keys[0..i+1])}` is %{self.what(idx)}, which a dotted key cannot extend.')
            if self.nodes[idx].explicit:
                return self.fail_at(start, '`%{prefix}%{join_keys(keys[0..i+1])}` is %{self.what(idx)}: a dotted key cannot add to it here.')
            -- A header can make a table on the way to another one, such as `a.b` for `[a.b.c]`. A dotted key defines
            -- such a table here, and no header can define it after this section.
            if !inline:
                self.pending.append(idx)
            cur = idx
        else:
            idx := self.add_node(Node{kind: KTable, pos: start})
            self.add_kid(cur, keys[i], idx)
            if !inline:
                self.pending.append(idx)
            cur = idx
    last := keys[keys.len() - 1]
    if self.find(cur, last) |idx|:
        return self.fail_at(start, '`%{prefix}%{join_keys(keys)}` is already %{self.what(idx)}.')
    v := self.value()!
    self.nodes[v].pos = start
    self.add_kid(cur, last, v)

--| Parses a key: bare or quoted parts joined by dots.
fn (&&Parser) key() -> ParseError![]str:
    var keys []str = {}
    while:
        self.skip_ws()
        keys.append(self.simple_key()!)
        self.skip_ws()
        if self.peek() != '.':
            return keys
        self.pos += 1

fn (&&Parser) simple_key() -> ParseError!str:
    c := self.peek()
    if c == '"':
        if self.peek_at(1) == '"' and self.peek_at(2) == '"':
            return self.fail('A key cannot be a multi-line string.')
        return self.basic_string()
    if c == '\'':
        if self.peek_at(1) == '\'' and self.peek_at(2) == '\'':
            return self.fail('A key cannot be a multi-line string.')
        return self.literal_string()
    start := self.pos
    while self.pos < self.src.len() and is_bare(self.src[self.pos]):
        self.pos += 1
    if self.pos == start:
        return self.fail('Expected a key, found %{self.found()}.')
    return self.src[start..self.pos]

-- Values.

fn (&&Parser) leaf(v Value) -> int:
    return self.add_node(Node{kind: KLeaf, leaf: v})

fn (&&Parser) value() -> ParseError!int:
    c := self.peek()
    switch c:
        case '"':
            if self.peek_at(1) == '"' and self.peek_at(2) == '"':
                return self.leaf(Value.str(self.ml_basic_string()!))
            return self.leaf(Value.str(self.basic_string()!))
        case '\'':
            if self.peek_at(1) == '\'' and self.peek_at(2) == '\'':
                return self.leaf(Value.str(self.ml_literal_string()!))
            return self.leaf(Value.str(self.literal_string()!))
        case '[':
            return self.array()
        case '{':
            return self.inline_table()
        case 't':
            self.word('true')!
            return self.leaf(Value.bool(true))
        case 'f':
            self.word('false')!
            return self.leaf(Value.bool(false))
        else:
            if is_digit(c):
                if self.digits_at(0, 4) and self.peek_at(4) == '-':
                    return self.leaf(self.date_value()!)
                if self.digits_at(0, 2) and self.peek_at(2) == ':':
                    return self.leaf(Value.local_time(self.time_of_day()!))
                return self.leaf(self.number()!)
            if c == '+' or c == '-' or c == 'i' or c == 'n':
                return self.leaf(self.number()!)
            return self.fail('Expected a value, found %{self.found()}.')

fn (&&Parser) word(w str) -> ParseError!void:
    if self.src[self.pos..].starts_with(w):
        self.pos += w.len()
        return
    return self.fail('Expected a value, found %{self.found()}.')

fn (&&Parser) enter() -> ParseError!void:
    self.depth += 1
    if self.depth > MaxDepth:
        return self.fail('Arrays and inline tables nest deeper than %{MaxDepth} levels.')

fn (&&Parser) array() -> ParseError!int:
    self.enter()!
    arr := self.add_node(Node{kind: KArray, pos: self.pos})
    self.pos += 1
    while:
        self.skip_space()!
        if self.peek() == ']':
            break
        v := self.value()!
        self.nodes[arr].kids.append(v)
        self.skip_space()!
        c := self.peek()
        if c == ',':
            self.pos += 1
        else c == ']':
            break
        else:
            return self.fail('Expected `,` or `]` in an array, found %{self.found()}.')
    self.pos += 1
    self.depth -= 1
    self.freeze(arr)
    return arr

fn (&&Parser) inline_table() -> ParseError!int:
    self.enter()!
    t := self.add_node(Node{kind: KTable, pos: self.pos})
    self.pos += 1
    while:
        self.skip_space()!
        if self.peek() == '}':
            break
        self.keyval(t, true)!
        self.skip_space()!
        c := self.peek()
        if c == ',':
            self.pos += 1
        else c == '}':
            break
        else:
            return self.fail('Expected `,` or `}` in an inline table, found %{self.found()}.')
    self.pos += 1
    self.depth -= 1
    self.freeze(t)
    return t

-- Strings.

fn (&&Parser) basic_string() -> ParseError!str:
    self.pos += 1
    var buf []byte = {}
    while self.pos < self.src.len():
        c := self.src[self.pos]
        if c == '"':
            self.pos += 1
            return str(buf)
        if c == '\\':
            self.escape(&&buf)!
            continue
        if c == '\n' or c == '\r':
            return self.fail('Expected `"` to end the string on its line.')
        if is_control(c):
            return self.fail('A string cannot contain %{describe(c)}, escape it.')
        buf.append(c)
        self.pos += 1
    return self.fail('Expected `"` to end the string, found the end of input.')

fn (&&Parser) literal_string() -> ParseError!str:
    self.pos += 1
    start := self.pos
    while self.pos < self.src.len():
        c := self.src[self.pos]
        if c == '\'':
            res := self.src[start..self.pos]
            self.pos += 1
            return res
        if c == '\n' or c == '\r':
            return self.fail('Expected `\'` to end the string on its line.')
        if is_control(c):
            return self.fail('A literal string cannot contain %{describe(c)}.')
        self.pos += 1
    return self.fail('Expected `\'` to end the string, found the end of input.')

--| Ends a multi-line string at a run of `q` quotes: up to two quotes of the run belong to the string.
--| Returns whether the string ended.
fn (&&Parser) ml_end(q byte, buf &&[]byte) -> ParseError!bool:
    n := 0
    while self.peek_at(n) == q:
        n += 1
    if n < 3:
        for 0..n:
            buf.append(q)
        self.pos += n
        return false
    if n > 5:
        return self.fail('A multi-line string can end with at most two quotes before its delimiter.')
    for 0..n - 3:
        buf.append(q)
    self.pos += n
    return true

fn (&&Parser) ml_basic_string() -> ParseError!str:
    self.pos += 3
    _ = self.newline()!
    var buf []byte = {}
    while self.pos < self.src.len():
        c := self.src[self.pos]
        if c == '"':
            if self.ml_end('"', &&buf)!:
                return str(buf)
            continue
        if c == '\\':
            -- A backslash at the end of a line trims the line break and the white space after it.
            p := self.pos + 1
            while p < self.src.len() and (self.src[p] == ' ' or self.src[p] == '\t'):
                p += 1
            if p < self.src.len() and (self.src[p] == '\n' or self.src[p] == '\r'):
                self.pos = p
                while:
                    self.skip_ws()
                    if !self.newline()!:
                        break
                continue
            self.escape(&&buf)!
            continue
        if self.newline()!:
            buf.append(byte('\n'))
            continue
        if is_control(c):
            return self.fail('A string cannot contain %{describe(c)}, escape it.')
        buf.append(c)
        self.pos += 1
    return self.fail('Expected `"""` to end the string, found the end of input.')

fn (&&Parser) ml_literal_string() -> ParseError!str:
    self.pos += 3
    _ = self.newline()!
    var buf []byte = {}
    while self.pos < self.src.len():
        c := self.src[self.pos]
        if c == '\'':
            if self.ml_end('\'', &&buf)!:
                return str(buf)
            continue
        if self.newline()!:
            buf.append(byte('\n'))
            continue
        if is_control(c):
            return self.fail('A literal string cannot contain %{describe(c)}.')
        buf.append(c)
        self.pos += 1
    return self.fail('Expected `\'\'\'` to end the string, found the end of input.')

--| Reads `n` hex digits as a number. Returns -1 when one of them is not a hex digit.
fn (&Parser) hex_at(off int, n int) -> int:
    res := 0
    for 0..n |i|:
        d := hex_val(self.peek_at(off + i))
        if d < 0:
            return -1
        res = res * 16 + d
    return res

--| Parses an escape at `\` into `buf`.
fn (&&Parser) escape(buf &&[]byte) -> ParseError!void:
    c := self.peek_at(1)
    switch c:
        case 'b': buf.append(byte(0x08))
        case 't': buf.append(byte('\t'))
        case 'n': buf.append(byte('\n'))
        case 'f': buf.append(byte(0x0c))
        case 'r': buf.append(byte('\r'))
        case 'e': buf.append(byte(0x1b))
        case '"': buf.append(byte('"'))
        case '\\': buf.append(byte('\\'))
        case 'x', 'u', 'U':
            n := if (c == 'x') 2 else if (c == 'u') 4 else 8
            cp := self.hex_at(2, n)
            if cp < 0:
                return self.fail('Expected %{n} hex digits after `\\%{str.init_rune(int(c))}`.')
            if (cp >= 0xd800 and cp <= 0xdfff) or cp > 0x10ffff:
                return self.fail('`\\%{str.init_rune(int(c))}%{self.src[self.pos+2..self.pos+2+n]}` is not a Unicode scalar value.')
            buf.append(str.init_rune(cp).span())
            self.pos += 2 + n
            return
        else:
            if self.pos + 1 >= self.src.len():
                return self.fail('Expected an escape after `\\`, found the end of input.')
            self.pos += 1
            return self.fail('Unknown escape `\\%{str.init_rune(int(c))}`.')
    self.pos += 2

-- Numbers, dates and times.

fn (&Parser) digits_at(off int, n int) -> bool:
    for 0..n |i|:
        if !is_digit(self.peek_at(off + i)):
            return false
    return true

--| Reads `n` digits as a number.
fn (&&Parser) num(n int, what str) -> ParseError!int:
    if !self.digits_at(0, n):
        return self.fail('Expected %{n} digits for the %{what}, found %{self.found()}.')
    res := 0
    for 0..n |i|:
        res = res * 10 + int(self.src[self.pos + i] - '0')
    self.pos += n
    return res

fn (&&Parser) expect(c byte, what str) -> ParseError!void:
    if self.peek() != c:
        return self.fail('Expected `%{str.init_rune(int(c))}` in %{what}, found %{self.found()}.')
    self.pos += 1

fn (&&Parser) date_value() -> ParseError!Value:
    start := self.pos
    year := self.num(4, 'year')!
    self.expect('-', 'a date')!
    month := self.num(2, 'month')!
    self.expect('-', 'a date')!
    day := self.num(2, 'day')!
    date := time.date(year, month, day) !else:
        return self.fail_at(start, 'The date `%{self.src[start..start+10]}` does not exist.')
    c := self.peek()
    is_time := c == 'T' or c == 't' or (c == ' ' and self.digits_at(1, 2) and self.peek_at(3) == ':')
    if !is_time:
        return Value.local_date(date)
    self.pos += 1
    t := self.time_of_day()!
    local := LocalDateTime{date: date, time: t}
    c2 := self.peek()
    if c2 == 'Z' or c2 == 'z':
        self.pos += 1
        return Value.datetime({local: local, offset: 0})
    if c2 == '+' or c2 == '-':
        off_start := self.pos
        self.pos += 1
        h := self.num(2, 'offset hour')!
        self.expect(':', 'an offset')!
        m := self.num(2, 'offset minute')!
        if h > 23 or m > 59:
            return self.fail_at(off_start, 'The offset `%{self.src[off_start..self.pos]}` is out of range.')
        off := h * 60 + m
        return Value.datetime({local: local, offset: if (c2 == '-') -off else off})
    return Value.local_datetime(local)

fn (&&Parser) time_of_day() -> ParseError!LocalTime:
    start := self.pos
    hour := self.num(2, 'hour')!
    self.expect(':', 'a time')!
    minute := self.num(2, 'minute')!
    second := 0
    nsec := 0
    if self.peek() == ':':
        self.pos += 1
        second = self.num(2, 'second')!
        if self.peek() == '.':
            self.pos += 1
            if !is_digit(self.peek()):
                return self.fail('Expected a digit after `.` in a time, found %{self.found()}.')
            n := 0
            while is_digit(self.peek()):
                -- Digits past nanoseconds are cut off.
                if n < 9:
                    nsec = nsec * 10 + int(self.peek() - '0')
                    n += 1
                self.pos += 1
            while n < 9:
                nsec *= 10
                n += 1
    if hour > 23 or minute > 59 or second > 59:
        return self.fail_at(start, 'The time `%{self.src[start..self.pos]}` is out of range.')
    return {hour: hour, minute: minute, second: second, nsec: nsec}

fn (&&Parser) number() -> ParseError!Value:
    start := self.pos
    while self.pos < self.src.len() and is_number_char(self.src[self.pos]):
        self.pos += 1
    tok := self.src[start..self.pos]
    v := number_value(tok) ?else:
        self.pos = start
        if tok.len() == 0:
            return self.fail('Expected a value, found %{self.found()}.')
        return self.fail('`%{tok}` is not a valid number.')
    return v

--| Parses a TOML integer or float. Returns `none` when `tok` is neither, or when an integer does not fit `int`.
-fn number_value(tok str) -> ?Value:
    if tok.len() == 0:
        return none
    neg := tok[0] == '-'
    signed := tok[0] == '-' or tok[0] == '+'
    s := if (signed) tok[1..] else tok
    if s == 'inf':
        return Value.float(if (neg) math.neginf else math.inf)
    if s == 'nan':
        return Value.float(math.nan)
    if s.len() > 2 and s[0] == '0' and (s[1] == 'x' or s[1] == 'o' or s[1] == 'b'):
        if signed:
            return none
        base := if (s[1] == 'x') 16 else if (s[1] == 'o') 8 else 2
        digits := s[2..]
        if !underscores_ok(digits):
            return none
        var acc int = 0
        for 0..digits.len() |i|:
            c := digits[i]
            if c == '_':
                continue
            d := hex_val(c)
            if d < 0 or d >= base:
                return none
            -- `int` holds up to 2^63 - 1.
            if acc > (9223372036854775807 - d) / base:
                return none
            acc = acc * base + d
        return Value.int(acc)
    -- Decimal: an integer part, then a fraction and an exponent.
    i := 0
    while i < s.len() and (is_digit(s[i]) or s[i] == '_'):
        i += 1
    int_part := s[0..i]
    if !underscores_ok(int_part) or !all_digits_or_underscores(int_part):
        return none
    if int_part.len() > 1 and int_part[0] == '0':
        return none
    is_float := false
    if i < s.len() and s[i] == '.':
        i += 1
        f_start := i
        while i < s.len() and (is_digit(s[i]) or s[i] == '_'):
            i += 1
        if !underscores_ok(s[f_start..i]):
            return none
        is_float = true
    if i < s.len() and (s[i] == 'e' or s[i] == 'E'):
        i += 1
        if i < s.len() and (s[i] == '+' or s[i] == '-'):
            i += 1
        e_start := i
        while i < s.len() and (is_digit(s[i]) or s[i] == '_'):
            i += 1
        if !underscores_ok(s[e_start..i]):
            return none
        is_float = true
    if i != s.len():
        return none
    var clean str = tok
    if tok.contains('_'):
        clean = tok.replace('_', '')
    if clean[0] == '+':
        clean = clean[1..]
    if is_float:
        return Value.float(float(clean))
    n := int.parse(clean) !else:
        return none
    return Value.int(n)

--| Whether `s` is not empty and every `_` in it is single and between two other characters. The caller checks the
--| digits.
-fn underscores_ok(s str) -> bool:
    if s.len() == 0 or s[0] == '_' or s[s.len() - 1] == '_':
        return false
    for 1..s.len() |i|:
        if s[i] == '_' and s[i - 1] == '_':
            return false
    return true

-fn all_digits_or_underscores(s str) -> bool:
    for 0..s.len() |i|:
        if !is_digit(s[i]) and s[i] != '_':
            return false
    return true

-fn is_number_char(c byte) -> bool:
    return is_digit(c) or (c >= 'a' and c <= 'z') or (c >= 'A' and c <= 'Z') or c == '_' or c == '.' or c == '+' or c == '-'

-fn is_digit(c byte) -> bool:
    return c >= '0' and c <= '9'

-fn is_bare(c byte) -> bool:
    return is_digit(c) or (c >= 'a' and c <= 'z') or (c >= 'A' and c <= 'Z') or c == '_' or c == '-'

--| Returns whether TOML allows `c` only as an escape: a control character other than tab, or DEL.
-fn is_control(c byte) -> bool:
    return (c < 0x20 and c != '\t') or c == 0x7f

-fn hex_val(c byte) -> int:
    if c >= '0' and c <= '9':
        return int(c - '0')
    if c >= 'a' and c <= 'f':
        return int(c - 'a') + 10
    if c >= 'A' and c <= 'F':
        return int(c - 'A') + 10
    return -1

--| Returns a readable name for a byte in an error message.
-fn describe(c byte) -> str:
    if c >= 0x20 and c < 0x7f:
        return '`' + str.init_rune(int(c)) + '`'
    return 'byte 0x' + hex2(c)

-fn hex2(c byte) -> str:
    digits := '0123456789abcdef'
    return digits[int(c) >> 4..(int(c) >> 4) + 1] + digits[int(c) && 15..(int(c) && 15) + 1]

-fn put2(buf &&[]byte, n int):
    if n >= 0 and n < 10:
        buf.append(byte('0'))
    buf.append(n.fmt().span())

--| Joins key parts as a TOML dotted key, quoting a part that is not bare.
-fn join_keys(keys [&]str) -> str:
    var buf []byte = {}
    for keys |i, k|:
        if i > 0:
            buf.append(byte('.'))
        put_key(&&buf, k)
    return str(buf)

-- Building values.

fn (&Parser) build(i int) -> Value:
    n := &self.nodes[i]
    switch n.kind:
        case KLeaf:
            return n.leaf
        case KTable:
            return Value.table(self.build_table(i))
        else:
            var arr []Value = {}
            for n.kids |k|:
                arr.append(self.build(k))
            return Value.array(arr)

fn (&Parser) build_table(i int) -> Table:
    n := &self.nodes[i]
    var t Table = {}
    for 0..n.keys.len() |k|:
        t.entries.append(Entry{key: n.keys[k], value: self.build(n.kids[k])})
    return t

-- Conversion to Cyber values.

--| Parses a TOML document and converts it to `T`, see `to`.
fn decode(%T type, src str) -> Error!T:
    var diag Diag = {}
    return decode(T, src, &&diag)

--| Parses a TOML document and converts it to `T`. On failure, `diag` tells where and why. `diag.unknown` lists the
--| keys that no struct field took.
fn decode(%T type, src str, diag &&Diag) -> Error!T:
    return decode(T, src, {}, diag)

--| Parses a TOML document and converts it to `T` with `opts`, such as `{ignore_unknown: false}` to refuse a misspelled
--| setting.
fn decode(%T type, src str, opts DecodeOptions) -> Error!T:
    var diag Diag = {}
    return decode(T, src, opts, &&diag)

--| `decode` with options. On failure, `diag` tells where and why.
fn decode(%T type, src str, opts DecodeOptions, diag &&Diag) -> Error!T:
    t := parse(src, diag)!
    return to(T, Value.table(t), opts, diag)

--| Converts a `Value` to `T`, the reverse of `from`. `T` can be one of these types:
--| - `bool`
--| - an integer: a number out of range is `error.Overflow`
--| - a float: an `int` converts too
--| - `str`, `Value` or `Table`
--| - a slice, or a `Map` with `str` keys
--| - a struct
--| - an optional: a missing key is `none`
--| - an enum, from the case name
--| - a choice, from `"case"` or `{case = payload}`
--| - `time.DateTime`, from an offset date and time
--| - `time.Date`, from a local date
--| - `OffsetDateTime`, `LocalDateTime` or `LocalTime`
--|
--| A struct field must be present unless it has a default value or is an optional. A missing key takes the default
--| value of the field, or `none` for an optional without one. Keys that are not fields are left out and listed in
--| `diag.unknown`.
fn to(%T type, v Value) -> ConvertError!T:
    var diag Diag = {}
    return to(T, v, &&diag)

--| Converts a `Value` to `T`. On failure, `diag.msg` tells why and `diag.path` where, such as `$.servers[1].port`.
fn to(%T type, v Value, diag &&Diag) -> ConvertError!T:
    return to(T, v, {}, diag)

--| Converts a `Value` to `T` with `opts`.
fn to(%T type, v Value, opts DecodeOptions) -> ConvertError!T:
    var diag Diag = {}
    return to(T, v, opts, &&diag)

--| `to` with options. On failure, `diag.msg` tells why and `diag.path` where.
fn to(%T type, v Value, opts DecodeOptions, diag &&Diag) -> ConvertError!T:
    diag.msg, diag.path = '', ''
    diag.unknown = {}
    diag.line, diag.col, diag.pos = 0, 0, 0
    res := to_ref(T, &v, '$', diag) !else |err|:
        diag.path = '$' + diag.path
        return err
    if !opts.ignore_unknown and diag.unknown.len() > 0:
        diag.path = diag.unknown[0]
        diag.msg = 'No field of the struct takes the key.'
        return error.UnknownField
    return res

-fn mismatch(diag &&Diag, expected str, v &Value) -> ConvertError:
    diag.msg = 'Expected %{expected}, found %{v.kind()}.'
    return error.Type

-fn to_ref(%T type, v &Value, at str, diag &&Diag) -> ConvertError!T:
    #if T == Value:
        return v.*
    #else T == Table:
        switch v.*:
            case .table |t|:
                return t
            else:
                return mismatch(diag, 'a table', v)
    #else T == bool:
        switch v.*:
            case .bool |b|:
                return b
            else:
                return mismatch(diag, 'a bool', v)
    #else T == str:
        switch v.*:
            case .str |s|:
                return s
            else:
                return mismatch(diag, 'a string', v)
    #else T == float:
        switch v.*:
            case .int |i|:
                return float(i)
            case .float |f|:
                return f
            else:
                return mismatch(diag, 'a number', v)
    #else T == f32:
        switch v.*:
            case .int |i|:
                return f32(float(i))
            case .float |f|:
                r := f32(f)
                if math.is_finite(f) and !math.is_finite(float(r)):
                    diag.msg = 'The number `%{f}` does not fit `f32`.'
                    return error.Overflow
                return r
            else:
                return mismatch(diag, 'a number', v)
    #else T == time.DateTime:
        switch v.*:
            case .datetime |d|:
                r := d.to_time() !else:
                    diag.msg = '`%{d.text()}` is out of the range of `time.DateTime`.'
                    return error.Overflow
                return r
            else:
                return mismatch(diag, 'a datetime', v)
    #else T == time.Date:
        switch v.*:
            case .local_date |d|:
                return d
            else:
                return mismatch(diag, 'a date-local', v)
    #else T == OffsetDateTime:
        switch v.*:
            case .datetime |d|:
                return d
            else:
                return mismatch(diag, 'a datetime', v)
    #else T == LocalDateTime:
        switch v.*:
            case .local_datetime |d|:
                return d
            else:
                return mismatch(diag, 'a datetime-local', v)
    #else T == LocalTime:
        switch v.*:
            case .local_time |t|:
                return t
            else:
                return mismatch(diag, 'a time-local', v)
    #else type.is_instance_of(T, Slice):
        switch v.*:
            case .array |a|:
                var res T = {}
                #Elem := type.of(res[0])
                for 0..a.len() |i|:
                    elem := to_ref(Elem, &a[i], at + '[%{i}]', diag) !else |err|:
                        diag.path = '[%{i}]' + diag.path
                        return err
                    res.append(elem)
                return res
            else:
                return mismatch(diag, 'an array', v)
    #else type.is_instance_of(T, Map):
        switch v.*:
            case .table |t|:
                var res T = {}
                #if type.of(res.keys()[0]) != str:
                    meta.error('`toml.to` supports a `Map` with `str` keys, found `' + type.name(T) + '`.')
                #Elem := type.of(res[''])
                for t.entries |e|:
                    elem := to_ref(Elem, &e.value, at + key_path(e.key), diag) !else |err|:
                        diag.path = key_path(e.key) + diag.path
                        return err
                    res[e.key] = elem
                return res
            else:
                return mismatch(diag, 'a table', v)
    #else:
        #switch type.info(T):
            #case .int |info|:
                i := v.as_int() ?else:
                    return mismatch(diag, 'an integer', v)
                #if info.bits < 64:
                    if i < -(1 << (info.bits - 1)) or i >= (1 << (info.bits - 1)):
                        diag.msg = 'The number `%{i}` does not fit `%{type.name(T)}`.'
                        return error.Overflow
                return T(i)
            #case .raw |info|:
                i := v.as_int() ?else:
                    return mismatch(diag, 'an integer', v)
                #if info.bits < 64:
                    if i < 0 or i >= (1 << info.bits):
                        diag.msg = 'The number `%{i}` does not fit `%{type.name(T)}`.'
                        return error.Overflow
                #else:
                    if i < 0:
                        diag.msg = 'The number `%{i}` does not fit `%{type.name(T)}`.'
                        return error.Overflow
                return T(i)
            #case .option |info|:
                payload := to_ref(info.child, v, at, diag)!
                return payload
            #case .enum:
                s := v.as_str() ?else:
                    return mismatch(diag, 'a string', v)
                #for 0..meta.enum_values(T).len() |i|:
                    begin:
                        #Case := meta.enum_values(T)[i]
                        if s == #{meta.enum_case(Case).name}:
                            return Case
                diag.msg = '`%{s}` is not a case of `%{type.name(T)}`.'
                return error.Type
            #case .choice:
                switch v.*:
                    case .str |s|:
                        #for 0..meta.enum_values(T.Tag).len() |i|:
                            begin:
                                #Tag := meta.enum_values(T.Tag)[i]
                                #if meta.CasePayload[T, Tag] == void:
                                    if s == #{meta.enum_case(Tag).name}:
                                        return meta.access(T, meta.enum_name_eval(Tag))
                        diag.msg = '`%{s}` is not a case of `%{type.name(T)}` without a payload.'
                        return error.Type
                    case .table |t|:
                        if t.len() != 1:
                            diag.msg = 'Expected a table with one key for `%{type.name(T)}`, found %{t.len()} keys.'
                            return error.Type
                        key := t.entries[0].key
                        #for 0..meta.enum_values(T.Tag).len() |i|:
                            begin:
                                #Tag := meta.enum_values(T.Tag)[i]
                                #if meta.CasePayload[T, Tag] != void:
                                    if key == #{meta.enum_case(Tag).name}:
                                        payload := to_ref(meta.CasePayload[T, Tag], &t.entries[0].value, at + key_path(key), diag) !else |err|:
                                            diag.path = key_path(key) + diag.path
                                            return err
                                        return meta.init_choice(T, Tag, payload)
                        diag.msg = '`%{key}` is not a case of `%{type.name(T)}` with a payload.'
                        return error.Type
                    else:
                        return mismatch(diag, 'a string or a table', v)
            #case .struct |info|:
                switch v.*:
                    case .table |t|:
                        -- Fields are initialized one by one. When one fails, it and the rest get zero values
                        -- so that `res` is whole and is destructed as usual.
                        -- A missing key takes the field's default value (`x int = 3`) when it has one.
                        -- The keys that no field takes are listed first, so that a misspelled key shows also when
                        -- a field fails, and a table's own keys come before those of the tables inside it.
                        for t.entries |e|:
                            known := false
                            #for 0..info.fields.len() |i|:
                                if e.key == #{info.fields[i].name}:
                                    known = true
                            if !known:
                                diag.unknown.append(at + key_path(e.key))
                        var res T = undef
                        #for 0..info.fields.len() |i|:
                            begin:
                                #field := info.fields[i]
                                #has_default := meta.has_field_default(T, field.name)
                                if #{has_default} and !t.contains(#{field.name}):
                                    #if has_default:
                                        @ptr_init(*meta.access(res, field.name), meta.field_default(T, field.name))
                                else:
                                    elem := field_to(field.type, &t, #{field.name}, at, diag) !else |err|:
                                        #for i..info.fields.len() |j|:
                                            #rest := info.fields[j]
                                            @ptr_init(*meta.access(res, rest.name), zero(rest.type))
                                        return err
                                    @ptr_init(*meta.access(res, field.name), elem)
                        return res
                    else:
                        return mismatch(diag, 'a table', v)
            #else:
                meta.error('`toml.to` does not support `' + type.name(T) + '`.')

--| Returns a value of a type that `to` supports, to fill a struct that failed part way.
-fn zero(%T type) -> T:
    #if T == Value:
        return Value.bool(false)
    #else T == Table:
        return Table{}
    #else T == bool:
        return false
    #else T == str:
        return ''
    #else T == float:
        return 0.0
    #else T == f32:
        return f32(0.0)
    #else T == time.DateTime:
        return time.datetime(1970, 1, 1, 0, 0, 0) !else:
            panic('1970-01-01 is in range.')
    #else T == time.Date:
        return epoch_date()
    #else T == LocalTime:
        return LocalTime{hour: 0, minute: 0}
    #else T == LocalDateTime:
        return LocalDateTime{date: epoch_date(), time: {hour: 0, minute: 0}}
    #else T == OffsetDateTime:
        return OffsetDateTime{local: {date: epoch_date(), time: {hour: 0, minute: 0}}, offset: 0}
    #else type.is_instance_of(T, Slice):
        var res T = {}
        return res
    #else type.is_instance_of(T, Map):
        var res T = {}
        return res
    #else:
        #switch type.info(T):
            #case .int:
                return T(0)
            #case .raw:
                return T(0)
            #case .option:
                return none
            #case .enum:
                return #{meta.enum_values(T)[0]}
            #case .choice:
                #Tag := meta.enum_values(T.Tag)[0]
                #if meta.CasePayload[T, Tag] == void:
                    return meta.access(T, meta.enum_name_eval(Tag))
                #else:
                    return meta.init_choice(T, Tag, zero(meta.CasePayload[T, Tag]))
            #case .struct |info|:
                var res T = undef
                #for 0..info.fields.len() |i|:
                    #field := info.fields[i]
                    @ptr_init(*meta.access(res, field.name), zero(field.type))
                return res
            #else:
                meta.error('`toml.to` does not support `' + type.name(T) + '`.')

-fn epoch_date() -> time.Date:
    return time.date(1970, 1, 1) !else:
        panic('1970-01-01 is in range.')

--| Converts the key `name` of `t` to the field type `T`. A missing key is `none` for an optional field.
-fn field_to(%T type, t &Table, name str, at str, diag &&Diag) -> ConvertError!T:
    idx := t.index_of(name) ?else:
        #if type.is_instance_of(T, Option):
            return none
        #else:
            diag.msg = 'Missing the key `%{name}`.'
            return error.MissingField
    res := to_ref(T, &t.entries[idx].value, at + key_path(name), diag) !else |err|:
        diag.path = key_path(name) + diag.path
        return err
    return res

--| Returns `.key` for a bare key and `."key"` for another one.
-fn key_path(key str) -> str:
    var buf []byte = {}
    buf.append(byte('.'))
    put_key(&&buf, key)
    return str(buf)

-- Conversion from Cyber values.

--| Converts a Cyber value to a `Value`. These types convert:
--| - `bool`, integers, floats, `str`, `Value` and `Table`
--| - slices and `Array`
--| - `Map` with `str` keys, sorted by key
--| - structs, with the fields in declaration order and without the optional fields that are `none`
--| - optionals
--| - enums, as the case name
--| - choices, as `"case"` without a payload and `{case = payload}` with one
--| - `time.DateTime`, `time.Date`, `OffsetDateTime`, `LocalDateTime` and `LocalTime`
--|
--| TOML has no null, so `none` in an array or alone is `error.Type`.
--| Pass a borrow for a value that cannot be copied, such as a `Map`: `toml.from(&map)`.
fn from(x %T) -> EncodeError!Value:
    #switch type.info(T):
        #case .borrow:
            return from_ref(x)
        #else:
            return from_ref(&x)

-fn from_ref(x &%T) -> EncodeError!Value:
    #if T == Value:
        return x.*
    #else T == Table:
        return Value.table(x.*)
    #else T == bool:
        return Value.bool(x.*)
    #else T == str:
        return Value.str(x.*)
    #else T == float:
        return Value.float(x.*)
    #else T == f32:
        return Value.float(float(x.*))
    #else T == time.DateTime:
        return Value.datetime(offset_datetime(x.*))
    #else T == time.Date:
        return Value.local_date(x.*)
    #else T == OffsetDateTime:
        return Value.datetime(x.*)
    #else T == LocalDateTime:
        return Value.local_datetime(x.*)
    #else T == LocalTime:
        return Value.local_time(x.*)
    #else type.is_instance_of(T, Slice) or type.is_instance_of(T, Array):
        var arr []Value = {}
        for 0..x.len() |i|:
            arr.append(from_ref(&x[i])!)
        return Value.array(arr)
    #else type.is_instance_of(T, Map):
        keys := x.keys()
        keys.sort()
        var t Table = {}
        for keys |k|:
            elem := x[k]
            #if type.is_instance_of(type.of(elem), Option):
                if meta.is_none(&elem):
                    continue
            t.entries.append(Entry{key: k, value: from_ref(&elem)!})
        return Value.table(t)
    #else:
        #switch type.info(T):
            #case .int:
                return Value.int(int(x.*))
            #case .raw:
                if int(x.*) < 0:
                    return error.Type
                return Value.int(int(x.*))
            #case .struct |info|:
                var t Table = {}
                #for 0..info.fields.len() |i|:
                    begin:
                        #field := info.fields[i]
                        #if type.is_instance_of(field.type, Option):
                            if !meta.is_none(&meta.access(x, field.name)):
                                t.entries.append(Entry{key: #{field.name}, value: from_ref(&meta.access(x, field.name))!})
                        #else:
                            t.entries.append(Entry{key: #{field.name}, value: from_ref(&meta.access(x, field.name))!})
                return Value.table(t)
            #case .option:
                if meta.is_none(x):
                    return error.Type
                payload := meta.access_option_payload(x.*)
                return from_ref(&payload)
            #case .enum:
                return Value.str(meta.enum_name(x.*))
            #case .choice:
                switch meta.choice_tag(x.*):
                    #for meta.enum_values(T.Tag) |Tag|:
                        case Tag:
                            #if meta.CasePayload[T, Tag] != void:
                                payload := meta.access_choice_case(x.*, Tag)
                                var t Table = {}
                                t.set(#{meta.enum_case(Tag).name}, from_ref(&payload)!)
                                return Value.table(t)
                            #else:
                                return Value.str(#{meta.enum_case(Tag).name})
            #else:
                meta.error('`toml.from` does not support `' + type.name(T) + '`.')

-- Writing.

--| Returns a TOML document for a Cyber value, see `from`. The value must convert to a table, such as a struct or a
--| `Map`. Comments and the layout of a document that was read are not kept.
fn encode(x %T) -> EncodeError!str:
    #switch type.info(T):
        #case .borrow:
            v := from_ref(x)!
        #else:
            v := from_ref(&x)!
    t := v.as_table() ?else:
        return error.Type
    return stringify(t)

--| Returns a TOML document. The plain keys of a table come first, then its tables as `[a.b]` sections and its arrays
--| of tables as `[[a.c]]` sections. A table in an array of other values is written inline.
--| Returns `error.Type` when a table made by hand holds what a document cannot: a key twice in a table, or a time or
--| an offset out of range.
fn stringify(t Table) -> EncodeError!str:
    var buf []byte = {}
    write_section(&&buf, t, '', false)!
    return str(buf)

-fn check_keys(t &Table) -> EncodeError!void:
    n := t.entries.len()
    if n <= 16:
        for 1..n |i|:
            for 0..i |j|:
                if t.entries[i].key == t.entries[j].key:
                    return error.Type
        return
    var seen Set[str] = {}
    for t.entries |e|:
        if seen.contains(e.key):
            return error.Type
        seen.add(e.key)

-fn check_time(t &LocalTime) -> EncodeError!void:
    if t.hour < 0 or t.hour > 23 or t.minute < 0 or t.minute > 59 or t.second < 0 or t.second > 59:
        return error.Type
    if t.nsec < 0 or t.nsec >= 1000000000:
        return error.Type

--| Whether a value is written as a section: a table, or a non-empty array of tables.
-fn is_section(v &Value) -> bool:
    switch v.*:
        case .table:
            return true
        case .array |a|:
            if a.len() == 0:
                return false
            for a |e|:
                if e.as_table() == none:
                    return false
            return true
        else:
            return false

-fn write_section(buf &&[]byte, t Table, path str, header bool) -> EncodeError!void:
    check_keys(&t)!
    if header:
        has_plain := t.len() == 0
        for t.entries |e|:
            if !is_section(&e.value):
                has_plain = true
        if has_plain:
            if buf.len() > 0:
                buf.append(byte('\n'))
            buf.append(('[' + path + ']\n').span())
    for t.entries |e|:
        if !is_section(&e.value):
            put_key(buf, e.key)
            buf.append(' = '.span())
            put_value(buf, e.value)!
            buf.append(byte('\n'))
    for t.entries |e|:
        if !is_section(&e.value):
            continue
        var kb []byte = {}
        put_key(&&kb, e.key)
        sub := if (path.len() == 0) str(kb) else path + '.' + str(kb)
        switch e.value:
            case .table |s|:
                write_section(buf, s, sub, true)!
            case .array |a|:
                for a |elem|:
                    if buf.len() > 0:
                        buf.append(byte('\n'))
                    buf.append(('[[' + sub + ']]\n').span())
                    write_section(buf, elem.as_table().?, sub, false)!
            else:
                pass

-fn put_key(buf &&[]byte, key str):
    bare := key.len() > 0
    for 0..key.len() |i|:
        if !is_bare(key[i]):
            bare = false
            break
    if bare:
        buf.append(key.span())
    else:
        quote(buf, key)

-fn put_value(buf &&[]byte, v Value) -> EncodeError!void:
    switch v:
        case .str |s|:
            quote(buf, s)
        case .int |i|:
            buf.append(i.fmt().span())
        case .float |f|:
            buf.append(fmt_float(f).span())
        case .bool |b|:
            buf.append((if (b) 'true' else 'false').span())
        case .datetime |d|:
            check_time(&d.local.time)!
            if d.offset < -1439 or d.offset > 1439:
                return error.Type
            buf.append(d.text().span())
        case .local_datetime |d|:
            check_time(&d.time)!
            buf.append(d.text().span())
        case .local_date |d|:
            buf.append(d.format().span())
        case .local_time |t|:
            check_time(&t)!
            buf.append(t.text().span())
        case .array |a|:
            buf.append(byte('['))
            for a |i, e|:
                if i > 0:
                    buf.append(', '.span())
                put_value(buf, e)!
            buf.append(byte(']'))
        case .table |t|:
            check_keys(&t)!
            if t.len() == 0:
                buf.append('{}'.span())
                return
            buf.append('{ '.span())
            for t.entries |i, e|:
                if i > 0:
                    buf.append(', '.span())
                put_key(buf, e.key)
                buf.append(' = '.span())
                put_value(buf, e.value)!
            buf.append(' }'.span())

--| Formats a float so that it reads back as the same value and as a float: `1.0`, `0.1`, `1e+300`, `inf`, `nan`.
-fn fmt_float(x float) -> str:
    if math.is_nan(x):
        return 'nan'
    if math.is_inf(x):
        return if (x < 0) '-inf' else 'inf'
    a := x.abs()
    var s str = a.fmt()
    if a != 0 and (a < 1e-6 or a >= 1e21):
        -- Shortest digits with an exponent, as `json` writes them.
        var digits str = ''
        var exp int = 0
        if a >= 1:
            int_len := s.index('.') ?else s.len()
            digits = s[0..int_len].trim_right('0')
            exp = int_len - 1
        else:
            frac := s[2..]
            zeros := frac.len() - frac.trim_left('0').len()
            digits = frac[zeros..].trim_right('0')
            exp = -(zeros + 1)
        s = digits[0..1]
        if digits.len() > 1:
            s += '.' + digits[1..]
        s += if (exp < 0) 'e-%{-exp}' else 'e+%{exp}'
    else !s.contains('.'):
        s += '.0'
    if x < 0 or (x == 0 and math.copysign(1.0, x) < 0):
        return '-' + s
    return s

--| Writes `s` as a TOML basic string.
-fn quote(buf &&[]byte, s str):
    buf.append(byte('"'))
    start := 0
    for 0..s.len() |i|:
        c := s[i]
        if c >= 0x20 and c != '"' and c != '\\' and c != 0x7f:
            continue
        if i > start:
            buf.append(s[start..i].span())
        start = i + 1
        switch c:
            case '"': buf.append('\\"'.span())
            case '\\': buf.append('\\\\'.span())
            case '\n': buf.append('\\n'.span())
            case '\r': buf.append('\\r'.span())
            case '\t': buf.append('\\t'.span())
            case 0x08: buf.append('\\b'.span())
            case 0x0c: buf.append('\\f'.span())
            else: buf.append(('\\u00' + hex2(c)).span())
    if s.len() > start:
        buf.append(s[start..].span())
    buf.append(byte('"'))
