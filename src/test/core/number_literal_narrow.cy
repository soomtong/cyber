use test

-- An integer literal expression is computed as an `int`, and its value then takes the narrower type that is expected,
-- at run time and in a `const` alike (N-166).

var b byte = 5
const B byte = 5
test.eq(byte(21), b + 2 * 8)
test.eq(byte(21), B + 2 * 8)
const X = B + 2 * 8
test.eq('byte', type.name(type.of(X)))
-- 300 does not fit a `byte`, but the value 150 does.
test.eq(byte(155), b + 100 * 3 / 2)
const X2 = B + 100 * 3 / 2
test.eq(byte(155), X2)
test.eq(byte(4), b && ~(1 + 2))
const X3 = B && ~(1 + 2)
test.eq(byte(4), X3)
test.eq(byte(40), b << (1 + 2))
var a byte = 200 + 50
const A byte = 200 + 50
test.eq(a, A)
var i i8 = 5
const I i8 = 5
test.eq(i8(105), i + 100 * 3 / 3)
test.eq(i8(3), i + (3 - 5))
const Y = I + (3 - 5)
test.eq(i8(3), Y)
test.eq(i8(-10), i * (2 - 4))
test.eq(i8(20), i << (1 + 1))
var w i32 = 5
test.eq(i32(65541), w + 65536 * 65536 / 65536)
var o ?i16 = 100 * 300 / 7
test.eq(i16(4285), o.?)
-- On the left it takes the type of the right operand too.
test.eq(byte(21), 2 * 8 + b)
const Z = 2 * 8 + B
test.eq(byte(21), Z)
test.eq(byte(3), 8 - b)
const Z2 = 8 - B
test.eq('byte', type.name(type.of(Z2)))
test.eq(byte(64), (1 + 1) << b)
test.eq(i8(-3), (-16 / 2) + i)
test.eq(true, 2 * 3 > b)
test.eq(305, 100 * 3 + int(b))
test.eq(305, 100 * 3 + 5)
-- The switch and the operator of another type.
r := switch int(b):
    case 2 + 3 => 'five'
    else => 'other'
test.eq('five', r)
type V:
    x int
fn `*`(n int, v V) -> int: return n * v.x
test.eq(12, (1 + 2) * V{x: 4})
-- `**` of an `f32`.
var g f32 = 2.5
const G f32 = 2.5
test.eq(f32(6.25), g ** 2)
const GP = G ** 2
test.eq(f32(6.25), GP)
var k f32 = 2 ** 10
test.eq(f32(1024), k)
-- `~` and `>>` work on the bits of the expected type, and a bitwise value can set the top bit of a signed one, as a plain
-- hex literal can.
var m1 byte = ~15 / 16
const M1 byte = ~15 / 16
test.eq(byte(15), m1)
test.eq(byte(15), M1)
var m2 byte = ~0 >> 4
test.eq(byte(15), m2)
var m3 i32 = ~0 >> 28
const M3 i32 = ~0 >> 28
test.eq(i32(15), m3)
test.eq(i32(15), M3)
var m4 i32 = 1 << 31
test.eq(i32(-2147483648), m4)
var ones i32 = -1
test.eq(i32(-16777216), ones && (0xff << 24))
test.eq(i32(0x00ffff00), ones && ~(0xff000000 || 0xff))
const M5 i8 = 0x80 || 1
test.eq(i8(-127), M5)
var m6 byte = 0
test.eq(byte(3), m6 + ~0 % 7)

--cytest: pass
