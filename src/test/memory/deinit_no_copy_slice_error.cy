-- A list copies its elements, so it cannot hold a type that is `NoCopy` through a member with a `@deinit` and no
-- `@copy` (N-260).
type R:
    n int
fn (&R) @deinit():
    pass

type W:
    r R

xs := []W{}

--cytest: error
--CompileError: A slice `[]W` copies its elements, so the element type `W` cannot be `NoCopy`. `R` has a `@deinit` and no `@copy`: give it a `@copy`, or use `Array[W]`, which moves the elements.
--
--@MainPath():11:7:
--xs := []W{}
--      ^~~
--
