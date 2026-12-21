-- The element stays borrowed through the iteration: the list can not change under it.
xs := []int{1, 2}
for xs |&&x|:
    xs = xs + {x.*}

--cytest: error
--CompileError: Cannot borrow `xs`. There is an active exclusive borrow to it.
--
--@MainPath():4:10:
--    xs = xs + {x.*}
--         ^~
--
