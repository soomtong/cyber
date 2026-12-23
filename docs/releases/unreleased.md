# 0.5.14 이후 변경 (미릴리스)

0.5.14(2026-12-23) 뒤 master에 들어간 변경을 커밋 순으로 모은다. 다음 릴리스 노트와 `docs/docs.md` 매뉴얼 갱신의 원본이다.
사용자에게 보이는 동작이 바뀌는 커밋은 여기에 바로 적고, 언어 규칙이면 `docs/docs.md`에도 같이 적는다.
전체 발견 이슈 표는 `docs/study/10-findings-register.md`, 컴파일러 한계의 결정은 `docs/decisions/project_compiler_limits.md`.

## trait 객체 span의 순회 검사 (findings N-43)

trait 메서드가 돌려준 span을 도는 중(`for d.items() |x|:`, `d ^Dyn[Fst]`)에 본문이 다른 참조로 객체를 바꾸면 해제된 메모리를 읽었다.
이제 구체 타입처럼 'Cannot change `h.xs` while a call or a loop up the stack borrows `d`, which shares its memory: ...' panic이다.
본문이 `d`에 새 객체를 넣는 것은 되고, 루프는 처음 객체를 끝까지 돈다. `&Dyn[T]`로 빌려준 자리(`f(&h.*)`, `f(W{d=&h.*})`)도 `&T` 인자처럼 호출 동안
검사한다.

같은 표시가 `^Dyn[T]`에 부르는 모든 trait 메서드에 걸린다(N-158, N-159). 메서드가 도는 동안, 빌림을 돌려주는 메서드면 그 문장이 끝날 때까지
다른 참조로 객체를 바꾸면 panic이다(`d.items()[wipe(h2)]`). 객체를 바꾸는 인자(`d.put('s', grow(h))`)는 표시 전에 평가되어 그대로 된다.

`scope` 메서드 · 함수가 `^Dyn[T]` 필드나 지역의 객체를 빌려 반환하면(`return self.d.items()`) 구체 타입처럼 컴파일 오류다(N-160). 전에는
해제된 메모리를 가리키는 빌림이 나갔다. 참조(`^Dyn[T]`)를 반환하거나 `scope` 매개변수로 받는다.

