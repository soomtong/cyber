-- The `@send` of an element of a result vector is checked at `await` like any result (N-303): one that returns a value
-- of the finished thread panics.
type R:
    s str

fn (&R) @send(dst Thread) -> R:
    return R{s: self.s}

fn mk() -> [2]R:
    return [_]R{R{s: 'a%{1} long enough to be on the heap'}, R{s: 'b%{2}'}}

print(spawn mk().await()[0].s)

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
--@MainPath():12:7 main:
--print(spawn mk().await()[0].s)
--      ^
