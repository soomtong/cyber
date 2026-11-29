-- A borrow of an element of a lambda's copy of a slice blocks `append`, which can move the elements.
xs := []int{1}
f := fn() -> int:
    r := &xs[0]
    for 0..1000 |i|:
        xs.append(i)
    return r.*

--cytest: error
--CompileError: Expected exclusive access. There is another active borrow to `xs`.
--
--@MainPath():6:9:
--        xs.append(i)
--        ^~
--