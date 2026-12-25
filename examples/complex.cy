-- Complex number algebra: addition, multiplication, negation and inversion, each in its own function, with
-- subtraction and division made from pairs of them. Two numbers come from the command line, or a few examples
-- are shown:
--   cyber examples/complex.cy 3+4i 1-2i
--   cyber examples/complex.cy -i 2.5
--   cyber examples/complex.cy
use os
use math

type Complex:
    with Display
    re float
    im float

fn add(a Complex, b Complex) -> Complex:
    return {re: a.re + b.re, im: a.im + b.im}

-- (a + bi)(c + di) = (ac - bd) + (ad + bc)i, since i^2 = -1.
fn mul(a Complex, b Complex) -> Complex:
    return {re: a.re * b.re - a.im * b.im, im: a.re * b.im + a.im * b.re}

fn neg(a Complex) -> Complex:
    return {re: -a.re, im: -a.im}

-- 1 / (a + bi) = (a - bi) / (a^2 + b^2). Zero has no inverse.
fn inv(a Complex) -> ?Complex:
    d := a.re * a.re + a.im * a.im
    if d == 0.0:
        return none
    return Complex{re: a.re / d, im: -a.im / d}

fn sub(a Complex, b Complex) -> Complex:
    return add(a, neg(b))

fn div(a Complex, b Complex) -> ?Complex:
    return mul(a, inv(b) ?else return none)

-- The operators read as the functions above.
fn (Complex) `+`(b Complex) -> Complex:
    return add(self, b)

fn (Complex) `-`(b Complex) -> Complex:
    return sub(self, b)

fn (Complex) `*`(b Complex) -> Complex:
    return mul(self, b)

fn (Complex) `-`() -> Complex:
    return neg(self)

fn (Complex) conj() -> Complex:
    return {re: self.re, im: -self.im}

-- The distance from 0 and the angle from the positive real axis, in degrees.
fn (Complex) abs() -> float:
    return math.hypot(self.re, self.im)

fn (Complex) arg() -> float:
    return math.rad_to_deg(math.atan2(self.im, self.re))

-- Up to 6 significant digits, and `-0.0` as `0.0`.
fn num_text(x float) -> str:
    if x == 0.0:
        return '0.0'
    return x.fmt({digits: 6})

-- `3.0+4.0i`, `3.0-4.0i`, `-i`, `2.5`, `0.0`.
fn (&Complex) text() -> str:
    if self.im == 0.0:
        return num_text(self.re)
    im := switch self.im:
        case 1.0 => 'i'
        case -1.0 => '-i'
        else => num_text(self.im) + 'i'
    if self.re == 0.0:
        return im
    if self.im > 0.0:
        return num_text(self.re) + '+' + im
    return num_text(self.re) + im

-- A number such as `3`, `-2.5`, `4i`, `i`, `-i`, `3+4i` or `1.5-2i`, or `none` after saying what is wrong with it.
fn parse_complex(text str) -> ?Complex:
    t := text.trim()
    -- The sign that starts the imaginary part: the last `+` or `-` after the first character that is not part of
    -- an exponent (`1e-3`).
    split := -1
    for 1..t.len() |i|:
        c := t[i]
        if (c == '+' or c == '-') and t[i - 1] != 'e' and t[i - 1] != 'E':
            split = i
    if !t.ends_with('i'):
        if split >= 0:
            eprint('`%{t}` has two parts, but the second does not end with `i`.')
            return none
        re := float.parse(t) !else:
            eprint('`%{t}` is not a number.')
            return none
        return Complex{re: re, im: 0.0}
    re_text := if (split >= 0) t[..split] else ''
    im_text := if (split >= 0) t[split..t.len() - 1] else t[..t.len() - 1]
    re := 0.0
    if re_text.len() > 0:
        re = float.parse(re_text) !else:
            eprint('`%{re_text}` in `%{t}` is not a number.')
            return none
    -- `i` alone is 1i.
    im := switch im_text:
        case '', '+' => 1.0
        case '-' => -1.0
        else => float.parse(im_text) !else:
            eprint('`%{im_text}` in `%{t}` is not a number.')
            return none
    return Complex{re: re, im: im}

-- The text of the result `c`, or the reason when it is `none` (the inverse of 0).
fn or_none(c ?Complex) -> str:
    if c |v|:
        return str(v)
    return 'none: 0 has no inverse'

fn show(a Complex, b Complex):
    print('a = %{a}, b = %{b}')
    print('  a + b = %{add(a, b)}')
    print('  a * b = %{mul(a, b)}')
    print('     -a = %{neg(a)}')
    print('    1/a = %{or_none(inv(a))}')
    print('  a - b = %{sub(a, b)}   (a + -b)')
    print('  a / b = %{or_none(div(a, b))}   (a * 1/b)')
    print('    |a| = %{num_text(a.abs())}, arg a = %{num_text(a.arg())}°, conj a = %{a.conj()}')
    -- The operators give the same numbers as the functions.
    agree := a + b == add(a, b) and a - b == sub(a, b) and a * b == mul(a, b) and -a == neg(a)
    print('  The operators %{if (agree) 'agree' else 'differ'}.')

fn main():
    args := os.args()[1..]
    if args.len() == 0:
        show({re: 3.0, im: 4.0}, {re: 1.0, im: -2.0})
        print('')
        show({re: 0.0, im: 1.0}, {re: 0.0, im: 1.0})
        print('')
        show({re: 0.0, im: 0.0}, {re: 2.0, im: 0.0})
        return
    if args.len() != 2:
        eprint('Give two numbers such as `3+4i 1-2i`, or nothing for examples.')
        os.exit(1)
    a := parse_complex(args[0]) ?else os.exit(1)
    b := parse_complex(args[1]) ?else os.exit(1)
    show(a, b)
