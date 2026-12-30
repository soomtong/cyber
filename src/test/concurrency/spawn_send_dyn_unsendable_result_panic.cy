-- A result whose trait object holds a type that cannot be sent panics where it is taken.
type Shape trait:
    fn area() -> int

type Fn:
    with Shape
    f Func[fn() -> int]

fn (&Fn) area() -> int:
    return self.f()

fn make() -> ^Dyn[Shape]:
    return ^Fn{f: fn() -> int => 3}

_ = spawn make().await()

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
--core:7537:27 Future.@take_result:
--        self.inner.data = @send(@cur_thread(), res)
--                          ^
--core:7526:5 Future.@receive:
--    self.@take_result()
--    ^
--core:7463:9 Future.await:
--        self.@receive()
--        ^
--@MainPath():15:5 main:
--_ = spawn make().await()
--    ^
