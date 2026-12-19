use test

-- `==` of two calls that do not return: the left panics, the right is not reached.

fn both(on bool) -> bool:
    if on:
        return panic('left') == panic('right')
    return false

test.eq(both(false), false)
_ = both(true)

--cytest: panic
--panic: left
--
--[trace]
--@MainPath():7:16 both:
--        return panic('left') == panic('right')
--               ^
--@MainPath():11:5 main:
--_ = both(true)
--    ^
