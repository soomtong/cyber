use os

-- Calls four closures from a list 400,000 times. Each one captures a number.
fn make_steps() -> []Func[fn(int) -> int]:
    steps := []Func[fn(int) -> int]{}
    for 1..5 |k|:
        steps += fn(x int) -> int => x + k
    return steps

fn run(steps &[]Func[fn(int) -> int]) -> str:
    x := 0
    for 0..100000:
        for steps |step|:
            x = step(x)
    return str(x)

steps := make_steps()

var first float = 0
var best float = 0
result := ''
for 0..10 |round|:
    start := os.now()!
    result = run(&steps)
    ms := float(os.now()! - start) / 1000000
    if round == 0:
        first = ms
        best = ms
    if ms < best:
        best = ms

print('time: %{first}')
print('best: %{best}')
print(result)
