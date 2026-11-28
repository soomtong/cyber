-- Spells out a number in English: 1234567 is "one million two hundred thirty-four thousand five hundred sixty-seven".
-- Every `int` works, from -9,223,372,036,854,775,808 to 9,223,372,036,854,775,807, and digits after a point are
-- read one by one ("three point one four"). The numbers come from the command line, or from a prompt at a terminal
-- or a pipe, one on each line:
--   cyber examples/number_names.cy 1234567 -40 3.14
--   cyber examples/number_names.cy
use os

const Ones = [_]str{'zero', 'one', 'two', 'three', 'four', 'five', 'six', 'seven', 'eight', 'nine', 'ten',
    'eleven', 'twelve', 'thirteen', 'fourteen', 'fifteen', 'sixteen', 'seventeen', 'eighteen', 'nineteen'}
const Tens = [_]str{'', '', 'twenty', 'thirty', 'forty', 'fifty', 'sixty', 'seventy', 'eighty', 'ninety'}
-- The name of each group of three digits, from the right. `int.max` has 19 digits, so 7 groups.
const Scales = [_]str{'', 'thousand', 'million', 'billion', 'trillion', 'quadrillion', 'quintillion'}

-- 1 to 999: "seven", "forty-two", "three hundred five".
fn below_thousand(n int) -> str:
    var words []str = {}
    if n >= 100:
        words += Ones[n / 100] + ' hundred'
    rest := n % 100
    if rest >= 20:
        words += if (rest % 10 == 0) Tens[rest / 10] else Tens[rest / 10] + '-' + Ones[rest % 10]
    else rest > 0:
        words += Ones[rest]
    return words.join(' ')

-- The words for the digits of a whole number without its sign, `digits` as `str(n)` writes them. They are taken from
-- the text in groups of three, so `int.min`, whose magnitude does not fit in an `int`, needs no special case.
fn whole_name(digits str) -> str:
    if digits == '0':
        return 'zero'
    var groups []str = {}
    end := digits.len()
    scale := 0
    while end > 0:
        start := if (end >= 3) end - 3 else 0
        group := int.parse(digits[start..end]) !else 0
        if group > 0:
            name := below_thousand(group)
            groups += if (scale == 0) name else name + ' ' + Scales[scale]
        end = start
        scale += 1
    -- The groups were found from the right.
    groups.reverse()
    return groups.join(' ')

-- The words for `text`, a whole number with an optional `-` and digits after a point, or `none` after saying what
-- is wrong with it.
fn number_name(text str) -> ?str:
    t := text.trim()
    point := t.index('.') ?else t.len()
    whole_text := t[..point]
    n := int.parse(whole_text) !else |err|:
        if err == error.Overflow:
            eprint('`%{t}` is past the range of an `int`, %{int.min.fmt(.dec, {sep=','})} to %{int.max.fmt(.dec, {sep=','})}.')
        else:
            eprint('`%{t}` is not a number.')
        return none
    digits := str(n)
    -- `-0.5` has a sign that `int.parse` drops with the zero.
    negative := n < 0 or whole_text.starts_with('-')
    if n < 0:
        digits = digits[1..]
    name := whole_name(digits)
    if point < t.len():
        fraction := t[point + 1..]
        if fraction.len() == 0:
            eprint('`%{t}` has no digits after the point.')
            return none
        var words []str = {name, 'point'}
        for fraction |i, c|:
            if !str.is_ascii_digit(c):
                -- `c` is one byte. The whole letter starts there: `é` is two bytes.
                eprint('`%{t}` has `%{fraction.rune_str_at(i)}` after the point, which is not a digit.')
                return none
            words += Ones[int(c - '0')]
        name = words.join(' ')
    return if (negative) 'minus ' + name else name

fn show(text str) -> bool:
    name := number_name(text) ?else return false
    print('%{text.trim()}: %{name}')
    return true

fn main() -> !void:
    args := os.args()[1..]
    ok := true
    if args.len() > 0:
        for args |arg|:
            ok = show(arg) and ok
    else:
        while os.input('Number: ')! |line|:
            if line.trim().len() == 0:
                break
            ok = show(line) and ok
    if !ok:
        os.exit(1)
