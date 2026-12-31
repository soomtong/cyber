use cbor
use math
use t 'test'

type Point:
    x int
    y int

type Box:
    tag str
    at Point
    seen ?r64 = none

type Shape enum:
    case dot
    case at Point

fn bytes(x %T) -> []byte:
    return cbor.encode(x) !else panic('encode')

strict := cbor.DecodeOptions{strict: true}
closed := cbor.DecodeOptions{ignore_unknown: false}
both := cbor.DecodeOptions{strict: true, ignore_unknown: false}
var diag cbor.Diag = {}

-- By default a whole float reads as an integer, and members that are not fields are left out.
loose := cbor.map({{key: cbor.Value.str('x'), value: cbor.Value.float(2.0)}, {key: cbor.Value.str('y'), value: cbor.Value.int(3)}, {key: cbor.Value.str('z'), value: cbor.Value.int(4)}})
p := cbor.to(Point, loose)!
t.eq(2, p.x)
t.eq(2, cbor.decode(Point, bytes(loose))!.x)
t.eq(2, cbor.decode(Point, bytes(loose), {})!.x)

-- `strict` refuses a float for an integer, at its path.
t.eq(error.Type, cbor.to(Point, loose, strict, &&diag).unwrap_error())
t.eq('$.x', diag.path)
t.eq('Expected an integer, found a float.', diag.msg)
t.eq(error.Type, cbor.decode(Point, bytes(loose), strict, &&diag).unwrap_error())
t.eq('$.x', diag.path)
big := cbor.map({{key: cbor.Value.str('tag'), value: cbor.Value.str('a')}, {key: cbor.Value.str('at'), value: cbor.map({{key: cbor.Value.str('x'), value: cbor.Value.int(1)}, {key: cbor.Value.str('y'), value: cbor.Value.int(2)}})}, {key: cbor.Value.str('seen'), value: cbor.Value.float(1.0e19)}})
t.eq(true, cbor.to(Box, big)!.seen.? == r64(1.0e19))
t.eq(error.Type, cbor.to(Box, big, strict, &&diag).unwrap_error())
t.eq('$.seen', diag.path)
-- In a key of a `Map` too.
keys := cbor.map({{key: cbor.Value.float(1.0), value: cbor.Value.str('a')}})
t.eq('a', cbor.to(Map[int, str], keys)![1])
t.eq(error.Type, cbor.to(Map[int, str], keys, strict).unwrap_error())
-- An integer still reads as a float, and a float that is not whole stays a type error.
t.eq(3.0, cbor.to(float, cbor.Value.int(3), strict)!)
t.eq(error.Type, cbor.to(int, cbor.Value.float(2.5)).unwrap_error())

-- `ignore_unknown: false` refuses a member that no field takes, before the fields convert.
t.eq(error.UnknownField, cbor.to(Point, loose, closed, &&diag).unwrap_error())
t.eq('$.z', diag.path)
t.eq('The member is not a field of `Point`.', diag.msg)
odd := cbor.map({{key: cbor.Value.str('x'), value: cbor.Value.int(1)}, {key: cbor.Value.str('y'), value: cbor.Value.int(2)}, {key: cbor.Value.int(7), value: cbor.Value.int(0)}})
t.eq(error.UnknownField, cbor.to(Point, odd, closed, &&diag).unwrap_error())
t.eq('$[7]', diag.path)
missing := cbor.map({{key: cbor.Value.str('x'), value: cbor.Value.int(1)}, {key: cbor.Value.str('q'), value: cbor.Value.int(2)}})
t.eq(error.UnknownField, cbor.to(Point, missing, closed).unwrap_error())
t.eq(error.MissingField, cbor.to(Point, missing).unwrap_error())
-- Inside a choice payload and a `Map` value.
shape := cbor.map({{key: cbor.Value.str('at'), value: loose}})
t.eq(error.UnknownField, cbor.to(Shape, shape, both, &&diag).unwrap_error())
t.eq('$.at.z', diag.path)
t.eq(error.UnknownField, cbor.decode(Map[str, Point], bytes(cbor.map({{key: cbor.Value.str('p'), value: odd}})), closed, &&diag).unwrap_error())
t.eq('$.p[7]', diag.path)
ok := cbor.map({{key: cbor.Value.str('x'), value: cbor.Value.int(1)}, {key: cbor.Value.str('y'), value: cbor.Value.int(2)}})
t.eq(2, cbor.decode(Point, bytes(ok), both)!.y)

-- A key from the input is escaped in the path, and a long one is cut.
key_of := fn(k cbor.Value) -> str:
    m := cbor.map({{key: cbor.Value.str('x'), value: cbor.Value.int(1)}, {key: cbor.Value.str('y'), value: cbor.Value.int(2)}, {key: k, value: cbor.Value.int(0)}})
    _ = cbor.to(Point, m, closed, &&diag) !else:
        return diag.path
    panic('converted')
t.eq('$["a\\"]\\n$.x"]', key_of(cbor.Value.str('a"]\n$.x')))
t.eq('$["' + 'é'.repeat(32) + '..."]', key_of(cbor.Value.str('é'.repeat(40))))
-- Not in the middle of a character: 1 + 31 * 2 bytes, and the next one would end past 64.
t.eq('$["a' + 'é'.repeat(31) + '..."]', key_of(cbor.Value.str('a' + 'é'.repeat(40))))
t.eq("$[h'0aff']", key_of(cbor.Value.bytes({0x0a, 0xff})))
t.eq('$[-3]', key_of(cbor.Value.int(-3)))
t.eq('$[1.5]', key_of(cbor.Value.float(1.5)))
t.eq('$[18446744073709551615]', key_of(cbor.Value.uint(r64.ones)))
-- A float that is not finite is not an integer either.
t.eq(error.Type, cbor.to(int, cbor.Value.float(math.inf), strict, &&diag).unwrap_error())
t.eq('Expected an integer, found a float.', diag.msg)

-- A `Diag` used again starts empty.
_ = cbor.to(Point, ok, both, &&diag)!
t.eq('', diag.msg)
t.eq('', diag.path)

--cytest: pass
