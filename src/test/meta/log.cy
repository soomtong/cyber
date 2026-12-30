use t 'test'
use meta

-- `meta.log` with a string at the top level of a file. The string was released twice,
-- which ended the compiler with a double free.
#meta.log('top level')
#meta.log(123)

-- Each width prints its value as `print` does: `-5 0x9 -3 0xc é 😀` (N-281).
#meta.log(i16(-5))
#meta.log(r16(9))
#meta.log(i8(-3))
#meta.log(r64(12))
#meta.log(byte(0xe9))
#meta.log(r32(0x1F600))

#name := 'ct var'
#meta.log(name)

fn inside() -> int:
    #meta.log('in a function')
    #meta.log(true)
    return 1

t.eq(1, inside())

--cytest: pass