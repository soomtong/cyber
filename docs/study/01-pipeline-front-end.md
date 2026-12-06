---
aliases: [파이프라인 전반부, front-end, tokenizer-parser-ast, 컴파일 파이프라인]
tags:
  - study
  - cyber
  - compiler
  - tokenizer
  - parser
  - ast
  - formatter
  - lsp
  - tree-sitter
---

# 01. 컴파일 파이프라인 지도와 프런트엔드

> 기준: Cyber 0.5.10, 커밋 `c2e4dbd0`("Release 0.5.10"). 소스 위치는 모두 이 커밋 기준이다.
> 대상 소스: `src/compiler.zig`, `src/chunk.zig`, `src/tokenizer.zig`, `src/parser.zig`, `src/ast.zig`, `src/format.zig`, `src/lsp/`, `src/lsp_main.zig`, `src/builtins/cy.cy` · `cy.zig`, `exts/tree-sitter/`.
> 실행 환경: `c2e4dbd0`에서 ReleaseSafe로 빌드한 CLI 두 개(macOS aarch64, Linux aarch64 musl 정적. `--version`은 `0.5.10-DEV build-0-local`). 언어 서버 실험(6.9절)만 같은 커밋에서 따로 빌드한 macOS `cyber-lsp`로 했다. 실행 결과와 코드 판독은 문장마다 구분해 적는다.
> 선행: [00-language-tour.md](00-language-tour.md). 다음: [02-symbols-and-types.md](02-symbols-and-types.md).

## 1. 한줄 요약

소스는 `Tokenizer`가 한 번에 8바이트 토큰 배열로 자르고(들여쓰기는 INDENT/DEDENT가 아니라 줄 머리 공백 수를 담은 `indent` 토큰 하나로 남는다), 손으로 쓴 recursive descent parser가 그 배열 위에서 블록 경계 · 줄 잇기 · 연산자 우선순위(precedence climbing)를 모두 판단해 청크마다 arena AST를 만든다. `Compiler.compileInner`는 core → 사용자 청크 순으로 parse · 심볼 예약 · 시그니처 해석을 하고, main을 먼저 sema해 템플릿을 펼친 뒤 도달한 본문만 bytecode로 낸다. 같은 parser를 `cyber fmt`, `cyber-lsp`, `cy.parse`가 공유하고, 편집기 하이라이트용 tree-sitter 문법만 별도로 유지한다.

## 2. 이 장이 다루는 설계 문제

### 2.1 문제 공간

프런트엔드의 설계 결정은 다섯 갈래로 나뉜다. 각각 이 장의 한 절이 다룬다.

1. 블록 구조: 들여쓰기를 문법에 넣을 때 그 정보를 lexer가 해석하는가(Python), lexer와 parser가 함께 해석하는가(Haskell), parser가 해석하는가(Cyber).
2. 문장 경계와 줄 잇기: 줄 끝이 문장을 끝내는 언어에서 "다음 줄이 앞 식을 잇는다"를 어떤 조건으로 판정하는가. 판정이 lexer에 있으면(Go, JS) 규칙은 단순하지만 표현이 제한되고, parser에 있으면(Cyber) 표현은 넓지만 도구(tree-sitter)가 같은 규칙을 흉내 내기 어려워진다.
3. 연산자 우선순위: 표 자체(비트 연산을 비교 위에 두는가 아래에 두는가)와 그 표를 해석하는 알고리즘(precedence climbing, Pratt). Cyber는 0.4.2 이후 표를 세 번(0.4.11 `not`, 0.5.3 시프트, 0.5.7 비트 연산) 고쳤고, 알고리즘 버그를 두 번(0.4.6, 0.4.12 F-154) 고쳤다.
4. 도구와 문법의 공유: 컴파일러, formatter, 언어 서버, 하이라이터가 같은 문법을 어떻게 공유하는가. lossless syntax tree(CST)를 두는가, AST 하나에 오류 복구 모드를 다는가.
5. 위치와 오류: 위치를 무엇으로(바이트 오프셋, 토큰 인덱스, 줄 · 열) 몇 비트로 저장하는가. 오류 뒤에 parsing을 어떻게 잇는가.

### 2.2 다른 언어들의 해법

| 문제 | Python | Haskell | Go | JS/TS | Rust(rust-analyzer) | Cyber 0.5.10 |
|---|---|---|---|---|---|---|
| 블록 | lexer가 indent 스택으로 INDENT/DEDENT 생성 | layout 알고리즘이 `{ ; }`를 삽입. 규칙 하나가 parser 오류에 의존 | `{}` | `{}` | `{}` | lexer는 줄 머리 공백 수만, parser가 `reqIndent`와 비교 |
| 줄 잇기 | 괄호 안 암시적 결합, `\` | layout 문맥으로 결정 | lexer의 세미콜론 삽입 규칙 | ASI(다음 토큰이 이을 수 없을 때만 삽입) | 공백 무의미 | 줄 끝 연산자 · 키워드, 괄호 안의 여는 괄호 · 쉼표 · 연산자 뒤, 더 깊은 줄의 `.name` |
| 괄호 안 줄 끝 | 공백 | - | 세미콜론 삽입 대상 | 공백 | 공백 | 호출 인자에서는 인자 구분자 |
| 식 parsing | PEG(3.9부터) | 고정성 선언 뒤 재결합 | 손으로 쓴 precedence 루프 | 손으로 쓴 precedence 루프 | Pratt | 손으로 쓴 precedence climbing |
| IDE 트리 | 별도 도구 | GHC API | `go/ast` | TS는 컴파일러가 서비스 | lossless CST(rowan) | AST + 복구 모드, 하이라이트만 tree-sitter |

이 표의 다른 언어 칸 가운데 Go의 세미콜론 삽입, Haskell의 layout, JS의 ASI는 3절에서 명세 원문으로 확인했고 나머지는 일반 지식이다. Cyber 칸은 아래 절의 코드 판독과 실행으로 확인했다.

## 3. 이론적 배경과 계보

2.1절의 다섯 문제는 서로 독립이 아니다. 블록 구조를 누가 해석하는가(3.1)가 줄 잇기 규칙을 어디에 둘 수 있는가(3.2)를 정하고, 식이 줄을 넘는 방식이 식 parser의 구조(3.3 · 3.4)와 오류 뒤 재동기화 지점(3.5)을 제약하며, 그 결과로 생긴 parser 상태가 formatter(3.6)와 편집기 도구(3.7)가 문법을 공유하는 비용이 된다. 아래 절은 이 순서로 계보를 따라가고, 절마다 Cyber가 고른 것과 버린 것을 붙인다.

### 3.1 off-side rule

off-side rule(P. J. Landin, "The Next 700 Programming Languages", CACM 9(3), 1966)은 ISWIM에서 "어떤 식의 토큰이 그 식의 첫 토큰보다 왼쪽에 오면 그 식이 끝났다"는 규칙으로 블록 범위를 정했다. Python은 이것을 lexer로 내렸다. tokenizer가 indent 너비 스택을 유지하며 INDENT/DEDENT 토큰을 내고, 그 뒤의 문법은 중괄호 언어와 같은 문맥 자유 문법이 된다(Python Language Reference, "Lexical analysis"의 Indentation 절). Haskell은 반대로 layout 알고리즘(Haskell 2010 Report 10.3절)이 `{ ; }`를 삽입하는데, 그 규칙 가운데 하나("parse-error(t)": 다음 토큰이 문법 오류를 낼 자리면 암시적 `}`를 넣는다)가 parser 상태에 의존해 lexer만으로는 구현되지 않는다.

Cyber는 둘 사이, Haskell 쪽에 가깝다. lexer는 줄 머리의 공백(또는 탭) 수를 `indent` 토큰 하나에 담을 뿐 스택을 갖지 않고, DEDENT도 만들지 않는다(`src/tokenizer.zig:646` `tokenizeIndentOne`). 블록의 시작 · 끝 · 줄 잇기는 parser가 자기 상태(`cur_indent`, `case_indent`, `list_depth`)로 정한다(`src/parser.zig:270` `consumeNextLineIndent`). 그래서 같은 문법을 tree-sitter로 옮길 때는 Python식 indent 스택 scanner를 새로 써야 했다(4.9절).

### 3.2 줄 끝과 문장 경계

블록을 누가 해석하는가와 별개로, 줄 끝이 문장을 끝내는 언어는 "다음 줄이 앞 식을 잇는가"를 판정해야 한다. 판정 위치에 따라 두 계열이 있다. JavaScript의 ASI(automatic semicolon insertion, ECMAScript 명세 "Automatic Semicolon Insertion" 절)는 parser 쪽 규칙이다. 줄바꿈 뒤의 토큰이 문법상 앞 문장을 이을 수 없을 때(그리고 `}` 앞, 입력 끝에서)만 세미콜론을 넣는다. 그래서 `.` · `(` · `[`로 시작하는 줄은 앞 줄에 붙는다. 예외가 restricted production이다: `return` · `throw` · `break` · `continue` 뒤와 후위 `++` · `--` 앞에는 문법이 "[no LineTerminator here]"를 박아 두어 줄바꿈이 곧 문장 끝이다(`return\nx`가 `return; x;`). Go(언어 명세 "Semicolons")는 lexer 쪽 규칙이다. 입력을 토큰으로 자를 때 줄의 마지막 토큰이 식별자 · 리터럴 · `break` `continue` `fallthrough` `return` · `++` `--` `)` `]` `}`이면 그 뒤에 세미콜론을 넣는다. 다음 줄을 보지 않으므로 메서드 체인의 `.`은 앞 줄 끝에 둬야 한다. Swift · Kotlin은 다음 줄의 선행 `.`을 잇는다.

Cyber 0.5.10은 "문장보다 깊게 들여 쓴 줄이 `.name` · `.?` · `.*` · `.!name` · `?.name`으로 시작하면 잇는다"를 골랐다(`docs/decisions/project_chain_continuation.md`). 근거는 블록이 `:` 뒤에서만 열린다는 사실이다. `:` 없이 더 깊게 들여 쓴 줄은 원래 'Unexpected indentation.' 오류였으므로, 깊이 조건 하나로 이어쓰기를 가려도 기존의 정상 프로그램과 충돌하지 않는다. 연산자로 시작하는 줄(`a\n    + b`)은 `-` · `*` · `&`가 단항으로도 읽혀 버렸다.

### 3.3 식 parsing: recursive descent, Pratt, precedence climbing

줄 잇기가 parser에 있으면 식 parser가 줄 경계를 직접 다뤄야 하므로, 식 parsing 알고리즘의 구조가 다음 문제가 된다. recursive descent는 비단말마다 함수 하나를 두는 하향식 parser로, 1960년대 Algol 컴파일러 전통에서 나왔다(특정 최초 문헌은 확인하지 못함). 이항 연산자를 우선순위 단계마다 함수 하나로 처리하면 단계 수만큼 호출이 깊어지므로, 두 가지 압축 기법이 나왔다.

- Pratt parsing(V. R. Pratt, "Top Down Operator Precedence", POPL 1973): 토큰마다 binding power와 두 처리 함수(nud: 앞에 올 때, led: 뒤에 올 때)를 붙인다.
- precedence climbing: 최소 우선순위를 인자로 넘기며 오른쪽 피연산자를 "더 강한 연산자가 이어지는 동안" 확장한다. Theodore Norvell의 웹 해설 "Parsing Expressions by Recursive Descent"(1999, 뒤에 여러 번 갱신)에 따르면 Martin Richards가 CPL · BCPL 컴파일러에서 처음 쓴 것으로 보이고(Richards & Whitby-Strevens, BCPL: the language and its compiler, 1979), Keith Clarke가 "The top-down parsing of expressions"(Research Report 383, Queen Mary College 컴퓨터과학과)에서 정당성 증명과 함께 기술했다. 이 보고서의 연도는 Norvell의 본문이 1985, 그가 보관한 PDF의 파일 이름이 1986이라 어긋나며, 원문은 보지 못했다. Richards와 Clarke는 이 방법에 이름을 붙이지 않았고 "precedence climbing"은 Norvell이 붙인 이름이다. Norvell은 뒤의 해설 "From Precedence Climbing to Pratt Parsing"(2016)에서 Andy Chu의 지적을 받아 precedence climbing을 Pratt parsing의 특수한 경우, Pratt parsing을 그 일반화로 정리한다(Chu는 둘이 같은 알고리즘이라고까지 말한다).

Cyber는 손으로 쓴 recursive descent 위에서 이항 연산자만 precedence climbing으로 묶는다(`src/parser.zig:4015` `parseRightExpr2`, 표는 `src/parser.zig:5915` `getBinOpPrecedence`). 접두 연산자와 후위 체인은 별도 함수 층에서 처리하므로 토큰마다 nud/led를 등록하는 Pratt의 구조는 아니다. "Pratt parser"라고 부르지 않는다.

### 3.4 우선순위 표의 계보

알고리즘과 별개로 표 자체에도 계보가 있다. C에서 `&` · `|`가 `==`보다 약한 것은 `&&` · `||`가 생기기 전의 유산이다. BCPL과 B에서 `&` · `|`는 보통 문맥에서는 비트 연산이고 `if` 같은 조건 문맥에서는 short-circuit 논리 연산으로 해석됐다. Ritchie는 "The Development of the C Language"(HOPL-II, 1993)에서 `&&` · `||`를 뒤늦게 넣은 것이 이 "infelicity"의 원인이라고 적었다. B의 `if (a==b & c)`를 C로 옮길 때 `&`를 `&&`로 바꾸기만 하면 되도록 `&`의 `==` 대비 우선순위를 그대로 두고 `&&`만 조금 떼어 놓았고, 지금 보면 `&`와 `==`의 순서를 바꾸는 편이 나았다는 것이다. 그래서 C에서 `x & 0xff == 0`은 `x & (0xff == 0)`이다. Python과 Rust는 이 유산을 버리고 비트 연산을 시프트 아래 · 비교 위에 둔다(`x & 0xff == 0`이 `(x & 0xff) == 0`).

Cyber는 0.5.7에서 그 순서로 정착했다: `**` > `*` `/` `%` > `+` `-` > `<<` `>>` > `&&` > `~` > `||` > 비교 > `not` > `and` > `or` > 범위(`docs/releases/0.5.7.md` "비트 연산 우선순위"). Cyber는 비트 AND를 `&&`, 비트 OR를 `||`, XOR를 `~`로 쓰고 논리 연산은 `and` · `or` · `not` 키워드로 쓰므로, C의 이름과 Python의 순서를 섞은 셈이다.

### 3.5 오류 복구와 IDE용 구문 트리

식이 줄을 넘을 수 있으면 오류 뒤에 어디서 다시 읽을지가 어려워진다. error recovery의 가장 단순한 형태인 panic mode는 오류 뒤 동기화 토큰(`;`, `}` 같은 것)까지 입력을 버리고 parsing을 잇는 방법으로, Aho · Sethi · Ullman의 Dragon Book(1986)이 phrase-level recovery · error production · global correction과 나란히 놓고 정리했다(용어의 최초 문헌은 확인하지 못함). IDE는 여기에 두 가지를 더 요구한다. 첫째, 불완전한 입력에서도 쓸 만한 트리. Roslyn은 불변 · 위치 없는 "green" 트리와 부모 · 절대 위치를 계산하는 일회용 "red" 파사드를 겹친 lossless syntax tree를 쓴다(Eric Lippert, "Persistence, façades and Roslyn's red-green trees", 블로그, 2012-06-08. green 노드는 부모 참조가 없고 절대 위치 대신 폭만 가지며, red 트리는 편집마다 버려진다). rust-analyzer는 같은 생각을 rowan 라이브러리로 옮겼고, A. Kladov는 "Resilient LL Parsing Tutorial"(블로그, 2023-05-21)에서 손으로 쓴 LL parser에 복구를 넣는 법을 정리했다. 둘째, 편집 단위의 재사용. incremental parsing(T. A. Wagner, S. L. Graham, "Efficient and Flexible Incremental Parsing", ACM TOPLAS 20(5), 1998)은 바뀐 부분만 다시 parse한다. tree-sitter(M. Brunsfeld, Strange Loop 2018 강연 "Tree-sitter - a new parsing system for programming tools")는 GLR parser 위에 incremental parsing과 오류 복구를 얹은 parser 생성기다.

Cyber는 CST를 두지 않았고 incremental parsing도 하지 않는다. AST 하나에 `ParseOptions.recover`를 달아 문장 단위로 재동기화하고(4.8절), 언어 서버는 문서가 바뀔 때마다 파일 전체를 다시 컴파일한다(`docs/specs/2026-11-12-lsp-design.md` 1절 "증분 분석과 질의 기반 재작성은 하지 않는다").

### 3.6 formatter

같은 parser를 쓰는 첫 번째 도구가 formatter다. D. C. Oppen("Prettyprinting", ACM TOPLAS 2(4), 1980)은 줄 너비 안에서 줄바꿈 위치를 고르는 선형 시간 알고리즘을 냈다. 함수형 쪽에서는 J. Hughes("The Design of a Pretty-printing Library", 1995)가 pretty printer를 combinator 대수로 설계했고, P. Wadler("A prettier printer", The Fun of Programming, 2003)가 그것을 더 작은 문서 대수(`text`, `line`, `nest`, `group`, `<>`)로 다시 짰다(Wadler 논문의 본문은 이번에 다시 열어 보지 못했고, Hughes와의 관계는 널리 알려진 서술을 따른다). Prettier 계열이 Wadler 쪽 계보다. 반대편 극단이 `gofmt`(Go와 함께 2009 공개)다: 선택지를 없애고 작성자의 줄바꿈은 대체로 존중한다. `zig fmt`는 AST를 순회해 다시 출력한다.

Cyber의 `cyber fmt`(0.4.6, `src/format.zig`)는 문서 대수도 AST 재출력도 아니다. 토큰과 주석을 위치순으로 다시 내보내고 AST는 줄의 역할과 연산자 위치를 판단하는 데만 쓰며, 결과를 다시 parse해 AST가 같은지 검증한다(4.9절, `docs/decisions/project_fmt.md` "구조"). 줄을 합치거나 나누지 않는다.

### 3.7 LSP

두 번째 도구가 언어 서버다. LSP(Language Server Protocol)는 Microsoft가 Visual Studio Code용으로 만든 프로토콜로, 2016년 6월 27일 Red Hat · Codenvy와 함께 표준화를 발표했다. 편집기 m개 × 언어 n개의 통합을 JSON-RPC 프로토콜 하나(m + n)로 줄인다. Cyber의 `cyber-lsp`는 libcyber 위의 별도 프로그램이고 컴파일러를 그대로 다시 쓴다(`docs/specs/2026-11-12-lsp-design.md` 2 · 3절, "A. 컴파일러 재사용").

## 4. Cyber의 메커니즘

### 4.1 파이프라인 지도

```
 .cy 소스(UTF-8)
   │  Tokenizer.tokenize           src/tokenizer.zig:695      [01]
   ▼
 Token[]  8바이트 × N, src.len/3 로 미리 잡음. indent · new_line 토큰 포함
   │  Parser.parse → parseRoot     src/parser.zig:158, 221   [01]
   ▼
 AST  청크마다 arena 하나. 노드 앞 1바이트가 NodeType. 위치는 소스 바이트 오프셋
   │  reserveChunkSyms             src/compiler.zig:2118      [02]
   ▼
 Sym 예약(선언 이름만)
   │  resolveChunkSyms             src/compiler.zig:2326      [02]
   ▼
 시그니처 · 필드 · 타입 별칭 해석, 템플릿 헤더
   │  sema_program(main 먼저)      src/sema.zig:817           [03]
   │  performChunkSema             src/compiler.zig:1253
   │  semaReachedFuncs(lazy body)  src/compiler.zig:1406
   ▼
 IR(src/ir.zig)
   │  bcgen.genAll                 src/bc_gen.zig:36          [04]
   ▼
 bytecode(main_chunk.buf)
   │  execBytecode                 src/vm.c:472               [05]
   ▼
 실행
