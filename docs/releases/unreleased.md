# 0.5.16 이후 변경 (미릴리스)

0.5.16(2026-12-24) 뒤 master에 들어간 변경을 커밋 순으로 모은다. 다음 릴리스 노트와 `docs/docs.md` 매뉴얼 갱신의
원본이다. 사용자에게 보이는 동작이 바뀌는 커밋은 여기에 바로 적고, 언어 규칙이면 `docs/docs.md`에도 같이 적는다. 전체
발견 이슈 표는 `docs/study/10-findings-register.md`에, 컴파일러 한계의 결정은
`docs/decisions/project_compiler_limits.md`에 있다.

## 리터럴의 짝은 `key: value`

- 맵과 구조체 리터럴의 짝을 `:`로 쓴다: `Point{x: 1, y: 2}`, `Map[str, int]{a: 1, (k): 2}`. 옛 표기 `P{x=1}`은 파스
  오류 'Expected `:` between a key and a value. An initializer uses `key: value`, not `key=value`.'다. 이름 붙인
  인자 `f(name: value)`와 모양이 같아지고, `=`는 대입과 필드 기본값(`x int = 0`), 속성에만 남는다
  (`docs/decisions/project_colon_literals.md`).
- `print`와 C API의 값 출력도 `Point{x: 1, y: 2}`로 쓴다.
- JSON처럼 큰따옴표 키를 쓰면(`{"a": 1}`) 'Expected a key.' 뒤에 키로 쓸 수 있는 것(이름, 작은따옴표 문자열, 수,
  괄호 안의 식)을 알려 준다.
- `cyber fmt`는 `:` 앞을 붙이고 뒤를 한 칸 띄운다. 예제에 포매터를 돌리지 못하게 하던 이유(`x = 1`로 바꾸는 것)가
  사라졌다.
- tree-sitter 문법과 cyber.nvim도 같이 바꿨다. 기존 스크립트는 `P{x=1}`을 `P{x: 1}`로 고쳐야 한다.

## 언어 서버(`cyber-lsp`)

- 완성 목록이 쓸 법한 이름부터 나온다. 전에는 이름순이라 `fn foo(s s`에서 `Scope`, `ScopeState`, `Slice_elem`이
  `str`보다 앞에 있었다. 이제 커서의 자리(타입, 값, 문장의 첫 단어, 멤버)와 이름의 출처, 그 이름이 스크립트에 쓰이는
  횟수로 순서를 정해 `sortText`로 보낸다. 횟수는 저장소의 예제에서 센 표(`src/lsp/rank_uses.zig`)다. 사용자가 무엇을
  고르는지는 기록하지 않는다. 예제의 이름을 첫 글자만 남기고 물었을 때 원하는 이름이 맨 앞에 온 비율이 18%에서 83%로
  올랐다(표를 만들 때 뺀 예제로 잰 값. 새로 짓는 이름처럼 목록에 없는 것은 셈에 넣지 않았다).
- 값 뒤의 `.`에 그 값을 받지 않는 타입 함수(`str::from_utf8`)를 내지 않는다. 고르면 컴파일 오류였다(N-207). 첫
  매개변수가 그 값을 받는 함수(`fn P::twice(p P)`)는 `p.twice()`로 부를 수 있으므로 낸다.
- 주석과 문자열 안에서는 완성하지 않는다. `use ` 뒤에는 표준 모듈의 이름만 나온다(N-208). 탭으로 들여쓴 주석에서
  signature help가 나오던 것도 고쳤다.
- 범위의 끝(`xs[0..n`)에서 이름이 완성된다. 전에는 빈 목록이었다.

## 임베딩(C API)

- `CLItem`에 `origin`이 생겼다: 지역 변수(`CL_ORIGIN_LOCAL`), main 소스(`CL_ORIGIN_MAIN`), 다른
  모듈(`CL_ORIGIN_MODULE`), 내장(`CL_ORIGIN_BUILTIN`). 구조체의 크기가 바뀌므로 이 구조체를 쓰는 호스트는 새 `cyber.h`로
  다시 컴파일한다.
- `cl_vm_members_at`이 값에 대해서는 그 값을 받지 않는 타입 함수(수신자가 없고 첫 매개변수도 그 값을 받지 않는
  것), 타입, 상수, enum과 choice의 case를 주지 않는다. 타입 이름에 물으면 전처럼 준다.
- 깨지는 변경: 호스트 함수는 `str` 매개변수(`cl_thread_str`)를 놓지 않는다. 호출한 쪽이 빌려 주고 호출 뒤에 놓는다.
  `cl_str_deinit(t, &s)`를 부르던 호스트는 그 줄을 지운다. 그대로 두면 문자열을 두 번 놓는다. 함수가 돌아온 뒤에도
  쓸 문자열은 `cl_str_init`으로 바이트를 복사한다. `[]T` 매개변수는 전처럼 함수가 `cl_slice_deinit`으로 놓는다.

## 컴파일러

- `//`와 `/*`로 시작하는 주석에 고치는 법을 말한다: 'A comment starts with `--`, not `//`.' 식 뒤의 `//`는 Python의 정수
  나눗셈일 수도 있어 'To divide integers, use `/`, which rounds toward zero.'를 덧붙인다. 전에는 'Unknown token:
  slash.'나 'Expected an operand on the right.'였다.
- `x /*b`는 이제 오류다. 전에는 `x / (*b)`, 곧 포인터로 나누는 식으로 읽었다. 그 뜻이면 `x / *b`로 띄어 쓴다.
- REPL과 `persist_main` 세션에서 타입을 다시 선언한 뒤의 오류가 어느 쪽이 앞 입력의 타입인지 밝힌다. 전에는 'Expected
  type `P`, found `P`.'뿐이었다. 이제 'The expected `P` is from an earlier input. `P` was declared again since. Declare
  or make again what has the earlier one.'이 붙는다.

## 인자의 평가 순서와 소유권

모두 0.5.16에도 있던 결함이다. 한 인자가 다른 인자나 불리는 함수를 바꾸는 호출에서만 드러난다.

- `show(r, set(&&r))`처럼 뒤 인자가 `^T`나 함수 값 지역 변수를 바꾸면, 부른 함수가 해제된 객체를 읽었다. 이제 읽은
  때의 객체를 넘기고 문장이 끝날 때 놓는다(N-211). 그래서 결과가 그 인자를 빌리는 `s := pick(r, set(&&r))`은 오류다:
  'The result borrows from `r`, but a later argument of this call can replace `r`. Compute that argument in a statement
  before this one.'
- 뒤에 `?else`나 `if` 식 인자가 있으면 앞의 변수 · 필드 · 원소 · 전역 변수 인자가 바뀐 뒤의 값으로 넘어갔다. 이제 모든
  인자를 차례대로 읽는다(N-212). `x := 1`일 때 `three(x, inc(&x), none_int() ?else 9)`는 `1 2 9`를 받는다. 전에는 `2 2
  9`였다. 함수 포인터 변수를 부를 때도 함수를 인자보다 먼저 읽는다.
