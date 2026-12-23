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

`switch`의 빌림 캡처(`case .s |&x|:`)가 가리키는 payload를 case 본문이 다른 참조로 바꾸면 해제된 메모리를 읽었다(finding N-171). 이제 'Cannot change `c.c`
while a local borrows `b.c`, ...' panic이다. 캡처를 마지막으로 쓴 문장 뒤에는 바꿀 수 있다. 되던 코드 가운데 둘이 막힌다. 한 문장에서 읽고 바꾸는
`c.c = Ch.n(x[0])`는 panic이니 `n := x[0]`를 앞에 두고, 그런 캡처를 잡는 람다는 `x := &b.c`처럼 컴파일 오류다.

관리형 원소의 리스트(`[][]int`)에서 `scope` 호출로 빌린 것(`r := pick(&rs)`, `for items(&rs) |x|:`)도 복사본으로 원소를 바꾸면 해제된 메모리를 읽었다(finding
N-172). 이제 같은 panic이다. 다음 둘은 컴파일 오류가 됐다.

- 원소의 빌림 뒤에 호출이 있는 문장(`P{p=&rs[0][1], k=f()}`): '... borrows into the elements of a list, which copies of the list share, and a later call or
  change of this statement could replace the element before the borrow is checked. ...' 목록을 건드리지 않는 `f`나 문자열 템플릿(`k='%{i}'`)도 거부된다. `f()`를 앞 문장에서 계산한다.
- 값으로 받은 `scope` 매개변수 안의 자리를 반환하는 함수(`fn pick(scope rs [][]int) -> scope &int: return &rs[0][1]`): 'Can not return a borrow through `rs`: it
  can point to a place in `rs`, which is passed by value and ends with the call, ...' 호출이 끝나면 해제된 메모리를 가리켰다. `scope rs &[][]int`로 받고
  `pick(&rs)`로 부른다.

블록 안에서 필드를 옮긴 지역(`z := move w.a`) 뒤에 같은 이름이나 자리의 지역이 다른 필드를 옮기면 이중 해제로 VM이 중단됐다(finding N-173). 고쳤다.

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

## `cyber check`

`cyber check path...`는 파일과 그 파일이 가져오는 모듈을 프로그램을 실행하지 않고 컴파일해 컴파일 오류를 출력한다. 모두 컴파일되면 다른
출력 없이 종료 코드 0, 컴파일되지 않거나 읽을 수 없는 파일 또는 `.cy` 파일이 없는 디렉터리가 있으면 1, 틀린 인자는 2다. 디렉터리는
`cyber fmt`처럼 `.cy` 파일을 찾고, 파일마다 따로 main 파일로 컴파일하며 두 번 지정한 파일은 한 번만 본다. 컴파일 타임 코드(`const`
초기식, `#{...}`, `#` 문)는 실행 전처럼 돌고(`meta.log`가 출력됨) `https://` import는 받아서 캐시한다. stdin은 읽지 않는다(`/dev/stdin`을
넘긴다). Debug 빌드에서도 Zig error return trace 없이 오류 요약만 낸다. `cyber compile`도 실행하지 않지만 바이트코드를 출력하므로, 스크립트 · 편집기 · 코딩 에이전트의 확인에는 `check`를
쓴다(`docs/decisions/project_agent_skill.md`의 1단계). 확장자 없는 스크립트 `check`는 `cyber ./check`로 실행한다.

## 다른 언어의 키워드에 고칠 길을 말하는 오류

문장 첫머리에서 다른 언어나 옛 Cyber의 키워드 뒤에 이름이 오면 고칠 길을 말한다. 전에는 대부분 'Expected end of line or file. Got
ident.'였다.

- `def f(x):`, `func f():`, `function f():`: 'Cyber has no `def`. Declare a function with `fn name(a int) -> int:`.'
- `class P:`: 'Cyber has no `class`. Declare a type with `type Name:` and fields such as `name str` below it.'
- `import os`: 'Cyber has no `import`. Write `use name`, or `use name 'file.cy'` for a file.' `from os import path`는 같은 문구에서
  `import` 자리가 `from ... import`이다.
- `raise E()`, `throw error.X`: 'Cyber has no `raise`. Return a failure with `return error.Name` from a function that returns `!T`.'
  (`throw`면 'Cyber has no `throw`. ...')
