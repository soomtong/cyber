-- Python's `raise` says the Cyber form.
raise Exception('x')

--cytest: error
--ParseError: Cyber has no `raise`. Return a failure with `return error.Name` from a function that returns `!T`.
--
--@MainPath():2:1:
--raise Exception('x')
--^
--
