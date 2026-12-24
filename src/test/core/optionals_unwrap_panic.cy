a := ?int(none)
b := a.?

--cytest: panic
--panic: Expected a value with the choice tag `1`, found `0`.
--
--[trace]
--@MainPath():2:6 main:
--b := a.?
--     ^
--