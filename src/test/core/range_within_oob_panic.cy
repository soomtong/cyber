r := (1..6).within(5)

--cytest: panic
--panic: Out of bounds index: 6
--
--[trace]
--core:216:5 panic_oob:
--    panic('Out of bounds index: %{x}')
--    ^
--core:6388:9 Range.within:
--        panic_oob(end)
--        ^
--@MainPath():1:6 main:
--r := (1..6).within(5)
--     ^
