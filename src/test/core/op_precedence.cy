use t 'test'

--|
--| Parentheses.
--|

-- Parentheses at left of binary expression.
t.eq((2 + 3) * 4, 20)

-- Parentheses at right of binary expression.
t.eq(2 * (3 + 4), 14)

-- Nested parentheses.
t.eq(2 + ((3 + 4) / 7), 3)

--|
--| Precedence=10, Bitwise and
--|

-- Bitwise and before bitwise or.
t.eq(8 || 1 && 1, 9)

-- Bitwise and before bitwise shift.
t.eq(2 && 1 << 1, 0)
t.eq(2 && (1 << 1), 2)

--|
--| Precedence=9, Bitwise or, xor
--|

-- Bitwise or before power.
t.eq(3 ** 2 || 1, 27)

-- Bitwise or before bitwise shift.
t.eq(1 || 1 << 1, 2)
t.eq(1 || (1 << 1), 3)

--|
--| Precedence=8, Power
--|

-- Power before multiplication.
t.eq(2 * 3 ** 2, 18)

-- Power before addition.
t.eq(2 + 3 ** 2, 11)

--|
--| Precedence=7, Divide, Modulus, Multiply
--|

-- Multiply before subtract, then subtract before greater comparison.
t.eq(5 > 6*1 - 3, true)

-- Multiplication before addition.
t.eq(2 + 3 * 4, 14)

-- Division before addition.
t.eq(2 + 4 / 4, 3)

-- Modulus before comparison.
t.eq(5 == 21 % 16, true)

--|
--| Precedence=6, Add, Subtract
--|

-- Add before comparison.
t.eq(5 == 2 + 3, true)

--|
--| Precedence=5, Bitwise shift
--|

-- Add, subtract, multiply and modulus before bitwise shift, on both sides.
t.eq(1 << 4 - 1, 8)
t.eq(1 + 1 << 2, 8)
t.eq(1 << 7 % 4, 8)
t.eq(256 >> 2 * 3, 4)
t.eq((1 << 4) - 1, 15)

-- Shifts are left associative.
t.eq(1 << 2 << 3, 32)
t.eq(256 >> 2 << 1, 128)

-- Bitwise shift before comparison.
t.eq(1 << 3 == 8, true)
t.eq(16 > 1 << 3, true)

-- The append operator takes the whole arithmetic expression.
seed := 12345
arr := Array[int]{}
arr << seed % 1000
arr << 2 * 3 + 1
t.eq(345, arr[0])
t.eq(7, arr[1])

--|
--| Precedence=1, Logical and.
--|

-- Logical and before or.
t.eq(true or true and false, true)

--|
--| Other tests.
--|

-- Variables and parenthesis.
time := 50
minTime := 50
timeRange := 100
t.eq(5 + 90 * (time - minTime) / timeRange, 5)

-- Left recursion with different operators.
t.eq(5 + 2 * 3 / 3, 7)

-- Two higher terms joined by a middle operator, after a lower operator.
-- The second term was parsed with the first term's operator: `2 * 3 + 4 * 5` became `((2 * 3) + 4) * 5`.
t.eq(26 == 2 * 3 + 4 * 5, true)
t.eq(1 < 2 * 3 - 4 * 5, false)
t.eq(100 == 10 * 5 + 5 * 10, true)
t.eq(true and 1 + 2 * 3 == 7, true)
t.eq(0 == 2 * 3 - 2 * 3, true)
t.eq(1 + 2 * 3 * 4 - 5, 20)
t.eq(30 == 2 * 3 + 4 * 5 + 2 * 2, true)

-- A group as the left operand, after a lower operator.
-- The group took the rest of the expression: `10 - (4) / 2 + 1` became `10 - ((4) / 2 + 1)`.
g := 10
t.eq(g - (4) / 2 + 1, 9)
t.eq(-(2) + 5, 3)
t.eq(g - (2) - 3, 5)
t.eq(1 + (2) * 3 - 4, 3)
t.eq(g - (2 + 2) < 3 and true, false)
t.eq(g - (g - 4) / 2 + 1, 8)

--cytest: pass