```

같은 tokenizer · parser를 쓰는 소비자가 다섯이다(코드 판독, `rg 'parser.parse\('`).

| 소비자 | 호출 위치 | 옵션 | 결과의 쓰임 |
|---|---|---|---|
| 컴파일러 | `src/compiler.zig:1242` `performChunkParse` | `recover = Compiler.recover` | sema |
| `cyber fmt` · `cl_vm_format` | `src/format.zig:162` | `parseComments` | 줄 역할 판단과 검증 |
| `cyber-lsp` 개요 | `src/lsp/symbols.zig:169` | `recover = true` | documentSymbol, 구문 오류가 있어도 |
| 임베딩 `findType` | `src/vm.zig:992` | `parse_func_types` | 타입 문자열 해석 |
| `cy.parse` | `src/builtins/cy.zig:329` | `parseComments` | Cyber 코드에 AST 노출(`docs/gen-docs.cy` 등) |

`Compiler.compileInner`(`src/compiler.zig:902`)가 단계를 지휘한다. 0.4.2 이후의 변화는 "이유 · 변화" 칸에 적었다.

| 순서 | 줄 | 하는 일 | 이유 · 변화 |
|---|---|---|---|
| 0 | 565, 571 | `compile`: `compile_seq` 증가, JIT 백엔드 거절 | JIT · LLVM · C 백엔드는 삭제됐다(`project_direction.md`). 다만 `BackendLLVM => error.TODO` 분기(1116)는 남은 죽은 갈래다 |
| 1 | 914 | `reserveCoreTypes`(첫 컴파일만) | Zig 쪽 `bt.*` 상수와 타입 ID 순서를 맞춘다 |
| 2 | 917 | TODO 주석 "타입 · 시그니처 패스와 본문 패스를 나눌 것" | 0.4.2에서도 있던 주석. 본문은 0.5.10에서 lazy body로 분리됐지만 주석은 그대로다 |
| 3 | 929, 947 | main 청크와 core 청크를 `ensureModule`로 만든다(아직 parse 안 함) | 청크가 parse보다 먼저 존재해 순환 `use`가 가능하다 |
| 4 | 953 | `persist_main`이면 이전 main의 해석된 최상위 심볼을 별칭으로 다시 연결 | REPL · 세션. 실패한 eval의 심볼은 넘기지 않는다(F-05) |
| 5 | 1006 | core를 먼저 `loadBuiltinChunk` + `resolveChunkSyms` | sema가 `Option` · `str` 등 core 심볼을 캐시해 쓴다 |
| 6 | 1011 | `resolveCarriedTypes` · `semaCarriedFuncs` | 세션에서 실패한 컴파일이 남긴 인스턴스 정리(0.5.10 "고침"의 'Func already completed') |
| 7 | 1015-1020 | 청크 목록을 돌며 `loadChunk`(parse + 예약) → `resolveChunkSyms` | 루프 중에 `use`가 청크를 늘린다 |
| 8 | 1026 | 복구 모드에서 선언 오류가 있었으면 여기서 끝 | 반쯤 해석된 선언에 본문이 닿지 않게 |
| 9 | 1033-1045 | `main` 함수 검사 | |
| 10 | 1047-1053 | 숨은 `@program_init` · `@program_deinit` 예약과 IR 직접 생성 | AST가 없는 함수 |
| 11 | 1064, 1072 | `sema_program`: main을 먼저 sema해 템플릿을 펼친다. 복구 모드면 본문 단위로 재시도 | |
| 12 | 1078 | 새 청크마다 `performChunkSema` | 사용자 청크는 모든 본문, core · std는 lazy |
| 13 | 1099 | trait 구현 검사(`resolveImplFuncs`) | 모든 메서드가 정해진 뒤에야 "구현 안 함"을 말할 수 있다 |
| 14 | 1106 | `semaReachedFuncs`: 앞 단계에서 닿은 core · std 본문만 sema | 0.5.10 신설. `use os` + `print(1)`이 컴파일하는 함수 696 → 168개(`docs/releases/0.5.10.md`) |
| 15 | 1109 | `global_init.check`: 전역 초기화 순서 검사(F-88) | 0.4.x 신설 |
| 16 | 1119 | `bcgen.genAll` | `skip_codegen`(검증 전용 `cl_vm_validate`, LSP)이면 생략 |

프런트엔드는 `loadChunk`(`src/compiler.zig:2000`) 안에 있다: 로더 콜백으로 소스를 얻고(`pending_load_src`), `performChunkParse`(1219)가 parser를 부르고, `reserveChunkSyms`(2118)가 최상위 선언을 훑는다. `performChunkParse`의 두 콜백(1224 `parserReport`, 1230 `tokenizerReport`)이 parser · tokenizer 오류를 `Compiler.reports`의 `parse_err` · `token_err` 보고서로 만든다. 구문 오류가 하나라도 있으면 그 청크는 sema로 가지 않는다(1247 `if (res.has_error) return error.CompileError`).

### 4.2 Tokenizer

#### 토큰 표현

```zig
pub const Token = extern struct {        // src/tokenizer.zig:175
    // First 8 bits is the TokenType, last 24 bits is the start pos.
    head: u32,
    data: extern union { end: u32, indent: u32 },
};
```

토큰에는 텍스트가 없고 시작 · 끝 바이트 위치만 있다. 크기 8바이트, 정렬 4는 테스트가 고정한다(`src/tokenizer.zig:1212`). `TokenType`은 113개, 키워드는 42개다(같은 테스트). 0.4.2의 110 · 39에서 `fiber` · `suspend` · `spawn`이 늘었다.

시작 위치가 24비트라는 점은 0.4.2 문서에서 "추정"이었고 이번에 실행으로 확인했다(6.10절). `Token.init`은 `start_pos << 8`을 검사 없이 하므로(`src/tokenizer.zig:185`), 16 MiB(2^24)를 넘는 위치는 2^24로 나눈 나머지가 된다. 18 MiB 소스의 마지막 줄 오류가 13108번째 줄로 보고된다. `cyber fmt`는 이 한계를 알고 있어 `src.len >= 1 << 24`면 'Source is too large.'로 거절하지만(`src/format.zig:56`), 컴파일러 경로에는 그런 검사가 없다.

#### 배열 전체를 먼저 만든다

`tokenize`(`src/tokenizer.zig:695`)는 소스 전체를 토큰 배열로 만든 뒤 parser에 넘긴다. parser는 배열 위에서 `peek` · `advance` · `peekAhead`만 하고, 오류 복구(`resumePos`)와 체인 판정(`chainContinuation`)은 배열을 앞으로 미리 훑는다. 스트리밍 lexer가 아니라서 가능한 일이다. 0.5.10은 배열 용량을 `@max(511, src.len / 3)`로 미리 잡는다(699). 주석이 근거를 적었다: core.cy는 평균 3.8바이트, os.cy는 4.8바이트에 토큰 하나라서 3으로 나누면 거의 재할당이 없다. 이전에는 큰 모듈에서 배열이 자라며 복사 · 해제를 되풀이했고, ReleaseSafe의 해제 memset(0xaa)이 시작 시간의 약 2%였다(`docs/decisions/project_startup_compile_cost.md` 4번, 커밋 `c2fb6f3a`).

#### 들여쓰기: `indent` 토큰 하나, DEDENT 없음

줄 머리에서 `tokenizeIndentOne`(646)이 연속된 공백 또는 탭을 세어 `indent` 토큰 하나를 만든다. 탭이면 개수에 `0x80000000`을 OR해 종류를 같은 u32에 싣는다(`pushIndentToken`, 1182). 들여쓰기 0인 줄은 `indent` 토큰이 없다. 공백 뒤 탭처럼 섞이면 `indent` 토큰이 둘 연속으로 나오고, parser가 이를 'Can not mix tabs and spaces for indentation.'으로 거절한다(`src/parser.zig:285`).

#### 문자열 보간

`TokenizeState`(`src/tokenizer.zig:215`)는 `whitespace` · `token` · `stringt_part` · `stringt_expr` · `end` 다섯 상태와 `open_braces: u8`을 갖는 상태기계다. `%{` 안에서는 일반 토큰을 내되 `{`마다 `open_braces`를 올리고(341), 0일 때의 `}`가 템플릿 부분으로 돌아간다(349). 보간 안의 보간은 0.4.11부터 전용 오류로 거절된다('An interpolated string can not ...', `docs/releases/0.4.11.md`).

#### 숫자

자릿수 구분자 `_`(0.4.6)는 tokenizer만 바꿨다. `_`는 앞이 숫자이고 바로 뒤도 같은 진법의 숫자일 때만 구분자다(`isDigitSeparator`, `src/tokenizer.zig:1021`). 값 변환은 원래 `_`를 건너뛰었다. 그래서 `1_`는 `1`과 `_` 두 토큰, `0x_ff`는 `0x` 뒤의 `_ff`가 따로 식별자 토큰이 되어 parser 단계의 오류가 되고, `1e_5`만 tokenizer 오류('Expected number.')다(6.6절). 세 문구 모두 구분자 규칙을 말하지 않는다.

#### `ignoreErrors`

`ignoreErrors`가 켜지면 tokenizer는 오류 대신 `err` 토큰을 내고 계속한다(`src/tokenizer.zig:249`). 필드 주석은 "syntax highlighting"을 말하지만 0.5.10에서 이 필드를 켜는 곳은 tokenizer 자신의 테스트뿐이다(`rg ignoreErrors src`). `src/lsp/assist.zig:176`은 rename에서 일부러 쓰지 않는다고 주석을 달았다.

### 4.3 블록: parser가 정하는 off-side rule

parser 쪽 규칙은 세 함수가 나눠 갖는다(코드 판독).

- `parseFirstChildIndent`(`src/parser.zig:515`): `:` 뒤 줄바꿈 다음의 첫 줄 indent가 부모보다 깊어야 블록이 열린다. 아니면 'Block requires an indented child statement. Use the `pass` statement as a placeholder.'
- `parseBodyStatements`(398): 첫 문장의 indent가 그 블록의 `reqIndent`가 되고, `cur_indent`를 그 값으로 바꾼 채 문장을 읽는다. 끝나면 `defer`로 되돌린다. 0.5.6부터 `list_depth`(괄호 · 리터럴 중첩 수)도 0으로 되돌린다(403-405): 들여쓴 본문의 문장은 바깥 괄호에 묶이지 않는다.
- `consumeNextLineIndent`(270): 다음 줄 indent가 `reqIndent`와 같으면 같은 블록의 다음 문장(true), 같은 종류인데 다르면 블록 끝(false). 더 깊은 줄은 호출자가 'Unexpected indentation.'으로 거절한다.

블록은 `:` 뒤에서만 열린다. `:` 뒤가 줄바꿈이 아니면 문장 하나만 읽는 한 줄 블록이다(`parseSingleOrIndentedBodyStmts`, 379). 그래서 `if x < 0: return 'neg'`와 `else x == 0: return 'zero'`가 가능하다(6.2절). `else if`는 없고 `else cond:`로 쓴다. 0.5.x는 이 실수에 고치는 법을 말한다: 'Expected a condition or `:`. Write `else cond:`, not `else if cond:`.'(2172, 6.12절).

탭과 공백의 종류 비교는 `res ^ req < 0x80000000`(최상위 비트가 같은가)로 한다. 여기서 버그를 찾았다(6.3절). 블록이 공백으로 시작했는데 다음 문장이 탭이면 'Expected tabs for indentation.', 반대면 'Expected spaces for indentation.'이 나온다. 뜻과 거꾸로다. `consumeNextLineIndent`(301-305)가 기대값 `req_indent`가 아니라 찾은 값 `res`의 탭 비트로 문구를 고르기 때문이다. 같은 검사를 하는 `parseFirstChildIndent`(527)는 `fromIndent`(기대값)를 보므로 맞다. 저장소 테스트 `src/test/syntax/change_to_tabs_error.cy`는 블록 첫 줄 경로만 검사해서 이 차이를 잡지 못한다.

### 4.4 줄 잇기

줄 끝이 문장을 끝낸다(`consumeNewLineOrEnd`, `src/parser.zig:3567`). 줄을 넘기는 경로는 네 가지다.

1. 연산자 · 키워드로 끝나는 줄: `parseRightExpr`(4001)가 연산자 뒤 `new_line`과 `indent`를 건너뛴다. 이 규칙은 tokenizer가 아니라 parser에 있다.
2. 괄호 · 리터럴 안: 여는 괄호 · 쉼표 · 연산자 뒤에서 끊는다. 0.5.10에서 매뉴얼이 "괄호 안의 어떤 토큰이든"을 이 실제 규칙으로 고쳤다. `(1\n    + 2)`는 'Expected `)`.'다(6.5절).
3. 호출 인자 안의 줄 끝은 인자 구분자다: `add(1\n    2)`가 `add(1, 2)`다(6.5절, `docs/docs.md` Statements 절). Python · JS · tree-sitter 문법(괄호 안 줄 끝 = 공백)과 다르다.
4. 0.5.10의 체인 잇기. `parseTightTermWithLeft`(4214)의 후위 루프가 `new_line`을 만나면 `chainContinuation`(4176)을 묻는다.

```zig
// src/parser.zig:4176 (발췌)
fn chainContinuation(self: *Parser) ?u32 {
    // 빈 줄 · indent 토큰을 건너뛰며 마지막 줄의 indent를 res에 남긴다
    ...
    const block = @max(self.cur_indent & 0x7fffffff, self.case_indent & 0x7fffffff);
    if (self.cur_indent != 0 and res ^ self.cur_indent >= 0x80000000) return null;
    if (res & 0x7fffffff <= block) return null;
    if (!self.chainTokenAt(i)) return null;
    return i;
}
```

판정은 세 조건이다. (a) 그 줄의 indent가 현재 블록의 문장 깊이와 `switch` case 깊이보다 깊다. (b) 탭/공백 종류가 같다. (c) 첫 토큰이 체인 토큰이다(`chainTokenAt`, 4202: `.?` · `.*` · `.!`, 바로 뒤에 공백 없이 토큰이 붙은 `.`, 바로 뒤에 `.`이 붙은 `?`). 주석은 토큰이 아니라서 따로 처리할 것이 없고, 빈 줄은 루프가 건너뛴다. 타입 자리(`config.type_spec`, `in_type_args`)에서는 잇지 않는다.

조건 (a)의 `case_indent`는 리뷰에서 들어왔다. `parseSwitch`는 `cur_indent`를 case 깊이로 옮기지 않는데, 옮기면 `parseElseStmt` · `parseForElse`의 깊이 비교가 case 깊이의 `else:`를 자기 것으로 볼 수 있어서 별도 필드를 두었다(`project_chain_continuation.md` "리뷰에서 고친 것"). 이 결정 하나가 parser 상태를 하나 늘렸다는 점이 parser 주도 layout의 비용을 잘 보여 준다.

같은 깊이의 `.name` 줄은 체인이 아니라 새 문장이다. 새 문장 `.to_upper()`는 dot literal 호출로 parse되고, 오류는 sema에서 'Can not infer symbol from `.to_upper`.'로 난다(6.4절). 덜 들여 쓴 줄만 parser가 체인 규칙을 설명하는 문구를 낸다(`consumeRootEnd`, 437: 'Unexpected indentation. A line that continues a chain with `.name` is indented deeper than the statement it continues.').

깨진 것은 하나다: 호출 인자에서 줄 끝을 인자 구분으로 쓴 `f(.red\n    .green)`이 이제 `f(.red.green)`이다. 저장소의 `.cy`에서 `.`으로 시작하는 줄은 0개였다(결정 문서 4번).

### 4.5 식: 세 층과 precedence climbing

식 parsing은 세 층이다(코드 판독).

1. `parseTermExpr`(`src/parser.zig:4988`): 접두 형태. `as[T] x`, `move x`, `not x`, `if (c) a else b`, `fn` 람다, `(...)` 묶음, `|x|` 추론 람다, 앞이 빈 범위 `..end`, 첫 식 자리의 `switch`.
2. `parseTightTermLeft`(4499) · `parseTightTermWithLeft`(4214): 리터럴, 접두 연산자(`^` `&` `*` `-` `~` `!` `?` `%`), 후위 체인 루프(`.name`, `!`, `.!name`, `.?`, `.*`, `?.`, `[...]`, `{...}`, `(...)`, 그리고 위의 체인 잇기).
3. `parseExprWithLeft`(5111): 왼쪽 항을 받아 이항 연산자를 왼쪽으로 접는 바깥 루프. 오른쪽 항은 `parseRightExpr` → `parseRightExpr2`가 "다음 연산자가 지금 연산자보다 엄격히 강한 동안" 오른쪽으로 확장한다.

```zig
// src/parser.zig:4015 parseRightExpr2 (요약)
const op_prec = getBinOpPrecedence(left_op);
if (getBinOpPrecedence(rightOp) > op_prec) {          // 오른쪽으로 파고든다
    next_right = parseRightExpr(rightOp);             // 재귀: rightOp보다 강한 것들을 묶음
    left = binExpr(right_id, rightOp, next_right);
    while (getBinOpPrecedence(peek) > op_prec) {      // 같은 오른쪽 안에서 왼쪽으로 접는다
        left = binExpr(left, op2, parseRightExpr(op2));
    }
}
```

이것은 Clarke식 precedence climbing을 "최소 우선순위 인자" 대신 "왼쪽 연산자"로 매개화한 변형이다. 비교가 `>`(엄격)라서 같은 우선순위는 모두 왼쪽 결합이고, `**`도 예외가 아니다: `2 ** 3 ** 2`는 64다(Python · JS는 512). 0.4.6의 수정은 안쪽 `while`의 비교 대상이었다. 고치기 전에는 두 번째 이후 연산자를 첫 연산자의 우선순위로 읽어 `26 == 2 * 3 + 4 * 5`가 `false`였다(`((2 * 3) + 4) * 5`). 0.4.12의 F-154는 다른 층의 버그였다. `(` 묶음이 `parseExprWithLeft`를 불러 그 뒤의 연산자를 모두 가져갔다(`a - (b) / 2 + 1`이 `a - ((b) / 2 + 1)`). 지금은 묶음을 term으로 끝내고 바깥이 연산자를 잇는다(5091의 주석).

현재 표(`getBinOpPrecedence`, 5915).

| 값 | 연산자 | 이력 |
|---|---|---|
| 11 | `**` | |
| 10 | `*` `/` `%` | |
| 9 | `+` `-` | |
| 8 | `<<` `>>` | 0.5.3: 최상위에서 `+` `-` 아래로 |
| 7 | `&&`(비트 AND) | 0.5.7: 시프트 아래로, 셋을 다른 단계로 |
| 6 | `~`(XOR) | 0.5.7 |
| 5 | `\|\|`(비트 OR, error set 합) | 0.5.7 |
| 4 | `.cast` | parser가 만드는 일이 없는 죽은 값(`as`는 접두 `as[T] x`) |
| 3 | 비교 6종 | |
| (2와 3 사이) | `not` | 0.4.11: `parseTermExpr`의 `not_k`가 `parseRightExpr2(.and_op, term)`을 부른다(5026). `and`보다 강한 것만 흡수 |
| 2 | `and` | |
| 1 | `or` | |
| 0 | 범위 `..` `..=` `..>` | |

`?else` · `!else`는 표에 없다. `parseExprWithLeft`가 따로 처리하고 오른쪽이 식의 나머지를 모두 가진다(`docs/docs.md` 연산자 표). 0.5.5부터 `A || B!T`는 `A || (B!T)`로 읽힐 모호함 때문에 parser가 거절한다(5139).

복합 대입은 토큰이 아니다. tokenizer에 `+=`가 없고, `parseExprWithLeft`가 `+ - * / ~ || && << >>` 뒤에 `=`가 오면 멈추며(5130), 문장 parser가 두 토큰을 `op_assign_stmt`로 묶는다(5770). 그래서 `a + = 2`가 `a += 2`와 같고, `%` · `**`는 그 목록에 없어 `a %= 3`, `a **= 2`가 'Expected right operand.'다(6.8절, 0.4.2 이후 그대로).

### 4.6 리터럴과 이름

- symbol 리터럴은 0.4.7에 `@usd`에서 `symbol.usd`로 바뀌었다. 이것은 lexer · parser의 리터럴이 아니다. parser에게 `symbol.usd`는 보통의 `accessExpr`이고, sema가 왼쪽이 `symbol` 타입 심볼이면 리터럴로 바꾼다(`src/sema_access.zig:692`, `error.Name`과 같은 경로). 옛 `@usd`는 tokenizer가 여전히 `at_ident`로 읽고 sema가 고치는 법을 말한다('Undeclared `@usd`. A symbol literal is written `symbol.usd`.', `src/sema_lit.zig:872`). 문법을 늘리지 않고 이름 해석으로 리터럴 꼴을 얻은 선택이다. 대가는 `symbol`이라는 이름의 지역 변수가 타입을 가린다는 점이다(`docs/releases/0.4.7.md`).
- dot literal(`.red`)은 `.`과 이름이 붙어 있어야 한다(0.4.6). parser가 `.`부터 이름 끝까지를 원문으로 잡아 공백이 값에 들어갔기 때문이다. 지금 문구는 'Expected the name right after `.`.'(4518).
- 키워드 처리는 여전히 고르지 않다. `struct := 1`, `void := 1`은 통과하고 `scope := 1`은 'Unknown token: scope_k', `spawn := 1`은 'Expected a function call after `spawn`.'이다(6.7절). `parseTightTermLeft`가 `struct_k` · `void_k`를 식 자리에서 이름처럼 받기 때문이다(코드 판독). 0.4.2의 F-78이 지적한 그대로 남아 있다.

### 4.7 AST

노드는 arena에서 `[패딩 7바이트][NodeType 1바이트][NodeData(t)]`로 할당되고 노드 포인터는 페이로드 시작을 가리킨다(`Ast.newEmptyNode`, `src/ast.zig:1969`). `Node.type()`은 `p - 1`의 바이트를 읽는다(1120). `cast`는 `cy.Trace` 빌드에서만 태그를 검사한다(1136). 노드 ID나 풀은 없고, 청크의 AST는 arena 하나에 몰려 `clearNodes`(1951)로 한꺼번에 비워진다. `NodeType`은 0.4.2의 120개에서 128개가 됐다(`fiber_expr`, `suspend_stmt`, `opt_chain`, `error_union` 등).

위치는 노드마다 소스 바이트 오프셋 하나다. 줄 · 열은 저장하지 않고, 필요할 때 `computeLinePos`(2025)가 소스를 처음부터 훑어 `\n`을 센다. 열은 바이트 단위다. 오류 출력의 캐럿은 공백을 바이트 수만큼, `~`를 코드포인트 수만큼 찍는다(`src/debug.zig:398`, 406). 한글이 앞에 있으면 캐럿이 밀린다(6.11절, 0.4.2 그대로).

`cy.parse`는 Zig 노드의 태그 바이트를 그대로 `cy.cy`의 `Node.Tag`로 읽는다(`src/builtins/cy.cy:669`). 두 열거의 순서가 같아야 한다. `c2e4dbd0`에서 두 목록은 128개로 이름이 순서대로 대응한다(스크립트로 비교, `ex/01/zig_nodes.txt` · `cy_nodes.txt`). 이 대응을 검사하는 테스트는 여전히 찾지 못했다.

parser에는 0.3 동적 언어 시절의 흔적이 하나 남아 있다. `parseTightTermLeft`의 `.ident` 갈래는 식별자를 만날 때마다 `isVarDeclaredFromScope`를 묻고 `deps` 해시맵에 넣는데(4507-4508), `Block.vars`에 이름을 넣는 코드는 주석 처리돼 있어(2073, 5787) 검사는 항상 거짓이고, `ResultView.deps`를 읽는 곳은 저장소에 없다(코드 판독, `rg deps`). 식별자 항마다 해시 삽입 하나가 버려진다. 시간을 재지는 않았다.

### 4.8 오류 보고와 복구

parser의 모든 오류는 `reportErrorAtSrc`(`src/parser.zig:3544`)를 지난다. 기본 모드에서는 보고서 하나를 남기고 `error.ParseError`로 parse 전체를 풀어 낸다. CLI의 계약은 0.4.2와 같이 "오류 하나"다(6.9절).

0.4.15에서 복구 모드가 들어왔다(`docs/specs/2026-11-12-lsp-design.md` 13절). `ParseOptions.recover`(45)가 켜지면:

- 동기화 단위는 문장이다. `parseStatementOrRecover`(454)가 실패한 문장을 트리에서 빼고, 그 문장이 연 block을 내리고(오류 경로에서는 `popBlock`이 불리지 않으므로), `resumePos`(482)가 고른 줄에서 다시 읽는다.
- `resumePos`는 실패한 문장 뒤에서 처음으로 (a) 본문보다 덜 들여 쓴 줄, 또는 (b) 본문과 같은 깊이이면서 오류 위치 이후인 줄을 고른다. 더 깊은 줄은 실패한 문장의 것으로 본다. panic mode의 동기화 토큰 자리에 들여쓰기 깊이를 쓴 셈이다.
- 같은 위치에서 다시 실패하면 보고서를 만들지 않는다(`last_error_pos`). 상한은 100개(`max_recover_errors`, 57).
- 문장이 모두 실패한 본문에는 `pass`를 넣는다(430). AST의 불변식 "본문은 비지 않는다"(`Node.end`가 기댄다)를 지키기 위해서다.
- 구문 오류가 하나라도 있으면 sema를 돌리지 않는다. 부분 트리로 검사하면 빠진 선언 때문에 가짜 'Undeclared'가 난다.
- 토큰 오류는 tokenizer가 멈추므로 여전히 하나다.

한계는 식이 줄을 넘을 수 있다는 문법 자체에서 온다. `return 1 +` 뒤의 빈 줄과 `fn g() -> int:`는 연산자 뒤 줄 잇기로 `1 + fn g...`이 되고, 오류는 `fn` 뒤에서 'Expected open parenthesis.'로 난다(6.9절). 같은 구조의 함정이 Python에는 없다(Python lexer는 괄호 밖의 줄 끝을 항상 NEWLINE으로 낸다).

복구 모드는 CLI에서 켤 수 없다. `cl_vm_set_error_recovery`(`src/lib.zig:723`)를 부르는 호스트와 `cyber-lsp`만 쓴다.

0.4.x 후반의 큰 흐름 하나는 오류 문구가 고치는 법을 말하게 된 것이다. parser 안에만도 '`#`은 주석이 아니다'(`checkPoundComment`, 3556: 'A comment starts with `--`, not `#`.'), '`!else`는 붙여 쓴다'(3580), `else if`(2172), `A || B!T`(5139), `?.` 대입(5748)이 있다. "모델이 쓰는 스크립트도 기준"(`project_direction.md` 설계 원칙 6)이 프런트엔드에 남긴 자국이다.

### 4.9 parser를 공유하는 도구들

#### `cyber fmt`

`format.format`(`src/format.zig:54`)의 구조(`docs/decisions/project_fmt.md` "구조"):

1. 소스를 다시 토큰화해 토큰과 주석을 위치순 atom 목록으로 만든다(`collectAtoms`, 473). 문자열 템플릿은 atom 하나로 복사한다.
2. AST 순회(`walk`, 629)는 줄의 역할(블록 자식 · 같은 수준 · 이어지는 줄), 이항 · 단항 연산자 위치만 기록한다. 순회는 `@typeInfo(NodeData(t))`의 필드를 comptime으로 훑어 일반화했다. 노드 타입이 늘어도 대개 formatter를 고칠 필요가 없다.
3. 토큰 사이 공백은 `spacing`(1007) 한 함수가 정한다. 공백을 없앨 때 두 토큰이 다른 토큰으로 붙지 않는지 본다(`- -x`가 주석 `--x`가 되면 안 된다).
4. 결과를 다시 parse해 원본과 AST(위치 제외) · 주석 목록을 비교한다(`Comparer`, 1135). 다르면 `VerifyError`로 아무것도 쓰지 않는다.

이 설계는 formatter가 "토큰을 잃거나 순서를 바꿀 수 없다"를 구조로 보장하고, 남은 위험(공백만 바꿨는데 뜻이 바뀌는 경우, 예: `a [1]` 대 `a[1]`, `- -x`)은 검증 단계가 잡는다. 대가는 Wadler식 줄 재배치가 원리적으로 불가능하다는 것이다. 체인 잇기(0.5.10)는 formatter를 고치지 않았다: 토큰을 다시 내보내는 방식이라 이어진 줄은 문장에 대한 상대 들여쓰기를 유지한다(6.13절).

#### `cyber-lsp`

`docs/specs/2026-11-12-lsp-design.md`의 결정: 컴파일러를 재사용하고(진단이 `cyber` 실행 결과와 같고 버전이 함께 잠긴다), full sync(`change: 1`)로 받아 150 ms 디바운스(`src/lsp_main.zig:23`) 뒤 문서 전체를 다시 컴파일한다. 검사 1회는 ReleaseFast에서 약 5 ms였다(같은 문서 P1절, 작성 당시 측정). 근거는 "파일이 스크립트 크기"라는 용도 가정이다: RLS식 재사용의 약점(느림)은 작고, zls식 이중 구현의 약점(불일치)은 compile-time 평가 때문에 크다(같은 문서 4절).

completion은 parser에 불완전한 식 노드를 넣지 않고, 서버가 커서 둘레를 글자 수준으로 보정한 사본을 컴파일하는 방식이다(`src/lsp/complete.zig`). 체인 잇기 줄에서는 `.`의 receiver를 앞 코드 줄 끝에서 찾는다(`chainReceiverEnd`, 144).

#### tree-sitter 문법

`exts/tree-sitter/grammar.js`(1006줄)와 외부 scanner `src/scanner.c`(161줄)는 컴파일러와 별개인 두 번째 문법이다(`docs/decisions/project_tree_sitter.md`). scanner는 Python처럼 indent 너비 스택(`Array(uint16_t)`)을 갖고 NEWLINE · INDENT · DEDENT를 내며, 괄호 안 줄 끝은 공백으로 본다. 컴파일러 parser는 스택도 DEDENT도 없고 호출 인자 안의 줄 끝을 인자 구분자로 쓴다. 두 구현의 블록 모델이 다르다는 뜻이고, `project_tree_sitter.md`가 "컴파일러 파서와 다른 점"으로 이 차이를 적어 두었다. 우선순위 표는 `PREC` 상수로 손으로 맞추고("mirrors `getBinOpPrecedence`", grammar.js 13행), 0.5.7은 저장소 `.cy` 1242개를 옛 · 새 문법으로 parse해 뜻이 바뀐 파일을 찾는 데 이 문법을 썼다(`docs/releases/0.5.7.md` 확인 절). 체인 잇기도 scanner가 같은 조건의 줄에서 NEWLINE · INDENT를 내지 않는 식으로 따로 구현했다. 문법 변경마다 컴파일러 · tree-sitter · cyber.nvim(별도 저장소로 sync) 세 곳을 고치는 비용이 릴리스 노트마다 "편집기" 절로 남아 있다.

## 5. 소스 읽기 지도

줄 번호는 `c2e4dbd0` 기준이다.

| 순서 | 위치 | 볼 것 |
|---|---|---|
| 1 | `src/compiler.zig:565` `compile`, `:902` `compileInner` | 4.1절 표를 옆에 두고 단계 순서 |
| 2 | `src/compiler.zig:2000` `loadChunk`, `:1219` `performChunkParse`, `:2118` `reserveChunkSyms` | 프런트엔드가 끼는 자리, 오류 콜백 |
| 3 | `src/tokenizer.zig:7` `keywords`, `:57` `TokenType`, `:175` `Token`, `:1212` 크기 테스트 | 토큰 표현, 24비트 위치 |
| 4 | `src/tokenizer.zig:695` `tokenize`, `:646` `tokenizeIndentOne`, `:321` `tokenizeOne`, `:763` `tokenizeStringOne`, `:1021` `isDigitSeparator` | 배열 선할당, indent 토큰, 보간, 구분자 |
| 5 | `src/parser.zig:158` `parse`, `:221` `parseRoot`, `:270` `consumeNextLineIndent`, `:398` `parseBodyStatements`, `:515` `parseFirstChildIndent` | parser 주도 layout. 301-305와 527의 문구 선택 차이 |
| 6 | `src/parser.zig:4176` `chainContinuation`, `:4202` `chainTokenAt`, `:437` `consumeRootEnd` | 0.5.10 체인 잇기 |
| 7 | `src/parser.zig:4988` `parseTermExpr`, `:4214` `parseTightTermWithLeft`, `:5111` `parseExprWithLeft`, `:4001` `parseRightExpr`, `:4015` `parseRightExpr2`, `:5915` `getBinOpPrecedence` | 식의 세 층과 precedence climbing |
| 8 | `src/parser.zig:3340` `parseStatement`, `:5676` `parseExprOrAssignStatement` | 문장 디스패치, `=` · `:=` · `op=` |
| 9 | `src/parser.zig:454` `parseStatementOrRecover`, `:470` `recoverAt`, `:482` `resumePos`, `:3544` `reportErrorAtSrc` | 복구 모드 |
| 10 | `src/ast.zig:9` `NodeType`, `:979` `NodeData`, `:1117` `Node`, `:1969` `newEmptyNode`, `:2025` `computeLinePos` | 노드 배치와 위치 |
| 11 | `src/format.zig:54` `format`, `:473` `collectAtoms`, `:629` `walk`, `:1007` `spacing`, `:1135` `Comparer` | 토큰 기반 formatter와 검증 |
| 12 | `src/lsp_main.zig`, `src/lsp/server.zig:515` `onDidChange`, `src/lsp/symbols.zig:169`, `src/lsp/complete.zig:144` | full sync, 복구 parse, 체인 receiver |
| 13 | `exts/tree-sitter/grammar.js`, `exts/tree-sitter/src/scanner.c` | 두 번째 문법과 indent 스택 |
| 14 | `src/builtins/cy.cy:53` `Node`, `:669` `ZNode.type`, `:1207` `parse` | Cyber 쪽 AST 노출과 순서 결합 |

문법 규칙을 테스트로 보려면 `src/test/syntax/`(특히 `wrap_chain.cy`, `wrap_chain_case_error.cy`, `wrap_chain_indent_error.cy`, `change_to_tabs_error.cy`, `tabs_spaces_error.cy`)와 `src/test/core/op_precedence.cy`, lib 테스트 `src/lib_test/format.zig`, 서버 테스트 `src/lsp/test.zig`를 본다.

## 6. 실험

예제는 `/private/tmp/claude-501/s/457574095766/scratchpad/ex/01/`에 있다. 각 파일을 macOS 바이너리와 Linux 바이너리(Docker alpine)로 실행했다. 출력 속 예제 폴더 경로는 `<dir>/`로 줄였다(macOS는 절대 경로, Linux 컨테이너는 `/w/`가 찍힌다. 그 밖의 차이는 각 절에 적었다). 따로 적지 않으면 두 플랫폼의 출력은 바이트 단위로 같았다.

### 6.1 파이프라인 끝: `cyber compile`의 bytecode 덤프

```cy
-- e01_pipeline.cy
fn sq(x int) -> int:
    return x * x
print(sq(7))
```

`cyber compile e01_pipeline.cy`는 1803줄을 낸다. 머리와 사용자 청크 부분 발췌:

```text
Bytecode:
--chunk0 <dir>/e01_pipeline.cy:
0:0 .nop32: 
--1 `fn @program_init`
0:3 .chk_stk: ret=0, frame=14
0:6 .const_64: %4 = 6211844718272
...
--start
...
0:126 .const_16s: %2 = 7
0:129 .mul_ovf: %1 = %2 * %2 i64
...
--0 `fn sq`
0:188 .chk_stk: ret=1, frame=6
0:191 .mul_ovf: %0 = %5 * %5 i64
0:196 .ret: 
```

끝의 청크 요약:

```text
chunk0 <dir>/e01_pipeline.cy:
  syms: 4
  funcs: 6
...
chunk1 core:
  syms: 1064
  funcs: 411
...
chunk2 meta:
  syms: 200
  funcs: 63
```

읽을 것:

- 청크 번호는 `ensureModule` 순서다. main이 0, core가 1, core가 끌어온 meta가 2다(4.1절 표 3 · 5단계).
- 숨은 `@program_init` · `@program_deinit`이 사용자 함수보다 먼저 나온다(4.1절 표 10단계). `--start`가 main 블록이다.
- `sq(7)`은 호출되지 않고 main 안에 펼쳐졌다(`0:129 .mul_ovf`). bytecode 인라인은 04장이다. 곱셈은 0.5.0부터 overflow 검사 명령(`mul_ovf`)이다.
- 덤프 전체의 함수 머리(`--N \`fn`)는 112개다. core의 `funcs: 411`은 심볼 수이고, 0.5.10의 lazy body 때문에 생성된 본문은 그보다 훨씬 적다(03장).
- 플랫폼 차이: 두 덤프는 `.const_64`의 값 세 줄만 다르다(`6211844718272` 대 `6290919931808`). 프로세스 안의 주소가 상수로 bytecode에 박힌다는 뜻이다. 이 bytecode는 그대로 직렬화 · 캐시할 수 없다(코드 생성 쪽 논의는 04장).

### 6.2 블록과 한 줄 블록, 연산자 뒤 줄 잇기

```cy
-- e02_blocks.cy
fn sign(x int) -> str:
    if x < 0: return 'neg'
    else x == 0: return 'zero'
    return 'pos'

total := 1 +
    2 +
    3
xs := []int{
    10,
    20,
}
print(sign(-3))
print(sign(0))
print(total)
print(xs.len())
```

```text
neg
zero
6
2
```

### 6.3 탭 · 공백 오류 문구가 뒤집혀 있다

공백 4칸 블록 안에서 셋째 줄만 탭이다(`e02b_tabs.cy`: `fn f() -> int:` / 공백 4칸 `x := 1` / 탭 `return x` / `print(f())`).

```text
ParseError: Expected tabs for indentation.

<dir>/e02b_tabs.cy:3:2:
	return x
 ^
```

반대로 탭 블록 안의 공백 줄(`e02c_tabs_rev.cy`):

```text
ParseError: Expected spaces for indentation.

<dir>/e02c_tabs_rev.cy:3:5:
    return x
    ^
```

둘 다 기대한 종류가 아니라 찾은 종류를 "Expected"로 말한다. 원인은 4.3절(`src/parser.zig:301-305`가 `res`의 탭 비트를 본다). 블록 첫 줄에서 종류가 바뀌는 경우는 `parseFirstChildIndent`가 맞는 문구를 낸다(`src/test/syntax/change_to_tabs_error.cy`의 기대값 'Expected spaces for indentation.').

### 6.4 0.5.10의 체인 잇기

```cy
-- e03_chain.cy
type Policy:
    cap   int
    tries int

fn Policy :: base(n int) -> Policy:
    return {cap = n, tries = 1}

fn (&Policy) with_cap(n int) -> Policy:
    return {cap = n, tries = self.tries}

fn (&Policy) times(n int) -> Policy:
    return {cap = self.cap, tries = n}

p := Policy.base(100)
    .with_cap(5000)   -- a comment at the end of a line

    -- a comment line between
    .times(5)
print('%{p.cap} %{p.tries}')

-- The chain binds to the term before it: 1 + (s.len()).
s := 'abc'
n := 1 + s
    .len()
print(n)

o := ?str('cyber')
m := o
    ?.len()
print(m.?)
```

```text
5000 5
4
5
```

`1 + s\n    .len()`이 4인 것은 이어진 줄이 줄 끝 바로 앞의 항(`s`)에 붙기 때문이다(`(1 + s).len()`이 아니다).

경계 세 가지:

```cy
-- e04_chain_shallow.cy: 문장보다 얕게 들여 쓴 체인 줄
fn f() -> str:
    s := 'abc'
        .to_upper()
    t := s
  .to_lower()
    return t
print(f())
```

```text
ParseError: Unexpected indentation. A line that continues a chain with `.name` is indented deeper than the statement it continues.

<dir>/e04_chain_shallow.cy:5:3:
  .to_lower()
  ^
```

```cy
-- e05b_chain_stmt_depth.cy: 문장과 같은 깊이의 체인 줄
fn f() -> str:
    s := 'abc'
    .to_upper()
    return s
print(f())
```

```text
CompileError: Can not infer symbol from `.to_upper`.

<dir>/e05b_chain_stmt_depth.cy:3:5:
    .to_upper()
    ^~~~~~~~~
```

최상위(`s := 'abc'` 다음 줄 0칸 `.to_upper()`, `e05c_chain_top.cy`)도 같은 CompileError다. 같은 깊이의 줄은 새 문장(dot literal 호출)으로 parse되고, 오류는 sema가 낸다. 문구는 체인 규칙을 말하지 않는다.

```cy
-- e05_chain_switch.cy: case와 같은 깊이의 체인 줄 (src/test/syntax/wrap_chain_case_error.cy와 같은 꼴)
fn f(x int) -> int:
    switch x:
        case 1:
            return 0
        case 2: return 'ab'
        .len()
        else:
            return 0
print(f(2))
```

```text
ParseError: Expected case or else block.

<dir>/e05_chain_switch.cy:6:9:
        .len()
        ^
```

### 6.5 괄호 안의 줄 끝

```cy
-- e06_call_newline.cy
fn add(a int, b int) -> int:
    return a + b

print(add(1,
    2))
print(add(1
    2))
```

```text
3
3
```

호출 인자 안의 줄 끝이 쉼표 역할을 한다. 반면 묶음 괄호 안에서 연산자로 시작하는 줄은 잇지 않는다.

```cy
-- e06b_paren_wrap.cy
x := (1
    + 2)
print(x)
```

```text
ParseError: Expected `)`.

<dir>/e06b_paren_wrap.cy:1:8:
x := (1
       ^
```

