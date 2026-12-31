-- What a closure captured is known only at runtime: a captured value that cannot be sent panics at `spawn`.
type Res:
    with NoCopy
    fd int

fn (&Res) @deinit():
    pass

fn call(f Func[fn() -> int]) -> int:
    return f()

r := ^Res{fd: 3}
_ = spawn call(fn() -> int => r.fd)

--cytest: panic
--panic: Expected sendable: `Res`. A trait object `^Dyn[...]` or a closure holds it, so `spawn` finds out only at runtime that it cannot send it.
--
--[trace]
--core:5520:9 @sendObject[Res]:
--        panic('Expected sendable: `' + type.name(T) + '`. A trait object `^Dyn[...]` or a closure holds it, so ' +
--        ^
--core:5493:13 @send_func:
--            send_obj(0, @unsafeCast(Ptr[void], dst), slot, as[Ptr[Ptr[void]]] (slots.buf + i))
--            ^
--core:4905:47 @send[Func[fn() -> int]]:
--                return @unsafeCast(T, as[int] @send_func(dst, (as[Ptr[Ptr[void]]] src).*, type.id(T)))
--                                              ^
--core:8488:58 @send_args[<FuncSig>]:
--        @ptr_init(*meta.access(thread_args, param_name), @send(thread, *meta.access(*args, param_name)))
--                                                         ^
--core:8513:20 @spawn[<FuncSig>]:
--    thread_args := @send_args(thread, &args)
--                   ^
--@MainPath():13:5 main:
--_ = spawn call(fn() -> int => r.fd)
--    ^
