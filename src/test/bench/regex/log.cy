use os
use regex

-- Matches 5,000 log lines with a regular expression and adds up a captured number.
fn make_lines() -> []str:
    lines := []str{}
    seed := 1
    for 0..5000 |i|:
        seed = seed * 16807 % 2147483647
        lines += '10.0.0.%{seed % 250} - - "GET /item/%{i} HTTP/1.1" %{if (seed % 10 == 0) 404 else 200} %{seed % 9999}'
    return lines

fn run(lines &[]str, re &regex.Regex) -> str:
    ok := 0
    bytes := 0
    for lines |line|:
        m := re.captures(line) ?else continue
        if m[3] == '200':
            ok += 1
            bytes += int(m[4])
    return '%{ok} %{bytes}'

lines := make_lines()
re := regex.compile(`^(\S+) - - "(?:GET|POST) (\S+) [^"]*" (\d+) (\d+)$`)!

var first float = 0
var best float = 0
result := ''
for 0..10 |round|:
    start := os.now()!
    result = run(&lines, &re)
    ms := float(os.now()! - start) / 1000000
    if round == 0:
        first = ms
        best = ms
    if ms < best:
        best = ms

print('time: %{first}')
print('best: %{best}')
print(result)
