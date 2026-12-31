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
--core:5470:9 @sendObject[Fn]:
--        panic('Expected sendable: `' + type.name(T) + '`. A trait object `^Dyn[...]` or a closure holds it, so ' +
--        ^
--core:5413:5 @send_dyn:
--    send_obj(0, @unsafeCast(Ptr[void], dst), impl_p, as[Ptr[Ptr[void]]] *meta.access(res, 'impl'))
--    ^
--core:4892:35 @send[^Dyn[Shape]]:
--            return @unsafeCast(T, @send_dyn(dst, as src))
--                                  ^
--core:7608:27 Future.@take_result:
--        self.inner.data = @send(@cur_thread(), res)
--                          ^
--core:7597:5 Future.@receive:
--    self.@take_result()
--    ^
--core:7534:9 Future.await:
--        self.@receive()
--        ^
--@MainPath():23:5 main:
--_ = spawn make().await()
--    ^
