-- N-308: `4`를 두 번 출력해야 한다. 컴파일 시간 호출에서 문자열 식 인자로 추론한 템플릿이 `Box[EvalStr]`이 되어 `Box[str]`에 맞지 않는다
type Box[T Any]:
    v T
fn mk(x %T) -> Box[T]:
    return Box[T]{v: x}
fn g(a Box[str], b ?int) -> int:
    return a.v.len()
print(g(mk('abc' + 'd'), 1))
const CE = g(mk('abc' + 'd'), 1)
print(CE)
