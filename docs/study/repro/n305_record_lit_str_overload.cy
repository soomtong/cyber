-- N-305: `3`을 출력해야 한다. `str` 판이 `{x: 1}`을 맞지 않음으로 보지 않고 'Field `x` does not exist in `str`.'로 끝난다
type P:
    x int
fn g(a P, b ?int) -> int:
    return 3
fn g(a str, b ?int) -> int:
    return 4
print(g({x: 1}, 3))
