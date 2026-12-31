---
aliases: [용어집, glossary, jargon]
tags:
  - study
  - cyber
  - glossary
  - language-design
---

# 용어집: 계보와 Cyber 대응 (0.5.13)

> 00 ~ 11장이 원어로 쓰는 jargon을 한곳에 모았다. 각 항목에는 원어 표제, 계보(누가 · 어디서 · 언제), 일반 정의,
> Cyber에서 그에 대응하는 것, 처음 설명하는 장을 적는다. 정의는 각 장의 서술을 따른다. 장 본문과 어긋나면 장이 기준이다.
> 소스 위치는 `adade453`(0.5.13) 기준이다. "Cyber" 칸의 동작 서술 가운데 "실행 확인"이라 적은 것은 0.5.13 ReleaseSafe
> 바이너리(macOS aarch64)로 다시 돌린 것이다. 소스 식별자의 약어(IR, cte, `Cstr` 등)는 [약어집](00-abbreviations.md)에
> 있다.

용어 정책. 이 책은 주요 jargon을 번역하지 않고 원어로 쓴다. 다른 언어에서 온 용어뿐 아니라 Cyber 개념어도 원어로 쓴다:
borrow, shared borrow(`&T`), exclusive borrow(`&&T`), borrow checking · borrow checker, move, ownership, owner,
lifetime. Cyber의 장치와 Rust의 같은 이름 장치는 각 항목의 "Cyber" 칸과 본문의 문맥으로 구별한다. 코드 블록, 오류 ·
panic 문구, 문헌 제목 안의 표기는 원문 그대로 둔다.

## 읽는 법

- "계보"의 "확인하지 못함"은 장 작성 · 검증 과정에서 원문을 열지 못했다는 뜻이다. 그 칸은 단정으로 옮기지 않는다.
- "Cyber" 칸에 "없음"이나 "아니다"가 있으면, 그 용어로 Cyber를 설명하면 틀린다는 뜻이다. 장마다 "씌우지 말 것"으로 적은
  것이 이것이다. 계보를 밝히는 것과 Cyber가 그것을 구현했다고 쓰는 것은 다르다.
- Cyber 고유 용어(cancel pad, `scope` 수식어, lazy function bodies 등)는 계보 칸에 "Cyber 고유"와 들어온 릴리스를
  적는다.
- 앞 판이 쓰던 한국어 표기(빌림 · 공유 빌림 · 배타 빌림 · 빌림 검사)는 해당 항목의 "장 표기" 줄에 옛 표기로만 남겼다.
  검색용이다.

목차: [1 문법과 프런트엔드](#1-문법과-프런트엔드) · [2 타입 시스템](#2-타입-시스템) · [3 의미 분석과 컴파일 타임
평가](#3-의미-분석과-컴파일-타임-평가) · [4 바이트코드 생성](#4-바이트코드-생성) · [5 VM과 런타임](#5-vm과-런타임) · [6
ownership · borrow · 메모리](#6-ownership--borrow--메모리) · [7 코루틴과 동시성](#7-코루틴과-동시성) · [8 임베딩 · 권한
· 테스트](#8-임베딩--권한--테스트) · [9 에이전트 루프](#9-에이전트-루프) · [10 결함 분류](#10-결함-분류) · [11 설계
원칙](#11-설계-원칙)

---

## 1. 문법과 프런트엔드

### off-side rule
- 계보: P. J. Landin, "The Next 700 Programming Languages", CACM 9(3), 1966(ISWIM).
- 정의: 어떤 식의 토큰이 그 식의 첫 토큰보다 왼쪽에 오면 그 식이 끝났다고 보는 규칙. 들여쓰기로 블록 범위를 정한다.
  Python은 lexer가 indent 스택으로 INDENT/DEDENT를 내고, Haskell은 layout 알고리즘이 `{ ; }`를 넣는다.
- Cyber: lexer는 줄 머리 공백 수를 `indent` 토큰 하나에 담을 뿐이고, 스택도 DEDENT도 없다(`src/tokenizer.zig:645`
  `tokenizeIndentOne`). 블록의 시작과 끝, 줄 잇기는 parser가 자기 상태로 정한다(`src/parser.zig:259`
  `consumeNextLineIndent`). 블록은 `:` 뒤에서만 열린다.
- 처음 설명: [01 3.1](01-pipeline-front-end.md)

### layout algorithm (Haskell)
- 계보: Haskell 2010 Report 10.3절.
- 정의: 들여쓰기에서 `{ ; }`를 삽입하는 알고리즘. 규칙 가운데 "parse-error(t)"는 다음 토큰이 문법 오류를 낼 자리면
  암시적 `}`를 넣는다. 이 규칙 하나가 parser 상태에 의존하므로 알고리즘을 lexer만으로는 구현할 수 없다.
- Cyber: 블록을 parser가 정한다는 점에서 Haskell 쪽에 가깝지만 layout 알고리즘은 아니다. 그 결과 tree-sitter 문법은
  Python식 indent 스택 scanner를 따로 써야 했다.
- 처음 설명: [01 3.1](01-pipeline-front-end.md)

### ASI (automatic semicolon insertion)
- 계보: ECMAScript 명세 "Automatic Semicolon Insertion" 절. 대조할 것은 lexer 쪽 규칙인 Go 명세 "Semicolons"다.
- 정의: 줄바꿈 뒤 토큰이 문법상 앞 문장을 이을 수 없을 때만 세미콜론을 넣는 parser 쪽 규칙. `return`이나 `throw` 뒤 같은
  자리에서는 restricted production("[no LineTerminator here]")이 줄바꿈을 문장 끝으로 만든다.
- Cyber: ASI가 없다. 줄 끝이 문장 끝이고, 다음 경우에 줄을 잇는다. 아래 "line continuation" 항목도 본다.
  - 줄이 연산자나 키워드로 끝난다.
  - 괄호 안에서 여는 괄호, 쉼표, 연산자 뒤에 줄을 끊었다.
  - 문장보다 깊게 들여 쓴 줄이 `.name` · `.?` · `.*` · `.!name` · `?.name`으로 시작한다(0.5.10, 체인 잇기).
- 처음 설명: [01 3.2](01-pipeline-front-end.md)

### line continuation / chain continuation (줄 잇기 · 체인 잇기)
- 계보: 판정 위치에 따라 parser 쪽(JS ASI)과 lexer 쪽(Go)으로 나뉜다. Swift와 Kotlin은 다음 줄이 `.`으로 시작하면 앞
  줄에 잇는다.
- 정의: 줄 끝이 문장을 끝내는 언어에서 다음 줄이 앞 식을 잇는지 판정하는 규칙.
- Cyber: 0.5.10이 "더 깊게 들여 쓴 줄이 `.name` 류로 시작하면 잇는다"는 규칙을
  넣었다(`docs/decisions/project_chain_continuation.md`). `:` 없이 더 깊게 들여 쓴 줄은 원래 'Unexpected indentation.'
  오류였으므로, 이 규칙은 기존의 정상 프로그램과 거의 충돌하지 않는다. 뜻이 바뀐 것은 호출 인자에서 줄 끝을 구분자로 쓴
  `f(.red\n    .green)`뿐이고, 이제 `f(.red.green)`이다. 연산자로 시작하는 줄을 잇는 안은 버렸다. `-` · `*` · `&`가
  단항으로도 읽히기 때문이다.
- 처음 설명: [01 3.2](01-pipeline-front-end.md), 실험 [01 6.4](01-pipeline-front-end.md)

### recursive descent
- 계보: 1960년대 Algol 컴파일러 전통. 특정 최초 문헌은 확인하지 못함.
- 정의: 비단말마다 함수 하나를 두는 하향식 parser.
- Cyber: 손으로 쓴 recursive descent parser다(`src/parser.zig`). 식은 세 층(`parseTermExpr`, `parseTightTermLeft` ·
  `parseTightTermWithLeft`, `parseExprWithLeft`)으로 나뉜다.
- 처음 설명: [01 3.3](01-pipeline-front-end.md)

### Pratt parsing
- 계보: V. R. Pratt, "Top Down Operator Precedence", POPL 1973.
- 정의: 토큰마다 binding power와 두 처리 함수(nud: 앞에 올 때, led: 뒤에 올 때)를 붙이는 하향식 연산자 parsing.
  Norvell(2016)은 precedence climbing을 그 특수한 경우로 정리한다.
- Cyber: 아니다. 접두 연산자와 후위 체인은 별도의 함수 층이 맡고, 토큰마다 nud/led를 등록하지 않는다. "Pratt parser"라
  부르지 않는다.
- 처음 설명: [01 3.3](01-pipeline-front-end.md)

### precedence climbing
- 계보: Martin Richards의 CPL · BCPL 컴파일러에서 처음 쓴 것으로 보인다. Keith Clarke가 "The top-down parsing of
  expressions"(Queen Mary College Research Report 383)에서 정당성 증명과 함께 기술했다. 이 보고서의 연도는 자료마다
  1985와 1986으로 어긋난다(원문은 확인하지 못함). 이름은 Theodore Norvell의 해설(1999)이 붙였다.
- 정의: 최소 우선순위를 인자로 넘기며, 더 강한 연산자가 이어지는 동안 오른쪽 피연산자를 확장해 이항 식을 묶는 방법.
- Cyber: 이항 연산자만 이 방식으로 묶는다. "최소 우선순위" 대신 "왼쪽 연산자"로 매개화한 변형이다(`src/parser.zig:4139`
  `parseRightExpr2`, 표 `:6039` `getBinOpPrecedence`). 비교가 엄격(`>`)해서 같은 우선순위는 모두 왼쪽 결합이고, `**`도
  예외가 아니다(`2 ** 3 ** 2`는 64, 실행 확인). 0.5.7의 우선순위 표는 다음과 같고 0.5.13도 같다: `**` > `*` `/` `%` >
  `+` `-` > `<<` `>>` > `&&`(비트 AND) > `~`(XOR) > `||`(비트 OR, error set 합) > 비교 > `not` > `and` > `or` > 범위.
- 처음 설명: [01 3.3 · 3.4 · 4.5](01-pipeline-front-end.md)

### error recovery / panic mode
- 계보: Aho · Sethi · Ullman, Dragon Book(1986)이 phrase-level recovery, error production, global correction과 나란히
  정리했다. 용어의 최초 문헌은 확인하지 못함.
- 정의: 오류 뒤 동기화 토큰까지 입력을 버리고 parsing을 잇는 방법.
- Cyber: CLI는 첫 오류에서 멈춘다. 복구 모드(`ParseOptions.recover`, C API `cl_vm_set_error_recovery`)는 LSP용이다. 이
  모드에서 parser는 문장 단위로 재동기화하고, sema는 함수 본문 단위로 스택을 되돌린다(`recoverBody`,
  `src/compiler.zig:1374`). 보고는 최대 100개이고, parser도 100개에서 복구를 멈춘다. 한 본문 안의 두 번째 오류는 보이지
  않는다.
- 처음 설명: [01 3.5 · 4.8](01-pipeline-front-end.md), sema 쪽은 [03 4.12](03-sema-and-ir.md)

### CST / lossless syntax tree / red-green tree
- 계보: Roslyn(Eric Lippert, "Persistence, façades and Roslyn's red-green trees", 블로그 2012-06-08), rust-analyzer의
  rowan, A. Kladov "Resilient LL Parsing Tutorial"(2023).
- 정의: 공백과 주석까지 보존하는 구문 트리. Roslyn은 두 겹으로 만든다. green 트리는 불변이고 위치가 없으며, 그 위의 red
  파사드는 부모와 절대 위치를 계산하는 일회용이다.
- Cyber: 없다. AST 하나에 복구 모드를 달았다. AST 노드는 arena에 `[패딩][NodeType 1바이트][NodeData]`로
  놓이고(`newEmptyNode`, `src/ast.zig:1976`), 위치는 소스 바이트 오프셋 하나다. `NodeType`은 128개다. `cy.parse`가 태그
  바이트를 그대로 읽으므로 `src/builtins/cy.cy`의 `Node.Tag`와 순서가 같아야 한다.
- 처음 설명: [01 3.5 · 4.7](01-pipeline-front-end.md)

### incremental parsing
- 계보: T. A. Wagner, S. L. Graham, "Efficient and Flexible Incremental Parsing", ACM TOPLAS 20(5), 1998. tree-sitter(M.
  Brunsfeld, Strange Loop 2018).
- 정의: 편집된 부분만 다시 parse하는 방법. tree-sitter는 GLR parser 위에 incremental parsing과 오류 복구를 얹은 parser
  생성기다.
- Cyber: 하지 않는다. 언어 서버는 문서가 바뀔 때마다 파일 전체를 다시 컴파일한다(`docs/specs/2026-11-12-lsp-design.md`).
  tree-sitter 문법은 편집기 하이라이트용으로만 따로 유지한다.
- 처음 설명: [01 3.5](01-pipeline-front-end.md)

### pretty printing (Wadler-style document algebra)
- 계보: D. C. Oppen, "Prettyprinting", ACM TOPLAS 2(4), 1980(선형 시간 줄바꿈). J. Hughes 1995(combinator 대수), P.
  Wadler "A prettier printer"(2003). 반대편 극단은 `gofmt`(2009).
- 정의: 줄 너비 안에서 줄바꿈 위치를 고르는 출력. Prettier 계열이 Wadler 쪽이다.
- Cyber: `cyber fmt`(0.4.6, `src/format.zig`)는 문서 대수도 AST 재출력도 아니다. 토큰과 주석을 위치순으로 다시 내보내고,
  AST는 줄의 역할과 연산자 위치를 판단할 때만 쓴다. 그 결과를 다시 parse해 AST가 같은지 검증한다. 줄을 합치거나 나누지
  않는다.
- 처음 설명: [01 3.6](01-pipeline-front-end.md)

### LSP (Language Server Protocol)
- 계보: Microsoft가 VS Code용으로 만들고 2016-06-27에 Red Hat · Codenvy와 함께 표준화를 발표했다.
- 정의: 편집기와 언어 서버 사이의 JSON-RPC 프로토콜. 편집기 m개 × 언어 n개의 통합을 m + n으로 줄인다.
- Cyber: `cyber-lsp`(0.4.10)는 libcyber 위의 별도 프로그램이고 컴파일러를 그대로 쓴다(복구 모드, `CLReport`,
  `refs.zig`의 참조 기록). `scope` 블록의 `return`에는 inlay hint `waits for fibers`를 단다.
- 처음 설명: [01 3.7](01-pipeline-front-end.md)

---

## 2. 타입 시스템

### sum type / tagged union
- 계보: C. A. R. Hoare, "Notes on Data Structuring"(Structured Programming, 1972)의 discriminated union. Hope(Burstall ·
  MacQueen · Sannella, 1980)와 ML.
- 정의: 태그로 구분되는 여러 case 가운데 하나를 갖는 타입.
- Cyber: `choice`(payload 있는 `enum`)다. 레이아웃은 태그 + 페이로드다. `?T`와 `!T`도 core 템플릿 `Option[T]` ·
  `Result[T, E]`의 인스턴스로 만든 choice다(`src/builtins/core.cy:6454`, `:6434`). 별도의 pattern matching 언어는 없고
  `switch` + case 캡처가 그 자리를 맡는다.
- 처음 설명: [02 3.1](02-symbols-and-types.md)

### algebraic data type
- 계보: Hope, ML.
- 정의: product(레코드 · 튜플)와 sum으로 조립하는 타입. 대개 pattern matching과 함께 쓴다.
- Cyber: struct가 product이고 choice가 sum이다. pattern matching은 `switch` + case 캡처로 대신한다.
- 처음 설명: [02 3.1](02-symbols-and-types.md)

### Option
- 계보: ML `option`, Haskell `Maybe`. null 참조의 대안이라는 동기는 Hoare의 2009년 QCon 강연 "Null References: The
  Billion Dollar Mistake"가 대중화했다.
- 정의: 값이 없을 수 있음을 타입으로 표현하는 sum type.
- Cyber: `?T`다. 값은 `.?`(없으면 panic), `?else`, `if` unwrap, optional chaining `?.`(0.5.3)로 푼다. 자식 kind가
  `pointer` · `func_ptr` · `eval_ref`이면 0을 none으로 쓰는 `zero_union` 한 칸이다(`src/builtins/core.zig:914`). Rust의
  null pointer optimization과 같은 자리다. 그 밖(`?int`, `?&P` 포함)은 태그 8바이트 + payload다.
- 처음 설명: [02 3.1](02-symbols-and-types.md), 문법은 [00 4.5](00-language-tour.md)

### Result / error union
- 계보: ML · Haskell `Either`, Rust `Result<T, E>`와 `?`(RFC 243), Zig `E!T`.
- 정의: 성공 값 또는 오류를 담는 sum type.
- Cyber: `!T`(열린 집합)와 `E!T`(닫힌 집합)다. 예외는 없고 `panic`은 잡을 수 없다. 오류는 후위 `!`로 전파하고 `!else`로
  처리한다. 여러 문장은 `try:` ... `else |err|:`로 묶어 처리한다(0.4.4). 이것은 각 `!`를 분기로 낮춘 것이지 런타임
  catch가 아니다.
- 처음 설명: [02 3.1](02-symbols-and-types.md), 문법은 [00 4.6](00-language-tour.md)

### typed error set
- 계보: Zig error set(`error{A, B}`, `E!T`, 합 `||`, 열린 집합 `anyerror`, 추론된 error set).
- 정의: 함수가 낼 수 있는 오류 이름의 정적 집합. Zig에서 런타임 값은 전역 정수 태그 하나다.
- Cyber: 0.5.5에 들어왔다. `type FsError error:` 아래 `case NotFound`로 선언하고 `FsError!str`로 붙이며, 합은 `||`다.
  집합은 정적 정보뿐이라 `E!T`는 `!T`와 레이아웃이 같고 payload가 없다. 컴파일러는 집합 밖 이름의 반환과 비교, 집합을
  넘는 `!` 전파, `switch`에서 빠진 이름, 닫힌 자리의 점 리터럴 오타를 잡는다. 반환 자리 covariance는 0.5.7에, 고차
  함수의 `%E!%T`는 0.5.10에 들어왔다. 호스트 경계는 `CHK_ERR_SET`이 검사한다. 0.5.7부터 직접 호출을 검사하고,
  0.5.11부터는 함수 값과 trait를 거친 호출도 검사한다(`push_chk_err_set_dyn_reg`, `src/mir_bc.zig:2242`. 코드 판독, 10장
  O-15).
- 처음 설명: [02 3.2 · 4.6](02-symbols-and-types.md)

### inferred error set / anyerror (Zig)
- 계보: Zig langref.
- 정의: 반환 타입을 `!T`로 쓰면 본문에서 집합을 추론하는 방식. langref는 이것이 함수를 generic으로 만들어 함수 포인터를
  얻기 어렵게 하고 재귀와도 맞지 않는다고 적는다. 그 자리에서는 프로그래머가 명시 집합이나 `anyerror`를 적는다.
- Cyber: `!T`는 "어떤 오류든"인 열린 집합이고 본문에서 집합을 추론하지 않는다. 집합의 다형성은 `%E` 파라미터 하나다.
- 처음 설명: [11 3.2](11-design-principles-review.md)

### `%E!%T` (error set을 보존하는 고차 함수)
- 계보: Cyber 고유(0.5.10). `retry` 모듈을 쓰며 생긴 마찰에서 나왔다.
- 정의: 함수 타입 인자의 반환 타입에서 오류 집합 `E`와 값 타입 `T`를 함께 추론하는 infer 파라미터 꼴. 고차 함수가
  넘겨받은 함수의 오류 집합을 열린 `!T`로 넓히지 않고 그대로 돌려준다.
- Cyber: `fn attempt(op fn() -> %E!%T, on_err fn(E) -> T) -> T` 꼴로 쓴다(`sema_func.inferCtArgs`,
  `src/sema_func.zig:3212`). 이것이 없으면 `op fn() -> !%T`를 받는 고차 함수의 결과가 열린 `!T`로 넓어진다. 그러면
  호출자의 오타 검사와 닫힌 함수의 `!` 전파가 무너진다.
- 처음 설명: [00 4.6](00-language-tour.md), [02 6.5](02-symbols-and-types.md), [11 7.2](11-design-principles-review.md)

### checked exception
- 계보: CLU signals(Liskov & Snyder, "Exception Handling in CLU", IEEE TSE 1979), Java `throws`(1996). 고차 함수와
  합성되지 않는다는 비판은 Kotlin KEEP-0441이 다시 정리했다.
- 정의: 시그니처에 선언해야 하는 예외. CLU에서는 처리되지 않은 signal이 `failure`로 바뀌어 올라갔으므로, Java처럼 전파
  경로 전체에 선언을 강제하지 않았다.
- Cyber: 아니다. 오류는 제어 흐름이 아니라 값이다.
- 처음 설명: [02 3.2](02-symbols-and-types.md)

### typed throws
- 계보: Swift SE-0413(Swift 6.0에서 구현).
- 정의: `throws(E)` 타입 하나를 시그니처에 싣는 Swift의 장치. 제안서 스스로 untyped `throws`가 대부분의 코드에 좋은
  기본값이라 적는다.
- Cyber: 대응하는 것이 없다. error set이 그 자리를 맡지만 예외가 아니라 값이다.
- 처음 설명: [11 3.2](11-design-principles-review.md)

### Kotlin rich errors
- 계보: Kotlin KEEP-0441 · KEEP-0462. 2026-12-06에 확인한 Status는 각각 "Design review", "Public discussion"이고,
  릴리스된 기능이 아니다.
- 정의: 오류 타입을 값으로 다루는 Kotlin의 제안.
- Cyber: error set 결정 문서(`project_error_sets.md`)가 비교한 대상이다.
- 처음 설명: [02 3.2](02-symbols-and-types.md)

### effect system
- 계보: Gifford & Lucassen(LFP 1986), Lucassen & Gifford, "Polymorphic Effect Systems"(POPL 1988).
- 정의: 식의 부수 효과를 타입과 함께 추적하는 체계. effect.ts의 `Effect<A, E, R>`는 결과 · 오류 · 필요한 context를 세
  타입 파라미터로 나눈 라이브러리 수준의 근사다.
- Cyber: 구현하지 않았다. error set은 effect.ts의 E 채널 논의에서 출발했지만 handler도 row 변수도 없는 평평한 이름
  집합이다. 그래서 effect system이라 부르면 틀린다. R 채널(context)은 다음 과제로 남았다(`project_error_sets.md`
  "계기").
- 처음 설명: [02 3.2](02-symbols-and-types.md)

### algebraic effect / handler
- 계보: Plotkin & Power; Plotkin & Pretnar, "Handlers of Algebraic Effects", ESOP 2009. Koka(Leijen, MSFP 2014의
  row-polymorphic effect type, POPL 2017의 handler). OCaml 5(Sivaramakrishnan 외, PLDI 2021)는 effect를 타입에 드러내지
  않는다.
- 정의: 효과를 연산으로 선언하고 handler가 해석하는 제어 추상화. one-shot continuation을 handler에 넘기면 generator ·
  async · 스케줄러를 같은 메커니즘으로 쓸 수 있다.
- Cyber: 없다. fiber의 `suspend`에 값을 싣지 않는 이유가 이것이다. stackful yield의 값 타입을 정적으로 검사하려면 effect
  system이 필요하다.
- 처음 설명: [02 3.2](02-symbols-and-types.md), 동시성 쪽은 [07 3.3](07-coroutines-concurrency.md)

### row polymorphism / polymorphic variants
- 계보: Wand(LICS 1987), Rémy(POPL 1989). Garrigue의 polymorphic variants(ML Workshop 1998)가 이것을 OCaml에 넣었다.
- 정의: record · variant · effect의 "나머지"를 타입 변수로 두는 다형성. polymorphic variants는 선언 없는 variant tag의
  집합을 타입 변수의 제약으로 추론한다.
- Cyber: 없다. error set의 다형성은 `%E` 하나로 집합 전체를 묶는다.
- 처음 설명: [02 3.2](02-symbols-and-types.md)

### newtype
- 계보: Haskell의 `newtype` 선언. Haskell 1.3에서 도입됐고, haskell.org의 1.2 → 1.3 변경 문서와 1.4 Report 서문의
  "Highlights of Haskell 1.3"으로 확인했다. 1.3 보고서의 발표 연도는 1996으로 알려져 있으나 날짜는 확인하지 못함. 그
  밖에 Ada 83 derived type, Rust tuple struct + `#[repr(transparent)]`, Go defined type, Nim `distinct`가 있다.
- 정의: 표현은 같고 타입 검사에서만 구분되는 타입.
- Cyber: 0.5.4에 들어왔다. 새 타입 종류가 아니라 이름 없는 필드 하나를 둔 tuple struct다(`type UserId(int)`, 필드 이름은
  `0`). 값 타입이라 할당이 없다. 연산자는 기본으로 물려받지 않고 `with Ops[...]`로 고른 것만 받는다. Nim `{.borrow.}`와
  같은 쪽이다(`project_branded_types.md`의 후보 C).
- 처음 설명: [02 3.3](02-symbols-and-types.md), 문법은 [00 4.7](00-language-tour.md)

### branded type
- 계보: Modula-3의 `BRANDED REF`(Cardelli 외, SRC Research Report 31, 1988-08; 수정판 Report 52, 1989-11). 1988년 원본에
  `BRANDED`가 있었는지, 용어를 처음 쓴 것이 Modula-3인지는 확인하지 못함. TypeScript에는 phantom 필드
  관용구(`number & { __brand: 'UserId' }`)가 있다.
- 정의: 구조가 같은 타입을 표지로 nominal하게 구분하는 장치. Modula-3는 structural equivalence를 쓰므로 표지가 필요했다.
- Cyber: 결정 문서의 이름(`project_branded_types.md`)에 남은 말이고, 실체는 newtype이다.
- 처음 설명: [02 3.3](02-symbols-and-types.md)

### nominal / structural typing
- 계보: 타입 이론 일반 용어.
- 정의: 타입의 같음을 이름으로 정하는가(nominal), 구조로 정하는가(structural).
- Cyber: nominal이다. trait 구현도 `with Trait`로 선언해야 한다. 구조만으로 만족하는 Go `interface`(structural)와
  반대다.
- 처음 설명: [02 1 · 3.4](02-symbols-and-types.md)

### smart constructor / "parse, don't validate"
- 계보: Haskell 관용구. Alexis King, "Parse, don't validate"(블로그, 2019)가 다시 정식화했다.
- 정의: 검사를 거친 값만 만들 수 있게 생성 경로를 좁혀, 검사 결과를 타입으로 남기는 패턴.
- Cyber: newtype과 가시성 `-`(모듈 밖에서 숨김)로 같은 패턴을 쓴다.
- 처음 설명: [02 3.3](02-symbols-and-types.md)

### type class
- 계보: Wadler & Blott, "How to Make Ad-hoc Polymorphism Less Ad Hoc", POPL 1989.
- 정의: 타입에 따른 ad-hoc 다형성을 사전(dictionary) 전달로 구현하는 장치. 제약을 타입에 싣는 qualified type이 HM의
  principality를 지킨다.
- Cyber: 없다. trait이 가까운 자리에 있지만, 제약으로 본문을 검사하지 않는다.
- 처음 설명: [02 3.4](02-symbols-and-types.md)

### trait
- 계보: Schärli · Ducasse · Nierstrasz · Black, "Traits", ECOOP 2003(클래스에 섞어 넣는 메서드 묶음). Rust trait은
  이것과 type class의 혼성이다.
- 정의: 타입이 구현하는 메서드 묶음.
- Cyber: `type Shape trait:`로 선언하고, 구현하는 타입이 `with Shape`로 밝힌다. 기본 메서드가 있다. 수신자는 언제나
  shared borrow이므로 `&&T` 메서드는 trait 메서드를 구현하지 못한다. 템플릿 제약 `[T Shape]`는 사용 지점에서만 검사한다.
- 처음 설명: [02 3.4 · 4.8](02-symbols-and-types.md)

### existential type / trait object / fat pointer
- 계보: Mitchell & Plotkin, "Abstract Types Have Existential Type", TOPLAS 1988. Rust `&dyn Trait`.
- 정의: 구체 타입을 숨기고 인터페이스만 노출하는 값. 구현은 보통 인스턴스 포인터 + vtable 포인터의 두 워드(fat pointer).
- Cyber: `^Dyn[T]`(힙)와 `&Dyn[T]`(borrow)는 두 워드지만 순서와 내용이 다르다. 첫 워드는 VM의 vtable 표 인덱스이고
  둘째는 데이터 포인터다(`Trait` 명령 `src/vm.c:1343`, `zCallTrait` `src/vm.zig:1155`). `Dyn[T]` 자체는 크기가 없어 값
  자리에 쓸 수 없다. 0.5.13부터는 선언에서 컴파일 오류가 난다: 'The type `Dyn[Shape]` has no size. It cannot be the type
  of a parameter. Use a reference `^Dyn[Shape]` or a borrow `&Dyn[Shape]`.'(`sema_type.requireValueType`,
  `src/sema_type.zig:1573`, 실행 확인. 10장 N-101 · N-102).
