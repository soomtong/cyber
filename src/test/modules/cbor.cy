use cbor
use encoding
use math
use t 'test'

fn hex(data []byte) -> str:
    return encoding.hex_encode(data)

fn read(h str) -> cbor.Value:
    return cbor.parse(encoding.hex_decode(h) !else panic('bad hex')) !else |err|:
        panic('%{h}: %{err}')

fn fail(h str) -> cbor.Diag:
    var diag cbor.Diag = {}
    _ = cbor.parse(encoding.hex_decode(h) !else panic('bad hex'), &&diag) !else:
        return diag
    panic('%{h} was read')

type Color enum:
    case red
    case green

type Shape enum:
    case dot
    case circle float
    case poly   []int

type Reading:
    name  str
    temp  float
    id    ?int
    raw   []byte = {}
    color Color = .red
    shape Shape = .dot

-- Values of Cyber types.
r := Reading{name: 'attic', temp: 21.5, id: none, raw: {1, 2}, color: .green, shape: Shape.circle(2)}
data := cbor.encode(r)!
t.eq('a6646e616d656561747469636474656d70f94d60626964f66372617742010265636f6c6f7265677265656e657368617065a166636972636c65f94000', hex(data))
back := cbor.decode(Reading, data)!
t.eq('attic', back.name)
t.eq(21.5, back.temp)
t.eq(true, back.id == none)
t.eq_slice([]byte{1, 2}, back.raw)
t.eq(Color.green, back.color)
t.eq('2.0', '%{back.shape.!circle}')
-- Fields that are not there.
part := cbor.decode(Reading, cbor.encode(cbor.map({
    {key: cbor.Value.str('name'), value: cbor.Value.str('x')},
    {key: cbor.Value.str('temp'), value: cbor.Value.int(3)},
    {key: cbor.Value.int(9), value: cbor.Value.null},
}))!)!
t.eq(3.0, part.temp)
t.eq(0, part.raw.len())

-- Integers at the edges.
t.eq('3b7fffffffffffffff', hex(cbor.encode(int.min)!))
t.eq(int.min, cbor.decode(int, cbor.encode(int.min)!)!)
t.eq(int.max, cbor.decode(int, cbor.encode(int.max)!)!)
t.eq(r64.ones, cbor.decode(r64, cbor.encode(r64.ones)!)!)
var diag cbor.Diag = {}
t.eq(error.Overflow, cbor.to(int, read('1bffffffffffffffff'), &&diag).unwrap_error())
t.eq('The number `18446744073709551615` does not fit `int`.', diag.msg)
t.eq(error.Overflow, cbor.to(int, read('3bffffffffffffffff'), &&diag).unwrap_error())
t.eq('The number `-18446744073709551616` does not fit `int`.', diag.msg)
t.eq(error.Overflow, cbor.to(int, read('3b8000000000000000'), &&diag).unwrap_error())
t.eq('The number `-9223372036854775809` does not fit `int`.', diag.msg)
t.eq(error.Overflow, cbor.to(byte, cbor.Value.int(256), &&diag).unwrap_error())
t.eq(error.Overflow, cbor.to(i8, cbor.Value.int(-129)).unwrap_error())
t.eq(error.Overflow, cbor.to(r64, cbor.Value.int(-1)).unwrap_error())
t.eq(4, cbor.to(int, cbor.Value.float(4))!)
t.eq(error.Type, cbor.to(int, cbor.Value.float(4.5)).unwrap_error())
t.eq(error.Type, cbor.to(int, cbor.Value.float(math.nan)).unwrap_error())
t.eq(18446744073709551616.0, read('1bffffffffffffffff').as_float().?)
t.eq(-18446744073709551616.0, read('3bffffffffffffffff').as_float().?)

-- Floats take the shortest form that keeps the value.
t.eq('f90001', hex(cbor.encode(1.0 / 16777216.0)!))
t.eq('fa33000000', hex(cbor.encode(1.0 / 33554432.0)!))
t.eq('f903ff', hex(cbor.encode(1023.0 / 16777216.0)!))
t.eq('fa38801000', hex(cbor.encode(1024.5 / 16777216.0)!))
t.eq('f97bff', hex(cbor.encode(65504.0)!))
t.eq('fa477ff000', hex(cbor.encode(65520.0)!))
t.eq('fa00000001', hex(cbor.encode(read('fa00000001'))!))
t.eq('fb3fb999999999999a', hex(cbor.encode(0.1)!))
t.eq('f98000', hex(cbor.encode(-0.0)!))
t.eq('f93e00', hex(cbor.encode(f32(1.5))!))

