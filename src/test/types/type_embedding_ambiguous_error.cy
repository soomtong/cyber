type A:
    x int

type B:
    x int

type S:
    a use A
    b use B

s := S{a: A{x: 1}, b: B{x: 2}}
print(s.x)

--cytest: error
--CompileError: `x` is ambiguous: the embedded fields `a` and `b` both have it. Access it through one of them.
--
--@MainPath():12:9:
--print(s.x)
--        ^
--
