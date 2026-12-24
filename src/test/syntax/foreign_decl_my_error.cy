-- `my` of older Cyber is a declaration keyword from another language.
my x = 1

--cytest: error
--ParseError: Cyber has no `my`. Declare a variable with `x := 1`, or `var x int = 1` for a type.
--
--@MainPath():2:1:
--my x = 1
--^
--
