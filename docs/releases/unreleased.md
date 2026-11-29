# 0.5.2 이후 변경 (미릴리스)

0.5.2(2026-11-29) 뒤 master에 들어간 변경을 커밋 순으로 모은다. 다음 릴리스 노트와 `docs/docs.md` 매뉴얼 갱신의 원본이다.
사용자에게 보이는 동작이 바뀌는 커밋은 여기에 바로 적고, 언어 규칙이면 `docs/docs.md`에도 같이 적는다.
전체 발견 이슈 표는 `docs/study/10-findings-register.md`, 컴파일러 한계의 결정은 `docs/decisions/project_compiler_limits.md`.

## 슬라이스 `==`는 원소 비교, `max_by_key` · `min_by_key`, 제너레이터 `collect` (2026-11-29)

호환성: 깨지는 변경. 같은 원소를 가진 서로 다른 슬라이스의 `==`가 `false`에서 `true`로 바뀐다(사용자 결정, `docs/decisions/project_slice_eq.md`).

- 깨지는 변경: `[]T` · `[&]T` · `Array[T]` · `[N]T`의 `==` · `!=`는 길이와 원소를 차례로 `==`로 비교한다. 전에는 슬라이스가 같은
  버퍼인지를 보았다(매뉴얼의 `la == []int{1, 2, 3} --> false`는 이제 `true`). struct 필드 · option · choice payload 안의 슬라이스,
  `json.Value`의 `array` · `object`(항목 순서대로)도 원소 비교가 된다. `xs == {1, 2, 3}`처럼 오른쪽에 리터럴을 바로 쓴다.
  `float` NaN 원소는 같지 않고, `^T` 원소는 여전히 같은 객체인지를 본다. 같은 버퍼인지 묻는 메서드는 두지 않았다.
- 깨지는 변경: 타입이 `==` 메서드(`` fn (&T) `==`(o &T) -> bool ``)를 선언하면 `==` · `!=`와 필드 · 원소 비교가 그 메서드를
  쓴다. 전에는 메서드가 무시되고 필드를 비교했다.
- `xs.span() == ys.span()`이 'Unsupported: &int'로, `[N]T`의 `==`가 'Unsupported comparison: Vector'로 컴파일되지 않던 결함을
  고쳤다. 원소 타입에 `==`가 없으면(trait 객체 등) '`^Dyn[Shape]` has no `==` operator.'(전에는 'Unsupported comparison: Ref').
- `max()` · `min()` · `max_by_key(key)` · `min_by_key(key)`(`Slice` · `Array` · `Span`): `?T`를 돌려주고 빈 것은 `none`이다.
  같은 값 · 키 가운데 첫 원소를 돌려주므로(`max`도) `xs.index(xs.max().?)`가 그 원소의 인덱스다. `key`는 원소마다 한 번 불린다.
  `<`가 없으면 'The key type `P` of `max_by_key` has no `<` operator.', 복사할 수 없는 원소는 '`max_by_key` returns a copy of an
  element, and the element type `Array[int]` can not be copied.'
- 제너레이터 `collect()`: `gen().collect()`는 제너레이터가 끝날 때까지 돌려 값을 슬라이스로 돌려준다. 끝나지 않는 제너레이터는
  `gen().take(n).collect()`. 이미 끝난 제너레이터는 빈 슬라이스.
- 예제: `sorting.cy`의 `same` 도우미를 지우고 `run.merged != expected`로, `collatz.cy`는 `path(n).collect()` · `max().?` ·
  `index`로 최댓값과 그 위치를, `happy.cy`는 `happy_numbers().take(FirstCount).collect()`로 바꿨다. 출력은 그대로다.

## 건너뛰는 범위 `step_by`, `Array` `+=` · `Slice` `<<`, `ensure_cap`, `to_slice` (2026-11-29)

호환성: 깨지는 변경은 없다. 전에 오류이던 코드가 컴파일되고, `#for`의 끝 포함 · 내려가는 범위가 바로잡힌다.

