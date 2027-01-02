-- A box of the finished thread in a result is found too, also one too big for a slot of a heap page (N-303).
type Big:
    a int
    b int
    c int
    d int
    e int
    f int
    g int
    h int
    i int
    j int
    k int
    l int

type R:
    b ^Big

fn (&R) @send(dst Thread) -> R:
    return R{b: self.b}

fn mk(n int) -> R:
    return R{b: ^Big{a: n, b: 0, c: 0, d: 0, e: 0, f: 0, g: 0, h: 0, i: 0, j: 0, k: 0, l: 0}}

print(spawn mk(1).await().b.a)

--cytest: panic
--panic: A `@send` of a result kept or changed a value of the spawned thread. Send each part with `dst.send`, and change only the copy.
--
--[trace]
--core:7695:13 Future.@take_result:
--            @send_verify_result_end(self.inner.shared_state)
--            ^
--core:7676:5 Future.@receive:
--    self.@take_result()
--    ^
--core:7604:9 Future.await:
--        self.@receive()
--        ^
--@MainPath():25:7 main:
--print(spawn mk(1).await().b.a)
--      ^
