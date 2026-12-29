use nd
v := nd.zeros(3)
if v == v:
    print('same')

--cytest: error
--CompileError: Expected type `bool`, found `Nd[bool, 1]`.
--
--@MainPath():3:4:
--if v == v:
--   ^~~~~~
--