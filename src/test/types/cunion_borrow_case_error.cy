type U cunion:
    case r &int
    case w i64

u := U.w(0)

--cytest: error
--CompileError: A `cunion` type cannot contain the borrow type `&int`. Use `Ptr[T]`.
--
--@MainPath():2:12:
--    case r &int
--           ^~~~
--@MainPath():1:1:
--type U cunion:
--^~~~~~~~~~~~~~
--
