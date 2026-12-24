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

> 기준: Cyber 0.5.13, 커밋 `adade453`("Release 0.5.13", 2026-12-22). 소스 위치는 모두 이 커밋 기준이다. 앞 판은
> 0.5.10(`c2e4dbd0`) 기준이었다.
> 대상 소스: `src/compiler.zig`, `src/codegen.zig`, `src/chunk.zig`, `src/tokenizer.zig`, `src/parser.zig`,
> `src/ast.zig`, `src/format.zig`, `src/lsp/`, `src/lsp_main.zig`, `src/builtins/cy.cy` · `cy.zig`, `exts/tree-sitter/`.
> 실행 환경: `adade453`에서 ReleaseSafe로 빌드한 macOS aarch64 CLI(`--version`은 `Cyber 0.5.13-DEV build-0-local`).
> 6절의 예제는 모두 이 바이너리로 다시 돌렸다. 비교가 필요한 곳(6.3 · 6.10절)은 `c2e4dbd0`에서 빌드한 0.5.10 바이너리를
> 함께 돌렸다. 언어 서버 실험(6.9절)은 같은 커밋에서 따로 빌드한 macOS `cyber-lsp`로 했다. Linux(musl) · x86_64는 이번
> 판에서 다시 돌리지 않았다. 실행 결과와 코드 판독은 문장마다 구분해 적는다. 4절의 "예제로 보기"(`x01_*.cy`)는 배포된
> 0.5.13 Linux x86_64 바이너리로 돌렸다.
> 선행: [00-language-tour.md](00-language-tour.md). 다음: [02-symbols-and-types.md](02-symbols-and-types.md).

## 1. 한줄 요약

`Tokenizer`는 소스 전체를 한 번에 8바이트 토큰의 배열로 자른다. 들여쓰기는 INDENT/DEDENT로 바꾸지 않고, 줄 머리의 공백
수를 담은 `indent` 토큰 하나로 남긴다. 손으로 쓴 recursive descent parser가 그 배열 위에서 블록 경계, 줄 잇기, 연산자
우선순위(precedence climbing)를 모두 판단해 청크마다 arena AST를 만든다. `Compiler.compileInner`는 core를 먼저, 사용자
청크를 그다음에 parse하고 심볼을 예약하고 시그니처를 해석한다. 이어 main을 먼저 sema해 템플릿을 펼친 뒤, 본문을 트리 IR
→ MIR → bytecode로 낸다. 사용자 청크는 모든 본문이 대상이고, core와 표준 모듈은 도달한 본문만이다. MIR은 0.5.12부터
거치며, 트리 IR에서 바로 bytecode를 내던 `bc_gen.zig`는 없다. `cyber fmt`, `cyber-lsp`, `cy.parse`도 같은 parser를 쓰고,
편집기 하이라이트용 tree-sitter 문법만 별도로 유지한다.

## 2. 이 장이 다루는 설계 문제

### 2.1 문제 공간

프런트엔드의 설계 결정은 다섯 가지로 나뉜다. 각각 이 장의 한 절이 다룬다.

1. 블록 구조: 들여쓰기를 문법에 넣을 때 그 정보를 lexer가 해석하는가(Python), lexer와 parser가 함께 해석하는가(Haskell),
   parser가 해석하는가(Cyber).
2. 문장 경계와 줄 잇기: 줄 끝이 문장을 끝내는 언어에서 "다음 줄이 앞 식을 잇는다"를 어떤 조건으로 판정하는가. 판정이
   lexer에 있으면(Go) 규칙은 단순하지만 표현이 제한되고, parser에 있으면(JS, Cyber) 표현은 넓지만 도구(tree-sitter)가
   같은 규칙을 흉내 내기 어려워진다.
3. 연산자 우선순위: 표 자체(비트 연산을 비교 위에 두는가 아래에 두는가)와 그 표를 해석하는 알고리즘(precedence climbing,
   Pratt). Cyber는 0.4.2 이후 표를 세 번(0.4.11 `not`, 0.5.3 시프트, 0.5.7 비트 연산) 고쳤고, 알고리즘 버그를 두
   번(0.4.6, 0.4.12 F-154) 고쳤다.
4. 도구와 문법의 공유: 컴파일러, formatter, 언어 서버, 하이라이터가 같은 문법을 어떻게 공유하는가. lossless syntax
   tree(CST)를 두는가, AST 하나에 오류 복구 모드를 다는가.
5. 위치와 오류: 위치를 무엇으로(바이트 오프셋, 토큰 인덱스, 줄 · 열) 몇 비트로 저장하는가. 오류 뒤에 parsing을 어떻게
   잇는가.

### 2.2 다른 언어들의 해법

| 문제 | Python | Haskell | Go | JS/TS | Rust(rust-analyzer) | Cyber 0.5.13 |
|---|---|---|---|---|---|---|
| 블록 | lexer가 indent 스택으로 INDENT/DEDENT 생성 | layout 알고리즘이 `{ ; }`를 삽입. 규칙 하나가 parser 오류에 의존 | `{}` | `{}` | `{}` | lexer는 줄 머리 공백 수만, parser가 `reqIndent`와 비교 |
| 줄 잇기 | 괄호 안 암시적 결합, `\` | layout 문맥으로 결정 | lexer의 세미콜론 삽입 규칙 | ASI(다음 토큰이 이을 수 없을 때만 삽입) | 공백 무의미 | 줄 끝 연산자 · 키워드, 괄호 안의 여는 괄호 · 쉼표 · 연산자 뒤, 더 깊은 줄의 `.name` |
| 괄호 안 줄 끝 | 공백 | - | 세미콜론 삽입 대상 | 공백 | 공백 | 호출 인자에서는 인자 구분자 |
| 식 parsing | PEG(3.9부터) | 고정성 선언 뒤 재결합 | 손으로 쓴 precedence 루프 | 손으로 쓴 precedence 루프 | Pratt | 손으로 쓴 precedence climbing |
| IDE 트리 | 별도 도구 | GHC API | `go/ast` | TS는 컴파일러가 서비스 | lossless CST(rowan) | AST + 복구 모드, 하이라이트만 tree-sitter |

이 표의 다른 언어 칸 가운데 Go의 세미콜론 삽입, Haskell의 layout, JS의 ASI는 3절에서 명세 원문으로 확인했고 나머지는
일반 지식이다. Cyber 칸은 아래 절의 코드 판독과 실행으로 확인했다.

## 3. 이론적 배경과 계보

2.1절의 다섯 문제는 서로 독립이 아니다. 블록 구조를 누가 해석하는가(3.1)가 줄 잇기 규칙을 어디에 둘 수 있는가(3.2)를
정한다. 식이 줄을 넘는 방식은 식 parser의 구조(3.3 · 3.4)와 오류 뒤 재동기화 지점(3.5)을 제약한다. 그 결과로 생긴 parser
상태는 formatter(3.6)와 편집기 도구(3.7)가 문법을 공유하는 비용이 된다. 아래 절은 이 순서로 계보를 따라가고, 절마다
Cyber가 고른 것과 버린 것을 붙인다.

### 3.1 off-side rule

off-side rule은 P. J. Landin의 규칙이다("The Next 700 Programming Languages", CACM 9(3), 1966). ISWIM에서 "어떤 식의
토큰이 그 식의 첫 토큰보다 왼쪽에 오면 그 식이 끝났다"는 규칙으로 블록 범위를 정했다.

Python은 이것을 lexer로 내렸다. tokenizer가 indent 너비 스택을 유지하며 INDENT/DEDENT 토큰을 내고, 그 뒤의 문법은 중괄호
언어와 같은 문맥 자유 문법이 된다(Python Language Reference, "Lexical analysis"의 Indentation 절). Haskell은 반대로
layout 알고리즘(Haskell 2010 Report 10.3절)이 `{ ; }`를 삽입한다. 그 규칙 가운데 하나인 "parse-error(t)"는 다음 토큰이
문법 오류를 낼 자리면 암시적 `}`를 넣는다. 이 규칙이 parser 상태에 의존하기 때문에 layout 알고리즘은 lexer만으로는
구현되지 않는다.

Cyber는 둘 사이에 있고 Haskell 쪽에 가깝다. lexer는 줄 머리의 공백(또는 탭) 수를 `indent` 토큰 하나에 담을 뿐 스택을
두지 않고, DEDENT도 만들지 않는다(`src/tokenizer.zig:645` `tokenizeIndentOne`). 블록의 시작과 끝, 줄 잇기는 parser가
자기 상태(`cur_indent`, `case_indent`, `list_depth`)로 정한다(`src/parser.zig:259` `consumeNextLineIndent`). 그래서 같은
문법을 tree-sitter로 옮길 때는 Python식 indent 스택 scanner를 새로 써야 했다(4.9절).

### 3.2 줄 끝과 문장 경계

블록을 누가 해석하는가와 별개로, 줄 끝이 문장을 끝내는 언어는 "다음 줄이 앞 식을 잇는가"를 판정해야 한다. 판정 위치에
따라 두 계열이 있다.

JavaScript의 ASI(automatic semicolon insertion, ECMAScript 명세 "Automatic Semicolon Insertion" 절)는 parser 쪽
규칙이다. 줄바꿈 뒤의 토큰이 문법상 앞 문장을 이을 수 없을 때와 `}` 앞, 입력 끝에서만 세미콜론을 넣는다. 그래서 `.` ·
`(` · `[`로 시작하는 줄은 앞 줄에 붙는다. 예외가 restricted production이다. `return` · `throw` · `break` · `continue`
뒤와 후위 `++` · `--` 앞에는 문법이 "[no LineTerminator here]"를 박아 두어 줄바꿈이 곧 문장 끝이다(`return\nx`가
`return; x;`).

Go(언어 명세 "Semicolons")의 규칙은 lexer 쪽에 있다. 입력을 토큰으로 자를 때 줄의 마지막 토큰이 식별자 · 리터럴 ·
`break` `continue` `fallthrough` `return` · `++` `--` `)` `]` `}`이면 그 뒤에 세미콜론을 넣는다. 다음 줄을 보지 않으므로
메서드 체인의 `.`은 앞 줄 끝에 둬야 한다. Swift · Kotlin은 다음 줄의 선행 `.`을 잇는다.

Cyber는 0.5.10에서 "문장보다 깊게 들여 쓴 줄이 `.name` · `.?` · `.*` · `.!name` · `?.name`으로 시작하면 잇는다"를
골랐다(`docs/decisions/project_chain_continuation.md`). 근거는 블록이 `:` 뒤에서만 열린다는 사실이다. `:` 없이 더 깊게
들여 쓴 줄은 원래 'Unexpected indentation.' 오류였으므로, 깊이 조건 하나로 이어쓰기를 가려도 기존의 정상 프로그램과 거의
충돌하지 않는다. 예외는 호출 인자에서 줄 끝을 구분자로 쓴 꼴 하나다(4.4절). 연산자로 시작하는 줄(`a\n    + b`)을 잇는
안은 버렸다. `-` · `*` · `&`가 단항으로도 읽히기 때문이다.

### 3.3 식 parsing: recursive descent, Pratt, precedence climbing

줄 잇기가 parser에 있으면 식 parser가 줄 경계를 직접 다뤄야 하므로, 식 parsing 알고리즘의 구조가 다음 문제가 된다.
recursive descent는 비단말마다 함수 하나를 두는 하향식 parser다. 1960년대 Algol 컴파일러 전통에서 나왔다(특정 최초
문헌은 확인하지 못했다). 이항 연산자를 우선순위 단계마다 함수 하나로 처리하면 단계 수만큼 호출이 깊어지므로, 두 가지
압축 기법이 나왔다.

- Pratt parsing(V. R. Pratt, "Top Down Operator Precedence", POPL 1973): 토큰마다 binding power와 두 처리 함수(nud: 앞에
  올 때, led: 뒤에 올 때)를 붙인다.
- precedence climbing: 최소 우선순위를 인자로 넘기며 오른쪽 피연산자를 "더 강한 연산자가 이어지는 동안" 확장한다.

precedence climbing의 계보는 Theodore Norvell의 웹 해설 "Parsing Expressions by Recursive Descent"(1999, 뒤에 여러 번
갱신)를 따른다. Martin Richards가 CPL · BCPL 컴파일러에서 처음 쓴 것으로 보이고(Richards & Whitby-Strevens, BCPL: the
language and its compiler, 1979), Keith Clarke가 "The top-down parsing of expressions"(Research Report 383, Queen Mary
College 컴퓨터과학과)에서 정당성 증명과 함께 기술했다. 이 보고서의 연도는 Norvell의 본문에는 1985, 그가 보관한 PDF의
파일 이름에는 1986으로 되어 있어 어긋나며, 원문은 보지 못했다.

Richards와 Clarke는 이 방법에 이름을 붙이지 않았고, "precedence climbing"은 Norvell이 붙인 이름이다. Norvell은 뒤의 해설
"From Precedence Climbing to Pratt Parsing"(2016)에서 Andy Chu의 지적을 받아 precedence climbing을 Pratt parsing의
특수한 경우로, Pratt parsing을 그 일반화로 정리한다. Chu는 둘이 같은 알고리즘이라고까지 말한다.

Cyber는 손으로 쓴 recursive descent 위에서 이항 연산자만 precedence climbing으로 묶는다(`src/parser.zig:4139`
`parseRightExpr2`, 표는 `src/parser.zig:6039` `getBinOpPrecedence`). 접두 연산자와 후위 체인은 별도 함수 층에서
처리하므로 토큰마다 nud/led를 등록하는 Pratt의 구조는 아니다. 그래서 "Pratt parser"라고 부르지 않는다.

### 3.4 우선순위 표의 계보

알고리즘과 별개로 표 자체에도 계보가 있다. C에서 `&` · `|`가 `==`보다 약한 것은 `&&` · `||`가 생기기 전의 유산이다.
BCPL과 B에서 `&` · `|`는 보통 문맥에서는 비트 연산이고 `if` 같은 조건 문맥에서는 short-circuit 논리 연산으로 해석됐다.
Ritchie는 "The Development of the C Language"(HOPL-II, 1993)에서 `&&` · `||`를 뒤늦게 넣은 것이 이 "infelicity"의
원인이라고 적었다. B의 `if (a==b & c)`를 C로 옮길 때 `&`를 `&&`로 바꾸기만 하면 되도록 `&`의 `==` 대비 우선순위를 그대로
두고 `&&`만 조금 떼어 놓았다는 것이다. 지금 보면 `&`와 `==`의 순서를 바꾸는 편이 나았다고도 했다.

그래서 C에서 `x & 0xff == 0`은 `x & (0xff == 0)`이다. Python과 Rust는 이 유산을 버리고 비트 연산을 시프트 아래, 비교
위에 둔다(`x & 0xff == 0`이 `(x & 0xff) == 0`).

Cyber는 0.5.7에서 그 순서로 정착했다: `**` > `*` `/` `%` > `+` `-` > `<<` `>>` > `&&` > `~` > `||` > 비교 > `not` >
`and` > `or` > 범위(`docs/releases/0.5.7.md` "비트 연산 우선순위"). Cyber는 비트 AND를 `&&`, 비트 OR를 `||`, XOR를 `~`로
쓰고 논리 연산은 `and` · `or` · `not` 키워드로 쓰므로, C의 이름과 Python의 순서를 섞은 셈이다.

### 3.5 오류 복구와 IDE용 구문 트리

식이 줄을 넘을 수 있으면 오류 뒤에 어디서 다시 읽을지가 어려워진다. error recovery의 가장 단순한 형태는 panic mode다.
오류 뒤 동기화 토큰(`;`, `}` 같은 것)까지 입력을 버리고 parsing을 잇는 방법이다. Aho · Sethi · Ullman의 Dragon
Book(1986)이 phrase-level recovery, error production, global correction과 나란히 놓고 정리했다(용어의 최초 문헌은
확인하지 못했다).

IDE는 여기에 두 가지를 더 요구한다. 첫째는 불완전한 입력에서도 쓸 만한 트리다. Roslyn은 두 트리를 겹친 lossless syntax
tree를 쓴다(Eric Lippert, "Persistence, façades and Roslyn's red-green trees", 블로그, 2012-06-08). "green" 트리는
불변이고 위치가 없다. 노드에 부모 참조가 없고, 절대 위치 대신 폭만 담는다. "red" 트리는 부모와 절대 위치를 계산하는
일회용 파사드이고, 편집마다 버려진다. rust-analyzer는 같은 생각을 rowan 라이브러리로 옮겼다. A. Kladov는 "Resilient LL
Parsing Tutorial"(블로그, 2023-05-21)에서 손으로 쓴 LL parser에 복구를 넣는 법을 정리했다.

둘째는 편집 단위의 재사용이다. incremental parsing(T. A. Wagner, S. L. Graham, "Efficient and Flexible Incremental
Parsing", ACM TOPLAS 20(5), 1998)은 바뀐 부분만 다시 parse한다. tree-sitter(M. Brunsfeld, Strange Loop 2018 강연
"Tree-sitter - a new parsing system for programming tools")는 GLR parser 위에 incremental parsing과 오류 복구를 얹은
parser 생성기다.

Cyber는 CST를 두지 않았고 incremental parsing도 하지 않는다. AST 하나에 `ParseOptions.recover`를 달아 문장 단위로
재동기화하고(4.8절), 언어 서버는 문서가 바뀔 때마다 파일 전체를 다시 컴파일한다(`docs/specs/2026-11-12-lsp-design.md`
1절 "증분 분석과 질의 기반 재작성은 하지 않는다").

### 3.6 formatter

같은 parser를 쓰는 첫 번째 도구가 formatter다. D. C. Oppen("Prettyprinting", ACM TOPLAS 2(4), 1980)은 줄 너비 안에서
줄바꿈 위치를 고르는 선형 시간 알고리즘을 냈다. 함수형 쪽에서는 J. Hughes("The Design of a Pretty-printing Library",
1995)가 pretty printer를 combinator 대수로 설계했고, P. Wadler("A prettier printer", The Fun of Programming, 2003)가
그것을 더 작은 문서 대수(`text`, `line`, `nest`, `group`, `<>`)로 다시 짰다. Wadler 논문의 본문은 이번에 다시 열어 보지
못했고, Hughes와의 관계는 널리 알려진 서술을 따른다. Prettier 계열이 Wadler 쪽 계보다.

반대편 극단이 `gofmt`(Go와 함께 2009 공개)다. 선택지를 없애고 작성자의 줄바꿈은 대체로 존중한다. `zig fmt`는 AST를
순회해 다시 출력한다.

Cyber의 `cyber fmt`(0.4.6, `src/format.zig`)는 문서 대수도 AST 재출력도 아니다. 토큰과 주석을 위치순으로 다시 내보내고,
AST는 줄의 역할과 연산자 위치를 판단하는 데만 쓴다. 그런 다음 결과를 다시 parse해 AST가 같은지 검증한다(4.9절,
`docs/decisions/project_fmt.md` "구조"). 줄을 합치거나 나누지 않는다.

### 3.7 LSP

두 번째 도구가 언어 서버다. LSP(Language Server Protocol)는 Microsoft가 Visual Studio Code용으로 만든 프로토콜로, 2016년
6월 27일 Red Hat · Codenvy와 함께 표준화를 발표했다. 편집기 m개 × 언어 n개의 통합을 JSON-RPC 프로토콜 하나(m + n)로
줄인다. Cyber의 `cyber-lsp`는 libcyber 위의 별도 프로그램이고 컴파일러를 그대로 다시
쓴다(`docs/specs/2026-11-12-lsp-design.md` 2 · 3절, "A. 컴파일러 재사용").

## 4. Cyber의 메커니즘

### 4.1 파이프라인 지도

```
 .cy 소스(UTF-8, 16 MiB - 1바이트까지)
   │  Tokenizer.tokenize           src/tokenizer.zig:694      [01]
   ▼
 Token[]  8바이트 × N, src.len/3 로 미리 잡음. indent · new_line 토큰 포함
   │  Parser.parse → parseRoot     src/parser.zig:150, 209   [01]
   ▼
 AST  청크마다 arena 하나. 노드 앞 1바이트가 NodeType. 위치는 소스 바이트 오프셋
   │  reserveChunkSyms             src/compiler.zig:2199      [02]
   ▼
 Sym 예약(선언 이름만)
   │  resolveChunkSyms             src/compiler.zig:2407      [02]
   ▼
 시그니처 · 필드 · 타입 별칭 해석, 템플릿 헤더
   │  sema_program(main 먼저)      src/sema.zig:857           [03]
   │  performChunkSema             src/compiler.zig:1332
   │  semaReachedFuncs(lazy body)  src/compiler.zig:1485
   ▼
 트리 IR(src/ir.zig)
   │  codegen.genAll               src/codegen.zig:15         [04]
   │    mir_lower.lowerFuncBlock   함수 · main 블록마다 MIR 본문으로 낮춤
   │    mir_opt · mir_coalesce     주소 전달, 지역 합치기
   ▼
 MIR(src/mir.zig)
   │  mir_bc.genFuncBlock          src/mir_bc.zig:32 (방출은 bc_emit.zig)
   ▼
 bytecode(main_chunk.buf)
   │  execBytecode                 src/vm.c:460               [05]
   ▼
 실행