### 6.6 리터럴

```cy
-- e08_literals.cy
print(100_000)
print(0xff_ff)
print(0b1111_0000)
print(1_000.000_5)
print(1_000u)
c := symbol.usd
print(c == symbol.usd)
print(c)
print(c.name())
print(a'x')
print(u'🐶')
```

```text
100000
65535
240
1000.0005
1000
true
symbol.usd
usd
120
128054
```

구분자 · 리터럴 오류(파일마다 한 줄):

| 파일 · 소스 | 첫 줄 | 위치 |
|---|---|---|
| `e09a`: `x := 1_` | 'ParseError: Expected end of line or file. Got underscore.' | 1:7 |
| `e09b`: `x := 0x_ff` | 'ParseError: Expected end of line or file. Got ident.' | 1:8 |
| `e09c`: `x := 1e_5` | 'TokenError: Expected number.' | 1:8 |
| `e09d`: `print(@usd)` | 'CompileError: Undeclared `@usd`. A symbol literal is written `symbol.usd`.' | 1:7 |
| `e09e`: `var x E = .  a` | 'ParseError: Expected the name right after `.`.' | 3:11 |

앞의 둘은 tokenizer가 `_`를 구분자로 보지 않아 토큰이 쪼개진 결과이고, 문구가 원인을 말하지 않는다. 옛 표기 `@usd`만 고치는 법을 말한다.