- `for (a..b).step_by(k) |i|:`는 카운터를 `k`씩 옮긴다. `..=` · `..>` · `..>=`도 받고 방향은 범위가 정한다:
  `(10..>0).step_by(3)`은 10, 7, 4, 1. `k`는 1 이상이다. 상수 `k`가 그보다 작으면 컴파일 오류 'Expected a step of 1 or more,
  found 0.', 변수면 반복을 시작할 때 같은 문구의 panic이다. 카운터는 끝을 넘지 않아 `(0..=int.max).step_by(2)`도 넘침 없이
  멈춘다. 괄호 없는 `for 0..n.step_by(2)`는 'Write `(a..b).step_by(k)`: the range goes in parentheses.'다. `Range` 값에도
  `step_by`가 있어(`r.step_by(4)`) `RangeStep` 반복자를 돌려준다. Rust `step_by` · Python `range(a, b, k)` · Nim `countup`과
  비교한 결정은 `docs/decisions/project_range_step.md`.
- `#for`가 `..=` · `..>` · `..>=`를 무시하고 언제나 `..`처럼 돌던 결함을 고쳤다(`#for 0..=2`가 0, 1만 돌았다). `step_by`도 받는다.
- `Array`가 `a += v`(값 · span · `AsSpan`)를, `Slice`가 `xs << v`를 받는다. 둘 다 `append`의 별칭이다. 전에는 `Array`에
  `+=`, `Slice`에 `<<`가 없어 'Can not find the symbol `<<` for `[]int`.'였다.
- `Slice.ensure_cap(n)`: 원소 `n`개(더할 개수가 아니라 전체)의 자리를 잡아 그 길이까지 덧붙여도 원소를 다시 옮기지 않는다.
  `Array.ensure_cap(n)`과 같은 이름 · 뜻이고(`reserve`를 따로 두지 않았다), 둘 다 매뉴얼에 적었다.
- `Span.to_slice()`: span의 원소를 새 `Slice`로 복사한다(Rust `to_vec`). `Words[..].to_slice()`가 `[]str{} + Words[..]`를
  대신한다. 결정은 `docs/decisions/project_collection_append_cap.md`.
- 예제: `sieve.cy`의 지우기 반복이 `for (p * p / 2..crossed.len()).step_by(p) |i|:` 한 줄이 되고, 소수 개수의 위 한계
  1.26 n / ln n(Rosser · Schoenfeld)로 `primes.ensure_cap`을 불러 10^8에서 최대 메모리가 약 154 MB에서 113 MB로 줄었다.
  `sorting.cy`는 `merged.ensure_cap(xs.len())`과 `Words[..].to_slice()`를 쓴다. 두 예제의 출력은 그대로다. core 병합 정렬
  (`sort_order`)의 구간 반복도 `step_by`로 썼다.

## 결정 문서 점검에서 나온 수정 (2026-11-29)

`docs/decisions/`의 결정 기록을 코드와 대조하다 찾은 결함이다. 앞의 셋은 전에는 컴파일이 됐거나 컴파일러가 죽던 코드가 컴파일 오류가 되고, 나머지는 오류이던 코드가 컴파일되거나 출력 · 오류 문구가 바로잡힌다.

- 빌림이나 포인터를 거쳐 멤버를 옮기는 것(`fn take(f &&Foo) -> str: return move f.b`, `r := &f` 뒤 `move r.b`):
  'Cannot move a member from a borrow. Move it from the variable that owns the value.' raw 포인터는 'Cannot move a member from a
  pointer.' 전에는 컴파일러가 'index out of bounds' panic으로 죽었다. 값을 가진 변수에서 옮긴다.
- 빌림을 payload로 가진 choice(`case some &int`)가 빌림 컨테이너가 됐다. 구조체 · 벡터 · option · result처럼 `scope` 반환 타입 없이
  돌려주면 'Returning a borrow container requires a `scope` modifier.', `^`로 올리면 'Cannot lift the borrow container type
  `Peek`.'다. 전에는 지역을 빌린 choice가 함수 밖으로 나가 해제된 스택을 읽었다.
