fn w(d [&const]int):
    d[0] = 9

--cytest: error
--CompileError: Can not write an element of `[&const]int`, a read only span. Take `[&]T` to write the elements.
--
--@MainPath():2:5:
--    d[0] = 9
--    ^~~~
--
