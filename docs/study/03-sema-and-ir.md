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

> 기준: Cyber 0.5.10, 커밋 `c2e4dbd0`("Release 0.5.10"). 줄 번호는 모두 이 커밋 기준이다.
> 대상 소스: `src/sema.zig`와 주제별 `src/sema_*.zig` 18개 파일(합계 25,584줄), `src/cte.zig`(3,204줄), `src/ct_inline.zig`(483줄), `src/ir.zig`(950줄), `src/compiler.zig`(지휘 부분), `src/global_init.zig`, `src/chunk.zig`(컨텍스트 필드).
> 선행: [01 파이프라인과 프런트엔드](01-pipeline-front-end.md), [02 심볼과 타입](02-symbols-and-types.md). 후행: [04 바이트코드 생성](04-bytecode-gen.md), [06 ownership · borrow](06-memory-ownership.md).
> 실험 환경: `c2e4dbd0`에서 ReleaseSafe로 빌드한 macOS aarch64 CLI와 Linux aarch64(musl, 정적) CLI(alpine 컨테이너). IR 로그(`-v`)는 같은 커밋의 소스를 따로 풀어 `-Dtrace=true -Doptimize=ReleaseSafe`로 빌드한 macOS CLI(이하 trace CLI)로 얻었다. 예제 파일은 저장소 밖(작업용 scratchpad의 `ex/03/`)에 두었고, 출력의 절대 경로는 파일 이름만 남겼다. 시간 측정은 Apple M1 Max, `hyperfine -N`이고 같은 기계에서 다른 작업이 돌고 있어 평균의 편차가 크다. 최솟값을 함께 적는다.
> 표기: "실행 확인"은 두 바이너리로 돌려 본 것, "코드 판독"은 소스만 읽고 판단한 것이다.

## 1. 한줄 요약

sema는 AST를 한 번 앞에서 뒤로 훑으면서 이름 해석, 타입 검사, 암시적 변환, overload resolution, 템플릿 인스턴스화, 평가 순서 고정, ownership 연산(복사 · move · 소멸) 삽입, borrow checking을 한꺼번에 하고, 그 결과를 의미가 모두 결정된 트리형 IR로 내놓는다. 이 단일 전진 통과(single forward pass)는 역방향 dataflow를 포기한 대가로 단순함과 시작 속도를 얻었고, 통과 안에서 국소적으로 "해 보고 되돌리는"(speculate-and-undo) 재분석으로 overload와 lambda 추론을 푼다. 컴파일 타임 평가기 cte는 바이트코드 VM과 별개인 AST 인터프리터이고, 0.5.10부터 core와 표준 모듈의 함수 본문은 IR이 처음 가리킬 때만 검사 · 생성된다(lazy function bodies).

## 2. 이 장이 다루는 설계 문제

정적 타입 언어의 중간 단계는 다섯 가지 질문에 답해야 한다. 각 질문에 주류 언어들이 고른 메커니즘을 먼저 놓고, Cyber의 답은 3 · 4절에서 본다.

1. 통과 구조. 타입 검사, ownership 연산 삽입, IR 생성을 몇 번의 통과로 나누는가. Rust는 AST(macro 확장과 이름 해석) → HIR(타입 검사) → THIR → MIR(CFG)로 낮추고 borrow check를 MIR 위의 dataflow로 한다. Swift는 SIL을 만든 뒤 OSSA(ownership SSA) 위에서 ownership을 검증한다. Go는 타입 검사(`types2`) 뒤 트리형 IR 위의 middle end에서 escape analysis를 하고 그다음에 SSA로 낮춘다(`cmd/compile/README.md`). 통과를 나누면 역방향 분석(liveness)과 fixpoint 계산을 쓸 수 있다. 하나로 묶으면 그 둘을 잃는 대신 중간 표현을 하나 덜 만든다.
2. 타입 정보의 방향. 식의 타입을 아래에서 위로만 합성하는가, 위에서 기대 타입을 내려보내는가, 제약을 모아 한꺼번에 푸는가(unification). OCaml · Haskell은 Hindley–Milner의 전역 unification, Swift는 식 단위 constraint solver, Scala · TypeScript · Kotlin · C#은 local type inference와 bidirectional checking 계열이다.
3. overload resolution. 같은 이름의 후보 가운데 무엇을 고르는가, 둘이 맞으면 오류인가 순서인가. C++은 implicit conversion sequence의 순위표, Julia는 가장 구체적인 메서드와 ambiguity 오류, Rust는 ad-hoc overloading 자체를 두지 않고 trait로 대신한다.
4. 컴파일 타임 평가. 컴파일러 안에서 사용자 코드를 실행할 때 런타임과 의미가 어긋나지 않게 하는 방법과, 끝나지 않는 평가를 막는 방법.
5. 시작 비용. 표준 라이브러리를 매 실행마다 소스에서 컴파일하는 스크립트 언어에서, 쓰지 않는 코드의 컴파일 비용을 어떻게 없애는가. JS 엔진의 lazy parsing, Zig의 참조된 선언만 분석, rustc의 query system이 각기 다른 답이다.

Cyber의 용도(스크립트 CLI, LLM 에이전트가 쓰는 실행 언어, `docs/decisions/project_direction.md` "용도")는 4와 5에 무게를 싣는다. 짧은 스크립트를 자주 돌리므로 컴파일 시간이 실행 시간과 같은 급의 지표다.

## 3. 이론적 배경과 계보

### 3.1 통과 구조: 단일 통과 컴파일러와 IR 위의 ownership 검사

단일 통과 컴파일은 Wirth의 Pascal · Oberon 컴파일러 전통이다. 원래 목적은 기억 장치가 작은 기계에서 소스를 한 번 읽고 바로 코드를 내는 것이었고, 선언이 사용보다 앞서야 한다는 언어 규칙(`forward` 선언)이 그 대가였다. Rust는 반대 쪽 끝에 있다. MIR(mid-level IR, Rust RFC 1211, 2015)은 타입 검사가 끝난 프로그램을 CFG 형태로 낮춘 IR이고, borrow checker와 NLL(non-lexical lifetimes, Rust RFC 2094, 2017: lifetime을 렉시컬 블록이 아니라 MIR CFG 위의 liveness로 계산하는 방식)이 그 위에서 돈다. Swift의 SIL과 OSSA도 같은 쪽이다.

Cyber는 앞쪽이다. 단, Wirth식 "소스를 한 번 읽기"가 아니다. 01 · 02장이 본 대로 선언은 먼저 모두 예약 · 해석(`reserveChunkSyms`, `resolveChunkSyms`)되므로 이름의 전방 참조는 자유롭다. 단일 통과는 함수 본문 단위의 이야기다. sema가 본문을 앞에서 뒤로 한 번 읽으며 트리형 IR을 만들고, 그 IR에 copy · move · destruct가 이미 박혀 있다. IR 위에서 다시 도는 분석은 없다. 이 결정은 `docs/decisions/project_last_use.md`의 결정 A("IR 위 역방향 활성 분석: 따로 만들지 않는다")와 `docs/decisions/project_borrow_model.md` "비어휘적 수명"("빌림 검사는 IR을 만들며 함께 돌아 IR 분석의 결과를 쓸 수 없다")에 적혀 있다. 곧 Cyber의 borrow checker는 독립 pass가 아니라 sema 안의 검사이고, 그 귀결이 06장의 문장 단위 non-lexical borrow 종료다. 이름은 NLL에서 왔지만 메커니즘은 다르다: Rust의 NLL은 MIR CFG의 liveness로 region을 줄이지만, Cyber는 sema 단계에서 같은 블록의 문장 소스 텍스트에 이름이 마지막으로 나오는 문장(`sema_stmt.lastNamingStmt`, `src/sema_stmt.zig:167`)에서 borrow를 끊는다.

### 3.2 타입 정보의 방향: Hindley–Milner를 하지 않는 이유와 local type inference

Hindley–Milner는 Hindley(1969, combinatory logic의 principal type-scheme)와 Milner(1978, "A Theory of Type Polymorphism in Programming", ML의 algorithm W)가 각각 보인 결과다. Milner의 논문이 이미 let-polymorphism과 algorithm W, 그 soundness를 담았고, Damas와 Milner(POPL 1982)가 W의 completeness, 곧 W가 principal type-scheme을 낸다는 것을 증명했다. 핵심 연산은 unification(Robinson 1965: 두 항을 같게 만드는 가장 일반적인 치환을 찾는 알고리즘)이고, 주석 없이 프로그램 전체의 principal type을 얻는다. 이 틀은 subtyping, ad-hoc overloading, 암시적 변환과 그대로는 섞이지 않는다. 셋 중 하나를 규칙만 보태 넣으면 principal type이 사라진다. principality를 지키며 넣은 사례는 각각 별도의 장치를 치렀다: overloading은 Haskell의 type class(Wadler & Blott, POPL 1989; 제약을 타입에 싣는 qualified type), subtyping은 MLsub의 algebraic subtyping(Dolan & Mycroft, POPL 2017)이다. 또 HM의 결정 가능성은 prenex(rank-1) polymorphism에 묶여 있다. System F 전체의 타입 추론은 결정 불가능하다(Wells 1994).

Pierce와 Turner의 local type inference(POPL 1998; TOPLAS 22(1), 2000)는 그 대안이다. 대상은 subtyping과 impredicative polymorphism을 함께 가진 언어(System F<: 계열)이고, 완전한 추론을 포기한 partial type inference다. "local"은 빠진 주석을 구문 트리의 인접 노드에서 온 정보만으로 복원하고 unification 변수 같은 장거리 제약을 쓰지 않는다는 뜻이다. 방법은 둘이다: (1) local type argument synthesis: polymorphic 함수 적용 하나에서 모든 인자의 타입이 내는 subtype 제약을 모아 국소 constraint solver로 타입 인자를 정한다. (2) 기대 타입을 바깥 적용 노드에서 아래로 흘려 lambda의 매개변수 주석을 채운다. 두 번째가 bidirectional type checking이다. 판단을 synthesize(식에서 타입을 뽑음)와 check(주어진 타입에 맞는지 봄) 두 모드로 나눈다. Dunfield와 Krishnaswami의 서베이("Bidirectional Typing", ACM Computing Surveys 54(5), 2021)가 이 계보를 정리했고, 도입 형태(lambda, 빈 리터럴)의 주 판단은 check, 제거 형태(호출, 변수)의 주 판단은 synthesize로 두는 설계 지침(서베이가 Pfenning recipe라 부르는 것)과 규칙의 mode-correctness를 기준으로 세운다. Pierce–Turner의 두 방법은 한 적용에서 서로를 돕지 못한다. 타입 인자와 lambda 매개변수 주석이 함께 빠진 `map(xs, fun x -> ...)` 꼴이 그들이 남긴 어려운 경우이고, Scala의 colored local type inference(Odersky · Zenger · Zenger, POPL 2001)와 C#의 단계적 추론(lambda의 입력 타입이 고정된 뒤에 그 결과 타입에서 추론)이 이 자리를 메웠다. Scala, C#, Kotlin, TypeScript의 contextual typing이 실무 계열이다.

Cyber는 HM을 하지 않는다. 함수 시그니처는 항상 적어야 하고(반환 타입 추론은 lambda에만 있다), 지역 변수는 초기값의 합성 타입을 그대로 받는다. 이유는 코드로 드러난다. Cyber에는 암시적 변환 표(`sema_lit.semaFitTarget`, `src/sema_lit.zig:321`), 선언 순서와 정확 일치에 기대는 overload, 정수 리터럴의 폭 추론이 있다. 이 셋은 모두 "기대 타입을 알고 나서 한 번에 결정"하는 구조를 요구하고, unification 변수를 들고 다니다 나중에 푸는 구조와 맞지 않는다. 템플릿 인자 추론도 unification이 아니라 단방향 패턴 매칭이다(4.5절).

Cyber가 bidirectional인지는 4.3절에서 코드로 판정한다. 결론을 미리 말하면: 기대 타입을 내려보내는 통로(`sema.Cstr.target_t`)와 그것 없이는 타입이 정해지지 않는 형태(`none`, `.name`, `{...}`, 추론 lambda)가 있어 구조는 bidirectional 계열이지만, 모드가 명시적이지 않고 대부분의 형태는 "합성한 뒤 기대 타입과 비교 · 변환"하는 방식이다. 넓은 뜻의 local type inference(인접 노드의 정보만 쓰고 unification 변수를 들고 다니지 않음)에 속하고, Dunfield–Krishnaswami가 말하는 mode-correct한 규칙 체계라고 부르기는 어렵다. Pierce–Turner의 알고리즘 그대로도 아니다. 그들의 type argument synthesis는 한 적용의 모든 인자에서 제약을 모아 푸는데, Cyber는 인자를 왼쪽부터 보며 처음 만난 자리에서 묶고 다시 풀지 않는다(4.5절). 그 덕에 Pierce–Turner가 어려운 경우로 남긴 `map(xs, |x| ...)`가 되고, 그 값으로 인자 순서가 의미를 갖는다.

### 3.3 overload resolution

C++의 overload resolution(ISO C++ [over.match], 순위는 [over.ics.rank])은 후보마다 인자별 implicit conversion sequence를 매기고(정확 일치 > 승격 > 변환 > 사용자 정의 변환), 모든 인자에서 다른 후보보다 나쁘지 않고 한 인자 이상에서 더 나은 후보를 고른다. 그런 후보가 없으면 ambiguity 오류다. 변환 순위가 동률이면 비템플릿 함수가 템플릿 특수화를 이기고, 템플릿끼리는 partial ordering([temp.func.order])으로 더 특수화된 쪽이 이긴다([over.match.best]). Swift는 식 전체를 하나의 constraint system으로 풀어 overload와 리터럴 타입과 클로저 타입을 동시에 정한다. 표현력은 크지만 overload가 많은 연산자 식에서 탐색이 지수로 커져, 컴파일러가 시간 안에 풀지 못했다는 진단을 내고 식을 나누라고 하는 일이 알려져 있다. Julia(Bezanson · Edelman · Karpinski · Shah, "Julia: A Fresh Approach to Numerical Computing", SIAM Review 59(1), 2017)는 런타임 multiple dispatch에서 가장 구체적인 메서드를 고르고, 가장 구체적인 것이 하나로 정해지지 않으면 호출할 때 ambiguity 오류를 낸다. Rust는 ad-hoc overloading이 없고, 메서드 호출은 receiver 타입을 autoderef하며 trait 구현을 찾는 method probing이다.

