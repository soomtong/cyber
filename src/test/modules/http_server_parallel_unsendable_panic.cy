-- A handler of `serve_parallel` that captured what cannot be sent panics when the server starts, not at its first
-- request.
use http_server
use net

stop := ^FutureResolver.new(void)
handler := fn(req &http_server.Request) -> !http_server.Response:
    stop.complete()
    return http_server.text('ok')
http_server.serve_parallel(net.listen('127.0.0.1', 0)!, handler, {})!

--cytest: panic
--panic: Expected sendable: `FutureResolver[void]`. A trait object `^Dyn[...]` or a closure holds it, so `spawn` finds out only at runtime that it cannot send it.
--
--[trace]
--core:5520:9 @sendObject[FutureResolver[void]]:
--        panic('Expected sendable: `' + type.name(T) + '`. A trait object `^Dyn[...]` or a closure holds it, so ' +
--        ^
--core:5493:13 @send_func:
--            send_obj(0, @unsafeCast(Ptr[void], dst), slot, as[Ptr[Ptr[void]]] (slots.buf + i))
--            ^
--core:4905:47 @send[Func[fn(&Request) -> !Response]]:
--                return @unsafeCast(T, as[int] @send_func(dst, (as[Ptr[Ptr[void]]] src).*, type.id(T)))
--                                              ^
--core:8497:58 @send_args[<FuncSig>]:
--        @ptr_init(*meta.access(thread_args, param_name), @send(thread, *meta.access(*args, param_name)))
--                                                         ^
--core:8522:20 @spawn[<FuncSig>]:
--    thread_args := @send_args(thread, &args)
--                   ^
--http_server:301:6 serve_parallel:
--    (spawn probe(handler)).await()
--     ^
--@MainPath():10:1 main:
--http_server.serve_parallel(net.listen('127.0.0.1', 0)!, handler, {})!
--^