- 제너레이터의 변수를 빌린 채 `yield`를 건너는 것: '`x` is borrowed across a `yield`. A generator moves its variables while it waits,
  so a borrow of one can not be used after `yield`. Borrow it again after the `yield`, or keep the value in a `^T`.' 제너레이터의
  프레임은 `yield`에서 저장됐다가 `next`를 부른 자리에 복원되므로, 더 깊은 스택에서 재개하면 빌림이 옛 주소를 가리켰다. `yield` 문이
  마지막으로 이름을 쓰는 빌림(`p := &x` 뒤 `yield p.*`)과 `^T`가 가리키는 값의 빌림은 그대로 된다.
- 모듈 수준 연산자 함수의 왼쪽 음수 리터럴: `fn `*`(s float, v Vec2)`가 있을 때 `-2 * v`가 'Expected argument `float`, found
  `int`, when calling `fn *(float, Vec2) -> Vec2`.' 오류였다. 이제 `2 * v`와 오른쪽의 `c * -2`처럼 리터럴이 매개변수 타입을
  따른다. `-2.5 * v`도 같고, `fn `*`(s f32, b Small)`에 `2.5 * b`처럼 float 리터럴이 `f32` 매개변수를 받는 것도 된다(전에는
  'Can not apply `*` to `float` and `Small`.' 오류).
- `print(m)` · `'%{m}'` · `dump(m)`처럼 `Map` · `HashMap` · `Array` · `ArrayStore`를 값으로 넘기면(이동) 항목 대신
  `Map[str, int]{base=HashMap[...]{meta=@0x..., ...}}` · `Array[int]{buf=@0x..., length=1, header=8}`처럼 내부 필드와 포인터를
  찍던 결함을 고쳤다. 이제 빌림과 같이 `{'a': 1}` · `{1, 2}`(dump는 `Map[str, int]{\n  'a': 1\n}`)이고, struct 필드 · option
  payload · `Array` 원소 안에서도 같다. `print(&bag)`(필드가 `Map` · `Array`인 struct) · `print(&Array[Map[str, int]])` ·
  `dump(&...)`이 'Cannot copy `Bag`, type member implements `NoCopy`.'로 컴파일되지 않던 것도 함께 고쳤다.
- 복사할 수 없는 원소의 `Array`에서 `sort(less)` · `reverse`가 된다. 원소를 옮겨 정렬하고, `less`는 빌림을 받는다
  (`fn(&T, &T) -> bool`, 람다는 그대로 `|x, y| x.id < y.id`). 전에는 core 안을 가리키는 'Cannot copy `R`, type implements
  `NoCopy`.'였다. `join`과 인자 없는 `sort()`는 복사할 수 있는 원소에만 있어 사용자 줄에서 오류가 난다.
- 원소를 복사할 수 없는 `Array`의 `pop` 오류는 없는 `last()`를 권하지 않고 이유와 `&xs[i]` · `for xs |&e|:` · `remove(i)`를 알려
  준다. `Map`의 `pop`에는 틀린 힌트('Use `last()` and `remove(i)`.')가 붙지 않는다.

## 시프트 우선순위, 키 정렬, 복사할 수 없는 타입의 연산자 (2026-11-29)

호환성: 앞의 둘은 전에 컴파일되던 코드의 뜻이 바뀌거나 컴파일 오류가 된다.

- `<<` · `>>`의 우선순위를 이항 연산자 가운데 가장 높은 자리에서 `+` · `-` 아래, 비교 위로 내렸다(Python · C · Rust · Zig와 같다,
  사용자 결정). `1 << n - 1`은 `1 << (n - 1)`이고(전에는 `(1 << n) - 1`), `a << seed % 1000` · `a << x + 1`은 계산한 값을
  `Array`에 더한다(전에는 `(a << seed) % 1000`으로 읽혀 'Can not find the symbol `%` for `void`.'). `&&` · `||` · `~`는 그대로
  산술 연산자보다 높아서 `flags && 1 << bit`는 이제 `(flags && 1) << bit`다(전에는 `flags && (1 << bit)`). 괄호를 쓴다.
  괄호 없이 시프트와 다른 연산자를 섞은 코드는 조용히 값이 달라지므로 확인한다. core · std · 예제에는 그런 식이 없었다.
