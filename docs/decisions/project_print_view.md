# 출력은 빌리고, `for`의 커서는 `&&`, `?%T`는 값도 받는다 (2026-12-04)

상태: 구현됨. Data Structures 예제(사용자 결정 2026-12-04, "고전 자료구조 세트")에서 드러난 마찰 셋.

## 1. `print(m)`가 `Map`을 옮겼다

`Lru`(맵을 가져 복사할 수 없는 타입)를 `'%{cache}'`로 찍자 다음 반복에서 'Cannot move `cache` here'. `print(m)`도 같았다:
`fn print(x %T)`가 값을 받아 복사할 수 없는 변수를 옮긴다(인자 자리의 기본 규칙).

비교: Rust `println!`은 매크로라 참조를 받는다. Python · Go는 참조 의미라 문제가 없다. Zig `std.debug.print`는 값 복사.
Swift `print`는 값 의미지만 CoW라 옮기지 않는다.

결정: 함수 속성 `#[view]`. 추론 매개변수(`x %T`)에 들어오는 인자가 복사할 수 없는 변수 · 필드이면 옮기지 않고 빌려 넘긴다
(`T`는 `&Map[str, int]`). 임시값(`print(load())`)은 그대로 옮긴다. core의 `print` · `eprint` · `log` · `str(x)`에 붙였고,
문자열 보간도 같은 규칙으로 빌린다(`sema_expr`의 보간). `to_print_string`은 이미 빌림을 값처럼 찍는다.

한계: `str(&m)`처럼 빌림으로 들어간 `Map`은 `str`이 받지 않는다(전에도 `str(m)`은 'Can not convert'). 사용자 함수의
`#[view]`는 추론 매개변수에만 걸리고, 추론 매개변수가 없는 함수에 붙이면 조용히 무시된다.

이미 있던 구멍(리뷰에서 확인, 이번 변경이 `&` 없이 닿게 했을 뿐): `print`가 빌린 `Map`을 `^` · 전역 별칭으로 `text()` 도중
다시 대입하면 해제된 메모리를 읽는다(`&m`으로도 같다). 한 호출에서 빌림과 이동이 같이 오는 `two(m, move m)`도
`two(&m, move m)`처럼 통과한다. 빌림 검사기가 호출 인자 사이의 충돌을 보지 않는 탓으로, 따로 고친다.

## 2. `for`가 커서를 `&`로 넘겼다

`for`는 `iterable.iterator()`로 커서를 얻고 `iterable.next(&cursor)`를 부른다(매뉴얼은 `Iterator` trait의 `next()`라고
잘못 적고 있었다). 커서가 `?^Node`이면 공유 빌림으로는 바꿀 수 없다. 커서는 루프만 보는 숨은 지역이라 `next`의 둘째
매개변수가 `&&S`이면 배타 빌림으로 넘긴다. `int` 커서(`next(idx &int)`)는 그대로. 매뉴얼의 설명을 실제 프로토콜로 고쳤다.

## 3. `?^Node[%T]` 매개변수에 `^Node[int]`

비제네릭 `?^Node` 매개변수는 `^Node`를 받아 감싸는데, 제네릭 `?%T` 추론은 'Expected template `Option`. Found `Ref`.'였다.
`inferCtArgs`의 `.option_type`이 옵션이 아닌 인자에서 자식 패턴을 그 타입과 맞추고, 값은 기존 fit이 감싼다.

오버로드: 이것만 하면 `fn shape(x ?%T)` · `fn shape(x []%T)`에서 `shape({1, 2})`가 옵션 판을 골랐다(리뷰가 짚은 것,
`infer_param_overload_form.cy`가 잡음). 그래서 오버로드된 함수(`soft` 추론)의 `?%T`는 전처럼 옵션만 받는다. 함수 타입
반환의 `fn(T) -> ?%U`에 `float`을 돌려주는 함수를 넘기면 오류 문구가 'Expected type `fn(int) -> ?float`. Found
`fn(int) -> float`.'로 바뀌었다(전에는 'Expected template `Option`. Found `Float`.').
