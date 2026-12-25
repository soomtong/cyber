-- Counts the lines, words, runes and bytes of files or stdin, as `wc` does, and lists the words used most. A word is
-- a run of letters, digits and `'` in any script, compared in lower case. Give `-top=N` for the number of words to
-- list (10 by default, 0 for none):
--   cyber examples/word_count.cy README.md docs/docs.md
--   cyber examples/word_count.cy -top=5 < README.md
use os

type Counts:
    lines int
    words int
    runes int
    bytes int

fn (&&Counts) add(o Counts):
    self.lines += o.lines
    self.words += o.words
    self.runes += o.runes
    self.bytes += o.bytes

fn (&Counts) row(name str) -> str:
    return '%{self.lines.fmt(.dec, {width: 8})}%{self.words.fmt(.dec, {width: 8})}%{self.runes.fmt(.dec, {width: 9})}%{self.bytes.fmt(.dec, {width: 9})} %{name}'

-- Returns the counts of `text` and adds each word of it to `freq`.
fn count(text str, freq &&Map[str, int]) -> Counts:
    res := Counts{lines: text.count('\n'), words: 0, runes: text.count(), bytes: text.len()}
    var word []r32 = {}
    for text.runes() |r|:
        if r.is_letter() or r.is_digit() or (r == '\'' and word.len() > 0):
            word += r.lower()
            continue
        if word.len() > 0:
            freq.get_or_put(str(word).trim_right('\''), 0).* += 1
            res.words += 1
            word = {}
    if word.len() > 0:
        freq.get_or_put(str(word).trim_right('\''), 0).* += 1
        res.words += 1
    return res

type WordCount:
    word str
    n    int

fn main() -> !void:
    var top int = 10
    paths := []str{}
    for os.args()[1..] |a|:
        if a.starts_with('-top='):
            top = int.parse(a[5..]) !else:
                eprint('`%{a}` needs a whole number, such as `-top=5`.')
                os.exit(1)
        else:
            paths += a
    freq := Map[str, int]{}
    total := Counts{lines: 0, words: 0, runes: 0, bytes: 0}
    if paths.len() == 0:
        total = count(os.read_stdin()!, &&freq)
        print(total.row(''))
    for paths |p|:
        text := os.read_file(p) !else |err|:
            eprint('%{p}: %{err}')
            continue
        c := count(text, &&freq)
        print(c.row(p))
        total.add(c)
    if paths.len() > 1:
        print(total.row('total'))
    if top <= 0 or freq.size() == 0:
        return
    words := []WordCount{}
    for freq |e|:
        words += WordCount{word: e.key, n: e.value}
    words.sort(|a, b| a.n > b.n or (a.n == b.n and a.word < b.word))
    print('')
    for words[..min(top, words.len())] |w|:
        print('%{w.n.fmt(.dec, {width: 8})} %{w.word}')
