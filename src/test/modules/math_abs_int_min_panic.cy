use math

_ = math.abs(int.min)

--cytest: panic
--panic: Integer overflow.
--
--[trace]
--math:141:35 abs[int]:
--                return if (x < 0) -x else x
--                                  ^
--@MainPath():3:5 main:
--_ = math.abs(int.min)
--    ^
--