### 6.7 키워드를 이름으로

| 파일 · 소스 | 결과 |
|---|---|
| `e12`: `struct := 1` / `void := 2` / `print(struct + void)` | `3` |
| `e12b`: `scope := 1` | 'ParseError: Unknown token: scope_k' (1:1) |
| `e12c`: `spawn := 1` | 'ParseError: Expected a function call after `spawn`.' (1:1) |

### 6.8 우선순위와 결합

```cy
-- e07_prec.cy
print(2 ** 3 ** 2)
print(-2 ** 2)
print(1 << 2 + 1)
print(2 * 3 && 5)
flags := 0b1010
bit := 3
print(flags && 1 << bit)
print(1 || 3 ~ 1)
print(26 == 2 * 3 + 4 * 5)
b := 4
print(10 - (b) / 2 + 1)
print(-(2) + 5)
print(not false and false)
print(!false and false)
print(not 1 == 2)
print(10 - 4 - 3)
```

```text
64
4
8
4
8
3
true
9
3
false
false
true
3
```

| 식 | 0.5.10 | 바뀐 릴리스와 이전 값 | 비교 |
|---|---|---|---|
| `2 ** 3 ** 2` | 64 | (변화 없음) | Python 512 |
| `-2 ** 2` | 4 | (변화 없음) | Python -4, JS SyntaxError |
| `1 << 2 + 1` | 8 | 0.5.3, 이전 5 | C · Python 8 |
| `2 * 3 && 5` | 4 | 0.5.7, 이전 2 | Python `2 * 3 & 5` = 4 |
| `flags && 1 << bit` | 8 | 0.5.7. 0.5.3 ~ 0.5.6은 `(flags && 1) << bit` = 0, 0.5.2 이전은 8 | |
| `1 \|\| 3 ~ 1` | 3 | 0.5.7, 이전 2(`(1 \|\| 3) ~ 1`) | Python `1 \| 3 ^ 1` = 3 |
| `26 == 2 * 3 + 4 * 5` | true | 0.4.6, 이전 false | |
| `10 - (b) / 2 + 1` | 9 | 0.4.12(F-154), 이전 `10 - ((b) / 2 + 1)` = 7 | |
| `not false and false` | false | 0.4.11(F-123), 이전 true | Python False |

