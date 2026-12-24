# `Array`는 복사할 수 없는 원소를 담는다: 옮겨 넣고, 빌려 읽고, 빌려 순회한다 (2026-11-11)

상태: 구현됨. 발견 이슈 F-26의 남은 것. 사용자 결정(2026-11-11): "암묵적 복사는 없고, 이동과 빌림은 이미 있는 문법 그대로 쓴다."

## 배경

`Array[R]`(`R`은 `with NoCopy`, 또는 `NoCopy` 멤버를 가진 struct, 또는 `Array` 자신)은 `Array[R]{}`부터 컴파일되지 않았다.
템플릿 인스턴스의 메서드는 이름으로 처음 찾을 때 그 이름의 오버로드가 모두 컴파일되는데, 그 가운데 원소를 복사하는 것이 있으면
'Cannot copy `R`, type implements `NoCopy`.'가 core.cy 안을 가리켰다. 배열의 배열(`Array[Array[int]]`)도 같은 이유로 못 썼다.

## 결정

언어의 기존 규칙 셋을 그대로 연장한다.

- `NoCopy` 값은 복사되지 않고 옮겨진다. 변수나 그 멤버에서 읽어 복사가 일어날 자리(인자, 초기값, 대입, 리터럴의 필드 · 원소)에
  두면 `move`를 적은 것처럼 옮겨지고, 그 뒤 변수를 쓰면 이동한 자리를 짚는 오류다(0.4.17부터. 이 결정 당시에는 `g := f`가
  복사 오류였고 `move`를 적어야 했다).
- 임시 값은 주인이 없어 그냥 옮겨진다(`Box[R]{x=R{id=7}}`, `a.append(R{id=1})`).
- 빌림은 `&`로 드러낸다(`case .a |&a|:`, `&a[i]`).

그래서:

1. 리터럴은 원소를 옮겨 받는다. `Array[R]{R{id=1}, R{id=2}}`. 변수는 `Array[R]{x}`(`Array[R]{move x}`와 같다)로 옮겨지고,
   그 뒤 `x`를 쓰면 '`x` was moved at 6:15. Borrow it with `&x` or clone it to use it here.'다.
2. `a[i]`를 값으로 쓰면(`x := a[0]`) 복사 오류다. 원소는 배열 밖으로 옮겨지지 않는다. `&a[i]`로 빌리거나 `a[i].id`처럼 멤버를
   읽는다. 자동 빌림은 넣지 않는다(같은 식이 원소 타입에 따라 복사도 되고 빌림도 되면 복사 · 이동 · 빌림을 식의 모양으로 드러내는
   규칙과 어긋난다).
3. `for a |r|`는 복사 오류 그대로다. `for a |&r|`(`for a |i, &r|`)가 빌림으로 순회한다. `case .a |&a|:`와 같은 모양이다.
   복사할 수 있는 원소에서도 쓸 수 있고 순회마다 복사 · 파괴가 없다.

## 구현

- 조건부 메서드: 원소를 복사하는 `Array` 메서드에 `#[cond=type.is_copyable(T)]`(F-91이 만든 수단). `append(span)` ·
  `append(arr)` · `<<`의 같은 둘 · `@init(n, val)` · `clone` · `contains` · `index` · `join` · `last` · `pop` · `size_up` ·
  `set_last`. `NoCopy` 원소에서 부르면 'Cannot find the symbol `last` in `Array[R]`.'가 사용자 줄을 가리킨다.
  `join`은 원소마다 `str(x)`로 복사한다.
  `@index`(값 반환)와 `next`에는 붙이지 않았다. 그래야 `x := a[0]` · `for a |r|`의 오류가 'Cannot copy ...'로 남는다.
- `pop`의 힌트(`sema_hint.suggestMember`): 원소가 복사 불가인 `Array`에서 `pop`을 찾지 못하면
  '`pop` would copy the element out, and `R` cannot be copied. Borrow an element with `&xs[i]` or `for xs |&e|:`, and
  remove it with `remove(i)`.'를 붙인다. 옛 힌트 'Use `last()` and `remove(i)`.'는 `Array.pop`이 없던 때의 것이고,
  지금은 `last`와 `remove`가 모두 있는 타입에만 붙는다(`Map.remove`는 키를 받으므로 `Map`에는 힌트가 없다).
- `sort(less)` · `reverse`: `Span`의 구현(`Array` · `Slice`가 `self[0..]` · `span()`으로 넘긴다)이 `#if type.is_copyable(T)`로
  가른다. 복사할 수 있으면 예전 그대로(삽입 정렬, 임시 값으로 맞바꿈). 복사 불가면 원소를 빌려 비교하고 바이트를 맞바꿔
  옮긴다(`swap_bytes`, 인접 맞바꿈 삽입 정렬이라 안정 정렬). 비교 함수 타입 `LessFn[T]`는
  `if (type.is_copyable(T)) LessValFn[T] else LessBorrowFn[T]`(`fn(T, T) -> bool`과 `fn(&T, &T) -> bool`. 파서가
  `if` 식의 갈래에 함수 타입을 바로 받지 못해 별칭을 둘 둔다)라 람다는 그대로 `|x, y| x.id < y.id`로 쓰고,
  이름 있는 함수는 `fn by_id(a &R, b &R) -> bool`로 쓴다. 복사할 수 있는 원소의 코드와 시그니처는 바뀌지 않는다.
