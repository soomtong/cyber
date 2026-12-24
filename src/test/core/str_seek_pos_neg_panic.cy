s := 'héllo'
_ = s.seek_pos(-1)

--cytest: panic
--panic: The rune index -1 is out of bounds.
--
--[trace]
--@MainPath():2:5 main:
--_ = s.seek_pos(-1)
--    ^
--