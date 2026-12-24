use meta

--| Reads and writes numbers in bytes, as file formats and network protocols store them.
--| - `read` takes an integer or a float out of a byte slice at an offset.
--| - `write` puts one into a byte slice at an offset.
--| - `append` adds one at the end.
--| - A `Reader` reads one after another and tells when the data ends.
--|
--| ```cy
--| use binary
--|
--| var out []byte = {}
--| binary.append(&&out, r32(0x89504e47), .big)
--| binary.append(&&out, i16(-2), .little)
--| print(out.len())                           --> 6
--| print(binary.read(i16, out, 4, .little))   --> -2
--|
--| r := binary.Reader(out)
--| magic := r.read(r32, .big)!
--| ```
--| The types are:
--| - unsigned integers: `byte`, `r16`, `r32`, `r64`
--| - signed integers (two's complement): `i8`, `i16`, `i32`, `int`
--| - floats (IEEE 754): `f32`, `float`
--|
--| The type of a value sets how many bytes it takes. Write `r16(n)` for two bytes, since a plain `5` is an `int` of
--| eight. The `Endian` is `.little` or `.big`. A one-byte type needs none.
--|
--| An unsigned value prints as a character (`byte`, `r32`) or in hex (`r16`, `r64`). `int(x)` is the number.
--|
--| Go's `encoding/binary`, Python's `struct`, Node's `Buffer.readUInt32LE` and Zig's `std.mem.readInt` do the same.

--| The errors of a `Reader`.
type Error error:
    --| The data ends before the bytes that were asked for.
    case EndOfData

--| Returns the number of type `T` in the bytes of `data` from `at`. Panics when the bytes go past the end.
fn read(%T type, data [&const]byte, at int, endian Endian) -> T:
    #n := size_of(T)
    check_range(at, #{n}, data.len())
    v := r64(0)
    switch endian:
        case .little:
            #for 0..n |i|:
                v = v || (r64(data[at + #{i}]) << r64(#{i * 8}))
        case .big:
            #for 0..n |i|:
                v = (v << 8) || r64(data[at + #{i}])
    return from_bits(T, v)

--| Returns the `byte` or `i8` at index `at` of `data`.
fn read(%T type, data [&const]byte, at int) -> T:
    #if size_of(T) != 1:
        meta.error('`binary.read` of `' + type.name(T) + '` needs an `Endian`: `.little` or `.big`.')
    return read(T, data, at, .little)

--| Puts `value` into the bytes of `data` from `at`. Panics when the bytes go past the end.
fn write(data [&]byte, at int, value %T, endian Endian):
    #n := size_of(T)
    check_range(at, #{n}, data.len())
    v := to_bits(value)
    switch endian:
        case .little:
            #for 0..n |i|:
                data[at + #{i}] = byte(@bitTrunc(r8, v >> r64(#{i * 8})))
        case .big:
            #for 0..n |i|:
                data[at + #{i}] = byte(@bitTrunc(r8, v >> r64(#{(n - 1 - i) * 8})))

--| Puts `value`, a `byte` or an `i8`, at index `at` of `data`.
fn write(data [&]byte, at int, value %T):
    #if size_of(T) != 1:
        meta.error('`binary.write` of `' + type.name(T) + '` needs an `Endian`: `.little` or `.big`.')
    write(data, at, value, .little)

--| Adds the bytes of `value` at the end of `buf`.
fn append(buf &&[]byte, value %T, endian Endian):
    #n := size_of(T)
    v := to_bits(value)
    switch endian:
        case .little:
            #for 0..n |i|:
                buf.append(byte(@bitTrunc(r8, v >> r64(#{i * 8}))))
        case .big:
            #for 0..n |i|:
                buf.append(byte(@bitTrunc(r8, v >> r64(#{(n - 1 - i) * 8}))))

--| Adds `value`, a `byte` or an `i8`, at the end of `buf`.
fn append(buf &&[]byte, value %T):
    #if size_of(T) != 1:
        meta.error('`binary.append` of `' + type.name(T) + '` needs an `Endian`: `.little` or `.big`.')
    append(buf, value, .little)

-fn check_range(at int, n int, len int):
    if at < 0 or at > len - n:
        unit := if (n == 1) 'byte' else 'bytes'
        panic('%{n} %{unit} at %{at} do not fit in %{len} bytes.')

-fn size_of(%T type) -> int:
    #if T == symbol:
        meta.error('`binary` reads and writes integers and floats, not `symbol`.')
    #else T == f32:
        return 4
    #else T == float:
        return 8
    #else:
        #switch type.info(T):
            #case .int |info|:
                return info.bits / 8
            #case .raw |info|:
                return info.bits / 8
            #else:
                meta.error('`binary` reads and writes integers and floats, not `' + type.name(T) + '`.')

-- Returns the bits of `value` in the low bits of an `r64`.
-fn to_bits(value %T) -> r64:
    #if T == f32:
        return r64(@bitCast(r32, value))
    #else T == float:
        return @bitCast(r64, value)
    #else:
        #switch type.info(T):
            #case .int |info|:
                #if info.bits == 64:
                    return @bitCast(r64, value)
                #else:
                    return r64(@bitCast(Raw[info.bits], value))
            #case .raw |info|:
                return r64(value)
            #else:
                meta.error('`binary` reads and writes integers and floats, not `' + type.name(T) + '`.')

-fn from_bits(%T type, v r64) -> T:
    #if T == f32:
        return @bitCast(f32, @bitTrunc(r32, v))
    #else T == float:
        return @bitCast(float, v)
    #else:
        #switch type.info(T):
            #case .int |info|:
                #if info.bits == 64:
                    return @bitCast(T, v)
                #else:
                    return @bitCast(T, @bitTrunc(Raw[info.bits], v))
            #case .raw |info|:
                #if info.bits == 64:
                    return v
                #else:
                    return @bitTrunc(T, v)
            #else:
                meta.error('`binary` reads and writes integers and floats, not `' + type.name(T) + '`.')

--| Reads numbers and bytes from the start of some data, one after another. Use it for a file header or a message of a
--| protocol.
--|
--| Each read moves `pos` past what it read. When the data ends first, or `pos` is outside the data, the read fails with
--| `error.EndOfData` and does not move `pos`.
--|
--| The Reader shares the bytes of `data` and does not copy them. The slices that `take` returns share them too, so
--| `clone()` a slice before you change it on its own.
--|
--| A copy of a Reader (`saved := r`) reads on from the same place. Use a copy to look ahead and go back.
type Reader:
    -data []byte
    --| The index of the next byte to read.
    pos   int = 0

fn Reader :: @init(data []byte) -> Self:
    return Reader{data=data}

--| Returns the next number of type `T`.
fn (&&Reader) read(%T type, endian Endian) -> Error!T:
    #n := size_of(T)
    if self.pos < 0 or self.pos > self.data.len() - #{n}:
        return error.EndOfData
    v := read(T, self.data, self.pos, endian)
    self.pos += #{n}
    return v

--| Returns the next `byte` or `i8`.
fn (&&Reader) read(%T type) -> Error!T:
    #if size_of(T) != 1:
        meta.error('`Reader.read` of `' + type.name(T) + '` needs an `Endian`: `.little` or `.big`.')
    return self.read(T, .little)

--| Returns the next `n` bytes.
fn (&&Reader) take(n int) -> Error![]byte:
    if n < 0 or self.pos < 0 or self.pos > self.data.len() - n:
        return error.EndOfData
    res := self.data[self.pos..self.pos + n]
    self.pos += n
    return res

--| Moves past the next `n` bytes.
fn (&&Reader) skip(n int) -> Error!void:
    if n < 0 or self.pos < 0 or self.pos > self.data.len() - n:
        return error.EndOfData
    self.pos += n

--| Returns the bytes up to the next `delim`. The `delim` is read too, but it is not in the result. Use it for a string
--| that ends with a NUL (`take_until(0)`), or for a line. Returns `error.EndOfData` when no `delim` comes.
fn (&&Reader) take_until(delim byte) -> Error![]byte:
    if self.pos < 0 or self.pos > self.data.len():
        return error.EndOfData
    for self.pos..self.data.len() |i|:
        if self.data[i] == delim:
            res := self.data[self.pos..i]
            self.pos = i + 1
            return res
    return error.EndOfData

--| Returns all the bytes from `pos` on, and moves `pos` to the end.
fn (&&Reader) rest() -> []byte:
    if self.pos < 0 or self.pos >= self.data.len():
        return {}
    res := self.data[self.pos..]
    self.pos = self.data.len()
    return res

--| Returns the number of bytes from `pos` to the end, or 0 when `pos` is outside the data.
fn (&Reader) remaining() -> int:
    if self.pos < 0 or self.pos > self.data.len():
        return 0
    return self.data.len() - self.pos
