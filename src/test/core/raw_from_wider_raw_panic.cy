r := r32(0x100)
_ = byte(r)

--cytest: panic
--panic: The conversion to `byte` would lose data.
--
--[trace]
--core:595:25 Raw.@init:
--                        panic('The conversion to `%{type.name(Self)}` would lose data.')
--                        ^
--@MainPath():2:5 main:
--_ = byte(r)
--    ^
--