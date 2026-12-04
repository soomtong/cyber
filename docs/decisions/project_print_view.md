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
다시 대입하면 해제된 메모리를 읽는다(`&m`으로도 같다). 아래 "4. 한 호출의 빌림과 이동"은 고쳤고, 별칭 쪽은
"5. `^` · 전역 별칭"에 남았다.

## 4. 한 호출의 빌림과 이동 (2026-12-04, 고침)

`two(&m, move m)`, `two(m, move m)`(`#[view]`), `two(&h.m, move h.m)`, `w.eat(move w)`(`&` 수신자)가 통과해 호출 안에서
빌림이 옮겨진 값을 가리켰다. 반대 순서 `two(move m, &m)`은 이미 'was moved'였다. 인자 사이 검사(`ArgBorrows.check`)는
`&&` 인자의 충돌만 봤다.

결정: 빌림 인자(`&T` · `&&T` · 빌림을 담은 값)를 맞춘 뒤부터 그 호출이 끝날 때까지 주인 지역을 `Chunk.call_arg_borrows`에
둔다(`ArgBorrows.hold` · `release`). 이동(`sema_move`)은 거기 있는 지역의 관리형 값 · 필드를 옮기면 'Cannot move `m` in a call
that also borrows it: the borrow is alive until the call returns. Clone it, or make the call without the borrow.' 필드 단위가
아니라 지역 단위라 `two(&h.k, move h.m)`도 오류다(`r := &h.k` 뒤 `move h.m`이 이미 오류인 것과 같다). Rust는 필드가 다르면
받는다. 복사되는 값(`two(&xs, xs)`의 `[]int`)은 옮기지 않으므로 그대로 된다. `active_borrows`를 쓰지 않은 것은 `&&` 인자
충돌의 기존 문구('Cannot pass an exclusive borrow ...')를 지키려고.

Fable 리뷰(2026-12-04) 반영:
- 항목(`sema_borrow.HeldBorrow`)에 필드 · 원소 빌림 여부 · 수신자 · 노드를 둔다. 이동은 같은 필드(또는 전체)일 때만 오류라
  `l.all.append(move l.cur)`가 된다. 옮긴 값(`move l.cur`)은 지역을 빌리는 인자로 세지 않는다(`ArgBorrows.add`).
- 원소 빌림(`&xs[0]`, `&m['a']`)을 든 바깥 호출 안에서 그 지역의 `&&`를 만들면 오류(`sema_ex_borrow2`). 같은 호출의 인자끼리는
  기존 검사가 보므로 바깥 호출 것만 본다(`Chunk.call_arg_borrows_call`). 수신자 자리는 인자 뒤에 찾으므로 빼다.
- `==`의 왼쪽 자리(`semaEq`)와 struct 리터럴의 빌림 필드(`sema_init`)도 남은 피연산자를 분석하는 동안 든다.
- `&Dyn[T]` 타입은 `borrow_only`이고, `&T`에서 바꿀 때 주인(`parent_local`)을 잇는다. 지역에 담아도 주인을 빌린다.
- 남김: `fn f(x ??%T)`에 `5`는 'Expected type `??int`. Found `int`.'(한 겹만 감싼다, `?int(5)`는 된다).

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
