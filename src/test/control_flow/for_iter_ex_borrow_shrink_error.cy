-- The element stays borrowed to the end of the body, also after its last use.
xs := []int{1, 2, 3}
for xs |&&x|:
    print(x.*)
    xs = {}

--cytest: error
--CompileError: Expected exclusive access. There is another active borrow to `xs`.
--
--@MainPath():5:5:
--    xs = {}
--    ^~~~~~~
--
