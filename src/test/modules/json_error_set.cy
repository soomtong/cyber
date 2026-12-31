use json
use toon
use t 'test'

-- An exhaustive `switch` over `json.ParseError` needs no `else`.
fn parse_kind(src str) -> str:
    _ = json.parse(src) !else |err|:
        switch err:
            case error.Syntax: return 'syntax'
            case json.ParseError.Unicode: return 'unicode'
    return 'ok'

t.eq('ok', parse_kind('[1]'))
t.eq('syntax', parse_kind('[1,'))
t.eq('unicode', parse_kind(str([]byte{0x22, 0xff, 0x22})))

-- `json.Error` covers both stages of `decode`.
type Point:
    x int
    y int

fn decode_kind(src str) -> str:
    _ = json.decode(Point, src, {ignore_unknown: false}) !else |err|:
        switch err:
            case error.Syntax: return 'syntax'
            case error.Unicode: return 'unicode'
            case error.Type: return 'type'
            case error.MissingField: return 'missing'
            case error.Overflow: return 'overflow'
            case error.UnknownField: return 'unknown'
    return 'ok'

t.eq('ok', decode_kind('{"x": 1, "y": 2}'))
t.eq('syntax', decode_kind('{"x": 1'))
t.eq('type', decode_kind('{"x": 1, "y": true}'))
t.eq('missing', decode_kind('{"x": 1}'))
t.eq('overflow', decode_kind('{"x": 1, "y": 1e300}'))
t.eq('unknown', decode_kind('{"x": 1, "y": 2, "z": 3}'))

-- `json.ConvertError` is the set of `to`.
fn to_kind(v json.Value) -> str:
    _ = json.to(i8, v) !else |err|:
        switch err:
            case error.Type: return 'type'
            case error.MissingField: return 'missing'
            case error.Overflow: return 'overflow'
            case error.UnknownField: return 'unknown'
    return 'ok'

t.eq('ok', to_kind(json.Value.int(5)))
t.eq('overflow', to_kind(json.Value.int(500)))
t.eq('type', to_kind(json.Value.str('5')))

-- A user function with a closed set propagates `json.parse` and `json.to` with `!`.
type ConfigError = json.Error || ConfigOnlyError

type ConfigOnlyError error:
    case BadPort

fn port(src str) -> ConfigError!int:
    v := json.parse(src)!
    p := json.to(int, v['port'])!
    if p < 1 or p > 65535:
        return error.BadPort
    return p

t.eq(8080, port('{"port": 8080}')!)
t.eq(error.Syntax, port('{"port": ').unwrap_error())
t.eq(error.Type, port('{"port": "x"}').unwrap_error())
t.eq(error.BadPort, port('{"port": 0}').unwrap_error())

fn parse_only(src str) -> json.Error!json.Value:
    return json.parse(src)

t.eq(error.Unicode, parse_only(str([]byte{0x22, 0xff, 0x22})).unwrap_error())

-- The toon sets: `toon.EncodeError` for `encode`, `toon.Error` for the rest.
fn encode_kind(v json.Value, indent int) -> str:
    _ = toon.encode(v, {indent: indent}) !else |err|:
        switch err:
            case error.Unicode: return 'unicode'
            case error.Range: return 'range'
    return 'ok'

t.eq('ok', encode_kind(json.Value.str('a'), 2))
t.eq('range', encode_kind(json.Value.str('a'), 0))
t.eq('unicode', encode_kind(json.Value.str(str([]byte{0xff})), 2))

fn decode_toon_kind(src str) -> str:
    _ = toon.from_json(src) !else |err|:
        switch err:
            case error.Syntax: return 'syntax'
            case error.Unicode: return 'unicode'
            case error.Range: return 'range'
    return 'ok'

t.eq('ok', decode_toon_kind('{"a": 1}'))
t.eq('syntax', decode_toon_kind('{"a": '))
t.eq('unicode', decode_toon_kind(str([]byte{0x22, 0xff, 0x22})))

fn to_json(src str) -> toon.Error!str:
    return toon.to_json(src)!

t.eq('{"a":1}', to_json('a: 1')!)
t.eq(error.Syntax, to_json('a: "x').unwrap_error())

--cytest: pass