Cyber는 C++의 순위표 대신 두 단계(정확 일치 → 선언 순서의 변환 일치)를 두고, Julia 검토(`docs/study/11-design-principles-review.md` 3.4 C)를 근거로 "둘이 맞고 어느 쪽도 더 구체적이지 않으면 컴파일 오류"를 0.4.21에 넣었다(`docs/decisions/project_overload_exact_match.md`). "더 구체적"의 정의는 `T`가 `?T` · `!T`보다 좁다는 것 하나뿐이다. 규칙이 C++보다 훨씬 작다.

### 3.4 평가 순서

C와 C++은 피연산자 · 인자의 평가 순서를 정하지 않는다(unspecified). C++17(P0145R3)이 멤버 접근, subscript, shift, 대입(오른쪽 먼저), 호출에서 callee가 인자보다 먼저라는 순서를 정했지만, 함수 인자끼리의 순서와 `a + b`의 두 피연산자 순서는 지금도 unspecified다. Java, C#, JavaScript, Rust는 왼쪽에서 오른쪽을 보장한다. Cyber는 0.4.8에서 left-to-right를 보장했다(`docs/decisions/project_eval_order.md`, F-98). 트리형 IR에서 이 보장이 공짜가 아닌 이유는 4.7절에서 본다.

### 3.5 컴파일 타임 평가

partial evaluation(Futamura, "Partial Evaluation of Computation Process", 1971; Jones · Gomard · Sestoft, Partial Evaluation and Automatic Program Generation, 1993)은 프로그램의 정적 입력을 미리 넣어 특수화하는 일반 이론이고, multi-stage programming(Taha & Sheard, PEPM 1997)은 단계를 문법으로 표시한다. 실용 언어는 "일반 코드를 컴파일러 안에서 실행"하는 좁은 형태를 골랐다: C++11 `constexpr`(Dos Reis · Stroustrup · Maurer, WG21 N2235, 2007), D의 CTFE(compile-time function execution), Zig의 `comptime`.

구현은 두 갈래다. (a) 별도 인터프리터: clang의 constant evaluator(`ExprConstant.cpp`)와 D의 CTFE 인터프리터는 AST를 직접 해석한다. (b) 같은 IR의 재사용: Zig의 Sema는 ZIR을 해석하며 comptime 값과 런타임 코드를 한 엔진에서 다루고, rustc의 const eval은 MIR을 Miri 계열 인터프리터(`rustc_const_eval`)로 실행한다. (b)는 런타임 의미와의 일치를 구조적으로 얻고, (a)는 언어를 두 번 구현하는 비용을 치른다. 두 갈래 모두 끝나지 않는 평가를 막는 예산을 둔다. Zig는 backward branch 수(기본 1000, `@setEvalBranchQuota`로 올림), clang은 평가 단계 수(`-fconstexpr-steps`, 기본 1,048,576), GCC는 루프 반복과 연산 수(`-fconstexpr-loop-limit` 기본 262,144, `-fconstexpr-ops-limit` 기본 33,554,432)를 센다. rustc는 하드 한도 대신 deny-by-default lint `long_running_const_eval`로 오래 도는 평가를 오류로 보고한다.

Cyber의 `cte`는 (a)다(`src/cte.zig`). 4.8절이 그 대가를 F-20 · F-197 · F-267 ~ F-272로 보여 준다.

### 3.6 게으른 분석(lazy analysis)

"참조된 것만 분석한다"는 여러 층에 있다. Zig는 참조되지 않은 선언을 의미 분석하지 않는다. 그래서 쓰지 않는 함수에 타입 오류가 있어도 컴파일되고, 이것은 언어 의미의 일부다. C++은 클래스 템플릿의 멤버 함수를 쓰일 때만 암시적으로 인스턴스화한다. rustc는 query system(demand-driven 계산과 메모이제이션. rust-analyzer가 쓰는 Salsa는 이 설계를 라이브러리로 일반화한 것이고 rustc 자체는 Salsa를 쓰지 않는다)으로 필요한 결과만 계산하고 캐시한다. V8은 함수 본문을 preparser로 훑기만 하고 처음 호출될 때 전부 parse · 컴파일한다(V8 blog, "Blazingly fast parsing, part 2: lazy parsing", Verwaest & Hölttä, 2019). Julia는 메서드를 처음 호출되는 구체 인자 타입으로 그때 컴파일한다(lazy specialization).

Cyber 0.5.10의 lazy function bodies는 이 가운데 가장 좁다. 대상은 core와 표준 모듈(그리고 호스트가 `cl_mod_lazy_bodies`로 표시한 모듈)뿐이고, 판정은 "IR이 함수를 처음 가리켰는가" 하나다. 사용자 코드의 의미는 바뀌지 않는다(4.10절, 6.10절).

### 3.7 이 장에 씌우지 말 것

- "Cyber는 bidirectional type checker다": 모드 enum도 모드별 규칙도 없다(4.3절). "기대 타입 힌트를 내려보내는, 넓은 뜻의 local type inference"가 정확하다. Pierce–Turner의 constraint 기반 type argument synthesis와도 다르다(왼쪽부터 탐욕적으로 묶는다).
- "lazy bodies는 query-based compilation이다": 질의 그래프도 메모이제이션 무효화도 없다. `FuncInfo.reached` 플래그와 worklist(`Compiler.reached_funcs`)를 고정점까지 도는 구조다.
- "템플릿 인자는 unification으로 추론한다": 인자 타입은 언제나 ground type이라 양쪽에 변수가 있는 unification이 아니라 한쪽만 변수를 가진 matching이고, 그것도 `%T`가 선언된 자리에서 한 번 묶고 다시 묶지 않는다(4.5절).
- "cte는 Zig comptime과 같다": Zig는 한 엔진이고 Cyber는 두 엔진이다. Zig는 평가 예산이 있고 Cyber는 없다(4.8절).

## 4. Cyber의 메커니즘

### 4.1 파일 구성과 진입점

0.4.17에서 15,418줄짜리 `sema.zig`를 주제별 파일로 나눴다(`docs/decisions/project_sema_split.md`). 로직은 옮기기만 했고, 다른 파일의 선언은 재수출 별칭 없이 `sema_x.name`으로 부른다. 그 뒤 `sema_err.zig`(error set) · `sema_alias.zig`(`^T` 뒤 별칭의 배타성, 0.5.8)가 더해졌다. 지금 줄 수는 다음과 같다(`wc -l`, `c2e4dbd0`).

| 파일 | 줄 | 내용 |
|---|---|---|
| `sema.zig` | 1,722 | `Local` · `Block` · `Proc` · `ExprResult` · `Cstr` · `StackMark` · `FuncSig`, `Sema` 상태, `sema_program` |
| `sema_expr.zig` | 4,178 | `semaExpr` 계열, `semaExprNoCheck`, 이항 · 단항 · 비교, lambda와 결과 타입 추론 |
| `sema_func.zig` | 2,821 | 호출 매칭, overload resolution, 템플릿 인자 추론 |
| `sema_stmt.zig` | 2,716 | 문장, `return` · `break`, 비어휘적 borrow 종료, `try` · `scope` |
| `sema_type.zig` | 1,957 | 타입 식 해석, `type X const:` |
| `sema_resolve.zig` | 1,667 | 선언 · 템플릿 해소, `ResolveContext`, cte 호출 깊이 |
| `sema_local.zig` | 1,600 | 지역, 블록 · proc push/pop, 함수 본문, `lookupIdent` |
| `sema_borrow.zig` | 1,501 | borrow 계수, exclusive/shared 검사(06장) |
| `sema_call.zig` | 1,257 | `semaCallExpr`, cancel pad, `spawn` |
| `sema_assign.zig` | 971 | 대입, 복합 대입의 자리 고정 |
| `sema_move.zig` | 962 | 평가 순서(`seqPush` · `seqFlush`), `semaOwn` · `semaManage` · move |
| `sema_lit.zig` | 873 | 리터럴, `semaFitTarget`(암시적 변환) |
| `sema_switch.zig` | 784 | `switch` |
| `sema_init.zig` | 749 | 초기화 리터럴 |
| `sema_access.zig` | 706 | 인덱스 · 필드 · 풀기 |
| `sema_err.zig` | 417 | error set 합 · 전파 |
| `sema_hint.zig` | 415 | 오류 문구의 제안(가까운 이름, 다른 언어의 이름 `startsWith` → `starts_with`, 호출 인자 힌트) |
| `sema_alias.zig` | 288 | 호출 사이의 별칭 표시 |

`sema_hint.zig`는 기대 타입(hint)을 전달하는 곳이 아니라 오류 메시지의 제안을 만드는 곳이다. 기대 타입의 통로는 `sema.Cstr`와 `sema_expr.semaExprHint` 계열이다(4.3절).

컴파일 지휘는 `Compiler.compileInner`(`src/compiler.zig:902`)다. sema와 관련된 순서만 추리면 다음과 같다.

```
compileInner                                                    compiler.zig:902
  청크 로드, reserve/resolve (01 · 02장)
  reserve_hidden_func @program_init / @program_deinit 와 emit
  program_ir = sema.sema_program(mainChunk, main_func)           :1072  (recover 모드는 :1064)
      "Generate main first to expand any templates."
  for newChunks: performChunkSema(chunk)                         :1076 → :1253
      @init / @deinit 본문, semaChunkFuncs(c)                    :1324
         c.funcs를 인덱스로 돈다(lambda · 인스턴스가 뒤에 붙는다)
         needsBody(func)가 거짓이면 건너뜀                         :1386  (lazy bodies)
  reports가 있으면 CompileError                                   :1090
  resolveImplFuncs(type) : trait 구현 확인, vtable 대상은 reached   :1097 → :2579
  semaReachedFuncs(main, ...) : 닿은 본문을 고정점까지              :1106 → :1406
  global_init.check(self) : 전역 초기화식의 도달 검사(F-88)         :1109
  bcgen.genAll(self)                                             :1119
```

### 4.2 단일 전진 통과: 무엇을 한 번에 하는가, 그리고 국소적 투기

`sema_stmt.semaStmt`(`src/sema_stmt.zig:234`)와 `sema_expr.semaExprNoCheck`(`src/sema_expr.zig:887`)가 각각 문장 · 식의 거대한 `switch`이고, 노드 하나를 처리하는 동안 다음이 함께 일어난다.

- 이름 해석과 타입 검사, 암시적 변환 삽입(`semaFitTarget`).
- 호출 대상 결정(overload, 템플릿 인스턴스화, `genFunc` `src/sema_func.zig:343`).
- 평가 순서 고정(숨은 지역 `_seq`, 4.7절).
- ownership: 복사(`sema_copy`), move 상태(`Local.type == .dead`), 소멸 문장 삽입(`popBlock`), borrow 계수와 배타성 검사.
- IR 노드 생성(`c.ir.newExpr` · `c.ir.pushStmt`).

통과가 하나라는 사실에서 세 가지가 따라 나온다.

첫째, 역방향 정보가 없다. 어떤 지점에서 "이 값이 뒤에서 다시 쓰이는가"를 sema는 모른다. 그래서 06장의 세 메커니즘은 모두 앞에서부터 상태를 따라가는 꼴이다. `NoCopy` 값의 암시적 move는 "move했다고 표시하고 뒤에서 쓰면 오류"로 하고(마지막 사용을 미리 알 필요가 없다), 갈래 안 move는 합류점에서 변수를 죽은 것으로 두며(런타임 drop flag 없음), borrow의 끝은 소스 텍스트 스캔(`lastNamingStmt`)이라는 "미리 보기"로 근사한다. 6.12절의 `forward_move.cy`가 그 모습이다.

둘째, 결정은 처음 만난 자리에서 내려야 한다. 정수 리터럴의 폭, `none`의 Option 타입, 템플릿 인자, lambda 매개변수 타입이 모두 그 시점의 기대 타입이나 앞서 확정된 인자로 정해진다. 뒤에서 알게 된 정보로 앞의 결정을 고치지 않는다. 그래서 인자는 왼쪽부터 확정되고(4.5절), API의 매개변수 순서가 이 규칙에 맞춰 설계된다(`retry.run_if(policy, op, when)`, `docs/decisions/project_error_sets.md`).

셋째, 한 번에 결정할 수 없는 곳에서는 국소적으로 "해 보고 되돌린다". 단일 통과라는 말과 어긋나 보이는 이 장치가 Cyber sema의 실제 모양이다. 식 분석 경로에서 찾은 자리는 다섯이다.

