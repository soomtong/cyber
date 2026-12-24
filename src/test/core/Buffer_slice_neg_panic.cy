b := Buffer[int](2, 7)
_ = b[-1..]

--cytest: panic
--panic: The index -1 is out of bounds.
--
--[trace]
--@MainPath():2:5 main:
--_ = b[-1..]
--    ^
--