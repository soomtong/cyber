# 건너뛰는 범위 `(a..b).step_by(k)` (2026-11-29)

상태: 구현됨, 사용자 확인(2026-11-29, 1.0 전 깨지는 변경 허용 범위). 예제 `sieve.cy` · `sorting.cy`와 core의 병합 정렬에서 드러났다.

## 계기

k칸씩 건너뛰는 반복을 `for`로 쓸 길이 없었다. 체의 안쪽 반복은 `i := p * p / 2` · `while i < crossed.len():` · `i += p` 세 줄,
core `sort_order`는 `start := 0` · `while start < n:` · 끝의 `start = end`, 병합 단계도 `lo := 0` · `while lo < n:` · `lo = hi`였다.
카운터를 고치는 줄이 본문 끝에 떨어져 있어 `continue`를 넣으면 무한 반복이 되고, 읽는 사람이 세 줄을 맞춰 봐야 범위가 보인다.

## 비교

- Rust: `(0..n).step_by(k)`. 반복자 어댑터이고 `k`는 `usize`라 음수가 없으며 `k == 0`은 panic('assertion failed: step != 0').
  내려가는 범위는 `(0..n).rev().step_by(k)`. 끝 근처에서 넘치지 않는다.
- Python: `range(a, b, k)`. `k`가 음수면 내려가고(`range(10, 0, -3)`), `k == 0`은 `ValueError`('range() arg 3 must not be zero').
- Nim: `countup(a, b, step)` · `countdown(a, b, step)`. 둘 다 끝을 포함하고, `step`은 `Positive`라 0 이하는 `RangeDefect`다.
  방향은 이름이 정한다.
- Zig: 범위 `for`에 걸음이 없다. `while (i < n) : (i += k)`로 쓴다.

## 결정

1. 문법은 Rust를 따른다: `for (0..n).step_by(k) |i|:`. `Range`의 메서드라 새 키워드나 연산자가 없고, 범위 쪽 문법
   (`..` · `..=` · `..>` · `..>=`)은 그대로 쓴다. 괄호는 필요하다. `for 0..n.step_by(k)`는 `0..(n.step_by(k))`로 읽히므로
   파서가 'Write `(a..b).step_by(k)`: the range goes in parentheses.'로 알린다.
2. `k`는 1 이상이다. 방향은 Nim처럼 범위가 정한다: `(10..>0).step_by(3)`은 10, 7, 4, 1. Python의 음수 걸음은 받지 않는다.
   방향을 두 곳(범위와 부호)에서 말하면 서로 어긋날 수 있고(`(0..10).step_by(-1)`은 빈 반복인가 오류인가), Cyber에는 이미
   내려가는 범위 문법이 있다.
3. 1보다 작은 `k`: 상수(`step_by(0)` · `step_by(-2)`)는 `for` 머리에서 컴파일 오류 'Expected a step of 1 or more, found 0.'이고,
   변수는 반복을 시작할 때 같은 문구로 panic한다. `Range` 값의 `step_by`(`r.step_by(k)`)는 언제나 실행 때 검사한다.
   0을 조용히 1로 바꾸거나 무한 반복하는 대신 멈춘다(Rust · Nim과 같다).
4. 끝 근처에서 넘치지 않는다. 카운터는 남은 거리(부호 없는 값으로 본 `end - i`)보다 걸음이 작을 때만 나아가므로
   `(int.max - 5..=int.max).step_by(2)`는 `int.max - 1`에서 멈추고 'Integer overflow.'가 나지 않는다.
5. 실행 방식은 두 갈래이고 결과는 같다. `for` 머리에 괄호로 쓴 범위 리터럴(`for (a..b).step_by(k)`)은 파서가 걸음을 가진
   범위 `for`로 바꿔 반복마다 함수 호출 없이 돈다. 이 길만 내려가는 범위를 받는다(내려가는 범위는 `for` 밖에서 값이 될 수 없다).
   그 밖의 `Range` 값(`r := 0..10`, 함수 인자)은 `Range.step_by`가 돌려주는 `RangeStep` 반복자를 쓴다.
6. `#for`(컴파일 타임 펼침)도 `step_by`를 받는다. 함께 `#for`가 `..=` · `..>` · `..>=`를 무시하고 언제나 `..`처럼 돌던 결함을
   고쳤다(`#for 0..=2`가 0, 1만 돌았다).

## 구현

- 파서 `parseForStatement`: `(range).step_by(k)` 호출을 `ast.ForRangeStmt.step`으로 바꾼다(`steppedRange` · `isStepByCall`).
- sema `semaRangeStep`(`src/sema_stmt.zig`): 상수 검사, 아니면 core `@range_step(k)`로 감싼다(`c.sema.range_step_sym`).
- bc `gen_for_range_stmt`: 걸음 · 남은 거리 레지스터 둘, 끝에서 `sub` · `ult`/`ule` · `jump_f` · `add`/`sub` 뒤 비교를 건너 본문으로
  돌아간다. 걸음이 없는 범위의 코드는 그대로다. 10^8 체에서 `while` 판보다 약 3% 느리다(반복마다 명령 하나 더).
- core `Range.step_by` · `RangeStep`(`iterator` · `next`, `checked_add`로 끝을 넘지 않는다) · `@range_step`.
- cte `forRangeStmt`: 걸음과 방향 · 끝 포함.
- 테스트 `src/test/control_flow/for_range_step.cy`, 오류 `for_range_step_zero_error.cy` · `for_range_step_negative_error.cy` ·
  `for_range_step_paren_error.cy` · `for_range_step_panic.cy` · `range_step_by_panic.cy`.
- 쓰는 곳: `examples/sieve.cy`의 지우기 반복, core `sort_order`의 삽입 정렬 구간과 병합 단계.
