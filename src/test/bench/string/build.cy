use os

-- Makes 50,000 strings with interpolation and joins them. append.cy covers `+=` on one string.
fn run() -> str:
    parts := []str{}
    for 0..50000 |i|:
        parts += 'item %{i} of %{i % 7}'
    joined := parts.join(', ')
    return '%{joined.len()} %{joined.count('7')}'

var first float = 0
var best float = 0
result := ''
for 0..10 |round|:
    start := os.now()!
    result = run()
    ms := float(os.now()! - start) / 1000000
    if round == 0:
        first = ms
        best = ms
    if ms < best:
        best = ms

print('time: %{first}')
print('best: %{best}')
print(result)