```

0.5.10까지는 `bcgen.genAll`(`src/bc_gen.zig`)이 트리 IR을 걸으며 바로 bytecode를 냈다. 0.5.12에서 MIR 경로가 기본이 됐고
2026-12-20에 트리 경로를 지웠다(`docs/decisions/project_mid_ir.md`, [04장](04-bytecode-gen.md)). 프런트엔드(이 장의
범위)는 그 변화와 무관하다. 토큰 · AST · 심볼 예약 단계의 구조는 0.5.10과 같다.

같은 tokenizer · parser를 쓰는 소비자가 다섯이다(코드 판독, `rg 'parser.parse\('`).

| 소비자 | 호출 위치 | 옵션 | 결과의 쓰임 |
|---|---|---|---|
| 컴파일러 | `src/compiler.zig:1321` `performChunkParse` | `recover = Compiler.recover` | sema |
| `cyber fmt` · `cl_vm_format` | `src/format.zig:162` | `parseComments` | 줄 역할 판단과 검증 |
| `cyber-lsp` 개요 | `src/lsp/symbols.zig:169` | `recover = true` | documentSymbol, 구문 오류가 있어도 |
| 임베딩 `findType` | `src/vm.zig:1042` | `parse_func_types` | 타입 문자열 해석 |
| `cy.parse` | `src/builtins/cy.zig:329` | `parseComments` | Cyber 코드에 AST 노출(`docs/gen-docs.cy` 등) |

`Compiler.compileInner`(`src/compiler.zig:985`)가 단계를 지휘한다. 바깥의 `compile`(625)이 `compileInner2`(975)를 거쳐
부른다. 0.4.2 이후의 변화는 "이유 · 변화" 칸에 적었다.

| 순서 | 줄 | 하는 일 | 이유 · 변화 |
|---|---|---|---|
| 0 | 628, 631, 650 | `compile`: `compile_seq` 증가, VM이 아닌 백엔드 거절, 컴파일 타임 한도 초기화(`resetCtLimits`) | JIT · LLVM · C 백엔드는 삭제됐다(`project_direction.md`). 0.5.10의 죽은 분기 `BackendLLVM => error.TODO`는 0.5.11에서 지워졌고, 이제 `CL_JIT` · `CL_LLVM` 모두 'The JIT backend is not supported. Use the bytecode VM (default).' 꼴의 컴파일 오류다. `resetCtLimits`는 0.5.11의 컴파일 타임 평가 예산이다(O-20, 03장) |
| 1 | 998 | `reserveCoreTypes`(첫 컴파일만) | Zig 쪽 `bt.*` 상수와 타입 ID 순서를 맞춘다 |
| 2 | 1001 | TODO 주석 "타입 · 시그니처 패스와 본문 패스를 나눌 것" | 0.4.2에서도 있던 주석. 본문은 0.5.10에서 lazy body로 분리됐지만 주석은 그대로다 |
| 3 | 1017-1019, 1031 | main 청크와 core 청크를 `ensureModule`로 만든다(아직 parse 안 함) | 청크가 parse보다 먼저 존재해 순환 `use`가 가능하다 |
| 4 | 1037 | `persist_main`이면 이전 main의 해석된 최상위 심볼을 별칭으로 다시 연결 | REPL · 세션. 실패한 eval의 심볼은 넘기지 않는다(F-04) |
| 5 | 1090 | core를 먼저 `loadBuiltinChunk` + `resolveChunkSyms` | sema가 `Option` · `str` 등 core 심볼을 캐시해 쓴다 |
| 6 | 1095-1096 | `resolveCarriedTypes` · `semaCarriedFuncs` | 세션에서 실패한 컴파일이 남긴 인스턴스 정리(0.5.10 "고침"의 'Func already completed') |
| 7 | 1101-1110 | 청크 목록을 돌며 `loadChunk`(parse + 예약) → `resolveChunkSyms`, 끝에 `expandLateVariants` | 루프 중에 `use`가 청크를 늘린다 |
| 8 | 1113 | 복구 모드에서 선언 오류가 있었으면 여기서 끝 | 반쯤 해석된 선언에 본문이 닿지 않게 |
| 9 | 1119-1132 | `main` 함수 검사 | |
| 10 | 1134-1140 | 숨은 `@program_init` · `@program_deinit` 예약과 IR 직접 생성 | AST가 없는 함수 |
| 11 | 1151, 1159 | `sema_program`: main을 먼저 sema해 템플릿을 펼친다. 복구 모드면 본문 단위로 재시도 | |
| 12 | 1165 | 새 청크마다 `performChunkSema` | 사용자 청크는 모든 본문, core · std는 lazy |
| 13 | 1186 | trait 구현 검사(`resolveImplFuncs`) | 모든 메서드가 정해진 뒤에야 "구현 안 함"을 말할 수 있다 |
| 14 | 1193 | `semaReachedFuncs`: 앞 단계에서 닿은 core · std 본문만 sema | 0.5.10 신설. `use os` + `print(1)`이 컴파일하는 함수 696 → 168개(`docs/releases/0.5.10.md`, 기록 인용) |
| 15 | 1196 | `global_init.check`: 전역 변수 초기화 순서 검사(F-88) | 0.4.x 신설 |
| 16 | 1202 | `codegen.genAll`(`src/codegen.zig:15`): 청크의 함수 · main 블록마다 `mir_bc.genFuncBlock` · `genMainBlock` | `skip_codegen`(검증 전용 `cl_vm_validate`, LSP)이면 생략. 0.5.10의 `bcgen.genAll` 자리 |

프런트엔드는 `loadChunk`(`src/compiler.zig:2081`) 안에 있다. 로더 콜백으로 소스를 얻고(`pending_load_src`),
`performChunkParse`(1298)가 parser를 부르고, `reserveChunkSyms`(2199)가 최상위 선언을 훑는다. `performChunkParse`의 두
콜백(1303 `parserReport`, 1309 `tokenizerReport`)이 parser · tokenizer 오류를 `Compiler.reports`의 `parse_err` ·
`token_err` 보고서로 만든다. 구문 오류가 하나라도 있으면 그 청크는 sema로 가지 않는다(1325 `if (res.has_error)`).

### 4.2 Tokenizer

#### 토큰 표현

```zig
pub const Token = extern struct {        // src/tokenizer.zig:174
    // First 8 bits is the TokenType, last 24 bits is the start pos.
    head: u32,
    data: extern union { end: u32, indent: u32 },
};
```

토큰에는 텍스트가 없고 시작 · 끝 바이트 위치만 있다. 크기 8바이트와 정렬 4는 테스트가 고정한다(`src/tokenizer.zig:1220`
"tokenizer internals."). 같은 테스트에서 `TokenType`은 112개, 키워드는 42개다. 0.4.2에서는 110개와 39개였다. 그 뒤
`fiber` · `suspend` · `spawn`이 늘었고, 0.5.10의 113개에서 죽은 값 `mod_k`가 0.5.11에 빠졌다.

시작 위치는 24비트다. `Token.init`은 `start_pos << 8`을 검사 없이 하므로(`src/tokenizer.zig:186`), 2^24를 넘는 위치는
2^24로 나눈 나머지가 된다. 0.5.10까지는 컴파일러 경로에 소스 크기 검사가 없어서, 17 MiB 소스의 마지막 줄 오류가
13108번째 줄로 보고됐다(O-17).

0.5.11이 `tokenize` 머리에 검사를 넣었다(696-701). `src.len > MaxSrcLen`(`(1 << 24) - 1`, 1210)이면 'The source is N
bytes. A source can be at most 16 MiB (16777215 bytes). Split it into modules, or read large data at run time.'의
TokenError로 끝난다(6.10절에서 경계까지 실행 확인). `cyber fmt`는 전부터 따로 `src.len >= 1 << 24`면 'Source is too
large.'로 거절한다(`src/format.zig:56`). 두 검사의 경계는 같다. 둘 다 16,777,215바이트까지 받는다.

#### 배열 전체를 먼저 만든다

`tokenize`(`src/tokenizer.zig:694`)는 소스 전체를 토큰 배열로 만든 뒤 parser에 넘긴다. parser는 배열 위에서 `peek` ·
`advance` · `peekAhead`만 하고, 오류 복구(`resumePos`)와 체인 판정(`chainContinuation`)은 배열을 앞으로 미리 훑는다.
스트리밍 lexer가 아니라서 가능한 일이다.

0.5.10부터 배열 용량을 `@max(511, src.len / 3)`로 미리 잡는다(704). 근거는 주석에 있다. core.cy는 평균 3.8바이트,
os.cy는 4.8바이트에 토큰 하나라서 3으로 나누면 거의 재할당이 없다. 이전에는 큰 모듈에서 배열이 자라며 복사와 해제를
되풀이했고, ReleaseSafe가 해제할 때 하는 memset(0xaa)이 시작 시간의 약
2%였다(`docs/decisions/project_startup_compile_cost.md` 4번, 커밋 `c2fb6f3a`).

#### 들여쓰기: `indent` 토큰 하나, DEDENT 없음

줄 머리에서 `tokenizeIndentOne`(645)이 연속된 공백 또는 탭을 세어 `indent` 토큰 하나를 만든다. 탭이면 개수에
`0x80000000`을 OR해 종류를 같은 u32에 싣는다(`pushIndentToken`, 1187). 들여쓰기 0인 줄은 `indent` 토큰이 없다. 공백 뒤
탭처럼 섞이면 `indent` 토큰이 둘 연속으로 나오고, parser가 이를 'Cannot mix tabs and spaces in the indentation.'으로
거절한다(`src/parser.zig:274`).

#### 문자열 보간

`TokenizeState`(`src/tokenizer.zig:214`)는 상태기계다. 상태는 `whitespace` · `token` · `stringt_part` · `stringt_expr` ·
`end` 다섯이고, `open_braces: u8`을 함께 둔다. `%{` 안에서는 일반 토큰을 내되 `{`마다 `open_braces`를 올린다(340). 이
값이 0일 때 `}`를 만나면 템플릿 부분으로 돌아간다(348). 보간 안의 보간은 0.4.11부터 전용 오류로 거절한다('An
interpolated string cannot ...', `docs/releases/0.4.11.md`).

#### 예제로 보기: 토큰 열

들여쓰기와 보간이 실제로 어떤 토큰이 되는지 본다.

```cy
-- x01_tokens.cy
xs := []int{7, 8}
if xs.len()>1:
    print('n=%{xs[1]+-1}!')
```

```
n=7!
exit=0
```

아래 표는 이 파일의 토큰 배열이다. 0.5.13의 `tokenizer.zig` · `parser.zig`에 출력문만 끼운 사본으로 얻었다(이 장의 다른
추적도 같다). 첫 줄 주석은 토큰이 아니고 그 줄의 `new_line`만 남는다. `pos`는 소스 바이트 오프셋이다.

| 번호 | 토큰(`tag@pos`) | 소스 |
|---|---|---|
| 0 | `new_line@16` | 주석 줄의 끝 |
| 1-11 | `ident@17` `colon_equal@20` `space_left_bracket@23` `right_bracket@24` `ident@25` `left_brace@28` `dec@29` `comma@30` `dec@32` `right_brace@33` `new_line@34` | `xs := []int{7, 8}` |
| 12-21 | `if_k@35` `ident@38` `dot@40` `ident@41` `left_paren@44` `right_paren@45` `right_angle@46` `dec@47` `colon@48` `new_line@49` | `if xs.len()>1:` |
| 22 | `indent@50`, `data.indent = 4` | 공백 4칸 |
| 23-24 | `ident@54` `left_paren@59` | `print(` |
| 25-27 | `stringt@60` `stringt_part@61` `stringt_expr@63` | `'`, `n=`, `%{` |
| 28-35 | `ident@65` `left_bracket@67` `dec@68` `right_bracket@69` `plus@70` `minus@71` `dec@72` `right_brace@73` | `xs[1]+-1}` |
| 36-37 | `stringt_part@74` `stringt@75` | `!`, `'` |
| 38-39 | `right_paren@76` `new_line@77` | `)` |

읽을 것이 셋 있다.

- `if` 본문이 끝나는 자리(39 뒤)에 아무 토큰도 없다. Python이라면 DEDENT가 온다. 블록이 끝났다는 사실은 토큰 열에 없고
  parser가 계산한다(4.3절).
- 문자열 하나가 `stringt` 짝으로 열리고 닫히며 사이에 보통의 토큰이 끼어 있다. 보간의 식은 문자열로 저장됐다가 나중에
  다시 parse되는 것이 아니라 바깥과 같은 배열에 있다. 그래서 보간 안의 오류도 원본 위치를 그대로 갖는다.
- `[`는 앞에 공백이 있으면 `space_left_bracket`, 없으면 `left_bracket`이다. 공백 자체는 토큰이 아니므로, 후위
  인덱스(`xs[1]`)와 타입 · 리터럴의 시작(`[]int`)을 가르는 데 필요한 한 비트를 lexer가 tag에 실어 보낸다. 후위 체인
  루프는 `left_bracket`만 받으므로 `xs [1]`은 인덱스가 아니다.

저장소의 `src/tokenizer.cy`는 이 tokenizer를 Cyber로 옮긴 것이고, 실행하면 자기 예제 소스의 토큰을 stderr에 찍는다.
Zig를 빌드하지 않고 토큰 열을 보고 싶을 때 쓸 수 있다.

#### 예제로 보기: 상태에 남은 공백 비트

위의 한 비트는 `TokenizeState.after_whitespace`에 있다. 이 상태가 보간을 지나 살아남는 경우가 있어서, 뜻이 같은 두 줄
가운데 하나만 컴파일된다.

```cy
-- x01_interp_space.cy
xs := []int{7, 8}
a := 1
print('%{a} %{xs[0]}')
print('%{a } %{xs[0]}')
```

```
ParseError: Expected `}`.

x01_interp_space.cy:5:18:
print('%{a } %{xs[0]}')
                 ^
exit=1
```

4행은 문제가 없고 5행은 `%{a }`의 공백 하나 때문에 다음 보간의 `xs[0]`에서 멈췄다. 상태를 따라가면 이유가 보인다.

| 읽은 것 | `tokenizeOne`의 결과 | `after_whitespace` |
|---|---|---|
| `a` | `ident`. 보간 루프는 `.token` 상태를 버리고 바깥 `state`로 계속한다 | false |
| 공백 | `next.after_whitespace = true`인 상태로 자신을 다시 부른다(`src/tokenizer.zig:552`) | true |
| `}` | `next = state`를 복사해 `stringt_part`로 돌려준다(344-353). 비트도 복사된다 | true |
| ` %{` | `tokenizeStringOne`이 또 `next = state`로 돌려준다 | true |
| `xs` | `ident`. 상태는 갱신되지 않는다 | true |
| `[` | `state.after_whitespace`가 true라 `space_left_bracket`(357) | true |

보통의 코드에서는 토큰을 낸 뒤 `.{ .stateT = .token }`으로 새 상태를 만들어 비트가 저절로 꺼진다. 보간에서만
`open_braces`를 보존하려고 상태를 통째로 복사하는데, 유효한 기간이 다른 이 비트가 거기에 함께 실려 나간다.
`'%{f( {xs[0]})}'`도 안쪽 `{` 때문에 같은 경로로 'Expected `}`.'가 된다(실행 확인). 고친 꼴은 `}` 앞의 공백을 지우는
것이다. 토큰 하나 동안만 유효한 사실과 문자열 하나 동안 유효한 사실을 같은 struct에 두었을 때 생기는 종류의 결함이다.
0.5.14 뒤 고쳤다(N-156).

#### 숫자

자릿수 구분자 `_`(0.4.6)는 tokenizer만 바꿨다. 값 변환은 원래 `_`를 건너뛰었다. `_`는 앞이 숫자이고 바로 뒤도 같은
진법의 숫자일 때만 구분자다(`isDigitSeparator`, `src/tokenizer.zig:1026`). 그래서 자리를 벗어난 `_`는 다음처럼 오류가
된다(6.6절).

- `1_`: `1`과 `_` 두 토큰이 되어 parser 단계의 오류가 된다.
- `0x_ff`: `0x` 뒤의 `_ff`가 따로 식별자 토큰이 되어 parser 단계의 오류가 된다.
- `1e_5`: 이것만 tokenizer 오류('Expected a number.')다.

세 문구 모두 구분자 규칙을 말하지 않는다.

#### `ignoreErrors`

`ignoreErrors`가 켜지면 tokenizer는 오류 대신 `err` 토큰을 내고 계속한다(`src/tokenizer.zig:248`). 필드 주석은 "syntax
highlighting"을 말하지만 0.5.13에서도 이 필드를 켜는 곳은 tokenizer 자신의 테스트뿐이다(`rg ignoreErrors src`).
`src/lsp/assist.zig:176`은 rename에서 일부러 쓰지 않는다고 주석을 달았다.

### 4.3 블록: parser가 정하는 off-side rule

parser 쪽 규칙은 세 함수가 나눠 맡는다(코드 판독).

- `parseFirstChildIndent`(`src/parser.zig:498`): `:` 뒤 줄바꿈 다음의 첫 줄 indent가 부모보다 깊어야 블록이 열린다.
  아니면 'Expected an indented statement in the block. Write `pass` for an empty block.' 오류다.
- `parseBodyStatements`(384): 첫 문장의 indent가 그 블록의 `reqIndent`가 되고, `cur_indent`를 그 값으로 바꾼 채 문장을
  읽는다. 끝나면 `defer`로 되돌린다. 0.5.6부터는 본문을 읽는 동안 `list_depth`(괄호 · 리터럴 중첩 수)도 0으로
  둔다(389-391). 들여쓴 본문의 문장은 바깥 괄호에 묶이지 않기 때문이다.
- `consumeNextLineIndent`(259): 다음 줄 indent가 `reqIndent`와 같으면 같은 블록의 다음 문장(true), 같은 종류인데 다르면
  블록 끝(false). 더 깊은 줄은 호출자가 'Unexpected indentation.'으로 거절한다.

블록은 `:` 뒤에서만 열린다. `:` 뒤가 줄바꿈이 아니면 문장 하나만 읽는 한 줄 블록이다(`parseSingleOrIndentedBodyStmts`,
365). 그래서 `if x < 0: return 'neg'`와 `else x == 0: return 'zero'`가 가능하다(6.2절). `else if`는 없고 `else cond:`로
쓴다. `else if`라고 쓰면 오류가 고치는 법을 말한다: 'Expected a condition or `:`. Write `else cond:`, not
`else if cond:`.'(2173, 6.12절). `elif`도 같다('`elif` is not a keyword. Write `else cond:`, not `elif cond:`.', 3470,
0.4.11).

