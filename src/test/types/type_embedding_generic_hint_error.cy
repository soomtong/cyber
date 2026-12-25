type Box[T Any]:
    val T

fn (&Box[]) fetch() -> T:
    return self.val

type H:
    b use Box[int]

h := H{b: Box[int]{val: 1}}
print(h.fetsh())

--cytest: error
--CompileError: Cannot find the symbol `fetsh` in `H`. Did you mean `fetch`?
--
--@MainPath():11:9:
--print(h.fetsh())
--        ^~~~~
--
