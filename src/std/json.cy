use math
use meta

--| JSON (RFC 8259) values, parser and serializer.
--| `Value` is also the data model of the `toon` module.
--| Sample usage:
--| ```cy
--| use json
--|
--| v := json.parse('{"name": "Ada", "tags": ["a", "b"]}')!
--| print(v['name'].as_str().?)     --> Ada
--| print(v['tags'][1])             --> Value.str('b')
--| print(json.stringify(v))        --> {"name":"Ada","tags":["a","b"]}
--|
--| var diag json.Diag = {}
--| try:
--|     _ = json.parse('[1,', &&diag)!
--| else |err|:
--|     print('%{err} %{diag.line}:%{diag.col} %{diag.msg}')
--| ```

--| Parsing stops with `error.Syntax` when arrays and objects nest deeper than this.
const MaxDepth = 256

--| The errors of `parse`. `diag` tells where and why.
type ParseError error:
    --| The input is not valid JSON, or arrays and objects nest deeper than `MaxDepth`.
    case Syntax
    --| The input is not valid UTF-8.
    case Unicode

--| The errors of `to`. `diag` tells why and where in the value.
type ConvertError error:
    --| A value of another kind, or a name that is not a case of the enum or choice.
    case Type
    --| A required struct field is missing: one that has no default value and is not an optional.
    case MissingField
    --| A number does not fit the target type.
    case Overflow
    --| A member that is not a field of the struct, with `DecodeOptions.ignore_unknown` off.
    case UnknownField

--| The errors of `decode`: `ParseError || ConvertError`.
type Error error:
    case Syntax
    case Unicode
    case Type
    case MissingField
    case Overflow
    case UnknownField

--| A JSON value. `parse` picks the case of a number:
--| - A number without a fraction or an exponent is an `int` when it fits, and a `number` otherwise.
--| - A number with a fraction or an exponent is a `float`. It is a `number` when it is beyond the `float` range or
--|   the parse asks for `ParseOptions{exact: true}`.
type Value enum:
    case null
    case bool   bool
    case int    int
    case float  float
    --| A number kept as its JSON text, without loss. The text must match the JSON number grammar.
    case number str
    case str    str
    case array  []Value
    case object Object

--| An object member.
type Entry:
    key   str
    value Value

--| A JSON object. Entries keep their insertion order and keys are unique.
type Object:
    entries []Entry = {}

--| Options of `parse`.
type ParseOptions:
    --| Keeps every number with a fraction or an exponent as `Value.number` instead of `float`.
    exact bool = false
    --| Refuses an object with a key that it has twice, as `{"a": 1, "a": 2}`, with `error.Syntax`. Without it the last
    --| value wins, and two programs that read the text may not agree on it.
    unique_keys bool = false
    --| Skips `// ...` and `/* ... */` comments where white space may be, as JSONC (the settings of VS Code,
    --| `tsconfig.json`) and Bun's `JSONC` allow. A `//` comment ends at `\n`. A `/*` without its `*/` is
    --| `error.Syntax`.
    comments bool = false
    --| Allows a `,` after the last element of an array or the last member of an object, as JSONC does.
    trailing_commas bool = false

--| How `decode` and `to` convert. The default is lenient, for reading JSON that others wrote; `strict` is for the
--| input of an API, where a value of the wrong kind is the client's mistake.
type DecodeOptions:
    --| Refuses what the lenient rules accept: a number for a `str`, a number written with a fraction or an exponent
    --| (`1.0`, `1e2`) for an integer, and, in `decode`, an object with a key that it has twice. An integer for a float
    --| still converts.
    strict         bool = false
    --| Ignores a member that is not a field of the struct. Off, such a member is `error.UnknownField`.
    ignore_unknown bool = true
    --| `decode` and `decode_lines`: skips comments, as `ParseOptions.comments` does, for a settings file.
    comments       bool = false
    --| `decode` and `decode_lines`: allows a `,` after the last element or member, as `ParseOptions.trailing_commas`
    --| does.
    trailing_commas bool = false

--| Where and why parsing or a conversion failed. `line` and `col` start at 1, and `col` counts bytes.
--| Both are 0 for `error.Unicode`, and when a value did not convert; `decode_lines` then sets `line` to the line of
--| the record.
--| `to` and `decode` set `path` to the place of the value that did not convert, such as `$.users[1].id`.
type Diag:
    msg  str = ''
    line int = 0
    col  int = 0
    pos  int = 0
    path str = ''

--| Returns the number of entries.
fn (&Object) len() -> int:
    return self.entries.len()

--| Returns the position of `key` in `entries`.
fn (&Object) index_of(key str) -> ?int:
    for 0..self.entries.len() |i|:
        if self.entries[i].key == key:
            return i
    return none

fn (&Object) contains(key str) -> bool:
    if self.index_of(key) |i|:
        return true
    return false

fn (&Object) get(key str) -> ?Value:
    if self.index_of(key) |i|:
        return self.entries[i].value
    return none

--| Sets the value of `key`. An existing key keeps its position.
fn (&&Object) set(key str, value Value):
    if self.index_of(key) |i|:
        self.entries[i].value = value
        return
    self.entries.append(Entry{key: key, value: value})

--| Removes `key` and returns whether it was present.
fn (&&Object) remove(key str) -> bool:
    if self.index_of(key) |i|:
        self.entries.remove(i)
        return true
    return false

fn (&Object) keys() -> []str:
    var res []str = {}
    for self.entries |e|:
        res.append(e.key)
    return res

--| Returns the member `key` of an object, or `Value.null` when the value is not an object or has no such key.
fn (&Value) @index(key str) -> Value:
    switch self.*:
        case .object |o|:
            return o.get(key) ?else Value.null
        else:
            return Value.null

--| Returns the element at `idx` of an array, or `Value.null` when the value is not an array or `idx` is out of bounds.
fn (&Value) @index(idx int) -> Value:
    switch self.*:
        case .array |a|:
            if idx >= 0 and idx < a.len():
                return a[idx]
            return Value.null
        else:
            return Value.null

--| Returns the member `key` of an object.
fn (&Value) get(key str) -> ?Value:
    switch self.*:
        case .object |o|:
            return o.get(key)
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

