use math
use meta

--| CBOR (RFC 8949) values, reader and writer. CBOR is a compact binary form of data like that of JSON, common in CoAP
--| and in messages of small devices. It also has byte strings, tags, and maps whose keys can be numbers.
--| Sample usage:
--| ```cy
--| use cbor
--|
--| type Reading:
--|     name str
--|     temp float
--|
--| data := cbor.encode(Reading{name: 'attic', temp: 21.5})!
--| print(data.len())                        --> 20
--| r := cbor.decode(Reading, data)!
--| print(r.temp)                            --> 21.5
--|
--| v := cbor.parse(data)!
--| print(v['name'].as_str().?)              --> attic
--| ```

--| Reading stops with `error.Syntax` when arrays, maps and tags nest deeper than this.
const MaxDepth = 256

--| Reading stops with `error.Syntax` when arrays, maps and tags in the key of a map nest deeper than this.
const MaxKeyDepth = 16

--| The errors of `parse`. `diag` tells where and why.
type ParseError error:
    --| The input is not one whole CBOR value, a map has a key twice, or values nest deeper than `MaxDepth`
    --| (`MaxKeyDepth` in the key of a map).
    case Syntax
    --| A text string is not valid UTF-8.
    case Unicode

--| The errors of `encode`.
type EncodeError error:
    --| A `str` is not valid UTF-8. Encode such data as bytes.
    case Unicode
    --| A `Value.simple` from 20 to 31, or a tag with a negative number.
    --| With `deterministic`, also a map with a key twice, which only a direct change of `Dict.entries` makes.
    case Range

--| The errors of `to`. `diag` tells why and where in the value.
type ConvertError error:
    --| A value of another kind, or a name that is not a case of the enum or choice.
    --| Also two keys that convert to the same key of a `Map`.
    case Type
    --| A required struct field is missing: one that has no default value and is not an optional.
    case MissingField
    --| A number does not fit the target type.
    case Overflow
    --| A member of a map that no struct field takes, with `DecodeOptions.ignore_unknown` off.
    case UnknownField

--| The errors of `decode`: `ParseError || ConvertError`.
type Error error:
    case Syntax
    case Unicode
    case Type
    case MissingField
    case Overflow
    case UnknownField

--| A CBOR value.
type Value enum:
    case null
    case undefined
    case bool   bool
    --| An integer that fits `int`.
    case int    int
    --| An integer from 2^63 to 2^64-1, which does not fit `int`.
    case uint   r64
    --| The integer -1 - n for the payload n, below the range of `int`.
    case nint   r64
    --| A half, single or double precision number. `encode` writes the shortest of them that keeps the value.
    case float  float
    case bytes  []byte
    case str    str
    case array  []Value
    case map    Dict
    case tag    Tag
    --| A simple value without a meaning in RFC 8949: 0 to 19, or 32 to 255.
    case simple byte

--| A member of a map.
type Entry:
    key   Value
    value Value

--| A CBOR map. Entries keep their order and keys are unique. A key can be any value.
type Dict:
    entries []Entry = {}

--| A value with a tag number, which gives it a meaning: 1 is a time in seconds since 1970, for example. The numbers
--| are at https://www.iana.org/assignments/cbor-tags. Make one with `cbor.tag`.
type Tag:
    number int
    -- A slice, since a type cannot hold itself.
    -boxed []Value

type EncodeOptions:
    --| Sorts the keys of maps by their bytes, so that equal values give equal bytes (RFC 8949, 4.2.1). Use it for data
    --| that is signed, hashed or compared.
    deterministic bool = false

--| How `decode` and `to` convert. A map with a key twice is always `error.Syntax`, and a number is never a string.
--| These stay as they are with `strict`: an integer converts to a float, rounded when the float cannot hold it, a tag
--| converts as its value, and `undefined` is `none` for an optional.
type DecodeOptions:
    --| Refuses a float for an integer, also a whole one such as `2.0`.
    strict bool = false
    --| Leaves out a member of a map that no struct field takes. Off, such a member is `error.UnknownField` at its path,
    --| before the fields of that struct convert.
    ignore_unknown bool = true

--| Where and why reading or a conversion failed. `pos` is the byte offset in the input, and 0 when a value did not
--| convert. `to` and `decode` set `path` to the place of the value that did not convert, such as `$.users[1].id`.
type Diag:
    msg  str = ''
    pos  int = 0
    path str = ''

--| Returns the tagged value.
fn (&Tag) value() -> Value:
    return self.boxed[0]

--| Returns the number of entries.
fn (&Dict) len() -> int:
    return self.entries.len()

--| Returns the position of `key` in `entries`.
fn (&Dict) index_of(key str) -> ?int:
    for self.entries |i, &e|:
        switch e.key:
            case .str |s|:
                if s == key:
                    return i
            else: pass
    return none

fn (&Dict) index_of(key int) -> ?int:
    for self.entries |i, &e|:
        if e.key.as_int() |n|:
            if n == key:
                return i
    return none