"이전 값" 칸은 모두 릴리스 노트(`0.4.6.md`, `0.4.11.md`, `0.4.12.md`, `0.5.3.md`, `0.5.7.md`)에서 옮긴 것이고 옛 바이너리로 실행하지 않았다. 0.5.10 칸만 실행 결과다.

복합 대입:

```cy
-- e13_op_assign.cy
a := 10
a + = 2
a ||= 1
a <<= 1
print(a)
```

```text
26
```

`a %= 3`(`e13b`)은 'ParseError: Expected right operand.'(2:4), `a **= 2`(`e13c`)도 같은 문구(2:5)다.

### 6.9 오류 하나(CLI) 대 오류 전부(복구 모드)

```cy
-- e10_multi_error.cy
fn f() -> int:
    return 1 +

fn g() -> int:
    x := (2
    return x

print(f(
y := ]
z := 3
```

CLI:

```text
ParseError: Expected open parenthesis.

<dir>/e10_multi_error.cy:4:4:
fn g() -> int:
   ^
```

같은 커밋으로 빌드한 `cyber-lsp`(macOS, ReleaseSafe)에 `initialize` · `didOpen`을 보내고 첫 `publishDiagnostics`를 받았다(`ex/01/lsp_diag.py`, positionEncoding `utf-8`).