--| Returns the number of elements of an array or entries of an object, otherwise 0.
fn (&Value) len() -> int:
    switch self.*:
        case .array |a|:
            return a.len()
        case .object |o|:
            return o.len()
        else:
            return 0

-fn (&Value) is_number_text() -> bool:
    switch self.*:
        case .number:
            return true
        else:
            return false

fn (&Value) is_null() -> bool:
    switch self.*:
        case .null:
            return true
        else:
            return false

fn (&Value) as_bool() -> ?bool:
    switch self.*:
        case .bool |b|:
            return b
        else:
            return none

--| Returns an `int` value. A `float` is not converted.
fn (&Value) as_int() -> ?int:
    switch self.*:
        case .int |i|:
            return i
        else:
            return none

--| Returns a number as a `float`, converting an `int` and a `number` to the nearest value.
--| A `number` beyond the `float` range returns `none`.
fn (&Value) as_float() -> ?float:
    switch self.*:
        case .int |i|:
            return float(i)
        case .float |f|:
            return f
        case .number |s|:
            f := float(s)
            if math.is_finite(f):
                return f
            return none
        else:
            return none

--| Returns the text of a number in the form of `fmt_number`. The value is an `int`, a finite `float` or a `number`.
--| Any other value gives `none`.
fn (&Value) number_text() -> ?str:
    switch self.*:
        case .int |i|:
            return i.fmt()
        case .float |f|:
            if math.is_finite(f):
                return fmt_float(f)
            return none
        case .number |s|:
            return fmt_number(s)
        else:
            return none

fn (&Value) as_str() -> ?str:
    switch self.*:
        case .str |s|:
            return s
        else:
            return none

fn (&Value) as_array() -> ?[]Value:
    switch self.*:
        case .array |a|:
            return a
        else:
            return none

fn (&Value) as_object() -> ?Object:
    switch self.*:
        case .object |o|:
            return o
        else:
            return none

--| Returns the JSON type name: `null`, `bool`, `number`, `string`, `array` or `object`.
fn (&Value) kind() -> str:
    switch self.*:
        case .null: return 'null'
        case .bool: return 'bool'
        case .int: return 'number'
        case .float: return 'number'
        case .number: return 'number'
        case .str: return 'string'
        case .array: return 'array'
        case .object: return 'object'

--| Returns whether two values are equal in the JSON model.
--| - Numbers compare by value (`1 == 1.0`). When one side is a `number`, both compare by `number_text` (`1e2` equals
--|   `100`).
--| - Objects compare by their key sets and values, regardless of key order.
--| - Arrays compare element by element.
fn (&Value) eq(other Value) -> bool:
    if self.is_number_text() or other.is_number_text():
        a := self.number_text() ?else:
            return false
        b := other.number_text() ?else:
            return false
        return a == b
    switch self.*:
        case .null:
            return other.is_null()
        case .bool |b|:
            if other.as_bool() |o|:
                return b == o
            return false
        case .int |i|:
            if other.as_int() |o|:
                return i == o
            if other.as_float() |o|:
                return float(i) == o
            return false
        case .float |f|:
            if other.as_float() |o|:
                return f == o
            return false
        case .number:
            return false
        case .str |s|:
            if other.as_str() |o|:
                return s == o
            return false
        case .array |a|:
            o := other.as_array() ?else:
                return false
            if a.len() != o.len():
                return false
            for 0..a.len() |i|:
                if !a[i].eq(o[i]):
                    return false
            return true
        case .object |a|:
            o := other.as_object() ?else:
                return false
            if a.len() != o.len():
                return false
            for a.entries |e|:
                ov := o.get(e.key) ?else:
                    return false
                if !e.value.eq(ov):
                    return false
            return true

--| Returns `Value.object` from `entries`.
fn object(entries [&]Entry) -> Value:
    var obj Object = {}
    for entries |e|:
        obj.set(e.key, e.value)
    return Value.object(obj)

--| Returns `Value.array` from `elems`.
fn array(elems [&]Value) -> Value:
    var arr []Value = {}
    arr.append(elems)
    return Value.array(arr)

--| Parses a JSON text. Returns `error.Syntax` for malformed input and `error.Unicode` for input that is not UTF-8.
fn parse(src str) -> ParseError!Value:
    var diag Diag = {}
    return parse(src, &&diag)

--| Parses a JSON text. On failure, `diag` tells where and why.
fn parse(src str, diag &&Diag) -> ParseError!Value:
    return parse(src, ParseOptions{}, diag)

--| Parses a JSON text with options, such as `ParseOptions{exact: true}` to keep every number without loss.
fn parse(src str, opts ParseOptions) -> ParseError!Value:
    var diag Diag = {}
    return parse(src, opts, &&diag)

fn parse(src str, opts ParseOptions, diag &&Diag) -> ParseError!Value:
    diag.path = ''
    if !str.is_utf8(src.span()):
        diag.msg = 'The input is not valid UTF-8.'
        return error.Unicode
    p := Parser{src: src, n: src.len(), exact: opts.exact, unique_keys: opts.unique_keys, comments: opts.comments,
        trailing_commas: opts.trailing_commas}
    -- A UTF-8 byte order mark, which Windows editors write, is not part of the text.
    if src.starts_with('\xef\xbb\xbf'):
        p.pos = 3
    res := p.whole() !else |err|:
        p.report(diag)
        return err
    return res

--| Parses JSON Lines (`.jsonl`, NDJSON): a JSON value on each line, as log files and data exports write them, like
--| Bun's `JSONL.parse`. Lines end with `\n` or `\r\n`. A blank line is skipped, and neither a value nor a `/* */`
--| comment can span lines. A UTF-8 byte order mark at the start is skipped, as `parse` does.
--| On failure `diag.line` is the line in `src`. For a file too large to hold, read it a line at a time with
--| `io.Scanner` and `parse` each line.
fn parse_lines(src str) -> ParseError![]Value:
    var diag Diag = {}
    return parse_lines(src, ParseOptions{}, &&diag)

--| Parses JSON Lines. On failure, `diag` tells where and why.
fn parse_lines(src str, diag &&Diag) -> ParseError![]Value:
    return parse_lines(src, ParseOptions{}, diag)

--| Parses JSON Lines with the options of `parse`, which apply to each line.
fn parse_lines(src str, opts ParseOptions) -> ParseError![]Value:
    var diag Diag = {}
    return parse_lines(src, opts, &&diag)

