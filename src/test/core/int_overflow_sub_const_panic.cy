-- `a - 1` adds a constant and overflows like a subtraction.
fn dec(a int) -> int:
    return a - 1
_ = dec(-9223372036854775807 - 1)

--cytest: panic
--panic: Integer overflow.
--
--[trace]
--@MainPath():3:12 dec:
--    return a - 1
--           ^
--@MainPath():4:5 main:
--_ = dec(-9223372036854775807 - 1)
--    ^
--