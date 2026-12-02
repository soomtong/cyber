# 0.5.6 이후 변경 (미릴리스)

0.5.6(2026-12-01) 뒤 master에 들어간 변경을 커밋 순으로 모은다. 다음 릴리스 노트와 `docs/docs.md` 매뉴얼 갱신의 원본이다.
사용자에게 보이는 동작이 바뀌는 커밋은 여기에 바로 적고, 언어 규칙이면 `docs/docs.md`에도 같이 적는다.
전체 발견 이슈 표는 `docs/study/10-findings-register.md`, 컴파일러 한계의 결정은 `docs/decisions/project_compiler_limits.md`.

## 연산자 메서드의 백틱 이름 호출

연산자 메서드를 이름으로 부르는 ``a.`<`(b)``가 파서 panic('Expected name. .raw_string_lit')으로 죽던 것을 고쳤다(F-247).
접근식 오른쪽의 백틱 이름을 메서드 이름으로 읽는다. 없는 이름은 다른 메서드처럼 'Can not find the symbol ...' 오류다.

## `type.of`는 식을 실행하지 않는다

`type.of(if (c) a else b)`가 `if` 식의 갈래를 실제로 실행하고 결과를 해제하지 않아 관리 값이 새던 것을 고쳤다(F-248).
`and` · `or` · 문자열 템플릿처럼 문장으로 낮춰지는 식도 같았다(`type.of(side() + (if (c) 1 else 2))`가 `side()`를 불렀다).
이제 `type.of`의 식은 검사만 하고 실행하지 않는다. 그 안의 `move`는 일어나지 않으므로 오류다: 'Cannot move `s` inside
`type.of`: its expression is only checked, never evaluated. Borrow it with `&s`, or leave out `move`.'

## `Map` · `HashMap`의 `==`는 항목을 비교한다

깨지는 변경: `Map` · `HashMap`의 `==`가 버퍼 포인터 비교(사실상 동일성)에서 항목 비교로 바뀌었다(사용자 결정, 2026-12-01).
키가 같고 각 키의 값이 `==`로 같으면 같다. 넣은 순서는 상관없다: `Map[str, int]{a=1, b=2} == {b=2, a=1}`이 `true`(전에는
`false`). struct 필드 · option 안의 map도 같다. `HashMap`은 한쪽의 키를 다른 쪽에서 자기 `EQ`로 찾는다. 값 타입에 `==`가
없으면 map을 비교하는 자리에서만 컴파일 오류다('`^Dyn[Shape]` has no `==` operator.'). Rust · Python · Nim과 같은 규칙이고,
0.5.3의 슬라이스 `==`(원소 비교)와 맞춘 것이다.


## 괄호로 감싼 안쪽 `if`도 합류한다

`else (if (c) a else b)`와 `else if (d) (if (c) a else b)`처럼 괄호로 감싼 안쪽 `if` 식이 `else if`와 같이 첫 갈래의 타입에
합류한다. 전에는 괄호 때문에 합류하지 않아, 첫 갈래가 `A!str`이고 안쪽 갈래가 리터럴이나 다른 집합이면 'Expected `B!str`, got
`A!str`.' 같은 오류였다.

## 함수 타입 · trait 메서드의 반환 error set은 공변이다

함수 값과 trait 메서드의 반환 타입이 집합에 대해 공변이 됐다(사용자 결정, 2026-12-01). 더 작은 집합을 돌려주는 함수가 더 큰
집합이나 열린 `!T`를 돌려주는 함수 자리에 들어간다: `fn(str) -> FsError!str` 값을 `fn(str) -> !str` · `fn(str) -> LoadError!str`
변수 · 인자(`Func[...]`, `&OpaqueFunc[...]`도)에 넣을 수 있고, trait 메서드 `-> !int`를 `-> os.Error!int` 메서드로 구현할 수
있다. 전에는 'Expected type `fn(str) -> !str`, got `fn(str) -> FsError!str`.'와 '`Disk` does not implement ...' 오류였다.
파라미터 자리의 `E!T`와 다른 타입 안의 집합(`[]A!T`, `Box[A!T]`)은 지금처럼 같아야 한다(불공변). 열린 `!T`는 닫힌 집합 자리에
들어가지 않는다.

`os.File.read(buf [&]byte)` · `File.write(buf [&]byte)`가 `!int`에서 `os.Error!int`로 닫혔다(`io.Reader` · `io.Writer` 구현은 그대로).

## 식 람다는 본문의 error set을 그대로 돌려준다