-- Integer keys, as SenML has them.
senml := read('a3 00 67 75726e3a746d70 02 f94d60 21 fb41d452d9ec200000'.replace(' ', ''))
t.eq('urn:tmp', senml[0].as_str().?)
t.eq(21.5, senml[2].as_float().?)
t.eq(1363896240.5, senml[-2].as_float().?)
t.eq(true, senml[7].is_undefined())
t.eq(true, senml['x'].is_undefined())
t.eq(true, senml.get(7) == none)
var m Map[int, str] = {}
m[3] = 'c'
m[-1] = 'a'
t.eq('a22061610361 63'.replace(' ', ''), hex(cbor.encode(&m)!))
m2 := cbor.decode(Map[int, str], cbor.encode(&m)!)!
t.eq('c', m2[3])
t.eq(2, m2.size())
t.eq(error.Type, cbor.decode(Map[str, str], cbor.encode(&m)!, &&diag).unwrap_error())
t.eq('$[-1]', diag.path)
-- 1 and 1.0 are different keys in CBOR and the same `int`.
t.eq(error.Type, cbor.to(Map[int, int], read('a2010 2f93c0003'.replace(' ', '')), &&diag).unwrap_error())
t.eq('Two keys of the map convert to the same key.', diag.msg)
var wide Map[r64, bool] = {}
wide[r64.ones] = true
t.eq(true, cbor.decode(Map[r64, bool], cbor.encode(&wide)!)![r64.ones])
t.eq(error.Overflow, cbor.to(f32, cbor.Value.float(1e300)).unwrap_error())

-- Keys of any kind.
var d cbor.Dict = {}
d.set(1, cbor.Value.str('int'))
d.set('1', cbor.Value.str('str'))
d.set(cbor.Value.float(1), cbor.Value.str('float'))
d.set(cbor.array({cbor.Value.int(1)}), cbor.Value.str('array'))
d.set(1, cbor.Value.str('new'))
t.eq(4, d.len())
t.eq('new', d.get(1).?.as_str().?)
t.eq('float', d.get(cbor.Value.float(1)).?.as_str().?)
t.eq('array', d.get(cbor.array({cbor.Value.int(1)})).?.as_str().?)
d.set(cbor.Value.uint(5), cbor.Value.null)
d.set(5, cbor.Value.bool(true))
t.eq(5, d.len())
t.eq(true, d.remove(5))
t.eq(5, cbor.to(int, cbor.Value.uint(5))!)
t.eq(-6, cbor.to(int, cbor.Value.nint(5))!)
t.eq(true, d.remove('1'))
t.eq(false, d.contains('1'))

-- Deterministic form: the keys in the order of their bytes (RFC 8949, 4.2.1).
det := read('a8 626161 01 8120 02 20 03 0a 04 1864 05 617a 06 f4 07 8118 64 08'.replace(' ', ''))
t.eq('a80a0418640520 03617a0662616101811864088120 02f407'.replace(' ', ''), hex(cbor.encode(det, {deterministic: true})!))
t.eq(true, read('a201020304').eq(read('a203040102')))
t.eq(false, read('01').eq(read('f93c00')))
t.eq(true, read('f97e00').eq(read('fb7ff8000000000001')))

-- Tags.
when := cbor.tag(1, cbor.Value.int(1700000000))
t.eq('c11a6553f100', hex(cbor.encode(when)!))
t.eq(1700000000, cbor.to(int, when)!)
t.eq(1700000000, cbor.to(?int, when)!.?)
t.eq(1, cbor.to(cbor.Tag, when)!.number)
t.eq(1700000000, when.as_tag().?.value().as_int().?)
t.eq(error.Type, cbor.to(cbor.Tag, cbor.Value.int(1)).unwrap_error())
t.eq(true, cbor.to(?int, cbor.tag(1, cbor.Value.null))! == none)
t.eq(1, cbor.to(?cbor.Tag, when)!.?.number)
t.eq(true, cbor.to(?cbor.Tag, cbor.Value.null)! == none)

