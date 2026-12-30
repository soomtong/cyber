r := (1..6).within(5)

--cytest: panic
--panic: The index 6 is out of bounds.
--
--[trace]
--core:260:5 panic_oob:
--    panic('The index %{x} is out of bounds.')
--    ^
--core:7376:9 Range.within:
--        panic_oob(end)
--        ^
--@MainPath():1:6 main:
--r := (1..6).within(5)
--     ^
