-- Tries a regular expression on text: each line that matches is shown with its matches marked, and the groups of each
-- match below it, by number and by name. A pattern that does not compile is shown with a caret under the place and
-- the reason. The text is the rest of the command line, or the lines of a file or a pipe. At a terminal with no text,
-- it asks for a pattern and text in turn (an empty pattern stops):
--   cyber examples/regex_query.cy '(?P<key>\w+)=(?P<value>\d+)' 'retries=3 timeout=250' 'none here'
--   cyber examples/regex_query.cy '\b\p{Hangul}+' < notes.txt
--   cyber examples/regex_query.cy
use os
use regex

-- The line with each match between `[` and `]`, or in reverse video at a terminal.
fn mark(line str, matches []regex.Match, terminal bool) -> str:
    open, close := if (terminal) '\e[7m' else '[', if (terminal) '\e[0m' else ']'
    out := ''
    at := 0
    for matches |m|:
        out += line[at..m.start] + open + m.text + close
        at = m.end
    return out + line[at..]

-- Prints the line with its matches marked, and the groups of each match. Returns whether the line matched.
fn query(re &regex.Regex, line str, n int, terminal bool) -> bool:
    all := re.captures_all(line)
    if all.len() == 0:
        return false
    matches := []regex.Match{}
    for all |c|:
        matches += c.get(0).?
    print('%{n.fmt(.dec, {width: 4})}: %{mark(line, matches, terminal)}')
    names := re.capture_names()
    if names.len() == 1:
        return true
    for all |c|:
        groups := []str{}
        for 1..names.len() |i|:
            label := if (names[i].len() > 0) names[i] else '%{i}'
            if c.get(i) |g|:
                groups += '%{label}=`%{g.text}`'
            else:
                groups += '%{label} unset'
        print('      %{groups.join('  ')}')
    return true

fn compile(pattern str) -> ?regex.Regex:
    var diag regex.Diag = {}
    re := regex.compile(pattern, &&diag) !else:
        eprint(pattern)
        eprint('%{' '.repeat(pattern[..diag.pos].count())}^ %{diag.msg}')
        return none
    return re

fn main() -> !void:
    args := os.args()[1..]
    terminal := os.stdout().is_terminal()
    if args.len() > 0:
        re := compile(args[0]) ?else os.exit(2)
        found := 0
        if args.len() > 1:
            for args[1..] |i, text|:
                found += if (query(&re, text, i + 1, terminal)) 1 else 0
        else:
            n := 0
            while os.read_line()! |line|:
                n += 1
                found += if (query(&re, line, n, terminal)) 1 else 0
        if found == 0:
            os.exit(1)
        return
    while os.input('Pattern: ')! |pattern|:
        if pattern.len() == 0:
            break
        re := compile(pattern) ?else continue
        text := os.input('Text: ')! ?else break
        if !query(&re, text, 1, terminal):
            print('No match.')
