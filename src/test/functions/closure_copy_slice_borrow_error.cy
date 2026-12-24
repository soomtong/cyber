-- A borrow of an element of a lambda's copy of a slice blocks `append`, which can move the elements.
xs := []int{1}
f := fn() -> int:
    r := &xs[0]
    for 0..1000 |i|:
        xs.append(i)
    return r.*

--cytest: error
--CompileError: This needs exclusive access to `xs`, but another borrow of it is alive.
--
--@MainPath():6:9:
--        xs.append(i)
--        ^~
--