- 복사할 수 없는 원소의 vector(`[2]R`, `R`이 `NoCopy`이거나 `NoCopy` 멤버를 가짐, `[2]Array[int]`)가 복사되던 결함을 고쳤다.
  `w := v` · `take(v)`가 원소를 비트 복사해 원소마다 `@deinit`이 여러 번 돌았다(`Array` 원소면 이중 해제). 이제 원소처럼
  옮겨지고, 옮긴 뒤 쓰면 '`v` was moved at 7:10. Borrow it with `&v` or clone it to use it here.'다. 그런 vector를 가진 struct ·
  option도 같이 복사 불가가 된다.
- `sort_by_key(key)`(`Slice` · `Array` · `Span`): `cs.sort_by_key(|c| c.n)`은 키의 오름차순으로 정렬한다. 키 타입은 `<`가
  있으면 된다(`int` · `float` · `str` · 사용자 타입). `key`는 원소마다 한 번만 불리고 같은 키의 원소는 순서를 지킨다(안정 정렬).
  내림차순은 키를 음수로 하거나(`|c| -c.n`) 뒤에 `reverse()`를 부른다(사용자 결정, 방향 인자는 없다). 복사할 수 없는 원소의
  `Array`에서는 `key`가 빌림을 받는다(`fn(&T) -> K`, 람다는 그대로 `|r| r.id`). 키 타입에 `<`가 없으면
  'The key type `C` of `sort_by_key` has no `<` operator.'
