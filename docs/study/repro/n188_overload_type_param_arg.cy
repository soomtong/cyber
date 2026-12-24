-- N-188: `type`을 출력해야 한다. 타입 매개변수를 오버로드된 템플릿에 넘기면 'cannot be expanded here' 오류가 된다
fn g(%T type, x int) -> str:
    return 'type'
fn g(a str, b ?int) -> str:
    return a
fn wrap(%T type) -> str:
    return g(T, 1)
print(wrap(int))
