-- The type behind a trait object is known only at runtime: one that cannot be sent panics at `spawn`, also after the
-- arguments before it were sent.
type Shape trait:
    fn area() -> int

type Res:
    with NoCopy
    fd int

fn (&Res) @deinit():
    pass

-- A box of a type with `@deinit` and no `@send` cannot be sent.
type Fn:
    with Shape
    r ^Res

fn (&Fn) area() -> int:
    return self.r.fd

type Node:
    v int

fn g(n ^Node, s str, x ^Dyn[Shape]) -> int:
    return n.v + s.len() + x.area()

_ = spawn g(^Node{v: 1}, 'a'.repeat(40), ^Fn{r: ^Res{fd: 3}})

--cytest: panic
--panic: Expected sendable: `Fn`. A trait object `^Dyn[...]` or a closure holds it, so `spawn` finds out only at runtime that it cannot send it.
--
--[trace]
--core:5535:9 @sendObject[Fn]:
--        panic('Expected sendable: `' + type.name(T) + '`. A trait object `^Dyn[...]` or a closure holds it, so ' +
--        ^
--core:5478:5 @send_dyn:
--    send_obj(0, @unsafeCast(Ptr[void], dst), impl_p, as[Ptr[Ptr[void]]] *meta.access(res, 'impl'))
--    ^
--core:4917:35 @send[^Dyn[Shape]]:
--            return @unsafeCast(T, @send_dyn(dst, as src))
--                                  ^
--core:8512:58 @send_args[<FuncSig>]:
--        @ptr_init(*meta.access(thread_args, param_name), @send(thread, *meta.access(*args, param_name)))
--                                                         ^
--core:8537:20 @spawn[<FuncSig>]:
--    thread_args := @send_args(thread, &args)
--                   ^
--@MainPath():27:5 main:
--_ = spawn g(^Node{v: 1}, 'a'.repeat(40), ^Fn{r: ^Res{fd: 3}})
--    ^
