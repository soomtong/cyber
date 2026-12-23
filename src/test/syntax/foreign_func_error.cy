-- `func` of older Cyber and Go says the Cyber form.
func f():
    pass

--cytest: error
--ParseError: Cyber has no `func`. Declare a function with `fn name(a int) -> int:`.
--
--@MainPath():2:1:
--func f():
--^
--
