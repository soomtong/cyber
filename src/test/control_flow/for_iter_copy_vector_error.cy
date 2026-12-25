type T:
    v [2]int

ts := []T{{v: {1, 2}}}
for ts |t|:
    t.v[0] = 5

--cytest: error
--CompileError: `t` is a copy of the element, so this changes only the copy. Write `|&&t|` to change the elements in place, or assign the copy to a new variable.
--
--@MainPath():6:5:
--    t.v[0] = 5
--    ^~~~~~~~~~
--
