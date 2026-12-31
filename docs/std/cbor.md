# cbor

Reads and writes CBOR (RFC 8949), a compact binary form of data like that of JSON. Small devices use it, often as
the payload of [coap](coap.md). Use [json](json.md) when the other side or a person reads text. For a fixed binary
layout, use [binary](binary.md).

```cy
use cbor
use test

type Reading:
    name str
    temp float

data := cbor.encode(Reading{name: 'attic', temp: 21.5})!
test.eq(20, data.len())
test.eq(21.5, cbor.decode(Reading, data)!.temp)
test.eq('attic', cbor.parse(data)!['name'].as_str().?)
```

## API

| Name | What it does |
| --- | --- |
| `encode(x)`, `encode(x, {deterministic: true})` | A Cyber value to bytes, with sorted map keys if asked. |
| `decode(T, data)`, `decode(T, data, &&diag)` | Bytes to a type. |
| `decode(T, data, {strict: true, ignore_unknown: false})` | No float for an integer, no member that no field takes. |
| `parse(data)`, `to(T, value)`, `from(x)` | Through a `cbor.Value`, for data of unknown shape. |
| `v['key']`, `v[2]`, `v.get(key)` | Members of a map (text or integer keys) or elements of an array. |
| `v.as_int()`, `as_str()`, `as_bytes()`, `as_tag()` | The payload, or `none` for another kind. |
| `map(entries)`, `array(elems)`, `tag(number, value)` | Build values. |

`cyber doc --api cbor` prints every signature.

## Gotchas

A missing member of `v['key']` is `Value.undefined`, not `null`, so `is_null()` is `false` for it. Use
`is_undefined()` or `get`. `json` differs here.

```cy
use cbor
use test

v := cbor.parse(cbor.encode(1)!)!
test.eq(false, v['x'].is_null())
test.eq(true, v['x'].is_undefined())
```

Bytes and arrays are different kinds. A `[]byte` is written as a byte string, and a byte string does not convert to
`[]int`, nor an array of numbers to `[]byte` (`error.Type`). A `str` must be UTF-8 (`error.Unicode`), so keep raw
data as `[]byte`. Unlike `json`, a number does not convert to `str`.

```cy
use cbor
use test

var raw []byte = {1, 2}
data := cbor.encode(raw)!
test.eq('bytes', cbor.parse(data)!.kind())
test.eq(error.Type, cbor.decode([]int, data).unwrap_error())
test.eq(error.Type, cbor.decode(str, cbor.encode(5)!).unwrap_error())
```

Map keys can be integers, as many devices use them to save space. `v[2]` reads the key 2, and a `Map[int, T]`
converts. Struct fields are always written and read by name. Two keys that become the same in a `Map`, such as `1`
and `1.0`, are `error.Type`.

The order of map keys is kept as given (a `Map` is sorted by key). For data that you sign, hash or compare, pass
`{deterministic: true}`, which sorts keys by their encoded bytes.

Tags change nothing by themselves. A tagged value converts as the value inside, so a tagged time reads as an `int`.
To see the tag, parse to a `Value` and call `as_tag`.

Reading is strict: trailing bytes, a repeated key, or nesting over 256 levels (16 inside a map key) is
`error.Syntax`. So a stream of several values does not parse in one call. For untrusted input, limit its size before
you parse: the value can take a few hundred times the memory of the input.

`parse` returns a value that owns its data and does not share the input bytes. An integer beyond `int` is a
`Value.uint` or `Value.nint`, for which `as_int` is `none`.

## Real programs

No program in [examples](../../examples) uses `cbor` directly yet.
[sensor_gateway.cy](../../examples/sensor_gateway.cy) reads and writes CBOR through [coap](coap.md), with
`res.cbor(T)` and `coap.cbor(x)`.

From [examples/sensor_gateway.cy](../../examples/sensor_gateway.cy):
```cy
    obs := coap.observe(uri, {accept: coap.Cbor, timeout: time.seconds(20)})!
    while obs.next()! |res|:
        if !res.ok():
            eprint('%{name}: the sensor answered with %{res.status}')
            board.sensors[name].online = false
            return
        board.sensors[name] = {climate: res.cbor(Climate)!, online: true}
```

## See also

[CBOR](../docs.md#cbor) in the manual, [coap](coap.md), [json](json.md) and [binary](binary.md).