- `t.go(rep(&&t))`처럼 인자가 `^Dyn[T]` 수신자를 바꾸는 호출의 인자 안에서 멈춘 fiber를 취소하면 객체가 샜다(N-213).
- 리스트나 맵에서 꺼낸 함수 값을 바로 부를 때, 인자가 그 리스트를 바꾸면(`fs[0](set(&&fs))`) 프로그램이 죽었다.
- `w := W{p: &&r}`처럼 `r`의 배타 빌림을 든 값을 `r`과 함께 넘기면(`show(r, w)`), 함수가 `w.p.*`에 대입한 뒤 해제된 `r`을
  읽었다. 이제 함수가 받은 객체는 부르는 문장이 끝날 때까지 산다.
- 전역 변수를 `?.`로 바꾸면서 인자로 다시 읽는 `g.xs?.append(g.xs.?.span())`은 이제 오류다: 'The method takes `g.xs` out
  while it runs, so this argument cannot read `g.xs`. Read it into a local first.' 전에는 빈 리스트가 넘어갔다.

## `^T`를 `&T`로 빌려 줄 때의 배타성 검사

- 지역 변수 `r`에 든 `^T`를 `&T` 매개변수나 변수에 넘기면 이제 `&r.*`처럼 `r`의 빌림으로 센다(N-216). 빌림이 살아 있는
  동안 `r`을 바꾸는 `show(r, &&r)`, `var o &T = r` 뒤의 `r = ...`은 오류다. 전에는 컴파일됐고 해제된 객체를 읽었다.
  필드 · 원소 · 전역 변수에 든 `^T`는 호출 동안 참조를 쥐므로 그대로 된다.
- 배타 빌림을 든 값을 만들면서 같은 자리의 빌림도 넘기는 `show(&f, Holder{r: &&f})`는 이제 오류다. 서로 다른 필드를
  빌리는 `emit(Out{p: &&d.buf}, &d.name)`은 된다. `if` 식으로 고른 값은 어느 필드를 빌렸는지 모르므로 다른 필드의
  빌림과 함께 넘길 수 없다. 갈래마다 따로 부른다.
- 값 하나가 같은 자리의 배타 빌림과 다른 빌림을 함께 들 수 없다: 'Cannot keep an exclusive borrow and another borrow of
  the same place in one value.'
- 같은 변수의 자리이고 겹칠 수 있는지 모를 때도 오류다(N-217): 'Cannot keep an exclusive borrow and another borrow in
  one value when both can point to the same place in `xs`.' `if` 식(`P{o: &r.*, p: if (c) &&r else &&q}`), 변수 인덱스
  (`P{o: &xs[0], p: &&xs[i]}`), `scope` 호출의 결과가 그렇다. 전에는 컴파일됐고 해제된 메모리를 읽을 수 있었다.
  `T{p: &&xs[i], q: &&xs[j]}`는 두 인덱스가 달라도 오류다. 이때는 리스트와 인덱스를 넘긴다.
- 버퍼를 나눠 가진 리스트를 한 호출에 넘길 때도 실행 중에 검사한다(N-218). `ys := xs` 뒤의 `show(&ys[1][0], &&xs[1])`은
  이제 'Cannot pass an exclusive borrow of `xs[1]` together with a borrow of `ys[1][0]`, which shares its memory,
  because the function could free what the borrow points to.'로 panic한다. 전에는 함수가 해제된 원소를 읽었다. 서로 다른
  원소(`show(&ys[0][0], &&xs[1])`)는 된다. 함수를 부르는 인덱스(`ys[f()]`)나 `if` 식으로 고른 빌림은 버퍼 전체로
  견줄 수 있어, 다른 원소라도 panic할 수 있다.
- 리스트를 든 값을 `&&`로 넘기면서 그 리스트의 사본의 원소를 빌려 주면(`rows := db.rows` 뒤의
  `db.put(&rows[i], i + 1)`), 함수가 도는 동안 그 원소를 바꿀 수 없다. 다른 원소는 바꿔도 되지만, 함수 안에서 리스트
  전체를 `&&`로 빌리는 것(`for self.rows |&&r|:`)은 panic한다. 원소의 사본을 넘기면 된다.
- `eat(first()!, second()!)`에서 `second`가 오류를 돌려주면 `first`가 준 값이 해제되지 않던 것을 고쳤다. 관리되는 값이면
  프로그램 끝에 'Reference cycle'로 panic했다.
- 빌림을 돌려주는 함수의 결과에서 꺼낸 함수 값을 바로 부를 때(`first(&hs).f(clear(&&hs))`), 인자가 그 자리를 바꾸면
  프로그램이 죽던 것을 고쳤다.
- 함수 값을 `&OpaqueFunc`로 빌려 줄 때도 다른 빌림처럼 검사한다(N-219). 빌림이 살아 있는 동안의 `move f`와
  `apply(f, &&f)`는 오류다. 전에는 컴파일됐고 해제된 클로저를 불렀다. `apply(self.f, &&self.n)`도 이제
  `&self.f`를 넘길 때처럼 오류다. 바꿀 값을 지역 변수에 두고 넘긴다.

## 빌림을 돌려주는 호출과 계산한 인덱스

모두 0.5.16에도 있던 결함이다. 고치기 전에는 컴파일되고 해제된 메모리를 읽었다.

- 빌림을 돌려주는 함수의 `scope` 매개변수가 첫째가 아닐 때(`fn pick2(n int, scope h &H) -> scope &H`) 공유 빌림을 거친
  쓰기를 막지 않았다(N-190). 이제 `pick2(1, h).xs = v`는 'Cannot replace a managed value through a shared borrow.
  Declare the borrow as `&&T`.', `pick2(1, h).xs.append(v)`는 'Cannot borrow exclusively through a shared borrow.
  Declare the borrow as `&&T`.'다. 첫째 매개변수일 때와 같다.
- 계산한 인덱스로 `^T` 원소를 빌려 준 `scope` 호출(`swap(&es[i - 1])`)이 도는 동안 함수가 리스트를 바꾸면(`es = {}`)
  이제 panic한다(N-179). 인덱스는 전처럼 한 번만 계산한다.
- `r := via(&j.n)`(`scope n &^N`)처럼 참조의 대상을 빌린 결과를 지역 변수에 담으면, 다른 이름으로 그 대상을 바꾸는
  것(`j2 := j` 뒤의 `j2.n.xs = {}`)도 이제 panic한다(N-180). 전에는 `j.n` 자리만 지켰다.
