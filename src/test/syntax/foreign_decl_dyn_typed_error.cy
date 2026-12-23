-- A typed declaration of a variable named `dyn` is not the `dyn` of older Cyber.
dyn str = 'a'

--cytest: error
--ParseError: To declare a typed variable, write `var dyn str = 'a'`.
--
--@MainPath():2:1:
--dyn str = 'a'
--^
--
