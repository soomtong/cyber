use test

-- A range case can start below zero (N-93: `-5` in a range bound was parsed as an unsigned literal), and a narrow
-- control takes the whole range of its type. The bounds of an `r64` are `r64` values, compared without a sign: `-5` does
-- not fit one, and `0xffff_ffff_ffff_ffff` is its largest.

fn sign(n int) -> int:
    switch n:
        case -100..-1: return -1
        case 0: return 0
        case 1..100: return 1
        else: return 9

fn narrow(n i8) -> int:
    switch n:
        case -128..-1: return -1
        case 0..126: return 0
        case 127..127: return 1
        else: return 9

fn byte_kind(b r8) -> int:
    switch b:
        case 0..127: return 0
        case 128..255: return 1
        else: return 9

fn word_kind(w r64) -> int:
    switch w:
        case 0..0x7fff_ffff_ffff_ffff: return 0
        case 0x8000_0000_0000_0000..0xffff_ffff_ffff_ffff: return 1
        else: return 9

fn nonzero(w r64) -> int:
    switch w:
        case 1..0xffff_ffff_ffff_ffff: return 1
        else: return 0

test.eq(sign(-50), -1)
test.eq(sign(-1), -1)
test.eq(sign(0), 0)
test.eq(sign(100), 1)
test.eq(sign(-101), 9)
test.eq(narrow(-128), -1)
test.eq(narrow(-1), -1)
test.eq(narrow(5), 0)
test.eq(narrow(127), 1)
test.eq(byte_kind(3), 0)
test.eq(byte_kind(200), 1)
test.eq(word_kind(5), 0)
test.eq(word_kind(0xffff_ffff_ffff_fffe), 1)
test.eq(nonzero(0), 0)
test.eq(nonzero(0xffff_ffff_ffff_ffff), 1)
--cytest: pass