탭과 공백의 종류 비교는 `res ^ req < 0x80000000`(최상위 비트가 같은가)로 한다. 앞 판(0.5.10)은 여기서 문구가 뜻과 거꾸로
나오는 버그를 찾았다(O-18). 블록이 공백으로 시작했는데 다음 문장이 탭이면 'Expected tabs for indentation.', 반대면
'Expected spaces for indentation.'이 나왔다. `consumeNextLineIndent`가 기대값 `req_indent`가 아니라 찾은 값 `res`의 탭
비트로 문구를 골랐기 때문이다.

0.5.11(`ac761782`)이 고쳤다. 지금은 `req_indent`의 탭 비트를 본다(291-296, 주석 "Name the style the block expects, not
the one just read."). 같은 검사를 하는 `parseFirstChildIndent`(510-514, `fromIndent`를 본다)와도 문구가 맞는다(6.3절에서
실행 확인). 같은 커밋이 최상위 줄 앞의 탭도 공백처럼 'Unexpected indentation.'으로 바꿨다(`req_indent == 0`이면 종류를
묻지 않는다, 287). 회귀 시험은 `src/test/syntax/next_line_tabs_error.cy` · `change_to_spaces_error.cy` ·
`root_tab_indent_error.cy`이고, 블록 첫 줄 경로는 전부터 `change_to_tabs_error.cy`가 검사한다.

#### 예제로 보기: 두 단계 dedent의 추적

DEDENT 없이 블록이 닫히는 과정을 따라간다. 본문마다 들여쓰기 폭이 다르고, 가운데에 얕은 주석 줄이 있다.

```cy
-- x01_offside.cy
fn grade(x int) -> int:
  if x > 0:
        if x > 10:
         return 2

  -- 주석뿐인 줄의 깊이는 보지 않는다
        return 1
  return 0
print(grade(11) * 100 + grade(5) * 10 + grade(-1))
```

```
210
exit=0
```

`return 2` 줄이 끝난 뒤의 토큰은 이렇다.

```text
28 new_line
29 new_line                빈 줄
30 indent(2) 31 new_line   주석뿐인 줄
32 indent(8) 33 return_k 34 dec 35 new_line
36 indent(2) 37 return_k 38 dec 39 new_line
40 ident ...
```

parser의 호출을 순서대로 적으면 다음과 같다. `cur`은 그때의 `cur_indent`이고 이것이 유일한 "스택"이다. 옛 값은
`parseBodyStatements` 호출마다 지역 변수 `prevIndent`에 있다.

| 호출 | 시작 토큰 | 본 indent | 결과 | 효과 |
|---|---|---|---|---|
| `parseFirstChildIndent(0)` | 11 | 2 | 2 | 함수 본문을 연다. cur 0 → 2 |
| `parseFirstChildIndent(2)` | 18 | 8 | 8 | 바깥 `if`. cur 2 → 8 |
| `parseFirstChildIndent(8)` | 25 | 9 | 9 | 안쪽 `if`. cur 8 → 9 |
| `consumeNextLineIndent(9)` | 28 | 8 | false | `next_pos`를 28로 되돌리고 cur 9 → 8 |
| `consumeNextLineIndent(8)` | 28 | 8 | true | 토큰 33에서 다음 문장 |
| `consumeNextLineIndent(8)` | 35 | 2 | false | 되돌리고 cur 8 → 2 |
| `consumeNextLineIndent(2)` | 35 | 2 | true | 토큰 37에서 다음 문장 |
| `consumeNextLineIndent(2)` | 39 | 0 | false | 함수 본문 끝. cur 2 → 0 |
| `consumeNextLineIndent(0)` | 39 | 0 | true | 최상위 다음 문장 |

토큰 28부터의 같은 구간을 두 번 읽었다. 블록 하나가 "내 깊이가 아니다"를 확인할 때마다 토큰 위치를 되돌리고, 부모가 같은
줄을 다시 묻는 구조다. 그래서 d단을 한꺼번에 닫으면 d번 다시 읽는다. Python tokenizer는 스택을 한 번 훑으며 DEDENT를 d개
낸다. 하는 일의 양은 비슷하고, 정보를 두는 위치가 다르다.

주석뿐인 줄(30-31)은 `indent` 뒤에 바로 `new_line`이 오므로 빈 줄과 같은 분기로 건너뛴다. 주석이 토큰이 아니라는 결정이
여기서 규칙 하나를 줄인다.

폭이 2, 8, 9로 제각각이어도 되는 것은 비교가 "부모보다 깊은가"와 "첫 문장과 같은가" 둘뿐이기 때문이다. 어느 열린
블록과도 맞지 않는 깊이로 돌아오면 블록마다 비교가 false로 끝나고, 최상위까지 풀린 뒤에 오류가 난다.

```cy
-- x01_dedent_err.cy
fn grade(x int) -> int:
    if x > 0:
            return 1
        return 2
    return 0
print(grade(1))
```

```
ParseError: Unexpected indentation.

x01_dedent_err.cy:5:9:
        return 2
        ^
exit=1
```

깊이 8은 12도 4도 0도 아니다. `consumeNextLineIndent`가 12, 4, 0으로 세 번 불려 모두 false이고, 마지막에
`consumeRootEnd`가 indent가 남은 줄을 보고 오류를 낸다. Python은 같은 모양에 'unindent does not match any outer
indentation level'이라고 말한다(python3로 실행). 스택을 가진 lexer는 그 시점에 바깥 깊이의 목록을 안다. Cyber는
`consumeRootEnd`에 도달했을 때 그 목록(각 호출의 `prevIndent`)이 이미 풀려 있다. 문구가 "Unexpected indentation."에
그치는 이유다. 고친 꼴은 5행을 4칸이나 12칸으로 맞추는 것이다(둘 다 실행 확인).

### 4.4 줄 잇기

줄 끝이 문장을 끝낸다(`consumeNewLineOrEnd`, `src/parser.zig:3691`). 줄을 넘기는 경로는 네 가지다.

1. 연산자 · 키워드로 끝나는 줄: `parseRightExpr`(4125)가 연산자 뒤 `new_line`과 `indent`를 건너뛴다. 이 규칙은
   tokenizer가 아니라 parser에 있다.
2. 괄호 · 리터럴 안: 여는 괄호 · 쉼표 · 연산자 뒤에서 줄을 끊을 수 있다. 매뉴얼은 "괄호 안의 어떤 토큰이든"이라고 적고
   있었고, 0.5.10에서 이 실제 규칙으로 고쳤다. `(1\n    + 2)`는 'Expected `)`.'다(6.5절).
3. 호출 인자 안: 줄 끝이 인자 구분자다. `add(1\n    2)`가 `add(1, 2)`다(6.5절, `docs/docs.md` Statements 절). 괄호 안 줄
   끝을 공백으로 보는 Python · JS · tree-sitter 문법과 다르다.
4. 체인 잇기(0.5.10): `parseTightTermWithLeft`(4327)의 후위 루프가 `new_line`을 만나면 `chainContinuation`(4289)을
   묻는다.

```zig
// src/parser.zig:4289 (발췌)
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

판정은 세 조건이고, 모두 맞아야 잇는다.

- (a) 그 줄의 indent가 현재 블록의 문장 깊이와 `switch` case 깊이보다 깊다.
- (b) 탭/공백 종류가 같다.
- (c) 첫 토큰이 체인 토큰이다(`chainTokenAt`, 4315). 체인 토큰은 `.?` · `.*` · `.!`, 바로 뒤에 공백 없이 토큰이 붙은
  `.`, 바로 뒤에 `.`이 붙은 `?`다.

주석은 토큰이 아니라서 따로 처리할 것이 없고, 빈 줄은 루프가 건너뛴다. 타입 자리(`config.type_spec`,
`in_type_args`)에서는 잇지 않는다.

조건 (a)의 `case_indent`는 리뷰에서 들어왔다(`project_chain_continuation.md` "리뷰에서 고친 것"). `parseSwitch`는
`cur_indent`를 case 깊이로 옮기지 않는다. 옮기면 `parseElseStmt` · `parseForElse`의 깊이 비교가 case 깊이의 `else:`를
자기 것으로 볼 수 있기 때문이다. 그래서 별도 필드를 두었다. 이 결정 하나가 parser 상태를 하나 늘렸다는 점이 parser 주도
layout의 비용을 잘 보여 준다.

같은 깊이의 `.name` 줄은 체인이 아니라 새 문장이다. 새 문장 `.to_upper()`는 dot literal 호출로 parse되고, 오류는
sema에서 'Cannot resolve `.to_upper` here. The expected type is unknown, or it has no such member.'로 난다(6.4절).
parser가 체인 규칙을 설명하는 문구를 내는 것은 덜 들여 쓴 줄에서뿐이다(`consumeRootEnd`, 423: 'Unexpected indentation. A
line that continues a chain with `.name` is indented deeper than the statement it continues.').

체인 잇기로 깨진 것은 하나다. 호출 인자에서 줄 끝을 인자 구분으로 쓴 `f(.red\n    .green)`이 이제 `f(.red.green)`이다.
저장소의 `.cy`에서 `.`으로 시작하는 줄은 0개였다(결정 문서 4번).

#### 예제로 보기: 같은 줄바꿈이 자리마다 다르다

연산자를 줄 끝에 두는가 줄 머리에 두는가에 따라 결과가 갈린다. 문장, 호출 인자, 리스트 리터럴 순서로 본다.

```cy
-- x01_wrap_ok.cy
a := 1 +

    -- 연산자 뒤라면 빈 줄과 주석 줄도 넘는다
2 *
        3
b := a > 0 and
    not (a == 6)
print('%{a} %{b}')
```

```
7 true
exit=0
```

3번째 줄부터 빈 줄, 주석 줄, 0칸에서 시작하는 `2 *`를 모두 건넜다. `parseRightExpr`가 연산자 뒤에서 부르는
`consumeWhitespaceTokens`(`src/parser.zig:3716`)는 `new_line`과 `indent`를 종류만 보고 버리므로 깊이 조건이 없다. 체인
잇기는 이와 달리 "문장보다 깊게"를 요구한다. 깊이 조건이 없는 덕분에 연산자 뒤에서는 어떤 배치도 되지만, 미완성 줄이
다음 선언까지 삼키는 문제(4.8절)도 여기서 나온다.

연산자를 줄 머리에 두면 문장에서는 오류다.

```cy
-- x01_wrap_plus.cy
a := 1
    + 2
print(a)
```

```
ParseError: Unexpected indentation.

x01_wrap_plus.cy:3:5:
    + 2
    ^
exit=1
```

`1`에서 문장이 끝났고, 더 깊은 줄은 체인 토큰으로 시작하지 않으므로 이을 수 없다. 오류라서 다행인 경우다. 호출
인자에서는 같은 배치가 다른 뜻으로 통과한다.

```cy
-- x01_newline_arg.cy
fn show(a int) -> str:
    return 'one %{a}'
fn show(a int, b int) -> str:
    return 'two %{a} %{b}'

print(show(5
    - 2))
print(show(5 -
    2))
```

```
two 5 -2
one 3
exit=0
```

첫 호출은 `show(5, -2)`다. `parseCallArgs`(4052)의 반복은 `comma`와 `new_line`을 같은 구분자로 보고(4071의 조건), 다음
인자를 읽는 `parseCallArg`는 `-`를 단항으로 읽는다. 같은 줄바꿈을 Python과 JS는 `show(3)`으로 읽고, Go는 'syntax error:
unexpected newline in argument list; possibly missing comma or )'로 거부한다(셋 다 실행). 이 예제가 조용히 통과한 것은
인자 둘짜리 overload가 있어서다. 한 개짜리만 있으면 'Expected `1` arguments, found `2`, when calling the function
`fn show(int) -> int`.' 꼴로 타입 단계에서 걸린다(실행 확인). 연산자로 시작하는 줄을 이어쓰기로 받지 않은 이유(3.2절의
단항 `-` · `*` · `&`)가 바로 이 모호함이다.

리스트 리터럴은 괄호의 한 종류처럼 보이지만 줄 끝을 구분자로 받지 않는다.

```cy
-- x01_newline_list.cy
xs := []int{
    5
    6
}
print(xs)
```

```
ParseError: Expected `}`.

x01_newline_list.cy:4:5:
    6
    ^
exit=1
```

리터럴의 반복은 원소 뒤에서 `consumeWhitespaceTokens`로 줄 끝을 버린 다음 쉼표를 요구한다. 정리하면 이렇다.

| 자리 | 항 뒤의 줄 끝 | 연산자 뒤의 줄 끝 |
|---|---|---|
| 문장 | 문장 끝(더 깊은 `.name`이면 잇기) | 건너뜀 |
| 호출 인자 `(...)` | 인자 구분자 | 건너뜀 |
| 리터럴 `{...}` | 공백. 쉼표는 따로 필요하다 | 건너뜀 |
| 묶음 `(...)` | 오류(`)`를 기대, 6.5절) | 건너뜀 |

어느 자리에서도 뜻이 같은 배치는 "연산자와 쉼표를 줄 끝에 둔다" 하나다.

#### 예제로 보기: `cur_indent`와 `case_indent`의 판정

6.4절은 `switch`에서 거부되는 체인 줄을 보였다. 여기서는 통과하는 쪽을 추적한다.

```cy
-- x01_chain_nested.cy
fn pick(k int) -> str:
    s := ' ab '
    switch k:
        case 1: return s
            .trim()
            .upper()
        else:
            return s
              .trim()

xs := []int{3, 1}
print(pick(1))
print(pick(2))
print([]str{'a',
    'b'}
    .join('-'))
