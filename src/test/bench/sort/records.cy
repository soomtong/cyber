use os

-- Sorts 20,000 records by score, the highest first, and then by name. Every comparison calls a function of the script.
type Record:
    name  str
    score int

fn make_records() -> []Record:
    res := []Record{}
    seed := 1
    for 0..20000 |i|:
        seed = seed * 16807 % 2147483647
        res += Record{name: 'user%{seed}', score: seed % 100}
    return res

fn run(records &[]Record) -> str:
    sorted := []Record{}
    for records |r|:
        sorted += r
    sorted.sort(|a, b| a.score > b.score or (a.score == b.score and a.name < b.name))
    return '%{sorted[0].name} %{sorted[10000].name} %{sorted[19999].name}'

records := make_records()

var first float = 0
var best float = 0
result := ''
for 0..10 |round|:
    start := os.now()!
    result = run(&records)
    ms := float(os.now()! - start) / 1000000
    if round == 0:
        first = ms
        best = ms
    if ms < best:
        best = ms

print('time: %{first}')
print('best: %{best}')
print(result)