| 자리 | 하는 일 | 되돌리기 |
|---|---|---|
| overload 후보 시도 `tryRtOverload` (`src/sema_func.zig:1258`) | 후보마다 인자를 분석해 본다 | 지역 스택 길이, 문장 리스트 꼬리, move 표시(`undoMoves`), borrow 대출, 전역 꺼내기. 식 노드는 arena에 남는다(`:1279`의 `TODO: Also remove the statements and expressions generated.`) |
| 모호성 검사 `checkAmbiguousCall` (`:1111`) | 런타임 후보 전부를 probe로 맞춰 본다 | 위와 같고 오류 리포트까지 지운다. 인자가 이름 · 리터럴 · 멤버 접근일 때만(`isProbeSafeArg` `:1098`) |
| 추론 lambda (`semaLambdaInferRetBody` `src/sema_expr.zig:3725`, `semaLambdaMultiInferRet` `:3773`) | 시그니처 없이 본문을 검사해 결과 타입을 정한 뒤, 그 시그니처로 다시 검사 | `dropLambdaProc`(`src/sema_local.zig:1504`)가 첫 검사의 proc · 안쪽 lambda를 버린다 |
| 복합 대입의 좌변 `holdOperand` (`src/sema_assign.zig:548`) | 인덱스 · 수신자를 한 번 분석해 호출이 생겼는지 본다(`ir.Buffer.call_count`) | 호출이 없으면 분석 결과를 버리고 다시 분석 |
| 평가 순서 `seqValidate` | 버려진 후보가 만든 `_seq`를 알아내 원래 IR로 되돌림 | `project_eval_order.md` "구현" |

첫 줄의 후보 시도는 안에 작은 되돌리기를 품는다: overload 인자인 식 lambda와 블록 lambda의 본문이 후보의 결과 타입에 맞지 않을 때(`src/sema_expr.zig:1961-1978`, `:3899-3922`), 템플릿 후보의 lambda 인자가 매개변수 모양에 맞지 않을 때(`matchTemplateArg`의 `lambda_mark`, `src/sema_func.zig:2107`) `dropLambdaProc`로 그 lambda만 버린다. 식 분석 밖에도 같은 꼴이 둘 있다. 세션의 앞선 컴파일이 남긴 타입 · 본문을 다시 풀어 보고 실패하면 리포트와 스택을 되돌리는 `resolveCarriedTypes`(`src/compiler.zig:2654`)와 그 뒤의 carried 본문 검사인데, 이것은 투기가 아니라 실패한 컴파일의 뒷정리다.

되돌리기는 sema의 모든 부작용을 덮지 않는다. 코드 판독으로 확인한 것 하나: IR 생성자 `ir.Buffer.newExpr`(`src/ir.zig:888`)는 `.call` · `.func_ptr` 노드를 만들 때 대상 함수를 `reached`로 표시하는데(`reach`, `:846`), 위 되돌리기 어디도 이 표시를 지우지 않는다. 버려진 overload 후보나 lambda 첫 검사가 부른 함수도 "닿은" 것으로 남는다. lazy bodies 쪽에서 보면 더 많이 컴파일하는 방향이라 건전성은 해치지 않고 비용만 든다. `project_eval_order.md` "남은 것"이 적은 "버리는 시험 분석은 IR만 버리고 분석의 다른 흔적(참조 기록 등)은 남는다"와 같은 종류다.

추론 lambda의 재검사는 비용 모델에 흔적을 남긴다. 결과 타입을 추론하는 블록 lambda는 본문을 두 번 검사하고, 안쪽 lambda는 바깥의 각 검사마다 다시 두 번 검사된다. 깊이 d로 중첩하면 lambda 본문 검사가 2^(d+1) − 2번이다. trace CLI로 센 값과 실행 시간이 6.6절에 있다(깊이 16에서 176 ms). (0.5.10 기준. 2026-12-11부터는 안쪽 lambda의 결과 타입을 문맥마다 메모해 깊이 k의 본문이 k + 1번 검사된다, 10장 O-19.) 식 lambda는 본문을 떠나는 `!` · `return`이나 `!%U` · `?%U` 감싸기가 있을 때만 다시 검사하므로(`semaLambdaInferRetBody`의 루프 조건) 보통은 한 번이다. Swift의 지수 시간 사례와 원인은 다르지만(제약 탐색이 아니라 재검사의 곱), "타입 추론이 식의 모양에 대해 지수"라는 점은 같다.

### 4.3 기대 타입의 통로: `Cstr`와 `ExprResult`

모든 식 분석은 `(AST 노드, Cstr) → ExprResult`다. 위에서 내려가는 것이 `sema.Cstr`(`src/sema.zig:659`), 아래에서 올라오는 것이 `sema.ExprResult`(`src/sema.zig:511`)다.

`Cstr`의 필드는 다음과 같다(코드 발췌, 주석은 요약).

```zig
// src/sema.zig:659-697 (발췌)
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

`ExprResult`는 타입과 IR 노드만이 아니라 "이 식이 어디서 왔는가"를 들고 온다. `resType`이 `value_local`이면 지역 그 자체, `value_field`면 지역에서 시작한 필드 사슬이고 `parent_local`을 안다. `ct_value`는 컴파일 타임 값(IR 없음), `infer_error`는 overload 시도 중의 불일치다. `owned` · `addressable`은 ownership 판단용이다. 06장의 move · borrow 판단이 AST를 다시 읽지 않고 이 정보만으로 이뤄진다.

헬퍼 다섯이 기대 타입의 세 강도를 만든다(`src/sema_expr.zig:745-813`).

| 헬퍼 | `target_t` | `fit_target` | `reqTypeCstr` | 쓰는 곳 |
|---|---|---|---|---|
| `semaExpr(c, n, .{})` | 없음 | | | 순수 합성. `x := e`의 초기값 |
| `semaExprHint` | 있음 | 거짓 | 거짓 | 이항식 왼쪽, overload 1단계의 인자. 리터럴 폭만 따른다 |
| `semaExprTarget` | 있음 | 참 | 거짓 | 변환은 하되 실패해도 그대로 반환 |
| `semaExprCstr` / `Cstr.initRequire` | 있음 | 참 | 참 | 조건식, 대입 오른쪽, 인자, `return` 값 |
| `semaExprCstrSoft` | 있음 | 참 | 참 + `return_infer_error` | if · switch 식 갈래, overload 2단계: 불일치를 플래그로 |

검사는 합성 뒤에 한 곳에서 한다.

```zig
// src/sema_expr.zig:837-862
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

- check 모드에서만 타입이 정해지는 형태가 실제로 있다. `none`은 `target_t`가 없으면 'Could not determine optional type for `none`.'(`src/sema_expr.zig:911`), 결과 타입을 추론하는 lambda가 `none` · `{...}` · `.name`만 돌려주면 'Can not infer the result type of the lambda: ...'(`:3821`), 추론 lambda(`|x| ...`)는 기대 타입이 함수 타입이 아니면 매개변수 타입을 얻지 못한다(`inferLambdaSig` `:3845`, `isLambdaTarget` `:3877`). 정수 리터럴은 기대 타입의 폭으로 만들어진다(`semaInferSignedLit` `src/sema_lit.zig:723`). 이것은 bidirectional 체계에서 도입 형태를 check 모드로 다루는 것과 같은 모양이다.
- 그러나 모드가 값으로 존재하지 않는다. `target_t == null`이 synthesize, 그 밖이 세 강도의 check인데, 대부분의 형태는 기대 타입을 무시하고 합성한 뒤 `checkExprCstr`에서 비교 · 변환한다. 이것은 bidirectional 체계의 subsumption 규칙(합성한 타입이 기대 타입의 subtype이면 통과) 하나에 거의 모든 일을 맡긴 꼴이다.
- 기대 타입이 형태 안으로 전파되는 범위가 좁다. if · switch 식은 갈래로 내려보내고(`soft_fits`, `join_hint`), 호출은 매개변수 타입을 인자로 내려보낸다. 그러나 이항 산술은 결과의 기대 타입을 피연산자로 넘기지 않는다. `var h float = i / 2`가 정수 나눗셈 3의 `float` 변환(3.0)인 이유다(`project_number_operands.md` "따라오는 결과").

정리: 넓은 뜻의 local type inference(호출 지점의 국소 타입 인자 추론 + 기대 타입 힌트)에 check 모드가 필요한 몇 형태를 붙인 구조다. "bidirectional 성격의 contextual typing"이라고 쓰는 것이 정확하고, Dunfield–Krishnaswami의 의미의 bidirectional type checker(모드가 규칙 체계에 들어간 것)라고 부를 근거는 코드에 없다. `Cstr`의 플래그들(`fit_target`, `reqTypeCstr`, `return_infer_error`, `soft_fits`, `join_hint`)은 모드가 아니라 "맞지 않을 때 무엇을 할 것인가"의 정책이다. 같은 형태가 같은 규칙으로 분석되고 불일치의 처리만 달라진다. Pierce–Turner와의 차이는 둘이다. 그들의 체계는 subtyping 위에서 최소해를 고르지만 Cyber에는 subtyping이 없고 암시적 변환(coercion)이 `semaFitTarget`의 표로 있다. 그리고 타입 인자를 제약 풀이가 아니라 왼쪽부터의 matching으로 정한다(4.5절).

### 4.4 호출과 overload resolution

호출은 `sema_call.semaCallExpr`(`src/sema_call.zig:1103`)에서 callee 모양으로 갈리고, 함수 심볼 호출은 `sema_func.matchFuncSym2`(`src/sema_func.zig:949`) → `matchFuncSym`(`:990`)로 간다. 메서드 호출도 receiver를 첫 인자(`Argument.initReceiver`)로 넘기는 같은 경로다. 후보가 하나면 `matchFunc` 한 번이다. 둘 이상이면 다음 순서다.

```
matchFuncSym (sema_func.zig:990)
  0. checkAmbiguousCall                         :1111   런타임 호출 · 후보 > 1 · 템플릿 후보 없음 · 인자가 이름/리터럴/멤버일 때
       정확 일치 후보들, 없으면 변환 일치 후보들, 없으면 span 변환까지 probe
       둘 이상이고 첫 후보가 나머지보다 moreSpecificSig(:1202)가 아니고
       interchangeableSigs(:1224)도 아니면 'The call is ambiguous: ...'
  1. 정확 일치 패스 (exact = true)              :1028-1040
       각 후보를 tryRtOverload(exact)로. 인자는 fit_target 없이(target_t는 힌트로 유지),
       정수 리터럴은 int · raw 매개변수에만(int_literal_fits_exact :2371).
       const_eval_only 후보는 건너뜀. 템플릿 후보는 이 단계에서 맞지 않는다.
  2. 변환 일치 패스, span 없이 → span 허용    :1042-1080
       선언 순서대로 처음 맞는 후보. 컴파일 타임 호출(req_value)은 matchOverloadedFuncCt.
  3. 실패: 인자를 가장 멀리 맞춘 후보로 보고. 그 실패가 보고되지 않은 자리(lambda 본문, 리터럴)면
       그 후보 하나로 다시 맞춰(rematch) 원래 오류를 낸다.             :1082-1095
```

설계상 특징을 넷 꼽는다.

(1) 선언 순서는 의미를 정하지 않는다는 원칙과, 그 원칙의 예외. 1단계는 순서와 무관하다(F-21, `cf4aa84a`). 2단계는 순서대로지만 모호성 검사가 "첫 후보가 더 구체적이지 않은 두 후보"를 오류로 막는다. 예외는 검사가 건너뛰는 인자다. 인자가 호출식 · lambda · 블록이면 후보마다 다시 분석해야 하고 부작용(인스턴스화, 문장 끌어올림)이 생길 수 있어 probe하지 않는다. 그런 호출에서는 2단계의 선언 순서가 그대로 의미가 된다. 결정 문서가 "남는 구멍"으로 적은 것이고, 6.2절 `overload_hole.cy` · `overload_hole2.cy`가 선언 순서만 바꿔 `option`과 `result`로 갈리는 것을 실행으로 확인한다.

(2) "더 구체적"의 정의가 작다. `moreSpecificSig`는 매개변수마다 같거나 `T`가 `?T` · `!T`의 자식일 때만 참이다. C++의 승격 > 변환 순위, Julia의 타입 격자 위 subtype 관계가 없다. 대신 `interchangeableSigs`가 "설계상 모호하지 않은 쌍"을 화이트리스트로 뺀다: 수 타입끼리만 다른 후보(`float(x)`에 `i32`), 문자열 리터럴 자리에서 `str`과 정수만 다른 후보(`v['n']`). 0.4.21 도입 때 계측 빌드로 저장소 전체를 컴파일해 걸리는 곳을 세고(12곳 → 화이트리스트 뒤 1곳) 넣었다.

(3) 템플릿 후보. 런타임 템플릿 후보(`fn f(x %T)`)가 있는 함수는 모호성 검사를 하지 않는다. 템플릿을 probe하면 인스턴스가 생기기 때문이다(0.4.22의 거짓 모호 수정). 템플릿 후보는 1단계에서 맞지 않으므로 "비템플릿 정확 일치 > 비템플릿 변환 일치 또는 템플릿(선언 순서)"이 된다. C++의 "동률이면 비템플릿"보다 거칠다.

(4) 후보 매칭 중의 불일치는 오류가 아니다. `Cstr.return_infer_error`와 `soft_fits` · `Proc.soft_ret_fits`가 리터럴(`none`, `.red`, `{1, 2}`), if 식 갈래, lambda 본문의 `return`이 맞지 않는 것을 `infer_error`로 바꿔 다음 후보로 넘긴다(0.4.19). 0.5.10부터는 블록 lambda도 추론 후보에 맞는다(아래 4.5). 이것이 "lambda 본문의 결과 타입까지 보고 overload를 고른다"는, 단일 통과 언어로서는 큰 표현력을 만든다. 6.2절 `overload_lambda.cy`의 `conv(1, |x| 'v%{x}')`와 `conv(1, |x| x + 1)`이 다른 후보로 가는 것이 그 예다. 비용은 후보마다 lambda 본문을 다시 분석하는 것이다.

인자 하나의 매칭은 `matchArg`(`:2341`) → `resolveRtArg`(`:1508`)다. receiver면 필요할 때 `&` · `&&`를 자동으로 넣고, 매개변수 타입을 기대 타입으로 인자를 분석하고, `ownOrManageArg`(`:1458`)로 ownership을 정하고, borrow 기록(`ArgBorrows`, `:715`)에 넣는다. `ArgBorrows`가 256칸 배열 8개여서 호출 매칭마다 약 20 KB를 채우던 것을 0.5.10에서 인자 수만큼으로 줄였다(`project_startup_compile_cost.md` 2번, `0a5eb985`).