```

```
AB
ab
a-b
exit=0
```

`chainContinuation`이 불린 자리마다 비교한 값은 다음과 같다(식이 줄 끝을 만날 때마다 불린다).

| 줄 끝의 위치 | `cur_indent` | `case_indent` | 다음 줄의 indent | 다음 토큰 | 판정 |
|---|---|---|---|---|---|
| `case 1: return s` 뒤 | 4 | 8 | 12 | `.trim` | 12 > max(4, 8), 잇는다 |
| `.trim()` 뒤 | 4 | 8 | 12 | `.upper` | 잇는다 |
| `.upper()` 뒤 | 4 | 8 | 8 | `else` | 8 > 8이 아니다. 끝 |
| `return s`(`else` 본문) 뒤 | 12 | 8 | 14 | `.trim` | 14 > max(12, 8), 잇는다 |
| `'b'}` 뒤 | 0 | 0 | 4 | `.join` | 4 > 0, 잇는다 |

`case_indent`가 있어야 하는 이유는 첫 두 행의 `cur_indent`에서 보인다. 한 줄 `case`의 본문은 블록을 열지 않으므로
`cur_indent`는 함수 본문의 4에 머문다. 두 행의 줄은 12칸이라 `case_indent` 없이도 이어진다. 그러나 `cur_indent`만 보면
`case`와 같은 깊이(8)의 `.len()` 줄도 `8 > 4`로 이어진다. 그러면 6.4절의 `e05_chain_switch.cy`가 컴파일되며 읽는 사람이
보는 구조와 어긋난다.

비교 대상은 언제나 문장이 시작한 깊이이고 체인의 앞 줄이 아니다. 그래서 둘째 체인 줄을 첫째보다 얕게 들여 써도 문장보다
깊기만 하면 이어진다(실행 확인).

### 4.5 식: 세 층과 precedence climbing

식 parsing은 세 층이다(코드 판독).

1. `parseTermExpr`(`src/parser.zig:5115`): 접두 형태. `as[T] x`, `move x`, `not x`, `if (c) a else b`, `fn` 람다,
   `(...)` 묶음, `|x|` 추론 람다, 앞이 빈 범위 `..end`, 첫 식 자리의 `switch`.
2. `parseTightTermLeft`(4623) · `parseTightTermWithLeft`(4327): 리터럴, 접두 연산자(`^` `&` `*` `-` `~` `!` `?` `%`),
   후위 체인 루프(`.name`, `!`, `.!name`, `.?`, `.*`, `?.`, `[...]`, `{...}`, `(...)`, 그리고 위의 체인 잇기).
3. `parseExprWithLeft`(5244): 왼쪽 항을 받아 이항 연산자를 왼쪽으로 접는 바깥 루프. 오른쪽 항은 `parseRightExpr` →
   `parseRightExpr2`가 "다음 연산자가 지금 연산자보다 엄격히 강한 동안" 오른쪽으로 확장한다.

```zig
// src/parser.zig:4139 parseRightExpr2 (요약)
const op_prec = getBinOpPrecedence(left_op);
if (getBinOpPrecedence(rightOp) > op_prec) {          // 오른쪽으로 파고든다
    next_right = parseRightExpr(rightOp);             // 재귀: rightOp보다 강한 것들을 묶음
    left = binExpr(right_id, rightOp, next_right);
    while (getBinOpPrecedence(peek) > op_prec) {      // 같은 오른쪽 안에서 왼쪽으로 접는다
        left = binExpr(left, op2, parseRightExpr(op2));
    }
}
```

이것은 Clarke식 precedence climbing의 변형으로, "최소 우선순위 인자" 대신 "왼쪽 연산자"를 매개변수로 받는다. 비교가
`>`(엄격)라서 같은 우선순위는 모두 왼쪽 결합이다. `**`도 예외가 아니어서 `2 ** 3 ** 2`는 64다(Python · JS는 512).

0.4.6의 수정은 안쪽 `while`의 비교 대상이었다. 고치기 전에는 두 번째 이후 연산자를 첫 연산자의 우선순위로 읽었다. 그래서
오른쪽이 `((2 * 3) + 4) * 5`로 묶여 `26 == 2 * 3 + 4 * 5`가 `false`였다. 0.4.12의 F-154는 다른 층의 버그였다. `(` 묶음이
`parseExprWithLeft`를 불러 그 뒤의 연산자를 모두 가져갔고, `a - (b) / 2 + 1`이 `a - ((b) / 2 + 1)`로 읽혔다. 지금은
묶음을 term으로 끝내고 바깥이 연산자를 잇는다(5224의 주석).

0.5.11부터 parser는 재귀 깊이를 센다. 전에는 깊은 괄호나 긴 체인이 네이티브 스택을 넘겨 호스트를 끝냈다(N-21).
`parseStatement`(3445)와 식 층의 루프가 `enterNest`(3457)를 부르고, 1000단(`max_nest`, 3455)을 넘으면 'The code nests
too deeply. The parser can nest at most 1000 levels of terms and statements. Move inner parts into local variables or
functions.'의 ParseError다.

sema는 따로 256단에서 멈춘다(`src/sema.zig:83`). 그래서 실행 경로에서는 대개 sema 문구가 먼저 나오고, parser 한도는
sema를 돌지 않는 `cyber fmt` · `cy.parse`를 지킨다(6.15절). 0.5.13부터는 sema와 MIR 낮추기가 산술 · 비트 연산
체인(`a + b + c ...`)을 반복으로 다루므로, 이런 체인은 sema의 256단에 걸리지 않는다(N-128).

현재 표(`getBinOpPrecedence`, 6039).

| 값 | 연산자 | 이력 |
|---|---|---|
| 11 | `**` | |
| 10 | `*` `/` `%` | |
| 9 | `+` `-` | |
| 8 | `<<` `>>` | 0.5.3: 최상위에서 `+` `-` 아래로 |
| 7 | `&&`(비트 AND) | 0.5.7: 시프트 아래로, 셋을 다른 단계로 |
| 6 | `~`(XOR) | 0.5.7 |
| 5 | `\|\|`(비트 OR, error set 합) | 0.5.7 |
| 4 | (비어 있음) | 0.5.10까지 `BinaryExprOp.cast`의 값이었다. parser가 만드는 일이 없는 죽은 값이어서 0.5.11이 `cy.cy`의 같은 case와 함께 지웠다 |
| 3 | 비교 6종 | |
| (2와 3 사이) | `not` | 0.4.11: `parseTermExpr`의 `not_k`가 `parseRightExpr2(.and_op, term)`을 부른다(5166). `and`보다 강한 것만 흡수 |
| 2 | `and` | |
| 1 | `or` | |
| 0 | 범위 `..` `..=` `..>` | |

`?else` · `!else`는 표에 없다. `parseExprWithLeft`가 따로 처리하고, 오른쪽이 식의 나머지를 모두 가져간다(`docs/docs.md`
연산자 표). `A || B!T`는 `A || (B!T)`로 읽힐 모호함이 있어서 0.5.5부터 parser가 거절한다(5276).

복합 대입은 토큰이 아니다. tokenizer에 `+=`가 없다. `parseExprWithLeft`가 `+ - * / ~ || && << >>` 뒤에 `=`가 오면
멈추고(5267), 문장 parser가 두 토큰을 `op_assign_stmt`로 묶는다(5907). 그래서 `a + = 2`가 `a += 2`와 같다. `%` · `**`는
그 목록에 없어 `a %= 3`, `a **= 2`가 'Expected an operand on the right.'다(6.8절, 0.4.2 이후 그대로).

#### 예제로 보기: precedence climbing의 재귀 추적

`parseExprWithLeft`, `parseRightExpr`, `parseRightExpr2`를 항이 이름 · 숫자뿐인 식으로 줄여 Cyber로 옮기고, 함수마다
무엇을 읽고 돌려주는지를 찍는다. `right`가 뒤의 두 함수를 합친 것이다.

```cy
-- x01_climb.cy
type Lexer:
    toks []str
    i int = 0

fn prec(op str) -> int:
    switch op:
        case '**': return 11
        case '*': return 10
        case '+', '-': return 9
        case '<<': return 8
        case '==': return 3
        case 'and': return 2
        else: return -1         -- 연산자가 아니다

fn (&&Lexer) peek() -> str:
    return if (self.i < self.toks.len()) self.toks[self.i] else 'end'

fn (&&Lexer) take() -> str:
    t := self.peek()
    self.i += 1
    return t

fn trace(d int, s str):
    print('%{'  '.repeat(d)}%{s}')

--| parseRightExpr + parseRightExpr2: `op`의 오른쪽 피연산자 하나를 끝까지 읽는다.
fn (&&Lexer) right(op str, d int) -> str:
    left := self.take()
    trace(d, 'right(%{op}): 항 %{left}, 다음 %{self.peek()}')
    base := prec(op)
    while prec(self.peek()) > base:
        op2 := self.take()
        r := self.right(op2, d + 1)
        left = '(%{left} %{op2} %{r})'
        trace(d, 'right(%{op}): 접음 %{left}, 다음 %{self.peek()}')
    return left

--| parseExprWithLeft: 우선순위를 묻지 않고 왼쪽으로 접는다.
fn (&&Lexer) expr() -> str:
    left := self.take()
    while prec(self.peek()) >= 0:
        op := self.take()
        r := self.right(op, 1)
        left = '(%{left} %{op} %{r})'
        trace(0, 'expr: 접음 %{left}, 다음 %{self.peek()}')
    return left

for {'x + a * b ** 2 + 1 == c', '9 - 3 - 2', '2 ** 3 ** 2'} |src|:
    print('# %{src}')
    lx := Lexer{toks=src.split(' ')}
    print(lx.expr())
```

```
# x + a * b ** 2 + 1 == c
  right(+): 항 a, 다음 *
    right(*): 항 b, 다음 **
      right(**): 항 2, 다음 +
    right(*): 접음 (b ** 2), 다음 +
  right(+): 접음 (a * (b ** 2)), 다음 +
expr: 접음 (x + (a * (b ** 2))), 다음 +
  right(+): 항 1, 다음 ==
expr: 접음 ((x + (a * (b ** 2))) + 1), 다음 ==
  right(==): 항 c, 다음 end
expr: 접음 (((x + (a * (b ** 2))) + 1) == c), 다음 end
(((x + (a * (b ** 2))) + 1) == c)
# 9 - 3 - 2
  right(-): 항 3, 다음 -
expr: 접음 (9 - 3), 다음 -
  right(-): 항 2, 다음 end
expr: 접음 ((9 - 3) - 2), 다음 end
((9 - 3) - 2)
# 2 ** 3 ** 2
  right(**): 항 3, 다음 **
expr: 접음 (2 ** 3), 다음 **
  right(**): 항 2, 다음 end
expr: 접음 ((2 ** 3) ** 2), 다음 end
((2 ** 3) ** 2)
exit=0
```

첫 식을 바깥에서 보면 `expr`는 연산자를 셋(`+`, `+`, `==`)만 직접 접었다. `*`와 `**`는 `right(+)` 안에서 소비됐다.
`right(op)`의 계약은 "`op`보다 엄격히 강한 연산자를 모두 먹고, 같거나 약한 연산자 앞에서 멈춘다"이고, 멈춘 연산자는 토큰
위치를 옮기지 않은 채 호출자에게 남는다. 숫자 `2` 뒤의 `+`가 `right(**)`, `right(*)`, `right(+)` 세 단계에서 차례로
거절되고 `expr`가 받는 과정이 추적의 "다음 +" 세 줄이다.

같은 식을 실제 parser에 넣고 비교를 찍으면 순서가 같다.

```text
parseRightExpr(plus)      항 a
  star(10) > plus(9)                  파고든다
  parseRightExpr(star)    항 b
    pow(11) > star(10)                파고든다
    parseRightExpr(pow)   항 2
      plus(9) > pow(11)     거짓      2를 돌려준다
    while: plus(9) > star(10)  거짓   b ** 2 를 돌려준다
  while: plus(9) > plus(9)     거짓   a * (b ** 2) 를 돌려준다
parseRightExpr(plus)      항 1
  equal_equal(3) > plus(9)     거짓   1을 돌려준다
parseRightExpr(equal_equal) 항 c
```

`plus(9) > plus(9)`가 거짓이라는 한 줄이 왼쪽 결합 전체를 만든다. 둘째 `+`가 첫 `+`의 오른쪽 피연산자 안으로 들어가지
못하고 바깥 루프로 돌아가서 이미 만든 왼쪽 트리에 접힌다. 추적의 `9 - 3 - 2`가 `(9 - 3) - 2`인 것도, `2 ** 3 ** 2`가
`(2 ** 3) ** 2`인 것도 같은 비교의 결과다. Python 문법은 `**`만 오른쪽 결합으로 따로 두므로 512가 나온다. 이 구조에서
오른쪽 결합을 원하면 그 연산자에서만 비교를 `>=`로 바꾸면 되고(9절 Q2), 단계마다 함수를 두는 방식처럼 새 비단말을 만들
필요는 없다.

`parseExprWithLeft`가 우선순위를 전혀 보지 않는 것이 처음에는 이상해 보이지만, `right`의 계약이 근거다. `right(op)`가
끝난 시점에 다음 연산자는 `op`보다 강할 수 없으므로 지금까지의 왼쪽을 통째로 접어도 된다.

#### 예제로 보기: 0.4.6이 고친 한 변수

`parseRightExpr2` 안쪽 `while`에서 둘째 연산자의 오른쪽 항을 읽을 때, 넘길 연산자는 "방금 읽은 연산자"여야 한다.
0.4.5까지는 첫 연산자를 넘겼다(`docs/releases/0.4.6.md`). 모형에 그 버그를 되살려 두 판을 비교한다.

```cy
-- x01_climb_bug.cy
fn prec(op str) -> int:
    switch op:
        case '*': return 10
        case '+': return 9
        case '==': return 3
        else: return -1

fn right(toks []str, i &int, op str, stale bool) -> str:
    left := toks[i.*]
    i.* += 1
    first := toks[i.*]                  -- 첫 연산자
    while prec(toks[i.*]) > prec(op):
        op2 := toks[i.*]
        i.* += 1
        -- stale: 두 번째 이후 연산자의 오른쪽도 첫 연산자의 세기로 읽는다
        r := right(toks, i, if (stale) first else op2, stale)
        left = '(%{left} %{op2} %{r})'
    return left

toks := '26 == 2 * 3 + 4 * 5 end'.split(' ')
for {true, false} |stale|:
    i := 2
    print(right(toks, &i, '==', stale))
print(((2 * 3) + 4) * 5)
```

```
(((2 * 3) + 4) * 5)
((2 * 3) + (4 * 5))
50
exit=0
```

`==`의 오른쪽 `2 * 3 + 4 * 5`를 읽는 중이다. `2 * 3`을 접은 뒤 `+`를 읽고 오른쪽 항을 구하러 가는데, stale 판은
`right('*')`를 부른다. 다음 `*`가 `*`보다 강하지 않으므로 `4`에서 멈추고, 남은 `* 5`를 바깥 `while`이 `(2 * 3) + 4`
전체에 접는다. 값이 26이 아니라 50이다.

버그가 드러나려면 약한 연산자 뒤에 강함 · 중간 · 강함이 이어져야 한다. `2 * 3 + 4 * 5`만 쓰면 `+`를 읽는 것이 바깥
`parseExprWithLeft`라 정상이다. 그래서 흔한 산술 시험을 통과한 채 남을 수 있었다. 우선순위 parser의 시험은 연산자 쌍이
아니라 적어도 세 단계의 우선순위와 네 개의 연산자를 섞어야 이 분기를 지난다.

#### 예제로 보기: 접두 · 후위가 묶이는 세기

표에 없는 연산자(단항, `not`, 후위 체인, 범위)가 이항 연산자와 섞일 때의 트리는 `cy.parse`로 확인할 수 있다. 이번에는
모형이 아니라 실제 parser의 AST다. `[...]`는 소스의 묶음 괄호(`group` 노드)다.

```cy
-- x01_sexpr.cy
use cy
use meta

fn sx(n ^cy.Node) -> str:
    switch n.*:
        case .ident |x|: return x.name
        case .dec_lit |x|: return x.value
        case .bin_expr |x|: return '(%{meta.enum_name(x.op)} %{sx(x.left)} %{sx(x.right)})'
        case .unary_expr |x|: return '(%{meta.enum_name(x.op)} %{sx(x.child)})'
        case .group |x|: return '[%{sx(x.child)}]'
        case .call_expr |x|:
            out := '(call %{sx(x.callee)}'
            for x.args |a|: out = out + ' ' + sx(a)
            return out + ')'
        case .access_expr |x|: return '(. %{sx(x.left)} %{sx(x.right)})'
        case .range |x|: return '(range %{sx(x.start.?)} %{sx(x.end.?)})'
        else: return '<%{meta.enum_name(meta.choice_tag(n.*))}>'

for {
    '-a ** b', '-(a ** b)', 'a * -b',
    'not a == b and c', '!a == b and c', 'not (a) == b',
    'a - (b) * c', '(a).f(b) + c',
    '0..n + 1', 'a == b == c', 'a < b && m',
    'x + a * b ** 2 + 1 == c', 'f(a\n    -b)', 'f(a -\n    b)',
} |src|:
    root := cy.parse('v := ' + src).root.?.!root
    print('%{src.replace('\n', '⏎')} => %{sx(root.stmts[0].!var_decl.right)}')
```

```
-a ** b => (pow (minus a) b)
-(a ** b) => (minus [(pow a b)])
a * -b => (star a (minus b))
not a == b and c => (and_op (lnot (equal_equal a b)) c)
!a == b and c => (and_op (equal_equal (lnot a) b) c)
not (a) == b => (lnot (equal_equal [a] b))
a - (b) * c => (minus a (star [b] c))
(a).f(b) + c => (plus (call (. [a] f) b) c)
0..n + 1 => (range 0 (plus n 1))
a == b == c => (equal_equal (equal_equal a b) c)
a < b && m => (less a (bitwiseAnd b m))
x + a * b ** 2 + 1 == c => (equal_equal (plus (plus x (star a (pow b 2))) 1) c)
f(a⏎    -b) => (call f a (minus b))
f(a -⏎    b) => (call f (minus a b))
exit=0
```

세 층(이 절 첫머리의 1 ~ 3)이 그대로 보인다.

- 단항 `-`와 `!`는 층 2(`parseTightTermLeft`)에서 항의 일부로 끝나므로 모든 이항 연산자보다 강하다. `-a ** b`가
  `(-a) ** b`인 이유이고, 수학 표기대로 쓰려면 둘째 식처럼 묶어야 한다.
- `not`은 층 1에서 항을 읽은 뒤 `parseRightExpr2(.and_op, term)`를 부른다. `and`보다 강한 `==`는 흡수하고 `and`는
  남긴다. `!a == b`와 `not a == b`의 트리가 다른 것은 두 이름이 다른 층에 있기 때문이다. 타입이 `bool`이면 둘 다
  컴파일되고, 둘 다 `a != b`와 같아서 값은 우연히 같다. 수에서는 갈린다. `not 1 < 2`는 `false`로 컴파일되고, `!1 == 2`는
  `!1`이 먼저 묶여 '`not` takes a `bool`, found `int`.'다(실행 확인).
- `(b) * c`에서 묶음은 층 1이 항으로 끝낸다. F-154가 이 자리였다.
- 비교는 연쇄하지 않는다. `a == b == c`는 `(a == b) == c`이고, Python의 `a == b and b == c`가 아니다.
- 범위는 가장 약해서 `0..n + 1`이 `0..(n + 1)`이다.
- 마지막 두 줄은 4.4절의 인자 구분을 AST로 본 것이다. 같은 토큰 `-`가 줄 머리에서는 `minus` 단항으로 새 인자를 열고, 줄
  끝에서는 이항이다.

### 4.6 리터럴과 이름

- symbol 리터럴은 0.4.7에 `@usd`에서 `symbol.usd`로 바뀌었다. 이것은 lexer · parser의 리터럴이 아니다. parser에게
  `symbol.usd`는 보통의 `accessExpr`이고, sema가 왼쪽이 `symbol` 타입 심볼이면 리터럴로
  바꾼다(`src/sema_access.zig:757`, `error.Name`과 같은 경로). 옛 `@usd`는 tokenizer가 여전히 `at_ident`로 읽고 sema가
  고치는 법을 말한다('Undeclared `@usd`. A symbol literal is written `symbol.usd`.', `src/sema_lit.zig:880`). 문법을
  늘리지 않고 이름 해석으로 리터럴 꼴을 얻은 선택이다. 대가로 `symbol`이라는 이름의 지역 변수가 타입을
  가린다(`docs/releases/0.4.7.md`).
- dot literal(`.red`)은 `.`과 이름이 붙어 있어야 한다(0.4.6). 전에는 parser가 `.`부터 이름 끝까지를 원문으로 잡아 공백이
  값에 들어갔기 때문이다. 지금 문구는 'Expected the name right after `.`.'(4638)이다.
- 키워드 처리는 여전히 고르지 않다. `struct := 1`, `void := 1`은 통과하고 `scope := 1`은 'Unknown token: scope_k.',
  `spawn := 1`은 'Expected a function call after `spawn`.'이다(6.7절). 앞의 둘이 통과하는 것은 `parseTightTermLeft`가
  `struct_k` · `void_k`를 식 자리에서 이름처럼 받기 때문이다(코드 판독). 0.4.2의 F-78이 지적한 그대로 남아 있다(O-6).

  다만 0.5.11이 매뉴얼 쪽을 맞췄다. `docs/docs.md` "Keywords."는 이제 예약어 35개를 tokenizer와 맞춰 나열한다. `struct`
  · `void` · `self` · `Self`는 문맥 키워드로, `error`는 이름으로 쓸 수 있는 리터럴로 적는다. 그래서 `struct := 1`이
  통과하는 것은 이제 문서화된 동작이다.

  반대 방향의 예외는 0.5.13에 하나 생겼다. `spawn`은 키워드지만 메서드 이름과 `.` 뒤 이름으로는 쓸 수
  있다(`fn (&T) spawn(...)`, `s.spawn(...)`, `src/parser.zig:981-984`, 6.15절). `Scope.spawn` 때문이다.

#### 예제로 보기: `symbol`을 가리는 지역

`symbol.usd`가 문법이 아니라 이름 해석이라는 점은 같은 식이 두 뜻을 갖는 프로그램으로 확인된다.

```cy
-- x01_symbol_shadow.cy
type Box:
    usd int

fn before() -> symbol:
    return symbol.usd

fn after() -> int:
    symbol := Box{usd=7}
    return symbol.usd

print(before())
print(after())
```

```
symbol.usd
7
exit=0
```

두 함수의 `return symbol.usd`는 토큰도 AST(`access_expr`)도 같다. `before`에서는 왼쪽이 `symbol` 타입 심볼로 풀려
리터럴이 되고(`src/sema_access.zig:757`), `after`에서는 지역 변수가 먼저 잡혀 필드 읽기가 된다. 오류도 경고도 없다.
여기서는 반환 타입이 달라 헷갈릴 여지가 적지만, 구문만 보는 도구는 둘을 구별하지 못한다. 예약어로 만들었다면
`symbol`이라는 흔한 이름을 변수로 쓰는 프로그램이 모두 깨졌을 것이다. 옛 `@usd`는 반대로 lexer가 뜻을 정했고 가려질 일이
없었다.

### 4.7 AST

노드는 arena에 `[패딩 7바이트][NodeType 1바이트][NodeData(t)]`로 할당되고, 노드 포인터는 페이로드의 시작을
가리킨다(`Ast.newEmptyNode`, `src/ast.zig:1976`). `Node.type()`은 `p - 1`의 바이트를 읽는다(1127). `cast`는 `cy.Trace`
빌드에서만 태그를 검사한다(1143). 노드 ID나 풀은 없다. 청크의 AST는 arena 하나에 몰려 있고, `clearNodes`(1958)가
한꺼번에 비운다.

`NodeType`은 0.4.2의 120개에서 128개로 늘었다(`fiber_expr`, `suspend_stmt`, `opt_chain`, `error_union` 등). 0.5.10
이후로는 늘지 않았다. 0.5.13의 `for xs |&&x|`에도 새 노드가 없다. parser가 색인 반복으로 풀어 쓴다(아래).

노드마다 저장하는 위치는 소스 바이트 오프셋 하나다. 줄과 열은 저장하지 않고, 필요할 때 `computeLinePos`(2032)가 소스를
처음부터 훑어 `\n`을 센다. 열은 바이트 단위다.

오류 출력의 캐럿은 0.5.10까지 공백을 바이트 수만큼 찍었다. 그래서 한글이 앞에 있으면 오른쪽으로 밀렸다.
0.5.11(`8ed615be`)은 캐럿 앞의 공백을 코드포인트 수로 세게 고쳤다(`src/debug.zig:444-458`, `shownLine`이 돌려준
`shown.col`). 246바이트를 넘는 줄은 오류 위치 주변의 약 240바이트만 보이고, 잘린 쪽에 `...`을 붙인다.

보고되는 `줄:열`의 열은 여전히 바이트다(6.11절). 캐럿도 화면과 다 맞지는 않는다. 코드포인트 수는 표시 폭이 아니어서,
폭이 2칸인 한글 · CJK 뒤의 캐럿은 고정폭 터미널에서 여전히 그 글자 수만큼 왼쪽에 찍힌다.

`cy.parse`는 Zig 노드의 태그 바이트를 그대로 `cy.cy`의 `Node.Tag`로 읽는다(`src/builtins/cy.cy:669`). 그래서 두 열거의
순서가 같아야 한다. `adade453`에서 두 목록은 128개로, 이름이 순서대로 대응한다(스크립트로 비교, `ex/01/zig_nodes.txt` ·
`cy_nodes.txt`). 이 대응을 검사하는 테스트는 여전히 찾지 못했다.

parser가 AST를 풀어 쓰는(desugar) 자리가 0.5.13에 하나 생겼다. `desugarForExBorrow`(`src/parser.zig:2936`)는
`for xs |&&x|:`를 `for 0..xs.len() |i|:`로 바꾸고, 본문의 첫 문장으로 `x := &&xs[i]`를, 끝에 `_ = x`를 넣는다. 원본에
없는 노드(숨은 색인 `for#i` 등)의 위치는 `for` 키워드에 둔다. 그래야 hover나 오류가 `xs`와 `x`를 찾는다.

`xs`를 반복마다 다시 읽으므로, 반복 대상은 호출이 없는 자리(변수나 그 필드 경로)여야 한다. 아니면 parser가
거절한다(6.15절). sema는 이 꼴을 `ex_iterable`로 알아본다([06장](06-memory-ownership.md)).

표면 문법 하나를 parser에서 기존 구문으로 내린 것은 이것이 처음이다. 그래서 formatter와 `cy.parse`의 결과가 갈린다.
formatter는 토큰을 다시 내보내고, `cy.parse`는 풀어 쓴 트리를 본다.

앞 판은 0.3 시절의 흔적 둘을 적었다. 하나는 식별자마다 아무도 읽지 않는 `deps` 해시맵에 넣던 `parseTightTermLeft`의
분기이고, 다른 하나는 빈 `Block.vars`다. 둘 다 0.5.11이 지웠다(`rg 'deps|isVarDeclaredFromScope' src/parser.zig`가 비어
있다).

### 4.8 오류 보고와 복구

parser의 모든 오류는 `reportErrorAtSrc`(`src/parser.zig:3668`)를 지난다. 기본 모드에서는 보고서 하나를 남기고
`error.ParseError`로 parse 전체를 빠져나온다. CLI의 계약은 0.4.2와 같이 "오류 하나"다(6.9절).

0.4.15에서 복구 모드가 들어왔다(`docs/specs/2026-11-12-lsp-design.md` 13절). `ParseOptions.recover`(49)가 켜지면:

- 동기화 단위는 문장이다. `parseStatementOrRecover`(440)는 실패한 문장을 트리에서 빼고, 그 문장이 연 block을 내리고,
  `resumePos`(467)가 고른 줄에서 다시 읽는다. block을 여기서 내리는 것은 오류 경로에서는 `popBlock`이 불리지 않기
  때문이다.
- `resumePos`는 실패한 문장 뒤에서 처음으로 (a) 본문보다 덜 들여 쓴 줄, 또는 (b) 본문과 같은 깊이이면서 오류 위치 이후인
  줄을 고른다. 더 깊은 줄은 실패한 문장의 것으로 본다. panic mode에서 동기화 토큰이 하는 일을 들여쓰기 깊이에 맡긴
  셈이다.
- 같은 위치에서 다시 실패하면 보고서를 만들지 않는다(`last_error_pos`). 상한은 100개다(`max_recover_errors`, 53).
- 문장이 모두 실패한 본문에는 `pass`를 넣는다(416-419). AST의 불변식 "본문은 비지 않는다"를 지키기 위해서다.
  `Node.end`가 이 불변식에 기댄다.
- 구문 오류가 하나라도 있으면 sema를 돌리지 않는다. 부분 트리로 검사하면 빠진 선언 때문에 가짜 'Undeclared'가 난다.
- 토큰 오류는 여전히 하나만 보고한다. tokenizer가 멈추기 때문이다.

한계는 식이 줄을 넘을 수 있다는 문법 자체에서 온다. `return 1 +` 뒤에 빈 줄과 `fn g() -> int:`가 오면, 연산자 뒤 줄 잇기
때문에 `1 + fn g...`으로 읽힌다. 오류는 `fn` 뒤에서 'Expected `(`.'로 난다(6.9절). 같은 구조의 함정이 Python에는 없다.
Python lexer는 괄호 밖의 줄 끝을 항상 NEWLINE으로 낸다.

복구 모드는 CLI에서 켤 수 없다. `cl_vm_set_error_recovery`(`src/lib.zig:731`)를 부르는 호스트와 `cyber-lsp`만 쓴다.

0.4.x 후반의 큰 흐름 하나는 오류 문구가 고치는 법을 말하게 된 것이다. parser 안에만도 다음이 있다.

- '`#`은 주석이 아니다'(`checkPoundComment`, 3680: 'A comment starts with `--`, not `#`.')
- '`!else`는 붙여 쓴다'(3704)
- `else if`(2173)와 `elif`(3470)
- `A || B!T`(5276)
- `?.` 대입(5885)
- 옛 `spawn(f, {a, b})` 꼴(4990)
- `|&&x|`의 반복 대상(2946)

"모델이 쓰는 스크립트도 기준"이라는 원칙(`project_direction.md` 설계 원칙 6)이 프런트엔드에 남긴 자국이다.

#### 예제로 보기: 재동기화가 고르는 줄

다음 파일에는 구문 오류가 여섯 곳(3 · 4 · 6 · 7 · 9 · 11행)에 있다. CLI는 첫 오류에서 끝난다.

```cy
-- x01_recover.cy
fn f(x int) -> int:
    if x > :
        y := x )
        return y
    z := x 1
    return )

print(f(1)
w := 3
print(w w)
```

```
ParseError: Expected an operand on the right.

x01_recover.cy:3:12:
    if x > :
           ^
exit=1
```

배포된 0.5.13 `cyber-lsp`에 같은 파일을 열면 넷이 나온다. Linux에서 실행했고, LSP의 `initialize` · `didOpen` 뒤에
`publishDiagnostics`를 받았다.

```text
3:12 Expected an operand on the right.
6:12 Expected the end of the line or file, found dec.
10:3 Expected `)`.
11:9 Expected `)`.
```