- 지역 변수가 계산한 인덱스를 거쳐 안쪽 리스트의 원소를 빌리면(`ys := xs` 뒤의 `o := &ys[k + 0][0]`), 사본으로 그
  원소를 바꾸는 `put(&&xs[0][0])`이 이제 'Cannot change `xs[0][0]` while a local borrows `ys[k + 0][0]`, ...'로
  panic한다(N-222). 인덱스는 그 문장에서 한 번만, 쓴 순서대로 계산한다. 리터럴, 옵션, `scope` 호출의 결과, 다중
  선언, `if` · `while` 캡처에 담아도 같다. 이런 선언은 숨은 지역 변수를 블록 끝까지 쓰므로, 한 함수에 50개쯤 두면
  'Too many local variables'다.
- 그런 빌림이 제자리에서 코드를 돌리는 피연산자 뒤에 있으면(`W2{a: elem(&ys[0][0]), b: &ys[k + 1][0]}`) 검사할 수
  없어 컴파일 오류다: '`ys[k + 1][0]` borrows into the elements of a list at a computed index after an operand that
  runs code, so the borrow cannot be checked while a local keeps it. Compute that operand or the index in a statement
  before this one.'

## 버퍼를 나눠 쓰는 지역 목록 (N-56)

`[]T` 사본은 버퍼를 나눠 쓰는데, 원소가 메모리를 소유하는 목록에서 다른 이름으로 원소를 바꾸면 빌린 쪽이 해제된 메모리를
읽던 남은 꼴을 닫았다. 모두 0.5.16에도 있던 결함이다. 이제 panic한다.

- 값 캡처 루프(`for xs |x|`)도 도는 동안 원소를 표시한다. 버퍼를 나눠 쓰는 다른 이름(전역 변수, 사본, 값으로 받은
  인자)으로 도는 중인 목록의 원소를 바꾸면 'Cannot change `G[0]` while a call or a loop up the stack borrows `steps`,
  ...'로 panic한다. 전에는 캡처가 원소를 붙잡아 동작했다. 바꾸는 것은 루프 뒤로 미루거나 원소의 사본을 돈다. 전역
  변수를 도는 루프(`for G |x|`)도 같다. 전에는 전역 · 참조 경로의 값 캡처는 표시하지 않았다.
