-- The element stays borrowed to the end of the body, also after its last use.
xs := []int{1, 2, 3}
for xs |&&x|:
    print(x.*)
    xs = {}

--cytest: error
--CompileError: This needs exclusive access to `xs`, but another borrow of it is alive.
--
--@MainPath():5:5:
--    xs = {}
--    ^~~~~~~
--
