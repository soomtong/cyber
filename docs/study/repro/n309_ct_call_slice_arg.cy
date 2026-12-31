-- N-309: `2`를 출력해야 한다. 결과가 `int`인 컴파일 시간 호출에 slice 리터럴을 넘기면 상수의 문구 'A slice cannot be a constant, ...'로 끝난다
fn h(a []str) -> int:
    return a.len()
const CA = h([]str{'a', 'b'})
print(CA)
