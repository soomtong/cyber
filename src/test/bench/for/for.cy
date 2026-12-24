use os

fn run() -> str:
    arr := Array[int]{}
    for 0..1000000 |i|:
        arr.append(i)
    sum := 0
    for arr |i|:
        sum += i
    return str(sum)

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