- 인자 없는 `sort()`(`Array` · `Span`)는 `#[cond=meta.has_decl(T, '<')]`. `NoCopy` 원소에서도 `<`가 있으면 된다(2026-11-29).
  빌린 원소의 비교(`|a, b| a < b`에서 `a` · `b`가 `&R`)는 `self`를 빌림으로 받는 `<` 메서드를 찾고, 오른쪽도 빌려 넘긴다
  (`sema_expr.opMethodSym` · `semaOpMethod`). 복사할 수 없는 타입의 비교 연산자는 빌림으로만 선언할 수 있어
  (`module.checkCompareMethod`, 'The comparison operator `<` must borrow its operands, ...') `sort()`의 본문이 core 안에서
  실패하지 않는다. `<`가 없는 원소의 `a.sort()`는 사용자 줄에서
  'Expected `2` arguments, found `1`, when calling the function `fn sort(&Array[R], &OpaqueFunc[fn(&R, &R) -> bool]) -> void`.'다.
- `sort_by_key(key)`: 복사할 수 없는 원소면 `key`가 `fn(&T) -> K`다(`#[cond=!type.is_copyable(T)]`인 오버로드). 키를 한 번씩
  모아 두고 원소와 키를 같이 맞바꾼다. `project_sort_closures.md`.
- vector: `[N]R`은 원소의 `no_copy`를 물려받는다(`sema_type.resolveVectorType` · `resolvePartialVectorType`, 2026-11-29).
  전에는 `w := v`가 원소를 비트 복사해 `@deinit`이 원소마다 여러 번 돌았다(F-233).
- `<<`(val T)는 `move val`로 넘긴다. `NoCopy`에서는 `append` 오버로드가 하나라 `Self.append[0]`을 쓸 수 없어 `#if`로 가른다.
- `@set_index`: `NoCopy`면 `self.buf[idx] = move val`(옛 원소 파괴 뒤 새 값 이동).
- 리터럴: 컴파일러는 원소를 숨은 지역 `_vec`(`Vector[N, T]`)에 만들고 `@init_sequence(init [&]T)`에 span으로 넘긴다.
  원소 타입이 복사 불가면 `sema_call_init_span`이 호출 뒤 `_vec`를 `.dead`로 표시해 원소를 파괴하지 않고,
  `Array.@init_sequence`는 `@memcpy`로 바이트를 가져온다(`ensure_cap`의 이동과 같은 방식).
  약속: 복사할 수 없는 원소의 `@init_sequence` · `@init_record`는 넘겨받은 원소를 가져간다. 복사하는 구현은 어차피 컴파일되지 않는다.
- 빌림 순회: `for` 문의 each가 `&이름`이면 `next` 대신 `next_borrow(idx &int) -> scope ?&T`를 부르고 캡처는 `&T`다.
  `Array` · `Slice`에 구현. 없는 타입은 '`Map[str, int]` cannot be iterated by borrow. It has no `next_borrow` method.'
  순회 중 배열은 빌린 상태라 `a << x`는 기존 검사('This needs exclusive access to `a`, but another borrow of it is alive.')가 막는다.

## 확인

- 테스트 `memory/vector_nocopy_move.cy` · `vector_nocopy_copy_error.cy`, `types/op_method_borrow.cy` ·
  `op_method_nocopy_value_error.cy`, `core/sort_by_key.cy`.
- 테스트 `memory/array_nocopy_sort.cy`: 람다 · 이름 있는 함수의 `sort(less)`, 안정성, `reverse`, 빈 배열과 원소 하나,
  배열의 배열, 원소당 `@deinit` 한 번.
- 테스트 `memory/array_nocopy_elem.cy`: 빈 리터럴 · `append` · `<<`, 리터럴 이동과 `move x`, 루프 안 리터럴, 반환 · 이동,
  인덱스 대입, `insert` · `remove` · `size_down` · `clear`, 성장, 빌림 순회(`continue` · `break`), span, `NoCopy` 멤버 struct,
  배열의 배열, 복사 가능 원소의 빌림 순회, `Slice` 빌림 순회. 모두 원소당 `@deinit` 한 번.
- 오류 테스트 `memory/array_nocopy_index_copy_error.cy` · `array_nocopy_for_copy_error.cy` · `array_nocopy_last_error.cy` ·
  `array_nocopy_pop_error.cy` · `array_nocopy_join_error.cy` · `array_nocopy_sort_default_error.cy`,
  `core/method_suggest_pop_map_error.cy`, `control_flow/for_iter_borrow_unsupported_error.cy` · `for_iter_borrow_mutate_error.cy`.
  `array_nocopy_literal_var_error.cy`는 리터럴에 옮긴 변수를 다시 쓰는 오류(이동한 자리를 짚음)를 본다.

## 남은 것

- `NoCopy` 원소는 `Array`만 담는다.
  - `Slice`는 원소를 복사하므로 타입 자체가 오류다: 'A slice `[]Array[int]` copies its elements, so the element type
    `Array[int]` cannot be `NoCopy`. Use `Array[Array[int]]`, which moves them.'(0.4.18, `memory/slice_nocopy_elem_error.cy`).
  - `Map`은 'Expected `R` to implement `Copyable`.'이다.
  - `ArrayStore[R]{}`는 컴파일되지만 `append`가 core의 `PtrSpan` 채우기(`@ptr_init(self.ptr + i, val)`)에서
    'Cannot move `val` here: it is declared outside the loop, ...'를 낸다.
- 복사할 수 있고 `@deinit`이 있는 원소의 리터럴(`Array[C]{C{n=1}}`)은 여전히 복사 뒤 임시를 파괴한다(`@deinit`이 리터럴에서 한 번 더).
  모든 원소를 옮기려면 `Span.@init_sequence`처럼 span을 그대로 돌려주는 구현과 구분해야 한다.
- 원소를 배열 밖으로 옮기는 수단이 없다. `pop`은 복사라 없고, 옮겨 돌려주는 `take`는 아직 없다. `remove`는 파괴한다.
- `Map` · `str` 등의 빌림 순회(`next_borrow`)는 없다.
