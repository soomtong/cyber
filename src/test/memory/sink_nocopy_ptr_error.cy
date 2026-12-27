type Foo:
    with NoCopy
    a int
type Box:
    f Foo
fn eatf(sink f Foo) -> int:
    return f.a
p := ^Box{f: Foo{a: 3}}
_ = eatf(p.f)

--cytest: error
--CompileError: Cannot copy `Foo`: the type implements `NoCopy`.
--
--@MainPath():9:10:
--_ = eatf(p.f)
--         ^~~
--