- 복사할 수 없는 타입의 연산자 메서드: 오른쪽 피연산자를 빌림으로 받는 메서드(``fn (&R) `<`(o &R) -> bool``)에는 `a < b`가
  두 피연산자를 빌려 넘긴다. 전에는 'Can not compare `R` with `R`. Convert one side so that both have the same type.'였고
  `a < &b`로만 됐다. 빌린 왼쪽(`&a < &b`, `fn lt(x &R, y &R)` 안의 `x < y`, `sort`의 `|x, y| x < y`)도 된다(전에는 'Can not
  find the symbol `<` in `&R`.'). `+` 같은 산술 연산자도 같다. 이에 따라 인자 없는 `sort()`가 복사할 수 없는 원소의 `Array`에서도
  된다(`<`가 있을 때).
- 복사할 수 없는 타입의 비교 연산자(`< <= > >=`)를 값으로 받게 선언하면 오류다: 'The comparison operator `<` must borrow its
  operands, since `R` can not be copied: `fn (&R) `<`(o &R) -> bool`.' 값으로 받으면 `a < b`가 두 값을 옮겨 버리고, `sort()`가
  빌린 원소를 비교할 수 없다.
- `str(Point{x=1, y=2})`처럼 `str`로 바꿀 수 없는 타입을 넘기면 'Inline eval: Unsupported passStmt.'라는 엉뚱한 오류가 났다.
  이제 'Can not convert `Point` to `str`. Interpolate it in a string for the text that `print` shows, or declare the type
  `with Display` and give it a `text()` method.'다. 컴파일 타임 평가가 `pass` 문을 받지 않던 것이 원인이었다.

## 예제 `closest_pair.cy`, 병합 정렬, `math.is_finite` (2026-11-29)

- 예제: 평면의 점 n개에서 가장 가까운 두 점을 분할 정복으로 O(n log n)에 찾는다. x로 정렬한 점을 가운데 x에서 나눠 양쪽을
  풀고, 두 쪽을 y로 병합하면서 가운데 선에서 지금 최단 거리 안에 든 띠의 점만 위쪽 몇 개와 잰다. 점 5,000개까지는 모든 쌍을 재는
  방법(O(n^2))과 결과가 같은지 확인한다. 점은 인자(`x,y`), 파이프의 줄, 또는 시드를 준 `random.Rng`의 점(기본 1,000개, 시드 1)이다.
  `cyber examples/closest_pair.cy 5000 7`:

  ```
  5,000 random points in the square from 0 to 1000, seed 7.
  Closest pair: (608.501, 442.436) and (608.665, 442.508), 0.179241 apart.
  Divide and conquer measured 3,883 of the 12,497,500 pairs.
  Brute force measured them all and agrees.
  ```

  Python 참조 구현(x로 정렬한 뒤 y로 정렬된 창을 쓰는 스윕, 500개 이하는 전수 비교로 다시 확인)과 300개 입력(실수 · 겹치는
  정수 격자 · 한 직선 위 · 큰 좌표에 몰린 점, 2~2,000개, 인자와 파이프)의 최단 거리가 6자리까지 같다. 100,000개는 ReleaseSafe로
  0.35초, 1,000,000개는 4.1초.
- `sort` · `sort_by_key`(`Slice` · `Array` · `Span`)가 삽입 정렬(O(n^2))이던 것을 안정 병합 정렬(O(n log n))로 바꿨다. 거꾸로 된
  `int` 20,000개가 ReleaseSafe로 5.6초에서 0.05초, 1,000,000개는 2.1초다. 같은 키 · 서로 `less`가 아닌 원소는 순서를 지킨다
  (`sort(less)`도 이제 안정 정렬로 약속한다). 16개씩 삽입 정렬한 뒤 짝지어 병합해 순서(인덱스)를 구하고, 원소는 바이트로 한 번
  옮긴다. 그래서 복사할 수 없는 원소의 `Array`도 같은 길을 쓴다. 매뉴얼 "Slice operations." 절, 결정
  `docs/decisions/project_merge_sort.md`.
- 더한 것: `math.is_finite(x)`(무한도 NaN도 아니면 `true`). `float.parse`는 `'inf'` · `'nan'`도 받으므로 읽은 수를 거를 때 쓴다.

CI: PR 빌드(`pr-build.yml`)의 macOS 러너를 릴리스 빌드와 같은 `macos-26` · `macos-26-intel`로 맞췄다.

## 예제 `collatz.cy` (2026-11-29)

- 예제: n이 짝수면 2로 나누고 홀수면 3n + 1로 바꿔 1에 닿기까지의 걸음 수를 센다. 경로는 `generator fn path(n)`이 내놓고,
  가장 높이 오른 수와 그 걸음도 보인다(24걸음 이하면 경로 전체). 3n + 1이 `int`를 넘을 홀수(`(int.max - 1) / 3`보다 큰 수)에서는
  제너레이터가 1 전에 끝나고 그 자리를 알린다. 인자가 없으면 1,000,000 아래에서 걸음이 가장 많은 수를 앞서 구한 걸음 수를
  다시 써서 찾는다. `6 27 3074457345618942` →

  ```
  6 reaches 1 in 8 steps, rising to 16 at step 4.
    6 → 3 → 10 → 5 → 16 → 8 → 4 → 2 → 1
  27 reaches 1 in 111 steps, rising to 9,232 at step 77.
  3,074,457,345,618,942 leaves the range of an `int`: 3 × 3,234,734,993,628,278,369 + 1 at step 53 is past `int.max`.
  ```

  인자 없이 → `Below 1,000,000, 837,799 takes the most steps to reach 1: 524.`. Python 참조 구현과 760개 입력
  (2 ~ 300, 무작위 10^6 · 10^12 · 2^63 아래 각 150개, 경계값, 넘침 94개)의 출력 전체와 1,000,000 아래 최장 경로가 같다.

## 예제 `sieve.cy` (2026-11-29)

- 예제: 에라토스테네스의 체로 n(2 ~ 100,000,000, 기본 100)까지의 소수를 모두 찾는다. 2 말고는 짝수 소수가 없으니 홀수마다
  플래그 하나(`[]bool((n + 1) / 2, false)`, `crossed[i]`가 2i + 1)만 두고, p^2부터 p 칸씩 지운다. 소수가 100개 이하면 모두,
  넘으면 개수와 마지막 10개를 찍고 체에 걸린 시간을 ms로 덧붙인다. `10000000` → `664,579 primes up to 10,000,000, the last 10:
  9999889, ..., 9999991`(ReleaseSafe에서 약 270 ms). 하나씩 나눠 보는 `next_prime.cy`, 한 수를 분해하는 `prime_factors.cy`와
  짝이다. 2 ~ 120과 소수의 제곱 근처 · 10^k · 10^8까지 155개 n의 첫 줄이 Python 체 참조 구현과 같다.

## 예제 `sorting.cy`, 슬라이스 `clone`, 함수 템플릿 호출 오류 (2026-11-29)

- 예제: 병합 정렬과 거품 정렬을 `less` 함수로 원소 타입에 대해 일반화하고(`fn merge_sort(xs []%T, less Func[fn(T, T) -> bool],
  steps &&Steps) -> []T`, `fn bubble_sort(xs &&[]%T, ...)`), 비교 · 교환 횟수를 세어 내장 `sort` · `sort_by_key`와 대조한다. 거품
  정렬은 마지막 교환 자리에서 다음 순회를 멈춘다. 인자 없이는 시드 2026의 수 16개, 길이로 정렬하는 단어 10개(같은 길이의 순서를
  지키는 안정 정렬 확인), n = 10 · 100 · 1,000의 표를 보이고, 인자로는 그 정수를 정렬한다(최대 10,000개).
  `5 -2 9 1 5` → `Merge sort:  -2 1 5 5 9 (7 comparisons)`, `Bubble sort: -2 1 5 5 9 (8 comparisons, 4 swaps)`,
  `Both agree with the built-in sort.`. 표의 1,000개 무작위 수는 병합 8,670 · 거품 495,823 비교(교환 249,463), 정렬된 입력은
  4,932 · 999다. 같은 알고리즘 · 계수와 Xoshiro256++ 시드 수열을 옮긴 Python 참조와 기본 출력 전체 및 인자 73개(빈 · 1개 ·
  정렬된 · 역순 · 같은 값 · `int` 양 끝 포함)의 출력이 글자 그대로 같다.
- 더한 것: `[]T`의 `clone()`. 슬라이스의 복사(`ys := xs`)는 원소를 공유해 `ys[0] = 9` · `ys.sort()`가 `xs`에도 보이는데, 따로
  쓰는 복사를 만드는 공개 메서드가 없었다(`Array.clone`만 있었다). 이제 `xs.clone()`은 원소를 새 버퍼에 복사한다. 부분 슬라이스는 그
  원소만 복사한다.
- 오류 문구: `fn first[T Any](xs []T)`를 `first(xs)`로 부르면 'Unsupported call from symbol: `func_template`'이던 것이 이제
  '`first` is a function template, so a call does not infer its template parameters. Give them, `first[int](...)`, or
  declare them in the parameter types with `%`, `fn first(x %T)`.'다. `[T]`는 명시적 확장 전용, 추론은 `%T`라는 구분은 그대로다.

## `Duration.format`의 단위 선택, `Duration.round`, `var x = ...` 힌트 (2026-11-29)

호환성: 깨지는 변경. 1초 미만 `Duration`의 `format()` 출력이 바뀌고, `json.is_finite`가 없어진다.

- `d.format()`이 1초 미만에서 크기에 맞는 단위를 고른다(Go `Duration.String`, Rust `Debug`와 같다, 사용자 결정). `ms` · `µs` ·
  `ns` 가운데 길이 이하인 가장 큰 단위로 쓴다: `time.nanos(7292)` → `7.292µs`(전에는 `0.000007292s`), `271.49ms`(전에는
  `0.27149s`), `15ns`, `-1ms`. 1초부터는 그대로 `1.5s` · `1h2m3.5s` · `-1h30m`이고 0은 `0s`다. 자릿수를 버리지 않으므로
  `time.parse_duration(d.format()) == d`가 그대로 성립한다(`µs`는 원래 읽었다). 마이크로초는 Go · Rust처럼 `µs`(U+00B5)로 쓴다.
  출력을 비교하거나 파싱하던 코드는 확인한다. 결정 `docs/decisions/project_duration_format.md`.
- 더한 것: `d.round(m)`. `m`의 가장 가까운 배수로 반올림한다(가운데는 0에서 먼 쪽, Go `Duration.Round`).
  `time.nanos(133842125).round(time.millis(1))` → `134ms`. `m`이 0 이하면 그대로, 범위를 넘으면 그 부호의 가장 긴 길이다.
  `format`이 모든 자릿수를 쓰니 표시용으로 줄일 때 쓴다.
- `examples/sieve.cy`가 `took.to_float() * 1000`을 `fmt`로 찍던 것을 `took.round(time.micros(100)).format()`으로 바꿨다:
  `Sieved the odd numbers up to 1,000,000 in 133.7ms.`
- `json.is_finite`를 없애고 `math.is_finite`로 합쳤다. `json` · `toon` · `random`이 `math.is_finite`를 쓴다. 동작은 같다.
  `json.is_finite(x)`를 부르던 코드는 `use math` 뒤 `math.is_finite(x)`로 바꾼다.
- 타입 없는 `var x = expr`의 오류에 힌트를 붙였다: 'Expected variable type. Write `total := 1 + 2` to infer the type, or
  `var total T = 1 + 2`.'(전에는 'Expected variable type.'만). 값이 40자를 넘으면 `value`로 줄인다.

## 옵셔널 체이닝 `?.` (2026-11-29)

매뉴얼의 Planned Feature이던 `?.`를 구현했다. 결정은 `docs/decisions/project_optional_chaining.md`.

- `opt?.member`는 payload의 필드나 메서드 결과를 option으로 주고, `opt`가 `none`이면 `none`이다. `?.` 뒤의 후위 체인 전체가
  단락되어 `none`이면 멤버를 읽지도, 인자를 평가하지도 않는다. `opt`는 한 번만 평가한다.
- 이미 option인 멤버는 다시 감싸지 않는다: `n.checked_mul(3)?.checked_add(1)`은 `??int`가 아니라 `?int`, `root?.next?.name`은
  `?str`. 반환이 없는 메서드는 문장이 된다(`counter?.bump()`). `?else`는 체인 전체의 기본값이고(`name?.len() ?else 0`), `.?`는 바로
  앞의 멤버를 푼다(체인을 풀려면 `(name?.len()).?`).
- 변수 · 필드에서 읽은 option은 그 자리에서 읽는다. `NoCopy` payload도 옮겨지지 않는다. 새 option(`mk()?.eat()`)의 payload는
  `self`를 값으로 받는 메서드로 옮겨진다.
- 오류: option이 아닌 왼쪽 'Expected an option before `?.`, found `int`. The value can not be `none`: use `.`.', result에는
  'Unwrap a result with `!` (`f()!.x`), or give it a default with `!else`.', 대입 `b?.v = 2`는 'Cannot assign through `?.`: there is
  no place to assign when the option is `none`. Unwrap it with `.?` (`opt.?.x = 1`), which panics on `none`.', 체인 안에서 바깥
  변수를 옮기면 'Cannot move `xs` inside a `?.` chain: ...'.
- tree-sitter 문법(`exts/tree-sitter`)의 `member_expression`이 `?.`를 받고 `"?."`가 연산자로 강조된다.
- 하지 않은 것: `opt?[i]` 색인.
- 예제 `examples/collatz.cy`의 `next`가 경계 상수 `MaxOdd` 대신 `n.checked_mul(3)?.checked_add(1)`로 3n + 1을 구한다. 출력은
  같다.