오류마다 `resumePos`가 받은 값과 고른 줄은 다음과 같다(복구 모드를 켠 추적).

| 오류 위치 | 실패한 단위의 시작 | `req_indent` | 다시 시작한 줄 | 건너뛴 줄 |
|---|---|---|---|---|
| 3:12 `if x > :` | 3행 `if` 문 | 4 | 6행 | 4 · 5행(더 깊다) |
| 6:12 `z := x 1`의 `1` | 최상위(문장 밖) | 0 | 9행 | 7행 `return )` |
| 10:3 `:=` | 9행 `print(f(1)` | 0 | 11행 | 10행(오류 위치가 이 줄 안) |
| 11:9 `w` | 11행 | 0 | 파일 끝 | |

4행의 `y := x )`가 빠진 것은 "더 깊은 줄은 실패한 문장의 것"이라는 규칙대로다. 조건식을 고쳐야 본문의 오류가 보인다.

7행의 `return )`가 빠진 이유는 다르다. `z := x`까지는 성공한 문장이고, 남은 `1`은 어느 문장의 실패도 아니다.
`parseBodyStatements`는 `consumeNextLineIndent`에 다음 줄을 묻는데, 현재 토큰이 `new_line`이 아니므로 false를 받고
본문을 닫는다. 함수 선언은 정상으로 끝나고, 최상위의 `consumeRootEnd`가 비로소 남은 토큰을 본다. 그때의 `req_indent`는
0이라 함수의 나머지 줄이 모두 "더 깊은 줄"이 된다.

문장 뒤에 토큰이 남는 부류의 오류에서는 동기화 단위가 문장이 아니라 최상위 선언인 셈이다. 문장 하나를 읽은 직후에 줄
끝을 요구했다면 실패가 그 문장의 것이 되어 7행부터 이을 수 있다. 0.5.14 뒤에 다른 방법으로 고쳤다(N-157,
`parseBodyStatements`의 `body_ends`). 남은 토큰을 바깥의 어느 구문도 받지 않으면 최상위 문장을 다시 읽으며 그 본문에서
오류를 보고하고 다음 줄부터 잇는다. lambda 인자의 본문에서는 아직 나머지 줄을 건너뛴다.

10행의 오류는 9행의 닫히지 않은 괄호에서 왔다. 괄호 안이라 다음 줄의 `w`를 인자로 읽다가 `:=`에서 멈춘 것이다. 선언
`w := 3`은 트리에 없고, 11행의 `w`는 선언되지 않은 이름이 된다. sema를 돌렸다면 사용자가 만들지 않은 'Undeclared' 오류가
하나 더 나왔을 자리다. 구문 오류가 있으면 sema를 멈추는 규칙이 이런 연쇄를 막는다.

### 4.9 parser를 공유하는 도구들

#### `cyber fmt`

`format.format`(`src/format.zig:54`)은 다음 순서로 일한다(`docs/decisions/project_fmt.md` "구조").

1. 소스를 다시 토큰화해, 토큰과 주석을 위치 순서로 늘어놓은 atom 목록을 만든다(`collectAtoms`, 473). 문자열 템플릿은
   atom 하나로 복사한다.
2. AST를 순회하며(`walk`, 629) 줄의 역할(블록 자식 · 같은 수준 · 이어지는 줄)과 이항 · 단항 연산자의 위치만 기록한다.
   순회는 `@typeInfo(NodeData(t))`의 필드를 comptime으로 훑어 일반화했다. 그래서 노드 타입이 늘어도 대개 formatter를
   고칠 필요가 없다.
3. 토큰 사이 공백은 `spacing`(1007) 한 함수가 정한다. 공백을 없앨 때는 두 토큰이 다른 토큰으로 붙지 않는지 본다. 예를
   들어 `- -x`가 주석 `--x`가 되면 안 된다.
4. 결과를 다시 parse해 원본과 AST(위치 제외) · 주석 목록을 비교한다(`Comparer`, 1129). 다르면 `VerifyError`를 내고
   아무것도 쓰지 않는다.

이 설계에서는 formatter가 "토큰을 잃거나 순서를 바꿀 수 없다"는 것이 구조로 보장된다. 남은 위험은 공백만 바꿨는데 뜻이
바뀌는 경우(예: `a [1]` 대 `a[1]`, `- -x`)이고, 이것은 검증 단계가 잡는다. 대가는 Wadler식 줄 재배치가 원리적으로
불가능하다는 것이다.

체인 잇기(0.5.10)가 들어올 때 formatter는 고치지 않았다. 토큰을 다시 내보내는 방식이라, 이어진 줄은 문장에 대한 상대
들여쓰기를 유지한다(6.13절). 0.5.10 이후 `src/format.zig`에는 커밋이
없다(`git log c2e4dbd0..adade453 -- src/format.zig`가 비어 있다). `[&const]T`, `|&&x|`, `s.spawn` 같은 새 문법도
formatter를 고치지 않고 들어왔다. 구조가 준 이득이다.

#### 예제로 보기: formatter가 바꾸는 것과 두는 것

```cy
-- x01_fmt_guard.cy
a  :=  3
print( - -a )
xs:=[]int{ 1,2 }
print(xs[ 1 ]+a*2)
x := 1+
    2   *   3   -- 줄 나눔은 그대로
print( x )
```

```
3
8
7
exit=0
```

같은 파일의 `cyber fmt --stdout`(종료 코드 0):

```text
-- x01_fmt_guard.cy
a := 3
print(- -a)
xs := []int{1, 2}
print(xs[1] + a * 2)
x := 1 +
    2 * 3   -- 줄 나눔은 그대로
print(x)
```

`- -a`의 공백은 남고 `xs[ 1 ]`의 공백은 사라졌다. 토큰 열만 보면 둘 다 "연산자와 항 사이의 공백"이다. 하지만 앞의 것을
붙이면 `--a`가 주석이 되어 `print(`가 닫히지 않는다. `spacing`은 공백을 없앨 때 두 토큰을 붙인 글자가 다른 토큰으로
읽히는지를 본다. 놓친 경우가 있더라도 다시 parse해 AST를 비교하는 단계가 막는다.

두 겹인 이유가 있다. `spacing`의 판단은 토큰 두 개만 보는 국소 규칙이고, 검증은 파일 전체의 뜻을 본다.

`1+` 뒤의 줄바꿈과 이어지는 줄은 그대로다. `x := 1 + 2 * 3`은 한 줄에 들어가지만 합치지 않는다. 줄을 합치거나 나누는
formatter라면 4.4절 표의 "연산자 뒤에서만 끊는다"를 알고 있어야 한다. 토큰을 순서대로 내보내는 formatter에는 그 지식이
필요 없다. 작성자가 이미 고르고 parser를 통과한 자리를 옮기지 않기 때문이다.

