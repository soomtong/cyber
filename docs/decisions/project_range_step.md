# 건너뛰는 범위 `(a..b).step_by(k)` (2026-11-29)

상태: 구현됨, 사용자 확인(2026-11-29, 1.0 전 깨지는 변경 허용 범위). 예제 `sieve.cy` · `sorting.cy`와 core의 병합
정렬에서 드러났다.

## 계기

k칸씩 건너뛰는 반복을 `for`로 쓸 길이 없어 세 줄로 나눠 써야 했다.

- 체의 안쪽 반복: `i := p * p / 2` · `while i < crossed.len():` · `i += p`
- core `sort_order`: `start := 0` · `while start < n:` · 끝의 `start = end`
- 병합 단계: `lo := 0` · `while lo < n:` · `lo = hi`

카운터를 고치는 줄이 본문 끝에 떨어져 있어 `continue`를 넣으면 무한 반복이 된다. 읽는 사람도 세 줄을 맞춰 봐야 범위를 알
수 있다.

## 비교

- Rust: `(0..n).step_by(k)`. 반복자 어댑터이고, `k`는 `usize`라 음수가 없으며 `k == 0`은 panic이다('assertion failed:
  step != 0'). 내려가는 범위는 `(0..n).rev().step_by(k)`로 쓴다. 끝 근처에서 넘치지 않는다.
- Python: `range(a, b, k)`. `k`가 음수면 내려가고(`range(10, 0, -3)`), `k == 0`은 `ValueError`다('range() arg 3 must not
  be zero').
- Nim: `countup(a, b, step)` · `countdown(a, b, step)`. 둘 다 끝을 포함하고, `step`은 `Positive`라 0 이하는
  `RangeDefect`다. 방향은 이름이 정한다.
- Zig: 범위 `for`에 걸음이 없다. `while (i < n) : (i += k)`로 쓴다.

## 결정

1. 문법은 Rust를 따른다: `for (0..n).step_by(k) |i|:`. `Range`의 메서드라 새 키워드나 연산자가 없고, 범위 쪽 문법(`..` ·
   `..=` · `..>` · `..>=`)은 그대로 쓴다. 괄호는 필요하다. `for 0..n.step_by(k)`는 `0..(n.step_by(k))`로 읽히므로 파서가
   'The range goes in parentheses: write `(a..b).step_by(k)`.'로 알린다.
2. `k`는 1 이상이다. 방향은 걸음의 부호가 아니라 범위가 정한다: `(10..>0).step_by(3)`은 10, 7, 4, 1이다. Nim도 부호로
   정하지 않지만, 범위가 아니라 이름이 정한다. Python의 음수 걸음은 받지 않는다. 방향을 범위와 부호 두 곳에서 말하면
   서로 어긋날 수 있고(`(0..10).step_by(-1)`은 빈 반복인가 오류인가), Cyber에는 이미 내려가는 범위 문법이 있다.
3. `k`가 1보다 작으면 멈춘다. 0을 조용히 1로 바꾸거나 무한 반복하지 않는 것은 Rust, Nim과 같다. 상수(`step_by(0)` ·
   `step_by(-2)`)는 `for` 머리에서 컴파일 오류 'Expected a step of 1 or more, found 0.'이고, 변수는 반복을 시작할 때
   같은 문구로 panic한다. `Range` 값의 `step_by`(`r.step_by(k)`)는 언제나 실행 때 검사한다.
4. 끝 근처에서 넘치지 않는다. 카운터는 남은 거리(부호 없는 값으로 본 `end - i`)보다 걸음이 작을 때만 나아간다. 그래서
   `(int.max - 5..=int.max).step_by(2)`는 `int.max - 1`에서 멈추고 'Integer overflow.'가 나지 않는다.
5. 실행 방식은 두 가지이고 결과는 같다. `for` 머리에 괄호로 쓴 범위 리터럴(`for (a..b).step_by(k)`)은 파서가 걸음을 가진
   범위 `for`로 바꿔 반복마다 함수를 호출하지 않고 돈다. 내려가는 범위를 받는 것은 이 방식뿐이다. 내려가는 범위는 `for`
   밖에서 값이 될 수 없기 때문이다. 그 밖의 `Range` 값(`r := 0..10`, 함수 인자)은 `Range.step_by`가 돌려주는 `RangeStep`
   반복자를 쓴다.
6. `#for`(컴파일 타임 펼침)도 `step_by`를 받는다. `#for`가 `..=` · `..>` · `..>=`를 무시하고 언제나 `..`처럼 돌던 결함도
   함께 고쳤다(`#for 0..=2`가 0, 1만 돌았다).

## 구현

- 파서 `parseForStatement`: `(range).step_by(k)` 호출을 `ast.ForRangeStmt.step`으로 바꾼다(`steppedRange` ·
  `isStepByCall`).
- sema `semaRangeStep`(`src/sema_stmt.zig`): 상수면 검사하고, 아니면 core `@range_step(k)`로
  감싼다(`c.sema.range_step_sym`).
- bc `gen_for_range_stmt`: 걸음과 남은 거리에 레지스터 둘을 쓴다. 끝에서 `sub` · `ult`/`ule` · `jump_f` · `add`/`sub`를
  실행한 뒤 비교를 건너 본문으로 돌아간다. 걸음이 없는 범위의 코드는 그대로다. 10^8 체에서 `while` 판보다 약 3%
  느리다(반복마다 명령 하나 더).
- core `Range.step_by` · `RangeStep`(`iterator` · `next`, `checked_add`로 끝을 넘지 않는다) · `@range_step`.
- cte `forRangeStmt`: 걸음, 방향, 끝 포함을 처리한다.
- 테스트: `src/test/control_flow/for_range_step.cy`, 오류는 `for_range_step_zero_error.cy` ·
  `for_range_step_negative_error.cy` · `for_range_step_paren_error.cy` · `for_range_step_panic.cy` ·
  `range_step_by_panic.cy`.
- 쓰는 곳: `examples/sieve.cy`의 지우기 반복, core `sort_order`의 삽입 정렬 구간과 병합 단계.