- 처음 설명: [02 3.4](02-symbols-and-types.md)

### dyn compatibility (옛 이름 object safety)
- 계보: Rust.
- 정의: trait를 `dyn Trait`로 쓸 수 있는 조건.
- Cyber: 수신자 규칙 하나로 줄였다. trait 메서드는 언제나 shared borrow로 호출되므로 `&&T` 메서드는 trait를 구현하지
  못한다. 수신자가 값, `^T`, `sink T`인 메서드는 template 제약으로는 구현이지만 `Dyn`으로는 쓸 수
  없다(`checkDynReceivers`, `src/sema_type.zig:2047`). 이때 오류 문구가 `fn (&T)`로 선언하라고 안내한다. dispatch되는
  메서드에 타입 파라미터를 금지하는 규칙에 대응하는 것은 'A default method of a trait cannot have a template
  parameter.'다.
- 처음 설명: [02 4.8](02-symbols-and-types.md)

### vtable
- 계보: Simula · C++ 구현 전통.
- 정의: 동적 dispatch용 함수 포인터 표.
- Cyber: VM 전역 표 `vm.vtables`다. trait 구현을 확인할 때(`resolveImplFuncs`) vtable이 가리킬 함수는 lazy bodies의
  "닿음"으로 표시된다. 호출 명령은 `CALL_TRAIT`다.
- 처음 설명: [02 3.4](02-symbols-and-types.md)

### parametric polymorphism
- 계보: Girard(1972), Reynolds(1974)의 System F. Milner, "A Theory of Type Polymorphism in Programming", JCSS 1978.
  Damas & Milner(POPL 1982)의 let-polymorphism.
- 정의: 타입 파라미터에 대해 균일하게 동작하는 다형성.
- Cyber: template(`fn add[T Any](a T, b T)`, `type Box[T Any]`)와 infer 파라미터(`%T`)다.
- 처음 설명: [02 3.5](02-symbols-and-types.md)

### monomorphization
- 계보: C++ templates, MLton, Rust. 용어의 최초 사용은 확인하지 못함. 대안으로는 공유 코드 + 런타임 타입 정보(Kennedy &
  Syme, PLDI 2001의 .NET generics)와 균일 표현(OCaml boxing, Java erasure)이 있다.
- 정의: 타입 인자마다 코드를 따로 생성하는 구현 전략.
- Cyber: 이것만 쓴다. 값 파라미터(`const N int`)도 인스턴스 키에 들어가고, 인자가 같은 인스턴스는 memoize한다. 본문은
  인스턴스화할 때 검사한다.
- 처음 설명: [02 3.5 · 4.9](02-symbols-and-types.md)

### definition checking / two-phase lookup / concepts
- 계보: C++ templates의 two-phase lookup. C++20 concepts는 사용 지점만 검사한다. definition checking을 포함한 C++0x
  concepts 안은 2009년에 초안에서 빠졌다. Rust · Swift · Haskell은 bound로 정의 시점에 본문을 검사한다. Zig `anytype`은
  instantiation 시점에 검사한다.
- 정의: 제네릭 본문이 제약이 보장한 연산만 쓰는지를 정의 시점에 검사하는 것(definition checking)과, 인스턴스 시점에만
  검사하는 것의 구분.
- Cyber: C++ · Zig 쪽이다. trait 제약 `[T Shape]`는 C++20 concepts와 같은 자리에 있다. 본문이 제약 밖 메서드를 불러도
  인스턴스 타입에 그 메서드가 있으면 통과한다. 인스턴스화되지 않은 템플릿 본문은 쓰일 때 검사된다.
- 처음 설명: [02 3.5 · 4.10](02-symbols-and-types.md)

### const generics
- 계보: C++ non-type template parameter, Zig `comptime` 파라미터, Rust RFC 2000.
- 정의: 값을 파라미터로 받는 제네릭.
- Cyber: `const N int` 같은 값 파라미터다. 인스턴스 키에 들어간다.
- 처음 설명: [02 3.5](02-symbols-and-types.md)

### unification
- 계보: J. A. Robinson, JACM 1965(resolution 논문).
- 정의: 두 항을 같게 만드는 가장 일반적인 치환을 찾는 알고리즘. HM 추론의 엔진.
- Cyber: 쓰지 않는다. 템플릿 인자를 추론할 때 인자 타입은 언제나 ground type이므로, 한쪽에만 변수가 있는 matching이다.
  `%T`는 선언된 자리에서 한 번 묶고 다시 묶지 않는다.
- 처음 설명: [02 3.6](02-symbols-and-types.md), [03 3.2](03-sema-and-ir.md)

### Hindley–Milner (HM)
- 계보: Hindley(1969, combinatory logic의 principal type-scheme), Milner(1978, algorithm W와 soundness), Damas &
  Milner(POPL 1982, W의 completeness).
- 정의: 주석 없이 프로그램 전체의 principal type을 unification으로 얻는 추론. subtyping, ad-hoc overloading, 암시적
  변환과는 그대로 섞이지 않는다. 결정 가능성은 rank-1 polymorphism에 묶인다(System F 전체의 추론은 결정 불가능, Wells
  1994).
- Cyber: 하지 않는다. 함수 시그니처는 항상 적고(반환 타입 추론은 lambda에만 있다), 지역 변수는 초기값의 합성 타입을
  받는다. 암시적 변환 표(`semaFitTarget`), 선언 순서 overload, 정수 리터럴의 폭 추론이 "기대 타입을 알고 나서 한 번에
  결정"하는 구조를 요구하기 때문이다.
- 처음 설명: [03 3.2](03-sema-and-ir.md)

### local type inference
- 계보: Pierce & Turner, POPL 1998; TOPLAS 22(1), 2000. 어려운 경우(`map(xs, fun x -> ...)`)를 메운 후속으로 Scala의
  colored local type inference(Odersky · Zenger · Zenger, POPL 2001)와 C#의 단계적 추론이 있다.
- 정의: subtyping과 impredicative polymorphism이 있어 완전한 추론이 불가능한 언어를 위한 부분 추론. 빠진 주석을 구문
  트리의 인접 노드 정보만으로 복원하고 unification 변수를 들고 다니지 않는다. 방법은 둘이다. local type argument
  synthesis는 한 적용의 제약을 모아 국소적으로 풀고, 다른 하나는 기대 타입을 전파한다(bidirectional).
- Cyber: 넓은 뜻의 local type inference에 속하지만 Pierce–Turner 알고리즘보다 약하다. `%T`는 호출 인자를 왼쪽부터 보며
  처음 만난 인자의 타입으로 묶고, 호출 단위의 제약 풀이는 없다. 그 덕에 `map(xs, |x| ...)`가 되고, 그 대가로 인자 순서가
  의미를 갖는다.
- 처음 설명: [02 3.6](02-symbols-and-types.md), Cyber 판정은 [03 3.2 · 4.5](03-sema-and-ir.md)

### bidirectional type checking
- 계보: Pierce & Turner(1998/2000)의 기대 타입 전파가 대표 출처다. 서베이는 Dunfield & Krishnaswami, "Bidirectional
  Typing", ACM Computing Surveys 54(5), 2021이다. 이 서베이가 도입 형태는 check, 제거 형태는 synthesize로 두는 Pfenning
  recipe와 규칙의 mode-correctness를 다룬다.
- 정의: 판단을 synthesize(식에서 타입을 뽑음)와 check(주어진 타입에 맞는지 봄) 두 모드로 나눠 타입 정보를 흘리는 검사.
- Cyber: 구조는 이 계열이다. 기대 타입을 내려보내는 통로(`sema.Cstr.target_t`)가 있고, 그것 없이는 타입이 정해지지 않는
  형태(`none`, `.name`, `{...}`, 추론 lambda)도 있다. 그러나 모드 enum도 모드별 규칙도 없고, 대부분의 형태는 "합성한 뒤
  기대 타입과 비교 · 변환"한다. 그래서 "bidirectional type checker"라 부르지 않고 "기대 타입 힌트를 내려보내는 넓은 뜻의
  local type inference"라 부른다.
- 처음 설명: [02 3.6](02-symbols-and-types.md), Cyber 판정은 [03 3.2 · 3.7 · 4.3](03-sema-and-ir.md)

### variance (covariance, contravariance)
- 계보: Cardelli, "A Semantics of Multiple Inheritance", LNCS 173, 1984(함수 타입의 인자 contravariant · 결과
  covariant). 가변 컨테이너의 covariance가 unsound함을 보이는 고전 사례는 Java 배열의 `ArrayStoreException`이다.
- 정의: 타입 생성자가 subtype 관계를 보존(covariant) · 역전(contravariant)하는 방식.
- Cyber: subtype 관계는 error set에만 있다(E1 ⊆ E2). 함수 타입은 반환 자리만 covariant이고(0.5.7), 매개변수와 컨테이너
  안은 invariant다.
- 처음 설명: [02 3.6 · 4.6](02-symbols-and-types.md)

### soundness
- 계보: Milner(1978)의 "well-typed programs cannot go wrong", Wright & Felleisen(1994)의 syntactic 증명법. 이 증명법은
  subject reduction이 중심이었고, 뒤에 progress + preservation으로 굳었다.
- 정의: 타입 검사(와 borrow checking)를 통과한 프로그램이 금지된 동작(정의되지 않은 상태)에 들어가지 않는다는 성질.
- Cyber: 형식 증명이 없다. 탐침, 코드 리뷰, 발견 등록부(F-xx)로 구멍을 좁힌다. 등록부의 "건전성 구멍"은 `unsafe` 없이
  정의되지 않은 동작에 닿는 프로그램을 받아들인 경우다.
- 처음 설명: [02 3.6](02-symbols-and-types.md), 분류는 [10 3](10-findings-register.md)

---

## 3. 의미 분석과 컴파일 타임 평가

### single-pass compiler / single forward pass (단일 전진 통과)
- 계보: Wirth의 Pascal · Oberon 컴파일러 전통. 작은 기억 장치에서 소스를 한 번 읽고 바로 코드를 냈고, 그 대가는
  `forward` 선언이었다.
- 정의: 소스(또는 함수 본문)를 앞에서 뒤로 한 번 훑으며 분석과 코드 생성을 끝내는 구조. 반대편은 IR을 만든 뒤 그 위에서
  dataflow를 반복하는 구조(Rust MIR, Swift SIL · OSSA).
