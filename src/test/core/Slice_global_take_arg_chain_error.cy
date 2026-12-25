type Box:
    xs ?[]int
global g Box = {xs: none}
g.xs = {1}
g.xs?.append(g.xs.?.span())

--cytest: error
--CompileError: The method takes `g.xs` out while it runs, so this argument cannot read `g.xs`. Read it into a local first.
--
--@MainPath():5:14:
--g.xs?.append(g.xs.?.span())
--             ^~~~~~~~~~~~~
--
