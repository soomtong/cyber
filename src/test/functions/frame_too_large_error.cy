fn ret() -> [8191]int:
    var a [8191]int = undef
    return a
fn g() -> int:
    var a1 [8191]int = undef
    var a2 [8191]int = undef
    var a3 [8191]int = undef
    var a4 [8191]int = undef
    var a5 [8191]int = undef
    var a6 [8191]int = undef
    var a7 [8191]int = undef
    return ret()[0] + ret()[1]
print(g())

--cytest: error
--CompileError: The function's locals and temporaries are too large. A function frame can hold at most 65535 slots of 8 bytes. Keep large data in a slice (`[]T`).
--
--@MainPath():12:12:
--    return ret()[0] + ret()[1]
--           ^~~~~
--
