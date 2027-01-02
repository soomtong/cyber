-- A result's `@send` that keeps a value of the finished thread in a global panics at `await` (N-303), even though the
-- value that it returns is clean.
type R:
    s str

global keep str = ''

fn (&R) @send(dst Thread) -> R:
    keep = self.s
    return R{s: dst.send(&self.s)}

fn mk(n int) -> R:
    return R{s: 'abc%{n} and a long enough string to be on the heap'}

r := spawn mk(1).await()
print(r.s)
print(keep)

--cytest: panic
--panic: A `@send` of a result kept or changed a value of the spawned thread. Send each part with `dst.send`, and change only the copy.
--
--[trace]
--core:7704:13 Future.@take_result:
--            @send_verify_result_end(self.inner.shared_state)
--            ^
--core:7685:5 Future.@receive:
--    self.@take_result()
--    ^
--core:7613:9 Future.await:
--        self.@receive()
--        ^
--@MainPath():15:6 main:
--r := spawn mk(1).await()
--     ^