### 4.5 템플릿 인자 추론과 lambda 결과 타입 추론

템플릿 함수 후보는 `matchGenericFuncRt`(`src/sema_func.zig:215`)가 인자를 왼쪽부터 `matchTemplateArg`(`:2061`)에 넘기며 `%T` 같은 infer 매개변수를 묶는다. 묶는 함수 `inferCtArgs`(`:2604`)는 매개변수 타입 식의 모양(`[]%T`, `?%T`, `Map[%K, %V]`, `fn(T) -> %U`, `E!%T`)을 인자 타입에 맞춰 내려가다 `infer_param`을 만나면 값을 넣는다. `%T`는 타입 변수의 사용이 아니라 선언이다. 한 시그니처에 한 번만 쓸 수 있고(`fn both(a %T, b %T)`는 'The template parameter `T` is already declared. Write `T` without `%` to use it.', 실행 확인), 뒤의 `T`는 이미 묶인 값을 읽는 보통의 타입 식이다. 그래서 묶는 자리는 변수마다 하나이고, 나머지 인자는 묶인 타입을 기대 타입으로 한 변환 검사를 받는다. `inferCtArgs`가 이미 묶인 이름을 만나 아무것도 하지 않는 분기(`:2608-2611`)는 타입 별칭이 펼쳐지며 같은 `%T`가 두 번 나오는 경우(`f Bin[%T]`, `type Bin[A Any] = fn(A, A) -> A`)를 위한 것이고, 여기서도 첫 출현이 이긴다. 실행으로 보면(두 플랫폼 같음) `fn pair(a %T, b T) -> T`에 `pair(1.5, 2)`는 `T = float`로 묶고 `2`를 변환해 `2.0`을 돌려주지만, `pair(2, 1.5)`는 `T = int`로 묶은 뒤 'Expected type `int`. Found `float`.'다. HM의 unification이라면 두 호출은 대칭이고, Pierce–Turner의 constraint solver라면 두 인자의 제약을 함께 본다. Cyber의 것은 인자 타입(ground type)에 대한 패턴의 단방향 matching이며, 인자 순서가 정보의 흐름이다. 모든 인자가 끝나면 `genFunc`(`:343`)이 인스턴스(`map[int, str]` 같은 `*Func`)를 얻고, 그 본문은 `semaChunkFuncs` 루프가 나중에 검사한다.

lambda 인자는 `resolveInferLambdaArg`(`:1782`)가 따로 다룬다. 매개변수가 아직 묶지 않은 infer 매개변수를 품은 함수 타입(`f fn(T) -> %U`)이고 인자가 타입을 적지 않은 lambda면:

1. 함수 타입을 지금까지 묶인 매개변수로 평가한 힌트(`evalParamTypeHint`)에서 시그니처를 얻는다. lambda 매개변수 자리에 아직 묶이지 않은 infer 매개변수가 남아 있으면 'Can not infer the template parameter `T` from the lambda for `f`. ...' 오류다(`:1825-1830`). 6.3절 `lambda_order.cy`.
2. 결과 타입의 모양을 매개변수 타입 식에서 읽는다(`inferRetForm` `:1852`): `!%U`면 `.result`, `?%U`면 `.option`, 그 밖은 `.plain`. overload 후보 사이에서는 늘 `.plain`이다(lambda가 매개변수의 모양 그대로여야 후보가 맞는다).
3. 식 lambda는 `semaLambdaInferRet`, 블록 lambda는 `semaLambdaMultiInferRet`으로 본문을 검사해 결과 타입을 얻고, 그 함수 타입에서 `%U`를 묶는다.

블록 lambda의 결과 타입 규칙(0.5.10, `src/sema_expr.zig:3773`, 기록은 `sema_stmt.noteInferRetValue` `src/sema_stmt.zig:1673`):

- 첫 번째 검사는 시그니처 없이 돈다(`Proc.infer_ret_block`). 각 `return` 값을 기대 타입 없이 분석해 타입을 적는다. 첫 값의 타입이 결과 타입 `U`다. 같은 자식의 `!T`가 `T` 뒤에 오면 `!T`로 올린다.
- `return none`은 값 없이 표시만 한다(`infer_ret_none`). 다른 값이 있으면 `?U`, 없으면 오류.
- `{...}` · `.name`은 타입이 없으므로 표시만(`infer_ret_untyped`). 다른 값이 없으면 위의 'Can not infer the result type of the lambda' 오류.
- `return error.X`나 밖으로 나가는 `!`는 `infer_ret_bang`. `U`가 이미 `!T` · `error`가 아니면 `!U`.
- `never` 값(`return panic(...)`)은 세지 않는다. 값 없는 `return`만 있으면 `void`.
- 결과 타입을 정한 뒤 첫 검사의 proc과 안쪽 lambda를 버리고(`dropLambdaProc`), 그 시그니처로 본문을 다시 검사한다. 두 번째 검사에서 다른 `return` 값은 `U`에 맞아야 하고, 끝에 닿을 수 있는 블록은 'Missing return statement.'다. 두 번째 검사가 새 `!`를 만나면(`return` 값 안의 `!`) `!U`로 한 번 더 돈다.

이것은 Rust 클로저와 C++14 `auto` 반환 추론과 같은 자리다. 차이는 "첫 `return`이 정한다"는 비대칭 규칙이다. C++14는 모든 `return`의 추론 타입이 같아야 하고(다르면 오류), Rust는 반환 표현식들을 unification으로 합친다. Cyber는 첫 값이 정하고 나머지는 변환 검사를 받는다. 매뉴얼(`docs/docs.md` "An inferred lambda with a block binds the result type from its `return` values")이 그 귀결을 적는다: `return parse(s)`가 `ParseError!int`를 먼저 돌려주면 뒤의 다른 error set의 `!`는 맞지 않는다.

### 4.6 연산자 lookup

이항 연산자는 `semaBinExpr`(`src/sema_expr.zig:3058`)다. 산술 · 비트 연산의 결정 순서는 이렇다.

1. 왼쪽이 정수 리터럴이면 오른쪽을 먼저 분석하고(힌트로) 리터럴을 그 타입으로 만든다(`:3102-3115`). 분석 순서가 소스 순서와 다른 유일한 갈래지만, 리터럴은 순서와 무관한 식이라 평가 순서(4.7)는 바뀌지 않는다. 오른쪽이 수가 아니면(`2 * v`) 오른쪽 타입 모듈의 모듈 수준 연산자 함수를 찾는다(`semaFreeOp` `:3505`).
2. 왼쪽이 `int` · `raw`: 오른쪽을 왼쪽 타입을 목표로 분석한다. 오른쪽이 float이면 왼쪽을 float로 올린다(0.4.20의 대칭 변환, `project_number_operands.md`). 폭이 다르면 넓은 쪽으로. 결과 노드는 `add` · `imul` 등 전용 노드이고 둘 다 상수면 `fold_const_int`(`:2765`)가 접는다.
3. 왼쪽이 `float`: 오른쪽이 다른 수 타입이면 넓히고, 수가 아니면 'Expected `float`, found `str`.'(F-196 전에는 비트를 float로 읽었다).
4. 사용자 타입: newtype 필드 연산(`fieldOpOf`), 왼쪽 타입의 연산자 메서드(`opMethodSym` `:3389`, 메서드 이름이 연산자 문자열 그대로), 그다음 모듈 수준 연산자 함수(`freeOpSym` `:3460`). 모듈 수준 함수는 피연산자 타입을 선언한 모듈에서만 찾는다(0.4.21, `project_operator_lookup.md`). 선언 쪽 검사(`module.checkFreeOperatorFunc` `src/module.zig:569`)가 "매개변수 중 하나는 이 모듈이 선언한 타입"을 강제하는데, 결정 문서가 Rust의 orphan rule과 같은 뜻이라고 적은 규칙이다. 조회 범위를 피연산자 타입의 모듈로 좁혀 두었기 때문에 다른 곳의 정의는 애초에 불리지 않는다(coherence를 조회 범위로 얻는다).

비교(`< <= > >=`)는 왼쪽 타입의 메서드만 보고, `==`는 `semaEq`(`:3210`)가 단순 타입이면 `binary_op`, Option · choice · struct면 합성된 `@eq` 호출로 낮춘다. 반사 메서드(Python `__rmul__`)는 들이지 않았다. 새 개념 없이 기존 자유 함수 overload로 된다는 것이 근거다.

### 4.7 평가 순서와 트리형 IR

IR의 식은 트리이고, 식을 분석하다 필요한 문장(수신자 임시, `await`, `!`의 오류 분기, `and` · `or`의 블록)은 현재 문장 리스트에 바로 붙는다. 그 문장들은 식이 든 문장보다 먼저 실행되므로, 먼저 분석된 피연산자가 트리에 남아 있으면 나중 피연산자가 끌어올린 문장보다 늦게 실행된다(`x := say(1) + mk(2).get()`가 `mk 2, say 1, get 2`였다, F-98).

0.4.8의 해법은 "대기 중인 피연산자" 목록이다. 끝난 피연산자의 IR 자리(`**ir.Expr`)를 `Chunk.seq_pending`에 등록하고(`sema_move.seqPush` `src/sema_move.zig:50`), 문장이나 블록이 추가되기 직전(`ir.Buffer.pushStmt` `src/ir.zig:922`, `pushStmtBlock` `:863`)에 `seqFlush`(`src/sema_move.zig:91`)가 각 피연산자를 숨은 지역 `_seq`에 먼저 계산해 두고 자리를 그 지역 읽기로 바꾼다. 상수 · 지역 읽기 · `address_of` 같은 순서 무관 식, borrow 타입, 주소가 쓰일 수 있는 자리 식은 등록하지 않는다. 그래서 끌어올림이 없는 식의 IR은 그대로이고, 비용은 끌어올림이 생길 때만 지역 하나다. 6.5절 `eval_order.cy`가 결과다.

이 방식은 SSA나 A-normal form으로 모든 중간값에 이름을 붙이는 대신 필요한 만큼만 늦게 이름을 붙이는 것이다. 대가는 경계 조건이 많다는 것이다. 결정 문서의 "한계"가 열거한다: 인덱스식과 대입의 좌우 사이는 등록하지 않음, 자리 식 `x + bump(&x).get()`의 `x`는 나중에 읽힘, 람다 인자가 proc을 바꾸기 전에 방출해야 함, 오버로드 실패 뒤 `_seq` 복구(`seqValidate`).

### 4.8 컴파일 타임 평가: cte와 ct_inline

`cte.zig`는 AST를 직접 걸으며 `TypeValue{type, value}`를 계산하는 인터프리터이고, `ct_inline.zig`는 그 값을 IR 상수로 바꾸거나(`value` `src/ct_inline.zig:18`) `#if` · `#for` 같은 컴파일 타임 문장을 sema와 엮는다(`evalStmt` `:332`, `ifStmt` `:373`). 값이 힙을 쓰면 `Compiler.heap`(VM 런타임 힙과 같은 타입의 별도 인스턴스)에 산다. 바이트코드 VM은 쓰지 않는다.

진입점은 다음과 같다.

| 진입점 | 위치 | 동작 |
|---|---|---|
| `const X = expr` | `sema_resolve.resolveConst` (`src/sema_resolve.zig:982`) | `cte.eval` 후 `ct_inline.value`로 IR 상수 |
| `#{expr}` | `semaExprNoCheck`의 `expand_lit` | 식 하나를 평가해 상수로 끼움 |
| `#if` · `#for` · `#switch` | `ct_inline.ifStmt` 등 | 조건을 cte로 평가하고 고른 갈래만 일반 sema로. 고르지 않은 갈래는 sema를 거치지 않는다 |
| `#x := expr` | `cte.localDecl` (`src/cte.zig:90`) | 컴파일 타임 변수 |
| 컴파일 타임 호출 | `cte.evalCall` (`:908`) → `evalFunc` (`:30`) | 매개변수를 `ct_params`에 묶고 본문 AST를 `evalStmts`로 |
| `type X[...] const:` | `sema_type.resolve_type_const` (`src/sema_type.zig:17`) | 본문을 실행해 `type` 값을 받음 |
| 타입 식, 템플릿 인자, `case` 조건 | `cte.eval_type2`, `evalCheck` | 타입 식도 cte가 평가 |

cte가 지원하는 문장은 `evalStmt`(`src/cte.zig:588-675`)의 `switch`가 전부다: 대입 · 복합 대입, `var` 선언, 지역 `const`, 다중 대입, `for` 범위, `switch`, `if`, `return`, 식 문장, 컴파일 타임 문장, `pass`. `while`과 이터레이터 `for`는 없다('Inline eval: Unsupported whileCondStmt.'). 식에서는 문자열 보간(`stringt`)과 lambda(`lambda_expr`)가 'Unsupported compile-time expression'이다(6.7절에서 실행 확인).

한도는 두 가지다(`src/sema_resolve.zig:524-575`, F-268). 호출 깊이 100(`MaxInlineEvalCalls`)과, 맨 바깥 호출부터 컴파일러 자신의 스택을 4 MiB 넘게 쓰면 멈추는 스택 한도(`MaxInlineEvalStack`, `@frameAddress()` 차이로 잰다). 둘 다 'Inline eval: The calls are nested too deep. ...'이다. 0.5.9 전에는 템플릿 확장의 깊이 제한(20)을 같이 써서 `const F = fib(25)`조차 'Maximum resolve depth reached.'였고, 한도 안에서도 컴파일러가 세그폴트로 죽을 수 있었다.

