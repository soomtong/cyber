# 슬라이스 `==`는 원소를 비교, `max_by_key` · `min_by_key`, 제너레이터 `collect` (2026-11-29)

상태: 구현됨, 사용자 승인(2026-11-29, 1.0 전이라 깨지는 변경 허용). Classic Algorithms 예제(`examples/sorting.cy` ·
`examples/collatz.cy` · `examples/happy.cy`)에서 드러났다.

## 계기

- `sorting.cy`가 두 정렬 결과를 대조하려고 `same(a [&]%T, b [&]T)`를 손으로 썼다. 슬라이스 `==`는 `Slice`의 필드(`buf` ·
  `ptr` · `_len` · `header`)를 비교해 사실상 같은 버퍼인지를 물었고, 매뉴얼도 `la == []int{1, 2, 3} --> false`를 약속했다.
- `core.cy`의 `Span.==`는 정의되지 않은 `a` · `b`를 쓰는 본문이었고 한 번도 불리지 않았다. 연산자 메서드 이름표
  (`BinaryExprOp.name`)에 `==`가 없어 `==`는 늘 `@eq`로 갔고, `xs.span() == ys.span()`은 `@eq[&int]` 특수화에서
  'Unsupported: &int'로 죽었다.
- 고정 크기 배열 `[N]T`의 `==`는 bc 생성에서 'Unsupported comparison: Vector'였다.
- `collatz.cy`는 최댓값의 인덱스를 손으로 찾았고(`best` 갱신 루프, `peak` · `peak_at` 갱신), `happy.cy` · `collatz.cy`는
  `for gen() |x|: xs += x`로 제너레이터를 슬라이스에 모았다.

## 비교

슬라이스 동등성:

- Python: `list ==`는 원소 비교. 동일성은 `is`. 원소마다 먼저 `is`를 봐서 `[nan] == [nan]`(같은 객체)은 참.
- Rust: `Vec` · `[T]`의 `PartialEq`는 원소 비교(`T: PartialEq`가 없으면 컴파일 오류). 동일성은 `ptr::eq` · `as_ptr()`.
- Zig: 슬라이스 `==`는 컴파일 오류, `std.mem.eql(T, a, b)`가 원소 비교. 동일성은 `.ptr` · `.len` 비교.
- Go: 슬라이스 `==`는 `nil`과만, `slices.Equal(a, b)`가 원소 비교(NaN은 같지 않음).

최댓값 · 최솟값:

- Rust: `iter().max_by_key(f) -> Option<&T>`. 같은 키면 `max_by_key`는 마지막, `min_by_key`는 첫 원소.
- Python: `max(xs, key=f)` · `min(...)`은 값, 빈 입력은 `ValueError`(`default=`로 피함). 같으면 둘 다 첫 원소.
- Go: `slices.MaxFunc` · `MinFunc`는 값, 빈 슬라이스는 panic. 같으면 둘 다 첫 원소. C++ `max_element` · numpy `argmax`도 첫 원소.

제너레이터 모으기:

- Rust: `iter.collect::<Vec<_>>()`(대상 타입이 제네릭).
- Python: `list(gen)`.
- Nim: `sequtils.toSeq(iter)`.

## 결정

1. `[]T` · `[&]T` · `Array[T]` · `[N]T`의 `==`는 길이가 같고 원소를 차례로 `==`로 비교해 모두 같을 때 참이다. 버퍼를
   공유하는지는 보지 않는다. `!=`는 그 부정이다. 원소 비교는 원소 타입의 `==`를 따르므로 `float` NaN 원소는 같은 슬라이스와도
   같지 않다(Rust · Go 쪽, Python의 `is` 지름길은 두지 않는다). `^T` 원소는 여전히 같은 객체인지를 본다.
2. 같은 버퍼인지 묻는 메서드(`same_buffer` 등)는 두지 않는다. core · std · 테스트 · 예제에 슬라이스 동일성 비교를 쓰는 곳이
   없었다. 필요가 드러나면 그때 더한다.
3. 수단은 일반 기능으로 했다: 타입이 `==` 메서드를 선언하면(`` fn (&T) `==`(o &T) -> bool ``) `==` · `!=`가 그 메서드를 부른다
   (`<`와 같은 연산자 메서드 규칙). `@eq`도 그런 타입의 필드 · option · choice payload를 그 메서드로 비교하므로 `[]int` 필드를
   가진 struct, `?[]int`, `json.Value.array`가 모두 원소 비교가 된다. 숫자 · 포인터 · enum · option · result · choice는 찾지
   않는다(비용).
4. 오른쪽은 같은 타입의 빌림(`o &Self`)이라 `xs == {1, 2, 3}` 리터럴이 바로 되고, 복사할 수 없는 원소의 `Array`도 된다.
   `Slice`와 `Span`을 섞을 때는 `xs.span() == s`처럼 맞춘다.
