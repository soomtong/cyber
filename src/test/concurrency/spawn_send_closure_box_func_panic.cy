-- A box of a function value `^Func[...]` cannot be sent: a closure that captured one panics at `spawn`.
fn call(f Func[fn(int) -> int], x int) -> int:
    return f(x)

k := 5
inner := fn(x int) -> int => x + k
bf := ^inner
g := fn(x int) -> int => bf.*(x)
_ = spawn call(g, 2)

--cytest: panic
--panic: Expected sendable: `^Func[fn(int) -> int]`. A trait object `^Dyn[...]` or a closure holds it, so `spawn` finds out only at runtime that it cannot send it.
--
--[trace]
--core:5483:9 @sendObject[^Func[fn(int) -> int]]:
--        panic('Expected sendable: `' + type.name(T) + '`. A trait object `^Dyn[...]` or a closure holds it, so ' +
--        ^
--core:5456:13 @send_func:
--            send_obj(0, @unsafeCast(Ptr[void], dst), slot, as[Ptr[Ptr[void]]] (slots.buf + i))
--            ^
--core:4905:47 @send[Func[fn(int) -> int]]:
--                return @unsafeCast(T, as[int] @send_func(dst, (as[Ptr[Ptr[void]]] src).*, type.id(T)))
--                                              ^
--core:8451:58 @send_args[<FuncSig>]:
--        @ptr_init(*meta.access(thread_args, param_name), @send(thread, *meta.access(*args, param_name)))
--                                                         ^
--core:8476:20 @spawn[<FuncSig>]:
--    thread_args := @send_args(thread, &args)
--                   ^
--@MainPath():9:5 main:
--_ = spawn call(g, 2)
--    ^