fn parse_lines(src str, opts ParseOptions, diag &&Diag) -> ParseError![]Value:
    var lines []int = {}
    return parse_lines_at(src, opts, diag, &&lines)

--| Parses JSON Lines and converts each value to `T`, as `decode` does: `decode_lines(Event, text)` for a log of
--| events. On failure `diag.line` is the line in `src`, also when a value did not convert.
fn decode_lines(%T type, src str) -> Error![]T:
    var diag Diag = {}
    return decode_lines(T, src, {}, &&diag)

--| Parses JSON Lines and converts each value to `T`. On failure, `diag` tells where and why.
fn decode_lines(%T type, src str, diag &&Diag) -> Error![]T:
    return decode_lines(T, src, {}, diag)

--| Parses JSON Lines and converts each value to `T` with `opts`.
fn decode_lines(%T type, src str, opts DecodeOptions) -> Error![]T:
    var diag Diag = {}
    return decode_lines(T, src, opts, &&diag)

fn decode_lines(%T type, src str, opts DecodeOptions, diag &&Diag) -> Error![]T:
    var lines []int = {}
    popts := ParseOptions{unique_keys: opts.strict, comments: opts.comments, trailing_commas: opts.trailing_commas}
    values := parse_lines_at(src, popts, diag, &&lines)!
    var res []T = {}
    res.ensure_cap(values.len())
    for values |i, v|:
        res += to(T, v, opts, diag) !else |err|:
            diag.line = lines[i]
            return err
    return res

-- Parses JSON Lines and adds the line of each value to `lines`.
-fn parse_lines_at(src str, opts ParseOptions, diag &&Diag, lines &&[]int) -> ParseError![]Value:
    diag.* = {}
    if !str.is_utf8(src.span()):
        diag.msg = 'The input is not valid UTF-8.'
        return error.Unicode
    var res []Value = {}
    n := src.len()
    start := if (src.starts_with('\xef\xbb\xbf')) 3 else 0
    line := 1
    while start < n:
        end := start + (src[start..].index(byte('\n')) ?else n - start)
        p := Parser{src: src[start..end], n: end - start, exact: opts.exact, unique_keys: opts.unique_keys,
            comments: opts.comments, trailing_commas: opts.trailing_commas, one_line: true}
        p.skip_ws()
        if p.pos < p.n or p.comment_msg.len() > 0:
            v := p.whole() !else |err|:
                p.report(diag)
                diag.line = line
                diag.pos += start
                return err
            res += v
            lines.* += line
        start = end + 1
        line += 1
    return res

--| Returns compact JSON text. NaN and infinite floats become `null`.
fn stringify(v Value) -> str:
    w := Writer{indent: 0}
    w.value(&v, 0)
    return str(w.buf)

--| Returns JSON text with each nested element on its own line, indented by `indent` spaces.
--| `indent` 0 gives compact text.
fn stringify(v Value, indent int) -> str:
    w := Writer{indent: indent}
    w.value(&v, 0)
    return str(w.buf)

--| Returns JSON text for a Cyber value, see `from`.
fn encode(x %T) -> str:
    return stringify(from(x))

--| Converts a Cyber value to a `Value`. These types convert:
--| - `bool`, integers, floats, `str`, `Value` and `Object`
--| - slices and `Array`
--| - `Map` with `str` keys, sorted by key
--| - structs, with the fields in declaration order
--| - optionals: `none` becomes `null`
--| - enums, as the case name
--| - choices, as `"case"` without a payload and `{"case": payload}` with one
--|
--| Pass a borrow for a value that cannot be copied, such as a `Map`: `json.from(&map)`.
fn from(x %T) -> Value:
    #switch type.info(T):
        #case .borrow:
            return from_ref(x)
        #else:
            return from_ref(&x)

