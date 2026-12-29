-- A type that implements `NoCopy` cannot get a `@copy`, so the message of a list of it does not offer one, also when the
-- type has a `@deinit` (N-260).
type T:
    with NoCopy
    n int
fn (&T) @deinit():
    pass

xs := []T{}

--cytest: error
--CompileError: A slice `[]T` copies its elements, so the element type `T` cannot be `NoCopy`. Use `Array[T]`, which moves them.
--
--@MainPath():9:7:
--xs := []T{}
--      ^~~
--