```text
4:4 Expected open parenthesis.
5:12 Expected `)`.
9:3 Expected closing parenthesis.
```

첫 오류는 `return 1 +`가 빈 줄을 건너 `fn g() -> int:`를 오른쪽 피연산자로 삼아 생겼다(4.8절의 한계). 둘째는 `x := (2`, 셋째는 `print(f(`가 다음 줄의 `y`를 인자로 읽고 `:=`에서 멈춘 것이다.

줄이 서로를 삼키지 않는 꼴(`e10b_multi_error_clean.cy`: `if 1 2:`, `x := 1 )`, `h := [1`):

```text
2:10 Expected colon after if condition.
7:12 Expected end of line or file. Got right_paren.
10:8 Expected `]`.
```

CLI는 첫 줄만 낸다('ParseError: Expected colon after if condition.', 2:10, 두 플랫폼 같음). 언어 서버 실험은 macOS에서만 했다.

### 6.10 24비트 위치의 넘침

80바이트 주석 줄 222,823개(약 17 MiB) 뒤에 `print(1)`과 `x := )`를 둔 파일을 생성했다(아래 명령. 18 MiB라 실험 뒤 지웠다).

```bash
python3 -c "
line='-- ' + 'x'*76 + '\n'
n=(17*1024*1024)//len(line)+1
open('e17_big.cy','w').write(line*n + 'print(1)\nx := )\n')"
```

```text
ParseError: Expected right expression for assignment statement.

<dir>/e17_big.cy:13108:79:
-- xxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxx
                                                                              ^
```

실제 오류는 222,825번째 줄이다. 오류 바이트 위치 17,825,854를 2^24로 나눈 나머지 1,048,638이 13108번째 줄 79열이다(파이썬으로 계산해 일치를 확인했다). 두 플랫폼이 같았다. 런타임 panic 위치 · 디버그 심볼도 같은 토큰 위치에서 오므로 같은 문제를 가질 것으로 보이지만, 그 경로는 실행하지 않았다.

### 6.11 바이트 열

```cy
-- e14_column.cy
print("한글한글") 1+
```

```text
ParseError: Expected end of line or file. Got dec.

<dir>/e14_column.cy:1:23:
print("한글한글") 1+
                      ^
```

`1`은 15번째 글자인데 23열(바이트)로 보고되고, 캐럿도 바이트 수만큼 밀린다. LSP는 `utf-8` 위치 인코딩을 협상하고 아니면 UTF-16으로 바꾸므로 편집기 쪽은 맞다(`project_compile_error_report.md` "하지 않는 것"이 표시 폭 보정을 미뤘다).

### 6.12 `else if`

```cy
-- e15_else_if.cy
x := 3
if x > 5:
    print(1)
else if x > 2:
    print(2)
```

```text
ParseError: Expected a condition or `:`. Write `else cond:`, not `else if cond:`.

<dir>/e15_else_if.cy:4:6:
else if x > 2:
     ^
```

### 6.13 `cyber fmt`

```cy
-- e16_fmt_in.cy
fn  add( a int,b int )->int :
  return a+b*2
xs:=[]int{ 1,2 ,3 }
p := add(1,2)
    .fmt()
case_  :=  .red
print( xs.len() )
```

`cyber fmt --stdout e16_fmt_in.cy`(종료 코드 0, 두 플랫폼 출력 md5 같음):

```text
fn add(a int, b int) -> int:
    return a + b * 2
xs := []int{1, 2, 3}
p := add(1, 2)
    .fmt()
case_ := .red
print(xs.len())
```

2칸 들여쓰기가 4칸이 되고, 체인 잇기 줄은 문장 기준 들여쓰기를 지킨다. `.red`는 어떤 enum에도 맞지 않지만 formatter는 sema를 돌리지 않으므로 그대로 둔다. 구문 오류가 있는 파일은 거절한다: `cyber fmt --stdout e10_multi_error.cy`는 'e10_multi_error.cy:4:4: error: Expected open parenthesis.', 종료 코드 1.

### 6.14 Cyber 코드에서 AST 보기: `cy.parse`

```cy
-- e11_ast_dump.cy
use cy
use meta

fn dump(n ^cy.Node, depth int):
    pad := '  '.repeat(depth)
    switch n.*:
        case .ident |x|:
            print('%{pad}ident %{x.name}')
        case .dec_lit |x|:
            print('%{pad}dec_lit %{x.value}')
        case .var_decl |x|:
            print('%{pad}var_decl')
            dump(x.name, depth + 1)
            dump(x.right, depth + 1)
        case .bin_expr |x|:
            print('%{pad}bin_expr %{meta.enum_name(x.op)} @%{x.op_pos}')
            dump(x.left, depth + 1)
            dump(x.right, depth + 1)
        case .unary_expr |x|:
            print('%{pad}unary_expr %{meta.enum_name(x.op)}')
            dump(x.child, depth + 1)
        case .access_expr |x|:
            print('%{pad}access_expr')
            dump(x.left, depth + 1)
            dump(x.right, depth + 1)
        case .call_expr |x|:
            print('%{pad}call_expr')
            dump(x.callee, depth + 1)
            for x.args |a|:
                dump(a, depth + 1)
        case .group |x|:
            print('%{pad}group')
            dump(x.child, depth + 1)
        else:
            print('%{pad}%{meta.enum_name(meta.choice_tag(n.*))}')

src := 'a := 1 + 2 * (3 - x)\nb := not a == 2 and flags && 1 << bit\nc := s\n    .trim()\n    .len()\n'
res := cy.parse(src)
for res.root.?.!root.stmts |s|:
    dump(s, 0)

bad := cy.parse('x := (1\n')
print(bad.root == none)
```

stdout:

```text
var_decl
  ident a
  bin_expr plus @7
    dec_lit 1
    bin_expr star @11
      dec_lit 2
      group
        bin_expr minus @16
          dec_lit 3
          ident x
var_decl
  ident b
  bin_expr and_op @37
    unary_expr lnot
      bin_expr equal_equal @32
        ident a
        dec_lit 2
    bin_expr bitwiseAnd @47
      ident flags
      bin_expr bitwiseLeftShift @52
        dec_lit 1
        ident bit
var_decl
  ident c
  call_expr
    access_expr
      call_expr
        access_expr
          ident s
          ident trim
      ident len
true
```

