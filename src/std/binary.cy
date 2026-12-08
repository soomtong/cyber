use meta

--| Numbers in bytes, as file formats and network protocols store them: `read` takes an integer or a float out of a
--| byte slice at an offset, `write` puts one in, and `append` adds one at the end. A `Reader` reads one after
--| another and tells when the data ends.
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
--| The types are `byte`, `r16`, `r32`, `r64` (unsigned), `i8`, `i16`, `i32`, `int` (signed, two's complement) and
--| `f32`, `float` (IEEE 754), and the type of a value sets how many bytes it takes: write `r16(n)` for two, since
--| a plain `5` is an `int` of eight. The `Endian` is `.little` or `.big`; a one-byte type needs none. An unsigned
--| value prints as a character (`byte`, `r32`) or in hex (`r16`, `r64`): `int(x)` is the number. The same as Go's
--| `encoding/binary`, Python's `struct`, Node's `Buffer.readUInt32LE` and Zig's `std.mem.readInt`.

--| The errors of a `Reader`.
type Error error:
    --| The data ends before the bytes that were asked for.
    case EndOfData

--| The number of type `T` in the bytes of `data` from `at`. It panics when they go past the end.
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

--| The `byte` or `i8` at `at` of `data`.
fn read(%T type, data [&const]byte, at int) -> T:
    #if size_of(T) != 1:
        meta.error('`binary.read` of `' + type.name(T) + '` needs an `Endian`: `.little` or `.big`.')
    return read(T, data, at, .little)

--| Puts `value` into the bytes of `data` from `at`. It panics when they go past the end.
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

--| Puts the `byte` or `i8` `value` at `at` of `data`.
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

--| Adds the `byte` or `i8` `value` at the end of `buf`.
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

-- The bits of `value` in the low bits of an `r64`.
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

--| Reads numbers and bytes from the start of some data, one after another: for a file header or a message of a
--| protocol. Each read moves `pos` past what it read, and fails with `error.EndOfData`, moving nothing, when the
--| data ends first (or `pos` is outside it). The Reader shares the bytes of `data` and does not copy them, and so
--| do the slices that `take` gives: `clone()` one to change it apart. A copy of a Reader (`saved := r`) reads on
--| from the same place, to look ahead and go back.
type Reader:
    -data []byte
    --| The index of the next byte to read.
    pos   int = 0

fn Reader :: @init(data []byte) -> Self:
    return Reader{data=data}

--| The next number of type `T`.
fn (&&Reader) read(%T type, endian Endian) -> Error!T:
    #n := size_of(T)
    if self.pos < 0 or self.pos > self.data.len() - #{n}:
        return error.EndOfData
    v := read(T, self.data, self.pos, endian)
    self.pos += #{n}
    return v

--| The next `byte` or `i8`.
fn (&&Reader) read(%T type) -> Error!T:
    #if size_of(T) != 1:
        meta.error('`Reader.read` of `' + type.name(T) + '` needs an `Endian`: `.little` or `.big`.')
    return self.read(T, .little)

--| The next `n` bytes.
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

--| The bytes up to the next `delim`, which is read too and not in the result: a string that ends with a NUL
--| (`take_until(0)`), or a line. `error.EndOfData` when no `delim` comes.
fn (&&Reader) take_until(delim byte) -> Error![]byte:
    if self.pos < 0 or self.pos > self.data.len():
        return error.EndOfData
    for self.pos..self.data.len() |i|:
        if self.data[i] == delim:
            res := self.data[self.pos..i]
            self.pos = i + 1
            return res
    return error.EndOfData

--| All the bytes after `pos`, which moves to the end.
fn (&&Reader) rest() -> []byte:
    if self.pos < 0 or self.pos >= self.data.len():
        return {}
    res := self.data[self.pos..]
    self.pos = self.data.len()
    return res

--| The number of bytes after `pos`, 0 when `pos` is outside the data.
fn (&Reader) remaining() -> int:
    if self.pos < 0 or self.pos > self.data.len():
        return 0
    return self.data.len() - self.pos
