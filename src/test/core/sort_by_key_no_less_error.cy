type C struct:
    n int

cs := []C{C{n: 2}, C{n: 1}}
cs.sort_by_key(|c| c)

--cytest: error
--CompileError: The key type `C` of `sort_by_key` has no `<` operator.
--
--core:2525:9:
--        meta.error('The key type `' + type.name(K) + '` of `sort_by_key` has no `<` operator.')
--        ^~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~
--While specializing `[&]C.sort_by_key[C]` here:
--core:2171:5:
--    self.span().sort_by_key(key)
--    ^~~~~~~~~~~~~~~~~~~~~~~~~~~~
--While specializing `[]C.sort_by_key[C]` here:
--@MainPath():5:1:
--cs.sort_by_key(|c| c)
--^~~~~~~~~~~~~~~~~~~~~
--
