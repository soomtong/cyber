use os

-- The longest Collatz sequence below 30,000. An odd number is always followed by an even one, but after an
-- even number either can come. That is the hard case for a JIT that compiles one path.
fn run() -> str:
    longest := 0
    longest_start := 0
    total := 0
    for 1..30000 |start|:
        n := start
        steps := 0
        while n != 1:
            if n % 2 == 0:
                n = n / 2
            else:
                n = n * 3 + 1
            steps += 1
        total += steps
        if steps > longest:
            longest = steps
            longest_start = start
    return '%{longest_start} %{longest} %{total}'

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
