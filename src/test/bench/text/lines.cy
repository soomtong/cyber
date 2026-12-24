use os

-- Reads an access log of 20,000 lines: splits it into lines and fields, and parses two numbers per line.
fn make_log() -> str:
    lines := []str{}
    seed := 1
    for 0..20000 |i|:
        seed = seed * 16807 % 2147483647
        status := if (seed % 10 == 0) 404 else 200
        lines += 'GET /item/%{seed % 500} %{status} %{seed % 100000}'
    return lines.join('\n')

fn run(log &str) -> str:
    ok := 0
    failed := 0
    bytes := 0
    for log.split('\n') |line|:
        fields := line.split(' ')
        if int(fields[2]) == 200:
            ok += 1
            bytes += int(fields[3])
        else:
            failed += 1
    return '%{ok} %{failed} %{bytes}'

log := make_log()

var first float = 0
var best float = 0
result := ''
for 0..10 |round|:
    start := os.now()!
    result = run(&log)
    ms := float(os.now()! - start) / 1000000
    if round == 0:
        first = ms
        best = ms
    if ms < best:
        best = ms

print('time: %{first}')
print('best: %{best}')
print(result)