- `match x:`: 'Cyber has no `match`. Write `switch x:` with a `case value:` line for each case.'
- 옛 Cyber의 `my x = 1`, `dyn x = 1`은 `let`처럼 'Cyber has no `my`. Declare with `x := 1`, or `var x int = 1` for a type.'다. 전에는
  `my`를 변수 이름, `x`를 타입으로 읽어 'To declare a typed variable, write `var my x = 1`.'라는 틀린 힌트를 냈다. `my` · `dyn`을
  이름으로 쓰는 것(`dyn := ...`)과, 둘째 이름이 내장 타입이거나 대문자로 시작하는 typed 선언(`dyn str = 'a'`는 'To declare a typed
  variable, write `var dyn str = 'a'`.')은 그대로다.
- `for i, x in enumerate(xs):`: 'Expected `:` or `|x|:`. The index and the value are written `for xs |i, x|:`, not `for i, x in
  enumerate(xs):`.' 전에는 값을 리스트 리터럴에 넣으라는 엉뚱한 힌트였다.
- `from`은 같은 줄에 `import`가 있을 때만 힌트를 낸다.
- `x := f() !else |e| 1`처럼 `!else |e|` 뒤에 블록 대신 값을 쓰면 'Expected `:`. `!else |e|` takes a block, ...'로 블록 · 점프 ·
  `!else value` 세 길을 말한다. 전에는 'Expected colon.'이었다.
- `fn main() !void:`, `fn f() int:`처럼 반환 타입 앞에 `->`가 없으면 'A return type comes after `->`: write `-> !void:`.'다. 전에는
  'Expected end of line or file. Got bang.'이었다.
- `cyber -e 'code'`, `cyber -c 'code'`는 'error: Cyber has no `-e` option. Write the code to a file and run `cyber file.cy`.'를
  찍고 2로 끝난다. 전에는 코드를 파일 경로로 읽어 'Import path does not exist'였다. 파일 경로 뒤의 `-e`는 전처럼 무시한다.

문구를 맞춰 보는 호스트는 확인이 필요하다.

## `cyber doc --skill`

`cyber doc --skill <dir>`가 에이전트 안내를 에이전트 스킬 `cyber-lang`으로 `<dir>/cyber-lang/`에 쓴다. `SKILL.md`에는 머리말, 실행과
확인, 원칙, Write this, not that이, `references/`에는 나머지 절(`python.md` · `methods.md` · `modules.md` · `ownership.md` ·
`errors.md` · `examples.md`), 과제형 레시피 `recipes.md`(`docs/agent-recipes.md`), 매뉴얼 절 id 목록 `topics.md`가 들어간다. Claude Code · opencode · omp는 `.claude/skills/`에서
스킬을 찾는다(`docs/study/agent-skill-eval.md`).

- `<dir>`이 없으면 만들지 않고 1로 끝난다. 이미 있는 `cyber-lang`은 앞선 `--skill`이 쓴 것(`.cyber-skill` 파일)일 때만 통째로
  바뀐다. 아니면 건드리지 않고 1.
- README에 "With a coding agent" 절. `install.sh`는 설치한 `cyber`에 `--skill`이 있으면 끝에 사용법을 한 줄 알린다(스킬을 직접
  설치하지는 않는다).
- 디렉터리 없이 부르면 `SKILL.md`를 출력한다. 저장소의 `skills/cyber-lang/SKILL.md`는 `cyber doc --skill --source`로 만든 버전 없는
  사본이다.
- 레시피 11개: 파일의 단어 세기, stdin을 줄마다 읽기(선언만), 디렉터리의 파일 이름 바꾸기(충돌 거부, `os.rename_new`), 트리에서
  파일 찾기(`glob`), 옵션 · 인자 · 종료 코드, 다른 프로그램 실행과 파이프, JSON 읽고 쓰기,
  CSV 열로 합계, 로그 줄에서 필드 뽑기, 웹 페이지 가져오기(선언만), 스레드 여러 개로 일하기. 블록마다 cli 테스트가 실행해 본다.
- 안내의 메서드 목록에 `s.split()`(인자 없이 공백으로 나누기)을, "Modules"에 빠져 있던 `random` · `retry` · `http` · `cli` 항목을
  더했다. `g.append(g.len())`가 컴파일 오류라는 낡은 문장(0.4.16부터 된다)을 고쳤다.
- cli 테스트가 안내의 메서드 목록을 호출마다 컴파일해 보고, "Modules"의 모듈 이름을 `docs/api.json`과 대조한다.
- 안내 본문: "Differences from Python"에서 "Write this, not that"과 겹치던 줄을 덜어 냈다. 머리말의 버전 문장과 메서드 목록
  참조를 스킬로 나뉘어도 맞게 고쳤다.

## 에이전트 안내: Write this, not that

`cyber doc --for-agents`(`docs/agent-guide.md`)에 "Write this, not that" 절이 생겼다. Python · Rust · JavaScript · 옛 Cyber의 습관마다
Cyber 형태와, 오류가 고칠 길을 말하지 않을 때 그 첫 줄을 적는다. "Running and checking code"는 쓰는 동안과 끝내기 전으로 나눴다. 안내가
인용한 오류 문구마다 `src/test/agent_guide/`에 behavior 케이스가 있고, cli 테스트 `doc: every error that the guide quotes has a case.`가
인용과 케이스가 어긋나면 실패한다(`docs/decisions/project_agent_skill.md`의 2단계).

## Windows: `pipe`, `path.relative`, `cyber check`

- `os.cmd(a).pipe(b)`가 Windows에서 늘 `error.Unknown`으로 실패하던 것을 고쳤다. Windows에서는 이 프로세스의 스레드가 두 프로그램
  사이를 옮긴다. 그래서 `detach`로 띄운 파이프라인은 이 프로세스가 끝나면 끊긴다.
- `timeout` · `Process`의 소멸이 Windows에서 멈춘 프로그램이 띄운 다른 프로그램(`sh -c 'sleep 100'`)의 끝까지 기다리지 않는다(N-177).
- `path.relative`가 Windows에서 `\`를 `/`로 읽는다. `os.make_temp_dir`(`C:\a`)와 `glob.glob`(`C:/a/b.cy`)의 경로를 같이 쓸 수 있다. 전에는
  `../C:/a/b.cy`였다. 드라이브나 `//server/share`가 다르면 `none`이다.
- `cyber check src src/a.cy`가 Windows에서 `src/a.cy`를 두 번 검사하지 않는다.
- `stdout_append` · `stderr_append`가 Windows에서 파일 끝에 붙인다. 전에는 앞부분을 덮어썼다(N-176). 두 스트림이 한 파일에 쓰는
  것(`stdout_file(p).stderr_to_stdout()`)과 `stderr_to_stdout().read()`도 된다. 거의 같은 때 쓴 stdout과 stderr는 줄 안에서도 순서가 바뀔 수 있다.
- 깨지는 변경: Windows에서 `detach`를 `stdout_append` · `stderr_append`나 두 스트림이 나눠 쓰는 파일과 함께 쓰면
  `error.Unsupported`다. 그런 파일은 이 프로세스가 대신 쓰는데, 이 프로세스가 끝나면 쓸 수 없다. stdout과 stderr를 새 파일 하나씩에
  보낸다(`stdout_file('out.log').stderr_file('err.log')`).

## `stderr_to_stdout().run()`

`os.cmd(..).stderr_to_stdout().run()`이 stderr를 이 프로세스의 stdout으로 보낸다. 전에는 모든 시스템에서 stderr로 나갔다.

## spawn 스레드를 기다리는 동안의 교착 (findings N-178)

`f.await()`, `Future.wait_any`, `Fiber.wait_ready`, `scope`가 기다리는 동안 큐에 있는 다른 spawn 스레드를 그 자리에서 실행하던 것을 고쳤다.
그 스레드가 기다리는 쪽이 뒤에 할 일(서버의 `accept`와 뒤에 할 `connect`)을 기다리면 영원히 멈췄다. 이제 `await`는 기다리는 그 스레드가
아직 큐에 있을 때만 직접 실행하고, 나머지는 워커에게 맡기며 자기 CPU 자리를 내준다. 그래서 기다리는 스레드가 많으면 OS 스레드가
전보다 많이 뜰 수 있다(CPU 수에 더해 256개까지). 그 한도를 다 쓰면 전처럼 기다리는 스레드가 큐의 스레드를 실행한다.
