# 출력은 빌리고, `for`의 커서는 `&&`, `?%T`는 값도 받는다 (2026-12-04)

상태: 구현됨. Data Structures 예제(사용자 결정 2026-12-04, "고전 자료구조 세트")에서 드러난 마찰 셋.

## 1. `print(m)`가 `Map`을 옮겼다

`Lru`(맵을 가져 복사할 수 없는 타입)를 `'%{cache}'`로 찍자 다음 반복에서 'Cannot move `cache` here' 오류가 났다.
`print(m)`도 같았다. `fn print(x %T)`가 값을 받으므로, 인자 자리의 기본 규칙대로 복사할 수 없는 변수를 옮긴다.

다른 언어와 비교하면 이렇다. Rust `println!`은 매크로라 참조를 받는다. Python · Go는 참조 의미라 문제가 없다. Zig
`std.debug.print`는 값을 복사한다. Swift `print`는 값 의미지만 CoW라 옮기지 않는다.

결정: 함수 속성 `#[view]`를 둔다. 추론 매개변수(`x %T`)에 들어오는 인자가 복사할 수 없는 변수 · 필드이면 옮기지 않고
빌려 넘긴다 (`T`는 `&Map[str, int]`). 임시값(`print(load())`)은 그대로 옮긴다. core의 `print` · `eprint` · `log` ·
`str(x)`에 붙였고, 문자열 보간도 같은 규칙으로 빌린다(`sema_expr`의 보간). `to_print_string`은 이미 borrow를 값처럼
찍는다.

한계는 둘이다.

- `str(&m)`처럼 borrow로 들어간 `Map`은 `str`이 받지 않는다(전에도 `str(m)`은 'Can not convert').
- 사용자 함수의 `#[view]`는 추론 매개변수에만 걸리고, 추론 매개변수가 없는 함수에 붙이면 조용히 무시된다.

리뷰에서 이미 있던 구멍도 확인했다. `print`가 `Map`을 빌린 동안 `text()`가 `^` · 전역 별칭으로 그 `Map`을 다시 대입하면
해제된 메모리를 읽는다. `&m`으로도 같으므로, 이번 변경은 `&` 없이 이 구멍에 닿게 했을 뿐이다. 아래 "4. 한 호출의 빌림과
이동"은 고쳤고, 별칭 쪽은 같은 날 실행 시간 검사로 막았다(`project_alias_exclusivity.md`).

## 4. 한 호출의 빌림과 이동 (2026-12-04, 고침)

한 호출에서 값을 빌리면서 옮기는 다음 꼴이 통과해, 호출 안에서 borrow가 옮겨진 값을 가리켰다.

- `two(&m, move m)`, `two(&h.m, move h.m)`
- `two(m, move m)`(`#[view]`)
- `w.eat(move w)`(`&` 수신자)

반대 순서 `two(move m, &m)`은 이미 'was moved'였다. 인자 사이 검사(`ArgBorrows.check`)는 `&&` 인자의 충돌만 봤다.

결정: borrow 인자(`&T` · `&&T` · borrow를 담은 값)를 맞춘 뒤부터 그 호출이 끝날 때까지 주인 지역 변수를
`Chunk.call_arg_borrows`에 둔다(`ArgBorrows.hold` · `release`). `sema_move`는 거기 있는 지역 변수의 관리형 값 · 필드를
옮기면 'Cannot move `m`: `m` is borrowed earlier in the same call or expression, and the borrow is alive until it ends.
Clone it, or move it in a statement of its own.' 오류를 낸다.

- 처음에는 필드 단위가 아니라 지역 변수 단위라 `two(&h.k, move h.m)`도 오류였다(`r := &h.k` 뒤 `move h.m`이 오류인 것과
  같다). 아래 리뷰 반영에서 필드 단위로 좁혀 지금은 된다. Rust도 필드가 다르면 받는다.
- 복사되는 값(`two(&xs, xs)`의 `[]int`)은 옮기지 않으므로 그대로 된다.
- `active_borrows`를 쓰지 않은 것은 `&&` 인자 충돌의 기존 문구('Cannot pass an exclusive borrow ...')를 지키기 위해서다.

Fable 리뷰(2026-12-04)에서 다음을 반영했다.

- 항목(`sema_borrow.HeldBorrow`)에 필드, 원소 borrow인지 여부, 수신자, 노드를 둔다. move는 같은 필드(또는 전체)일 때만
  오류라 `l.all.append(move l.cur)`가 된다. 옮긴 값(`move l.cur`)은 지역 변수를 빌리는 인자로 세지
  않는다(`ArgBorrows.add`).
- 원소 borrow(`&xs[0]`, `&m['a']`)를 든 바깥 호출 안에서 그 지역 변수의 `&&`를 만들면 오류다(`sema_ex_borrow2`). 같은
  호출의 인자끼리는 기존 검사가 보므로 바깥 호출 것만 본다(`Chunk.call_arg_borrows_call`). 수신자 자리는 인자 뒤에
  찾으므로 뺀다.
- `==`의 왼쪽 자리(`semaEq`)와 struct 리터럴의 borrow 필드(`sema_init`)도 남은 피연산자를 분석하는 동안 항목으로 든다.
- `&Dyn[T]` 타입은 `borrow_only`이고, `&T`에서 바꿀 때 주인(`parent_local`)을 잇는다. 지역 변수에 담아도 주인을 빌린다.
- 남긴 것: `fn f(x ??%T)`에 `5`를 넘기면 'Expected type `??int`, found `int`.'이다(한 겹만 감싼다, `?int(5)`는 된다).

## 2. `for`가 커서를 `&`로 넘겼다

`for`는 `iterable.iterator()`로 커서를 얻고 `iterable.next(&cursor)`를 부른다(매뉴얼은 `Iterator` trait의 `next()`라고
잘못 적고 있었다). 커서가 `?^Node`이면 `&`로 빌려서는 바꿀 수 없다. 커서는 루프만 보는 숨은 지역 변수라, `next`의 둘째
매개변수가 `&&S`이면 exclusive borrow로 넘긴다. `int` 커서(`next(idx &int)`)는 그대로다. 매뉴얼의 설명을 실제 프로토콜로
고쳤다.

## 3. `?^Node[%T]` 매개변수에 `^Node[int]`

비제네릭 `?^Node` 매개변수는 `^Node`를 받아 감싸는데, 제네릭 `?%T` 추론은 'Expected template `Option`. Found
`Ref`.'였다. 이제 `inferCtArgs`의 `.option_type`이 옵션이 아닌 인자에서 자식 패턴을 그 타입과 맞추고, 값은 기존 fit이
감싼다.

오버로드: 이것만 하면 `fn shape(x ?%T)` · `fn shape(x []%T)`에서 `shape({1, 2})`가 옵션 판을 골랐다. 리뷰가 짚었고
`infer_param_overload_form.cy`가 잡았다. 그래서 오버로드된 함수(`soft` 추론)의 `?%T`는 전처럼 옵션만 받는다.

오류 문구도 하나 바뀌었다. 함수 타입 반환의 `fn(T) -> ?%U`에 `float`을 돌려주는 함수를 넘기면 'Expected type
`fn(int) -> ?float`. Found `fn(int) -> float`.'이다(전에는 'Expected template `Option`. Found `Float`.').
