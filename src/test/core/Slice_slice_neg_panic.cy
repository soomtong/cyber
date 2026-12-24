a := []int{1, 2, 3}
_ = a[-1..2]

--cytest: panic
--panic: The index -1 is out of bounds.
--
--[trace]
--@MainPath():2:5 main:
--_ = a[-1..2]
--    ^
--