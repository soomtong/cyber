-- A lambda that captures a local past the first 32768 slots of the frame: the closure names a captured register in
-- 15 bits, so it is a compile error (it captured another register before).
type Fn0 = fn() -> int

fn mk() -> Func[Fn0]:
    var a0 [8000]int = [8000]int(0)
    var a1 [8000]int = [8000]int(0)
    var a2 [8000]int = [8000]int(0)
    var a3 [8000]int = [8000]int(0)
    var a4 [8000]int = [8000]int(0)
    n := ^(41 + a0[5] + a1[5] + a2[5] + a3[5] + a4[5])
    return fn() -> int => n.* + 1

g := mk()
print(g())

--cytest: error
--CompileError: A lambda can capture only the locals in the first 32768 slots of a function frame. Keep large data in a slice (`[]T`).
--
--@MainPath():12:17:
--    return fn() -> int => n.* + 1
--                ^~~~~~~~~~~~~~~~~
--