반환 타입을 적지 않은 식 람다가 본문의 닫힌 결과를 그대로 돌려준다: `fn(s str) => int.parse(s)`의 타입이 `fn(str) -> !int`에서
`fn(str) -> ParseIntError!int`로 바뀌었다(사용자 결정). 공변 덕분에 `map(xs, |s| int.parse(s))`처럼 `fn(T) -> !%U` 파라미터에는
그대로 맞는다. 본문에 `!`가 있는 람다는 지금처럼 열린 `!U`를 돌려준다. `type.of`로 람다 타입 이름을 보던 코드는 출력이 바뀐다.

## 지역 `^T`를 `^Dyn[Trait]`로 넣으면 이중 해제되던 것

`r := ^R{...}` 뒤 `var d ^Dyn[T] = r`(또는 `[]^Dyn[T]{r}`)이 참조 수를 늘리지 않아, 블록 끝에서 'double free'나
'retaining dangling pointer' panic이었다(F-249). `^Dyn` 값이 자기 참조 수를 갖는다. 함수 인자 · 반환 · `move`는 전에도 맞았다.

## 타입 인자 안의 `E!%T` 추론

제네릭 함수 시그니처의 타입 인자 · 원소 타입 안에서도 `E!%T`가 payload 타입을 추론한다: `fn un(b Box[A!%T]) -> T`, `[]A!%T`,
`Slice[A!%T]`, `[2]A!%T`, `Box[?A!%T]`, `Box[(A || B)!%T]`. 전에는 `A!%T`가 언랩 뒤 나머지(`(A!) % T`)로 읽혀 오류였다. 집합이
다른 결과(`Box[B!int]`)는 타입 불일치 오류다. 값 뒤의 `!`는 그대로 언랩이다(`h()!%2`, `xs[r!%n]`). 타입 자리의 값 언랩
(`Box[f()!]`)은 '`!` unwraps a result and can not be evaluated here. A result type is written `E!T`, `!T` or `E!%T` in a
parameter type.' 오류다. tree-sitter 문법도 타입 자리의 `A!%T` · `[]A!%T` · `?A!%T`를 결과 타입으로 읽는다.

## 닫힌 error set 함수 안의 `scope` 블록

`fn w() -> A!void` 같은 닫힌 집합 fiber를 `s.start(w, {})`에 넘기면 'A fiber of a scope must return `void` or `!void`.'로
거부되던 것을 고쳤다. `Scope.start`는 이제 `void` · `!void` · `E!void`를 받는다.
`scope |s|:` 블록의 오류는 그 블록 이름으로 `s.start(...)`한 fiber들의 반환 집합의 합이다(사용자 결정, `void` fiber는 기여가
없고, 열린 `!void` fiber가 하나라도 있으면 열린 `error`). 그래서 `fn run() -> A!void: scope |s|: s.start(w, {})`가 컴파일된다.
전에는 블록 끝의 `s.join()!`가 열린 결과라 '`!` would return any `error` ...' 오류였다. 집합 밖 fiber는 그 `s.start(...)`
자리에서 빠진 이름을 대는 오류다. 본문의 `!`도 블록 끝이 아니라 그 `!` 자리에서 함수의 집합과 검사한다. `try:` 안의 `scope`
뒤 `else |err|`도 합 타입을 받는다. 본문이 `s`를 `s.start` · `s.active()` 밖에서 쓰면(`f(&&s)`, `s.join()`, 다른 지역에 담기,
람다 캡처) 다른 코드가 아무 fiber나 시작할 수 있으므로 열린 `error`로 본다. 닫힌 함수에서는 'The fibers of the `scope` block
can return any `error`: the block uses `s` other than in `s.start(...)` and `s.active()`, ...' 오류다. 바깥 `scope`를 안쪽 블록이나
`try:` 안에서 떠나는 탈출은 여전히 열린 `error`다.

## `#[bind]` 함수의 오류 이름 검사

네이티브 `#[bind]` 함수의 `.cy` 선언이 닫힌 error set 결과(`-> Error!int`, `-> (A || B)!T`)나 집합 값(`-> Error`)을 돌려줄 때,
네이티브가 준 오류 이름이 집합에 없으면 호출 자리에서 panic한다(사용자 결정): 'Native function `mod.get` returned `error.Foo`,
which is not in `mod.Error`.' 전에는 그 이름이 `else` 없는 `switch`의 어느 case에도 맞지 않고 조용히 지나갔다. 성공 경로에는
tag 비교 한 번이 더해진다. C API의 `cl_future_complete_error`도 `Future[E!U]`에 집합 밖 이름을 주면 `false`를 돌려준다.
함수 값이나 trait를 거친 호출은 검사하지 않는다. 표준 모듈에는 닫힌 집합을 돌려주는 bind 함수가 없어 영향이 없다.

## error set의 점 리터럴 `.NotFound`

