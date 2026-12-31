-- N-304: `4`를 출력해야 한다. 지역 변수가 같은 이름의 전역 `const`를 가리면 컴파일 시간 매개변수가 `const`를 읽어 `5`가 된다
const s = 5
fn g(%N int, x int) -> int:
    return N
fn f() -> int:
    s := 'abcd'
    return g(s, 3)
print(f())
