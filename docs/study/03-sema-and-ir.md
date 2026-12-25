---
aliases: [Sema와 IR, 의미 분석, 컴파일 타임 평가, overload resolution, lazy function bodies]
tags:
  - study
  - cyber
  - compiler
  - sema
  - ir
  - cte
  - type-inference
  - overload-resolution
---

# 03. 의미 분석(sema), 컴파일 타임 평가(cte), IR

> 기준: Cyber 0.5.13, 커밋 `adade453`("Release 0.5.13", 2026-12-22). 줄 번호는 모두 이 커밋 기준이다. 앞 판은
> 0.5.10(`c2e4dbd0`) 기준이었고, 그때와 달라진 판정은 본문에 "0.5.10에서는"으로 밝혔다.
> 대상 소스: `src/sema.zig`와 주제별 `src/sema_*.zig` 17개, 합쳐 18개 파일(32,401줄), `src/cte.zig`(3,780줄),
> `src/ct_inline.zig`(477줄), `src/ir.zig`(960줄), `src/compiler.zig`(지휘 부분), `src/global_init.zig`,
> `src/chunk.zig`(컨텍스트 필드).
> 선행: [01 파이프라인과 프런트엔드](01-pipeline-front-end.md), [02 심볼과 타입](02-symbols-and-types.md). 후행: [04
> 바이트코드 생성](04-bytecode-gen.md), [06 ownership · borrow](06-memory-ownership.md).
> 실험 환경: CLI는 `adade453`을 따로 풀어 ReleaseSafe로 빌드했다. macOS aarch64용(`Cyber 0.5.13-DEV build-0-local`)과
> Linux aarch64용(musl, 정적, alpine 컨테이너) 둘이다. IR 로그(`-v`)는 같은 소스를
> `-Dtrace=true -Doptimize=ReleaseSafe`로 빌드한 macOS CLI로 얻었고, 이하 trace CLI라 부른다. 0.5.10과 비교할 때는
> `c2e4dbd0`의 ReleaseSafe CLI를 같이 돌렸다. 예제 파일은 저장소 밖(작업용 scratchpad의 `ex/03/`)에 두었다. 본문의 코드
> 블록은 첫 줄 주석(`-- 이름.cy`)까지 그대로 파일이고, 오류 위치의 줄 번호도 이 파일을 기준으로 한다. 출력의 절대 경로는
> 파일 이름만 남겼다. 시간은 Apple M1 Max에서 `hyperfine -N`으로 쟀다. 같은 기계에서 다른 작업 여럿이 돌고 있어 평균의
> 편차가 크므로 최솟값을 함께 적는다.
> "예제로 보기"의 예제는 배포된 0.5.13 Linux x86_64(glibc) 바이너리로 실행했고, 마지막 줄의 `exit=`는 종료 코드다.
> 표기: "실행 확인"은 0.5.13 바이너리로 돌려 본 것이다. 따로 적지 않으면 macOS와 Linux 둘 다에서 돌렸다. "코드 판독"은
> 소스만 읽고 판단한 것이다. "기록 인용"은 릴리스 노트나 결정 문서를 옮기고 다시 돌리지 않은 것이다.

## 1. 한줄 요약

sema는 AST를 한 번 앞에서 뒤로 훑으면서 이름 해석, 타입 검사, 암시적 변환, overload resolution, 템플릿 인스턴스화, 평가
순서 고정, ownership 연산(복사 · move · 소멸) 삽입, borrow checking을 한꺼번에 한다. 그 결과로 의미가 모두 결정된 트리형
IR을 내놓는다. 이 단일 전진 통과(single forward pass)는 역방향 dataflow를 포기한 대가로 단순함과 시작 속도를 얻었다.
overload와 lambda 추론은 통과 안에서 국소적으로 "해 보고 되돌리는"(speculate-and-undo) 재분석으로 푼다.

컴파일 타임 평가기 cte는 바이트코드 VM과 별개인 AST 인터프리터이고, 0.5.11부터 단계 예산이 있다. 0.5.10부터 core와 표준
모듈의 함수 본문은 IR이 처음 가리킬 때만 검사하고 생성한다(lazy function bodies).

0.5.12부터 이 트리형 IR은 바이트코드로 바로 가지 않고 중간 IR(MIR)로 한 번 더 낮춰진다. 0.5.13에서는 트리에서 바로
바이트코드를 내던 경로(`bc_gen.zig`)가 지워졌다. 그래도 타입 검사, ownership, borrow checking은 여전히 sema의 한 번
통과가 전부 한다.

## 2. 이 장이 다루는 설계 문제

정적 타입 언어의 중간 단계는 다섯 가지 질문에 답해야 한다. 각 질문에 주류 언어들이 고른 메커니즘을 먼저 놓고, Cyber의
답은 3 · 4절에서 본다.

1. 통과 구조. 타입 검사, ownership 연산 삽입, IR 생성을 몇 번의 통과로 나누는가. Rust는 AST(macro 확장과 이름 해석) →
   HIR(타입 검사) → THIR → MIR(CFG)로 낮추고 borrow check를 MIR 위의 dataflow로 한다. Swift는 SIL을 만든 뒤
   OSSA(ownership SSA) 위에서 ownership을 검증한다. Go는 타입 검사(`types2`) 뒤 트리형 IR 위의 middle end에서 escape
   analysis를 하고 그다음에 SSA로 낮춘다(`cmd/compile/README.md`). 통과를 나누면 역방향 분석(liveness)과 fixpoint 계산을
   쓸 수 있다. 하나로 묶으면 그 둘을 잃는 대신 중간 표현을 하나 덜 만든다.
2. 타입 정보의 방향. 식의 타입을 아래에서 위로만 합성하는가, 위에서 기대 타입을 내려보내는가, 제약을 모아 한꺼번에
   푸는가(unification). OCaml과 Haskell은 Hindley–Milner의 전역 unification을 쓰고, Swift는 식 단위 constraint solver를
   쓴다. Scala, TypeScript, Kotlin, C#은 local type inference와 bidirectional checking 계열이다.
3. overload resolution. 같은 이름의 후보 가운데 무엇을 고르는가, 둘이 맞으면 오류인가 순서인가. C++은 implicit
   conversion sequence의 순위표를 쓴다. Julia는 가장 구체적인 메서드를 고르고, 하나로 정해지지 않으면 ambiguity 오류를
   낸다. Rust는 ad-hoc overloading 자체를 두지 않고 trait로 대신한다.
4. 컴파일 타임 평가. 컴파일러 안에서 사용자 코드를 실행할 때 런타임과 의미가 어긋나지 않게 하려면 어떻게 하는가, 끝나지
   않는 평가는 어떻게 막는가.
5. 시작 비용. 표준 라이브러리를 매 실행마다 소스에서 컴파일하는 스크립트 언어에서, 쓰지 않는 코드의 컴파일 비용을 어떻게
   없애는가. 답은 저마다 다르다. JS 엔진은 lazy parsing을 하고, Zig는 참조된 선언만 분석하고, rustc는 query system을
   쓴다.

Cyber의 용도(스크립트 CLI, LLM 에이전트가 쓰는 실행 언어, `docs/decisions/project_direction.md` "용도")는 4와 5에 무게를
싣는다. 짧은 스크립트를 자주 돌리므로 컴파일 시간이 실행 시간과 같은 급의 지표다.

## 3. 이론적 배경과 계보

### 3.1 통과 구조: 단일 통과 컴파일러와 IR 위의 ownership 검사

단일 통과 컴파일은 Wirth의 Pascal · Oberon 컴파일러의 전통이다. 원래 목적은 기억 장치가 작은 기계에서 소스를 한 번 읽고
바로 코드를 내는 것이었다. 그 대가는 선언이 사용보다 앞서야 한다는 언어 규칙(`forward` 선언)이었다.

Rust는 반대쪽 끝에 있다. MIR(mid-level IR, Rust RFC 1211, 2015)은 타입 검사가 끝난 프로그램을 CFG 형태로 낮춘 IR이고,
borrow checker와 NLL(non-lexical lifetimes, Rust RFC 2094, 2017)이 그 위에서 돈다. NLL은 lifetime을 렉시컬 블록이 아니라
MIR CFG 위의 liveness로 계산하는 방식이다. Swift의 SIL과 OSSA도 같은 쪽이다.

Cyber는 단일 통과 쪽이다. 단, Wirth식 "소스를 한 번 읽기"가 아니다. 01 · 02장이 본 대로 선언은 먼저 모두 예약하고
해석하므로(`reserveChunkSyms`, `resolveChunkSyms`) 이름의 전방 참조는 자유롭다. 단일 통과는 함수 본문 단위의 이야기다.
sema가 본문을 앞에서 뒤로 한 번 읽으며 트리형 IR을 만들고, 그 IR에 copy · move · destruct가 이미 박혀 있다. 검사를 위해
IR 위에서 다시 도는 분석은 없다.

0.5.12에 들어온 MIR(`src/mir.zig`, 기본 블록의 CFG)은 이름이 Rust의 것과 같지만 하는 일이 다르다. Rust의 MIR은 borrow
check가 도는 자리다. Cyber의 MIR은 sema가 검사를 끝낸 트리 IR을 받아, 지역 변수의 lifetime에 따라 레지스터를 배정하고
복사를 합치는 코드 생성용 표현이다(04장). MIR 위의 데이터 흐름으로 move와 drop을 정리하는 일은 계획의 3단계로 남아 있고
구현되지 않았다(`docs/specs/2026-12-14-mid-ir-plan.md` 4절, `docs/decisions/project_mid_ir.md`).

단일 통과 결정은 두 문서에 적혀 있다. `docs/decisions/project_last_use.md`의 결정 A는 "IR 위 역방향 활성 분석: 따로
만들지 않는다"이다. `docs/decisions/project_borrow_model.md` "비어휘적 수명"은 "빌림 검사는 IR을 만들며 함께 돌아 IR
분석의 결과를 쓸 수 없다"고 적는다. 곧 Cyber의 borrow checker는 독립 pass가 아니라 sema 안의 검사이고, 그 귀결이 06장의
문장 단위 non-lexical borrow 종료다. 이름은 NLL에서 왔지만 메커니즘은 다르다. Rust의 NLL은 MIR CFG의 liveness로 region을
줄인다. Cyber는 sema 단계에서 같은 블록의 문장들을 보고, 소스 텍스트에 이름이 마지막으로 나오는
문장(`sema_stmt.lastNamingStmt`, `src/sema_stmt.zig:169`)에서 borrow를 끊는다.

### 3.2 타입 정보의 방향: Hindley–Milner를 하지 않는 이유와 local type inference

Hindley–Milner는 Hindley(1969, combinatory logic의 principal type-scheme)와 Milner(1978, "A Theory of Type Polymorphism
in Programming", ML의 algorithm W)가 각각 보인 결과다. Milner의 논문이 이미 let-polymorphism과 algorithm W, 그
soundness를 담았다. W의 completeness, 곧 W가 principal type-scheme을 낸다는 것은 Damas와 Milner(POPL 1982)가 증명했다.
핵심 연산은 unification이다. 두 항을 같게 만드는 가장 일반적인 치환을 찾는 알고리즘으로(Robinson 1965), 주석 없이
프로그램 전체의 principal type을 얻는다.

이 틀은 subtyping, ad-hoc overloading, 암시적 변환과 그대로는 섞이지 않는다. 셋 중 하나를 규칙만 보태 넣으면 principal
type이 사라진다. principality를 지키며 넣은 사례에는 각각 별도의 장치가 필요했다. overloading의 장치는 Haskell의 type
class다(Wadler & Blott, POPL 1989; 제약을 타입에 싣는 qualified type). subtyping의 장치는 MLsub의 algebraic
subtyping이다(Dolan & Mycroft, POPL 2017). 또 HM의 결정 가능성은 prenex(rank-1) polymorphism에 묶여 있다. System F
전체의 타입 추론은 결정 불가능하다(Wells 1994).

Pierce와 Turner의 local type inference(POPL 1998; TOPLAS 22(1), 2000)는 그 대안이다. 대상은 subtyping과 impredicative
polymorphism이 함께 있는 언어(System F<: 계열)이고, 완전한 추론을 포기한 partial type inference다. "local"은 빠진 주석을
구문 트리의 인접 노드에서 온 정보만으로 복원하고 unification 변수 같은 장거리 제약을 쓰지 않는다는 뜻이다. 방법은
둘이다.

- (1) local type argument synthesis: polymorphic 함수 적용 하나에서 모든 인자의 타입이 내는 subtype 제약을 모아 국소
  constraint solver로 타입 인자를 정한다.
- (2) 기대 타입을 바깥 적용 노드에서 아래로 흘려 lambda의 매개변수 주석을 채운다.

두 번째가 bidirectional type checking이다. 판단을 synthesize(식에서 타입을 뽑음)와 check(주어진 타입에 맞는지 봄) 두
모드로 나눈다. Dunfield와 Krishnaswami의 서베이("Bidirectional Typing", ACM Computing Surveys 54(5), 2021)가 이 계보를
정리했다. 서베이가 세운 기준은 두 가지다. 하나는 서베이가 Pfenning recipe라 부르는 설계 지침으로, 도입 형태(lambda, 빈
리터럴)의 주 판단은 check로, 제거 형태(호출, 변수)의 주 판단은 synthesize로 둔다. 다른 하나는 규칙의 mode-correctness다.

Pierce–Turner의 두 방법은 한 적용에서 서로를 돕지 못한다. 타입 인자와 lambda 매개변수 주석이 함께 빠진
`map(xs, fun x -> ...)` 꼴이 그들이 남긴 어려운 경우다. 이 자리는 Scala의 colored local type inference(Odersky · Zenger
· Zenger, POPL 2001)와 C#의 단계적 추론이 메웠다. C#은 lambda의 입력 타입이 고정된 뒤에 그 결과 타입에서 추론한다.
Scala, C#, Kotlin, TypeScript의 contextual typing이 실무 계열이다.

Cyber는 HM을 하지 않는다. 함수 시그니처는 항상 적어야 하고(반환 타입 추론은 lambda에만 있다), 지역 변수는 초기값의 합성
타입을 그대로 받는다. 이유는 코드로 드러난다. Cyber에는 암시적 변환 표(`sema_lit.semaFitTarget`,
`src/sema_lit.zig:321`)가 있고, 선언 순서와 정확 일치에 기대는 overload가 있고, 정수 리터럴의 폭 추론이 있다. 이 셋은
모두 "기대 타입을 알고 나서 한 번에 결정"하는 구조를 요구한다. unification 변수를 들고 다니다 나중에 푸는 구조와는 맞지
않는다. 템플릿 인자 추론도 unification이 아니라 단방향 패턴 매칭이다(4.5절).

Cyber가 bidirectional인지는 4.3절에서 코드로 판정한다. 결론을 미리 말하면, 구조는 bidirectional 계열이다. 기대 타입을
내려보내는 통로(`sema.Cstr.target_t`)가 있고, 그것 없이는 타입이 정해지지 않는 형태(`none`, `.name`, `{...}`, 추론
lambda)가 있기 때문이다. 그러나 모드가 명시적이지 않고, 대부분의 형태는 "합성한 뒤 기대 타입과 비교 · 변환"하는
방식이다.

Cyber의 방식은 넓은 뜻의 local type inference에 속한다. 인접 노드의 정보만 쓰고 unification 변수를 들고 다니지 않는다.
그러나 Dunfield–Krishnaswami가 말하는 mode-correct한 규칙 체계라고 부르기는 어렵다. Pierce–Turner의 알고리즘 그대로도
아니다. 그들의 type argument synthesis는 한 적용의 모든 인자에서 제약을 모아 푸는데, Cyber는 인자를 왼쪽부터 보며 처음
만난 자리에서 묶고 다시 풀지 않는다(4.5절). 그 덕에 Pierce–Turner가 어려운 경우로 남긴 `map(xs, |x| ...)`가 된다. 그
대신 인자 순서가 의미를 갖는다.

### 3.3 overload resolution

C++의 overload resolution(ISO C++ [over.match], 순위는 [over.ics.rank])은 후보마다 인자별 implicit conversion sequence를
매긴다. 순위는 정확 일치 > 승격 > 변환 > 사용자 정의 변환이다. 그리고 모든 인자에서 다른 후보보다 나쁘지 않고 한 인자
이상에서 더 나은 후보를 고른다. 그런 후보가 없으면 ambiguity 오류다. 변환 순위가 동률이면 비템플릿 함수가 템플릿
특수화를 이기고, 템플릿끼리는 partial ordering([temp.func.order])으로 더 특수화된 쪽이 이긴다([over.match.best]).

Swift는 식 전체를 하나의 constraint system으로 풀어 overload와 리터럴 타입과 클로저 타입을 동시에 정한다. 표현력은
크지만 overload가 많은 연산자 식에서는 탐색이 지수로 커진다. 컴파일러가 시간 안에 풀지 못했다는 진단을 내고 식을
나누라고 하는 일이 알려져 있다.

Julia(Bezanson · Edelman · Karpinski · Shah, "Julia: A Fresh Approach to Numerical Computing", SIAM Review 59(1),
2017)는 런타임 multiple dispatch에서 가장 구체적인 메서드를 고른다. 가장 구체적인 것이 하나로 정해지지 않으면 호출할 때
ambiguity 오류를 낸다. Rust는 ad-hoc overloading이 없고, 메서드 호출은 receiver 타입을 autoderef하며 trait 구현을 찾는
method probing이다.

Cyber는 C++의 순위표 대신 두 단계(정확 일치 → 선언 순서의 변환 일치)를 둔다. 0.4.21에는 Julia
검토(`docs/study/11-design-principles-review.md` 3.4 C)를 근거로 "둘이 맞고 어느 쪽도 더 구체적이지 않으면 컴파일
오류"를 넣었다(`docs/decisions/project_overload_exact_match.md`). "더 구체적"의 정의는 `T`가 `?T` · `!T`보다 좁다는 것
하나뿐이다. 규칙이 C++보다 훨씬 작다.

### 3.4 평가 순서

C와 C++은 피연산자와 인자의 평가 순서를 정하지 않는다(unspecified). C++17(P0145R3)이 멤버 접근, subscript, shift,
대입(오른쪽 먼저), 호출에서 callee가 인자보다 먼저라는 순서를 정했지만, 함수 인자끼리의 순서와 `a + b`의 두 피연산자
순서는 지금도 unspecified다. Java, C#, JavaScript, Rust는 왼쪽에서 오른쪽을 보장한다. Cyber는 0.4.8에서 left-to-right를
보장했다(`docs/decisions/project_eval_order.md`, F-98). 트리형 IR에서 이 보장이 공짜가 아닌 이유는 4.7절에서 본다.

### 3.5 컴파일 타임 평가

partial evaluation(Futamura, "Partial Evaluation of Computation Process", 1971; Jones · Gomard · Sestoft, Partial
Evaluation and Automatic Program Generation, 1993)은 프로그램의 정적 입력을 미리 넣어 특수화하는 일반 이론이다.
multi-stage programming(Taha & Sheard, PEPM 1997)은 단계를 문법으로 표시한다. 실용 언어는 "일반 코드를 컴파일러 안에서
실행"하는 좁은 형태를 골랐다. C++11 `constexpr`(Dos Reis · Stroustrup · Maurer, WG21 N2235, 2007), D의 CTFE(compile-time
function execution), Zig의 `comptime`이 그렇다.

구현 방식은 두 가지다.

- (a) 별도 인터프리터: clang의 constant evaluator(`ExprConstant.cpp`)와 D의 CTFE 인터프리터는 AST를 직접 해석한다.
  언어를 두 번 구현하는 비용을 치른다.
- (b) 같은 IR의 재사용: Zig의 Sema는 ZIR을 해석하며 comptime 값과 런타임 코드를 한 엔진에서 다루고, rustc의 const eval은
  MIR을 Miri 계열 인터프리터(`rustc_const_eval`)로 실행한다. 런타임 의미와의 일치를 구조적으로 얻는다.

두 방식 모두 끝나지 않는 평가를 막는 예산을 둔다.

- Zig는 backward branch 수를 센다(기본 1000, `@setEvalBranchQuota`로 올림).
- clang은 평가 단계 수를 센다(`-fconstexpr-steps`, 기본 1,048,576).
- GCC는 루프 반복과 연산 수를 센다(`-fconstexpr-loop-limit` 기본 262,144, `-fconstexpr-ops-limit` 기본 33,554,432).
- rustc는 하드 한도 대신 deny-by-default lint `long_running_const_eval`로 오래 도는 평가를 오류로 보고한다.

Cyber의 `cte`는 (a)다(`src/cte.zig`). 그 대가로 생긴 결함은 4.8절이 보여 준다. 컴파일 타임에 복합 대입을 버리던
것(F-20), 정수 비트를 float로 읽던 것(F-197), 매뉴얼의 메타프로그래밍 예제를 돌려 찾은 것(F-267 ~ F-272)이다. 예산은
0.5.10까지 없었다(10장 O-20). 0.5.11이 Zig · clang과 같은 생각으로 "컴파일 하나에 반복과 호출 1,000,000번"을 넣었다.

### 3.6 게으른 분석(lazy analysis)

"참조된 것만 분석한다"는 생각은 여러 층에 있다.

- Zig는 참조되지 않은 선언을 의미 분석하지 않는다. 그래서 쓰지 않는 함수에 타입 오류가 있어도 컴파일되고, 이것은 언어
  의미의 일부다.
- C++은 클래스 템플릿의 멤버 함수를 쓰일 때만 암시적으로 인스턴스화한다.
- rustc는 query system으로 필요한 결과만 계산하고 캐시한다. query system은 demand-driven 계산과 메모이제이션이다.
  rust-analyzer가 쓰는 Salsa는 이 설계를 라이브러리로 일반화한 것이고, rustc 자체는 Salsa를 쓰지 않는다.
