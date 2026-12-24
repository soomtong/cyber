-- A dropped value says the statement to write.
xs := []str{'a', 'b'}
while xs.len() > 1:
    xs.pop()
print(xs.len())

--cytest: error
--CompileError: A value of the type `?str` is not used. Write `_ = xs.pop()` to drop it.
--
--@MainPath():4:5:
--    xs.pop()
--    ^~~~~~~~
--