#### `cyber-lsp`

`docs/specs/2026-11-12-lsp-design.md`는 컴파일러를 재사용하기로 결정했다. 그러면 진단이 `cyber` 실행 결과와 같고 버전이
함께 잠긴다. 편집 중인 문서는 full sync(`change: 1`)로 받고, 150 ms 디바운스(`src/lsp_main.zig:23`) 뒤에 전체를 다시
컴파일한다. 검사 1회는 ReleaseFast에서 약 5 ms였다(같은 문서 P1절, 작성 당시 측정).

근거는 "파일이 스크립트 크기"라는 용도 가정이다. 그래서 RLS식 재사용의 약점(느림)은 작다. 반면 zls식 이중 구현의
약점(불일치)은 compile-time 평가 때문에 크다(같은 문서 4절).

completion을 위해 parser에 불완전한 식 노드를 넣지는 않는다. 서버가 커서 둘레를 글자 수준으로 보정한 사본을
컴파일한다(`src/lsp/complete.zig`). 체인 잇기 줄에서는 `.`의 receiver를 앞 코드 줄 끝에서 찾는다(`chainReceiverEnd`,
144).

0.5.11은 임베딩 멤버와 템플릿 인스턴스(`[]int`, `Box[int]`)의 메서드를 completion에 넣었다. 필드 대입
오타(`p.gama = 3`)의 'Did you mean' 힌트도 빠른 수정으로 준다(`docs/releases/0.5.11.md`, 기록 인용). 0.5.13의
`|&&x|`에서는 풀어 쓴 노드의 위치를 원본 토큰에 맞춰 두었다. 그래서 hover · definition · highlight · rename이 원본
위치로 답한다(`src/lsp/test.zig`의 시험, `8e040b03`).

#### tree-sitter 문법

`exts/tree-sitter/grammar.js`(1010줄)와 외부 scanner `src/scanner.c`(161줄)는 컴파일러와 별개인 두 번째
문법이다(`docs/decisions/project_tree_sitter.md`). 두 구현은 블록 모델이 다르다. scanner는 Python처럼 indent 너비
스택(`Array(uint16_t)`)을 두고 NEWLINE · INDENT · DEDENT를 내며, 괄호 안의 줄 끝은 공백으로 본다. 컴파일러 parser에는
스택도 DEDENT도 없고, 호출 인자 안의 줄 끝을 인자 구분자로 쓴다. `project_tree_sitter.md`의 "컴파일러 파서와 다른 점"은
이 가운데 인자 구분의 차이만 적었고 블록 모델의 차이는 적지 않았다.

우선순위 표는 `PREC` 상수로 손으로 맞춘다("mirrors `getBinOpPrecedence`", grammar.js 13행). 체인 잇기도 따로 구현했다.
scanner가 같은 조건의 줄에서 NEWLINE · INDENT를 내지 않는 식이다. 0.5.7은 이 문법을 검사에도 썼다. 저장소 `.cy` 1242개를
옛 문법과 새 문법으로 parse해 뜻이 바뀐 파일을 찾았다(`docs/releases/0.5.7.md` 확인 절).

0.5.10 이후 이 문법을 건드린 커밋은 넷이다.

- 값을 주지 않고 떠나는 `switch` 분기(`case 0 => continue`, `fbe6ff70`)
- `[&const]T`(`21187f8d`)
- textobjects · folds · rainbows 쿼리(`ef6d6dab`)
- `s.spawn`(`edc06a82`)

문법을 바꿀 때마다 컴파일러, tree-sitter, cyber.nvim(별도 저장소로 sync) 세 곳을 고친다. 이 비용이 릴리스 노트마다
"편집기" 절로 남아 있다.

## 5. 소스 읽기 지도

줄 번호는 `adade453` 기준이다.

| 순서 | 위치 | 볼 것 |
|---|---|---|
| 1 | `src/compiler.zig:625` `compile`, `:985` `compileInner`, `src/codegen.zig:15` `genAll` | 4.1절 표를 옆에 두고 단계 순서 |
| 2 | `src/compiler.zig:2081` `loadChunk`, `:1298` `performChunkParse`, `:2199` `reserveChunkSyms` | 프런트엔드가 끼는 자리, 오류 콜백 |
| 3 | `src/tokenizer.zig:7` `keywords`, `:57` `TokenType`, `:174` `Token`, `:1210` `MaxSrcLen`, `:1220` 크기 테스트 | 토큰 표현, 24비트 위치와 소스 크기 상한 |
| 4 | `src/tokenizer.zig:694` `tokenize`, `:645` `tokenizeIndentOne`, `:320` `tokenizeOne`, `:768` `tokenizeStringOne`, `:1026` `isDigitSeparator` | 배열 선할당, indent 토큰, 보간, 구분자 |
| 5 | `src/parser.zig:150` `parse`, `:209` `parseRoot`, `:259` `consumeNextLineIndent`, `:384` `parseBodyStatements`, `:498` `parseFirstChildIndent` | parser 주도 layout. 291-296과 510-514에서 탭 · 공백 문구를 고르는 방식(O-18 수정 뒤 같다) |
| 6 | `src/parser.zig:4289` `chainContinuation`, `:4315` `chainTokenAt`, `:423` `consumeRootEnd` | 0.5.10 체인 잇기 |
| 7 | `src/parser.zig:5115` `parseTermExpr`, `:4327` `parseTightTermWithLeft`, `:5244` `parseExprWithLeft`, `:4125` `parseRightExpr`, `:4139` `parseRightExpr2`, `:6039` `getBinOpPrecedence` | 식의 세 층과 precedence climbing |
| 8 | `src/parser.zig:3445` `parseStatement`, `:3457` `enterNest`, `:5813` `parseExprOrAssignStatement`, `:2936` `desugarForExBorrow` | 문장 디스패치, 중첩 한도, `=` · `:=` · `op=`, `\|&&x\|` 풀어 쓰기 |
| 9 | `src/parser.zig:440` `parseStatementOrRecover`, `:453` `recoverAt`, `:467` `resumePos`, `:3668` `reportErrorAtSrc` | 복구 모드 |
| 10 | `src/ast.zig:9` `NodeType`, `:986` `NodeData`, `:1124` `Node`, `:1976` `newEmptyNode`, `:2032` `computeLinePos` | 노드 배치와 위치 |
| 11 | `src/format.zig:54` `format`, `:473` `collectAtoms`, `:629` `walk`, `:1007` `spacing`, `:1129` `Comparer` | 토큰 기반 formatter와 검증 |
| 12 | `src/lsp_main.zig`, `src/lsp/server.zig:515` `onDidChange`, `src/lsp/symbols.zig:169`, `src/lsp/complete.zig:144` | full sync, 복구 parse, 체인 receiver |
| 13 | `exts/tree-sitter/grammar.js`, `exts/tree-sitter/src/scanner.c` | 두 번째 문법과 indent 스택 |
| 14 | `src/builtins/cy.cy:53` `Node`, `:669` `ZNode.type`, `:1207` `parse` | Cyber 쪽 AST 노출과 순서 결합 |

문법 규칙을 테스트로 보려면 다음을 본다.

- `src/test/syntax/`: 특히 `wrap_chain.cy`, `wrap_chain_case_error.cy`, `wrap_chain_indent_error.cy`,
  `change_to_tabs_error.cy`, `next_line_tabs_error.cy`, `root_tab_indent_error.cy`, `tabs_spaces_error.cy`
- `src/test/core/op_precedence.cy`
- lib 테스트 `src/lib_test/format.zig`
- 서버 테스트 `src/lsp/test.zig`

## 6. 실험

예제는 세션 scratchpad의 `study0513/ex/01/`에 두었다. 저장소 밖이므로 아래 코드 블록이 원본이다. 모든 파일을 0.5.13
ReleaseSafe macOS aarch64 바이너리로 다시 실행했다(실행 확인). 출력 속 예제 폴더 경로는 `$EX/`로 줄였다.

앞 판은 Linux aarch64(musl) 바이너리로도 돌려 두 플랫폼의 출력이 같음을 확인했지만, 이번 판은 Linux에서 다시 돌리지
않았다. 아래에서 "0.5.10에서는"이라고 적은 비교는 `c2e4dbd0`에서 빌드한 바이너리를 같은 파일로 돌린 결과다.

### 6.1 파이프라인 끝: `cyber compile`의 bytecode 덤프

```cy
-- e01_pipeline.cy
fn sq(x int) -> int:
    return x * x
print(sq(7))
```

`cyber compile e01_pipeline.cy`는 2084줄을 낸다(0.5.10은 1804줄). 다음은 머리와 사용자 청크 부분을 발췌한 것이다.

```text
Bytecode:
--chunk0 $EX/e01_pipeline.cy:
0:0 .nop32: 
--1 `fn @program_init`
0:3 .chk_stk: ret=0, frame=9
0:6 .const_64: %4 = 3004422572928
...
--start
...
0:88 .const_16s: %2 = 7
0:91 .mul_ovf: %1 = %2 * %2 i64
0:96 .mov: %13 = %1
0:99 .const_16: %14 = 2
0:102 .call_host: %6 = int_fmt(%13..%15)
0:107 .call_host: %2 = prints_(%6..%7)
...
--0 `fn sq`
0:138 .chk_stk: ret=1, frame=6
0:141 .mul_ovf: %0 = %5 * %5 i64
0:146 .ret: 
```

끝의 청크 요약:

```text
chunk0 $EX/e01_pipeline.cy:
  syms: 4
  funcs: 6
...
chunk1 core:
  syms: 1221
  funcs: 488
...
chunk2 meta:
  syms: 200
  funcs: 63
```

읽을 것:

- 청크 번호는 `ensureModule` 순서다. main이 0, core가 1, core가 끌어온 meta가 2다(4.1절 표 3 · 5단계).
- 숨은 `@program_init` · `@program_deinit`이 사용자 함수보다 먼저 나온다(4.1절 표 10단계). `--start`가 main 블록이다.
- `sq(7)`은 호출되지 않고 main 안에 펼쳐졌다(`0:91 .mul_ovf`). `print(int)`도 main 안에 펼쳐져 호스트 함수 `int_fmt` ·
  `prints_`의 호출만 남았다. 인라인 정책(`src/inline_policy.zig`)과 MIR의 레지스터 배정은 04장에서 다룬다. 0.5.10의 같은
  덤프에서 `@program_init`의 프레임은 14였고 지금은 9다. 곱셈은 0.5.0부터 overflow를 검사하는 명령(`mul_ovf`)이다.
- 덤프 전체의 함수 머리(`--N \`fn`)는 138개다(0.5.10은 112개). core의 `funcs: 488`은 심볼 수다. 0.5.10의 lazy body
  때문에 생성된 본문은 그보다 훨씬 적다(03장).
- 실행마다 다른 값이 있다. 같은 바이너리로 두 번 덤프하면 `.const_64`의 값 두 줄만 다르다(`3004422572928` 대
  `5523123096448`). `@program_init`과 `--start`에 한 번씩 나오는 같은 주소다. 프로세스 안의 주소가 상수로 bytecode에
  박힌다는 뜻이다. 그래서 이 bytecode는 그대로 직렬화하거나 캐시할 수 없다(코드 생성 쪽 논의는 04장, O-11).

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

### 6.3 탭 · 공백 오류 문구 (O-18, 0.5.11에서 고침)

공백 4칸 블록 안에서 셋째 줄만 탭으로 들여 썼다(`e02b_tabs.cy`: `fn f() -> int:` / 공백 4칸 `x := 1` / 탭 `return x` /
`print(f())`).

```text
ParseError: Expected spaces for the indentation.

$EX/e02b_tabs.cy:3:2:
	return x
 ^
```

반대로 탭 블록 안에 공백 줄을 두면 다음과 같다(`e02c_tabs_rev.cy`).

```text
ParseError: Expected tabs for the indentation.

$EX/e02c_tabs_rev.cy:3:5:
    return x
    ^
```

둘 다 블록이 쓰는 종류를 "Expected"로 말한다. 0.5.10에서는 같은 두 파일이 문구를 서로 바꿔 냈다. 블록의 종류가 아니라
찾은 종류를 "Expected"로 말했기 때문이다(앞 판의 발견 O-18). 원인과 수정은 4.3절에 있다.

최상위 줄 앞의 탭(`e02d_tab_root.cy`: `x := 1` / 탭 `print(x)`)은 0.5.10에서 'Expected tabs for indentation.'이었다.
지금은 공백과 같이 'ParseError: Unexpected indentation.'(2:2)이다. O-18은 0.5.13에서 닫혀 있다(실행 확인, 회귀 시험
`src/test/syntax/next_line_tabs_error.cy` · `change_to_spaces_error.cy` · `root_tab_indent_error.cy`).

### 6.4 체인 잇기(0.5.10)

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

`1 + s\n    .len()`이 4인 것은 이어진 줄이 줄 끝 바로 앞의 항(`s`)에 붙기 때문이다. `(1 + s).len()`이 아니다.

다음은 경계 세 가지다.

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

$EX/e04_chain_shallow.cy:5:3:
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
CompileError: Cannot resolve `.to_upper` here. The expected type is unknown, or it has no such member.

$EX/e05b_chain_stmt_depth.cy:3:5:
    .to_upper()
    ^~~~~~~~~
```

최상위에서도 같은 CompileError가 난다(`s := 'abc'` 다음 줄 0칸 `.to_upper()`, `e05c_chain_top.cy`). 같은 깊이의 줄은 새
문장(dot literal 호출)으로 parse되고, 오류는 sema가 낸다. 문구는 체인 규칙을 말하지 않는다.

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
ParseError: Expected a `case` or an `else` block.

$EX/e05_chain_switch.cy:6:9:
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

$EX/e06b_paren_wrap.cy:1:8:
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
| `e09a`: `x := 1_` | 'ParseError: Expected the end of the line or file, found underscore.' | 1:7 |
| `e09b`: `x := 0x_ff` | 'ParseError: Expected the end of the line or file, found ident.' | 1:8 |
| `e09c`: `x := 1e_5` | 'TokenError: Expected a number.' | 1:8 |
| `e09d`: `print(@usd)` | 'CompileError: Undeclared `@usd`. A symbol literal is written `symbol.usd`.' | 1:7 |
| `e09e`: `var x E = .  a` | 'ParseError: Expected the name right after `.`.' | 3:11 |

앞의 둘은 tokenizer가 `_`를 구분자로 보지 않아 토큰이 쪼개진 결과이고, 문구가 원인을 말하지 않는다. 고치는 법을 말하는
것은 옛 표기 `@usd`의 문구뿐이다.

### 6.7 키워드를 이름으로

| 파일 · 소스 | 결과 |
|---|---|
| `e12`: `struct := 1` / `void := 2` / `print(struct + void)` | `3` |
| `e12b`: `scope := 1` | 'ParseError: Unknown token: scope_k.' (1:1) |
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

| 식 | 0.5.13 | 바뀐 릴리스와 이전 값 | 비교 |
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

"이전 값" 칸은 모두 릴리스 노트(`0.4.6.md`, `0.4.11.md`, `0.4.12.md`, `0.5.3.md`, `0.5.7.md`)에서 옮긴 것이고, 옛
바이너리로 실행하지 않았다. 0.5.13 칸만 실행 결과다. 표는 0.5.10 이후 바뀌지 않았다.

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

`a %= 3`(`e13b`)은 'ParseError: Expected an operand on the right.'(2:4)이고, `a **= 2`(`e13c`)도 같은 문구(2:5)다.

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
ParseError: Expected `(`.

$EX/e10_multi_error.cy:4:4:
fn g() -> int:
   ^
```

같은 커밋(`adade453`)으로 빌드한 `cyber-lsp`(macOS, ReleaseSafe)에 `initialize` · `didOpen`을 보내고 첫
`publishDiagnostics`를 받았다(`ex/01/lsp_diag.py`, positionEncoding `utf-8`). 결과는 0.5.10 판과 같다.

```text
4:4 Expected `(`.
5:12 Expected `)`.
9:3 Expected `)`.
```

첫 오류는 `return 1 +`가 빈 줄을 건너 `fn g() -> int:`를 오른쪽 피연산자로 삼아 생겼다(4.8절의 한계). 둘째 오류는
`x := (2`에서 났다. 셋째는 `print(f(`가 다음 줄의 `y`를 인자로 읽고 `:=`에서 멈춘 것이다.

줄이 서로를 삼키지 않는 꼴에서는 다음과 같다(`e10b_multi_error_clean.cy`: `if 1 2:`, `x := 1 )`, `h := [1`).

```text
2:10 Expected `:`.
7:12 Expected the end of the line or file, found right_paren.
10:8 Expected `]`.
```

CLI는 첫 줄만 낸다('ParseError: Expected `:`.', 2:10). 새 parser 오류도 서버에 같은 문구로 나온다.
`e19b_ex_capture_call.cy`는 `3:5 \`|&&x|\` changes the elements of a variable or of a field ...`이고, `e02b_tabs.cy`는
`3:2 Expected spaces for the indentation.`이다. 이 절의 언어 서버 실험은 macOS에서만 했다(4.8절의 예제는 Linux에서
돌렸다).

### 6.10 24비트 위치와 16 MiB 상한 (O-17, 0.5.11에서 고침)

80바이트 주석 줄 222,823개(약 17 MiB) 뒤에 `print(1)`과 `x := )`를 둔 파일을 아래 명령으로 생성했다. 17 MiB라 실험 뒤
지웠다.

```bash
python3 -c "
line='-- ' + 'x'*76 + '\n'
n=(17*1024*1024)//len(line)+1
open('e17_big.cy','w').write(line*n + 'print(1)\nx := )\n')"
```

0.5.13:

```text
TokenError: The source is 17825856 bytes. A source can be at most 16 MiB (16777215 bytes). Split it into modules, or read large data at run time.

$EX/e17_big.cy:1:1:
-- xxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxx
^
```

0.5.10에서는 같은 파일이 다음과 같았다(같은 날 0.5.10 바이너리로 다시 실행).

```text
ParseError: Expected right expression for assignment statement.

$EX/e17_big.cy:13108:79:
-- xxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxx
                                                                              ^
```

