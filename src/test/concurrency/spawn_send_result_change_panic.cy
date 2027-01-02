-- A result's `@send` that changes the original panics at `await` (N-303): it put a value of this thread into the
-- finished thread and freed the old one there.
type B:
    s str
type R:
    b ^B

fn (&R) @send(dst Thread) -> R:
    self.b.s = 'made on the receiver %{2}, long enough to be on the heap'
    return R{b: dst.send(&self.b)}

fn mk(n int) -> R:
    return R{b: ^B{s: 'abc%{n} and a long enough string to be on the heap'}}

r := spawn mk(1).await()
print(r.b.s)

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