- V8은 함수 본문을 preparser로 훑기만 하고 처음 호출될 때 전부 parse · 컴파일한다(V8 blog, "Blazingly fast parsing, part
  2: lazy parsing", Verwaest & Hölttä, 2019).
- Julia는 메서드를 처음 호출되는 구체 인자 타입으로 그때 컴파일한다(lazy specialization).

Cyber 0.5.10의 lazy function bodies는 이 가운데 가장 좁다. 대상은 core와 표준 모듈, 그리고 호스트가
`cl_mod_lazy_bodies`로 표시한 모듈뿐이다. 판정은 "IR이 함수를 처음 가리켰는가" 하나다. 사용자 코드의 의미는 바뀌지
않는다(4.10절, 6.10절).

### 3.7 이 장에 씌우지 말 것

- "Cyber는 bidirectional type checker다": 모드 enum도 모드별 규칙도 없다(4.3절). "기대 타입 힌트를 내려보내는, 넓은 뜻의
  local type inference"가 정확하다. 왼쪽부터 탐욕적으로 묶으므로 Pierce–Turner의 constraint 기반 type argument
  synthesis와도 다르다.
- "lazy bodies는 query-based compilation이다": 질의 그래프도 메모이제이션 무효화도 없다. `FuncInfo.reached` 플래그를
  두고 worklist(`Compiler.reached_funcs`)를 고정점까지 도는 구조다.
- "템플릿 인자는 unification으로 추론한다": 인자 타입은 언제나 ground type이다. 그래서 양쪽에 변수가 있는 unification이
  아니라 한쪽에만 변수가 있는 matching이다. 그것도 `%T`가 선언된 자리에서 한 번 묶고 다시 묶지 않는다(4.5절).
- "cte는 Zig comptime과 같다": Zig는 한 엔진이고 Cyber는 두 엔진이다. 평가 예산은 0.5.11부터 둘 다 있다. 그러나 Zig의
  quota는 평가 자리마다 세고 `@setEvalBranchQuota`로 올릴 수 있는 반면, Cyber의 것은 컴파일 하나 전체에 하나이고 올리는
  수단이 없다(4.8절).
- "MIR이 생겼으니 borrow check가 MIR 위에서 돈다": 아니다. MIR은 코드 생성용이고 검사는 sema에 있다(3.1절).

## 4. Cyber의 메커니즘

### 4.1 파일 구성과 진입점

0.4.17에서 15,418줄짜리 `sema.zig`를 주제별 파일로 나눴다(`docs/decisions/project_sema_split.md`). 로직은 옮기기만 했고,
다른 파일의 선언은 재수출 별칭 없이 `sema_x.name`으로 부른다. 그 뒤 `sema_err.zig`(error set)와 `sema_alias.zig`(`^T` 뒤
별칭의 exclusivity, 0.5.8)가 더해졌다.

0.5.10 뒤로 파일 수는 그대로 18개이고 합계가 25,584줄에서 32,401줄로 늘었다. 늘어난 6,817줄 가운데 2,712줄이
`sema_alias.zig`에서 나왔다(288 → 3,000줄). 런타임 exclusivity 표시의 범위를 넓힌 결과다. 640줄은 `sema_borrow.zig`에서
나왔다. borrow 검사의 빈 곳을 메운 "빌림 마감" 작업(N-1 ~ N-139의 대부분)이 이 두 파일과 `sema_func.zig` ·
`sema_assign.zig` · `sema_move.zig`에 쌓였다. 지금 줄 수는 다음과 같다(`wc -l`, `adade453`).

| 파일 | 줄 | 내용 |
|---|---|---|
| `sema_expr.zig` | 4,586 | `semaExpr` 계열, `semaExprNoCheck`, 이항 · 단항 · 비교, 산술 체인의 반복 분석, lambda와 결과 타입 추론 |
| `sema_func.zig` | 3,436 | 호출 매칭, overload resolution(모호성 검사, 고른 후보의 기억), 템플릿 인자 추론 |
| `sema_alias.zig` | 3,000 | `^T`나 전역 변수 뒤 별칭의 런타임 exclusivity 표시: 호출 사이, 지역 변수에 담은 borrow, 루프 캡처(06장) |
| `sema_stmt.zig` | 2,941 | 문장, `return` · `break`, non-lexical borrow 종료, `try` · `scope`, 복구 모드의 문장 건너뛰기 |
| `sema_borrow.zig` | 2,141 | borrow 계수, exclusive/shared 검사(06장) |
| `sema_type.zig` | 2,122 | 타입 식 해석, `type X const:`, 값 자리에 못 쓰는 타입의 거부(`requireValueType`) |
| `sema_local.zig` | 1,787 | 지역 변수, 블록 · proc push/pop, 함수 본문, `lookupIdent`, lambda 문맥 id |
| `sema.zig` | 1,778 | `Local` · `Block` · `Proc` · `ExprResult` · `Cstr` · `StackMark` · `FuncSig`, `Sema` 상태, `sema_program`, 중첩 한도(`enterNest`) |
| `sema_resolve.zig` | 1,776 | 선언 · 템플릿 해소, `ResolveContext`, cte 호출 깊이와 단계 · 인스턴스 한도 |
| `sema_call.zig` | 1,609 | `semaCallExpr`, cancel pad, `spawn`, callee 붙잡기(`holdCallee`) |
| `sema_assign.zig` | 1,341 | 대입(`StorePlace`: 키 → 우변 → 자리), 복합 대입의 자리 고정 |
| `sema_move.zig` | 1,288 | 평가 순서(`seqPush` · `seqFlush` · `seqSettle`), `semaOwn` · `semaManage` · move, 전역 변수 꺼내기(`takeGlobal`) |
| `sema_init.zig` | 1,088 | 초기화 리터럴 |
| `sema_switch.zig` | 889 | `switch` |
| `sema_lit.zig` | 881 | 리터럴, `semaFitTarget`(암시적 변환) |
| `sema_access.zig` | 772 | 인덱스 · 필드 · 풀기 |
| `sema_hint.zig` | 545 | 오류 문구의 제안(가까운 이름, 다른 언어의 이름 `startsWith` → `starts_with`, 호출 인자 힌트, 클로저가 함수 타입에 맞지 않을 때의 `funcValueHint`) |
| `sema_err.zig` | 421 | error set 합 · 전파 |

`sema_hint.zig`는 기대 타입(hint)을 전달하는 곳이 아니라 오류 메시지의 제안을 만드는 곳이다. 기대 타입의 통로는
`sema.Cstr`와 `sema_expr.semaExprHint` 계열이다(4.3절).

컴파일 지휘는 `Compiler.compileInner`(`src/compiler.zig:985`)가 맡는다. sema와 관련된 순서만 추리면 다음과 같다.

```
compileInner                                                    compiler.zig:985
  청크 로드, reserve/resolve (01 · 02장)
  reserve_hidden_func @program_init / @program_deinit 와 emit    :1134
  program_ir = sema.sema_program(mainChunk, main_func)           :1159  (recover 모드는 :1151)
      "Generate main first to expand any templates."
  for newChunks: performChunkSema(chunk)                         :1165 → :1332
      @init / @deinit 본문, semaChunkFuncs(c)                    :1403
         c.funcs를 인덱스로 돈다(lambda · 인스턴스가 뒤에 붙는다)
         needsBody(func)가 거짓이면 건너뜀                         :1465  (lazy bodies)
  reports가 있으면 CompileError                                   :1178
  resolveImplFuncs(type) : trait 구현 확인, vtable 대상은 reached   :1186 → :2669
  semaReachedFuncs(main, ...) : 닿은 본문을 고정점까지              :1193 → :1485
  global_init.check(self) : 전역 초기화식의 도달 검사(F-88)         :1196
  codegen.genAll(self)                                           :1202
```

마지막 줄이 0.5.10과 다르다. `bc_gen.genAll`이 있던 자리에 78줄짜리 드라이버 `codegen.zig`가 들어섰다. 이 드라이버는
청크의 `ir.func_blocks`를 돌며 함수 블록마다 `mir_bc.genFuncBlock`을 부른다(`src/codegen.zig:41`). 그 안에서
`mir_lower`가 트리 IR을 MIR로 낮추고 `mir_bc`가 `bc_emit`으로 바이트코드를 쓴다(04장). sema 쪽 순서는 그대로다.

### 4.2 단일 전진 통과: 무엇을 한 번에 하는가, 그리고 국소적 투기

`sema_stmt.semaStmt`(`src/sema_stmt.zig:253`, 본체는 `semaStmt2` `:383`)와
`sema_expr.semaExprNoCheck`(`src/sema_expr.zig:1001`)는 각각 문장과 식의 거대한 `switch`다. 노드 하나를 처리하는 동안
다음이 함께 일어난다.

- 이름 해석과 타입 검사, 암시적 변환 삽입(`semaFitTarget`).
- 호출 대상 결정(overload, 템플릿 인스턴스화, `genFunc` `src/sema_func.zig:346`).
- 평가 순서 고정(숨은 지역 변수 `_seq`, 4.7절).
- ownership: 복사(`sema_copy`), move 상태(`Local.type == .dead`), 소멸 문장 삽입(`popBlock`), borrow 계수와 exclusivity
  검사.
- IR 노드 생성(`c.ir.newExpr` · `c.ir.pushStmt`).

통과가 하나라는 사실에서 세 가지가 따라 나온다.

첫째, 역방향 정보가 없다. 어떤 지점에서 "이 값이 뒤에서 다시 쓰이는가"를 sema는 모른다. 그래서 06장의 세 메커니즘은 모두
앞에서부터 상태를 따라간다.

- `NoCopy` 값의 암시적 move는 "move했다고 표시하고 뒤에서 쓰면 오류"로 한다. 마지막 사용을 미리 알 필요가 없다.
- 분기 안에서 move한 변수는 합류점에서 죽은 것으로 둔다. 런타임 drop flag는 없다.
- borrow의 끝은 소스 텍스트 스캔(`lastNamingStmt`)이라는 "미리 보기"로 근사한다.

6.11절의 `forward_move.cy`가 그 모습이다.

둘째, 결정은 처음 만난 자리에서 내려야 한다. 정수 리터럴의 폭, `none`의 Option 타입, 템플릿 인자, lambda 매개변수 타입이
모두 그 시점의 기대 타입이나 앞서 확정된 인자로 정해진다. 뒤에서 알게 된 정보로 앞의 결정을 고치지 않는다. 그래서 인자는
왼쪽부터 확정되고(4.5절), API의 매개변수 순서도 이 규칙에 맞춰 설계된다(`retry.run_if(policy, op, when)`,
`docs/decisions/project_error_sets.md`).

셋째, 한 번에 결정할 수 없는 곳에서는 국소적으로 "해 보고 되돌린다". 단일 통과라는 말과 어긋나 보이는 이 장치가 Cyber
sema의 실제 모양이다. 식 분석 경로에서 찾은 자리는 여섯이다.

| 자리 | 하는 일 | 되돌리기 |
|---|---|---|
| overload 후보 시도 `tryRtOverload` (`src/sema_func.zig:1696`) | 후보마다 인자를 분석해 본다 | `undoProbe`(`:1671`): 지역 변수 스택 길이, 문장 리스트 꼬리, move 표시(`undoMoves`), borrow 대출, 전역 변수 꺼내기, 런타임 exclusivity 기록(`sema_alias.resetStmt`), 버린 분석이 쓴 cte 단계 수. 식 노드는 arena에 남는다(`:1686`의 `TODO: Also remove the statements and expressions generated.`) |
| 모호성 검사 `checkAmbiguousCall` (`:1426`) | 런타임 후보 전부를 probe로 맞춰 본다 | 위와 같고 오류 리포트까지 지운다. 인자가 이름 · 리터럴 · 멤버 접근(`isProbeSafeArg` `:1411`)이거나 호출식일 때만 검사한다. 호출식 인자는 기대 타입 없이 한 번만 분석해 그 결과를 후보마다 맞춘다(`checkAmbiguousCallArgs` `:1477`, 0.5.11) |
| 겹친 overload 호출의 기억 (`matchFuncSym` `:1016`, `Chunk.overload_picked` · `ambiguity_checked`) | 바깥 overload 호출의 후보마다 인자가 다시 분석될 때, 안쪽 호출은 전에 고른 후보 하나만 다시 맞춘다 | 되돌리기가 아니라 재분석이 곱으로 느는 것을 끊는 메모다(0.5.11, N-31). 키는 호출 노드 · 본문 식별자(`bodyId` `:1093`) · ct 블록 세대 · resolve 문맥 |
| 추론 lambda (`semaLambdaInferRetBody` `src/sema_expr.zig:4107`, `semaLambdaMultiInferRet` `:4166`) | 시그니처 없이 본문을 검사해 결과 타입을 정한 뒤, 그 시그니처로 다시 검사 | `dropLambdaProc`(`src/sema_local.zig:1691`)가 첫 검사의 proc · 안쪽 lambda를 버린다. 정한 결과 타입은 문맥 id로 `Chunk.infer_ret_memo`에 남는다(0.5.11) |
| 복합 대입의 좌변 `holdOperand` (`src/sema_assign.zig:894`) | 인덱스 · 수신자를 한 번 분석해 호출이 생겼는지 본다(`ir.Buffer.call_count`) | 호출이 없으면 분석 결과를 버리고 다시 분석 |
| 평가 순서 `seqValidate` (`src/sema_move.zig:171`) | 버려진 후보가 만든 `_seq`를 알아내 원래 IR로 되돌린다 | `project_eval_order.md` "구현" |

첫 줄의 후보 시도는 안에 작은 되돌리기를 품는다. 다음 두 경우에는 `dropLambdaProc` · `dropLambdas`로 그 lambda만 버린다.

- overload 인자인 식 lambda와 블록 lambda의 본문이 후보의 결과 타입에 맞지 않을 때(`src/sema_expr.zig:2152-2163`,
  `:4315-4328`).
- 템플릿 후보의 lambda 인자가 매개변수 모양에 맞지 않을 때(`matchTemplateArg`의 `lambda_mark`,
  `src/sema_func.zig:2568`).

식 분석 밖에도 같은 꼴이 있다. `resolveCarriedTypes`(`src/compiler.zig:2746`)는 세션의 앞선 컴파일이 남긴 타입을 다시
풀어 보고, 실패하면 리포트를 지우고 그 타입을 버린다. 그 뒤의 `semaCarriedFuncs`(`:2849`)는 남은 본문을 다시 검사한다.
템플릿 인스턴스의 본문이 실패하면 리포트를 지우고 스택도 `StackMark`로 되돌린다. `dropFailedExpansions`(`:2797`, 0.5.13,
N-131)는 실패한 템플릿 확장을 다음 입력으로 넘기지 않는다. 다만 이것들은 투기가 아니라 실패한 컴파일의 뒷정리다.

되돌리기는 sema의 모든 부작용을 덮지 않는다. 코드 판독으로 하나를 확인했다. IR 생성자
`ir.Buffer.newExpr`(`src/ir.zig:892`)는 `.call` · `.func_ptr` 노드를 만들 때 대상 함수를 `reached`로 표시한다(`reach`,
`:850`). 그런데 `undoProbe`를 포함해 위 되돌리기 어디도 이 표시를 지우지 않는다. 그래서 버려진 overload 후보나 lambda의
첫 검사가 부른 함수도 "닿은" 것으로 남는다(10장 S-9, 0.5.13에서도 그대로). lazy bodies 쪽에서 보면 더 많이 컴파일하는
방향이라 건전성은 해치지 않고 비용만 든다. `project_eval_order.md` "남은 것"이 적은 "버리는 시험 분석은 IR만 버리고
분석의 다른 흔적(참조 기록 등)은 남는다"와 같은 종류다.

반대로 되돌린 것을 따로 세는 곳도 있다. 0.5.11은 버린 분석이 쓴 cte 단계를 돌려주면서(`ct_eval_steps`의 저장 · 복원),
돌려준 몫까지 세는 둘째 계수(`ct_eval_work`, 한도 4,000,000)를 두었다. 되돌리기가 자원 한도를 우회하는 길이 되지 않게
하려는 것이다(`src/sema_resolve.zig:556-576`).

추론 lambda의 재검사는 비용 모델에 흔적을 남긴다. 결과 타입을 추론하는 블록 lambda는 본문을 두 번 검사한다. 0.5.10에서는
바깥을 검사할 때마다 안쪽 lambda가 다시 두 번 검사되었다. 그래서 깊이 d로 중첩하면 lambda 본문 검사가 2^(d+1) −
2번이었다(10장 O-19, 깊이 16에서 약 180 ~ 230 ms).

0.5.11(`f78d0834`)이 이것을 닫았다. lambda마다 문맥 id를 매기고(`sema_local.setLambdaCtx` `src/sema_local.zig:645`), 한
번 정한 결과 타입을 `Chunk.infer_ret_memo`(`src/chunk.zig:325`)에 적는다. 문맥 id는 부모 문맥 · 노드 · 서명 · form과
resolve 문맥으로 정한다. 바깥의 다음 검사는 이 기록을 보고 첫 검사, 곧 시그니처 없는 검사를 건너뛴다. 그래서 깊이 k의
lambda 본문은 k + 1번 검사되고, d단 중첩의 합은 d(d + 3)/2다. trace CLI로 센 값과 실행 시간이 6.6절에 있다(깊이 16에서
152번, 시작 비용과 구별되지 않는다). 식 lambda는 본문을 떠나는 `!` · `return`이나 `!%U` · `?%U` 감싸기가 있을 때만 다시
검사하므로(`semaLambdaInferRetBody`의 루프 조건) 보통은 한 번이다.

0.5.10의 지수는 Swift의 지수 시간 사례와 원인이 달랐다. 제약 탐색이 아니라 재검사의 곱이었다. 그래도 "타입 추론이 식의
모양에 대해 지수"라는 점은 같았고, 처방도 같은 계열이다. 다시 계산하지 말고 기억한다. 남은 지수는 결정 문서가 적어 둔 한
꼴이다. 부모 후보마다 다른 매개변수 타입을 받는 추론 lambda가 겹치면 본문이 후보마다 정말로 달라 기억이 맞지
않는다(`project_overload_exact_match.md` "남김", 7겹 8.6초 · 9겹 65초는 기록 인용).

### 4.3 기대 타입의 통로: `Cstr`와 `ExprResult`

모든 식 분석은 `(AST 노드, Cstr) → ExprResult`다. 위에서 내려가는 것이 `sema.Cstr`(`src/sema.zig:704`), 아래에서
올라오는 것이 `sema.ExprResult`(`src/sema.zig:556`)다.

`Cstr`의 필드는 다음과 같다(코드 발췌, 주석은 요약).

```zig
// src/sema.zig:704-753 (발췌)
pub const Cstr = struct {
    reqTypeCstr: bool = false,      // 맞지 않으면 오류로 보고
    fit_target: bool = false,       // target_t로 암시적 변환을 시도. 거짓이면 target_t는 힌트일 뿐
    use_as_borrow: bool = false,
    assign_to_local: bool = false,
    return_infer_error: bool = false, // overload 후보 매칭 중: 리터럴 · lambda 불일치를 오류 대신 infer_error로
    soft_fits: ?*bool = null,       // if · switch 식 갈래: 맞지 않으면 보고 대신 플래그를 내림
    allow_ct_sym: bool = false,
    join_hint: bool = false,        // else 갈래: 첫 갈래 타입과 합쳐 넓힘(error set)
    target_t: ?*cy.Type = null,
};
```

`ExprResult`는 타입과 IR 노드만이 아니라 "이 식이 어디서 왔는가"를 들고 온다. 어디서 왔는지는 `resType`이 나타낸다. 그
값 가운데 넷은 다음과 같다.

- `value_local`: 지역 변수 그 자체다.
- `value_field`: 지역 변수에서 시작한 필드 사슬이고, `parent_local`을 안다.
- `ct_value`: 컴파일 타임 값이다(IR 없음).
- `infer_error`: overload 시도 중의 불일치다.

열거의 마지막 `pinned_borrow`는 선언만 있고 쓰는 곳이 없다(`src/sema.zig:532`). `owned` · `addressable`은 ownership
판단용이다. 06장의 move · borrow 판단은 AST를 다시 읽지 않고 이 정보만으로 이뤄진다.

헬퍼 다섯이 기대 타입의 세 강도를 만든다(`src/sema_expr.zig:854-924`).

| 헬퍼 | `target_t` | `fit_target` | `reqTypeCstr` | 쓰는 곳 |
|---|---|---|---|---|
| `semaExpr(c, n, .{})` | 없음 | | | 순수 합성. `x := e`의 초기값 |
| `semaExprHint` | 있음 | 거짓 | 거짓 | 이항식 왼쪽, overload 1단계의 인자. 리터럴 폭만 따른다 |
| `semaExprTarget` | 있음 | 참 | 거짓 | 변환은 하되 실패해도 그대로 반환한다 |
| `semaExprCstr` / `Cstr.initRequire` | 있음 | 참 | 참 | 조건식, 대입 오른쪽, 인자, `return` 값 |
| `semaExprCstrSoft` | 있음 | 참 | 참 + `return_infer_error` | if · switch 식의 분기, overload 2단계. 불일치를 플래그로 알린다 |

검사는 합성 뒤에 한 곳에서 한다.

```zig
// src/sema_expr.zig:951-972 (빈 줄과 중괄호를 줄임)
fn checkExprCstr(c: *cy.Chunk, res: sema.ExprResult, cstr: sema.Cstr, node: *ast.Node) !sema.ExprResult {
    if (cstr.target_t) |target_t| {
        if (target_t == res.type) return res;
        if (cstr.fit_target) {
            if (try sema_lit.semaFitTarget(c, res, target_t, node)) |new| return new;
        }
        if (res.type.id() == bt.Never) return res;
        if (cstr.reqTypeCstr) return sema_lit.reportExpectedType(c, target_t, res.type, node);
    }
    return res;
}
```

bidirectional이라고 부를 수 있는가. 판정 근거는 세 가지다.

- check 모드에서만 타입이 정해지는 형태가 실제로 있다. 이것은 bidirectional 체계에서 도입 형태를 check 모드로 다루는
  것과 같은 모양이다.
  - `none`은 `target_t`가 없으면 'Cannot tell the type of `none` here. Write the option
    type.'이다(`src/sema_expr.zig:1031`).
  - 결과 타입을 추론하는 lambda가 `none` · `{...}` · `.name`만 돌려주면 'Cannot infer the result type of the lambda.
    ...'이다(`:4225`).
  - 추론 lambda(`|x| ...`)는 기대 타입이 함수 타입이 아니면 매개변수 타입을 얻지 못한다(`inferLambdaSig` `:4249`,
    `isLambdaTarget` `:4281`).
  - 정수 리터럴의 폭도 기대 타입이 정한다(`semaInferSignedLit` `src/sema_lit.zig:731`).
- 그러나 모드가 값으로 존재하지 않는다. `target_t == null`이 synthesize이고 그 밖은 세 강도의 check다. 그런데 대부분의
  형태는 기대 타입을 무시하고 합성한 뒤 `checkExprCstr`에서 비교 · 변환한다. 이것은 bidirectional 체계의 subsumption
  규칙(합성한 타입이 기대 타입의 subtype이면 통과) 하나에 거의 모든 일을 맡긴 꼴이다.
- 기대 타입이 형태 안으로 전파되는 범위가 좁다. if · switch 식은 기대 타입을 분기로 내려보내고(`soft_fits`,
  `join_hint`), 호출은 매개변수 타입을 인자로 내려보낸다. 그러나 이항 산술은 결과의 기대 타입을 힌트로만 넘긴다. 그것도
  가장 왼쪽 피연산자(왼쪽이 정수 리터럴이면 오른쪽)에만 넘긴다. 변수와 호출은 힌트를 무시하므로 `var h float = i / 2`는
  정수 나눗셈 3을 `float`로 변환한 3.0이다(`project_number_operands.md` "따라오는 결과"). 숫자 리터럴은 힌트를 따르므로
  `var h float = 7 / 2`는 3.5다(아래 예제). 결정 문서의 "목표 타입이 식 안으로 번지지 않는다"는 리터럴에는 맞지 않는다.

정리하면, 넓은 뜻의 local type inference(호출 지점의 국소 타입 인자 추론 + 기대 타입 힌트)에 check 모드가 필요한 몇
형태를 붙인 구조다. "bidirectional 성격의 contextual typing"이라고 쓰는 것이 정확하다. Dunfield–Krishnaswami가 뜻하는
bidirectional type checker, 곧 모드가 규칙 체계에 들어간 것이라고 부를 근거는 코드에 없다. `Cstr`의
플래그들(`fit_target`, `reqTypeCstr`, `return_infer_error`, `soft_fits`, `join_hint`)은 모드가 아니라 "맞지 않을 때
무엇을 할 것인가"의 정책이다. 같은 형태가 같은 규칙으로 분석되고 불일치의 처리만 달라진다.

Pierce–Turner와의 차이는 둘이다. 첫째, 그들의 체계는 subtyping 위에서 최소해를 고른다. Cyber에는 subtyping이 없고,
암시적 변환(coercion)이 `semaFitTarget`의 표로 있다. 둘째, Cyber는 타입 인자를 제약 풀이가 아니라 왼쪽부터의
matching으로 정한다(4.5절).

#### 예제로 보기: 기대 타입이 닿는 형태

타입을 스스로 내지 못하는 식이 어느 자리에서 타입을 얻는지 본다.

```cy
-- x03_target.cy
type Color enum:
    case red
    case blue

type P:
    x int
    y int

fn paint(c Color, at P, alpha ?float) -> str:
    return '%{c} %{at.x},%{at.y} %{alpha}'

fn origin(c Color) -> P:
    return if (c == .red) {x: 0, y: 0} else {x: 9, y: 9}   -- return -> 갈래 -> 레코드

fn main():
    var small i8 = 5                       -- 리터럴의 폭
    print(type.name(type.of(small)))
    var o ?int = none                      -- Option 타입
    print(o)
    print(paint(.red, {x: 1, y: 2}, none))   -- 매개변수 타입이 인자로 내려간다
    print(paint(.blue, origin(.blue), 1))  -- ?float의 자식까지 내려가 1.0
```

```
i8
none
Color.red 1,2 none
Color.blue 9,9 1.0
exit=0
```

`paint(.red, {x: 1, y: 2}, none)`의 세 인자는 모두 합성할 타입이 없다. `matchArg`가 매개변수 타입을 `Cstr.target_t`에 넣어
분석하므로 각각 `Color.red`, `P{...}`, `?float(none)`이 된다.

마지막 줄의 `1`은 두 단계를 내려간다. `semaInferSignedLit`은 기대 타입이 `option`이면 자식 타입으로 다시
부르고(`src/sema_lit.zig:731`), 만들어진 `float` 1.0을 `semaFitTarget`이 `some`으로 감싼다. `origin`에서는 기대 타입이
`return` → `if` 식 → 레코드 리터럴로 이어서 전파된다.

`if` 식의 결과는 기대 타입이 있는지에 따라 달라진다.

```cy
-- x03_branch_ok.cy
fn half(n int) -> ?int:
    return if (n % 2 == 0) n / 2 else none

fn main():
    c := false
    var x float = if (c) 1 else 2.5          -- 기대 타입이 있으면 두 갈래가 float로 맞춰진다
    print(x)
    y := if (c) 1 else none                  -- 기대 타입 없이도 none은 첫 갈래에서 ?int를 얻는다
    print(type.name(type.of(y)))
    print('%{half(8)} %{half(7)}')
```

```
2.5
?int
4 none
exit=0
```

첫 `if` 식에서 `var x float`를 `x :=`로 바꾸면 'Expected type `int`, found `float`.'다(실행 확인). 기대 타입이 있으면 두
분기가 각각 그 타입으로 분석된다. 없으면 첫 분기의 합성 타입이 둘째 분기의 기대 타입이 되고, `float`를 `int`로 바꾸는
암시적 변환은 없으므로 오류다.

`else none`만은 예외다. `noneDefaultOption`(`src/sema_expr.zig:4441`)이 첫 분기를 미리 `?int`로 감싼다. 앞을 보고 감싸는
이 규칙은 한 방향뿐이다. 그래서 `if (c) none else 1`은 첫 분기에서 'Cannot tell the type of `none` here. Write the
option type.'이다(실행 확인).

#### 예제로 보기: 산술 안으로 들어가는 힌트

기대 타입은 산술식에서 검사가 아니라 힌트로 내려간다. 힌트를 따르는 것은 숫자 리터럴뿐이다.

```cy
-- x03_lit_hint.cy
fn half(x float) -> float:
    return x

fn main():
    i := 7
    var a float = i / 2          -- 지역 int: 정수 나눗셈 뒤에 변환
    var b float = 7 / 2          -- 리터럴끼리: 두 리터럴이 float로 만들어진다
    print('%{a} %{b}')
    print('%{half(i / 2)} %{half(7 / 2)}')
    c := 7 / 2                   -- 기대 타입이 없으면 int
    print(c)
    var d float = 7 / 2 + i / 2  -- 힌트는 가장 왼쪽 피연산자로만 간다
    var e float = i / 2 + 7 / 2
    print('%{d} %{e}')
    print(float(i) / 2)          -- 뜻을 적은 꼴
```

```
3.0 3.5
3.0 3.5
3
6.5 6.0
3.5
exit=0
```

왼쪽부터 처리하는 과정을 풀면 이렇다.

| 식(기대 타입 `float`) | 왼쪽 | 오른쪽 | 결과 |
|---|---|---|---|
| `i / 2` | `i`는 힌트를 무시하고 `int` | `2`는 왼쪽 타입 `int` | `int` 3 → 변환 3.0 |
| `7 / 2` | `7`은 오른쪽 타입 `float` | `2`가 먼저, 힌트를 따라 `float` | 3.5 |
| `7 / 2 + i / 2` | `7 / 2`가 힌트를 받아 3.5 | `i / 2`는 `int` 3 → 3.0 | 6.5 |
| `i / 2 + 7 / 2` | `i / 2`는 `int` 3 | `7 / 2`의 힌트는 왼쪽 타입 `int`, 3 | 6 → 6.0 |

`semaBinExpr`는 왼쪽이 정수 리터럴이면 오른쪽을 `semaExprHint(right_n, expr.target_t)`로 먼저
분석한다(`src/sema_expr.zig:3333`). 아니면 `semaArithLeft`가 같은 힌트를 가장 왼쪽 피연산자에 넘긴다(`:3401`). 이때
오른쪽 피연산자의 기대 타입은 바깥의 것이 아니라 왼쪽의 타입이다. 그 결과 `+`의 두 항을 바꾸면 값이 달라진다(N-151,
0.5.14 뒤 고침: 리터럴만의 식에만 힌트가 닿는다).

`var d i8 = 3 * 4`처럼 폭을 정하는 데는 이 힌트가 필요하다. 없으면 `3 * 4`가 `int`가 되어 `i8`에 들어가지 않는다. 지역
변수 `n int`를 쓴 `n + 100`은 'Expected type `i8`, found `int`.'다(실행 확인). 정수 폭에서는 힌트가 없었다면 컴파일
오류였을 식을 받아 줄 뿐이지만, `float`에서는 나눗셈의 뜻이 바뀐다.

Go의 untyped constant는 이 자리를 다르게 푼다. `7 / 2`는 문맥과 상관없이 정수 상수 나눗셈 3이고, 그 상수가 나중에
`float64`로 바뀐다(`var a float64 = 7/2`가 3, 실행 확인). Cyber에서 소수 나눗셈이 필요하면 `float(i) / 2`나
`7.0 / 2`처럼 피연산자에 적는 편이 식의 위치에 흔들리지 않는다.

#### 예제로 보기: 암시적 변환이 한 번인 자리와 두 번인 자리

`int` 지역 변수를 `!float`와 `?float`에 넣는다. 감싸는 타입에 따라 결과가 다르다.

```cy
-- x03_fit.cy
fn res(x !float) -> str:
    v := x !else -1
    return 'res %{v}'
fn opt(x ?float) -> str:
    return 'opt %{x}'

fn main():
    f := 2.5
    n := 3
    print(res(f))              -- float -> !float
    print(res(n))              -- int -> float -> !float
    print(opt(f))              -- float -> ?float
    print(opt(3))              -- 리터럴은 float로 만들어진 뒤 감싸인다
    print(opt(float(n)))
```

```
res 2.5
res 3.0
opt 2.5
opt 3.0
opt 3.0
exit=0
```

```cy
-- x03_fit_opt.cy
fn opt(x ?float) -> str:
    return 'opt %{x}'

fn main():
    n := 3
    print(opt(n))              -- int -> float -> ?float는 찾지 않는다
```

```
CompileError: Expected argument `?float`, found `int`, when calling `fn opt(?float) -> str`.

x03_fit_opt.cy:7:15:
    print(opt(n))              -- int -> float -> ?float는 찾지 않는다
              ^
exit=1
```

`res(n)`은 `int` → `float` → `!float`로 두 번 변환되고 `opt(n)`은 거부된다. `semaFitTarget`의 두 분기가 다르게 적혀 있기
때문이다. `.result` 분기는 자식 타입이 다르면 자기 자신을 재귀로 불러 자식에 먼저 맞춘다(`src/sema_lit.zig:371`).
`.option` 분기는 자식 타입과 같을 때와 `^T`를 `^Dyn[Trait]`로 바꿀 때만 감싼다(`:344-356`). `opt(3)`이 되는 것은 변환이
아니라 리터럴이 처음부터 `float`로 만들어지기 때문이다.

변환표를 전이적으로 닫지 않은 설계에서 흔히 생기는 비대칭이다. C++은 "표준 변환 하나 + 사용자 정의 변환 하나"처럼 사슬의
길이를 규칙으로 못 박고, Rust는 여기서 어떤 변환도 하지 않는다. Cyber의 규칙은 목표 타입의 kind마다 따로 적혀 있다.
그래서 사용자가 외워야 할 것은 "`?T`에는 `T`를 맞춰서 넣는다"이다.

### 4.4 호출과 overload resolution

호출은 `sema_call.semaCallExpr`(`src/sema_call.zig:1436`)에서 callee 모양에 따라 나뉜다. 함수 심볼 호출은
`sema_func.matchFuncSym2`(`src/sema_func.zig:968`) → `matchFuncSym`(`:1016`)로 간다. 메서드 호출도 receiver를 첫
인자(`Argument.initReceiver`)로 넘기는 같은 경로다.

후보가 하나면 `matchFunc` 한 번이다. 둘 이상이면 다음 순서다. 0.5.10의 `matchFuncSym` 본문은
`matchFuncSymAll`(`:1147`)로 옮겨졌고, `matchFuncSym`은 그 앞에 "겹친 호출이 전에 고른 후보"의 기억을 둔다.

```
matchFuncSym (sema_func.zig:1016)
  런타임 호출이고 후보가 모두 런타임 함수면: Chunk.overload_picked에서 (호출 노드, 본문, ...)를 찾아
       전에 고른 후보 하나만 같은 패스로 다시 맞춘다(matchPickedOverload :1128). 맞지 않으면 아래로.
matchFuncSymAll (:1147)
  0. checkAmbiguousCall                         :1426   런타임 호출 · 후보 > 1 · 템플릿 후보 없음 ·
                                                        인자가 이름/리터럴/멤버 또는 호출식일 때
       호출식 인자는 기대 타입 없이 한 번 분석해 그 결과로 맞춘다(checkAmbiguousCallArgs :1477)
       정확 일치 후보들, 없으면 변환 일치 후보들, 없으면 span 변환까지 probe(checkAmbiguousArgs :1517)
       둘 이상이고 첫 후보가 나머지보다 moreSpecificSig(:1616)가 아니고
       interchangeableSigs(:1638)도 아니면 'The call is ambiguous: ...'
       검사한 호출은 Chunk.ambiguity_checked에 적고 다시 검사하지 않는다
  1. 정확 일치 패스 (exact = true)              :1171-1183
       각 후보를 matchRtOverload(exact)로. 인자는 fit_target 없이(target_t는 힌트로 유지),
       정수 리터럴은 int · raw 매개변수에만(literal_fits_exact :2891).
       const_eval_only 후보는 건너뜀. 템플릿 후보는 이 단계에서 맞지 않는다.
       컴파일 타임 호출(req_value)에도 정확 일치 패스가 있다(:1190-1205, 0.5.11)
  2. 변환 일치 패스, span 없이 → span 허용    :1212-1262
       선언 순서대로 처음 맞는 후보. 단 두 가지가 순서보다 앞선다:
       - 한 글자 문자열 리터럴을 rune으로 받을 후보는 각 패스에서 뒤로 미룬다(rune_rounds :1211, N-32). 정수 리터럴 식을 float로 받을 후보는 미루지 않는다(N-150, 0.5.14 뒤 고침)
       - 더 좁은 꼴의 템플릿 후보(`?%T`는 `%T`보다, `Future[%E!%T]`는 `Future[%T]`보다)를 먼저 맞춘다
         (tryNarrower :1287)
       컴파일 타임 호출(req_value)은 matchOverloadedFuncCt.
  3. 실패: 인자를 가장 멀리 맞춘 후보로 보고(betterMismatch). 그 실패가 보고되지 않은 자리(lambda 본문,
       리터럴, 템플릿 인자 추론)면 그 후보 하나로 다시 맞춰(rematch) 원래 오류를 낸다.   :1264-1283
```

설계상 특징을 넷 꼽는다.

(1) 선언 순서는 의미를 정하지 않는다는 원칙과, 그 원칙의 예외. 1단계는 순서와 무관하다(F-21, `cf4aa84a`). 단 리터럴로만
이뤄진 이항식은 예외다(이 절 끝의 예제). 2단계는 순서대로지만, 두 후보가 맞고 첫 후보가 더 구체적이지 않으면 모호성
검사가 오류로 막는다.

예외는 검사가 건너뛰는 인자다. 0.5.10에서는 인자가 호출식 · lambda · 블록이면 건너뛰었다. 그래서 `h(get())`이 `?int` ·
`!int` 두 후보 가운데 먼저 선언한 쪽으로 갔다(10장 O-23). 0.5.11(`2aa23e90`)이 호출식을 닫았다. 호출식은 리터럴과 달리
대개 타입이 매개변수에 따라 달라지지 않으므로, 기대 타입 없이 한 번만 분석하고(`Argument.probe_resolved`) 후보마다 그
결과가 맞는지만 본다. 6.2절 `overload_hole.cy` · `overload_hole2.cy`가 이제 둘 다 'The call is ambiguous'인 것을
실행으로 확인한다.

남은 예외는 lambda · 블록 인자, "그 밖의 식", 기대 타입 없이는 분석에 실패하는 호출식이다. 마지막 것은 기대 타입에서
추론하는 템플릿 호출이 그 예이고, `checkAmbiguousCallArgs`가 리포트를 지우고 검사를 건너뛴다. `h(get() + 1)`이나
`h(if (c) get() else 4)`처럼 호출식이 아닌 합성 식은 여전히 검사를 건너뛰고 2단계의 선언 순서가 의미를 정한다(6.2절
`overload_hole3.cy`, 실행 확인). 결정 문서가 "람다 · 블록과 그 밖의 식(`a + b`, `x!`)은 전처럼 건너뛴다"로 적어 둔
범위다(`project_overload_exact_match.md` "호출식 인자").

(2) "더 구체적"의 정의가 작다. `moreSpecificSig`는 매개변수마다 같거나 `T`가 `?T` · `!T`의 자식일 때만 참이다. C++의
승격 > 변환 순위도, Julia의 타입 격자 위 subtype 관계도 없다. 대신 `interchangeableSigs`가 "설계상 모호하지 않은 쌍"을
화이트리스트로 뺀다. 수 타입끼리만 다른 후보(`float(x)`에 `i32`)와, 문자열 리터럴 자리에서 `str`과 정수만 다른
후보(`v['n']`)다. 0.4.21 도입 때는 계측 빌드로 저장소 전체를 컴파일해 걸리는 곳을 세고(12곳 → 화이트리스트 뒤 1곳)
넣었다. probe가 세는 후보는 8개까지다(`checkAmbiguousArgs`의 `matched: [8]*cy.Func`, `:1520`). 아홉째부터는 맞아도
견주지 않는다(10장 S-9).

(3) 템플릿 후보. 런타임 템플릿 후보(`fn f(x %T)`)가 있는 함수는 모호성 검사를 하지 않는다. 템플릿을 probe하면 인스턴스가
생기기 때문이다(0.4.22의 거짓 모호 수정). 템플릿 후보는 1단계에서 맞지 않으므로 순위는 "비템플릿 정확 일치 > 비템플릿
변환 일치 또는 템플릿(선언 순서)"이 된다. C++의 "동률이면 비템플릿"보다 거칠다.

템플릿끼리는 0.5.11이 C++에 한 걸음 다가갔다. 매개변수 꼴이 다른 후보의 더 좁은 꼴이면(`isNarrowerTemplate` `:1326`)
선언 순서와 무관하게 먼저 맞춘다. C++의 partial ordering을 타입 식의 구문 꼴 비교(`typeFormFits` `:1345`)로 근사한
것이다. 꼴이 포함 관계가 아닌 두 템플릿은 여전히 선언 순서다.

(4) 후보 매칭 중의 불일치는 오류가 아니다. 리터럴(`none`, `.red`, `{1, 2}`), if 식의 분기, lambda 본문의 `return`이 맞지
않으면 `Cstr.return_infer_error`와 `soft_fits` · `Proc.soft_ret_fits`가 그것을 `infer_error`로 바꿔 다음 후보로
넘긴다(0.4.19). 0.5.10부터는 블록 lambda도 추론 후보에 맞는다(아래 4.5). 그래서 "lambda 본문의 결과 타입까지 보고
overload를 고른다". 단일 통과 언어로서는 큰 표현력이다. 6.2절 `overload_lambda.cy`의 `conv(1, |x| 'v%{x}')`와
`conv(1, |x| x + 1)`이 다른 후보로 가는 것이 그 예다. 비용은 후보마다 lambda 본문을 다시 분석하는 것이다.

인자 하나의 매칭은 `matchArg`(`:2852`) → `resolveRtArg`(`:1955`)가 한다. receiver면 필요할 때 `&` · `&&`를 자동으로
넣는다. 그다음 매개변수 타입을 기대 타입으로 삼아 인자를 분석하고, `ownOrManageArg`(`:1888`)로 ownership을 정하고,
borrow 기록(`ArgBorrows`, `:718`)에 넣는다. `ArgBorrows`는 256칸 배열 8개여서 호출 매칭마다 약 20 KB를 채웠다.
0.5.10에서 이것을 인자 수만큼으로 줄였다(`project_startup_compile_cost.md` 2번, `0a5eb985`).

비용 쪽에서 0.5.11이 닫은 것이 하나 더 있다. overload 호출의 인자 안에 overload 호출이 겹치면 바깥 후보마다 안쪽 호출
전체가 다시 매칭되어, 비용이 겹마다 곱으로 늘었다(N-31). 결정 문서의 기록으로는 후보 셋인 함수의 14겹이 Debug 12초이고,
겹마다 약 2.4배다. 이제 `matchFuncSym` 머리의 `overload_picked`가 "같은 본문 · 같은 노드의 안쪽 호출이 전에 고른 후보와
그 패스"를 기억해 한 번만 다시 맞춘다.

본문을 식별하는 `bodyId`는 포인터가 아니라 (lambda 노드, 서명, form)의 사슬을 해시한다. lambda가 부모 후보마다 새
`Func`로 만들어지는 것을 견디려는 것이다. `overload_picked`의 기억은 4.2절의 추론 lambda 메모와 같은 처방이고, 둘 다
"투기적 재분석이 겹치면 곱으로 는다"(10장 계통 O)에 대한 답이다.

#### 예제로 보기: 단계마다 이기는 후보

위 순서의 각 단계가 후보를 정하는 호출을 하나씩 모은다.

```cy
-- x03_ovl.cy
fn f(x ?int) -> str:
    return '?int'
fn f(x float) -> str:
    return 'float'
fn f(x str) -> str:
    return 'str'

fn g(x f32) -> str:
    return 'f32'
fn g(x float) -> str:
    return 'float'

fn r(x int) -> str:
    return 'int %{x}'
fn r(x str) -> str:
    return 'str %{x}'

fn only(x int) -> str:
    return 'int %{x}'

fn t(x %T) -> str:
    return 'template ' + type.name(T)
fn t(x float) -> str:
    return 'float'

fn u(x float) -> str:
    return 'float'
fn u(x %T) -> str:
    return 'template ' + type.name(T)

fn main():
    n := 1
    var small i8 = 1
    print(f(none))          -- none은 ?int에만 맞는다
    print(f(2.5))
    print(g(small))         -- 둘 다 변환 일치: 수 타입끼리는 선언 순서
    print(r('a'))           -- 한 글자 리터럴은 먼저 str
    print(only('a'))        -- str 후보가 없으면 rune
    print(t(2.5))           -- 정확 일치가 템플릿보다 앞선다
    print(t(n))             -- 변환 일치와 템플릿은 선언 순서
    print(u(n))
```

```
?int
float
f32
str a
int 97
float
template int
float
exit=0
```

| 호출 | 정하는 단계 | 이유 |
|---|---|---|
| `f(none)` | 정확 일치 | `none`은 `float` · `str` 후보에서 `infer_error`로 탈락 |
| `f(2.5)` | 정확 일치 | `?int`는 맞지 않는다 |
| `g(small)` | 변환 일치 | 둘 다 맞지만 수 타입끼리라 `interchangeableSigs`가 모호로 보지 않는다. 선언 순서를 따른다 |
| `r('a')` | 정확 일치 | `literal_fits_exact`가 문자열 리터럴을 정수 매개변수에서 뺀다 |
| `only('a')` | 후보 하나 | 받을 `str` 후보가 없으므로 rune 97 |
| `t(2.5)` | 정확 일치 | 템플릿 후보는 이 패스에서 맞지 않는다 |
| `t(n)`, `u(n)` | 변환 일치 | 템플릿과 비템플릿 변환 일치는 순위가 같고, 먼저 선언한 쪽을 고른다 |

마지막 두 호출은 후보의 집합이 같고 선언 순서만 다르다. 템플릿 후보가 있으면 모호성 검사를 하지 않으므로 이 차이는
오류로 드러나지 않는다. C++이라면 `t(n)`과 `u(n)` 모두 템플릿이 이긴다. `T = int`의 정확 일치가 `int` → `double`
변환보다 높은 순위이기 때문이다(g++로 실행 확인).

수 타입의 짝이 아니면 선언 순서로 넘어가지 않고 멈춘다. `f(n)`은 'The call is ambiguous: both `fn f(?int) -> str` and
`fn f(float) -> str` match, and neither is more specific. Write `f(?int(n))` or `f(float(n))`.'다(실행 확인). `n`에서
`?int`로는 감싸기, `float`로는 넓히기다. 둘 다 변환 한 번이고, `moreSpecificSig`는 `T`와 `?T`의 관계만 알므로 순위를
매길 근거가 없다. 문구가 적어 주는 두 꼴(`f(?int(n))`, `f(float(n))`)은 모두 정확 일치 패스에서 끝나는 호출이다.

#### 예제로 보기: 리터럴 이항식은 정확 일치 패스에서도 순서를 탄다

4.3의 힌트가 overload와 만나는 자리다. `g`와 `h`는 두 후보의 선언 순서만 다르다.

```cy
-- x03_ovl_litexpr.cy
fn g(x float) -> str:
    return 'float %{x}'
fn g(x int) -> str:
    return 'int %{x}'

fn h(x int) -> str:
    return 'int %{x}'
fn h(x float) -> str:
    return 'float %{x}'

fn main():
    print('%{g(7)} | %{h(7)}')              -- 맨 리터럴: 순서와 무관하게 int
    print('%{g(7 / 2)} | %{h(7 / 2)}')      -- 리터럴끼리의 이항식: 먼저 선언한 쪽
    n := 7
    print('%{g(n / 2)} | %{h(n / 2)}')      -- 지역이 섞이면 다시 int
    print('%{g(int(7) / 2)} | %{h(float(7) / 2)}')
```

```
int 7 | int 7
float 3.5 | int 3
int 3 | int 3
int 3 | float 3.5
exit=0
```

둘째 줄에서 같은 인자 `7 / 2`가 `3.5`와 `3`으로 갈린다. 과정은 이렇다.

1. 인자가 이항식이라 `isProbeSafeArg`가 거짓이고 모호성 검사를 건너뛴다.
2. 정확 일치 패스는 첫 후보의 매개변수 타입을 `fit_target` 없는 `target_t`로 넘긴다. 변환은 막지만 힌트는 살아 있다.
3. `g`의 첫 후보에서는 힌트가 `float`라 `7 / 2`가 `float` 식으로 만들어지고, 타입이 매개변수와 같으므로 정확 일치다.
   `h`에서는 같은 일이 `int`로 일어난다.

맨 리터럴에는 이 문제가 없다. `literal_fits_exact`(`src/sema_func.zig:2891`)가 정수 리터럴의 정확 일치를 정수 매개변수로
제한하기 때문이다. 그 검사는 인자 노드가 리터럴 자신일 때만 걸리고, 리터럴로 이뤄진 식은 보지 않는다. 6.2의
`overload_hole3.cy`가 보인 순서 의존은 감싸는 타입만 바꾸지만, 여기서는 계산 결과가 바뀐다. 가장 왼쪽 피연산자가
변수면(`n / 2`) 타입이 힌트에 흔들리지 않아 다시 순서와 무관해진다. 0.5.10에서도 출력이 같다. 0.5.14 뒤에는 정수 리터럴
식도 정수 후보를 먼저 고르도록 고쳤다(N-150).

### 4.5 템플릿 인자 추론과 lambda 결과 타입 추론

템플릿 함수 후보에서는 인자를 왼쪽부터 보며 `%T` 같은 infer 매개변수를 묶는다.
`matchGenericFuncRt`(`src/sema_func.zig:218`)가 인자를 차례로 `matchTemplateArg`(`:2522`)에 넘기고, 묶는 일은
`inferCtArgs`(`:3212`)가 한다. `inferCtArgs`는 매개변수 타입 식의 모양(`[]%T`, `?%T`, `Map[%K, %V]`, `fn(T) -> %U`,
`E!%T`)을 인자 타입에 맞춰 내려가다 `infer_param`을 만나면 값을 넣는다.

`%T`는 타입 변수의 사용이 아니라 선언이다. 그래서 한 시그니처에 한 번만 쓸 수 있다. `fn both(a %T, b %T)`는 'The
template parameter `T` is already declared. Write `T` without `%` to use it.' 오류다(실행 확인). 뒤의 `T`는 이미 묶인
값을 읽는 보통의 타입 식이다. 따라서 묶는 자리는 변수마다 하나이고, 나머지 인자는 묶인 타입을 기대 타입으로 한 변환
검사를 받는다. `inferCtArgs`에는 이미 묶인 이름을 만나면 아무것도 하지 않는 분기(`:3216-3219`)가 있다. 타입 별칭이
펼쳐지며 같은 `%T`가 두 번 나오는 경우(`f Bin[%T]`, `type Bin[A Any] = fn(A, A) -> A`)를 위한 것이고, 여기서도 첫 출현이
이긴다.

그래서 인자의 순서를 바꾸면 결과가 달라질 수 있다. `fn pair(a %T, b T) -> T`를 실행해 보면(`pair1.cy` · `pair2.cy`, 두
플랫폼 같음), `pair(1.5, 2)`는 `T = float`로 묶고 `2`를 변환해 `2.0`을 돌려준다. `pair(2, 1.5)`는 `T = int`로 묶은 뒤
'Expected type `int`, found `float`.' 오류를 낸다. HM의 unification이라면 두 호출은 대칭이고, Pierce–Turner의 constraint
solver라면 두 인자의 제약을 함께 본다. Cyber의 추론은 인자 타입(ground type)에 대한 패턴의 단방향 matching이며, 정보는
인자의 순서를 따라 흐른다.

모든 인자가 끝나면 `genFunc`(`:346`)이 인스턴스(`map[int, str]` 같은 `*Func`)를 얻는다. 그 본문은 `semaChunkFuncs`
루프가 나중에 검사한다.

lambda 인자는 `resolveInferLambdaArg`(`:2240`)가 따로 다룬다. 매개변수의 타입이 아직 묶이지 않은 infer 매개변수를 품은
함수 타입(`f fn(T) -> %U`)이고 인자가 타입을 적지 않은 lambda면 다음 순서로 처리한다.

1. 함수 타입을 지금까지 묶인 매개변수로 평가한 힌트(`evalParamTypeHint`)에서 시그니처를 얻는다. lambda 매개변수 자리에
   아직 묶이지 않은 infer 매개변수가 남아 있으면 'Cannot infer the template parameter `T` from the lambda for `f`. ...'
   오류다(`:2288`). 6.3절의 `lambda_order.cy`가 그 예다.
2. 결과 타입의 모양을 매개변수 타입 식에서 읽는다(`inferRetForm` `:2310`). `!%U`면 `.result`, `?%U`면 `.option`, 그 밖은
   `.plain`이다. overload 후보 사이에서는 늘 `.plain`이다. 이때는 lambda가 매개변수의 모양 그대로여야 후보가 맞는다.
3. 식 lambda는 `semaLambdaInferRet`, 블록 lambda는 `semaLambdaMultiInferRet`으로 본문을 검사해 결과 타입을 얻는다. 그
   함수 타입에서 `%U`를 묶는다.

블록 lambda의 결과 타입은 다음 규칙으로 정한다. 0.5.10에 들어온 규칙이며(`src/sema_expr.zig:4166`), `return` 값의 기록은
`sema_stmt.noteInferRetValue`(`src/sema_stmt.zig:1876`)가 맡는다.

- 첫 번째 검사는 시그니처 없이 돈다(`Proc.infer_ret_block`). 각 `return` 값을 기대 타입 없이 분석해 타입을 적는다. 첫
  값의 타입이 결과 타입 `U`다. `T` 뒤에 자식 타입이 같은 `!T`가 오면 `!T`로 올린다.
- `return none`은 값 없이 표시만 한다(`infer_ret_none`). 다른 값이 있으면 결과 타입은 `?U`이고, 없으면 오류다.
- `{...}`와 `.name`은 타입이 없으므로 표시만 한다(`infer_ret_untyped`). 다른 값이 없으면 위의 'Cannot infer the result
  type of the lambda. ...' 오류다.
- `return error.X`나 밖으로 나가는 `!`는 `infer_ret_bang`으로 표시한다. `U`가 이미 `!T`나 `error`가 아니면 결과 타입은
  `!U`다.
- `never` 값(`return panic(...)`)은 세지 않는다. 값 없는 `return`만 있으면 `void`다.
- 결과 타입을 정한 뒤에는 첫 검사의 proc과 안쪽 lambda를 버리고(`dropLambdaProc`), 그 시그니처로 본문을 다시 검사한다.
  - 두 번째 검사에서 다른 `return` 값은 `U`에 맞아야 한다. 끝에 닿을 수 있는 블록은 'A path through this function ends
    without a `return`. Return a value on every path.' 오류다.
  - 두 번째 검사가 새 `!`를 만나면(`return` 값 안의 `!`) `!U`로 한 번 더 돈다.
  - 같은 문맥에서 이미 결과 타입을 정한 lambda는 `infer_ret_memo`에서 그 타입을 받아 첫 검사를 건너뛴다(0.5.11, 4.2절).

이 추론은 Rust 클로저나 C++14 `auto`의 반환 타입 추론과 같은 자리에 있다. 차이는 "첫 `return`이 정한다"는 비대칭
규칙이다. C++14에서는 모든 `return`의 추론 타입이 같아야 하고, 다르면 오류다. Rust는 반환 표현식들을 unification으로
합친다. Cyber에서는 첫 값이 타입을 정하고 나머지는 변환 검사를 받는다. 매뉴얼(`docs/docs.md` "An inferred lambda with a
block binds the result type from its `return` values")이 그 귀결을 적는다. `return parse(s)`가 `ParseError!int`를 먼저
돌려주면, 뒤에 오는 다른 error set의 `!`는 맞지 않는다.

### 4.6 연산자 lookup

이항 연산자는 `semaBinExpr`(`src/sema_expr.zig:3284`)가 분석한다. 산술 연산과 비트 연산은 다음 순서로 결정한다.

1. 왼쪽이 정수 리터럴이면 오른쪽을 먼저(힌트를 주어) 분석하고, 리터럴을 오른쪽의 타입으로 만든다(`decLit` 분기,
   `:3333`). 분석 순서가 소스 순서와 다른 분기는 이것뿐이다. 리터럴은 순서와 무관한 식이라 평가 순서(4.7)는 바뀌지
   않는다. 오른쪽이 수가 아니면(`2 * v`) 오른쪽 타입의 모듈에서 모듈 수준 연산자 함수를 찾는다(`semaFreeOp` `:3881`).
2. 왼쪽이 `int`나 `raw`면 왼쪽 타입을 목표로 오른쪽을 분석한다. 오른쪽이 float이면 왼쪽을 float로 올린다(0.4.20의 대칭
   변환, `project_number_operands.md`). 폭이 다르면 넓은 쪽으로 맞춘다. 결과 노드는 `add` · `imul` 등 전용 노드이고, 둘
   다 상수면 `fold_const_int`(`:2991`)가 접는다.
3. 왼쪽이 `float`면 오른쪽이 다른 수 타입일 때 넓힌다. 오른쪽이 수가 아니면 1번과 마찬가지로 모듈 수준 연산자 함수를
   먼저 찾고(`semaArithOp` → `semaFreeOp`), 없으면 'Expected `float`, found `str`.' 오류다(실행 확인). 이 검사가 없던
   때(F-196 전)에는 오른쪽의 비트를 float로 읽었다.
4. 사용자 타입의 연산은 newtype 필드 연산(`fieldOpOf` `:3681`), 왼쪽 타입의 연산자 메서드(`opMethodSym` `:3755`), 모듈
   수준 연산자 함수(`freeOpSym` `:3836`)를 차례로 찾는다. 연산자 메서드의 이름은 연산자 문자열 그대로다. 모듈 수준
   함수는 피연산자 타입을 선언한 모듈에서만 찾는다(0.4.21, `project_operator_lookup.md`).

모듈 수준 연산자 함수는 선언 쪽에서도 검사한다. `module.checkFreeOperatorFunc`(`src/module.zig:569`, 0.5.10과 같은
자리)가 "매개변수 중 하나는 이 모듈이 선언한 타입"이라는 규칙을 강제한다. 결정 문서는 이것이 Rust의 orphan rule과 같은
뜻이라고 적었다. 조회 범위를 피연산자 타입의 모듈로 좁혀 두었기 때문에 다른 곳의 정의는 애초에 불리지 않는다.
coherence를 조회 범위로 얻는 셈이다.

비교(`< <= > >=`)는 왼쪽 타입의 메서드만 본다. `==`는 `semaEq`(`:3557`)가 낮춘다. 단순 타입이면 `binary_op`이 되고,
Option · choice · struct면 합성된 `@eq` 호출이 된다. 반사 메서드(Python `__rmul__`)는 들이지 않았다. 새 개념 없이 기존
자유 함수 overload로 된다는 것이 근거다.

0.5.13은 `!=`의 규칙을 하나 더했다. `==` 메서드가 `bool`이 아닌 값(원소별 마스크 `[]bool`)을 돌려주는 타입은 `` `!=` ``
메서드를 따로 선언해야 한다. `bool`을 돌려주는 `!=` 선언은 컴파일 오류다('`!=` is the negation of `==` when `==` returns
`bool`. ...', `docs/releases/0.5.13.md` "연산자", 이 절 끝의 예제). `!=`는 `==`의 부정이라는 불변식을 타입으로 지키는
방식이다.

산술 · 비트 연산자의 긴 사슬(`a + b + c ...`)은 AST에서 왼쪽으로 한 단씩 깊어지고, sema는 왼쪽 피연산자로 재귀했다.
0.5.11은 네이티브 스택 넘침을 막으려고 중첩 한도(식 · 문장 256단, `sema.enterNest` `src/sema.zig:87`, N-21)를 넣었다. 그
뒤 0.5.11과 0.5.12에서는 257항부터 'The code nests too deeply. ...' 오류가 났다.

0.5.13에서는 `semaArithLeft`(`src/sema_expr.zig:3401`)가 왼쪽 가지를 모아 안쪽부터 반복으로 분석한다. 그래서 한도는
파서의 약 990항이 됐다(`project_compiler_limits.md` "산술 체인", N-128). 900항 사슬이 컴파일되는 것은 실행으로 확인했다.
재귀를 반복으로 바꾼 것일 뿐이라 각 단이 받는 힌트와 검사는 같다. 호출이 드는 연산자(`str`의 `+`, 연산자 메서드)의
사슬은 연산자마다 숨은 지역 변수를 쓰므로 약 250항에서 'Too many local variables...' 오류가 난다(기록 인용).

#### 예제로 보기: `==`가 마스크를 돌려줄 때의 `!=`

원소별 비교를 돌려주는 타입과 `bool`을 돌려주는 타입에서 `!=`가 어떻게 풀리는지 비교한다.

```cy
-- x03_ne.cy
type V:
    xs []int

fn (&V) `==`(o V) -> []bool:
    out := []bool{}
    for self.xs |i, x|:
        out += x == o.xs[i]
    return out

fn (&V) `!=`(o V) -> []bool:
    out := []bool{}
    for self.xs |i, x|:
        out += x != o.xs[i]
    return out

type W:
    n int

fn (&W) `==`(o W) -> bool:
    return self.n % 10 == o.n % 10

fn main():
    a := V{xs: {1, 2, 3}}
    b := V{xs: {1, 0, 3}}
    print(a == b)
    print(a != b)
    print(W{n: 3} != W{n: 13})    -- 선언하지 않은 !=는 ==의 부정
```

```
{true, false, true}
{false, true, false}
false
exit=0
```

`W`에는 `!=`가 없지만 `W{n: 3} != W{n: 13}`은 `false`다. `semaBinExpr`의 `.bang_equal` 분기가 `semaEq`를 부른 뒤, 결과가
`bool`이면 `lnot`을 씌운다. 그래서 "10으로 나눈 나머지가 같다"는 사용자 `==`의 뜻이 부정에도 그대로 간다. `V`의 `==`는
`[]bool`이라 `lnot`을 씌울 수 없고, 선언한 `!=` 메서드를 부른다.

`W`에 `bool`을 돌려주는 `!=`를 따로 선언하면 선언에서 멈춘다. 오류는 '`!=` is the negation of `==` when `==` returns
`bool`. Declare `!=` only for an `==` that returns another type.'이다(실행 확인. `module.checkCompareMethod`,
`src/module.zig:616`). 이 메서드를 받으면 `W{n: 1} == W{n: 1}`과 `W{n: 1} != W{n: 1}`이 동시에 참일 수 있다. Python은
`__ne__`를 따로 정의하게 두고(기본 구현만 `__eq__`의 부정이다), Rust의 `PartialEq::ne`도 덮을 수 있다. 두 언어에서 두
연산자의 일관성은 작성자의 책임으로 남는다. Cyber는 결과가 `bool`인 경우에 한해 그 자유를 없앴다.

### 4.7 평가 순서와 트리형 IR

IR의 식은 트리다. 식을 분석하다 필요해진 문장(수신자 임시, `await`, `!`의 오류 분기, `and` · `or`의 블록)은 현재 문장
리스트에 바로 붙고, 식이 든 문장보다 먼저 실행된다. 그래서 먼저 분석된 피연산자가 트리에 남아 있으면, 나중 피연산자가
끌어올린 문장보다 늦게 실행된다. `x := say(1) + mk(2).get()`가 `mk 2, say 1, get 2` 순으로 실행된 것이 그 예다(F-98).

0.4.8의 해법은 "대기 중인 피연산자" 목록이다. 분석이 끝난 피연산자의 IR 자리(`**ir.Expr`)를 `Chunk.seq_pending`에
등록한다(`sema_move.seqPush` `src/sema_move.zig:119`). 문장이나 블록이 추가되기 직전(`ir.Buffer.pushStmt`
`src/ir.zig:932`, `pushStmtBlock` `:867`)에 `seqFlush`(`src/sema_move.zig:183`)가 각 피연산자를 숨은 지역 변수 `_seq`에
먼저 계산해 두고, 그 자리를 `_seq` 읽기로 바꾼다. 상수나 `address_of`처럼 순서와 무관한 식(`seqOrderFree` `:109`)과
borrow 타입은 등록하지 않는다. 그래서 끌어올림이 없는 식의 IR은 그대로이고, 비용은 끌어올림이 생길 때만 드는 지역 변수
하나다. 결과는 6.5절 `eval_order.cy`에서 볼 수 있다.

SSA나 A-normal form은 모든 중간값에 이름을 붙인다. 0.4.8의 방식은 필요한 만큼만 늦게 이름을 붙인다. 대가는 경계 조건이
많다는 것이다. 0.5.10의 결정 문서에서 넷을 볼 수 있다. 앞의 둘은 "한계" 절에, 뒤의 둘은 "구현" 절에 있다.

- 인덱스식과 대입의 좌우 사이는 등록하지 않는다.
- 자리 식 `x + bump(&x).get()`의 `x`는 나중에 읽힌다.
- 람다 인자가 proc을 바꾸기 전에 방출해야 한다.
- 오버로드가 실패한 뒤 `_seq`를 복구해야 한다(`seqValidate`).

0.5.11 ~ 0.5.13은 앞의 둘을 포함해 그 경계를 차례로 메웠다. 넷 모두 "먼저 분석된 것이 나중에 읽힌다"는 같은 뿌리에서
나온 문제다.

| 릴리스 | 무엇이 틀렸나 | 규칙 | 구현 |
|---|---|---|---|
| 0.5.11 (N-38) | 지역 변수, 지역 변수의 필드, borrow 뒤의 자리는 코드 생성이 "쓰는 곳에서" 읽는다. 그래서 뒤 피연산자의 호출이 그 자리를 바꾸면 왼쪽이 바뀐 값을 읽었다(`n + inc(&&n)`이 0.5.10에서 16) | 값으로 쓰는 피연산자는 자리여도 왼쪽에서 오른쪽으로 읽는다. 단 뒤 피연산자가 그 자리를 바꿀 수 있을 때만 `_seq`에 먼저 읽는다 | `seqPushValue`(`:159`), 판정 `seqMayChange`(`:94`: 등록 뒤 호출 IR이 생겼고 그 지역 변수의 주소나 borrow가 잡혔는가. `ir.Buffer.call_count` · `borrow_roots`), 확인 시점 `seqSettle`(`:204`) |
| 0.5.11 (N-39) | 메서드 수신자는 borrow라 미리 읽을 수 없다(`v.add(mutv(&&v))`) | 바깥 호출의 수신자나 앞 인자가 쥔 borrow와 겹치는 자리를 뒤 인자 안에서 `&&`로 빌리면 컴파일 오류 | `sema_borrow.checkOuterHeld`(`src/sema_borrow.zig:1140`) |
| 0.5.12 (N-87) | trait 호출의 `^Dyn[T]` 수신자와 함수 값 callee는 인자보다 먼저 읽는데, 인자가 그 자리를 바꾸면 해제된 객체로 호출했다 | 읽은 순서대로 옛 값을 부르되, 호출이 사본(`_callee`, 참조 +1)을 문장 끝까지 쥔다 | `sema_call.holdCallee`(`src/sema_call.zig:1039`) |
| 0.5.12 · 0.5.13 (N-64 · N-79) | 대입의 받는 자리를 우변보다 먼저 찾았다. 그래서 우변이 그 자리의 그릇(전역 변수, 옵션, 리스트 버퍼)을 바꾸면 해제된 메모리에 썼다(`R.v = swap()`이 0.5.10에서 옛 객체에 씀) | 대입은 자리의 인덱스 · 키 → 우변 → 자리 찾기 순서다 | `sema_assign.StorePlace`(`src/sema_assign.zig:452`), `sema_move.placeFoundEarly`(`:368`) · `seqPushPlaceKeys`(`:409`). 우변이 호출하면 우변을 숨은 지역 변수 `_res`에 먼저 담는다 |
| 0.5.16 뒤 (N-211 ~ N-213) | 자리 인자는 목록에 없었고, `^T` 인자는 세지 않고 넘겼고, 복사본은 cancel pad보다 늦게 생겼다 | 관리되는 자리는 뒤 피연산자의 구문 트리를 미리 보고 등록할 때 바로 쥔다. 나머지 자리 인자는 등록만 한다 | `seqHoldNow` · `seqPushPlaceArg` · `laterMayChange`(`src/sema_move.zig`) |

6.5절 `eval_place.cy`가 표의 첫째와 넷째를 0.5.10과 나란히 돌린다.

이 표의 넷 가운데 적어도 둘(N-87 · N-79)은 평가 순서의 문제이면서 메모리 안전의 문제였다. 순서가 어긋난 읽기가 해제된
메모리에 닿았기 때문이다. 트리형 IR에서 순서 보장이 왜 건전성의 일부인지를 보여 준다.

판정은 여전히 근사다. 다른 별칭은 보지 않는다. `fn f(a &K, b &K)`의 `a.x + inc(&&b.x)`나, 전역 변수와 `^T`로 닿는 같은
메모리가 그렇다. 결정 문서가 "남김"으로 적은 것 가운데 복합 대입 좌변의 지역 변수 키는 0.5.13에서 재현되지 않는다(아래
예제). `xs[i] += inc(&&i)`가 `xs[0]`을 읽고 `xs[1]`에 쓰던 문제다. 어느 커밋이 닫았는지는 확인하지 못했다.

아직 열린 평가 순서 항목은 10장 6절에 있다. 왼쪽을 오른쪽 호출 뒤에 읽는 `str` 전역 변수의 `+`(N-80), 뒤 인자보다 늦게
실행되는 `void` 인자(N-81), borrow를 돌려주는 인자가 받는 쪽을 바꾸는 호출(N-136), 취소된 제자리 메서드의 값
유실(N-137)이다.

#### 예제로 보기: 자리마다의 평가 순서

피연산자마다 이름을 찍는 함수로 순서를 적는다.

```cy
-- x03_eval_trace.cy
type P:
    x int
    y int

fn t(name str, n int) -> int:
    print('  ' + name)
    return n

fn three(a int, b int, c int) -> int:
    return a + b + c

fn main():
    print('call')
    _ = three(t('a', 1), t('b', 2), t('c', 3))
    print('init')
    _ = P{y: t('y', 1), x: t('x', 2)}
    xs := []int{0, 0, 0}
    print('assign')
    xs[t('key', 1)] = t('rhs', 5)
    print('op-assign')
    xs[t('key', 1)] += t('rhs', 5)
    print(xs)
    print('and / or')
    _ = t('l', 0) == 1 and t('r', 1) == 1
    _ = t('l', 1) == 1 or t('r', 1) == 1
    print('mul before add')
    print(t('p', 1) + t('q', 2) * t('r', 3))
```

```
call
  a
  b
  c
init
  x
  y
assign
  key
  rhs
op-assign
  key
  rhs
{0, 10, 0}
and / or
  l
  l
mul before add
  p
  q
  r
7
exit=0
```

`mul before add`에서 `*`가 `+`보다 강하게 묶여도 `p`가 먼저 평가된다. 우선순위는 트리의 모양을 정하고, 평가 순서는 그
트리를 왼쪽부터 내려가는 순서다. 대입에서는 키가 우변보다 먼저 평가된다. 복합 대입의 키는 한 번만
평가된다(`stabilizeOpAssignLeft`).

예외는 `init`이다. 소스는 `P{y: ..., x: ...}`인데 `x`가 먼저 찍힌다. `sema_init.zig`가 이니셜라이저를 필드 번호 순의
배열에 옮긴 뒤 그 배열을 돌기 때문이다(`src/sema_init.zig:173`, 주석 "The order is the order of the fields in the
type."). 0.4.8 릴리스 노트가 적은 동작이지만 docs.md의 평가 순서 절은 이 예외를 말하지 않는다. 같은 모양의 Rust
코드(`P{y: t("y", 1), x: t("x", 2)}`)와 Python의 키워드 인자는 `y`, `x` 순으로 찍는다(실행 확인).

따라서 필드 순서를 바꾸는 리팩터링은 초기화식의 부작용 순서도 바꾼다. 부작용이 있는 초기값은 먼저 지역 변수에 담는 편이
안전하다.

#### 예제로 보기: 뒤 피연산자가 앞의 자리를 바꿀 때

대입의 키로 쓴 지역 변수를 우변이 바꾸는 경우다.

```cy
-- x03_opassign_key.cy
fn inc(p &&int) -> int:
    p.* += 1
    return p.*

fn main():
    i := 0
    xs := []int{10, 20, 30}
    xs[i] = inc(&&i)
    print('%{xs} i=%{i}')
    i = 0
    ys := []int{10, 20, 30}
    ys[i] += inc(&&i)
    print('%{ys} i=%{i}')
```

```
{1, 20, 30} i=1
{11, 20, 30} i=1
exit=0
```

두 대입 모두 `i`가 0일 때의 자리에 쓴다. 0.5.10에서는 둘째 줄이 `{10, 11, 30} i=1`이었다. `xs[0]`의 10을 읽고 1을 더한
11을 `xs[1]`에 쓴 것이다(실행 확인).

값은 이렇게 먼저 읽어 두면 되지만 borrow는 그럴 수 없다. 메서드 수신자가 그 경우다. 컴파일러는 순서를 정하는 대신
거부한다.

```cy
-- x03_recv_borrow.cy
type V:
    n int

fn (&V) add(x int) -> int:
    return self.n + x

fn bump(v &&V) -> int:
    v.n += 1
    return v.n

fn main():
    v := V{n: 10}
    print(v.add(bump(&&v)))
```

```
CompileError: Cannot borrow `v` exclusively while the receiver `v` is still borrowed in this expression, because that borrow would see the change. Assign the inner call to a local first.

x03_recv_borrow.cy:14:22:
    print(v.add(bump(&&v)))
                     ^~~
exit=1
```

```cy
-- x03_recv_borrow_ok.cy
type V:
    n int

fn (&V) add(x int) -> int:
    return self.n + x

fn bump(v &&V) -> int:
    v.n += 1
    return v.n

fn main():
    v := V{n: 10}
    x := bump(&&v)             -- 바꾸는 쪽을 먼저: 11 + 11
    print(v.add(x))
    w := V{n: 10}
    old := w                   -- 옛 값을 먼저 복사: 10 + 11
    print(old.add(bump(&&w)))
```

```
22
21
exit=0
```

`add`의 수신자는 `&V`라서 미리 읽어 두어도 가리키는 값이 바뀐다. 이 코드를 받아들였다면 `v.add(...)`는 바뀐 값 11을 보고
22를 냈을 것이다. 같은 뜻으로 보이는 `v.n + bump(&&v)`는 왼쪽을 먼저 읽어 21이다. `checkOuterHeld`는 두 답 가운데 하나를
고르지 않고 사용자가 고르게 한다. 고친 파일의 두 꼴이 그 선택이다.

값 피연산자의 해법을 수신자까지 넓히지 않은 이유는 결정 문서에 있다. 값 피연산자의 숨은 복사는 `int` 하나면 싸지만,
수신자는 크기를 알 수 없고 `NoCopy`일 수도 있다.

### 4.8 컴파일 타임 평가: cte와 ct_inline

컴파일 타임 평가는 두 파일이 나눠 맡는다. `cte.zig`는 AST를 직접 걸으며 `TypeValue{type, value}`를 계산하는
인터프리터다. `ct_inline.zig`는 그 값을 IR 상수로 바꾸거나(`value` `src/ct_inline.zig:18`), `#if` · `#for` 같은 컴파일
타임 문장을 sema와 엮는다(`evalStmt` `:347`, `ifStmt` `:388`). 값이 힙을 쓰면 `Compiler.heap`에 산다. VM 런타임 힙과
같은 타입의 별도 인스턴스다. 바이트코드 VM은 쓰지 않는다.

진입점은 다음과 같다.

| 진입점 | 위치 | 동작 |
|---|---|---|
| `const X = expr` | `sema_resolve.resolveConst` (`src/sema_resolve.zig:1037`) | `cte.eval` 후 `ct_inline.value`로 IR 상수 |
| `#{expr}` | `semaExprNoCheck`의 `expand_lit` | 식 하나를 평가해 상수로 끼움 |
| `#if` · `#for` · `#switch` | `ct_inline.ifStmt` 등 | 조건을 cte로 평가하고 고른 분기만 일반 sema로 넘긴다. 고르지 않은 분기는 sema를 거치지 않는다 |
| `#x := expr` | `cte.localDecl` (`src/cte.zig:96`) | 컴파일 타임 변수 |
| 컴파일 타임 호출 | `cte.evalCall` (`:1332`) → `evalFunc` (`:29`) | 매개변수를 `ct_params`에 묶고 본문 AST를 `evalStmts`로 |
| `type X[...] const:` | `sema_type.resolve_type_const` (`src/sema_type.zig:17`) | 본문을 실행해 `type` 값을 받음 |
| 타입 식, 템플릿 인자, `case` 조건 | `cte.eval_type2`, `evalCheck` | 타입 식도 cte가 평가 |

cte가 지원하는 문장은 `evalStmt`(`src/cte.zig:673-760`)의 `switch`에 있는 것이 전부다. 대입과 복합 대입, `var` 선언,
지역 `const`, 다중 대입, `for` 범위, `switch`, `if`, `return`, 식 문장, 컴파일 타임 문장, `pass`다. `while`과 이터레이터
`for`는 없다('Inline eval: Unsupported whileCondStmt.'). 식에서는 문자열 보간(`stringt`)과 lambda(`lambda_expr`)가 'This
compile-time expression is not supported: ...' 오류다(6.7절에서 실행 확인).

깊이 한도는 두 가지다(`src/sema_resolve.zig:541-548`, `pushInlineEvalFuncContext` `:594`, F-268). 하나는 호출 깊이
100(`MaxInlineEvalCalls`)이다. 다른 하나는 스택 한도(`MaxInlineEvalStack`)로, 맨 바깥 호출부터 컴파일러 자신의 스택을 4
MiB 넘게 쓰면 멈춘다. 스택 사용량은 `@frameAddress()` 차이로 잰다. 둘 다 'The calls at compile time are nested too
deeply. ...' 오류를 낸다.

0.5.9 전에는 템플릿 확장의 깊이 제한(20, 지금 `:535`)을 같이 썼다. 그래서 `const F = fib(25)`조차 'Maximum resolve depth
reached.'였고, 한도 안에서도 컴파일러가 세그폴트로 죽을 수 있었다.

평가 단계의 예산은 0.5.10까지 없었다(10장 O-20). 6.7절 `cte_budget.cy`는 3백만 번 도는 `for`를 `const`로 평가한다.
0.5.10에서는 약 390 ms 걸려 `3000000`을 찍었고, 상한을 키우는 만큼 컴파일이 길어졌다. 0.5.11(`c1647e2e`, `77cf64e0`)이
한도 셋을 넣었다(`src/sema_resolve.zig:550-590`).

| 한도 | 값 | 세는 것 | 문구 |
|---|---|---|---|
| `MaxInlineEvalSteps` | 컴파일 하나에 1,000,000 | cte 범위 `for` · `#for`의 반복과 컴파일 타임 함수 호출(`countInlineEvalStep` `:564`) | 'Compile-time evaluation takes too many steps. A compile can take at most 1000000 loop iterations and calls at compile time. Move the work to run time.' |
| `MaxInlineEvalWork` | 4,000,000 | 위와 같되 overload 매칭이 버린 분석의 몫까지 | 'Compile-time evaluation takes too many steps. Matching overloaded calls analyzes their arguments again for each candidate, ...' |
| `MaxTemplateInstances` | 컴파일 하나에 50,000 | 새 템플릿 인스턴스(타입 · 함수, `countTemplateInstance` `:584`) | 'Too many template instances. A compile can create at most 50000 instances of templates. ...' |

Zig의 backward branch quota와 같은 생각이다. 반복과 호출만 세면 한 단계의 일이 소스 크기에 묶이므로, 시간은 한도 × 소스
크기로 묶인다. 값은 clang의 `-fconstexpr-steps` 기본(2^20)과 같은 규모다.

다른 점은 단위와 조절이다. 평가 뿌리(`const` 하나)마다가 아니라 컴파일 하나 전체에 수 하나를
두었다(`Compiler.ct_eval_steps`, `src/compiler.zig:146`). `@setEvalBranchQuota` 같은 올리는 수단은
없다(`project_compiler_limits.md` "컴파일 타임 평가의 단계(O-20)"). 한도에 걸린 컴파일은 `ct_limit_reached`를 세우고,
그러면 복구 모드도 다음 본문으로 가지 않는다(`canGoOn`). `cte_budget.cy`는 이제 약 0.2초 만에 오류로 끝난다(6.7절).

세지 않는 것도 있다. 내장 함수 하나가 오래 걸리는 것(큰 `repeat`)은 세지 않고, 컴파일 타임 값이 쓰는 메모리는 별도
한도(N-30)가 맡는다(둘 다 기록 인용). `while`은 여전히 cte에 없다. 재귀는 깊이 100에서 막히고, 넓은 재귀 트리는 호출
수로 막힌다. `fib(25)`는 호출 242,785번이라 한도 안이다.

시작 비용 약 9 ms를 빼면 AST 해석은 바이트코드보다 대략 30배 이상 느리다. 같은 `fib(25)`를 `const`로 평가하면 전체 약
140 ms(최소 123 ms), 런타임 호출은 약 14 ms(최소 11 ms, 시작 비용 포함)였다(6.7절). 기계가 바빠 0.5.10 판의 98 ms · 9.4
ms보다 모두 크게 나왔지만 이 비는 그대로다.

이것은 호출 저장소를 재사용하게 한 뒤의 값이다. 0.5.9의 그 수정(F-271)이 디버그 빌드의 `fib(25)`를 51초에서 2.6초로
줄였다. 단 0.5.13의 디버그 빌드에서는 같은 `const F = fib(25)`가 다시 약 30초 걸린다. 이번 재검증의 다른 장에서 나온
측정이고(등록부 N-146), ReleaseSafe는 영향이 없다. 이 장에서는 디버그 빌드를 재지 않았다.

cte의 의미가 런타임과 일치하는 것은 설계의 결과가 아니라 수정이 쌓인 결과다.

| 발견 | 증상 | 수정 |
|---|---|---|
| F-20 | 복합 대입 `t += 5`가 컴파일 타임에 `t = 5`. 루프 누적 45가 9 | `02f39e67`, `eval_assign_right` (`src/cte.zig:455`) |
| 0.4.20 컴파일 타임 수 연산 | float 연산이 `*`뿐, 정수 폭 넓히기 없음, 호스트 panic 넷(F-206 · F-207) | `evalFitNumbers`(`:3229`) 등. 규칙: "런타임과 같은 값, 런타임이 panic하는 자리는 같은 문구의 컴파일 오류" |
| F-197 | `const r = 2.5 * k`가 정수 비트를 float로 읽음 | 같은 변경 |
| 0.5.0 overflow | 부호 있는 정수 넘침이 컴파일 타임에도 'Integer overflow.' | `project_int_overflow.md` 결정 5 |
| 루프 결과 | 0회 루프의 결과가 undefined라 쓰레기 `ret`가 반환으로 읽힘 | `project_ct_eval_loop_result.md` |
| F-267 ~ F-272 (0.5.9) | docs.md의 메타프로그래밍 예제를 그대로 돌려 찾음: `type.info`의 미해석 타입으로 세그폴트, 깊이 제한 공유, `'field' + str(i)` · `str`의 `+` · 상수 배열 인덱싱 미지원, `type S const:` 본문의 `S`로 'incorrect alignment', 호출 저장소 재할당, `type X const:` 이름의 의미 | `docs/releases/0.5.9.md` "컴파일 타임 평가" |
| 0.5.11 O-22 | 시프트 횟수가 폭 이상일 때 런타임은 C의 undefined behavior(aarch64에서 mod 64)였고 cte는 그것을 흉내 냈다. `1 << 70`이 0.5.10에서 두 쪽 모두 64 | 두 엔진을 함께 고쳐 폭 이상이면 0(6.7절 `cte_diff.cy`) |
| 0.5.11 N-34 ~ N-41 | choice 값의 상수, 컴파일 타임 지역 변수의 메서드 호출 · `?str` · `&&self` 메서드, borrow 인자와 span 리터럴, `Ptr` 역참조, overload의 정확 일치 패스(`f('x')`가 컴파일 타임에만 `fn f(a ?str)`로 가던 것) | `docs/releases/0.5.11.md`의 "컴파일 타임 …" 절들(기록 인용) |
| 0.5.11 cte `for`의 `return` | 범위 `for` 안의 `return`이 남은 반복을 건너뛰기만 하고 루프를 끝내지 않았다 | 단계 한도 작업의 곁에서 고침(`project_compiler_limits.md`, 기록 인용) |

결정 문서 `project_cte_op_assign.md` "남은 것"이 처방을 적었다. 회귀 테스트를 "같은 함수를 런타임과 `const`로 모두
실행해 비교"하는 모양으로 둔다(`src/test/meta/ct_op_assign.cy`). 이것은 differential testing(McKeeman 1998)을 두 엔진
사이에 쓰는 것이다. 구조적 해법(cte를 VM 위에서 돌리기)은 8절의 열린 문제다.

#### 예제로 보기: cte에 맞춰 고쳐 쓴 함수들

6.7절에서 거부된 셋(`while`, 문자열 보간, lambda)을 뜻이 같고 cte가 받아들이는 꼴로 바꾼 뒤, 결과를 런타임과 비교한다.

```cy
-- x03_cte_ok.cy
fn sum_to(n int) -> int:
    s := 0
    for 0..n |i|:             -- while 대신 범위 for
        s += i
    return s

fn label(n int) -> str:
    return 'n=' + str(n)      -- 보간 대신 이어 붙이기

fn double(x int) -> int:      -- lambda 대신 이름 있는 함수
    return x * 2

fn collatz(n int, steps int) -> int:   -- 횟수를 모르는 반복은 재귀로
    if n == 1:
        return steps
    if n % 2 == 0:
        return collatz(n / 2, steps + 1)
    return collatz(3 * n + 1, steps + 1)

const S = sum_to(10)
const L = label(3)
const D = double(21)
const C = collatz(6, 0)

fn main():
    print(S == sum_to(10))
    print(L == label(3))
    print(D == double(21))
    print('%{C} %{C == collatz(6, 0)}')
```

```
true
true
true
8 true
exit=0
```

`collatz`처럼 반복 횟수를 미리 알 수 없는 계산을 재귀로 옮기면 단계 예산(100만)보다 호출 깊이 100이 먼저 걸린다. 27의
collatz는 111단계라 같은 함수로 계산할 수 없다. 대안은 `for 0..상한 |i|` 안에서 조건을 만나면 `return`하는 꼴이다. 이
꼴은 깊이를 쓰지 않는다(상한 1000으로 두 쪽 모두 111, 실행 확인).

#### 예제로 보기: 두 엔진이 갈리는 자리

같은 함수를 런타임은 받고 cte는 거부한다.

```cy
-- x03_cte_conv.cy
fn half(n int) -> float:
    return n / 2

print(half(7))              -- 런타임: int 3을 float로 바꿔 돌려준다
const H = half(7)
```

```
CompileError: Expected type `float`, found `int`.

x03_cte_conv.cy:3:12:
    return n / 2
           ^~~~~
x03_cte_conv.cy:6:11:
const H = half(7)
          ^~~~~~~
exit=1
```

`return float(n / 2)`로 적으면 두 쪽 모두 `3.0`이다(실행 확인). 런타임 sema는 `semaFitTarget`으로 `int`를 `float`로
바꾼다. cte의 대응 함수 `evalFitTarget`(`src/cte.zig:1632`)에는 옵션 감싸기와 `EvalStr` · `EvalInt` 변환만 있고 수 타입
변환이 없다. 0.4.20이 맞춘 것은 이항 연산의 피연산자(`evalFitNumbers`)이고, `return` · `var` · 인자 자리는 그 범위
밖이다. 언어를 두 번 구현하면 변환표도 두 벌이 된다는 것을 보여 주는 실례다. 여기서는 오류라서 드러난다. 0.5.14 뒤에
cte도 이 변환을 하도록 고쳤다(N-152).

리터럴 이항식의 힌트(4.3)도 cte에는 없다. 이쪽은 오류 없이 결과가 갈린다.

```cy
-- x03_cte_ovl.cy
fn g(x float) -> str:
    return 'float'
fn g(x int) -> str:
    return 'int'

const A = g(7 / 2)            -- 컴파일 타임
print('%{A} %{g(7 / 2)}')     -- 런타임
```

```
int float
exit=0
```

런타임은 첫 후보의 매개변수 타입 `float`를 힌트로 받아 `7 / 2`를 `float` 식으로 만든다. cte는 `7 / 2`를 힌트 없이
`int`로 계산한 뒤 후보와 견주어 `int`를 고른다. 같은 식이 `const` 안과 밖에서 다른 함수를 부르는 것이다. 이런 차이는
결정 문서가 처방한 차등 시험(같은 함수를 두 쪽에서 실행해 비교)을 overload와 리터럴의 조합까지 넓혀야 잡힌다. 뜻을
적으면(`g(7.0 / 2)`) 두 쪽이 모두 `float`다(실행 확인). 이 차이도 N-152로 0.5.14 뒤에 고쳤다.

#### 예제로 보기: `#if`는 갈래를 검사에서 뺀다

타입에 따라 본문이 달라지는 템플릿에서 `#if`와 `if`를 비교한다.

```cy
-- x03_cte_if.cy
type Tag:
    with Display
    n int

fn (&Tag) text() -> str:
    return '#%{self.n}'

fn show[T Any](x &T) -> str:
    #if type.implements(T, Display):
        return x.text()                  -- T = int 인스턴스에서는 검사하지 않는다
    #else:
        return 'value of %{type.name(T)}'

fn show_rt[T Any](x &T) -> str:
    if type.implements(T, Display):
        return x.text()
    return 'value of %{type.name(T)}'

t := Tag{n: 7}
i := 3
print(show[Tag](&t))
print(show[int](&i))
print(show_rt[Tag](&t))
```

```
#7
value of int
#7
exit=0
```

이 파일 끝에 `print(show_rt[int](&i))` 한 줄을 더하면 `show_rt`의 `x.text()`에서 'Cannot find the symbol `text` in
`&int`.' + 'While specializing `show_rt[int]` here:'가 난다(실행 확인). `show[int]`는 같은 줄을 갖고도 통과했다.

`if`의 조건도 컴파일 타임에 `false`로 정해지는 값이지만, 분기를 지울지는 sema 뒤의 문제다. sema는 두 분기의 타입을 모두
검사하므로 `T = int`에서 `x.text()`가 실패한다. `#if`에서는 `ct_inline.ifStmt`가 고른 분기의 문장만 `semaStmts`에
넘긴다. 그래서 `int` 인스턴스에는 `x.text()`가 존재하지 않는다.

`#if`는 C++17의 `if constexpr`과 같은 자리이고 대가도 같다. 고르지 않은 분기의 오타는 그 분기를 고르는 인스턴스가 생길
때까지 숨는다(02장 4.10).

### 4.9 전역 초기화 순서

전역 변수는 프로그램 시작 때 초기화된다. 0.4.5의 F-88 전에는 초기화식이 부른 함수의 본문을 보지 않았다. 그래서 아직
초기화되지 않은 전역 변수를 읽는 프로그램이 정의되지 않은 메모리를 읽었다. 정수는 쓰레기 값이 나왔고 관리형은 세그폴트가
났다. 검토한 방법은 정적 검사, 전역 변수마다 두는 런타임 플래그, 초기화식의 사용자 함수 호출 금지였고, 이 셋 가운데 정적
검사를 골랐다(`docs/decisions/project_global_init_order.md`). `global_init.zig`는 0.5.10과 줄 번호까지 같다.

- 순서: 청크는 자기가 `use`한 청크 다음에 초기화된다. core가 맨 앞이고, 청크 안은 선언 순서다(`global_init.initOrder`
  `src/global_init.zig:84`, 깊이 우선 후위). `@program_deinit`은 청크를 역순으로 돈다. 다만 0.5.13까지 한 청크 안의 전역
  변수는 선언 순서로 소멸했다. 그래서 뒤 전역 변수의 `@deinit`이 앞 전역 변수에 쓰면 이미 소멸한 값에 닿았다(10장 N-134,
  0.5.13 뒤 `79662d1f`가 선언 역순으로 고침).
- 기록: sema가 함수마다 세 가지를 적는다. 건드린 전역 변수(`recordGlobal` `:53`), 이름으로 부른 함수(`recordCall` `:61`,
  `.call` IR을 만드는 자리), 간접 호출 여부(`recordIndirectCall` `:76`)다. 단일 통과에 얹어 함께 모으는 기록이다.
- 검사: 모든 본문의 sema가 끝난 뒤 `global_init.check`(`:187`)가 초기화 순서대로 각 초기화식에서 호출 그래프를 따라간다.
  자기보다 늦게 초기화되는 전역 변수나 자기 자신에 닿으면 오류다. 간접 호출이 하나라도 있으면 "값으로 쓰인 적이 있는
  함수 전부 + trait 구현 전부"로 번진다고 보는 보수적 근사다.

이 검사는 "도달할 수 있음"을 보므로 오탐이 있다. `if false:` 안의 접근도 접근으로 센다. 오탐에는 선언 순서를 바꿔
대처한다. Go는 패키지 안의 변수 초기화를 의존성 순서로 재배열하지만, Cyber는 재배열하지 않고 거부한다. 6.8절이 오류와,
순서를 바꿔 통과하는 것을 보여 준다.

#### 예제로 보기: 간접 호출의 보수적 근사

초기화식이 실제로 부르는 것은 `one`뿐인데 `uses_b` 때문에 거부되는 프로그램이다.

```cy
-- x03_global_indirect.cy
global a int = apply(one)
global b int = 7

fn one() -> int:
    return 1

fn uses_b() -> int:
    return b

fn apply(f fn() -> int) -> int:
    return f()

print(a)
g := uses_b
print(g())
```

```
CompileError: The initializer of `a` can reach `uses_b`, which accesses the global `b`. `b` is initialized after `a`.

x03_global_indirect.cy:2:16:
global a int = apply(one)
               ^~~~~~~~~~
exit=1
```

`apply`의 본문에는 함수 값 호출 `f()`가 있어 `recordIndirectCall`이 표시를 남긴다. `check`는 그 표시를 만나면
`collectIndirectTargets`(`src/global_init.zig:170`)가 모은 함수 전부를 피호출자로 본다. `uses_b`는 `g := uses_b`에서
값으로 쓰였으므로 그 목록에 있다. 어느 함수 값이 어디로 흘렀는지는 따지지 않는다. 그 대입이 초기화보다 뒤에 실행된다는
사실도 보지 않는다.

`b`의 선언을 `a` 앞으로 옮기기만 하면 통과해 `1`과 `7`을 찍는다(실행 확인). `one`은 어느 순서에서도 `b`를 읽지 않으므로
실행 결과에는 차이가 없고, 검사만 만족시킨다. 어떤 순서로도 풀리지 않는 경우도 있다. 두 초기화식이 서로의 전역 변수에
닿을 수 있는 경우다. 이때는 초기값을 상수로 두고 `main`에서 채워야 한다.

함수 값의 흐름을 추적하면 오탐이 줄어든다. 지금은 무관해 보이는 줄 하나(`g := uses_b`)가 멀리 있는 초기화식의 오류를
만드는데, 그 정밀도를 포기한 대가다.

### 4.10 lazy function bodies (0.5.10에 들어옴)

이 설계는 측정에서 출발했다(`docs/decisions/project_startup_compile_cost.md`). 0.4.3 → 0.5.9 사이에 본문 실행 시간은
같은데 `use os` + `print(1)`의 wall time이 9.2 ms에서 18.3 ms로 늘었다. 늘어난 것은 거의 컴파일이었다. 컴파일하는 함수
수가 348에서 696으로 늘었는데, 호출 그래프 근사로 보면 그중 약 119개(명령 수 11%)만 도달했다. core와 std가 커지는 만큼,
쓰지 않는 본문의 sema와 코드 생성이 모든 프로그램의 시작 비용이 되는 구조였다.

메커니즘은 다음과 같다(코드 판독).

- 표시: `Chunk.lazy_bodies`(`src/chunk.zig:58`)로 청크를 지연 대상으로 표시한다. core는 `src/builtins/core.zig:305`가
  켠다. 표준 모듈은 CLI 로더(`src/cli.zig:225`)와 라이브러리 기본 로더(`src/compiler.zig:2536`)가
  `cl_mod_lazy_bodies`(`src/lib.zig:937`)로 켠다.
- 닿음: IR 생성자 하나가 판정한다. `ir.Buffer.newExpr`가 `.call` · `.func_ptr`를, `newStmt`가 `.release`(소멸자 객체
  함수)를 만들 때 `reach`(`src/ir.zig:850-854`)가 `FuncInfo.reached`를 켜고 `Compiler.reached_funcs`에 넣는다. vtable을
  거치는 trait 메서드는 IR이 이름을 대지 않으므로 `resolveImplFuncs`가 구현 메서드를 모두 reached로
  켠다(`src/compiler.zig:2729`). trait 객체를 실제로 만들었는지는 보지 않는다.
- 언제나 바로 검사: 다음은 지연하지 않는다(`needsBody` `src/compiler.zig:1465`).
  - 이미 닿은 것
  - 오류 복구 모드
  - 지연 대상이 아닌 소스의 선언
  - 템플릿 인스턴스와 그 메서드(`ownerInstance`)
  - 이름이 `@`로 시작하는 함수(`@init` · `@deinit` · `@copy` · `@destruct[T]` · hook). 런타임과 컴파일러가 타입이나
    이름으로 찾으므로 IR에 이름이 없다.
- 고정점: `semaReachedFuncs`(`:1485`)가 더 이상 진전이 없을 때까지 다음을 돈다. 새 청크의 함수 중 `needsBody`가 된 것,
  `reached_funcs` worklist, 이전 컴파일이 실패해 남긴 본문(`recheck_funcs`), 새로 생긴 타입의 trait 구현이다. 앞선
  eval의 청크(REPL · 임베딩 세션)에 선언된 본문은 main 청크에서 검사하고 `carry_funcs`로 main과 함께 생성한다.
- 실패한 컴파일: `unreachFailed`(`:951`)가 이번에 처음 닿은 것 중 생성되지 않은 것의 `reached`를 되돌리고,
  `forgetCode`로 함수 슬롯을 비운다. 결정 문서는 처음 구현에서 Fable 리뷰가 찾은 세 결함을 이 처리로 닫았다고 적는다.
  - 실패한 컴파일의 `reached`가 다음 컴파일로 새어 세션이 계속 실패했다.
  - evict된 청크의 본문을 생성해 호스트가 panic했다.
  - 코드 생성 도중 실패한 뒤 'Func already completed'가 났다.
- 범위: 사용자 소스와 사용자 모듈은 전부 검사한다. 표준 모듈의 본문 전체는 lib 테스트 "Every body of the standard
  modules compiles."(`src/cli.zig:745`)가 오류 복구 모드로 검사한다.
- extern 바인딩으로 넓힘(0.5.11): 같은 `reached` 표시를 표준 모듈의 `#[extern]` 함수에도 쓴다. 전에는 `use os`가
  선언하는 libc 함수 약 50개의 C 접착 코드를 모두 컴파일했다. 이제는 IR이 부르거나 값으로 쓴 것만
  묶는다(`src/builtins/c.zig:133`의 `waitsForReach`, `docs/releases/0.5.11.md` "extern 바인딩의 시작 비용"). 본문이 있는
  extern과 가변 인자 extern은 전처럼 바로 묶는다.

건전성의 논거는 구조에 있다. 함수를 가리키는 IR은 모두 `newExpr` · `newStmt`를 지나므로 "IR이 이름을 댄 함수"는 빠짐없이
표시된다. 남는 경로는 IR이 이름을 대지 않는 참조뿐이다. 코드는 그것을 셋으로 열거해 각각 처리한다.
vtable(`resolveImplFuncs`), 이름으로 찾는 hook(`@` 접두어), 템플릿 인스턴스(`ownerInstance`)다. 컴파일 타임 호출은
본문의 AST를 해석하므로 바이트코드가 필요 없다. 이 열거가 완전한지는 코드 판독으로 닫히지 않는다(8절). 앞서 본 대로
버려진 시도도 reached를 남기므로 오차는 과대 근사 쪽이다.

Zig와의 차이가 설계의 요점이다. Zig에서 게으른 분석은 언어 의미다. 참조되지 않은 함수의 타입 오류는 보고되지 않는다.
Cyber는 이것을 사용자 코드에 들이지 않았다. `project_startup_compile_cost.md`가 적은 이유는 "사용자 코드는 보이게
둔다"이고, 표준 모듈은 테스트로 지킨다. 그래서 사용자에게 보이는 의미 변화는 "닿지 않는 core · 표준 모듈 함수 본문의
컴파일 오류는 보고되지 않는다"는 한 줄이다(0.5.10 "호환성"). 사용자 파일과 사용자 모듈에서는 부르지 않는 함수의 오류도
그대로 보고된다. 6.10절이 이것을 확인한다.

0.5.10 릴리스 노트가 적은 결과는 다음과 같다(M1 Max).

- `print(1)`: 10.0 ms → 6.9 ms
- `use os` + `print(1)`: 17.8 ms → 9.8 ms, 컴파일하는 함수 696개 → 168개
- `cyber compile examples/port_scanner.cy`: 38.5 ms → 22.3 ms

그 뒤 0.5.12의 MIR이 컴파일 시간을 조금 되돌렸다. 릴리스 노트의 값으로 `use os` + `print(1)` 시작이 약 +9%(0.8 ms)다.
0.5.13에서 이 장이 다시 잰 값과 함수 수(137 · 205개)는 6.9절에 있다.

### 4.11 IR

IR은 `src/ir.zig`에 있다. 노드는 모두 `extern struct`이고 첫 필드 `base`가 공통 헤더다.

```zig
// src/ir.zig:89-92, 183-186 (발췌)
pub const Stmt = extern struct { code: StmtCode, node: *ast.Node, next: ?*Stmt, ... };
pub const Expr = extern struct { code: ExprCode, node: *ast.Node, type: *cy.Type, ... };
```

- 문장은 `next`로 이은 단방향 리스트이고, 중첩은 `bodyHead` · `body_head` 같은 자식 리스트 머리로 표현한다. 식은 자식
  포인터를 직접 들고 있는 트리다. 노드마다 AST 노드 포인터를 들고 있어 오류 위치와 디버그 위치는 AST에서 온다. IR은
  AST를 대체하지 않고 그 위에 얹혀 있다.
- 노드는 청크의 `ArenaAllocator`에서 하나씩 만든다(`newExpr` `:892`, `newStmt` `:918`, `pushStmt` `:932`). 개별 해제는
  없고 arena는 `Chunk.deinit`(`src/chunk.zig:589`)에서 풀린다. 그래서 버려진 overload 후보의 노드가 남아도 누수가 아니라
  arena의 낭비다.
- 문장 리스트는 스택(`stmtBlockStack`)으로 쌓는다. 블록을 열면 새 리스트가 생기고, 닫으면 머리를 돌려받는다.
  `pushStmt`와 `pushStmtBlock`은 평가 순서의 방출 지점(4.7)이기도 하다.
- 스텁과 backpatch: `funcBlock`은 `pushFuncProc`에서 먼저 만들고 `popFuncBlock`(`src/sema_local.zig:1744`)이 본문 머리와
  매개변수를 채운다. `declare_local`은 init 없이 먼저 push하고 나중에 채운다.
- 종류: `StmtCode` 26개, `ExprCode` 70개다(`:26-69`, `:104-177`). 0.4.2 이후 `tryStmt`(F-32에서 `block` · `break_`로
  낮추며 삭제), `set`, `mainEnd`가 빠지고 `suspend_`, `fiber_resume`이 들어왔다.

  0.5.10에는 30 · 73개였고, 그 가운데 여섯(`ret_expr`, `dumpBytecode`, `verbose`, `closure`, `vector`,
  `partial_vector`)은 sema가 만들지 않는 죽은 코드였다. 0.5.11의 죽은 코드 정리(`dfbb595d`)가 그 여섯을 지웠다. 람다가
  잡은 변수에 대입하던 `setCaptured`는 0.5.12에서 그 대입이 sema 오류가 되며(`0a58d3f7`, N-85) 빠졌다.

  생성 API(`newExpr(.x` · `newStmt(.x` · `pushStmt(.x`)로 다시 세면 지금은 모든 코드를 sema 또는 내장 함수의 컴파일 타임
  구현이 만든다. 후자는 `src/builtins/core.zig` · `bindings.zig`의 `await_`, `breakpoint`, `gen_next`, `fiber_resume`,
  `@asr` 등이다. 벡터 리터럴은 `semaVector`(`src/sema_expr.zig:3996`)가 `.init`으로 만든다.
- 상단 주석(`:8-25`)은 0.5.10까지 구현(arena 포인터, 백엔드 하나)과 어긋나 있었다. "모든 노드가 선형 배열에 들어가
  위치로 색인된다", "bytecode and C backends"라고 적혀 있었다. 지금은 "arena에서 할당하고 포인터로 이은 트리",
  "`mir_lower.zig`가 트리 IR을 MIR로 낮추고 `mir_bc.zig`가 생성한다"로 고쳐져 구현과 맞는다.
- `Buffer`(`:806`)는 생성자이면서 sema의 부수 기록 몇 개를 맡는다. lazy bodies의 `reach`와, 평가 순서 판정에 쓰는
  `call_count`(`:824`) · `borrow_roots`(`:829`) · `local_writes`(`:833`)다. 4.7절과 4.10절은 같은 패턴을 쓴다. "IR
  노드를 만드는 자리는 빠짐없이 지나간다"는 성질을 기록이 완전하다는 논거로 삼는 것이다.

0.5.12부터 IR의 소비자는 MIR 낮추기다. `codegen.genChunkInner`(`src/codegen.zig:41`)가 `func_blocks`를 돌고,
`mir_bc.genFuncBlock`(`src/mir_bc.zig:32`) 안에서 `mir_lower.lowerFuncBlock`(`src/mir_lower.zig:47`)이 트리 IR의 함수
블록 하나를 기본 블록들의 `mir.Body`로 낮춘다. 트리 IR의 지역 변수 id는 `pop_locals`와 블록 끝이 돌려주는 칸이라,
스택(`ir_locals`)을 거쳐 MIR 지역 변수로 옮긴다. `break` · `continue`는 블록 깊이로 대상을 가리킨다(`mir_lower.zig` 머리
주석). 인라인도 이 단계의 일이다. callee의 트리 IR 본문을 호출 자리에 낮춘다.

낮추기가 받지 못하는 IR 꼴은 내부 오류 'Internal error: the code generator does not cover ...'다. 0.5.12에서는 그런
함수가 조용히 옛 트리 경로로 갔고, 0.5.13이 `bc_gen.zig`와 `-Dmir` 옵션을 지우면서 오류가 됐다. 이 장의 경계는
여기까지이고, MIR의 구조와 레지스터 배정, 복사 합치기는 04장이 다룬다.

0.5.10의 소비자였던 `bc_gen`(`genStmt` · `genExpr`의 코드별 `switch`)과 그 전의 IR 방문자 `visitStmts` · `dce.zig`는
지워졌다. IR을 텍스트로 덤프하는 명령은 없다. `cyber compile`은 바이트코드를 덤프하고(표준 오류로 나온다), 트리 IR은
trace 빌드의 `-v` 로그로만 볼 수 있다.

### 4.12 오류 처리: 첫 오류에서 멈춤과 복구 모드

CLI는 기본으로 첫 오류에서 멈춘다. `c.reportError`가 리포트를 쌓고 `error.CompileError`를 돌려주며, 이 오류가 Zig의
`try`를 타고 위로 올라가기 때문이다. 6.2절 `overload_ambiguous.cy`에서는 앞 줄 `print(tag(3))`도 출력되지 않는다.

0.4.2 뒤 생긴 복구 모드(`Compiler.recover`, C API `cl_vm_set_error_recovery`)는 LSP용이다. 본문 하나가 실패하면
`StackMark`(`src/sema.zig:755`)로 모든 청크의 스택을 본문 시작 전으로 되돌리고 다음 본문으로 간다(`recoverBody`
`src/compiler.zig:1374`, 리포트 최대 100개).

복구 모드에서는 한 본문 안의 다음 오류도 보고된다. 앞 판은 "단위가 함수 본문이므로 한 본문 안의 두 번째 오류는 보이지
않는다"고 적었는데 틀린 서술이었다. 0.4.16(`5feaedd4`)부터 `BodyRecover`(`src/compiler.zig:1614`)가 실패한 문장을
`recover_skip`에 넣고 본문 전체를 그 문장 없이 다시 검사한다. 건너뛰는 일은 `semaStmt1`(`src/sema_stmt.zig:279`)이 하고,
검사는 본문당 최대 10번이다.

문장을 건너뛰면 그 문장 때문에 딸려 나올 오류를 막아야 한다. 건너뛴 `x := ...`는 그 블록을 끝낸다. 나머지는 `x`가
선언되지 않았다는 오류만 낼 것이기 때문이다. 문장을 건너뛴 블록은 끝에 닿지 않는 것으로 본다. 건너뛴 `return` 때문에 'A
path through this function ends without a `return`. ...'가 나지 않게 하려는 것이다.

이 방식은 Roslyn이나 rust-analyzer처럼 오류 노드를 품고 한 번에 계속 검사하는 것이 아니라 "실패한 문장을 빼고 처음부터
다시" 검사하는 것이다. sema 상태(move 표시, borrow 계수)를 문장 중간에서 되살릴 수 없으므로, 본문 단위의 되돌리기를 문장
수만큼 반복한다. 단일 통과 구조에서 문장 단위의 복구를 얻는 값싼 방법이다(코드 판독. lib 테스트
`src/lib_test/compile.zig`가 복구 모드를 쓴다). 한도에 걸린 컴파일(cte 단계, 할당 실패, 호스트 콜백 실패)은 복구하지
않는다(`canGoOn` `:1395`).

## 5. 소스 읽기 지도

권장하는 순서와 위치다. 모두 `adade453`을 기준으로 적었다. 줄 번호가 어긋나면 `rg -n 'fn 이름' src/`로 다시 찾는다.

| 순서 | 위치 | 볼 것 |
|---|---|---|
| 1 | `src/compiler.zig:985-1210` | `compileInner`의 sema 구간. 4.1의 흐름과 맞춰 본다 |
| 2 | `src/sema.zig:150-505` | `Local`, `Block`, `Proc`(lambda 추론 플래그 `infer_ret_*`, 문맥 `lambda_ctx` · `lambda_sig` 포함) |
| 3 | `src/sema.zig:519-820` | `ExprResult`, `Cstr`, `StackMark` |
| 4 | `src/sema.zig:857` | `sema_program`: main 블록 |
| 5 | `src/sema_stmt.zig:24`, `:253`, `:279`, `:383` | `semaStmts`, `semaStmt`, `semaStmt1`(복구 모드의 건너뛰기), `semaStmt2` |
| 6 | `src/sema_expr.zig:854-1001` | 기대 타입 헬퍼, `checkExprCstr`, `semaExprNoCheck` 입구 |
| 7 | `src/sema_lit.zig:321`, `:731` | `semaFitTarget`(암시적 변환 표), `semaInferSignedLit` |
| 8 | `src/sema_call.zig:1436`, `:1039` | `semaCallExpr`, `holdCallee` |
| 9 | `src/sema_func.zig:968-1290` | `matchFuncSym2`, `matchFuncSym`(고른 후보의 기억), `matchFuncSymAll` |
| 10 | `src/sema_func.zig:1411-1730` | 모호성 검사(`checkAmbiguousCall` · `checkAmbiguousCallArgs` · `checkAmbiguousArgs`), `undoProbe`, `tryRtOverload` |
| 11 | `src/sema_func.zig:218`, `:2240-2330`, `:2522`, `:3212` | 템플릿 매칭, lambda 인자, `matchTemplateArg`, `inferCtArgs` |
| 12 | `src/sema_expr.zig:4067-4330`, `src/sema_local.zig:630-670` | lambda 결과 타입 추론 셋, `inferLambdaSig`, `semaLambdaMulti`, 문맥 id와 메모 |
| 13 | `src/sema_stmt.zig:1859-1920` | `noteInferRetExit`, `noteInferRetValue` |
| 14 | `src/sema_expr.zig:3284-3560`, `:3681-3900` | `semaBinExpr`, `semaArithLeft`, 연산자 메서드 · 모듈 수준 함수 |
| 15 | `src/sema_move.zig:24-230`, `:368-500` | `SeqEntry`, `seqMayChange`, `seqPush` · `seqFlush` · `seqSettle`, 자리 키(`placeFoundEarly` · `seqPushPlaceKeys`) |
| 16 | `src/sema_assign.zig:452-490`, `:696`, `:894` | `StorePlace`, `stabilizeOpAssignLeft`, `holdOperand` |
| 17 | `src/cte.zig:29-96`, `:673-760`, `:1332` | `evalFunc`, `evalStmt`, `evalCall` |
| 18 | `src/sema_resolve.zig:530-640` | 해석 깊이 20, cte 호출 깊이 · 단계 · 인스턴스 한도 |
| 19 | `src/ct_inline.zig:18`, `:347-400` | `value`, `#if` |
| 20 | `src/global_init.zig:36-200` | 초기화 순서와 검사 |
| 21 | `src/compiler.zig:1352-1400`, `:1403-1540`, `:1614-1660`, `:2669-2740` | 복구(`recoverBody` · `BodyRecover`), `semaChunkFuncs`, `needsBody`, `semaReachedFuncs`, `resolveImplFuncs` |
| 22 | `src/ir.zig:8-200`, `:806-945` | 노드 정의와 `Buffer`(`reach`, `call_count`, `borrow_roots` 포함) |
| 23 | `src/codegen.zig`(전체 78줄), `src/mir_lower.zig:1-70` | 트리 IR이 MIR로 넘어가는 자리. 여기부터 04장 |

## 6. 실험

예제 36개(`.cy`)를 모두 0.5.13의 macOS 바이너리와 Linux(aarch64 musl) 바이너리로 돌렸다. 여기 적은 출력은 macOS의
것이다. 경로 표기를 제외하면 Linux의 출력은 6.9절의 덤프 함수 수 하나만 다르고 나머지는 바이트 단위로 같았다. trace
로그(`-v`)와 시간 측정, 큰 생성 파일(중첩 lambda, 긴 산술 사슬)은 macOS에서만 돌렸다. 0.5.10과 결과가 달라진 예제에는 그
자리에 0.5.10 바이너리의 출력을 함께 적었다.

### 6.1 if + 호출 + Option 풀기가 IR이 되는 순서

```cy
-- find.cy
fn find(x int) -> ?int:
    if x > 2:
        return x * 2
    return none

r := find(5)
if r |v|:
    print(v)
```

출력은 `10`이고 두 플랫폼이 같다.

trace CLI의 `-v` 로그는 28,620줄이다. 0.5.10의 같은 측정은 32,464줄이었다. 접두어별 줄 수는 다음과 같다.

- 0.5.13: `cte:` 8,693, `heap_value:` 3,580, `sema:` 3,377, `bc_emit:` 3,324, `ir:` 2,987
- 0.5.10: `bc_gen:` 11,530, `cte:` 7,082, `sema:` 2,826, `ir:` 2,446

`bc_gen:` 접두어는 사라졌고, 방출기의 `bc_emit:`이 그 3분의 1쯤 되는 줄을 찍는다. MIR 단계는 명령마다 로그를 찍지
않는다. `sema:`, `ir:`, `cte:`가 조금씩 는 것은 core가 커진 만큼이다. 0.4.2 문서의 측정은 72,964줄이었고 그 가운데
`sema:`가 6,632줄이었다. 이와 비교하면 lazy bodies가 core 본문 대부분의 sema를 없앤 것이 여전히 보인다. 타입 선언을 푸는
cte의 몫은 줄지 않는다.

main 블록 구간(`emit program.` ~ `Perform sema.`)의 IR 생성 순서는 다음과 같다. 주소 접미사와 `nop_label`은 지웠다.
로그는 노드가 만들어지는 순간 찍히므로 자식이 먼저 나오는 후위 순회 순서다.

```
ir: ir stmt: .mainBlock
ir: ir expr: .call void                 <- @program_init 호출
ir: ir stmt: .discard
sema: stmt.funcDecl: "fn find(x int) -> ?int:
sema: stmt.var_decl: "r := find(5)"
sema: reserve ir local: r 0
ir: ir stmt: .declare_local             <- init 없이 먼저(스텁)
ir: ir expr: .const64 Int               <- 5: 매개변수 타입 int가 기대 타입
ir: ir expr: .call Option
sema: stmt.if_unwrap_stmt: "if r |v|:
ir: ir expr: .local Option
sema: reserve ir local: _opt 1
sema: push declare _opt 1 ?int
ir: ir stmt: .declare_local             <- 숨은 지역 _opt
ir: ir expr: .local Option
ir: ir expr: .field Int                 <- 태그(idx 0)
ir: ir expr: .is_zero bool
ir: ir expr: .unary_op bool             <- lnot
ir: ir expr: .field Int                 <- payload(idx 1)
sema: reserve ir local: v 2
sema: push declare v 2 int
ir: ir stmt: .declare_local
ir: ir expr: .local Int
ir: ir expr: .call void                 <- print[int](v)
ir: ir stmt: .discard
ir: ir stmt: .if_block
ir: ir stmt: .block
ir: ir expr: .call void                 <- @program_deinit
ir: ir stmt: .discard
compiler: Perform sema.
compiler: sema func: find
ir: ir stmt: .funcBlock
ir: ir expr: .local Int / .const64 Int / .cmp bool          <- x > 2
ir: ir expr: .local Int / .const64 Int / .imul Int          <- x * 2
ir: ir expr: .const64 Int / .init Option                    <- 태그 1 + payload
ir: ir stmt: .set_ret / .ret / .if_block / .block
ir: ir expr: .init Option / .const64 Int / .voidv void      <- return none
ir: ir stmt: .set_ret / .ret / .trap                        <- trap은 trace 빌드만
```

IR 생성 순서는 0.5.10과 같다. 위 목록에서는 `sema:` 줄 가운데 식 단위 로그를 걸러 냈다. `find`는 사용자 소스라
`Perform sema.`의 첫 본문이다. 뒤이어 `print`, `prints`, `to_print_string`(템플릿 인스턴스)과 `@init`, `@copy`,
`@deinit` 같은 `@` 함수들이 온다. 이름 없는 core 함수는 이 목록에 나오지 않는다.

`cyber compile find.cy`의 `find` 바이트코드(macOS):

```
--0 `fn find`
0:147 .chk_stk: ret=2, frame=10
0:150 .const_16s: %8 = 2
0:153 .gt: %7 = %6 > %8                 <- cmp(gt)
0:157 .jump_f: if (!%7) jmp @176        <- if_block
0:160 .const_16s: %9 = 2
0:163 .mul_ovf: %8 = %6 * %9 i64        <- imul: 0.5.0부터 넘침 검사 명령
0:168 .const_16s: %0 = 1                <- Some 태그를 반환 칸에 바로
0:171 .mov: %1 = %8
0:174 .ret_n: ret %0..%2                <- set_ret + ret
0:176 .const_16s: %7 = 0                <- none: 태그 0
0:179 .addr: %8 = &%0
0:182 .memsetz: [%8+8..16] = 0          <- none이 덮지 않는 payload 칸을 0으로(0.5.11, O-21)
0:186 .store_64: [%8 + 0] = %7
0:190 .ret_n: ret %0..%2
```

같은 트리 IR에서 0.5.10의 `bc_gen`과 0.5.13의 MIR 경로는 모두 명령 14개를 낸다. 그러나 내용은 다르다.

- `Some` 태그가 임시 레지스터를 거치지 않고 반환 칸 `%0`에 바로 들어가 `mov` 하나가 줄었다(복사 합치기).
- 프레임이 11칸에서 10칸이 됐다.
- `none` 쪽에는 `memsetz`가 하나 늘었다. 값을 만들 때 필드가 덮지 않는 바이트를 0으로 채우는 명령이다.

IR의 `imul`이 `mul_ovf`가 된 것은 코드 생성의 선택이다(05장). `find(5)` 호출은 인라이닝되지 않아 main에 `call`로 남아
있다(04장).

### 6.2 overload resolution

```cy
-- overload_exact.cy
fn show(x float) -> str:
    return 'float'
fn show(x int) -> str:
    return 'int'

fn only(x float) -> str:
    return 'float only'

n := 1
print(show(n))       -- 1단계: int가 정확히 맞는다
print(show(1))       -- 정수 리터럴은 1단계에서 int · raw 매개변수에만 맞는다
print(show(1.5))
print(only(n))       -- 1단계 후보가 없으면 2단계: 암시적 변환 int -> float
```

```
int
int
float
float only
```

`float`를 먼저 선언했는데도 `show(n)`과 `show(1)`은 `int`로 간다. 정확히 맞는 후보를 먼저 고르게 한 F-21(`cf4aa84a`)
전에는 둘 다 `float`였다.

```cy
-- overload_ambiguous.cy
fn tag(x ?str) -> str:
    return 'str'
fn tag(x ?int) -> str:
    return 'option int'
fn tag(x int) -> str:
    return 'int'

print(tag(3))            -- int는 ?int보다 구체적이다
print(tag(?int(none)))
print(tag(none))         -- ?str와 ?int 둘 다 맞고 어느 쪽도 더 구체적이지 않다
```

```
CompileError: The call is ambiguous: both `fn tag(?str) -> str` and `fn tag(?int) -> str` match, and neither is more specific. Write `tag(?str(none))` or `tag(?int(none))`.

overload_ambiguous.cy:11:7:
print(tag(none))         -- ?str와 ?int 둘 다 맞고 어느 쪽도 더 구체적이지 않다
      ^~~~~~~~~
```

0.5.10의 모호성 검사는 호출식 인자를 건너뛰었고, 그런 호출에서는 선언 순서가 의미를 정했다(10장 O-23). 다음 두 파일은
선언 순서만 다르다.

```cy
-- overload_hole.cy (overload_hole2.cy는 두 h의 선언 순서만 바꿈)
fn get() -> int:
    return 3

fn h(x ?int) -> str:
    return 'option'
fn h(x !int) -> str:
    return 'result'

print(h(get()))     -- 0.5.10: 호출식 인자는 모호성 검사를 건너뛰어 먼저 선언한 ?int로 갔다
```

0.5.10(`c2e4dbd0` 바이너리로 다시 돌림):

```
overload_hole.cy  -> option
overload_hole2.cy -> result
```

0.5.13의 출력은 다음과 같고 두 플랫폼이 같다. `overload_hole2.cy`도 같은 오류이며, 두 후보와 제안의 순서만 바뀐다.

```
CompileError: The call is ambiguous: both `fn h(?int) -> str` and `fn h(!int) -> str` match, and neither is more specific. Write `h(?int(get()))` or `h(as[!int] get())`.

overload_hole.cy:10:7:
print(h(get()))     -- 0.5.10: 호출식 인자는 모호성 검사를 건너뛰어 먼저 선언한 ?int로 갔다
      ^~~~~~~~
```

이제 변수 이름을 인자로 쓴 호출(`n := get(); h(n)`, `overload_named.cy`)과 같은 오류가 난다. 제안이 `!int(x)`가 아니라
`as[!int] get()`인 것은 `!int(x)`가 `not int(x)`로 읽히기 때문이다. O-23은 0.5.11에서 호출식 인자만 닫혔다(10장의 판정은
"부분"). 닫히지 않은 범위는 호출식이 아닌 합성 식, lambda · 블록 인자, 기대 타입 없이는 분석되지 않는 호출식이다.

```cy
-- overload_hole3.cy (get과 두 h는 위와 같다. overload_hole4.cy는 두 h의 선언 순서만 바꿈)
c := true
print(h(if (c) get() else 4))
print(h(get() + 1))
```

```
overload_hole3.cy -> option, option
overload_hole4.cy -> result, result
```

`if` 식과 이항식 인자는 여전히 검사를 건너뛰고 선언 순서를 따른다(실행 확인). 이것은 결정 문서가 "그 밖의 식(`a + b`,
`x!`)은 전처럼 건너뛴다"로 적어 둔 동작이다. 그래서 새 결함으로 등록하지 않고 O-23의 남은 범위로 적는다. 건너뛰는 이유는
리터럴이 섞인 식의 타입이 기대 타입에 따라 달라질 수 있다는 것이다. 이런 식에서는 "한 번 분석해 그 결과로 맞추기"가
호출식만큼 간단하지 않다.

lambda 인자로 후보가 갈리는 경우:

```cy
-- overload_lambda.cy
fn conv(x int, f fn(int) -> str) -> str:
    return f(x)

fn conv(x %T, f fn(T) -> %U) -> U:
    return f(x)

print(conv(1, |x| 'v%{x}'))    -- 첫 후보: 결과가 str
print(conv(1, |x| x + 1))      -- 본문이 int라 첫 후보가 맞지 않고 템플릿 후보로
r := conv(2, |x|):             -- 0.5.10: 블록 lambda도 템플릿 후보에 맞는다
    if x > 1:
        return x * 10
    return 0
print(r)
```

```
v1
2
20
```

### 6.3 lambda 결과 타입 추론 (0.5.10)

```cy
-- lambda_infer.cy
fn map(items []%T, f fn(T) -> %U) -> []U:
    out := []U{}
    for items |it|:
        out += f(it)
    return out

-- 첫 return 값의 타입이 U
names := map([]int{1, 2, 3}, |x|):
    if x == 2:
        return 'two'
    return 'n%{x}'
print(names)

-- return none이 섞이면 ?U
halves := map([]int{1, 2, 4}, |x|):
    if x % 2 == 1:
        return none
    return x / 2
print(halves)

-- return error.X가 있으면 !U
checked := map([]int{1, -1}, |x|):
    if x < 0:
        return error.Negative
    return x
print(checked)
print(type.name(type.of(checked)))
```

```
{'n1', 'two', 'n3'}
{none, 1, 2}
{1, error.Negative}
[]!int
```

인자의 순서가 정보의 흐름이다. lambda가 앞에 오면 매개변수 타입을 얻지 못한다.

```cy
-- lambda_order.cy
fn rmap(f fn(%T) -> %U, items []T) -> []U:
    out := []U{}
    for items |it|:
        out += f(it)
    return out

print(rmap(|x| x + 1, []int{1, 2}))
```

```
CompileError: Cannot infer the template parameter `T` from the lambda for `f`. The arguments before the lambda must give the type of the lambda parameter `x`. Declare the types of the lambda (`fn(x T) -> U: ...`), or declare `%T type` as its own parameter and pass the type in the call.

lambda_order.cy:8:12:
print(rmap(|x| x + 1, []int{1, 2}))
           ^~~~~~~~~
```

타입 없는 값만 돌려주는 블록도 오류다. `lambda_untyped.cy`의 `map`은 위와 같고 본문은 `return none`뿐이다.

```
CompileError: Cannot infer the result type of the lambda. Its `return` values (`none`, `{...}`, `.name`) need a target type. Declare the types of the lambda (`fn(x T) -> U:`).

lambda_untyped.cy:8:24:
xs := map([]int{1, 2}, |x|):
                       ^~~
```

### 6.4 연산자 lookup과 수 피연산자

```cy
-- free_op.cy
type Vec2:
    x float
    y float

fn (&Vec2) `*`(s float) -> Vec2:
    return {x: self.x * s, y: self.y * s}

-- 모듈 수준 연산자 함수: 오른쪽 피연산자 타입의 모듈에서도 찾는다 (0.4.21)
fn `*`(s float, v Vec2) -> Vec2:
    return {x: v.x * s, y: v.y * s}

v := Vec2{x: 1, y: 2}
a := v * 2.0
b := 2.0 * v
c := 3 * v        -- 왼쪽 정수 리터럴은 매개변수 타입(float)을 따른다
print('%{a.x} %{a.y} %{b.x} %{b.y} %{c.x}')

-- 수 피연산자의 대칭 변환 (0.4.20)
i := 7
f := 2.5
print(i * f)
print(f * i)
print(i < f)
```

```
2.0 4.0 2.0 4.0 3.0
17.5
17.5
false
```

orphan 규칙에 해당하는 선언 검사:

```cy
-- free_op_orphan.cy
fn `+`(a int, b float) -> float:
    return 0.0
print(1)
```

```
CompileError: The operator function `+` must take a type declared in this module, so that `a + b` can find it from the type of `a` or `b`.

free_op_orphan.cy:2:1:
fn `+`(a int, b float) -> float:
^~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~
```

### 6.5 평가 순서

```cy
-- eval_order.cy
type Box:
    n int

fn (&Box) get() -> int:
    print('get %{self.n}')
    return self.n

fn mk(n int) -> Box:
    print('mk %{n}')
    return {n: n}

fn say(n int) -> int:
    print('say %{n}')
    return n

x := say(1) + mk(2).get()
print(x)
y := mk(1).get() + mk(2).get()
print(y)
```

```
say 1
mk 2
get 2
3
mk 1
get 1
mk 2
get 2
3
```

`mk(2).get()`의 수신자 임시는 문장으로 끌어올려진다. 그 전에 `seqFlush`가 `say(1)`을 `_seq`에 먼저 계산하므로 순서가
지켜진다. F-98 전에는 첫 식의 출력이 `mk 2, say 1, get 2` 순서였다.

0.5.11 ~ 0.5.13이 메운 경계 가운데 둘(4.7절의 표)을 한 파일로 본다.

```cy
-- eval_place.cy
fn inc(p &&int) -> int:
    p.* += 1
    return p.*

n := 7
print(n + inc(&&n))       -- 왼쪽 n을 먼저 읽는다: 7 + 8
n = 7
xs := []int{n, inc(&&n)}
print(xs)

type H:
    v int

global R ^H = ^H{v: 1}

fn swap() -> int:
    R = ^H{v: 100}
    return 5

old := R
R.v = swap()              -- 키 → 우변 → 자리: 값은 새 객체로 간다
print(R.v)
print(old.v)
```

| | 0.5.10 | 0.5.13 |
|---|---|---|
| `n + inc(&&n)` | `16`(왼쪽이 바뀐 값 8을 읽음) | `15` |
| `[]int{n, inc(&&n)}` | `{8, 8}` | `{7, 8}` |
| `R.v` | `100`(5가 옛 객체에 쓰였다) | `5` |
| `old.v` | `5` | `1` |

0.5.10의 넷째 줄은 조용한 오답이다. 이 예제에서는 `old`가 옛 객체를 붙들고 있어 메모리는 안전하다. 그러나 `old`가 없으면
`swap()`이 옛 객체의 마지막 참조를 놓은 뒤에 그 필드에 쓴다. N-79가 적은 use-after-free가 이것이다.

### 6.6 블록 lambda 재검사와 그 비용

```cy
-- lambda_twice.cy
fn apply(x %T, f fn(T) -> %U) -> U:
    return f(x)

r := apply(2, |x|):
    if x > 1:
        return x * 10
    return 0
print(r)
```

출력은 `20`이다. trace 로그의 main 구간에서 lambda 본문은 두 번 검사된다. 첫 번째는 시그니처 없이, 두 번째는
`fn(int) -> int`로 검사한다. 0.5.13에서도 같다.

```
sema: expr.lambda_cont_expr: "apply(2, |x|):
ir: ir stmt: .funcBlock
sema: push func: lambda
sema: stmt.if_stmt: "if x > 1:
sema: stmt.returnExprStmt: "return x * 10"
sema: stmt.returnExprStmt: "return 0"
ir: ir stmt: .funcBlock
sema: push func: lambda
sema: stmt.if_stmt: "if x > 1:
sema: stmt.returnExprStmt: "return x * 10"
sema: stmt.returnExprStmt: "return 0"
ir: ir expr: .lambda funcptr_t
```

같은 `apply`를 블록 lambda 안에서 d단 중첩하는 파일을 만들었다. 아래의 `nest4.cy`가 그 하나이고 출력은 `5`다. 이
파일들로 trace 로그의 `push func: lambda`를 세고 ReleaseSafe CLI의 wall time을 쟀다.

```cy
-- nest4.cy
fn apply(x %T, f fn(T) -> %U) -> U:
    return f(x)

r := apply(1, |x0|):
    y1 := apply(x0 + 1, |x1|):
        y2 := apply(x1 + 1, |x2|):
            y3 := apply(x2 + 1, |x3|):
                return x3 + 1
            return y3
        return y2
    return y1
print(r)
```

| 깊이 d | 검사 횟수, 0.5.10(앞 판의 측정) | 검사 횟수, 0.5.13 | wall time, 0.5.13(평균 ± σ, 10회) |
|---|---|---|---|
| 2 | 6 | 5 | |
| 3 | 14 | 9 | |
| 4 | 30 | 14 | |
| 6 | 126 | 27 | |
| 8 | 510 | 44 | |
| 10 | 2,046 | 65 | 12.2 ms ± 1.8 |
| 12 | | 90 | |
| 14 | | 119 | |
| 16 | | 152 | 12.6 ms ± 2.5 |
| 22 | | | 13.2 ms ± 3.6 |
| 40 | | | 19.5 ms ± 5.1 |

0.5.10의 검사 횟수는 정확히 2^(d+1) − 2였다. 깊이 16의 wall time은 앞 판에서 176 ms였고, 같은 0.5.10 바이너리를 이번에
다시 재면 227 ms ± 39(최소 178 ms)다.

0.5.13의 횟수는 정확히 d(d + 3)/2다. 깊이 k의 lambda가 k + 1번 검사되기 때문이다(4.2절의 메모). 같은 측정에서
`print(1)`이 13.0 ms ± 2.8(최소 9.7 ms)이었으므로 깊이 22까지는 시작 비용과 구별되지 않는다. 깊이 40도 7 ms쯤 더 드는 데
그친다.

깊이 22에서 11.75초가 걸리던 문제(10장 O-19)는 닫혔다(실행 확인). 회귀 시험은 lib-test "Nested lambdas that infer their
result type compile in polynomial time."이다. 남은 것은 다항 비용과, 4.2절이 적은 "부모 후보마다 매개변수 타입이
달라지는 추론 lambda가 겹치는" 꼴의 지수다. 뒤쪽은 이 장에서 재지 않았고, 결정 문서의 수치를 인용했다.

### 6.7 컴파일 타임 평가

```cy
-- cte_basic.cy
fn fib(n int) -> int:
    if n < 2:
        return n
    return fib(n - 1) + fib(n - 2)

fn acc() -> int:
    t := 10
    t += 5               -- F-20(02f39e67) 전에는 컴파일 타임에 t = 5로 평가됐다
    total := 0
    for 0..10 |i|:
        total += i
    return t + total

const F20 = fib(20)      -- 같은 함수를 컴파일 타임에 AST 인터프리터(cte)로 실행
print(F20)
print(fib(20))           -- 런타임: 바이트코드
print(#{fib(10)})        -- 식 하나를 즉석 평가해 IR 상수로
const A = acc()
print(A)
print(acc())

fn unrolled():
    #for 0..3 |i|:
        print(#{i * 10})
    #if false:
        this_function_does_not_exist()   -- 고르지 않은 갈래는 sema를 거치지 않는다
unrolled()
```

```
6765
6765
55
60
60
0
10
20
```

`while`은 cte의 문장 표에 없어서 컴파일 타임에 부르면 오류가 난다. 오류는 본문 위치와 호출 위치를 함께 보여
준다(`resolve_stack`의 `caller`).

```cy
-- cte_while.cy
fn sum_to(n int) -> int:
    i := 0
    s := 0
    while i < n:
        s += i
        i += 1
    return s

print(sum_to(10))        -- 런타임은 된다
const S = sum_to(10)     -- cte의 문장 표에 while이 없다
print(S)
```

```
CompileError: Inline eval: Unsupported whileCondStmt.

cte_while.cy:5:5:
    while i < n:
    ^~~~~~~~~~~~
cte_while.cy:11:11:
const S = sum_to(10)     -- cte의 문장 표에 while이 없다
          ^~~~~~~~~~
```

컴파일 타임에 지원하지 않는 식도 오류다. 아래는 두 파일의 출력이다. 런타임 호출은 같은 파일에서 먼저 하지만 컴파일
오류라 실행되지 않는다.

```
-- cte_unsupported.cy: fn label(n int) -> str: return 'n=%{n}' 를 const L = label(3)으로
CompileError: This compile-time expression is not supported: `stringt`.

cte_unsupported.cy:2:12:
    return 'n=%{n}'
           ^~~~~~~
cte_unsupported.cy:4:11:
const L = label(3)
          ^~~~~~~~

-- cte_lambda.cy: 본문의 f := fn(x int) => x * 2 를 const T = twice(3)으로
CompileError: This compile-time expression is not supported: `lambda_expr`.

cte_lambda.cy:2:20:
    f := fn(x int) => x * 2
                   ^~~~~~~~
cte_lambda.cy:5:11:
const T = twice(3)
          ^~~~~~~~
```

깊이 한도(F-268, 0.5.9):

```cy
-- cte_fib25.cy
fn fib(n int) -> int:
    if n < 2:
        return n
    return fib(n - 1) + fib(n - 2)

const F = fib(25)        -- F-268 전에는 'Maximum resolve depth reached.'
print(F)
```

```
75025
```

```cy
-- cte_depth.cy (실제 파일은 이 주석 줄 대신 첫 다섯 줄에 위의 fib 정의와 빈 줄이 있다. 오류 위치의 줄 번호는 그 기준)
fn down(n int) -> int:
    if n == 0:
        return 0
    return down(n - 1) + 1

const D = down(150)      -- 호출 100단계 한도
print(D)
```

```
CompileError: The calls at compile time are nested too deeply. The limit is 100 calls, and fewer when the bodies are large.

cte_depth.cy:9:12:
    return down(n - 1) + 1
           ^~~~~~~~~~~
cte_depth.cy:11:11:
const D = down(150)      -- 호출 100단계 한도
          ^~~~~~~~~
```

비용은 macOS에서 `hyperfine -N`으로 20회씩 쟀다. 다른 작업이 같이 돌아 0.5.10 판의 값보다 전반적으로 크다.

| 대상 | wall time(평균 ± σ) | 최솟값 |
|---|---|---|
| `print(1)` | 12.1 ms ± 3.0 | 8.9 ms |
| `rt_fib25.cy`(`print(fib(25))`, 런타임) | 13.6 ms ± 1.5 | 11.4 ms |
| `cte_fib25.cy`(`const F = fib(25)`) | 139.5 ms ± 23.5 | 122.9 ms |
| `cte_budget.cy`(아래, 3백만 회 `for`. 백만 회에서 오류) | 227.7 ms ± 41.7 | 193.4 ms |
| `cte_budget_ok.cy`(같은 파일의 상한을 900000으로) | 204.8 ms ± 45.5 | 177.6 ms |

```cy
-- cte_budget.cy
fn spin(n int) -> int:
    s := 0
    for 0..n |i|:
        s += 1
    return s

const N = spin(3000000)   -- 0.5.10까지 cte에는 평가 단계 예산이 없었다
print(N)
```

0.5.10에서는 `3000000`을 찍었다. 이번에 다시 재니 456 ms ± 29였고 반복당 약 150 ns다. 0.5.13의 출력은 다음과 같다.

```
CompileError: Compile-time evaluation takes too many steps. A compile can take at most 1000000 loop iterations and calls at compile time. Move the work to run time.

cte_budget.cy:4:5:
    for 0..n |i|:
    ^~~~~~~~~~~~~
cte_budget.cy:8:11:
const N = spin(3000000)   -- 0.5.10까지 cte에는 평가 단계 예산이 없었다
          ^~~~~~~~~~~~~
```

호출 한 번과 반복 백만 번에서 끊긴다. 상한을 900000으로 낮춘 `cte_budget_ok.cy`는 `900000`을 찍는다. 컴파일 하나가 cte에
쓸 수 있는 시간은 이 기계의 ReleaseSafe로 약 0.2초에 묶인다. 한 반복의 본문이 이만큼 작을 때의 값이고, 본문이 크면
그만큼 길다. cte에 단계 예산이 없던 문제(10장 O-20)는 닫혔다(실행 확인. 회귀 시험 `src/test/meta/ct_eval_steps_error.cy`
· `ct_eval_steps_overload.cy`).

메타프로그래밍(F-267과 F-269를 고친 뒤):

```cy
-- cte_meta.cy
use meta

type Point:
    x int
    y int

fn nfields() -> int:
    #info := type.info(Point).!struct     -- 컴파일 타임 변수
    return #{info.fields.len()}           -- 값을 IR 상수로

-- type X const: 본문을 cte가 실행해 새 타입을 만든다
type Ints[const N int] const:
    fields := [N]meta.StructField({name: '', type: void, offset: 0, state_offset: 0})
    for 0..N |i|:
        fields[i] = {name: 'p' + str(i), type: int, offset: 0, state_offset: 0}
    return meta.new_struct(fields, {tuple: true})

print(nfields())
v := Ints[3]{1, 2, 3}
print(v.p2)
```

```
2
3
```

`'p' + str(i)`가 컴파일 타임에 되는 것이 F-269의 수정이다. 전에는 `EvalStr(i)`만 됐다.

같은 함수를 런타임과 `const`로 돌려 간단한 차등 확인도 했다(`cte_diff2.cy`). `-7 / 2`, `-7 % 2`, `1 << 70`, `-8 >> 1`을
더한 값이 두 쪽 모두 `9223372036854775800`이다. 개별 값은 런타임에서 `-3`, `-1`, `0`,
`9223372036854775804`다(`cte_diff.cy`). 마지막 값이 이렇게 나오는 것은 `>>`가 논리 시프트이기 때문이다.

0.5.10에서는 `1 << 70`이 `64`였다. 시프트 양의 아래 6비트만 쓴 값이고, aarch64에서 C의 undefined behavior가 낸
결과다(10장 O-22). 0.5.11이 폭 이상의 시프트를 0으로 정하면서 런타임과 cte를 함께 고쳤다. 두 엔진의 값은 그 앞뒤로 모두
같았다.

### 6.8 전역 초기화 순서

```cy
-- global_init.cy
global a str = foo()
global b str = 'hello'.upper()

fn foo() -> str:
    return b + '!'

print(a)
```

```
CompileError: The initializer of `a` can reach `foo`, which accesses the global `b`. `b` is initialized after `a`.

global_init.cy:2:16:
global a str = foo()
               ^~~~~
```

두 선언의 순서를 바꾼 `global_init_ok.cy`는 `HELLO!`를 찍는다. 이 검사가 들어온 F-88 전에는 위 프로그램이 ReleaseSafe
CLI에서 'integer does not fit in destination type'으로 abort했다(결정 문서 기록).

### 6.9 lazy bodies의 효과

`cyber compile`의 덤프에서 함수 머리(`--N \`fn ...\``)를 셌다.

| 소스 | macOS | Linux | 그중 `@`가 든 이름(macOS) | 0.5.10(macOS) |
|---|---|---|---|---|
| `print(1)` | 137 | 137 | 89 | 111 |
| `use os` + `print(1)` | 205 | 206 | 118 | 168 |

0.5.10보다 26개, 37개 늘었다. lazy bodies가 풀린 것이 아니라, core가 커지며 늘 검사하는 `@` 함수가 는 것이다. 89개
가운데 19개가 `@destruct[T]` 인스턴스다.

Linux 쪽에 하나 더 있는 것은 0.5.10 때와 같은 `fn r16.@init`이다. `os`의 플랫폼별 코드(`#if meta.system()`)가 Linux에서
`r16` 변환을 부른다. 같은 프로그램의 컴파일 결과가 플랫폼에 따라 다른 것은 lazy bodies 때문이 아니라 조건부 컴파일
때문이다. 다만 lazy bodies가 그 차이를 덤프에 드러낸다.

남은 함수의 절반 이상이 `@` 함수인 것은 `needsBody`의 보수적 규칙 때문이다. 이 규칙은 이름으로 찾히는 hook을 늘
검사한다. 이것이 다음 최적화 후보다.

wall time은 macOS에서 20회씩 쟀다. 다른 작업 여럿과 같이 돌아 편차가 크다.

| 대상 | 평균 ± σ | 최솟값 | 메모리 |
|---|---|---|---|
| `print(1)` | 12.1 ms ± 3.0 | 8.9 ms | 9.7 MiB |
| `use os` + `print(1)` | 15.5 ms ± 2.8 | 12.1 ms | 11.2 MiB |
| `cyber compile use_os.cy` | 16.1 ms ± 2.9 | 13.0 ms | 11.4 MiB |

0.5.10 판의 최솟값은 `print(1)`이 6.9 ms · 8.5 MiB, `use os` + `print(1)`이 9.8 ms · 11.1 MiB였다. 이번 값이 더 크지만,
그중 얼마가 기계 부하이고 얼마가 0.5.11 ~ 0.5.13의 변화(함수 수 증가, MIR 단계)인지는 이 측정으로 가를 수 없다. 메모리는
`print(1)`이 1.2 MiB 늘었고 `use os`는 거의 같다. 릴리스 노트가 조용한 기계에서 잰 값은 4.10절에 인용했다. lazy bodies를
끈 비교는 CLI에 끄는 스위치가 없어 하지 않았다.

### 6.10 사용자 코드는 전부 검사한다

```cy
-- unused_body.cy
fn never_called() -> int:
    return 'not an int'

print(1)
```

```
CompileError: Expected type `int`, found `str`.

unused_body.cy:3:12:
    return 'not an int'
           ^~~~~~~~~~~~
```

```cy
-- mods/lib.cy
fn unused() -> int:
    return 'oops'

fn add(a int, b int) -> int:
    return a + b

-- unused_mod.cy
use lib './mods/lib.cy'
print(lib.add(1, 2))
```

```
CompileError: Expected type `int`, found `str`.

mods/lib.cy:2:12:
    return 'oops'
           ^~~~~~
```

Zig였다면 두 프로그램 모두 컴파일된다. `never_called`와 `unused`가 참조되지 않기 때문이다. Cyber의 CLI 로더는 표준
모듈에만 `cl_mod_lazy_bodies`를 부르므로 사용자 모듈의 의미도 그대로다.

### 6.11 move 상태를 앞에서부터 따라가기

```cy
-- forward_move.cy
type Tok:
    s str

fn eat(t Tok) -> int:
    return t.s.len()

fn f(c bool) -> int:
    t := Tok{s: 'abc'}
    if c:
        return eat(move t)
    return t.s.len()        -- 갈래 안의 move는 그 갈래를 떠나지 않으므로 여기서 t는 살아 있다

fn g(c bool) -> int:
    t := Tok{s: 'abc'}
    if c:
        _ = eat(move t)
    return t.s.len()        -- 한 갈래에서 move한 뒤 합류점: 오류 (런타임 drop flag 없음)

print(f(true))
print(g(false))
```

```
CompileError: `t` was moved at 17:22. Borrow it with `&t` or clone it to use it here.

forward_move.cy:18:12:
    return t.s.len()        -- 한 갈래에서 move한 뒤 합류점: 오류 (런타임 drop flag 없음)
           ^
```

`f`는 통과하고 `g`만 거부된다. Rust도 조건부 move 뒤에 변수를 쓰는 `g`를 거부하지만, drop은 drop flag로 처리한다.
Cyber는 합류점에서 변수를 죽은 것으로 두고, move하지 않은 분기의 끝에 소멸을 넣는다(`project_last_use.md` E). 단일 전진
통과에서 분기의 move 상태를 합치는 방식이고, 06장의 주제다.

## 7. 0.4.2 → 0.5.13: 무엇이 왜 바뀌었나

| 릴리스 | 변경 | 근거 |
|---|---|---|
| 0.4.3 ~ 0.4.5 | 지역 변수 257개 등 u8 한계가 호스트 panic이 아니라 컴파일 오류(F-08, `04096230`). cte 복합 대입(F-20, `02f39e67`). overload 정확 일치 우선(F-21, `cf4aa84a`). `try:` / `else \|err\|:`(F-32, `e2998e91`, IR `tryStmt` 삭제). 전역 초기화 순서와 초기화식의 도달 검사(F-88, `426a42a7`, 0.4.5) | `project_compiler_limits.md`, `project_cte_op_assign.md`, `project_overload_exact_match.md`, `project_try_block.md`, `project_global_init_order.md` |
| 0.4.8 | 피연산자 left-to-right 평가 보장(F-98) | `project_eval_order.md` |
| 0.4.17 | `sema.zig` 15,418줄을 주제별 13개 파일로 분할(동작 변화 없음). 암시적 move, 분기 안 move, 버퍼 재사용 | `project_sema_split.md`, `project_last_use.md` |
| 0.4.19 | overload에서 맞지 않는 후보(추론 lambda 본문, `none` · `.red`, 템플릿 불일치)를 건너뜀(`soft_fits`, `soft_ret_fits`) | `docs/releases/0.4.19.md` |
| 0.4.20 | 수 피연산자의 대칭 변환, 컴파일 타임 수 연산을 런타임과 일치(F-196 · F-197 · F-201 · F-206 · F-207) | `project_number_operands.md` |
| 0.4.21 | 모듈 수준 연산자 함수와 양쪽 조회, 모호한 overload 호출은 컴파일 오류(깨지는 변경) | `project_operator_lookup.md`, `project_overload_exact_match.md` 끝 절 |
| 0.4.22 | 템플릿 후보가 있는 호출의 거짓 모호 오류 수정, 후보가 하나인 호출은 모호성 검사 생략 | `docs/releases/0.4.22.md` |
| 0.5.0 | 부호 있는 정수 넘침 panic(cte도 컴파일 오류), lambda 값 복사 캡처(참조형만 캡처하던 제한과 `TODO: Capture non-reference stack variables too.` 삭제) | `project_int_overflow.md`, `project_closure_copy_capture.md` |
| 0.5.9 | 컴파일 타임 평가 고침 F-267 ~ F-272(세그폴트 둘, 깊이 한도 분리, 저장소 재사용, `type X const:` 이름의 의미) | `docs/releases/0.5.9.md`, `project_type_const_members.md` |
| 0.5.10 | 블록 lambda가 `return` 값으로 `U`를 정함, 블록 lambda도 추론 후보에 맞음, `%E!%T`, lazy function bodies, `ArgBorrows` 축소 | `docs/releases/0.5.10.md`, `project_startup_compile_cost.md`, `project_error_sets.md` |
| 0.5.11 | 추론 lambda 결과 타입의 메모(O-19), 호출식 인자의 모호성 검사(O-23), 겹친 overload 호출이 고른 후보의 기억(N-31), cte 단계 · 템플릿 인스턴스 한도(O-20)와 cte 메모리 한도(N-30), 식 · 문장 중첩 256단 한도(N-21), 더 좁은 템플릿 후보 우선, 한 글자 리터럴의 `str` 우선(N-32), 자리 피연산자의 left-to-right 읽기(N-38)와 바깥 호출이 빌린 자리의 `&&` 금지(N-39), 폭 이상 시프트를 두 엔진에서 0으로(O-22), 죽은 IR 코드 여섯 삭제, extern 바인딩을 닿을 때로 미룸 | `docs/releases/0.5.11.md`, `project_compiler_limits.md`, `project_overload_exact_match.md`, `project_eval_order.md` |
| 0.5.12 | 트리 IR → MIR → 바이트코드가 기본 경로(sema와 트리 IR은 그대로, MIR이 못 내리는 함수는 옛 경로로), callee 붙잡기(N-87), 필드 · `p.*` 자리의 포인터를 우변 뒤에 읽기(N-64), lambda가 잡은 `^T` · borrow 지역 변수에 대입하거나 그 변수를 빌리는 것을 sema 오류로(N-85, `setCaptured` 삭제) | `docs/releases/0.5.12.md`, `project_mid_ir.md`, `docs/specs/2026-12-14-mid-ir-plan.md` |
| 0.5.13 | 트리 경로(`bc_gen.zig`)와 `-Dmir` 삭제, 대입 순서를 키 → 우변 → 자리로(N-79, N-64의 첫 수정은 0.5.12), 산술 사슬의 반복 분석(N-128), `!=` 메서드 규칙, `Dyn[T]` · `Any` · trait을 값 자리에 쓰면 선언에서 오류(N-101 · N-102), 클로저가 `fn` · `Func` 자리에 맞지 않을 때 캡처 이름과 쓸 타입을 붙이는 힌트, 실패한 템플릿 확장을 다음 입력에 넘기지 않음(N-131) | `docs/releases/0.5.13.md`, `project_eval_order.md` |

0.4.2 문서가 적은 발견의 지금 상태(실행 · 코드로 다시 확인):

- cte 복합 대입 무시: 고침(6.7절 `acc()`가 두 쪽 모두 60).
- 지역 변수 257개에서 컴파일러 panic: 고침(`04096230`). IR의 지역 변수 번호는 여전히 u8(`LocalVarS.id`,
  `src/sema.zig:47`)이고 한계를 sema가 센다.
- overload 선언 순서 의존: 정확 일치 우선과 모호성 오류로 대부분 닫힘. 호출식 인자는 0.5.11에서 닫혔고, 이항식 · `if` 식
  같은 합성 식, lambda · 블록 인자, 기대 타입 없이는 분석되지 않는 호출식은 아직 순서에 의존한다(6.2절).
- overload 롤백 미완(`TODO: Also remove ...`): 그대로(`undoProbe`, `src/sema_func.zig:1686`). 실제 오동작 사례는 여전히
  찾지 못했다.
- `try ... else err:` 거부: 구현됨(F-32).
- 클로저는 참조형만 캡처: 0.5.0에서 값 복사 캡처로 바뀜.
- `cyber -cc` 실패: C 백엔드 삭제(F-195).
- `ir.visitStmts`의 낡은 방문자, `dce.zig`: 삭제(F-61, `bc169c5b`).
- 'Unreachable statement.' 검사 비활성: 주석으로 남아 있던 검사가 `src/*.zig`에서 사라졌다. 문구는 등록이 주석 처리된
  시험(`src/test/control_flow/unreachable_error.cy`, `behavior_test.zig:1826`)에만 남아 있고, `return` 뒤의 문장은
  여전히 오류 없이 컴파일된다(실행 확인).
- generator `g.next().?`의 쓰레기 값: 07장 소관.

## 8. 열린 문제 · 건전성 구멍 · 미완 지점

연구 과제로 적는다. 각 항목에 지금의 근거를 붙였다.

1. cte를 바이트코드 VM 위에서 돌릴 수 있는가. Zig(ZIR 해석)와 rustc(MIR 인터프리터)는 한 의미 엔진으로 런타임과의 일치를
   구조적으로 얻는다. Cyber에서 cte는 sema 도중에 불리고(템플릿 인자, 타입 식, `case` 조건), 그 시점에는 해당 함수의
   바이트코드가 없다. 길은 둘이다. (a) 컴파일 타임에 부를 함수를 먼저 sema하고 bc_gen해 VM으로 실행한다. 이 길은 함수
   단위의 재귀적 컴파일이 필요하고 lazy bodies의 reached 모델과 엮인다. (b) cte를 유지하되 차등 테스트를 체계화한다.
   지금의 `ct_op_assign.cy` 방식을 문법 생성기로 넓히는 것이다. 4.8절의 30배 속도 차는 (a)로 얻을 이득이기도 하다.
2. 평가 예산(0.5.11에서 닫힘). 0.5.10까지 cte에는 단계 예산이 없었다(O-20). 지금은 컴파일 하나에 반복과 호출
   1,000,000번, 템플릿 인스턴스 50,000개, cte 메모리 한도가 있다(4.8절, 6.7절 `cte_budget.cy`). 남은 질문은 셋이다.
   첫째, 한도가 컴파일 하나에 고정이고 호스트가 줄이거나 늘릴 수 없다. 런타임의 fuel처럼 호스트가 정하는 값이 아니다.
   둘째, 내장 함수 하나가 오래 걸리는 것은 세지 않는다. 셋째, `cl_vm_interrupt`가 컴파일 중에도 듣는지는 이 장에서
   여전히 확인하지 못했다.
3. 단일 전진 통과의 분석 상한. IR 위 liveness가 있으면 받아들일 수 있는 프로그램이 있다. 반복문 안의 borrow가 다음
   반복에서 쓰이지 않는 경우, 조건부 사용 뒤의 borrow, 텍스트 스캔이 이름 언급을 과대 계산하는 경우다. 마지막 것은
   `project_borrow_model.md` "비어휘적 수명"이 안전한 쪽이라고 적은 근사다. 0.5.11부터 주석과 문자열의 글자 부분은 빼고
   센다(`sema_borrow.codeText`, 10장 S-5). 철자가 같은 리터럴 필드 이름(`P{elem: 5}`)은 여전히 언급으로 센다. 0.5.12의
   MIR은 CFG와 지역 변수의 lifetime을 이미 계산하므로 그 위에 검사를 얹을 재료는 생겼다. 그러나 MIR은 sema 뒤에, 그것도
   닿은 함수에만 만들어진다. sema가 borrow 계수를 보며 내리는 결정(버퍼 재사용, 암시적 move)은 그보다 앞선다. 계획
   3단계는 MIR 위의 데이터 흐름으로 move와 drop을 정리하는데, 검사까지 옮길지는 정해지지
   않았다(`docs/specs/2026-12-14-mid-ir-plan.md` 4 · 7절). 역으로 지금 구조에서 IR 분석 없이 더 밀 수 있는 한계가
   어디인지도 열려 있다. 블록 단위의 요약을 sema가 거꾸로 전파하는 것이 한 예다.
4. 투기적 분석의 되돌리기 완전성. `tryRtOverload`와 `undoProbe`가 되돌리는 것은 지역 변수, 문장 꼬리, move, borrow 대출,
   전역 변수 꺼내기, 런타임 exclusivity 기록, cte 단계 수다. 되돌리지 않는 것은 arena의 식 노드,
   `FuncInfo.reached`(S-9), 참조 기록(`record_refs`, LSP), 템플릿 인스턴스 캐시, 평가 순서 대기열의 일부(`seqValidate`가
   처리)다. 이것들이 각각 "결과를 바꾸지 않는 부작용"이라는 주장은 코드 판독으로만 닫혀 있다. 0.5.10 뒤로 되돌릴 목록에
   둘이 늘었다. 런타임 exclusivity 기록(`sema_alias.resetStmt` · `dropHolds`)과 cte 단계 수(`ct_eval_steps`)다. 이
   사실은 목록이 닫힌 열거가 아님을 보여 준다. sema에 새 부수 상태를 더할 때마다 되돌리기에도 더해야 하고, 빠뜨리면
   버려진 후보의 흔적이 남는다. 0.5.11이 더한 두 메모(`overload_picked`, `infer_ret_memo`)에는 반대 방향의 위험이 있다.
   키가 구별하지 못하는 문맥에서 다른 결과를 재사용하면 조용한 오답이다. 키에 ct 블록 세대와 resolve 문맥이 들어간 것은
   리뷰가 그런 경우를 찾았기 때문이다(`project_overload_exact_match.md`).
5. 추론 lambda의 비용(0.5.11에서 지수가 닫힘, O-19). 깊이 d의 검사 횟수가 2^(d+1) − 2에서 d(d + 3)/2가 됐다(6.6절). 남은
   것은 부모 overload 후보마다 매개변수 타입이 달라지는 추론 lambda가 겹치는 경우다. 이때는 본문이 정말로 달라 메모가
   맞지 않는다(결정 문서의 기록으로 7겹 8.6초). 값싼 인자를 lambda보다 먼저 맞춰 후보를 거르는 길이 결정 문서에 적혀
   있다.
6. overload의 남은 순서 의존. 호출식 인자는 닫혔다. 이항식 · `if` 식 같은 합성 식과 lambda · 블록 인자에서는 2단계가
   여전히 선언 순서다(6.2절 `overload_hole3.cy`, O-23의 남은 범위). 호출식에는 "기대 타입 없이 한 번 분석해 그 타입으로
   후보를 견준다"를 썼다. 이것을 모든 식으로 넓히면 닫히지만, 리터럴이 섞인 식은 기대 타입에 따라 타입이 달라지므로 그
   분석 결과가 실제 매칭과 다를 수 있다. 인자를 먼저, 후보를 나중에 보는 구조로 가면 lambda와 리터럴의 기대 타입
   전파(4.4의 (4))를 잃는다. C++과 Swift가 각자 다른 대가로 푼 문제다.
7. lazy bodies의 reachability 완전성. IR이 이름을 대지 않는 참조 셋(vtable, `@` hook, 템플릿 인스턴스)을 열거로
   처리한다. 새 참조 경로가 생기면 본문 없는 함수를 부를 수 있다. 호스트가 이름으로 스크립트 함수를 찾는 API나, 반사로
   함수 값을 얻는 `meta` 기능이 그런 예다. 결정 문서는 "임베딩 API의 이름 조회"와 "`meta`의 반사"를 위험으로 꼽았다. 이
   장에서는 그런 경로를 찾지 못했고, 찾지 못했다는 것 이상을 말할 수 없다. 0.5.11이 같은 표시를 extern 바인딩에도 쓰기
   시작해 판정 하나에 기대는 것이 둘로 늘었다. 이 검증을 구조로 바꾸는 방법(예: 코드 생성이 본문 없는 함수를 참조하면
   내부 오류)이 있는지가 질문이다.
8. left-to-right 인자 확정이 만드는 API 모양. lambda는 그 매개변수 타입을 묶는 인자 뒤에 와야 한다(6.3절). Swift처럼 식
   전체를 풀거나, "lambda 인자는 마지막에 분석"하는 지연 확정을 들이면 이 제약이 풀린다. 지연 확정은 C#의 type
   inference가 lambda의 입력 타입이 고정될 때까지 그 인자를 미루는 것과 같은 국소 지연이다. 다만 평가 순서 보장(4.7)과
   분석 순서의 분리가 필요하다. 지금은 왼쪽 피연산자가 정수 리터럴인 경우(4.6)를 빼면 분석 순서와 평가 순서가 같다.
9. 오류 복구의 단위. 복구 모드는 실패한 문장을 빼고 본문을 다시 검사해 한 본문의 다음 오류도 보고한다(4.12, 본문당 최대
   10번). 그러나 CLI와 보통의 임베딩 eval은 복구 모드가 아니라 첫 오류에서 멈춘다. 그래서 에이전트에게 오류를 돌려줄
   때는 여전히 한 번에 하나씩 고치게 만든다. 복구 모드의 비용은 오류 수 × 본문 재검사다. 또 건너뛴 문장 뒤의 sema
   상태(move 표시, borrow 계수)는 그 문장이 없었던 프로그램의 것이다. 그래서 뒤따르는 오류가 원래 프로그램의 오류와
   같다는 보장이 없다.
10. 문서와 코드의 불일치(대부분 닫힘). `ir.zig` 상단 주석과 생성되지 않던 IR 코드 여섯은 0.5.11 ~ 0.5.13에
    정리됐다(4.11). 남은 것은 작은 둘이다. `ExprResultType.pinned_borrow`는 선언만 있고 쓰는 곳이
    없다(`src/sema.zig:532`). 'Unreachable statement.' 시험은 등록이 주석 처리된 채 남아 있다.

## 9. 이해도 확인 Q&A

### Q1. Cyber의 sema를 "bidirectional type checker"라고 부르면 무엇이 틀리는가?

A: 기대 타입을 내려보내는 통로(`Cstr.target_t`)는 있다. check 모드에서만 타입이 정해지는 형태(`none`, `.name`, `{...}`,
추론 lambda, 정수 리터럴의 폭)도 있다. 그러나 모드가 값으로 존재하지 않는다. 대부분의 형태는 기대 타입을 무시하고 합성한
뒤 `checkExprCstr`(`src/sema_expr.zig:951`) 한 곳에서 비교하고 변환한다. 이항 산술은 결과의 기대 타입을 힌트로만 넘기고,
숫자 리터럴만 그것을 따른다(`var h float = i / 2`는 3.0, `7 / 2`는 3.5).

따라서 규칙 체계로서의 bidirectional typing이 아니다. 호출 지점의 국소 타입 인자 추론과 기대 타입 힌트로 이뤄진, 넓은
뜻의 local type inference다. Pierce–Turner의 알고리즘과도 같지 않다. 제약을 모아 풀지 않고 왼쪽부터 묶으며, subtyping이
아니라 coercion 표를 쓴다.

### Q2. 템플릿 인자 추론이 unification이 아니라는 것은 프로그램에서 어떻게 드러나는가?

A: 인자 순서가 결과를 바꾸는 것으로 드러난다. `%T`는 선언 자리 하나에서만 묶인다. 두 번 쓰면 'The template parameter `T`
is already declared. ...'다. 뒤의 `T` 인자는 묶인 타입으로의 변환 검사를 받는다. 그래서 `fn pair(a %T, b T)`에서
`pair(1.5, 2)`는 통과하고 `pair(2, 1.5)`는 'Expected type `int`, found `float`.'다(4.5절). 별칭이 펼쳐져 같은 `%T`가 두
번 나올 때도 첫 출현이 이긴다(`inferCtArgs`의 `hasCtParam` 분기, `src/sema_func.zig:3216`). lambda처럼 타입을 스스로
내지 못하는 인자는 타입을 묶는 인자 뒤에 와야 한다('Cannot infer the template parameter `T` from the lambda ...').

HM이라면 두 출현을 같은 변수로 놓고 모든 제약을 모은 뒤 풀어 순서와 무관했을 것이다. 대신 Cyber는 암시적 변환과
overload를 같은 틀 안에 둘 수 있다.

### Q3. 단일 전진 통과인데 lambda 본문을 두 번 검사하는 이유와 그 대가는?

A: 결과 타입을 추론하는 lambda는 본문을 보기 전에는 시그니처가 없다. 시그니처 없이는 `return`의 값 검사, `!`의 전파,
소멸 문장을 만들 수 없다. 그래서 첫 검사는 타입만 적고(`noteInferRetValue`), proc을 버린 뒤 정한 시그니처로 다시
검사한다.

대가는 재검사 비용과, 되돌리기가 덮지 않는 부작용(첫 검사가 남긴 `reached` 표시)이다. 0.5.10까지는 그 비용이 중첩에
지수였고(2^(d+1) − 2), 0.5.11이 문맥별 메모로 d(d + 3)/2로 줄였다(6.6절). 이것은 "통과는 하나지만 국소적으로 투기한다"는
Cyber sema의 일반 패턴의 한 예다. overload 후보 시도, 모호성 probe, 복합 대입의 `holdOperand`가 같은 패턴이다.

### Q4. 모호한 overload 호출을 오류로 만든 규칙에서, 0.5.10은 왜 호출식 인자를 건너뛰었고 0.5.11은 어떻게 닫았는가? 아직 건너뛰는 것은?

A: 모호성 검사는 모든 후보를 probe로 맞춰 보고 되돌린다. 호출식 · lambda · 블록 인자는 후보마다 다시 분석된다. 그 분석은
템플릿 인스턴스를 만들거나 문장을 끌어올리는 등 되돌리기 어려운 흔적을 남길 수 있어 probe하지 않았다(`isProbeSafeArg`).
그래서 `h(get())`이 선언 순서에 따라 `option`과 `result`로 갈렸다.

0.5.11은 호출식의 타입이 대개 매개변수에 따라 달라지지 않는다는 점을 썼다. 기대 타입 없이 한 번만 분석하고 후보마다 그
결과가 맞는지만 본다(`checkAmbiguousCallArgs`). 여전히 건너뛰는 것은 lambda · 블록, 이항식 · `if` 식 같은 합성 식, 기대
타입 없이는 분석되지 않는 호출식이다. 6.2절의 `h(get() + 1)`은 지금도 선언 순서를 따른다.

### Q5. lazy function bodies가 사용자 코드에는 적용되지 않는 이유는? Zig와 무엇이 다른가?

A: 사용자에게 보이는 의미를 바꾸지 않기 위해서다. Zig는 참조되지 않은 선언을 분석하지 않고, 이것이 언어 의미다. 그래서
쓰지 않는 함수의 타입 오류가 숨는다. Cyber는 대상을 core · 표준 모듈과 호스트가 표시한 모듈로 제한한다. 그 본문 전체는
오류 복구 모드의 테스트로 따로 지킨다(`project_startup_compile_cost.md`). 시작 비용의 대부분이 표준 라이브러리에서
오므로 이득은 거의 그대로 얻는다(`use os` + `print(1)` 17.8 ms → 9.8 ms). 사용자 파일과 사용자 모듈의 부르지 않는 함수
오류가 보고된다는 것은 6.10절이 확인한다.

### Q6. lazy bodies의 "닿음" 판정을 IR 생성자(`ir.Buffer.newExpr`)에 둔 것의 장단점은?

A: 장점은 완전성의 논거가 단순해진다는 것이다. 함수를 가리키는 IR은 모두 `newExpr`를 지나거나, `.release`의 소멸자
함수라면 `newStmt`를 지나므로(4.10절), "IR이 이름을 대는 참조"는 하나도 빠지지 않는다. 남는 것은 IR 밖의 참조(vtable,
이름으로 찾는 hook, 인스턴스)뿐이고 코드가 그것을 열거해 처리한다.

단점은 투기적 분석과의 상호작용이다. 버려진 overload 후보나 lambda 첫 검사가 만든 IR도 reached를 켜서, 실제로 쓰이지
않는 본문이 컴파일된다. 건전성 쪽(과대 근사)이라 허용되는 오차다.

### Q7. cte와 런타임의 의미 일치를 어떻게 보장하는가? 그 방법의 한계는?

A: 구조가 아니라 규칙과 테스트로 보장한다. 0.4.20의 규칙은 "런타임과 같은 값, 런타임이 panic하는 자리는 같은 문구의
컴파일 오류"다. 회귀 테스트는 같은 함수를 런타임과 `const`로 실행해 비교한다(`meta/ct_op_assign.cy`).

한계는 언어가 두 번 구현되어 있다는 사실 그 자체다. 새 문장이나 연산이 sema에 들어올 때 cte가 따라가지 않으면 지원하지
않는다는 오류가 나거나 다른 값이 나온다. 앞쪽은 덜 나쁘고, F-20 · F-197 같은 뒤쪽은 나쁘다. 지금도 `while`, 문자열 보간,
lambda가 cte에 없다(6.7절). 0.5.11의 시프트 수정(O-22)은 두 엔진을 한 커밋 묶음에서 같이 고쳐야 했던 예다. 자원 한도도
VM의 fuel과 따로 cte의 단계 한도를 한 번 더 구현해야 했다.

### Q8. 트리형 IR에서 left-to-right 평가를 보장하는 비용은 어디서 드는가?

A: 식을 분석하다 문장이 끌어올려지거나, 뒤 피연산자의 호출이 앞에서 읽을 자리를 바꿀 수 있을 때만 든다. 그때
`seqFlush`나 `seqSettle`이 대기 중인 앞 피연산자를 숨은 지역 변수 `_seq`에 먼저 계산한다. 상수와 borrow는 등록하지
않는다. 지역 변수 읽기와 자리 식은 뒤의 호출이 그 자리를 바꿀 수 있을 때만 먼저 계산한다(0.5.11, N-38). 그래서 대부분의
식은 IR이 그대로다. 비용은 지역 변수 하나와 레지스터 하나(04장)다.

진짜 비용은 구현 복잡도다. 경계 조건(오버로드 실패 뒤 `_seq` 복구, lambda 인자 앞의 방출, 지역 예약 경로의 제외)을 sema
곳곳에서 지켜야 한다. 0.5.11 ~ 0.5.13은 그 경계 넷(자리 피연산자, 수신자 borrow, callee, 대입의 받는 자리)을 하나씩
메웠고, 그 가운데 적어도 둘은 use-after-free였다(4.7절의 표).

### Q9. 전역 초기화 검사가 "도달 가능성"으로 판정하는 것이 왜 정적 검사로서 적절하고, 어디서 과하게 거부하는가?

A: 런타임 플래그는 모든 전역 변수 접근에 비용을 붙이고, 초기화식의 함수 호출 금지는 매뉴얼 예제를 깨뜨린다. 호출 그래프
도달은 sema가 이미 지나가며 적는 정보(`recordGlobal`, `recordCall`, `recordIndirectCall`)로 계산되어 추가 통과가 거의
필요 없다.

과하게 거부하는 곳은 둘이다. (1) 실행되지 않는 분기의 접근도 접근으로 본다. (2) 간접 호출이 하나라도 있으면 값으로 쓰인
모든 함수와 모든 trait 구현으로 번지는 근사를 쓴다. 대처는 선언 순서이고, 오류 문구가 두 전역 변수와 경유 함수를 짚는다.

### Q10. 단일 통과 구조를 유지하면서 non-lexical borrow 종료의 정밀도를 올리려면 무엇을 바꿔야 하는가?

A: 지금은 borrow의 끝을 소스 텍스트의 마지막 이름 언급 문장으로 근사한다(`lastNamingStmt`). 주석과 문자열의 글자 부분은
0.5.11부터 빼고 본다. 정밀도를 올리는 길은 둘이다.

(1) IR을 만든 뒤 그 위에서 liveness를 계산하는 두 번째 통과를 들인다(Rust의 길). 그러면 borrow checking이 IR 생성과
분리되어야 한다. 지금 sema가 borrow 계수를 보며 내리는 결정(예: 버퍼 재사용, 암시적 move)도 그 결과를 기다려야 한다.

(2) sema 안에서 블록 단위의 "이 블록 안에서 이름이 쓰이는가" 요약을 AST에서 미리 계산한다. 텍스트 스캔을 AST 스캔으로
바꾸면 리터럴 필드 이름처럼 철자만 같은 언급을 빼는 정밀도를 얻는다. 그러나 반복문의 다음 반복 같은 제어 흐름 정보는
여전히 없다.

## 10. 참고

논문 · 표준 · 언어 문서:

- R. Hindley, "The Principal Type-Scheme of an Object in Combinatory Logic", Transactions of the AMS 146, 1969.
- R. Milner, "A Theory of Type Polymorphism in Programming", Journal of Computer and System Sciences 17, 1978.
- L. Damas, R. Milner, "Principal Type-Schemes for Functional Programs", POPL 1982.
- J. A. Robinson, "A Machine-Oriented Logic Based on the Resolution Principle", Journal of the ACM 12(1), 1965.
- B. C. Pierce, D. N. Turner, "Local Type Inference", POPL 1998; ACM TOPLAS 22(1), 2000.
- J. Dunfield, N. Krishnaswami, "Bidirectional Typing", ACM Computing Surveys 54(5), 2021.
- M. Odersky, C. Zenger, M. Zenger, "Colored Local Type Inference", POPL 2001.
- P. Wadler, S. Blott, "How to Make Ad-hoc Polymorphism Less Ad Hoc", POPL 1989.
- S. Dolan, A. Mycroft, "Polymorphism, Subtyping, and Type Inference in MLsub", POPL 2017.
- J. B. Wells, "Typability and Type Checking in the Second-Order λ-Calculus Are Equivalent and Undecidable", LICS 1994.
- Y. Futamura, "Partial Evaluation of Computation Process: An Approach to a Compiler-Compiler", Systems, Computers,
  Controls 2(5), 1971 (Higher-Order and Symbolic Computation 12(4), 1999 재수록).
- N. D. Jones, C. K. Gomard, P. Sestoft, Partial Evaluation and Automatic Program Generation, Prentice Hall, 1993.
- W. Taha, T. Sheard, "Multi-Stage Programming with Explicit Annotations", PEPM 1997.
- G. Dos Reis, B. Stroustrup, J. Maurer, "Generalized Constant Expressions, Revision 5", WG21 N2235, 2007-04-17.
- J. Bezanson, A. Edelman, S. Karpinski, V. B. Shah, "Julia: A Fresh Approach to Numerical Computing", SIAM Review
  59(1), 2017.
- W. M. McKeeman, "Differential Testing for Software", Digital Technical Journal 10(1), 1998.
- ISO C++ 표준 [over.match], [over.match.best], [over.ics.rank], [temp.func.order]; G. Dos Reis, H. Sutter, J. Caves,
  "Refining Expression Evaluation Order for Idiomatic C++", WG21 P0145R3, 2016.
- Rust RFC 1211 "MIR"; Rust RFC 2094 "Non-lexical lifetimes"; rustc-dev-guide "Queries: demand-driven compilation".
- Zig Language Reference "comptime", `@setEvalBranchQuota`(기본 1000은 컴파일러 소스 `Sema.zig`의
  `default_branch_quota`와 진단 문구로 확인).
- Clang User's Manual `-fconstexpr-steps`(기본 1,048,576); GCC Manual "C++ Dialect Options" `-fconstexpr-loop-limit` ·
  `-fconstexpr-ops-limit`; rustc lint `long_running_const_eval`.
- Go `src/cmd/compile/README.md`(컴파일 단계: escape analysis는 IR 위의 middle end).
- T. Verwaest, M. Hölttä, "Blazingly fast parsing, part 2: lazy parsing", V8 blog, 2019 (https://v8.dev/blog/preparser).
- N. Wirth, Compiler Construction, Addison-Wesley, 1996(Oberon-0 단일 통과 컴파일러).

저장소:

- 결정: `docs/decisions/project_sema_split.md`, `project_overload_exact_match.md`, `project_operator_lookup.md`,
  `project_number_operands.md`, `project_eval_order.md`, `project_cte_op_assign.md`, `project_ct_eval_loop_result.md`,
  `project_type_const_members.md`, `project_global_init_order.md`, `project_startup_compile_cost.md`,
  `project_last_use.md`, `project_borrow_model.md`, `project_compiler_limits.md`, `project_error_sets.md`,
  `project_mid_ir.md`, `project_program_deinit_order.md`. 계획: `docs/specs/2026-12-14-mid-ir-plan.md`.
- 릴리스: `docs/releases/0.4.17.md`, `0.4.19.md` ~ `0.4.22.md`, `0.5.9.md` ~ `0.5.13.md`.
- 매뉴얼: `docs/docs.md` "Function overloading", "Inferred lambdas", "Compile-time execution", "Checking bodies on
  use.".
- 소스: `src/sema*.zig`, `src/cte.zig`, `src/ct_inline.zig`, `src/ir.zig`, `src/compiler.zig`, `src/global_init.zig`,
  `src/codegen.zig`, `src/mir_lower.zig`(트리 IR의 소비자).
- 관련 장: [02 심볼과 타입](02-symbols-and-types.md)(템플릿 확장, `type X const:`), [04 바이트코드
  생성](04-bytecode-gen.md)(IR 소비, 레지스터), [06 ownership · borrow](06-memory-ownership.md)(move · borrow · 문장
  단위 borrow 종료), [07 코루틴](07-coroutines-concurrency.md)(`yield`, `suspend_`, `fiber_resume`), [11 설계 원칙
  검토](11-design-principles-review.md)(Julia 검토 3.4).
