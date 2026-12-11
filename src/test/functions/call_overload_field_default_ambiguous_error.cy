fn h(x ?int) -> int:
    return 1
fn h(x !int) -> int:
    return 2
fn sum(a int, b int) -> int:
    return a * 10 + b
fn sum(a str, b str) -> int:
    return 0
type Box[T Any]:
    v int = h(T(3))

-- A field default is checked for each instance, also when the literals are arguments of one overloaded call: it
-- was checked only for `Box[?int]`.
print(sum(Box[?int]{}.v, Box[int]{}.v))

--cytest: error
--CompileError: The call is ambiguous: both `fn h(?int) -> int` and `fn h(!int) -> int` match, and neither is more specific. Write `h(?int(T(3)))` or `h(as[!int] T(3))`.
--
--@MainPath():10:13:
--    v int = h(T(3))
--            ^~~~~~~
--While specializing `Box[int]` here:
--@MainPath():14:26:
--print(sum(Box[?int]{}.v, Box[int]{}.v))
--                         ^~~~~~~~
--
