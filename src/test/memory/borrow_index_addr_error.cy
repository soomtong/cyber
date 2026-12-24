i := 123
elem_borrow := &i[1]

--cytest: error
--CompileError: Cannot borrow the element: its container has no `@index_addr` method.
--
--@MainPath():2:17:
--elem_borrow := &i[1]
--                ^~~~
--