실제 오류는 222,825번째 줄에 있다. 오류의 바이트 위치 17,825,854를 2^24로 나눈 나머지는 1,048,638이고, 그 위치가
13108번째 줄 79열이었다. 조용히 틀린 위치를 내던 것이 이제 크기 오류가 됐다.

경계도 확인했다. 같은 꼴로 정확히 16,777,215바이트(`MaxSrcLen`)인 파일은 받아들여 맞는 위치를 낸다. 오류는 'ParseError:
Expected a value to assign.'(209717:6)이고, 캐럿이 `x := )`의 `)`를 가리킨다. 한 바이트 더 긴 16,777,216바이트
파일에서는 위의 TokenError가 난다. `cyber fmt --check`도 16,777,215바이트 파일을 받아 같은 위치(`209717:6`)를 보고한다.

O-17은 0.5.13에서 닫혀 있다(실행 확인). 회귀 시험은 `src/tokenizer.zig:1291` 근처의 단위 시험이고, `MaxSrcLen + 1`
바이트 소스를 넣는다.

남은 것이 있다. 한도는 청크(소스 파일) 하나의 크기다. 위치가 24비트인 표현 자체는 그대로라서 토큰 배열의 크기와 시작
비용은 바뀌지 않았다(8.2절 4).

### 6.11 바이트 열

```cy
-- e14_column.cy
print("한글한글") 1+
```

```text
ParseError: Expected the end of the line or file, found dec.

$EX/e14_column.cy:1:23:
print("한글한글") 1+
              ^
```

`1`은 15번째 글자인데 23열(바이트)로 보고된다. 캐럿은 0.5.11부터 코드포인트 수(14칸 뒤)에 찍힌다. 0.5.10에서는 캐럿도
바이트 수(22칸 뒤)만큼 밀렸다(같은 파일을 0.5.10 바이너리로 돌려 확인).

표시 폭(East Asian Width)까지 맞춘 것은 아니다. 한글은 고정폭 터미널에서 2칸을 차지하므로, 화면에서는 캐럿이 여전히
`1`보다 4칸 왼쪽에 보인다. 표시 폭 보정은 `project_compile_error_report.md` "하지 않는 것"이 미뤘다. 열 번호가
바이트라는 것도 그대로다. LSP는 `utf-8` 위치 인코딩을 협상하고, 아니면 UTF-16으로 바꾸므로 편집기 쪽은 맞다.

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

$EX/e15_else_if.cy:4:6:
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

`cyber fmt --stdout e16_fmt_in.cy`(종료 코드 0, 0.5.10 판과 같은 출력):

```text
fn add(a int, b int) -> int:
    return a + b * 2
xs := []int{1, 2, 3}
p := add(1, 2)
    .fmt()
case_ := .red
print(xs.len())
```

2칸 들여쓰기가 4칸이 되고, 체인 잇기 줄은 문장 기준 들여쓰기를 지킨다. `.red`는 어떤 enum에도 맞지 않지만, formatter는
sema를 돌리지 않으므로 그대로 둔다. 구문 오류가 있는 파일은 거절한다. `cyber fmt --stdout e10_multi_error.cy`는
'$EX/e10_multi_error.cy:4:4: error: Expected `(`.'를 내고 종료 코드 1로 끝난다.

0.5.13의 `for ds   |&&d|:` / 2칸 `d+=10`(`e19c_fmt.cy`)도 `for ds |&&d|:` / 4칸 `d += 10`으로 나온다. parser가 이 루프를
색인 반복으로 풀어 쓰지만(4.7절), formatter는 토큰을 다시 내보내므로 원본 꼴이 남는다. 검증은 양쪽을 같은 parser로 푼
트리끼리 비교하므로 통과한다.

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

stderr에는 `cy.parse`가 구문 오류를 기록한다. 0.4.8부터 panic 대신 이렇게 한다.

```text
Expected `)`.
<memory>:1:8:
x := (1
       ^
```

`not a == 2 and ...`는 `(not (a == 2)) and (...)`로, `flags && 1 << bit`는 `flags && (1 << bit)`로 묶였다. 4.5절 표
그대로다. 체인 잇기 줄은 한 줄로 쓴 `s.trim().len()`과 같은 트리다.

stdout과 stderr를 한 파이프로 합치면 macOS에서는 stderr 줄이 `true` 앞에 나온다. 앞 판의 기록으로는 Linux에서 뒤에
나왔다. 출력 버퍼링 순서의 차이이고, 0.5.13에서 Linux는 다시 돌리지 않았다.

풀어 쓴 구문은 `cy.parse`에 풀린 꼴로 보인다. `cy.parse('for ds |&&d|:\n    d += 10\nfor ds |d|:\n    pass\n')`의 최상위
두 문장의 태그는 `for_range_stmt`, `for_iter_stmt`다(`e19d_parse.cy`, 실행 확인). 원본이 `|&&d|`였다는 정보는
`cy.parse`의 트리에 남지 않는다.

### 6.15 0.5.11 ~ 0.5.13의 프런트엔드 변화

다음은 `for xs |&&x|`(0.5.13)와 색인을 함께 받는 꼴이다.

```cy
-- e19_ex_capture.cy
type D:
    n int

ds := []D{{n = 1}, {n = 2}}
for ds |&&d|:
    d.n += 10
for ds |i, &&d|:
    d.n += i
print(ds[0].n)
print(ds[1].n)
```

```text
11
13
```

반복 대상이 호출이면 sema가 아니라 parser가 거절한다(`e19b_ex_capture_call.cy`: `for mk() |&&x|:`).

```text
ParseError: `|&&x|` changes the elements of a variable or of a field (`for xs |&&x|:`, `for self.items |&&x|:`). Keep the list in a variable first.

$EX/e19b_ex_capture_call.cy:3:5:
for mk() |&&x|:
    ^
```

그 밖의 것(파일마다 한 줄, 모두 실행 확인):

| 파일 · 소스 | 결과 |
|---|---|
| `e20_spawn_name.cy`: `fn (&T) spawn(k int) -> int` 선언과 `t.spawn(2)` | `3`. 키워드 `spawn`이 메서드 이름과 `.` 뒤에서는 이름이다(0.5.13) |
| `e21_const_span.cy`: `fn total(xs [&const]int) -> int`에 `total({1, 2, 3})` | `6`. 타입 자리의 `[&const]T`(0.5.11) |
| `e15b_elif.cy`: `elif x > 2:` | 'ParseError: `elif` is not a keyword. Write `else cond:`, not `elif cond:`.' (4:1) |
| `e22_ternary.cy`: `x := c ? 1 : 2` | 'ParseError: Expected `else`.' (2:10). 문구가 `if (c) a else b`를 안내하지 않는다(진단 묶음 S-10에서 이 장에 드는 것, 0.5.10과 같음) |
| `e18_nest.cy`: 괄호 1001겹 `x := ((...1...))` | 'ParseError: The code nests too deeply. The parser can nest at most 1000 levels of terms and statements. Move inner parts into local variables or functions.' (1:1005). 긴 줄이라 소스 줄은 위치 주변만 `...`으로 잘려 보인다 |
| `e18b_nest.cy`: 괄호 300겹 | 'CompileError: The code nests too deeply. Expressions and statements can nest at most 256 levels. Move inner parts into local variables or functions.' (1:261). parser는 통과하고 sema가 멈춘다 |
| `e18c_chain.cy`: `1 + 1 + ... + 1` 900항 | `900`. 0.5.13부터 산술 체인은 sema의 256단에 걸리지 않는다(N-128) |
| `e18d_fmt_nest.cy`: 괄호 1001겹을 `cyber fmt --check`로 | 'e18d_fmt_nest.cy:1:1005: error: The code nests too deeply. The parser can nest at most 1000 levels ...', 종료 코드 1. sema를 돌지 않는 formatter는 parser 한도가 지킨다 |

## 7. 0.4.2 → 0.5.13: 무엇이 왜 바뀌었나

0.4.2(`b40531a1`) 이후 `src/parser.zig`는 70커밋, `src/tokenizer.zig`는 12커밋, `src/ast.zig`는 30커밋에 걸쳐 바뀌었다.
세 파일의 diff는 +1929 / -417줄이다(`parser.zig` 4809 → 6133줄). 그 가운데 0.5.10 뒤의 것은 각각 9 · 2 · 6커밋이다.
`src/format.zig`는 0.5.10 뒤로 바뀌지 않았다.

| 릴리스 | 변화 | 근거 |
|---|---|---|
| 0.4.3 | 현재 문법의 tree-sitter 문법 추가 | `docs/releases/0.4.3.md`, `project_tree_sitter.md` |
| 0.4.5 | 메서드 receiver 오류가 parser panic 대신 'Expected a parameter name.' | `0.4.5.md` |
| 0.4.6 | `cyber fmt` 구현(F-33), 숫자 구분자 `_`, `parseRightExpr2` 안쪽 루프의 우선순위 버그, `op_pos`, 연산자 토큰의 끝 위치가 한 글자 짧던 것, 소스 끝 연산자에서 범위 밖 읽기, `1e_5` · `0o7_8`, dot literal 공백 금지 | `0.4.6.md`, `project_fmt.md` |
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
| 0.5.8 | `else` 분기의 캡처 | `0.5.8.md`, `project_else_capture.md` |
| 0.5.10 | `.name` 체인 잇기, 토큰 배열 선할당, lazy body(프런트엔드 밖이지만 파이프라인 순서를 바꿈) | `0.5.10.md`, `project_chain_continuation.md`, `project_startup_compile_cost.md` |
| 0.5.11 | 16 MiB를 넘는 소스 거절(O-17), 블록 둘째 줄부터의 탭 · 공백 문구(O-18), parser 중첩 1000단 한도(N-21), 타입 자리 어디서나 `fnsym(...)`(N-27), 읽기 전용 span 타입 `[&const]T`(N-3), 값을 주지 않고 떠나는 `switch` 식 분기(`case 0 => continue`), 파일 마지막 선언의 `--\|` 문서 주석 보존(`cy.ParseResult.stmt_docs`), 오류 표시의 긴 줄 자르기와 코드포인트 캐럿, 죽은 코드 삭제(`TokenType.mod_k`, `BinaryExprOp.cast`, parser `deps` · `Block.vars`, `BackendLLVM` 분기), 매뉴얼 Keywords 절을 tokenizer와 맞춤(35개), LSP의 임베딩 멤버 · 템플릿 메서드 completion | `0.5.11.md`, `project_compiler_limits.md`, `project_const_span.md` |
| 0.5.12 | 프런트엔드 변화 없음. 뒤 단계가 트리 IR → MIR → bytecode로 바뀜(`mir_lower.zig` · `mir_bc.zig`). 몸체 없는 마지막 `case`는 컴파일 오류 | `0.5.12.md`, `project_mid_ir.md` |
| 0.5.13 | `for xs \|&&x\|`(parser가 색인 반복으로 풀어 씀, N-123), `spawn`을 메서드 이름과 `.` 뒤 이름으로 허용(`s.spawn`), 사용자 타입의 다중 인덱스에 범위(`g[0..2, 1]`, `g[.., 1]`), 사용자 `` `!=` `` 메서드, 트리 코드 생성 경로 삭제(`bc_gen.zig` → `codegen.zig` + `bc_emit.zig`) | `0.5.13.md`, `project_scope_spawn.md`, `project_mid_ir.md` |

우선순위 표가 세 번 바뀐 계기는 셋 다 같다. 모델이나 예제가 쓴 코드가 쓴 사람의 뜻과 다르게 묶였다.

- `not`: tars-agent 스파이크에서 qwen 과제가 실패했다(F-123).
- 시프트: `a << seed % 1000`이 `Array`에 더하기 대신 `%`를 `void`에 걸어 컴파일 오류가 났다(0.5.3).
- 비트 연산: 0.5.3이 남긴 `flags && 1 << bit` 함정을 닫았다(0.5.7).

셋 다 오류 없이 값이 바뀌는 깨지는 변경이었고, 1.0 전에는 경고 단계 없이 바꾼다는 프로젝트 원칙을 따랐다. 0.5.7은
tree-sitter 문법을 차분 도구로 썼다. 저장소 `.cy` 1242개 가운데 뜻이 바뀐 파일은 `core/op_precedence.cy` 하나였다.

0.5.11 ~ 0.5.13의 프런트엔드 변화는 성격이 다르다. 새 표기는 `[&const]T`와 `|&&x|` 둘이다. 있던 표기를 받는 자리도 조금
넓혔다. 값을 주지 않고 떠나는 `case 0 => continue`, 타입 자리의 `fnsym(...)`, `s.spawn`, 다중 인덱스의
범위(`g[0..2, 1]`. parser는 그대로이고 sema가 받는다)다. 나머지는 이미 찾아 둔 한계를 "조용히 틀림 · 호스트 abort"에서
"문구 있는 오류"로 바꾼 것이다. 앞 판의 등록부가 찾은 것은 24비트 위치의 넘침(O-17)과 거꾸로 된 탭 · 공백
문구(O-18)이고, 리뷰가 찾은 것은 깊은 중첩(N-21)과 매개변수 · 반환 타입에 쓴 `fnsym(...)`의 컴파일러 panic(N-27)이다.

`|&&x|`는 새 AST 노드 없이 parser가 풀어 쓰는 첫 구문이다(4.7절). 이렇게 설계한 근거는, borrow 검사기가 이미 아는
꼴(`x := &&xs[i]`)로 내리면 검사 규칙을 새로 쓰지 않아도 된다는 것이다. 10장 계통 A의 "표면 문법마다 규칙을 따로 쓴다"는
문제를 parser 쪽에서 피한 사례다.

앞 판이 적은 문서 불일치(`docs/releases/0.5.7.md`의 "0.5.2에서 시프트만")는 0.5.11에서 0.5.3으로 고쳐졌다(`0.5.11.md`의
문서 항목, 기록 인용). 시프트 변경 커밋 `7a14a771`(2026-11-29)은 `git describe --contains`로 `0.5.3~18`이다.

## 8. 열린 문제 · 건전성 구멍 · 미완 지점

### 8.1 옛 문서의 발견 재확인

| 옛 항목 | 0.4.2 상태 | 0.5.13 |
|---|---|---|
| 오류 복구 없음(F-78 일부) | 첫 오류에서 중단 | 복구 모드로 해결(0.4.15). CLI 기본 계약은 여전히 하나(6.9절) |
| 바이트 열, 캐럿 어긋남(F-78 일부, O-6) | 재현 | 일부 고침(0.5.11). 캐럿은 코드포인트 수로 찍힌다. 열 번호는 바이트 그대로이고, 표시 폭이 2칸인 글자 뒤에서는 캐럿이 여전히 어긋난다(6.11절, 실행 확인) |
| 키워드 처리 불균일(F-78 일부, O-6) | `struct := 1` 통과, `scope := 1` 거절 | 동작은 그대로(6.7절, 실행 확인). 매뉴얼이 `struct` · `void`를 문맥 키워드로 적어 문서와는 맞게 됐다(0.5.11). `scope := 1`의 문구 'Unknown token: scope_k'는 내부 토큰 이름을 그대로 낸다 |
| `tokenizer.cy`의 `:=` 뒤 `advance` 누락(F-78 일부) | 버그 | 2026-11-10 `b63f36ee` 수정(findings 표) |
| 24비트 토큰 위치(O-17) | 추정 | 0.5.10 판이 실행으로 확인, 0.5.11이 16 MiB 상한 오류로 닫음(6.10절, 실행 확인) |
| 탭 · 공백 문구가 반대(O-18) | - | 0.5.10 판이 찾음, 0.5.11이 고침(6.3절, 실행 확인) |
| `cyber fmt` 미구현(F-33) | panic | 0.4.6 구현 |
| `resolveCopyCtor` 등 죽은 코드(F-61) | 있음 | 2026-11-06 삭제 |
| `compileInner`의 TODO "타입 패스와 본문 패스 분리" | 있음 | 주석 그대로(1001). 본문 분리는 lazy body로 일부 이뤄졌다 |
| `%=` · `**=` 미지원, `a + = 2` 허용 | 재현 | 그대로(6.8절) |
| `Block.vars`/`isVarDeclaredFromScope` 흔적 | 미확인 | 0.5.11에서 삭제(코드 판독: `rg` 결과 없음) |
| `cy.cy` `Node`와 `ast.NodeType` 순서 결합 | 테스트 없음 | 128개 일치(스크립트 비교). 테스트는 여전히 없음 |
| `TokenType.mod_k` 죽은 값 | 있음 | 0.5.11에서 삭제(`TokenType` 113 → 112) |
| `BinaryExprOp.cast`의 우선순위 4, `BackendLLVM => error.TODO` | 있음 | 0.5.11에서 삭제(코드 판독) |
| `docs.md` 키워드 수 | 23개라 하고 22개 나열 | 0.5.11이 고침. "35개"라 하고 목록도 35개다. 문맥 키워드(`self` · `Self` · `struct` · `void`) 4개와 리터럴(`true` · `false` · `none` · `undef`, 예약 아닌 `error`)은 따로 적는다. tokenizer의 42개는 예약어 35 + `struct` · `void` · `error` + `true` · `false` · `none` · `undef`로 빠짐없이 대응한다(`docs/docs.md` "Reserved identifiers."와 `src/tokenizer.zig:7`의 표를 대조, 코드 판독) |

### 8.2 연구 과제

1. 이중 문법. 컴파일러 parser와 tree-sitter는 블록 모델부터 다르다. 컴파일러 parser는 스택 없이 indent를 비교하고 괄호
   안의 줄 끝을 인자 구분으로 본다. tree-sitter는 indent 스택을 쓰고 괄호 안의 줄 끝을 공백으로 본다. 문법을 바꿀 때마다
   세 곳(컴파일러, tree-sitter, cyber.nvim)을 고친다. 선택지는 다음 셋이고, 비용 모델이 있는 비교가 필요하다.
   - (a) 컴파일러 parser를 tree-sitter와 같은 모델로 좁힌다. 괄호 안의 줄 끝을 공백으로 보는 것인데, 결정 문서가 "범위가
     크다"며 미뤘다.
   - (b) 컴파일러 parser가 CST를 내고 하이라이트도 그것을 쓴다. rust-analyzer 방식이고, 편집기에 내장된 tree-sitter
     생태계를 잃는다.
   - (c) 차분 검사를 CI에 상시로 둔다. 0.5.7에서 한 번 손으로 했다.
