-- A product with a constant is checked in the width of its type.
fn twice(a i8) -> i8:
    return 2 * a
_ = twice(63)
_ = twice(64)

--cytest: panic
--panic: Integer overflow.
--
--[trace]
--@MainPath():3:12 twice:
--    return 2 * a
--           ^
--@MainPath():5:5 main:
--_ = twice(64)
--    ^
--