# binary

Reads and writes integers and floats in byte slices, as file formats and network protocols store them. It is what
`struct` is in Python and `pack` in Perl. For a self-describing format use [cbor](cbor.md), and for bytes as text use
[encoding](encoding.md).

```cy
use binary
use test

var out []byte = {}
binary.append(&&out, r32(0x89504e47), .big)
binary.append(&&out, i16(-2), .little)
test.eq(6, out.len())

r := binary.Reader(out)
test.eq(0x89504e47, int(r.read(r32, .big)!))
test.eq(-2, int(r.read(i16, .little)!))
test.eq(0, r.remaining())
```

## API

| Name | What it does |
| --- | --- |
| `read(T, data, at, endian)` | The number of type `T` at the index `at`. |
| `write(data, at, value, endian)` | Puts `value` into `data` at `at`. |
| `append(&&buf, value, endian)` | Adds the bytes of `value` at the end. |
| `Reader(data)` | Reads one value after another. |
| `r.read(T, endian)`, `r.take(n)`, `r.take_until(b)` | A number, `n` bytes, or the bytes before `b`. |
| `r.skip(n)`, `r.rest()`, `r.pos`, `r.remaining()` | Move and look at the position. |

The types are `byte`, `r16`, `r32`, `r64` (unsigned), `i8`, `i16`, `i32`, `int` (signed), `f32` and `float`. The
`Endian` is `.little` or `.big`, and a one-byte type needs none.

`cyber doc --api binary` prints every signature.

## Gotchas

The type of the value sets the number of bytes, not a format string. A plain `5` is an `int` and takes 8 bytes. Write
`r16(n)` for two.

```cy
use binary
use test

var out []byte = {}
binary.append(&&out, 5, .little)
test.eq(8, out.len())
binary.append(&&out, r16(5), .little)
test.eq(10, out.len())
```

`byte` and `r32` print as a character, and `r16` and `r64` print in hex. Convert with `int(x)` before you print or
compute.

```cy
use binary
use test

n := binary.read(r32, []byte{0, 0, 0, 65}, 0, .big)
test.eq('A', '%{n}')
test.eq(65, int(n))
```

`read` and `write` panic when the bytes go past the end, as an index does. A `Reader` returns `error.EndOfData` and
does not move. Use a `Reader`, or check the length, for data that comes from outside.

```cy
use binary
use test

r := binary.Reader([]byte{1, 2})
test.assert(r.read(r32, .big) == error.EndOfData)
test.eq(0, r.pos)
```

A `Reader` and the slices from `take`, `take_until` and `rest` share the bytes of `data`. A write to a slice changes
the data. Use `clone()` to keep a copy of your own. A copy of the Reader (`saved := r`) has its own `pos`, so it can
look ahead.

```cy
use binary
use test

data := []byte{1, 2, 3}
r := binary.Reader(data)
head := r.take(2)!
head[0] = 9
test.eq(9, int(data[0]))

saved := r
_ = saved.read(byte)!
test.eq(2, r.pos)
```

The data is a byte slice, not a `str`: use `s.to_bytes()` for a string, and `str(bytes)` to go back. `str(bytes)` does
not check the encoding, and `str.from_utf8` does.

A length that you read from a file can be larger than the data. `take(int(n))` then fails with `error.EndOfData`, which
is the right place to reject the file.

## Real programs

No program in [examples](../../examples) uses `binary` yet.

## See also

[Binary data](../docs.md#binary-data) in the manual, [io](io.md), [os](os.md) and [encoding](encoding.md).