평가 단계 예산은 없다. 6.7절 `cte_budget.cy`는 3백만 번 도는 `for`를 `const`로 평가해 약 390 ms 걸렸다. 반복 수를 늘리면 컴파일이 그만큼 길어지고 끝나지 않는 루프는 컴파일러를 멈추지 않는다. Zig(backward branch 1000)나 clang(2^20 단계)과 다른 점이고, 에이전트가 쓴 스크립트를 임베딩 호스트가 컴파일하는 용도에서는 열린 구멍이다(8절). 반대로 `while`이 없어 무한 루프를 쓰기는 어렵다(범위 `for`의 상한은 값으로 정해진다). 재귀는 깊이 100에서 막히므로 끝나지 않는 평가는 "큰 상한의 범위 루프"와 "넓은 재귀 트리"(fib)로 좁혀진다.

비용 모델. 같은 `fib(25)`를 `const`로 평가하면 전체 98.4 ms, 런타임 호출은 9.4 ms(시작 비용 포함)였다(6.7절). 시작 비용 약 7 ms를 빼면 AST 해석이 바이트코드보다 대략 30배 이상 느리다. 0.5.9의 F-271(호출 저장소 재사용)이 디버그 빌드의 `fib(25)`를 51초에서 2.6초로 줄인 뒤의 값이다.

런타임과의 의미 일치는 설계가 아니라 수정의 누적이다.

| 발견 | 증상 | 수정 |
|---|---|---|
| F-20 | 복합 대입 `t += 5`가 컴파일 타임에 `t = 5`. 루프 누적 45가 9 | `02f39e67`, `eval_assign_right` (`src/cte.zig:437`) |
| 0.4.20 컴파일 타임 수 연산 | float 연산이 `*`뿐, 정수 폭 넓히기 없음, 호스트 panic 넷(F-206 · F-207) | `evalFitNumbers`(`:2661`) 등. 규칙: "런타임과 같은 값, 런타임이 panic하는 자리는 같은 문구의 컴파일 오류" |
| F-197 | `const r = 2.5 * k`가 정수 비트를 float로 읽음 | 같은 변경 |
| 0.5.0 overflow | 부호 있는 정수 넘침이 컴파일 타임에도 'Integer overflow.' | `project_int_overflow.md` 결정 5 |
| 루프 결과 | 0회 루프의 결과가 undefined라 쓰레기 `ret`가 반환으로 읽힘 | `project_ct_eval_loop_result.md` |
| F-267 ~ F-272 (0.5.9) | docs.md의 메타프로그래밍 예제를 그대로 돌려 찾음: `type.info`의 미해석 타입으로 세그폴트, 깊이 제한 공유, `'field' + str(i)` · `str`의 `+` · 상수 배열 인덱싱 미지원, `type S const:` 본문의 `S`로 'incorrect alignment', 호출 저장소 재할당, `type X const:` 이름의 의미 | `docs/releases/0.5.9.md` "컴파일 타임 평가" |

결정 문서 `project_cte_op_assign.md` "남은 것"이 처방을 적었다: 회귀 테스트를 "같은 함수를 런타임과 `const`로 모두 실행해 비교"하는 모양으로 둔다(`src/test/meta/ct_op_assign.cy`). 이것은 differential testing(McKeeman 1998)을 두 엔진 사이에 쓰는 것이다. 구조적 해법(cte를 VM 위에서 돌리기)은 8절의 열린 문제다.

### 4.9 전역 초기화 순서

전역은 프로그램 시작 때 초기화된다. 0.4.10의 F-88 전에는 초기화식이 부른 함수의 본문을 보지 않아, 아직 초기화되지 않은 전역을 읽는 프로그램이 정의되지 않은 메모리를 읽었다(정수는 쓰레기 값, 관리형은 세그폴트). 검토한 셋(정적 검사, 전역마다 런타임 플래그, 초기화식의 사용자 함수 호출 금지) 가운데 정적 검사를 골랐다(`docs/decisions/project_global_init_order.md`).

- 순서: 청크는 자기가 `use`한 청크 다음, core가 맨 앞, 청크 안은 선언 순서(`global_init.initOrder` `src/global_init.zig:84`, 깊이 우선 후위). `@program_deinit`은 역순.
- 기록: sema가 함수마다 건드린 전역(`recordGlobal` `:53`), 이름으로 부른 함수(`recordCall` `:61`, `.call` IR을 만드는 자리), 간접 호출 여부(`recordIndirectCall` `:76`)를 적는다. 단일 통과에 얹힌 부수 수집이다.
- 검사: 모든 본문의 sema 뒤에 `global_init.check`(`:187`)가 초기화 순서대로 각 초기화식에서 호출 그래프를 따라가, 자기보다 늦게 초기화되는 전역이나 자기 자신에 닿으면 오류. 간접 호출이 하나라도 있으면 "값으로 쓰인 적이 있는 함수 전부 + trait 구현 전부"로 번진다고 보는 보수적 근사다.

이 검사는 "도달할 수 있음"을 보므로 오탐이 있고(`if false:` 안의 접근도 접근), 대처는 선언 순서다. Go가 패키지 안 변수 초기화를 의존성 순서로 재배열하는 것과 달리 Cyber는 재배열하지 않고 거부한다. 6.8절이 오류와 순서를 바꾼 통과를 보여 준다.

### 4.10 lazy function bodies (0.5.10)

측정에서 출발했다(`docs/decisions/project_startup_compile_cost.md`). 0.4.3 → 0.5.9 사이 본문 실행 시간은 같은데 `use os` + `print(1)`의 wall time이 9.2 ms에서 18.3 ms로 늘었고, 늘어난 것은 거의 컴파일이었다. 컴파일하는 함수 수가 348에서 696으로 늘었는데 호출 그래프 근사로 보면 그중 약 119개(명령 수 11%)만 도달했다. core · std가 커지는 만큼 쓰지 않는 본문의 sema · 코드 생성이 모든 프로그램의 시작 비용이 되는 구조였다.

메커니즘(코드 판독):

- 표시: `Chunk.lazy_bodies`(`src/chunk.zig:58`). core는 `src/builtins/core.zig:287`, 표준 모듈은 CLI 로더(`src/cli.zig:216`)와 라이브러리 기본 로더가 `cl_mod_lazy_bodies`(`src/lib.zig:925`)로 켠다.
- 닿음: IR 생성자 하나가 판정한다. `ir.Buffer.newExpr`가 `.call` · `.func_ptr`를, `newStmt`가 `.release`(소멸자 객체 함수)를 만들 때 `reach`(`src/ir.zig:846-850`)가 `FuncInfo.reached`를 켜고 `Compiler.reached_funcs`에 넣는다. vtable을 거치는 trait 메서드는 IR이 이름을 대지 않으므로 `resolveImplFuncs`가 구현 메서드를 모두 reached로 켠다(`src/compiler.zig:2637`). trait 객체를 실제로 만들었는지는 보지 않는다.
- 언제나 바로 검사(`needsBody` `src/compiler.zig:1386`): 이미 닿은 것, 오류 복구 모드, 지연 대상이 아닌 소스의 선언, 템플릿 인스턴스와 그 메서드(`ownerInstance`), 이름이 `@`로 시작하는 함수(`@init` · `@deinit` · `@copy` · `@destruct[T]` · hook. 런타임과 컴파일러가 타입이나 이름으로 찾으므로 IR에 이름이 없다).
- 고정점: `semaReachedFuncs`(`:1406`)가 새 청크의 함수 중 `needsBody`가 된 것, `reached_funcs` worklist, 이전 컴파일이 실패해 남긴 본문(`recheck_funcs`), 새로 생긴 타입의 trait 구현을 더 이상 진전이 없을 때까지 돈다. 앞선 eval의 청크(REPL · 임베딩 세션)에 선언된 본문은 main 청크에서 검사하고 `carry_funcs`로 main과 함께 생성한다.
- 실패한 컴파일: `unreachFailed`(`:868`)가 이번에 처음 닿은 것 중 생성되지 않은 것의 `reached`를 되돌리고, `forgetCode`로 함수 슬롯을 비운다. 처음 구현에서 Fable 리뷰가 찾은 세 결함(실패한 컴파일의 `reached`가 다음 컴파일로 새어 세션이 계속 실패, evict된 청크의 본문 생성으로 호스트 panic, 코드 생성 도중 실패 뒤 'Func already completed')을 이 처리로 닫았다고 결정 문서가 적는다.
- 범위: 사용자 소스와 사용자 모듈은 전부 검사한다. 표준 모듈 본문 전체는 lib 테스트 "Every body of the standard modules compiles."(`src/cli.zig:736`)가 오류 복구 모드로 검사한다.

건전성 논거는 구조에 있다. 함수를 가리키는 IR은 모두 `newExpr` · `newStmt`를 지나므로 "IR이 이름을 댄 함수"는 빠짐없이 표시된다. 남는 경로는 IR이 이름을 대지 않는 참조뿐이고, 코드가 그것을 셋으로 열거해 각각 처리한다: vtable(`resolveImplFuncs`), 이름으로 찾는 hook(`@` 접두어), 템플릿 인스턴스(`ownerInstance`). 컴파일 타임 호출은 본문의 AST를 해석하므로 바이트코드가 필요 없다. 이 열거가 완전한지는 코드 판독으로 닫히지 않는다(8절). 앞서 본 대로 버려진 시도도 reached를 남기므로 오차는 과대 근사 쪽이다.

Zig와의 차이가 설계의 요점이다. Zig에서 게으른 분석은 언어 의미다: 참조되지 않은 함수의 타입 오류는 보고되지 않는다. Cyber는 이것을 사용자 코드에 들이지 않았다. `project_startup_compile_cost.md`가 적은 이유는 "사용자 코드는 보이게 둔다"이고, 표준 모듈은 테스트로 지킨다. 그래서 사용자에게 보이는 의미 변화는 "닿지 않는 core · 표준 모듈 함수 본문의 컴파일 오류는 보고되지 않는다"는 한 줄이다(0.5.10 "호환성"). 6.10절이 사용자 파일과 사용자 모듈의 부르지 않는 함수 오류가 그대로 보고되는 것을 확인한다.

결과(릴리스 노트, M1 Max): `print(1)` 10.0 ms → 6.9 ms, `use os` + `print(1)` 17.8 ms → 9.8 ms, 컴파일하는 함수 696개 → 168개, `cyber compile examples/port_scanner.cy` 38.5 ms → 22.3 ms. 같은 기계에서 이 장의 측정은 6.9절이다.

### 4.11 IR

IR은 `src/ir.zig`에 있다. 노드는 모두 `extern struct`이고 첫 필드 `base`가 공통 헤더다.

```zig
// src/ir.zig:95-98, 192-195 (발췌)
pub const Stmt = extern struct { code: StmtCode, node: *ast.Node, next: ?*Stmt, ... };
pub const Expr = extern struct { code: ExprCode, node: *ast.Node, type: *cy.Type, ... };
```

- 문장은 `next`로 이은 단방향 리스트이고, 중첩은 `bodyHead` · `body_head` 같은 자식 리스트 머리로 표현한다. 식은 자식 포인터를 직접 갖는 트리다. 노드마다 AST 노드 포인터를 들고 있어 오류 · 디버그 위치는 AST에서 온다. IR은 AST를 대체하지 않고 그 위에 얹혀 있다.
- 노드는 청크의 `ArenaAllocator`에서 하나씩 만든다(`newExpr` `:888`, `newStmt` `:909`, `pushStmt` `:922`). 개별 해제는 없고 arena는 `Chunk.deinit`(`src/chunk.zig:545`)에서 풀린다. 버려진 overload 후보의 노드가 남아도 누수가 아니라 arena의 낭비인 이유다.
- 문장 리스트는 스택(`stmtBlockStack`)으로 쌓는다. 블록을 열면 새 리스트, 닫으면 머리를 돌려받는다. `pushStmt`와 `pushStmtBlock`이 평가 순서의 방출 지점(4.7)이기도 하다.
- 스텁과 backpatch: `funcBlock`은 `pushFuncProc`에서 먼저 만들고 `popFuncBlock`(`src/sema_local.zig:1557`)이 본문 머리와 매개변수를 채운다. `declare_local`은 init 없이 먼저 push하고 나중에 채운다.
- 종류: `StmtCode` 30개, `ExprCode` 73개(`:27-74`, `:110-187`). 0.4.2 이후 `tryStmt`(F-32에서 `block` · `break_`로 낮추며 삭제), `set`, `mainEnd`가 빠지고 `suspend_`, `fiber_resume`이 들어왔다. 생성 API(`newExpr(.x` · `newStmt(.x` · `pushStmt(.x`)로 다시 세면 sema가 만들지 않는 코드가 여섯 남아 있다: `ret_expr`, `dumpBytecode`, `verbose`(주석 처리된 호출만 `src/ct_inline.zig:466-472`), `closure`, `vector`, `partial_vector`(벡터 리터럴은 `semaVector`(`src/sema_expr.zig:3618`)가 `.init`으로 만든다). bc_gen에는 `vector` · `partial_vector` 처리가 남아 있다.
- 상단 주석(`:8-25`)은 여전히 "모든 노드가 선형 배열에 들어가 위치로 색인된다", "코드젠이 소비한 뒤 버려진다", "bytecode and C backends"라고 적고, `Buffer` 위 주석(`:810`)도 "IR ops use an explicit index"라고 적는다. 구현은 arena 포인터이고 C 백엔드는 2026-11-23에 지웠다(F-195). F-61 기록은 이 주석을 "설계 배경이라 둠"으로 남겼다.

소비자는 `bc_gen` 하나다(`genChunkInner` `src/bc_gen.zig:479`가 `func_blocks`를 돌고, `genStmt` `:415` · `genExpr` `:528`이 코드별 `switch`). IR 방문자 `visitStmts`와 `dce.zig`는 지워졌다. IR을 텍스트로 덤프하는 명령은 없다. `cyber compile`은 바이트코드를 덤프하고(표준 오류로 나온다), IR은 trace 빌드의 `-v` 로그로만 볼 수 있다.

