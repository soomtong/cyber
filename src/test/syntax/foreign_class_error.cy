-- Python's `class` says the Cyber form.
class P:
    name str

--cytest: error
--ParseError: Cyber has no `class`. Declare a type with `type Name:` and fields such as `name str` below it.
--
--@MainPath():2:1:
--class P:
--^
--