- Cyber: 단일 통과는 함수 본문 단위다. 선언은 먼저 모두 예약하고 해석하므로(`reserveChunkSyms`, `resolveChunkSyms`) 전방
  참조는 자유롭다. sema는 본문을 한 번 읽으며 이름 해석, 타입 검사, 암시적 변환, overload, 템플릿 인스턴스화, 평가 순서
  고정, ownership 연산 삽입, borrow checking을 하고 트리형 IR을 낸다. 검사를 위해 IR 위에서 다시 도는 분석은
  없다(`project_last_use.md` 결정 A, `project_borrow_model.md` "비어휘적 수명"). 0.5.12부터 트리 IR 아래에 MIR이 있고 그
  위에서 dataflow가 돈다. 레지스터 배정용 may-live와 coalescing용 값 liveness다. 이것은 코드 생성을 위한 것이고,
  borrow와 move의 판정은 여전히 sema의 한 번 통과가 한다(아래 MIR 항목). 이 단일 통과 구조가 10장 결함 계통 A의 뿌리다.
- 처음 설명: [03 3.1 · 4.2](03-sema-and-ir.md)

### speculate-and-undo (국소적 투기)
- 계보: Cyber 장이 서술에 쓰는 용어다.
- 정의: 단일 통과 안에서 국소적으로 "해 보고 되돌리는" 재분석.
- Cyber: overload 후보 시험과 lambda 결과 타입 추론을 이렇게 푼다. 상태는 `StackMark`(`src/sema.zig:755`)로 되돌린다.
  버려진 후보의 IR 노드는 arena에 남는데, 누수가 아니라 낭비다. 블록 lambda는 두 번 검사하므로, 0.5.10까지는 중첩 깊이
  d에서 재검사가 지수로 늘었다. 0.5.11부터는 lambda 문맥 id(`Proc.lambda_ctx`)로 결과 타입을
  메모해(`Chunk.infer_ret_memo`, `src/chunk.zig:325`) 재검사가 d²에 비례한다(10장 O-19, 기록 인용 · 코드 판독).
- 처음 설명: [03 1 · 4.2](03-sema-and-ir.md), 비용은 [03 6.6](03-sema-and-ir.md)

### IR (intermediate representation)
- 계보: 컴파일러 일반 용어.
- 정의: AST와 대상 코드 사이의 중간 표현.
- Cyber: `src/ir.zig`에 있는, 의미가 모두 결정된 트리형 IR이다. 문장은 `next`로 이은 리스트이고 식은 자식 포인터
  트리이며, 노드마다 AST 노드 포인터를 든다. 노드는 청크 arena에서 하나씩 만든다(0.5.10 판이 낡았다고 적은 머리 주석은
  고쳐졌다). SSA가 아니다. 소비자는 `mir_lower` 하나다(0.5.11까지는 `bc_gen`). 텍스트 덤프 명령은 없고 trace 빌드의
  `-v`로만 보인다. MIR과 구별할 때는 "트리 IR"이라 부른다.
- 처음 설명: [03 4.11](03-sema-and-ir.md)

### MIR
- 계보: Rust RFC 1211(2015).
- 정의: 타입 검사가 끝난 Rust 프로그램을 CFG 형태로 낮춘 중간 표현. borrow check와 NLL이 그 위에서 돈다.
- Cyber: 0.5.12에 같은 이름과 어휘(place, rvalue, terminator, `storage_live` · `storage_dead`)의 중간 IR이
  들어왔다(`src/mir.zig`, `docs/decisions/project_mid_ir.md`, 계획 `docs/specs/2026-12-14-mid-ir-plan.md`). 그러나
  목적이 다르다. Cyber의 MIR은 트리 IR과 바이트코드 사이의 코드 생성 층이다. `mir_lower`가 함수 본문을 basic block의
  CFG로 내리고 인라인한다. `mir_opt` · `mir_coalesce`가 주소 전달과 복사를 줄인다. `mir_bc`가 레지스터를 배정해
  `bc_emit`로 명령을 쓴다. 0.5.13에서 옛 트리 경로(`bc_gen.zig`)를 지워 이것이 유일한 경로가 됐다(`8086228f`). SSA가
  아니다. borrow checking은 여전히 트리 IR을 만드는 sema 안에서 돈다. move와 drop의 정리, 그리고 검사를 MIR의 dataflow로
  옮기는 것은 계획의 3단계로 남아 있다. "Cyber도 MIR에서 borrow checking을 한다"고 쓰면 틀린다.
- 처음 설명: [03 3.1](03-sema-and-ir.md)

### overload resolution
- 계보: ISO C++ [over.match](implicit conversion sequence 순위, 템플릿 partial ordering). 식 전체를 한 번에 푸는 Swift의
  constraint system. Julia(Bezanson 외, SIAM Review 59(1), 2017)의 multiple dispatch와 ambiguity 오류. Rust는 ad-hoc
  overloading이 없다.
- 정의: 같은 이름의 후보 가운데 호출에 맞는 하나를 고르는 규칙.
- Cyber: 두 단계로 고른다. 먼저 정확 일치를 보고, 그다음 선언 순서로 변환 일치를 본다. 둘이 맞고 어느 쪽도 더 구체적이지
  않으면 컴파일 오류다(0.4.21, `project_overload_exact_match.md`). "더 구체적"의 정의는 `T`가 `?T` · `!T`보다 좁다는 것
  하나뿐이다. 0.5.10까지는 인자가 호출식이면 모호성 검사를 건너뛰어 선언 순서를 따랐다(10장 O-23). 0.5.11부터는 호출식
  인자에서도 'The call is ambiguous: both ... match, and neither is more specific. ...' 오류가 난다(실행 확인).
- 처음 설명: [03 3.3 · 4.4](03-sema-and-ir.md)

### evaluation order
- 계보: C · C++은 unspecified다. C++17(P0145R3)이 일부 순서를 정했지만 함수 인자끼리와 `a + b`는 여전히 unspecified다.
  Java · C# · JS · Rust는 left-to-right다.
- 정의: 피연산자 · 인자를 계산하는 순서의 보장.
- Cyber: 0.4.8부터 left-to-right다(`project_eval_order.md`, F-98). 트리형 IR에서 이 순서를 지키려고 끝난 피연산자의 IR
  자리를 `Chunk.seq_pending`에 등록하고(`seqPush`), 문장이 추가되기 직전에 그 피연산자를 지역 변수로
  끌어올린다(`seqFlush`).
- 처음 설명: [03 3.4 · 4.7](03-sema-and-ir.md)

### compile-time evaluation (CTFE · constexpr · comptime)
- 계보: C++11 `constexpr`(Dos Reis · Stroustrup · Maurer, WG21 N2235, 2007), D CTFE, Zig `comptime`. 구현 방식은 둘로
  나뉜다. 한쪽은 별도 인터프리터를 두고(clang constant evaluator, D CTFE), 다른 쪽은 같은 IR을 재사용한다(Zig Sema의 ZIR
  해석, rustc의 Miri 계열 const eval).
- 정의: 컴파일 중에 일반 코드를 실행하는 기능. 대개 끝나지 않는 평가를 막는 예산을 둔다(Zig backward branch 1000, clang
  `-fconstexpr-steps`).
- Cyber: `cte`(`src/cte.zig`)는 별도 AST 인터프리터이고 `ct_inline`이 그 값을 IR 상수로 바꾼다. `const x = f()`, `#if`,
  `#for`, `#[consteval]`, 템플릿 인자, 타입 계산에 쓰인다. 언어를 두 번 구현하는 대가로, 의미가 런타임과 어긋난 결함이
  반복됐다(F-20, F-197, F-268 ~ F-272 등). 0.5.11부터 평가 예산이 있다. 컴파일 하나에 반복 · 호출 1,000,000단계까지이고,
  넘으면 'Compile-time evaluation takes too many steps. ...' 컴파일 오류가 난다(실행 확인,
  `sema_resolve.MaxInlineEvalSteps`). 메모리와 템플릿 인스턴스 수의 한도도 있다(`project_compiler_limits.md`, 10장
  O-20). Zig comptime과 같다고 부르면 틀린다. Zig는 한 엔진이고 Cyber는 두 엔진이다.
- 처음 설명: [03 3.5 · 4.8](03-sema-and-ir.md)

### partial evaluation / multi-stage programming
- 계보: Futamura(1971), Jones · Gomard · Sestoft(1993). multi-stage programming은 Taha & Sheard(PEPM 1997).
- 정의: partial evaluation은 정적 입력으로 프로그램을 미리 특수화하는 일반 이론이고, multi-stage programming은 단계를
  문법으로 표시하는 방식이다.
- Cyber: 일반 이론이 아니라 "일반 코드를 컴파일러 안에서 실행"하는 좁은 형태(cte)만 있다.
- 처음 설명: [03 3.5](03-sema-and-ir.md)

### lazy analysis / demand-driven compilation
- 계보: Zig는 참조되지 않은 선언을 분석하지 않으며, 이것이 언어 의미의 일부다. C++ 클래스 템플릿 멤버의 암시적
  인스턴스화, rustc의 query system, V8 lazy parsing(Verwaest & Hölttä, 2019), Julia의 lazy specialization도 이 계보에
  든다. rust-analyzer의 Salsa는 rustc의 query system을 라이브러리로 일반화한 것이고, rustc는 Salsa를 쓰지 않는다.
- 정의: 참조된 것만 분석 · 컴파일하는 방식.
- Cyber: 아래 "lazy function bodies" 항목에서 설명한다.
- 처음 설명: [03 3.6](03-sema-and-ir.md)

### lazy function bodies (지연 본문)
- 계보: Cyber 고유(0.5.10). 시작 비용의 퇴행에 대응한 것이다(`project_startup_compile_cost.md`).
- 정의: core와 표준 모듈의 함수 본문을, IR이 그 함수를 처음 가리킬 때만 검사하고 생성하는 방식. 호스트가
  `cl_mod_lazy_bodies`로 표시한 모듈에도 적용된다.
- Cyber: "닿음"은 IR 생성자가 판정한다. `ir.Buffer.newExpr`(`src/ir.zig:892`)가 `.call` · `.func_ptr`를, `newStmt`가
  `.release`를 만들 때 `FuncInfo.reached`를 켜고 그 함수를 `Compiler.reached_funcs` worklist에 넣는다.
  `semaReachedFuncs`(`src/compiler.zig:1485`)가 이 worklist를 고정점까지 돈다. 0.5.11은 같은 발상을 표준 모듈의 extern
  함수 묶기에도 써서, 처음 부를 때 묶는다. 사용자 코드에는 적용되지 않는다. 질의 그래프도 무효화도 없으므로 query-based
  compilation이 아니다. 호스트 모듈에 켜면 닿지 않은 본문의 타입 오류가 보고되지 않는다(비단조성).
- 처음 설명: [03 3.6 · 4.10](03-sema-and-ir.md), 임베딩 쪽은 [08 4.9 · E8](08-embedding-builtins-tests.md)

### compiler limits / translation limits (컴파일러 자원 한도)
- 계보: C 표준의 translation limits는 구현이 받아야 하는 최소 중첩, 식별자 수 등을 정한다(C99 5.2.4.1). 컴파일 타임
  평가의 예산으로는 Zig `@setEvalBranchQuota`(기본 역방향 분기 1000)와 C++ constexpr의 구현 정의 단계 한도(Clang
  `-fconstexpr-steps`)가 있다. 타입 검사 쪽에서는 Swift의 'the compiler is unable to type-check this expression in
  reasonable time'이 같은 자리다.
- 정의: 컴파일러가 받는 프로그램의 크기, 깊이, 컴파일 타임 계산량의 상한과, 그것을 넘었을 때의 동작(진단인가 crash인가
  끝없는 실행인가).
- Cyber: 0.5.10까지 한도의 일부는 컴파일러 panic, 조용한 넘침, 끝없는 실행이었다(10장 O-17 · O-19 · O-20, N-21 · N-24).
  0.5.11이 모두 문구 있는 컴파일 오류로 바꿨다(`docs/decisions/project_compiler_limits.md`의 한계 표). 0.5.13은 한도
  둘을 풀었다. 큰 리스트 · 맵 리터럴(65535바이트 넘음)은 힙 `[]T`로 내리고(N-127), 긴 산술 체인은 반복으로
  처리한다(N-128). 호스트가 모델이 쓴 스크립트를 컴파일하는 용도에서는 이 한도들이 `fuel` · memory limit의 컴파일 타임
  짝이다. 한도는 다음과 같다.
  - 함수당 지역 변수 256 · 매개변수 255, 구조체 필드 255
  - 값 타입 65535바이트, 프레임 65535슬롯, 문자열 리터럴 65535바이트
  - 소스 16 MiB − 1(토큰 위치 24비트)
  - 식 · 문장 중첩 256단(parser는 1000단)
  - 컴파일 타임 평가 1,000,000단계, 살아 있는 값 256 MiB, 템플릿 인스턴스 50,000개
- 처음 설명: [03 6.6 · 6.7](03-sema-and-ir.md), 판정은 [10](10-findings-register.md) O-17 · O-19 · O-20

---

## 4. 바이트코드 생성

### stack-based VM
- 계보: Landin의 SECD 기계("The Mechanical Evaluation of Expressions", 1964), Pascal P-code, Smalltalk-80, JVM, CPython.
- 정의: 피연산자를 암시 스택에서 꺼내 쓰는 바이트코드 기계. 명령이 짧다.
- Cyber: 아니다. 0.4 이후 레지스터 기계다.
- 처음 설명: [04 3.1](04-bytecode-gen.md)

### register-based VM
- 계보: Lua 5.0(Ierusalimschy · de Figueiredo · Celes, "The Implementation of Lua 5.0", J.UCS 11(7), 2005). 정량 비교는
  Shi 외 "Virtual Machine Showdown: Stack Versus Registers"(VEE 2005, 확장판 ACM TACO 4(4), 2008). V8 Ignition은
  accumulator를 둔 중간형이고, Dalvik은 16비트 code unit을 쓴다.
- 정의: 피연산자를 프레임 안 슬롯("레지스터") 번호로 지정하는 바이트코드 기계. 실행 명령 수가 줄고 명령이 커진다.
  dispatch가 쌀수록 이득이 줄어든다.
- Cyber: 명령 단위는 `u16`이다. 레지스터 피연산자는 언제나 16비트 한 유닛이고(Dalvik처럼 폭별로 형식을 나누지 않는다),
  즉치와 주소만 2 ~ 4유닛이다. 정적 타입이라 피연산자 형이 명령에 박힌다(`add`, `fadd`, `fadd32`, `cmp_str`). opcode는
  0.5.13에 145개다. 0.5.10의 144개에 `global_addr`가 더해졌고, `src/bytecode.zig:1277`의 테스트가 이 수를 고정한다.
- 처음 설명: [04 3.1](04-bytecode-gen.md)

### multi-slot value
- 계보: JVM의 category 2 값(`long` · `double`이 지역 슬롯 둘)이 먼 선례다.
- 정의: 정적 타입 VM이 값 하나를 연속한 슬롯 여러 개로 나타내는 표현. 값의 크기를 컴파일 때 알기 때문에 쓸 수 있다.
- Cyber: `type_reg_size(t) = (size + 7) >> 3`이다(`src/bc_emit.zig:988`). `str`은 3슬롯, `?int`는 2슬롯이다. 전용
  명령으로 `mov_2` ~ `mov_4`, `mov_n`, `load_2w` ~ `load_4w`, `store_*w`가 있다.
- 처음 설명: [04 3.2](04-bytecode-gen.md)

### register allocation
- 계보: Chaitin의 graph coloring(SIGPLAN Symposium on Compiler Construction, 1982), Poletto · Sarkar의 linear scan(ACM
  TOPLAS 21(5), 1999).