- 순서 바꾸기(`sort`, `sort_by_key`, `reverse`)가 옮기는 원소의 일부만 표시돼 있으면 panic한다: 'Cannot change `the
  order of the elements` while ...'. 버퍼를 나눠 쓰는 더 긴 목록이 빌린 원소를 표시 밖 칸으로 옮긴 뒤 그 칸을 바꾸면
  해제된 메모리를 읽었다(`t := &xs[0][0]` 뒤의 `all.reverse()`와 `all[2] = ...`, 원소 하나를 빌린 인자
  `go(&xs[0][0], xs)` 안의 `ys.reverse()`). 옮기는 원소를 표시가 모두 덮거나 하나도 덮지 않으면 전처럼 통과한다. 원소를
  수신자로 받은 메서드가 그 목록을 정렬하는 것(`h.ps[0].rank(h.ps)` 안의 `all.sort(...)`)도 panic한다. 수신자가 원소
  하나를 빌리기 때문이다. 정렬은 비교 함수를 다 부른 뒤 원소를 옮기기 직전에 한 번 더 검사한다. 원소 타입이 payload를
  칸 안에 가지면(payload 있는 `enum`, 옵션, result, 그런 필드를 가진 구조체) 표시가 모두 덮어도 panic한다.
  `switch xs[0]: case .s |&x|` 뒤에 사본으로 `reverse`하면 칸에 다른 case가 들어와 `x`가 다른 타입의 값을 읽었다.
  `str`과 `Slice`의 내부 필드 `buf`는 비공개가 됐다. `&xs[0].buf.?`를 든 채 순서를 바꾸면 `buf`가 없는 원소가 칸에 들어와
  null을 읽었다. 이제 'Cannot access the private ...' 컴파일 오류다.
- `PtrSpan`으로 관리형 원소를 쓰는 것(`p[0..3][1] = v`)도 `Ptr`처럼 표시와 견준다.
- 관리형이 아닌 값도 case가 바뀌면 payload 안의 borrow가 위험해지는 타입이면 같은 검사를 받는다(N-229 · N-231).
  payload에 함수, 포인터, borrow, `error`, `symbol`, 다른 case를 가진 `enum` · 옵션 · result다(`case f fn() -> int`,
  `?fn() -> int`). `switch c: case .f |&x|` 안에서 `c = C.n(1)`로 다른 case를 대입하면 함수 포인터 자리의 정수를
  불렀다. 이제 지역 변수 · 필드 대입은 관리형 값처럼 컴파일 오류이고, 다른 이름으로 바꾸면 'Cannot change `ys[0]`
  while a local borrows `xs[0]`, ..., because the borrow would point to the payload of another case. ...'로 panic한다.
  `?int` · `?float` · `!int` · `?error` · payload 없는 `enum` 옵션처럼 payload가 평범한 데이터인 타입은 그대로다.
  깨지는 변경: 공유 borrow로 그런 값을 바꾸는 것(`&` 메서드의 `self.cb = none`, `p &C`의 `p.* = v`)은 'Cannot replace
  a value that holds a case through a shared borrow' 컴파일 오류다. `&&self`로 받는다. 그런 전역 변수를 지역 변수가
  `&&G`로 빌리는 것도 관리형 전역처럼 컴파일 오류이고, `p := &G`를 든 채 함수가 `G = ...`를 하면 panic한다. 원소가
  관리되지 않으면 값 캡처 루프 안의 `xs[i] = none`은 전처럼 된다.
- `[&]T` 매개변수로 받은 span의 원소를 빌리면(`switch cs[0]: case .s |&x|`, `t := &cs[0][0]`) 그 원소를 표시한다
  (N-230). 함수가 사본으로 원소를 바꾸거나 순서를 바꾸면 해제된 메모리나 다른 case를 읽었다. 원소인 목록을 span으로
  넘기면(`f(xs[0], xs)`) 호출 동안 그 원소를 표시한다. `[][]int`에서도 `ys[0] = ...`가 span이 가리키는 버퍼를 해제했다.
  공유 span(`[&]T`)으로 그런 원소를 바꾸는 것(`cs[0] = v`)은 관리형 원소처럼 컴파일 오류다. `scope` 함수가 span
  원소의 borrow를 돌려주면(`fn pick(scope cs [&]C) -> scope &C`) 받는 지역 변수나 호출 동안 원소를 표시한다. 문장이
  만든 span의 원소를 지역 변수에 두는 것(`t := &cs[0..][0]`)은 컴파일 오류다. span을 먼저 지역 변수로 둔다. span
  지역 변수(`s := xs.span()`)와 내장 slicing으로 만들어 넘긴 span(`ini(cs[1..])`)은 원소를 표시하지 않아서
  `s.init(v)` · `s.reverse()`가 자기 표시에 걸리지 않는다. `scope` 함수가 돌려준 값을 바로 넘기면(`g(first(xs), xs)`,
  `ini(id(cs))`) 호출 동안, 지역 변수에 두면(`t := id(cs)`) 그 지역 변수가 사는 동안 원소를 표시한다. 그 사이에
  원소를 바꾸면(`t.init(v)`) 전에는 돌던 코드도 panic한다. span으로 쓰려면 `cs[1..]`처럼 직접 자른다.
- `[]str`의 `set_last`가 'Cannot replace a managed value through a shared borrow' 컴파일 오류였다. 이제 동작한다.
  `Span.init`은 표시된 원소를 덮어쓰면 panic한다. 관리형 원소의 `Span.set`은 전처럼 컴파일 오류다. 지역 `[N]T`가
  span과 원소 borrow를 함께 빌려 주는데, 그 borrow에는 표시가 없다.
- `reverse`는 관리형 원소와 사용자 `@copy`가 있는 원소를 바이트로 옮긴다. 사용자 `@copy`가 있는 원소를 복사한 뒤 옛 원소를 파괴해서, 원소 안을 빌린
  것(`t := &ws[0].items[0]` 뒤의 `ws.reverse()`)이 해제된 메모리를 읽었다. 이제 `@copy` · `@deinit`을 부르지 않는다.
  참조 계수 증감도 없어져 `[]str`의 `reverse`가 약 3분의 1 빨라졌다.
- 원소를 빌린 인자(`go(&xs[0][0], xs)`)는 호출 동안 그 원소를 표시한다. 함수가 받은 사본으로 그 원소를 바꾸면 panic하고,
  다른 원소는 바꿀 수 있다.
- `&&`로 원소를 받은 함수가 그 안을 빌린 채 다른 사본으로 원소를 바꾸면(`r := &row.*[0]` 뒤의 `v[0] = ...`) panic한다.
- 호출이나 계산한 키의 맵이 돌려준 slice에 쓰는 것(`id(xs)[0] = v`, `m[key][0] = v`)도 검사한다. 자리는 전처럼 키,
  인덱스, 값을 계산한 뒤에 찾는다.
- 안쪽 블록에서 바깥 지역 변수에 담은 빌림(`if c: best = &xs[i][0]`)은 그 변수의 빌림이 끝날 때까지 표시한다. 루프가
  앞 반복에서 담은 빌림도 다음 반복까지 간다. 그 변수를 복사한 지역 변수(`other := best`)도 표시를 따로 갖는다. 그런
  변수에 표시를 둘 수 없으면 컴파일 오류다: '`best` would keep a borrow into the elements of a list after this block
  ends, but the list is checked only while the block runs. Declare a new local in this block for the borrow.'
- 원소 쓰기의 검사는 표시가 하나도 없을 때 분기 하나로 지나간다(새 명령 `borrow_check`). 아무 코드도 돌지 않는 구간의
  표시(인라인된 `xs[i].get()`)는 기록하지 않는 검사로 줄인다.
- 매개변수와 캡처(`if o |p|:`)도 안쪽 블록이 원소 borrow를 담으면 숨은 지역 변수에 표시를 둔다. 전에는 표시가 블록
  끝에서 끝나 해제된 메모리를 읽을 수 있었다.
- borrow나 맵을 거쳐 찾는 목록의 원소 쓰기(`pick(&&h).xs[0] = v`, `m[key][0] += v`)도 검사한다. 다시 찾을 수 없는 목록의
  원소 쓰기는 컴파일 오류다: 'Cannot change an element of `...`: the list cannot be found again to check the change against
  the borrows of its copies. ...'.
- 앞 인자의 인덱스가 코드를 돌리는 호출(`show(&&xs[change(&&ys)], &ys[1][0])`)은 그 인덱스를 먼저 계산하고 뒤의 원소
  borrow 인자를 표시한다.
- 남은 꼴: `str` 지역 변수 키로 맵 안 slice의 원소를 빌리거나 `+=`로 키우는 것(`t := &m[key][0][0]`,
  `m[key][0] += {...}`)은 맵의 바깥만 본다(N-226). 앞 인자가 borrow를 돌려주는 호출이면(`show(pick(&&ns), &xs[0][0], xs)`)
  뒤의 원소 borrow 인자를 표시하지 않는다(N-227).

## 옵션과 반복의 캡처

- `if opt |x|`, `while opt |x|`, `for xs |x|`가 `^T`와 함수 값을 복사하지 않고 `x`로 옮긴다. 리스트에 든 클로저를 부르는
  벤치(`call/closure`)가 약 2.4배 빨라졌다.
- 캡처를 본문에서 다시 대입하면 옛 객체가 그 자리에서 소멸한다. 전에는 블록 끝에서 소멸했다.

## 문서 사이트 개편과 대화형 tour

- 문서 사이트에 첫 화면(`index.html`)이 생겼다. 매뉴얼은 `docs.html`이고, anchor가 붙은 옛 링크는 그리로 넘어간다.
- 매뉴얼과 API 페이지에 옆 목차, 제목과 본문 검색(`/`), 밝은 테마, 코드 복사와 "Playground에서 열기" 버튼을 넣었다.
  `<host>`처럼 꺾쇠가 든 인라인 코드가 화면에서 사라지던 것을 고쳤다.
- 대화형 튜토리얼 tour(`play/tour.html`)를 더했다. 수업 26개가 브라우저에서 돌고, 과제를 풀면 출력으로 판정한다.
  뒤쪽 절반은 주문 도메인을 타입으로 모델링한다(record · choice · newtype · error set · 의존성을 인자로).
- 매뉴얼 예제 가운데 0.5.16으로 컴파일되지 않던 11곳을 고쳤고, 장 머리에 배경 설명(`Background`) 12개를 더했다.
  "Threads."의 메모리 공유 서술을 실제 동작에 맞게 고쳤다.
- 도구: `task docs:check`(매뉴얼의 `cy` 블록을 기준선과 비교), `task tour:check`(tour 수업을 wasm에서 실행).
  결정은 `docs/decisions/project_docs_site.md`에 있다.

## 벤치

- 벤치 13개(구조체 리스트, 부동소수, 분기, trait 호출, 클로저 호출, 줄 처리, 맵 집계, 정렬, JSON, 정규식, 파일, 문자열
  만들기 둘)에 Python, Lua, Node 짝을 더했다. `fib` · `for` · `heap`은 본문을 10번 돌고, `time:`은 전처럼 첫 실행이다.
- `task bench:compare`: Cyber, Python, Lua, LuaJIT, Node를 번갈아 재서 표로 찍는다(`src/tools/bench_compare.cy`). 결과는
  `docs/performance.md`에 있다.
- `src/tools/bench.cy`는 본문을 여러 번 도는 스크립트에서 'Load' 줄을 찍지 않는다.

## 성능

아래 첫 항목(`memset`)만 고친 빌드보다 계산 위주 벤치 여덟 개의 시간이 38%, 나머지 열한 개가 13% 줄었다. 계산 벤치는
Python의 0.32배, Lua의 0.70배 시간이다. 컴파일은 0.5.16보다 6 ~ 13%(1 ~ 3 ms) 느려졌다. 각 항목의 숫자는 바로 앞
항목까지 넣은 빌드와 비교한 값이다.

- arm64 macOS 빌드에서 긴 문자열에 `s += 'x'`를 되풀이하는 코드가 0.5.15의 속도로 돌아왔다. 0.5.16에서는 시스템의
  `memset` · `memcpy` 대신 Zig의 느린 판이 링크되어 약 1.9배 느렸다(`src/cache.zig`). `task verify`의 18단계
  (`src/tools/check_system_mem.sh`)가 이것을 검사한다.
- 바이트코드가 짧아졌다. 비교와 점프를 한 명령으로 합치고, 작은 상수를 명령 안에 넣고, 루프의 조건을 끝에서 한 번 더
  검사해 한 바퀴의 점프를 하나로 줄였다. `xs[i]`의 주소 계산과 읽기 · 쓰기도 한 명령이다. 실행하는 명령이 벤치에서
  25%, 예제에서 26% 줄었고, CPU 시간은 벤치 평균 8.5%(`fib` 26%, `collatz` 23%, `heap` 21%, `for` 12%) 줄었다.
- 컴파일러가 함수마다 값의 흐름을 본다. `for xs |x|`의 반복자가 만드는 옵션, 인라인된 함수의 매개변수 복사, 앞의 조건이
  이미 보인 인덱스 검사(`while i < xs.len(): xs[i]`)가 없어진다. CPU 시간이 벤치 평균 6.5%(`for` 46%, `heap` 16%), 예제
  평균 12% 줄었다. `dup_finder` 예제는 4배 빨라졌다. 컴파일 시간은 0.4 ~ 6.3% 늘었다.
- trait 메서드 호출과 함수 값 호출이 빨라졌다. 바이트코드 함수를 부를 때 VM이 Zig를 거치지 않는다. 참조 계수, 빌림 표시,
  작은 객체의 할당과 해제도 VM 명령이다. `if opt |x|` · `while opt |x|` · `for xs |x|`는 `str`과 `^Dyn[T]`를 복사하지
  않고 `x`로 옮긴다. CPU 시간이 벤치 평균 6.5%(`shapes` 53%, `collatz` 15%, `fiber` 11%) 줄었다.
- 포인터 너머의 같은 자리를 되풀이해 읽지 않는다. `self.nodes[a]`와 `self.nodes[b]`가 이어지면 `nodes`의 길이와 버퍼를
  한 번만 읽는다. CPU 시간이 `heap` 32%, `shapes` 18%, `particles` 13% 줄었고 예제는 그대로다. 컴파일 시간은 0.6 ~
  4.9% 늘었다.
- 문자열 · 맵 · 정렬 · JSON의 기본 연산이 빨라졌다(성능 계획 1단계, `docs/specs/2026-12-25-perf-next-plan.md`).
  - `str`의 대소 비교(`<` · `<=` · `>` · `>=` · `compare`)와 `int.parse`, `split(sep)` · `lines()`, `[]str` · `Array[str]`의
    `join`이 네이티브 함수를 부른다. 인자 없는 `trim()` · `split()`과 JSON 파서는 경계 검사 없이 바이트를 읽는다.
  - `get_or_put`은 새 키를 넣을 때 표를 한 번 덜 찾는다. 슬라이스가 혼자 가진 버퍼를 키울 때 원소를 복사하지 않고 옮긴다.
    `sort(less)`는 인덱스를 받는 클로저를 거치지 않고 원소를 바로 비교한다.
  - JSON은 문자열의 평범한 바이트를 네이티브로 건너뛰고, `stringify`는 값을 복사하지 않고 빌려서 쓴다.
  - 가장 빠른 실행의 시간이 `text/lines` 45%, `map/count` 25%, `sort/records` 52%, `json/roundtrip` 29%,
    `string/build` 41% 줄었다. `str`의 `<`는 84 ns에서 32 ns, `int.parse`는 172 ns에서 29 ns가 되었다.
  - 네이티브로 옮긴 루프는 중단 검사를 하지 않으므로, 같은 일에 쓰는 fuel이 준다. 결과는 같다.
  - `str`의 대소 연산자가 빌림을 받으므로 `&str`끼리도 비교한다(`a < b`, `a &str`). 전에는 'Cannot find the symbol `<` in
    `&str`.' 오류였다.
- `str`의 `len()`, `s[i]`, 대소 비교(`<` · `<=` · `>` · `>=` · `compare`)가 VM 명령 하나다(성능 계획 2단계 1번). 호스트
  함수를 부르지 않으므로 `s.len()`은 3.0에서 2.4 ns, `s[i]`는 4.5에서 3.6 ns, `str`의 `<`는 32에서 27 ns가 되었다(빈
  루프를 포함한 값). `s[i]`가 범위를 벗어날 때의 'Out of bounds.' panic과 trace는 그대로다. `str.len`을 함수 값으로
  쓰는 코드도 그대로 된다.
- 문자열을 복사하고 곧 소멸시키는 짝을 컴파일러가 지운다(성능 계획 2단계 2번, `src/mir_pair.zig`). 인라인된 `str` 매개변수,
  옮겨지기만 하는 지역 변수, 맵 원소를 잠깐 읽는 복사가 대상이다. 네 벤치에서 실행되는 복사 · 소멸 명령이 0.44배가 되었고,
  `map/count`는 27.2에서 20.8 ms, `text/lines`는 9.3에서 8.0 ms가 되었다. 참조 계수 추적(`trace_retains`)의 수가 그만큼
  줄 수 있다. 컴파일은 1.7 ~ 3.1% 느려진다.
- 값 캡처 루프(`for xs |x|`)가 원소마다 하던 참조 계수 증감을 컴파일러가 지운다(성능 계획 2단계 3번, `src/mir_elem.zig`).
  루프가 버퍼를 표시하므로 원소가 도는 동안 풀리지 않는다. 캡처와 그 사본을 읽거나 부르거나 빌리기만 하고 루프 밖으로
  내보내지 않을 때다. 함수 값 · `^T` · `^Dyn[T]` 원소가 대상이다.
  `call/closure`는 5.32에서 4.68 ms, `trait/shapes`는 4.65에서 4.06 ms, `struct/particles`는 3.89에서 3.58 ms가 되었다
  (가장 빠른 실행). 참조 계수 추적(`trace_retains`)의 수가 그만큼 줄 수 있다. 컴파일은 1.2 ~ 1.4% 느려진다.
- 내장 목록 · span · `str`의 인덱스(`xs[j]`)는 아무것도 바꾸지 않는 호출로 본다(성능 계획 2단계 4번). `xs[i] == xs[j]`
  (`[]str`)의 왼쪽 값을 숨은 지역 변수에 복사하지 않고 빌림 표시도 하지 않는다. 루프 본문이 25에서 11 명령이 되었고,
  이 비교를 되풀이하는 미세 측정이 0.15에서 0.10초가 되었다. 원소를 값으로 꺼내며 사용자 `@copy`를 부르는
  `[&const]T`의 인덱스는 전처럼 호출로 본다. 두 인덱스가 모두 범위를 벗어날 때 어느 쪽이 먼저 panic하는지는 그대로다.
  값으로 받는 receiver의 인덱스와 문장을 더하는 인자(`xs[i].fmt(.dec, {width: opt(ys[j]) ?else 0})`)는 'Internal error:
  the code generator does not cover `call` ...'였고 이제 컴파일된다.
- `str` 인자를 복사하지 않고 빌려 준다(성능 계획 2단계 5번, `docs/decisions/project_param_borrow.md`). 실행된 문자열
  복사 · 해제가 `map/count`에서 11.2M에서 7.2M, `json/roundtrip`에서 4.9M에서 4.1M으로 줄었고, `map/count`가 3.6%,
  `text/lines`가 1.7% 빨라졌다. 인라인된 함수의 매개변수가 남기던 사본은 컴파일러가 지운다(`src/mir_pair.zig`).
- `str` · `^T` · 함수 값과 그런 구조체만 담고 `@copy` · `@deinit`이 없는 구조체 인자도 빌려 준다. 원시 포인터로 읽은
  값(`buf[i]` of `Ptr[T]`)도 복사하지 않아, 비교 함수를 부르는 `sort`가 원소를 복사하지 않는다. `sort/records`가 18%
  빨라졌다.
- 옵션과 choice 매개변수도 빌려 준다. 옵션은 payload가 빌려 주는 타입일 때(`?str`, `?Record`, `?^Node`), choice는 관리형
  payload가 모두 빌려 주는 타입이고 프로그램의 `@copy` · `@deinit`이 없을 때다. 그런 필드를 가진 구조체도 빌려 준다.
- `-> never`로 선언한 호스트 함수가 실수로 돌아오면 다음 코드로 흘러가지 않고 멈춘다.
- 조건이 비교 하나인 루프의 본문은 이제 65535칸까지 된다. 전에는 32767칸이었다.

## 예제가 찾은 std의 마찰

데이터 예제(`project_data_examples.md` "마찰")가 우회한 것을 std에서 고쳤다(`project_example_friction_std.md`).

- 목록(`[]T`, `Array`, `[&]T`, `[&const]T`)에 `any(pred)`, `all(pred)`, `index_by(pred)`가 생겼다. 처음 결과를 정하는
  원소에서 멈춘다. 빈 목록의 `all`은 참이다. 전에는 `count(pred) > 0`으로 끝까지 셌다.
- 깨지는 변경: `float.parse`와 `float(s)`가 10진 수만 읽는다. 숫자 사이의 `_`(`'1_000'`)와 16진(`'0x10'`, `'0x1p3'`)은 이제
  수가 아니다(`float.parse`는 `error.InvalidCharacter`, `float(s)`는 0). 데이터를 읽는 함수라 Cyber 리터럴 꼴을 받지 않는다.
  `int.parse`와 같고, Rust `f64::from_str`과 같다. `inf` · `infinity` · `nan`은 대소문자 없이 받는다.
- `float.fmt`에 `exp`가 생겼다. `true`면 늘 지수(`1.5e20`, `2.5e-7`, `+`와 앞 0이 없어 Cyber 리터럴로 다시 읽힌다),
  `false`면 쓰지 않는다. 깨지는 변경: `exp`를 주지 않으면 `digits`가 Python `g`처럼 고른다. 소수점 앞 자리가 `digits`보다
  많거나 첫 자리가 소수점 뒤 5자리 이상이면 지수다(`1200.0.fmt({digits: 2})`가 `1200.0`에서 `1.2e3`,
  `0.000000621371192.fmt({digits: 6})`이 `6.21371e-7`). 전처럼 쓰려면 `exp: false`. `digits` 없는 `fmt()`와 `places`는
  그대로다.
- `csv.parse_rows(text)`가 행마다 시작 줄(`Row.line`)과 칸(`Row.fields`)을 준다. 여러 줄 칸, 건너뛴 빈 줄 · 주석 줄이
  있어도 편집기의 줄 번호와 같다. `csv.Options.keep_blank`가 참이면 빈 줄을 빈 칸 하나인 행(`{''}`)으로 읽어, 열이 하나인
  표의 빈 칸이 사라지지 않는다.
- `term.display_width(text)`: 터미널에서 차지하는 칸 수. 전각 문자(East Asian Width `W` · `F`, 한글 · CJK · 대부분의
  이모지)는 2, 결합 문자 · 서식 문자 · 제어 문자 · 이스케이프 시퀀스와 풀어 쓴 한글의 중성 · 종성(macOS 파일 이름)은 0이다. 전각
  글자 뒤의 피부색 수식자는 0, 1칸 글자 뒤의 VS16(U+FE0F)은 그 글자를 2로 넓힌다.
  표가 한글 칸에서 어긋나지 않는다. 데이터는 Unicode 18.0.0이고, 표는 `src/tools/gen_term_width.cy`가 만든다.

## 도메인 예제가 찾은 마찰

- newtype과 다른 tuple을 `const`로 만들 수 있다. 홀로(`const Dime = Cents{10}`), 표의 필드와 원소로, 줄여 쓴 `{10}`으로,
  옵션 필드(`c ?Cents`의 `c: {10}`)로 된다. 전에는 'This compile-time expression is not supported: `init_expr`.'(`{10}`은
  `init_lit`)였다. 필드 수가 틀리면(`Cents{}` 포함) 실행 시간과 같은 'Expected 1 arguments, found 0.', 다른 모듈의 private
  필드면 'Cannot access the private field `0` ...'이다. 필드 이름이 있는 구조체를 위치로 만들면(`const A = Pt{1, 2}`)
  'Expected an initializer with fields.'다. `@init_sequence`를 가진 타입의 리터럴은 실행 시간처럼 그 함수가 먼저이고, 컴파일
  타임에는 아직 'Cannot make a `L` from this initializer at compile time.'이다(전에는 'TODO'나 FormatError).
- payload에 `str` · 슬라이스 · 그것을 가진 구조체가 있는 choice를 `spawn` · `s.spawn`의 인자와 결과로 보낼 수 있다. case마다
  payload를 `@send`로 보내고, 규칙은 구조체와 같다(`NoCopy`이거나 `@deinit`이 있으면 choice의 `@send`가 필요하다). choice가
  `@send`를 선언하면 그것으로 보낸다. 전에는 payload가 값뿐인 choice만 됐고 나머지는 'Expected sendable: `A`. ...'였다. 이
  문구의 보낼 수 있는 목록에 choice가 더해졌다.
- 깨지는 변경: payload가 값뿐이라도 `@deinit`을 가진 choice는 `@send` 없이 보낼 수 없다. 같은 구조체와 같다. 전에는 바이트로
  복사됐다.
- 컴파일 타임의 고정 배열이 원소를 먼저 평가하고 배열을 만든다. 원소 하나가 오류이면 전에는 만들던 배열이 남았다.

## 동작이 조금 바뀐 것

- 깨지는 변경: `error`와 `symbol` 값이 `int` 자리에 조용히 들어가지 않는다(N-235). `var x int = error.Foo`, `fn f() -> int`의
  `return error.Foo`, `n ?else error.Foo`는 이제 'Expected type `int`, found `error`.'다. 전에는 컴파일되고 이름의
  번호(`53`)가 나왔다. 오류를 돌려주는 함수의 반환 타입은 `!int`로 쓴다. 번호가 필요하면 `int(x)`나 `as[int] x`로 쓴다.
  `switch`의 `case`도 `==`처럼 종류가 다르면 오류다: 정수에 `case error.Foo`, `symbol`에 `case 54`나 범위, `error`에
  `case symbol.Foo`. 전에는 번호가 같으면 맞았다. `Ptr[int]`와 `Ptr[error]` · `Ptr[symbol]` 사이도 `as`로만 바뀐다.
- `fn f(x int)`와 `fn f(x error)`가 있을 때 error set의 값을 넘긴 호출이 `error` 쪽을 고른다. 전에는 'The call is
  ambiguous: ...'였다.
- Linux에서 `os.num_cpus()`가 된다. 전에는 늘 'TODO: pop_count' panic이었다(N-195). 이 프로세스가 쓸 수 있는 CPU의 수라서
  `taskset`과 컨테이너의 `--cpuset-cpus`를 따른다. CPU 시간 제한(`--cpus`)은 보지 않는다. 시스템이 알려 주지 않으면 1이다.
  전에는 macOS에서도 그때 오류 번호가 CPU 수로 나왔다.
- CPU 수를 읽는 호출을 `EPERM`으로 거부하는 Linux 샌드박스에서도 `cyber`가 시작한다. 전에는 'attempt to use null value'로 중단됐다.
- Windows의 `os.get_env`가 ASCII가 아닌 이름과 값을 바르게 읽는다. 전에는 이름이 한글이면 `none`이었고 값 `값é`는 깨진
  2바이트였다. 빈 값은 이제 다른 플랫폼처럼 `''`다. 전에는 `none`이었다(N-196).
- 슬라이스가 커질 때 원소를 복사하지 않고 옮기므로, 복사할 수 있는 원소 타입의 `@deinit`이 그만큼 덜 돈다. 전에는 커질
  때마다 원소를 복사하고 옛 버퍼의 원소를 소멸시켰다.

- 옵션에서 꺼낸 `x`(`if opt |x|`)가 `^Dyn[T]`일 때, 본문에서 `x`에 새 값을 넣거나 `x`를 옮기면 옛 값의 `@deinit`이 그
  자리에서 돈다. 전에는 블록 끝에서 돌았다. 평범한 지역 변수와 같아졌다.
- 인덱스의 범위 panic이 소스 순서를 따른다. `ss[xs[i]..(ys[j] + (opt(k) ?else 0))]`처럼 뒤쪽 범위 끝이 문장을 더하면
  전에는 `ys[j]`가 먼저 panic했고, 이제 `xs[i]`가 먼저다. 빌려 주는 receiver와 인덱스 인자 둘(`ps[i].nm(xs[j], ys[j])`)도
  전에는 인자가 먼저였고, 이제 인자가 하나일 때처럼 receiver `ps[i]`가 먼저다.
- `h.xs[0] == h.xs[f()]`에서 `f`가 `h.xs`를 바꾸면, 전에는 왼쪽 원소의 빌림 표시 때문에 'Cannot change `gh.xs` while a
  call or a loop up the stack borrows ...' panic이 났다. 이제 왼쪽 값을 `f` 전에 복사해 두고 비교한다.
- 빌림 충돌 panic의 trace에서 `core`의 `@borrow_mark` 줄이, `^Dyn[T]`의 `@deinit` 안에서 난 panic의 trace에서 `core`의
  `@destruct` 줄이 빠진다.
- `str` 매개변수를 호출한 쪽이 빌려 준다(`docs.md` 'Passing arguments'). 읽기만 하는 함수에는 복사가 없다. 함수가
  매개변수를 저장 · 캡처 · 반환하면 그 자리에서, 바꾸면(`s = s.trim()`, `&&s`) 시작할 때, 옮기면(`move s`) 그 자리에서
  복사한다. 호출한 쪽의 값은 전처럼 바뀌지 않는다. `meta.trace_retains()`의 수가 달라질 수 있다.
- 그런 구조체 매개변수도 호출한 쪽이 빌려 준다. 멤버를 바꾸거나 옮기거나 `&&` 수신자 메서드 · 연산자를 부르는 함수는
  시작할 때 복사한다. 같은 호출에서 수신자를 `&&`로 빌리며 그 값을 인자로 넘기는 것(`x.absorb(x)`, `fn (&&Rec)
  absorb(o Rec)`)은 'Cannot pass an exclusive borrow of `x` together with another argument that borrows `x`.' 오류다. 전에는
  인자가 복사본이라 통과했다. 인자를 따로 복사해 넘긴다(`y := x; x.absorb(y)`).
- 지역 변수의 멤버 · 원소나 포인터 뒤의 값(`b.name`, `xs[0]`, `p.name`)을 `sink` 매개변수나 `fn (sink T)` 메서드에
  넘기면 복사한다. 전에는 복사 없이 넘겨 받은 함수와 원래 자리가 같은 값을 두 번 해제했다. 지역 변수 자체는 전처럼
  옮겨진다. 멤버를 넘겨 주려면 `move b.name`을 쓴다.
- 템플릿의 `sink` 매개변수(`sink x %T`, 계산된 타입)에 넘긴 지역 변수도 옮겨진다. 전에는 복사되어 호출 뒤에도 쓸 수
  있었다. 이제 뒤에서 쓰면 '`s` was moved at 4:10. ...' 오류다.
- 지역 변수를 `sink` 매개변수에 넘기는 것이 `move x`와 같은 검사를 받는다. 전에는 검사 없이 지역 변수를 끝내, 루프 밖
  지역 변수를 루프 안에서 넘기면 두 번 해제했고, 빌림이 살아 있으면 해제된 값을 읽었고, 한 분기에서만 넘기면 새었다. 이제
  'Cannot move `u` here: it is declared outside the loop, ...', 'Cannot move `a` while a borrow of it is alive.' 같은
  오류이고, 한 분기에서 넘기는 것은 다른 분기가 해제한다. `and` · `or`의 오른쪽에서 넘기는 것도 `move`처럼 오류다.
  해제할 것이 없는 값(`int`, 참조 없는 구조체)도 `sink`로 넘기면 전처럼 옮겨지므로, 루프 밖 지역 변수를 루프 안에서
  넘기면 이제 같은 오류다. 전에는 통과했다. 값을 복사해 넘기거나(`n2 := n`) 매개변수에서 `sink`를 뺀다.
  뒤에서 쓰면 나는 오류도 'is no longer alive' 대신 옮긴 자리를 알려 준다('`s` was moved at 4:10. ...').
- `meta.consume(x)`가 `x`의 타입에 붙은 `@deinit`만 건너뛰고 멤버는 정리한다. 전에는 멤버도 정리하지 않아 `str` · 목록
  같은 멤버가 새었고, `s := self.s`로 읽어 두어도 원본이 새었다. `@deinit`이 없는 타입(`^T`, `str` 포함)은 보통처럼
  해제한다. 원시 포인터로 넘기려고 `^T`를 `consume`으로 붙잡아 두던 코드는 이제 참조를 잃는다. 검사도 `move x`와 같다:
  빌림이 살아 있거나 루프 밖 지역 변수를 루프 안에서 끝내면 오류이고, 한 분기에서 끝내면 다른 분기가 해제한다.
- 함수 타입이 `sink`를 지닌다. `fn(sink str) -> int`는 전에는 `fn(str) -> int`가 되어 `sink` 함수를 넘길 수 없었다.
  이제 `fn eats(sink s str)`를 그 타입에 넘길 수 있고, `fn(str) -> int`와는 다른 타입이다.
- 옵션 · choice 매개변수도 호출한 쪽이 빌려 준다. 값이나 payload의 멤버를 바꾸거나(`t = .word(s)`, `t.!pair.a = s`,
  `o?.bump()`) `&&` 수신자 메서드를 부르는 함수는 시작할 때 복사한다. 같은 호출에서 그 값을 `&&`로 빌리면 구조체와 같은
  'Cannot pass an exclusive borrow ...' 오류다.
- choice나 옵션의 payload 멤버를 옮기는 것(`move t.!pair.a`, `move o.?.a`)은 'Cannot move a member out of the payload of a
  choice or an option. ...' 오류다. 전에는 컴파일러가 panic('Expected .struct_t, found .choice.')했다. payload 전체는 전처럼
  옮길 수 있다(`move t.!pair`).
- `^T`나 함수 값 매개변수에 새 값을 넣거나 옮길 수 있다. 전에는 'TODO: Write to a reference parameter.'와 'Cannot move
  a reference parameter.' 오류였다.

## 예제

- `examples/text_diff.cy`: 두 텍스트 파일의 줄 차이를 `diff -u`처럼 보인다. Myers 알고리즘으로 가장 적은 지우기 ·
  더하기를 찾고, `-U=` 문맥, `-b` · `-i`(공백 · 대소문자 무시), `-p`(hunk의 함수 줄), `\ No newline at end of file`,
  `diff`의 종료 코드(0 같음, 1 다름, 2 문제)를 따른다. Data 범주. 매뉴얼에는 줄바꿈을 지키는 `split('\n')`, `%{`가 든
  텍스트를 담는 여러 줄 raw 리터럴, 두 `!T` 호출을 고르는 `if` 식에 붙인 `!else` 하나를 더했다.
- `examples/json_query.cy`: `jq`의 작은 부분집합. 경로(`.a.b`, `."키"`, `.[0]`, `.[-1]`, `.[2:4]`, `.[]`), `|`, `,`, 비교,
  `and` · `or`, 배열 · 객체 만들기(`{name, (f): v}`), `length` · `keys` · `type` · `not` · `sort` · `add` · `select` ·
  `map` · `sort_by` · `group_by` · `has` · `test`를 `peg` 문법으로 읽고 캡처 트리를 걸으며 평가한다. 입력은 JSON 하나나
  JSON Lines, 종료 코드는 jq와 같다(2 인자 · 파일, 3 필터, 5 입력 · 실행). jq 1.8과 필터 400여 개의 출력을 대조했다.
  매뉴얼에는 빈 부분의 캡처가 자리를 지키는 것, 우선순위 단계마다 이름 붙인 캡처를 두는 문법 짜기, 앞이 같은 두 선택을
  한 규칙으로 합쳐 중첩에서 일이 두 배로 늘지 않게 하는 법을 더했다.
- `examples/csv_check.cy`: CSV를 TOML 스키마로 검사한다. 열마다 종류(`str` · `int` · `float` · `bool` · `date`),
  `required`, `unique`, `min` · `max`, `max_len`, `pattern`, `one_of`를 보고, 스키마에 없는 열과 빠진 열을 알린다. 스키마는
  `toml.decode`로 읽은 뒤 검사가 준비된 타입(종류는 enum, 패턴은 컴파일한 `regex.Regex`)으로 바꾸므로 스키마의 실수는 표를
  읽기 전에 나온다. 문제는 한 줄에 하나 또는 `-json`으로 JSON Lines. Python 참조 구현과 무작위 표 150개를 대조했다.
  매뉴얼 TOML 절에 이 두 단계 읽기를 더했다.
- `examples/col_stats.cy`: CSV · TSV 표의 수 열을 `datamash`나 pandas `describe`처럼 요약한다. 개수, 비었거나 수가 아닌
  칸, 평균과 표본 표준편차(Welford), 사분위수(NumPy · R · `PERCENTILE.INC`처럼 보간), `-by=` 열의 값마다 같은 표,
  `-hist=` 히스토그램(Sturges 규칙, 터미널 너비, 1/8 블록). Python `statistics`와 무작위 표 300개를 대조했다. 파일도
  옵션도 없고 stdin이 터미널이면 데모를 보인다. 매뉴얼 "Choosing a receiver"에 수만 가진 타입은 바꾸는 메서드도 `&T`라는
  예를 더했다.

## 도메인 예제

- 예제 17개의 도메인 버전을 `examples/money` · `records` · `measure` · `files` · `network` · `data`에 더했다. 원본은
  그대로다. 규칙은 타입과 순수한 함수로 쓰고, 화면 · 디스크 · 네트워크 · 시계는 파일의 끝에서만 쓴다. `task test:examples`가
  원본과 같은 입력으로 돌려 출력 · 종료 코드 · 남긴 파일을 대조한다(`docs/decisions/project_domain_examples.md`).
- 6개를 더했다: `data/csv_check` · `col_stats` · `table_join` · `table_convert`, `records/family_tree`, `network/ip_country`.
- `examples/csv_check.cy`가 `int`와 `float` 열에서도 `pattern`과 `one_of`를 검사한다. 전에는 범위만 보고 넘어가서
  `one_of = ["1", "2"]`인 열의 7을 받아들였다.
- 매뉴얼에 "Structuring a script" 절을 더했다. 규칙과 입출력을 나누는 순서, 규칙을 담는 타입, 값으로 돌려주는 실패,
  정하기와 실행의 분리를 짧은 예로 적었다.
