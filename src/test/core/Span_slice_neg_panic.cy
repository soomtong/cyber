a := Array[int]{1, 2, 3}
s := a[..]
_ = s[-1..]

--cytest: panic
--panic: The index -1 is out of bounds.
--
--[trace]
--@MainPath():3:5 main:
--_ = s[-1..]
--    ^
--