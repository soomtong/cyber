type T:
    items []int

ts := []T{{items: {1}}}
for ts |t|:
    t.items = t.items + {3}

--cytest: error
--CompileError: `t` is a copy of the element, so this changes only the copy. Write `|&&t|` to change the elements in place, or assign the copy to a new variable.
--
--@MainPath():6:5:
--    t.items = t.items + {3}
--    ^~~~~~~~~~~~~~~~~~~~~~~
--
