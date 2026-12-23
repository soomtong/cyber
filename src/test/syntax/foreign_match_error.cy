-- `match` says the Cyber form.
x := 1
match x:
    1 => print(1)

--cytest: error
--ParseError: Cyber has no `match`. Write `switch x:` with a `case value:` line for each case.
--
--@MainPath():3:1:
--match x:
--^
--
