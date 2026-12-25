use t 'test'
use meta
use os
use c

const lib_path EvalStr = switch meta.system():
    case .linux => 'src/test/ffi/test_lib.so'
    case .windows => 'src/test/ffi/test_lib.dll'
    case .macos => 'src/test/ffi/test_lib.dylib'
    else => meta.unsupported()

#c.bind_lib(lib_path)

-- -- Not found.
-- var ffi = os.newFFI()
-- var lib2 = try ffi.bindLib('xyz123.so')
-- t.eq(lib2, error.FileNotFound)

#[extern]
fn testAdd(a, b int) -> int

#[extern]
fn testI8(a i8) -> i8

#[extern]
fn testU8(a r8) -> r8

#[extern]
fn testI16(a i16) -> i16

#[extern]
fn testU16(a r16) -> r16

#[extern]
fn testI32(a i32) -> i32

#[extern]
fn testU32(a r32) -> r32

#[extern]
fn testI64(a i64) -> i64

#[extern]
fn testU64(a r64) -> r64

#[extern]
fn testUSize(a r64) -> r64

#[extern]
fn testF32(a f32) -> f32

#[extern]
fn testF64(a f64) -> f64

#[extern]
fn testCharPtr(a Ptr[byte]) -> Ptr[byte]

#[extern]
fn testVoidPtr(a Ptr[void]) -> Ptr[void]

#[extern]
fn testVoid() -> void

#[extern]
fn testBool(a bool) -> bool

#[extern]
fn test_struct(a Foo) -> Foo

-- C Arrays are passed as reference.
#[extern]
fn test_array(a Ptr[float]) -> float

type Foo cstruct:
    a float
    b int
    c Ptr[void]
    d bool

t.eq(testAdd(123, 321), 444)
t.eq(testI8(-128), -128)
t.eq(testU8(255), 255)
t.eq(testI16(-32768), -32768)
t.eq(testU16(65535), 65535)
t.eq(testI32(-2147483648), -2147483648)
t.eq(testU32(4294967295), 4294967295)
t.eq(testI64(-123456789000), -123456789000)
t.eq(testU64(123456789000), 123456789000)
t.eq(testUSize(123456789000), 123456789000)
t.eq_near(testF32(1.2345), 1.2345)
t.eq(testF64(1.2345), 1.2345)

arr := [_]float{123, 321}
t.eq(test_array(*arr[0]), 444.0)

-- object arg and return type.
cstr := c.to_strz('foo')
res := test_struct({a: 123.0, b: 10, c: cstr, d: true})
t.eq(res.a, 123.0)
t.eq(res.b, 10)
t.eq(c.from_strz(res.c), 'foo')
t.eq(res.d, true)
os.free(cstr)

-- testCharPtr
cstr = c.to_strz('foo')
t.eq(c.from_strz(testCharPtr(cstr)), 'foo')
os.free(cstr)

-- testVoidPtr
t.eq(testVoidPtr(as[Ptr[void]] 123), as[Ptr[void]] 123)
t.eq(testVoidPtr(as[Ptr[void]] 0), as[Ptr[void]] 0)

-- void return and no args.
testVoid()

-- bool arg and bool return.
t.eq(testBool(true), true)
t.eq(testBool(false), false)

-- Callback.
type Callback = #[extern] fn(a int, b int) -> int

#[extern]
fn test_callback(a int, b int, cb Callback) -> int

#[extern]
fn add_callback(a int, b int) -> int:
    return a + b

t.eq(test_callback(10, 20, add_callback), 30)

-- The same C function with the callback as a pointer is called through a prebuilt trampoline
-- (`src/builtins/ffi_tramp.zig`), not TinyCC. The callback pushes its VM frame past the arguments.
#[extern='test_callback']
fn test_callback_ptr(a int, b int, cb Ptr[void]) -> int

var cb Callback = add_callback
t.eq(test_callback_ptr(10, 20, as[Ptr[void]] cb), 30)

