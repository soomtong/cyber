type Base:
    a int

fn (&Base) twice() -> int:
    return self.a * 2

type Mid:
    b use Base

type H:
    m use Mid

h := H{m: Mid{b: Base{a: 1}}}
print(h.twise())

--cytest: error
--CompileError: Cannot find the symbol `twise` in `H`. Did you mean `twice`?
--
--@MainPath():14:9:
--print(h.twise())
--        ^~~~~
--
