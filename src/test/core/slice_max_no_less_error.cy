type P:
    x int

ps := []P{{x: 1}}
print(ps.max_by_key(|p| p))

--cytest: error
--CompileError: The key type `P` of `max_by_key` has no `<` operator.
--
--core:2546:9:
--        meta.error('The key type `' + type.name(K) + '` of `max_by_key` has no `<` operator.')
--        ^~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~
--While specializing `[&]P.max_by_key[P]` here:
--core:2148:12:
--    return self.span().max_by_key(key)
--           ^~~~~~~~~~~~~~~~~~~~~~~~~~~
--While specializing `[]P.max_by_key[P]` here:
--@MainPath():5:7:
--print(ps.max_by_key(|p| p))
--      ^~~~~~~~~~~~~~~~~~~~
--