- 정의: live range를 계산해 값을 물리 레지스터 · 슬롯에 배정하는 일.
- Cyber: 0.5.12부터 MIR 위의 linear scan이다(`mir_bc.assignRegs`, `src/mir_bc.zig:650`). 반환 값과 매개변수는 호출
  규약이 정한 자리에 둔다. 다른 지역 변수는 `storage_live` · `storage_dead` 위의 전진 dataflow(may-live)로 구간을 얻어,
  겹치지 않는 가장 낮은 레지스터를 받는다. 복사로 이어진 지역 변수는 register coalescing(`mir_coalesce.zig`, 간섭 판정은
  Chaitin식)으로 한 레지스터에 묶어 `mov`를 없앤다. SSA와 graph coloring은 없다. 0.5.11까지는 할당 알고리즘이 없었다.
  지역 변수는 선언 순서의 고정 슬롯이었고 임시 값은 `reg_end`를 꼭대기로 하는 스택이었으며, 그 대가가 `mov` 사슬이었다.
  sema 쪽의 지역 변수 256개 한계는 그대로다('Too many local variables. A function can have at most 256 locals, including
  hidden temporaries.', `sema_local.max_proc_locals`).
- 처음 설명: [04 3.3 · 4.3](04-bytecode-gen.md)

### register coalescing
- 계보: Chaitin 외, "Register allocation via coloring", Computer Languages 6, 1981(복사로 이어진 두 live range를
  간섭하지 않으면 합친다). 보수적 변형은 Briggs · Cooper · Torczon(TOPLAS 1994), George · Appel의 iterated register
  coalescing(TOPLAS 1996).
- 정의: 복사 `d = s`의 두 값이 동시에 서로 다른 값으로 필요하지 않으면 같은 레지스터에 두어 복사 명령을 없애는 최적화.
  핵심은 간섭(interference) 판정이다. Chaitin의 규칙은 "정의 지점에서 살아 있는 다른 값과 간섭하되, 그 정의가 그 값의
  복사이면 간섭하지 않는다"이다.
- Cyber: 0.5.12에 들어왔다(`src/mir_coalesce.zig`). MIR 위의 역방향 dataflow로 값 liveness를 얻어 Chaitin 규칙으로
  간섭을 판정하고, 복사를 프로그램 순서로 보며 간섭 없는 그룹을 합친다. 주소가 잡힌 지역 변수(`&x`)는 건드리지 않고,
  매개변수는 호출 규약의 레지스터를 지킨다. 스택 이동 보정을 깨지 않으려고, 스택 포인터 레이아웃(`ptr_table`)이 맞는
  경우에만 합친다. 복사로 보는 것은 `use`, 같은 크기의 `bitcast`, 필드 하나짜리 struct 감싸기(`wrapOf`)이고 `trunc`는
  아니다. 합쳐진 복사는 `bc_emit.push_mov`가 자기 자신으로의 이동을 건너뛰어 사라진다. 이 단계는 graph coloring 할당기의
  일부가 아니라 linear scan 앞의 독립 단계다.
- 처음 설명: [04](04-bytecode-gen.md)

### calling convention / frame overlap / register window
- 계보: ABI 일반 용어. frame overlap은 Lua 5.x의 `OP_CALL A B C`에서 왔고, Lua 5.0 논문은 이것을 "a kind of register
  window"라 부른다. 이 이름의 출처는 Berkeley RISC → SPARC의 하드웨어 register window다.
- 정의: 인자 · 반환값 · 프레임을 주고받는 규약. frame overlap은 호출자가 인자를 깔아 둔 영역을 피호출자 프레임의
  바닥으로 삼아 인자 복사를 없앤다.
- Cyber: Lua 구조에 "반환 슬롯도 겹친다"를 더했다. 피호출자의 `%0`이 호출자가 예약한 반환 임시 그 자체다. 프레임은
  `[ret 0..r-1][callinfo][ret_pc][ret_fp][callee][params][locals temps]`이다(`reserveFuncSlots`, `src/bc_emit.zig:687`).
  함수의 첫 명령 `chk_stk`가 fp를 반환 슬롯 앞으로 당긴다. 겹침은 스택이 연속 배열이어야 성립하는데, 연속 배열은 커질 때
  옮겨진다(contiguous stack 항목).
- 처음 설명: [04 3.4 · 4.5](04-bytecode-gen.md)

### inlining
- 계보: 컴파일러 일반 용어. 인라인 프레임 정보를 남기는 발상은 최적화 컴파일러의 deoptimization · 디버그 정보와 같다.
- 정의: 호출을 피호출자 본문으로 대체하는 최적화.
- Cyber: 트리 IR을 MIR로 내리는 단계에서, 호출 자리에 피호출자의 트리 IR 본문을 내린다(`mir_lower.lowerInline`,
  `src/mir_lower.zig:1588`. 0.5.11까지는 `bc_gen`의 `gen_inline_call`). 사라진 프레임은 `inline_sites` 표로 트레이스에서
  되살린다. 인라인은 fuel 소비량도 바꾼다. 정책은 `src/inline_policy.zig`에 모였고, 조건은 다음과 같다.
  - 사용자 함수이고 매개변수가 8개 이하다.
  - 본문이 IR 노드 40개 이하다(`#[inline]`이면 120).
  - 본문이 16노드를 넘으면 루프 안 · 핫 함수 안 · `#[inline]` · 자기 호출 지점에서만 인라인한다.
  - 중첩 깊이는 3, 누적은 160노드가 한도이고, 재귀는 한 단계만 펼친다.
  - 호출자 프레임이 160 레지스터에 닿으면 멈춘다(`inline_max_reg_end`).
  - 오류 경로(`cold_depth`)와 cancel pad 안의 호출은 인라인하지 않는다.
- 처음 설명: [04 3.5 · 4.11](04-bytecode-gen.md)

### superinstruction / superoperator
- 계보: Proebsting, "Optimizing an ANSI C Interpreter with Superoperators", POPL 1995(superoperator). superinstruction은
  Forth · Ertl 계열 문헌의 같은 개념. Ertl · Gregg, JILP 5, 2003.
- 정의: 자주 이어지는 명령을 하나로 합친 명령. 두 계열 모두 프로파일이나 식 트리 빈도에서 조합을 자동으로 고른다.
- Cyber: 손으로 고른 소수(`add_i16`, `add_mul_i16`, `and_64`)뿐이고 자동 선택은 없다. 실행 중에 명령을 특수화 변종으로
  덮어쓰는 PEP 659식 quickening도 없다. 타입이 정적이라 특수화할 동적 정보가 없다.
- 처음 설명: [04 3.5](04-bytecode-gen.md)

### zero-cost exception handling / landing pad / personality routine
- 계보: de Dinechin, "C++ Exception Handling for IA-64", USENIX WIESS 2000. Itanium C++ ABI의 exception handling
  절(unwind 표, personality routine, landing pad).
- 정의: 정상 경로에 명령을 넣지 않고, 컴파일러가 만든 표를 예외가 날 때만 읽는 방식. landing pad는 unwind 중 정리 코드가
  놓이는 진입점.
- Cyber: 같은 구조를 fiber 취소에 쓴다(아래 cancel pad). 예외 객체도 personality routine도 없고, 사용자 코드가 가로챌 수
  없다. panic은 이 표를 쓰지 않는다.
- 처음 설명: [04 3.6](04-bytecode-gen.md)

### cancel pad
- 계보: Cyber 고유(0.4.9 ~ 0.4.13, 구조적 동시성과 함께).
- 정의: fiber가 멈춘 지점(호출 · `suspend` · `await`)마다 컴파일러가 만들어 두는 정리 블록. 취소되면 VM이 그 지점의
  패드로 뛰어, 살아 있는 지역 변수의 소멸자를 돌리고 돌아간다.
- Cyber: sema `semaCancelPad`(`src/sema_call.zig:884`)가 IR 정리 블록을 만든다.
  `mir_lower.lowerCancel`(`src/mir_lower.zig:1779`)이 그것을 MIR의 pad 블록과 호출 terminator의 `Cancel`로 옮긴다.
  `mir_bc`는 pad를 본문 뒤의 곁 코드로 배치하고, 호출 지점 목록(`cancel_sites`)을 `cancel_table`(지점 pc → 패드 pc)에
  쓴다(`src/mir_bc.zig:637`). 상태가 같은 연속 지점은 패드를 공유한다. 패드가 덮지 않는 식 모양의 임시 값은 취소 때
  누수된다. 덮는 범위는 탐침으로 확인했을 뿐 완전성 증명은 없다. 0.5.13에서 열린 cancel 경로 누수는 10장 6절의 N-65 ·
  N-69 · N-71 · N-81이다.
- 처음 설명: [04 4.9](04-bytecode-gen.md), 의미는 [07 4.6](07-coroutines-concurrency.md)

### SSA / copy-and-patch JIT
- 계보: SSA는 컴파일러 일반 용어. copy-and-patch는 Xu · Kjolstad, "Copy-and-Patch Compilation", OOPSLA 2021.
- 정의: SSA는 각 변수를 한 번만 정의하는 IR 형태다. copy-and-patch는 미리 컴파일한 스텐실을 복사하고 빈자리를 채우는
  JIT다.
- Cyber: 둘 다 없다. upstream의 `src/jit/` 스텐실은 동작하지 않는 채로 물려받아 0.4.3에서 지웠다(`b4145397`). 바이트코드
  검증기도 없다(`cl_vm_validate`는 컴파일 검사 API다).
- 처음 설명: [04 3.3 · 3.7](04-bytecode-gen.md)

---

## 5. VM과 런타임

### threaded code (direct · indirect · token threading)
- 계보: J. R. Bell, "Threaded Code", CACM 16(6), 1973(PDP-11). R. B. K. Dewar의 indirect threaded code(CACM 18(6),
  1975). Forth 구현.
- 정의: 명령 목록의 각 handler가 다음 handler로 직접 뛰는 인터프리터 구조. token threading은 명령 스트림에 주소 대신 표
  색인을 둔다.
- Cyber: token threading이다. 각 handler 끝의 `NEXT()`가 `goto *jumpTable[*(u8*)pc]`로 다음 handler를
  찾는다(`src/vm.c:650`). 인터프리터는 `execBytecode`(`src/vm.c:460`)라는 큰 C 함수 하나이고, `pc` · `stack`을
  `register` 지역 변수로 둔다.
- 처음 설명: [05 3.1](05-vm-runtime.md)

### computed goto
- 계보: GCC labels-as-values 확장(`&&label`, `goto *p`). 분기 예측 논거는 Ertl & Gregg(JILP 5, 2003)다. ITTAGE 계열
  예측기에서는 차이가 줄었다는 후속 보고가 있다(Rohou · Swamy · Seznec, CGO 2015, 원문 재확인 못 함). CPython 3.14의
  tail-calling interpreter가 다른 길이다.
- 정의: label 주소 표로 간접 분기하는 C 확장. 고전적 논거는, handler마다 자기 간접 분기가 있어 `switch` 하나로 모이는
  dispatch보다 예측에 유리하다는 것이다.
- Cyber: 빌드는 항상 `-DCGOTO=1`이다. `-DCGOTO=0`(switch) 경로는 0.5.13에서도 컴파일되지 않는다.
  `zig cc -fsyntax-only -DCGOTO=0 -Isrc src/vm.c`가 `src/vm.c:679:9: error: expected ';' after goto statement`를
  낸다(실행 확인. 05장 D-4, 10장 S-1). `STATIC_ASSERT`가 `jumpTable` 크기만 검사하므로 enum과 `JENTRY`를 같은 위치에
  넣는 것이 규칙이다.
- 처음 설명: [05 3.1](05-vm-runtime.md)

### NaN-boxing
- 계보: D. Gudeman, "Representing Type Information in Dynamically Typed Languages"(University of Arizona TR 93-27, 1993)
  2.6.1절이 원형이다(32비트 single 워드). 64비트 double의 quiet NaN에 48비트 포인터를 싣는 오늘의 형태를 처음 구현한
  쪽은 확인하지 못함. LuaJIT, JavaScriptCore, SpiderMonkey, Wren이 쓴다.
- 정의: IEEE 754 NaN의 payload에 포인터 · 태그를 싣는 값 표현.
- Cyber: 0.3이 썼고 0.4 이후 버렸다. 0.5.10까지는 죽은 매크로와 주석이 남아 있었다(`vm.h`의 `TAGGED_VALUE_MASK` 등,
  `value.zig`의 "NaN tagging" 주석). 0.5.11에서 이것을 지웠다(`dfbb595d`, 05장 D-2). 0.5.13의 `src/value.zig:37` 주석은
  `Value`를 태그 없는 슬롯으로 설명한다.
- 처음 설명: [05 3.2 · 4.4](05-vm-runtime.md)

### unboxed value / tag-free slot
- 계보: Peyton Jones & Launchbury, "Unboxed Values as First Class Citizens in a Non-Strict Functional Language", FPCA 1991.
  값 표현 분류(tagged word, partitioned word 등)는 Gudeman 1993.
- 정의: 힙 박스 없이 기계 표현 그대로 다루는 값.
- Cyber: 0.4 이후 모든 값이 태그 없는 8바이트 슬롯이고, 타입의 크기에 따라 여러 개를 쓴다. 태그는 값이 아니라 명령과
  컴파일러의 표에 있다. 그래서 런타임은 슬롯이 포인터인지 값에서 알 수 없고, 스택 이동과 panic 정리는 `ptr_table` · 타입
  ID 같은 별도 표에 기댄다.
- 처음 설명: [05 2.1 · 3.2](05-vm-runtime.md)

### integer overflow (trap / wrap / checked)
- 계보: Dietz · Li · Regehr · Adve, "Understanding Integer Overflow in C/C++", ICSE 2012. Rust RFC 560(debug assertion이
  켜지면 panic, 꺼지면 two's complement wrap, `INT_MIN / -1`은 무조건 panic). Swift는 기본이 trap이고 `&+`가 따로 있다.
  Zig는 safety-checked illegal behavior이고 `+%` · `+|` · `@addWithOverflow`가 따로 있다.
- 정의: 정수 연산 결과가 범위를 넘을 때의 의미 선택.
- Cyber: 0.5.0부터의 규칙이다. 부호 있는 정수가 넘치면 빌드 모드와 무관하게 'Integer overflow.' panic이다(`add_ovf` ·
  `sub_ovf` · `mul_ovf` · `add_i16_ovf` · `neg_ovf` 명령). 탈출구는 연산자가 아니라 메서드(`wrapping_add`,
  `checked_add`)다. raw 정수 `r8` ~ `r64`(`byte`는 `r8`)는 wrap한다. 컴파일 타임 넘침은 컴파일
  오류다(`project_int_overflow.md`).
- 처음 설명: [05 3.3 · 4.6](05-vm-runtime.md)

### safepoint / polling (checkpoint)
- 계보: M. Feeley, "Polling Efficiently on Stock Hardware", FPCA 1993(balanced polling). JVM safepoint poll, BEAM의
  reduction, Wasmtime의 fuel과 epoch interruption.
- 정의: 런타임이 실행 단위를 안전하게 멈출 수 있는 검사 지점과 그 배치 방법.
- Cyber: 검사점은 역방향 `JUMP`(오프셋 <= 0), `CALL` 계열, `FIBER_RESUME`이다. 한 검사점에서 interrupt 플래그 읽기와
  fuel 감소를 한 조건식으로 합쳤다(`src/vm.c:395`). 드문 일은 `RETURN(code)`로 루프를 빠져나가 Zig가 처리한다.
- 처음 설명: [05 3.4 · 4.9](05-vm-runtime.md)

### fuel
- 계보: Wasmtime의 fuel(실행한 Wasm 명령 수의 결정적 계수). Erlang reduction이 비슷한 자리다.
- 정의: 실행량을 세어 한도에서 멈추는 계수.
- Cyber: `cl_vm_set_fuel`로 정한다. 단위는 명령 수가 아니라 통과한 검사점 수다. 검사점 사이의 명령 수와 무관하게 1씩
  줄고, 인라인 결정에 따라 같은 소스의 소비량이 달라진다. 소진되면 `CL_ERROR_INTERRUPT`로 panic과 같은 unwind를 하고,
  VM은 재사용할 수 있다.
- 처음 설명: [05 3.4 · 4.9](05-vm-runtime.md)

### contiguous (growable) stack / stack map
- 계보: Go 1.3(2014-06)이 segmented stack을 contiguous stack으로 바꾸고, 컴파일러가 남긴 stack map으로 스택 안 포인터를
  고쳤다. 1.4(2014-12)에서 초기 스택이 2048바이트가 됐다.
- 정의: 넘치면 더 큰 영역으로 복사하는 스택. "hot split" 문제를 없애는 대신 스택 안을 가리키는 포인터를 모두 고쳐야
  한다.
- Cyber: 스택을 1.5배로 키우고, 코드 생성기(`mir_bc` · `bc_emit`)가 호출 지점마다 남긴 포인터 레이아웃(`ptr_table` ·
  `ptr_layouts`)으로 스택 안 포인터를 고친다. 이 표에서 빠진 것이 있어 생긴 결함이 F-10 · F-156 ~ F-159였다(10장 결함
  계통 B). 상한은 기본 128 MiB이고(`cl_vm_set_stack_limit`), 넘으면 'Stack overflow. The stack limit is N bytes.'
  panic이다. fiber 스택도 64칸(512바이트)에서 같은 방식으로 자란다. Rust 네이티브는 스택을 옮기지 않으므로 이 문제가
  없다.
- 처음 설명: [05 3.5 · 4.7](05-vm-runtime.md), 호출 규약과의 관계는 [04 3.4 · 4.10](04-bytecode-gen.md)

### panic
- 계보: Go(`defer`를 돌리며 unwind, `recover`로 잡음), Rust(기본 unwind로 소멸자 실행, `panic=abort`).
- 정의: 복구 대상이 아닌 실행 중단.
- Cyber: eval 단위의 중단이고 잡을 수 없다. 복구 가능한 실패는 `!T`로 다룬다. 스택 프레임의 소멸자를 돌리지 않고 스레드
  힙을 통째로 sweep한다(`freeHeapPages`, `src/thread.zig:312`). 이때 `destroyObject(obj, fatal=true)`가 자식 소멸을
  건너뛰고 메모리만 돌려주므로 이중 해제가 없다. 사용자 `@deinit`은 돌지 않고 `cl_vm_add_cleanup` 콜백은 돈다. VM은 다음
  eval에 재사용된다. cancel pad로 소멸자를 돌리는 fiber 취소와는 비대칭이다.
- 처음 설명: [05 3.6 · 4.8](05-vm-runtime.md)

### interrupt / stack limit / memory limit (자원 한도)
- 계보: V8 `TerminateExecution`, Wasmtime `ResourceLimiter`, Lua `lua_Alloc`(08장 2절의 비교).
- 정의: 임베딩 호스트가 신뢰하지 않는 스크립트를 멈추는 수단.
- Cyber: 다음 세 수단이 있다. 위의 fuel까지 넷 모두 "핫 루프에서는 분기 하나, 드문 일은 루프를 빠져나가 Zig가 처리"라는
  원칙으로 들어가 있다.
  - `cl_vm_interrupt`: 다른 스레드에서 플래그를 세우면 다음 검사점에서 멈춘다. 호스트 함수 안에서 막힌 호출은
    `cl_thread_interrupted`로 협조한다.
  - `cl_vm_set_stack_limit`: 스택 크기의 상한이다(0.4.4, F-40).
  - `cl_vm_set_memory_limit`: 할당의 상한이다(0.4.5, F-41, `src/mem_account.zig`). 넘으면 'panic: OutOfMemory'다.
- 처음 설명: [05 4.9 · 4.10](05-vm-runtime.md), 호스트 쪽은 [08 4.7](08-embedding-builtins-tests.md)

---

## 6. ownership · borrow · 메모리

### linear logic / substructural type system
- 계보: Girard, "Linear Logic", TCS 50, 1987. Wadler, "Linear Types Can Change the World!", 1990. Walker, "Substructural
  Type Systems", ATTAPL, 2005.
- 정의: exchange, weakening, contraction 규칙을 하나씩 빼서 얻는 타입 체계다. linear는 값을 정확히 한 번, affine은
  많아야 한 번, relevant는 적어도 한 번 쓰게 한다.
- Cyber: affine만 있다(아래).
- 처음 설명: [06 3.1](06-memory-ownership.md)

### affine type
- 계보: 위 계보에서 weakening(버리기)은 허용하고 contraction(복제)은 금지한 체계다. Rust의 non-`Copy` 값이 여기에 든다.
- 정의: 값을 많아야 한 번 쓰게 하는 타입.
- Cyber: `NoCopy` 값이 affine이다. 쓰지 않고 블록을 벗어나면 `@deinit`이 돈다. 닫지 않은 파일을 컴파일 오류로 만드는
  것처럼 "정확히 한 번"을 강제하는 linear 제약은 없다. `NoCopy`는 멤버에서 그 멤버를 담은 타입으로 전파된다.
- 처음 설명: [06 3.1](06-memory-ownership.md), 문법은 [00 4.3](00-language-tour.md)

### uniqueness type
- 계보: Clean(Barendsen & Smetsers, MSCS 6(6), 1996).
- 정의: 참조가 유일하다는 것을 타입의 성질로 보장해 제자리 갱신을 허용하는 타입.
- Cyber: 타입 수준의 유일성은 없다. 버퍼 재사용은 런타임 유일성 검사(`@isUniqueRef`, RC 1)에 기댄다.
- 처음 설명: [06 3.1](06-memory-ownership.md)

### region-based memory management / region
- 계보: Tofte & Talpin(POPL 1994; Information and Computation 132(2), 1997; ML Kit). Cyclone(Grossman 외, PLDI 2002)은
  region을 C 포인터의 정적 안전 검사로 바꿨다. Cyclone이 포인터 타입에 적은 region 이름이 Rust lifetime의 직접 선례다.
- 정의: 원래는 GC를 대체하는 기법이다. 모든 값을 정적으로 추론한 스택형 region에 할당하고 region 단위로 해제한다. 뒤에는
  참조가 유효한 프로그램 구간의 정적 이름(lifetime)을 뜻하게 됐다.
- Cyber: region 이름을 타입에 두지 않는다. `&T`에는 lifetime 변수가 없다. lifetime은 sema 내부의
  관계(`parent_local`)로만 존재한다. borrow를 담은 지역 변수마다 그 owner인 지역 변수를 적어 둔 것이다.
- 처음 설명: [06 3.2](06-memory-ownership.md)

### ownership / ownership types
- 계보: Clarke · Potter · Noble, OOPSLA 1998의 ownership types는 객체 그래프에 owner 문맥을 붙여 별칭이 캡슐화를 넘지
  못하게 한다. Rust의 ownership.
- 정의: 값의 해제 책임을 지는 유일한 owner.
- Cyber: owner는 지역 변수다. move된 지역 변수는 sema에서 `.dead`가 되고, 블록 끝에서 소멸을 내지 않는다. 공유
  ownership은 `^T`(ARC)가 맡는다.
- 처음 설명: [06 3.2 · 4.1](06-memory-ownership.md)

### move semantics
- 계보: C++ N1377(Hinnant · Dimov · Abrahams, 2002 → C++11 rvalue reference)의 비파괴 move. Rust의 파괴적 move.
- 정의: 복사하는 대신 자원이나 ownership을 넘기는 전달. C++은 원래 객체를 "유효하지만 지정되지 않은 상태"로 남기고, 그
  소멸자는 여전히 돈다. Rust는 move한 변수를 초기화되지 않은 것으로 보고 사용을 컴파일 오류로 막는다.
- Cyber: Rust처럼 파괴적 move다. 명시적 `move x`와 `NoCopy` 값의 암시적 move(0.4.17)가 있다. 암시적 move는 "`NoCopy`
  값을 값으로 넘기는 첫 자리"로 정해진다. 이 자리는 분석이 아니라 sema의 전진 상태 추적으로 찾는다.
- 처음 설명: [06 3.3 · 4.2](06-memory-ownership.md)

### destructor / RAII
- 계보: C++(Stroustrup).
- 정의: 범위를 벗어날 때 자원을 해제하는 규약.
- Cyber: `@deinit` 메서드다. 소멸은 트리 IR에 박히고, MIR과 바이트코드 생성은 그것을 옮길 뿐이다. panic과
  `single_run`(CLI 한 번 실행)에서는 `@deinit`이 돌지 않으며, 이것은 계약으로 문서화돼 있다(F-29). 열린 파일 같은 호스트
  자원은 `cl_vm_add_cleanup`으로 panic 뒤에도 닫힌다(0.4.21).
- 처음 설명: [06 4.1](06-memory-ownership.md), panic과의 관계는 [05 4.8](05-vm-runtime.md)

### borrow
- 계보: Rust. Cyclone의 region에서 발전했다.
- 정의: ownership 없이 값을 가리키는 참조와 그 규칙.
- Cyber: `&T`(shared borrow)와 `&&T`(exclusive borrow) 두 종류가 있고, lifetime 파라미터는 없다. borrow는 지역 변수,
  인자, borrow container에 둘 수 있다. borrow container는 `borrow_only` 타입이며, borrow를 품은 struct, span `[&]T`,
  `?&T`, pinned closure가 여기에 든다. 힙 컨테이너(`[]&T`, `Array[&T]`, `Map`의 값)에는 borrow를 둘 수 없다. 반환은
  `scope` 매개변수에 묶인 borrow만 된다. 06장은 이것을 second-class와 일급 사이의 "1.5급"이라 부른다.
- 장 표기: borrow(옛 표기: 빌림).
- 처음 설명: [06 3.6 · 4.3](06-memory-ownership.md), 문법은 [00 4.4](00-language-tour.md)

### shared borrow `&T`
- 계보: Rust `&T`.
- 정의: 여럿이 함께 살 수 있는 borrow. Rust에서는 내부 가변성을 빼면 borrow 동안 값이 변하지 않는다.
- Cyber: 관리되지 않는 값(`int`, `float`, `bool`, 그것만 담은 struct)은 `&T`로도 제자리에 쓸 수 있다(규칙 8). 관리되는
  값(`str`, `[]T`, `Map`, 그것을 담은 struct)을 `&T`를 거쳐 교체하는 것은 금지된다. `&T`를 거쳐 `&&`를 만드는 것도
  금지된다(R6, `placeThroughShared`, `src/sema_borrow.zig:1249`). 교체의 오류 문구는 'Cannot replace a managed value
  through a shared borrow. Declare the borrow as `&&T`.'다. 관리되지 않는 값의 쓰기를 허용한 대가로 "borrow 동안
  불변"이라는 보장과 그에 기대는 `noalias`류 최적화를 잃는다. trait 메서드의 수신자는 언제나 shared borrow다.
- 장 표기: shared borrow(옛 표기: 공유 빌림).
- 처음 설명: [06 4.3](06-memory-ownership.md), [00 4.4](00-language-tour.md)

### exclusive borrow `&&T`
- 계보: Rust `&mut T`.
- 정의: 살아 있는 동안 같은 owner의 다른 borrow가 없는 borrow.
- Cyber: 크기를 바꾸는 연산(`append`, `clear`)의 수신자와 관리되는 값의 교체가 exclusive borrow를 요구한다. 다른
  borrow가 있으면 'This needs exclusive access to `a`, but another borrow of it is alive.' 오류가 난다. `&T`를 거쳐
  `&&`를 만들면 'Cannot borrow exclusively through a shared borrow. Declare the borrow as `&&T`.' 오류가 난다. 타입 정보
  비트 `ex_borrow`는 "exclusive borrow이거나 그것을 품음"을 뜻한다. 0.5.13부터 `for xs |&&x|:`가 원소를 exclusive
  borrow로 받아 제자리에서 고친다. parser가 이 꼴을 색인 반복으로 푼다(N-123). `x.* *= 10`이 원본을 바꾼다(실행 확인).
- 장 표기: exclusive borrow(옛 표기: 배타 빌림).
- 처음 설명: [06 4.3](06-memory-ownership.md), [00 4.4](00-language-tour.md)

### `[&const]T` (읽기 전용 span)
- 계보: Cyber fork 고유의 표기다(0.5.11, `docs/decisions/project_const_span.md`). 다른 언어에서 같은 자리에 있는 것은
  Zig `[]const u8`, Rust `&[u8]`(대 `&mut [u8]`), C++20 `std::span<const T>`, Nim `openArray[T]`(대
  `var openArray[T]`)다.
- 정의: 원소를 읽을 수만 있는 borrow span. Cyber의 shared borrow는 해제를 막는 borrow일 뿐 읽기 전용이 아니다(shared
  borrow 항목). 그래서 불변인 owner의 내용을 빌려줄 때는 별도 표시가 필요하다.
- Cyber: 내부 이름은 `ConstSpan[T]`(`src/builtins/core.cy:2172`)다. `str.span()`이 `[&const]byte`를 돌려준다(실행 확인:
  `type.name`이 `[&const]byte`). 계기는 문자열 리터럴을 바꿀 수 있던 구멍이다(10장 N-3). `fn w(d [&]byte): d[0] = 'J'`에
  `s.span()`을 넘기면 리터럴이 바뀌었다. 지금은 'Expected argument `[&]byte`, found `[&const]byte`, ...' 컴파일
  오류다(실행 확인). `@index_addr`가 없어서 원소 쓰기가 타입에서 막힌다. `[&const]T` 매개변수에는 `[]T`, `Array[T]`,
  `[N]T`, `[&]T`를 암묵으로 빌려준다. 단일 값의 읽기 전용 borrow인 `&const T`는 미뤘다(`project_borrow_mutability.md`).
- 처음 설명: [06](06-memory-ownership.md), [00](00-language-tour.md)

### borrow checker
- 계보: Rust 1.0(2015)의 lexical lifetime → NLL(2018) → Polonius(실험).
- 정의: borrow 규칙을 정적으로 검사하는 장치. 원칙은 aliasing XOR mutability다.
- Cyber: `src/sema_borrow.zig`(2,141줄)를 중심으로 sema의 전진 통과 안에서 돈다. 지역 변수 단위의 공유 · 배타
  계수(`active_ex_borrows` 등)와 블록 깊이로 검사한다. 그 위에 쓰는 자리 검사(규칙 7 ~ 10)와 R1 ~ R6(0.4.16,
  `project_borrow_model.md`)이 있다. region 제약 풀이, CFG, 고정점은 없다. 그래서 borrow를 만드는 표면 문법마다 owner
  전파 규칙을 따로 써야 하고, 그 규칙을 빠뜨린 것이 10장의 결함 계통 A다.
- 장 표기: Cyber의 것도 Rust의 것도 borrow checker로 쓰고, 검사 행위는 borrow checking으로 쓴다(옛 표기: 빌림 검사).
  Cyber의 borrow checker는 독립 pass가 아니라 sema 안의 검사다.
- 처음 설명: [06 3.4 · 4.3](06-memory-ownership.md)

### aliasing XOR mutability
- 계보: Rust 커뮤니티의 표현.
- 정의: 공유 참조 여럿 또는 배타 참조 하나만 허용하는 규칙.
- Cyber: 관리되는 값의 교체에 대해서만 지킨다("관리형 값의 교체 = 배타 접근"). 관리되지 않는 값은 shared borrow로도
  제자리에 쓸 수 있다.
- 처음 설명: [06 3.4](06-memory-ownership.md)

### NLL (non-lexical lifetimes)
- 계보: Rust RFC 2094(Matsakis 외, 2017). 2018 edition은 Rust 1.31, 2015 edition은 1.36에서 켜졌다.
- 정의: lifetime을 렉시컬 블록이 아니라 MIR control-flow graph 위 점들의 집합으로 보는 방식. 각 점의 liveness로 region
  제약을 만들어 푼다.
- Cyber: 이름만 같고 메커니즘이 다르다. sema 단계에서, 같은 블록의 뒤 문장들 가운데 소스 텍스트에 이름이 단어로 나오는
  마지막 문장을 찾아 거기서 borrow를 끊는다(`lastNamingStmt`, `src/sema_stmt.zig:169`; `countNames`; 종료 처리
  `endBorrowsAfter`). 0.5.10까지는 주석과 문자열 속 이름도 borrow를 늘렸다(10장 S-5). 0.5.11부터는 주석과 문자열의
  리터럴 부분을 지운 텍스트(`sema_borrow.codeText`)에서 다시 확인하므로 늘리지 않는다(실행 확인). 여전히 텍스트로
  판정하므로 분기별 liveness는 표현하지 못한다. 소멸자가 있는 borrow 지역 변수는 이 종료에서 뺀다. drop check의 관찰을
  따른 것이다.
- 처음 설명: [03 3.1](03-sema-and-ir.md), 자세히는 [06 3.4 · 4.4](06-memory-ownership.md)

### liveness
- 계보: dataflow 분석(Kildall, "A Unified Approach to Global Program Optimization", POPL 1973) 위의 역방향 분석.
- 정의: 어떤 점 이후에 값이 다시 읽히는가.
- Cyber: 검사 쪽(sema의 borrow · move 판정, generator 저장 범위)에는 liveness 분석이 없다. 트리 IR 위의 역방향
  liveness는 결정 문서가 기각했다(`project_last_use.md` 결정 A). 코드 생성 쪽에는 0.5.12부터 있고, MIR 위에서 두 가지가
  돈다. 하나는 레지스터 구간을 정하는 `storage_live` · `storage_dead`의 전진 may-live(`mir_bc`)다. 다른 하나는
  coalescing의 간섭을 보는 역방향 값 liveness(`mir_coalesce`)다. 두 분석은 레지스터를 아끼는 데만 쓰이고, 프로그램을
  받아들일지에는 영향이 없다.
- 처음 설명: [06 3.4](06-memory-ownership.md)

### Polonius
- 계보: Matsakis, "An alias-based formulation of the borrow checker"(블로그, 2018). Datalog 규칙으로 쓴 origin/loan
  모델이다.
- 정의: "region은 점의 집합"을 "origin은 loan의 집합"으로 바꾼 다음 세대 borrow checker. NLL이 거절하는 조건부 반환(RFC
  2094의 problem case #3)을 받아들이려는 것이다. nightly 실험 단계다(현재 상태는 재확인하지 못했다).
- Cyber: 대응 없음.
- 처음 설명: [06 3.4](06-memory-ownership.md)

### RustBelt / Stacked Borrows / Tree Borrows / Oxide
- 계보: RustBelt(Jung 외, POPL 2018, Iris 위의 λRust), Stacked Borrows(Jung 외, POPL 2020), Tree Borrows(Villani 외,
  PLDI 2025), Oxide(Weiss 외, arXiv:1903.00982, 2019 ~ 2021).
- 정의: Rust의 형식화. RustBelt는 타입 체계의 의미론적 건전성을 다루며, `unsafe`를 쓰는 표준 타입 일부도 포함한다.
  Stacked/Tree Borrows는 `unsafe` 코드가 지켜야 할 operational aliasing 모델이다. Oxide는 source 수준 Rust의 형식
  모델이다.
- Cyber: 어느 층의 형식화도 없다. "지역 계수 + 블록 깊이 + `scope` + 힙 컨테이너 금지 + 규칙 7 ~ 10 + R6"을 이런 모델에
  대응시키는 일이 06장 8.3의 첫 연구 과제다.
- 처음 설명: [06 3.4](06-memory-ownership.md)

### two-phase borrow
- 계보: Rust RFC 2025 "nested method calls"(2017), NLL과 함께 도입.
- 정의: `v.push(v.len())`에서 `&mut v`를 예약만 해 두고, 인자를 평가한 뒤 활성화하는 규칙.
- Cyber: 같은 자리를 "인자 충돌 규칙"(규칙 4)이 맡는다. 한 호출의 인자 안에서 exclusive borrow 인자의 owner가 다른
  인자의 owner와 같으면 오류다. 관리형도 borrow도 포인터도 아닌 값 인자는 빼고 센다. 그래서 `a.append(a.len())`은 된다.
- 장 표기: 원어(Rust 장치).
- 처음 설명: [06 3.4 · 4.3](06-memory-ownership.md), 실험 [06 6.3](06-memory-ownership.md)

### drop flag / dynamic drop
- 계보: Rust RFC 320 "Non-zeroing dynamic drops"(2014). 값 안의 drop 표지와 0-채움을 걷어 내고, 필요할 때만 함수
  프레임에 boolean flag를 둔다.
- 정의: 조건부 move 뒤에 소멸할지를 런타임에 기록하는 flag.
- Cyber: 없다. 아래의 static drop을 쓴다.
- 처음 설명: [00 4.3](00-language-tour.md), [06 3.5](06-memory-ownership.md)

### static drop semantics
- 계보: Rust RFC 210 "Static drop semantics". 앞당겨 넣는 소멸의 위치가 직관적이지 않다는 이유로 철회됐다(PR #210,
  2014-09-24, 'withdrawing in favor of #320').
- 정의: 분기가 합류하는 곳에서 컴파일러가 소멸을 앞당겨 넣어 런타임 flag를 없애는 방식.
- Cyber: Rust가 버린 이 방식을 골랐다. move하지 않은 분기의 끝에 소멸을 넣고, 합류에 닿는 분기가 하나라도 변수가 죽은 채
  끝나면 합류 뒤에는 그 변수를 죽은 것으로 본다. 그 대가로 소멸 시점이 분기 끝으로 당겨지고, 합류 뒤에는 그 변수를 쓸 수
  없다. move한 분기가 끝나기 전에 변수를 다시 채우면 합류 뒤에도 쓸 수 있다.
- 처음 설명: [06 3.5 · 4.2](06-memory-ownership.md)

### drop check
- 계보: Rust RFC 769 "Sound generic drop", 뒤에 RFC 1238.
- 정의: 소멸자가 borrow를 읽을 수 있으므로 borrow가 소멸자보다 오래 살아야 한다는 규칙.
- Cyber: 소멸자가 있는 borrow 지역 변수를 non-lexical 종료에서 빼는 규칙으로 들어왔다.
- 처음 설명: [06 3.5](06-memory-ownership.md)

### place expression / lvalue
- 계보: C의 lvalue(Strachey의 L-value), Rust의 place expression.
- 정의: 메모리 위치를 가리키는 식.
- Cyber: 0.5.8부터 `m[k]`가 바꾸는 자리(메서드 수신자, 필드 대입, 복합 대입)에 오면 place expression이 된다. 자리는
  `Map`의 `@index_addr(key) -> scope &V`로 얻는다(`project_map_place.md`). 그 전에는 `m[k].append(x)`가 복사본을 바꾸고
  버렸다(F-259). 읽기인 `v := m[k]`는 여전히 복사다.
- 처음 설명: [06 4.7](06-memory-ownership.md)

### second-class value / reference
- 계보: Osvald · Essertel · Wu · González-Alayón · Rompf, "Gentrification Gone Too Far? Affordable 2nd-Class Values for
  Fun and (Co-)Effect", OOPSLA 2016. 실무 선례: Pascal `var`, Ada `in out`, C# `ref`(ref return 전), Swift `inout`.
- 정의: 저장하거나 반환할 수 없는 값 · 참조. 그래서 escape하지 않으며, lifetime 추론 없이도 안전하다.
- Cyber: borrow는 second-class보다 넓은 "1.5급"이다(borrow 항목). 가장 가까운 것은 D의 `return scope`다.
- 처음 설명: [06 3.6](06-memory-ownership.md)

### `scope` 수식어 (scope parameter)
- 계보: Cyber 고유(0.4.16 borrow 모델). 비교 대상은 D의 `scope` · `return scope`(DIP1000), C# 11의 `scoped`, Swift
  SE-0446의 nonescapable type(Swift 6.2)이다. SE-0446은 lifetime dependency 표기를 후속 제안으로 남겼다.
- 정의: 반환 타입과 매개변수 하나에 붙여 "반환된 borrow는 그 인자와 같은 owner를 갖는다"를 나타내는 표기. Rust로 옮기면
  `'a`가 하나뿐인 시그니처만 적을 수 있는 셈이다.
- Cyber: borrow를 반환하는데 `scope`가 없으면 'Returning a borrow requires a `scope` modifier.' 오류가
  난다(`src/sema_resolve.zig:1512`). "구조체에 borrow를 넣는" 경우는 매개변수 저장 규칙(0.4.23,
  `ArgBorrows.lendScopeArg`)이 메운다. 두 인자 중 하나를 돌려주는 함수와 lifetime이 둘 이상인 구조체는 표현할 수 없다.
  lambda와 함수 타입은 borrow를 돌려줄 수 없다(0.5.6). structured concurrency의 `scope |s|:` 블록도 같은 낱말 `scope`를
  쓰지만 별개 기능이다.
- 처음 설명: [06 4.5](06-memory-ownership.md)

### law of exclusivity / runtime exclusivity (런타임 exclusivity)
- 계보: Swift SE-0176 "Enforce Exclusive Access to Memory"(J. McCall), Ownership Manifesto(McCall, 2017). Swift 4.0에서
  구현됐다. Swift 4는 런타임 검사를 Debug 빌드에서만 했고, Swift 5(2019)가 Release 빌드에서도 기본으로 켰다. Rust
  `RefCell<T>`는 같은 일을 타입 수준에서 한다.
- 정의: 수정 접근은 같은 메모리의 다른 접근과 겹칠 수 없다는 규칙. Swift는 지역 변수와 값 타입은 정적으로 검사하고, 전역
  변수, class 속성, escaping closure 캡처는 런타임 표로 검사한다.
- Cyber: 0.5.8에 들어왔다. 지역 계수가 닿지 않는 별칭(전역 변수, `^T` 뒤의 자리)만 스레드별 런타임 표로 검사한다. 소스는
  `src/sema_alias.zig:278`의 `markCallArgs`와 `:1131`의 `markLoop`이고, 표는 `builtins/core.zig`의 `borrow_push`다.
  0.5.8 도입 때 잰 비용은 약 9%다. 0.5.8은 기록 구간을 호출 인자와 `for` 동안으로 좁혔다. 지역 변수에 담은 borrow는 선언
  문장 동안만 적혔으므로, `^T` 두 핸들로 그 버퍼를 바꾸면 use-after-free가 남았다(10장 O-3 = N-1). 0.5.11은 표시를 그
  지역 변수의 마지막 사용까지 두도록 넓혔다(`project_alias_exclusivity.md` "지역에 담은 빌림"). 0.5.11 ~ 0.5.13에는
  `scope` 결과, 값 인자에 감싼 borrow, 루프 캡처, 버퍼를 나눠 가진 slice의 원소까지 덮었다(같은 문서의 뒤 절들). 겹치면
  panic이다. 지역 변수가 빌린 경우의 문구는 'Cannot change `b.*` while a local borrows `a.*[0]`, which shares its
  memory, because the borrow would point to freed memory. Change it after the last use of that local.'다(O-3 꼴, 실행
  확인). 호출이나 반복이 빌린 경우는 'Cannot change `h.xs` while a call or a loop up the stack borrows `h.xs[0]`, which
  shares its memory, because ...'다. 남은 구멍은 결정 문서 끝 절 '남은 것'과 06장 8절에 있다.
- 처음 설명: [06 3.7 · 4.9](06-memory-ownership.md)

### escape analysis
- 계보: Park & Goldberg(1992), Choi 외(1999). Go는 IR 위의 middle end에서 힙 배치를 정한다.
- 정의: 값이 생성 범위를 벗어나는지 판정하는 분석.
- Cyber: 없다. borrow가 escape하지 않는다는 것은 분석이 아니라 저장 위치 규칙(힙 컨테이너 금지, `scope` 반환만)으로
  보장한다.
- 처음 설명: 정의하는 장은 없고 비교로만 나온다([00 2](00-language-tour.md)의 표, [03 2](03-sema-and-ir.md)의 Go
  컴파일러 단계)

### reference counting / ARC
- 계보: Collins, "A Method for Overlapping and Erasure of Lists", CACM 3(12), 1960. Objective-C ARC(Apple/clang, 2011),
  Swift.
- 정의: reference counting은 참조 수로 해제 시점을 정하는 방식이고, ARC는 컴파일러가 RC 연산을 넣는 방식이다.
- Cyber: `^T`(힙 박스 공유 참조)에만 쓴다. retain과 release는 sema가 IR에 넣는다. 객체 헤더에 타입 id와 `rc`가 있다.
  weak 참조는 없다.
- 처음 설명: [06 3.8 · 4.10](06-memory-ownership.md)

### cycle collection / trial deletion
- 계보: Lins의 lazy mark-scan(1992), Bacon & Rajan, "Concurrent Cycle Collection in Reference Counted Systems", ECOOP 2001.
  CPython · PHP. Nim ORC는 `{.acyclic.}` pragma를 둔다.
- 정의: RC가 놓치는 순환을 찾아 수거하는 방법.
- Cyber: 수거하지 않는다. 0.5.9부터 프로그램(스레드) 끝에 남은 객체를 세어 'Reference cycle: ...' panic을
  낸다(`checkCycles` `src/vm.zig:709`). root는 탐색하지 않는다. 문구는 'Reference cycle: 1 heap object is still alive
  after the program ended: `Node` x1. ...'이다(실행 확인). `persist_main`(REPL, 에이전트 세션)과 `single_run`에서는
  검사하지 않는다. 처방은 back reference를 인덱스로 쓰는 것이다.
- 처음 설명: [06 3.8 · 4.10](06-memory-ownership.md)

### last-use analysis
- 계보: Nim 2의 `lastReadOf`는 제어 흐름 분석으로 마지막 읽기를 찾아 `=sink` + `=wasMoved`로 바꾼다. 뒤에 읽기가 있으면
  copy로 떨어진다. Lean 4 · Koka(아래 Perceus).
- 정의: 값의 마지막 사용을 찾아 move나 재사용을 넣는 분석.
- Cyber: 그런 분석은 없다. 같은 목적을 세 가지 근사로 얻는다. 암시적 move는 전진 상태 추적으로, non-lexical borrow
  종료는 문장 텍스트에서 이름이 마지막으로 나오는 곳으로, 버퍼 재사용은 텍스트 조사와 런타임 유일성 검사로 정한다.
  "Cyber의 last-use는 liveness dataflow가 아니다"(11장 3.3).
- 처음 설명: [06 3.8](06-memory-ownership.md), 비교는 [11 3.2 · 4.2](11-design-principles-review.md)

### Perceus / precise RC / reuse analysis / FBIP
- 계보: Lean 4의 "Counting Immutable Beans"(Ullrich & de Moura, IFL 2019)가 먼저 reset/reuse와 ownership 기반 RC,
  borrowed parameter 추론을 보였다. Koka의 Perceus(Reinking · Xie · de Moura · Leijen, PLDI 2021)는 스스로 그것에
  "closely based"라 적는다. Perceus가 보탠 것은 precise RC(garbage free), drop · reuse specialization, linear resource
  calculus λ1 위의 증명이다.
- 정의: reuse analysis는 RC가 1인 셀의 메모리를, 같은 분기에서 같은 크기의 생성자를 할당할 때 재사용하는 최적화다. 이
  재사용이 보장된다는 데서 FBIP(functional but in-place)라는 프로그래밍 방식의 이름이 나왔다.
- Cyber: `Slice`의 `appended`, `inserted`, `removed`, `+`에서 `xs = xs.appended(v)` 꼴이면 버퍼를 재사용한다(0.4.17).
  수신자 이름이 지금 문장의 텍스트에 한 번만 나오고 블록의 뒤 문장이 그 이름을 말하지 않으면 재사용 경로를 고른다. 그런
  다음 런타임에 `@isUniqueRef`로 유일성을 확인한다. Perceus의 reuse를 텍스트 조사로 근사한 것이다.
- 처음 설명: [06 3.8 · 4.8](06-memory-ownership.md), [11 3.2](11-design-principles-review.md)

### closure / capture / funarg problem
- 계보: Landin, "The Mechanical Evaluation of Expressions", Computer Journal 6(4), 1964. funarg 문제는 Moses, "The
  Function of FUNCTION in LISP", 1970.
- 정의: closure는 함수와 그 환경의 묶음이고, capture는 환경을 잡는 방식이다. Python, Go, Swift, Nim은 참조로 캡처한다.
  Rust는 필요한 만큼 borrow하거나 `move`한다. C++은 `[=]`/`[&]`로 선택하게 한다. Java는 effectively final 값을 복사한다.
- Cyber: 0.5.0부터 기본은 람다 식이 평가되는 순간의 값 복사다(`project_closure_copy_capture.md`). 반복 안의 람다는
  반복마다 자기 값을 갖는다. 람다 안에서, 복사한 지역 변수에 대입하면 오류다. `^T` 캡처(힙 closure `Func[F]`)와 `&T`
  캡처(pinned closure `OpaqueFunc[F]`)도 있으며, pinned closure는 밖으로 나가지 못한다. `NoCopy` 지역 변수를 캡처하려면
  표기가 필요하다(O-8). 0.5.13은 클로저가 `fn(...)`이나 `Func` 자리에 맞지 않을 때, 캡처한 지역 변수의 이름과 쓸 타입을
  오류에 붙인다(`sema_hint.funcValueHint`).
- 처음 설명: [06 3.9 · 4.6](06-memory-ownership.md)

### value semantics / mutable value semantics
- 계보: C++ · Swift 전통. mutable value semantics는 Racordon · Shabalin · Zheng · Abrahams · Saeta, "Implementation
  Strategies for Mutable Value Semantics", JOT 21(2), 2022(Hylo).
- 정의: 대입과 전달이 독립된 값을 만든다는 의미론. Hylo는 참조를 일급으로 두지 않고, subscript projection으로 내부를
  borrow로 내준다.
- Cyber: struct는 필드별로 복사한다. `[]T`는 버퍼를 공유하고 길이는 따로 갖는다(Go slice와 같은 모양). 사용자가 기본으로
  만나는 것은 값이고, `NoCopy`, `&&`, `move`는 성능을 다듬을 때 꺼내는 도구다(`project_direction.md` "정체성").
- 처음 설명: [00 2 · 3](00-language-tour.md), [06 3.6](06-memory-ownership.md)

### generational references
- 계보: Vale(Ovadia, Vale 블로그 2021, 2023 개정).
- 정의: 할당마다 세대 번호를 두고 역참조 때 비교하는 런타임 검사.
- Cyber: 대응 없음(06장 비교 대상).
- 처음 설명: [06 3.8](06-memory-ownership.md)

---

## 7. 코루틴과 동시성

### coroutine
- 계보: Conway, "Design of a Separable Transition-Diagram Compiler", CACM 6(7), 1963(COBOL 컴파일러의 단계를 번갈아
  넘겨주는 모듈). 분류는 de Moura & Ierusalimschy, "Revisiting Coroutines", ACM TOPLAS 31(2), 2009:
  symmetric/asymmetric, first-class 여부, stackful 여부.
- 정의: 중단하고 재개할 수 있도록 서브루틴을 일반화한 것. symmetric과 asymmetric은 표현력이 같다. first-class이면서
  stackful인 것(full asymmetric coroutine)은 one-shot (delimited) continuation과 표현력이 같다.
- Cyber: fiber는 first-class · asymmetric · stackful이고, generator는 stackless asymmetric이다.
- 처음 설명: [07 3.1](07-coroutines-concurrency.md)

### stackful / stackless coroutine
- 계보: de Moura & Ierusalimschy 2009의 분류.
- 정의: stackful은 자기 스택을 갖고 호출 깊이 어디서든 멈출 수 있다. stackless는 프레임 하나만 저장해 그 함수 본문에서만
  멈출 수 있다. stackless는 중첩 호출 안에서 멈추지 못하므로 generator 이상의 제어 구조를 직접 표현하지 못한다.
- Cyber: 둘 다 두고 역할을 나눴다. 값을 내는 쪽은 stackless generator이고, 기다리는 쪽은 stackful
  fiber다(`docs/specs/2026-11-03-generator-and-fiber-coexistence.md`).
- 처음 설명: [07 3.1](07-coroutines-concurrency.md)

### generator
- 계보: CLU iterator(Liskov 외, "Abstraction Mechanisms in CLU", CACM 20(8), 1977), Icon, Python PEP 255(2001). C# 2.0
  iterator(2005)가 컴파일러의 상태 기계 변환을 산업화했고, Rust `async fn`과 Kotlin `suspend fun`도 그 계열이다.
- 정의: 값을 하나씩 내는 재개 가능한 함수.
- Cyber: `generator fn f(..) -> T:`로 선언하고, 호출하면 `^Generator[fn(..) -> T]`를 얻는다. 값은 `yield`로 내고, 반복은
  `for g |v|:` 또는 `next()`로 한다. 지역 변수를 필드로 올리는 변환은 하지 않는다. 바이트코드 프레임 전체를 바이트
  덩어리로 힙에 저장했다가 되붓는다(`RET_GEN` `src/vm.c:1460`, `GEN_NEXT` `:1500`, `RET_Y` `:1478`). 그래서 비용은
  `yield`마다 프레임 크기에 비례하는 복사다. 또 프레임 안의 주소가 `yield`마다 바뀌므로, borrow 매개변수가
  금지되고(F-14) borrow가 `yield`를 넘지 못한다(`checkNoBorrowAcrossYield`). 위임은 `for inner() |v|: yield v`
  이디엄으로 쓰며, `yield from`은 없다.
- 처음 설명: [07 3.2 · 4.2](07-coroutines-concurrency.md)

### fiber
- 계보: Win32 fiber API와 Ruby 1.9 `Fiber`에서 굳은 이름이다. 사용자 코드가 명시적으로 전환하는 stackful coroutine을
  가리킨다.
- 정의: 사용자 수준에서 협력 전환하는 stackful 실행 단위.
- Cyber: 0.4.7에 들어왔다. `fiber f(args)`나 `fiber:` 블록으로 만들고, 결과는 `Fiber`(`NoCopy`)다. 64칸(512바이트)에서
  시작해 자라는 자기 스택을 갖는다. VM 명령 세 개(`FIBER_RESUME` `src/vm.c:1568`, `SUSPEND` `:1609`, `FIBER_END`
  `:1626`)로 전환하며 C 스택이 끼지 않는다. 선점이 없고 같은 스레드에서 번갈아 돌 뿐이라 fiber끼리 data race가 없다.
  호스트 호출 너머에서는 멈출 수 없고 'Cannot suspend across a host call.' panic이 난다. 0.3의 fiber(`coinit` ·
  `coresume` · `coyield`, `src/fiber.zig`)는 다른 구현이고, 0.4.3에 죽은 코드로 지워졌다.
- 처음 설명: [07 3.1 · 4.3](07-coroutines-concurrency.md)

### green thread / M:N scheduling
- 계보: green thread는 초기 JVM의 사용자 수준 스레드 구현 이름이다(Sun의 Green 프로젝트). Go goroutine은 M:N이다. 함수
  진입부의 스택 검사 지점에서 전환하고, 1.14부터는 신호 기반 비동기 선점으로 전환한다.
- 정의: green thread는 전환을 사용자 코드가 아니라 런타임 스케줄러가 정하는 스레드다. M:N scheduling은 실행 단위 M개를
  OS 스레드 N개에 다중화하는 스케줄링이다.
- Cyber: 둘 다 아니다. fiber는 한 OS 스레드 안의 협력 코루틴이다. 스케줄러는 런타임의 전역 큐가 아니라 스크립트의
  `resume` 루프나 `Scope.run`과 대기 표다. 병렬성은 격리된 스레드(`spawn`, 0.5.13의 `s.spawn`)에서만 나온다.
- 처음 설명: [07 3.1 · 3.9](07-coroutines-concurrency.md)

### continuation / one-shot continuation
- 계보: Strachey & Wadsworth(1974)의 "나머지 계산"의 표현. one-shot은 Bruggeman · Waddell · Dybvig, "Representing
  Control in the Presence of One-Shot Continuations", PLDI 1996.
- 정의: continuation은 나머지 계산을 값으로 잡은 것이다. one-shot continuation은 한 번만 재개할 수 있는 것이며, 스택
  세그먼트를 복사하지 않고 구현할 수 있다.
- Cyber: 일급 continuation은 없다. stackful fiber가 사실상 one-shot continuation의 구체적인 구현이고, 호스트
  대기(`CL_AWAIT`)도 이 계보로 설명된다.
- 처음 설명: [07 3.1](07-coroutines-concurrency.md)

### future / promise
- 계보: future는 Baker & Hewitt, "The Incremental Garbage Collection of Processes"(1977), promise는 Friedman &
  Wise(1976). Halstead의 Multilisp(ACM TOPLAS 7(4), 1985), Liskov & Shrira(PLDI 1988, 비동기 RPC의 결과 값).
- 정의: 아직 끝나지 않은 계산 결과의 자리표시자.
- Cyber: `Future[T]`에는 `then` continuation 체인이 없다. 대기하는 쪽이 `await`에서 멈추고, 완료하는 쪽(spawn 스레드,
  `FutureResolver`, 호스트 `cl_future_complete`, timer)이 대기 표를 통해 깨운다. fiber, spawn 스레드, 호스트를 잇는 단일
  대기 인터페이스다.
- 처음 설명: [07 3.4 · 4.4](07-coroutines-concurrency.md)

### async/await / function coloring
- 계보: F# asynchronous workflows(Syme · Petricek · Lomov, PADL 2011; 언어 기능은 2007 F# 1.9, monadic desugaring), C#
  5(2012, `MoveNext` 상태 기계), JS(ES2017), Rust(1.39, 2019), Swift 5.5(2021). function coloring은 Nystrom, "What Color
  is Your Function?"(블로그, 2015).
- 정의: async/await는 중단점을 표시하는 문법이다. function coloring은 그 표시가 전염되는 문제다. stackless라서 "어디서
  멈출 수 있는가"를 타입에 적어야 하고, 그 표시가 호출자에게 전염되어 라이브러리가 두 벌로 갈라진다.
- Cyber: `await`는 colorless다(아래).
- 처음 설명: [07 3.3](07-coroutines-concurrency.md)

### colorless `await`
- 계보: stackful 쪽 계보다(Lua coroutine 5.0, Go, Ruby 1.9 Fiber, Java virtual thread JEP 444 · JDK 21). Zig는 한때
  컴파일러 변환이면서 색 없는 async를 시도했다. 이 async는 0.11.0에서 "복원될 때까지" 빠졌고, 0.16.0에서 `std.Io`
  인터페이스라는 라이브러리 설계로 돌아왔다.
- 정의: 함수 시그니처에 async 표시가 없어서 어떤 함수에서도 대기할 수 있는 성질.
- Cyber: `Future.await()`는 루트 문맥과 spawn 스레드에서는 스레드를 막고, fiber 안에서는 그 fiber만 멈춘다. 같은 함수가
  두 문맥에서 다르게 기다린다. 0.5.10부터 fiber 안의 `time.sleep`도 `time.after(d).await()`로 바뀌어 스레드를 막지
  않는다. generator에는 이 성질이 없다. `yield`는 generator 본문에서만 쓸 수 있기 때문이다.
- 처음 설명: [07 3.3 · 4.4](07-coroutines-concurrency.md), [00 4.14](00-language-tour.md)

### structured concurrency
- 계보: 원형은 Dijkstra의 `parbegin`/`parend`(1965), Cilk의 fully strict `spawn`/`sync`(PPoPP 1995). 이름과 현대적
  정식화는 Sústrik, "Structured Concurrency"(250bpm.com, 2016-02-07, libdill)와 Smith, "Notes on structured concurrency,
  or: Go statement considered harmful"(2018-04-25, Trio). 이후 Kotlin `coroutineScope`(2018), Swift SE-0304(Swift 5.5,
  `withTaskGroup`), Python `asyncio.TaskGroup`(3.11), Java `StructuredTaskScope`(JEP 428 → JEP 505, JDK 25에서도
  preview), Rust `std::thread::scope`(RFC 3151, 1.63).
- 정의: 동시 실행 단위의 lifetime을, 그것을 시작한 어휘 범위 안에 중첩시키는 원칙.
- Cyber: 0.4.9의 `scope |s|:` 블록이다. 합류는 정상 끝, 조기 출구, 오류 전파, `Scope.@deinit` 경로에서 일어난다. `s`를
  move할 수 없으므로 소멸자를 건너뛰는 길도 막힌다. 그래서 `scope` 안의 fiber가 `^T` 없이 바깥 지역 변수를 빌릴 수 있다.
  `scope` 블록의 `return`은 fiber 합류를 기다린다. 이것은 숨은 대기라서 LSP가 inlay hint로 표시한다. panic은 합류 없이
  sweep한다(07장 8절 1).
- 처음 설명: [07 3.5 · 4.5](07-coroutines-concurrency.md)

### nursery / task group / scope
- 계보: Trio nursery, Swift task group(SE-0304), Kotlin `CoroutineScope`.
- 정의: 자식 작업을 소유하고 범위를 떠날 때 합류시키는 범위 객체.
- Cyber: 블록 이름으로 묶이는 `Scope`다. `s.start(f, {args})`가 fiber를 큐에 넣고, 실제 스케줄러는 Cyber로 쓴
  `Scope.run`(`core.cy:7130`)이다. 0.5.13부터 `s.spawn(f, {args}) -> Future[T]`(`core.cy:7027`)가 같은 블록에 스레드를
  묶는다. 스레드는 호출 때 시작하고 블록이 합류를 기다린다. 조상 scope의 취소도 그 스레드에
  이어진다(`project_scope_spawn.md`, 실행 확인). Trio와 달리 한 객체가 nursery와 cancel scope를 겸한다. 시한
  `s.timeout(...)`도 `Scope`에 건다(0.5.10). fiber에 줄 수 있는 borrow는 블록보다 먼저 선언된 지역 변수의 것뿐이다.
- 처음 설명: [07 3.5](07-coroutines-concurrency.md)

### scoped thread / `s.spawn` (scope 스레드)
- 계보: Rust `std::thread::scope`(1.63, 2022), Swift `withTaskGroup`, Java `StructuredTaskScope`(JEP 428에서 시작한
  preview), Kotlin `coroutineScope`. Rust에서는 그 전의 `thread::scoped`가 leakpocalypse로 빠졌고, crossbeam이 scoped
  thread를 맡았다.
- 정의: 스레드(병렬 작업)의 lifetime을 어휘 블록에 묶어, 블록을 떠나는 모든 경로에서 합류를 보장하는 것. structured
  concurrency의 스레드판이다.
- Cyber: 0.5.13의 `s.spawn(func, {args}) -> Future[T]`다(`src/builtins/core.cy:7027`,
  `docs/decisions/project_scope_spawn.md`). 스레드는 호출 때 시작해 본문과 같이 돈다. 블록은 본문 끝, `return`, `break`,
  `continue`, 실패한 `!`, 데드라인 가운데 어느 길로 떠나도 그 스레드가 끝날 때까지 기다린다. 버린 future도 기다린다.
  결과를 버리려면 `_ = s.spawn(...)`로 적는다(실행 확인). 오류, 데드라인, `abort`로 떠날 때는 스레드도 fiber처럼
  기다리는 자리(`await`, `time.sleep`, `suspend`, 중첩 `scope`)에서 취소되고 `@deinit`이 돈다. 바깥 scope의 취소는 조상
  scope 체인을 따라 깊게 중첩된 스레드에도 이어진다(N-122). Rust와 달리 부모 스택을 빌려주지 않는다. 스레드 힙이 격리돼
  있어서 인자와 결과는 여전히 `@send`로 복사한다. 계산만 하는 스레드는 취소되지 않고 끝까지 돈다. 묶이지 않은
  `spawn f()`도 그대로 있다.
- 처음 설명: [07](07-coroutines-concurrency.md)

### leakpocalypse
- 계보: Rust, rust-lang/rust#24292(2015-04-10). 그 뒤 RFC 1066이 `mem::forget`에서 `unsafe`를 뗐고, `thread::scoped`가
  제거됐고, crossbeam scoped thread를 거쳐 RFC 3151로 이어졌다.
- 정의: safe 코드만으로 빌린 스택 프레임이 사라질 수 있음이 드러난 사건. `Rc` 순환을 만들어 `JoinGuard`를 누수시키면
  소멸자의 join이 돌지 않는다. "소멸자가 반드시 돈다"는 safe Rust가 보장하지 못하는 성질이었다. 해법은 join을 소멸자가
  아니라 클로저 반환이라는 제어 흐름에 묶는 것이었다.
- Cyber: `scope` 블록이 같은 교훈을 따른다. 블록을 떠나는 모든 경로에서 합류하고, `Scope` 값을 move할 수 없다.
- 처음 설명: [07 3.5](07-coroutines-concurrency.md)

### cancellation (cancel scope, forced unwind)
- 계보: Trio의 cancel scope(Smith, "Timeouts and cancellation for humans", 2018)와 `Cancelled` 예외, Kotlin
  `CancellationException`, Swift의 플래그 + `Task.checkCancellation()`. Python 3.8이 `CancelledError`를 `BaseException`
  아래로 옮겼다(bpo-32528). 반대 극은 pthread forced unwind다(glibc NPTL은 C++ 예외와 같은 unwinder를 쓴다).
- 정의: 진행 중인 작업을 멈추고 자원을 정리하는 일. 협력적 예외 · 플래그 방식과 강제 unwind 방식으로 갈린다.
- Cyber: forced unwind 쪽이다. 취소는 타입에 나타나지 않는다(`await`가 `!T`가 되지 않는다). 사용자 코드는 취소를 잡을 수
  없고, cancel pad를 통해 `@deinit`만 돈다. 그래서 "취소 예외를 잡아 재시도"하는 실수가 `retry`에서 구조적으로
  불가능하다. 취소 중 `@deinit`이 다시 멈추면 그 `@deinit`도 그 자리에서 끝난다(0.4.13). 정리하는 동안 취소를 막는
  shield는 표현하지 못한다. fiber는 멈춘 자리에서만 취소된다. 그래서 계산만 하는 fiber, 블로킹 I/O, 그냥 `spawn`한
  스레드는 시한에 끊기지 않는다. `scope` 블록의 `s.spawn` 스레드는 fiber처럼 기다리는 자리에서 취소된다(0.5.13).
- 처음 설명: [07 3.6 · 4.6](07-coroutines-concurrency.md)

### futex / 대기 표 / 준비 큐 (ready queue)
- 계보: futex는 Franke · Russell · Kirkwood, "Fuss, Futexes and Furwocks: Fast Userlevel Locking in Linux", OLS 2002.
- 정의: 대기자가 있을 때만 주소를 키로 하는 표에 항목을 두고, 깨울 때는 그 키의 대기자만 깨우는 설계.
- Cyber: 대기 표는 `FutureValue*`를 키로 하고(`src/fiber_wait.zig`), 완료가 대기자를 꺼내 `Scope`의 준비 큐에 넣는다.
  0.4.22에 준비 큐가 들어오며 스케줄이 pull에서 push로 바뀌었다. pull은 매 라운드 모든 fiber를 훑는 방식이라
  `Scope.run`이 N²이었다. 손으로 쓴 `resume` 루프의 `Fiber.waiting` · `wait_ready` 계약은 pull로 남았다.
- 처음 설명: [07 3.7 · 4.7](07-coroutines-concurrency.md)

### timer heap / timing wheel
- 계보: timing wheel은 Varghese & Lauck, "Hashed and Hierarchical Timing Wheels", SOSP 1987.
- 정의: 시한 이벤트를 시각순으로 꺼내는 자료구조.
- Cyber: 0.5.10에 들어왔다. 스레드별 이진 heap(`Thread.timers`, `fiber_wait.zig:33`의 `Timer`, `std.PriorityQueue`인
  `TimerQueue` `:51`)이고 timing wheel은 쓰지 않았다. timer는 스레드가 스스로 완료하는
  future다(`time.after(d) -> Future[void]`). 기다릴 것이 timer뿐이면 VM 안에서 다음 timer까지 잔다. 호스트 future가
  섞이면 `CL_AWAIT`로 나가고, `cl_vm_next_timer`가 다음 resume 시각을 알린다. 0.5.11의 `cl_vm_wait`가 그 대기를 대신해
  준다.
- 처음 설명: [07 3.7 · 4.8](07-coroutines-concurrency.md)

### share-nothing / message copy
- 계보: Erlang process와 메시지 복사(Armstrong 2003 박사 논문), JS worker의 structured clone.
- 정의: 스레드 경계에서 값을 복사해 공유를 없애는 동시성 모델.
- Cyber: `spawn f(args)`이고 결과는 `Future[T]`다. 스레드마다 힙과 스택이 따로이고, 인자와 결과는 `@send`로 복사한다.
  0.5.9부터 `spawn f(move x)`로 `@send`가 있는 `NoCopy` 값을 move할 수 있다. 결과를 해제할 책임은 상태 하나의
  `cmpxchg`로 정한다(`project_spawn_result_ownership.md`). 전역 변수는 VM에 하나라서 0.5.10까지 이 격리를 깼다(10장 O-1
  · O-2). 0.5.11부터 spawn 스레드가 힙 값을 담은 전역 변수를 쓰면 'A spawned thread cannot use the global `g`. A global
  that holds heap values belongs to the main thread. ...' panic이다(`GLOBAL_ADDR` 명령, `project_spawn_globals.md`, 실행
  확인). `Map[K, V]`도 보낼 수 있게 됐다(0.5.11).