-- What cannot be written.
t.eq(error.Unicode, cbor.encode(str([]byte{0xff})).unwrap_error())
t.eq(error.Range, cbor.encode(cbor.Value.simple(24)).unwrap_error())
t.eq(error.Range, cbor.encode(cbor.Value.simple(20)).unwrap_error())
-- The same for keys, and in the deterministic form.
fn as_key(key cbor.Value) -> cbor.Value:
    return cbor.map({{key: key, value: cbor.Value.int(1)}})
for {false, true} |det|:
    t.eq(error.Unicode, cbor.encode(as_key(cbor.Value.str(str([]byte{0xff}))), {deterministic: det}).unwrap_error())
    t.eq(error.Range, cbor.encode(as_key(cbor.Value.simple(24)), {deterministic: det}).unwrap_error())
    t.eq(error.Range, cbor.encode(as_key(as_key(cbor.tag(-1, cbor.Value.null))), {deterministic: det}).unwrap_error())
var twice cbor.Dict = {}
twice.entries.append({key: cbor.Value.int(1), value: cbor.Value.int(2)})
twice.entries.append({key: cbor.Value.int(1), value: cbor.Value.int(3)})
t.eq(error.Range, cbor.encode(cbor.Value.map(twice), {deterministic: true}).unwrap_error())
t.eq(error.Range, cbor.encode(cbor.tag(-1, cbor.Value.null)).unwrap_error())

-- What cannot be read.
t.eq('The map has this key twice.', fail('a2 01 02 01 03'.replace(' ', '')).msg)
t.eq(3, fail('a201020103').pos)
t.eq('The map has this key twice.', fail('a2 f93c00 02 fa3f800000 03'.replace(' ', '')).msg)
t.eq('The map has this key twice.', fail('a2 a201020304 02 a203040102 03'.replace(' ', '')).msg)
t.eq('The map has this key twice.', fail('a2 01 02 1801 03'.replace(' ', '')).msg)
many := 'b814'
for 0..19 |i|:
    many += hex(cbor.encode(i)!) + '00'
t.eq('The map has this key twice.', fail(many + '0300').msg)
t.eq(20, read(many + '1300').len())
t.eq('Expected the end of input after the value, found 1 more bytes.', fail('0000').msg)
t.eq('The length 18446744073709551615 goes past the end of input.', fail('9bffffffffffffffff').msg)
t.eq('The length 4294967295 goes past the end of input.', fail('baffffffff').msg)
t.eq(error.Unicode, cbor.parse({0x61, 0xff}).unwrap_error())
-- Each part of a string must be whole characters.
t.eq(error.Unicode, cbor.parse({0x7f, 0x61, 0xc3, 0x61, 0xbc, 0xff}).unwrap_error())
_ = read('81'.repeat(256) + '00')
t.eq('Values nest deeper than 256 levels.', fail('81'.repeat(257) + '00').msg)
t.eq('Values nest deeper than 256 levels.', fail('c1'.repeat(100000) + '00').msg)
t.eq('Values nest deeper than 256 levels.', fail('9f'.repeat(100000)).msg)
_ = read('a1' + '81'.repeat(16) + '0000')
t.eq('A key of a map nests deeper than 16 levels.', fail('a1' + '81'.repeat(17) + '0000').msg)
-- The limit of a key does not go on in the value.
_ = read('a100' + '81'.repeat(200) + '00')

-- Where a value did not convert.
t.eq(error.Type, cbor.decode([]Reading, cbor.encode(cbor.array({cbor.map({
    {key: cbor.Value.str('name'), value: cbor.Value.int(1)},
})}))!, &&diag).unwrap_error())
t.eq('$[0].name', diag.path)
t.eq('Expected a string, found integer.', diag.msg)
t.eq(error.MissingField, cbor.decode(Reading, {0xa0}, &&diag).unwrap_error())
t.eq('Missing the field `name`.', diag.msg)
-- A `Diag` that is used again.
_ = cbor.parse({0x00, 0x00}, &&diag) !else cbor.Value.null
t.eq(1, diag.pos)
_ = cbor.decode(str, {0x00}, &&diag) !else ''
t.eq(0, diag.pos)

-- The bytes of a value are its own.
buf := []byte{0x42, 1, 2}
own := cbor.parse(buf)!
buf[1] = 9
t.eq_slice([]byte{1, 2}, own.as_bytes().?)
src := []byte{1, 2}
val := cbor.from(src)
src[0] = 9
t.eq_slice([]byte{1, 2}, val.as_bytes().?)

--cytest: pass
