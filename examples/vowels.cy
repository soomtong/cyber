-- Counts the vowels of English text, in all and each one, upper and lower case together. The text comes from the
-- command line, or all of stdin from a pipe or a terminal (end it with Ctrl-D):
--   cyber examples/vowels.cy 'The quick brown fox jumps over the lazy dog'
--   cyber examples/vowels.cy < README.md
use os

const Vowels = [_]byte{'a', 'e', 'i', 'o', 'u'}

fn main() -> !void:
    args := os.args()[1..]
    text := if (args.len() > 0) args.join(' ') else os.read_stdin()!
    counts := [Vowels.len()]int(0)
    for text |c|:
        if Vowels.index(str.ascii_lower(c)) |i|:
            counts[i] += 1
    total := 0
    for counts |n|:
        total += n
    print('%{total} %{if (total == 1) 'vowel' else 'vowels'}')
    for 0..Vowels.len() |i|:
        print('  %{Vowels[i]}  %{counts[i].fmt(.dec, {width: 5})}')