fn (&Dict) index_of(key Value) -> ?int:
    switch key:
        case .str |s|: return self.index_of(s)
        case .int |n|: return self.index_of(n)
        else: pass
    id := key_id(&key)
    for self.entries |i, &e|:
        if key_id(&e.key) == id:
            return i
    return none

--| Returns the value of `key`: a `str`, an `int` or a `Value`.
fn (&Dict) get(key %K) -> ?Value:
    if self.index_of(key) |i|:
        return self.entries[i].value
    return none

fn (&Dict) contains(key %K) -> bool:
    return self.index_of(key) != none

--| Sets the value of `key`: a `str`, an `int` or a `Value`. An existing key keeps its position.
fn (&&Dict) set(key %K, value Value):
    if self.index_of(key) |i|:
        self.entries[i].value = value
        return
    self.entries.append(Entry{key: from(key), value: value})

--| Removes `key` and returns whether it was present.
fn (&&Dict) remove(key %K) -> bool:
    if self.index_of(key) |i|:
        self.entries.remove(i)
        return true
    return false

--| Returns the member `key` of a map, or `Value.undefined` when the value is not a map or has no such key.
fn (&Value) @index(key str) -> Value:
    return self.get(key) ?else Value.undefined

--| Returns the element at `key` of an array, or the member with the integer key `key` of a map. Returns
--| `Value.undefined` when there is none.
fn (&Value) @index(key int) -> Value:
    return self.get(key) ?else Value.undefined

--| Returns the member `key` of a map.
fn (&Value) get(key str) -> ?Value:
    switch self.*:
        case .map |m|:
            return m.get(key)
        else:
            return none

--| Returns the element at `key` of an array, or the member with the integer key `key` of a map.
fn (&Value) get(key int) -> ?Value:
    switch self.*:
        case .array |a|:
            if key >= 0 and key < a.len():
                return a[key]
            return none
        case .map |m|:
            return m.get(key)
        else:
            return none

--| Returns the number of elements of an array or entries of a map, otherwise 0.
fn (&Value) len() -> int:
    switch self.*:
        case .array |a|:
            return a.len()
        case .map |m|:
            return m.len()
        else:
            return 0

fn (&Value) is_null() -> bool:
    switch self.*:
        case .null: return true
        else: return false

fn (&Value) is_undefined() -> bool:
    switch self.*:
        case .undefined: return true
        else: return false

fn (&Value) as_bool() -> ?bool:
    switch self.*:
        case .bool |b|: return b
        else: return none

--| Returns an integer that fits `int`. A `float` is not converted.
fn (&Value) as_int() -> ?int:
    switch self.*:
        case .int |i|: return i
        case .uint |n|: return if (int(n) >= 0) int(n) else none
        case .nint |n|: return if (int(n) >= 0) -1 - int(n) else none
        else: return none

--| Returns a number as a `float`, converting an integer to the nearest value.
fn (&Value) as_float() -> ?float:
    switch self.*:
        case .int |i|: return float(i)
        case .uint |n|: return float(n)
        case .nint |n|: return -1.0 - float(n)
        case .float |f|: return f
        else: return none

fn (&Value) as_str() -> ?str:
    switch self.*:
        case .str |s|: return s
        else: return none

fn (&Value) as_bytes() -> ?[]byte:
    switch self.*:
        case .bytes |b|: return b
        else: return none

fn (&Value) as_array() -> ?[]Value:
    switch self.*:
        case .array |a|: return a
        else: return none

fn (&Value) as_map() -> ?Dict:
    switch self.*:
        case .map |m|: return m
        else: return none

fn (&Value) as_tag() -> ?Tag:
    switch self.*:
        case .tag |t|: return t
        else: return none

--| Returns the name of the kind: `null`, `undefined`, `bool`, `integer`, `float`, `bytes`, `string`, `array`, `map`,
--| `tag` or `simple`.
fn (&Value) kind() -> str:
    switch self.*:
        case .null: return 'null'
        case .undefined: return 'undefined'
        case .bool: return 'bool'
        case .int: return 'integer'
        case .uint: return 'integer'
        case .nint: return 'integer'
        case .float: return 'float'
        case .bytes: return 'bytes'
        case .str: return 'string'
        case .array: return 'array'
        case .map: return 'map'
        case .tag: return 'tag'
        case .simple: return 'simple'

--| Returns whether two values are the same CBOR data. The order of the keys of a map does not count. An integer and a
--| float are different (`1` and `1.0`), as they are for the keys of a map. NaN is equal to NaN.
fn (&Value) eq(other Value) -> bool:
    return key_id(self) == key_id(&other)

--| Returns `Value.map` from `entries`. The last of equal keys wins.
fn map(entries [&]Entry) -> Value:
    var m Dict = {}
    for entries |e|:
        m.set(e.key, e.value)
    return Value.map(m)

--| Returns `Value.array` from `elems`.
fn array(elems [&]Value) -> Value:
    var arr []Value = {}
    arr.append(elems)
    return Value.array(arr)

--| Returns `value` with the tag `number`.
fn tag(number int, value Value) -> Value:
    return Value.tag(Tag{number: number, boxed: {value}})

