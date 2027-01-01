-- A result whose trait object holds a type that cannot be sent panics where it is taken.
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

fn make() -> ^Dyn[Shape]:
    return ^Fn{r: ^Res{fd: 3}}

_ = spawn make().await()

--cytest: panic
--panic: Expected sendable: `Fn`. A trait object `^Dyn[...]` or a closure holds it, so `spawn` finds out only at runtime that it cannot send it.
--
--[trace]
--core:5520:9 @sendObject[Fn]:
--        panic('Expected sendable: `' + type.name(T) + '`. A trait object `^Dyn[...]` or a closure holds it, so ' +
--        ^
--core:5220:17 @send_verify_managed[^Dyn[Shape]]:
--                send_obj(1, none, impl_p, impl_p)
--                ^
--core:5159:9 @send_verify[^Dyn[Shape]]:
--        @send_verify_managed(p)
--        ^
--core:7676:13 Future.@take_result:
--            @send_verify(res)
--            ^
--core:7661:5 Future.@receive:
--    self.@take_result()
--    ^
--core:7589:9 Future.await:
--        self.@receive()
--        ^
--@MainPath():23:5 main:
--_ = spawn make().await()
--    ^
