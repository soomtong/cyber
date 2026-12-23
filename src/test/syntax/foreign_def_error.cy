-- Python's `def` says the Cyber form.
def f(x):
    return x

--cytest: error
--ParseError: Cyber has no `def`. Declare a function with `fn name(a int) -> int:`.
--
--@MainPath():2:1:
--def f(x):
--^
--