`^Dyn[T]`를 값으로 받는 `scope` 함수의 결과(`k := go(d)`, `scope d &^Dyn[T]`면 `go(&d)`)는 trait 메서드의 결과처럼 지역에 담지 못한다('A `scope` call
borrows the object of `d`, which it takes as a trait object, ...'). `scope` 인자를 빌려 주는 trait 메서드(`k := d.sel(e.items())`)는 그 인자의 자리를 검사한다. 둘 다 해제된 메모리를
읽을 수 있었다. `^Dyn[T]`를 받아 `&T`를 반환하는 `scope` 함수는 'Expected parent lifetime local.'로 거부되다가 이제 된다.

`scope` 호출이 돌려준 span의 원소를 다른 호출에 빌려줄 때(`use(&go(h)[0], h2)`, `use(go(h)[0].span(), h2)`, `W{p=&go(h)[0]}`) `go`가 값으로 받은 참조의 대상을 검사하지 않아
해제된 메모리를 읽을 수 있었다. 이제 `^T`면 panic으로 막고 `^Dyn[T]`면 컴파일 오류다. 필드의 빌림을 담은 지역을 거친 반환
(`p := &self.d; return go(p.*)`)도 `go(self.d)`처럼 컴파일 오류다.

`scope` 호출의 결과를 쓰는 나머지 길에서도 해제된 메모리를 읽을 수 있었다(findings N-161 ~ N-165, N-167, N-168). 이제 막는다.

- `!`의 payload나 구조체 필드로 꺼낸 빌림을 담은 지역(`s := h.res()!`, `k := rw(d).p`), 그것을 받는 호출, 값이나 `&^T`로 받은
  참조의 결과를 도는 루프(`for go(d) |x|`)는 다른 이름으로 바꾸는 순간 panic한다.
- 표시할 수 없는 호출 뒤에 스크립트 코드를 부르는 인덱스 · 인자(`go(d)[f()]`, `two(&go(d)[0], f())`, `r.rows.span()[f()]`,
  `(if (c) d.its() else e)[f()]`)는 'A value borrows `d` behind a reference, and a later index or argument could change the place before the
  borrow is used. ...' 컴파일 오류다. 상관없는 것을 바꾸는 `f`도 거부되니 앞 문장에서 계산한다. 메서드(`d.its()[f()]`)는 그대로 된다.
- `scope d ^Dyn[T]` 함수나 trait 메서드에 임시 값을 넘기거나(`god(mk())`) 도는 중에 그 참조를 다시 대입하면(`for god(d) |x|: d = ...`) 해제된 메모리를
  읽었다. 이제 부르는 쪽이 객체를 붙잡아 맞는 값을 낸다.
- `for d.its()[swap(&&d)..] |x|`처럼 뒤 인덱스가 지역을 배타로 빌리는 것, 다른 참조 뒤의 빌림 반환(`return self.h.res()!`)도 컴파일 오류다.

빌림을 반환하는 함수를 함수 값으로 부르면(`g := go`, `g(d)`) 컴파일 오류다(finding N-169). 'A call of a function value can not return a
borrow: the result is not tied to an argument. Call the function by its name.' 결과가 어느 인자에도 묶이지 않아 빌린 값을 바꾸거나 옮기거나 해제한 뒤에도 읽을 수
있었다. 직접 적은 함수 타입(`fn(&int) -> &int`)에는 전부터 있던 규칙이다. 함수 이름이나 `use g = go`로 부른다.

`r := &h.xs[idx(^T{id=1})]`의 임시 `^T`는 `r`이 빌린 자리가 검사되기 전에 해제됐다. 그 `@deinit`이 다른 이름으로 `h.xs`를 바꾸면 `r`이 해제된 메모리를
읽었다(finding N-148). 이제 'Cannot change `g.xs` while a local borrows `h.xs[idx(^T{id=1})]`, ...' panic이다. `if` · `switch` 식의 갈래 안에 있는 그런
임시는 컴파일 오류다('..., and a temporary `^T` of this statement is released before the local that keeps the borrow is checked: ...'). 임시를 먼저 지역에 담는다.

`scope h ^H` 함수가 빌림을 반환할 때(`return &h.xs[t.n]`) 지역이나 임시의 `@deinit`이 `h.xs`를 바꾸면 부른 쪽이 해제된 메모리를 읽었다(finding N-170). 이제 같은
panic이다. 같은 `return`의 뒤 호출이 빌린 자리를 바꿀 수 있으면(`return P{p=&h.xs[0], k=f(h)}`) 컴파일 오류다('..., and a later call, change or release of
a temporary in this `return` could change the place before the caller gets the borrow. ...'). `f(h)`를 앞 문장에서 계산한다.

지역에 담은 빌림도 더 따라간다. span의 원소(`r := &s[1]`), 분기 안의 리터럴(`w := if (c) W{p=h.at(1)} else W{p=h.at(2)}`), 옵션 변환(`?W(W{p=r})`), 빌림을 담은 벡터의 복사
순회(`for v |x|: last = x`)로 만든 빌림이 표시가 끝난 뒤까지 남으면 해제된 메모리를 읽었다. 이제 자리를 바꿀 때 panic하거나 블록 밖 지역에 담을 때 컴파일 오류다.

## 전역에서 꺼낸 값을 호출 중에 바꾸기 (finding N-149)

전역이나 람다가 잡은 참조의 맵 · 리스트를 제자리에서 바꾸는 호출(`g.m.get_or_put(k, v)`, `G.clear()`) 중에 `hash` · `==` · `@deinit`이 같은 자리를
바꾸면 그 변경이 조용히 사라졌다. 이제 'Cannot change `g.m` while a call or a loop up the stack borrows it: ...' panic이다. 다른 컨테이너 속
자리(`G[k].clear()`)는 호출이 끝날 때 '... the change would be lost. ...'로 panic한다. 읽으면 전처럼 빈 값을 본다.

## fiber 여럿의 시작 (finding N-144)

`scope`에서 fiber N개를 시작하고 각자 `time.sleep`하면 시작 시간이 N의 제곱으로 늘었다(0.5.13의 회귀). 4000개가 약 1.3초에서 53 ms가 됐다.

## 숫자 리터럴만의 식 (findings N-150 ~ N-152)

`7 / 2`가 자리에 따라 3이나 3.5가 됐다. 항이나 overload 선언의 순서를 바꾸거나 `const`에 담으면 오류 없이 값이 달라졌다. 이제 숫자
리터럴만으로 된 식은 전체를 기대 타입으로 계산하고, 변수나 호출이 섞이면 리터럴은 정수로 남는다.

- `var a float = 7 / 2`는 전처럼 3.5다. `const A float = 7 / 2`도 이제 되고 3.5다.
- `var a float = 7 / 2 + i / 2`(i는 7)는 6.5에서 6.0이 됐다. 항을 바꾼 식과 같다.
- `7 / 2 + 1.0`은 4.0에서 4.5, `7 / 2 + f`는 `f + 7 / 2`와 같은 값이 됐다.
- `g(7 / 2)` · `g(-7)`은 선언 순서와 상관없이 `int` overload를 먼저 고른다. `float(7 / 2)`는 3.5에서 3.0이 됐다. 3.5가 필요하면
  `7.0 / 2`로 적는다.
- `f32` 앞의 float 리터럴도 `f32`다. `0.5 * g`는 `g * 0.5`처럼 `f32`이고 `0.1 == g`는 `g == 0.1`과 같다.
- `const`가 런타임의 암시적 수 변환을 한다. `int`를 `float`로 반환하는 함수를 `const`에서 부를 수 있다.

## 정수 리터럴 식과 `const` (finding N-166)

`b`가 `byte` 5일 때 `b + 100 * 3`이 조용히 49가 되고 `100 * 3 + b`는 305였다. `2 + b`는 런타임에 `byte`, `const`에서 `int`였다. 이제 정수
리터럴만의 식은 정확히 계산한 뒤 대상 타입(선언, 매개변수, 연산 상대)에 맞추고, 들어가지 않으면
'Integer literal does not fit the target type.' 컴파일 오류다. 리터럴이 어느 쪽에 있든, `const`든 같다.

- `var b byte = 100 * 3`은 44였다가 오류, `100 * 3 / 2`는 150이다. `const A byte = 200 + 50`도 된다.
- `100 * 3 + b`는 오류다. `100 * 3 + int(b)`로 적는다. `10 * 20 + b`는 `int`에서 `byte`가 됐다.
- raw 타입에 음수 리터럴을 쓰면 오류다: `b + -2`(→ `b - 2`), `u < -1`(`true`였다), `r64(-1)` · `u || -1`(→ `~0`).
- `const`는 변수 · 상수가 섞인 식에서도 런타임과 같은 타입과 값을 낸다.
- `f32`의 `**`가 1.0이나 0.0을 내던 것을 고쳤다. `2.5 ** 2`는 6.25다.

## C API와 진단 (findings N-153 ~ N-156)

- `cyber.h`에 `[&]T` · `[&const]T` 매개변수를 읽는 `CLSpan`과 `cl_thread_span`이 생겼다. `cl_thread_slice`로 읽으면 segfault했다. span은
  빌린 것이라 놓지 않는다.
- 호스트 함수가 `str` 매개변수를 놓지 않으면 'Reference cycle: ...' 대신 'Memory leak: 1 heap object is still alive after the program ended:
  `StrBuffer` x1. No cycle of `^T` references keeps it alive. A host function did not release a value that it owns, ...'라고 한다.
- `'%{a } %{xs[0]}'`처럼 보간의 `}` 앞에 공백이 있으면 뒤 보간의 인덱스가 ParseError였다. 이제 된다.
- `m.get(w) + 1`의 오류가 기본값을 괄호로 적으라고 한다: '... or give a default in parentheses: `(x ?else y)`.' 괄호 없이 `m.get(w) ?else 0 + 1`로 적으면
  `+ 1`이 기본값에 붙는다. `!else`의 문구도 같다. `not x`의
  문구는 `?bool` · `!bool`일 때만 기본값을 권한다.

## 언어 서버

- 문장 뒤에 토큰이 남거나(`z := x 1`) 더 깊은 줄이 이어지는 구문 오류 뒤에 그 함수의 나머지 줄도 진단한다(finding N-157).
- `textDocument/rename`이 새 이름이 다른 이름과 겹치는지 보지 않았다. 안쪽 블록의 `b`를 바깥 지역 `t`로 바꾸면 `t := 10`이
  바깥 `t`를 가려 `return t + b`가 진단 없이 `return t + t`가 됐다. 지역을 매개변수 이름으로, 함수를 같은 시그니처의 다른 함수
  이름으로 바꾸는 것도 받아들였다(이쪽은 다음 검사에서 컴파일 오류). 이제 바꾼 소스를 다시 컴파일해 컴파일러가 찾는 쓰임이
  바꾸기 전과 같은지(편집만큼 옮겨서) 보고, 다르거나 컴파일 오류가 늘면
  'Renaming `b` to `t` would change what a name refers to at main.cy:5. Choose another name.'으로 거절한다.
  선언은 그 선언이 있는 소스에서 검사한다(쓰기만 하는 다른 소스는 검사하지 않는다).
- 줄 · 문자 변환이 매번 소스 처음부터 세어, 범위가 많은 응답이 문서 크기의 제곱으로 느렸다. 16,000줄 문서에서
  `documentSymbol` 1131 ms → 26 ms, `references` 1485 ms → 74 ms(ReleaseSafe).
- `\r\n`으로 끝나는 줄의 끝을 넘는 위치가 `\r`과 `\n` 사이 오프셋이 됐다. 이제 `\r` 앞이다. 거꾸로 그 사이 오프셋도 줄 끝(`\r`
  앞) 위치로 낸다.
- `signatureHelp`가 문자열 · 주석 안의 괄호와 쉼표를 셌다. `add('a, b', ')', `에 시그니처가 없었고, `-- add(1, ` 주석 안에서는
  떴다. 이제 커서 앞을 토큰으로 읽는다. 토큰으로 읽히지 않는 텍스트(입력 중인 `1e`, 커서 앞 어딘가의 잘못된 수)는 전처럼
  바이트로 센다.
