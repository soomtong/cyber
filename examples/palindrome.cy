-- Tells whether text is a palindrome, which is the same when it is read backward. Only letters and digits count, in any
-- script, and case does not matter: `A man, a plan, a canal: Panama!` and `다시 합창합시다` are palindromes. For text that
-- is not one, it shows the longest part that is, found by growing a palindrome around each center. The text comes from
-- the command line, or a line at a time from a terminal (an empty line stops) or a pipe:
--   cyber examples/palindrome.cy 'A man, a plan, a canal: Panama!' 'Was it a car or a cat I saw?' 'banana'
--   printf 'racecar\nÉté\n' | cyber examples/palindrome.cy
use os

-- The letters and digits of the text in lower case, with the byte where each one starts.
type Letters:
    runes []r32
    at    []int

fn letters(text str) -> Letters:
    res := Letters{runes: {}, at: {}}
    pos := 0
    for text.runes() |r|:
        if r.is_letter() or r.is_digit():
            res.runes += r.lower()
            res.at += pos
        pos += r.len_utf8()
    return res

fn is_palindrome(rs []r32) -> bool:
    for 0..rs.len() / 2 |i|:
        if rs[i] != rs[rs.len() - 1 - i]:
            return false
    return true

-- The first and last index of the longest palindrome in `rs`. Each center is a letter, for an odd length, or the
-- gap after it, for an even one.
fn longest(rs []r32) -> [2]int:
    best := [2]int{0, 0}
    for 0..rs.len() * 2 - 1 |c|:
        lo, hi := c / 2, (c + 1) / 2
        while lo >= 0 and hi < rs.len() and rs[lo] == rs[hi]:
            lo, hi = lo - 1, hi + 1
        if hi - lo - 2 > best[1] - best[0]:
            best = {lo + 1, hi - 1}
    return best

fn check(text str):
    ls := letters(text)
    if ls.runes.len() == 0:
        print('`%{text}` has no letters.')
    else is_palindrome(ls.runes):
        print('`%{text}` is a palindrome.')
    else:
        span := longest(ls.runes)
        end := ls.at[span[1]] + text.rune_at(ls.at[span[1]]).len_utf8()
        print('`%{text}` is not a palindrome. Its longest one is `%{text[ls.at[span[0]]..end]}`.')

fn main() -> !void:
    args := os.args()[1..]
    for args |text|:
        check(text)
    if args.len() > 0:
        return
    terminal := os.stdin().is_terminal()
    while os.input(if (terminal) 'Text: ' else '')! |line|:
        if terminal and line.len() == 0:
            break
        check(line)