stderr(`cy.parse`가 구문 오류를 기록한 것, 0.4.8부터 panic 대신):

```text
Expected `)`.
<memory>:1:8:
x := (1
       ^
```

`not a == 2 and ...`가 `(not (a == 2)) and (...)`로, `flags && 1 << bit`가 `flags && (1 << bit)`로 묶인 것이 4.5절 표 그대로다. 체인 잇기 줄은 한 줄로 쓴 `s.trim().len()`과 같은 트리다. 플랫폼 차이: stdout · stderr 각각의 내용은 같지만, 둘을 한 파이프로 합치면 macOS에서는 stderr 줄이 `true` 앞에, Linux에서는 뒤에 나왔다. 출력 버퍼링 순서의 차이이고 내용 차이는 아니다(파일로 따로 받아 `cmp`로 확인).

## 7. 0.4.2 → 0.5.10: 무엇이 왜 바뀌었나

0.4.2(`b40531a1`) 이후 `src/parser.zig`는 61커밋, `src/tokenizer.zig` 10커밋, `src/ast.zig` 24커밋이 바뀌었고, 세 파일의 diff는 +1695 / -312줄이다(`parser.zig` 4809 → 6045줄).

| 릴리스 | 변화 | 근거 |
|---|---|---|
| 0.4.3 | 현재 문법의 tree-sitter 문법 추가 | `docs/releases/0.4.3.md`, `project_tree_sitter.md` |
| 0.4.5 | 메서드 receiver 오류가 parser panic 대신 'Expected parameter name.' | `0.4.5.md` |
| 0.4.6 | `cyber fmt` 구현(F-33), 숫자 구분자 `_`, `parseRightExpr2` 안쪽 루프의 우선순위 버그, `op_pos`, 연산자 토큰의 끝 위치 한 글자 짧음, 소스 끝 연산자에서 범위 밖 읽기, `1e_5` · `0o7_8`, dot literal 공백 금지 | `0.4.6.md`, `project_fmt.md` |
| 0.4.7 | symbol 리터럴 `symbol.usd`, `@` 이름은 hook 전용 | `0.4.7.md` |
| 0.4.8 | `cy.parse`가 구문 오류에서 panic 대신 `root = none` | `0.4.8.md` |
| 0.4.10 | `cyber-lsp`, `cl_vm_set_error_recovery`(sema 복구) | `0.4.10.md`, LSP spec 6 · 7절 |
| 0.4.11 | `not`의 우선순위를 Python처럼(F-123), 보간 안 보간 전용 오류 | `0.4.11.md` |
| 0.4.12 | 묶음 뒤 연산자를 묶음이 가져가던 버그(F-154) | `0.4.12.md` |
| 0.4.15 | parser 복구 모드, 구문 오류 전부 보고(LSP · 복구 모드) | `0.4.15.md`, LSP spec 13절 |
| 0.4.16 | 공백만 있는 줄 뒤 구문 오류가 빠지던 복구 버그, 키워드로 rename 거절, `spawn f(a, b)` 꼴 | `0.4.16.md` |
| 0.5.0 | 다중 대입, `?else` · `!else` 문법 정리 | `0.5.0.md`, `project_multi_assign.md` |
| 0.5.2 · 0.5.6 | 한 줄 본문의 `,`와 다중 대입 구분, `list_depth`로 목록 안 한 줄 본문 | `0.5.2.md`, `0.5.6.md` |
| 0.5.3 | 시프트를 `+` · `-` 아래로, `?.` 옵셔널 체이닝 | `0.5.3.md`, `project_optional_chaining.md` |
| 0.5.4 | tuple newtype `type Id(int)`와 `.0` 접근 | `0.5.4.md` |
| 0.5.5 | error set 선언 `type E error:`, `E!T`, `(A \|\| B)!T`, `A \|\| B!T` 거절 | `0.5.5.md` |
| 0.5.7 | 비트 연산을 시프트 아래 · 비교 위로, `b.0.0`(F-255) | `0.5.7.md` |
| 0.5.8 | `else` 갈래의 캡처 | `0.5.8.md`, `project_else_capture.md` |
| 0.5.10 | `.name` 체인 잇기, 토큰 배열 선할당, lazy body(프런트엔드 밖이지만 파이프라인 순서를 바꿈) | `0.5.10.md`, `project_chain_continuation.md`, `project_startup_compile_cost.md` |

우선순위 표가 세 번 바뀐 이유는 셋 다 같은 계기다: 모델이나 예제가 쓴 코드가 조용히 다른 값을 냈다. `not`은 tars-agent 스파이크에서 qwen 과제가 실패했고(F-123), 시프트는 `a << seed % 1000`이 `Array`에 더하기 대신 `%`를 `void`에 걸었고(0.5.3), 비트 연산은 0.5.3이 남긴 `flags && 1 << bit` 함정을 닫았다(0.5.7). 셋 다 오류 없이 값이 바뀌는 깨지는 변경이었고, 1.0 전에는 경고 단계 없이 바꾼다는 프로젝트 원칙을 따랐다. 0.5.7은 tree-sitter 문법을 차분 도구로 써서 저장소 `.cy` 1242개 가운데 뜻이 바뀐 파일을 찾았다(`core/op_precedence.cy` 하나).

문서 불일치 하나: `docs/releases/0.5.7.md`는 "0.5.2에서 시프트만 내리며 남겨 둔 함정"이라고 적었지만 시프트 변경 커밋 `7a14a771`(2026-11-29)은 `git describe --contains`로 `0.5.3~18`이고, `0.5.3.md`가 그 변경을 적었다.

## 8. 열린 문제 · 건전성 구멍 · 미완 지점

### 8.1 옛 문서의 발견 재확인

| 옛 항목 | 0.4.2 상태 | 0.5.10 |
|---|---|---|
| 오류 복구 없음(F-78 일부) | 첫 오류에서 중단 | 복구 모드로 해결(0.4.15). CLI 기본 계약은 여전히 하나(6.9절) |
| 바이트 열, 캐럿 어긋남(F-78 일부) | 재현 | 그대로 재현(6.11절) |
| 키워드 처리 불균일(F-78 일부) | `struct := 1` 통과, `scope := 1` 거절 | 그대로(6.7절). `spawn`이 새로 같은 부류 |
| `tokenizer.cy`의 `:=` 뒤 `advance` 누락(F-78 일부) | 버그 | 2026-11-10 `b63f36ee` 수정(findings 표) |
| 24비트 토큰 위치 | 추정 | 실행으로 확인(6.10절). formatter만 검사 |
| `cyber fmt` 미구현(F-33) | panic | 0.4.6 구현 |
| `resolveCopyCtor` 등 죽은 코드(F-61) | 있음 | 2026-11-06 삭제 |
| `compileInner`의 TODO "타입 패스와 본문 패스 분리" | 있음 | 주석 그대로(917). 본문 분리는 lazy body로 일부 이뤄졌다 |
| `%=` · `**=` 미지원, `a + = 2` 허용 | 재현 | 그대로(6.8절) |
| `Block.vars`/`isVarDeclaredFromScope` 흔적 | 미확인 | 4.7절: `vars`는 비어 있고, 식별자마다 아무도 읽지 않는 `deps` 해시맵에 넣는다 |
| `cy.cy` `Node`와 `ast.NodeType` 순서 결합 | 테스트 없음 | 128개 일치. 테스트는 여전히 없음 |
| `TokenType.mod_k` 죽은 값 | 있음 | 그대로(`src/tokenizer.zig:120`) |
| `docs.md` 키워드 수 | 23개라 하고 22개 나열 | "25개"라 하고 목록도 25개(`scope` 포함)로 맞다. 다만 tokenizer의 42개 가운데 `spawn` · `as` · `begin` · `const` · `fnsym`은 Keywords · Contextual keywords · Literals 어느 목록에도 없다(`docs/docs.md` "Reserved identifiers.") |

### 8.2 연구 과제

1. 이중 문법. 컴파일러 parser(블록 모델: 스택 없는 indent 비교, 괄호 안 줄 끝 = 인자 구분)와 tree-sitter(indent 스택, 괄호 안 줄 끝 = 공백)는 블록 모델부터 다르다. 문법 변경마다 세 곳(컴파일러, tree-sitter, cyber.nvim)을 고친다. 선택지는 (a) 컴파일러 parser를 tree-sitter와 같은 모델로 좁히는 것(괄호 안 줄 끝을 공백으로: 결정 문서가 "범위가 크다"며 미뤘다), (b) 컴파일러 parser가 CST를 내고 하이라이트도 그것을 쓰는 것(rust-analyzer 방식, 편집기 내장 tree-sitter 생태계를 잃는다), (c) 차분 검사를 CI에 상시로 두는 것(0.5.7에서 한 번 손으로 했다). 비용 모델이 있는 비교가 필요하다.
2. parser 주도 layout의 상태 폭발. `cur_indent`, `case_indent`, `list_depth`, `in_type_args`가 줄 잇기와 블록 판정에 함께 쓰인다. 각 플래그는 결함 하나(case 깊이 체인, 목록 안 한 줄 본문의 `,`)를 막으려고 들어왔다. 이 상태들의 조합이 무모순이라는 근거는 테스트뿐이다. Haskell layout 알고리즘처럼 규칙을 lexer 쪽 함수 하나(토큰열 → 토큰열)로 명세할 수 있는지, 아니면 문법이 본질적으로 parser 상태를 요구하는지 따져 볼 만하다.
3. 연산자로 끝나는 줄의 삼킴. 복구 모드의 동기화 단위가 "문장"인데 문법은 연산자 뒤 줄 끝과 빈 줄을 넘어서까지 식을 잇는다(6.9절의 `return 1 +` 뒤 빈 줄 · `fn` 줄). "빈 줄은 식을 끊는다" 또는 "더 얕은 줄은 피연산자가 될 수 없다" 같은 제약을 넣으면 복구 품질이 오르지만 지금 허용되는 프로그램이 깨지는지 측정해야 한다.
4. 위치 표현. 24비트 시작 위치는 조용히 잘린다(6.10절). 선택지: 소스 크기 상한을 컴파일러에도 두기(formatter처럼), 토큰을 12바이트로 늘리기(토큰 배열 50% 증가, 시작 비용 측정 필요), 위치를 청크 안 상대값으로 두고 청크를 쪼개기. 동시에 열 계산이 바이트 단위인 문제(6.11절)는 진단 문자열의 소비자가 사람 · LLM · 편집기 셋이라는 점에서 기준을 정해야 한다.
5. 깊이 같은 `.name` 줄의 진단. 같은 깊이의 체인 줄은 parser가 새 문장으로 받아들이고 sema가 'Can not infer symbol'을 낸다(6.4절). parser가 "같은 깊이의 문장이 dot literal 호출로 시작하고 앞 문장이 식으로 끝났다"를 보고 체인 규칙을 안내할 수 있다. 오류 문구가 고치는 법을 말한다는 원칙에 비춰 빈 곳이다.
6. 복구 AST의 sema 불변식. 구문 오류가 있으면 sema를 아예 돌리지 않으므로 지금은 문제가 되지 않는다. 장래에 구문 오류가 있는 문서에서도 타입 기반 completion을 하려면 부분 AST를 sema에 넘겨야 하고, 그때 템플릿 인스턴스 캐시(`src/template.zig`의 `Instance.failed`) 같은 전역 상태가 오염되지 않는다는 불변식을 정의해야 한다.
7. 토큰 기반 formatter의 표현력. 줄 재배치가 없어서 긴 호출을 나누는 일은 사람 몫이다. 저장소 `.cy` 1087개 가운데 761개가 아직 `--check`에 걸린다(2026-11-29, `project_fmt.md`). 일괄 포맷의 결정과 Wadler식 `group`의 도입 가능성(검증 단계가 AST 동등만 보므로 줄 배치를 바꿔도 검증은 그대로 쓸 수 있다)은 열려 있다.
8. 죽은 상태 청소: parser `deps`/`Block.vars`(4.7절), `BinaryExprOp.cast`의 우선순위 4, `BackendLLVM` 분기, `TokenType.mod_k`. 작지만 문법을 늘릴 때 읽는 사람을 오도한다.

## 9. 이해도 확인 Q&A

