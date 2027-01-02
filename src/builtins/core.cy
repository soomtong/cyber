use meta

--| This module is imported into each module's using namespace.
--| Contains builtin types/functions and common utilities.

--| Sample usage:
--| ```cy
--| -- `print` is available without additional imports.
--| print('hello')
--| ```

--|
--| Functions.
--|

--| Terminates the program with an error message.
#[bind]
fn abort(err str) -> never

fn alloc(%T type) -> Ptr[T]:
    return as alloc_(type.size(T))

--| Allocates memory for `n` elements using the default allocator. Unsafe.
fn alloc(%T type, n int) -> PtrSpan[T]:
    if n == 0:
        return {
            ptr: none,
            length: 0,
        }
    if n < 0:
        panic('Invalid allocation length %{n}.')
    size := type.size(T)
    if size != 0 and n > 0x7fffffffffffffff / size:
        panic('Invalid allocation length %{n}.')
    ptr := alloc_(size * n)
    return (as[Ptr[T]] ptr)[0..n]

#[bind]
-fn alloc_(len int) -> Ptr[byte]

-- Like `alloc_`, but allocates in the heap of `thread`. It is for a `@send` that runs on a different thread than the
-- one it sends to.
#[bind]
fn @alloc_in(thread Thread, len int) -> Ptr[byte]

-- A box object in the heap of `thread`, its payload zeroed, for the `@send` of a box `^T`.
#[bind]
fn @new_box_in(thread Thread, type_id int, size int) -> Ptr[void]

-- Retains an object of the heap of `thread`, which may not be the thread that runs the call.
#[bind]
fn @retain_in(thread Thread, obj Ptr[void])

-- A transfer of `spawn`: the arguments of one `spawn` or one result. Within it, a box that is sent again gets the copy
-- that it got the first time (`@send_box`). `src/send_memo.zig` keeps the copies for the thread that runs the transfer.
#[bind]
fn @send_enter(dst Thread)

#[bind]
fn @send_exit()

-- Panics unless a transfer to `dst` is running: `Thread.send` is only for a `@send` that `spawn` runs.
#[bind]
fn @send_check(dst Thread)

-- The check of the copies that a `@send` of the program made for a transfer of arguments (`@send_verify`,
-- `docs/decisions/project_send_verify.md`).
#[bind]
fn @send_verify_begin()

-- The transfer of a result names the finished thread, whose values a `@send` must neither keep nor change (N-303).
#[bind]
fn @send_result_from(state Ptr[byte])

#[bind]
fn @send_result_compare()

#[bind]
fn @send_verify_result_end(state Ptr[byte])

#[bind]
fn @send_mark(obj Ptr[void]) -> bool

#[bind]
fn @send_mark_buf(buf Ptr[void])

#[bind]
fn @send_verify_end()

#[bind]
fn @send_depth() -> int

#[bind]
fn @send_memo_get(obj Ptr[void], type_id int) -> Ptr[void]

#[bind]
fn @send_memo_put(obj Ptr[void], copy Ptr[void], type_id int)

fn assert(pred bool):
    if !pred:
        panic('Assertion failed.')

fn assert(exp %T, act T):
    if exp != act:
        panic('Expected `%{exp}`, found `%{act}`.')

--| Returns the index of an element that matches the needle, or `none` if there is none.
--| Assumes a sorted span in ascending order.
fn binary_search(len int, needle %T, compare &OpaqueFunc[CompareIndexFn[T]]) -> ?int:
    low := 0
    high := len
    while low < high:
        mid := low + (high - low) / 2
        switch compare.*(needle, mid):
            case .eq: return mid
            case .gt: low = mid + 1
            case .lt: high = mid
    return none

--| Returns the lowest index where the element is greater than or equal to the needle.
--| If no such element exists, the index after the last element is returned.
--| Assumes a sorted span in ascending order.
fn binary_search_lower(len int, needle %T, compare &OpaqueFunc[CompareIndexFn[T]]) -> int:
    if len == 0:
        return 0
    low := 0
    high := len
    while low < high:
        mid := low + (high - low) / 2
        if compare.*(needle, mid) == .gt:
            low = mid + 1
        else:
            high = mid
    return low

--| Logs a deep dump of a value. Records, slices and vectors put each field or element on its own line.
--| Nested strings keep their quotes. Scalars render like `print`.
fn dump(val %T):
    log(dump_str(&val, 0))

fn dump_str(val %T) -> str:
    return dump_str(&val, 0)

fn dump_str(val &%T, indent int) -> str:
    #if T == str:
        return "'" + val.* + "'"
    #else type.is_instance_of(T, Slice) or type.is_instance_of(T, Span) or type.is_instance_of(T, ConstSpan):
        if val.len() == 0:
            return type.name(T) + '{}'
        out := type.name(T) + '{\n'
        for 0..val.len() |i|:
            out += '  '.repeat(indent+1)
            out += dump_elem_str(val, i, indent+1) + '\n'
        out += '  '.repeat(indent)
        out += '}'
        return out
    #else type.is_instance_of(T, Map) or type.is_instance_of(T, HashMap):
        -- Checked before the record branch so the entries show, not the private fields.
        if val.size() == 0:
            return type.name(T) + '{}'
        out := type.name(T) + '{\n'
        for val.* |entry|:
            out += '  '.repeat(indent+1)
            out += dump_str(&entry.key, indent+1) + ': ' + dump_str(&entry.value, indent+1) + '\n'
        out += '  '.repeat(indent)
        out += '}'
        return out
    #else type.is_instance_of(T, Array) or type.is_instance_of(T, ArrayStore):
        if val.len() == 0:
            return type.name(T) + '{}'
        out := type.name(T) + '{\n'
        #if type.is_instance_of(T, Array):
            -- Indexed through borrows, because an element may be of a type that cannot be copied.
            for 0..val.len() |i|:
                out += '  '.repeat(indent+1)
                out += dump_str(&val[i], indent+1) + '\n'
        #else:
            for val.* |elem|:
                out += '  '.repeat(indent+1)
                out += dump_str(&elem, indent+1) + '\n'
        out += '  '.repeat(indent)
        out += '}'
        return out
    #else:
        #switch type.info(T):
            #case .struct |info|:
                #if info.fields.len() == 0:
                    return type.name(T) + '{}'
                #else:
                    out := type.name(T) + '{\n'
                    #for 0..info.fields.len() |i|:
                        #field := info.fields[i]
                        out += '  '.repeat(indent+1)
                        out += '%{#{field.name}}: %{dump_str(&meta.access(val, field.name), indent+1)}\n'
                    out += '  '.repeat(indent)
                    out += '}'
                    return out

            #case .option |info|:
                if meta.is_none(val):
                    return 'none'
                else:
                    return dump_str(&meta.access_option_payload(val.*), indent)

            #case .choice |info|:
                out := type.name(T) + '.'
                switch meta.choice_tag(val.*):
                    #for meta.enum_values(T.Tag) |Tag|:
                        case Tag:
                            out += #{meta.enum_case(Tag).name}
                            #if meta.CasePayload[T, Tag] != void:
                                out += '(' + dump_str(&meta.access_choice_case(val.*, Tag), indent) + ')'
                return out

            #case .enum:
                return type.name(T) + '.' + meta.enum_name(val.*)

            #case .borrow |info|:
                return dump_str(val.*, indent)

            #case .ref |info|:
                -- Skip dereferencing since that would need a dedupe cache.
                return type.name(T)

            #case .vector |info|:
                #if info.len == 0:
                    return type.name(T) + '{}'
                #else:
                    out := type.name(T) + '{\n'
                    for 0..#{info.len} |i|:
                        out += '  '.repeat(indent+1)
                        out += dump_str(&val[i], indent+1) + '\n'
                    out += '  '.repeat(indent)
                    out += '}'
                    return out

            #case .partial_vector:
                if val.len() == 0:
                    return type.name(T) + '{}'
                out := type.name(T) + '{\n'
                for 0..val.len() |i|:
                    out += '  '.repeat(indent+1)
                    out += dump_str(&val[i], indent+1) + '\n'
                out += '  '.repeat(indent)
                out += '}'
                return out

            #else:
                return to_print_string(val.*)

--| Prints a value to the error stream.
#[view]
fn eprint(x %T):
    eprints(x)
    eprints_('\n')

fn eprints(x %T):
    eprints_(to_print_string(x))

#[bind]
-fn eprints_(s str)

--| Frees memory allocated by the default allocator. Unsafe.
#[bind] fn free(ptr Ptr[void])

--| Builds a stack trace and aborts the current thread.
#[bind] fn panic(msg str) -> never

-fn panic_oob(x int) -> never:
    panic('The index %{x} is out of bounds.')

--| Logs a value to the host. Thread-safe.
#[view]
fn log(x %T):
    log_(to_print_string(x))
    
#[bind]
-fn log_(s str)

--| Prints a value to the output stream. Not thread-safe.
#[view]
fn print(x %T):
    prints(x)
    prints_('\n')

fn prints(x %T):
    prints_(to_print_string(x))

#[bind]
-fn prints_(s str)

fn to_print_string(x %T) -> str:
    #if T == bool:
        return str(x)
    #else T == i8:
        return str(x)
    #else T == int:
        return int_fmt(x, .dec)
    #else T == i32:
        return str(x)
    #else T == i16:
        return str(x)
    #else T == byte:
        return str(x)
    #else T == r16:
        return str(x)
    #else T == r32:
        return str(x)
    #else T == r64:
        return str(x)
    #else T == float:
        return str(x)
    #else T == f32:
        return str(x)
    #else T == error:
        return str(x)
    #else T == symbol:
        return str(x)
    #else T == str:
        return x
    #else type.implements(T, Display):
        return x.text()
    #else type.is_instance_of(T, Slice) or type.is_instance_of(T, Span) or type.is_instance_of(T, ConstSpan):
        -- A slice and a span print their elements, `{1, 2, 3}`. A span prints the elements of the value that it views,
        -- not its start and length. An element that cannot be copied (`[&]Array[int]`) is read through a borrow.
        return to_seq_string(x)
    #else !type.is_copyable(T):
        -- A `Map`, an `Array` or a value that holds one is read through a borrow, so nothing is copied.
        return to_borrowed_string(&x)
    #else:
        #switch type.info(T):
            #case .enum:
                return type.name(T) + '.' + meta.enum_name(x)
            #case .option:
                if x |payload|:
                    return to_print_string(payload)
                else:
                    return 'none'
            #case .choice:
                out := type.name(T) + '.'
                switch meta.choice_tag(x):
                    #for meta.enum_values(T.Tag) |Tag|:
                        case Tag:
                            out += #{meta.enum_case(Tag).name}
                            #if meta.CasePayload[T, Tag] != void:
                                out += '(' + to_elem_string(meta.access_choice_case(x, Tag)) + ')'
                return out
            #case .struct |info|:
                parts := []str{}
                #for 0..info.fields.len() |i|:
                    #field := info.fields[i]
                    #if field.name == '0':
                        -- The unnamed field of a newtype `type Id(int)` prints as it is written, `Id{5}`.
                        parts += to_elem_string(meta.access(x, #{field.name}))
                    #else:
                        parts += #{field.name} + ': ' + to_elem_string(meta.access(x, #{field.name}))
                return type.name(T) + '{' + parts.join(', ') + '}'
            #case .vector |info|:
                parts := []str{}
                for 0..#{info.len} |i|:
                    parts += to_elem_string(x[i])
                return '{' + parts.join(', ') + '}'
            #case .partial_vector:
                -- Only the elements up to the length.
                parts := []str{}
                for 0..x.len() |i|:
                    parts += to_elem_string(x[i])
                return '{' + parts.join(', ') + '}'
            #case .borrow |info|:
                #if type.is_copyable(info.child):
                    return to_print_string(x.*)
                #else:
                    return to_borrowed_string(x)
            #case .result:
                -- Script code cannot print a `!T` (`checkPrintCall`). Generic code such as `test.eq` prints the
                -- value or the error.
                val := x !else |err|:
                    return str(err)
                return to_print_string(val)
            #case .ptr |ptr|:
                return '@' + (as[r64] x).fmt()
            #case .func |func|:
                #if func.kind == .ptr:
                    return '@' + (as[r64] x).fmt()
                #else:
                    return type.name(T)
            #case .ref |info|:
                -- A reference is not followed, because it can be part of a cycle. The exception is a type that gives
                -- its own text.
                #if type.implements(info.child, Display):
                    return x.text()
                #else:
                    return type.name(T)
            #case .ref_trait |info|:
                #if info.child == Display:
                    return x.text()
                #else:
                    return type.name(T)
            #case .borrow_trait |info|:
                #if info.child == Display:
                    return x.text()
                #else:
                    return type.name(T)
            #else:
                return type.name(T)

--| Like `to_print_string` but a string nested in a record, choice or sequence keeps its quotes.
-fn to_elem_string(x %T) -> str:
    #if T == str:
        return "'" + x + "'"
    #else:
        #switch type.info(T):
            #case .option:
                if x |payload|:
                    return to_elem_string(payload)
                else:
                    return 'none'
            #else:
                return to_print_string(x)

-- `to_print_string` for a value that cannot be copied. The parts of the value are read through borrows:
-- - A `Map` or `HashMap` gives its entries.
-- - An `Array` or `ArrayStore` gives its elements.
-- - A record, option, choice or vector that holds one of these gives its parts.
-fn to_borrowed_string(x &%T) -> str:
    #if type.implements(T, Display):
        return x.text()
    #else type.is_instance_of(T, Map) or type.is_instance_of(T, HashMap):
        parts := []str{}
        for x.* |entry|:
            parts += to_elem_string(entry.key) + ': ' + to_elem_string(entry.value)
        return '{' + parts.join(', ') + '}'
    #else type.is_instance_of(T, Array):
        -- Indexed through borrows, because an element may be of a type that cannot be copied.
        parts := []str{}
        for 0..x.len() |i|:
            parts += to_borrowed_elem_string(&x[i])
        return '{' + parts.join(', ') + '}'
    #else type.is_instance_of(T, ArrayStore):
        parts := []str{}
        for x.* |elem|:
            parts += to_elem_string(elem)
        return '{' + parts.join(', ') + '}'
    #else:
        #switch type.info(T):
            #case .option:
                if meta.is_none(x):
                    return 'none'
                else:
                    return to_borrowed_elem_string(&meta.access_option_payload(x.*))
            #case .choice:
                out := type.name(T) + '.'
                switch meta.choice_tag(x.*):
                    #for meta.enum_values(T.Tag) |Tag|:
                        case Tag:
                            out += #{meta.enum_case(Tag).name}
                            #if meta.CasePayload[T, Tag] != void:
                                out += '(' + to_borrowed_elem_string(&meta.access_choice_case(x.*, Tag)) + ')'
                return out
            #case .struct |info|:
                parts := []str{}
                #for 0..info.fields.len() |i|:
                    #field := info.fields[i]
                    #if field.name == '0':
                        -- The unnamed field of a newtype `type Id(int)` prints as it is written, `Id{5}`.
                        parts += to_borrowed_elem_string(&meta.access(x, #{field.name}))
                    #else:
                        parts += #{field.name} + ': ' + to_borrowed_elem_string(&meta.access(x, #{field.name}))
                return type.name(T) + '{' + parts.join(', ') + '}'
            #case .vector |info|:
                parts := []str{}
                for 0..#{info.len} |i|:
                    parts += to_borrowed_elem_string(&x[i])
                return '{' + parts.join(', ') + '}'
            #case .partial_vector:
                parts := []str{}
                for 0..x.len() |i|:
                    parts += to_borrowed_elem_string(&x[i])
                return '{' + parts.join(', ') + '}'
            #else:
                return type.name(T)

-- `to_elem_string` for a borrowed part. A copyable part is read by value, any other part through the borrow.
-fn to_borrowed_elem_string(x &%T) -> str:
    #if type.is_copyable(T):
        return to_elem_string(x.*)
    #else:
        return to_borrowed_string(x)

#[bind] fn @compute_int_max(%T type) -> T
#[bind] fn @compute_int_min(%T type) -> T

fn panic_unwrap_error(err error) -> never:
    panic('Unwrapped the error `%{err}`.')

--|
--| Types.
--|

-- Type naming convention:
-- 1. Primitives and immutable value types start with a lower case letter.
-- 2. All other types start with a capital letter.

#[bind] type void _

#[bind] type never _

#[bind] type bool _

fn bool::@init(val int) -> bool:
    return val != 0

fn bool::@init(val float) -> bool:
    return val != 0

fn bool::@init(val str) -> bool:
    return val == 'true'

#[reserve]
fn (bool) `!`() -> bool

#[bind] type symbol _

#[bind] fn (symbol) name() -> str

#[bind] type error _

--| Creates an error from a symbol.
fn error::@init(val symbol) -> error:
    return as val

--| Returns the underlying `symbol`.
fn (error) sym() -> symbol:
    return as self

#[bind] type EvalInt _

--| Const eval string.
#[bind]
type EvalStr _

fn EvalStr::@init(x Self) -> Self:
    return x

#[bind]
fn EvalStr::@init(x %T) -> Self

#[bind]
fn (EvalStr) `+`(o Self) -> Self

#[bind]
fn (EvalStr) len() -> int

#[bind]
fn (EvalStr) @index(idx int) -> byte

type NumberFormatConfig:
    --| `pad` provides the ASCII rune that is used for padding. A byte of 128 or more panics.
    pad   ?byte = none

    --| `width` is the minimum width. Shorter digits are padded at the start. A negative width panics.
    width ?int = none

    --| `sep` provides the ASCII rune that is put between groups of digits. A group has 3 digits in decimal and 4 in the
    --| other bases. The width counts the separators. A byte of 128 or more panics.
    sep   ?byte = none

type FloatFormatConfig:
    --| `pad` provides the ASCII rune that is used for padding. A byte of 128 or more panics.
    pad    ?byte = none

    --| `width` is the minimum width. Shorter text is padded at the start. A negative width panics.
    width  ?int = none

    --| `sep` provides the ASCII rune that is put between groups of 3 digits before the point. The width counts the
    --| separators. A byte of 128 or more panics.
    sep    ?byte = none

    --| `places` is the number of digits after the point, from 0 to 100. Without it, the digits are those of `fmt()`.
    places ?int = none

    --| `digits` is the maximum number of significant digits, from 1 to 17: `3.1068559611866697` with 6 is `3.10686`.
    --| Zeros at the end of the fraction are dropped down to `.0`. `digits` cannot be given with `places`. Without `exp`,
    --| a number with more than `digits` digits before the point, or whose first digit is 5 or more places after it, is
    --| written with an exponent (`1.5e20`, `2.5e-7`), as Python's `g` does.
    digits ?int = none

    --| `exp` writes the number with an exponent (`true`) or without one (`false`): `1.5e20`, `2.5e-7`. The exponent has
    --| no `+` and no leading zeros, so it reads back as a Cyber literal. Without it, only `digits` picks an exponent.
    --| With `places`, that many digits follow the point of the mantissa (`1.50e20`).
    exp    ?bool = none

type byte = Raw[8]
type r8  = Raw[8]
type r16 = Raw[16]
type r32 = Raw[32]
type r64 = Raw[64]
type rsize = if (meta.pointer_width() == 64) r64 else r32

--| Represents a raw integer value that is 8, 16, 32, or 64 bits wide.
#[bind] type Raw[const Bits EvalInt] _

const Raw[]::zero Self = 0
const Raw[]::ones Self = ~0

fn Raw[]::@init(x Self) -> Self:
    return x

fn Raw[]::@init(x %T) -> Self:
    #if T == bool:
        return if (x) 1 else 0
    #else is_newtype_of(T, Self):
        #if is_private_newtype(T):
            #why := 'Cannot convert `' + type.name(T) + '` to `' + type.name(Self) + '`: its field is private. '
            meta.error(why + 'Read it with `.0` in the module that declares it.')
        return meta.access(x, '0')
    #else is_newtype(T):
        #why := 'Cannot convert `' + type.name(T) + '` to `' + type.name(Self) + '`: the newtype wraps another type. '
        meta.error(why + 'Convert its field, `x.0`.')
    #else T == float:
        -- A raw integer is unsigned, but `@floatToInt` gives an `int`. A value in the upper half of `r64` is therefore
        -- lowered by 2^63, converted and moved back up.
        #if Bits == 64:
            if !(x >= 0.0) or x >= 18446744073709551616.0:
                panic('The conversion to `%{type.name(Self)}` would lose data.')
            if x >= 9223372036854775808.0:
                upper := @floatToInt(float, x - 9223372036854775808.0)
                return @bitCast(Self, upper) || (Self(1) << 63)
            return @bitCast(Self, @floatToInt(float, x))
        #else:
            if !(x >= 0.0) or x >= float(1 << Bits):
                panic('The conversion to `%{type.name(Self)}` would lose data.')
            return @bitTrunc(Self, @floatToInt(float, x))
    #else T == f32:
        return Self(f32_to_f64(x))
    #else:
        #switch type.info(T):
            #case .int |int_t|:
                #if int_t.bits == Bits:
                    return @bitCast(Self, x)
                #else int_t.bits > Bits:
                    if (x >> Bits) == 0:
                        return @bitTrunc(Self, x)
                    else:
                        panic('The conversion to `%{type.name(Self)}` would lose data.')
                #else:
                    return @zext(Self, x)
            #case .raw |raw_t|:
                -- `byte(r)` for a rune `r r32` below 0x100. A wider value that does not fit panics.
                #if raw_t.bits > Bits:
                    if (x >> Bits) == 0:
                        return @bitTrunc(Self, x)
                    else:
                        panic('The conversion to `%{type.name(Self)}` would lose data.')
                #else:
                    return @zext(Self, x)
            #else:
                meta.error('Cannot convert `' + type.name(T) + '` to `' + type.name(Self) + '`.')

fn Raw[]::decode(data &[Bits/8]byte) -> Self:
    return Self.decode(data, .little)

--| Returns the integer value of the bytes of `data`, read with the given endian.
fn Raw[]::decode(data &[Bits/8]byte, endian Endian) -> Self:
    switch endian:
        case .little:
            res := Self(0)
            #for 0..Bits/8 |i|:
                res = res || (@zext(Self, data[i]) << (Self(i) * 8))
            return res
        case .big:
            res := Self(0)
            #for 0..Bits/8 |i|:
                res = (res << 8) || @zext(Self, data[i])
            return res

#[reserve] fn (Raw[]) `~`() -> Self
#[reserve] fn (Raw[]) `<`(right Self) -> bool
#[reserve] fn (Raw[]) `<=`(right Self) -> bool
#[reserve] fn (Raw[]) `>`(right Self) -> bool
#[reserve] fn (Raw[]) `>=`(right Self) -> bool
#[reserve] fn (Raw[]) `+`(right Self) -> Self
#[reserve] fn (Raw[]) `-`(right Self) -> Self
#[reserve] fn (Raw[]) `*`(right Self) -> Self
#[reserve] fn (Raw[]) `/`(right Self) -> Self
#[reserve] fn (Raw[]) `%`(right Self) -> Self
#[reserve] fn (Raw[]) `&&`(right Self) -> Self
#[reserve] fn (Raw[]) `||`(right Self) -> Self
#[reserve] fn (Raw[]) `~`(right Self) -> Self
#[reserve] fn (Raw[]) `<<`(right Self) -> Self
#[reserve] fn (Raw[]) `>>`(right Self) -> Self

fn (Raw[]) fmt() -> str:
    return self.fmt(.hex)

--| Formats the integer (interpreted as unsigned) using a NumberFormat.
fn (Raw[]) fmt(format NumberFormat) -> str:
    switch format:
        case .bin:
            return '0b' + raw_fmt(self, format, {})
        case .oct:
            return '0o' + raw_fmt(self, format, {})
        case .hex:
            return '0x' + raw_fmt(self, format, {})
        else:
            return raw_fmt(self, format, {})

fn (Raw[]) fmt(format NumberFormat, config NumberFormatConfig) -> str:
    return raw_fmt(self, format, config)

#[bind] fn raw_fmt(x r64, format NumberFormat, config NumberFormatConfig) -> str

-- The tests and case mappings of a rune, which is an `r32` from `str.runes` or `rune_at`. They use the Unicode tables
-- of `regex`. The names are those of Go's `unicode` package.

--| Whether the rune is a letter of any script (general category L): `'é'`, `'세'` and `'Ж'` are.
#[cond=Bits == 32]
fn (Raw[]) is_letter() -> bool:
    return str.rune_in(int(self), 0)

--| Whether the rune is a decimal digit of any script (Nd): `'7'` and `'٧'` are, `'½'` is not.
#[cond=Bits == 32]
fn (Raw[]) is_digit() -> bool:
    return str.rune_in(int(self), 1)

--| Whether the rune is a number of any kind (N): a digit, `'Ⅻ'` or `'½'`.
#[cond=Bits == 32]
fn (Raw[]) is_number() -> bool:
    return str.rune_in(int(self), 2)

--| Whether the rune is white space (White_Space): a space, a tab, a line break, `U+00A0` or `U+3000`.
#[cond=Bits == 32]
fn (Raw[]) is_space() -> bool:
    return str.rune_in(int(self), 3)

--| Whether the rune is an upper case letter (Lu).
#[cond=Bits == 32]
fn (Raw[]) is_upper() -> bool:
    return str.rune_in(int(self), 4)

--| Whether the rune is a lower case letter (Ll).
#[cond=Bits == 32]
fn (Raw[]) is_lower() -> bool:
    return str.rune_in(int(self), 5)

--| Whether the rune is punctuation (P): `'!'`, `'«'` and `'。'` are, `'+'` and `'$'` are symbols.
#[cond=Bits == 32]
fn (Raw[]) is_punct() -> bool:
    return str.rune_in(int(self), 6)

--| Whether the value is a Unicode scalar value: up to `0x10FFFF` and not a surrogate.
#[cond=Bits == 32]
fn (Raw[]) is_rune() -> bool:
    n := int(self)
    return n <= 0x10ffff and (n < 0xd800 or n > 0xdfff)

--| Returns the number of bytes of the rune in UTF-8, 1 to 4. This is the number of bytes that `str.runes` steps over.
--| A value that is not a rune counts as U+FFFD, 3 bytes. The method is like Rust's `char::len_utf8`.
#[cond=Bits == 32]
fn (Raw[]) len_utf8() -> int:
    n := int(self)
    if n < 0x80:
        return 1
    if n < 0x800:
        return 2
    if n < 0x10000 or !self.is_rune():
        return 3
    return 4

--| Returns the upper case of the rune: `'é'` gives `'É'`. The simple mapping is used, which maps one rune to one rune,
--| so `'ß'` stays `'ß'`. `str.upper` maps whole strings and turns `'ß'` into `'SS'`.
#[cond=Bits == 32]
fn (Raw[]) upper() -> r32:
    return r32(str.rune_case(int(self), true))

--| Returns the lower case of the rune. The simple mapping is used, which maps one rune to one rune.
#[cond=Bits == 32]
fn (Raw[]) lower() -> r32:
    return r32(str.rune_case(int(self), false))


type i8  = Int[8]
type i16 = Int[16]
type i32 = Int[32]
type i64 = Int[64]
type int = Int[64]
type isize = if (meta.pointer_width() == 64) i64 else i32

--| A two's complement signed integer that is 8, 16, 32, or 64 bits wide.
#[bind] type Int[const Bits EvalInt] _

const Int[]::min = @compute_int_min(Self)
const Int[]::max = @compute_int_max(Self)

const Int[]::umin Self = 0
const Int[]::umax Self = -1

fn Int[]::@init(x Self) -> Self:
    return x

#[bind]
fn Int[]::@init(x %T) -> Self:
    #if T == str:
        return Self.parse(x) !else 0
    #else is_newtype_of(T, Self):
        #if is_private_newtype(T):
            #why := 'Cannot convert `' + type.name(T) + '` to `' + type.name(Self) + '`: its field is private. '
            meta.error(why + 'Read it with `.0` in the module that declares it.')
        return meta.access(x, '0')
    #else is_newtype(T):
        #why := 'Cannot convert `' + type.name(T) + '` to `' + type.name(Self) + '`: the newtype wraps another type. '
        meta.error(why + 'Convert its field, `x.0`.')
    #else T == bool:
        return if (x) 1 else 0
    #else Bits == 64 and (T == symbol or T == error):
        -- The id of a name. Only this and `as` give it: a name does not convert to `int` by itself.
        return as[Self] x
    #else T == float:
        i_64 := @floatToInt(float, x)
        return Self(i_64)
    #else T == f32:
        i_64 := @floatToInt(f32, x)
        return Self(i_64)
    #else:
        #switch type.info(T):
            #case .int |int_t|:
                #if int_t.bits < Bits:
                    return @sext(Self, x)
                #else int_t.bits > Bits:
                    if x > Self.max or x < Self.min:
                        panic('The conversion from `%{x}` to `%{type.name(Self)}` would lose data.')
                    return @bitTrunc(Self, x)
                #else:
                    return x
            #case .enum:
                return Self(@enumToInt(x))
            #case .error:
                #if Bits == 64:
                    return as[Self] x
                #else:
                    meta.error('Cannot convert `' + type.name(T) + '` to `' + type.name(Self) + '`.')
            #else:
                meta.error('Cannot convert `' + type.name(T) + '` to `' + type.name(Self) + '`.')

fn Int[]::unsigned(x %T) -> Self:
    #if T == bool:
        return if (x) 1 else 0
    #else T == float:
        i_64 := @floatToInt(float, x)
        return Self.unsigned(i_64)
    #else T == f32:
        i_64 := @floatToInt(f32, x)
        return Self.unsigned(i_64)
    #else:
        #switch type.info(T):
            #case .int |int_t|:
                -- Interprets `x` int as unsigned.
                #if int_t.bits == Bits:
                    return x
                #else int_t.bits > Bits:
                    if (x >> Bits) == 0:
                        return @bitTrunc(Self, x)
                    else:
                        panic('The conversion to `%{type.name(Self)}` would lose data.')
                #else:
                    return @zext(Self, x)
            #else:
                meta.error('Cannot convert `' + type.name(T) + '` to `' + type.name(Self) + '`.')

--| The errors of `int.parse`. `InvalidCharacter` is for an empty string or a byte that is not a digit of the base.
--| `Overflow` is for a number that does not fit the integer type.
type ParseIntError error:
    case InvalidCharacter
    case Overflow

--| The error of `float.parse`: the string is not a number.
type ParseFloatError error:
    case InvalidCharacter

--| The error of `str.from_utf8`: the bytes are not valid UTF-8.
type Utf8Error error:
    case Unicode

--| The error of `meta.enum_from_int`: no case of the enum has the integer value.
type EnumValueError error:
    case InvalidArgument

--| The error of a scope whose deadline is due (`Scope.timeout`).
type TimeoutError error:
    case TimedOut

--| Parses decimal digits with an optional `-` or `+` in front. Fails with `error.InvalidCharacter` or `error.Overflow`.
fn Int[]::parse(s str) -> ParseIntError!Self:
    #if Self == int:
        -- The common case, `int(s)`, is native. It fails in the same order as the loop below.
        var res int = 0
        switch str_parse_dec(&s, &&res):
            case 0: return res
            case 1: return error.InvalidCharacter
            else: return error.Overflow
    #else:
        return Self.parse(s, .dec)

-- Parses decimal digits with an optional `-` or `+` into `out`. Returns 0, or 1 for a byte that is not a digit (also an
-- empty string or a sign alone), or 2 when the number does not fit in an `int`. Every byte is checked before overflow.
#[bind] -fn str_parse_dec(s &str, out &&int) -> int

--| Parses digits in the base of `format`, with an optional `-` or `+` in front: `int.parse('-101', .bin)` is `-5`.
--| Hex digits can be in either case. A prefix (`0b`, `0o`, `0x`) and digit separators are not digits, so the function
--| reads back what `fmt(format)` writes. Fails with `error.InvalidCharacter` or `error.Overflow`. The format `.ch`
--| panics.
fn Int[]::parse(s str, format NumberFormat) -> ParseIntError!Self:
    base := 10
    switch format:
        case .bin: base = 2
        case .oct: base = 8
        case .dec: base = 10
        case .hex: base = 16
        case .ch: panic('`.ch` is not a base to parse digits in.')
    slen := s.len()
    start := 0
    neg := false
    -- `i < slen` holds at every read, so the bytes are read without the bounds check of `s[i]`.
    buf := s.ptr
    if slen > 0:
        if buf[0] == '-':
            neg = true
            start = 1
        else buf[0] == '+':
            start = 1
    if start == slen:
        return error.InvalidCharacter

    -- Checks every digit before overflow.
    for start..slen |i|:
        if digit_value(buf[i]) >= base:
            return error.InvalidCharacter
    -- Accumulates as a negative number so that `Self.min` fits.
    lim := Self.min / Self(base)
    res := Self(0)
    for start..slen |i|:
        d := Self(digit_value(buf[i]))
        if res < lim:
            return error.Overflow
        res = res * Self(base)
        if res < Self.min + d:
            return error.Overflow
        res = res - d
    if neg:
        return res
    if res == Self.min:
        return error.Overflow
    pos := -res
    return pos

-- The value of an ASCII digit in bases up to 16, or 16 for a byte that is not a digit.
fn digit_value(b byte) -> int:
    if b >= '0' and b <= '9':
        return int(b - '0')
    if b >= 'a' and b <= 'f':
        return int(b - 'a') + 10
    if b >= 'A' and b <= 'F':
        return int(b - 'A') + 10
    return 16

#[reserve] fn (Int[]) `~`() -> Self
#[reserve] fn (Int[]) `-`() -> Self
#[reserve] fn (Int[]) `<`(right Self) -> bool
#[reserve] fn (Int[]) `<=`(right Self) -> bool
#[reserve] fn (Int[]) `>`(right Self) -> bool
#[reserve] fn (Int[]) `>=`(right Self) -> bool
#[reserve] fn (Int[]) `+`(right Self) -> Self
#[reserve] fn (Int[]) `-`(right Self) -> Self
#[reserve] fn (Int[]) `*`(right Self) -> Self
#[reserve] fn (Int[]) `/`(right Self) -> Self
#[reserve] fn (Int[]) `%`(right Self) -> Self
#[reserve] fn (Int[]) `&&`(right Self) -> Self
#[reserve] fn (Int[]) `||`(right Self) -> Self
#[reserve] fn (Int[]) `~`(right Self) -> Self
#[reserve] fn (Int[]) `<<`(right Self) -> Self
#[reserve] fn (Int[]) `>>`(right Self) -> Self

fn (Int[]) ult(right Self) -> bool:
    return (as[Raw[Bits]] self) < (as[Raw[Bits]] right)

fn (Int[]) ule(right Self) -> bool:
    return (as[Raw[Bits]] self) <= (as[Raw[Bits]] right)

fn (Int[]) ugt(right Self) -> bool:
    return (as[Raw[Bits]] self) > (as[Raw[Bits]] right)

fn (Int[]) uge(right Self) -> bool:
    return (as[Raw[Bits]] self) >= (as[Raw[Bits]] right)

--| Returns `self + right`, wrapped at the width of the type. Where this wraps, `+` panics with 'Integer overflow.'.
--| Wrapping is for hashes, checksums and random numbers.
fn (Int[]) wrapping_add(right Self) -> Self:
    return (as[Raw[Bits]] self) + (as[Raw[Bits]] right)

--| Returns `self - right`, wrapped at the width of the type.
fn (Int[]) wrapping_sub(right Self) -> Self:
    return (as[Raw[Bits]] self) - (as[Raw[Bits]] right)

--| Returns `self * right`, wrapped at the width of the type.
fn (Int[]) wrapping_mul(right Self) -> Self:
    return (as[Raw[Bits]] self) * (as[Raw[Bits]] right)

--| `self + right`, or `none` when it does not fit in the type.
fn (Int[]) checked_add(right Self) -> ?Self:
    res := self.wrapping_add(right)
    -- Both operands have the sign that the wrapped result lacks.
    if ((self ~ res) && (right ~ res)) < 0:
        return none
    return res

--| `self - right`, or `none` when it does not fit in the type.
fn (Int[]) checked_sub(right Self) -> ?Self:
    res := self.wrapping_sub(right)
    -- The operands differ in sign and the wrapped result has the sign of `right`.
    if ((self ~ right) && (self ~ res)) < 0:
        return none
    return res

--| `self * right`, or `none` when it does not fit in the type.
fn (Int[]) checked_mul(right Self) -> ?Self:
    if self == 0:
        return 0
    if self == -1:
        if right == Self.min:
            return none
        return -right
    res := self.wrapping_mul(right)
    if res / self != right:
        return none
    return res

--| `self / right`, or `none` when `right` is 0 or the quotient does not fit in the type (`Self.min / -1`).
fn (Int[]) checked_div(right Self) -> ?Self:
    if right == 0:
        return none
    if right == -1:
        if self == Self.min:
            return none
    return self / right

--| `self % right`, or `none` when `right` is 0. The remainder by -1 is 0, even for `Self.min`, as with `%`.
fn (Int[]) checked_rem(right Self) -> ?Self:
    if right == 0:
        return none
    return self % right

fn (Int[]) umul(right Self) -> Self:
    return (as[Raw[Bits]] self) * (as[Raw[Bits]] right)

fn (Int[]) udiv(right Self) -> Self:
    return (as[Raw[Bits]] self) / (as[Raw[Bits]] right)

fn (Int[]) umod(right Self) -> Self:
    return (as[Raw[Bits]] self) % (as[Raw[Bits]] right)

fn (Int[]) asr(right Self) -> Self:
    return @asr(self, right)

#[bind]
fn @asr(x Int[%Bits], amt Int[Bits])

fn (Int[]) `**`(e Self) -> Self:
    b := self 
    if e < 0:
        -- `1 / b ** -e` without its fraction, so only 1 and -1 give more than 0.
        -- A base of 0 gives 0 too.
        if b == -1:
            return if (e && 1 == 0) 1 else -1
        return if (b == 1) 1 else 0

    result := Self(1)
    while:
        if e && 1 > 0:
            result *= b
        e >>= 1
        if e == 0:
            break
        b *= b
    return result

fn (Int[]) fmt() -> str:
    return int_fmt(self, .dec)

--| Formats the integer using a NumberFormat.
fn (Int[]) fmt(format NumberFormat) -> str:
    return int_fmt(self, format)

#[bind] fn int_fmt(x int, format NumberFormat) -> str

--| Formats the integer using a NumberFormat and a NumberFormatConfig: `n.fmt(.dec, {sep: ','})` is `1,234,567`.
fn (Int[]) fmt(format NumberFormat, config NumberFormatConfig) -> str:
    return int_fmt_config(self, format, config)

#[bind] fn int_fmt_config(x int, format NumberFormat, config NumberFormatConfig) -> str

fn (Int[]) ufmt() -> str:
    return self.ufmt(.dec)

--| Formats the integer (interpreted as unsigned) using a NumberFormat.
fn (Int[]) ufmt(format NumberFormat) -> str:
    return (as[r64] self).fmt(format)

#[bind] fn @bitTrunc(%T type, src Code) -> T

--| Sign extension.
#[bind] fn @sext(%T type, src %S) -> T

--| Zero extension.
#[bind] fn @zext(%T type, src %S) -> T

#[bind] fn @floatToInt(%F type, x Code) -> int
#[bind] fn @intToFloat(%F type, x Code) -> F

type Endian enum:
    case little
    case big

type NumberFormat enum:
    --| UTF-8 character.
    case ch
    --| binary
    case bin
    --| decimal
    case dec
    --| hexadecimal
    case hex
    --| octal
    case oct

type f32   = Float[32]
type f64   = Float[64]
type float = Float[64]

#[bind] type Float[const Bits EvalInt] _

fn Float[]::@init(x Self) -> Self:
    return x

fn Float[]::@init(x int) -> Self:
    return @intToFloat(Self, x)

fn Float[]::@init(x %T) -> Self:
    #if T == bool:
        return if (x) 1 else 0
    #else is_newtype_of(T, Self):
        #if is_private_newtype(T):
            #why := 'Cannot convert `' + type.name(T) + '` to `' + type.name(Self) + '`: its field is private. '
            meta.error(why + 'Read it with `.0` in the module that declares it.')
        return meta.access(x, '0')
    #else is_newtype(T):
        #why := 'Cannot convert `' + type.name(T) + '` to `' + type.name(Self) + '`: the newtype wraps another type. '
        meta.error(why + 'Convert its field, `x.0`.')
    #else T == f32:
        return f32_to_f64(x)
    #else T == float:
        return f64_to_f32(x)
    #else T == str:
        #if Bits == 64:
            return atof(x)
        #else:
            return atof32(x)
    #else:
        meta.error('Cannot convert `' + type.name(T) + '` to `' + type.name(Self) + '`.')

--| Parses a decimal number such as `'1.5'`, `'-2'`, `'.5'`, `'1e3'`, `'inf'` or `'nan'` (`inf`, `infinity` and `nan` in
--| any case). Spaces around the number, `_` between digits and hex (`'0x10'`) are not allowed: it reads data, not Cyber
--| literals. Fails with `error.InvalidCharacter` for a string that is not a number, where `float(s)` gives 0.
fn Float[]::parse(s str) -> ParseFloatError!Self:
    if !is_float_str(s):
        return error.InvalidCharacter
    return Self(s)

#[bind] fn is_float_str(x str) -> bool
#[bind] fn atof(x str) -> float
#[bind] fn atof32(x str) -> f32
#[bind] fn float_pow(x, y float) -> float
#[bind] fn float_pow32(x, y f32) -> f32
#[bind] fn f32_to_f64(x f32) -> float
#[bind] fn f64_to_f32(x float) -> f32
#[bind] fn f64_fmt(x float) -> str
#[bind] fn f32_fmt(x f32) -> str

#[reserve] fn (Float[]) `-`() -> Self
#[reserve] fn (Float[]) `<`(right Self) -> bool
#[reserve] fn (Float[]) `<=`(right Self) -> bool
#[reserve] fn (Float[]) `>`(right Self) -> bool
#[reserve] fn (Float[]) `>=`(right Self) -> bool
#[reserve] fn (Float[]) `+`(right Self) -> Self
#[reserve] fn (Float[]) `-`(right Self) -> Self
#[reserve] fn (Float[]) `*`(right Self) -> Self
#[reserve] fn (Float[]) `/`(right Self) -> Self
#[reserve] fn (Float[]) `%`(right Self) -> Self
fn (Float[]) `**`(right Self) -> Self:
    #if Bits == 64:
        return float_pow(self, right)
    #else:
        return float_pow32(self, right)

fn (Float[]) abs() -> Self:
    return @fabs(self)

#[bind] fn @fabs(x Float[%Bits]) -> Float[Bits]

--| Returns the text of the float, the same as `str(x)` and `print`. The text has the shortest digits that read back
--| as the same value, in plain decimals. A finite value without a fraction gets `.0` (`3.0`, `-0.0`). Infinity and NaN
--| are `inf`, `-inf` and `nan`.
fn (Float[]) fmt() -> str:
    #if Self == float:
        return f64_fmt(self)
    #else Self == f32:
        return f32_fmt(self)
    #else:
        meta.unsupported()

--| Formats the float using a FloatFormatConfig: `x.fmt({places: 2, sep: ','})` is `1,234.50` for `1234.5`.
--| `places` rounds the digits that `fmt()` shows. A half is rounded away from zero, so `2.675` gives `2.68`.
fn (Float[]) fmt(config FloatFormatConfig) -> str:
    #if Self == float:
        return f64_fmt_config(self, config)
    #else Self == f32:
        return f32_fmt_config(self, config)
    #else:
        meta.unsupported()

#[bind] fn f64_fmt_config(x float, config FloatFormatConfig) -> str
#[bind] fn f32_fmt_config(x f32, config FloatFormatConfig) -> str

#[bind]
type Object:
    inner Ptr[void]

fn Object::@init(ref ^%T) -> Object:
    -- Ensure @deinitObject is expanded for the type that marks the box. That type is `T`, or `^T` for a box of a `Func`
    -- (`@boxMarkedByRef`).
    #if @boxMarkedByRef(T):
        _ = @deinitObject[^T]
    #else:
        _ = @deinitObject[T]
    @retain(as ref)
    return {inner: as ref}

fn (&Object) @copy() -> Self:
    @retain(self.inner)
    return {
        inner: self.inner,
    }

fn (&Object) @deinit():
    if @releaseOnly(self.inner):
        @destructBox(self.inner)

fn (&Object) downcast(%Ref type) -> Ref:
    -- The box of a `Func` is marked with `^Func` (`@boxMarkedByRef`).
    #child_t := type.info(Ref).!ref.child
    #exp_t := if (@boxMarkedByRef(child_t)) Ref else child_t
    if self.type() == type.id(exp_t):
        @retain(self.inner)
        return as self.inner
    else:
        panic('Expected `%{type.name(Ref)}` (type id %{type.id(exp_t)}) for the downcast, found type id %{self.type()}.')
    
#[bind] fn (&Object) type() -> int

fn (&Object) to_string() -> str:
    -- `self.inner` is read through `Ptr[T]`. A cast to `^T` would make an owning reference
    -- without a retain, and its release would free the box that `self` still owns.
    -- Each case reads the box with its own type so a narrow value is not read past its size.
    obj_type := self.type()
    switch obj_type:
        case type.id(bool):
            value := (as[Ptr[bool]] self.inner).*
            return if (value) 'true' else 'false'
        case type.id(r8):
            return (as[Ptr[r8]] self.inner).*.fmt()
        case type.id(r16):
            return (as[Ptr[r16]] self.inner).*.fmt()
        case type.id(r32):
            return (as[Ptr[r32]] self.inner).*.fmt()
        case type.id(r64):
            return (as[Ptr[r64]] self.inner).*.fmt()
        case type.id(i8):
            return (as[Ptr[i8]] self.inner).*.fmt()
        case type.id(i16):
            return (as[Ptr[i16]] self.inner).*.fmt()
        case type.id(i32):
            return (as[Ptr[i32]] self.inner).*.fmt()
        case type.id(int):
            return (as[Ptr[int]] self.inner).*.fmt()
        case type.id(float):
            return (as[Ptr[float]] self.inner).*.fmt()
        case type.id(error):
            return 'error.' + (as[Ptr[error]] self.inner).*.sym().name()
        case type.id(symbol):
            return 'symbol.' + (as[Ptr[symbol]] self.inner).*.name()
        case type.id(str):
            return (as[Ptr[str]] self.inner).*
        else:
            return 'Object'

type TaskCallback = fn() -> void

#[bind] type Any _
#[bind] type dependent _
#[bind] type Infer _

type type = meta.type
type PartialStructLayout = meta.PartialStructLayout
type Code = meta.Code

--| A buffer of `length` elements that can only be created as an object.
--| Unsafe because elements are not guaranteed to be initialized.
type RawBuffer[T Any]:
    length int
    data   void

fn RawBuffer[]::@init(nelems int) -> ^Self:
    -- The host writes `length` as part of the allocation. If the script wrote it afterwards, the VM could stop between
    -- the two steps, and the sweep would find a buffer without a length.
    ptr := @new_buffer_undef(type.id(Self), 8 + nelems * type.size(T), nelems)
    return as move ptr

fn (&RawBuffer[]) @size() -> int:
    return 8 + self.length * type.size(T)

fn (&RawBuffer[]) elems() -> PtrSpan[T]:
    return (as[Ptr[T]] *self.data)[0..self.length]

fn (&RawBuffer[]) elems_ptr() -> Ptr[T]:
    return as *self.data

fn (&RawBuffer[]) len() -> int:
    return self.length

fn (&RawBuffer[]) @deinit():
    #if type.managed(T):
        buf := as[Ptr[T]] *self.data
        for 0..self.length |i|:
            @destruct(T, buf + i)

--| An implicit trait that describes a type that allows implicit copying.
--| A type is `Copyable` if these two conditions are met:
--| 1. All its members are `Copyable` or the `@copy` method is implemented.
--| 2. The type does not also implement `NoCopy`.
type Copyable trait

fn Copyable::@predicate(T type) -> bool:
    return type.is_copyable(T)

--| Describes a type that forbids implicit copying, even when the type is implicitly `Copyable`.
#[bind]
type NoCopy trait

--| Gives a newtype the listed operators of the number type that it wraps. With `with Ops[`+`, `-`, `<`]` in a newtype
--| `Meters`, `a + b` is `Meters{a.0 + b.0}` and `a < b` is `a.0 < b.0`. Both operands are of the newtype, except that
--| the count of a shift (`<<`, `>>`) is of the field type. `-` also gives the unary `-a`. A type does not implement
--| `Ops` itself.
type Ops trait

--| A type that gives its own text to `str(x)`, `print`, `%{x}` and `join`, in place of the record form
--| `Point{x: 1, y: 2}`. The type must be declared with `with Display`. A `text()` method alone does not change the text.
--| The REPL still shows the fields.
--| ```cy
--| type Point:
--|     with Display
--|     x int
--|     y int
--|
--| fn (&Point) text() -> str:
--|     return '(%{self.x}, %{self.y})'
--|
--| print(Point{x: 1, y: 2})     --> (1, 2)
--| ```
type Display trait:
    fn text() -> str

type ExDefaultInner[T Any]:
    child T
    ex_borrow bool
    borrow bool

type ExInner[T Any] const:
    if meta.has_decl(T, '$acquire_ex_borrow'):
        return T
    else:
        return ExDefaultInner[T]

--| Exclusive borrow container.
--| Allows exclusive borrowing to a child `T` in a shared reference `^Ex[T]`.
--| Defers borrow checking to runtime.
type Ex[T Any]:
    inner ExInner[T]

fn (&Ex[]) ex_borrow() -> RtExBorrow[T]:
    -- TODO: Check for trait instead.
    #if meta.has_decl(T, '$acquire_ex_borrow'):
        if !self.inner.@acquire_borrow():
            panic('Cannot take an exclusive borrow.')
        return @unsafeCast(&&T, &self.inner)
    #else:
        if self.inner.ex_borrow:
            panic('Cannot take an exclusive borrow.')
        self.inner.ex_borrow = true
        return @unsafeCast(&&T, &inner.child)

fn (&Ex[]) borrow() -> RtBorrow[T]:
    #if meta.has_decl(T, '$acquire_ex_borrow'):
        switch self.inner.@acquire_borrow():
            case symbol.ex_borrowed:
                panic('Cannot take a borrow.')
            case symbol.borrowed:
                return {
                    ptr: &self.inner,
                    acquired: false,
                }
            case symbol.acquired:
                return {
                    ptr: &self.inner,
                    acquired: true,
                }
    #else:
        if self.inner.ex_borrow:
            panic('Cannot take a borrow.')
        if self.inner.borrow:
            return {
                ptr: &self.inner.child,
                acquired: false,
            }
        else:
            self.inner.borrow = true
            return {
                ptr: &self.inner.child,
                acquired: true,
            }

type AcquireBorrowKind enum:
    case acquired
    case borrowed
    case ex_borrowed

type RtExBorrow[T Any]:
    ptr Ptr[T]

fn (&RtExBorrow[]) @deinit():
    #if meta.has_decl(T, '$acquire_ex_borrow'):
        self.inner.@release_ex_borrow()
    #else:
        (as[ExDefaultInner[T]] self.ptr).ex_borrow = false

type RtBorrow[T Any]:
    ptr  Ptr[T]
    acquired bool

fn (&RtBorrow[]) @deinit():
    if !self.acquired:
        return
    #if meta.has_decl(T, '$acquire_ex_borrow'):
        self.ptr.@release_borrow()
    #else:
        (as[ExDefaultInner[T]] self.ptr).borrow = false

#[bind]
type EvalBuffer[T Any] _

#[bind]
fn (EvalBuffer[]) @index_addr(idx int) -> Ptr[T]

#[bind]
fn (EvalBuffer[]) len() -> int

#[consteval]
fn (EvalBuffer[]) iterator() -> int:
    return 0

#[consteval]
fn (EvalBuffer[]) next(idx &int) -> ?T:
    if idx.* == self.len():
        return none

    val := self[idx.*]
    idx.* += 1
    return val

--| A data structure that holds sequential elements up to a maximum capacity.
--| `len()` indicates which elements are initialized.
--| `cap()` is the total number of elements the buffer can hold.
type Buffer[T Any]:
    with NoCopy
    with AsSpan[T]

    base   Ptr[T]
    length int

    -- 2-bit MSB is reserved for `Ex` borrowing.
    -- The rest represents the capacity.
    header int

fn Buffer[]::@init_sequence(init [&]T) -> Self:
    return Self.from_seq(init, false)

--| `@init_sequence` for a literal: the elements move (`init_lit`).
-fn Buffer[]::@lit_sequence(init [&]T) -> Self:
    return Self.from_seq(init, true)

-fn Buffer[]::from_seq(init [&]T, %moves bool) -> Self:
    if init.length == 0:
        return {
            base: none,
            length: 0,
            header: 0,
        }
    base := alloc(T, init.length).ptr
    init_lit(T, base, init, moves)
    return {
        base: base,
        length: init.length,
        header: init.length,
    }

fn Buffer[]::@init(nelems int) -> Self:
    base := alloc(T, nelems).ptr
    return {
        base: base,
        length: 0,
        header: nelems,
    }

fn Buffer[]::@init(n int, value T) -> Self:
    base := alloc(T, n).ptr
    base[0..n].init(value)
    return {
        base: base,
        length: n,
        header: n,
    } 

fn (&Buffer[]) @acquire_ex_borrow() -> bool:
    if (self.header && (1 << 63)) == 0:
        self.header ||= 1 << 63
        return true
    return false

fn (&Buffer[]) @release_ex_borrow():
    self.header &&= ~(3 << 62)

fn (&Buffer[]) @acquire_borrow() -> AcquireBorrowKind:
    if (self.header && (1 << 63)) != 0:
        return symbol.ex_borrowed
    if (self.header && (1 << 62)) == 0:
        self.header ||= 1 << 62
        return symbol.acquired
    return symbol.borrowed

fn (&Buffer[]) @release_borrow():
    self.header &&= ~(3 << 62)

fn (scope &Buffer[]) @index_addr(idx int) -> scope &T:
    if (as[r64] idx) >= (as[r64] self.length):
        panic_oob(idx)
    return @scope_ptr_to_borrow('self', *self.base[idx])

fn (&&Buffer[]) `<<`(elem T):
    if self.length == self.cap():
        panic('The buffer is full.')
    @ptr_init(self.base + self.length, elem)
    self.length += 1

fn (scope &Buffer[]) span() -> scope [&]T:
    return self[..]

fn (scope &Buffer[]) @slice() -> scope [&]T:
    return {
        base: @scope_ptr_to_borrow('self', self.base),
        length: self.length,
    }

fn (scope &Buffer[]) @slice(start int) -> scope [&]T:
    if start.ugt(self.length):
        panic_oob(start)
    return {
        base: @scope_ptr_to_borrow('self', self.base + start),
        length: self.length - start,
    }

fn (scope &Buffer[]) @slice(start int, end int) -> scope [&]T:
    if start.ugt(self.length):
        panic_oob(start)
    if end.ugt(self.length):
        panic_oob(end)
    if end < start:
        panic('Invalid argument.')
    return {
        base: @scope_ptr_to_borrow('self', self.base + start),
        length: end - start,
    }

fn (&Buffer[]) @deinit():
    #if type.managed(T):
        for 0..self.length |i|:
            @destruct(T, self.base + i)
    free(self.base)

fn (&Buffer[]) cap() -> int:
    return self.header && ~(3 << 62)

fn (&Buffer[]) iterator() -> int:
    return 0

fn (&Buffer[]) last() -> T:
    return self[self.length-1]

fn (&Buffer[]) len() -> int:
    return self.length

fn (&Buffer[]) next(idx &int) -> ?T:
    if idx.* == self.length:
        return none

    val := self[idx.*]
    idx.* += 1
    return val

--| Decreases the size of the Buffer to `new_len` elements.
--| If the new size is smaller, elements at the end of the Buffer are removed.
fn (&&Buffer[]) size_down(new_len int):
    if new_len.ugt(self.length):
        panic('Invalid argument.')
    if new_len == self.length:
        return

    #if type.managed(T):
        for new_len..self.length |i|:
            @destruct(T, self.base + i)
    self.length = new_len

--| A dynamically sized data structure that contains a sequence of elements.
--| Two copies initially point to the same element buffer, and both can read and write the elements.
--| An operation that grows a slice, such as `append` or `insert`, clones the underlying buffer when it is shared. On a
--| sub-slice it always clones the buffer. `remove` does the same, unless it removes the last element. An
--| operation that only makes the slice shorter, such as `size_down`, `pop` or `clear`, does not clone it.
type Slice[T Any]:
    with AsSpan[T]

    -- Elements stored as byte buffer to override destruction logic.
    -- The buffer starts with the number of initialized elements (see `new_slice_buffer`).
    -- TODO: Should just be managed as a rc pointer.
    -buf    ?^RawBuffer[byte]
    ptr     Ptr[T]
    _len    int

    -- MSB tracks whether this is a sub-slice.
    -- The rest represents the buffer capacity.
    header  int

--| Copies the slice and its elements to the heap of thread `dst`. The elements are copied with `@send`, or as bytes
--| when they hold no references. Elements that cannot be sent are a compile error at `spawn` (`@sendable`).
fn (&Slice[]) @send(dst Thread) -> Self:
    n := self.len()
    if n == 0:
        return {
            buf: none,
            ptr: none,
            _len: 0,
            header: 1 << 63,
        }
    -- Like `new_slice_buffer`, but in the heap of `dst`. The buffer is held as a `Ptr`, because it is not in the heap
    -- of this thread.
    nbytes := 8 + type.size(T) * n
    -- The allocation also writes `length`, as in `RawBuffer.@init`.
    raw := as[Ptr[RawBuffer[byte]]] @new_buffer_undef(dst, type.id(RawBuffer[byte]), 8 + nbytes, nbytes)
    count := slice_buffer_count(raw)
    count.* = 0
    elems := slice_buffer_elems(T, raw)
    #if !type.managed(T) and type.is_copyable(T) and !meta.has_decl(T, '@send'):
        -- Values without references can be copied as bytes, unless their type sends itself.
        @memcpy(as elems, as self.ptr, type.size(T) * n)
        count.* = n
    #else:
        for 0..n |i|:
            @ptr_init(elems + i, @send(dst, self.ptr + i))
            count.* = i + 1
    return {
        buf: as raw,
        ptr: elems,
        _len: n,
        header: n,
    }

-- Initializes `dst` with the elements of `init`. `@lit_sequence` gets the elements of a literal, which the compiler
-- does not destruct after the call: their bytes move, and neither `@copy` nor `@deinit` of the program runs again for a
-- value that the literal made (N-246, N-251). `@init_sequence` copies the elements of a span that the caller keeps.
-fn init_lit(%T type, dst Ptr[T], init [&]T, %moves bool):
    #if !moves and (type.managed(T) or type.runs_script(T)):
        dst[0..init.length].init(as init)
    #else:
        @memcpy(as dst, as init.base, init.length * type.size(T))

fn Slice[]::@init_sequence(init [&]T) -> Self:
    return Self.from_seq(init, false)

--| `@init_sequence` for a literal: the elements move (`init_lit`).
-fn Slice[]::@lit_sequence(init [&]T) -> Self:
    return Self.from_seq(init, true)

-fn Slice[]::from_seq(init [&]T, %moves bool) -> Self:
    if init.length == 0:
        return {
            buf: none,
            ptr: none,
            _len: 0,
            header: 1 << 63,
        }
    cap := compute_new_cap(0, init.length)
    buf := new_slice_buffer(T, cap)
    raw := @unsafeCast(Ptr[RawBuffer[byte]], buf)
    elems_ptr := slice_buffer_elems(T, raw)
    init_lit(T, elems_ptr, init, moves)
    slice_buffer_count(raw).* = init.length
    return {
        buf: move buf,
        ptr: elems_ptr,
        _len: init.length,
        header: cap,
    }

--| Creates a `Slice` buffer with room for `cap` elements and a count of 0.
--| The buffer holds the number of initialized elements in its first 8 bytes, then the elements.
--| Slices that share a buffer can have different lengths, so `Slice.@deinit` destructs as many elements as this count
--| says, not as many as its own length. Ops that resize keep the count equal to the result's length.
--| A `Slice` that owns its buffer (`owns_buffer`) is never a sub-slice, so its count is at `(as[Ptr[int]] ptr)[-1]`.
--| The resize ops read it there because they are a hot path, and this way needs no call.
--| Only managed element types read the count, so the resize ops skip it for the others.
fn new_slice_buffer(%T type, cap int) -> ^RawBuffer[byte]:
    size := type.size(T)
    if cap < 0 or (size != 0 and cap > (0x7fffffffffffffff - 16) / size):
        panic('Invalid allocation length %{cap}.')
    nbytes := 8 + size * cap
    -- The allocation also writes `length`, as in `RawBuffer.@init`.
    ptr := @new_buffer_undef(type.id(RawBuffer[byte]), 8 + nbytes, nbytes)
    buf := as[^RawBuffer[byte]] ptr
    slice_buffer_count(@unsafeCast(Ptr[RawBuffer[byte]], buf)).* = 0
    return move buf

fn slice_buffer_count(buf Ptr[RawBuffer[byte]]) -> Ptr[int]:
    return as[Ptr[int]] buf.elems_ptr()

fn slice_buffer_elems(%T type, buf Ptr[RawBuffer[byte]]) -> Ptr[T]:
    return as[Ptr[T]] (buf.elems_ptr() + 8)

--| Creates a `Slice` with initial length and capacity of `n` and values set to `val`.
fn Slice[]::@init(n int, val T) -> Self:
    buf := new_slice_buffer(T, n)
    raw := @unsafeCast(Ptr[RawBuffer[byte]], buf)
    elems_ptr := slice_buffer_elems(T, raw)
    elems_ptr[0..n].init(move val)
    slice_buffer_count(raw).* = n
    return {
        buf: buf,
        ptr: elems_ptr,
        _len: n,
        header: n,
    }

--| Creates an empty `Slice` with room for `cap` elements. The compiler uses it for a list literal that is too large for
--| a function frame, and adds the elements with `@lit_push`.
-fn Slice[]::@lit_new(cap int) -> Self:
    buf := new_slice_buffer(T, cap)
    elems_ptr := slice_buffer_elems(T, @unsafeCast(Ptr[RawBuffer[byte]], buf))
    return {
        buf: move buf,
        ptr: elems_ptr,
        _len: 0,
        header: cap,
    }

--| Adds the next element of a large literal into the room that `@lit_new` made.
-fn (&&Slice[]) @lit_push(val T):
    #if type.runs_script(T):
        _ns := @no_suspend_scope()
    @ptr_init(self.ptr + self._len, move val)
    self._len += 1
    #if type.managed(T):
        (as[Ptr[int]] self.ptr)[-1] = self._len

--| Moves the next part of a large literal into the room that `@lit_new` made. The compiler does not destruct the
--| elements of `span` afterwards.
-fn (&&Slice[]) @lit_push_span(span [&]T):
    #if type.runs_script(T):
        _ns := @no_suspend_scope()
    n := self._len + span.length
    @memcpy(as (self.ptr + self._len), as span.base, type.size(T) * span.length)
    self._len = n
    #if type.managed(T):
        (as[Ptr[int]] self.ptr)[-1] = n

fn (&Slice[]) @deinit():
    #if type.managed(T):
        buf := @unsafeCast(Ptr[RawBuffer[byte]], self.buf)
        if buf == none: return
        if !@isUniqueRef(buf): return

        -- Use the buffer's count, not `_len`, because another slice that shared the buffer may have been longer.
        base := slice_buffer_elems(T, buf)
        count := slice_buffer_count(buf).*
        check_drop(T, base, count)
        check_free(buf)
        for 0..count |i|:
            @destruct(T, base + i)
    #else type.borrow_marked(T):
        buf := @unsafeCast(Ptr[RawBuffer[byte]], self.buf)
        if buf == none: return
        if !@isUniqueRef(buf): return
        check_drop(T, slice_buffer_elems(T, buf), slice_buffer_count(buf).*)
        check_free(buf)
    #else:
        check_free(@unsafeCast(Ptr[RawBuffer[byte]], self.buf))

fn (scope &Slice[]) @index_addr(idx int) -> scope &T:
    if (as[r64] idx) >= (as[r64] self._len):
        panic_oob(idx)
    return @scope_ptr_to_borrow('self', *self.ptr[idx])

-- Old $index_addr kept for reference.
-- fn (&Slice[]) @index_addr(idx int) -> RefChild[PartialBuffer[T], T]:
--     if idx.uge(self.length):
--         panic_oob(idx)
--     return {
--         parent = self.buf.?,
--         ptr    = self.ptr + idx,
--     }

fn (&Slice[]) @index(idx int) -> T:
    if (as[r64] idx) >= (as[r64] self._len):
        panic_oob(idx)
    return self.ptr[idx]

fn (&Slice[]) @set_index(idx int, val T):
    if (as[r64] idx) >= (as[r64] self._len):
        panic_oob(idx)
    self.ptr[idx] = val

fn (&Slice[]) @slice() -> []T:
    if self.header >> 63 != 0:
        -- sub-slice, preserve parent slice length in `header`.
        return {
            buf: self.buf,
            ptr: self.ptr,
            _len: self._len,
            header: self.header,
        }
    else:
        -- slice, return with sub-slice flag.
        return {
            buf: self.buf,
            ptr: self.ptr,
            _len: self._len,
            header: self._len || (1 << 63),
        }

fn (&Slice[]) @slice(start int) -> []T:
    if start.ugt(self._len):
        panic_oob(start)

    if self.header >> 63 != 0:
        -- sub-slice, preserve parent slice length in `header`.
        return {
            buf: self.buf,
            ptr: self.ptr + start,
            _len: self._len - start,
            header: self.header,
        }
    else:
        -- slice, return with sub-slice flag.
        return {
            buf: self.buf,
            ptr: self.ptr + start,
            _len: self._len - start,
            header: self._len || (1 << 63),
        }

fn (&Slice[]) @slice(start int, end int) -> []T:
    if start.ugt(self._len):
        panic_oob(start)
    if end.ugt(self._len):
        panic_oob(end)
    if end < start:
        panic('Invalid argument.')
    if self.header >> 63 != 0:
        -- sub-slice, preserve parent slice length in `header`.
        return {
            buf: self.buf,
            ptr: self.ptr + start,
            _len: end - start,
            header: self.header,
        }
    else:
        -- slice, return with sub-slice flag.
        return {
            buf: self.buf,
            ptr: self.ptr + start,
            _len: end - start,
            header: self._len || (1 << 63),
        }

fn (&Slice[]) set(o Self):
    self.span().set(o.span())

--| Alias for `appended`: a new `Slice`, the receiver is unchanged.
fn (&Slice[]) `+`(val T) -> Self:
    return Self.appended[0](self, val)

--| Alias for `appended`: a new `Slice`, the receiver is unchanged.
fn (&Slice[]) `+`(slice [&const]T) -> Self:
    return Self.appended[1](self, slice)

--| Alias for `appended`: a new `Slice`, the receiver is unchanged.
fn (&Slice[]) `+`(arr AsSpan[T]) -> Self:
    return Self.appended[2](self, arr)

--| Alias for `append`: `xs += v` appends in place.
fn (&&Slice[]) `+=`(val T):
    #if type.runs_script(T):
        _ns := @no_suspend_scope()
    -- Moved, so a value with a `@copy` is copied once, as by `append` (N-246).
    Self.append[0](self, move val)

--| Alias for `append`: `xs += v` appends in place.
fn (&&Slice[]) `+=`(slice [&const]T):
    #if type.runs_script(T):
        _ns := @no_suspend_scope()
    Self.append[1](self, slice)

--| Alias for `append`: `xs += v` appends in place.
fn (&&Slice[]) `+=`(arr AsSpan[T]):
    #if type.runs_script(T):
        _ns := @no_suspend_scope()
    Self.append[2](self, arr)

--| Alias for `append`, as for `Array`: `xs << v` appends in place.
fn (&&Slice[]) `<<`(val T):
    #if type.runs_script(T):
        _ns := @no_suspend_scope()
    -- Moved, so a value with a `@copy` is copied once, as by `append` (N-246).
    Self.append[0](self, move val)

--| Alias for `append`, as for `Array`: `xs << v` appends in place.
fn (&&Slice[]) `<<`(slice [&const]T):
    #if type.runs_script(T):
        _ns := @no_suspend_scope()
    Self.append[1](self, slice)

--| Alias for `append`, as for `Array`: `xs << v` appends in place.
fn (&&Slice[]) `<<`(arr AsSpan[T]):
    #if type.runs_script(T):
        _ns := @no_suspend_scope()
    Self.append[2](self, arr)

--| Appends a value to the end of the `Slice` in place.
fn (&&Slice[]) append(val T):
    #if type.runs_script(T):
        _ns := @no_suspend_scope()
    self.reserve_own(self._len + 1)
    @ptr_init(self.ptr + self._len, move val)
    self._len += 1
    #if type.managed(T):
        (as[Ptr[int]] self.ptr)[-1] = self._len

--| Appends the elements of a `Span` to the end of this `Slice` in place.
fn (&&Slice[]) append(span_ [&const]T):
    #if type.runs_script(T):
        _ns := @no_suspend_scope()
    span := span_.view()
    if span.len() == 0:
        return
    n := self._len + span.length
    if self.owns_room(n):
        self.drop_tail()
        self.ptr[self._len..n].init(as span)
        self._len = n
        #if type.managed(T):
            (as[Ptr[int]] self.ptr)[-1] = n
        return
    -- `span` can view this buffer, so copy from it before the old buffer is released.
    if self.owns_buffer():
        -- The elements move to the new buffer as bytes, as in `reserve_own`. The old buffer keeps its bytes until
        -- `self` takes `res`, so `span` can still read them.
        self.drop_tail()
        grown := self.move_grow(n)
        grown.ptr[grown._len..n].init(as span)
        grown._len = n
        #if type.managed(T):
            (as[Ptr[int]] grown.ptr)[-1] = n
        self.* = move grown
        return
    res := self.clone_copy(n)
    res.ptr[res._len..n].init(as span)
    res._len = n
    #if type.managed(T):
        (as[Ptr[int]] res.ptr)[-1] = n
    self.* = move res

--| Appends the elements of an `AsSpan` to the end of this `Slice` in place.
fn (&&Slice[]) append(arr AsSpan[T]):
    #if type.runs_script(T):
        _ns := @no_suspend_scope()
    self.append(arr.span().const_span())

--| A new `Slice` with `val` at the end. The receiver is unchanged.
fn (&Slice[]) appended(val T) -> Self:
    res := self.clone_copy(self._len + 1)
    res.append(move val)
    return res

--| A new `Slice` with the elements of `span` at the end. The receiver is unchanged.
fn (&Slice[]) appended(span [&const]T) -> Self:
    res := self.clone_copy(self._len + span.length)
    res.append(span)
    return res

--| A new `Slice` with the elements of `arr` at the end. The receiver is unchanged.
fn (&Slice[]) appended(arr AsSpan[T]) -> Self:
    return self.appended(arr.span().const_span())

-- fn (&Slice[]) cap() -> int:
--     return self.cap

--| Removes all elements in place.
fn (&&Slice[]) clear():
    #if type.runs_script(T):
        _ns := @no_suspend_scope()
    self.size_down(0)

--| Returns a copy of the slice in a new buffer that only the result holds. A plain copy of a slice (`ys := xs`) shares
--| the elements, so a write to one (`ys[0] = 9`, `ys.sort()`) is seen through the other. The result of `xs.clone()`
--| does not share them.
fn (&Slice[]) clone() -> Self:
    return self.clone_copy(self._len)

fn (&Slice[]) contains(needle T) -> bool:
    return self.span().contains(needle)

--| Whether both slices have the same length and equal elements in the same order (`Span.==`). The slices do not have to
--| share a buffer: `[]int{1, 2} == {1, 2}` is true.
fn (&Slice[]) `==`(o &Self) -> bool:
    return self.span() == o.span()

--| Whether this `Slice` holds its buffer alone: it is not a sub-slice, and no other value holds the buffer.
--| Only then can a resize op change the buffer in place.
fn (&Slice[]) owns_buffer() -> bool:
    if self.header >> 63 != 0:
        return false
    return @isUniqueRef(@unsafeCast(Ptr[void], self.buf))

--| Whether this `Slice` owns its buffer and the buffer has room for `new_cap` elements.
fn (&Slice[]) owns_room(new_cap int) -> bool:
    return self.owns_buffer() and new_cap <= self.header

--| Destructs the elements past this view's length in a buffer that this `Slice` owns.
--| Such elements were left by a longer `Slice` that shared the buffer, because `size_down` on a shared buffer keeps
--| them alive. That `Slice` is gone now, so nothing else can see them.
fn (&Slice[]) drop_tail():
    #if type.managed(T):
        count := (as[Ptr[int]] self.ptr)[-1]
        if count != self._len:
            check_drop(T, self.ptr + self._len, count - self._len)
            check_header(@unsafeCast(Ptr[RawBuffer[byte]], self.buf))
            for self._len..count |i|:
                @destruct(T, self.ptr + i)
            (as[Ptr[int]] self.ptr)[-1] = self._len

-- Checks before a buffer that a `Slice` holds alone frees or moves the `n` elements at `ptr` (`@deinit`, `move_grow`,
-- `drop_tail`, `remove`) that no call, loop or local borrows into them. The slice can be reached through a borrow
-- (`p.* = {}` of `p &&[]T`), where the compiler does not know what else points into the buffer (N-221). A buffer that
-- another value shares stays alive, so it needs no check.
-fn check_drop(%T type, ptr Ptr[T], n int):
    #if type.borrow_marked(T):
        if n > 0:
            @borrow_check(@unsafeCast(int, ptr), n * type.size(T), 'the elements of a list')

-- `check_drop` for the buffer of plain data `buf` that is released. A local borrow of an element of a list inside an
-- element of another list marks it (`o.*[1][0]` of `o &[][]int`), and a slice reached through a borrow can release
-- it (`p.* = {}` of `p &&[]int`, N-239). The check runs only when some mark is alive, and it looks at the buffer only
-- when no other value holds it (`core.zig` `borrowCheck2`). Its count of elements is not kept for plain data, so all
-- of its room is checked, with the count in its header: a local span of managed elements marks only that
-- (`s := o.*[1].span()`, N-369), so that a write through the span is not checked against it.
-fn check_free(buf Ptr[RawBuffer[byte]]):
    if buf != none:
        @borrow_check(@unsafeCast(int, buf), 0, '\x02the elements of a list')

-- `check_free` of only the count in the header, for a buffer of managed elements that stays but destructs some of
-- them in place (`drop_tail`, `remove`), which a local span of the elements would read (N-369).
-fn check_header(buf Ptr[RawBuffer[byte]]):
    if buf != none:
        @borrow_check(@unsafeCast(int, buf), 0, '\x03the elements of a list')

-- `check_drop` for elements that stay in the buffer, where other values move in or are written later (`remove`,
-- `size_down`). An element that owns no memory is not freed, but a borrow into its payload would see another case
-- (`core.zig` `borrowCheck2`).
-fn check_reuse(%T type, ptr Ptr[T], n int):
    #if type.managed(T):
        check_drop(T, ptr, n)
    #else type.borrow_marked(T):
        if n > 0:
            @borrow_check(@unsafeCast(int, ptr), n * type.size(T), '\x01the elements of a list')

--| Makes this `Slice` own a buffer with room for `new_cap` elements. The buffer stays in place when this `Slice`
--| already owns one with room. Otherwise a copy replaces it, and other values that shared the old buffer keep the old
--| one.
fn (&&Slice[]) reserve_own(new_cap int):
    #if type.runs_script(T):
        _ns := @no_suspend_scope()
    if self.owns_buffer():
        self.drop_tail()
        if new_cap <= self.header:
            return
        self.* = self.move_grow(new_cap)
        return
    self.* = self.clone_copy(new_cap)

-- Returns a new buffer with room for at least `new_cap` elements and moves the elements of this `Slice` into it byte by
-- byte. Only for a `Slice` that owns its buffer, after `drop_tail`: no other value sees the elements, so they need no
-- copy (a retain for each) here and no destruct when the old buffer goes. The old buffer's count becomes 0.
-fn (&&Slice[]) move_grow(new_cap int) -> Self:
    #if type.runs_script(T):
        _ns := @no_suspend_scope()
    check_drop(T, self.ptr, self._len)
    check_free(@unsafeCast(Ptr[RawBuffer[byte]], self.buf))
    new_cap = compute_new_cap(self.header, new_cap)
    buf := new_slice_buffer(T, new_cap)
    raw := @unsafeCast(Ptr[RawBuffer[byte]], buf)
    elems_ptr := slice_buffer_elems(T, raw)
    size := type.size(T)
    if self._len > 0 and size != 0:
        @memcpy(as elems_ptr, as self.ptr, self._len * size)
    slice_buffer_count(raw).* = self._len
    (as[Ptr[int]] self.ptr)[-1] = 0
    return {
        buf: buf,
        ptr: elems_ptr,
        _len: self._len,
        header: new_cap,
    }

--| Makes this `Slice` hold its buffer alone. A buffer that another value shares is replaced with a copy.
fn (&&Slice[]) own_buffer():
    #if type.runs_script(T):
        _ns := @no_suspend_scope()
    self.reserve_own(self._len)

--| Returns a copy of this view in a new buffer that only the result holds, with room for at least `new_cap` elements.
--| The ops that return a new `Slice` (`appended`, `inserted`, `removed`, `+`) start from this copy, so the receiver
--| never shares a buffer with their result.
fn (&Slice[]) clone_copy(new_cap int) -> Self:
    sub_slice := (self.header >> 63 != 0)
    if new_cap < self._len:
        new_cap = self._len

    if !sub_slice:
        if new_cap > self.header:
            new_cap = compute_new_cap(self.header, new_cap)
        else:
            new_cap = compute_new_cap(self._len, new_cap)
    else:
        new_cap = compute_new_cap(self._len, new_cap)

    -- Copy underlying buffer to new buffer.
    buf := new_slice_buffer(T, new_cap)
    raw := @unsafeCast(Ptr[RawBuffer[byte]], buf)
    elems_ptr := slice_buffer_elems(T, raw)
    elems_ptr[0..self._len].init(self.ptr[0..self._len])
    slice_buffer_count(raw).* = self._len
    return {
        buf: buf,
        ptr: elems_ptr,
        _len: self._len,
        header: new_cap,
    }

--| Makes room for at least `new_cap` elements, so appends up to that length do not move the elements again.
--| Like `Array.ensure_cap`, `new_cap` is the whole length, not the number of elements to add. A `Slice` that shares
--| its buffer gets a copy that it holds alone. The length and the elements do not change.
fn (&&Slice[]) ensure_cap(new_cap int):
    #if type.runs_script(T):
        _ns := @no_suspend_scope()
    self.reserve_own(new_cap)

-- fn (&&Slice[]) ensure_unused_cap(unused int):
--     if unused <= self.cap() - self._len:
--         return
--     self.ensure_cap(if (unused > (1 << 60)) unused else self._len + unused)

--| Returns the first index of `needle` in the slice or `none` if not found.
fn (&Slice[]) index(needle T) -> ?int:
    return self.span().index(needle)

--| The first element. Panics when the slice is empty, like `xs[0]`. `xs.get(0)` gives `none` instead.
fn (&Slice[]) first() -> T:
    return self[0]

--| The element at `idx`, or `none` when `idx` is out of range (negative or not less than `len()`):
--| `args.get(1) ?else 'default'`. `xs[idx]` panics for such an index.
fn (&Slice[]) get(idx int) -> ?T:
    return self.span().get(idx)

--| The number of elements for which `pred` is true: `xs.count(|x| x > 2)`. `pred` is called once for each element.
fn (&Slice[]) count(pred &OpaqueFunc[fn(T) -> bool]) -> int:
    return self.span().count(pred)

--| Whether `pred` is true for an element: `xs.any(|x| x > 2)`. Stops at the first such element.
fn (&Slice[]) any(pred &OpaqueFunc[fn(T) -> bool]) -> bool:
    return self.span().any(pred)

--| Whether `pred` is true for every element. Stops at the first element for which it is false. True for an empty
--| slice.
fn (&Slice[]) all(pred &OpaqueFunc[fn(T) -> bool]) -> bool:
    return self.span().all(pred)

--| The index of the first element for which `pred` is true, or `none`: `xs.index_by(|x| x > 2)`. `index` finds a
--| value instead.
fn (&Slice[]) index_by(pred &OpaqueFunc[fn(T) -> bool]) -> ?int:
    return self.span().index_by(pred)

--| Inserts a value at index `idx` in place.
fn (&&Slice[]) insert(idx int, val T):
    #if type.runs_script(T):
        _ns := @no_suspend_scope()
    if idx.ugt(self._len):
        panic_oob(idx)

    if idx == self._len:
        self.append(move val)
        return

    n := self._len
    self.reserve_own(n + 1)
    -- The elements from `idx` move to the right as bytes, as in `remove`: the bytes carry the ownership, so no `@copy`
    -- or `@deinit` runs for them.
    check_reuse(T, self.ptr + idx, n - idx)
    @memmove(as (self.ptr + idx + 1), as (self.ptr + idx), type.size(T) * (n - idx))
    @ptr_init(self.ptr + idx, move val)
    self._len += 1
    #if type.managed(T):
        (as[Ptr[int]] self.ptr)[-1] = self._len

--| A new `Slice` with `val` at index `idx`. The receiver is unchanged.
fn (&Slice[]) inserted(idx int, val T) -> Self:
    if idx.ugt(self._len):
        panic_oob(idx)
    res := self.clone_copy(self._len + 1)
    res.insert(idx, move val)
    return res

--| Returns the start state for a `for` loop over the elements.
fn (&Slice[]) iterator() -> int:
    return 0

--| Returns a new string that joins the elements with `sep` between them.
fn (&Slice[]) join(sep str) -> str:
    return self.span().join(sep)

fn (&Slice[]) last() -> T:
    return self[self._len-1]

fn (&Slice[]) len() -> int:
    return self._len

-- fn (sink Slice[]) as_buffer() -> Buffer[T]:
--     buf := self.buf
--     length := self.length
--     cap := self.cap()
--     @consume(self)
--     return {
--         base   = buf,
--         length = length,
--         header = cap,
--     }

fn (&Slice[]) next(idx &int) -> ?T:
    if idx.* >= self._len:
        return none

    val := self[idx.*]
    idx.* += 1
    return val

--| Returns a borrow of the next element. `for s |&elem|` iterates with this method and copies no element.
fn (scope &Slice[]) next_borrow(idx &int) -> scope ?&T:
    i := idx.*
    if i >= self._len:
        return none
    idx.* = i + 1
    return &self[i]

--| Removes the element at index `idx` in place.
fn (&&Slice[]) remove(idx int):
    #if type.runs_script(T):
        _ns := @no_suspend_scope()
    if (as[r64] idx) >= (as[r64] self._len):
        panic_oob(idx)
    if idx == self._len - 1:
        self.size_down(idx)
        return
    n := self._len
    self.reserve_own(n)
    -- The elements after `idx` move to the left.
    check_reuse(T, self.ptr + idx, n - idx)
    #if type.managed(T):
        check_header(@unsafeCast(Ptr[RawBuffer[byte]], self.buf))
    @destruct(T, self.ptr + idx)
    -- Move rest to the left.
    size := type.size(T) * (self._len-idx-1)
    @memmove(as (self.ptr + idx), as (self.ptr + idx + 1), size)
    self._len -= 1
    #if type.managed(T):
        (as[Ptr[int]] self.ptr)[-1] = self._len

--| Removes the last element and returns it, or returns `none` when the slice is empty.
#[cond=type.is_copyable(T)]
fn (&&Slice[]) pop() -> ?T:
    #if type.runs_script(T):
        _ns := @no_suspend_scope()
    n := self._len
    if n == 0:
        return none
    val := self.ptr[n-1]
    self.size_down(n-1)
    return val

--| A new `Slice` without the element at index `idx`. The receiver is unchanged.
fn (&Slice[]) removed(idx int) -> Self:
    if (as[r64] idx) >= (as[r64] self._len):
        panic_oob(idx)
    -- Copies only the elements that stay, so none is copied and destructed again.
    n := self._len - 1
    res := self[0..idx].clone_copy(n)
    res.ptr[idx..n].init(self.ptr[idx+1..self._len])
    res._len = n
    #if type.managed(T):
        (as[Ptr[int]] res.ptr)[-1] = n
    return res

--| Decreases the size of the `Slice` to `new_len` elements in place. The elements past `new_len` are removed.
--| The buffer is not copied. When another value shares the buffer, the elements stay alive for that value.
fn (&&Slice[]) size_down(new_len int):
    #if type.runs_script(T):
        _ns := @no_suspend_scope()
    if new_len.ugt(self._len):
        panic('Invalid argument.')
    if new_len == self._len:
        return
    old_len := self._len
    self._len = new_len
    #if type.managed(T):
        if self.owns_buffer():
            self.drop_tail()
    #else type.borrow_marked(T):
        -- A later append writes another case over the elements past `new_len`.
        if self.owns_buffer():
            check_reuse(T, self.ptr + new_len, old_len - new_len)

--| Increases the size of the `Slice` to `new_len` elements in place. The new elements are `init`.
fn (&&Slice[]) size_up(new_len int, init T):
    #if type.runs_script(T):
        _ns := @no_suspend_scope()
    if new_len < self._len:
        panic('Invalid argument.')
    if new_len == self._len:
        return

    self.reserve_own(new_len)
    self.ptr[self._len..new_len].init(init)
    self._len = new_len
    #if type.managed(T):
        (as[Ptr[int]] self.ptr)[-1] = self._len

fn (&Slice[]) set_last(val T) -> void:
    self.ptr[0..self._len].set_elem(self._len-1, val)

--| Sorts in ascending order with `<`. The element type needs a `<` operator.
#[cond=meta.has_decl(T, '<')]
fn (&Slice[]) sort():
    self.span().sort(|a, b| a < b)

--| Sorts the slice with the given `less` function.
--| The function should return `true` if element `a` should be ordered before `b`, and `false` otherwise.
fn (&Slice[]) sort(less &OpaqueFunc[LessFn[T]]):
    return self.span().sort(less)

--| Sorts in ascending order of the key that `key` returns for an element: `xs.sort_by_key(|c| c.n)`.
--| The key type needs a `<` operator. `key` is called once for each element, and elements with the same key
--| keep their order. For descending order, call `reverse()` after it or negate the key.
fn (&Slice[]) sort_by_key(key &OpaqueFunc[fn(T) -> %K]):
    self.span().sort_by_key(key)

--| Returns the largest element by `<`, or `none` when the slice is empty. Of equal elements, the first is returned.
fn (&Slice[]) max() -> ?T:
    return self.span().max()

--| Returns the smallest element by `<`, or `none` when the slice is empty. Of equal elements, the first is returned.
fn (&Slice[]) min() -> ?T:
    return self.span().min()

--| Returns the element with the largest key, or `none` when the slice is empty: `words.max_by_key(|w| w.len())`.
--| `key` returns the key of an element and is called once for each element. Of elements with equal keys, the first is
--| returned.
fn (&Slice[]) max_by_key(key &OpaqueFunc[fn(T) -> %K]) -> ?T:
    return self.span().max_by_key(key)

--| Returns the element with the smallest key, or `none` when the slice is empty.
--| `key` returns the key of an element and is called once for each element. Of elements with equal keys, the first is
--| returned.
fn (&Slice[]) min_by_key(key &OpaqueFunc[fn(T) -> %K]) -> ?T:
    return self.span().min_by_key(key)

--| Reverses the order of the elements in place.
fn (&Slice[]) reverse():
    self.span().reverse()

fn (scope &Slice[]) span() -> scope [&]T:
    return {
        base: as self.ptr,
        length: self._len,
    }

-- --| Returns the first index of any `bytes` in `set` or `none` if not found.
-- #[bind] fn Slice.findAny(self, set []T) -> ?int

-- --| Returns a list of arrays split at occurrences of `sep`.
-- #[bind] fn Slice.split(self, sep []T) -> List[Array]

-- --| Returns a span with ends trimmed from `delims`. `mode` can be @left, @right, or @ends.
-- #[bind] fn Slice.trim(self, mode symbol, delims []T) -> []T

type AsSpan[T Any] trait:
    fn span() -> scope [&]T

--| An implicit trait that conforms to a const eligible type.
type Const trait

fn Const::@predicate(T type) -> bool:
    return type.is_const(T)

--| A read only borrowed view over a sequence of elements, written `[&const]T`. It reads like a `[&]T`, but its
--| elements cannot be written through it. `str.span()` gives a `[&const]byte`, because a string is immutable.
--| A `[&]T`, a `[]T`, an `Array[T]` and a `[N]T` are lent as a `[&const]T` where one is expected. A function that only
--| reads the elements can therefore take a `[&const]T` and accept any of them.
type ConstSpan[T Any]:
    -base   &T
    -length int

fn ConstSpan[]::@init_sequence(scope span [&]T) -> scope [&const]T:
    return span.const_span()

-- The elements as a `[&]T`, for the read only methods below.
-fn (scope ConstSpan[]) view() -> scope [&]T:
    return {base: self.base, length: self.length}

--| Returns a copy of the element at `idx`. A `[&const]T` has no `@index_addr`, because an element cannot be written
--| through it.
#[cond=type.is_copyable(T)]
fn (&ConstSpan[]) @index(idx int) -> T:
    if (as[r64] idx) >= (as[r64] self.length):
        panic_oob(idx)
    return (as[Ptr[T]] self.base)[idx]

fn (scope ConstSpan[]) @slice() -> scope [&const]T:
    return self

fn (scope ConstSpan[]) @slice(start int) -> scope [&const]T:
    return self.view()[start..self.length].const_span()

fn (scope ConstSpan[]) @slice(start int, end int) -> scope [&const]T:
    return self.view()[start..end].const_span()

fn (scope ConstSpan[]) const_span() -> scope [&const]T:
    return self

--| The bytes of the elements.
fn (scope ConstSpan[]) as_bytes() -> scope [&const]byte:
    return self.view().as_bytes().const_span()

fn (&ConstSpan[]) len() -> int:
    return self.length

--| Returns a raw pointer to the first element, for a C function that reads the bytes. Writing through the pointer is
--| undefined behavior, because the elements can be those of a string.
fn (&ConstSpan[]) ptr() -> Ptr[T]:
    return as[Ptr[T]] self.base

fn (&ConstSpan[]) iterator() -> int:
    return 0

-- `scope` lets a span of borrows (`[&const]&int`) be iterated: an element borrows what the span borrows.
fn (scope &ConstSpan[]) next(idx &int) -> scope ?T:
    if idx.* == self.length:
        return none
    val := @scope_ptr_to_borrow('self', *(as[Ptr[T]] self.base)[idx.*]).*
    idx.* += 1
    return val

--| Whether both spans have the same length and equal elements in the same order. Each pair is compared with `==`.
fn (&ConstSpan[]) `==`(o &Self) -> bool:
    return self.view() == o.view()

fn (&ConstSpan[]) `==`(o [&]T) -> bool:
    return self.view() == o

#[cond=type.is_copyable(T)]
fn (&ConstSpan[]) to_slice() -> []T:
    return self.view().to_slice()

fn (&ConstSpan[]) contains(needle T) -> bool:
    return self.view().contains(needle)

fn (&ConstSpan[]) index(needle T) -> ?int:
    return self.view().index(needle)

--| The first element. Panics when the span is empty. `xs.get(0)` gives `none` instead.
#[cond=type.is_copyable(T)]
fn (&ConstSpan[]) first() -> T:
    return self.view().first()

--| The last element. Panics when the span is empty.
#[cond=type.is_copyable(T)]
fn (&ConstSpan[]) last() -> T:
    return self.view().last()

--| The element at `idx`, or `none` when `idx` is out of range.
#[cond=type.is_copyable(T)]
fn (&ConstSpan[]) get(idx int) -> ?T:
    return self.view().get(idx)

--| The number of elements for which `pred` is true: `xs.count(|x| x > 2)`.
#[cond=type.is_copyable(T)]
fn (&ConstSpan[]) count(pred &OpaqueFunc[fn(T) -> bool]) -> int:
    return self.view().count(pred)

--| Whether `pred` is true for an element. Stops at the first such element.
#[cond=type.is_copyable(T)]
fn (&ConstSpan[]) any(pred &OpaqueFunc[fn(T) -> bool]) -> bool:
    return self.view().any(pred)

--| Whether `pred` is true for every element. True for an empty span.
#[cond=type.is_copyable(T)]
fn (&ConstSpan[]) all(pred &OpaqueFunc[fn(T) -> bool]) -> bool:
    return self.view().all(pred)

--| The index of the first element for which `pred` is true, or `none`.
#[cond=type.is_copyable(T)]
fn (&ConstSpan[]) index_by(pred &OpaqueFunc[fn(T) -> bool]) -> ?int:
    return self.view().index_by(pred)

--| The number of elements for which `pred` is true. An element that cannot be copied is passed by borrow.
#[cond=!type.is_copyable(T)]
fn (&ConstSpan[]) count(pred &OpaqueFunc[fn(&T) -> bool]) -> int:
    return self.view().count(pred)

--| Whether `pred` is true for an element. An element that cannot be copied is passed by borrow.
#[cond=!type.is_copyable(T)]
fn (&ConstSpan[]) any(pred &OpaqueFunc[fn(&T) -> bool]) -> bool:
    return self.view().any(pred)

--| Whether `pred` is true for every element. An element that cannot be copied is passed by borrow.
#[cond=!type.is_copyable(T)]
fn (&ConstSpan[]) all(pred &OpaqueFunc[fn(&T) -> bool]) -> bool:
    return self.view().all(pred)

--| The index of the first element for which `pred` is true, or `none`. An element that cannot be copied is passed by
--| borrow.
#[cond=!type.is_copyable(T)]
fn (&ConstSpan[]) index_by(pred &OpaqueFunc[fn(&T) -> bool]) -> ?int:
    return self.view().index_by(pred)

--| Returns a new string that joins the elements with `sep` between them. Each element is written as `str(x)` gives it.
fn (&ConstSpan[]) join(sep str) -> str:
    return self.view().join(sep)

#[cond=type.is_copyable(T)]
fn (&ConstSpan[]) max() -> ?T:
    return self.view().max()

#[cond=type.is_copyable(T)]
fn (&ConstSpan[]) min() -> ?T:
    return self.view().min()

#[cond=type.is_copyable(T)]
fn (&ConstSpan[]) max_by_key(key &OpaqueFunc[fn(T) -> %K]) -> ?T:
    return self.view().max_by_key(key)

#[cond=type.is_copyable(T)]
fn (&ConstSpan[]) min_by_key(key &OpaqueFunc[fn(T) -> %K]) -> ?T:
    return self.view().min_by_key(key)

fn (&ConstSpan[]) starts_with(target [&const]T) -> bool:
    return self.view().starts_with(target.view())

fn (&ConstSpan[]) ends_with(target [&const]T) -> bool:
    return self.view().ends_with(target.view())

--| A `Span` is a borrowed view over a sequence of elements.
--| It can also be denoted as `[&]T` where `T` is the element type.
type Span[T Any]:
    with AsSpan[T]
    base   &T
    length int

fn Span[]::@init_sequence(scope span [&]T) -> scope [&]T:
    return span

fn (&Span[]) @index_addr(idx int) -> Ptr[T]:
    if (as[r64] idx) >= (as[r64] self.length):
        panic_oob(idx)
    return *(as[Ptr[T]] self.base)[idx]

fn (scope Span[]) @slice() -> scope [&]T:
    return self

fn (scope Span[]) @slice(start int) -> scope [&]T:
    return self[start..self.length]

fn (scope Span[]) @slice(start int, end int) -> scope [&]T:
    if start.ugt(self.length):
        panic_oob(start)
    if end.ugt(self.length):
        panic_oob(end)
    if end < start:
        panic('Invalid argument.')
    return {
        base: as ((as[Ptr[T]] self.base) + start),
        length: end - start,
    }

fn (scope Span[]) as_bytes() -> scope [&]byte:
    return as (as[Ptr[byte]] self.base)[0..self.length * type.size(T)]

fn (scope Span[]) span() -> scope [&]T:
    return self

--| Returns the elements as a read only `[&const]T`. A `[&]T` argument for a `[&const]T` parameter is lent this way.
fn (scope Span[]) const_span() -> scope [&const]T:
    return {base: self.base, length: self.length}

fn (scope Span[]) vec(idx int, %size int) -> scope &[size]T:
    if idx.ugt(self.length) or size > self.length - idx:
        panic('Out of bounds.')
    ptr := (as[Ptr[T]] self.base) + idx
    return @scope_ptr_to_borrow('self', as[Ptr[[size]T]] ptr)

--| Whether both spans have the same length and equal elements in the same order. Each pair is compared with `==`.
--| `!=` is the negation.
fn (&Span[]) `==`(o &Self) -> bool:
    if self.length != o.length:
        return false
    a := as[Ptr[T]] self.base
    b := as[Ptr[T]] o.base
    for 0..self.length |i|:
        if a[i] != b[i]:
            return false
    return true

fn (&Span[]) `==`(o [&const]T) -> bool:
    return self.*.const_span() == o

--| Returns a new `Slice` with a copy of the elements, like Rust's `to_vec`. For example, `Words.to_slice()` turns a
--| fixed size array into a `Slice` that can grow.
#[cond=type.is_copyable(T)]
fn (&Span[]) to_slice() -> []T:
    res := []T{}
    res.append(self.*)
    return res

fn (&Span[]) contains(needle T) -> bool:
    return self.index(needle) != none

--| Returns a new string that joins the elements with `sep` between them. Each element is written as `str(x)` gives it.
fn (&Span[]) join(sep str) -> str:
    #if T == str:
        return str_join(self.*, &sep)
    if self.length == 0:
        return ''
    ptr := as[Ptr[T]] self.base
    -- The result is built as bytes. Appending to a `str` copies it each time.
    out := []byte{}
    for 0..self.length |i|:
        if i > 0:
            out += sep.span()
        elem := str(ptr[i])
        out += elem.span()
    return str(out)

fn (&Span[]) index(needle T) -> ?int:
    return (as[Ptr[T]] self.base)[0..self.length].index(needle)

--| The first element. Panics when the span is empty, like `xs[0]`. `xs.get(0)` gives `none` instead.
#[cond=type.is_copyable(T)]
fn (&Span[]) first() -> T:
    return self[0]

--| The last element. Panics when the span is empty. `xs.get(xs.len() - 1)` gives `none` instead.
#[cond=type.is_copyable(T)]
fn (&Span[]) last() -> T:
    return self[self.length - 1]

--| The element at `idx`, or `none` when `idx` is out of range (negative or not less than `len()`). `xs[idx]` panics
--| for such an index.
#[cond=type.is_copyable(T)]
fn (&Span[]) get(idx int) -> ?T:
    if idx < 0 or idx >= self.length:
        return none
    return (as[Ptr[T]] self.base)[idx]

--| The number of elements for which `pred` is true: `xs.count(|x| x > 2)`. `pred` is called once for each element.
#[cond=type.is_copyable(T)]
fn (&Span[]) count(pred &OpaqueFunc[fn(T) -> bool]) -> int:
    buf := as[Ptr[T]] self.base
    n := 0
    for 0..self.length |i|:
        if pred.*(buf[i]):
            n += 1
    return n

--| The number of elements for which `pred` is true. An element that cannot be copied is passed by borrow.
#[cond=!type.is_copyable(T)]
fn (&Span[]) count(pred &OpaqueFunc[fn(&T) -> bool]) -> int:
    buf := as[Ptr[T]] self.base
    n := 0
    for 0..self.length |i|:
        if pred.*(&buf[i]):
            n += 1
    return n

--| Whether `pred` is true for an element: `xs.any(|x| x > 2)`. Stops at the first such element.
#[cond=type.is_copyable(T)]
fn (&Span[]) any(pred &OpaqueFunc[fn(T) -> bool]) -> bool:
    return self.index_by(pred) != none

--| Whether `pred` is true for an element. An element that cannot be copied is passed by borrow.
#[cond=!type.is_copyable(T)]
fn (&Span[]) any(pred &OpaqueFunc[fn(&T) -> bool]) -> bool:
    return self.index_by(pred) != none

--| Whether `pred` is true for every element. Stops at the first element for which it is false. True for an empty
--| span.
#[cond=type.is_copyable(T)]
fn (&Span[]) all(pred &OpaqueFunc[fn(T) -> bool]) -> bool:
    buf := as[Ptr[T]] self.base
    for 0..self.length |i|:
        if !pred.*(buf[i]):
            return false
    return true

--| Whether `pred` is true for every element. An element that cannot be copied is passed by borrow.
#[cond=!type.is_copyable(T)]
fn (&Span[]) all(pred &OpaqueFunc[fn(&T) -> bool]) -> bool:
    buf := as[Ptr[T]] self.base
    for 0..self.length |i|:
        if !pred.*(&buf[i]):
            return false
    return true

--| The index of the first element for which `pred` is true, or `none`: `xs.index_by(|x| x > 2)`.
#[cond=type.is_copyable(T)]
fn (&Span[]) index_by(pred &OpaqueFunc[fn(T) -> bool]) -> ?int:
    buf := as[Ptr[T]] self.base
    for 0..self.length |i|:
        if pred.*(buf[i]):
            return i
    return none

--| The index of the first element for which `pred` is true, or `none`. An element that cannot be copied is passed by
--| borrow.
#[cond=!type.is_copyable(T)]
fn (&Span[]) index_by(pred &OpaqueFunc[fn(&T) -> bool]) -> ?int:
    buf := as[Ptr[T]] self.base
    for 0..self.length |i|:
        if pred.*(&buf[i]):
            return i
    return none

fn (&Span[]) iterator() -> int:
    return 0

fn (&Span[]) len() -> int:
    return self.length

-- `scope` lets a span of borrows (`[&]&int`) be iterated: an element borrows what the span borrows.
fn (scope &Span[]) next(idx &int) -> scope ?T:
    if idx.* == self.length:
        return none

    val := @scope_ptr_to_borrow('self', *(as[Ptr[T]] self.base)[idx.*]).*
    idx.* += 1
    return val

fn (&Span[]) init(o_ [&const]T):
    o := o_.view()
    self.init_from(as[PtrSpan[T]] o)

fn (&Span[]) init(val T):
    self.init_val(val)

fn (&Span[]) set(o_ [&const]T):
    o := o_.view()
    @unsafeCast(&PtrSpan[T], self).set(as[PtrSpan[T]] o)

fn (&Span[]) set(val T):
    @unsafeCast(&PtrSpan[T], self).set(val)

--| Sorts in ascending order with `<`. The element type needs a `<` operator.
--| When the elements cannot be copied, the operator takes borrows: ``fn (&T) `<`(o &T) -> bool``.
#[cond=meta.has_decl(T, '<')]
fn (&Span[]) sort():
    self.sort(|a, b| a < b)

--| Sorts the span with the given `less` function.
--| The function should return `true` if element `a` should be ordered before `b`, and `false` otherwise.
--| The sort is stable: elements that are not `less` than each other keep their order. It takes O(n log n) time.
--| When the elements cannot be copied, `less` receives borrows: `fn(&T, &T) -> bool`.
fn (&Span[]) sort(less &OpaqueFunc[LessFn[T]]):
    if self.length < 2:
        return
    buf := self.reorder_buf()
    self.reorder_apply(sort_order_less(T, buf, self.length, less))

--| Sorts in ascending order of the key that `key` returns for an element: `xs.sort_by_key(|c| c.n)`.
--| The key type needs a `<` operator. `key` is called once for each element, and elements with the same key
--| keep their order. For descending order, call `reverse()` after it or negate the key.
#[cond=type.is_copyable(T)]
fn (&Span[]) sort_by_key(key &OpaqueFunc[fn(T) -> %K]):
    #if !meta.has_decl(K, '<'):
        meta.error('The key type `' + type.name(K) + '` of `sort_by_key` has no `<` operator.')
    if self.length < 2:
        return
    buf := self.reorder_buf()
    keys := []K{}
    for 0..self.length |i|:
        keys += key.*(buf[i])
    self.reorder_apply(sort_order(self.length, |a, b| keys[a] < keys[b]))

--| Sorts in ascending order of the key that `key` returns for an element, for elements that cannot be copied.
--| `key` receives a borrow: `fn(&T) -> K`.
#[cond=!type.is_copyable(T)]
fn (&Span[]) sort_by_key(key &OpaqueFunc[fn(&T) -> %K]):
    #if !meta.has_decl(K, '<'):
        meta.error('The key type `' + type.name(K) + '` of `sort_by_key` has no `<` operator.')
    if self.length < 2:
        return
    buf := self.reorder_buf()
    keys := []K{}
    for 0..self.length |i|:
        keys += key.*(&buf[i])
    self.reorder_apply(sort_order(self.length, |a, b| keys[a] < keys[b]))

--| Returns the largest element by `<`, or `none` when the span is empty. Of equal elements, the first is returned.
#[cond=type.is_copyable(T)]
fn (&Span[]) max() -> ?T:
    #if !meta.has_decl(T, '<'):
        meta.error('The element type `' + type.name(T) + '` of `max` has no `<` operator.')
    if self.length == 0:
        return none
    buf := as[Ptr[T]] self.base
    best := 0
    for 1..self.length |i|:
        if buf[best] < buf[i]:
            best = i
    return buf[best]

--| Returns the smallest element by `<`, or `none` when the span is empty. Of equal elements, the first is returned.
#[cond=type.is_copyable(T)]
fn (&Span[]) min() -> ?T:
    #if !meta.has_decl(T, '<'):
        meta.error('The element type `' + type.name(T) + '` of `min` has no `<` operator.')
    if self.length == 0:
        return none
    buf := as[Ptr[T]] self.base
    best := 0
    for 1..self.length |i|:
        if buf[i] < buf[best]:
            best = i
    return buf[best]

--| Returns the element with the largest key, or `none` when the span is empty: `words.max_by_key(|w| w.len())`.
--| `key` returns the key of an element and is called once for each element. The key type needs a `<` operator.
--| Of elements with equal keys, the first is returned.
#[cond=type.is_copyable(T)]
fn (&Span[]) max_by_key(key &OpaqueFunc[fn(T) -> %K]) -> ?T:
    #if !meta.has_decl(K, '<'):
        meta.error('The key type `' + type.name(K) + '` of `max_by_key` has no `<` operator.')
    if self.length == 0:
        return none
    buf := as[Ptr[T]] self.base
    best := 0
    best_key := key.*(buf[0])
    for 1..self.length |i|:
        k := key.*(buf[i])
        if best_key < k:
            best = i
            best_key = k
    return buf[best]

--| Returns the element with the smallest key, or `none` when the span is empty.
--| `key` returns the key of an element and is called once for each element. The key type needs a `<` operator.
--| Of elements with equal keys, the first is returned.
#[cond=type.is_copyable(T)]
fn (&Span[]) min_by_key(key &OpaqueFunc[fn(T) -> %K]) -> ?T:
    #if !meta.has_decl(K, '<'):
        meta.error('The key type `' + type.name(K) + '` of `min_by_key` has no `<` operator.')
    if self.length == 0:
        return none
    buf := as[Ptr[T]] self.base
    best := 0
    best_key := key.*(buf[0])
    for 1..self.length |i|:
        k := key.*(buf[i])
        if k < best_key:
            best = i
            best_key = k
    return buf[best]

--| Reports a compile error. An element cannot be copied out of the span when its type cannot be copied (`Array`).
#[cond=!type.is_copyable(T)]
fn (&Span[]) max() -> ?T:
    meta.error('`max` returns a copy of an element, and the element type `' + type.name(T) + '` cannot be copied.')

#[cond=!type.is_copyable(T)]
fn (&Span[]) min() -> ?T:
    meta.error('`min` returns a copy of an element, and the element type `' + type.name(T) + '` cannot be copied.')

#[cond=!type.is_copyable(T)]
fn (&Span[]) max_by_key(key &OpaqueFunc[fn(&T) -> %K]) -> ?T:
    meta.error('`max_by_key` returns a copy of an element, and the element type `' + type.name(T) + '` cannot be copied.')

#[cond=!type.is_copyable(T)]
fn (&Span[]) min_by_key(key &OpaqueFunc[fn(&T) -> %K]) -> ?T:
    meta.error('`min_by_key` returns a copy of an element, and the element type `' + type.name(T) + '` cannot be copied.')

-- Returns the indices `0..n` in the order that sorts them by `less`. This is a stable merge sort: runs of 16 are sorted
-- by insertion, then pairs of runs are merged into runs twice as long.
-fn sort_order(n int, less &OpaqueFunc[fn(int, int) -> bool]) -> []int:
    order := []int(n, 0)
    for 0..n |i|:
        order[i] = i
    run := 16
    for (0..n).step_by(run) |start|:
        end := if (start + run < n) start + run else n
        for start+1..end |i|:
            cur := order[i]
            j := i - 1
            while j >= start and less.*(cur, order[j]):
                order[j+1] = order[j]
                j -= 1
            order[j+1] = cur
    other := []int(n, 0)
    width := run
    while width < n:
        for (0..n).step_by(2 * width) |lo|:
            mid := if (lo + width < n) lo + width else n
            hi := if (mid + width < n) mid + width else n
            i, j := lo, mid
            for lo..hi |k|:
                -- The left element comes first unless the right one is less, which keeps equal elements in order.
                if j == hi or (i < mid and !less.*(order[j], order[i])):
                    other[k] = order[i]
                    i += 1
                else:
                    other[k] = order[j]
                    j += 1
        merged := other
        other = order
        order = merged
        width *= 2
    return order

-- Whether the element at `a` sorts before the one at `b` by `less`. A copyable element is passed as a value, and any
-- other as a borrow, as `Span.sort` says.
-fn sort_less(%T type, buf Ptr[T], less &OpaqueFunc[LessFn[T]], a int, b int) -> bool:
    #if type.is_copyable(T):
        return less.*(buf[a], buf[b])
    #else:
        return less.*(&buf[a], &buf[b])

-- `sort_order` for `Span.sort`, which calls `less` on the elements at `buf` itself instead of through a closure over
-- the indexes. The steps and the order of the calls to `less` are the same. The indexes are read through `ptr`, as
-- they are in `0..n` by construction.
-fn sort_order_less(%T type, buf Ptr[T], n int, less &OpaqueFunc[LessFn[T]]) -> []int:
    order := []int(n, 0)
    op := order.ptr
    for 0..n |i|:
        op[i] = i
    run := 16
    for (0..n).step_by(run) |start|:
        end := if (start + run < n) start + run else n
        for start+1..end |i|:
            cur := op[i]
            j := i - 1
            while j >= start and sort_less(T, buf, less, cur, op[j]):
                op[j+1] = op[j]
                j -= 1
            op[j+1] = cur
    other := []int(n, 0)
    tp := other.ptr
    width := run
    while width < n:
        for (0..n).step_by(2 * width) |lo|:
            mid := if (lo + width < n) lo + width else n
            hi := if (mid + width < n) mid + width else n
            i, j := lo, mid
            for lo..hi |k|:
                -- The left element comes first unless the right one is less, which keeps equal elements in order.
                if j == hi or (i < mid and !sort_less(T, buf, less, op[j], op[i])):
                    tp[k] = op[i]
                    i += 1
                else:
                    tp[k] = op[j]
                    j += 1
        swap := tp
        tp = op
        op = swap
        width *= 2
    -- `op` points into the buffer that holds the result.
    if op == other.ptr:
        return other
    return order

-- Moves the `order.len()` elements at `buf` so that the element at `i` is the one that was at `order[i]`. The
-- elements are moved by their bytes, so each one stays a single value and nothing is copied or deinitialized.
-fn sort_apply(%T type, buf Ptr[T], order []int):
    n := order.len()
    size := type.size(T)
    if size == 0:
        return
    tmp := alloc(byte, n * size).ptr
    for 0..n |i|:
        @memcpy(tmp + i * size, as (buf + order[i]), size)
    @memcpy(as buf, tmp, n * size)
    free(tmp)

--| Reverses the order of the elements in place.
fn (&Span[]) reverse():
    buf := self.reorder_buf()
    i := 0
    j := self.length - 1
    #if type.is_copyable(T) and !type.managed(T) and !type.runs_script(T):
        while i < j:
            tmp := buf[i]
            buf[i] = buf[j]
            buf[j] = tmp
            i += 1
            j -= 1
    #else:
        -- Moves as bytes: an element with a `@copy` of the program must not be copied and destructed while a borrow
        -- into it is alive.
        reverse_moves(T, buf, self.length)
        return

-- Swaps the `n` bytes at `a` and `b`. This moves elements that cannot be copied.
-fn swap_bytes(a Ptr[byte], b Ptr[byte], n int):
    for 0..n |k|:
        tmp := a[k]
        a[k] = b[k]
        b[k] = tmp

--| Returns whether the `Span` ends with `target`.
fn (&Span[]) ends_with(target [&const]T) -> bool:
    if self.len() < target.len():
        return false
    for self[self.len()-target.len()..] |i, elem|:
        if elem != target[i]:
            return false
    return true

--| Returns whether the `Span` starts with `target`.
fn (&Span[]) starts_with(target [&const]T) -> bool:
    if self.len() < target.len():
        return false
    for self[0..target.len()] |i, elem|:
        if elem != target[i]:
            return false
    return true

--| A dynamically sized data structure that contains a sequence of elements.
--| Meant for storing and retrieving small value types such as primitives and references.
--| Cannot be sliced and does not allow references to the elements.
--| These constraints allow resizing operations without an exclusive borrow.
type ArrayStore[T Any]:
    with NoCopy
    buf    Ptr[T]
    length int
    cap    int

fn ArrayStore[]::@init_sequence(init [&]T) -> Self:
    return Self.from_seq(init, false)

--| `@init_sequence` for a literal: the elements move (`init_lit`).
-fn ArrayStore[]::@lit_sequence(init [&]T) -> Self:
    return Self.from_seq(init, true)

-fn ArrayStore[]::from_seq(init [&]T, %moves bool) -> Self:
    if init.length == 0:
        return {
            buf: none,
            length: 0,
            cap: 0,
        }
    cap := compute_new_cap(0, init.length)
    buf := alloc(T, cap).ptr
    init_lit(T, buf, init, moves)
    return {
        buf: buf,
        length: init.length,
        cap: cap,
    }

fn (&ArrayStore[]) @deinit():
    #if type.managed(T):
        for 0..self.length |i|:
            @destruct(T, self.buf + i)
    free(self.buf)

fn (&ArrayStore[]) @index(idx int) -> T:
    if (as[r64] idx) >= (as[r64] self.length):
        panic_oob(idx)
    return self.buf[idx]

fn (&ArrayStore[]) @set_index(idx int, val T):
    if (as[r64] idx) >= (as[r64] self.length):
        panic_oob(idx)
    self.buf[idx] = val

--| Alias for `append`.
fn (&ArrayStore[]) `<<`(val T):
    Self.append[0](self, val)

--| Alias for `append`.
fn (&ArrayStore[]) `<<`(arr AsSpan[T]):
    Self.append[2](self, arr.span())

--| Appends a value to the end of the array. See `Array.append`.
fn (&ArrayStore[]) append(val T):
    self.ensure_cap(self.length + 1)
    #switch type.info(T):
        #case .ref:
            @ptr_init(self.buf + self.length, val)
        #case .func:
            @ptr_init(self.buf + self.length, val)
        #else:
            @ptr_init(self.buf + self.length, move val)
    self.length += 1

--| Appends the elements of a `Span` to the end of this `ArrayStore`.
fn (&ArrayStore[]) append(slice_ [&const]T):
    slice := slice_.view()
    if slice.len() == 0:
        return
    self.ensure_cap(self.length + slice.length)
    self.buf[self.length..self.length + slice.length].init(as slice)
    self.length += slice.length

--| Appends the elements of an `AsSpan` to the end of this `ArrayStore`.
fn (&ArrayStore[]) append(arr AsSpan[T]):
    self.append(arr.span().const_span())

fn (&ArrayStore[]) ensure_cap(new_cap int):
    if self.cap >= new_cap:
        return

    final_cap := compute_new_cap(self.cap, new_cap)
    if self.buf != none:
        new_buf := alloc(T, final_cap).ptr

        -- Move the elements. The bytes carry the ownership, so no copy and no destructor runs.
        @memcpy(as new_buf, as self.buf, self.length * type.size(T))
        free(self.buf)

        self.buf = new_buf
        self.cap = final_cap
    else:
        new_buf := alloc(T, final_cap).ptr
        self.buf = new_buf
        self.cap = final_cap

fn (&ArrayStore[]) len() -> int:
    return self.length

--| Returns a new iterator over the elements.
fn (&ArrayStore[]) iterator() -> int:
    return 0

fn (&ArrayStore[]) next(idx &int) -> ?T:
    if idx.* >= self.length:
        return none
    val := self[idx.*]
    idx.* += 1
    return val

--| A dynamically sized data structure that contains a sequence of elements.
--| Can be cloned or sliced into mutable spans.
--| Any operation that resizes the array requires an exclusive borrow.
type Array[T Any]:
    with NoCopy
    with AsSpan[T]
    buf    Ptr[T]
    length int

    -- 2-bit MSB is reserved for `Ex` borrowing.
    -- The rest represents the capacity.
    header int

fn (&Array[]) @deinit():
    #if type.managed(T):
        for 0..self.length |i|:
            @destruct(T, self.buf + i)
    free(self.buf)

--| Copies the list to the heap of thread `dst`, for `spawn`. The elements are copied with `@send`, or as bytes when
--| they hold no references and their type has no `@send`. Elements that cannot be sent are a compile error. The copy has as much room as it has
--| elements, and no borrow of the original goes with it.
fn (&Array[]) @send(dst Thread) -> Self:
    @check_sendable(T)
    n := self.length
    if n == 0:
        return {
            buf: none,
            length: 0,
            header: 0,
        }
    buf := as[Ptr[T]] @alloc_in(dst, type.size(T) * n)
    #if !type.managed(T) and type.is_copyable(T) and !meta.has_decl(T, '@send'):
        @memcpy(as buf, as self.buf, type.size(T) * n)
    #else:
        for 0..n |i|:
            @ptr_init(buf + i, @send(dst, self.buf + i))
    return {
        buf: buf,
        length: n,
        header: n,
    }

fn Array[]::@init_sequence(init [&]T) -> Self:
    return Self.from_seq(init, false)

--| `@init_sequence` for a literal: the elements move (`init_lit`).
-fn Array[]::@lit_sequence(init [&]T) -> Self:
    return Self.from_seq(init, true)

-fn Array[]::from_seq(init [&]T, %moves bool) -> Self:
    if init.length == 0:
        return {
            buf: none,
            length: 0,
            header: 0,
        }
    cap := compute_new_cap(0, init.length)
    buf := alloc(T, cap).ptr
    #if type.is_copyable(T):
        init_lit(T, buf, init, moves)
    #else:
        -- The compiler passes the elements of the literal and does not destruct them after this call.
        -- Move them. The bytes carry the ownership.
        @memcpy(as buf, as init.base, init.length * type.size(T))
    return {
        buf: buf,
        length: init.length,
        header: cap,
    }

--| Creates an array with initial length and capacity of `n` and values set to `val`.
#[cond=type.is_copyable(T)]
fn Array[]::@init(n int, val T) -> Self:
    buf := alloc(T, n).ptr
    buf[0..n].init(move val)
    return {
        buf: buf,
        length: n,
        header: n,
    }

fn (&Array[]) @acquire_ex_borrow() -> bool:
    if (self.header && (1 << 63)) == 0:
        self.header ||= 1 << 63
        return true
    return false

fn (&Array[]) own_msb() -> int:
    return self.header && (3 << 62)

fn (&Array[]) @release_ex_borrow():
    self.header &&= ~(3 << 62)

fn (&Array[]) @acquire_borrow() -> AcquireBorrowKind:
    if (self.header && (1 << 63)) != 0:
        return symbol.ex_borrowed
    if (self.header && (1 << 62)) == 0:
        self.header ||= 1 << 62
        return symbol.acquired
    return symbol.borrowed

fn (&Array[]) @release_borrow():
    self.header &&= ~(3 << 62)

fn (scope &Array[]) @index_addr(idx int) -> scope &T:
    if (as[r64] idx) >= (as[r64] self.length):
        panic_oob(idx)
    return @scope_ptr_to_borrow('self', *self.buf[idx])

fn (&Array[]) @index(idx int) -> T:
    if (as[r64] idx) >= (as[r64] self.length):
        panic_oob(idx)
    return self.buf[idx]

fn (&Array[]) @set_index(idx int, val T):
    if (as[r64] idx) >= (as[r64] self.length):
        panic_oob(idx)
    #if type.is_copyable(T):
        self.buf[idx] = val
    #else:
        -- The old element is destructed and the new value is moved in.
        self.buf[idx] = move val

fn (scope &Array[]) span() -> scope [&]T:
    return self[..]

fn (scope &Array[]) @slice() -> scope [&]T:
    return {
        base: as self.buf,
        length: self.length,
    }

fn (scope &Array[]) @slice(start int) -> scope [&]T:
    if start.ugt(self.length):
        panic_oob(start)
    return {
        base: as (self.buf + start),
        length: self.length - start,
    }

fn (scope &Array[]) @slice(start int, end int) -> scope [&]T:
    if start.ugt(self.length):
        panic_oob(start)
    if end.ugt(self.length):
        panic_oob(end)
    if end < start:
        panic('Invalid argument.')
    return {
        base: as (self.buf + start),
        length: end - start,
    }

--| Alias for `append`.
fn (&&Array[]) `<<`(val T):
    #if type.runs_script(T):
        _ns := @no_suspend_scope()
    #if type.is_copyable(T):
        Self.append[0](self, move val)
    #else:
        -- The overloads that copy do not exist for a `NoCopy` element.
        Self.append(self, move val)

--| Alias for `append`.
#[cond=type.is_copyable(T)]
fn (&&Array[]) `<<`(span [&const]T):
    #if type.runs_script(T):
        _ns := @no_suspend_scope()
    Self.append[1](self, span)

--| Alias for `append`.
#[cond=type.is_copyable(T)]
fn (&&Array[]) `<<`(arr AsSpan[T]):
    #if type.runs_script(T):
        _ns := @no_suspend_scope()
    Self.append[2](self, move arr)

--| Alias for `append`, as for `Slice`: `xs += v` appends in place.
fn (&&Array[]) `+=`(val T):
    #if type.runs_script(T):
        _ns := @no_suspend_scope()
    #if type.is_copyable(T):
        Self.append[0](self, move val)
    #else:
        Self.append(self, move val)

--| Alias for `append`, as for `Slice`: `xs += v` appends in place.
#[cond=type.is_copyable(T)]
fn (&&Array[]) `+=`(span [&const]T):
    #if type.runs_script(T):
        _ns := @no_suspend_scope()
    Self.append[1](self, span)

--| Alias for `append`, as for `Slice`: `xs += v` appends in place.
#[cond=type.is_copyable(T)]
fn (&&Array[]) `+=`(arr AsSpan[T]):
    #if type.runs_script(T):
        _ns := @no_suspend_scope()
    Self.append[2](self, move arr)

--| Appends a value to the end of the array.
--| The value is moved into the buffer. A reference element (`^T`, function value) is retained instead,
--| because a reference parameter is managed by the caller and cannot be moved.
fn (&&Array[]) append(val T):
    #if type.runs_script(T):
        _ns := @no_suspend_scope()
    if self.length >= (self.header && ~(3 << 62)):
        self.ensure_cap(self.length + 1)
    #switch type.info(T):
        #case .ref:
            @ptr_init(*self.buf[self.length], val)
        #case .func:
            @ptr_init(*self.buf[self.length], val)
        #else:
            @ptr_init(*self.buf[self.length], move val)
    self.length += 1

--| Appends the elements of a span to the end of this array.
#[cond=type.is_copyable(T)]
fn (&&Array[]) append(span_ [&const]T):
    #if type.runs_script(T):
        _ns := @no_suspend_scope()
    span := span_.view()
    if span.len() == 0:
        return
    self.ensure_cap(self.length + span.length)
    self.buf[self.length..self.length + span.length].init(as span)
    self.length += span.length

--| Appends the elements of an `AsSpan` to the end of this array.
#[cond=type.is_copyable(T)]
fn (&&Array[]) append(arr AsSpan[T]):
    #if type.runs_script(T):
        _ns := @no_suspend_scope()
    self.append(arr.span().const_span())

fn (&Array[]) cap() -> int:
    return self.header && ~(3 << 62)

fn (&&Array[]) clear():
    #if type.runs_script(T):
        _ns := @no_suspend_scope()
    self.size_down(0)

#[cond=type.is_copyable(T)]
fn (&Array[]) clone() -> Self:
    if self.length == 0:
        return {
            buf: none,
            length: 0,
            header: 0,
        }
    new_buf := alloc(T, self.length).ptr
    new_buf[0..self.length].init(self.buf[0..self.length])
    return {
        buf: new_buf,
        length: self.length,
        header: self.length,
    }

--| Whether both arrays have the same length and equal elements in the same order (`Span.==`).
fn (&Array[]) `==`(o &Self) -> bool:
    return self[..] == o[..]

#[cond=type.is_copyable(T)]
fn (&Array[]) contains(needle T) -> bool:
    return self[..].contains(needle)

-- NOTE: This used to be used for copy-on-resize.
-- fn (&Array[]) copyIfShared():
--     if self.buf == none:
--         return
--     if self.isUniqueRef(@unsafeCast(Ptr[void], self.buf)):
--         return

--     -- Perform copy.
--     -- Copy shared buffer to new buffer.
--     new_buf := PartialBuffer[T].new(self.length)
--     new_ptr := new_buf.elemsPtr()
--     new_ptr[0..self.length].init(self.ptr[0..self.length])
--     #if type.managed(T):
--         for 0..self.length |i|:
--             @destruct(T, self.ptr + i)
--     self.buf = new_buf
--     self.buf.?.length = self.length
--     self.ptr = new_ptr

fn (&&Array[]) ensure_cap(new_cap int):
    #if type.runs_script(T):
        _ns := @no_suspend_scope()
    cap := self.cap()
    if cap >= new_cap:
        return

    final_cap := compute_new_cap(cap, new_cap)
    if self.buf != none:
        new_buf := alloc(T, final_cap).ptr

        -- Move the elements. The bytes carry the ownership, so no copy and no destructor runs.
        @memcpy(as new_buf, as self.buf, self.length * type.size(T))
        free(self.buf)

        self.buf = new_buf
        self.header = self.own_msb() || final_cap
    else:
        new_buf := alloc(T, final_cap).ptr
        self.buf = new_buf
        self.header = self.own_msb() || final_cap

--| Makes room for `unused` more elements after the current ones, so that many appends do not move the elements
--| again. A count of zero or less does nothing.
fn (&&Array[]) ensure_unused_cap(unused int):
    #if type.runs_script(T):
        _ns := @no_suspend_scope()
    if unused <= self.cap() - self.length:
        return
    -- No length that fits in memory is that large, and `length + unused` would overflow. The allocation reports it.
    self.ensure_cap(if (unused > (1 << 60)) unused else self.length + unused)

--| Returns the first index of `needle` in the array or `none` if not found.
#[cond=type.is_copyable(T)]
fn (&Array[]) index(needle T) -> ?int:
    return self[..].index(needle)

--| The first element. Panics when the array is empty. `xs.get(0)` gives `none` instead.
#[cond=type.is_copyable(T)]
fn (&Array[]) first() -> T:
    return self[0]

--| The element at `idx`, or `none` when `idx` is out of range (negative or not less than `len()`).
#[cond=type.is_copyable(T)]
fn (&Array[]) get(idx int) -> ?T:
    return self[..].get(idx)

--| The number of elements for which `pred` is true: `xs.count(|x| x > 2)`.
#[cond=type.is_copyable(T)]
fn (&Array[]) count(pred &OpaqueFunc[fn(T) -> bool]) -> int:
    return self[..].count(pred)

--| The number of elements for which `pred` is true. An element that cannot be copied is passed by borrow.
#[cond=!type.is_copyable(T)]
fn (&Array[]) count(pred &OpaqueFunc[fn(&T) -> bool]) -> int:
    return self[..].count(pred)

--| Whether `pred` is true for an element. Stops at the first such element.
#[cond=type.is_copyable(T)]
fn (&Array[]) any(pred &OpaqueFunc[fn(T) -> bool]) -> bool:
    return self[..].any(pred)

--| Whether `pred` is true for an element. An element that cannot be copied is passed by borrow.
#[cond=!type.is_copyable(T)]
fn (&Array[]) any(pred &OpaqueFunc[fn(&T) -> bool]) -> bool:
    return self[..].any(pred)

--| Whether `pred` is true for every element. True for an empty array.
#[cond=type.is_copyable(T)]
fn (&Array[]) all(pred &OpaqueFunc[fn(T) -> bool]) -> bool:
    return self[..].all(pred)

--| Whether `pred` is true for every element. An element that cannot be copied is passed by borrow.
#[cond=!type.is_copyable(T)]
fn (&Array[]) all(pred &OpaqueFunc[fn(&T) -> bool]) -> bool:
    return self[..].all(pred)

--| The index of the first element for which `pred` is true, or `none`.
#[cond=type.is_copyable(T)]
fn (&Array[]) index_by(pred &OpaqueFunc[fn(T) -> bool]) -> ?int:
    return self[..].index_by(pred)

--| The index of the first element for which `pred` is true, or `none`. An element that cannot be copied is passed by
--| borrow.
#[cond=!type.is_copyable(T)]
fn (&Array[]) index_by(pred &OpaqueFunc[fn(&T) -> bool]) -> ?int:
    return self[..].index_by(pred)

--| Inserts a value at index `idx`.
fn (&&Array[]) insert(idx int, val T):
    #if type.runs_script(T):
        _ns := @no_suspend_scope()
    if idx.ugt(self.length):
        panic_oob(idx)

    self.ensure_cap(self.length + 1)

    if idx < self.length:
        -- Shift the tail up by one slot. The bytes carry the ownership.
        @memmove(as (self.buf + idx + 1), as (self.buf + idx), (self.length - idx) * type.size(T))

    -- See `append`.
    #switch type.info(T):
        #case .ref:
            @ptr_init(self.buf + idx, val)
        #case .func:
            @ptr_init(self.buf + idx, val)
        #else:
            @ptr_init(self.buf + idx, move val)
    self.length += 1

--| Returns the start state for a `for` loop over the elements.
fn (&Array[]) iterator() -> int:
    return 0

--| Returns a new string that joins the elements with `sep` between them.
#[cond=type.is_copyable(T)]
fn (&Array[]) join(sep str) -> str:
    #if T == str:
        return str_join(self.span(), &sep)
    if self.length == 0:
        return ''
    -- The result is built as bytes. Appending to a `str` copies it each time.
    out := []byte{}
    for 0..self.length |i|:
        if i > 0:
            out += sep.span()
        elem := str(self.buf[i])
        out += elem.span()
    return str(out)

#[cond=type.is_copyable(T)]
fn (&Array[]) last() -> T:
    return self[self.length-1]

fn (&Array[]) len() -> int:
    return self.length

fn (sink Array[]) as_buffer() -> Buffer[T]:
    buf := self.buf
    length := self.length
    cap := self.cap()
    @consume(self)
    return {
        base: buf,
        length: length,
        header: cap,
    }

fn (&Array[]) next(idx &int) -> ?T:
    i := idx.*
    if (as[r64] i) >= (as[r64] self.length):
        return none

    val := self.buf[i]
    idx.* = i + 1
    return val

--| Returns a borrow of the next element. `for a |&elem|` iterates with this method and copies no element.
fn (scope &Array[]) next_borrow(idx &int) -> scope ?&T:
    i := idx.*
    if (as[r64] i) >= (as[r64] self.length):
        return none
    idx.* = i + 1
    return &self[i]

--| Removes the last element and returns it, or returns `none` when the array is empty.
#[cond=type.is_copyable(T)]
fn (&&Array[]) pop() -> ?T:
    #if type.runs_script(T):
        _ns := @no_suspend_scope()
    if self.length == 0:
        return none
    val := self.buf[self.length-1]
    self.size_down(self.length-1)
    return val

--| Removes an element at index `idx`.
fn (&&Array[]) remove(idx int):
    #if type.runs_script(T):
        _ns := @no_suspend_scope()
    if (as[r64] idx) >= (as[r64] self.length):
        panic_oob(idx)
    @destruct(T, self.buf + idx)
    -- Move rest to the left.
    size := type.size(T) * (self.length-idx-1)
    @memmove(as (self.buf + idx), as (self.buf + idx + 1), size)
    self.length -= 1

--| Decreases the size of the array to `new_len` elements.
--| If the new size is smaller, elements at the end of the array are removed.
fn (&&Array[]) size_down(new_len int):
    #if type.runs_script(T):
        _ns := @no_suspend_scope()
    if new_len.ugt(self.length):
        panic('Invalid argument.')
    if new_len == self.length:
        return

    #if type.managed(T):
        for new_len..self.length |i|:
            @destruct(T, self.buf + i)
    self.length = new_len

--| Increases the size of the array to `new_len` elements. If the new size is bigger, `init` values
--| are appended to the array.
#[cond=type.is_copyable(T)]
fn (&&Array[]) size_up(new_len int, init T):
    #if type.runs_script(T):
        _ns := @no_suspend_scope()
    if new_len < self.length:
        panic('Invalid argument.')
    if new_len == self.length:
        return

    self.ensure_cap(new_len)

    -- Fill the new slots with `init`.
    self.buf[self.length..new_len].init(init)
    self.length = new_len

#[cond=type.is_copyable(T)]
fn (&Array[]) set_last(val T) -> void:
    self[self.length-1] = val

--| Sorts in ascending order with `<`. The element type needs a `<` operator.
--| When the elements cannot be copied, the operator takes borrows: ``fn (&T) `<`(o &T) -> bool``.
#[cond=meta.has_decl(T, '<')]
fn (&Array[]) sort():
    self[0..].sort(|a, b| a < b)

--| Reverses the order of the elements in place.
fn (&Array[]) reverse():
    self[0..].reverse()

--| Sorts the array with the given `less` function.
--| The function should return `true` if element `a` should be ordered before `b`, and `false` otherwise.
--| When the elements cannot be copied, `less` receives borrows: `fn(&T, &T) -> bool`.
fn (&Array[]) sort(less &OpaqueFunc[LessFn[T]]):
    return self[0..].sort(less)

--| Sorts in ascending order of the key that `key` returns for an element: `xs.sort_by_key(|c| c.n)`.
--| The key type needs a `<` operator. `key` is called once for each element, and elements with the same key
--| keep their order. For descending order, call `reverse()` after it or negate the key.
#[cond=type.is_copyable(T)]
fn (&Array[]) sort_by_key(key &OpaqueFunc[fn(T) -> %K]):
    self[0..].sort_by_key(key)

--| Sorts in ascending order of the key that `key` returns for an element, for elements that cannot be copied.
--| `key` receives a borrow: `fn(&T) -> K`.
#[cond=!type.is_copyable(T)]
fn (&Array[]) sort_by_key(key &OpaqueFunc[fn(&T) -> %K]):
    self[0..].sort_by_key(key)

--| Returns the largest element by `<`, or `none` when the array is empty. Of equal elements, the first is returned.
fn (&Array[]) max() -> ?T:
    return self[0..].max()

--| Returns the smallest element by `<`, or `none` when the array is empty. Of equal elements, the first is returned.
fn (&Array[]) min() -> ?T:
    return self[0..].min()

--| Returns the element with the largest key, or `none` when the array is empty.
--| `key` returns the key of an element and is called once for each element. Of elements with equal keys, the first is
--| returned.
#[cond=type.is_copyable(T)]
fn (&Array[]) max_by_key(key &OpaqueFunc[fn(T) -> %K]) -> ?T:
    return self[0..].max_by_key(key)

--| Returns the element with the smallest key, or `none` when the array is empty.
--| `key` returns the key of an element and is called once for each element. Of elements with equal keys, the first is
--| returned.
#[cond=type.is_copyable(T)]
fn (&Array[]) min_by_key(key &OpaqueFunc[fn(T) -> %K]) -> ?T:
    return self[0..].min_by_key(key)

#[cond=!type.is_copyable(T)]
fn (&Array[]) max_by_key(key &OpaqueFunc[fn(&T) -> %K]) -> ?T:
    return self[0..].max_by_key(key)

#[cond=!type.is_copyable(T)]
fn (&Array[]) min_by_key(key &OpaqueFunc[fn(&T) -> %K]) -> ?T:
    return self[0..].min_by_key(key)

-- --| Returns the first index of any `bytes` in `set` or `none` if not found.
-- #[bind] fn Array.findAny(self, set []T) -> ?int

-- --| Returns a list of arrays split at occurrences of `sep`.
-- #[bind] fn Array.split(self, sep []T) -> List[Array]

-- --| Returns a span with ends trimmed from `delims`. `mode` can be @left, @right, or @ends.
-- #[bind] fn Array.trim(self, mode symbol, delims []T) -> []T

-fn compute_new_cap(cur int, min int) -> int:
    if min > (1 << 60):
        -- Growing by half would overflow. The allocation reports the invalid length.
        return min
    new := cur
    while:
        new += new / 2 + 8
        if new >= min:
            return new

type CompareIndexFn[Context Any] = fn(cx Context, idx int) -> CompareOrder

type CompareOrder enum:
    case eq
    case lt
    case gt

#[bind]
type FuncSig _

#[bind]
fn (FuncSig) num_params() -> int

#[bind]
fn (FuncSig) param_at(i int) -> meta.FuncParam

#[bind]
fn (FuncSig) ret() -> type

type FnTuple[const Sig FuncSig] const:
    fields := [Sig.num_params()]meta.StructField({name: '', type: void, offset: 0, state_offset: 0})
    for 0..Sig.num_params() |i|:
        fields[i] = {
            name: 'p' + EvalStr(i),
            type: Sig.param_at(i).type,
            offset: 0,
            state_offset: 0,
        }
    return meta.new_struct(fields, {tuple: true})

--| Function pointer.
#[bind] type funcptr_t[const SIG FuncSig] _

--| Function union. Requires a `funcptr_t` parameter.
--| Can contain static functions or closures.
#[bind]
type Func[SIG Any] _

#[bind] fn (Func[]) @size() -> int

--| Opaque function union. Cannot be moved or copied.
--| These constraints allow it to contain a pinned closure which can capture locals as well as references.
--| A `Func` can be implicitly converted to an `OpaqueFunc`.
#[bind] type OpaqueFunc[SIG Any] _

#[bind] fn (OpaqueFunc[]) @size() -> int

-- Function symbol.
#[bind] type funcsym_t[SIG FuncSig] _

--| The type of the `less` function that compares two elements. Elements that cannot be copied are compared by borrow.
type LessFn[T Any] = if (type.is_copyable(T)) LessValFn[T] else LessBorrowFn[T]
type LessValFn[T Any] = fn(T, T) -> bool
type LessBorrowFn[T Any] = fn(&T, &T) -> bool

#[bind]
type Table:
    inner ^void

-- #[bind]
-- type Table ^MapValue.Auto[str, Object]

-- fn Table.@init_record(pairs InitSpan[Pair[str, Object]]) -> Table:
--     new := ^MapValue.Auto[str, Object].self.init_record(pairs)
--     return new as Self

-- fn Table.@get(self, name str) -> Object:
--     return (self as ^MapValue.Auto[str, Object])[name]

-- fn Table.@set(self, name str, value Object):
--     (self as ^MapValue.Auto[str, Object])[name] = value

--| A priority queue, stored as a binary min-heap. `pop` takes out the least element by the `<` of `T`. To get the
--| greatest element first, give the element type a `<` that compares the other way. Elements that are equal come out in
--| no set order. `push` and `pop` take O(log n) time, and `Heap[T]{...}` makes a heap of n elements in O(n).
type Heap[T Any]:
    with NoCopy
    -items Array[T]

--| Copies the heap to the heap of thread `dst`, for `spawn`. The elements keep their order, so the copy is a heap too.
fn (&Heap[]) @send(dst Thread) -> Self:
    return Self{items: self.items.@send(dst)}

fn Heap[]::@init_sequence(init [&]T) -> Self:
    #if !type.is_copyable(T):
        meta.error('`Heap` needs elements that can be copied, and `' + type.name(T) + '` is `NoCopy`.')
    #if !meta.has_decl(T, '<'):
        #name := type.name(T)
        #decl := 'fn (&' + name + ') `<`(o &' + name + ') -> bool'
        meta.error('`Heap` orders its elements with `<`, and `' + name + '` has none. Declare ``' + decl + '``.')
    h := Self{items: {}}
    h.items.ensure_cap(init.len())
    for init |x|:
        h.items << x
    -- From the last parent up, each parent moves down below its smaller child as far as needed.
    for init.len() / 2..>0 |i|:
        h.sift_down(i - 1)
    return h

--| Adds `val`.
fn (&&Heap[]) push(val T):
    #if type.runs_script(T):
        _ns := @no_suspend_scope()
    #if !type.is_copyable(T):
        meta.error('`Heap` needs elements that can be copied, and `' + type.name(T) + '` is `NoCopy`.')
    #if !meta.has_decl(T, '<'):
        #name := type.name(T)
        #decl := 'fn (&' + name + ') `<`(o &' + name + ') -> bool'
        meta.error('`Heap` orders its elements with `<`, and `' + name + '` has none. Declare ``' + decl + '``.')
    self.items << move val
    i := self.items.len() - 1
    while i > 0:
        parent := (i - 1) / 2
        if !(self.items[i] < self.items[parent]):
            break
        self.swap(i, parent)
        i = parent

--| Removes the least element and returns it, or returns `none` when the heap is empty.
fn (&&Heap[]) pop() -> ?T:
    #if type.runs_script(T):
        _ns := @no_suspend_scope()
    if self.items.len() == 0:
        return none
    top := self.items[0]
    last := self.items.pop().?
    if self.items.len() > 0:
        self.items[0] = last
        self.sift_down(0)
    return top

--| Returns the least element without removing it, or `none` when the heap is empty.
fn (&Heap[]) peek() -> ?T:
    if self.items.len() == 0:
        return none
    return self.items[0]

--| Returns the number of elements.
fn (&Heap[]) len() -> int:
    return self.items.len()

--| Removes every element.
fn (&&Heap[]) clear():
    #if type.runs_script(T):
        _ns := @no_suspend_scope()
    self.items.clear()

-- Moves the element at `i` down below its smaller child while that child is less.
-fn (&&Heap[]) sift_down(i int):
    #if type.runs_script(T):
        _ns := @no_suspend_scope()
    n := self.items.len()
    at := i
    while true:
        least := at
        left := 2 * at + 1
        if left < n and self.items[left] < self.items[least]:
            least = left
        if left + 1 < n and self.items[left + 1] < self.items[least]:
            least = left + 1
        if least == at:
            return
        self.swap(at, least)
        at = least

-fn (&&Heap[]) swap(i int, j int):
    #if type.runs_script(T):
        _ns := @no_suspend_scope()
    tmp := self.items[i]
    self.items[i] = self.items[j]
    self.items[j] = tmp

type Pair[K Any, V Any]:
    left  K
    right V

type RefChild[P Any, T Any]:
    parent ^P
    ptr    Ptr[T]

type HashFn[T Any] = fnsym(T) -> int
type EqFn[T Any] = fnsym(T, T) -> bool

--| A precomputed hash map from an initial set of entries.
--| Insertions and deletions are not allowed.
--| Implemented with open addressing and linear probing.
--| NOTE: Unused, may be redesigned or removed.
type StaticMap[K type, V type, HASH HashFn[K], EQ EqFn[K]]:
    vacs Ptr[bool]
    keys Ptr[K]
    vals Ptr[V]
    len  int
    cap  int

fn StaticMap[]::init(pairs []Pair[K, V]) -> Self:
    nslots := pairs.len() * 100 / HashMap.LoadFactor
    return init(nslots, pairs)

fn StaticMap[]::init(nslots int, pairs []Pair[K, V]) -> Self:
    -- TODO: Alloc one contiguous array.
    new := Self{
        vacs: alloc(bool, nslots),
        keys: alloc(K, nslots),
        vals: alloc(V, nslots),
        len: 0,
        cap: nslots,
    }
    new.vacs[0..nslots].set(true)

    for pairs |pair|:
        new.set(pair.left, pair.right)

    return new

fn (&StaticMap[]) is_vacant(slot int) -> bool:
    return @vacs[slot]

fn (&StaticMap[]) set(key K, val V):
    final_slot := self.cap

    mask := self.cap - 1
    hash := HASH(key)
    slot := hash && mask

    empty := @is_vacant(slot)
    if empty:
        final_slot = slot
        @keys[final_slot] = key
        @vacs[final_slot] = false
        self.len += 1
    else:
        first := slot
        while:
            if empty:
                final_slot = slot
                @keys[final_slot] = key
                @vacs[final_slot] = false
                self.len += 1
                break

            if EQ(@keys[slot], key):
                final_slot = slot
                break

            -- Linear probing.
            slot = (slot + 1) && mask
            if slot == first:
                break

            empty = @isVacant(slot)

    -- No slot found.
    if final_slot == self.cap:
        panic('The map is full.')

    self.vals[final_slot] = val

fn (&StaticMap[]) get(key K) -> ?Ptr[V]:
    final_slot := self.cap

    mask := self.cap - 1
    hash := HASH(key)
    slot := hash && mask

    empty := @isVacant(slot)
    if empty:
        return none

    first := slot
    while:
        if empty:
            return none
        if EQ(@keys[slot], key):
            return *self.vals[slot]

        -- Linear probing.
        slot = (slot + 1) && mask
        if slot == first:
            return none

        empty = @isVacant(slot)

fn (&StaticMap[]) @index(key K) -> Ptr[V]:
    if @get(key) |val|:
        return val
    else:
        panic('The map does not have this key.')

-- fn (&StaticMap[]) @deinit(mem Memory) void:
--     free(self.vacs[0..self.cap])
--     free(self.keys[0..self.cap])
--     free(self.vals[0..self.cap])

type StaticMap::Auto[K Any, V Any] = StaticMap[K, V, AutoHash[K], AutoEq[K]]

type Map[K Any, V Any]:
    base HashMap[K, V, AutoHash[K], AutoEq[K]]

with [K Copyable, V Copyable]
fn Map[]::@init_record(pairs [&]Pair[K, V]) -> Self:
    new := HashMap[K, V, AutoHash[K], AutoEq[K]].@init_record(pairs)
    return meta.init_type(Self, {base: move new}) 

fn (&Map[]) @index(key K) -> V:
    return self.base.@index(key)

fn (scope &Map[]) @index_addr(key K) -> scope &V:
    #if type.drops_script(K):
        return self.base.@index_addr(move key)
    #else:
        return self.base.@index_addr(key)

--| Returns the value of `key`. When `key` is not in the map yet, it is first mapped to `val`.
fn (scope &&Map[]) get_or_put(key K, val V) -> scope &&V:
    #if type.runs_script(Self):
        _ns := @no_suspend_scope()
    #if type.drops_script(K):
        #if type.drops_script(V):
            return self.base.get_or_put(move key, move val)
        #else:
            return self.base.get_or_put(move key, val)
    #else type.drops_script(V):
        return self.base.get_or_put(key, move val)
    #else:
        return self.base.get_or_put(key, val)

fn (&&Map[]) @set_index(key K, val V):
    #if type.runs_script(Self):
        _ns := @no_suspend_scope()
    self.base.set(move key, move val)

fn (&&Map[]) clear():
    #if type.runs_script(Self):
        _ns := @no_suspend_scope()
    self.base.clear()

fn (&Map[]) get(key K) -> ?V:
    return self.base.get(key)

fn (&Map[]) iterator() -> int:
    return self.base.iterator()

fn (&Map[]) keys() -> []K:
    return self.base.keys() 

--| Returns the values in the same order as `keys()`.
fn (&Map[]) values() -> []V:
    return self.base.values()

fn (&Map[]) next(idx &int) -> ?MapEntry[K, V]:
    return self.base.next(idx)

fn (&&Map[]) set(key K, val V):
    #if type.runs_script(Self):
        _ns := @no_suspend_scope()
    self.base.set(move key, move val)

fn (&Map[]) size() -> int:
    return self.base.size()

fn (&&Map[]) try_remove(key K) -> bool:
    #if type.runs_script(Self):
        _ns := @no_suspend_scope()
    return self.base.try_remove(key)

fn (&&Map[]) remove(key K):
    #if type.runs_script(Self):
        _ns := @no_suspend_scope()
    self.base.remove(key)

fn (&Map[]) contains(key K) -> bool:
    return self.base.contains(key)

--| Returns whether both maps have the same keys, each mapped to an equal value (`HashMap.==`). The order of insertion
--| does not matter: `Map[str, int]{a: 1, b: 2} == {b: 2, a: 1}` is true.
fn (&Map[]) `==`(o &Self) -> bool:
    return self.base == o.base

--| A set of distinct values: `Set[str]{'a', 'b'}`. `add` puts a value in, and `contains` tells whether a value is in
--| the set. `for s |x|:` goes through the values in no particular order.
--| The values are kept as the keys of a `Map`, so a set takes the same types: `str`, numbers, enums, structs of those,
--| and types with their own `hash` and `==`. It is like Python's `set` and Rust's `HashSet`.
type Set[T Any]:
    with Display
    -map Map[T, bool]

--| Returns the values as `print` shows them, in the order of `for`: `{'a', 'b'}`.
fn (&Set[]) text() -> str:
    parts := []str{}
    for self |x|:
        parts += to_elem_string(x)
    return '{' + parts.join(', ') + '}'

with [T Copyable]
fn Set[]::@init_sequence(init [&]T) -> Self:
    new := Self{map: {}}
    for init |x|:
        new.map[x] = true
    return move new

--| Adds `x`, which may be in the set already.
fn (&&Set[]) add(x T):
    #if type.runs_script(T):
        _ns := @no_suspend_scope()
    self.map.set(move x, true)

--| Whether `x` is in the set.
fn (&Set[]) contains(x T) -> bool:
    return self.map.contains(x)

--| Removes `x`. Panics when `x` is not in the set. `try_remove` does not panic and returns whether `x` was there.
fn (&&Set[]) remove(x T):
    #if type.runs_script(T):
        _ns := @no_suspend_scope()
    if !self.map.try_remove(x):
        panic('The set does not have the value %{x}.')

--| Removes `x` and returns whether it was in the set.
fn (&&Set[]) try_remove(x T) -> bool:
    #if type.runs_script(T):
        _ns := @no_suspend_scope()
    return self.map.try_remove(x)

--| The number of values.
fn (&Set[]) size() -> int:
    return self.map.size()

--| Removes every value.
fn (&&Set[]) clear():
    #if type.runs_script(T):
        _ns := @no_suspend_scope()
    self.map.clear()

--| The values, in the order of `for`.
fn (&Set[]) to_slice() -> []T:
    return self.map.keys()

--| Returns the start state of a `for` loop over the values.
fn (&Set[]) iterator() -> int:
    return self.map.iterator()

--| Returns the value at or after `idx` and moves `idx` past it. Returns `none` at the end. A `for` loop calls it.
fn (&Set[]) next(idx &int) -> ?T:
    e := self.map.next(idx) ?else return none
    return e.key

--| Whether both sets have the same values.
fn (&Set[]) `==`(o &Self) -> bool:
    return self.map == o.map

--| Returns a new set with the values of both sets. It is like Python's `|` and the `union` of Rust and JavaScript.
fn (&Set[]) union(o &Self) -> Self:
    var res Self = {}
    for self |x|:
        res.add(x)
    for o |x|:
        res.add(x)
    return res

--| A new set with the values that are in both sets.
fn (&Set[]) intersection(o &Self) -> Self:
    var res Self = {}
    -- Go through the smaller set.
    if o.size() < self.size():
        for o |x|:
            if self.contains(x):
                res.add(x)
        return res
    for self |x|:
        if o.contains(x):
            res.add(x)
    return res

--| A new set with the values of this set that are not in `o`.
fn (&Set[]) difference(o &Self) -> Self:
    var res Self = {}
    for self |x|:
        if !o.contains(x):
            res.add(x)
    return res

--| A new set with the values that are in one of the sets but not in both.
fn (&Set[]) symmetric_difference(o &Self) -> Self:
    var res Self = {}
    for self |x|:
        if !o.contains(x):
            res.add(x)
    for o |x|:
        if !self.contains(x):
            res.add(x)
    return res

--| Whether every value of this set is in `o`. An empty set is a subset of any set.
fn (&Set[]) is_subset(o &Self) -> bool:
    if self.size() > o.size():
        return false
    for self |x|:
        if !o.contains(x):
            return false
    return true

--| Whether every value of `o` is in this set.
fn (&Set[]) is_superset(o &Self) -> bool:
    return o.is_subset(self)

--| Whether no value is in both sets.
fn (&Set[]) is_disjoint(o &Self) -> bool:
    if o.size() < self.size():
        return o.is_disjoint(self)
    for self |x|:
        if o.contains(x):
            return false
    return true

--| Generic hash map implemented with open addressing and linear probing.
type HashMap[K Any, V Any, const HASH HashFn[K], const EQ EqFn[K]]:
    with NoCopy
    -- Metadata currently indicates 0 (vacant), 1 (value), 2 (tombstone)
    -- TODO: Mimic swiss tables by storing 7-bit hash and flag bit for SIMD lookup.
    -- TODO: Store all arrays in one array.
    meta  Ptr[byte]
    _keys Ptr[K]
    vals  Ptr[V]

    --| The number of key-value pairs in the map.
    len  int

    -- Number of vacant slots.
    nvac int
    cap  int

const HashMap::LoadFactor = 75

with [K Copyable, V Copyable]
fn HashMap[]::@init_record(pairs [&]Pair[K, V]) -> Self:
    new := meta.init_type(Self, {
        meta: none,
        _keys: none,
        vals: none,
        nvac: 0,
        len: 0,
        cap: 0,
    })
    for 0..pairs.length |i|:
        pair := &pairs[i]
        new.set(pair.left, pair.right)
    return move new

fn (&HashMap[]) @index(key K) -> V:
    slot := self.find_slot(key)
    if slot == -1:
        panic('The map does not have this key.')
    return self.vals[slot]

fn (scope &HashMap[]) @index_addr(key K) -> scope &V:
    #if type.runs_script(HashMap[K, bool, HASH, EQ]):
        _scan := @mark_map_scan()
    slot := self.find_slot(key)
    if slot == -1:
        panic('The map does not have this key.')
    #if type.drops_script(K):
        -- The `@deinit` of the key can change the map, so it runs before `_scan` ends.
        _key := move key
    return @scope_ptr_to_borrow('self', *self.vals[slot])

--| Returns the value of `key`. When `key` is not in the map yet, it is first mapped to `val`.
fn (scope &&HashMap[]) get_or_put(key K, val V) -> scope &&V:
    #if type.runs_script(Self):
        _ns := @no_suspend_scope()
    #if type.runs_script(Self):
        _scan := @mark_map_scan()
    slot := self.find_slot(key)
    if slot == -1:
        -- The key is missing, so `findSetSlot` returns the slot to fill. The map grows only here, as `set` does, so a
        -- key that is found never changes the order of the entries.
        if self.nvac == 0:
            self.grow()
        slot = self.findSetSlot(key)
        if slot && int.min == 0:
            -- A reused tombstone was never counted as vacant.
            if self.meta[slot] == 0:
                self.nvac -= 1
            @ptr_init(*self._keys[slot], key)
            self.meta[slot] = 1
            @ptr_init(*self.vals[slot], val)
            self.len += 1
            return @scope_ptr_to_ex_borrow('self', *self.vals[slot])
        -- `findSetSlot` found the key after all, as a `HASH` or `EQ` that is not pure can make it. The key is then
        -- present, as in `set`.
        slot = slot && int.max
    #if type.drops_script(V):
        -- The `@deinit` of `val` can change the map, so it runs here, while the marks of the map hold.
        _dropped := move val
    #if type.drops_script(K):
        _key := move key
    return @scope_ptr_to_ex_borrow('self', *self.vals[slot])

fn (&&HashMap[]) @set_index(key K, val V):
    #if type.runs_script(Self):
        _ns := @no_suspend_scope()
    self.set(key, val)

fn (&&HashMap[]) clear():
    #if type.runs_script(Self):
        _ns := @no_suspend_scope()
    for 0..self.cap |i|:
        if self.meta[i] == 1:
            #if type.managed(K):
                @destruct(K, *self._keys[i])
            #if type.managed(V):
                @destruct(V, *self.vals[i])
            self.meta[i] = 0
    self.len = 0
    self.nvac = self.cap

--| Returns whether there is a value mapped to `key`.
fn (&HashMap[]) contains(key K) -> bool:
    return self.find_slot(key) != -1

--| Returns whether both maps have the same entries. That is so when they have the same number of entries and every key
--| of this map is in `o` with a value that is equal by `==`. Keys are looked up with `EQ`, so the order of the entries
--| does not matter. `!=` is the negation of `==`.
fn (&HashMap[]) `==`(o &Self) -> bool:
    if self.len != o.len:
        return false
    for 0..self.cap |i|:
        if self.meta[i] != 1:
            continue
        slot := o.find_slot(self._keys[i])
        if slot == -1:
            return false
        if self.vals[i] != o.vals[slot]:
            return false
    return true

--| Returns the value mapped to `key`, or `none` when `key` is not in the map.
fn (&HashMap[]) get(key K) -> ?V:
    slot := self.find_slot(key)
    if slot == -1:
        return none
    return self.vals[slot]

fn (&&HashMap[]) grow():
    #if type.runs_script(Self):
        _ns := @no_suspend_scope()
    if self.cap == 0:
        self.resize(8)
    else:
        self.resize(self.cap << 1)

--| Returns the slot to store `key` in. Assumes there is at least 1 vacant slot.
--| If the entry already exists, the sign bit is set on the result.
--| If the key is missing, this returns the first tombstone slot, unlike `find_slot`.
-fn (&HashMap[]) findSetSlot(key K) -> int:
    #if type.runs_script(HashMap[K, bool, HASH, EQ]):
        _ns := @no_suspend_scope()
    mask := self.cap - 1
    hash := HASH(key)
    slot := hash && mask
    slot_info := self.meta[slot]
    if slot_info == 0:
        return slot

    first_tomb := -1
    if slot_info == 1:
        if EQ(self._keys[slot], key):
            return slot || int.min
    else:
        first_tomb = slot

    -- Perform linear probing.
    while:
        slot = (slot + 1) && mask
        slot_info = self.meta[slot]
        if slot_info == 0:
            if first_tomb != -1:
                return first_tomb
            return slot

        if slot_info == 1:
            if EQ(self._keys[slot], key):
                return slot || int.min

--| Returns the slot of `key`, or -1 if not found.
fn (&HashMap[]) find_slot(key K) -> int:
    #if type.runs_script(HashMap[K, bool, HASH, EQ]):
        _ns := @no_suspend_scope()
    if self.cap == 0:
        return -1
    mask := self.cap - 1
    hash := HASH(key)
    slot := hash && mask
    slot_info := self.meta[slot]

    if slot_info == 0:
        return -1

    if slot_info == 1:
        if EQ(self._keys[slot], key):
            return slot
            
    -- Perform linear probing.
    first := slot
    while:
        slot = (slot + 1) && mask
        if slot == first:
            return -1

        slot_info = self.meta[slot]
        if slot_info == 0:
            return -1

        if slot_info == 1:
            if EQ(self._keys[slot], key):
                return slot

--| Returns the start state for a `for` loop over the entries.
fn (&HashMap[]) iterator() -> int:
    return 0

fn (&HashMap[]) keys() -> []K:
    res := []K{}
    iter := self.iterator()
    while self.next(&iter) |e|:
        res.append(e.key)
    return res

--| Returns the values in the same order as `keys()`.
fn (&HashMap[]) values() -> []V:
    res := []V{}
    iter := self.iterator()
    while self.next(&iter) |e|:
        res.append(e.value)
    return res

fn (&HashMap[]) next(idx &int) -> ?MapEntry[K, V]:
    while idx.* != self.cap:
        if self.meta[idx.*] != 1:
            idx.* += 1
            continue

        res := MapEntry[K, V]{
            key: self._keys[idx.*],
            value: self.vals[idx.*],
        }
        idx.* += 1
        return res

    return none

--| Removes the element with the key `key` and returns whether it was in the map.
fn (&&HashMap[]) try_remove(key K) -> bool:
    #if type.runs_script(Self):
        _ns := @no_suspend_scope()
    slot := self.find_slot(key)
    if slot == -1:
        return false

    mask := self.cap - 1
    next := (slot + 1) && mask
    if self.meta[next] == 0:
        -- Adjacent slot is empty, reset to empty.
        self.meta[slot] = 0
        self.nvac += 1
    else:
        self.meta[slot] = 2

    @destruct(K, *self._keys[slot])
    @destruct(V, *self.vals[slot])

    self.len -= 1
    return true

--| Removes the element with the key `key`. Panics when the map does not have it.
fn (&&HashMap[]) remove(key K):
    #if type.runs_script(Self):
        _ns := @no_suspend_scope()
    if !self.try_remove(key):
        panic('The map does not have the key %{key}.')

--| Rehashes the entries into a table of `new_cap` slots.
fn (&&HashMap[]) resize(new_cap int):
    #if type.runs_script(Self):
        _ns := @no_suspend_scope()
    old_meta := self.meta
    old_keys := self._keys
    old_vals := self.vals
    old_cap  := self.cap

    self.meta = alloc(byte, new_cap).ptr
    self.meta[0..new_cap].set(0)
    self._keys = alloc(K, new_cap).ptr

    self.vals = alloc(V, new_cap).ptr
    self.nvac = new_cap * HashMap.LoadFactor / 100 - self.len
    self.cap = new_cap

    if old_cap == 0:
        return

    -- Keys are distinct and the new table has no tombstones, so only probe for a vacant slot.
    -- Entries are moved, so the old buffers are freed without destructing them.
    mask := new_cap - 1
    for 0..old_cap |i|:
        if old_meta[i] != 1:
            continue
        slot := HASH(old_keys[i]) && mask
        while self.meta[slot] != 0:
            slot = (slot + 1) && mask
        self.meta[slot] = 1
        #if type.managed(K):
            @memcpy(as *self._keys[slot], as *old_keys[i], type.size(K))
        #else:
            @ptr_init(*self._keys[slot], old_keys[i])
        #if type.managed(V):
            @memcpy(as *self.vals[slot], as *old_vals[i], type.size(V))
        #else:
            @ptr_init(*self.vals[slot], old_vals[i])
    free(old_meta)
    free(old_keys)
    free(old_vals)

#[inline]
fn (&&HashMap[]) set(key K, val V):
    #if type.runs_script(Self):
        _ns := @no_suspend_scope()
    if self.nvac == 0:
        self.grow()

    slot := self.findSetSlot(key)
    if slot && int.min == 0:
        -- Initialize. A reused tombstone was never counted as vacant.
        if self.meta[slot] == 0:
            self.nvac -= 1
        @ptr_init(*self._keys[slot], key)
        self.meta[slot] = 1
        @ptr_init(*self.vals[slot], val)
        self.len += 1
    else:
        -- Replace.
        self.vals[slot && int.max] = val

fn (&HashMap[]) size() -> int:
    return self.len

--| Copies the map to the heap of thread `dst`, for `spawn`. The keys and values are copied with `@send`. Keys and
--| values that cannot be sent are a compile error.
fn (&HashMap[]) @send(dst Thread) -> Self:
    @check_sendable(K)
    @check_sendable(V)
    if self.cap == 0:
        return meta.init_type(Self, {meta: none, _keys: none, vals: none, len: 0, nvac: 0, cap: 0})
    -- Keeps the same slots, including the tombstones, so that a key is found where it was.
    meta_ := @alloc_in(dst, self.cap)
    @memcpy(as meta_, as self.meta, self.cap)
    keys := as[Ptr[K]] @alloc_in(dst, type.size(K) * self.cap)
    vals := as[Ptr[V]] @alloc_in(dst, type.size(V) * self.cap)
    for 0..self.cap |i|:
        if self.meta[i] == 1:
            @ptr_init(keys + i, @send(dst, self._keys + i))
            @ptr_init(vals + i, @send(dst, self.vals + i))
    return meta.init_type(Self, {meta: meta_, _keys: keys, vals: vals, len: self.len, nvac: self.nvac, cap: self.cap})

fn (&HashMap[]) @deinit():
    if self.cap == 0:
        return

    #if type.managed(K) or type.managed(V):
        for 0..self.cap |i|:
            if self.meta[i] == 1:
                #if type.managed(K):
                    @destruct(K, *self._keys[i])
                #if type.managed(V):
                    @destruct(V, *self.vals[i])

    free(self.meta)
    free(self._keys)
    free(self.vals)

fn @memeq(a []%T, b []T) -> bool:
    a_len := a.len()
    if a_len != b.len():
        return false

    if a_len == 0 or a.ptr == b.ptr:
        return true

    -- TODO: Compare fixed array of bytes at a time if the element type does not have padding or unions.
    a_ptr := as[Ptr[byte]] a.ptr
    b_ptr := as[Ptr[byte]] b.ptr
    for 0..a_len * type.size(T) |i|:
        if a_ptr[i] != b_ptr[i]:
            return false
    return true

--| Assumes no-alias `dst` and `src` regions.
#[bind] fn @memcpy(dst Ptr[byte], src Ptr[byte], len int)

#[bind] fn @memset(dst Ptr[byte], val Ptr[byte], val_len int, n int)

#[bind] fn @memmove(dst Ptr[byte], src Ptr[byte], len int)

--| Returns a new object of `nbytes` bytes whose first word is `len`. That word is the length of a `RawBuffer` or
--| `StrBuffer`.
#[bind] fn @new_buffer_undef(type_id int, nbytes int, len int) -> Ptr[void]

#[bind='@new_buffer_undef2']
fn @new_buffer_undef(thread Thread, type_id int, nbytes int, len int) -> Ptr[void]

fn @init_astr_undef(len int) -> str:
    -- The allocation sets `length`, as in `RawBuffer.@init`.
    buf := as[^StrBuffer] @new_buffer_undef(type.id(StrBuffer), 8 + len, len)
    return {
        buf: buf,
        ptr: as *buf.inner.data,
        header: len || (1 << 63),
    }

fn @init_astr_undef(thread Thread, len int) -> str:
    -- The allocation sets `length`, as in `RawBuffer.@init`.
    buf := as[Ptr[StrBuffer]] @new_buffer_undef(thread, type.id(StrBuffer), 8 + len, len)
    var ptr Ptr[byte] = as *buf.inner.data
    return {
        buf: as buf,
        ptr: ptr,
        header: len || (1 << 63),
    }

fn @init_ustr_undef(len int) -> str:
    -- The allocation sets `length`, as in `RawBuffer.@init`.
    buf := as[^StrBuffer] @new_buffer_undef(type.id(StrBuffer), 8 + len, len)
    return {
        buf: buf,
        ptr: as *buf.inner.data,
        header: len,
    }

fn @init_ustr_undef(thread Thread, len int) -> str:
    -- A `Ptr`, as in `@init_astr_undef`: a `^` here would retain and release the buffer on this thread, whose heap
    -- does not have it.
    -- The allocation sets `length`, as in `RawBuffer.@init`.
    buf := as[Ptr[StrBuffer]] @new_buffer_undef(thread, type.id(StrBuffer), 8 + len, len)
    var ptr Ptr[byte] = as *buf.inner.data
    return {
        buf: as buf,
        ptr: ptr,
        header: len,
    }

#[bind] fn @releaseOnly(obj Ptr[void]) -> bool

#[bind] fn @retain(obj Ptr[void])

--| Returns the current reference count of an object.
#[bind] fn @refCount(obj Ptr[void]) -> int

#[bind] fn @isUniqueRef(ptr Ptr[void]) -> bool

--| Inserts a nop IR with a label.
#[bind] fn @nop(label EvalStr)

#[bind] fn @breakpoint()

type DeinitFn = fn(Ptr[void]) -> void

-- `@sendObject[T]`: `mode` 0 sends the box `src` to the thread `dst` into `out`, 1 counts its payload for
-- `@send_verify`.
type SendObjFn = fn(int, Ptr[void], Ptr[Ptr[void]], Ptr[Ptr[void]]) -> void

type ClosureData:
    padding     int
    numCaptured int
    captured    void

--| Ends a local without calling the `@deinit` of its type. Its members are destructed.
#[bind] fn @consume(a Code)

--| Compares like a primitive.
#[bind] fn @cmp(a Code, b Code) -> bool

fn @memByteEqs(a PtrSpan[byte], b PtrSpan[byte]) -> bool:
    if a.length != b.length: return false
    if a.length == 0 or a.ptr == b.ptr: return true
    for 0..a.len() |i|:
        if a[i] != b[i]:
            return false
    return true

fn @memEqs(a PtrSpan[%T], b PtrSpan[T]) -> bool:
    a_bytes := PtrSpan{
        ptr: a.ptr,
        len: a.length * type.size(T),
    }
    b_bytes := PtrSpan{
        ptr: b.ptr,
        len: b.length * type.size(T),
    }
    return @memByteEqs(a_bytes, b_bytes)

--| Returns whether two values are equal. The comparison operator calls this for non-primitive types.
--| Comparing references returns true if they refer to the same instance.
fn @eq(a &%T, b &T) -> bool:
    #switch type.info(T):
        #case .struct |struct_t|:
            #if meta.has_decl(T, '=='):
                -- The type declares its own `==`, as `Slice` and `Array` do. A field of such a type is compared by it
                -- too.
                return a.* == b.*
            #if T == str:
                -- TODO: Consider moving this overloaded operator for `str`.
                return @memByteEqs(a.ptr[0..a.len()], b.ptr[0..b.len()])
            #for 0..struct_t.fields.len() |i|:
                #field := struct_t.fields[i]
                if !@eq(&meta.access(a, field.name), &meta.access(b, field.name)):
                    return false
            return true
            -- #else:
            --     meta.error('Unsupported: ' + type.name(T))

        #case .option |option_t|:
            a_none := meta.is_none(a)
            b_none := meta.is_none(b)
            if a_none and b_none:
                return true
            if a_none or b_none:
                return false
            return meta.access_option_payload(a.*) == meta.access_option_payload(b.*)

        #case .result |result_t|:
            a_err := meta.is_result_error(a)
            b_err := meta.is_result_error(b)
            if a_err and b_err:
                return meta.access_result_error(a.*) == meta.access_result_error(b.*)
            if a_err or b_err:
                return false
            return meta.access_result_payload(a.*) == meta.access_result_payload(b.*)

        #case .choice |choice_t|:
            tag := meta.choice_tag(a.*)
            if tag != meta.choice_tag(b.*):
                return false
            switch tag:
                #for meta.enum_values(T.Tag) |Tag|:
                    case Tag:
                        #if meta.CasePayload[T, Tag] == void:
                            return true
                        #else:
                            return meta.access_choice_case(a.*, Tag) == meta.access_choice_case(b.*, Tag)

        #case .int:
            return a.* == b.*

        #case .bool:
            return a.* == b.*

        #case .enum:
            return a.* == b.*

        #case .error:
            return a.* == b.*

        #case .raw:
            return a.* == b.*

        #case .float:
            return a.* == b.*

        #case .ptr:
            return a.* == b.*

        #case .vector:
            return a.* == b.*

        #else:
            meta.error('`' + type.name(T) + '` has no `==` operator.')

--| Marked unsafe to allow copying borrow containers.
#[bind, unsafe]
fn @copyStruct(%T type, src_ptr Code) -> T

--| Casts without compatibility checking.
#[bind, unsafe] fn @unsafeCast(%T type, src Code) -> T

#[bind, unsafe]
fn @scope_ptr_to_borrow(scope_param EvalStr, ptr Ptr[%T]) -> &T

#[bind, unsafe]
fn @scope_ptr_to_ex_borrow(scope_param EvalStr, ptr Ptr[%T]) -> &&T

#[bind] fn @bitCast(%T type, x %S) -> T

type TraitStruct:
    -- This particular field placement works well with the bc call convention.
    vtable r64  -- Ptr[void]
    impl   r64  -- Ptr[void]

--| Copies a value to the heap of thread `dst` (see `@sendable`). Runs on the thread that allocates.
fn @send(dst Thread, src Ptr[%T]) -> T:
    @nop('@send: ' + type.name(T))

    #switch type.info(T):
        #case .struct |struct_t|:
            #if meta.has_decl(T, '@send'):
                return src.@send(dst)
            #else type.managed(T):
                -- A record (see `@send_visit_fields`): each field is sent. The check is needed here because a user's
                -- `@send` can send a field of another type, which the check of `spawn` has not seen.
                @check_sendable(T)
                var res T = undef
                #for 0..struct_t.fields.len() |i|:
                    #field := struct_t.fields[i]
                    @ptr_init(*meta.access(res, field.name), @send(dst, *meta.access(src, field.name)))
                return move res
            #else:
                return @send_bytes(T, src)
        #case .option |option_t|:
            #if type.managed(T):
                if meta.is_none(src):
                    return none
                else:
                    payload := *meta.access_option_payload(src.*)
                    return @send(dst, payload)
            #else:
                return @send_bytes(T, src)
        #case .result |result_t|:
            #if type.managed(T):
                if meta.is_result_error(src):
                    return meta.access_result_error(src.*)
                else:
                    payload := *meta.access_result_payload(src.*)
                    return @send(dst, payload)
            #else:
                return @send_bytes(T, src)
        #case .ref |ref_t|:
            return @send_box(ref_t.child, dst, src)
        #case .ref_trait:
            return @unsafeCast(T, @send_dyn(dst, as src))
        #case .func |func_t|:
            #if func_t.kind == .union:
                return @unsafeCast(T, as[int] @send_func(dst, (as[Ptr[Ptr[void]]] src).*, type.id(T)))
            #else:
                return @send_bytes(T, src)
        #case .vector |vector_t|:
            #if type.managed(T):
                -- Each element is sent (see `@send_visit`). Checked here for the same reason as a record.
                @check_sendable(T)
                res := as[T] undef
                src_elems := as[Ptr[vector_t.elem]] src
                dst_elems := as[Ptr[vector_t.elem]] *res
                for 0..#{vector_t.len} |i|:
                    @ptr_init(dst_elems + i, @send(dst, src_elems + i))
                return move res
            #else:
                return @send_bytes(T, src)
        #case .partial_vector |vector_t|:
            #if type.managed(T):
                @check_sendable(T)
                -- The length grows with each element, as in `@copy`.
                res := as[T] undef
                res.set_length(0)
                var src_elems Ptr[vector_t.elem] = as (@unsafeCast(int, src) + 8)
                var dst_elems Ptr[vector_t.elem] = as (@unsafeCast(int, *res) + 8)
                for 0..src.len() |i|:
                    @ptr_init(dst_elems + i, @send(dst, src_elems + i))
                    res.set_length(i + 1)
                return move res
            #else:
                return @send_bytes(T, src)
        #case .choice:
            #if meta.has_decl(T, '@send'):
                return src.@send(dst)
            #else type.managed(T):
                -- Sent case by case (see `@send_visit_cases`). Checked here for the same reason as a record.
                @check_sendable(T)
                switch meta.choice_tag(src.*):
                    #for meta.enum_values(T.Tag) |Tag|:
                        case Tag:
                            payload := *meta.access_choice_case(src.*, Tag)
                            return meta.init_choice(T, Tag, @send(dst, payload))
            #else:
                return @send_bytes(T, src)
        #else:
            return @send_bytes(T, src)

-- The type of the field `name` of the struct `T`.
#[consteval]
-fn field_type(T type, name str) -> type:
    #switch type.info(T):
        #case .struct |struct_t|:
            #for 0..struct_t.fields.len() |i|:
                #field := struct_t.fields[i]
                #if field.name == name:
                    return field.type
    meta.error('Expected a field `' + name + '` in ' + type.name(T))

-- The element type of a container whose field `name` is a `Ptr[E]`, such as the `ptr` of `Slice[E]`.
#[consteval]
-fn ptr_field_elem(T type, name str) -> type:
    #switch type.info(field_type(T, name)):
        #case .ptr |p|:
            return p.child
    meta.error('Expected a pointer field `' + name + '` in ' + type.name(T))

-- A value without references is sent as its bytes.
fn @send_bytes(%T type, src Ptr[T]) -> T:
    #if !type.managed(T) and type.is_copyable(T):
        return src.*
    #else:
        meta.error('Expected sendable: ' + type.name(T))

--| Returns whether `@send` can copy a value of `T` to another thread. These types can be sent:
--| - a value without references
--| - a struct with a `@send` method
--| - a slice, an `Array`, a `Heap`, a `Map`, a vector `[N]T` or a partial vector `[..N]T` of values that can be sent
--| - a struct whose fields can all be sent, when it is not declared `NoCopy` and has no `@deinit`
--| - a choice with a `@send` method, or whose case payloads can all be sent under the rules of such a struct
--| - an option or a result whose payload can be sent
--| - a box `^T` whose payload can be sent, which arrives as a new object
--| - a trait object `^Dyn[T]` and a closure `Func[...]`, whose contents are checked only when they are sent: one that
--|   holds a value that cannot be sent panics at `spawn`, or at `await` for a result
--| Borrows (`&T`, `[&]T`), `^void`, a `RefChild` and a function that can hold a borrow (`OpaqueFunc`) cannot be sent.
#[consteval]
fn @sendable(T type) -> bool:
    return @send_visit(T, void) != SendFail

-- The records and choices that `@send_visit` has seen, the latest first: `SendSeen[R, Rest]`, and `void` for none. It
-- is a chain of types because a compile-time value cannot be a list of types.
-type SendSeen[R Any, Rest Any]:
    r    Ptr[R]
    rest Ptr[Rest]

-- What `@send_visit` returns when a type cannot be sent.
-type SendFail:
    unused int

-- The entry of `SendSeen` that `@send_visit` adds for a type with a `@send` of the program (`@send_user`).
-type SendUser:
    unused int

-- Adds `SendUser` to the types that `@send_visit` has seen.
#[consteval]
-fn send_note_user(seen type) -> type:
    #if seen == SendFail:
        return SendFail
    #if @send_seen(SendUser, seen):
        return seen
    return SendSeen[SendUser, seen]

-- Whether sending a `T` can run a `@send` of the program, which can keep a copy or mix in a value of this thread.
-- The `@send` of core does neither, so a transfer without one is not checked (`@send_verify`).
#[consteval]
fn @send_user(T type) -> bool:
    #seen := @send_visit(T, void)
    #if seen == SendFail:
        return false
    return @send_seen(SendUser, seen)

-- The type that the field `i` of a `SendSeen` points to: 0 is the record or choice, 1 the rest. One call deep, to keep
-- `@send_seen` shallow.
#[consteval]
-fn send_seen_part(S type, i int) -> type:
    #switch type.info(S):
        #case .struct |struct_t|:
            #switch type.info(struct_t.fields[i].type):
                #case .ptr |p|:
                    return p.child
    meta.error('Expected a `SendSeen`: ' + type.name(S))

-- Returns whether the record or choice `T` is in `S`. Inline evaluation has no `while`, so it recurses, and it looks
-- at eight places a call: each nested compile-time call takes a share of the compiler's stack.
#[consteval]
fn @send_seen(T type, S type) -> bool:
    #if S == void:
        return false
    #if send_seen_part(S, 0) == T:
        return true
    #s2 := send_seen_part(S, 1)
    #if s2 == void:
        return false
    #if send_seen_part(s2, 0) == T:
        return true
    #s3 := send_seen_part(s2, 1)
    #if s3 == void:
        return false
    #if send_seen_part(s3, 0) == T:
        return true
    #s4 := send_seen_part(s3, 1)
    #if s4 == void:
        return false
    #if send_seen_part(s4, 0) == T:
        return true
    #s5 := send_seen_part(s4, 1)
    #if s5 == void:
        return false
    #if send_seen_part(s5, 0) == T:
        return true
    #s6 := send_seen_part(s5, 1)
    #if s6 == void:
        return false
    #if send_seen_part(s6, 0) == T:
        return true
    #s7 := send_seen_part(s6, 1)
    #if s7 == void:
        return false
    #if send_seen_part(s7, 0) == T:
        return true
    #s8 := send_seen_part(s7, 1)
    #if s8 == void:
        return false
    #if send_seen_part(s8, 0) == T:
        return true
    return @send_seen(T, send_seen_part(s8, 1))

-- Checks that `T` can be sent, as a walk over the types that it holds. `seen` is the records and choices seen so far.
-- Returns them with those that `T` adds, or `SendFail`. Each record or choice is checked once: one that is seen again,
-- such as a type that holds itself through a list (`Tree{kids Array[Tree]}`) or a ring of types that hold each other
-- (the nodes of a syntax tree), is taken as sendable there. Its own check, which began further up, looks at the rest of
-- its fields, and a failure anywhere fails the whole walk.
#[consteval]
fn @send_visit(T type, seen type) -> type:
    #switch type.info(T):
        #case .struct:
            #if type.is_instance_of(T, Slice):
                return @send_visit(ptr_field_elem(T, 'ptr'), seen)
            -- Its pointer points into the object of its box, which a copy of the box would leave behind.
            #if type.is_instance_of(T, RefChild):
                return SendFail
            -- The containers of core send their elements in their `@send`, so the elements decide.
            #if type.is_instance_of(T, Array):
                return @send_visit(ptr_field_elem(T, 'buf'), seen)
            #if type.is_instance_of(T, Heap):
                return @send_visit(field_type(T, 'items'), seen)
            #if type.is_instance_of(T, Map):
                return @send_visit(field_type(T, 'base'), seen)
            #if type.is_instance_of(T, HashMap):
                return @send_visit(ptr_field_elem(T, 'vals'), @send_visit(ptr_field_elem(T, '_keys'), seen))
            #if T == str:
                return seen
            #if meta.has_decl(T, '@send'):
                return send_note_user(seen)
            #if type.managed(T):
                return @send_visit_fields(T, seen)
        #case .option |option_t|:
            #if type.managed(T):
                return @send_visit(option_t.child, seen)
        #case .result |result_t|:
            #if type.managed(T):
                return @send_visit(result_t.child, seen)
        #case .ref |ref_t|:
            -- An object whose size differs from value to value cannot be made from its type, and `^void` is the handle of
            -- an object whose type is not known here (`Table`).
            -- A box of a function value is marked with its own type (`@boxMarkedByRef`), which `@send_box` does not
            -- make (`project_closure_send.md`).
            #if @boxMarkedByRef(ref_t.child):
                return SendFail
            #if ref_t.child == void or meta.has_decl(ref_t.child, '@size'):
                return SendFail
            return @send_visit(ref_t.child, seen)
        #case .ref_trait:
            -- The type of the object is known only at runtime (`@sendObject`), and it can have a `@send` of the
            -- program, so the transfer is checked (`@send_verify`).
            return send_note_user(seen)
        -- A vector holds its elements in place, and `@send` sends each of them, so the element decides.
        #case .vector |vector_t|:
            #if type.managed(T):
                return @send_visit(vector_t.elem, seen)
        #case .partial_vector |vector_t|:
            #if type.managed(T):
                return @send_visit(vector_t.elem, seen)
        #case .func |func_t|:
            -- What a closure captured is known only at runtime, as for a trait object. A function that can hold a
            -- borrow (`OpaqueFunc`) cannot be sent.
            #if func_t.kind == .union:
                return send_note_user(seen)
        #case .choice:
            #if meta.has_decl(T, '@send'):
                return send_note_user(seen)
            #if type.managed(T):
                return @send_visit_cases(T, seen)
            -- A choice of values with `@deinit` owns a resource too, as a record with `@deinit` does.
            #if meta.has_decl(T, '@deinit'):
                return SendFail
    #if seen == SendFail:
        return SendFail
    #if !type.managed(T) and type.is_copyable(T):
        return seen
    return SendFail

-- Counts the references in a value that a transfer of arguments sends, for `@send_verify_end`: each heap object goes to
-- `@send_mark`, and the payload of a copy is counted once. A byte buffer goes to `@send_mark_buf`. It follows the layout
-- that `@send` makes (`docs/decisions/project_send_verify.md`).
-fn @send_verify(p Ptr[%T]):
    #if type.managed(T):
        @send_verify_managed(p)

-fn @send_verify_managed(p Ptr[%T]):
    #switch type.info(T):
        #case .struct |struct_t|:
            #if T == str:
                _ = @send_verify_obj(as[Ptr[Ptr[void]]] *meta.access(p, 'buf'))
            #else type.is_instance_of(T, Slice):
                -- The whole buffer, not only the view: a sub-slice of a copy keeps the other elements alive.
                if @send_verify_obj(as[Ptr[Ptr[void]]] *meta.access(p, 'buf')):
                    #E := ptr_field_elem(T, 'ptr')
                    raw := as[Ptr[RawBuffer[byte]]] (as[Ptr[Ptr[void]]] *meta.access(p, 'buf')).*
                    elems := slice_buffer_elems(E, raw)
                    for 0..slice_buffer_count(raw).* |i|:
                        @send_verify(elems + i)
            #else type.is_instance_of(T, Array):
                -- An empty list can still have a buffer.
                buf := (*meta.access(p, 'buf')).*
                if buf != none:
                    @send_mark_buf(as buf)
                for 0..(*meta.access(p, 'length')).* |i|:
                    @send_verify(buf + i)
            #else type.is_instance_of(T, Heap):
                @send_verify(*meta.access(p, 'items'))
            #else type.is_instance_of(T, Map):
                @send_verify(*meta.access(p, 'base'))
            #else type.is_instance_of(T, HashMap):
                cap := (*meta.access(p, 'cap')).*
                if cap > 0:
                    slots := (*meta.access(p, 'meta')).*
                    keys := (*meta.access(p, '_keys')).*
                    vals := (*meta.access(p, 'vals')).*
                    @send_mark_buf(as slots)
                    @send_mark_buf(as keys)
                    @send_mark_buf(as vals)
                    for 0..cap |i|:
                        if slots[i] == 1:
                            @send_verify(keys + i)
                            @send_verify(vals + i)
            #else:
                #for 0..struct_t.fields.len() |i|:
                    #field := struct_t.fields[i]
                    @send_verify(*meta.access(p, field.name))
        #case .option:
            if !meta.is_none(p):
                @send_verify(*meta.access_option_payload(p.*))
        #case .result:
            if !meta.is_result_error(p):
                @send_verify(*meta.access_result_payload(p.*))
        #case .ref |ref_t|:
            obj := (as[Ptr[Ptr[void]]] p).*
            if @send_mark(obj):
                @send_verify(as[Ptr[ref_t.child]] obj)
        #case .func:
            obj := (as[Ptr[Ptr[void]]] p).*
            if @send_mark(obj):
                @send_verify_func(obj)
        #case .ref_trait:
            impl_p := as[Ptr[Ptr[void]]] *meta.access(as[Ptr[TraitStruct]] p, 'impl')
            if @send_mark(impl_p.*):
                send_obj := @getSendObject(impl_p.*)
                send_obj(1, none, impl_p, impl_p)
        #case .choice:
            switch meta.choice_tag(p.*):
                #for meta.enum_values(T.Tag) |Tag|:
                    case Tag:
                        @send_verify(*meta.access_choice_case(p.*, Tag))
        #case .vector |vector_t|:
            elems := as[Ptr[vector_t.elem]] p
            for 0..#{vector_t.len} |i|:
                @send_verify(elems + i)
        #case .partial_vector |vector_t|:
            elems := as[Ptr[vector_t.elem]] (@unsafeCast(int, p) + 8)
            for 0..p.len() |i|:
                @send_verify(elems + i)
        #else:
            -- A closure in a value of a `@send` of the program: no copy of it exists.
            _ = @send_verify_obj(as[Ptr[Ptr[void]]] p)

-- Counts the object that `pp` points to, when there is one.
-fn @send_verify_obj(pp Ptr[Ptr[void]]) -> bool:
    obj := pp.*
    if obj == none:
        return false
    return @send_mark(obj)

-- Sends a box `^C`: a new object in the heap of `dst`, filled with the `@send` of the payload. A box that the same
-- transfer sent before gets its first copy, so two references to one object still share one object there, and a ring
-- of boxes ends (`docs/decisions/project_box_send.md`).
-fn @send_box(%C type, dst Thread, src Ptr[^C]) -> ^C:
    -- Read without a retain: the object can be in the heap of a finished thread.
    obj := (as[Ptr[Ptr[void]]] src).*
    tid := type.id(C)
    found := @send_memo_get(obj, tid)
    if found != none:
        @retain_in(dst, found)
        return as[^C] found
    copy := @new_box_in(dst, tid, type.size(C))
    -- Recorded before the payload is sent, so a ring that comes back to this box finds the copy.
    @send_memo_put(obj, copy, tid)
    @ptr_init(as[Ptr[C]] copy, @send(dst, as[Ptr[C]] obj))
    return as[^C] copy

-- Holds a transfer of `spawn` open while it lives (`@send_enter`). A panic does not run `@deinit`, so the VM closes
-- what a panic left open (`VM.prepEval`, `Thread.deinit`).
-type SendScope_:
    with NoCopy
    pad int

fn (&SendScope_) @deinit():
    @send_exit()

-fn @send_scope(dst Thread) -> SendScope_:
    @send_enter(dst)
    return {pad: 0}

-- A struct of references that has no `@send` is sent field by field when it is a plain record. A plain record is not
-- declared `NoCopy` (such a type owns a resource), has no `@deinit`, and has only fields that can be sent. A record
-- that is `NoCopy` only through a field, such as a `Map`, is sent when that field has a `@send`.
#[consteval]
fn @send_visit_fields(T type, seen type) -> type:
    #if seen == SendFail:
        return SendFail
    #if @send_seen(T, seen):
        return seen
    #if type.implements(T, NoCopy) or meta.has_decl(T, '@deinit'):
        return SendFail
    var res type = SendSeen[T, seen]
    #switch type.info(T):
        #case .struct |struct_t|:
            #for 0..struct_t.fields.len() |i|:
                #field := struct_t.fields[i]
                res = @send_visit(field.type, res)
                if res == SendFail:
                    return SendFail
    return res

-- A choice of references that has no `@send` is sent case by case, under the rules of a plain record: it is not
-- declared `NoCopy`, has no `@deinit`, and the payload of each case can be sent.
#[consteval]
fn @send_visit_cases(T type, seen type) -> type:
    #if seen == SendFail:
        return SendFail
    #if @send_seen(T, seen):
        return seen
    #if type.implements(T, NoCopy) or meta.has_decl(T, '@deinit'):
        return SendFail
    var res type = SendSeen[T, seen]
    #switch type.info(T):
        #case .choice |choice_t|:
            #for 0..choice_t.cases.len() |i|:
                res = @send_visit(choice_t.cases[i].type, res)
                if res == SendFail:
                    return SendFail
    return res

--| Generic copy for any type.
--| Marked unsafe to allow copying borrow containers.
#[unsafe]
fn @copy(src Ptr[%T]) -> T:
    @nop('@copy: ' + type.name(T))
    #switch type.info(T):
        #case .struct |struct_t|:
            #if meta.has_decl(T, '@copy'):
                return src.@copy()
            -- TODO: @copyStruct should be implemented as:
            -- #for fields -> i, field:
            --     -- Tracked so that any panic can destruct critical values.
            --     (field.name) := meta.access(val, field.name)
            -- new T = undefined
            -- #for fields -> i, field:
            --     self.setInit(meta.access(new, field.name), move self.ident(field.name))
            -- return move new
            #else:
                return @copyStruct(T, src)

        #case .cstruct |cstruct_t|:
            return @copyStruct(T, src)

        #case .vector |vector_t|:
            -- TODO: Vector.@copy should be implemented as:
            -- -- PartialVector so that a critical destruction knows which elements are initialized.
            -- new PartialVector[vector_t.n, T] = undefined
            -- for 0..vector_t.n -> i:
            --     new[i] = src[i]
            --     new.len = i + 1
            -- return move new.arr

            -- A vector of no elements has no bits to cast (`[0]str`).
            #if vector_t.len == 0:
                return as[T] undef
            #else:
                -- Cast to Vector in case it's a distinct type.
                res := @unsafeCast(Ptr[[vector_t.len]vector_t.elem], src).@copy()
                return @bitCast(T, move res)

        #case .partial_vector |vector_t|:
            -- The length grows with each element, so an unwind (a canceled fiber) destructs only the copied ones.
            new := as[T] undef
            new.set_length(0)
            var src_elems Ptr[vector_t.elem] = as (@unsafeCast(int, src) + 8)
            var dst_elems Ptr[vector_t.elem] = as (@unsafeCast(int, *new) + 8)
            for 0..src.len() |i|:
                @ptr_init(dst_elems + i, @copy(src_elems + i))
                new.set_length(i + 1)
            return move new

        #case .option |option_t|:
            if meta.is_none(src):
                return none
            else:
                payload := *meta.access_option_payload(src.*)
                return payload.*

        #case .result |result_t|:
            if meta.is_result_error(src):
                return meta.access_result_error(src.*)
            else:
                payload := *meta.access_result_payload(src.*)
                return payload.*

        #case .choice |choice_t|:
            -- A `@copy` of the program, as for a struct (N-264).
            #if meta.has_decl(T, '@copy'):
                return src.@copy()
            #else:
                switch meta.choice_tag(src.*):
                    #for meta.enum_values(T.Tag) |Tag|:
                        case Tag:
                            payload := *meta.access_choice_case(src.*, Tag)
                            return meta.init_choice(T, Tag, payload.*)

        #case .ref_trait:
            -- The copy shares the impl object, so it needs its own reference.
            trait_s := (as[Ptr[TraitStruct]] src).*
            @retain(as trait_s.impl)
            return @unsafeCast(T, trait_s)

        #case .borrow_trait:
            trait_s := as[Ptr[TraitStruct]] src
            return @unsafeCast(T, @copyStruct(TraitStruct, trait_s))

        #case .ref |ref_t|:
            return src.*

        #case .bool:
            return src.*

        #case .float:
            return src.*

        #case .int:
            return src.*

        #case .ptr:
            return src.*

        #case .void:
            return _

        #case .func |func_t|:
            #switch func_t.kind:
                #case .ptr:
                    return src.*
                #case .union:
                    return src.*
                #else:
                    panic('Unsupported')

        #else:
            panic('Unsupported: ' + type.name(T))

fn @enumToInt(val %T) -> int:
    return as val

fn @intToEnum(%T type, val int) -> T:
    return @intToEnumResult(T, val) !else:
        panic('Cannot convert `%{val}` to the enum `%{type.name(T)}`.')

fn @intToEnumResult(%T type, val int) -> EnumValueError!T:
    switch val:
        #for meta.enum_int_values(T) |TagValue|:
            case TagValue:
                return @unsafeCast(T, val)
        else:
            return error.InvalidArgument

--| Returns the function that releases and destroys `obj`, by its runtime type.
--| Panics if the type has none.
#[bind] fn @getDeinitObject(obj Ptr[void]) -> ?DeinitFn

--| Returns `@sendObject` for the type of the object.
#[bind] fn @getSendObject(obj Ptr[void]) -> SendObjFn

-- A new function object in the heap of `dst` like `src` (`@send_func`).
#[bind] fn @new_func_in(dst Thread, src Ptr[void], slots Ptr[int]) -> Ptr[void]

-- Sends a trait object: its box by the `@sendObject` of its type, and its vtable as it is, since it is the same on every
-- thread of the VM. A program that reaches this gets an `@sendObject` for each type behind a trait object.
-fn @send_dyn(dst Thread, src Ptr[TraitStruct]) -> TraitStruct:
    var res TraitStruct = undef
    @ptr_init(*meta.access(res, 'vtable'), src.vtable)
    impl_p := as[Ptr[Ptr[void]]] *meta.access(src, 'impl')
    send_obj := @getSendObject(impl_p.*)
    send_obj(0, @unsafeCast(Ptr[void], dst), impl_p, as[Ptr[Ptr[void]]] *meta.access(res, 'impl'))
    return res

-- Whether `T` is a `Func[...]`, a function value that is a heap object.
#[consteval]
-fn is_func_union(T type) -> bool:
    #switch type.info(T):
        #case .func |func_t|:
            return func_t.kind == .union
    return false

-- Sends a function object `Func[...]` (`docs/decisions/project_closure_send.md`): a new object that runs the same code,
-- and for a closure the copies of what it captured, each sent by the `@sendObject` of the type of its object. Within a
-- transfer, one object arrives as one object. A program that reaches this gets an `@sendObject` for each type that a
-- closure captures.
-fn @send_func(dst Thread, src Ptr[void], tid int) -> Ptr[void]:
    -- Read without a retain: the object can be in the heap of a finished thread.
    found := @send_memo_get(src, tid)
    if found != none:
        @retain_in(dst, found)
        return found
    var copy Ptr[void] = none
    if meta.get_closure_data(src) |data|:
        -- Each captured value is sent first, so a panic leaves no closure with a slot that is not set.
        -- The slots are values of 8 bytes, also where a pointer has 4 (wasm32).
        captured := as[Ptr[int]] *data.captured
        var slots Array[int] = Array[int](data.numCaptured, 0)
        for 0..data.numCaptured |i|:
            slot := as[Ptr[Ptr[void]]] (captured + i)
            send_obj := @getSendObject(slot.*)
            send_obj(0, @unsafeCast(Ptr[void], dst), slot, as[Ptr[Ptr[void]]] (slots.buf + i))
        copy = @new_func_in(dst, src, slots.buf)
    else:
        copy = @new_func_in(dst, src, none)
    @send_memo_put(src, copy, tid)
    return copy

-- Counts the captured values of a function object for `@send_verify_end`, as `@send_func` sent them.
-fn @send_verify_func(obj Ptr[void]):
    if meta.get_closure_data(obj) |data|:
        captured := as[Ptr[int]] *data.captured
        for 0..data.numCaptured |i|:
            slot := as[Ptr[Ptr[void]]] (captured + i)
            if @send_mark(slot.*):
                send_obj := @getSendObject(slot.*)
                send_obj(1, none, slot, slot)

-- Sends a box of `T` that a trait object `^Dyn[...]` holds, found by the type of the object (`@send`, `@send_verify`,
-- `docs/decisions/project_dyn_send.md`). The type is known only at runtime, so one that cannot be sent panics here.
fn @sendObject[T Any](mode int, dst Ptr[void], src Ptr[Ptr[void]], out Ptr[Ptr[void]]):
    #if is_func_union(T):
        -- A captured function value: the object is the value.
        if mode == 1:
            @send_verify_func(src.*)
        else:
            out.* = @send_func(@unsafeCast(Thread, dst), src.*, type.id(T))
    #else !@sendable(^T):
        panic('Expected sendable: `' + type.name(T) + '`. A trait object `^Dyn[...]` or a closure holds it, so ' +
            '`spawn` finds out only at runtime that it cannot send it.')
    #else:
        if mode == 1:
            @send_verify(as[Ptr[T]] src.*)
        else:
            @ptr_init(as[Ptr[^T]] out, @send_box(T, @unsafeCast(Thread, dst), as[Ptr[^T]] src))

--| Returns `@destruct` for the given type.
#[bind] fn @getTypeDtor(type_id int) -> ?DeinitFn

-- Frees the object given its byte size.
#[bind] fn @freeObject(ref Ptr[void], size int)

-- Frees the object if it is a pinned closure and returns whether it was.
#[bind] fn @freePinnedClosure(obj Ptr[void]) -> bool

-- Exposed for VM. Assumes `obj` has rc=0.
fn @deinitObject[T Any](obj Ptr[void]):
    @nop('destruct object: ' + type.name(T))

    #switch type.info(T):
        #case .type:
            @freeObject(obj, 8)
        #case .func |func_t|:
            #switch func_t.kind:
                #case .ptr:
                    @freeObject(obj, 8)
                #case .union:
                    -- A pinned closure does not own its captured values.
                    if !@freePinnedClosure(obj):
                        if meta.get_closure_data(obj) |data|:
                            captured := as[Ptr[r64]] *data.captured
                            for 0..data.numCaptured |i|:
                                captured_ptr := (as[Ptr[Ptr[void]]] *captured[i]).*
                                if @releaseOnly(captured_ptr):
                                    if @getDeinitObject(captured_ptr) |deinit|:
                                        deinit(captured_ptr)
                            @freeObject(obj, 24 + data.numCaptured * 8)
                        else:
                            @freeObject(obj, 24)
                #case .stack_union:
                    @freeObject(obj, @unsafeCast(Ptr[T], obj).@size())
                #else:
                    panic('Unsupported')
        #case .ref |ref_t|:
            #if @boxMarkedByRef(ref_t.child):
                -- A box of a `Func` (marked with `^Func`) holds the `Func` value, and one of a `^Func` (marked with
                -- `^^Func`) holds the `^Func`.
                @destruct(ref_t.child, as obj)
                @freeObject(obj, as type.size(ref_t.child))
            #else:
                @destruct(T, as obj)
                @freeObject(obj, as type.size(T))
        #else:
            @destruct(T, as obj)
            #if meta.has_decl(T, '@size'):
                @freeObject(obj, @unsafeCast(Ptr[T], obj).@size())
            #else:
                @freeObject(obj, as type.size(T))

--| Returns whether a box `^T` is marked with the type `^T` rather than `T`. That is so when `T` is a `Func`, because
--| `Func` is the mark of the function object itself, and when `T` is a reference to such a type. Same as
--| `types.boxMarkedByRef`.
fn @boxMarkedByRef(T type) -> bool:
    #switch type.info(T):
        #case .func |func_t|:
            return func_t.kind == .union
        #case .ref |ref_t|:
            return @boxMarkedByRef(ref_t.child)
        #else:
            return false

--| Exposed for VM.
fn @destructBox(ptr Ptr[void]):
    if @getDeinitObject(ptr) |deinit|:
        deinit(ptr)

--| Partial destructor.
fn @partial_destruct(%T type, %Layout PartialStructLayout, val Ptr[T]):
    @nop('partial destruct: ' + type.name(T))

    #if meta.has_decl(T, '@deinit'):
        meta.error('Cannot invoke partial destructor with custom `' + type.name(T) + '.@deinit`')

    #switch type.info(T):
        #case .struct |struct_t|:
            #for 0..struct_t.fields.len() |i|:
                #field := struct_t.fields[i]
                #switch type.info(field.type):
                    #case .struct:
                        #if meta.has_decl(field.type, '@deinit'):
                            -- A struct with `@deinit` is moved and destructed as a whole (one field state).
                            #if Layout.is_field_active(field.state_offset):
                                @destruct(field.type, *meta.access(val, field.name))
                        #else:
                            #if Layout.field_layout(field.state_offset, type.struct_state_len(field.type)) |layout|:
                                -- Some members of the field were moved out. Destruct the rest.
                                @partial_destruct(field.type, layout, *meta.access(val, field.name))
                            #else:
                                -- Regular active field.
                                @destruct(field.type, *meta.access(val, field.name))
                    #else:
                        #if Layout.is_field_active(field.state_offset):
                            -- Regular active field.
                            @destruct(field.type, *meta.access(val, field.name))

        #else:
            panic('Unsupported partial destructor for type: ' + type.name(T))

--| Generic destructor for any type.
fn @destruct(%T type, val Ptr[T]):
    @nop('destruct: ' + type.name(T))

    -- @deinit is invoked before any child destructors.
    -- This lets the parent read from the children when they are still alive.
    #if meta.has_decl(T, '@deinit'):
        val.@deinit()

    #switch type.info(T):
        #case .struct |struct_t|:
            #for 0..struct_t.fields.len() |i|:
                #field := struct_t.fields[i]
                -- Unmanaged fields have nothing to destruct. Skipping them avoids a call per field.
                #if type.managed(field.type):
                    @destruct(field.type, *meta.access(val, field.name))

        #case .cstruct |cstruct_t|:
            -- No destructor.
            pass

        #case .cunion:
            -- No destructor.
            pass

        #case .option |option_t|:
            if !meta.is_none(val):
                @destruct(option_t.child, *meta.access_option_payload(val.*))

        #case .result |result_t|:
            if !meta.is_result_error(val):
                @destruct(result_t.child, *meta.access_result_payload(val.*))

        #case .choice |choice_t|:
            switch meta.choice_tag(val.*):
                #for meta.enum_values(T.Tag) |Tag|:
                    case Tag:
                        payload := *meta.access_choice_case(val.*, Tag)
                        @destruct(meta.CasePayload[T, Tag], payload)

        #case .partial_vector |vector_t|:
            len := val.len()
            var elems Ptr[vector_t.elem] = as (@unsafeCast(int, val) + 8)
            #if type.managed(vector_t.elem):
                for 0..len |i|:
                    @destruct(vector_t.elem, *elems[i])

        #case .vector |vector_t|:
            elems := as[Ptr[vector_t.elem]] val
            #if type.managed(vector_t.elem):
                for 0..#{vector_t.len} |i|:
                    @destruct(vector_t.elem, *elems[i])

        #case .ref |ref_t|:
            obj := (as[Ptr[Ptr[void]]] val).*
            if @releaseOnly(obj):
                -- A box of a `Func` is marked with `^Func` (`Func` is the mark of the function object itself).
                #if @boxMarkedByRef(ref_t.child):
                    @deinitObject[T](obj)
                #else:
                    @deinitObject[ref_t.child](obj)

        #case .ref_trait |ref_trait|:
            trait_s := (as[Ptr[TraitStruct]] val).*
            if @releaseOnly(as trait_s.impl):
                @destructBox(as trait_s.impl)

        #case .borrow_trait:
            pass

        -- #case @type:
        --     obj := (val as Ptr[Ptr[void]]).*
        --     if @releaseOnly(obj):
        --         @deinitObject(ref_t.child, obj)

        #case .enum:
            pass

        -- NOTE: Nop cases still need to be handled for inner child destruction.
        #case .ptr:
            pass

        #case .borrow:
            pass

        #case .bool:
            pass

        #case .int:
            pass

        #case .raw:
            pass

        #case .error:
            pass

        #case .float:
            pass

        #case .void:
            pass

        #case .func |func_t|:
            #switch func_t.kind:
                #case .ptr:
                    pass
                #case .union:
                    obj := (as[Ptr[Ptr[void]]] val).*
                    if @releaseOnly(obj):
                        @deinitObject[T](obj)
                #else:
                    panic('Unsupported')
        #else:
            panic('Unsupported destructor for type: ' + type.name(T))

--| Destructs what a value with a custom `@deinit` owns, without calling that `@deinit`. For `@consume`.
--| Only a struct and a choice can declare a `@deinit`.
fn @destruct_members(%T type, val Ptr[T]):
    @nop('destruct members: ' + type.name(T))

    #switch type.info(T):
        #case .struct |struct_t|:
            #for 0..struct_t.fields.len() |i|:
                #field := struct_t.fields[i]
                #if type.managed(field.type):
                    @destruct(field.type, *meta.access(val, field.name))

        #case .choice:
            switch meta.choice_tag(val.*):
                #for meta.enum_values(T.Tag) |Tag|:
                    case Tag:
                        payload := *meta.access_choice_case(val.*, Tag)
                        @destruct(meta.CasePayload[T, Tag], payload)

        #else:
            panic('Unsupported destructor for type: ' + type.name(T))

type MapEntry[K Any, V Any]:
    key   K
    value V

#[inline]
fn AutoHash[K Any](key K) -> int:
    #if K == str:
        return Wyhash.hash(0, key.span())
    #else K == int:
        -- Same as `splitmix64_hash`, written out since the VM does not inline it.
        x := (as[r64] key) + 0x9e3779b97f4a7c15
        x ~= x >> 30
        x = x * 0xbf58476d1ce4e5b9
        x ~= x >> 27
        x = x * 0x94d049bb133111eb
        x ~= x >> 31
        return as[int] x
    #else K == float:
        return @bitCast(int, key)
    #else K == f32:
        return splitmix64_hash(int(@bitCast(r32, key)))
    #else K == bool:
        return splitmix64_hash(int(key))
    #else K == symbol:
        return splitmix64_hash(int(key))
    #else K == error:
        return splitmix64_hash(int(key))
    #else K == Object:
        return splitmix64_hash(as[int] key.inner)
    #else type.is_instance_of(K, Array):
        meta.error('Hashing an `Array` key is ambiguous. Consider using `ArrayMemMap` or `HashMap`.')
    #else type.is_instance_of(K, Map):
        meta.error('Hashing a `Map` key is ambiguous. Consider using `HashMap`.')
    #else type.is_instance_of(K, Slice):
        meta.error('Hashing a slice key is not supported: `==` compares its elements, which can change. Consider a `str` key or `HashMap`.')
    #else:
        #switch type.info(K):
            #case .struct |info|:
                #if meta.has_decl(K, 'hash'):
                    -- The type's own hash, which agrees with its own `==`.
                    return key.hash()
                #else meta.has_decl(K, '=='):
                    #name := type.name(K)
                    #why := '`' + name + '` declares `==` but not `hash`, so two equal keys could hash apart. '
                    #fix := 'Declare `fn (&' + name + ') hash() -> int` too.'
                    meta.error(why + fix)
                #else:
                    -- `==` compares the fields, so the hash mixes the hash of each field.
                    h := 0
                    #for 0..info.fields.len() |i|:
                        #field := info.fields[i]
                        h = splitmix64_hash(h ~ AutoHash[field.type](meta.access(key, field.name)))
                    return h
            #case .enum:
                return splitmix64_hash(int(key))
            #case .int:
                -- Extends from the width of `K`. The upper bits of a narrow int are undefined.
                return splitmix64_hash(int(key))
            #case .raw:
                return splitmix64_hash(int(key))
            #case .error:
                -- An error set: the same hash as its `error`.
                return AutoHash[error](key)
            #case .ref:
                return splitmix64_hash(@ref_addr(key))
            #else:
                #why := '`' + type.name(K) + '` cannot be a `Map` key. '
                #keys := 'A key is a `str`, a number, a `bool`, a `symbol`, an `error`, an enum, a reference or a struct of those. '
                #fix := 'Consider `HashMap` with your own hash function.'
                meta.error(why + keys + fix)

#[inline]
fn AutoEq[K Any](a K, b K) -> bool:
    #if K == str:
        return a == b
    #else K == int:
        return a == b
    #else K == Object:
        return a == b
    #else:
        return a == b

fn splitmix64_hash(x_ int) -> int:
    -- Unsigned multiply directly since the VM does not inline `umul`.
    x := (as[r64] x_) + 0x9e3779b97f4a7c15
    x ~= x >> 30
    x = x * 0xbf58476d1ce4e5b9
    x ~= x >> 27
    x = x * 0x94d049bb133111eb
    x ~= x >> 31
    return as[int] x

--| Wyhash implementation ported from Zig's std.
type Wyhash:
    a       int
    b       int
    state   [3]int
    cur_len int

    buf     [48]byte
    buf_len int

global Wyhash::secret [4]int = {
    0xa0761d6478bd642f,
    0xe7037ed1a0b428db,
    0x8ebc6af09c88c6e3,
    0x589965cc75374cc3,
}

fn Wyhash::@init(seed int) -> Wyhash:
    new := Wyhash{
        a: 0,
        b: 0,
        state: {0} ** 3,
        cur_len: 0,
        buf: {0} ** 48,
        buf_len: 0,
    }
    new.state[0] = seed ~ Wyhash.mix(seed ~ Wyhash.secret[0], Wyhash.secret[1])
    new.state[1] = new.state[0]
    new.state[2] = new.state[0]
    return move new

#[bind='Wyhash.hash']
fn Wyhash::hash(seed int, input_ [&const]byte) -> int:
    input := input_.view()
    input_span := input.span()
    new := Wyhash(seed)

    if input.len() <= 16:
        new.small_key(input_span)
    else:
        i := 0
        if input_span.length >= 48:
            while i + 48 < input_span.length:
                new.round(*input_span[i])
                i += 48
            new.final0()
        new.final1(input_span, i)

    new.cur_len = input_span.length
    return new.final2()

--| Adds `input_` to the hash. This is subtly different from the update calls of other hash functions: Wyhash requires
--| the last full 48-byte block to be run through `final1` if the input is exactly aligned to 48 bytes.
fn (&Wyhash) update(input_ [&const]byte):
    input := input_.view()
    self.cur_len += input.length

    if input.length <= 48 - self.buf_len:
        self.buf[self.buf_len..][0..input.length].set(input)
        self.buf_len += input.length
        return

    i := 0
    if self.buf_len > 0:
        i = 48 - self.buf_len
        self.buf[self.buf_len..][0..i].set(input[0..i])
        self.round(*self.buf[0])
        self.buf_len = 0

    i += Wyhash.rounds(*self.state[0], input[i..])

    remaining_bytes := input[i..]
    if remaining_bytes.length < 16 and i >= 48:
        rem := 16 - remaining_bytes.length
        self.buf[self.buf.len()-rem..].set(input[i-rem..i])
    self.buf[0..remaining_bytes.length].set(remaining_bytes)
    self.buf_len = remaining_bytes.length

fn (&Wyhash) final() -> int:
    input := self.buf[0..self.buf_len]
    -- Declared at the same depth as `input`, which borrows it after the inner `if` block ends.
    scratch := [16]byte(0)
    newSelf := self.shallow_copy() -- ensure idempotency

    if self.cur_len <= 16:
        newSelf.small_key(input)
    else:
        offset := 0
        if self.buf_len < 16:
            rem := 16 - self.buf_len
            scratch[0..rem].set(self.buf[self.buf.len()-rem..][0..rem])
            scratch[rem..][0..self.buf_len].set(self.buf[0..self.buf_len])

            -- Same as input but with additional bytes preceeding start in case of a short buffer
            input = scratch[0..16]
            offset = rem

        newSelf.final0()
        newSelf.final1(input, offset)

    return newSelf.final2()

--@inline
--| Copies the core wyhash state but not any internal buffers.
fn (&Wyhash) shallow_copy() -> Self:
    return {
        a: self.a,
        b: self.b,
        state: self.state,
        cur_len: self.cur_len,
        buf: {0} ** 48,
        buf_len: 0,
    }

--@inline
fn (&Wyhash) small_key(input_ [&const]byte):
    input := input_.view()
    assert(input.length <= 16)

    if input.length >= 4:
        end := input.length - 4
        quarter := (input.length >> 3) << 2
        self.a = (@zext(int, Wyhash.read_i32(*input[0])) << 32) || @zext(int, Wyhash.read_i32(*input[quarter]))
        self.b = (@zext(int, Wyhash.read_i32(*input[end])) << 32) || @zext(int, Wyhash.read_i32(*input[end - quarter]))
    else input.length > 0:
        self.a = (@zext(int, input[0]) << 16) || (@zext(int, input[input.length >> 1]) << 8) || @zext(int, input[input.length - 1])
        self.b = 0
    else:
        self.a = 0
        self.b = 0

--| Runs `round` on each 48-byte block of `input` except the last, which `final` needs. Returns the number of bytes
--| used: a multiple of 48 that leaves 1 to 48 bytes. This is written in Zig because the loop in Cyber is far slower.
#[bind='Wyhash.rounds']
-fn Wyhash::rounds(state Ptr[int], input [&]byte) -> int

--@inline
fn (&Wyhash) round(input Ptr[byte]):
    a := 0
    b := 0
    #for 0..3 |i|:
        a = Wyhash.read_int(*input[8 * (2 * i)])
        b = Wyhash.read_int(*input[8 * (2 * i + 1)])
        self.state[i] = Wyhash.mix(a ~ Wyhash.secret[i + 1], b ~ self.state[i])

fn Wyhash::rot(x int) -> int:
    return (x >> 32) || (x << 32)

--@inline
--| 32-bit mum
fn Wyhash::mum(a Ptr[int], b Ptr[int]):
    hh := (a.* >> 32).umul(b.* >> 32)
    hl := (a.* >> 32).umul(b.* && 0xffffffff)
    lh := (a.* && 0xffffffff).umul(b.* >> 32)
    ll := (a.* && 0xffffffff).umul(b.* && 0xffffffff)
    a.* = Wyhash.rot(hl) ~ hh
    b.* = Wyhash.rot(lh) ~ ll

--@inline
fn Wyhash::mix(a int, b int) -> int:
    Wyhash.mum(*a, *b)
    return a ~ b

fn Wyhash::read_int(ptr Ptr[byte]) -> int:
    return r64.decode(as ptr, .little)

fn Wyhash::read_i32(ptr Ptr[byte]) -> i32:
    return r32.decode(as ptr, .little)

--@inline
fn (&Wyhash) final0():
    self.state[0] ~= self.state[1] ~ self.state[2]

--@inline
--| `input_lb` must be at least 16 bytes long. For shorter keys, `small_key` is used instead. The position is an index
--| into a slice and not a pointer, for comptime processing.
fn (&Wyhash) final1(input_lb_ [&const]byte, start_pos int):
    input_lb := input_lb_.view()
    assert(input_lb.length >= 16)
    assert(input_lb.length - start_pos <= 48)
    input := input_lb[start_pos..]

    i := 0
    while i + 16 < input.length:
        self.state[0] = Wyhash.mix(Wyhash.read_int(*input[i]) ~ Wyhash.secret[1], Wyhash.read_int(*input[i + 8]) ~ self.state[0])
        i += 16

    self.a = Wyhash.read_int(*input_lb[input_lb.length - 16])
    self.b = Wyhash.read_int(*input_lb[input_lb.length - 8])

--@inline
fn (&Wyhash) final2() -> int:
    self.a ~= Wyhash.secret[1]
    self.b ~= self.state[0]
    Wyhash.mum(*self.a, *self.b)
    return Wyhash.mix(self.a ~ Wyhash.secret[0] ~ self.cur_len, self.b ~ Wyhash.secret[1])

#[bind]
type StrBuffer:
    inner RawBuffer[byte]

fn (&StrBuffer) @size() -> int:
    return self.inner.@size()

--| TODO: Mutable string type.
#[bind]
type Str:
    inner Array[byte]

--| Immutable string type.
#[bind]
type str:
    -- When `buf` is none, the string is a slice of a static string.
    -buf ?^StrBuffer
    ptr Ptr[byte]

    --| Contains the byte length and whether the string is ASCII.
    --| The ASCII flag only serves as an optimization hint. When it is false, the string can still contain just ASCII
    --| characters.
    --| `len()` returns the byte length.
    --| `count()` returns the number of runes.
    header int

fn str::@init(slice []byte) -> str:
    return str(slice.span())

fn str::@init(span [&]byte) -> str:
    return str(span.const_span())

fn str::@init(span_ [&const]byte) -> str:
    span := span_.view()
    return str(as[PtrSpan[byte]] span)

--| Returns a `str` copied from the byte slice. The bytes are not validated, see `str.from_utf8`.
#[bind='str.initPtrSpan']
fn str::@init(span PtrSpan[byte]) -> str

--| Returns a `str` of the runes encoded in UTF-8, like Rust's `collect::<String>()` and Python's `''.join(chars)`. To
--| change the runes of a string, collect them from `s.runes()` into a `[]r32`, change them, and make the string once.
--| Panics for a value that is not a rune (a surrogate or beyond `0x10FFFF`).
fn str::@init(runes []r32) -> str:
    return str(runes.span())

fn str::@init(runes [&]r32) -> str:
    return str(runes.const_span())

fn str::@init(runes_ [&const]r32) -> str:
    runes := runes_.view()
    return str.init_runes(as[PtrSpan[r32]] runes)

#[bind='str.initRunes']
-fn str::init_runes(span PtrSpan[r32]) -> str

--| Returns a `str` copied from the bytes, or `error.Unicode` when they are not valid UTF-8.
--| Use this for bytes from outside the program (files, sockets, process output); `str(bytes)` does not validate.
fn str::from_utf8(span PtrSpan[byte]) -> Utf8Error!str:
    if !str.is_utf8(span):
        return error.Unicode
    return str(span)

fn str::from_utf8(span_ [&const]byte) -> Utf8Error!str:
    span := span_.view()
    return str.from_utf8(as[PtrSpan[byte]] span)

fn str::from_utf8(slice []byte) -> Utf8Error!str:
    return str.from_utf8(slice.span())

--| Returns a `str` of the bytes with U+FFFD (`\u{fffd}`) in place of each byte that is not part of valid UTF-8. `runes`
--| reads such bytes the same way. Use this for text from outside the program that is shown whatever it holds.
--| `from_utf8` returns an error instead.
fn str::from_utf8_lossy(span_ [&const]byte) -> str:
    span := span_.view()
    if str.is_utf8(span):
        return str(span)
    raw := str(span)
    var runes []r32 = {}
    for raw.runes() |r|:
        runes += r
    return str(runes.span())

fn str::from_utf8_lossy(slice []byte) -> str:
    return str.from_utf8_lossy(slice.span())

--| Returns whether the bytes are valid UTF-8.
#[bind='str.isUtf8']
fn str::is_utf8(span PtrSpan[byte]) -> bool

fn str::is_utf8(span_ [&const]byte) -> bool:
    span := span_.view()
    return str.is_utf8(as[PtrSpan[byte]] span)

#[view]
fn str::@init(x %T) -> str:
    #if T == bool:
        return if (x) 'true' else 'false'
    #else is_newtype_of(T, str):
        #if is_private_newtype(T):
            #why := 'Cannot convert `' + type.name(T) + '` to `' + 'str' + '`: its field is private. '
            meta.error(why + 'Read it with `.0` in the module that declares it.')
        return meta.access(x, '0')
    #else is_newtype(T):
        #why := 'Cannot convert `' + type.name(T) + '` to `' + 'str' + '`: the newtype wraps another type. '
        meta.error(why + 'Convert its field, `x.0`.')
    #else T == byte:
        -- The rune with the byte's value, as Go's `string(rune(b))` and Rust's `char::from(u8)`:
        -- ASCII stays one byte and 0x80..0xff are U+0080..U+00FF. `fmt(.hex)` gives the digits.
        return str.init_rune(int(x))
    #else T == r16:
        return x.fmt(.hex)
    #else T == r32:
        -- A rune, as from `str.runes`, gives its character like a `byte` does. A value that is not a rune (a
        -- surrogate, beyond `0x10FFFF`) gives U+FFFD. `fmt(.hex)` gives the digits.
        return str.init_rune(if (x.is_rune()) int(x) else 0xfffd)
    #else T == r64:
        return x.fmt(.hex)
    #else T == i8:
        return x.fmt()
    #else T == i16:
        return x.fmt()
    #else T == i32:
        return x.fmt()
    #else T == int:
        -- Calls `int_fmt` directly since the VM does not inline `Int.fmt`.
        return int_fmt(x, .dec)
    #else T == float:
        return x.fmt()
    #else T == f32:
        return x.fmt()
    #else T == str:
        return x
    #else T == error:
        return 'error.' + x.sym().name()
    #else T == symbol:
        return 'symbol.' + x.name()
    #else type.implements(T, Display):
        return x.text()
    #else type.implements(T, AsSpan[byte]):
        return str(x[..])
    #else is_enum(T):
        -- The text that interpolation gives: `Weekday.monday`.
        return type.name(T) + '.' + meta.enum_name(x)
    #else:
        -- A reference, a borrow or a `Dyn` of a `Display` type gives the text of the value.
        #if str_through_display(T):
            return x.text()
        #else str_through_span(T):
            -- `str(a)` of an `Array[byte]` that `#[view]` borrowed.
            return str(x.*[..])
        #else T == never:
            meta.error('Cannot convert `never` to `str`.')
        #else:
            meta.error('Cannot convert `' + type.name(T) + '` to `str`. Interpolate it in a string for the text that `print` shows, or declare the type `with Display` and give it a `text()` method.')

-- Whether `T` is a reference, a borrow or a `Dyn` of a `Display` type. `str(x)` gives the text of such a value.
-fn str_through_display(%T type) -> bool:
    #switch type.info(T):
        #case .ref |info|:
            return type.implements(info.child, Display)
        #case .borrow |info|:
            return type.implements(info.child, Display)
        #case .ref_trait |info|:
            #if info.child == Display:
                return true
        #case .borrow_trait |info|:
            #if info.child == Display:
                return true
        #else:
            pass
    return false

-- Whether `T` is a borrow of bytes. `str(x)` gives the text of such a value, as in `str(a)` of an `Array[byte]`.
-fn str_through_span(%T type) -> bool:
    #switch type.info(T):
        #case .borrow |info|:
            return type.implements(info.child, AsSpan[byte])
        #else:
            pass
    return false

-fn is_enum(%T type) -> bool:
    #switch type.info(T):
        #case .enum:
            return true
        #else:
            pass
    return false

-- Whether `T` is a newtype `type Id(S)` of `S`: a tuple with one unnamed field of type `S`. `S(id)` gives the field.
-fn is_newtype_of(%T type, %S type) -> bool:
    #switch type.info(T):
        #case .struct |info|:
            #if info.fields.len() == 1:
                #if info.fields[0].name == '0':
                    #if info.fields[0].type == S:
                        return true
        #else:
            pass
    return false

-- Whether `T` is a newtype: a tuple with one unnamed field, `type Id(int)`.
-fn is_newtype(%T type) -> bool:
    #switch type.info(T):
        #case .struct |info|:
            #if info.fields.len() == 1:
                #if info.fields[0].name == '0':
                    return true
        #else:
            pass
    return false

-- Whether the field of the newtype `T` is private (`type Email(-str)`). `S(x)` is then a compile error, and its module
-- reads the field with `x.0`.
-fn is_private_newtype(%T type) -> bool:
    #switch type.info(T):
        #case .struct |info|:
            #if info.fields[0].private:
                return true
        #else:
            pass
    return false

-- The tests and case mappings of `r32` (`is_letter` and the others).
#[bind] -fn str::rune_in(r int, class int) -> bool
#[bind] -fn str::rune_case(r int, upper bool) -> int

--| Converts a rune to a string. Panics for a negative number, a number beyond 0x10FFFF and a surrogate.
#[bind]
fn str::init_rune(val int) -> str:
    panic('Unsupported')

--| Converts a rune from `str.runes` or `str.rune_at` to a string.
fn str::init_rune(r r32) -> str:
    return str.init_rune(int(r))

--| Reallocates with zero sentinel for C compatibility.
--| The sentinel does not count as a character in the string.
fn str::initz(src str) -> str:
    len := src.len()
    res := if (src.is_ascii()) @init_astr_undef(len + 1)
        else @init_ustr_undef(len + 1)
    @memcpy(res.ptr, src.ptr, len)
    res.ptr[len] = 0
    if src.is_ascii():
        res.header = len || (1 << 63)
    else:
        res.header = len
    return move res

#[bind='str.interpolate']
fn str::interpolate(strs [&]str, args [&]str) -> str:
    res := strs[0]
    for args |i, arg|:
        res += arg
        res += strs[i+1]
    return res

--| Returns whether a byte is an ASCII alphabetic letter.
fn str::is_ascii_alpha(ch byte) -> bool:
    return (ch >= 'a' and ch <= 'z') or (ch >= 'A' and ch <= 'Z')

--| Returns whether a byte is an ASCII digit.
fn str::is_ascii_digit(ch byte) -> bool:
    return ch >= '0' and ch <= '9'

fn str::is_ascii_lower(ch byte) -> bool:
    return ch >= 'a' and ch <= 'z'

fn str::is_ascii_upper(ch byte) -> bool:
    return ch >= 'A' and ch <= 'Z'

fn str::ascii_lower(ch byte) -> byte:
    mask := byte(str.is_ascii_upper(ch)) << 5
    return ch || mask

fn str::ascii_upper(ch byte) -> byte:
    mask := byte(str.is_ascii_lower(ch)) << 5
    return ch ~ mask

fn (&str) @send(thread Thread) -> str:
    len := self.len()
    res := if (self.is_ascii()) @init_astr_undef(thread, len)
        else @init_ustr_undef(thread, len)
    @memcpy(res.ptr, self.ptr, len)
    return move res

--| Returns the byte value (0-255) at the given index `idx`.
#[bind]
fn (&str) @index(idx int) -> byte:
    if idx >= self.len():
        panic_oob(idx)
    return self.ptr[idx]

--| Returns a new string that concats this string and `s`.
#[bind]
fn (&str) `+`(s str) -> str:
    return self.concat(s)

fn (&str) `**`(n int) -> str:
    return self.repeat(n)

--| Returns a substring from `start` (inclusive) to `end` (exclusive) byte indexes.
#[bind]
fn (&str) @slice(start int) -> str:
    return self[start..self.len()]

--| Returns a substring from `start` (inclusive) to `end` (exclusive) byte indexes.
#[bind='str.@slice2']
fn (&str) @slice(start int, end int) -> str:
    length := self.len()
    if start > length:
        panic_oob(start)
    if end > length:
        panic_oob(end)
    if end < start:
        panic('Invalid argument.')

    new_len := end - start
    if self.has_ascii_flag():
        new_len = new_len || (1 << 63)
    return {
        buf: self.buf,
        ptr: self.ptr + start,
        header: new_len,
    }

fn (&str) to_bytes() -> []byte:
    len := self.len()
    new := []byte(len, 0)
    @memcpy(new.ptr, self.ptr, len)
    return new

--| Returns the bytes of the string as a read-only span. A string is immutable, so its bytes cannot be written through
--| the span.
fn (scope &str) span() -> scope [&const]byte:
    return {
        base: @scope_ptr_to_borrow('self', self.ptr),
        length: self.len(),
    }

--| Returns the rune at byte index `idx`. The replacement character (0xFFFD) is returned for an invalid UTF-8 rune.
#[bind]
fn (&str) rune_at(idx int) -> r32:
    if (as[r64] idx) >= (as[r64] self.len()):
        panic('Out of bounds.')
    if self.has_ascii_flag():
        return self.ptr[idx]
    else:
        if !utf8_check(self.ptr + idx, self.len() - idx):
            return 0xFFFD
        return utf8_decode(self.ptr + idx)

--| Source: https://github.com/sheredom/utf8.h
fn utf8_check(s Ptr[byte], remaining int) -> bool:
    if 0xf0 == (0xf8 && s[0]):
        -- ensure that there's 4 bytes or more remaining
        if remaining < 4:
            return false

        -- ensure each of the 3 following bytes in this 4-byte
        -- utf8 codepoint began with 0b10xxxxxx
        if (0x80 != (0xc0 && s[1])) or (0x80 != (0xc0 && s[2])) or 
            (0x80 != (0xc0 && s[3])):
            return false

        -- ensure that our utf8 codepoint ended after 4 bytes
        if remaining != 4 and (0x80 == (0xc0 && s[4])):
            return false

        -- ensure that the top 5 bits of this 4-byte utf8
        -- codepoint were not 0, as then we could have used
        -- one of the smaller encodings
        if (0 == (0x07 && s[0])) and (0 == (0x30 && s[1])):
            return false
  
        -- 4-byte utf8 code point (began with 0b11110xxx)
        return true

    else 0xe0 == (0xf0 && s[0]):
        -- ensure that there's 3 bytes or more remaining
        if remaining < 3:
            return false
  
        -- ensure each of the 2 following bytes in this 3-byte
        -- utf8 codepoint began with 0b10xxxxxx
        if (0x80 != (0xc0 && s[1])) or (0x80 != (0xc0 && s[2])):
            return false
  
        -- ensure that our utf8 codepoint ended after 3 bytes
        if remaining != 3 and (0x80 == (0xc0 && s[3])):
            return false
  
        -- ensure that the top 5 bits of this 3-byte utf8
        -- codepoint were not 0, as then we could have used
        -- one of the smaller encodings
        if (0 == (0x0f && s[0])) and (0 == (0x20 && s[1])):
            return false
  
        -- 3-byte utf8 code point (began with 0b1110xxxx)
        return true

    else 0xc0 == (0xe0 && s[0]):
        -- ensure that there's 2 bytes or more remaining
        if remaining < 2:
            return false
  
        -- ensure the 1 following byte in this 2-byte
        -- utf8 codepoint began with 0b10xxxxxx
        if 0x80 != (0xc0 && s[1]):
            return false
  
        -- ensure that our utf8 codepoint ended after 2 bytes
        if remaining != 2 and (0x80 == (0xc0 && s[2])):
            return false
  
        -- ensure that the top 4 bits of this 2-byte utf8
        -- codepoint were not 0, as then we could have used
        -- one of the smaller encodings
        if 0 == (0x1e && s[0]):
            return false
  
        -- 2-byte utf8 code point (began with 0b110xxxxx)
        return true

    else 0x00 == (0x80 && s[0]):
        -- 1-byte ascii (began with 0b0xxxxxxx)
        return true

    else:
        -- we have an invalid 0b1xxxxxxx utf8 code point entry
        return false

fn utf8_decode(s Ptr[byte]) -> r32:
    -- Each byte is widened to `r32` before the shift: a shift of a `byte` keeps 8 bits.
    if 0xf0 == (0xf8 && s[0]):
        -- 4 byte utf8 codepoint
        return (r32(0x07 && s[0]) << 18) || (r32(0x3f && s[1]) << 12) ||
                    (r32(0x3f && s[2]) << 6) || r32(0x3f && s[3])
    else 0xe0 == (0xf0 && s[0]):
        -- 3 byte utf8 codepoint
        return (r32(0x0f && s[0]) << 12) || (r32(0x3f && s[1]) << 6) || r32(0x3f && s[2])
    else 0xc0 == (0xe0 && s[0]):
        -- 2 byte utf8 codepoint
        return (r32(0x1f && s[0]) << 6) || r32(0x3f && s[1])
    else:
        -- 1 byte utf8 codepoint otherwise
        return s[0]
        -- str += 1

fn utf8_seq_len(first byte) -> int:
    if 0xf0 == (0xf8 && first):
        return 4
    else 0xe0 == (0xf0 && first):
        return 3
    else 0xc0 == (0xe0 && first):
        return 2
    else:
        return 1

fn (&str) before_last() -> str:
    return self[0..self.len()-1]

--| Returns a new string that concats this string and `s`.
#[bind]
fn (&str) concat(s str) -> str:
    len := self.len()
    s_len := s.len()
    res := if (self.is_ascii() and s.is_ascii()) @newAstrUndef(len + s_len)
        else @newUstrUndef(len + s_len)
    @memcpy(res.ptr, self.ptr, len)
    @memcpy(res.ptr + len, s.ptr, s_len)
    return move res

fn (&str) contains(needle str) -> bool:
    return self.index(needle) != none

-- Compare lexicographically.
fn (&str) compare(right str) -> CompareOrder:
    order := str_order(self, &right)
    if order < 0:
        return .lt
    else order > 0:
        return .gt
    else:
        return .eq

-- Returns -1, 0 or 1 as `a` sorts before, equal to or after `b` by their bytes, as `memcmp` and then the length.
#[bind] -fn str_order(a &str, b &str) -> int

--| Returns the number of runes in the string.
#[bind]
fn (&str) count() -> int:
    len := self.len()
    idx := 0
    res := 0
    while idx < len:
        cp_len := utf8_seq_len(self.ptr[idx])
        res += 1
        idx += cp_len
    return res

--| Returns the number of times `needle` is in the string, without overlaps: `'aaaa'.count('aa')` is 2. An empty
--| `needle` matches before and after each rune, as in Python and Go, so it gives the rune count plus 1.
fn (&str) count(needle str) -> int:
    if needle.len() == 0:
        return self.count() + 1
    res := 0
    i := 0
    while self[i..].index(needle) |j|:
        res += 1
        i += j + needle.len()
    return res

--| Returns whether the string ends with `suffix`.
#[bind]
fn (&str) ends_with(suffix str) -> bool:
    return self.ptr[0..self.len()].ends_with(suffix.ptr[0..suffix.len()])

--| Returns the first byte index of substring `needle` in the string or `none` if not found. SIMD accelerated.
#[bind]
fn (&str) index(needle str) -> ?int:
    end := self.len() - needle.len() + 1
    first := needle[0]
    for 0..end |i|:
        if self.ptr[i] == first:
            if self[i..i+needle.len()] == needle:
                return i
    return none

--| Returns the first byte index of a rune `needle` in the string or `none` if not found. SIMD accelerated.
#[bind]
fn (&str) index_rune(needle int) -> ?int:
    len := self.len()
    i := 0
    while i < len:
        rune_len := utf8_seq_len(self.ptr[i])
        rune := utf8_decode(self.ptr + i)
        if rune == needle:
            return i
        i += rune_len
    return none

--| Returns the first index of the byte `b` in the string, or `none` if not found.
#[bind='str.index_byte']
fn (&str) index(b byte) -> ?int:
    for 0..self.len() |i|:
        if self.ptr[i] == b:
            return i
    return none

--| Returns the first byte index of `\n` or `\r`, or `none` if not found. SIMD accelerated.
#[bind]
fn (&str) index_newline() -> ?int

--| Returns the first index of any byte in `set` or `none` if not found.
#[bind='str.index_any_byte']
fn (&str) index_any(set_ [&const]byte) -> ?int:
    set := set_.view()
    for 0..self.len() |i|:
        if set.index(self.ptr[i]) != none:
            return i
    return none

fn (&str) index_any(set AsSpan[byte]) -> ?int:
    return self.index_any(set.span().const_span())

--| Returns the first byte index of any rune in `runes` or `none` if not found. SIMD accelerated.
#[bind='str.index_any_rune']
fn (&str) index_any_rune(runes_ [&const]int) -> ?int:
    runes := runes_.view()
    len := self.len()
    i := 0
    while i < len:
        rune_len := utf8_seq_len(self.ptr[i])
        rune := utf8_decode(self.ptr + i)
        if runes.index(rune) != none:
            return i
        i += rune_len
    return none

fn (&str) index_any_rune(runes AsSpan[int]) -> ?int:
    return self.index_any_rune(runes.span().const_span())

fn (&str) iterator() -> int:
    return 0

--| Returns the string with each placeholder `{}` replaced by the corresponding value in `args`, converted to a string.
--| TODO: This should accept tuple instead of []Object.
fn (&str) fmt(args %T) -> str:
    return self.fmt('{}', move args)

fn (&str) fmt(placeholder str, args %T) -> str:
    res := ''
    arg_idx := 0
    cur := 0

    #struct_t := type.info(T).!struct
    #for 0..struct_t.fields.len() |i|:
        begin:
            #field := struct_t.fields[i]

            found_idx := self[cur..].index(placeholder) ?else:
                panic('There are not enough placeholders for the arguments, found %{i}.')

            res += self[cur..cur+found_idx] + to_print_string(meta.access(args, #{field.name}))
            cur += found_idx + placeholder.len()

    if cur < self.len():
        if self[cur..].index(placeholder) != none:
            panic('There are not enough arguments.')
        res += self[cur..]

    return res

--| Formats each byte in the string using a NumberFormat.
--| Each byte is zero padded.
#[bind]
fn (&str) fmt_bytes(format NumberFormat) -> str:
    res := ''
    for 0..self.len() |i|:
        res += self[i].fmt(format)
    return res

fn (&str) has_ascii_flag() -> bool:
    return (self.header && (1 << 63)) != 0

--| Returns a new string with `s` inserted at byte index `idx`.
#[bind]
fn (&str) insert(idx int, s str) -> str:
    return self[0..idx] + s + self[idx..]

--| Returns a new string with the byte `b` inserted at index `idx`.
#[bind='str.insert_byte']
fn (&str) insert(idx int, b byte) -> str:
    len := self.len()
    is_ascii := b < 0x80
    res := if (@is_ascii() and is_ascii) @newAstrUndef(len + 1)
        else @newUstrUndef(len + 1)
    @memcpy(res.ptr, self.ptr, idx)
    res.ptr[idx] = b
    if idx < len:
        @memcpy(res.ptr + idx + 1, self.ptr + idx, len - idx)
    return move res

--| Returns whether the string contains only ASCII runes.
--| Every time this function is called a full scan is performed.
#[bind]
fn (&str) is_ascii() -> bool:
    if @has_ascii_flag():
        return true
    -- TODO: Port SIMD case.
    for 0..self.len() |i|:
        if self[i] && 0x80 > 0:
            return false
    return true

fn (&str) last() -> byte:
    return self[self.len()-1]

fn (&str) last_index(needle str) -> ?int:
    start := self.len() - needle.len()
    first := needle[0]
    for start..>=0 |i|:
        if self.ptr[i] == first:
            if self[i..i+needle.len()] == needle:
                return i
    return none

--| Returns the byte length of the string. See `count()` to obtain the number of runes.
#[bind]
fn (&str) len() -> int:
    return self.header && ~(1 << 63)

--| Returns whether this string is lexicographically before `other`.
#[bind]
fn (str) less(other str) -> bool:
    return @compare(other) == .lt

--| Compares two strings by their bytes, like `compare`.
fn (&str) `<`(right &str) -> bool:
    return str_order(self, right) < 0

fn (&str) `<=`(right &str) -> bool:
    return str_order(self, right) <= 0

fn (&str) `>`(right &str) -> bool:
    return str_order(self, right) > 0

fn (&str) `>=`(right &str) -> bool:
    return str_order(self, right) >= 0

--| Returns this string in lowercase by the full case mappings of Unicode: `'ÉA'.lower()` is `'éa'`. A final `Σ` becomes
--| `ς`.
#[bind]
fn (&str) lower() -> str:
    len := self.len()
    res := if (@is_ascii()) @newAstrUndef(len) else @newUstrUndef(len)
    for 0..len |i|:
        res.ptr[i] = self.ptr[i].lower()
    return res

fn (&str) next(idx &int) -> ?byte:
    if (as[r64] idx.*) >= (as[r64] self.len()):
        return none
    res := self[idx.*]
    idx.* += 1
    return res

--| Returns a new string with all occurrences of `needle` replaced with `replacement`.
#[bind]
fn (&str) replace(needle str, replacement str) -> str:
    res := ''
    i := 0
    while self[i..].index(needle) |found_idx|:
        res += self[i..i+found_idx] + replacement
        i += found_idx + needle.len()

    if i < self.len():
        res += self[i..]

    return res

--| Returns a new string with this string repeated `n` times.
#[bind]
fn (&str) repeat(n int) -> str:
    res := ''
    for 0..n:
        res += self.*
    return res

--| Returns the n'th rune.
fn (&str) seek(n int) -> r32:
    return self.rune_at(self.seek_pos(n))

--| Returns the starting byte index for the n'th rune. When `n` is equal to the rune count, this is the length of the
--| string. Panics for a negative `n` or one beyond the rune count.
#[bind]
fn (&str) seek_pos(n int) -> int:
    len := self.len()
    i := 0
    rune_i := 0
    while i < len:
        if rune_i == n:
            return i
        rune_len := utf8_seq_len(self.ptr[i])
        rune := utf8_decode(self.ptr + i)
        i += rune_len
        rune_i += 1

    if rune_i == n:
        return i
    panic('Out of bounds.')

--| Returns the runes of the string in order, decoded from UTF-8. A byte that does not start a valid sequence gives the
--| replacement rune 0xFFFD, and the next rune starts after that byte, as Go's `range` over a string does. Such a byte
--| is, for example, a stray continuation byte or the first byte of a cut or overlong sequence or of a surrogate.
--| `str.init_rune(r)` turns a rune back into text.
--| ```cy
--| for 'añ🐶'.runes() |r|:
--|     print(str.init_rune(r))    --> a, ñ, 🐶
--| ```
fn (&str) runes() -> StrRunes:
    return {s: self.*, pos: 0}

--| The runes of a string, from `str.runes`. After the last one, `next` keeps returning `none`.
type StrRunes:
    s   str
    pos int

fn (&StrRunes) next() -> ?r32:
    return str_next_rune(self.s, &self.pos)

fn (&StrRunes) iterator() -> int:
    return 0

fn (&StrRunes) next(idx &int) -> ?r32:
    return str_next_rune(self.s, idx)

-- Returns the rune at byte `pos.*` of `s` and moves `pos` past it. Returns `none` at the end.
-fn str_next_rune(s str, pos &int) -> ?r32:
    i := pos.*
    len := s.len()
    if i >= len:
        return none
    first := s[i]
    if first < 0x80:
        pos.* = i + 1
        return r32(first)
    n := utf8_seq_len(first)
    -- A continuation byte, 0xf8 and above, or a sequence that the string cuts short.
    if n == 1 or first >= 0xf8 or n > len - i:
        pos.* = i + 1
        return 0xFFFD
    for 1..n |k|:
        if (s[i + k] && 0xc0) != 0x80:
            pos.* = i + 1
            return 0xFFFD
    r := utf8_decode(s.ptr + i)
    -- Only the shortest encoding is valid. Surrogates and values past 0x10FFFF are not.
    min := if (n == 2) r32(0x80) else if (n == 3) r32(0x800) else r32(0x10000)
    if r < min or (r >= 0xD800 and r <= 0xDFFF) or r > 0x10FFFF:
        pos.* = i + 1
        return 0xFFFD
    pos.* = i + n
    return r

--| Returns the string with its control characters shown as the escape sequences of string literals. Use it for text
--| from outside the program that goes to a terminal, where a control character would move the cursor or change colors.
--| For example, `'tab\there'.escape()` is `tab\there`.
--| - `\n`, `\r`, `\t`, `\0`, `\a`, `\b` and `\e` are shown as these sequences.
--| - The other bytes below 0x20 and DEL are shown as `\x??`.
--| - The C1 controls (U+0080 to U+009F) are shown by their code point, such as `\u{9b}`.
--| - Each byte that is not part of valid UTF-8 is shown as `\x??`.
--| - A backslash becomes `\\`, so the result can be read in only one way.
--| - Other runes stay as they are.
fn (&str) escape() -> str:
    var parts []str = {}
    start := 0
    pos := 0
    while pos < self.len():
        at := pos
        b := self[at]
        var esc ?str = none
        if b < 0x80:
            pos += 1
            esc = switch b:
                case '\n' => '\\n'
                case '\r' => '\\r'
                case '\t' => '\\t'
                case 0 => '\\0'
                case 7 => '\\a'
                case 8 => '\\b'
                case 0x1b => '\\e'
                case '\\' => '\\\\'
                else => if (b < 0x20 or b == 0x7f) '\\x' + b.fmt(.hex, {pad: '0', width: 2}) else none
        else:
            r := str_next_rune(self.*, &pos).?
            if r == 0xFFFD and pos == at + 1:
                esc = '\\x' + b.fmt(.hex, {pad: '0', width: 2})
            else r >= 0x80 and r <= 0x9f:
                esc = '\\u{' + int(r).fmt(.hex) + '}'
        if esc |e|:
            parts += self[start..at]
            parts += e
            start = pos
    if start == 0:
        return self.*
    parts += self[start..]
    return parts.join('')

--| Returns the UTF-8 rune starting at byte index `idx` as a string.
#[bind]
fn (&str) rune_str_at(idx int) -> str:
    rune_len := utf8_seq_len(self.ptr[idx])
    return self[idx..idx+rune_len]

fn (&str) set(idx int, x byte) -> str:
    return self[0..idx] + str.init_rune(x) + self[idx+1..]

--| Returns the lines of the string. A line ends with `\n` or `\r\n`, and the line break is not part
--| of the line. A line break at the end does not start another line, so `'a\nb\n'` and `'a\nb'` both
--| give `{'a', 'b'}`. An empty string gives no lines.
fn (&str) lines() -> []str:
    res := []str{}
    len := self.len()
    i := 0
    while i < len:
        end := len
        next := len
        found := str_find_byte(self, byte('\n'), i)
        if found >= 0:
            end = found
            next = end + 1
        line_end := end
        if line_end > i and self.ptr[line_end-1] == byte('\r'):
            line_end -= 1
        res += self[i..line_end]
        i = next
    return res

--| Returns the string with spaces added at the start until it has `width` runes.
--| A string with `width` runes or more is returned as it is.
fn (&str) pad_left(width int) -> str:
    return self.pad_left(width, ' ')

--| Returns the string with `fill` added at the start until it has `width` runes. `fill` must be one rune.
fn (&str) pad_left(width int, fill str) -> str:
    n := pad_count(self.*, width, fill)
    if n == 0:
        return self.*
    return fill.repeat(n) + self.*

--| Returns the string with spaces added at the end until it has `width` runes.
--| A string with `width` runes or more is returned as it is.
fn (&str) pad_right(width int) -> str:
    return self.pad_right(width, ' ')

--| Returns the string with `fill` added at the end until it has `width` runes. `fill` must be one rune.
fn (&str) pad_right(width int, fill str) -> str:
    n := pad_count(self.*, width, fill)
    if n == 0:
        return self.*
    return self.* + fill.repeat(n)

fn pad_count(s str, width int, fill str) -> int:
    if fill.count() != 1:
        panic('Invalid argument.')
    n := width - s.count()
    if n < 0:
        return 0
    return n

--| Splits at runs of white space (`r.is_space()`) and leaves out empty strings: `'  a b\t\nc '.split()` is
--| `{'a', 'b', 'c'}`. A string of only white space gives an empty slice. This is like Python's `s.split()` and Go's
--| `strings.Fields`.
fn (&str) split() -> []str:
    res := []str{}
    len := self.len()
    start := -1
    pos := 0
    while pos < len:
        at := pos
        b := self.ptr[pos]
        var space bool = undef
        if b < 0x80:
            space = b == ' ' or (b >= 0x09 and b <= 0x0d)
            pos += 1
        else:
            space = (str_next_rune(self.*, &pos) ?else r32(0)).is_space()
        if space:
            if start >= 0:
                res += self[start..at]
                start = -1
        else start < 0:
            start = at
    if start >= 0:
        res += self[start..]
    return res

--| Splits at each `sep`. Empty pieces stay, including the last one: `'a,,b,'` is `{'a', '', 'b', ''}`. An empty `sep`
--| gives `{self}`.
fn (&str) split(sep str) -> []str:
    res := []str{}
    if self.len() == 0:
        res += ''
        return res

    i := 0
    sep_len := sep.len()
    -- `str_find` searches from `i` in place, so no slice of the rest is made for each piece.
    while:
        found := str_find(self, &sep, i)
        if found < 0:
            break
        res += self[i..found]
        i = found + sep_len
    -- Add what follows the last `sep`, even when it is empty (`'a,'` is `{'a', ''}`, as `regex` splits).
    res += self[i..]
    return res

-- Returns `parts` with `sep` between each two of them, in one allocation. An empty `parts` gives `''`.
#[bind] -fn str_join(parts [&]str, sep &str) -> str

-- Returns the byte index of the first `needle` in `s` at or after `from`, or -1. An empty `needle` is never found.
-- `from` is in `0..=s.len()`.
#[bind] -fn str_find(s &str, needle &str, from int) -> int

-- Returns the byte index of the first `b` in `s` at or after `from`, or -1. `from` is in `0..=s.len()`.
#[bind] -fn str_find_byte(s &str, b byte, from int) -> int

--| The two sides of a `str` split once at a separator, from `split_once` and `split_once_last`.
type StrSplit:
    --| What comes before the separator.
    before str
    --| What comes after the separator.
    after  str

--| Splits at the first `sep` and returns what comes before and after it, or `none` when `sep` is not in the `str`. This
--| is like Rust's `split_once` and Go's `strings.Cut`. An empty `sep` splits before the first byte.
--| ```cy
--| kv := 'name=ada=1'.split_once('=').?
--| print(kv.before)     --> name
--| print(kv.after)      --> ada=1
--| ```
fn (&str) split_once(sep str) -> ?StrSplit:
    if sep.len() == 0:
        return StrSplit{before: '', after: self.*}
    i := self.index(sep) ?else return none
    return StrSplit{before: self[0..i], after: self[i + sep.len()..]}

--| Splits at the last `sep`, as `split_once` does at the first: `'a.tar.gz'.split_once_last('.')` is `a.tar` and `gz`.
--| This is like Rust's `rsplit_once`. An empty `sep` splits after the last byte.
fn (&str) split_once_last(sep str) -> ?StrSplit:
    if sep.len() == 0:
        return StrSplit{before: self.*, after: ''}
    i := self.last_index(sep) ?else return none
    return StrSplit{before: self[0..i], after: self[i + sep.len()..]}

--| Returns the rest of the `str` after `prefix`, or `none` when the `str` does not start with `prefix`. This is like
--| Rust's `strip_prefix`. In contrast, `trim_left(prefix)` removes every repeat of `prefix` at the start, and returns
--| the `str` unchanged when it does not start with `prefix`.
fn (&str) strip_prefix(prefix str) -> ?str:
    if !self.starts_with(prefix):
        return none
    return self[prefix.len()..]

--| Returns the `str` before `suffix`, or `none` when the `str` does not end with `suffix`. This is like Rust's
--| `strip_suffix`.
fn (&str) strip_suffix(suffix str) -> ?str:
    if !self.ends_with(suffix):
        return none
    return self[0..self.len() - suffix.len()]

--| Returns whether the `str` starts with `prefix`.
#[bind]
fn (&str) starts_with(prefix str) -> bool:
    return self.ptr[0..self.len()].starts_with(prefix.ptr[0..prefix.len()])

fn (&str) trim_left(delim str) -> str:
    res := self.*
    if delim.len() == 0:
        return res
    while res.len() >= delim.len():
        i := delim.len()
        if res[0..i] != delim:
            break
        res = res[i..]
    return res

--| Trims until none of `delims` is at that end, in any order.
fn (&str) trim_left(delims AsSpan[str]) -> str:
    res := self.*
    while:
        before := res.len()
        for delims |delim|:
            res = res.trim_left(delim)
        if res.len() == before:
            break
    return res

fn (&str) trim_right(delim str) -> str:
    res := self.*
    if delim.len() == 0:
        return res
    while res.len() >= delim.len():
        i := res.len() - delim.len()
        if res[i..] != delim:
            break
        res = res[0..i]
    return res

--| Trims until none of `delims` is at that end, in any order.
fn (&str) trim_right(delims AsSpan[str]) -> str:
    res := self.*
    while:
        before := res.len()
        for delims |delim|:
            res = res.trim_right(delim)
        if res.len() == before:
            break
    return res

--| Returns the string with both ends trimmed.
fn (&str) trim(delim str) -> str:
    return self.trim_left(delim).trim_right(delim)

fn (&str) trim(delims AsSpan[str]) -> str:
    return self.trim_left(delims).trim_right(delims)

--| Returns the string with spaces, tabs and line breaks trimmed from both ends.
fn (&str) trim() -> str:
    return self.trim_ws(true, true)

--| Returns the string with spaces, tabs and line breaks trimmed from the start.
fn (&str) trim_left() -> str:
    return self.trim_ws(true, false)

--| Returns the string with spaces, tabs and line breaks trimmed from the end.
fn (&str) trim_right() -> str:
    return self.trim_ws(false, true)

-- Trims the bytes ` `, `\t`, `\r` and `\n` from the ends that `left` and `right` name. The indexes stay in `0..len`,
-- so the bytes are read through `ptr`.
-fn (&str) trim_ws(left bool, right bool) -> str:
    p := self.ptr
    len := self.len()
    start := 0
    end := len
    if left:
        while start < end and is_trim_byte(p[start]):
            start += 1
    if right:
        while end > start and is_trim_byte(p[end-1]):
            end -= 1
    if start == 0 and end == len:
        return self.*
    return self[start..end]

-fn is_trim_byte(b byte) -> bool:
    return b == ' ' or b == '\t' or b == '\r' or b == '\n'

--| Returns this string in uppercase by the full case mappings of Unicode: `'ß'.upper()` is `'SS'`.
#[bind]
fn (&str) upper() -> str:
    len := self.len()
    res := if (self.is_ascii()) @newAstrUndef(len) else @newUstrUndef(len)
    for 0..len |i|:
        res.ptr[i] = self.ptr[i].upper()
    return res

--| The functions that every enum type `E` has, called on the type: `E.cases()`. A function of the same name that
--| the enum declares is found first.
type EnumFns[E Any]:
    -unused int

--| Returns every case of the enum in the order of declaration: `for Fruit.cases() |f|:`.
fn EnumFns[]::cases() -> [meta.enum_values(E).len()]E:
    res := as[[meta.enum_values(E).len()]E] undef
    #for 0..meta.enum_values(E).len() |i|:
        res[#{i}] = #{meta.enum_values(E)[i]}
    return res

--| Returns the name of the case as declared, without the type: `Fruit.kiwi.name()` is `'kiwi'`. `str(e)` is
--| `'Fruit.kiwi'`.
fn EnumFns[]::name(e E) -> str:
    return meta.enum_name(e)

--| Returns the case named `name`, or `none`: `Fruit.from_name('kiwi')` is `.kiwi`. The name is the case as declared.
fn EnumFns[]::from_name(name str) -> ?E:
    for EnumFns[E].cases() |c|:
        if meta.enum_name(c) == name:
            return c
    return none

#[bind] 
type GenericVector[T Any] _

#[bind]
type PartialVector[T Any, const N int] _

fn (scope &PartialVector[]) @index_addr(idx int) -> scope &T:
    if (as[r64] idx) >= (as[r64] self.len()):
        panic_oob(idx)
    elem_addr := @unsafeCast(int, self) + 8
    return @scope_ptr_to_borrow('self', as[Ptr[T]] elem_addr + idx)

--| Alias for `append`.
fn (&PartialVector[]) `<<`(x T):
    -- A reference parameter cannot be moved, so it is copied as `Array.append` does.
    #switch type.info(T):
        #case .ref:
            Self.append(self, x)
        #case .func:
            Self.append(self, x)
        #else:
            Self.append(self, move x)

fn (&PartialVector[]) append(x T):
    _len := self.len()
    if _len == N:
        panic('`%{type.name(Self)}` is full with `%{self.len()}` elements.')
    addr := @unsafeCast(int, self)
    #switch type.info(T):
        #case .ref:
            @ptr_init((as[Ptr[T]] (addr + 8)) + _len, x)
        #case .func:
            @ptr_init((as[Ptr[T]] (addr + 8)) + _len, x)
        #else:
            @ptr_init((as[Ptr[T]] (addr + 8)) + _len, move x)
    (as[Ptr[int]] addr).* += 1

--| Returns the number of elements in the partial array.
fn (&PartialVector[]) len() -> int:
    -- Get addr first to avoid implicit elem[0] cast for `Ptr[int]`.
    addr := @unsafeCast(int, self)
    return (as[Ptr[int]] addr).*

#[unsafe]
fn (&PartialVector[]) set_length(len int):
    addr := @unsafeCast(int, self)
    (as[Ptr[int]] addr).* = len

#[bind]
type Vector[T Any, const N int] _

fn Vector[]::@init(elem T) -> Self:
    return [1]T{elem} ** N

fn (&Vector[]) @copy() -> Self:
    new := as[Self] undef
    for 0..N |i|:
        @ptr_init(*new[0] + i, self[i])
    return move new

fn (scope &Vector[]) @index_addr(idx int) -> scope &T:
    if (as[r64] idx) >= (as[r64] N):
        panic_oob(idx)
    return @scope_ptr_to_borrow('self', as[Ptr[T]] self + idx)

fn (scope &Vector[]) @slice() -> scope [&]T:
    return self[0..N]

--| Returns the elements as a span `[&]T`, like `self[..]`. A `[N]T` argument for a `[&]T` parameter is borrowed this
--| way.
fn (scope &Vector[]) span() -> scope [&]T:
    return self[0..N]

fn (scope &Vector[]) @slice(start int) -> scope [&]T:
    return self[start..N]

--| Returns a slice of this vector from `start` (inclusive) to `end` (exclusive) indexes.
fn (scope &Vector[]) @slice(start int, end int) -> scope [&]T:
    if start.ugt(N):
        panic_oob(start)
    if end.ugt(N):
        panic_oob(end)
    if end.ult(start):
        panic('Invalid argument.')
    -- Not `*self[start]`, which is out of bounds for the empty slice at the end (`v[N..N]`).
    return {
        base: as ((as[Ptr[T]] self) + start),
        length: end - start,
    }

--| Whether the elements are equal in order (`Span.==`).
fn (&Vector[]) `==`(o &Self) -> bool:
    return self[0..] == o[0..]

fn (&Vector[]) `+`(o Vector[T, %M]) -> Vector[T, N + M]:
    new := as[Vector[T, N + M]] undef
    new[0..N].init(self[0..])
    new[N..].init(o)
    return move new

#[bind]
fn (&Vector[]) ct_repeat(%M int) -> Vector[T, N * M]

fn (&Vector[]) `**`(%M int) -> Vector[T, N * M]:
    #if meta.is_inline_eval():
        return self.ct_repeat(M)
    #else:
        new := as[Vector[T, N*M]] undef
        #if !type.managed(T):
            -- `new[0]` is out of bounds when the result is empty (`[0]T ** 3`, `v ** 0`).
            if N * M > 0:
                @memset(as *new[0], as *self[0], type.size(T) * N, M)
        #else:
            for 0..M |i|:
                new[i*N..i*N+N].init(self[0..])
        return move new

-- --| Returns a new array that concats this array and `other`.
-- #[bind] fn Vector[].concat(self, other Vector[#M, T]) Vector[N + M, T]

-- --| Returns a new array with `arr` inserted at index `idx`.
-- #[bind] fn Vector[].insert(self, idx int, arr Vector) Vector

--| Returns the start state for a `for` loop over the elements.
fn (&Vector[]) iterator() -> int:
    return 0

--| Returns the number of elements in the array.
fn (&Vector[]) len() -> int:
    return N

-- These methods of a slice are declared here too, so that a vector needs no `[..]` for them: `Names.contains(x)`,
-- `Names.join(', ')`.

#[cond=type.is_copyable(T)]
fn (&Vector[]) contains(needle T) -> bool:
    return self[0..].contains(needle)

#[cond=type.is_copyable(T)]
fn (&Vector[]) index(needle T) -> ?int:
    return self[0..].index(needle)

--| Returns a new string that joins the elements, each as `str(x)` gives it, with `separator`.
#[cond=type.is_copyable(T)]
fn (&Vector[]) join(sep str) -> str:
    return self[0..].join(sep)

#[cond=type.is_copyable(T)]
fn (&Vector[]) last() -> T:
    return self[N-1]

--| Returns a new `Slice` with a copy of the elements. For example, `Sample.to_slice()` gives a list that starts from a
--| constant.
#[cond=type.is_copyable(T)]
fn (&Vector[]) to_slice() -> []T:
    return self[0..].to_slice()

--| Sorts in ascending order with `<`. The element type needs a `<` operator.
#[cond=meta.has_decl(T, '<')]
fn (&Vector[]) sort():
    self[0..].sort(|a, b| a < b)

--| Sorts with the given `less` function.
fn (&Vector[]) sort(less &OpaqueFunc[LessFn[T]]):
    self[0..].sort(less)

--| Sorts in ascending order of the key that `key` returns for an element. Elements with the same key keep
--| their order.
#[cond=type.is_copyable(T)]
fn (&Vector[]) sort_by_key(key &OpaqueFunc[fn(T) -> %K]):
    self[0..].sort_by_key(key)

#[cond=!type.is_copyable(T)]
fn (&Vector[]) sort_by_key(key &OpaqueFunc[fn(&T) -> %K]):
    self[0..].sort_by_key(key)

--| Reverses the order of the elements in place.
fn (&Vector[]) reverse():
    self[0..].reverse()

--| Returns the largest element by `<`, or `none` when the vector is empty. Of equal elements, the first is returned.
fn (&Vector[]) max() -> ?T:
    return self[0..].max()

--| Returns the smallest element by `<`, or `none` when the vector is empty. Of equal elements, the first is returned.
fn (&Vector[]) min() -> ?T:
    return self[0..].min()

--| Returns the element for which `key` returns the largest key. Of elements with equal keys, the first is returned.
#[cond=type.is_copyable(T)]
fn (&Vector[]) max_by_key(key &OpaqueFunc[fn(T) -> %K]) -> ?T:
    return self[0..].max_by_key(key)

--| Returns the element for which `key` returns the smallest key. Of elements with equal keys, the first is returned.
#[cond=type.is_copyable(T)]
fn (&Vector[]) min_by_key(key &OpaqueFunc[fn(T) -> %K]) -> ?T:
    return self[0..].min_by_key(key)

#[cond=!type.is_copyable(T)]
fn (&Vector[]) max_by_key(key &OpaqueFunc[fn(&T) -> %K]) -> ?T:
    return self[0..].max_by_key(key)

#[cond=!type.is_copyable(T)]
fn (&Vector[]) min_by_key(key &OpaqueFunc[fn(&T) -> %K]) -> ?T:
    return self[0..].min_by_key(key)

-- `scope` so a vector of borrows (`[2]&int`) can be iterated: an element borrows what the vector borrows.
fn (scope &Vector[]) next(idx &int) -> scope ?T:
    if idx.* >= N:
        return none
    res := self[idx.*]
    idx.* += 1
    return res

#[unsafe]
fn (&Vector[]) as_ptr_span() -> PtrSpan[T]:
    return {
        ptr: as[Ptr[T]] self,
        length: N,
    }

--| Unsafe pointer type.
--| NOTE: Should not have any regular methods because they could shadow child methods.
#[bind]
type Ptr[T Any] _

fn Ptr[]::@init(x %T) -> Self:
    #if false:
        -- Placeholder for specific types.
        pass
    #else:
        #switch type.info(T):
            #case .raw |info|:
                #if type.size(T) < type.size(Self):
                    return @bitCast(Self, @zext(Raw[type.size(Self) * 8], x))
                #else type.size(T) > type.size(Self):
                    if x > Raw[type.size(Self)*8].ones:
                        panic('The conversion from `%{x}` to `%{type.name(Self)}` would lose data.')
                    return @bitCast(Self, @bitTrunc(Raw[type.size(Self)*8], x))
                #else:
                    return @bitCast(Self, x)
            #case .int |info|:
                #if type.size(T) < type.size(Self):
                    return @bitCast(Self, @zext(Raw[type.size(Self) * 8], x))
                #else type.size(T) > type.size(Self):
                    if Raw[info.bits](x) > Raw[type.size(Self)*8].ones:
                        panic('The conversion from `%{x}` to `%{type.name(Self)}` would lose data.')
                    return @bitCast(Self, @bitTrunc(Raw[type.size(Self)*8], x))
                #else:
                    return @bitCast(Self, x)
            #else:
                meta.error('Unsupported: ' + type.name(T))

#[reserve]
fn (Ptr[]) @index_addr(idx int) -> Ptr[T]

#[bind]
fn @ptr_init(ptr Ptr[%T], value T)

#[bind]
fn @ref_addr(ref ^%T) -> int

fn (Ptr[]) @slice(start int, end int) -> PtrSpan[T]:
    return {
        ptr: self + start,
        length: end - start,
    }

#[bind]
fn (Ptr[]) `+`(offset int) -> Ptr[T]:
    return *self[offset]

fn (Ptr[]) `-`(right Self) -> int:
    return ((as[int] self) - (as[int] right)) / type.size(T)

fn (Ptr[]) `<`(right Self) -> bool:
    return ((as[int] self) < (as[int] right))

--| Sets the value assuming the underlying memory is uninitialized.
-- fn Ptr[].init(self Self, val T):
--     self.init_(type.id(T), val)

-- #[bind] fn Ptr[].init_(self Self, type_id int, val T)

#[bind]
type Range:
    start int
    end   int

--| Returns the range within a length `n`, for an index operator that takes a `Range` (`m[0..2, j]`). An end of
--| `int.max` becomes `n`. A range index without an end (`m[1.., j]`, `m[.., j]`) gives such an end.
--| Panics as a slice does: with 'The index ... is out of bounds.' when the start or the end is past `n`, and with
--| 'Invalid argument.' when the end is before the start.
--| ```cy
--| r := (2..int.max).within(5)
--| print(r.end)    --> 5
--| ```
fn (Range) within(n int) -> Range:
    var end int = self.end
    if end == int.max:
        end = n
    if self.start.ugt(n):
        panic_oob(self.start)
    if end.ugt(n):
        panic_oob(end)
    if end < self.start:
        panic('Invalid argument.')
    return {start: self.start, end: end}

--| Returns every `k`th value of the range: `start`, `start + k`, `start + 2*k` and so on while the value is below
--| `end`. Panics when `k` is below 1. In a `for` header, `(a..b).step_by(k)` also takes `..=`, `..>` and `..>=`. A
--| constant `k` below 1 is a compile error there.
--| ```cy
--| for (0..10).step_by(3) |i|:
--|     print(i)    --> 0, 3, 6, 9
--| ```
fn (Range) step_by(k int) -> RangeStep:
    return {start: self.start, end: self.end, step: @range_step(k)}

--| The values of a `Range` that are `step` apart, from `Range.step_by`.
type RangeStep:
    start int
    end   int
    step  int

fn (&RangeStep) iterator() -> int:
    return self.start

fn (&RangeStep) next(idx &int) -> ?int:
    i := idx.*
    if i >= self.end:
        return none
    -- Past `int.max` is past the end too.
    idx.* = i.checked_add(self.step) ?else self.end
    return i

-- The step of `Range.step_by` and of `for (a..b).step_by(k)`.
fn @range_step(k %T) -> T:
    if k < 1:
        panic('Expected a step of 1 or more, found %{k}.')
    return k

#[bind]
type TccState:
    inner Ptr[void]

--| `!T` is `Result[T, error]` and `E!T` is `Result[T, E]` for an error set type `E`.
#[bind] type Result[T Any, E Any] _

fn Result[]::@init(x Self) -> Self:
    return x

--| Returns the Result's successful value case or panics.
fn (&Result[]) unwrap() -> T:
    return @result_unwrap(T, E, self)

#[bind]
fn @result_unwrap(%T type, %E type, res Code) -> T

--| Returns the Result's error case or panics. For `E!T` it is a value of the error set `E`.
fn (&Result[]) unwrap_error() -> E:
    return @result_unwrap_error(E, self)

#[bind]
fn @result_unwrap_error(%E type, res Code) -> E

#[bind]
type Option[T Any] _

-- `scope` so `?&T` (a borrow container) can be built like any other option.
fn Option[]::@init(scope x Self) -> scope Self:
    return x

#[bind]
fn @await_(fut &FutureValue[%T])

#[bind]
fn @notifyFutureComplete(fut &FutureValue[%T])

#[bind]
fn @timer_forget(fut &FutureValue[%T])

--| The result of work that goes on elsewhere: a thread of `spawn` or `Scope.spawn`, a timer of `time.after`, a
--| `FutureResolver`, or a host function. For a thread, the result stays in the heap of that thread until `await` copies
--| it to the thread that awaits, so it is a copy as the arguments were. Changes that the thread made to its arguments
--| are not seen by the sender. A `Future` itself cannot be sent to another thread.
type Future[T Any]:
    inner ^FutureValue[T]

--| Waits for the future and returns its result. A result that cannot be copied (`NoCopy`, such as a `Map` or a record
--| that holds one) moves out, so a second `await` of the same future panics. The result of a thread is copied here
--| with all that it reaches, so a large result costs as much as a large argument.
#[runs_script]
fn (&Future[]) await() -> T:
    @await_(as[&FutureValue[T]] self.inner)
    if !self.inner.completed:
        self.@receive()
    #if type.is_copyable(T):
        return meta.access_option_payload(self.inner.data)
    #else:
        -- The bytes move out, and the slot is left empty without destructing what moved.
        slot := *self.inner.data
        var res ?T = undef
        @memcpy(as *res, as slot, type.size(?T))
        @ptr_init(slot, as[?T] none)
        return res ?else panic('The result of this future was taken by an earlier `await` or `outcome`.')

--| How the work behind a future ended (`Future.outcome`).
type Outcome[T Any] enum:
    --| The work is done, with its result. An error that the function returned (`!T`) is a result too.
    case done T
    --| The spawned thread panicked. The payload is the message of the panic.
    case panicked str
    --| A `Scope` cancelled the thread before it had a result.
    case cancelled

--| Waits for the future as `await` does, and returns how the work ended. A panic of the spawned thread is the case
--| `.panicked` here, where `await` panics too. So a server can answer for a request whose thread panicked, and go on.
--| A `NoCopy` result moves out as it does with `await`, so only one call of the two gets it.
#[runs_script]
fn (&Future[]) outcome() -> Outcome[T]:
    state := self.inner.shared_state
    if self.inner.completed or state == none:
        return self.@done_outcome()
    while @await_any(as[Ptr[void]] *self.inner, 1) < 0:
        pass
    switch @thread_state(state):
        case 2:
            self.@take_result()
            if !@thread_result_try_done(state):
                -- The thread left a `^T` cycle, or the `@deinit` of its result panicked. An `await` panics for that.
                self.inner.data = none
                return Outcome[T].panicked(@thread_panic_msg(state))
            self.inner.completed = true
        case 3:
            return Outcome[T].panicked(@thread_panic_msg(state))
        case 7:
            -- When a scope above cancelled this fiber too, the `await` below waits for that cancel.
            if !@await_waits_cancel(as[Ptr[void]] *self.inner):
                return Outcome[T].cancelled
        else:
            -- 4: the thread was stopped with the program, and `await` stops here too.
            pass
    return self.@done_outcome()

--| The stack trace of the spawned thread, after its `outcome` was `.panicked`: a line `module:line:col function:` for
--| each frame, the innermost first, with the source line under it. It is `''` when the thread did not panic, and when
--| its panic came from a cycle or a destructor after it returned. A test runner shows it to tell where a case failed.
fn (&Future[]) panic_trace() -> str:
    state := self.inner.shared_state
    if state == none:
        return ''
    return @thread_panic_trace(state)

#[runs_script]
fn (&Future[]) @done_outcome() -> Outcome[T]:
    #if T == void:
        self.await()
        return Outcome[T].done
    #else:
        return Outcome[T].done(self.await())

-- Called when a spawned thread is done and its result is still in the heap of that thread. Copies the result into this
-- thread's heap, and then frees the spawned thread. `@send` runs on this thread, so it allocates only in the heap of
-- the thread that runs it.
-- Only a spawned thread's future gets here, and `spawn` takes only the results that `@send` can copy
-- (`@check_sendable`). The branch for other types keeps `await` compiling for the futures that the host completes.
fn (&Future[]) @receive():
    self.@take_result()
    self.inner.completed = true
    @thread_result_done(self.inner.shared_state)

fn (&Future[]) @take_result():
    res := as[Ptr[T]] @thread_result(self.inner.shared_state)
    -- A `@send` of the program cannot suspend: another fiber that awaits this future would take the result again, and
    -- free it under the first one.
    _hold := @no_suspend_scope()
    #if @sendable(T):
        _tr := @send_scope(@cur_thread())
        #if @send_user(T):
            -- A `@send` of the program can keep or change a value of the finished thread (N-303). The original is
            -- walked before and after the copy: its objects must have the same counts, and no other ones.
            @send_result_from(self.inner.shared_state)
            @send_verify(res)
            var copy T = @send(@cur_thread(), res)
            @send_result_compare()
            @send_verify(res)
            @send_verify_result_end(self.inner.shared_state)
            self.inner.data = move copy
        #else:
            self.inner.data = @send(@cur_thread(), res)
    #else:
        panic('Unexpected spawned result: ' + type.name(T))

type FutureValue[T Any]:
    cont_head int -- index to `vm.task_nodes` or NullId
    cont_tail int

    -- `none` if not shared.
    shared_state Ptr[byte]
    -- For a spawned thread's future, set once the result was copied into `data` (`Future.await`).
    completed bool

    -- Set by the host for a future it creates (`cl_future_new`). 0 for every other future.
    tag       int

    data      ?T

-- A spawned thread's future that was never awaited still owns the thread and its result. They are freed here, or by the
-- thread itself when it ends later. A timer of `time.after` that has not fired is removed.
fn (&FutureValue[]) @deinit():
    if self.shared_state != none:
        @future_drop(self.shared_state)
    else !self.completed:
        @timer_forget(self)

-- type AsyncTask[T Any]:
--     cb   FutureOnResultFn[T]
--     next ?^FutureTask

-- type FutureOnResultFn[T Any] = Fn(res T)

-- fn FutureValue.onResult(cb FutureOnResultFn[T]):
--     task := ^FutureTask[T]{
--         cb = cb,
--         next = none,
--     }
--     if self.cont_head == none:
--         self.cont_head = task
--         self.cont_tail = task
--         return

--     self.cont_tail.?.next = task
--     self.cont_tail = task

const NullId = (1 << 32) - 1

#[bind, runs_script]
fn @await_any(futures Ptr[void], len int) -> int

--| Waits until one of `futures` is done and returns its index. When several are done, it returns the index of the first
--| of them in the list. An `await` of the future at that index does not wait. Futures of spawned threads are waited for
--| as `await` does. Timers (`time.after`) and socket waits are waited for here too. When the list has no future of a
--| spawned thread, but has one that is neither a timer nor a socket wait, the host is asked to complete it (see
--| `cl_vm_pending_futures`).
#[runs_script]
fn Future::wait_any(futures [&]Future[%T]) -> int:
    while:
        idx := @await_any(as[Ptr[void]] futures.base, futures.length)
        if idx >= 0:
            return idx

--| Waits for every future and returns their results in the order of the list, like JavaScript's `Promise.all`. When a
--| spawned thread panicked, this panics as the `await` of its future does, and the futures after it are not waited for.
#[runs_script]
fn Future::await_all(futures [&]Future[%T]) -> []T:
    var res []T = {}
    for 0..futures.len() |i|:
        res.append(futures[i].await())
    return res

--| Returns a `Future[T]` that has a completed value.
fn Future::complete(val %T) -> Future[T]:
    return {
        inner: ^FutureValue[T]{
            cont_head: NullId,
            cont_tail: NullId,
            completed: true,
            shared_state: none,
            tag: 0,
            data: val,
        }
    }
    
fn Future::@init(%T type) -> Future[T]:
    return {
        inner: ^FutureValue[T]{
            cont_head: NullId,
            cont_tail: NullId,
            shared_state: none,
            completed: false,
            tag: 0,
            data: none,
        }
    }

type FutureResolver[T Any]:
    future_ Future[T]

fn FutureResolver::new(%T type) -> FutureResolver[T]:
    return {future_: Future(T)}

fn (&FutureResolver[]) complete(val T):
    if self.future_.inner.completed:
        panic('The future is already completed.')

    self.future_.inner.completed = true
    self.future_.inner.data = val
    @notifyFutureComplete(as[&FutureValue[T]] self.future_.inner)

--| Completes a `Future[void]`, which has no value.
fn (&FutureResolver[]) complete():
    #if T != void:
        meta.error('Expected the value of the future: `complete(val)`.')
    if self.future_.inner.completed:
        panic('The future is already completed.')
    self.future_.inner.completed = true
    @notifyFutureComplete(as[&FutureValue[T]] self.future_.inner)

--| Whether `complete` was called. A second `complete` panics, so code that can run twice asks first.
fn (&FutureResolver[]) is_done() -> bool:
    return self.future_.inner.completed

fn (&FutureResolver[]) future() -> Future[T]:
    return self.future_

#[bind]
type Ref[T Any] _

#[bind]
type Borrow[T Any] _

#[bind]
type ExBorrow[T Any] _

type PtrSpan[T Any]:
    with AsSpan[T]

    ptr    Ptr[T] = none
    length int    = 0

fn (&PtrSpan[]) @index_addr(idx int) -> Ptr[T]:
    if (as[r64] idx) >= (as[r64] self.length):
        panic_oob(idx)
    return *self.ptr[idx]

fn (&PtrSpan[]) @slice(start int) -> PtrSpan[T]:
    return self.ptr[start..self.length]

fn (&PtrSpan[]) @slice(start int, end int) -> PtrSpan[T]:
    if start.ugt(self.length):
        panic_oob(start)
    if end.ugt(self.length):
        panic_oob(end)
    if start.ugt(end):
        panic('Invalid argument.')

    return self.ptr[start..end]

#[unsafe]
fn (&PtrSpan[]) span() -> [&]T:
    return as self.*

fn (&PtrSpan[]) @set_index(idx int, val T):
    self.elem_to_set(idx).* = val

fn (&PtrSpan[]) to_bytes() -> PtrSpan[byte]:
    return (as[Ptr[byte]] self.ptr)[0..self.length * type.size(T)]

--| Returns whether the array ends with `suffix`.
fn (&PtrSpan[]) ends_with(suffix PtrSpan[T]) -> bool:
    if suffix.length > self.length:
        return false
    for self[self.length-suffix.length..] |i, elem|:
        if elem != suffix[i]:
            return false
    return true

-- --| Returns the first index of `needle` in the slice or `none` if not found.
-- #[bind] fn PtrSpan[].find(self, needle [*]T) -> ?int

-- --| Returns the first index of any `bytes` in `set` or `none` if not found.
-- #[bind] fn PtrSpan[].findAny(self, set [*]T) -> ?int

--| Returns the first index of `needle` in the slice or `none` if not found.
fn (&PtrSpan[]) index(needle T) -> ?int:
    for 0..self.length |i|:
        if self[i] == needle:
            return i
    return none

fn (&PtrSpan[]) iterator() -> int:
    return 0

fn (&PtrSpan[]) len() -> int:
    return self.length

fn (&PtrSpan[]) next(idx &int) -> ?T:
    if idx.* >= self.length:
        return none
    res := self[idx.*]
    idx.* += 1
    return res

-- TODO: Consider returning iterator instead.
-- --| Returns a list of arrays split at occurrences of `sep`.
-- #[bind] fn PtrSpan[].split(self, sep [*]T) -> List[Vector]

--| Returns whether the `PtrSpan` starts with `target`.
fn (&PtrSpan[]) starts_with(target PtrSpan[T]) -> bool:
    return self.span().starts_with(as target)

fn (&PtrSpan[]) init(o Self):
    if o.length != self.length:
        panic('The lengths differ.')

    -- An element with a `@copy` of the program is copied by it even when it owns no memory (N-246).
    #if type.managed(T) or type.runs_script(T):
        for 0..self.length |i|:
            @ptr_init(self.ptr + i, o[i])
    #else:
        @memcpy(as self.ptr, as o.ptr, self.length * type.size(T))

fn (&PtrSpan[]) init(val T):
    -- An element with a `@copy` of the program is copied by it, as above.
    #if type.managed(T) or type.runs_script(T):
        for 0..self.length |i|:
            @ptr_init(self.ptr + i, val)
    #else:
        @memset(as self.ptr, as *val, type.size(T), self.length)

fn (&PtrSpan[]) set(o Self):
    if o.length != self.length:
        panic('The lengths differ.')
    -- An element with a `@copy` of the program is copied by it (N-246).
    #if type.borrow_marked(T) or type.runs_script(T):
        for 0..self.length |i|:
            self.set_from(i, o[i])
    #else:
        @memmove(as self.ptr, as o.ptr, type.size(T) * self.length)

fn (&PtrSpan[]) set(val T):
    #if type.borrow_marked(T) or type.runs_script(T):
        for 0..self.length |i|:
            self.set_elem(i, val)
    #else:
        @memset(as self.ptr, as *val, type.size(T), self.length)

fn (&PtrSpan[]) set_backwards(o Self):
    if o.length != self.length:
        panic('The lengths differ.')
    for self.length-1..>=0 |i|:
        self.set_elem(i, o[i])

-- --| Returns a slice with ends trimmed from `delims`. `mode` can be @left, @right, or @ends.
-- #[bind] fn PtrSpan[].trim(self, mode symbol, delims PtrSpan[T]) PtrSpan[T]

-- For REPL.
#[bind] fn @trackMainLocal(name str, type_id int, addr Ptr[void])

--| REPL: the main local `name` was moved, so the next eval does not restore it.
#[bind] fn @untrackMainLocal(name str)

--| REPL: reports the hidden local that holds the eval result.
#[bind] fn @mainResult(type_id int, addr Ptr[void], borrowed bool)

type SystemKind enum:
    case linux
    case macos
    case windows
    case wasi

#[bind] type VaList[T Any] _

--| A generator is a stackless coroutine that can `yield` values back to the dispatcher.
--| For an isolated execution context, consider using threads.
type Generator[FnPtr Any]:
    with NoCopy
    frame_ptr Ptr[int]
    frame_len i32
    resume_pc Ptr[byte]
    deinit_pc Ptr[byte]

    -- Since generators cannot be resumed while active, save the prev_fp here and store the generator handle in frame[3]
    prev_fp Ptr[int]
    running bool
    done    bool

fn (&Generator[]) @deinit():
    self.end()
    self.deinit()

#[bind] fn (&Generator[]) deinit()

#[bind] fn (&Generator[]) @size() -> int

fn (&Generator[]) end():
    @gen_end(self.*)

#[bind]
fn @gen_end(gen Generator[%FnPtr])

fn (&Generator[]) next() -> ?(type.fn_ret(FnPtr)):
    return @gen_next(self.*)

--| Returns an iterator so a generator can be used in a `for` loop.
--| The generator keeps its own position, so the iterator state is unused.
fn (&Generator[]) iterator() -> int:
    return 0

fn (&Generator[]) next(idx &int) -> ?(type.fn_ret(FnPtr)):
    return @gen_next(self.*)

#[bind]
fn @gen_next(gen Generator[%FnPtr]) -> ?(type.fn_ret(FnPtr))

#[bind] fn (&Generator[]) status() -> GeneratorStatus

--| Returns the next `n` values of the generator, or fewer if it ends before them. Panics for a negative `n`. The result
--| shares the generator and resumes it only when the result is iterated. A generator in a variable therefore goes on
--| after these values.
--| ```cy
--| for primes().take(3) |p|:
--|     print(p)    --> 2, 3, 5
--| ```
fn (^Generator[]) take(n int) -> GeneratorTake[FnPtr]:
    if n < 0:
        panic('Expected a count of 0 or more, found %{n}.')
    return {gen: self, left: n}

--| Resumes the generator until it ends and returns the values in a new slice. This does not return for a generator that
--| never ends. Take the first values of such a generator with `take(n).collect()`.
--| ```cy
--| print(primes().take(3).collect())    --> {2, 3, 5}
--| ```
fn (^Generator[]) collect() -> [](type.fn_ret(FnPtr)):
    var res [](type.fn_ret(FnPtr)) = {}
    while self.status() != .done:
        res += self.next() ?else break
    return res

--| The next values of a generator, from `Generator.take`. After the last one, `next` keeps returning `none`.
type GeneratorTake[FnPtr Any]:
    gen  ^Generator[FnPtr]
    left int

fn (&GeneratorTake[]) next() -> ?(type.fn_ret(FnPtr)):
    if self.left == 0 or self.gen.status() == .done:
        return none
    self.left -= 1
    return self.gen.next()

fn (&GeneratorTake[]) iterator() -> int:
    return 0

fn (&GeneratorTake[]) next(idx &int) -> ?(type.fn_ret(FnPtr)):
    return self.next()

--| Returns the remaining values in a new slice, like `Generator.collect`.
fn (&GeneratorTake[]) collect() -> [](type.fn_ret(FnPtr)):
    var res [](type.fn_ret(FnPtr)) = {}
    while self.next() |x|:
        res += x
    return res

type GeneratorStatus enum:
    case suspended
    case running
    case done

--| A fiber is a stackful coroutine: a function call that runs on its own stack and can be suspended at any
--| call depth with `suspend`. It is created with `fiber f(args)` and advanced with `resume`.
--| A fiber carries no value. Use a generator to produce values.
type Fiber:
    with NoCopy
    state Ptr[void]

#[runs_script]
fn (&Fiber) @deinit():
    -- A fiber that is in progress is cancelled. One that cannot be cancelled panics below.
    _ = self.cancel()
    @fiber_deinit(self.state)

--| Ends a fiber that is not done without running the rest of its function, and returns whether the fiber is done
--| afterwards. A fiber that is running is not cancelled.
--| Every call that the fiber is in returns at once, from the innermost one out. The values that the calls own are
--| destructed as at a `return`. A fiber that was never resumed is ended without the call, and its arguments are
--| released.
--| A `@deinit` that the unwinding calls runs. When it stops at a `suspend` or an `await`, it ends there the same way.
#[runs_script]
fn (&Fiber) cancel() -> bool:
    return fiber_cancel(self.state)

#[runs_script]
-fn fiber_cancel(state Ptr[void]) -> bool:
    if @fiber_cancel(state):
        -- Never resumed. The entry frame owns the arguments: it runs once to release them, without the call.
        _ = @fiber_resume(state)
        return true
    if !@fiber_unwind(state):
        return @fiber_status(state) == .done
    while @bitCast(FiberStatus, @fiber_resume(state)) != .done:
        -- A `@deinit` that the unwinding called was suspended. It ends where it is, like the calls before it, and the
        -- unwinding goes on.
        if !@fiber_unwind(state):
            -- The fiber stopped at a site without a cancel pad. No script is known to get here: every site that a fiber
            -- can stop at has a pad (`concurrency/fiber_cancel_deinit_suspend.cy` goes through them).
            panic('A fiber that was cancelled stopped where it cannot be cancelled.')
    return true

--| Runs the fiber until it suspends or its function returns.
--| Returns `.suspended` or `.done`. Resuming a fiber that is done returns `.done`.
#[runs_script]
fn (&Fiber) resume() -> FiberStatus:
    return @bitCast(FiberStatus, @fiber_resume(self.state))

fn (&Fiber) status() -> FiberStatus:
    return @fiber_status(self.state)

type FiberStatus enum:
    case suspended
    case running
    case done

#[bind] fn @fiber_deinit(state Ptr[void])

#[bind] fn @fiber_status(state Ptr[void]) -> FiberStatus

--| Returns whether the fiber waits for something that is not done yet. A `resume` of such a fiber returns `.suspended`
--| at once.
--| The fiber waits when it is suspended at an `await` or a `Future.wait_any` whose future is not done. It also waits
--| when it is in a `Fiber.wait_ready` while none of its own fibers can go on.
fn (&Fiber) waiting() -> bool:
    return @fiber_waiting(self.state)

--| Waits until a future that a suspended fiber of this thread awaits is done, and returns `true`. Returns `false` at
--| once when no fiber awaits a future. A scheduler loop calls this when a round of `resume` calls made no progress.
--| Futures of spawned threads are waited for as `await` does. When only the host can complete the futures, the eval is
--| suspended and all of them are pending (see `cl_vm_pending_futures`).
--| Inside a fiber, that fiber is suspended until a future is done that one of its own fibers awaits. Its own fibers are
--| the ones that it was the last to resume or to ask `waiting()` about, and the fibers of those. The call returns
--| `false` at once when none of them awaits a future.
#[runs_script]
fn Fiber::wait_ready() -> bool:
    while:
        res := @fibers_wait()
        if res >= 0:
            return res == 1

#[bind] fn @fiber_waiting(state Ptr[void]) -> bool

#[bind] fn @fiber_unwind(state Ptr[void]) -> bool

#[bind, runs_script] fn @fibers_wait() -> int

#[bind] fn @fiber_cancel(state Ptr[void]) -> bool

#[bind] fn @fiber_cancelled() -> bool

#[bind, runs_script] fn @fiber_resume(state Ptr[void]) -> int

--| Creates the fiber of `fiber func(args)`, which compiles to this call. The arguments are evaluated now, and the call
--| of `func` happens at the first `resume`.
fn @new_fiber(func funcptr_t[%Sig], sink args FnTuple[Sig]) -> Fiber:
    #if Sig.ret() != void:
        meta.error('The entry function of a fiber must return `void`.')
    args_size := type.size(FnTuple[Sig])
    return Fiber{state: @start_fiber(@fiber_entry[Sig], func, args_size, move args)}

#[bind]
fn @start_fiber(entry funcptr_t[%EntrySig], func funcptr_t[%Sig], args_size int, sink args FnTuple[Sig]) -> Ptr[void]

fn @fiber_entry[const Sig FuncSig](func funcptr_t[Sig], sink args FnTuple[Sig]):
    if @fiber_cancelled():
        return
    -- By value, so that a `NoCopy` argument moves into the call, as in `@thread_entry`.
    @call(func, args)

-type FiberBlockFn = fn()

--| Creates the fiber of a `fiber:` with a body, which compiles to this call. The body is a closure.
fn @new_fiber_block(body Func[FiberBlockFn]) -> Fiber:
    return @new_fiber(fiber_block_entry, {body})

-- This has a plain name because `@name` without a call is a symbol literal.
-fn fiber_block_entry(body Func[FiberBlockFn]):
    body()

--| A group of fibers that do not outlive the group. `start` adds a fiber, and `join` runs the fibers until all of them
--| are done. A scope that is destructed joins its fibers first, so a fiber of a scope never runs after the block that
--| holds the scope.
--| The entry function of a fiber returns `void`, `!void` or `E!void`. `join` returns the first error that a fiber
--| returned. After an error the other fibers are cancelled (`Fiber.cancel`): they do not run on.
--| `timeout` and `cancel_after` give the fibers a deadline.
--| `spawn` adds a thread. A scope waits for its threads as it does for its fibers, and cancels them too after an error
--| and at a deadline. A cancelled thread stops where it waits, and the scope waits until the thread has ended.
type Scope:
    with NoCopy
    -- The fibers that are not done, in the order they were started, and the fibers that can run
    -- (`fiber_wait.ScopeQueue`). `run` frees a fiber when it is done.
    queue Ptr[void]
    state ^ScopeState

type ScopeState:
    err     ?error
    -- Whether `err` was handed out by `join`.
    taken   bool
    -- `run` is in its loop.
    running bool
    -- `timeout` or `cancel_after` set a deadline that is not over (`fiber_wait.ScopeQueue.deadline_mode`). Also set
    -- in a scope inside a thread of `Scope.spawn`, because a scope above can cancel that thread.
    deadline bool

--| Returns a scope without fibers.
fn Scope::new() -> Scope:
    queue := @scope_queue_new()
    -- Inside a scope's thread, a scope above can cancel this scope. `run` looks for that as it does for a deadline.
    return {queue: queue, state: ^ScopeState{err: none, taken: false, running: false, deadline: @scope_queue_stops(queue)}}

#[runs_script]
fn (&&Scope) @deinit():
    if @fiber_cancelled():
        -- The fiber that holds the scope is cancelled, maybe inside `run`. The fibers of the scope end with it, and
        -- nothing is left to take their error.
        self.state.running = false
        self.abort()
        @scope_queue_free(self.queue)
        return
    -- An early exit of the block (`return`, an error) comes here without a `join`.
    self.run()
    @scope_queue_free(self.queue)
    if !self.state.taken:
        if self.state.err |err|:
            -- Nothing handles the error anymore.
            panic_unwrap_error(err)

--| Adds a fiber that calls `func(args)`. The arguments are evaluated now. The fiber starts in `join`.
fn (&Scope) start(func funcptr_t[%Sig], sink args FnTuple[Sig]):
    #if !@scope_fiber_ret(Sig.ret()):
        meta.error('A fiber of a scope must return `void`, `!void` or `E!void`.')
    -- The state takes one value slot, which is 8 bytes on every target. A reference is not.
    args_size := 8 + type.size(FnTuple[Sig])
    @scope_add(self.queue, @start_scope_fiber(@scope_entry[Sig], func, args_size, self.state, move args))

--| Starts a thread that calls `func(args)` and returns its future, like `spawn func(args...)`. The arguments are
--| evaluated and sent now, as copies under the rules of `spawn` (`Sendable` values), and a `NoCopy` one is moved
--| in: `s.spawn(serve, {move conn})`. The thread runs at once, alongside the code that follows. The scope waits for
--| the thread when it joins, even when the future was dropped, so the thread does not outlive the scope.
--| An error that the entry function returns (`E!T`) fails the scope like an error of a fiber. `await` of the future
--| gives the same result. A panic of the thread panics where the scope joins, unless an `await` saw it first.
--| When the scope cancels its members (an error, a deadline, `abort`), the thread stops where it waits, like a
--| cancelled fiber: at an `await`, a `time.sleep`, a `suspend` or a nested scope. The values of the thread are
--| destructed with their `@deinit`. The thread has no result then, and `await` of its future panics:
--| 'The spawned thread was cancelled.'
fn (&Scope) spawn(func funcptr_t[%Sig], args FnTuple[Sig]) -> Future[Sig.ret()]:
    @check_sendable(Sig.ret())
    thread := @new_thread()
    -- Until the thread starts, it belongs to this thread (N-125). A fiber that suspended in a `@send` here would hold it.
    _ns := @no_suspend_scope()
    thread_args := @send_args(thread, &args)

    future := Future(Sig.ret())
    state := @new_shared_state()
    state.* = 0
    future.inner.shared_state = state
    -- This comes before the thread starts. A thread that fails to start is not waited for.
    @scope_add_thread(self.queue, state)

    -- The state takes one value slot before the arguments, like `@start_scope_fiber`.
    args_size := 8 + type.size(FnTuple[Sig])
    ret_size := type.size(Sig.ret())
    @start_scope_thread(thread, @scope_thread_entry[Sig], @thread_drop[Sig], func, args_size, state, move thread_args, state, ret_size)
    return future

-- Whether `T` is a return type of a fiber of a scope: `void`, `!void` or `E!void`.
fn @scope_fiber_ret(T type) -> bool:
    #switch type.info(T):
        #case .result |result_t|:
            #if result_t.child == void:
                return true
    return T == void

--| Returns the number of fibers that are not done plus the number of threads that the scope has not seen end.
fn (&Scope) active() -> int:
    return self.members()

-- The fibers that are not done and the threads that the scope has not seen end.
-fn (&Scope) members() -> int:
    return @scope_count(self.queue) + @scope_thread_count(self.queue)

--| Runs the fibers until all of them are done, and waits for the threads. Returns the first error that a fiber or a
--| thread returned. More fibers can be started after a `join`.
--| A fiber that stops at `suspend` gives the others a turn. When every fiber waits for a future, the scope waits like
--| `Fiber.wait_ready`.
#[runs_script]
fn (&Scope) join() -> !void:
    self.run()
    if !self.state.taken:
        if self.state.err |err|:
            self.state.taken = true
            return err

--| Cancels the fibers that are not done (`Fiber.cancel`) and the threads, and drops an error that a fiber returned. A
--| fiber that cannot be cancelled runs to its end first, and the threads are waited for.
#[runs_script]
fn (&Scope) abort():
    self.cancel_all()
    self.run()
    self.state.taken = true

--| Cancels the fibers that are not done after `d` (a `time.Duration`). The scope then fails with `error.TimedOut`
--| (`TimeoutError`), unless a fiber failed first.
--| The time counts from the call. A later call of `timeout` or `cancel_after` replaces the deadline. A fiber is
--| cancelled where it waits: at an `await`, a `time.sleep`, a `suspend` or a nested scope.
fn (&Scope) timeout(d Duration):
    self.set_deadline(d, 1)

--| Cancels the fibers that are not done after `d` (a `time.Duration`), and the scope ends without an error. Use it for
--| a fiber that repeats its work until it is stopped. Otherwise this is the same as `timeout`.
fn (&Scope) cancel_after(d Duration):
    self.set_deadline(d, 2)

-fn (&Scope) set_deadline(d Duration, mode int):
    secs := d.secs()
    -- Saturated: past about 285 years the deadline is never due.
    ns := if (secs < 0) 0 else if (secs >= 9_000_000_000) 9_000_000_000_000_000_000 else secs * 1_000_000_000 + d.subsec_nanos()
    @scope_set_deadline(self.queue, ns, mode)
    self.state.deadline = true

-- Cancels every fiber that is not done, in the order they were started, and frees the ones that are done after that.
-- Asks the threads to stop. `run` waits for them.
#[runs_script]
-fn (&Scope) cancel_all():
    @scope_cancel_threads(self.queue)
    child := @scope_first(self.queue)
    while child != none:
        next := @scope_next(child)
        if fiber_cancel(child):
            @fiber_deinit(child)
        child = next

-- `scope |s|:` is lowered to calls of these (`sema.sema_scope_stmt`).
fn @scope_new() -> Scope:
    return Scope.new()

#[runs_script]
fn @scope_abort(s &&Scope):
    s.abort()

#[runs_script]
fn @scope_join(s &&Scope) -> !void:
    return s.join()

#[runs_script]
-fn (&Scope) run():
    if self.state.running:
        panic('The scope is already running its fibers.')
    self.state.running = true
    -- Sets `running` back when `run` ends, even when the fiber that runs it is cancelled in the meantime. The locals of
    -- that fiber are destructed then, and a later `join` runs the fibers that are left.
    _running := ScopeRunning{state: self.state}
    -- Whether the fibers were cancelled after an error.
    cancelled := false
    -- Whether a scope above cancelled the thread that runs this scope (mode 3 of `@scope_deadline_due`).
    stopped := false
    while:
        -- A thread can fail while the fibers run. The first error that the scope sees is its error.
        if @scope_threads_poll(self.queue):
            err := @scope_thread_err(self.queue)
            if self.state.err == none:
                self.state.err = err
        if !cancelled and self.state.err != none:
            -- After an error the others end where they are. One that cannot be cancelled runs on, and a thread stops
            -- where it waits.
            cancelled = true
            self.cancel_all()
        else cancelled:
            -- Cancels a thread that was started after the error, by a fiber that runs on.
            @scope_cancel_threads(self.queue)
        -- A deadline without fibers or threads left fails nothing.
        if self.state.deadline and self.members() > 0:
            mode := @scope_deadline_due(self.queue)
            if mode != 0:
                -- After its own deadline, a scope inside a scope's thread still looks for a cancel by a scope above.
                self.state.deadline = @scope_queue_stops(self.queue)
                if mode == 1:
                    if self.state.err == none:
                        self.state.err = TimeoutError.TimedOut
                    continue
                stopped = mode == 3
                self.cancel_all()
        -- Only the fibers that can go on are resumed. A fiber that awaits a future is put in the queue when the future
        -- is completed (`fiber_wait.zig`).
        child := @scope_pop(self.queue)
        if child == none:
            if self.members() == 0:
                break
            if !@scope_wait(self.queue):
                -- Nothing would wake the fibers. All of them are resumed, so that each one checks again what it waits
                -- for.
                @scope_wake_all(self.queue)
            continue
        if self.state.err != none and fiber_cancel(child):
            -- A fiber that was started after the error.
            @fiber_deinit(child)
            continue
        if @bitCast(FiberStatus, @fiber_resume(child)) == .done:
            @fiber_deinit(child)
        else:
            @scope_park(self.queue, child)
    if self.state.deadline:
        mode := @scope_deadline_due(self.queue)
        if mode != 0:
            -- The deadline was due when no fibers were left. It is over, and the fibers of a later `start` do not see
            -- it.
            self.state.deadline = @scope_queue_stops(self.queue)
            stopped = stopped or mode == 3
    if stopped and !@fiber_cancelled():
        -- The code that waited for this scope is cancelled here too. The scope that runs the fiber of that code cancels
        -- the fiber, so that the code does not go on with the results of threads that were cancelled.
        suspend

-type ScopeRunning:
    state ^ScopeState

fn (&ScopeRunning) @deinit():
    self.state.running = false

#[bind] fn @scope_queue_new() -> Ptr[void]
#[bind] fn @scope_queue_stops(queue Ptr[void]) -> bool
#[bind] fn @scope_queue_free(queue Ptr[void])
#[bind] fn @scope_add(queue Ptr[void], f Ptr[void])
#[bind] fn @scope_pop(queue Ptr[void]) -> Ptr[void]
#[bind] fn @scope_park(queue Ptr[void], f Ptr[void])
#[bind, runs_script] fn @scope_wait(queue Ptr[void]) -> bool
#[bind] fn @scope_wake_all(queue Ptr[void])
#[bind] fn @scope_set_deadline(queue Ptr[void], ns int, mode int)
#[bind] fn @scope_deadline_due(queue Ptr[void]) -> int
#[bind] fn @scope_count(queue Ptr[void]) -> int
#[bind] fn @scope_add_thread(queue Ptr[void], state Ptr[byte])
#[bind] fn @scope_thread_count(queue Ptr[void]) -> int
#[bind] fn @scope_threads_poll(queue Ptr[void]) -> bool
#[bind] fn @scope_thread_err(queue Ptr[void]) -> error
#[bind] fn @thread_set_err(state Ptr[byte], err error)
#[bind] fn @scope_cancel_threads(queue Ptr[void])
#[bind] fn @scope_link_cancel(queue Ptr[void], state Ptr[byte])
#[bind] fn @thread_cancelled(state Ptr[byte])
#[bind] fn @scope_first(queue Ptr[void]) -> Ptr[void]
#[bind] fn @scope_next(f Ptr[void]) -> Ptr[void]

-- The same host function as `@start_fiber`. The state is the first of the copied arguments.
#[bind]
fn @start_scope_fiber(entry funcptr_t[%EntrySig], func funcptr_t[%Sig], args_size int, state ^ScopeState, sink args FnTuple[Sig]) -> Ptr[void]

fn @scope_entry[const Sig FuncSig](func funcptr_t[Sig], state ^ScopeState, sink args FnTuple[Sig]):
    if @fiber_cancelled():
        return
    -- By value, as in `@fiber_entry`.
    #if Sig.ret() == void:
        @call(func, args)
    #else:
        @call(func, args) !else |err|:
            if state.err == none:
                state.err = err

--| Returns the smallest of two values.
fn min(a %T, b T) -> T:
    if a > b:
        return b
    else:
        return a

--| Returns the largest of two values.
fn max(a %T, b T) -> T:
    if a < b:
        return b
    else:
        return a

--| Wraps generic traits for dynamic dispatch.
--| `Dyn` is an opaque type.
#[bind]
type Dyn[T Any] _

--| Handle to a thread. Should only be used internally and in `@send` implementations.
#[bind]
type Thread _

--| Copies `src` to the heap of this thread, as `spawn` does, for a `@send` method: `dst.send(&self.next)` sends a box
--| field. Within one `spawn`, a box that was sent before gets the copy that it got the first time. A value that cannot
--| be sent is a compile error. The copy belongs to the heap of `dst`: if the method drops it, it is freed there. Do not
--| keep it outside of the returned value or change it. For the arguments, `spawn` panics when it finds the copy
--| elsewhere, or a value of this thread in the returned value ('A `@send` kept a copy ...', 'A `@send` put a value of
--| this thread ...'). For a result, `await` panics when the method kept a value of the finished thread, in the
--| returned value or elsewhere, or changed one ('A `@send` of a result kept or changed ...'). Send a box field with
--| this, not with
--| `self.next.@send(dst)`, which calls the `@send` of the payload's type. Calling it outside of the `@send` that
--| `spawn` runs for `dst` is a panic.
fn (Thread) send(src &%T) -> T:
    @check_sendable(T)
    @send_check(self)
    return @send(self, as[Ptr[T]] src)

-- Sends the arguments of `spawn` to `thread`. They are one transfer: a box passed twice is one object on the thread. The
-- transfer ends here, before the thread starts, so a copy that it frees after that cannot go to the heap of a running
-- thread (`send_memo.zig`).
-fn @send_args(thread Thread, args &FnTuple[%Sig]) -> FnTuple[Sig]:
    _tr := @send_scope(thread)
    -- TODO: Keep `thread_args` on the stack.
    var thread_args FnTuple[Sig] = undef
    #for 0..Sig.num_params() |i|:
        #param := Sig.param_at(i)
        #param_name := 'p' + EvalStr(i)
        @check_sendable(param.type)
        @ptr_init(*meta.access(thread_args, param_name), @send(thread, *meta.access(*args, param_name)))
    -- A `@send` of the program can keep a copy or put a value of this thread in one (`@send_verify`). The check counts
    -- the references of every argument, since the copies of all of them are in the table of the transfer.
    #if send_user_from(Sig, 0):
        @send_verify_begin()
        #for 0..Sig.num_params() |i|:
            #param_name := 'p' + EvalStr(i)
            @send_verify(*meta.access(thread_args, param_name))
        @send_verify_end()
    return move thread_args

-- Whether a parameter of `Sig` from `i` on can run a `@send` of the program (`@send_user`).
#[consteval]
-fn send_user_from(Sig FuncSig, i int) -> bool:
    #if i == Sig.num_params():
        return false
    #if @send_user(Sig.param_at(i).type):
        return true
    return send_user_from(Sig, i + 1)

fn @spawn(func funcptr_t[%Sig], args FnTuple[Sig]) -> Future[Sig.ret()]:
    @check_sendable(Sig.ret())
    thread := @new_thread()
    -- Until the thread starts, it belongs to this thread (N-125). A fiber that suspended in a `@send` here would hold it.
    _ns := @no_suspend_scope()
    thread_args := @send_args(thread, &args)

    future := Future(Sig.ret())
    future.inner.shared_state = @new_shared_state()
    future.inner.shared_state.* = 0

    args_size := type.size(FnTuple[Sig])
    ret_size := type.size(Sig.ret())
    @start_thread(thread, @thread_entry[Sig], @thread_drop[Sig], func, args_size, move thread_args, future.inner.shared_state, ret_size)
    return future

-- The arguments of `spawn` and the result of the spawned function are copied by `@send`.
fn @check_sendable(%T type):
    #if !@sendable(T):
        meta.error('Expected sendable: `' + type.name(T) + '`. `spawn` copies its arguments and its result to the ' +
            'other thread, which takes values without references, `str`, and slices, `Array`s, `Map`s, vectors, ' +
            'options, choices, boxes and structs of those. A `NoCopy` struct or choice, or one with `@deinit`, ' +
            'needs a method `@send(dst Thread) -> Self`.')

#[bind]
fn @new_shared_state() -> Ptr[byte]

#[bind]
fn @new_thread() -> Thread

--| The thread that runs the call.
#[bind]
fn @cur_thread() -> Thread

#[bind]
fn @start_thread(thread Thread, entry funcptr_t[%EntrySig], drop funcptr_t[%DropSig], func funcptr_t[%Sig], args_size int, sink args FnTuple[Sig], shared_state Ptr[byte], ret_size int)

-- The result stays in the spawned thread's heap. The owner of the future copies it out (`Future.await`)
-- or drops it (`@thread_drop`).
fn @thread_entry[const Sig FuncSig](func funcptr_t[Sig], sink args FnTuple[Sig]) -> Sig.ret():
    -- By value, so that a `NoCopy` argument (one with `@send`) moves into the call.
    return @call(func, args)

-- The same host function as `@start_thread`. The state is also the first of the copied arguments, for the entry.
#[bind]
fn @start_scope_thread(thread Thread, entry funcptr_t[%EntrySig], drop funcptr_t[%DropSig], func funcptr_t[%Sig], args_size int, entry_state Ptr[byte], sink args FnTuple[Sig], shared_state Ptr[byte], ret_size int)

-- The entry of a scope's thread. It runs the call in a fiber of a scope on the thread, so that the owner's scope can
-- cancel the call. A request to stop (`@scope_cancel_threads`) is due in this scope like a `cancel_after` deadline, and
-- `run` cancels the fiber where it waits. The result goes to the future only: the owner's scope does not take it.
#[runs_script]
fn @scope_thread_entry[const Sig FuncSig](func funcptr_t[Sig], state Ptr[byte], sink args FnTuple[Sig]) -> Sig.ret():
    out := ^ScopeThreadOut[Sig.ret()]{res: none}
    s := Scope.new()
    @scope_link_cancel(s.queue, state)
    s.state.deadline = true
    s.start(@scope_thread_body[Sig], {func, state, out, move args})
    s.run()
    if out.take() |val|:
        return val
    -- Cancelled before the call returned. Ends the thread without a result.
    @thread_cancelled(state)
    panic('unreachable')

-type ScopeThreadOut[T Any]:
    res ?T

-- The bytes move out, as in `Future.await`.
-fn (&ScopeThreadOut[]) take() -> ?T:
    slot := *self.res
    var res ?T = undef
    @memcpy(as *res, as slot, type.size(?T))
    @ptr_init(slot, as[?T] none)
    return res

-- The fiber of a scope's thread.
fn @scope_thread_body[const Sig FuncSig](func funcptr_t[Sig], state Ptr[byte], out ^ScopeThreadOut[Sig.ret()], sink args FnTuple[Sig]):
    out.res = @scope_thread_call(func, state, move args)

-- Makes the call and tells the owner's scope when the result is an error (`E!T`).
fn @scope_thread_call(func funcptr_t[%Sig], state Ptr[byte], sink args FnTuple[Sig]) -> Sig.ret():
    #switch type.info(Sig.ret()):
        #case .result |result_t|:
            #if result_t.child == void:
                @call(func, args) !else |err|:
                    @thread_set_err(state, err)
                    return err
                return
            #else:
                val := @call(func, args) !else |err|:
                    @thread_set_err(state, err)
                    return err
                return val
        #else:
            return @call(func, args)

-- Runs on the spawned thread once its result was received or dropped. Destructs the result in its heap.
fn @thread_drop[const Sig FuncSig](res Ptr[Sig.ret()]):
    @destruct(Sig.ret(), res)

-- The returned value of a spawned thread that is done (state 2). Its references point into the thread's heap.
#[bind]
fn @thread_result(shared_state Ptr[byte]) -> Ptr[void]

-- Called after the owner took the result. Drops the result in the spawned thread's heap and frees the thread.
#[bind]
fn @thread_result_done(shared_state Ptr[byte])

-- `@thread_result_done` that returns false where that one panics. The state is that of a thread that panicked then.
#[bind]
fn @thread_result_try_done(shared_state Ptr[byte]) -> bool

-- How a thread ended (`sync.FutureSyncState.state`): 2 done, 3 panicked, 4 stopped, 5 its result was taken, 7 cancelled.
#[bind]
fn @thread_state(shared_state Ptr[byte]) -> int

-- Whether an `await` of this cancelled thread waits for the cancel of the running fiber (`vm.zig` `awaitWaitsForCancel`).
#[bind]
fn @await_waits_cancel(fut Ptr[void]) -> bool

-- The panic message of a thread in state 3.
#[bind]
fn @thread_panic_msg(shared_state Ptr[byte]) -> str

-- The frames of the panic of a thread in state 3, or `''`.
#[bind]
fn @thread_panic_trace(shared_state Ptr[byte]) -> str

-- Called when the owner destructs a spawned thread's future. When the thread is done, frees the thread and its result.
-- Otherwise, tells the thread to free them itself when it ends. Does nothing for a future without a shared state.
#[bind]
fn @future_drop(shared_state Ptr[byte])

-- TODO: &FnTuple[Sig] is a temporary fix for inlined builtins. Won't be necessary after struct inlining work.
#[bind]
fn @call(func funcptr_t[%Sig], args &FnTuple[Sig]) -> Sig.ret()

-- The runtime exclusivity check of places reached through a global or a reference (`docs/decisions/
-- project_alias_exclusivity.md`). The compiler adds the calls.
#[bind] fn @borrow_push(addr int, size int, ex bool, local bool, what str, entry bool, unchecked bool) -> int
#[bind] fn @borrow_pop(id int)
-- Counts the calls that the running fiber cannot suspend in. A `suspend` or `await` there panics.
#[bind] fn @no_suspend(delta int)
-- The id that the next mark gets, and the group of the marks from `first` on (`sema_alias.HoldSlot`).
#[bind] fn @borrow_next() -> int
#[bind] fn @borrow_group(first int) -> int
-- Pushes a copy of the marks of `id`, a mark or a group, for a local that copies the borrow.
#[bind] fn @borrow_dup(id int)
-- A check of a write passes the mark `id` while `on` is set: the write goes through the borrow that the mark is for.
#[bind] fn @borrow_own(id int, on bool)
#[bind] fn @dyn_size(obj int) -> int
#[bind] fn @borrow_check(addr int, size int, what str)
#[bind] fn @borrow_overlap(addr int, size int, addr2 int, size2 int, ex str, other str)
#[bind] fn @global_end(sym int)

-- The mark of a place that a call, a loop or a local borrows. A hidden local holds the mark until the borrower ends.
-type BorrowMark_:
    with NoCopy
    id int

fn (&BorrowMark_) @deinit():
    @borrow_pop(self.id)

-fn @borrow_mark(addr int, size int, ex bool, local bool, what str, entry bool, unchecked bool) -> BorrowMark_:
    return {id: @borrow_push(addr, size, ex, local, what, entry, unchecked)}

-- The words of a `^Dyn[T]`: the vtable and the object, whose header names its type.
-type DynRef_:
    vtable int
    obj    int

-- A call of a trait method borrows the object that `d` refers to.
-fn @borrow_mark_dyn(d DynRef_, what str) -> BorrowMark_:
    return {id: @borrow_push(d.obj, @dyn_size(d.obj), false, false, what, false, false)}

-- Held while a list or a map runs code of the program for its keys or elements: `hash`, `==`, `@copy` and `@deinit`. A
-- fiber that is cancelled there would leave the collection half changed: an entry that `resize` did not move yet, an
-- element that `remove` destructed but did not take out, or a global that an assignment took out (N-237, N-238,
-- N-245). So that code cannot suspend.
-type NoSuspend_:
    with NoCopy
    pad int

fn (&NoSuspend_) @deinit():
    @no_suspend(-1)

-fn @no_suspend_scope() -> NoSuspend_:
    @no_suspend(1)
    return {pad: 0}

-- Held while a map looks for an entry with a `hash` or `==` of the program. The marks with `entry` hold during that
-- time.
-fn @mark_map_scan() -> BorrowMark_:
    return {id: @borrow_push(0, 0, false, false, '', false, false)}

-- Duration. The type belongs to `time` and is kept here so that a module that does not load `time` can take a duration,
-- as `os.Trap.wait` does. Loading `time` would add 1.6 ms to the start of a script that uses `os`. The functions that
-- make a duration (`time.seconds` and the others) and `time.parse_duration` stay in `time`.

--| A length of time with nanosecond resolution, negative or positive. A day is 86400 seconds. `time.Duration` is
--| this type, and `time.seconds(n)`, `time.millis(n)` and the other functions of `time` make one.
type Duration:
    with Display
    -sec  int
    -nsec int

-const DurNsPerSec = 1000000000
-- The seconds from 0001-01-01 to 9999-12-31. The range is the same on both sides, so that `-d` is always in it.
-const DurMaxSec = 315537897600

-- For `time`: the duration of `sec` seconds and `nsec` nanoseconds. `sec` is rounded down and `nsec` is 0 to 999999999.
fn _duration(sec int, nsec int) -> Duration:
    return dur_new(sec, nsec)

-- For `time`: the seconds of the duration rounded down, and the nanoseconds above them (0 to 999999999).
fn (&Duration) _sec() -> int:
    return self.sec

fn (&Duration) _nsec() -> int:
    return self.nsec

-fn dur_new(sec int, nsec int) -> Duration:
    if nsec < 0 or nsec >= DurNsPerSec:
        panic('The nanoseconds of a duration are 0 to 999999999, not %{nsec}.')
    if sec < -DurMaxSec or sec > DurMaxSec or (sec == DurMaxSec and nsec > 0):
        panic('The duration is out of range.')
    return {sec: sec, nsec: nsec}

-fn dur_abs_int(a int) -> int:
    if a < 0:
        return -a
    return a

--| Returns the whole seconds, rounded toward zero.
fn (&Duration) secs() -> int:
    if self.sec < 0 and self.nsec > 0:
        return self.sec + 1
    return self.sec

--| Returns the part below one second in nanoseconds. It has the sign of the duration.
fn (&Duration) subsec_nanos() -> int:
    if self.sec < 0 and self.nsec > 0:
        return self.nsec - DurNsPerSec
    return self.nsec

--| Returns the whole milliseconds, rounded toward zero.
fn (&Duration) millis() -> int:
    return self.secs() * 1000 + self.subsec_nanos() / 1000000

--| Returns the duration in seconds.
fn (&Duration) to_float() -> float:
    return float(self.sec) + float(self.nsec) / 1000000000.0

fn (&Duration) is_negative() -> bool:
    return self.sec < 0

fn (&Duration) abs() -> Duration:
    if self.sec < 0:
        return -self.*
    return self.*

fn (Duration) `-`() -> Duration:
    if self.nsec == 0:
        return dur_new(-self.sec, 0)
    return dur_new(-self.sec - 1, DurNsPerSec - self.nsec)

fn (&Duration) `+`(o Duration) -> Duration:
    sec := self.sec + o.sec
    nsec := self.nsec + o.nsec
    if nsec >= DurNsPerSec:
        sec += 1
        nsec -= DurNsPerSec
    return dur_new(sec, nsec)

fn (&Duration) `-`(o Duration) -> Duration:
    sec := self.sec - o.sec
    nsec := self.nsec - o.nsec
    if nsec < 0:
        sec -= 1
        nsec += DurNsPerSec
    return dur_new(sec, nsec)

fn (&Duration) `*`(n int) -> Duration:
    if n == 0:
        return {sec: 0, nsec: 0}
    -- `-n` of the least `int` is not an `int`. Half of it is, and doubling the half is exact.
    if n == -9223372036854775807 - 1:
        return (self.* * (n / 2)) * 2
    -- Multiply the sizes and set the sign at the end. The size of a negative duration is not `-sec`, because `nsec`
    -- counts up from `sec`. The range is the same on both sides, so the size is in range when the product is.
    a := self.abs()
    m := dur_abs_int(n)
    if a.sec > 0 and m > DurMaxSec / a.sec:
        panic('The duration is out of range.')
    -- `nsec * m` can pass the range of `int`, so the billions of `m` are multiplied separately. The sum stays below `m`
    -- when `a.sec` is 0. Otherwise it stays below `DurMaxSec + m` with `m <= DurMaxSec`.
    q := m / DurNsPerSec
    low := a.nsec * (m % DurNsPerSec)
    res := dur_new(a.sec * m + a.nsec * q + low / DurNsPerSec, low % DurNsPerSec)
    if (self.sec < 0) != (n < 0):
        return -res
    return res

fn (&Duration) `<`(o Duration) -> bool:
    return self.sec < o.sec or (self.sec == o.sec and self.nsec < o.nsec)

fn (&Duration) `<=`(o Duration) -> bool:
    return self.sec < o.sec or (self.sec == o.sec and self.nsec <= o.nsec)

fn (&Duration) `>`(o Duration) -> bool:
    return self.sec > o.sec or (self.sec == o.sec and self.nsec > o.nsec)

fn (&Duration) `>=`(o Duration) -> bool:
    return self.sec > o.sec or (self.sec == o.sec and self.nsec >= o.nsec)

--| Returns the duration rounded to the nearest multiple of `m`: `time.nanos(133842125).round(time.millis(1))` is
--| `134ms`. Halfway cases are rounded away from zero. A zero or negative `m` returns the duration unchanged. A result
--| past the range of `Duration` is the longest duration of that sign.
fn (&Duration) round(m Duration) -> Duration:
    if m.sec < 0 or (m.sec == 0 and m.nsec == 0):
        return self.*
    a := self.abs()
    r := dur_mod_(a, m)
    res := a - r
    if r >= m - r:
        longest := Duration{sec: DurMaxSec, nsec: 0}
        if res > longest - m:
            res = longest
        else:
            res = res + m
    if self.sec < 0:
        return -res
    return res

-- `a` modulo `m`, both zero or positive and `m` not zero. A count of nanoseconds can pass the range of `int`, so
-- `m` is doubled up to `a` and taken off on the way back down.
-fn dur_mod_(a Duration, m Duration) -> Duration:
    t := m
    k := 0
    while t <= a - t:
        t = t + t
        k += 1
    r := a
    while:
        if r >= t:
            r = r - t
        if k == 0:
            return r
        t = Duration{sec: t.sec / 2, nsec: t.sec % 2 * 500000000 + t.nsec / 2}
        k -= 1

--| Returns the duration as text that `time.parse_duration` reads back. This is the text of `format()`, and `print(x)`
--| and `'%{x}'` show it.
--| Below a second, the text is in the largest unit of `ms`, `µs` and `ns` that is at most the duration, such as
--| `271.49ms`, `7.292µs` or `15ns`. From a second, it is in hours, minutes and seconds, such as `1.5s`, `1h2m3.5s` or
--| `-1h30m`. Zero is `0s`. No digit is rounded off.
fn (&Duration) text() -> str:
    return self.format()

fn (&Duration) format() -> str:
    return dur_format_(self.sec, self.nsec)

-- The text of `Duration.format`. It is written in Zig (`core.zig`) because a body here would be compiled for every
-- script: `Display` reaches `format` through a vtable.
#[bind] -fn dur_format_(sec int, nsec int) -> str

-- For `time._await_socket`: completes `fut` when the socket `fd` is ready for `events` (`POLLIN`, `POLLOUT`) or fails.
-- So only the fiber that awaits `fut` waits for the socket, and the other fibers of the thread run
-- (`fiber_wait.pollFds`).
#[bind]
fn @fd_wait(fut &FutureValue[void], fd int, events int)

-- For `time._socket_closed`: wakes the fibers of this thread that wait for the socket `fd` (`fiber_wait.wakeFd`).
#[bind]
fn @fd_wake(fd int)

-- For the standard modules, such as `os`, which does not load `time`: whether a wait here suspends a fiber instead of
-- the thread, as for `time.sleep`.
#[bind]
fn @in_fiber() -> bool

-- Whether a blocking call of a standard module (a command, a request) runs on a thread of the pool, so that only the
-- fiber waits. That is so in a fiber, except in the entry fiber of a scope's thread, where the call runs on the thread.
#[bind]
fn @offload_blocking() -> bool

-- Nanoseconds of the monotonic clock.
#[bind]
fn @mono_ns() -> int

#[bind]
fn @timer_add(fut &FutureValue[void], ns int)

-- For the standard modules: a fiber waits until the file descriptor `fd` is ready for `events` (`POLLIN` is 1,
-- `POLLOUT` 4) or fails. The other fibers of the thread run in the meantime (`fiber_wait.pollFds`).
#[runs_script]
fn @await_fd(fd int, events int):
    fut := Future(void)
    @fd_wait(as[&FutureValue[void]] fut.inner, fd, events)
    fut.await()

-- For the standard modules: a fiber sleeps `ns` nanoseconds, as `time.sleep` does in a fiber.
#[runs_script]
fn @fiber_sleep(ns int):
    fut := Future(void)
    @timer_add(as[&FutureValue[void]] fut.inner, ns)
    fut.await()

-- `to_print_string` of a slice or a span.
-fn to_seq_string(x %T) -> str:
    parts := []str{}
    #if type.is_instance_of(T, ConstSpan):
        view := x.view()
        for 0..view.len() |i|:
            parts += to_borrowed_elem_string(&view[i])
    #else type.is_instance_of(T, Span):
        for 0..x.len() |i|:
            parts += to_borrowed_elem_string(&x[i])
    #else:
        for x |elem|:
            parts += to_elem_string(elem)
    return '{' + parts.join(', ') + '}'

-- `dump_str` of the element `i` of a slice or a span, read through a borrow. A `[&const]T` has no `@index_addr`, so
-- its element is borrowed from its view.
-fn dump_elem_str(val &%T, i int, indent int) -> str:
    #if type.is_instance_of(T, ConstSpan):
        view := val.view()
        return dump_str(&view[i], indent)
    #else:
        return dump_str(&val[i], indent)

-- Checks the place `what` after a call that took its value out. `n` elements were put there in the meantime, and the
-- value that moves back would replace them.
-fn @taken_check(n int, what str):
    if n != 0:
        panic("Cannot change `%{what}` while a call up the stack borrows it, because the change would be lost. Change it after that call ends.")

#[bind] fn @borrow_check_reorder(addr int, size int, what str, elem int)

-- The elements of a span that `reverse` or `sort` reorders. For two or more elements, it panics when a call, a loop
-- or a local borrows some of the elements but not all of them. The reorder could move a borrowed element to a slot
-- that the borrow does not mark, where a change would free it. A value capture loop holds its element without a
-- reference of its own (`mir_elem.zig`).
-fn (&Span[]) reorder_buf() -> Ptr[T]:
    #if type.borrow_marked(T):
        if self.length > 1:
            @borrow_check_reorder(@unsafeCast(int, self.base), self.length * type.size(T), 'the order of the elements', type.id(T))
    return as[Ptr[T]] self.base

-- Reorders the elements by `order`, which the callbacks of `sort` computed. It checks the borrows again, because a
-- callback can resume a fiber that stops inside a loop over the elements.
-fn (&Span[]) reorder_apply(order []int):
    sort_apply(T, self.reorder_buf(), order)

-- The element `idx` that a write of `PtrSpan` replaces. A managed element is checked against the borrows, as a write
-- through a `Ptr` is: a value capture loop holds its element without a reference of its own (`mir_elem.zig`).
-fn (&PtrSpan[]) elem_to_set(idx int) -> Ptr[T]:
    #if type.managed(T):
        @borrow_check(@unsafeCast(int, self.ptr + idx), type.size(T), 'a PtrSpan element')
    #else type.borrow_marked(T):
        -- The byte 1 says that the element owns no memory and holds a case (`core.zig` `borrowCheck2`).
        @borrow_check(@unsafeCast(int, self.ptr + idx), type.size(T), '\x01a PtrSpan element')
    return self.ptr + idx

-- Writes `val` to the element `idx`. The value is copied, which can run a `@copy` of the program, before the check of
-- `elem_to_set`.
-fn (&PtrSpan[]) set_elem(idx int, val T):
    self.elem_to_set(idx).* = move val

-- Reverses `n` elements at `buf` by swapping their bytes. This moves them: no `@copy` or `@deinit` runs, so a
-- managed element that a borrow holds stays alive (`Span.reverse`). Elements of 8, 16 or 24 bytes are swapped as
-- values of a plain type of that size.
-fn reverse_moves(%T type, buf Ptr[T], n int):
    #if type.size(T) == 8:
        reverse_plain(int, as buf, n)
    #else:
        #if type.size(T) == 16:
            reverse_plain(Words2_, as buf, n)
        #else:
            #if type.size(T) == 24:
                reverse_plain(Words3_, as buf, n)
            #else:
                i := 0
                j := n - 1
                while i < j:
                    #if type.size(T) % 8 == 0:
                        a := as[Ptr[int]] (buf + i)
                        b := as[Ptr[int]] (buf + j)
                        for 0..type.size(T) / 8 |k|:
                            tmp := a[k]
                            a[k] = b[k]
                            b[k] = tmp
                    #else:
                        swap_bytes(as (buf + i), as (buf + j), type.size(T))
                    i += 1
                    j -= 1

-fn reverse_plain(%T type, buf Ptr[T], n int):
    i := 0
    j := n - 1
    while i < j:
        tmp := buf[i]
        buf[i] = buf[j]
        buf[j] = tmp
        i += 1
        j -= 1

-type Words2_:
    a int
    b int

-type Words3_:
    a int
    b int
    c int

-- `Span.init` writes over the elements without destroying them. A borrow into an element (a mark) would then see
-- another value: a freed one, or the payload of another case (`project_case_payload_borrows.md`).
-fn (&Span[]) check_init():
    #if type.managed(T):
        if self.length > 0:
            @borrow_check(@unsafeCast(int, self.base), self.length * type.size(T), 'the elements')
    #else type.borrow_marked(T):
        if self.length > 0:
            @borrow_check(@unsafeCast(int, self.base), self.length * type.size(T), '\x01the elements')

-fn (&Span[]) init_val(val T):
    self.check_init()
    @unsafeCast(&PtrSpan[T], self).init(val)

-fn (&Span[]) init_from(o PtrSpan[T]):
    self.check_init()
    @unsafeCast(&PtrSpan[T], self).init(o)

-- A write of `PtrSpan.set(o)`. A managed element cannot be replaced through the shared borrow of a span: a local
-- `[N]T` lends its elements to the span and to borrows of them, which are not marked. An element that holds a case is
-- checked against the marks (`elem_to_set`).
-fn (&PtrSpan[]) set_from(idx int, val T):
    #if type.managed(T):
        self[idx] = move val
    #else:
        self.set_elem(idx, move val)