### 4.12 오류 처리: 첫 오류에서 멈춤과 복구 모드

`c.reportError`는 리포트를 쌓고 `error.CompileError`를 돌려주며, Zig의 `try`를 타고 위로 올라간다. CLI의 기본 동작은 그래서 첫 오류에서 멈춘다(6.2절 `overload_ambiguous.cy`의 앞 줄 `print(tag(3))`도 출력되지 않는다). 0.4.2 뒤 생긴 복구 모드(`Compiler.recover`, C API `cl_vm_set_error_recovery`)는 LSP용이다. 본문 하나가 실패하면 `StackMark`(`src/sema.zig:710`)로 모든 청크의 스택을 본문 시작 전으로 되돌리고 다음 본문으로 간다(`recoverBody` `src/compiler.zig:1295`, 최대 100개). 단위가 함수 본문이므로 한 본문 안의 두 번째 오류는 보이지 않는다. 문장 단위 복구(Roslyn · rust-analyzer처럼 오류 노드를 품고 계속 검사)는 없다.

## 5. 소스 읽기 지도

권장 순서와 위치(모두 `c2e4dbd0`).

| 순서 | 위치 | 볼 것 |
|---|---|---|
| 1 | `src/compiler.zig:902-1135` | `compileInner`의 sema 구간. 4.1의 흐름과 맞춰 본다 |
| 2 | `src/sema.zig:129-460` | `Local`, `Block`, `Proc`(lambda 추론 플래그 `infer_ret_*` 포함) |
| 3 | `src/sema.zig:476-710` | `ExprResult`, `Cstr`, `StackMark` |
| 4 | `src/sema.zig:817` | `sema_program`: main 블록 |
| 5 | `src/sema_stmt.zig:24`, `:234`, `:338` | `semaStmts`, `semaStmt`, `semaStmt2` |
| 6 | `src/sema_expr.zig:745-887` | 기대 타입 헬퍼, `checkExprCstr`, `semaExprNoCheck` 입구 |
| 7 | `src/sema_lit.zig:321`, `:723` | `semaFitTarget`(암시적 변환 표), `semaInferSignedLit` |
| 8 | `src/sema_call.zig:1103` | `semaCallExpr` |
| 9 | `src/sema_func.zig:949-1305` | `matchFuncSym2`, `matchFuncSym`, 모호성 검사, `tryRtOverload` |
| 10 | `src/sema_func.zig:215`, `:1782-1885`, `:2604` | 템플릿 매칭, lambda 인자, `inferCtArgs` |
| 11 | `src/sema_expr.zig:3685-3948` | lambda 결과 타입 추론 셋, `inferLambdaSig`, `semaLambdaMulti` |
| 12 | `src/sema_stmt.zig:1650-1700` | `noteInferRetExit`, `noteInferRetValue` |
| 13 | `src/sema_expr.zig:3058-3210`, `:3389-3520` | `semaBinExpr`, 연산자 메서드 · 모듈 수준 함수 |
| 14 | `src/sema_move.zig:50-220` | `seqPush` · `seqFlush` |
| 15 | `src/cte.zig:30-90`, `:588-680`, `:908` | `evalFunc`, `evalStmt`, `evalCall` |
| 16 | `src/sema_resolve.zig:510-590` | 해석 깊이 20, cte 호출 한도 |
| 17 | `src/ct_inline.zig:18`, `:332-400` | `value`, `#if` |
| 18 | `src/global_init.zig:36-200` | 초기화 순서와 검사 |
| 19 | `src/compiler.zig:1324-1470`, `:2579-2650` | `semaChunkFuncs`, `needsBody`, `semaReachedFuncs`, `resolveImplFuncs` |
| 20 | `src/ir.zig:8-210`, `:810-950` | 노드 정의와 `Buffer`(`reach` 포함) |

## 6. 실험

예제 35개(`.cy`)를 macOS와 Linux 바이너리로 모두 돌렸다. 출력은 macOS 것이고, Linux 출력은 6.9절의 덤프 함수 수 하나를 빼고 바이트 단위로 같았다(경로 표기 제외). trace 로그(`-v`)와 시간 측정은 macOS만이다.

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

출력은 `10`(두 플랫폼 같음). trace CLI의 `-v` 로그는 32,464줄이고 접두어별로 `bc_gen:` 11,530, `cte:` 7,082, `sema:` 2,826, `ir:` 2,446줄이었다. 0.4.2 문서의 같은 측정(72,964줄, `sema:` 6,632)과 비교하면 lazy bodies가 core 본문 대부분의 sema를 없앤 것이 보이고, 타입 선언을 푸는 cte 몫은 거의 그대로다. main 블록 구간(`emit program.` ~ `Perform sema.`)에서 주소 접미사와 `nop_label`을 지운 IR 생성 순서는 다음과 같다. 로그는 노드가 만들어지는 순간 찍히므로 후위 순회(자식 먼저)다.

```
ir: ir stmt: .mainBlock
ir: ir expr: .call void                 <- @program_init 호출
ir: ir stmt: .discard
sema: stmt.var_decl: "r := find(5)"
sema: reserve ir local: r 0
ir: ir stmt: .declare_local             <- init 없이 먼저(스텁)
ir: ir expr: .const64 Int               <- 5: 매개변수 타입 int가 기대 타입
ir: ir expr: .call Option
sema: stmt.if_unwrap_stmt: "if r |v|:
ir: ir expr: .local Option
sema: push declare _opt 1 ?int
ir: ir stmt: .declare_local             <- 숨은 지역 _opt
ir: ir expr: .local Option
ir: ir expr: .field Int                 <- 태그(idx 0)
ir: ir expr: .is_zero bool
ir: ir expr: .unary_op bool             <- lnot
ir: ir expr: .field Int                 <- payload(idx 1)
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

`find`는 사용자 소스라 `Perform sema.`의 첫 본문이고, 뒤이어 `print`, `prints`, `to_print_string`(템플릿 인스턴스)과 `@init` · `@copy` · `@deinit` 같은 `@` 함수들이 온다. 이름 없는 core 함수는 이 목록에 나오지 않는다.

`cyber compile find.cy`의 `find` 바이트코드(두 플랫폼 같음, 덤프 전체의 차이는 소스 경로 한 줄):

```
--0 `fn find`
0:203 .chk_stk: ret=2, frame=11
0:206 .const_16s: %8 = 2
0:209 .gt: %7 = %6 > %8                 <- cmp(gt)
0:213 .jump_f: if (!%7) jmp @235        <- if_block
0:216 .const_16s: %8 = 1                <- Some 태그
0:219 .const_16s: %10 = 2
0:222 .mul_ovf: %9 = %6 * %10 i64       <- imul: 0.5.0부터 넘침 검사 명령
0:227 .mov: %0 = %8
0:230 .mov: %1 = %9
0:233 .ret_n: ret %0..%2                <- set_ret + ret
0:235 .addr: %7 = &%0
0:238 .const_16s: %8 = 0                <- none: 태그 0
0:241 .store_64: [%7 + 0] = %8
0:245 .ret_n: ret %0..%2
```

IR의 `imul`이 `mul_ovf`가 된 것은 bc_gen의 선택이고(05장), `find(5)` 호출은 main에 `call`로 남아 있다(이 빌드에서 인라이닝되지 않았다. 04장).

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

`float`를 먼저 선언했는데도 `show(n)` · `show(1)`이 `int`로 간다. F-21(`cf4aa84a`) 전에는 둘 다 `float`였다.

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

overload_ambiguous.cy:10:7:
print(tag(none))         -- ?str와 ?int 둘 다 맞고 어느 쪽도 더 구체적이지 않다
      ^~~~~~~~~
```

모호성 검사가 건너뛰는 인자(호출식)에서는 선언 순서가 의미를 정한다. 두 파일은 선언 순서만 다르다.

```cy
-- overload_hole.cy (overload_hole2.cy는 두 h의 선언 순서만 바꿈)
fn get() -> int:
    return 3

fn h(x ?int) -> str:
    return 'option'
fn h(x !int) -> str:
    return 'result'

print(h(get()))     -- 인자가 호출식이면 모호성 검사를 건너뛴다: 먼저 선언한 ?int로 간다
```

```
overload_hole.cy  -> option
overload_hole2.cy -> result
```

같은 두 후보에 이름 인자(`n := get(); h(n)`)를 넘기면 'The call is ambiguous: both `fn h(?int) -> str` and `fn h(!int) -> str` match, ...'로 거부된다(실행 확인). 결정 문서가 적은 "남는 구멍"의 재현이다.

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

인자 순서가 정보의 흐름이다. lambda가 앞에 오면 매개변수 타입을 얻지 못한다.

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
CompileError: Can not infer the template parameter `T` from the lambda for `f`. The type of the lambda parameter `x` must be known from the arguments before the lambda. Declare the types of the lambda (`fn(x T) -> U: ...`), or declare `%T type` as its own parameter and pass the type in the call.

lambda_order.cy:8:12:
print(rmap(|x| x + 1, []int{1, 2}))
           ^~~~~~~~~
```

타입 없는 값만 돌려주는 블록(`lambda_untyped.cy`, `map`은 위와 같고 본문은 `return none`뿐):

```
CompileError: Can not infer the result type of the lambda: its `return` values (`none`, `{...}`, `.name`) need a target type. Declare the types of the lambda (`fn(x T) -> U:`).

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
    return {x=self.x * s, y=self.y * s}

-- 모듈 수준 연산자 함수: 오른쪽 피연산자 타입의 모듈에서도 찾는다 (0.4.21)
fn `*`(s float, v Vec2) -> Vec2:
    return {x=v.x * s, y=v.y * s}

v := Vec2{x=1, y=2}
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
    return {n=n}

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

`mk(2).get()`의 수신자 임시가 문장으로 끌어올려지지만, 그 전에 `seqFlush`가 `say(1)`을 `_seq`에 먼저 계산한다. F-98 전에는 첫 줄이 `mk 2, say 1, get 2`였다.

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

출력 `20`. trace 로그의 main 구간에서 lambda 본문이 두 번 검사된다(첫 번째는 시그니처 없이, 두 번째는 `fn(int) -> int`로).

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

같은 `apply`를 블록 lambda 안에서 d단 중첩하는 파일을 만들어(`nest4.cy`는 아래, 출력 `5`) trace 로그의 `push func: lambda`를 세고 ReleaseSafe CLI의 wall time을 쟀다.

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

| 깊이 d | lambda 본문 검사 횟수 | wall time(평균 ± σ, 5회) |
|---|---|---|
| 2 | 6 | |
| 3 | 14 | |
| 4 | 30 | |
| 6 | 126 | |
| 8 | 510 | |
| 10 | 2,046 | 9.4 ms ± 0.2 |
| 12 | | 17.5 ms ± 0.4 |
| 14 | | 48.8 ms ± 0.8 |
| 16 | | 176.2 ms ± 2.8 |

검사 횟수는 정확히 2^(d+1) − 2다. 실무에서 블록 lambda를 열 단 넘게 겹칠 일은 드물지만, 비용이 소스 크기가 아니라 중첩 깊이에 지수라는 점은 에이전트가 생성하는 코드의 최악 경우로 기억할 만하다. overload 후보마다 lambda를 다시 분석하는 비용(후보 수 k에 대해 깊이마다 곱해짐)은 재지 않았다.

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

`while`은 cte의 문장 표에 없다. 오류는 본문 위치와 호출 위치를 함께 보여 준다(`resolve_stack`의 `caller`).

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

cte_while.cy:4:5:
    while i < n:
    ^~~~~~~~~~~~
cte_while.cy:10:11:
const S = sum_to(10)     -- cte의 문장 표에 while이 없다
          ^~~~~~~~~~
```

컴파일 타임에서 지원하지 않는 식(두 파일, 런타임 호출은 같은 파일에서 먼저 하지만 컴파일 오류라 실행되지 않는다):

```
-- cte_unsupported.cy: fn label(n int) -> str: return 'n=%{n}' 를 const L = label(3)으로
CompileError: Unsupported compile-time expression: `stringt`

cte_unsupported.cy:2:12:
    return 'n=%{n}'
           ^~~~~~~
cte_unsupported.cy:4:11:
const L = label(3)
          ^~~~~~~~

-- cte_lambda.cy: 본문의 f := fn(x int) => x * 2 를 const T = twice(3)으로
CompileError: Unsupported compile-time expression: `lambda_expr`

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
-- cte_depth.cy (실제 파일은 첫 다섯 줄에 위의 fib 정의가 있다. 오류 위치의 줄 번호는 그 기준)
fn down(n int) -> int:
    if n == 0:
        return 0
    return down(n - 1) + 1

const D = down(150)      -- 호출 100단계 한도
print(D)
```

```
CompileError: Inline eval: The calls are nested too deep. The limit is 100 calls, and fewer when the bodies are large.

cte_depth.cy:9:12:
    return down(n - 1) + 1
           ^~~~~~~~~~~
cte_depth.cy:11:11:
const D = down(150)      -- 호출 100단계 한도
          ^~~~~~~~~
```

비용(macOS, `hyperfine -N`):

| 대상 | wall time |
|---|---|
| `print(1)` | 7.8 ms ± 0.3 |
| `rt_fib25.cy`(`print(fib(25))`, 런타임) | 9.4 ms ± 0.1 |
| `cte_fib25.cy`(`const F = fib(25)`) | 98.4 ms ± 0.5 |
| `cte_budget.cy`(아래, 3백만 회 `for`) | 395.8 ms ± 1.4 |

```cy
-- cte_budget.cy
fn spin(n int) -> int:
    s := 0
    for 0..n |i|:
        s += 1
    return s

