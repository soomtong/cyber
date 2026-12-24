use test

-- An operand that is a small constant is part of the instruction. The checks stay those of the operation.
fn arith(a int) -> []int:
    return {a - 1, a - -1, a + 32767, a - 32767, a - 32768, 7 + a, a * 3, -3 * a, a * 40000}
test.eq(true, arith(5) == []int{4, 6, 32772, -32762, -32763, 12, 15, -15, 200000})
test.eq(true, arith(-5) == []int{-6, -4, 32762, -32772, -32773, 2, -15, 15, -200000})

fn divs(a int) -> []int:
    return {a / 7, a % 7, a / -7, a % -7, a / 1, a % 1, a / 2, a % 1000000007}
test.eq(true, divs(100) == []int{14, 2, -14, 2, 100, 0, 50, 100})
test.eq(true, divs(-100) == []int{-14, -2, 14, -2, -100, 0, -50, -100})

fn shifts(a r64) -> []r64:
    return {a << 1, a << 63, a >> 1, a >> 63, a << 0}
test.eq(true, shifts(0x8000000000000003) == []r64{6, 0x8000000000000000, 0x4000000000000001, 1, 0x8000000000000003})

fn narrow(a i8, b i16, c i32) -> str:
    return '%{a - 100} %{b * 2} %{c / 3} %{c % 10}'
test.eq('-73 -600 33333 0', narrow(27, -300, 100000))

fn ends(a int) -> int:
    return a - 1
test.eq(9223372036854775806, ends(9223372036854775807))
test.eq(-9223372036854775807 - 1, ends(-9223372036854775807))

--cytest: pass