-fn from_ref(x &%T) -> Value:
    #if T == Value:
        return x.*
    #else T == Object:
        return Value.object(x.*)
    #else T == bool:
        return Value.bool(x.*)
    #else T == str:
        return Value.str(x.*)
    #else T == float:
        return Value.float(x.*)
    #else T == f32:
        return Value.float(float(x.*))
    #else type.is_instance_of(T, Slice) or type.is_instance_of(T, Array):
        var arr []Value = {}
        for 0..x.len() |i|:
            arr.append(from_ref(&x[i]))
        return Value.array(arr)
    #else type.is_instance_of(T, Map):
        keys := x.keys()
        keys.sort()
        var obj Object = {}
        for keys |k|:
            elem := x[k]
            obj.entries.append(Entry{key: k, value: from_ref(&elem)})
        return Value.object(obj)
    #else:
        #switch type.info(T):
            #case .int:
                return Value.int(int(x.*))
            #case .raw:
                -- An `r64` of 2^63 or more does not fit `int`, so it is kept as number text.
                if int(x.*) < 0:
                    return Value.number(r64(x.*).fmt(.dec))
                return Value.int(int(x.*))
            #case .struct |info|:
                var obj Object = {}
                #for 0..info.fields.len() |i|:
                    #field := info.fields[i]
                    obj.entries.append(Entry{key: #{field.name}, value: from_ref(&meta.access(x, field.name))})
                return Value.object(obj)
            #case .option:
                if meta.is_none(x):
                    return Value.null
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
                                var obj Object = {}
                                obj.set(#{meta.enum_case(Tag).name}, from_ref(&payload))
                                return Value.object(obj)
                            #else:
                                return Value.str(#{meta.enum_case(Tag).name})
            #else:
                meta.error('`json.from` does not support `' + type.name(T) + '`.')

--| Parses a JSON text and converts it to `T`, see `to`.
fn decode(%T type, src str) -> Error!T:
    var diag Diag = {}
    return decode(T, src, {}, &&diag)

--| Parses a JSON text and converts it to `T`. On failure, `diag` tells where and why.
fn decode(%T type, src str, diag &&Diag) -> Error!T:
    return decode(T, src, {}, diag)

--| Parses a JSON text and converts it to `T` with `opts`, such as `{strict: true}` for the body of a request.
fn decode(%T type, src str, opts DecodeOptions) -> Error!T:
    var diag Diag = {}
    return decode(T, src, opts, &&diag)

--| `decode` with options. On failure, `diag` tells where and why.
fn decode(%T type, src str, opts DecodeOptions, diag &&Diag) -> Error!T:
    v := parse(src, ParseOptions{unique_keys: opts.strict, comments: opts.comments, trailing_commas: opts.trailing_commas},
        diag)!
    return to(T, v, opts, diag)

--| Converts a `Value` to `T`, the reverse of `from`. `T` can be one of these types:
--| - `bool`
--| - an integer: a float converts only when it is a whole number, and a number out of range is `error.Overflow`
--| - a float: an `int` converts too
--| - `str`: a number converts to its text, so a large ID reads whole
--| - `Value` or `Object`
--| - a slice, or a `Map` with `str` keys
--| - a struct
--| - an optional: `null` is `none`
--| - an enum, from the case name
--| - a choice, from `"case"` or `{"case": payload}`
--|
--| A struct field must be present unless it has a default value or is an optional. A missing member takes the default
--| value of the field, or `none` for an optional without one. Members that are not fields are ignored.
--|
--| Returns `error.Type` for a value of another kind or an unknown case name, and `error.MissingField` for a missing
--| field. `DecodeOptions` makes the rules stricter.
fn to(%T type, v Value) -> ConvertError!T:
    var diag Diag = {}
    return to(T, v, {}, &&diag)

--| Converts a `Value` to `T`. On failure, `diag.msg` tells why and `diag.path` where, such as `$.users[1].id`.
fn to(%T type, v Value, diag &&Diag) -> ConvertError!T:
    return to(T, v, {}, diag)

--| Converts a `Value` to `T` with `opts`.
fn to(%T type, v Value, opts DecodeOptions) -> ConvertError!T:
    var diag Diag = {}
    return to(T, v, opts, &&diag)

--| `to` with options. On failure, `diag.msg` tells why and `diag.path` where.
fn to(%T type, v Value, opts DecodeOptions, diag &&Diag) -> ConvertError!T:
    diag.path = ''
    diag.line, diag.col, diag.pos = 0, 0, 0
    res := to_ref(T, &v, &opts, diag) !else |err|:
        diag.path = '$' + diag.path
        return err
    return res

-fn to_float(s str, diag &&Diag) -> ConvertError!float:
    f := float(s)
    if !math.is_finite(f):
        diag.msg = 'The number `%{s}` does not fit `float`.'
        return error.Overflow
    return f

-- A finite number beyond the range of `f32` is an error. One that is too small rounds to 0, as in Go.
-fn to_f32(f float, text str, diag &&Diag) -> ConvertError!f32:
    r := f32(f)
    if math.is_finite(f) and !math.is_finite(float(r)):
        diag.msg = 'The number `%{text}` does not fit `f32`.'
        return error.Overflow
    return r

-fn mismatch(diag &&Diag, expected str, v &Value) -> ConvertError:
    diag.msg = 'Expected %{expected}, found %{v.kind()}.'
    return error.Type

-- In strict mode an integer is written without a fraction or an exponent.
-fn strict_whole(v &Value, diag &&Diag) -> ConvertError!void:
    switch v.*:
        case .int:
            return
        case .number |s|:
            if !s.contains('.') and !s.contains('e') and !s.contains('E'):
                return
            diag.msg = 'Expected an integer, found `%{s}`.'
            return error.Type
        case .float:
            -- The text is gone, and `2.0` would print as `2`.
            diag.msg = 'Expected an integer, found a number with a fraction or an exponent.'
            return error.Type
        else:
            return mismatch(diag, 'an integer', v)

--| Returns a whole number as an `int`. A float must have no fraction and fit `int`.
-fn to_whole(v &Value, diag &&Diag) -> ConvertError!int:
    switch v.*:
        case .int |i|:
            return i
        case .number |s|:
            -- `fmt_number` writes an exponent in two cases only: below 1e-6, where the number has a fraction, and from
            -- 1e21, where it is beyond `int`.
            t := fmt_number(s)
            is_small := t.contains('e-') or t.contains('E-')
            has_exp := t.contains('e') or t.contains('E')
            has_frac := t.contains('.')
            if is_small or (has_frac and !has_exp):
                diag.msg = 'Expected an integer, found `%{s}`.'
                return error.Type
            i := int.parse(t) !else:
                diag.msg = 'The number `%{s}` does not fit `int`.'
                return error.Overflow
            return i
        case .float |f|:
            if f >= -9223372036854775808.0 and f < 9223372036854775808.0:
                i := @floatToInt(float, f)
                if float(i) == f:
                    return i
                diag.msg = 'Expected an integer, found `%{fmt_float(f)}`.'
                return error.Type
            if math.is_finite(f):
                diag.msg = 'The number `%{fmt_float(f)}` does not fit `int`.'
                return error.Overflow
            return mismatch(diag, 'an integer', v)
        else:
            return mismatch(diag, 'an integer', v)

--| Returns an `r64` of 2^63 or more, which `to_whole` cannot return as an `int`. Other values give `none`.
-fn to_big_r64(v &Value, diag &&Diag) -> ConvertError!?r64:
    switch v.*:
        case .number |s|:
            t := fmt_number(s)
            if t.len() < 19 or t[0] == '-' or t.contains('.') or t.contains('e') or t.contains('E'):
                return none
            max_div := r64.ones / r64(10)
            var acc r64 = 0
            for 0..t.len() |i|:
                d := r64(t[i] - '0')
                if acc > max_div or (acc == max_div and d > r64(5)):
                    diag.msg = 'The number `%{s}` does not fit `r64`.'
                    return error.Overflow
                acc = acc * r64(10) + d
            if int(acc) < 0:
                return acc
            return none
        case .float |f|:
            if f >= 9223372036854775808.0 and f < 18446744073709551616.0:
                return r64(f)
            return none
        else:
            return none

-fn to_ref(%T type, v &Value, opts &DecodeOptions, diag &&Diag) -> ConvertError!T:
    #if T == Value:
        return v.*
    #else T == Object:
        switch v.*:
            case .object |o|:
                return o
            else:
                return mismatch(diag, 'an object', v)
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
            case .number |s|:
                if opts.strict:
                    return mismatch(diag, 'a string', v)
                return s
            else:
                if opts.strict:
                    return mismatch(diag, 'a string', v)
                -- A number converts to its text, so that a large ID can be read as `str` whatever its size.
                return v.number_text() ?else:
                    return mismatch(diag, 'a string', v)
    #else T == float:
        switch v.*:
            case .int |i|:
                return float(i)
            case .float |f|:
                return f
            case .number |s|:
                return to_float(s, diag)
            else:
                return mismatch(diag, 'a number', v)
    #else T == f32:
        switch v.*:
            case .int |i|:
                return f32(float(i))
            case .float |f|:
                return to_f32(f, fmt_float(f), diag)
            case .number |s|:
                return to_f32(to_float(s, diag)!, s, diag)
            else:
                return mismatch(diag, 'a number', v)
    #else type.is_instance_of(T, Slice):
        switch v.*:
            case .array |a|:
                var res T = {}
                #Elem := type.of(res[0])
                for 0..a.len() |i|:
                    elem := to_ref(Elem, &a[i], opts, diag) !else |err|:
                        diag.path = '[%{i}]' + diag.path
                        return err
                    res.append(elem)
                return res
            else:
                return mismatch(diag, 'an array', v)
    #else type.is_instance_of(T, Map):
        switch v.*:
            case .object |o|:
                var res T = {}
                #if type.of(res.keys()[0]) != str:
                    meta.error('`json.to` supports a `Map` with `str` keys, found `' + type.name(T) + '`.')
                #Elem := type.of(res[''])
                for o.entries |e|:
                    elem := to_ref(Elem, &e.value, opts, diag) !else |err|:
                        diag.path = key_path(e.key) + diag.path
                        return err
                    res[e.key] = elem
                return res
            else:
                return mismatch(diag, 'an object', v)
    #else:
        #switch type.info(T):
            #case .int |info|:
                if opts.strict:
                    strict_whole(v, diag)!
                i := to_whole(v, diag)!
                #if info.bits < 64:
                    if i < -(1 << (info.bits - 1)) or i >= (1 << (info.bits - 1)):
                        diag.msg = 'The number `%{i}` does not fit `%{type.name(T)}`.'
                        return error.Overflow
                return T(i)
            #case .raw |info|:
                if opts.strict:
                    strict_whole(v, diag)!
                #if info.bits == 64:
                    if to_big_r64(v, diag)! |r|:
                        return r
                i := to_whole(v, diag)!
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
                if v.is_null():
                    return none
                payload := to_ref(info.child, v, opts, diag)!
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
                    case .object |o|:
                        if o.len() != 1:
                            diag.msg = 'Expected an object with one member for `%{type.name(T)}`, found %{o.len()} members.'
                            return error.Type
                        key := o.entries[0].key
                        #for 0..meta.enum_values(T.Tag).len() |i|:
                            begin:
                                #Tag := meta.enum_values(T.Tag)[i]
                                #if meta.CasePayload[T, Tag] != void:
                                    if key == #{meta.enum_case(Tag).name}:
                                        payload := to_ref(meta.CasePayload[T, Tag], &o.entries[0].value, opts, diag) !else |err|:
                                            diag.path = key_path(key) + diag.path
                                            return err
                                        return meta.init_choice(T, Tag, payload)
                        diag.msg = '`%{key}` is not a case of `%{type.name(T)}` with a payload.'
                        return error.Type
                    else:
                        return mismatch(diag, 'a string or an object', v)
            #case .struct |info|:
                switch v.*:
                    case .object |o|:
                        -- Fields are initialized one by one. When one fails, it and the rest get zero values
                        -- so that `res` is whole and is destructed as usual.
                        -- A missing member takes the field's default value (`x int = 3`) when it has one.
                        if !opts.ignore_unknown:
                            for o.entries |e|:
                                if !is_field(T, e.key):
                                    diag.msg = 'The member %{quoted_key(e.key)}is not a field of `%{type.name(T)}`.'
                                    diag.path = key_path(e.key)
                                    return error.UnknownField
                        var res T = undef
                        #for 0..info.fields.len() |i|:
                            begin:
                                #field := info.fields[i]
                                #has_default := meta.has_field_default(T, field.name)
                                if #{has_default} and !o.contains(#{field.name}):
                                    #if has_default:
                                        @ptr_init(*meta.access(res, field.name), meta.field_default(T, field.name))
                                else:
                                    elem := field_to(field.type, &o, #{field.name}, opts, diag) !else |err|:
                                        #for i..info.fields.len() |j|:
                                            #rest := info.fields[j]
                                            @ptr_init(*meta.access(res, rest.name), zero(rest.type))
                                        return err
                                    @ptr_init(*meta.access(res, field.name), elem)
                        return res
                    else:
                        return mismatch(diag, 'an object', v)
            #else:
                meta.error('`json.to` does not support `' + type.name(T) + '`.')

-- Whether `name` is a field of the struct `T`.
-fn is_field(%T type, name str) -> bool:
    #switch type.info(T):
        #case .struct |info|:
            #for 0..info.fields.len() |i|:
                if name == #{info.fields[i].name}:
                    return true
            return false
        #else:
            return false

--| Returns a value of a type that `to` supports, to fill a struct that failed part way.
-fn zero(%T type) -> T:
    #if T == Value:
        return Value.null
    #else T == Object:
        return Object{}
    #else T == bool:
        return false
    #else T == str:
        return ''
    #else T == float:
        return 0.0
    #else T == f32:
        return f32(0.0)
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
                meta.error('`json.to` does not support `' + type.name(T) + '`.')

--| Converts the member `name` of `o` to the field type `T`. A missing member is `none` for an optional field.
-fn field_to(%T type, o &Object, name str, opts &DecodeOptions, diag &&Diag) -> ConvertError!T:
    idx := o.index_of(name) ?else:
        #if type.is_instance_of(T, Option):
            return none
        #else:
            diag.msg = 'Missing the field `%{name}`.'
            return error.MissingField
    res := to_ref(T, &o.entries[idx].value, opts, diag) !else |err|:
        diag.path = key_path(name) + diag.path
        return err
    return res

--| Returns `.key` for a plain key and `["key"]` for another one.
-- A key that the input chose, quoted with a space after it for a message, or nothing when it is long or holds a byte
-- that would break the message: `diag.path` shows it in any case.
-fn quoted_key(key str) -> str:
    if key.len() > 64:
        return ''
    for 0..key.len() |i|:
        if key[i] < 0x20 or key[i] == '`' or key[i] == 0x7f:
            return ''
    return '`%{key}` '

-fn key_path(key str) -> str:
    plain := key.len() > 0
    for 0..key.len() |i|:
        c := key[i]
        if !(str.is_ascii_alpha(c) or c == '_' or (i > 0 and str.is_ascii_digit(c))):
            plain = false
            break
    if plain:
        return '.' + key
    var buf []byte = {}
    quote(&&buf, &key)
    return '[' + str(buf) + ']'

--| Formats a finite float in the shortest form that reads back as the same value.
--| Values with `1e-6 <= |x| < 1e21` and 0 use plain decimals without a trailing `.0` (`1.5`, `100`). `-0` becomes `0`.
--| Other values use an exponent (`1e-7`, `1.5e+300`). NaN and infinities are not formatted, see `stringify`.
fn fmt_float(x float) -> str:
    if x == 0:
        return '0'
    a := x.abs()
    -- `float.fmt` gives `100.0` for a value without a fraction. This format writes `100`.
    var s str = a.fmt()
    if s.ends_with('.0'):
        s = s[0..s.len() - 2]
    if a >= 1e-6 and a < 1e21:
        return if (x < 0) '-' + s else s
    var digits str = ''
    var exp int = 0
    if a >= 1:
        -- `s` is an integer: shortest digits padded with zeros.
        int_len := s.index('.') ?else s.len()
        digits = s[0..int_len].trim_right('0')
        exp = int_len - 1
    else:
        -- `s` is `0.000...ddd`.
        frac := s[2..]
        zeros := frac.len() - frac.trim_left('0').len()
        digits = frac[zeros..].trim_right('0')
        exp = -(zeros + 1)
    var out str = if (x < 0) '-' else ''
    out += digits[0..1]
    if digits.len() > 1:
        out += '.' + digits[1..]
    out += if (exp < 0) 'e-%{-exp}' else 'e+%{exp}'
    return out

--| Rewrites a token of the JSON number grammar in the form of `fmt_float`, with all of its digits.
--| - Values with `1e-6 <= |x| < 1e21` and 0 become plain decimals without leading or trailing zeros: `1.50` is `1.5`,
--|   `1e2` is `100` and `-0` is `0`.
--| - Other values become `d.ddde+N`.
--|
--| When the exponent is out of the range of ±1000000000000, the text stays as it is.
fn fmt_number(text str) -> str:
    n := text.len()
    neg := n > 0 and text[0] == '-'
    i := if (neg) 1 else 0
    int_start := i
    while i < n and str.is_ascii_digit(text[i]):
        i += 1
    int_part := text[int_start..i]
    var frac_part str = ''
    if i < n and text[i] == '.':
        i += 1
        frac_start := i
        while i < n and str.is_ascii_digit(text[i]):
            i += 1
        frac_part = text[frac_start..i]
    exp := 0
    if i < n and (text[i] == 'e' or text[i] == 'E'):
        exp = int.parse(text[i+1..]) !else:
            return text
        if exp > 1000000000000 or exp < -1000000000000:
            return text
    all := int_part + frac_part
    lead := all.len() - all.trim_left('0').len()
    digits := all[lead..].trim_right('0')
    if digits.len() == 0:
        return '0'
    -- The value is `d.ddd * 10^e`.
    e := int_part.len() - lead - 1 + exp
    var out str = if (neg) '-' else ''
    if e >= -6 and e < 21:
        if e >= 0:
            if digits.len() <= e + 1:
                out += digits + '0'.repeat(e + 1 - digits.len())
            else:
                out += digits[0..e+1] + '.' + digits[e+1..]
        else:
            out += '0.' + '0'.repeat(-e - 1) + digits
        return out
    out += digits[0..1]
    if digits.len() > 1:
        out += '.' + digits[1..]
    out += if (e < 0) 'e-%{-e}' else 'e+%{e}'
    return out

--| Parses a token of the JSON number grammar, as `parse` does. Returns `none` for any other token.
fn parse_number(text str) -> ?Value:
    return parse_number(text, false)

--| Parses a number token. `exact` keeps a number with a fraction or an exponent as `Value.number`.
fn parse_number(text str, exact bool) -> ?Value:
    p := Parser{src: text, n: text.len(), exact: exact}
    v := p.number() !else:
        return none
    if p.pos != text.len():
        return none
    return v

--| Returns a readable name for a byte in an error message.
-fn describe(c byte) -> str:
    if c >= 0x20 and c < 0x7f:
        return '`' + str.init_rune(int(c)) + '`'
    return 'byte 0x' + hex2(c)

--| Writes `s` as a quoted JSON string to `buf`.
-fn quote(buf &&[]byte, s &str):
    buf.append(byte('"'))
    start := 0
    n := s.len()
    -- `i < n`, so the byte is read through `ptr` without the bounds check of `s[i]`.
    p := s.ptr
    for 0..n |i|:
        c := p[i]
        if c >= 0x20 and c != '"' and c != '\\':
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
    if n > start:
        buf.append(s[start..].span())
    buf.append(byte('"'))

-fn hex2(c byte) -> str:
    digits := '0123456789abcdef'
    return digits[int(c) >> 4..(int(c) >> 4) + 1] + digits[int(c) && 15..(int(c) && 15) + 1]

-type Writer:
    buf    []byte = {}
    indent int

fn (&&Writer) put(s str):
    self.buf.append(s.span())

fn (&&Writer) newline(depth int):
    self.buf.append(byte('\n'))
    for 0..depth * self.indent:
        self.buf.append(byte(' '))

-- `v` is borrowed, so a nested value is not copied on the way down.
fn (&&Writer) value(v &Value, depth int):
    switch v.*:
        case .null:
            self.put('null')
        case .bool |b|:
            self.put(if (b) 'true' else 'false')
        case .int |i|:
            self.put(i.fmt())
        case .float |f|:
            if math.is_finite(f):
                self.put(fmt_float(f))
            else:
                self.put('null')
        case .number |s|:
            self.put(s)
        case .str |s|:
            quote(&&self.buf, &s)
        case .array |a|:
            if a.len() == 0:
                self.put('[]')
                return
            self.buf.append(byte('['))
            for a |i, &e|:
                if i > 0:
                    self.buf.append(byte(','))
                if self.indent > 0:
                    self.newline(depth + 1)
                self.value(e, depth + 1)
            if self.indent > 0:
                self.newline(depth)
            self.buf.append(byte(']'))
        case .object |o|:
            if o.len() == 0:
                self.put('{}')
                return
            self.buf.append(byte('{'))
            for o.entries |i, &e|:
                if i > 0:
                    self.buf.append(byte(','))
                if self.indent > 0:
                    self.newline(depth + 1)
                quote(&&self.buf, &e.key)
                self.put(if (self.indent > 0) ': ' else ':')
                self.value(&e.value, depth + 1)
            if self.indent > 0:
                self.newline(depth)
            self.buf.append(byte('}'))

-type Parser:
    src   str
    -- `src.len()`, read once. A byte at `pos < n` is read through `src.ptr`, without the bounds check of `src[pos]`.
    n     int
    exact bool = false
    unique_keys bool = false
    comments bool = false
    trailing_commas bool = false
    -- The error of a comment that `skip_ws` stopped at. See `comment`.
    comment_msg str = ''
    -- `src` is a line of `parse_lines`.
    one_line bool = false
    pos   int = 0
    depth int = 0
    msg   str = ''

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
    self.msg = if (self.comment_msg.len() > 0) self.comment_msg else msg
    return error.Syntax

-- The value that is all of the text, with white space (and comments) around it.
fn (&&Parser) whole() -> ParseError!Value:
    self.skip_ws()
    res := self.value()!
    self.skip_ws()
    if self.pos < self.n:
        return self.fail('Expected %{self.end_name()} after the value, found %{describe(self.src[self.pos])}.')
    return res

fn (&Parser) peek() -> byte:
    if self.pos < self.n:
        return self.src.ptr[self.pos]
    return 0

fn (&Parser) found() -> str:
    if self.pos < self.src.len():
        return describe(self.src[self.pos])
    return self.end_name()

-- The end of the text: the end of a line for `parse_lines`.
fn (&Parser) end_name() -> str:
    return if (self.one_line) 'the end of the line' else 'the end of input'

fn (&&Parser) skip_ws():
    while self.pos < self.n:
        c := self.src.ptr[self.pos]
        if c == ' ' or c == '\n' or c == '\r' or c == '\t':
            self.pos += 1
        else c == '/' and self.comments:
            if !self.comment():
                return
        else:
            return

-- Skips the comment at `pos`, a `//` to the end of the line or a `/* ... */`. A `/` that does not start one, or a
-- `/*` without its end, stays at `pos` with the message in `comment_msg`: the caller fails on the `/`, and `fail`
-- takes that message.
fn (&&Parser) comment() -> bool:
    next := if (self.pos + 1 < self.n) self.src.ptr[self.pos + 1] else byte(0)
    if next == '/':
        -- Only `\n` ends it, as only `\n` counts as a line for `Diag.line` and `parse_lines`.
        self.pos += self.src[self.pos..].index(byte('\n')) ?else self.n - self.pos
        return true
    if next == '*':
        end := self.src[self.pos + 2..].index('*/') ?else:
            self.comment_msg = if (self.one_line) 'The comment `/*` does not end with `*/` on its line.' else 'The comment `/*` does not end with `*/`.'
            return false
        self.pos += end + 4
        return true
    self.comment_msg = 'Found a `/` that does not start a comment (`//` or `/*`).'
    return false

fn (&&Parser) value() -> ParseError!Value:
    switch self.peek():
        case '{':
            return self.object()
        case '[':
            return self.array()
        case '"':
            return Value.str(self.string()!)
        case 't':
            self.word('true')!
            return Value.bool(true)
        case 'f':
            self.word('false')!
            return Value.bool(false)
        case 'n':
            self.word('null')!
            return Value.null
        else:
            c := self.peek()
            if c == '-' or (c >= '0' and c <= '9'):
                return self.number()
            if c == '/' and !self.comments:
                return self.fail('Expected a value, found `/`. JSON has no comments; `ParseOptions{comments: true}` skips them.')
            return self.fail('Expected a value, found %{self.found()}.')

fn (&&Parser) word(w str) -> ParseError!void:
    if self.src[self.pos..].starts_with(w):
        self.pos += w.len()
        return
    return self.fail('Expected a value, found %{self.found()}.')

fn (&&Parser) enter() -> ParseError!void:
    self.depth += 1
    if self.depth > MaxDepth:
        return self.fail('Arrays and objects nest deeper than %{MaxDepth} levels.')

fn (&&Parser) array() -> ParseError!Value:
    self.enter()!
    self.pos += 1
    var arr []Value = {}
    self.skip_ws()
    if self.peek() == ']':
        self.pos += 1
        self.depth -= 1
        return Value.array(arr)
    while:
        self.skip_ws()
        if self.peek() == ']' and arr.len() > 0:
            if !self.trailing_commas:
                return self.fail('Expected a value after `,`, found `]`. `ParseOptions{trailing_commas: true}` allows a `,` at the end.')
            self.pos += 1
            self.depth -= 1
            return Value.array(arr)
        arr.append(self.value()!)
        self.skip_ws()
        c := self.peek()
        if c == ',':
            self.pos += 1
        else c == ']':
            self.pos += 1
            self.depth -= 1
            return Value.array(arr)
        else:
            return self.fail('Expected `,` or `]` in an array, found %{self.found()}.')

fn (&&Parser) object() -> ParseError!Value:
    self.enter()!
    self.pos += 1
    var obj Object = {}
    -- Finds duplicate keys once the object is too large for a linear search.
    var index Map[str, int] = {}
    self.skip_ws()
    if self.peek() == '}':
        self.pos += 1
        self.depth -= 1
        return Value.object(obj)
    while:
        self.skip_ws()
        if self.peek() == '}' and obj.entries.len() > 0:
            if !self.trailing_commas:
                return self.fail('Expected a string key after `,`, found `}`. `ParseOptions{trailing_commas: true}` allows a `,` at the end.')
            self.pos += 1
            self.depth -= 1
            return Value.object(obj)
        if self.peek() != '"':
            return self.fail('Expected a string key in an object, found %{self.found()}.')
        key := self.string()!
        if self.unique_keys:
            -- The index exists once the object has more than 16 entries.
            dup := if (index.size() == 0) obj.contains(key) else index.contains(key)
            if dup:
                return self.fail('The key %{quoted_key(key)}comes twice in an object.')
        self.skip_ws()
        if self.peek() != ':':
            return self.fail('Expected `:` after an object key, found %{self.found()}.')
        self.pos += 1
        self.skip_ws()
        val := self.value()!
        -- A duplicate key keeps its first position and takes the last value.
        n := obj.entries.len()
        if n < 16:
            obj.set(key, val)
        else:
            if n == 16 and index.size() == 0:
                for obj.entries |i, e|:
                    index[e.key] = i
            if index.get(key) |i|:
                obj.entries[i].value = val
            else:
                index[key] = n
                obj.entries.append(Entry{key: key, value: val})
        self.skip_ws()
        c := self.peek()
        if c == ',':
            self.pos += 1
        else c == '}':
            self.pos += 1
            self.depth -= 1
            return Value.object(obj)
        else:
            return self.fail('Expected `,` or `}` in an object, found %{self.found()}.')

-fn hex_val(c byte) -> int:
    if c >= '0' and c <= '9':
        return int(c - '0')
    if c >= 'a' and c <= 'f':
        return int(c - 'a') + 10
    if c >= 'A' and c <= 'F':
        return int(c - 'A') + 10
    return -1

fn (&&Parser) hex4() -> ParseError!int:
    if self.pos + 4 > self.src.len():
        return self.fail('Expected four hex digits after `\\u`.')
    res := 0
    for 0..4 |i|:
        d := hex_val(self.src[self.pos + i])
        if d < 0:
            self.pos += i
            return self.fail('Expected four hex digits after `\\u`, found %{self.found()}.')
        res = res * 16 + d
    self.pos += 4
    return res

--| Parses a string at the opening quote.
fn (&&Parser) string() -> ParseError!str:
    self.pos += 1
    start := self.pos
    src := self.src
    n := self.n
    -- Fast path: no escapes. `scan_plain` skips the bytes that need no attention in one call.
    self.pos = scan_plain(&src, self.pos)
    if self.pos < n:
        c := src.ptr[self.pos]
        if c == '"':
            res := src[start..self.pos]
            self.pos += 1
            return res
        if c < 0x20:
            return self.fail('A string cannot contain %{describe(c)}, escape it.')
    var buf []byte = {}
    buf.append(src[start..self.pos].span())
    while self.pos < n:
        c := src.ptr[self.pos]
        if c == '"':
            self.pos += 1
            return str(buf)
        if c < 0x20:
            return self.fail('A string cannot contain %{describe(c)}, escape it.')
        if c != '\\':
            run := scan_plain(&src, self.pos)
            buf.append(src[self.pos..run].span())
            self.pos = run
            continue
        self.pos += 1
        switch self.peek():
            case '"': buf.append(byte('"'))
            case '\\': buf.append(byte('\\'))
            case '/': buf.append(byte('/'))
            case 'b': buf.append(byte(0x08))
            case 'f': buf.append(byte(0x0c))
            case 'n': buf.append(byte('\n'))
            case 'r': buf.append(byte('\r'))
            case 't': buf.append(byte('\t'))
            case 'u':
                self.pos += 1
                cp := self.hex4()!
                if cp >= 0xdc00 and cp <= 0xdfff:
                    self.pos -= 6
                    return self.fail('`\\u%{cp.fmt(.hex)}` is a low surrogate without a high surrogate before it.')
                if cp >= 0xd800 and cp <= 0xdbff:
                    if !src[self.pos..].starts_with('\\u'):
                        self.pos -= 6
                        return self.fail('`\\u%{cp.fmt(.hex)}` is a high surrogate without a low surrogate after it.')
                    self.pos += 2
                    lo := self.hex4()!
                    if lo < 0xdc00 or lo > 0xdfff:
                        self.pos -= 6
                        return self.fail('`\\u%{lo.fmt(.hex)}` does not complete the surrogate pair.')
                    cp = 0x10000 + ((cp - 0xd800) << 10) + (lo - 0xdc00)
                buf.append(str.init_rune(cp).span())
                continue
            else:
                if self.pos >= self.n:
                    return self.fail('Expected `"` to end the string, found %{self.end_name()}.')
                return self.fail('Unknown escape `\\%{str.init_rune(int(self.peek()))}`.')
        self.pos += 1
    return self.fail('Expected `"` to end the string, found %{self.end_name()}.')

-- Returns the index of the first byte at or after `from` that is `"`, `\\` or below 0x20, or `s.len()`.
#[bind] -fn scan_plain(s &str, from int) -> int

fn (&Parser) digits() -> int:
    start := self.pos
    while self.pos < self.n:
        c := self.src.ptr[self.pos]
        if c < '0' or c > '9':
            break
        self.pos += 1
    return self.pos - start

fn (&&Parser) number() -> ParseError!Value:
    start := self.pos
    if self.peek() == '-':
        self.pos += 1
    int_start := self.pos
    nd := self.digits()
    if nd == 0:
        return self.fail('Expected a digit, found %{self.found()}.')
    if nd > 1 and self.src[int_start] == '0':
        self.pos = int_start
        return self.fail('A number cannot have a leading zero.')
    is_int := true
    if self.peek() == '.':
        self.pos += 1
        if self.digits() == 0:
            return self.fail('Expected a digit after `.`, found %{self.found()}.')
        is_int = false
    if self.peek() == 'e' or self.peek() == 'E':
        self.pos += 1
        if self.peek() == '+' or self.peek() == '-':
            self.pos += 1
        if self.digits() == 0:
            return self.fail('Expected a digit in the exponent, found %{self.found()}.')
        is_int = false
    text := self.src[start..self.pos]
    if is_int:
        if parse_int(text) |i|:
            return Value.int(i)
        return Value.number(text)
    if self.exact:
        return Value.number(text)
    f := float(text)
    if !math.is_finite(f):
        return Value.number(text)
    return Value.float(f)

--| Parses `-?[0-9]+` as an `int`, or returns `none` when it does not fit.
-fn parse_int(s str) -> ?int:
    i := int.parse(s) !else:
        return none
    return i
