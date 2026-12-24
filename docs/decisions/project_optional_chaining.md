# 옵셔널 체이닝 `?.` (2026-11-29)

상태: 구현됨, 사용자 승인(2026-11-29, 매뉴얼의 Planned Feature를 구현). 아래 "확인 필요" 항목(5 · 6)과 9는 권고대로
구현했고 사용자가 그대로 확인했다(2026-12-03).

## 계기

매뉴얼(`docs/docs.md`, Optional chaining)에 `?.`가 Planned Feature로 적혀 있었다. 예제 `examples/collatz.cy`의 3n + 1은
`n.checked_mul(3)?.checked_add(1)`로 쓰면 "넘치면 `none`"이 그대로 읽힌다. 그런데 지금은 `.?`(panic)이나
`?else`(기본값)뿐이다. 그래서 `checked_mul(3) ?else return none` 같은 문장으로 끊어 쓰거나 `(int.max - 1) / 3` 같은 경계
상수를 따로 둬야 했다.

## 비교

- Swift: `a?.b`. 나머지 체인 전체가 단락된다(`a?.b.c`는 `a`가 nil이면 `.b` · `.c`를 읽지 않는다). 결과는 평탄화된다.
  `Int?`를 돌려주는 메서드에 `?.`를 써도 `Int??`가 아니라 `Int?`다. 옵셔널이 아닌 값에 쓰면 컴파일 오류다('cannot use
  optional chaining on non-optional value'). `a?.b = x`는 된다(결과 `Void?`, nil이면 대입하지 않음).
- Kotlin: `a?.b`(safe call). 타입 체계에 중첩 nullable이 없어 결과는 늘 `T?`다. 단락은 그 호출 하나뿐이라 `a?.b.c`는
  `.c`에서 nullable 오류가 나고, `a?.b?.c`로 써야 한다. `a?.b = x`를 허용한다. non-null 값에 쓰면 경고(불필요한 safe
  call)만 낸다.
- C#: `a?.b`, `a?[i]`. Swift처럼 나머지 체인이 단락된다. 값 타입이면 `T?`로 감싸고 이미 `T?`면 그대로 둔다. C# 14부터
  `a?.b = x`(null 조건 대입)를 허용한다.
- JavaScript: `a?.b`, `a?.[i]`, `a?.(x)`. 나머지 체인이 단락되고 결과는 `undefined`다. `a?.b = 1`은 SyntaxError다.
- Rust: `?`는 체이닝이 아니라 전파다. `a?.b()?`는 함수 밖으로 `None`/`Err`를 돌려준다. 식 안의 체이닝은
  `a.and_then(|x| x.b())` · `map`으로 한다.
- Zig: 체이닝이 없다. `orelse`, `.?`, `if (opt) |v|`로 푼다.

## 결정

1. 문법: 후위 `?.`를 쓴다. `opt?.name`은 필드, `opt?.name(args)`는 메서드다. `?`와 `.`는 붙여 쓴다. 파서가 `?` 다음
   토큰이 붙은 `.`인지 보고, 토크나이저는 바꾸지 않았다. 다른 문법과는 다음과 같이 겹치지 않는다.
   - `?else`는 `?` 다음이 `else`다.
   - `.?`는 `.` 다음이 `?`다(한 토큰 `dot_question`).
   - 삼항 연산자 `x ? a : b`는 없다. `x ? .case`처럼 띄우면 지금처럼 'Expected `else`.'다.
   - `opt?.?`는 `?`와 `.?`로 나뉘어 체인이 아니다.
2. 단락: `?.` 뒤의 후위 체인 전체(`.b`, `(...)`, `[...]`, `.?`, `!`)가 체인의 몸이다. `opt`가 `none`이면 몸을 실행하지
   않고, 인자도 평가하지 않는다(`o?.checked_add(tick())`). Swift · C# · JS와 같고 Kotlin과 다르다. 이항 연산자와
   `?else`는 체인 밖이다. 그래서 `o?.len() ?else 0`의 기본값은 체인 전체에 붙고, `o?.len() + 1`은 `?int`에 `+`가 없다는
   오류다.
3. 평가 한 번: `opt`는 한 번만 평가한다. 새 값이면 숨은 지역 변수에 둔다. 변수 · 필드처럼 자리에서 읽은 값이면 주소를
   잡아 그 자리에서 payload를 읽는다. 그래서 `NoCopy` option 변수에 `o?.first()`를 써도 `o`가 옮겨지지 않는다.
4. 결과 타입: 몸의 타입 `T`에 대해 `?T`다. 몸이 이미 option이면 다시 감싸지 않는다(평탄화, Swift · C#). 몸이 `void`면
   식도 `void`라 `counter?.bump()`를 문장으로 쓸 수 있다. Swift는 `Void?`를 주지만, Cyber에는 `?void`를 받을 쓰임이
   없다.
5. 사용자 확인(2026-12-03), 대입 금지: `a?.b = x` · `a?.b += x`는 파스 오류 'Cannot assign through `?.`: there is no
   place to assign when the option is `none`. Unwrap it with `.?` (`opt.?.x = 1`), which panics on `none`.'이다. Swift ·
   Kotlin · C# 14는 허용하지만 `none`이면 대입이 조용히 사라진다. 금지하면 `?.`가 값을 읽는 식이라는 규칙이 단순하게
   남는다. JS와 같다. 필요가 드러나면 나중에 연다.
6. 사용자 확인(2026-12-03), option이 아닌 왼쪽: 컴파일 오류 'Expected an option before `?.`, found `int`. The value can
   not be `none`: use `.`.'다. Swift와 같고, Kotlin은 경고다. 1.0 전에는 경고 단계 없이 오류로 둔다.
7. `!T`: `?.`는 option만 받는다. result에 쓰면 'Expected an option before `?.`, found `!int`. Unwrap a result with `!`
   (`f()!.x`), or give it a default with `!else`.' 오류다. 몸이 `!U`를 돌려주면 결과는 `?!U`다(따로 합치지 않는다).
8. move: 몸은 조건부로 실행되므로 `?else`의 기본값처럼 바깥 변수를 옮길 수 없다('Cannot move `xs` inside a `?.` chain: a
   part of the expression is evaluated conditionally. ...'). 새 option의 payload는 체인이 소유하므로 `self`를 값으로
   받는 메서드에 옮겨진다(`mk()?.eat()`). 변수의 `NoCopy` payload를 값으로 받는 메서드는 'Cannot copy `R`: the type
   implements `NoCopy`.' 오류다.
9. 하지 않은 것(사용자 확인 2026-12-03): `opt?[i]` 색인(C# · JS)은 넣지 않았다. 필요가 드러나면 같은 방식(`?` 다음에
   붙은 `[`)으로 더할 수 있다.

## 구현

- 파서 `src/parser.zig` `parseTightTermWithLeft`: `?` 다음에 붙은 `.`이면 `opt_chain_ref`(payload 자리표시) 위에 나머지
  후위 체인을 파싱해 `opt_chain{opt, body}`를 만든다. 체인이 중첩되면(`a?.b?.c`) 몸 안에 다시 `opt_chain`이 생긴다. 대입
  왼쪽이 `opt_chain`이면 위 오류를 낸다.
- AST `src/ast.zig`: `opt_chain`(`OptChain`), `opt_chain_ref`(`Token`)를 더했다. `cy` 모듈의 `Node`
  choice(`src/builtins/cy.cy`)에도 같은 순서로 두 case를 넣었다. 태그 번호가 `NodeType`과 같아야 하기 때문이다.
- 의미 분석 `src/sema_expr.zig` `semaOptChain`: `if_expr`처럼 결과를 받을 지역 변수 `_chain`을 선언한다. option은
  `_chain_opt`(새 값) 또는 `_chain_ptr`(자리의 주소)에 둔다. 그 뒤 `none`이 아니면 몸을 분석해 `set_local`하고, 아니면
  `none`을 넣는다. `Chunk.opt_chains` 스택의 마지막 항목이 `opt_chain_ref`가 읽을 option이다. payload 읽기는 `.?`와 같은
  `semaUnwrapOption`을 쓴다(검사 없이).
- move 오류 문구: `src/sema_move.zig` `reportMoveAcross`에 "a `?.` chain"을 더했다.
- 문법 `exts/tree-sitter/grammar.js`: `member_expression`이 `.`과 `?.`를 받는다. `queries/highlights.scm`에 `"?."`를,
  코퍼스 `test/corpus/expressions.txt`에 "Optional chaining"을 더했다. cyber.nvim에는 `task sync`로 옮긴다.
- 테스트: `src/test/types/option_chain.cy`, `src/test/memory/option_chain_nocopy.cy`와, 오류 테스트
  `types/option_chain_not_option_error.cy` · `types/option_chain_result_error.cy` ·
  `syntax/option_chain_assign_error.cy` · `memory/option_chain_move_error.cy`다.
- 예제: `examples/collatz.cy`의 `next`가 `return n.checked_mul(3)?.checked_add(1)`이 되어 경계 상수 `MaxOdd`가 빠졌다.
  출력은 같다. Debug 빌드에서 인자 없는 탐색은 3.7초에서 4.0초로 조금 느리다.
