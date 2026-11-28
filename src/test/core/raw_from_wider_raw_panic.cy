r := r32(0x100)
_ = byte(r)

--cytest: panic
--panic: Lossy conversion to `byte`.
--
--[trace]
--core:489:25 Raw.@init:
--                        panic('Lossy conversion to `%{type.name(Self)}`.')
--                        ^
--@MainPath():2:5 main:
--_ = byte(r)
--    ^
--