대상이 닫힌 error set이면 이름을 enum case처럼 점 리터럴로 쓸 수 있다(사용자 결정, 2026-12-02): `case .NotFound:`,
`var e FsError = .NotFound`, `e == .Denied`, `Rec{err=.NotFound}`, `-> FsError!str` 함수의 `return .NotFound`, `?FsError`. 전에는
모두 'Unsupported compile-time expression: `dot_lit`'이나 'Can not infer symbol from `.NotFound`.'였다. 집합에 없는 이름은
`error.X`와 같은 오류이고, 쓴 꼴로 제안한다('`.NotFoud` is not in the error set `FsError`. Did you mean `.NotFound`? ...').

- `E!T`의 `return .X`는 `E`의 이름이거나 `T`의 멤버다. 열린 `!Shape`의 `return .point`도 이제 된다(전에는 오류). 둘 다에 있는
  이름은 오류: '`.empty` is ambiguous in `ParseError!Token`: it is a name of the error set and a member of `Token`. Write
  `error.empty` or `Token.empty`.'
- 열린 `error` · `!T`는 점 리터럴을 추론하지 않는다(오타를 잡지 못하므로): 'Can not infer `.NotFound` from an open `error`: it can
  hold any name. Write `error.NotFound`, or declare an error set.'

## 빠진 `case`를 나열하고 채우는 quick fix

enum · choice의 `switch`가 case를 빠뜨리면 이제 빠진 이름을 나열한다: 'The `switch` on `Fruit` does not handle `.kiwi` and
`.pear`. Add a `case` for each, or an `else`.'(전에는 'Unhandled cases in `switch`. ...'). error set은 전처럼 `error.X`로 나열한다.
`cyber-lsp`는 이 오류에 "Add the missing cases" code action을 낸다: 마지막 case 뒤에 빠진 이름마다 `case .X:`와 `panic('TODO')`
본문을 같은 들여쓰기로 넣는다(식 case면 `case .X => panic('TODO')`). error set 이름의 오타('Did you mean ...?')도 이제 그 이름으로
바꾸는 code action이 있다. C API: `CLReport.fix_title`이 더해졌다(빈 값이면 이름 바꾸기).

## 닫힌 error set `switch`의 `else` 힌트

닫힌 error set의 `switch`에서 이름 일부를 받는 `else`는 그대로 허용되지만, 집합에 나중에 이름이 늘면 검사 없이 그리로 간다.
`cyber-lsp`가 이런 `else`에 hint 진단(`switch-else`)을 띄우고, `else`를 받는 이름들의 `case .Busy, .Denied`로 바꾸는 quick fix를
낸다(본문은 그대로). `else`가 받는 이름이 셋 이하일 때만이다(사용자 결정, 2026-12-02): `os.Error`처럼 큰 집합에서 몇 이름만
다루고 나머지를 `else`로 넘기는 흔한 꼴에는 뜨지 않는다. C API: `CL_HINT_SWITCH_ELSE`.

## 0.5.1 이후 변경의 코드 리뷰에서 나온 수정 (2026-12-02)

`0.5.1..0.5.6` 뒤 master까지의 변경을 리뷰(`/code-review xhigh`)해 찾은 결함을 고쳤다.

- 컴파일러 panic 수정: 소유한 옵션에 건 `?.`의 결과가 그 옵션을 빌리면(`mk()?.name_ref()`, `scope &str`를 돌려주는 메서드)
  컴파일러가 'index out of bounds'로 죽었다(F-250). 이제 오류다: 'The result of `?.` can not borrow from a temporary option. Keep
  the option in a local first (`o := f()`, then `o?.x`).' 지역 옵션의 `o?.name_ref()`는 전처럼 그 지역을 빌린다.
- 컴파일러 segfault 수정: 이미 쓰인 이름으로 error set을 선언하면(`type E error:`를 두 번, 같은 이름의 struct · 함수 뒤) 오류를
  보고한 뒤 정리 단계에서 집합을 두 번 해제했다(F-251). LSP는 입력하는 동안 이 경로를 탄다.
- 회귀 수정: 비교 연산자를 `&Self`로 받는 trait(``type Less trait: fn `<`(o &Self) -> bool``)가 있으면 쓰지 않아도 프로그램이
  'Maximum resolve depth reached.'로 컴파일되지 않았다(F-252). 복사할 수 없는 타입의 비교 연산자 검사가 trait 메서드에서 trait를
  다시 해석했다. trait 메서드는 구현하는 타입에서 검사한다.
