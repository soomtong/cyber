-- Translates English into Pig Latin. A word that starts with a vowel gets `way` at the end (`apple` to `appleway`).
-- Otherwise the consonants before the first vowel move to the end with `ay` (`string` to `ingstray`). `qu` moves as
-- one (`queen` to `eenquay`), and `y` is a vowel after the first letter (`rhythm` to `ythmrhay`). A capital stays at
-- the front and punctuation stays where it was. The text comes from the command line or a line at a time from a
-- terminal (an empty line stops) or a pipe:
--   cyber examples/pig_latin.cy 'The quick brown fox, yes!'
--   echo 'Hello, world' | cyber examples/pig_latin.cy
use os

fn is_vowel(c byte, first bool) -> bool:
    return switch str.ascii_lower(c):
        case 'a', 'e', 'i', 'o', 'u' => true
        case 'y' => !first
        else => false

-- The word in Pig Latin. A word with no vowel, such as `nth`, only gets `ay`.
fn pig_word(word str) -> str:
    if is_vowel(word[0], true):
        return word + 'way'
    i := 0
    while i < word.len() and !is_vowel(word[i], i == 0):
        if str.ascii_lower(word[i]) == 'q' and i + 1 < word.len() and str.ascii_lower(word[i + 1]) == 'u':
            i += 1
        i += 1
    res := word[i..] + word[..i].lower() + 'ay'
    if str.is_ascii_upper(word[0]):
        return res[..1].upper() + res[1..]
    return res

-- Each run of letters is a word. What is between them stays as it is.
fn translate(text str) -> str:
    out := ''
    i := 0
    while i < text.len():
        start := i
        while i < text.len() and str.is_ascii_alpha(text[i]):
            i += 1
        if i > start:
            out += pig_word(text[start..i])
        else:
            out += text[i..i + 1]
            i += 1
    return out

fn main() -> !void:
    args := os.args()[1..]
    for args |text|:
        print(translate(text))
    if args.len() > 0:
        return
    terminal := os.stdin().is_terminal()
    while os.input(if (terminal) 'English: ' else '')! |line|:
        if terminal and line.len() == 0:
            break
        print(translate(line))
