use os

-- Appends 50,000 times to one string with `+=`, which copies the string each time in Cyber and Lua. build.cy covers the
-- way to do it well: collect the pieces and join them.
fn run() -> str:
    text := ''
    for 0..50000 |i|:
        text += 'x'
        if i % 80 == 79:
            text += '\n'
    return '%{text.len()} %{text.count('\n')}'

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
