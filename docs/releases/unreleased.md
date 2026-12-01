# 0.5.5 이후 변경 (미릴리스)

0.5.5(2026-12-01) 뒤 master에 들어간 변경을 커밋 순으로 모은다. 다음 릴리스 노트와 `docs/docs.md` 매뉴얼 갱신의 원본이다.
사용자에게 보이는 동작이 바뀌는 커밋은 여기에 바로 적고, 언어 규칙이면 `docs/docs.md`에도 같이 적는다.
전체 발견 이슈 표는 `docs/study/10-findings-register.md`, 컴파일러 한계의 결정은 `docs/decisions/project_compiler_limits.md`.

## 람다의 빌림 반환 (건전성)

- 람다가 빌림을 반환해도 검사하지 않았다. `fn(n int) -> &int: return &n`이나 `fn(s []int) -> &int: return &s[0]`은
  람다 프레임 · 해제된 슬라이스를 가리켜 오답이나 해제된 메모리 값을 읽었다. 파라미터의 빌림을 정직하게 돌려줘도 함수 값 호출의
  결과가 인자에 묶이지 않아, 받은 빌림이 살아 있는 동안 원본에 `append`할 수 있었다.
- 호환성: 람다와 함수 타입은 빌림이나 빌림 컨테이너(`&T`, `?&T`, `!&T`, 빌림 멤버를 가진 struct)를 반환할 수 없다. 람다는
  'A lambda can not return a borrow (`&int`). Declare a named function with a `scope` parameter and a `scope` return type.'
  (반환 타입을 본문에서 추론한 `fn(n int) => &n`도 같다), 함수 타입 `fn(&int) -> &int`는 'A function type can not return a
  borrow. Only a named function with a `scope` parameter and a `scope` return type can.' 빌림을 돌려주려면 이름 있는 `scope`
  함수를 쓴다. 바깥에서 캡처한 빌림을 돌려주는 람다도 같은 오류다.
- 함수 타입에 쓴 `scope`(`fn(scope &int) -> scope &int`)는 조용히 버려졌다. 이제는 위 오류다.
- 오류 문구에서 `scope` 함수의 타입 이름이 `fn(scope &int) -> ) -> scope &int`로 깨지던 것을 고쳤다.

## 전역의 배타 빌림

- 전역 struct에 `&&` 메서드를 부르거나(`G.inc()`) `&&G`로 넘기면 'Cannot acquire exclusive borrow. Consider wrapping type in
  `Ex`.' 오류였다. `Ex`는 이 경우의 해법이 아니었고, 상수 오류가 권하는 `global`로 바꿔도 막혔다.
- 관리 값이 없는 전역(`int`, 숫자만 가진 struct)은 이제 `&&`로 빌려준다. `G.inc()`, `bump(&&G)`, 전역 안의 필드 · `[N]T`
  원소(`G.c.inc()`, `&&G.arr[1]`)가 된다. 빌림을 쥔 함수가 이름으로 바꾼 것도 같은 메모리라 바로 보인다.
- 관리 값을 가진 전역(`str` · 목록 필드를 가진 struct 등)은 계속 오류이고, 문구가 이유와 우회법을 말한다: 'Cannot exclusively
  borrow the global `H`: a function could reach it by its name while it holds the borrow, and an assignment to it frees
  the memory that `N` owns. Copy it into a local and assign it back: `g := H`, change `g`, `H = g`.' 전역 `[]T` ·
  `Array`의 제자리 메서드(`gs.append(v)`)는 전처럼 take-and-restore로 된다.

## 빌림을 거친 읽기와 호출

- 람다가 캡처한 `^T`나 전역 `^T`의 대상을 배타 빌림하면(`acc.*.add(x)`, `G.*.add(2)`) 'Expected parent local.'이었다. 이제
  호출이 참조를 숨은 지역에 복사해 쥐고 빌린다. 메서드가 실행 중에 `G`에 대입해도 바꾸는 대상은 해제되지 않는다.