const N = spin(3000000)   -- cte에는 평가 단계 예산(Zig의 eval branch quota 같은 것)이 없다
print(N)
```

출력 `3000000`. 반복당 약 130 ns이고, 상한을 키우는 만큼 컴파일이 길어진다. 컴파일러가 스스로 멈추는 지점은 없다.

메타프로그래밍(F-267 · F-269 뒤):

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
    fields := [N]meta.StructField({name='', type=void, offset=0, state_offset=0})
    for 0..N |i|:
        fields[i] = {name='p' + str(i), type=int, offset=0, state_offset=0}
    return meta.new_struct(fields, {tuple=true})

print(nfields())
v := Ints[3]{1, 2, 3}
print(v.p2)
```

```
2
3
```

`'p' + str(i)`가 컴파일 타임에 되는 것이 F-269의 수정이다(전에는 `EvalStr(i)`만 됐다).

간단한 차등 확인(`cte_diff2.cy`, 같은 함수를 런타임과 `const`로): `-7 / 2`, `-7 % 2`, `1 << 70`, `-8 >> 1`을 섞은 값이 두 쪽 모두 `9223372036851772204`였다. 개별 값은 `-3`, `-1`, `64`(시프트 양의 아래 6비트), `9223372036854775804`(`>>`는 논리 시프트)다(`cte_diff.cy`, 런타임).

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

global_init.cy:1:16:
global a str = foo()
               ^~~~~
```

두 선언의 순서를 바꾼 `global_init_ok.cy`는 `HELLO!`를 찍는다. F-88 전에는 위 프로그램이 ReleaseSafe CLI에서 'integer does not fit in destination type'으로 abort했다(결정 문서 기록).

### 6.9 lazy bodies의 효과

`cyber compile`의 덤프에서 함수 머리(`--N \`fn ...\``)를 셌다.

| 소스 | macOS | Linux | 그중 `@`로 시작하는 함수(macOS) |
|---|---|---|---|
| `print(1)` | 111 | 111 | 64 |
| `use os` + `print(1)` | 168 | 169 | 82 |

Linux 쪽의 하나 더는 `fn r16.@init`이다. `os`의 플랫폼별 코드(`#if meta.system()`)가 Linux에서 `r16` 변환을 부른다. 같은 프로그램의 컴파일 결과가 플랫폼에 따라 다른 것은 lazy bodies 때문이 아니라 조건부 컴파일 때문이지만, lazy bodies가 그 차이를 덤프에 드러낸다. 남은 함수의 절반 이상이 `@` 함수인 것은 `needsBody`의 보수적 규칙(이름으로 찾히는 hook은 늘 검사) 때문이고, 다음 최적화 후보다.

wall time(macOS, 30회, 다른 작업과 같이 돌아 편차가 크다):

| 대상 | 평균 ± σ | 최솟값 | 메모리 |
|---|---|---|---|
| `print(1)` | 8.3 ms ± 1.9 | 6.9 ms | 8.5 MiB |
| `use os` + `print(1)` | 11.6 ms ± 2.9 | 9.8 ms | 11.1 MiB |
| `cyber compile use_os.cy` | 11.1 ms ± 3.9 | 9.0 ms | 10.2 MiB |

최솟값과 메모리가 릴리스 노트의 0.5.10 값(6.9 ms · 8.5 MiB, 9.8 ms · 11.1 MiB)과 같다. lazy bodies를 끈 비교는 CLI에 끄는 스위치가 없어 하지 않았고, 이전 값은 릴리스 노트의 측정(10.0 ms, 17.8 ms)을 인용한다.

### 6.10 사용자 코드는 전부 검사한다

```cy
-- unused_body.cy
fn never_called() -> int:
    return 'not an int'

print(1)
```

```
CompileError: Expected type `int`, got `str`.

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
CompileError: Expected type `int`, got `str`.

mods/lib.cy:2:12:
    return 'oops'
           ^~~~~~
```

Zig였다면 두 프로그램 모두 컴파일된다(`never_called` · `unused`가 참조되지 않으므로). Cyber는 CLI 로더가 표준 모듈에만 `cl_mod_lazy_bodies`를 부르므로 사용자 모듈의 의미도 그대로다.

### 6.11 move 상태를 앞에서부터 따라가기

```cy
-- forward_move.cy
type Tok:
    s str

fn eat(t Tok) -> int:
    return t.s.len()

fn f(c bool) -> int:
    t := Tok{s='abc'}
    if c:
        return eat(move t)
    return t.s.len()        -- 갈래 안의 move는 그 갈래를 떠나지 않으므로 여기서 t는 살아 있다

fn g(c bool) -> int:
    t := Tok{s='abc'}
    if c:
        _ = eat(move t)
    return t.s.len()        -- 한 갈래에서 move한 뒤 합류점: 오류 (런타임 drop flag 없음)

print(f(true))
print(g(false))
```

```
CompileError: `t` was moved at 16:22. Borrow it with `&t` or clone it to use it here.

forward_move.cy:17:12:
    return t.s.len()        -- 한 갈래에서 move한 뒤 합류점: 오류 (런타임 drop flag 없음)
           ^
```

`f`는 통과하고 `g`만 거부된다. Rust도 `g`를 거부하지만(조건부 move 뒤 사용) drop은 drop flag로 처리한다. Cyber는 합류점에서 변수를 죽은 것으로 두고, move하지 않은 갈래 끝에 소멸을 넣는다(`project_last_use.md` E). 단일 전진 통과에서 갈래의 move 상태를 합치는 방식이고 06장의 주제다.

## 7. 0.4.2 → 0.5.10: 무엇이 왜 바뀌었나

| 릴리스 | 변경 | 근거 |
|---|---|---|
| 0.4.3 ~ 0.4.5 | 지역 257개 등 u8 한계가 호스트 panic이 아니라 컴파일 오류(F-08, `04096230`). cte 복합 대입(F-20, `02f39e67`). overload 정확 일치 우선(F-21, `cf4aa84a`). `try:` / `else \|err\|:`(F-32, `e2998e91`, IR `tryStmt` 삭제) | `project_compiler_limits.md`, `project_cte_op_assign.md`, `project_overload_exact_match.md`, `project_try_block.md` |
| 0.4.8 | 피연산자 left-to-right 평가 보장(F-98) | `project_eval_order.md` |
| 0.4.10 | 전역 초기화 순서와 초기화식의 도달 검사(F-88) | `project_global_init_order.md` |
| 0.4.17 | `sema.zig` 15,418줄을 주제별 13개 파일로 분할(동작 변화 없음). 암시적 move, 갈래 안 move, 버퍼 재사용 | `project_sema_split.md`, `project_last_use.md` |
| 0.4.19 | overload에서 맞지 않는 후보(추론 lambda 본문, `none` · `.red`, 템플릿 불일치)를 건너뜀(`soft_fits`, `soft_ret_fits`) | `docs/releases/0.4.19.md` |
| 0.4.20 | 수 피연산자의 대칭 변환, 컴파일 타임 수 연산을 런타임과 일치(F-196 · F-197 · F-201 · F-206 · F-207) | `project_number_operands.md` |
| 0.4.21 | 모듈 수준 연산자 함수와 양쪽 조회, 모호한 overload 호출은 컴파일 오류(깨지는 변경) | `project_operator_lookup.md`, `project_overload_exact_match.md` 끝 절 |
| 0.4.22 | 템플릿 후보가 있는 호출의 거짓 모호 오류 수정, 후보가 하나인 호출은 모호성 검사 생략 | `docs/releases/0.4.22.md` |
| 0.5.0 | 부호 있는 정수 넘침 panic(cte도 컴파일 오류), lambda 값 복사 캡처(참조형만 캡처하던 제한과 `TODO: Capture non-reference stack variables too.` 삭제) | `project_int_overflow.md`, `project_closure_copy_capture.md` |
| 0.5.9 | 컴파일 타임 평가 고침 F-267 ~ F-272(세그폴트 둘, 깊이 한도 분리, 저장소 재사용, `type X const:` 이름의 의미) | `docs/releases/0.5.9.md`, `project_type_const_members.md` |
| 0.5.10 | 블록 lambda가 `return` 값으로 `U`를 정함, 블록 lambda도 추론 후보에 맞음, `%E!%T`, lazy function bodies, `ArgBorrows` 축소 | `docs/releases/0.5.10.md`, `project_startup_compile_cost.md`, `project_error_sets.md` |

0.4.2 문서가 적은 발견의 지금 상태(실행 · 코드로 다시 확인):

- cte 복합 대입 무시: 고침(6.7절 `acc()`가 두 쪽 모두 60).
- 지역 257개에서 컴파일러 panic: 고침(`04096230`). IR 지역 번호는 여전히 u8(`LocalVarS.id`, `src/sema.zig:47`)이고 한계를 sema가 센다.
- overload 선언 순서 의존: 정확 일치 · 모호성 오류로 대부분 닫힘. 호출식 인자의 순서 의존은 남음(6.2절).
- overload 롤백 미완(`TODO: Also remove ...`): 그대로(`src/sema_func.zig:1279`). 실제 오동작 사례는 여전히 찾지 못했다.
- `try ... else err:` 거부: 구현됨(F-32).
- 클로저는 참조형만 캡처: 0.5.0에서 값 복사 캡처로 바뀜.
- `cyber -cc` 실패: C 백엔드 삭제(F-195).
- `ir.visitStmts`의 낡은 방문자, `dce.zig`: 삭제(F-61, `bc169c5b`).
- 'Unreachable statement.' 검사 비활성: 그대로(`src/sema_stmt.zig:359`에서 주석).
- 제너레이터 `g.next().?`의 쓰레기 값: 07장 소관.

## 8. 열린 문제 · 건전성 구멍 · 미완 지점

연구 과제로 적는다. 각 항목에 지금의 근거를 붙였다.

