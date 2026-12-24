use os

-- Splits a text into 200,000 words, 5,000 of them different, counts each word, and groups the counts in a map with
-- `int` keys. The split is part of the work: a runtime that keeps the hash in a string must compute it each time.
fn make_text() -> str:
    words := []str{}
    seed := 1
    for 0..200000:
        seed = seed * 16807 % 2147483647
        words += 'word%{seed % 5000}'
    return words.join(' ')

fn run(text &str) -> str:
    counts := Map[str, int]{}
    for text.split(' ') |word|:
        counts.get_or_put(word, 0).* += 1
    by_count := Map[int, int]{}
    for counts |entry|:
        by_count.get_or_put(entry.value, 0).* += 1
    sum := 0
    for by_count |entry|:
        sum += entry.key * entry.value
    return '%{counts.size()} %{by_count.size()} %{sum}'

text := make_text()

var first float = 0
var best float = 0
result := ''
for 0..10 |round|:
    start := os.now()!
    result = run(&text)
    ms := float(os.now()! - start) / 1000000
    if round == 0:
        first = ms
        best = ms
    if ms < best:
        best = ms

print('time: %{first}')
print('best: %{best}')
print(result)