2. parser 주도 layout의 상태 폭발. `cur_indent`, `case_indent`, `list_depth`, `in_type_args`가 줄 잇기와 블록 판정에
   함께 쓰인다. 각 플래그는 결함 하나(case 깊이 체인, 목록 안 한 줄 본문의 `,`)를 막으려고 들어왔다. 이 상태들의 조합이
   서로 모순되지 않는다는 근거는 테스트뿐이다. Haskell layout 알고리즘처럼 규칙을 lexer 쪽 함수 하나(토큰열 → 토큰열)로
   명세할 수 있는지, 아니면 문법이 본질적으로 parser 상태를 요구하는지 따져 볼 만하다.
3. 연산자로 끝나는 줄이 다음 줄을 삼키는 문제. 복구 모드의 동기화 단위는 "문장"인데, 문법은 연산자 뒤의 줄 끝과 빈 줄을
   넘어서까지 식을 잇는다(6.9절의 `return 1 +` 뒤 빈 줄 · `fn` 줄). "빈 줄은 식을 끊는다" 또는 "더 얕은 줄은 피연산자가
   될 수 없다" 같은 제약을 넣으면 복구 품질이 오른다. 하지만 지금 허용되는 프로그램이 깨지는지 측정해야 한다.
4. 위치 표현. 24비트 시작 위치가 조용히 잘리던 문제에는 선택지가 셋 있었다. 소스 크기 상한을 컴파일러에도 두기, 토큰을
   12바이트로 늘리기, 위치를 청크 안 상대값으로 두고 청크를 쪼개기다. 0.5.11은 첫째로 닫았다(6.10절). 시작 비용을
   건드리지 않는 선택이다. 대가는 16 MiB를 넘는 생성 소스 · 데이터 리터럴을 모듈로 나누거나 실행 중에 읽어야 한다는
   것이다.

   남은 것은 열의 단위다. 열 번호는 바이트, 캐럿은 코드포인트(0.5.11)이고, 표시 폭은 고려하지 않는다(6.11절). 진단
   문자열의 소비자가 사람 · LLM · 편집기 셋이라는 점에서 기준을 정해야 한다.
5. 깊이 같은 `.name` 줄의 진단(진단 묶음 S-10에서 이 장에 드는 것, 0.5.13에서도 열림). 같은 깊이의 체인 줄은 parser가 새
   문장으로 받아들이고 sema가 'Cannot resolve `.to_upper` here. ...'를 낸다(6.4절, 실행 확인). 삼항 `c ? a : b`에
   'Expected `else`.'만 나오는 것도 같은 부류다(6.15절). parser는 "같은 깊이의 문장이 dot literal 호출로 시작하고 앞
   문장이 식으로 끝났다"를 보고 체인 규칙을 안내할 수 있다. 오류 문구가 고치는 법을 말한다는 원칙에 비춰 빈 곳이다.
6. 복구 AST의 sema 불변식. 구문 오류가 있으면 sema를 아예 돌리지 않으므로 지금은 문제가 되지 않는다. 장래에 구문 오류가
   있는 문서에서도 타입 기반 completion을 하려면 부분 AST를 sema에 넘겨야 한다. 그때는 템플릿 인스턴스
   캐시(`src/template.zig`의 `Instance.failed`) 같은 전역 상태가 오염되지 않는다는 불변식을 정의해야 한다.
7. 토큰 기반 formatter의 표현력. 줄 재배치가 없어서 긴 호출을 나누는 일은 사람 몫이다. 저장소 `.cy` 1087개 가운데
   761개가 `--check`에 걸렸다. 2026-11-29 기준의 기록이고(`project_fmt.md`), `adade453`의 `.cy`는 1,916개이며 이 수치는
   다시 재지 않았다. 일괄 포맷을 할지는 열려 있다. Wadler식 `group`의 도입 가능성도 열려 있다. 검증 단계가 AST 동등만
   보므로, 줄 배치를 바꿔도 검증은 그대로 쓸 수 있다.
8. 죽은 상태 청소. 앞 판이 든 넷(parser `deps`/`Block.vars`, `BinaryExprOp.cast`의 우선순위 4, `BackendLLVM` 분기,
   `TokenType.mod_k`)은 0.5.11이 모두 지웠다. 남은 것은 `ignoreErrors`와 `compileInner`의 낡은 TODO 주석이다.
   `ignoreErrors`는 tokenizer 자신의 테스트만 켠다(4.2절).
9. parser의 풀어 쓰기와 도구. `|&&x|`를 parser가 색인 반복으로 내리면서(4.7절) "AST는 원본 구문을 그대로 담는다"는
   암묵적 가정이 처음 깨졌다. formatter는 토큰을 쓰므로 무사하고, LSP는 합성 노드의 위치를 원본 토큰에 맞춰 넘어갔다.
   하지만 `cy.parse`로 AST를 보는 도구(문서 생성기, 린터)는 `for_iter_stmt`가 아니라 `for_range_stmt`를 본다(6.14절).
   풀어 쓰기를 더 늘릴 것이면 원본 꼴을 가리키는 표시(노드 플래그)나 sema 쪽 lowering 단계 가운데 하나를 골라야 한다.

## 9. 이해도 확인 Q&A

### Q1. Cyber는 왜 Python처럼 lexer에서 INDENT/DEDENT를 만들지 않는가? 그 선택이 0.5.10에 들어온 체인 잇기를 어떻게 가능하게 했고 무엇을 어렵게 했나?

A: 블록 판정이 parser 상태(`cur_indent`)에 있으므로, "현재 문장보다 깊은 줄"이라는 문맥 의존 조건을 후위 체인 루프
안에서 직접 물을 수 있다(`chainContinuation`). Python식이라면 lexer가 그 줄에 이미 INDENT를 냈으므로, parser가 INDENT를
"체인 잇기"로 재해석하는 특례가 필요하다.

대가는 두 가지다. tree-sitter scanner에는 같은 규칙을 lexer 수준에서 흉내 내는 구현을 따로 두어야 했다(4.9절). 또
`switch` case 깊이처럼 parser가 원래 추적하지 않던 깊이를 새 상태(`case_indent`)로 추가해야 했다. upstream이 이 구조를
고른 이유는 문서에 없어 확인하지 못했다.

### Q2. `parseRightExpr2`를 Pratt parser로 다시 쓴다면 `not`과 `!else`는 어떤 binding power를 받아야 지금과 같은 트리가 나오는가?

A: 현재 `not`은 피연산자를 읽은 뒤 `parseRightExpr2(.and_op, term)`로 `and`(2)보다 강한 연산자만 흡수한다. Pratt로는
`not`의 nud가 오른쪽을 right binding power 2+ε으로 parse하면 같다. 비교(3)는 들어오고 `and`(2)는 못 들어오는 값이다.

`?else` · `!else`는 오른쪽이 "식의 나머지 전부"다. 그러므로 left binding power는 범위(0)보다도 낮게 하고, 오른쪽 parse는
최저 binding power로 하면 된다. 문서의 표가 `?else` · `!else`를 범위보다 아래 줄에 둔 것과 맞다.

`**`를 오른쪽 결합으로 바꾸고 싶다면 그 연산자만 right binding power를 left binding power보다 1 낮춘다. 지금 구현에서는
`parseRightExpr2`(4139)의 두 `>` 비교를 `.pow`일 때 `>=`로 바꾸는 것에 해당한다(구현해 보지 않은 설계).

### Q3. 0.5.7의 비트 연산 순서 변경을 "오류 없이 값이 바뀌는" 변경으로 내보내지 않고 탐지하는 방법은?

A: 파서 두 판(옛 표, 새 표)으로 같은 소스를 parse해 트리가 다른 식을 찾으면 된다. 0.5.7은 tree-sitter 문법 두 판으로
저장소 `.cy` 1242개에 그렇게 했다. 사용자 코드에는 컴파일러가 같은 일을 할 수 있다. 괄호 없이 산술 · 시프트와 비트
연산을 섞은 `binExpr`에 경고를 내는 것이다. 프로젝트는 1.0 전에는 경고 단계를 두지 않는다는 원칙이라 이 길을 고르지
않았다.

대안으로 혼동하기 쉬운 조합에 괄호를 강제하는 문법(오류)도 있다. Pony는 중위 연산자 우선순위를 아예 없앴다. 서로 다른
중위 연산자를 섞으면 괄호가 없을 때 컴파일 오류다(`1 + 2 * 3`이 오류, Pony tutorial "Operators"). JS는 `-2 ** 2`를
SyntaxError로 둔다.

### Q4. 복구 모드의 `resumePos`가 "본문과 같은 깊이이면서 오류 위치 이후"를 고르는 이유는?

A: 실패한 문장이 이미 여러 줄을 읽었을 수 있기 때문이다. 닫히지 않은 `(`가 다음 `fn` 줄에서 오류를 낸 경우가 그렇다.
같은 깊이의 첫 줄로 돌아가면 그 줄들을 다시 읽어 같은 오류를 반복하거나 연쇄 오류를 만든다. 오류 위치 이후로 한정하면
실패한 문장이 삼킨 줄은 건너뛰고, 오류가 난 줄 자체(`fn` 줄)부터 다시 읽는다. 같은 위치에서 다시 실패하면
`last_error_pos`가 보고서를 막는다. 더 깊은 줄은 실패한 문장의 본문으로 본다.

### Q5. 컴파일러 parser, `cyber fmt`, tree-sitter가 `add(1\n    2)`를 각각 어떻게 읽는가?

A: 컴파일러와 `cyber fmt`는 같은 parser로 읽고, tree-sitter만 다르게 읽는다.

- 컴파일러는 줄 끝을 인자 구분자로 보아 `add(1, 2)`로 읽는다(6.5절에서 3).
- `cyber fmt`는 컴파일러 parser로 AST를 얻고 토큰을 다시 내보내므로 두 줄을 그대로 둔다. 다시 parse한 AST가 같으므로
  검증을 통과한다.
- tree-sitter는 괄호 안의 줄 끝을 공백으로 보고 인자 구분을 쉼표로만 받으므로, 이 꼴을 오류 노드로
  읽는다(`project_tree_sitter.md` "컴파일러 파서와 다른 점").

그래서 하이라이트는 깨지고 컴파일은 되는 코드가 존재한다. tree-sitter 쪽 동작은 문서로만 확인했고 tree-sitter CLI로
재현하지 않았다.

### Q6. 왜 `cyber fmt`는 AST를 다시 출력하지 않고 토큰을 다시 내보내는가? 무엇을 보장하고 무엇을 포기하나?

A: AST는 손실이 있고(빈 줄, 일부 문법 변형), 노드 128종의 출력 규칙을 모두 맞게 쓰지 못하면 토큰이 사라진다. 토큰을
위치순으로 다시 내보내면 "토큰을 잃거나 순서를 바꿀 수 없다"가 구조적으로 성립한다. 그러면 남는 위험은 공백 변화가 뜻을
바꾸는 경우뿐이고, 이것은 결과를 다시 parse해 AST를 비교하면 잡힌다.

포기하는 것은 줄 너비에 맞춘 재배치(Oppen · Wadler 계보)와 열 정렬이다. 줄 재배치를 넣으려면 토큰 사이에 "여기서 끊을 수
있다"는 정보를 넣어야 한다. 그런데 Cyber 문법에서 줄을 끊어도 되는 자리는 parser 상태에 달려 있으므로(4.4절), 그 정보
자체를 parser가 내야 한다.

### Q7. 언어 서버가 incremental parsing 없이 매번 전체를 다시 컴파일해도 되는 근거는? 그 근거가 깨지는 조건은?

A: 용도가 스크립트 크기의 파일이고, 검사 1회가 약 5 ms(작성 당시 ReleaseFast)였다. 0.5.10의 lazy body 이후 core · std
본문 비용도 줄었다. 다만 복구 모드는 여전히 전부 검사한다.

근거가 깨지는 조건은 셋이다.

- (a) 파일이 수천 줄을 넘는 용도
- (b) 복구 모드에서 core · std 본문 전체를 검사하는 비용
- (c) 16 MiB 상한 근처의 큰 생성 파일(0.5.11부터 그 위는 오류로 거절된다)

그때는 tree-sitter식 incremental parse가 아니라 core · std의 parse · sema 결과 스냅샷(`project_startup_compile_cost.md`
5번)이 먼저일 것이다. 편집되는 것은 사용자 파일 하나이고 비용의 대부분은 core · std이기 때문이다.

### Q8. symbol 리터럴을 lexer 토큰(`@usd`)에서 이름 해석(`symbol.usd`)으로 옮긴 결정의 트레이드오프는?

A: 얻은 것부터 보면, 문법에서 특수 토큰 하나가 빠지고 `error.Name`과 같은 꼴이 되며, `@`를 hook 이름 전용으로 돌릴 수
있었다. formatter · tree-sitter · LSP에는 새 문법이 없다.

잃은 것도 있다. 리터럴인지가 sema의 이름 해석에 달려 있어서, `symbol`이라는 지역 변수가 그 꼴을 가린다. parser만 쓰는
도구(`cy.parse`, tree-sitter 하이라이트)는 `symbol.usd`를 필드 접근과 구분하지 못한다. 옛 표기를 고치는 법은 sema 오류
문구로 남겼다.

## 10. 참고

논문 · 문서. Norvell · Ritchie · Lippert · Go 명세 · Haskell 2010 Report 10.3절 · Pony tutorial은 2026-12-06에 원문을
열어 확인했다. Kladov · Brunsfeld 항목은 같은 날 웹 검색으로 서지를 확인했다. 나머지는 널리 인용되는 표준 서지이고 권 ·
호까지만 적었다.

- P. J. Landin, "The Next 700 Programming Languages", Communications of the ACM 9(3), 1966.
- V. R. Pratt, "Top Down Operator Precedence", POPL 1973.
- K. Clarke, "The top-down parsing of expressions", Research Report 383, Dept. of Computer Science, Queen Mary College,
  1985 또는 1986(Norvell의 본문은 1985, 보관 PDF 파일 이름은 1986. 원문은 보지 못함).
- M. Richards, C. Whitby-Strevens, BCPL: the language and its compiler, Cambridge University Press, 1979(Norvell의
  인용으로만 확인).
- T. Norvell, "Parsing Expressions by Recursive Descent", 1999, https://www.engr.mun.ca/~theo/Misc/exp_parsing.htm ;
  "From Precedence Climbing to Pratt Parsing", 2016, https://www.engr.mun.ca/~theo/Misc/pratt_parsing.htm
- D. M. Ritchie, "The Development of the C Language", HOPL-II, 1993(1996년 ACM Press 논문집 수록),
  https://9p.io/cm/cs/who/dmr/chist.html
- A. V. Aho, R. Sethi, J. D. Ullman, Compilers: Principles, Techniques, and Tools(Dragon Book), 오류 복구 절.
- T. A. Wagner, S. L. Graham, "Efficient and Flexible Incremental Parsing", ACM TOPLAS 20(5), 1998.
- E. Lippert, "Persistence, façades and Roslyn's red-green trees", 2012-06-08,
  https://ericlippert.com/2012/06/08/red-green-trees/
- A. Kladov, "Resilient LL Parsing Tutorial", 2023-05-21,
  https://matklad.github.io/2023/05/21/resilient-ll-parsing-tutorial.html
- M. Brunsfeld, "Tree-sitter - a new parsing system for programming tools", Strange Loop 2018,
  https://thestrangeloop.com/2018/tree-sitter---a-new-parsing-system-for-programming-tools.html
- D. C. Oppen, "Prettyprinting", ACM TOPLAS 2(4), 1980.
- J. Hughes, "The Design of a Pretty-printing Library", Advanced Functional Programming, LNCS 925, 1995.
- P. Wadler, "A prettier printer", in J. Gibbons, O. de Moor (eds.), The Fun of Programming, 2003.
- Pony tutorial, "Operators"(Precedence), https://tutorial.ponylang.io/expressions/ops.html
- Python Language Reference, "Lexical analysis"(Indentation). Haskell 2010 Language Report 10.3절 "Layout". The Go
  Programming Language Specification, "Semicolons". ECMAScript Language Specification, "Automatic Semicolon Insertion".
  Language Server Protocol Specification 3.17(`positionEncoding`).

저장소

- 결정: `docs/decisions/project_chain_continuation.md`, `project_compiler_limits.md`(O-17 · N-21),
  `project_const_span.md`, `project_mid_ir.md`, `project_fmt.md`, `project_fmt_brace_style.md`,
  `project_tree_sitter.md`, `project_compile_error_report.md`, `project_startup_compile_cost.md`,
  `project_optional_chaining.md`, `project_multi_assign.md`, `project_direction.md`.
- 설계: `docs/specs/2026-11-12-lsp-design.md`(1 ~ 4절 설계, 13절 parser 복구, 15절 범위 포맷).
- 릴리스: `docs/releases/0.4.6.md`, `0.4.7.md`, `0.4.8.md`, `0.4.10.md`, `0.4.11.md`, `0.4.12.md`, `0.4.15.md`,
  `0.5.3.md`, `0.5.5.md`, `0.5.7.md`, `0.5.10.md`, `0.5.11.md`("16 MiB를 넘는 소스", "긴 소스 줄의 오류 표시", "깊이
  중첩된 식 · 문장"), `0.5.13.md`("제어 흐름"의 `|&&x|`).
- 매뉴얼: `docs/docs.md` "Statements."(줄 잇기), "Keywords.", "Operators.", "Symbols.", 임베딩의 오류 복구 절.
- 발견 표: [10-findings-register.md](10-findings-register.md)의 F-33, F-61, F-78, F-117, F-123, F-154, F-255, O-6(열림),
  O-17 · O-18(0.5.11에서 닫힘), S-10, N-21, N-27, N-123, N-128.
- 다음 장: 심볼 예약과 해석은 [02-symbols-and-types.md](02-symbols-and-types.md), `sema_program`과 lazy body는
  [03-sema-and-ir.md](03-sema-and-ir.md), `codegen.genAll` · MIR과 인라인은 [04-bytecode-gen.md](04-bytecode-gen.md),
  `execBytecode`는 [05-vm-runtime.md](05-vm-runtime.md), 임베딩 API와 `cy` 모듈은
  [08-embedding-builtins-tests.md](08-embedding-builtins-tests.md).
