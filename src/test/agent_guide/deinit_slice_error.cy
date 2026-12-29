-- docs/agent-guide.md: a list copies its elements, so it cannot hold a type with a `@deinit` and no `@copy`.
type R:
    id int
fn (&R) @deinit():
    pass

xs := []R{}

--cytest: error
--CompileError: A slice `[]R` copies its elements, so the element type `R` cannot be `NoCopy`. `R` has a `@deinit` and no `@copy`: give it a `@copy`, or use `Array[R]`, which moves the elements.
--
--@MainPath():7:7:
--xs := []R{}
--      ^~~
--
