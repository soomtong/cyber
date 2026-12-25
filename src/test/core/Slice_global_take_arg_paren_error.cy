global g []int = {1}
(
    g).append(g.span())

--cytest: error
--CompileError: The method takes `(
--    g)` out while it runs, so this argument cannot read `g`. Read it into a local first.
--
--@MainPath():3:15:
--    g).append(g.span())
--              ^~~~~~~~
--
