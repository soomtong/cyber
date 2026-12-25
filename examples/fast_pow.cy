-- Computes a^b with O(log b) multiplications instead of b - 1, by squaring: the bits of b, from the highest, say
-- whether to multiply by a after each squaring. 3^13 with 13 = 0b1101 is ((3^2 * 3)^2)^2 * 3: 3 squarings and
-- 2 multiplications. One function does it for an `int`, for a number of any size and modulo m. The numbers come from
-- the command line, or from prompts at a terminal or a pipe:
--   cyber examples/fast_pow.cy 3 13
--   cyber examples/fast_pow.cy 2 1000
--   cyber examples/fast_pow.cy 3 1000000 1000000007
--   cyber examples/fast_pow.cy
use os
use math

-- 7^10000 has 8,451 digits.
const MaxBigExp = 10_000
-- Two numbers below m multiply to less than `int.max`.
const MaxModulus = 3_037_000_499

-- `base^exp` for `exp` of 1 or more, with only `mul`. After the highest bit of `exp`, each bit squares the result,
-- and a bit of 1 multiplies it by `base` too.
fn power[T Any](base T, exp int, mul Func[fn(T, T) -> T]) -> T:
    result := base
    for bit_len(exp) - 1..>0 |i|:
        result = mul(result, result)
        if ((exp >> (i - 1)) && 1) == 1:
            result = mul(result, base)
    return result

fn bit_len(n int) -> int:
    len := 0
    while (n >> len) > 0:
        len += 1
    return len

fn popcount(n int) -> int:
    count := 0
    for 0..bit_len(n) |i|:
        count += (n >> i) && 1
    return count

-- A whole number of any size, as limbs of 9 decimal digits, the lowest first.
type Big:
    with Display
    limbs []int

const LimbBase = 1_000_000_000

fn Big::of(n int) -> Big:
    var limbs []int = {}
    rest := n
    while:
        limbs += rest % LimbBase
        rest /= LimbBase
        if rest == 0:
            return {limbs: limbs}

-- Long multiplication. A limb times a limb, plus a limb and a carry, stays below 2 * 10^18.
fn (&Big) times(other &Big) -> Big:
    var limbs []int = {}
    for 0..self.limbs.len() + other.limbs.len():
        limbs += 0
    for self.limbs |i, x|:
        carry := 0
        for other.limbs |j, y|:
            t := limbs[i + j] + x * y + carry
            limbs[i + j] = t % LimbBase
            carry = t / LimbBase
        limbs[i + other.limbs.len()] += carry
    while limbs.len() > 1 and limbs.last() == 0:
        _ = limbs.pop()
    return {limbs: limbs}

fn (&Big) text() -> str:
    -- The highest limb as it is, each lower one with its leading zeros.
    var parts []str = {str(self.limbs.last())}
    for 1..self.limbs.len() |i|:
        parts += self.limbs[self.limbs.len() - 1 - i].fmt(.dec, {pad: '0', width: 9})
    return parts.join('')

fn (&Big) digit_count() -> int:
    return str(self).len()

fn grouped(n int) -> str:
    return n.fmt(.dec, {sep: ','})

-- `1 squaring`, `3 squarings`.
fn times_text(n int, word str) -> str:
    return if (n == 1) '1 %{word}' else '%{n} %{word}s'

-- `3`, or `(-3)` so that `(-3)^2` is not read as -(3^2).
fn base_text(a int) -> str:
    return if (a < 0) '(%{a})' else '%{a}'

-- The whole number in `text` from `low` to `high`, or `none` after saying what is wrong with it.
fn parse_int(what str, text str, low int, high int) -> ?int:
    n := int.parse(text.trim()) !else:
        eprint('The %{what} `%{text.trim()}` is not a whole number.')
        return none
    if n < low or n > high:
        eprint('Choose the %{what} from %{grouped(low)} to %{grouped(high)}.')
        return none
    return n

-- a^b, exactly. An `int` holds it when b * log2|a| is below 63, with a margin for the rounding of the logarithm.
fn show_power(a int, b int):
    if b == 0 or a == 0 or a == 1 or a == -1 or float(b) * math.log2(math.abs(float(a))) < 62.9:
        r := if (b == 0) 1 else power[int](a, b, |x, y| x * y)
        print('%{base_text(a)}^%{b} = %{r}')
        return
    if b > MaxBigExp:
        eprint('%{a}^%{b} needs more than an `int`. Choose b up to %{grouped(MaxBigExp)}, or give a modulus.')
        os.exit(1)
    big := power[Big](Big.of(math.abs(a)), b, |x, y| x.times(&y))
    sign := if (a < 0 and b % 2 == 1) '-' else ''
    print('%{base_text(a)}^%{b} = %{sign}%{big}')
    print('%{grouped(big.digit_count())} digits, past the range of an `int`.')

fn show_mod_power(a int, b int, m int):
    -- `%` keeps the sign of `a`, so a negative base is moved up into 0 to m - 1.
    base := ((a % m) + m) % m
    r := if (b == 0) 1 % m else power[int](base, b, |x, y| x * y % m)
    print('%{base_text(a)}^%{b} mod %{m} = %{r}')

fn main() -> !void:
    args := os.args()[1..]
    texts := if (args.len() > 0) args else ask()!
    if texts.len() < 2 or texts.len() > 3:
        eprint('Give a and b, and a modulus m if you like: `3 13` or `3 1000000 1000000007`.')
        os.exit(1)
    a := parse_int('base a', texts[0], -1_000_000_000, 1_000_000_000) ?else os.exit(1)
    b := parse_int('exponent b', texts[1], 0, int.max) ?else os.exit(1)
    if texts.len() == 3:
        m := parse_int('modulus m', texts[2], 1, MaxModulus) ?else os.exit(1)
        show_mod_power(a, b, m)
    else:
        show_power(a, b)
    if b >= 2:
        squarings, mults := bit_len(b) - 1, popcount(b) - 1
        print('%{b} = 0b%{b.fmt(.bin)}: %{times_text(squarings, 'squaring')} and %{times_text(mults, 'multiplication')}, where multiplying %{grouped(b - 1)} times would do.')

-- a, b and m from prompts. An empty modulus leaves it out.
fn ask() -> ![]str:
    a := os.input('a = ')! ?else return {}
    b := os.input('b = ')! ?else return {}
    var texts []str = {a, b}
    m := os.input('m (Enter for none) = ')! ?else return texts
    if m.trim().len() > 0:
        texts += m
    return texts
