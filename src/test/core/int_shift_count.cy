use test

-- A shift amount of the width or more shifts out every bit: `<<` and `>>` give 0 and `asr` gives the sign.
-- A negative amount is a large one. The amount was masked to 8 bits and passed to C, where 64 or more is
-- undefined (findings O-22).
one := 1
neg := -1
for {64, 65, 127, 128, 255, 256, 257, -1} |n|:
    test.eq(0, one << n)
    test.eq(0, neg >> n)
    test.eq(-1, neg.asr(n))
test.eq(-9223372036854775808, one << 63)
test.eq(1, neg >> 63)

-- Compile-time evaluation and constant folding agree.
const C64 = 1 << 64
const C65 = -1 >> 65
const CNEG = 1 << -1
test.eq(0, C64)
test.eq(0, C65)
test.eq(0, CNEG)
test.eq(0, #{1 << 255})
test.eq(0, 1 << 64)

-- A narrow amount is read in its own width: its upper register bits do not count.
var a r16 = 0xffff
var n r16 = 15
test.eq(r16(0x8000), a << n)
n = 16
test.eq(r16(0), a << n)
test.eq(r16(0), a >> n)
var s r16 = 0x0101
test.eq(r16(0xfffe), a << (s + 0xff00))
var b i32 = 1
var m i32 = 31
test.eq(i32(-2147483648), b << m)
m = -1
test.eq(i32(0), b << m)
test.eq(i32(0), b >> m)

-- Small and full width types, and the assigning forms.
var c byte = 0xff
var k byte = 8
test.eq(byte(0), c << k)
var d i8 = -1
var j i8 = -128
test.eq(i8(0), d << j)
test.eq(i8(-1), d)
test.eq(i8(-128), j)
var e r64 = 1
var big r64 = 0xffffffffffffffff
test.eq(r64(0), e << big)
f := 1
f <<= 64
test.eq(0, f)
f = -1
f >>= 70
test.eq(0, f)

fn shifted(x i32) -> i32:
    t := x
    t <<= 40
    return t
const CS = shifted(1)
const CN r16 = r16(1) << r16(16)
test.eq(i32(0), CS)
test.eq(r16(0), CN)

--cytest: pass
