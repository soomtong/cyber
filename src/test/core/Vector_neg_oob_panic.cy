arr := [3]int{1, 2, 3}
res := arr[-1]

--cytest: panic
--panic: The index -1 is out of bounds.
--
--[trace]
--@MainPath():2:8 main:
--res := arr[-1]
--       ^
--