- `p &&int`의 `p.*` 읽기와 `p.* += 1`이 'Expected reference type, found `&>int`.'였다(`p.* = 5`는 됐다).
- 값 receiver 메서드를 빌림으로 부를 수 없었다(`p.val()`에 `p &P`면 'Expected argument `P`, found `&P`'). `&T` · `&&T`
  receiver로 부르면 `p.*`의 복사본을 넘긴다. span의 `@slice`도 값으로 받으니 `s &&[&]int` · `s &[&]int`의 `s[1..]`가 된다.
  복사할 수 없는 값(`NoCopy`)은 'The method takes the receiver `R` by value, and it can not be copied out of the borrow.
  Declare the receiver as `&R`.'

## 오류 문구의 배타 빌림 표기

- 오류 문구와 타입 이름에서 배타 빌림을 소스와 같이 `&&T`로 쓴다(전에는 `&>T`). 빌림의 빌림은 `&(&int)`로 괄호를 친다.

## 컴파일 타임 변수

- `#var x i32 = 1`이 타입 표기를 무시하고 `int`로 선언했다(`#var y str = 1`도 오류 없이 통과). 이제 런타임 `var`처럼 표기한
  타입으로 계산하고, 맞지 않으면 'Expected type `str`. Found `int`.', 넘치는 리터럴은 'Integer literal does not fit the target
  type.'
- `#a, b := 1, 2`가 'Unsupported compile-time statement. multi_stmt'였다. 이제 `#a := 1`, `#b := 2`를 차례로 선언한다(`b`의 식이
  `a`를 읽을 수 있다).
- 컴파일 타임 변수 대입(`#a = 2`, `#a, b = b, a`)은 계속 안 되고, 내부 노드 이름 대신 'A compile-time variable can not be
  assigned. Declare another one: `#b := ...`.'

## `Object` 키

- 매뉴얼이 기본 키로 약속한 `Map[Object, V]`가 'Cannot cast a struct type.'(`AutoHash[Object]`)으로 컴파일되지 않았다. 이제
  `^T` 키처럼 대상의 주소로 해시한다. 같은 대상을 담은 `Object`는 같은 키이고, 내용이 같아도 따로 만든 참조는 다른 키다.

## 목록 안 한 줄 본문 뒤의 쉼표

- 호출 인자의 한 줄 본문 람다 뒤에 인자가 더 오면 ParseError였다(`run(fn(): print(3), 2)`가 'Expected closing parenthesis.').
  0.5.2에서 리터럴과 `?else`는 고쳤지만 호출 인자의 람다는 빠져 있었다.
- 여러 줄에 걸친 목록에서 한 줄 본문 뒤 같은 줄에 항목이 더 오면(`f=fn(): note('t'), n=5,`, `o ?else: panic('x'), 2,`)
  다중 대입으로 읽어 ParseError였다. 이제 파서가 목록(호출 인자 · 리터럴) 안인지를 추적해서, 목록 안의 한 줄 본문에서는 `,`가
  언제나 본문을 끝낸다. 목록 밖(`if c: a, b = b, a`)과 목록 안 람다의 들여쓴 본문은 전처럼 다중 대입이다.
- 호환성: 목록 안 한 줄 본문 람다의 다중 대입(`run(fn(): a, b = b, a)`)은 'A `,` in an argument list ends the one-line body of
  a lambda before it. Write the body as an indented block to assign more than one value.' 들여쓴 본문으로 쓴다.

## 다중 대입의 버퍼 재사용

- `xs, n = xs.appended(v), n + 1`이 `xs = xs.appended(v)`와 달리 버퍼를 재사용하지 않고 매번 목록을 복사했다(반복문에서 O(n²),
  3만 번에 2.0 ms 대 340.7 ms). 이제 다중 대입도 대입하는 변수마다 재사용한다. 다른 오른쪽이 그 변수를 읽거나 `!`로 빠져나갈 수
  있으면 전처럼 복사한다.
- 다중 대입의 오른쪽이 그 쌍의 변수를 옮길 수 있다(`r, n = eat(move r), n + 1`, 반복 본문에서도). 단일 대입과 같은 규칙이다.

## `time.parse_duration`의 긴 소수

- `h`는 13자리, `m`은 11자리를 넘는 소수를 버려 끝자리가 1 ns 작을 수 있었다(`'0.00000000000089h'`가 3.204 ns인데 2 ns).
  이제 소수의 모든 자리를 정확히 계산해 나노초 아래만 버린다. 무작위 3002개를 정확한 분수 계산과 비교해 전에는 74개가 달랐고
  이제 0개다.

