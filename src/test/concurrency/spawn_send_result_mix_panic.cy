-- The `@send` of a result that returns a value of the finished thread as it is panics at `await` (N-303): the string
-- would stay in the heap of a thread that is freed.
type R:
    s str

fn (&R) @send(dst Thread) -> R:
    return R{s: self.s}

fn mk(n int) -> R:
    return R{s: 'abc%{n} and a long enough string to be on the heap'}

r := spawn mk(1).await()
print(r.s)

--cytest: panic
--panic: A `@send` of a result kept or changed a value of the spawned thread. Send each part with `dst.send`, and change only the copy.
--
--[trace]
--core:7693:13 Future.@take_result:
--            @send_verify_result_end(self.inner.shared_state)
--            ^
--core:7674:5 Future.@receive:
--    self.@take_result()
--    ^
--core:7602:9 Future.await:
--        self.@receive()
--        ^
--@MainPath():12:6 main:
--r := spawn mk(1).await()
--     ^