### Q1. Cyber는 왜 Python처럼 lexer에서 INDENT/DEDENT를 만들지 않는가? 그 선택이 0.5.10의 체인 잇기를 어떻게 가능하게 했고 무엇을 어렵게 했나?

A: 블록 판정이 parser 상태(`cur_indent`)에 있으므로, "현재 문장보다 깊은 줄"이라는 문맥 의존 조건을 후위 체인 루프 안에서 직접 물을 수 있다(`chainContinuation`). Python식이라면 lexer가 그 줄에 이미 INDENT를 냈으므로 parser가 INDENT를 "체인 잇기"로 재해석하는 특례가 필요하다. 대가는 두 가지다. 같은 규칙을 lexer 수준에서 흉내 내야 하는 tree-sitter scanner가 따로 구현을 가져야 했고(4.9절), `switch` case 깊이처럼 parser가 원래 추적하지 않던 깊이를 새 상태(`case_indent`)로 추가해야 했다. upstream이 이 구조를 고른 이유는 문서에 없어 확인하지 못했다.

### Q2. `parseRightExpr2`를 Pratt parser로 다시 쓴다면 `not`과 `!else`는 어떤 binding power를 받아야 지금과 같은 트리가 나오는가?

A: 현재 `not`은 피연산자를 읽은 뒤 `parseRightExpr2(.and_op, term)`로 `and`(2)보다 강한 연산자만 흡수한다. Pratt로는 `not`의 nud가 오른쪽을 right binding power 2+ε(비교 3은 들어오고 `and` 2는 못 들어오는 값)로 parse하면 같다. `?else` · `!else`는 오른쪽이 "식의 나머지 전부"이므로 left binding power는 범위(0)보다도 낮게, 오른쪽 parse는 최저 binding power로 하면 된다. 문서의 표가 `?else` · `!else`를 범위보다 아래 줄에 둔 것과 맞다. `**`를 오른쪽 결합으로 바꾸고 싶다면 그 연산자만 right binding power를 left binding power보다 1 낮춘다. 지금 구현에서는 4015의 두 `>` 비교를 `.pow`일 때 `>=`로 바꾸는 것에 해당한다(구현해 보지 않은 설계).

### Q3. 0.5.7의 비트 연산 순서 변경을 "오류 없이 값이 바뀌는" 변경으로 내보내지 않고 탐지하는 방법은?

A: 파서 두 판(옛 표, 새 표)으로 같은 소스를 parse해 트리가 다른 식을 찾으면 된다. 0.5.7은 tree-sitter 문법 두 판으로 저장소 `.cy` 1242개에 그렇게 했다. 사용자 코드에는 컴파일러가 같은 일을 할 수 있다: 괄호 없이 산술 · 시프트와 비트 연산을 섞은 `binExpr`에 경고를 내는 것. 프로젝트는 1.0 전에는 경고 단계를 두지 않는다는 원칙이라 이 길을 고르지 않았다. 대안으로 혼동하기 쉬운 조합에 괄호를 강제하는 문법(오류)도 있다. Pony는 중위 연산자 우선순위를 아예 없애 서로 다른 중위 연산자를 섞으면 괄호가 없을 때 컴파일 오류이고(`1 + 2 * 3`이 오류, Pony tutorial "Operators"), JS는 `-2 ** 2`를 SyntaxError로 둔다.

### Q4. 복구 모드의 `resumePos`가 "본문과 같은 깊이이면서 오류 위치 이후"를 고르는 이유는?

A: 실패한 문장이 이미 여러 줄을 읽었을 수 있기 때문이다(닫히지 않은 `(`가 다음 `fn` 줄에서 오류를 낸 경우). 같은 깊이의 첫 줄로 돌아가면 그 줄들을 다시 읽어 같은 오류를 반복하거나 연쇄 오류를 만든다. 오류 위치 이후로 한정하면 실패한 문장이 삼킨 줄은 건너뛰고, 오류가 난 줄 자체(`fn` 줄)부터 다시 읽는다. 같은 위치에서 다시 실패하면 `last_error_pos`가 보고서를 막는다. 더 깊은 줄은 실패한 문장의 본문으로 본다.

### Q5. 컴파일러 parser, `cyber fmt`, tree-sitter가 `add(1\n    2)`를 각각 어떻게 읽는가?

A: 컴파일러는 줄 끝을 인자 구분자로 보아 `add(1, 2)`(6.5절에서 3). `cyber fmt`는 컴파일러 parser로 AST를 얻고 토큰을 다시 내보내므로 두 줄을 그대로 두고, 재parse한 AST가 같으므로 검증을 통과한다. tree-sitter는 괄호 안 줄 끝을 공백으로 보고 인자 구분을 쉼표로만 받으므로 이 꼴을 오류 노드로 읽는다(`project_tree_sitter.md` "컴파일러 파서와 다른 점"). 그래서 하이라이트는 깨지고 컴파일은 되는 코드가 존재한다. tree-sitter 쪽 동작은 문서로만 확인했고 tree-sitter CLI로 재현하지 않았다.

### Q6. 왜 `cyber fmt`는 AST를 다시 출력하지 않고 토큰을 다시 내보내는가? 무엇을 보장하고 무엇을 포기하나?

A: AST는 손실이 있고(빈 줄, 일부 문법 변형), 노드 128종의 출력 규칙을 모두 맞게 쓰지 못하면 토큰이 사라진다. 토큰을 위치순으로 다시 내보내면 "토큰을 잃거나 순서를 바꿀 수 없다"가 구조적으로 성립하고, 공백 변화가 뜻을 바꾸는 경우만 재parse + AST 비교로 잡으면 된다. 포기하는 것은 줄 너비에 맞춘 재배치(Oppen · Wadler 계보)와 열 정렬이다. 줄 재배치를 넣으려면 토큰 사이에 "여기서 끊을 수 있다"는 정보를 넣어야 하는데, Cyber 문법에서 줄을 끊어도 되는 자리는 parser 상태에 달려 있으므로(4.4절) 그 정보 자체를 parser가 내야 한다.

### Q7. 언어 서버가 incremental parsing 없이 매번 전체를 다시 컴파일해도 되는 근거는? 그 근거가 깨지는 조건은?

A: 용도가 스크립트 크기의 파일이고, 검사 1회가 약 5 ms(작성 당시 ReleaseFast)였다. 0.5.10의 lazy body 이후 core · std 본문 비용도 줄었다(복구 모드는 여전히 전부 검사한다는 점은 주의). 깨지는 조건은 (a) 파일이 수천 줄을 넘는 용도, (b) 복구 모드에서 core · std 본문 전체를 검사하는 비용, (c) 24비트 위치 한계 근처의 큰 생성 파일이다. 그때의 선택지는 tree-sitter식 incremental parse가 아니라 core · std의 parse · sema 결과 스냅샷(`project_startup_compile_cost.md` 5번)이 먼저일 것이다. 편집되는 것은 사용자 파일 하나이고 비용의 대부분은 core · std이기 때문이다.

### Q8. symbol 리터럴을 lexer 토큰(`@usd`)에서 이름 해석(`symbol.usd`)으로 옮긴 결정의 트레이드오프는?

A: 얻은 것: 문법에서 특수 토큰 하나가 빠지고 `error.Name`과 같은 꼴이 되며, `@`를 hook 이름 전용으로 돌릴 수 있었다. formatter · tree-sitter · LSP에는 새 문법이 없다. 잃은 것: 리터럴인지가 sema의 이름 해석에 달려 `symbol`이라는 지역 변수가 그 꼴을 가린다. parser만 쓰는 도구(`cy.parse`, tree-sitter 하이라이트)는 `symbol.usd`를 필드 접근과 구분하지 못한다. 옛 표기를 고치는 법은 sema 오류 문구로 남겼다.

## 10. 참고

논문 · 문서(Norvell · Ritchie · Lippert · Go 명세 · Haskell 2010 Report 10.3절 · Pony tutorial은 2026-12-06에 원문을 열어 확인했다. Kladov · Brunsfeld 항목은 같은 날 웹 검색으로 서지를 확인했다. 나머지는 널리 인용되는 표준 서지이고 권 · 호까지만 적었다)

- P. J. Landin, "The Next 700 Programming Languages", Communications of the ACM 9(3), 1966.
- V. R. Pratt, "Top Down Operator Precedence", POPL 1973.
- K. Clarke, "The top-down parsing of expressions", Research Report 383, Dept. of Computer Science, Queen Mary College, 1985 또는 1986(Norvell의 본문은 1985, 보관 PDF 파일 이름은 1986. 원문은 보지 못함).
- M. Richards, C. Whitby-Strevens, BCPL: the language and its compiler, Cambridge University Press, 1979(Norvell의 인용으로만 확인).
- T. Norvell, "Parsing Expressions by Recursive Descent", 1999, https://www.engr.mun.ca/~theo/Misc/exp_parsing.htm ; "From Precedence Climbing to Pratt Parsing", 2016, https://www.engr.mun.ca/~theo/Misc/pratt_parsing.htm
- D. M. Ritchie, "The Development of the C Language", HOPL-II, 1993(1996년 ACM Press 논문집 수록), https://9p.io/cm/cs/who/dmr/chist.html
- A. V. Aho, R. Sethi, J. D. Ullman, Compilers: Principles, Techniques, and Tools(Dragon Book), 오류 복구 절.
- T. A. Wagner, S. L. Graham, "Efficient and Flexible Incremental Parsing", ACM TOPLAS 20(5), 1998.
- E. Lippert, "Persistence, façades and Roslyn's red-green trees", 2012-06-08, https://ericlippert.com/2012/06/08/red-green-trees/
- A. Kladov, "Resilient LL Parsing Tutorial", 2023-05-21, https://matklad.github.io/2023/05/21/resilient-ll-parsing-tutorial.html
- M. Brunsfeld, "Tree-sitter - a new parsing system for programming tools", Strange Loop 2018, https://thestrangeloop.com/2018/tree-sitter---a-new-parsing-system-for-programming-tools.html
- D. C. Oppen, "Prettyprinting", ACM TOPLAS 2(4), 1980.
- J. Hughes, "The Design of a Pretty-printing Library", Advanced Functional Programming, LNCS 925, 1995.
- P. Wadler, "A prettier printer", in J. Gibbons, O. de Moor (eds.), The Fun of Programming, 2003.
- Pony tutorial, "Operators"(Precedence), https://tutorial.ponylang.io/expressions/ops.html
- Python Language Reference, "Lexical analysis"(Indentation). Haskell 2010 Language Report 10.3절 "Layout". The Go Programming Language Specification, "Semicolons". ECMAScript Language Specification, "Automatic Semicolon Insertion". Language Server Protocol Specification 3.17(`positionEncoding`).

저장소

- 결정: `docs/decisions/project_chain_continuation.md`, `project_fmt.md`, `project_fmt_brace_style.md`, `project_tree_sitter.md`, `project_compile_error_report.md`, `project_startup_compile_cost.md`, `project_optional_chaining.md`, `project_multi_assign.md`, `project_direction.md`.
- 설계: `docs/specs/2026-11-12-lsp-design.md`(1 ~ 4절 설계, 13절 parser 복구, 15절 범위 포맷).
- 릴리스: `docs/releases/0.4.6.md`, `0.4.7.md`, `0.4.8.md`, `0.4.10.md`, `0.4.11.md`, `0.4.12.md`, `0.4.15.md`, `0.5.3.md`, `0.5.5.md`, `0.5.7.md`, `0.5.10.md`.
- 매뉴얼: `docs/docs.md` "Statements."(줄 잇기), "Keywords.", "Operators.", "Symbols.", 임베딩의 오류 복구 절.
- 발견 표: [10-findings-register.md](10-findings-register.md)의 F-33, F-61, F-78, F-117, F-123, F-154, F-255.
- 다음 장: 심볼 예약과 해석은 [02-symbols-and-types.md](02-symbols-and-types.md), `sema_program`과 lazy body는 [03-sema-and-ir.md](03-sema-and-ir.md), `genAll`과 인라인은 [04-bytecode-gen.md](04-bytecode-gen.md), `execBytecode`는 [05-vm-runtime.md](05-vm-runtime.md), 임베딩 API와 `cy` 모듈은 [08-embedding-builtins-tests.md](08-embedding-builtins-tests.md).
