use os

fn fib(n int) -> int:
    if n < 2:
        return n
    return fib(n - 1) + fib(n - 2)

fn run() -> str:
    return str(fib(30))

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
