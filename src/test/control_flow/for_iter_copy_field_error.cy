type Dir:
    path str

dirs := []Dir{{path: 'a'}}
for dirs |d|:
    d.path = 'b'

--cytest: error
--CompileError: `d` is a copy of the element, so this changes only the copy. Write `|&&d|` to change the elements in place, or assign the copy to a new variable.
--
--@MainPath():6:5:
--    d.path = 'b'
--    ^~~~~~~~~~~~
--
