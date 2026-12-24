-- N-186: `2`를 출력해야 한다. 값이 실행 시간에 정해지는 인자는 `%T type` 오버로드에서 바로 'Cannot find the symbol `s`.'가 된다
fn g(%T type, x T) -> int:
    return 1
fn g(a str, b ?int) -> int:
    return 2
fn w() -> int:
    s := 'ab'
    return g(s, 3)
print(w())
