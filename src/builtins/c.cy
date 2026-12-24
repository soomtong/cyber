--| Invoked by the program's initializer to start binding libs to `extern` declarations.
#[bind]
#fn @initBindLib() -> void

--| Binds the extern declarations in the current source file to a dynamic library at runtime.
--| When `path == none`, the symbols are looked up in the host executable.
#[bind]
#fn bind_lib(path ?EvalStr)

#[bind]
#fn flag(s EvalStr) -> void

--| Marks the start of a C call that waits without using the CPU, such as `poll`, `recv` or `sleep`. Write
--| `blocking_begin()` before the C call and `blocking_end()` after it, on the same thread. While a spawned thread waits
--| in the call, it leaves its place to another task. The pool starts another thread when tasks are waiting, so the
--| number of CPUs does not limit how many threads wait on the network. On the main thread both functions do nothing.
#[bind]
fn blocking_begin()

#[bind]
fn blocking_end()

--| Returns a `str` from a null terminated C string.
#[bind]
fn from_strz(ptr Ptr[byte]) -> str

#[bind]
#fn include(spec EvalStr) -> void

--| Copies `len` bytes from `src` to `dst`. The two regions must not overlap.
fn memcpy(dst Ptr[byte], src Ptr[byte], len int):
    @memcpy(dst, src, len)

--| Returns an allocated null terminated C string.
#[bind]
fn to_strz(s str) -> Ptr[byte]

-- TODO: specialize for architecture and system.
type size_t = r64
type ssize_t = i64
type c_char = byte
type c_short = i16
type c_ushort = r16
type c_int = i32
type c_uint = r32
type c_long = i64
type c_ulong = r64
type c_longlong = i64
type c_ulonglong = r64

#[bind] type variadic _

--| TODO: TCC functions.