1. cte를 바이트코드 VM 위에서 돌릴 수 있는가. Zig(ZIR 해석)와 rustc(MIR 인터프리터)는 한 의미 엔진으로 런타임 일치를 구조적으로 얻는다. Cyber에서 cte는 sema 도중에 불리고(템플릿 인자, 타입 식, `case` 조건), 그 시점에 해당 함수의 바이트코드는 없다. 길은 둘이다. (a) 컴파일 타임 호출 대상 함수를 먼저 sema · bc_gen해 VM으로 실행: 함수 단위의 재귀적 컴파일이 필요하고 lazy bodies의 reached 모델과 엮인다. (b) cte를 유지하되 차등 테스트를 체계화: 지금의 `ct_op_assign.cy` 방식을 문법 생성기로 넓힌다. 6.7절의 30배 속도 차는 (a)의 이득이기도 하다.
2. 평가 예산. cte에는 단계 예산이 없다(6.7절 `cte_budget.cy`). 임베딩 호스트는 런타임에는 fuel · interrupt를 가지지만(05 · 08장) 컴파일에는 같은 장치가 있는지 이 장에서 확인하지 못했다. 큰 상한의 `for`를 `const`로 평가하는 스크립트가 호스트의 컴파일 단계를 무한정 붙잡을 수 있는지, `cl_vm_interrupt`가 컴파일 중에도 듣는지는 확인할 과제다.
3. 단일 전진 통과의 분석 상한. IR 위 liveness가 있으면 받아들일 수 있는 프로그램: 반복문 안의 borrow가 다음 반복에서 쓰이지 않는 경우, 조건부 사용 뒤의 borrow, 텍스트 스캔이 이름 언급(주석 · 문자열 안)을 과대 계산하는 경우(`project_borrow_model.md` "비어휘적 수명"이 안전한 쪽이라고 적은 근사). 역으로 지금 구조에서 IR 분석 없이 더 밀 수 있는 한계가 어디인지(예: 블록 단위의 요약을 sema가 거꾸로 전파)도 열려 있다.
4. 투기적 분석의 되돌리기 완전성. `tryRtOverload`가 되돌리는 것은 지역 · 문장 꼬리 · move · 대출 · 전역 꺼내기다. 되돌리지 않는 것: arena의 식 노드, `FuncInfo.reached`, 참조 기록(`record_refs`, LSP), 템플릿 인스턴스 캐시, 평가 순서 대기열의 일부(`seqValidate`가 처리). 각각이 "결과를 바꾸지 않는 부작용"이라는 주장은 코드 판독으로만 닫혀 있다. 모호성 검사의 probe도 같은 질문을 받는다.
5. 추론 lambda의 지수 비용. 블록 lambda 재검사가 2^(d+1) − 2로 늘고(6.6절), overload 후보마다의 재분석이 곱해진다. 첫 검사의 결과 타입이 두 번째 검사로 바뀌지 않는 경우(대부분)에 첫 검사의 IR을 재사용하는 길, 또는 안쪽 lambda의 결과 타입을 메모하는 길이 있다.
6. overload의 남은 순서 의존. 호출식 · lambda 인자에서 2단계는 선언 순서다(6.2절). 이를 닫으려면 인자를 한 번만 분석하고 그 타입으로 후보를 고르는 구조(인자 먼저, 후보 나중)가 필요하지만, 그러면 lambda와 리터럴의 기대 타입 전파(4.4의 (4))를 잃는다. C++과 Swift가 각자 다른 대가로 푼 문제다.
7. lazy bodies의 reachability 완전성. IR이 이름을 대지 않는 참조 셋(vtable, `@` hook, 템플릿 인스턴스)을 열거로 처리한다. 새 참조 경로(예: 호스트가 이름으로 스크립트 함수를 찾는 API, 반사로 함수 값을 얻는 `meta` 기능)가 생기면 본문 없는 함수를 부를 수 있다. 결정 문서가 위험으로 꼽은 "임베딩 API의 이름 조회", "`meta`의 반사"는 이 장에서 경로를 찾지 못했고, 찾지 못했다는 것 이상을 말할 수 없다. 이 검증을 구조로 바꾸는 방법(예: bc_gen이 본문 없는 함수를 참조하면 내부 오류)이 있는지가 질문이다.
8. left-to-right 인자 확정이 만드는 API 모양. lambda는 그 매개변수 타입을 묶는 인자 뒤에 와야 한다(6.3절). Swift처럼 식 전체를 풀거나, "lambda 인자는 마지막에 분석"하는 지연 확정(C#의 type inference가 lambda의 입력 타입이 고정될 때까지 그 인자를 미루는 것과 같은 국소 지연)을 들이면 이 제약이 풀리지만, 평가 순서 보장(4.7)과 분석 순서의 분리가 필요하다. 지금은 분석 순서와 평가 순서가 정수 리터럴 왼쪽 갈래(4.6)를 빼면 같다.
9. 오류 복구의 단위. 복구가 함수 본문 단위라 한 본문의 두 번째 오류는 보이지 않는다(4.12). 에이전트에게 오류를 돌려줄 때 한 번에 하나씩 고치게 만든다. 문장 단위 복구는 sema 상태(move 표시, borrow 계수)를 어디까지 믿을 수 있는지의 문제와 엮인다.
10. 남은 문서 · 코드 불일치. `ir.zig` 상단 주석(선형 배열, 버려짐, C 백엔드)과 `Buffer` 위 주석. 생성되지 않는 IR 코드 여섯(4.11). F-61 기록의 "sema가 만들지 않는 것은 `StmtCode.set` · `ExprCode.mainEnd` 둘뿐"과 지금의 수가 다르다.

## 9. 이해도 확인 Q&A

### Q1. Cyber의 sema를 "bidirectional type checker"라고 부르면 무엇이 틀리는가?

A: 기대 타입을 내려보내는 통로(`Cstr.target_t`)와 check 모드에서만 타입이 정해지는 형태(`none`, `.name`, `{...}`, 추론 lambda, 정수 리터럴의 폭)는 있다. 그러나 모드가 값으로 존재하지 않고, 대부분의 형태는 기대 타입을 무시하고 합성한 뒤 `checkExprCstr`(`src/sema_expr.zig:837`) 한 곳에서 비교 · 변환한다. 이항 산술은 결과의 기대 타입을 피연산자로 전파하지도 않는다(`var h float = i / 2`가 3.0). 규칙 체계로서의 bidirectional typing이 아니라, 호출 지점의 국소 타입 인자 추론과 기대 타입 힌트로 이뤄진 넓은 뜻의 local type inference다. Pierce–Turner의 알고리즘과도 같지 않다: 제약을 모아 풀지 않고 왼쪽부터 묶으며, subtyping이 아니라 coercion 표를 쓴다.

### Q2. 템플릿 인자 추론이 unification이 아니라는 것은 프로그램에서 어떻게 드러나는가?

A: `%T`는 선언 자리 하나에서만 묶이고(두 번 쓰면 'The template parameter `T` is already declared. ...'), 뒤의 `T` 인자는 묶인 타입으로의 변환 검사를 받는다. `fn pair(a %T, b T)`에서 `pair(1.5, 2)`는 통과하고 `pair(2, 1.5)`는 'Expected type `int`. Found `float`.'다(4.5절). 별칭이 펼쳐져 같은 `%T`가 두 번 나올 때도 첫 출현이 이긴다(`inferCtArgs`의 `hasCtParam` 분기, `src/sema_func.zig:2608`). 따라서 인자 순서가 결과를 바꾸고, lambda처럼 타입을 스스로 내지 못하는 인자는 타입을 묶는 인자 뒤에 와야 한다('Can not infer the template parameter `T` from the lambda ...'). HM이라면 두 출현을 같은 변수로 놓고 모든 제약을 모은 뒤 풀어 순서와 무관했을 것이다. 대신 Cyber는 암시적 변환과 overload를 같은 틀 안에 둘 수 있다.

### Q3. 단일 전진 통과인데 lambda 본문을 두 번 검사하는 이유와 그 대가는?

A: 결과 타입을 추론하는 lambda는 본문을 보기 전에는 시그니처가 없고, 시그니처 없이는 `return`의 값 검사 · `!`의 전파 · 소멸 문장을 만들 수 없다. 그래서 첫 검사는 타입만 적고(`noteInferRetValue`), proc을 버린 뒤 정한 시그니처로 다시 검사한다. 대가는 중첩에 대한 지수 비용(2^(d+1) − 2, 6.6절)과 되돌리기가 덮지 않는 부작용(첫 검사가 남긴 `reached` 표시)이다. 이것은 "통과는 하나지만 국소적으로 투기한다"는 Cyber sema의 일반 패턴의 한 예이고, overload 후보 시도 · 모호성 probe · 복합 대입의 `holdOperand`가 같은 패턴이다.

### Q4. 모호한 overload 호출을 오류로 만든 규칙에서, 인자가 호출식일 때 검사를 건너뛰는 이유는? 건너뛴 대가는?

A: 모호성 검사는 모든 후보를 probe로 맞춰 보고 되돌린다. 호출식 · lambda · 블록 인자는 후보마다 다시 분석되고, 분석이 템플릿 인스턴스를 만들거나 문장을 끌어올리는 등 되돌리기 어려운 흔적을 남길 수 있어 probe하지 않는다(`isProbeSafeArg`). 대가는 그런 호출에서 2단계의 선언 순서가 의미를 정한다는 것이다. 6.2절의 `h(get())`이 선언 순서에 따라 `option`과 `result`로 갈린다. 결정 문서가 스스로 "남는 구멍"으로 적었다.

### Q5. lazy function bodies가 사용자 코드에는 적용되지 않는 이유는? Zig와 무엇이 다른가?

A: Zig는 참조되지 않은 선언을 분석하지 않고 이것이 언어 의미다. 쓰지 않는 함수의 타입 오류가 숨는다. Cyber는 사용자에게 보이는 의미를 바꾸지 않으려고 대상을 core · 표준 모듈과 호스트가 표시한 모듈로 제한하고, 그 본문 전체는 오류 복구 모드의 테스트로 따로 지킨다(`project_startup_compile_cost.md`). 시작 비용의 대부분이 표준 라이브러리에서 오므로 이득은 거의 그대로 얻는다(`use os` + `print(1)` 17.8 ms → 9.8 ms). 6.10절이 사용자 파일과 사용자 모듈의 부르지 않는 함수 오류가 보고됨을 확인한다.

### Q6. lazy bodies의 "닿음" 판정을 IR 생성자(`ir.Buffer.newExpr`)에 둔 것의 장단점은?

A: 장점은 완전성의 논거가 단순해진다는 것이다. 함수를 가리키는 IR은 모두 그 생성자를 지나므로, "IR이 이름을 대는 참조"는 하나도 빠지지 않는다. 남는 것은 IR 밖의 참조(vtable, 이름으로 찾는 hook, 인스턴스)뿐이고 코드가 그것을 열거해 처리한다. 단점은 투기적 분석과의 상호작용이다. 버려진 overload 후보나 lambda 첫 검사가 만든 IR도 reached를 켜서, 실제로 쓰이지 않는 본문이 컴파일된다. 건전성 쪽(과대 근사)이라 허용되는 오차다.

### Q7. cte와 런타임의 의미 일치를 어떻게 보장하는가? 그 방법의 한계는?

A: 보장은 구조가 아니라 규칙과 테스트다. 0.4.20의 규칙은 "런타임과 같은 값, 런타임이 panic하는 자리는 같은 문구의 컴파일 오류"이고, 회귀 테스트는 같은 함수를 런타임과 `const`로 실행해 비교한다(`meta/ct_op_assign.cy`). 한계는 언어가 두 번 구현되어 있다는 사실 그 자체다. 새 문장 · 연산이 sema에 들어올 때 cte가 따라가지 않으면 'Unsupported' 오류(덜 나쁨)나 다른 값(F-20 · F-197처럼 나쁨)이 된다. 지금도 `while`, 문자열 보간, lambda가 cte에 없다(6.7절).

### Q8. 트리형 IR에서 left-to-right 평가를 보장하는 비용은 어디서 드는가?

A: 식을 분석하다 문장이 끌어올려질 때만 든다. 그때 `seqFlush`가 대기 중인 앞 피연산자를 숨은 지역 `_seq`에 먼저 계산한다. 상수 · 지역 읽기 · borrow · 자리 식은 등록하지 않으므로 대부분의 식은 IR이 그대로다. 비용은 지역 하나와 레지스터 하나(04장)이고, 진짜 비용은 경계 조건(오버로드 실패 뒤 `_seq` 복구, lambda 인자 앞의 방출, 지역 예약 경로의 제외)을 sema 곳곳에서 지켜야 한다는 구현 복잡도다.

### Q9. 전역 초기화 검사가 "도달 가능성"으로 판정하는 것이 왜 정적 검사로서 적절하고, 어디서 과하게 거부하는가?

A: 런타임 플래그는 모든 전역 접근에 비용을 붙이고, 초기화식의 함수 호출 금지는 매뉴얼 예제를 깨뜨린다. 호출 그래프 도달은 sema가 이미 지나가며 적는 정보(`recordGlobal`, `recordCall`, `recordIndirectCall`)로 계산되어 추가 통과가 거의 필요 없다. 과하게 거부하는 곳은 (1) 실행되지 않는 갈래의 접근, (2) 간접 호출이 하나라도 있으면 값으로 쓰인 모든 함수와 모든 trait 구현으로 번지는 근사다. 대처는 선언 순서이고, 오류 문구가 두 전역과 경유 함수를 짚는다.

### Q10. 단일 통과 구조를 유지하면서 non-lexical borrow 종료의 정밀도를 올리려면 무엇을 바꿔야 하는가?

A: 지금은 borrow의 끝을 소스 텍스트의 마지막 이름 언급 문장으로 근사한다(`lastNamingStmt`). 정밀도를 올리는 길은 둘이다. (1) IR을 만든 뒤 그 위에서 liveness를 계산하는 두 번째 통과를 들이는 것(Rust의 길). 그러면 borrow checking이 IR 생성과 분리되어야 하고, 지금 sema가 borrow 계수를 보며 내리는 결정(예: 버퍼 재사용, 암시적 move)도 그 결과를 기다려야 한다. (2) sema 안에서 블록 단위의 "이 블록 안에서 이름이 쓰이는가" 요약을 AST에서 미리 계산하는 것. 텍스트 스캔을 AST 스캔으로 바꾸는 것만으로도 주석 · 문자열 안의 언급을 빼는 정밀도는 얻지만, 반복문의 다음 반복 같은 제어 흐름 정보는 여전히 없다.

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
- Y. Futamura, "Partial Evaluation of Computation Process: An Approach to a Compiler-Compiler", Systems, Computers, Controls 2(5), 1971 (Higher-Order and Symbolic Computation 12(4), 1999 재수록).
- N. D. Jones, C. K. Gomard, P. Sestoft, Partial Evaluation and Automatic Program Generation, Prentice Hall, 1993.
- W. Taha, T. Sheard, "Multi-Stage Programming with Explicit Annotations", PEPM 1997.
- G. Dos Reis, B. Stroustrup, J. Maurer, "Generalized Constant Expressions, Revision 5", WG21 N2235, 2007-04-17.
- J. Bezanson, A. Edelman, S. Karpinski, V. B. Shah, "Julia: A Fresh Approach to Numerical Computing", SIAM Review 59(1), 2017.
- W. M. McKeeman, "Differential Testing for Software", Digital Technical Journal 10(1), 1998.
- ISO C++ 표준 [over.match], [over.match.best], [over.ics.rank], [temp.func.order]; G. Dos Reis, H. Sutter, J. Caves, "Refining Expression Evaluation Order for Idiomatic C++", WG21 P0145R3, 2016.
- Rust RFC 1211 "MIR"; Rust RFC 2094 "Non-lexical lifetimes"; rustc-dev-guide "Queries: demand-driven compilation".
- Zig Language Reference "comptime", `@setEvalBranchQuota`(기본 1000은 컴파일러 소스 `Sema.zig`의 `default_branch_quota`와 진단 문구로 확인).
- Clang User's Manual `-fconstexpr-steps`(기본 1,048,576); GCC Manual "C++ Dialect Options" `-fconstexpr-loop-limit` · `-fconstexpr-ops-limit`; rustc lint `long_running_const_eval`.
- Go `src/cmd/compile/README.md`(컴파일 단계: escape analysis는 IR 위의 middle end).
- T. Verwaest, M. Hölttä, "Blazingly fast parsing, part 2: lazy parsing", V8 blog, 2019 (https://v8.dev/blog/preparser).
- N. Wirth, Compiler Construction, Addison-Wesley, 1996(Oberon-0 단일 통과 컴파일러).

저장소:

- 결정: `docs/decisions/project_sema_split.md`, `project_overload_exact_match.md`, `project_operator_lookup.md`, `project_number_operands.md`, `project_eval_order.md`, `project_cte_op_assign.md`, `project_ct_eval_loop_result.md`, `project_type_const_members.md`, `project_global_init_order.md`, `project_startup_compile_cost.md`, `project_last_use.md`, `project_borrow_model.md`, `project_compiler_limits.md`, `project_error_sets.md`.
- 릴리스: `docs/releases/0.4.17.md`, `0.4.19.md` ~ `0.4.22.md`, `0.5.9.md`, `0.5.10.md`.
- 매뉴얼: `docs/docs.md` "Function overloading", "Inferred lambdas", "Compile-time execution", "Checking bodies on use.".
- 소스: `src/sema*.zig`, `src/cte.zig`, `src/ct_inline.zig`, `src/ir.zig`, `src/compiler.zig`, `src/global_init.zig`.
- 관련 장: [02 심볼과 타입](02-symbols-and-types.md)(템플릿 확장, `type X const:`), [04 바이트코드 생성](04-bytecode-gen.md)(IR 소비, 레지스터), [06 ownership · borrow](06-memory-ownership.md)(move · borrow · 문장 단위 borrow 종료), [07 코루틴](07-coroutines-concurrency.md)(`yield`, `suspend_`, `fiber_resume`), [11 설계 원칙 검토](11-design-principles-review.md)(Julia 검토 3.4).
