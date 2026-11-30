use test

-- A closed result through a thread and its `Future`. Not on wasm, which has no threads.
type FsError error:
    case NotFound
    case PermissionDenied

-- Threads.
fn work(n int) -> FsError!int:
    if n < 0:
        return error.PermissionDenied
    return n * 2

fut := spawn work(21)
test.eq(fut.await()!, 42)
fut2 := spawn work(-1)
test.eq(fut2.await() !else 0, 0)
test.eq(type.name(type.of(fut2)), 'Future[FsError!int]')

--cytest: pass