--| Reads one CBOR value, which must take all of `data`. Returns `error.Syntax` for malformed input and `error.Unicode`
--| for a text string that is not UTF-8. The value does not share the bytes of `data`.
fn parse(data []byte) -> ParseError!Value:
    var diag Diag = {}
    return parse(data, &&diag)

--| Reads one CBOR value. On failure, `diag` tells where and why.
fn parse(data []byte, diag &&Diag) -> ParseError!Value:
    diag.msg, diag.path = '', ''
    diag.pos = 0
    p := Parser{src: data, n: data.len()}
    res := p.value() !else |err|:
        diag.msg = p.msg
        diag.pos = p.err_pos
        return err
    if p.pos < p.n:
        diag.msg = 'Expected the end of input after the value, found %{p.n - p.pos} more bytes.'
        diag.pos = p.pos
        return error.Syntax
    return res

--| Returns the CBOR bytes of a Cyber value, see `from`. Lengths, integers and floats take their shortest form.
fn encode(x %T) -> EncodeError![]byte:
    return encode(x, EncodeOptions{})

fn encode(x %T, opts EncodeOptions) -> EncodeError![]byte:
    v := from(x)
    w := Writer{sorted: opts.deterministic}
    w.value(&v)
    if w.bad_utf8:
        return error.Unicode
    if w.bad_range:
        return error.Range
    return w.buf

--| Reads CBOR bytes and converts them to `T`, see `to`.
fn decode(%T type, data []byte) -> Error!T:
    var diag Diag = {}
    return decode(T, data, &&diag)

--| Reads CBOR bytes and converts them to `T`. On failure, `diag` tells where and why.
fn decode(%T type, data []byte, diag &&Diag) -> Error!T:
    return decode(T, data, {}, diag)

--| Reads CBOR bytes and converts them to `T` with `opts`, such as `{strict: true, ignore_unknown: false}` for a
--| message from a client.
fn decode(%T type, data []byte, opts DecodeOptions) -> Error!T:
    var diag Diag = {}
    return decode(T, data, opts, &&diag)

--| `decode` with options. On failure, `diag` tells where and why.
fn decode(%T type, data []byte, opts DecodeOptions, diag &&Diag) -> Error!T:
    v := parse(data, diag)!
    return to(T, v, opts, diag)

--| Converts a Cyber value to a `Value`. These types convert:
--| - `bool`, integers, floats, `str`, `Value`, `Dict` and `Tag`
--| - `[]byte` and other slices and arrays of `byte`, as bytes
--| - other slices and `Array`
--| - `Map` with `str` or integer keys, sorted by key
--| - structs, as a map with the field names in declaration order
--| - optionals: `none` becomes `null`
--| - enums, as the case name
--| - choices, as `"case"` without a payload and `{"case": payload}` with one
--|
--| Pass a borrow for a value that cannot be copied, such as a `Map`: `cbor.from(&map)`.
fn from(x %T) -> Value:
    #switch type.info(T):
        #case .borrow:
            return from_ref(x)
        #else:
            return from_ref(&x)

