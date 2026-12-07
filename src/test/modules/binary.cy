use t 'test'
use binary

-- append and read, both orders, every type.
var out []byte = {}
binary.append(&&out, r32(0x89504e47), .big)
binary.append(&&out, i16(-2), .little)
t.eq([]byte{0x89, 0x50, 0x4e, 0x47, 0xfe, 0xff}, out)
t.eq(r32(0x89504e47), binary.read(r32, out, 0, .big))
t.eq(r32(0x474e5089), binary.read(r32, out, 0, .little))
t.eq(i16(-2), binary.read(i16, out, 4, .little))
t.eq(byte(0x50), binary.read(byte, out, 1))
t.eq(i8(-1), binary.read(i8, out, 5))

var f []byte = {}
binary.append(&&f, 1.5, .big)
binary.append(&&f, f32(-0.25), .little)
binary.append(&&f, int.min, .little)
binary.append(&&f, r64(0xfedcba9876543210), .big)
binary.append(&&f, r16(0xabcd), .little)
binary.append(&&f, i32(-100000), .big)
binary.append(&&f, byte(7))
t.eq(1.5, binary.read(float, f, 0, .big))
t.eq(f32(-0.25), binary.read(f32, f, 8, .little))
t.eq(int.min, binary.read(int, f, 12, .little))
t.eq(r64(0xfedcba9876543210), binary.read(r64, f, 20, .big))
t.eq(r16(0xabcd), binary.read(r16, f, 28, .little))
t.eq(i32(-100000), binary.read(i32, f, 30, .big))
t.eq(byte(7), binary.read(byte, f, 34))
t.eq(35, f.len())
-- The bytes of 1.5 in big endian: 0x3ff8 then zeros.
t.eq([]byte{0x3f, 0xf8, 0, 0, 0, 0, 0, 0}, f[0..8])

-- write in place.
var buf []byte = []byte(4, 0)
binary.write(buf[..], 0, r16(0x0102), .big)
binary.write(buf[..], 2, r16(0x0304), .little)
t.eq([]byte{1, 2, 4, 3}, buf)
binary.write(buf[..], 3, byte(9))
t.eq(byte(9), buf[3])

-- Reader: in order, then EndOfData without moving.
r := binary.Reader(f)
t.eq(1.5, r.read(float, .big)!)
t.eq(f32(-0.25), r.read(f32, .little)!)
r.skip(8)!
t.eq(20, r.pos)
t.eq([]byte{0xfe, 0xdc}, r.take(2)!)
t.eq(13, r.remaining())
r.skip(12)!
t.eq(byte(7), r.read(byte)!)
t.eq(error.EndOfData, r.read(byte).unwrap_error())
t.eq(error.EndOfData, r.take(1).unwrap_error())
t.eq(error.EndOfData, r.skip(-1).unwrap_error())
t.eq(35, r.pos)

-- take_until and rest; a pos outside the data is EndOfData for every read.
c := binary.Reader([]byte{'a', 'b', 0, 'c', '\n', 'd'})
t.eq('ab', str(c.take_until(0)!))
t.eq('c', str(c.take_until('\n')!))
t.eq(error.EndOfData, c.take_until(0).unwrap_error())
t.eq('d', str(c.rest()))
t.eq(0, c.rest().len())
t.eq(0, c.remaining())
c.pos = -1
t.eq(error.EndOfData, c.read(byte).unwrap_error())
t.eq(error.EndOfData, c.take(1).unwrap_error())
t.eq(error.EndOfData, c.skip(1).unwrap_error())
t.eq(0, c.remaining())

-- A copy reads on from the same place.
d := binary.Reader([]byte{1, 2, 3})
d.skip(1)!
ahead := d
t.eq(byte(2), ahead.read(byte)!)
t.eq(1, d.pos)

-- NaN and -0.0 keep their bits; a fixed array is written in place.
var fl []byte = {}
binary.append(&&fl, -0.0, .little)
t.eq([]byte{0, 0, 0, 0, 0, 0, 0, 0x80}, fl)
binary.append(&&fl, f32(0.0) / f32(0.0), .big)
t.eq(true, binary.read(f32, fl, 8, .big) != binary.read(f32, fl, 8, .big))
var arr [4]byte = {0, 0, 0, 0}
binary.write(arr[..], 0, r32(0x01020304), .big)
t.eq(byte(4), arr[3])

--cytest: pass
