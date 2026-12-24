a := Array[int]{1, 2, 3}
a.remove(3)

--cytest: panic
--panic: The index 3 is out of bounds.
--
--[trace]
--@MainPath():2:1 main:
--a.remove(3)
--^
--