- 회귀 수정: 오른쪽 피연산자를 빌려 받는 연산자 메서드(슬라이스 · `Array` · `Map`의 `==`)에서 오른쪽 리터럴이 왼쪽 타입을 받지
  못했다(F-253). `[]i32{1, 2} == {1, 2}`가 'Expected argument `&[]i32`, found `[]int`', `xs == {{x=1, y=2}}`가 대상 타입 없음
  오류였다(0.5.1에서는 됐다). 위 `Map` 절의 `Map[str, int]{a=1, b=2} == {b=2, a=1}`도 이 수정으로 컴파일된다. 왼쪽 타입은
  힌트이고, 다른 타입을 받는 오버로드는 그대로 고른다.
- 회귀 수정: 열린 결과 타입의 이름 있는 필드 하나인 tuple(`type P(f !int)`)을 newtype `f!int`로 읽어 `p.f`가 'Could not find the
  symbol `f`.'였다(F-254, 0.5.1에서는 됐다). `E!T`의 중위 `!`는 앞의 이름과 뒤의 타입에 모두 붙어 있을 때만이다.
- newtype을 감싼 newtype의 필드를 이어 읽는 `b.0.0`이 'ParseError: Expected ident.'였다(F-255). 토크나이저가 `0.0`을 수 하나로
  읽었다. 이제 `.0` 둘로 읽는다(`c.0.0.0`도). 전에는 `(b.0).0`으로 써야 했다.
- `with Ops[...]`로 연 newtype 연산자가 빌림을 거치면 동작하지 않았다(F-256). `ra < rb`, `ra + b`(`ra &Meters`), `-ra`,
  `for xs |&m|: m < b`가 'Can not find the symbol `<` in `&Meters`' 오류였다. 직접 선언한 연산자 메서드처럼 빌림을 거쳐 읽는다.
- error set을 감싼 newtype(`type W(E)`)에 `with Ops`가 통과하고 쓰는 자리에서 엉뚱한 오류('Can not find the symbol `+` in `E`.')가
  났다. 이제 선언에서 다른 수가 아닌 타입과 같은 오류다: '`with Ops` takes the operators of a number type, and `W` wraps `E`. ...'
- `?.`이 빌린 옵션을 받는다(사용자 결정, 2026-12-02): `fn f(o &?str) -> ?int: return o?.len()`, `for xs |&o|: o?.len()`, `&&?T`의
  `o?.bump()`(`&&` 메서드). 빌림을 거쳐 제자리에서 읽는다. 전에는 'Expected an option before `?.`, found `&?str`. The value can not be
  `none`: use `.`.'로 거절했고, 그 안내는 틀렸다(`.`도 컴파일되지 않는다).
- 건전성 수정: `?.` 결과가 옵션 지역을 빌리면(`r := n?.name_ref()`) 그 뒤 `n = none`이 컴파일되어 해제된 문자열을 읽었다(F-257,
  0.5.3부터). 결과를 담는 숨은 지역을 소유자의 자리로 보아 "자리를 빌린 것"이라 대입을 허용했다. 이제 'Expected exclusive access.
  There is another active borrow to `n`.' 오류다.
- 제너레이터 안에서 제너레이터의 변수를 도는 `for xs |x|:` 안의 `yield`는 0.5.6에서도 오류였지만, 문구가 무엇이 빌렸는지와 고칠 길을
  말하지 않았다(사용자 결정, 2026-12-02: 검사는 그대로, 문구만). 이제 '`xs` is borrowed by the `for` loop across a `yield`. A generator
  moves its variables while it waits, so the loop could not go on after `yield`. Loop over the indexes instead (`for 0..xs.len() |i|:`,
  then `yield xs[i]`), or keep the value in a `^T`.' 0.5.1은 이 꼴을 컴파일했지만 깊이 재개하면 멈췄다.

## 비트 연산 우선순위

깨지는 변경(사용자 결정, 2026-12-02): `&&` · `~` · `||`가 시프트 아래, 비교 위로 내려가고 셋이 서로 다른 단계가 됐다. 순서는
Python · Rust와 같다: `**`, `*` `/` `%`, `+` `-`, `<<` `>>`, `&&`, `~`, `||`, 비교, `not`, `and`, `or`. 이제 `flags && 1 << bit`가
`flags && (1 << bit)`이고(전에는 `(flags && 1) << bit`), `a || b && m`은 전처럼 `a || (b && m)`, `1 || 3 ~ 1`은 `1 || (3 ~ 1)`
(전에는 `(1 || 3) ~ 1`)이다. 산술과 괄호 없이 섞은 비트 연산은 값이 바뀐다: `2 * 3 && 5`는 `(2 * 3) && 5` = 4(전에는 2).
비교와 섞은 식(`x && 0xff == 0`)은 전과 같다. 0.5.2에서 시프트만 내리며 남겨 둔 함정을 닫는다.
