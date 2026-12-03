-- Reverses text by its runes, so a letter of several bytes such as `é` or `세` stays whole. The text comes from the
-- command line, or a line at a time from a terminal (an empty line stops) or a pipe:
--   cyber examples/reverse.cy 'Héllo, 세계!' stressed
--   echo 'A man, a plan' | cyber examples/reverse.cy
-- A rune is a code point: a letter written with a combining mark (`e` and U+0301) is two runes, and the mark moves
-- onto the letter before it.
use os

fn reverse(text str) -> str:
    var runes []r32 = {}
    for text.runes() |r|:
        runes += r
    runes.reverse()
    return str(runes)

fn main() -> !void:
    args := os.args()[1..]
    for args |text|:
        print(reverse(text))
    if args.len() > 0:
        return
    terminal := os.stdin().is_terminal()
    while os.input(if (terminal) 'Text: ' else '')! |line|:
        if terminal and line.len() == 0:
            break
        print(reverse(line))
