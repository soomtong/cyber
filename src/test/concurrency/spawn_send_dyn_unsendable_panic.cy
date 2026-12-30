-- The type behind a trait object is known only at runtime: one that cannot be sent panics at `spawn`, also after the
-- arguments before it were sent.
type Shape trait:
    fn area() -> int

type Fn:
    with Shape
    f Func[fn() -> int]

fn (&Fn) area() -> int:
    return self.f()

type Node:
    v int

fn g(n ^Node, s str, x ^Dyn[Shape]) -> int:
    return n.v + s.len() + x.area()

k := 3
_ = spawn g(^Node{v: 1}, 'a'.repeat(40), ^Fn{f: fn() -> int => k})

--cytest: panic
--panic: Expected sendable: `Fn`. A trait object `^Dyn[...]` holds it, so `spawn` finds out only at runtime that it cannot send it.
--
--[trace]
--core:5399:9 @sendObject[Fn]:
--        panic('Expected sendable: `' + type.name(T) + '`. A trait object `^Dyn[...]` holds it, so `spawn` finds out ' +
--        ^
--core:5392:5 @send_dyn:
--    send_obj(0, @unsafeCast(Ptr[void], dst), impl_p, as[Ptr[Ptr[void]]] *meta.access(res, 'impl'))
--    ^
--core:4892:35 @send[^Dyn[Shape]]:
--            return @unsafeCast(T, @send_dyn(dst, as src))
--                                  ^
--core:8345:58 @send_args[<FuncSig>]:
--        @ptr_init(*meta.access(thread_args, param_name), @send(thread, *meta.access(*args, param_name)))
--                                                         ^
--core:8370:20 @spawn[<FuncSig>]:
--    thread_args := @send_args(thread, &args)
--                   ^
--@MainPath():20:5 main:
--_ = spawn g(^Node{v: 1}, 'a'.repeat(40), ^Fn{f: fn() -> int => k})
--    ^