-- Extern calls inside a function: a direct call, a call through an extern function pointer, a callback
-- argument and a void call. The MIR generator lowers this function to the MIR.
fn call_externs(a int, b int, cb Callback) -> int:
    sum := testAdd(a, b)
    sum += cb(a, b)
    sum += test_callback(a, b, cb)
    testVoid()
    return sum

t.eq(call_externs(1, 2, add_callback), 9)

-- An extern function with a body is called in the VM from Cyber (N-104): its host entry is the C function made
-- for C callers. A void body gets C glue that returns nothing (N-105).
#[extern]
fn mul_loop(a int, b int) -> int:
    acc := 0
    for 0..b |i|:
        acc += a
    return acc

global void_sum int = 0

#[extern]
fn add_void(a int):
    void_sum += a

fn direct_externs() -> int:
    add_void(5)
    return add_callback(1, 2) + mul_loop(6, 7)

t.eq(add_callback(3, 4), 7)
t.eq(direct_externs(), 45)
add_void(2)
t.eq(void_sum, 7)
t.eq(test_callback(6, 7, mul_loop), 42)

-- An extern function as the entry of `spawn` or `fiber` is called through the C dispatch of its pointer type.
-- The dispatch was not bound: 'integer does not fit in destination type' when the relocations were written.
-- One with a body is an error (`extern_body_entry_error.cy`): a function calls it.
fn run_mul_loop(a int, b int) -> int:
    return mul_loop(a, b)
fn run_add_void(a int):
    add_void(a)
t.eq(spawn testAdd(1, 2).await(), 3)
t.eq(spawn run_mul_loop(6, 7).await(), 42)
f := fiber run_add_void(4)
_ = f.resume()
t.eq(void_sum, 11)

-- Bodies that return an option or a result. The C glue of `?int` wrote to a symbol table entry that had moved
-- ('write after free'), and that of `!int` did not declare `error` ('Missing csym: error').
#[extern]
fn opt_pos(a int) -> ?int:
    if a > 0: return a
    return none

#[extern]
fn res_pos(a int) -> !int:
    if a > 0: return a
    return error.Neg

t.eq(opt_pos(3).?, 3)
t.eq(opt_pos(-1) ?else 0, 0)
t.eq(res_pos(3) !else 0, 3)
t.eq(res_pos(-1) !else 9, 9)

-- `await` can run the spawned thread on the waiting OS thread. The C glue of a callback after it found the spawned
-- thread's state instead of the waiter's: a crash in the C glue, most runs.
fn two() -> int:
    return 2
t.eq(spawn two().await(), 2)
t.eq(test_callback(1, 2, add_callback), 3)

-- A callback that grows the VM stack (N-77). The C call returns to a frame on the moved stack: the VM loop, the C
-- glue that writes the result and the stack walk that patches frames read the old one ('write after free',
-- 'incorrect alignment', segfault). The pointer to a local of `grow_outer` is patched across the C frames.
fn deep(n int) -> int:
    if n == 0: return 0
    return 1 + deep(n - 1)

#[extern]
fn grow_cb(a int, b int) -> int:
    return a + deep(b)

-- Calls C again at each level, so the stack grows under several C frames.
#[extern]
fn nest_cb(a int, b int) -> int:
    if a == 0: return deep(b)
    return deep(b) + test_callback(a - 1, b, nest_cb)

fn grow_outer(n int) -> int:
    xs := [4]int{1, 2, 3, 4}
    p := &xs[2]
    r := test_callback(1, n, grow_cb)
    return r + p.* + xs[3]

fn grow_in_fiber(n int):
    void_sum = test_callback(1, n, grow_cb)
    suspend
    void_sum = test_callback(2, n * 2, grow_cb)

t.eq(grow_outer(100000), 100008)
grow_fp := grow_cb
t.eq(grow_fp(1, 100000), 100001)
var grow_ptr Callback = grow_cb
t.eq(test_callback(2, 100000, grow_ptr), 100002)
t.eq(test_callback(3, 30000, nest_cb), 120000)
gf := fiber grow_in_fiber(50000)
_ = gf.resume()
t.eq(void_sum, 50001)
_ = gf.resume()
t.eq(void_sum, 100002)
t.eq(spawn grow_outer(50000).await(), 50008)

--cytest: pass