-fn from_ref(x &%T) -> Value:
    #if T == Value:
        return x.*
    #else T == Dict:
        return Value.map(x.*)
    #else T == Tag:
        return Value.tag(x.*)
    #else T == bool:
        return Value.bool(x.*)
    #else T == str:
        return Value.str(x.*)
    #else T == float:
        return Value.float(x.*)
    #else T == f32:
        return Value.float(float(x.*))
    #else type.is_instance_of(T, Slice) or type.is_instance_of(T, Array):
        #if type.of(x[0]) == byte:
            var buf []byte = {}
            for 0..x.len() |i|:
                buf.append(x[i])
            return Value.bytes(buf)
        #else:
            var arr []Value = {}
            for 0..x.len() |i|:
                arr.append(from_ref(&x[i]))
            return Value.array(arr)
    #else type.is_instance_of(T, Map):
        keys := x.keys()
        keys.sort()
        var m Dict = {}
        for keys |k|:
            elem := x[k]
            m.entries.append(Entry{key: from_ref(&k), value: from_ref(&elem)})
        return Value.map(m)
    #else:
        #switch type.info(T):
            #case .int:
                return Value.int(int(x.*))
            #case .raw:
                return from_r64(r64(x.*))
            #case .struct |info|:
                var m Dict = {}
                #for 0..info.fields.len() |i|:
                    #field := info.fields[i]
                    m.entries.append(Entry{key: Value.str(#{field.name}), value: from_ref(&meta.access(x, field.name))})
                return Value.map(m)
            #case .option:
                if meta.is_none(x):
                    return Value.null
                payload := meta.access_option_payload(x.*)
                return from_ref(&payload)
            #case .enum:
                return Value.str(meta.enum_name(x.*))
            #case .choice:
                switch meta.choice_tag(x.*):
                    #for meta.enum_values(T.Tag) |Case|:
                        case Case:
                            #if meta.CasePayload[T, Case] != void:
                                payload := meta.access_choice_case(x.*, Case)
                                var m Dict = {}
                                name := Value.str(#{meta.enum_case(Case).name})
                                m.entries.append(Entry{key: name, value: from_ref(&payload)})
                                return Value.map(m)
                            #else:
                                return Value.str(#{meta.enum_case(Case).name})
            #else:
                meta.error('`cbor.from` does not support `' + type.name(T) + '`.')

-fn from_r64(n r64) -> Value:
    if int(n) < 0:
        return Value.uint(n)
    return Value.int(int(n))

--| Converts a `Value` to `T`, the reverse of `from`. `T` can be one of these types:
--| - `bool`
--| - an integer: a float converts only when it is a whole number, and a number out of range is `error.Overflow`
--| - a float: an integer converts too
--| - `str`, `[]byte`
--| - `Value`, `Dict` or `Tag`
--| - a slice, or a `Map` with `str` or integer keys
--| - a struct, from a map with `str` keys
--| - an optional: `null` and `undefined` are `none`
--| - an enum, from the case name
--| - a choice, from `"case"` or `{"case": payload}`
--|
--| A struct field must be present unless it has a default value or is an optional. A missing member takes the default
--| value of the field, or `none` for an optional without one. Members that are not fields are ignored.
--|
--| A tagged value converts as the value in the tag, unless `T` is `Tag` or `Value`. So a time, `1(1700000000)`, reads
--| as an `int`.
--|
--| Returns `error.Type` for a value of another kind or an unknown case name, and `error.MissingField` for a missing
--| field.
fn to(%T type, v Value) -> ConvertError!T:
    var diag Diag = {}
    return to(T, v, &&diag)

--| Converts a `Value` to `T`. On failure, `diag.msg` tells why and `diag.path` where, such as `$.users[1].id`.
fn to(%T type, v Value, diag &&Diag) -> ConvertError!T:
    return to(T, v, {}, diag)

--| Converts a `Value` to `T` with `opts`.
fn to(%T type, v Value, opts DecodeOptions) -> ConvertError!T:
    var diag Diag = {}
    return to(T, v, opts, &&diag)

--| `to` with options. On failure, `diag.msg` tells why and `diag.path` where.
fn to(%T type, v Value, opts DecodeOptions, diag &&Diag) -> ConvertError!T:
    diag.msg, diag.path = '', ''
    diag.pos = 0
    res := to_ref(T, &v, &opts, diag) !else |err|:
        diag.path = '$' + diag.path
        return err
    return res

-fn to_f32(f float, diag &&Diag) -> ConvertError!f32:
    r := f32(f)
    if math.is_finite(f) and !math.is_finite(float(r)):
        diag.msg = 'The number `%{f}` does not fit `f32`.'
        return error.Overflow
    return r

-fn mismatch(diag &&Diag, expected str, v &Value) -> ConvertError:
    diag.msg = 'Expected %{expected}, found %{v.kind()}.'
    return error.Type

-fn no_fit(diag &&Diag, name str, v &Value) -> ConvertError:
    diag.msg = 'The number `%{number_text(v)}` does not fit `%{name}`.'
    return error.Overflow

-fn number_text(v &Value) -> str:
    switch v.*:
        case .int |i|: return i.fmt()
        case .uint |n|: return n.fmt(.dec)
        -- -1 - n. The digits of n + 1 need 65 bits for the last n.
        case .nint |n|:
            if n == r64.ones:
                return '-18446744073709551616'
            return '-' + (n + r64(1)).fmt(.dec)
        case .float |f|: return f.fmt()
        else: return ''

-- Returns a whole number as an `int`. A float must have no fraction and fit `int`.
-fn to_whole(v &Value, name str, opts &DecodeOptions, diag &&Diag) -> ConvertError!int:
    if v.as_int() |i|:
        return i
    switch v.*:
        case .uint:
            return no_fit(diag, name, v)
        case .nint:
            return no_fit(diag, name, v)
        case .float |f|:
            if opts.strict:
                diag.msg = 'Expected an integer, found a float.'
                return error.Type
            if f >= -9223372036854775808.0 and f < 9223372036854775808.0:
                i := @floatToInt(float, f)
                if float(i) == f:
                    return i
                diag.msg = 'Expected an integer, found `%{f}`.'
                return error.Type
            if math.is_finite(f):
                return no_fit(diag, name, v)
            return mismatch(diag, 'an integer', v)
        else:
            return mismatch(diag, 'an integer', v)

-- Whether `T` is an optional that can hold a tag, such as `?Tag`.
-fn keeps_tag(%T type) -> bool:
    #switch type.info(T):
        #case .option |info|:
            #if info.child == Value or info.child == Tag:
                return true
            #else:
                return keeps_tag(info.child)
        #else:
            return false

-fn to_ref(%T type, v &Value, opts &DecodeOptions, diag &&Diag) -> ConvertError!T:
    #if T == Value:
        return v.*
    #else T == Tag:
        return v.as_tag() ?else:
            return mismatch(diag, 'a tag', v)
    #else:
        #if !keeps_tag(T):
            switch v.*:
                case .tag |t|:
                    inner := t.value()
                    return to_ref(T, &inner, opts, diag)
                else: pass
        return to_plain(T, v, opts, diag)

-- `v` is a tag only when `keeps_tag(T)`.
-fn to_plain(%T type, v &Value, opts &DecodeOptions, diag &&Diag) -> ConvertError!T:
    #if T == Dict:
        return v.as_map() ?else:
            return mismatch(diag, 'a map', v)
    #else T == bool:
        return v.as_bool() ?else:
            return mismatch(diag, 'a bool', v)
    #else T == str:
        return v.as_str() ?else:
            return mismatch(diag, 'a string', v)
    #else T == []byte:
        return v.as_bytes() ?else:
            return mismatch(diag, 'bytes', v)
    #else T == float:
        return v.as_float() ?else:
            return mismatch(diag, 'a number', v)
    #else T == f32:
        f := v.as_float() ?else:
            return mismatch(diag, 'a number', v)
        return to_f32(f, diag)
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
            case .map |m|:
                var res T = {}
                #Key := type.of(res.keys()[0])
                for m.entries |e|:
                    key := to_ref(Key, &e.key, opts, diag) !else |err|:
                        diag.path = key_path(&e.key) + diag.path
                        diag.msg = 'A key does not convert. ' + diag.msg
                        return err
                    -- Such as 1 and 1.0.
                    if res.contains(key):
                        diag.path = key_path(&e.key) + diag.path
                        diag.msg = 'Two keys of the map convert to the same key.'
                        return error.Type
                    #Elem := type.of(res[key])
                    elem := to_ref(Elem, &e.value, opts, diag) !else |err|:
                        diag.path = key_path(&e.key) + diag.path
                        return err
                    res[key] = elem
                return res
            else:
                return mismatch(diag, 'a map', v)
    #else:
        #switch type.info(T):
            #case .int |info|:
                i := to_whole(v, #{type.name(T)}, opts, diag)!
                #if info.bits < 64:
                    if i < -(1 << (info.bits - 1)) or i >= (1 << (info.bits - 1)):
                        return no_fit(diag, #{type.name(T)}, v)
                return T(i)
            #case .raw |info|:
                #if info.bits == 64:
                    switch v.*:
                        case .uint |n|:
                            return T(n)
                        case .float |f|:
                            if !opts.strict and f >= 9223372036854775808.0 and f < 18446744073709551616.0:
                                return T(r64(f))
                        else: pass
                i := to_whole(v, #{type.name(T)}, opts, diag)!
                #if info.bits < 64:
                    if i < 0 or i >= (1 << info.bits):
                        return no_fit(diag, #{type.name(T)}, v)
                #else:
                    if i < 0:
                        return no_fit(diag, #{type.name(T)}, v)
                return T(i)
            #case .option |info|:
                if v.is_null() or v.is_undefined():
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
                                #Case := meta.enum_values(T.Tag)[i]
                                #if meta.CasePayload[T, Case] == void:
                                    if s == #{meta.enum_case(Case).name}:
                                        return meta.access(T, meta.enum_name_eval(Case))
                        diag.msg = '`%{s}` is not a case of `%{type.name(T)}` without a payload.'
                        return error.Type
                    case .map |o|:
                        if o.len() != 1:
                            diag.msg = 'Expected a map with one member for `%{type.name(T)}`, found %{o.len()} members.'
                            return error.Type
                        key := o.entries[0].key.as_str() ?else:
                            return mismatch(diag, 'a string key', &o.entries[0].key)
                        #for 0..meta.enum_values(T.Tag).len() |i|:
                            begin:
                                #Case := meta.enum_values(T.Tag)[i]
                                #if meta.CasePayload[T, Case] != void:
                                    if key == #{meta.enum_case(Case).name}:
                                        #Payload := meta.CasePayload[T, Case]
                                        payload := to_ref(Payload, &o.entries[0].value, opts, diag) !else |err|:
                                            diag.path = key_path(&o.entries[0].key) + diag.path
                                            return err
                                        return meta.init_choice(T, Case, payload)
                        diag.msg = '`%{key}` is not a case of `%{type.name(T)}` with a payload.'
                        return error.Type
                    else:
                        return mismatch(diag, 'a string or a map', v)
            #case .struct |info|:
                switch v.*:
                    case .map |o|:
                        -- Fields are initialized one by one. When one fails, it and the rest get zero values
                        -- so that `res` is whole and is destructed as usual.
                        -- A missing member takes the field's default value (`x int = 3`) when it has one.
                        if !opts.ignore_unknown:
                            for o.entries |&e|:
                                known := false
                                if e.key.as_str() |name|:
                                    #for 0..info.fields.len() |i|:
                                        if name == #{info.fields[i].name}:
                                            known = true
                                if !known:
                                    diag.path = key_path(&e.key)
                                    diag.msg = 'The member is not a field of `%{type.name(T)}`.'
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
                        return mismatch(diag, 'a map', v)
            #else:
                meta.error('`cbor.to` does not support `' + type.name(T) + '`.')

--| Returns a value of a type that `to` supports, to fill a struct that failed part way.
-fn zero(%T type) -> T:
    #if T == Value:
        return Value.null
    #else T == Dict:
        return Dict{}
    #else T == Tag:
        return Tag{number: 0, boxed: {Value.null}}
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
                #Case := meta.enum_values(T.Tag)[0]
                #if meta.CasePayload[T, Case] == void:
                    return meta.access(T, meta.enum_name_eval(Case))
                #else:
                    return meta.init_choice(T, Case, zero(meta.CasePayload[T, Case]))
            #case .struct |info|:
                var res T = undef
                #for 0..info.fields.len() |i|:
                    #field := info.fields[i]
                    @ptr_init(*meta.access(res, field.name), zero(field.type))
                return res
            #else:
                meta.error('`cbor.to` does not support `' + type.name(T) + '`.')

--| Converts the member `name` of `o` to the field type `T`. A missing member is `none` for an optional field.
-fn field_to(%T type, o &Dict, name str, opts &DecodeOptions, diag &&Diag) -> ConvertError!T:
    idx := o.index_of(name) ?else:
        #if type.is_instance_of(T, Option):
            return none
        #else:
            diag.msg = 'Missing the field `%{name}`.'
            return error.MissingField
    res := to_ref(T, &o.entries[idx].value, opts, diag) !else |err|:
        diag.path = '.' + name + diag.path
        return err
    return res

-- The most bytes of a key that a path shows. A key comes from the input, so a long one does not make a long path.
const PathKeyMax = 64

-- Returns `.key` for a plain string key, `["key"]` for another string, `[12]` for a number, `[h'0a0b']` for bytes and
-- `[kind]` for another key. A string is escaped as in JSON, and a key past `PathKeyMax` bytes ends in `...`.
-fn key_path(key &Value) -> str:
    switch key.*:
        case .str |s|:
            plain := s.len() > 0 and s.len() <= PathKeyMax
            for 0..s.len() |i|:
                c := s[i]
                if !(str.is_ascii_alpha(c) or c == '_' or (i > 0 and str.is_ascii_digit(c))):
                    plain = false
                    break
            if plain:
                return '.' + s
            n := s.len()
            more := n > PathKeyMax
            if more:
                -- Not in the middle of a UTF-8 sequence.
                n = PathKeyMax
                while n > 0 and s[n] && 0xc0 == 0x80:
                    n -= 1
            var buf []byte = {byte('[')}
            buf.append(byte('"'))
            for 0..n |i|:
                c := s[i]
                switch c:
                    case '"': buf.append('\\"'.span())
                    case '\\': buf.append('\\\\'.span())
                    case '\n': buf.append('\\n'.span())
                    case '\t': buf.append('\\t'.span())
                    else:
                        if c < 0x20 or c == 0x7f:
                            buf.append(('\\u00' + hex2(c)).span())
                        else:
                            buf.append(c)
            if more:
                buf.append('...'.span())
            buf.append('"]'.span())
            return str(buf)
        case .bytes |b|:
            var h str = ''
            for 0..(if (b.len() > PathKeyMax) PathKeyMax else b.len()) |i|:
                h += hex2(b[i])
            if b.len() > PathKeyMax:
                h += '...'
            return "[h'" + h + "']"
        case .int |i|:
            return '[%{i}]'
        case .uint:
            return '[%{number_text(key)}]'
        case .nint:
            return '[%{number_text(key)}]'
        case .float:
            return '[%{number_text(key)}]'
        else:
            return '[%{key.kind()}]'

-- Returns bytes that are equal for equal data.
-fn key_id(v &Value) -> str:
    w := Writer{sorted: true}
    w.value(v)
    return str(w.buf)

-- The major types of the head of a value.
-const Uint   = byte(0)
-const Nint   = byte(1)
-const Bytes  = byte(2)
-const Text   = byte(3)
-const List   = byte(4)
-const Pairs  = byte(5)
-const Tagged = byte(6)
-const Other  = byte(7)

-type Writer:
    buf       []byte = {}
    sorted    bool
    bad_utf8  bool = false
    bad_range bool = false

-- Writes the low `n` bytes of `v`, the high one first.
fn (&&Writer) be(v r64, n int):
    shift := n * 8
    while shift > 0:
        shift -= 8
        self.buf.append(byte(@bitTrunc(r8, v >> r64(shift))))

-- Writes a head in its shortest form.
fn (&&Writer) head(major byte, n r64):
    m := major << 5
    if n < r64(24):
        self.buf.append(m || byte(@bitTrunc(r8, n)))
    else n <= r64(0xff):
        self.buf.append(m || 24)
        self.be(n, 1)
    else n <= r64(0xffff):
        self.buf.append(m || 25)
        self.be(n, 2)
    else n <= r64(0xffffffff):
        self.buf.append(m || 26)
        self.be(n, 4)
    else:
        self.buf.append(m || 27)
        self.be(n, 8)

fn (&&Writer) float(f float):
    if f != f:
        self.buf.append(0xf9)
        self.be(0x7e00, 2)
        return
    single := f32(f)
    if float(single) != f:
        self.buf.append(0xfb)
        self.be(@bitCast(r64, f), 8)
        return
    bits := @bitCast(r32, single)
    if to_half(bits) |half|:
        self.buf.append(0xf9)
        self.be(r64(half), 2)
        return
    self.buf.append(0xfa)
    self.be(r64(bits), 4)

fn (&&Writer) value(v &Value):
    switch v.*:
        case .bool |b|:
            self.buf.append(if (b) byte(0xf5) else byte(0xf4))
        case .null:
            self.buf.append(0xf6)
        case .undefined:
            self.buf.append(0xf7)
        case .int |i|:
            if i >= 0:
                self.head(Uint, r64(i))
            else:
                -- `~i` is -1 - i.
                self.head(Nint, r64(~i))
        case .uint |n|:
            self.head(Uint, n)
        case .nint |n|:
            self.head(Nint, n)
        case .float |f|:
            self.float(f)
        case .bytes |b|:
            self.head(Bytes, r64(b.len()))
            self.buf.append(b)
        case .str |s|:
            if !str.is_utf8(s.span()):
                self.bad_utf8 = true
            self.head(Text, r64(s.len()))
            self.buf.append(s.span())
        case .array |a|:
            self.head(List, r64(a.len()))
            for a |&e|:
                self.value(e)
        case .map |m|:
            self.head(Pairs, r64(m.len()))
            if !self.sorted:
                for m.entries |&e|:
                    self.value(&e.key)
                    self.value(&e.value)
                return
            var ids []str = {}
            var at Map[str, int] = {}
            for m.entries |i, &e|:
                w := Writer{sorted: true}
                w.value(&e.key)
                self.bad_utf8 = self.bad_utf8 or w.bad_utf8
                id := str(w.buf)
                -- `at` holds one entry for each key.
                self.bad_range = self.bad_range or w.bad_range or at.contains(id)
                ids.append(id)
                at[id] = i
            ids.sort()
            for ids |id|:
                self.buf.append(id.span())
                self.value(&m.entries[at[id]].value)
        case .tag |t|:
            if t.number < 0:
                self.bad_range = true
            self.head(Tagged, r64(t.number))
            self.value(&t.boxed[0])
        case .simple |n|:
            if n >= 20 and n < 32:
                self.bad_range = true
            self.head(Other, r64(n))

-- Returns the half precision bits of the number with the single precision bits `b`, if it has that value.
-fn to_half(b r32) -> ?r16:
    sign := int(b >> 31) << 15
    exp := int((b >> 23) && 0xff)
    frac := int(b && 0x7fffff)
    if exp == 0 and frac == 0:
        return r16(sign)
    if exp == 255:
        return r16(sign || 0x7c00)
    if exp >= 113 and exp <= 142 and frac && 0x1fff == 0:
        return r16(sign || ((exp - 112) << 10) || (frac >> 13))
    if exp >= 103 and exp <= 112:
        -- A subnormal number: a multiple of 2^-24.
        full := frac || 0x800000
        shift := 126 - exp
        if full && ((1 << shift) - 1) == 0:
            return r16(sign || (full >> shift))
    return none

-fn from_half(h int) -> float:
    exp := (h >> 10) && 31
    frac := h && 0x3ff
    var res float = 0
    if exp == 0:
        res = float(frac) / 16777216.0
    else exp == 31:
        res = if (frac == 0) math.inf else math.nan
    else:
        res = @bitCast(float, r64((exp + 1008) << 52) || r64(frac << 42))
    return if (h && 0x8000 != 0) -res else res

-- The head of a value. `indef` is set for a length that is not given (31 in the low bits).
-type Head:
    major byte
    low   byte
    n     r64
    indef bool

-type Parser:
    src     []byte
    n       int
    pos     int = 0
    depth   int = 0
    -- How deep the arrays, maps and tags nest in the key of a map.
    in_key  int = 0
    err_pos int = 0
    msg     str = ''

fn (&&Parser) fail(at int, msg str) -> ParseError:
    self.err_pos = at
    self.msg = msg
    return error.Syntax

fn (&&Parser) head() -> ParseError!Head:
    at := self.pos
    if at >= self.n:
        return self.fail(at, 'Expected a value, found the end of input.')
    b := self.src[at]
    self.pos += 1
    major := b >> 5
    low := b && 31
    if low < 24:
        return Head{major: major, low: low, n: r64(low), indef: false}
    if low == 31:
        if major == Uint or major == Nint or major == Tagged:
            return self.fail(at, 'The byte 0x%{hex2(b)} does not start a value.')
        return Head{major: major, low: low, n: 0, indef: true}
    if low > 27:
        return self.fail(at, 'The byte 0x%{hex2(b)} does not start a value.')
    size := 1 << int(low - 24)
    if self.n - self.pos < size:
        return self.fail(at, 'The input ends in the head of a value.')
    var n r64 = 0
    for 0..size:
        n = (n << 8) || r64(self.src[self.pos])
        self.pos += 1
    return Head{major: major, low: low, n: n, indef: false}

-- Checks a length against the rest of the input, where each item takes `size` bytes or more. So a short input cannot
-- ask for much memory.
fn (&&Parser) count(h Head, at int, size int) -> ParseError!int:
    if h.n > r64((self.n - self.pos) / size):
        return self.fail(at, 'The length %{h.n.fmt(.dec)} goes past the end of input.')
    return int(h.n)

fn (&&Parser) enter(at int) -> ParseError!void:
    self.depth += 1
    if self.depth > MaxDepth:
        return self.fail(at, 'Values nest deeper than %{MaxDepth} levels.')
    if self.in_key > 0:
        self.in_key += 1
        if self.in_key > MaxKeyDepth + 1:
            return self.fail(at, 'A key of a map nests deeper than %{MaxKeyDepth} levels.')

fn (&&Parser) leave():
    self.depth -= 1
    if self.in_key > 0:
        self.in_key -= 1

-- Whether the items of a value without a length end here.
fn (&&Parser) at_break() -> bool:
    if self.pos < self.n and self.src[self.pos] == 0xff:
        self.pos += 1
        return true
    return false

fn (&&Parser) value() -> ParseError!Value:
    at := self.pos
    h := self.head()!
    switch h.major:
        case Uint:
            return from_r64(h.n)
        case Nint:
            if int(h.n) < 0:
                return Value.nint(h.n)
            return Value.int(-1 - int(h.n))
        case Bytes:
            return Value.bytes(self.string(h, at)!)
        case Text:
            return Value.str(str(self.string(h, at)!))
        case List:
            return self.array(h, at)
        case Pairs:
            return self.map(h, at)
        case Tagged:
            if int(h.n) < 0:
                return self.fail(at, 'The tag number %{h.n.fmt(.dec)} does not fit `int`.')
            self.enter(at)!
            v := self.value()!
            self.leave()
            return tag(int(h.n), v)
        else:
            return self.other(h, at)

fn (&&Parser) other(h Head, at int) -> ParseError!Value:
    if h.indef:
        return self.fail(at, 'The byte 0xff ends a value without a length, and none is open.')
    switch h.low:
        case 20: return Value.bool(false)
        case 21: return Value.bool(true)
        case 22: return Value.null
        case 23: return Value.undefined
        case 24:
            if h.n < r64(32):
                return self.fail(at, 'The simple value %{h.n.fmt(.dec)} takes one byte, found two.')
            return Value.simple(byte(int(h.n)))
        case 25: return Value.float(from_half(int(h.n)))
        case 26: return Value.float(float(@bitCast(f32, @bitTrunc(r32, h.n))))
        case 27: return Value.float(@bitCast(float, h.n))
        else: return Value.simple(h.low)

-- Returns a copy of the bytes of a byte or text string.
fn (&&Parser) string(h Head, at int) -> ParseError![]byte:
    var buf []byte = {}
    if !h.indef:
        self.chunk(&&buf, h, at)!
        return buf
    while !self.at_break():
        part_at := self.pos
        part := self.head()!
        if part.major != h.major or part.indef:
            return self.fail(part_at, 'Expected a part of the string, with a length.')
        self.chunk(&&buf, part, part_at)!
    return buf

fn (&&Parser) chunk(buf &&[]byte, h Head, at int) -> ParseError!void:
    len := self.count(h, at, 1)!
    bytes := self.src[self.pos..self.pos + len]
    if h.major == Text and !str.is_utf8(bytes):
        self.err_pos = at
        self.msg = 'The string is not valid UTF-8.'
        return error.Unicode
    buf.append(bytes)
    self.pos += len

fn (&&Parser) array(h Head, at int) -> ParseError!Value:
    self.enter(at)!
    var arr []Value = {}
    if h.indef:
        while !self.at_break():
            arr.append(self.value()!)
    else:
        for 0..self.count(h, at, 1)!:
            arr.append(self.value()!)
    self.leave()
    return Value.array(arr)

fn (&&Parser) map(h Head, at int) -> ParseError!Value:
    self.enter(at)!
    len := if (h.indef) -1 else self.count(h, at, 2)!
    var m Dict = {}
    -- Finds a key that is there already, once the map is too large for a linear search or has a key that is slow to
    -- compare.
    var index Map[str, int] = {}
    indexed := false
    while m.entries.len() != len:
        if h.indef and self.at_break():
            break
        key_at := self.pos
        -- 1 or more in a key. A key in a key counts on.
        outer := self.in_key
        if outer == 0:
            self.in_key = 1
        key := self.value()!
        self.in_key = outer
        simple := false
        switch key:
            case .int: simple = true
            case .str: simple = true
            else: pass
        if !indexed and (!simple or m.entries.len() == 16):
            indexed = true
            for m.entries |i, &e|:
                index[key_id(&e.key)] = i
        found := false
        if indexed:
            id := key_id(&key)
            found = index.contains(id)
            index[id] = 1
        else:
            found = m.contains(key)
        if found:
            return self.fail(key_at, 'The map has this key twice.')
        val := self.value()!
        m.entries.append(Entry{key: key, value: val})
    self.leave()
    return Value.map(m)

-fn hex2(c byte) -> str:
    digits := '0123456789abcdef'
    return digits[int(c) >> 4..(int(c) >> 4) + 1] + digits[int(c) && 15..(int(c) && 15) + 1]