- 처음 설명: [07 3.8 · 4.9](07-coroutines-concurrency.md)

### Sendable / Send
- 계보: Swift SE-0302, Rust `Send`/`Sync`.
- 정의: 스레드 경계를 넘길 수 있는 타입의 표지.
- Cyber: 표지 trait이 아니라 core의 `@check_sendable`이 "`@send`로 복사할 수 있는가"를 compile time에 구조적으로
  판정한다. 보낼 수 있는 것은 참조 없는 값, `str`, `@send`가 있는 구조체, payload를 보낼 수 있는 option이고, 0.5.9부터
  `[]T`와 레코드도 된다. 레코드는 `@send`와 `@deinit`이 없고, `NoCopy`가 아니며, 필드를 모두 보낼 수 있어야 한다. 0.5.11에
  `Map`이, 0.5.18 뒤(미릴리스)에 `Array` · `Heap` · 박스 `^T` · trait 객체 `^Dyn[T]` · 클로저가 더해졌다. 박스는 받는
  스레드에 새 객체로 가고, `^Dyn`과 클로저는 담은 타입을 런타임에야 알아 보낼 수 없으면 `spawn`이 panic한다. 못 보내는
  것은 주로 참조를 담은 `[N]T`와 borrow이고, `^void` · `^Func[...]` 같은 박스와 `OpaqueFunc`도 있다(docs.md 'Sendable
  values' 절, `docs/decisions/project_box_send.md` · `project_dyn_send.md` · `project_closure_send.md`). 함수 본문의 전역
  변수 접근은 보지 않는다. 그 접근은 0.5.11부터 런타임 panic으로 막는다(위 항목).
- 처음 설명: [07 3.8 · 4.9](07-coroutines-concurrency.md)

### reactor / event loop 통합
- 계보: libuv(backend fd 노출), Lua `lua_yield`/`lua_resume`, QuickJS · V8의 job queue를 호스트가 돌리는 방식.
- 정의: VM 안의 대기와 호스트 이벤트 루프를 잇는 경계 프로토콜.
- Cyber: VM이 timer와 준비 큐를 돌리고, 호스트가 자기 future를 돌린다. 호스트 future를 기다리면 eval 전체(root 문맥과 그
  아래 fiber들)가 `CL_AWAIT`로 멈춘다. 호스트는 `cl_future_complete` 뒤 `cl_vm_resume`한다. fd 대기는 없다.
- 처음 설명: [07 4.8 · 8](07-coroutines-concurrency.md), [08 4.8](08-embedding-builtins-tests.md)

---

## 8. 임베딩 · 권한 · 테스트

### embedding language / C API
- 계보: Ousterhout, "Tcl: An Embeddable Command Language", USENIX Winter 1990. Ierusalimschy · de Figueiredo · Celes,
  "Lua: An Extensible Extension Language", SP&E 26(6), 1996(가상 스택 기반 C API), "Passing a Language through the Eye
  of a Needle", ACM Queue 9(5), 2011.
- 정의: 호스트 프로세스 안에서 인터프리터를 라이브러리로 돌리고 C API로 값 · 함수를 주고받는 구조.
- Cyber: libcyber와 `src/include/cyber.h`(`cl_vm_*` · `cl_thread_*` · `cl_mod_*` · `cl_future_*`)다. 가상 스택은 없다.
  값이 정적 타입 슬롯이라 호스트 함수의 인자는 선언이 정한 순서와 크기로 프레임에 놓이고, 호스트는 `cl_thread_int`,
  `cl_thread_str` 등으로 차례로 읽는다. 값의 lifetime은 GC가 아니라 컴파일러의 retain/release와 06장의 ownership 규약이
  정한다.
- 처음 설명: [08 3 · 4.3](08-embedding-builtins-tests.md)

### `#[bind]`
- 계보: Cyber 고유(upstream에서 물려받음).
- 정의: Cyber 선언을 호스트(Zig/C) 구현과 연결하는 속성.
- Cyber: `#[bind] fn` 호출은 `CALL_HOST` 명령이 되고, 이 명령은 호스트 함수 포인터를 6바이트 즉치로 품는다. 표준
  라이브러리도 같은 규약으로 쓰였다. `#[bind]` 함수의 오류 집합은 0.5.7부터 직접 호출에서, 0.5.11부터 함수 값이나
  trait를 거친 호출에서도 `CHK_ERR_SET`으로 검사한다.
- 처음 설명: [08 4.3](08-embedding-builtins-tests.md)

### capability / object-capability / ambient authority
- 계보: Dennis & Van Horn, "Programming Semantics for Multiprogrammed Computations", CACM 9(3), 1966(객체를 가리키며
  권한을 함께 담은 위조 불가능한 토큰). Miller, "Robust Composition"(박사 논문, Johns Hopkins, 2006)의 object-capability
  모델. WASI, Wasm component model. 반대 방향의 사례는 Deno의 실행 flag다.
- 정의: 참조를 가진 것만 권한을 갖고, 전역에서 누구나 닿는 권한(ambient authority)을 없애는 규칙.
- Cyber: capability가 아니다. 권한은 eval 설정 flag(`CLEvalConfig`의 `deny_raw_ptrs` 0.4.4, `deny_spawn` 0.4.11,
  `deny_ffi` 0.4.23)와 호스트 resolver가 거르는 모듈 이름 표(0.4.13)로 정해진다. 스크립트 안에서 권한이 값으로
  전달되지는 않는다. 같은 주소 공간에서 컴파일 타임에 표면을 깎는 deny-list와 import allowlist의 혼합이다.
  "sandbox"라고도 부르지 않는다. tars-agent는 호스트 함수 묶음(`fs`, `proc`)을 "능력"이라 부르지만 그것도
  object-capability는 아니다.
- 처음 설명: [08 3 · 4.5](08-embedding-builtins-tests.md)

### `deny_raw_ptrs` · `deny_spawn` · `deny_ffi`
- 계보: Cyber 고유.
- 정의: 신뢰하지 않는 스크립트에서 raw pointer 값, `spawn`, `#[extern]` FFI를 컴파일 타임에 거부하는 eval 설정.
- Cyber: `deny_raw_ptrs`는 위험한 연산을 하나씩 막지 않는다. "raw pointer 값 자체가 사용자 chunk에서 생길 수 없게" 하는
  타입 수준 금지다. 판정은 노드의 chunk로 하고, core 제네릭 본문은 면제한다. 놓치던 경로는 cte, uri 이름으로 판정하는
  면제(10장 S-6), raw pointer 없이 닿는 다른 효과다. cte는 0.5.11이 막았다(10장 N-41). 다른 효과의 대표였던
  `meta.load`는 0.5.11에서 경로를 메인 소스 폴더 아래로 묶고 `deny_ffi` 호스트에서 막았다(10장 O-14,
  `project_meta_load_root.md`. 기록 인용). 셋 모두 구문을 막는 열거라는 점이 10장 계통 N이다. 오류 문구는 대안을 말한다.
- 처음 설명: [08 4.5](08-embedding-builtins-tests.md), 에이전트 쪽은 [09 3.3](09-agent-loop-and-roadmap.md)

### FFI (foreign function interface)
- 계보: libffi처럼 런타임에 호출 규약을 해석하는 방식과, 서명마다 접착 코드를 컴파일하는 방식.
- 정의: 다른 언어(C)의 함수를 부르는 장치.
- Cyber: 접착 코드를 컴파일하는 쪽이다. `#[extern]` 선언을 모아 C 소스를 만들고, TinyCC(`libtcc`)로 메모리에서 컴파일해
  묶는다(`src/cgen.zig`의 FFI 쪽, `src/builtins/c.zig`). 0.4.19에 C 백엔드를 지울 때 이 부분만 남겼다. musl 빌드에서는
  FFI가 기본으로 꺼진다.
- 처음 설명: [08 3](08-embedding-builtins-tests.md)

### Pike VM
- 계보: Thompson, "Regular Expression Search Algorithm", CACM 11(6), 1968의 NFA 시뮬레이션. 이름은 Cox, "Regular
  Expression Matching: the Virtual Machine Approach"(2009)가 Rob Pike의 구현에 붙였다.
- 정의: 캡처 슬롯과 스레드 우선순위를 더한 NFA 시뮬레이션. 검색 한 번이 O(m · n)이고, backreference와 look-around는 받지
  않는다.
- Cyber: 표준 모듈 `regex`.
- 처음 설명: [08 3](08-embedding-builtins-tests.md)

### PEG / LPeg
- 계보: Ford, "Parsing Expression Grammars: A Recognition-Based Syntactic Foundation", POPL 2004. Ierusalimschy의 LPeg
  parsing machine(SP&E 39(3), 2009).
- 정의: PEG는 순서 있는 선택을 쓰는 인식 기반 문법이고, LPeg는 그것을 가상 기계로 실행하는 방식이다. Python 3.9의
  parser도 PEG다.
- Cyber: 표준 모듈 `peg`가 LPeg식 parsing machine으로 실행한다. Cyber 자신의 parser는 PEG가 아니다.
- 처음 설명: [08 3](08-embedding-builtins-tests.md)

### golden test / differential testing / fuzzing
- 계보: golden(snapshot) 테스트는 관행이다. differential testing은 McKeeman, Digital Technical Journal 10(1), 1998.
  fuzzing은 Miller · Fredriksen · So, CACM 33(12), 1990. Csmith(Yang · Chen · Eide · Regehr, PLDI 2011)가 둘을 결합해
  컴파일러를 겨냥했다.
- 정의: golden test는 기대 출력을 파일로 고정해 비교한다. differential testing은 같은 명세의 구현 여럿을 같은 입력에
  돌려 차이를 버그 후보로 본다. fuzzing은 무작위 입력으로 프로그램을 죽이는 시험이다.
- Cyber: golden 테스트가 주력이다. `.cy` 파일 끝 주석 `--cytest: pass|error|panic`이 기대값이다. 모든 케이스에 "끝났을
  때 살아 있는 객체 0, 새는 블록 0" 불변식을 건다. `src/behavior_test.zig`에 등록된 behavior 케이스는 1,739개,
  `src/test/` 아래 `.cy`는 1,770개다. `adade453`에서 `zig build behavior-test`는 네 shard 모두 `Tests passed: n/n`이다.
  보조로 할당 실패 퍼즈와 `regex` · `peg` · `time`의 differential fuzz(`src/tools/*_fuzz_*`)가 있다. borrow checker를
  겨냥한 생성적 테스트는 없다(08장 8절 7).
- 처음 설명: [08 3 · 4.11](08-embedding-builtins-tests.md)

### startup snapshot / precompiled bytecode
- 계보: V8 startup snapshot(힙 전체 직렬화 + 외부 참조 표), Lua precompiled chunk, Python `.pyc`.
- 정의: 표준 라이브러리를 매번 컴파일하지 않도록 컴파일 결과를 저장하는 방법.
- Cyber: 없다(F-54, 10장 O-11). 바이트코드가 호스트 함수 포인터를 즉치로 품고, 템플릿 인스턴스와 cte 값이 sema 상태에
  흩어져 있어서 직렬화가 어렵다. 0.5.10은 대신 lazy function bodies로 시작 비용을 줄였다.
- 처음 설명: [08 2 · 8](08-embedding-builtins-tests.md), [04 Q8](04-bytecode-gen.md)

### 고치는 법을 말하는 진단 (Compiler Errors for Humans)
- 계보: Czaplicki, "Compiler Errors for Humans"(Elm 블로그, 2015), Rust RFC 1644("Default and expanded errors for
  rustc").
- 정의: 오류 문구가 무엇이 틀렸는지만이 아니라 어떻게 고치는지를 말해야 한다는 전통.
- Cyber: 0.4.11과 0.4.12에서 같은 정책을 들였다. `src/sema_hint.zig`가 가까운 이름과 다른 언어의 이름(`startsWith` →
  `starts_with`)을 제안한다. `CLReport.fix_title`(0.5.7)은 구조화된 수정 제목을 준다. 다른 점은 독자가 LLM이라 오류
  문구가 에이전트 루프 프로토콜의 일부가 된다는 것이다(학술 선례는 확인하지 못했다).
- 처음 설명: [08 3](08-embedding-builtins-tests.md), [09 3.6](09-agent-loop-and-roadmap.md)

---

## 9. 에이전트 루프

### ReAct
- 계보: Yao 외, "ReAct: Synergizing Reasoning and Acting in Language Models", arXiv:2210.03629(2022-10), ICLR 2023.
- 정의: LLM이 추론 흔적(thought)과 행동(action)을 번갈아 내고 환경의 관찰(observation)을 다시 받는 루프. 뒤에 나온 도구
  사용 에이전트는 action을 JSON 함수 호출로 정형화했다.
- Cyber: 코딩 에이전트의 바깥 루프(tars-agent)가 이 계보다.
- 처음 설명: [09 2](09-agent-loop-and-roadmap.md)

### CodeAct
- 계보: Wang 외, "Executable Code Actions Elicit Better LLM Agents", ICML 2024(arXiv:2402.01030). 산업 쪽: Cloudflare
  "Code Mode"(2025-09-26), Anthropic "Code execution with MCP"(2025-11-04), Hugging Face smolagents(2024-12-31).
- 정의: 에이전트의 행동 공간을 실행 가능한 코드로 통일하는 방식. 제어 흐름과 데이터 흐름이 한 행동 안에 들고, 실행
  결과와 오류가 다음 관찰이 된다.
- Cyber: tars-agent의 실행 언어다(ADR 0001). Python 대신 정적 타입 언어를 골라 모델의 사전 지식을 포기했다. 그 대신 실행
  전 거절(타입 오류는 부작용 전에 난다)과 언어 표면의 통제를 얻는다. 그 트레이드오프의 평가(ADR 0006)는 아직 돌지
  않았다.
- 처음 설명: [09 1.1 · 2](09-agent-loop-and-roadmap.md)

### `persist_main` (세션)
- 계보: Cyber 고유(REPL과 에이전트 세션용 eval 설정).
- 정의: main의 선언과 지역 변수를 다음 eval로 넘기는 설정.
- Cyber: `CLEvalConfig.persist_main`이다. 실패한 eval의 심볼은 넘기지 않는다(F-04). 이 모드에서는 종료할 때 순환을
  검사하지 않고, 세션 메모리가 eval마다 선형으로 는다(09장 8.3).
- 처음 설명: [09 3.2](09-agent-loop-and-roadmap.md)

### `CL_AWAIT` / `cl_vm_resume` (호스트 대기)
- 계보: Cyber 고유(0.4.8). 비교 대상은 Lua 5.2의 `lua_yieldk` · `lua_callk` · `lua_pcallk`다. Lua에서는 호스트가
  continuation 함수 `k`로 C 쪽 나머지를 CPS 변환한다.
- 정의: 스크립트가 호스트 future를 기다릴 때 eval이 C 스택 없이 VM 밖으로 나오고, 호스트가 future를 완료시킨 뒤 이어
  가게 하는 경로.
- Cyber: 루트 문맥에서, 호스트 프레임이 스택에 없을 때만 VM을 떠난다(`host_depth != 0`이면 panic). continuation 함수가
  필요 없는 대신 이 제약이 붙는다. 이 경로는 사용자 승인처럼 사람을 기다리는 대기를 fuel이나 interrupt 같은 실행 한도와
  분리한다. `cl_vm_resume`은 fiber와 fuel을 초기화하지 않는다.
- 처음 설명: [09 3.5](09-agent-loop-and-roadmap.md), [07 4.8](07-coroutines-concurrency.md), [08
  4.8](08-embedding-builtins-tests.md)

### `cl_vm_validate`
- 계보: Cyber 고유(`docs/decisions/project_vm_validate.md`).
- 정의: 세션을 리셋하지 않고 코드를 컴파일만 해 보는 API.
- Cyber: 에이전트 루프에서 실행 전에 거절하는 데 쓴다. 바이트코드 검증기가 아니다.
- 처음 설명: [05 4.11](05-vm-runtime.md), [09 3.1](09-agent-loop-and-roadmap.md)

### hermeticity
- 계보: Starlark(Bazel).
- 정의: 언어의 의미론으로 파일 시스템, 네트워크, 시계에 닿을 수 없게 하고 평가를 결정적으로 만드는 성질.
- Cyber: 언어가 보장하지 않는다. 네트워크, 시계, 스레드가 표준 라이브러리에 있다. hermeticity는 임베딩 호스트가 모듈
  표와 deny 옵션으로 "빼서" 얻는다.
- 처음 설명: [09 1.3 · Q8](09-agent-loop-and-roadmap.md)

---

## 10. 결함 분류

### crash bug / wrong-code bug (miscompilation)
- 계보: Yang · Chen · Eide · Regehr, "Finding and Understanding Bugs in C Compilers", PLDI 2011(Csmith).
- 정의: crash bug는 컴파일러가 죽는 결함이고, wrong-code bug는 컴파일러가 조용히 틀린 코드를 내는 결함이다.
- Cyber: 등록부의 "호스트 abort"와 "조용한 오답"이 이 둘을 이어받았다. 호스트 abort는 컴파일러나 VM의 panic · segfault가
  곧 호스트 프로세스 종료가 되는 결함이다. 임베딩 런타임이라 crash를 한 단계 더 무겁게 본다.
- 처음 설명: [10 2 · 3](10-findings-register.md)

### 건전성 구멍 (`I-unsound`)
- 계보: Rust 저장소의 `I-unsound` 이슈 라벨. 건전성 구멍을 공개 목록으로 관리하는 선례다.
- 정의: 타입 · borrow 규칙이 막아야 할 프로그램을 받아들여 `unsafe` 없이 정의되지 않은 동작에 닿는 결함.
- Cyber: F 번호로 닫힌 23건은 모두 "설계" 축, 곧 규칙이 없어서 생긴 결함이다. 매번 규칙 하나를 더하는 결정으로 닫혔다.
  0.5.10에서 열려 있던 O-1 ~ O-3은 0.5.11에서 닫혔다(위 runtime exclusivity · share-nothing 항목). 그 뒤의 구멍은 10장
  6절의 N 항목으로 쌓였다. 0.5.13에서 열린 메모리 안전 항목은 10장 5 · 6절이 기준이다.
- 처음 설명: [10 3 · 4.2](10-findings-register.md)

### accepts-invalid / rejects-valid
- 계보: 컴파일러 결함 분류의 관행적 이름.
- 정의: accepts-invalid는 오류여야 할 프로그램이 통과하는 결함이며, 메모리 안전은 깨지지 않는다. rejects-valid는
  매뉴얼상 맞는 프로그램이 컴파일 오류가 되는 결함이다.
- Cyber: 등록부의 "잘못된 프로그램 수용"(5건)과 "맞는 프로그램 거부"(38건)에 해당한다.
- 처음 설명: [10 3](10-findings-register.md)

### 설계 결함 / 구현 결함
- 계보: 10장의 분류 축.
- 정의: 설계 결함은 규칙이 없거나 틀렸던 결함이고, 고치려면 언어나 표준 라이브러리의 계약을 바꿔야 한다. 구현 결함은
  규칙은 맞고 코드가 그 규칙을 지키지 못한 결함이다.
- Cyber: F 번호로 닫힌 항목은 0.5.10 판정에서 242건(설계 55, 구현 187)이었다. 이 결함들은 계통 A ~ O로 묶는다. 예를 들어
  A는 단일 전진 통과 borrow checking의 규칙 누락, B는 스택 이동 뒤 내부 포인터, D는 두 번째 해석기, N은 구문 자리에 둔
  신뢰 경계 검사, O는 단일 통과 안의 투기적 재분석이다. 0.5.10에서 열려 있던 O-1 ~ O-23과 S-1 ~ S-12 가운데 다수가
  0.5.11에서 닫혔다. 0.5.13 기준의 수와 열린 목록은 10장 4 · 5 · 6절이 기준이다.
- 처음 설명: [10 3 · 7](10-findings-register.md)

### higher-order cast / higher-order contract
- 계보: Findler & Felleisen, "Contracts for Higher-Order Functions", ICFP 2002. gradual typing의 cast는 Siek & Taha 2006.
- 정의: 정적 · 동적 경계를 넘는 함수 값은 wrapper로 감싸야 한다는 원리. 1차 값은 경계를 넘는 순간 한 번 검사하면 된다.
  함수 값은 넘는 순간에 검사할 수 없으므로, 부를 때마다 결과를 검사하는 wrapper가 필요하다.
- Cyber: 0.5.10까지 `#[bind]` 함수의 error set 검사 `CHK_ERR_SET`은 직접 호출 자리에만 붙었다. 그래서 함수 값으로 경계를
  넘는 경로를 놓쳤다(10장 O-15). 0.5.11은 wrapper가 아니라 호출 자리 쪽을 넓혀 닫았다. 함수 값이나 trait를 거친 호출
  뒤에도 결과 타입으로 검사하는 `chk_err_set`을 붙인다(`push_chk_err_set_dyn_reg`, `src/mir_bc.zig:2242`). 08장 Q4의
  "호스트 함수를 값으로 만들 때 검사 thunk로 감싸기" 안은 higher-order cast의 wrapper에 해당한다. 이 안은 VM 함수를
  합성해야 하고 값의 동일성이 바뀐다는 이유로 버렸다(`project_error_sets.md` "함수 값으로 부른 `#[bind]`").
- 처음 설명: [10 5 O-15](10-findings-register.md)

### 결함 계통 N · O
- 계보: 10장이 이번 판에서 붙인 이름.
- 정의: N은 신뢰 경계의 검사를 "경계를 넘는 모든 값"이 아니라 "경계를 넘는 것으로 알려진 구문"에 둔 설계다. `deny_*`
  열거와 직접 호출 자리의 FFI 결과 검사가 그렇다. O는 투기적 재분석의 비용이다. 단일 통과 안에서 타입을 모르는 본문이나
  인자를 분석해 보고 버린 뒤 다시 분석하는 데서 생긴다.
- Cyber: 0.5.10에서 N의 열린 항목은 O-14(`meta.load`), O-15(함수 값으로 부른 `#[bind]` 함수의 error set을 검사하지
  않음), S-6(deny 면제 판정이 둘로 나뉨)이었다. O의 열린 항목은 O-19(lambda 재검사 지수), O-23(호출식 인자의 overload),
  S-9(버린 분석이 남긴 것이 다 되돌려지지 않음)였다. O-14, O-15, O-19, O-23은 0.5.11에서 닫혔다(S-6과 S-9의 0.5.13
  판정은 10장 5절). N의 대안 계보는 capability이고, O의 대안은 부작용 없는 질의와 메모다(rustc query 시스템의 방향).
- 처음 설명: [10 7.9](10-findings-register.md)

### software reliability growth model (SRGM)
- 계보: Goel–Okumoto의 NHPP 모델 등.
- 정의: 시험 중 발견 시각의 분포로 남은 결함 수를 추정하는 모델. 일정한 시험 노력을 가정한다.
- Cyber: 발견 노력이 리뷰 · 탐침 라운드마다 크게 다르고 새 기능이 계속 들어오므로 그대로는 맞지 않는다. 10장은 계통별
  "마지막 발견 이후의 릴리스 수"를 대안으로 든다.
- 처음 설명: [10 12](10-findings-register.md)

---

## 11. 설계 원칙

### zero-overhead principle
- 계보: Stroustrup. 앞 절반 "What you don't use, you don't pay for"는 The Design and Evolution of C++(1994)가 출처다. 뒤
  절반 "What you do use, you couldn't hand code any better"는 "Abstraction and the C++ machine model"(2004)에서 이어
  붙인 꼴로 확인했다. 1994년 책에 같은 문구가 있는지는 확인하지 못했다.
- 정의: 쓰지 않는 기능은 비용을 치르지 않고, 쓰는 기능은 손으로 짠 것보다 나쁘지 않다는 원칙.
- Cyber: 원칙 2 "검사는 컴파일 타임에, 비용은 런타임에 두지 않는다"는 이보다 좁다. 쓰는 검사의 비용을 컴파일 타임으로
  옮기라는 요구이기 때문이다. 이 원칙은 스스로 예외를 둔다. overflow 검사, 런타임 exclusivity 표, 순환 panic, FFI의
  error set 검사다.
- 처음 설명: [11 3.1](11-design-principles-review.md)

### consolidation (Hoare의 설계 기준)
- 계보: Hoare, "Hints on Programming Language Design", Stanford AI Memo AIM-224, 1973(첫 POPL 기조 강연). 원문 대조는
  하지 못했다.
- 정의: 언어 설계자의 일을 innovation이 아니라 검증된 기능을 고르고 합치는 것으로 보는 관점. 기준은 simplicity,
  security, fast translation, efficient object code, readability다.
- Cyber: 원칙 3 "새 키워드보다 있는 문법을 넓힌다"가 consolidation 자리에 선다.
- 처음 설명: [11 3.1](11-design-principles-review.md)

### no hidden control flow
- 계보: Zig 언어 개요의 표어(일반 지식).
- 정의: 함수 호출처럼 보이지 않는 것은 함수를 부르지 않는다는 원칙.
- Cyber: 전파 지점을 `!`로 하나하나 보이게 하는 점에서는 이 원칙을 따른다. 다만 숨은 대기를 하나 둔다. `scope` 블록의
  `return`이 fiber 합류를 기다리는 것이다.
- 처음 설명: [11 3.1](11-design-principles-review.md)

### 세 번째 단계 언어 (Cyber의 자기 규정)
- 계보: Cyber 고유(`docs/decisions/project_direction.md` "정체성").
- 정의: "자연어 → 의사 코드 → 타입 있는 자동 메모리 언어 → 저수준 시스템 언어"의 세 번째 단계.
- Cyber: `move`, `&&`, `NoCopy`를 성능을 다듬을 때 꺼내는 네 번째 단계 도구로 둔다. 사용자에게는 `docs/agent-guide.md`의
  "Use heap references `^T`, borrows `&T`, `move`, traits, templates, generators, fibers and `spawn` only when you
  must."로 말한다. 이 자기 규정과 `scope` · `&&` · `NoCopy`의 노출 수준 사이의 긴장이 11장의 열린 질문이다.
- 처음 설명: [00 2](00-language-tour.md), [11 9](11-design-principles-review.md)

### pre-1.0 breaking changes
- 계보: Zig의 pre-1.0 정책과 같은 자리. 대조는 Rust edition, Python 2 → 3.
- 정의: 1.0 전까지 깨지는 변경을 허용하고, 구멍은 경고 단계 없이 바로 오류로 만드는 정책.
- Cyber: 설계 원칙 7이다. 0.5.x의 연산자 우선순위 변경과 R6 같은 borrow 규칙 추가가 모두 이 정책 아래 들어왔다.
- 처음 설명: [11 2 · 9](11-design-principles-review.md)

## 12. 코드로 잇는 용어

항목마다 따로 읽은 용어가 한 프로그램 안에서 어떻게 맞물리는지를 세 조각으로 묶었다. 출력은 셋 다 0.5.13 Linux x86_64
배포 바이너리로 돌린 것이다(실행 확인). 주석에 나오는 용어가 위 항목의 표제다.

### ownership 쪽

```cy
-- x00g_ownership_terms.cy
type Conn:
    with NoCopy                       -- affine type: 많아야 한 번 소비한다
    name str

fn (&Conn) @deinit():                  -- destructor: owner가 끝나는 자리에 sema가 넣는다
    print('close %{self.name}')

type Node:
    val int

fn eat(c Conn):                       -- 값 매개변수: 호출된 쪽이 owner가 된다
    print('eat %{c.name}')

fn peek(c &Conn) -> int:              -- shared borrow: owner는 그대로다
    return c.name.len()

fn rename(c &&Conn, name str):         -- exclusive borrow: 쓰는 동안 다른 접근이 없다
    c.name = name

fn first(scope xs &[]str) -> scope &str: -- scope: 결과의 lifetime이 인자에 묶인다
    return &xs[0]

a := Conn{name: 'a'}
print(peek(&a))
rename(&&a, 'a2')
eat(move a)                           -- move: 뒤에서 a를 쓰면 컴파일 오류

names := []str{'x', 'y'}
print(first(&names).*)

n := ^Node{val: 1}                     -- ARC: ^T는 참조 계수로 나눠 갖는다
m := n
m.val = 2
print(n.val)
```

```
1
eat a2
close a2
x
2
exit=0
```

- `close a2`가 `x`보다 먼저 나온다. `a`의 ownership이 `eat`의 매개변수로 옮겨 갔으므로, destructor는 프로그램 끝이
  아니라 `eat`이 끝나는 자리에서 돈다. main 쪽의 소멸 코드는 sema가 만들지 않는다. `a`가 죽은 지역 변수라는 것을 컴파일
  타임에 알기 때문이고, 그래서 drop flag가 없다([06 4.2](06-memory-ownership.md)).
- `peek(&a)`와 `rename(&&a, ...)`가 나란히 되는 것은 각 borrow가 자기 문장에서 끝나기 때문이다([06
  4.4](06-memory-ownership.md)).
- `first`의 두 `scope`는 Rust의 `fn first<'a>(xs: &'a [String]) -> &'a String`에서 `'a`가 하는 일을 한다. 이름이
  없으므로 lifetime을 둘 이상 구별해 적을 수는 없다([06 4.5](06-memory-ownership.md)).
- 마지막 네 줄은 다른 세계다. `^Node`에서 `m := n`은 move가 아니라 참조 계수 증가이고, `m`으로 쓴 것이 `n`으로 보인다.
  affine과 공유가 한 언어에 있으므로 "대입이 무엇을 하는가"의 답은 타입이 정한다.

### 타입 쪽

```cy
-- x00g_type_terms.cy
type UserId(int)                      -- newtype: 표현은 int 그대로, 이름만 다른 타입

type LoadError error:                 -- typed error set: 닫힌 이름 집합
    case NotFound
    case Denied

type Shape trait:
    fn area() -> int

type Square:
    with Shape
    side int

type Rect:
    with Shape
    w int
    h int

fn (&Square) area() -> int:
    return self.side * self.side

fn (&Rect) area() -> int:
    return self.w * self.h

fn twice(s ^Dyn[Shape]) -> int:       -- existential: 실제 타입은 실행 시간에 안다
    return s.area() * 2

fn same(a %T, b T) -> bool:           -- monomorphization: T마다 함수 본문이 따로 생긴다
    return a == b

fn load(id UserId) -> LoadError!int:  -- 집합은 정적 정보이고 레이아웃은 !int와 같다
    if id.0 == 0:
        return .NotFound
    return id.0 * 10

fn keep(op &OpaqueFunc[fn() -> %E!%T]) -> E!T:  -- %E!%T: 고차 함수가 인자의 집합을 그대로 돌려준다
    return op()

print(type.size(UserId) == type.size(int))
print(type.size(LoadError!int) == type.size(!int))
print(twice(^Square{side: 3}) + twice(^Rect{w: 2, h: 5}))
print(same(1, 1))
print(same('a', 'b'))

fn describe(id int) -> str:
    n := keep(|_| load(UserId{id})) !else |err|:
        return switch err:            -- 집합이 닫혀 있어 else가 필요 없다
            case .NotFound => 'not found'
            case .Denied => 'denied'
    return str(n)

print(describe(0))
print(describe(4))
```

```
true
true
38
true
false
not found
40
exit=0
```

- 앞의 두 `true`는 "검사는 컴파일 타임에, 런타임 표현은 그대로"를 재는 줄이다. newtype은 감싼 타입과 크기가 같고, 닫힌
  error set은 열린 `!T`와 크기가 같다. Haskell의 `newtype`, Zig의 error set과 같은 자리다([02 4.6 ·
  4.7](02-symbols-and-types.md)).
- `twice`와 `same`은 다형성의 두 방식이다. `twice`는 바이트코드가 하나이고, `area` 호출이 표를 거친다. `same`은
  `int`판과 `str`판이 따로 생기며, `==`가 각각 정수 비교와 문자열 비교로 정해진다([02 4.8 ·
  4.9](02-symbols-and-types.md)).
- `describe`의 `switch`에 `else`가 없는데 컴파일되는 것은 `keep`이 `%E`로 받은 집합을 `E!T`로 되돌려주기 때문이다.
  `keep`의 시그니처가 `!%T`였다면 집합은 이 경계에서 열린 `error`로 넓어지고, 완전성 검사도 함께 잃는다([02
  6.5](02-symbols-and-types.md)).
- `keep`의 매개변수가 `fn() -> ...`가 아니라 `&OpaqueFunc[...]`인 것은 `id`를 캡처한 lambda가 클로저이기 때문이다.
  `fn(...)`은 환경 없는 코드 포인터만 담는다([02 4.11](02-symbols-and-types.md)).

### 동시성 쪽

```cy
-- x00g_concurrency_terms.cy
generator fn count(n int) -> int:     -- generator(stackless): 자기 프레임만 저장한다
    for 0..n |i|:
        yield i

fn deep(n int):                       -- 안쪽 호출에서 멈춘다: 프레임 하나로는 담지 못한다
    if n == 0:
        suspend
        return
    deep(n - 1)

fn put(out &int, n int):
    suspend
    out.* = n

fn both() -> !int:                    -- structured concurrency: 블록이 fiber의 lifetime을 가둔다
    a := 0
    b := 0
    scope |s|:
        s.start(put, {&a, 1})
        s.start(put, {&b, 2})
    return a + b                      -- 여기서는 둘 다 끝나 있다

g := count(3)
sum := 0
for g |x|: sum += x
print(sum)

f := fiber deep(3)                    -- fiber(stackful): 호출 사슬 전체를 보존한다
_ = f.resume()
print(f.status() == .done)
_ = f.resume()
print(f.status() == .done)

print(both()!)
```

```
3
false
true
3
exit=0
```

- `deep`은 네 겹 안쪽에서 `suspend`한다. 첫 `resume` 뒤의 `false`는 네 프레임이 모두 fiber의 스택에 남아 있다는 뜻이다.
  둘째 `resume`이 그 자리에서 이어 네 번 return하면 `true`가 된다. generator는 자기 프레임 하나만 힙에 두므로 `yield`를
  본문에 직접 써야 한다. stackful과 stackless의 표현력 차이가 이것이다([07 4.2 · 4.3](07-coroutines-concurrency.md)).
- `both`에서 `&a`를 fiber에 넘길 수 있는 근거는 structured concurrency다. `scope` 블록이 두 fiber의 합류를 보장하므로
  borrow가 `a`보다 오래 살 수 없다. 블록 뒤의 `a + b`가 늘 3인 이유이기도 하다([07 4.5](07-coroutines-concurrency.md)).
- `deep`과 `put`의 시그니처에는 멈출 수 있다는 표시가 없다. 이것이 colorless의 뜻이다. 대신 호출하는 쪽은 시그니처만
  보고 멈춤 여부를 알 수 없다.