5. 원소 타입에 `==`가 없을 때(trait 객체 `^Dyn[Shape]`, 빌림, 함수)는 sema에서 '`^Dyn[Shape]` has no `==` operator.'
   (전에는 bc 생성의 'Unsupported comparison: Ref').
6. `max()` · `min()` · `max_by_key(key)` · `min_by_key(key)`를 `Slice` · `Array` · `Span`에 둔다. 반환은 `?T`(빈 것은
   `none`, Rust의 `Option`과 같이 panic 대신 option). 인덱스가 아니라 값을 돌려준다: 인덱스가 필요하면 `xs.index(xs.max().?)`가
   같은 원소를 가리키도록 같은 값 중 첫 원소를 돌려준다(`max`도 첫 원소, Python · Go 쪽. Rust의 `max`=마지막은 따르지 않는다).
   키는 원소마다 한 번 부른다. `<`가 없으면 'The key type `P` of `max_by_key` has no `<` operator.'(`sort_by_key`와 같은 문구).
   복사할 수 없는 원소는 값을 돌려줄 수 없어 '`max_by_key` returns a copy of an element, and the element type `Array[int]` can
   not be copied.'
7. 제너레이터 `collect()`: `Generator`와 `GeneratorTake`에 둔다(`gen().collect()`, `gen().take(n).collect()`). 이름은 Rust를
   따른다(`take`와 같은 동사 계열, Nim `toSeq`는 Cyber의 타입 이름과 맞지 않는다). 대상은 늘 슬라이스다. 끝나지 않는
   제너레이터는 돌아오지 않는다. 이미 끝난 제너레이터는 빈 슬라이스.

## 깨지는 변경

- 같은 원소를 가진 서로 다른 슬라이스의 `==`가 `false`에서 `true`로 바뀐다(`!=`는 반대). struct 필드 · option · choice
  payload 안의 슬라이스, `json.Value`의 `array` · `object`도 같다.
- 사용자 타입에 `==` 메서드가 있으면 그 메서드가 쓰인다(전에는 무시되고 필드 비교였다).

## 구현

- `src/ast.zig` `BinaryExprOp.name`에 `.equal_equal => "=="`. `src/sema_expr.zig` `eqMethodSym`(`==` · `!=` 앞에서 왼쪽 타입의
  `==` 메서드를 찾음), `semaCompare`의 '`T` has no `==` operator.'.
- `src/builtins/core.cy` `Span.==`(원소 비교) · `Slice.==` · `Array.==` · `Vector.==`, `@eq`의 `meta.has_decl(T, '==')` 분기와
  `.vector` 분기. `Span` · `Slice` · `Array`의 `max` · `min` · `max_by_key` · `min_by_key`. `Generator.collect` ·
  `GeneratorTake.collect`.
- 테스트 `src/test/core/slice_eq.cy` · `slice_eq_no_eq_error.cy` · `slice_max_min.cy` · `slice_max_no_less_error.cy` ·
  `slice_max_no_copy_error.cy`, `src/test/concurrency/generator_collect.cy`.
- 예제: `sorting.cy`의 `same` 삭제(`run.merged != expected`), `collatz.cy`의 `path(n).collect()` · `max().?` · `index`,
  `happy.cy`의 `take(FirstCount).collect()`.

## 남은 것

- `xs == {}`(빈 리터럴)은 빌림 매개변수로는 대상 타입이 전해지지 않아 'Expected a target type or at least one element.'다.
  `xs.len() == 0`을 쓴다.
- `Map` · `HashMap`의 `==`는 2026-12-01에 항목 비교로 바꿨다(사용자 결정). 크기가 같고 한쪽의 키마다 다른 쪽에서 `EQ`로
  찾은 값이 `==`로 같으면 같다(순서 무관). 비교 대상: Rust `HashMap: PartialEq`(값 `PartialEq` 필요) · Python `dict` ·
  Nim `Table`의 `==`는 항목 비교, Go는 map `==`가 컴파일 오류(`nil`과만), Zig는 `==`가 없다. map은 복사되지 않고 옮겨지므로
  동일성 `==`는 `a == a`밖에 쓸 데가 없었다. 구현 `core.cy`의 `HashMap.==` · `Map.==`, 테스트 `core/map_eq.cy` ·
  `core/map_eq_no_eq_error.cy`.
- 원소 타입에 `==`가 없을 때의 오류 위치는 `[&]T` 특수화 사슬을 따라 슬라이스 선언 줄을 가리키고 `==`를 쓴 줄은 아니다.
- 백틱 메서드 호출(``a.`<`(b)``)이 파서 panic 'Expected name. .raw_string_lit'로 죽던 것은 2026-12-01에 고쳤다(F-247).
