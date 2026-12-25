---
aliases: [설계 원칙 검토, design-principles-review, Cyber 설계 원칙]
tags:
  - study
  - cyber
  - language-design
  - design-principles
  - error-handling
  - type-system
---

# 11. 설계 원칙 검토: 다른 언어에서 가져온 것, 두고 온 것, 그리고 Cyber의 원칙 (0.5.13)

이 장은 저장소 커밋 `adade453`(Release 0.5.13, 2026-12-22)을 기준으로 한다. 소스 위치도 모두 이 커밋의 것이다. 실행
결과는 같은 커밋에서 ReleaseSafe로 빌드한 macOS aarch64 바이너리와 Linux aarch64(musl, 정적) 바이너리(`--version`은
`Cyber 0.5.13-DEV build-0-local`)로 얻었다. "예제로 보기" 절의 `x11_` 예제는 0.5.13 배포판의 Linux x86_64(glibc)
바이너리로 돌렸다. 실행으로 확인한 주장에는 "실행 확인", 소스만 읽은 주장에는 "코드 판독"이라고 적는다.

이 장의 앞 판은 0.5.10(`c2e4dbd0`) 기준이었다. 그 사이에 다음이 바뀌었다. 코드 생성이 트리 IR → MIR → 바이트코드로
바뀌었다(0.5.12, 트리 경로 삭제는 0.5.13). borrow 검사의 구멍을 닫는 작업이 이어졌다(0.5.11 ~ 0.5.13). 그리고
`s.spawn`(0.5.13)이 들어왔다. 0.5.10 판의 판정이 뒤집힌 곳은 본문에 "0.5.10 판은 …"으로 밝혔다.

이 장의 옛 판(0.4.x)은 세 검토(Nimony, Nim 2 · Lean 4 · Koka의 last-use, Julia 1.13)를 "가져올 것 / 두고 갈 것"의
제안서로 묶었다. 결정 문서와 릴리스 노트는 지금도 그 제안의 절 번호(`1.4 B`, `2.4 A` ~ `E`, `3.4 A` ~ `F` 등)를
가리킨다. 그래서 그 번호를 4절의 표마다 "옛 번호" 열로 남겨 두었다.

## 1. 한줄 요약

Cyber 0.4.16 ~ 0.5.13은 다른 언어의 메커니즘을 통째로 가져오지 않았다. 그 메커니즘이 지키려던 성질만, sema의 전진 통과
한 번으로 근사해 가져왔다.

- Perceus의 reuse는 텍스트로 찾은 마지막 사용과 런타임 유일성 검사로 가져왔다.
- NLL은 "이름이 마지막으로 나오는 문장"으로 가져왔다.
- Zig의 error set은 레이아웃 없는 정적 집합으로 가져왔다.

이 반복에서 두 원칙이 귀납된다. 하나는 "검사는 컴파일 타임, 런타임 표현은 그대로"이고, 다른 하나는 "조용히 틀린 값보다
컴파일 오류, 그다음 panic"이다. 두 원칙은 integer overflow, 런타임 exclusivity 표, 순환 panic에서 서로 부딪친다.

0.5.11 ~ 0.5.13은 그 부딪침을 대부분 panic 쪽으로 풀었다. 런타임 검사가 넷에서 다섯으로 늘고 기존 둘의 범위가
넓어졌다(9.2절). 0.5.12의 MIR은 "전진 통과 한 번의 근사"라는 방식 자체를 장기적으로 바꾸기로 한 첫 결정이다. 다만
0.5.13에서 MIR이 맡은 것은 코드 생성과 최적화뿐이고, borrow와 move 검사는 여전히 sema에 있다.

## 2. 이 장이 다루는 설계 문제

언어 설계 문헌에서 "원칙"은 두 종류다. 하나는 설계자가 먼저 선언하고 결정을 거기서 끌어내는 연역적 원칙이다. Nimony의
"hard real-time and embedded systems", Zig의 "no hidden control flow", Go의 "기능을 적게"가 그렇다. Nimony는 WCET 예측
가능성에서 GC와 JIT의 배제를 끌어냈다.

다른 하나는 결정이 쌓인 뒤 되풀이되는 기준을 모아 적는 귀납적 원칙이다. Cyber의 `docs/decisions/project_direction.md`
"0.5부터의 설계 원칙"(2026-11-30) 일곱 항목이 여기에 든다. 문서 스스로 "그때까지의 결정에서 되풀이된 기준을 모은다"고
적는다.

이 장의 질문은 셋이다.

1. 0.4.x에 다른 언어에서 "가져오자"고 한 항목이 0.5.13에서 실제로 어떻게 됐는가. 채택, 변형 채택, 기각, 미정 중
   무엇이고, 변형이면 원래 메커니즘과 무엇이 다른가.
2. 0.5.x에서 새로 생긴 결정은 다른 언어의 어떤 원칙과 같은 자리에 서고, 어디서 갈라지는가. 새 결정은 typed error set,
   newtype, integer overflow, 연산자 우선순위, structured concurrency, 줄 잇기, 그리고 0.5.11 ~ 0.5.13의 MIR, `s.spawn`,
   borrow 마감, 평가 순서, 컴파일러 한도다.
3. 코드와 결정 문서에서 귀납되는 원칙은 무엇이고, 그 원칙끼리 어디서 긴장하는가.

## 3. 이론적 배경과 계보

### 3.1 설계 원칙 문헌

- C. A. R. Hoare, "Hints on Programming Language Design"(Stanford AI Memo AIM-224, 1973. 같은 해 첫 POPL의 기조 강연)은
  언어 설계자의 일을 innovation이 아니라 consolidation으로 본다. 검증된 기능을 골라 합치는 일이라는 뜻이다. 기준으로는
  simplicity, security, fast translation, efficient object code, readability 다섯을 든다. 여기서 security는 틀린
  프로그램이 번역 시점이나 실행 시점의 검사에 걸려 기계 수준의 엉뚱한 동작으로 새지 않는 성질이다.
  - Cyber 원칙 3("새 키워드보다 있는 문법을 넓힌다")은 consolidation과, 9절의 원칙 B는 security와 같은 자리에 선다. 원칙
    5(진단 문구)에 대응하는 기준은 이 목록에 없다.
  - 원문은 이번에 열지 못했다. 메모 번호, 다섯 기준, consolidation 대목은 널리 인용되는 내용을 따랐고 원문과 대조하지
    못했다.
- N. Wirth, "On the Design of Programming Languages"(IFIP Congress 1974)는 기능을 늘리는 대신 줄이는 쪽을 설계의
  기본으로 둔다. 원문은 이번에 다시 읽지 않았다.
- zero-overhead principle(B. Stroustrup)은 두 문장으로 이루어진다. 앞 절반은 "What you don't use, you don't pay
  for"이고, 뒤 절반은 "What you do use, you couldn't hand code any better"다.
  - 앞 절반은 Stroustrup이 스스로 The Design and Evolution of C++(1994)를 출처로 든다. 뒤 절반은 그 뒤의 글 "Abstraction
    and the C++ machine model"(2004)에서 앞 절반에 이어 붙여 적은 꼴로 확인했다(stroustrup.com의 PDF, 검색 결과로 확인).
    1994년 책의 해당 쪽은 열지 못했고, 뒤 절반이 그 책에 같은 문구로 있는지는 확인하지 못했다.
  - Cyber 원칙 2("검사는 컴파일 타임에, 비용은 런타임에 두지 않는다")는 앞 절반과 같은 자리가 아니라 그보다 좁다.
    zero-overhead는 "쓰지 않는 기능"의 비용을 말하고, Cyber 원칙 2는 "쓰는 검사"의 비용을 컴파일 타임으로 옮기라고
    요구한다. 그리고 Cyber는 스스로 예외를 둔다(9.2절).
- Zig의 "no hidden control flow"(Zig 언어 개요 문서의 표어, 일반 지식)는 함수 호출처럼 보이지 않는 것은 함수를 부르지
  않는다는 원칙이다. Cyber는 전파 지점을 `!`로 하나하나 보이게 하는 점에서 이 원칙을 따른다. 그러나 숨은 대기를 하나
  둔다. `scope` 블록의 `return`이 fiber 합류를 기다리는 것이다(5.5절). 그래서 LSP가 그 자리에 Information 진단과 inlay
  hint `waits for fibers`를 단다.
- 직교성(orthogonality)을 설계 원칙으로 처음 내건 문헌으로 Algol 68 보고서가 흔히 꼽힌다. 이번에 최초 출처를 확인하지
  못해 이 장에서는 쓰지 않는다.

### 3.2 이 장이 다루는 메커니즘의 계보(짧게)

용어의 첫 설명은 앞 장들(00-glossary, 02, 06, 07)에 있다. 이 장에서 처음 쓰는 것과, 이 장의 비교에 필요한 계보만 적는다.

- typed error set: Zig가 원류다. 함수가 낼 수 있는 오류 이름의 정적 집합이고, 런타임에는 전역 정수 태그 하나다. 표기는
  `error{A, B}`, `E!T`이고, 합은 `||`, 열린 집합은 `anyerror`다. checked exception(CLU signals 1979, Java 1996)과 달리
  제어 흐름이 아니라 값이다.
  - 반환 타입을 `!T`로 쓰면 본문에서 집합을 추론한다. langref는 이 inferred error set이 함수를 generic으로 만들어 함수
    포인터를 얻기 어렵게 하고 재귀와 맞지 않는다고 적는다. 그 자리에서는 프로그래머가 명시 집합이나 `anyerror`를 적는다.
    컴파일러가 스스로 `anyerror`로 넓히는 것이 아니다.
- typed throws(Swift SE-0413, Jorge Revuelta · Torsten Lehmann · Doug Gregor, Swift 6.0에서 구현): `throws(E)` 타입
  하나를 시그니처에 싣는다. 제안서 스스로 untyped `throws`가 "remains a good default for most code"라고 적는다(SE-0413
  원문 확인, 2026-12-06).
- effect system(Lucassen & Gifford 1988): 식의 부수 효과를 타입과 함께 추적한다. effect.ts의 `Effect<A, E, R>`는
  TypeScript 위에서 이것을 라이브러리 수준으로 근사한 것이다. 결과 `A`, 오류 `E`, 필요한 context `R`을 세 타입
  파라미터로 나눈다(공식 문서의 `Effect<Success, Error, Requirements>`로 확인).
- newtype: Haskell 1.3의 "newtype mechanism"이 원류다. 기존 타입과 표현이 같고 타입 검사에서만 다른 타입을
  만든다("introduces a new type whose representation is the same as an existing type", Haskell 2010 Report 4.2.3).
  - 1.3에 도입됐다는 것은 haskell.org의 "from 1.2 to 1.3" 변경 문서로 확인했다. 1.3 Report의 발표 시점은 1996년으로
    알려져 있으나 원문에서 날짜를 확인하지 못했다.
  - 같은 자리에 있는 것은 Rust의 tuple struct `struct UserId(u64);`(+`#[repr(transparent)]`), Go의 defined type
    `type UserID int`, Nim의 `distinct`다. Go는 1.9에서 타입 별칭이 들어오며 spec이 "named type"을 "defined type"으로
    바꿔 불렀다.
- integer overflow 정책: Rust RFC 560("Integer overflow", 시작일 2014-06-30)은 `debug_assert!`가 켜진 빌드에서 검사를
  요구하고, 검사가 꺼지면 "two's complement wrap"으로 둔다. `INT_MIN / -1`과 `INT_MIN % -1`은 "unconditionally
  panic"이라고 적는다(원문 확인). Swift는 넘침을 trap으로, 감김을 `&+`로 둔다. Zig는 넘침을 illegal behavior로 두고 safe
  모드에서 panic한다.
- structured concurrency(M. Sústrik, "Structured Concurrency", 2016 블로그; N. J. Smith, "Notes on structured
  concurrency, or: Go statement considered harmful", 2018): 동시 작업의 lifetime을 어휘 범위에 묶는다. Trio의 nursery,
  Kotlin `coroutineScope`, Swift `withTaskGroup`(SE-0304), Java `StructuredTaskScope`(JEP 505, preview)가 이어받았다.
- last-use analysis와 reuse: Nim 2의 `lastReadOf`, Lean 4의 "Counting Immutable Beans"(Ullrich & de Moura, IFL 2019),
  Koka의 Perceus(Reinking · Xie · de Moura · Leijen, PLDI 2021)를 다룬다. Nim 2의 `lastReadOf`는 제어 흐름 분석으로
  마지막 읽기를 찾아 `=sink` + `=wasMoved`로 바꾼다.
  - 계보는 Lean이 먼저다. Perceus 논문은 스스로 "closely based on the reference counting algorithm in the Lean theorem
    prover"라고 적고, reset/reuse 기반 reuse analysis와 ownership 기반 RC가 Ullrich & de Moura의 것임을 밝힌다.
  - Perceus가 보탠 것은 셋이다. (1) precise RC: 제어 흐름이 명시적인 core 위에서 참조를 "as soon as possible" drop해
    살아 있는 참조만 남긴다. 이 성질을 garbage free라 부른다. (2) drop specialization과 reuse specialization. (3) linear
    resource calculus λ1 위의 정식화와, 건전성 및 garbage free의 증명.
  - reuse analysis는 `match` 분기마다 해체된 패턴을 같은 분기에서 할당되는 같은 크기의 생성자와 짝짓는다. 런타임
    `is-unique` 검사가 참이면 그 cell을 제자리에서 다시 쓴다. 이 최적화가 보장된다는 데서 FBIP(functional but
    in-place)라는 프로그래밍 방식의 이름이 나왔다.
  - Lean은 borrowed parameter 추론을 함께 둔다. Perceus는 "garbage free가 깨진다"는 이유로 borrowing을 future work로
    남겼다(논문 2.2 · 2.4 · 5 · 6절 원문 확인, 2026-12-06).

### 3.3 씌우지 말 것

- Cyber는 effect system을 구현하지 않았다. error set은 effect row가 아니라 평평한 이름 집합이고, 집합의 다형성은 `%E`
  파라미터 하나다.
- Cyber의 last-use는 liveness dataflow가 아니다. 옛 검토의 2.4 A(IR 위 역방향 liveness)는 기각됐다(4.2절). 0.5.12의
  MIR에는 역방향 값 활성 분석이 있지만(`src/mir_coalesce.zig`) 레지스터 합치기에만 쓰인다. borrow의 끝이나 move를
  판정하는 데는 쓰이지 않는다(5.8절).
- Cyber의 MIR은 Rust MIR, Swift SIL과 이름과 꼴(CFG, place 기반, SSA 아님)만 닮았다. 0.5.13에서 그 위에서 도는 borrow
  checker는 없다.
- Cyber의 newtype은 새 원시 타입 종류가 아니라 필드 하나짜리 값 struct다. 이 점이 Nim `distinct`, Go defined type과
  다르다.

## 4. 옛 검토의 사후 평가

판정 표기는 넷이다. 채택(제안대로), 변형 채택(목표는 같고 메커니즘이 다름), 기각(하지 않기로 결정), 미정(결정 없음 또는
미룸).

### 4.1 Nimony (옛 1절)

옛 검토의 출처는 "Nimony: Design principles"(nim-lang.org/araq/nimony.html, Araq's Musings, 2025-05-03, 05-10에 소폭
수정) 한 편이다. 이번에 원문을 다시 열어 이 장이 인용하는 대목을 확인했다(2026-12-06).

- "hard real-time and embedded systems"라는 목표와, WCET 요구가 "rules out just-in-time compilers and tracing garbage
  collectors"라는 연역.
- `ErrorCode` enum과 errno · Windows · HTTP 매핑.
- `.acyclic`이 기본이고 순환 가능 타입에 `.cyclic`을 붙인다는 것.
- `||` 병렬 `for` 반복자와, 하나의 `spawn`(컴파일러 plugin으로 구현).
- OOM 뒤 "execution continues", `{.raises.}` 표기.

글은 2025년의 설계 선언이다. nimony 저장소의 지금 구현 상태는 보지 않았다.

| 옛 번호 | 항목 | 판정 | 0.5.13의 사실 | 근거 |
| --- | --- | --- | --- | --- |
| 1.4 A | 표준 오류 어휘(Nimony `ErrorCode`) | 변형 채택 | 새 `errors` 모듈 대신 `os`가 고정 어휘를 돌려준다(0.4.16). 0.5.5에서 그 어휘가 이름 있는 집합 `os.Error`가 됐다. errno 양방향 매핑은 있고, HTTP 매핑 · `to_http_status`는 "쓰는 곳이 생길 때까지" 두지 않았다 | `project_os_error_names.md`, `project_error_sets.md` 사양 16 |
| 1.4 B | 순환 가능 타입의 정적 판정(`.acyclic`) | 기각(최적화로서), 미정(LSP 진단으로서) | 순환은 프로그램이나 spawn 스레드가 끝날 때 힙에 남은 객체 수로 찾아 panic한다(0.5.9, 실행 확인 7.7절). 끝에 한 번 세므로 정적 판정의 최적화 가치가 없어졌다. LSP 진단은 구현되지 않았다(`src/lsp/`에 해당 코드 없음, 코드 판독) | `project_ref_cycles.md` "하지 않은 것" |
| 1.4 C 1단계 | 인스턴스화 경로를 오류에 붙임 | 채택(0.4.16) | 'While specializing `describe[Circle]` here:'(실행 확인, 7.8절). `src/chunk.zig:881` | `docs/releases/0.4.16.md` |
| 1.4 C 2 · 3단계 | trait로 제약한 제네릭 본문의 정의 시점 검사 | 미정 | 결정 없음. trait 파라미터 함수는 본문에서 없는 메서드를 불러도, 그 함수를 부르기 전까지 통과한다(실행 확인, 7.8절). 0.5.10은 오히려 core · std 함수 본문을 "닿을 때만" 검사하도록 바꿨다(4.1.1). 0.5.13까지 그대로다 | `docs/releases/0.5.10.md` "성능" |
| 1.4 D | 구조적 병렬 루프(`\|\|`) | 변형 채택(0.5.13, 스레드의 블록 합류만) | 병렬 `for` 문법은 없다. 대신 `scope` 블록이 스레드를 묶는다: `s.spawn(func, {args}) -> Future[T]`. 블록은 떠나는 모든 길에서 그 스레드가 끝나기를 기다리고, 오류 · 시한에서는 기다리는 자리에 있는 스레드를 취소한다(실행 확인, 7.9절). 부모 스택의 borrow는 넘기지 못한다('Cannot borrow a value across threads. ...'). 0.5.10 판은 "스레드에는 블록 합류가 없다"고 적었다 | `project_scope_spawn.md`(2026-12-17), `docs/releases/0.5.13.md` "동시성" |
| 1.7 | 가져오지 않음: 통합 `spawn`, 플러그인 · NIF, OOM 계속 실행, 예외 + `.raises` | 유지 | 모두 그대로다. 오류는 `!T`와 0.5.5의 error set이고 예외는 없다. `s.spawn`도 fiber의 `s.start`와 나란한 별도 메서드라 "하나의 `spawn`"이 아니다 | — |

#### 4.1.1 정의 시점 검사와 lazy function bodies의 긴장

Nimony의 핵심 변경은 "performing complete type checking on generic code, not merely on generic instantiations"였다(옛
검토의 인용). Cyber는 0.5.10에 그 반대 방향의 결정을 하나 더했다. core와 표준 모듈의 함수 본문은 프로그램이 닿을 때만
컴파일한다(`src/compiler.zig:1465` `needsBody`, `Chunk.lazy_bodies`). 사용자 코드는 전처럼 모두 검사한다.

이 결정으로 `use os` + `print(1)`이 17.8 ms에서 9.8 ms로 줄었다(0.5.10 릴리스 노트의 측정, 기록 인용). 대가는
"프로그램이 닿지 않는 core · 표준 모듈 함수 본문의 컴파일 오류는 보고되지 않는다"는 것이다(`docs/releases/0.5.10.md`
호환성).

두 방향은 서로 다른 비용을 지킨다. 정의 시점 검사는 오류를 이르게 하고, LSP가 `T`에 대해 말할 수 있게 한다. 그 대신
컴파일 시간이 늘고, `#if`와 `#switch type.info(T)`로 타입별 분기를 하는 comptime 코드와 부딪친다. lazy bodies는 짧은
스크립트를 자주 시작하는 CodeAct 용도의 시작 비용을 지킨다. 그 대신 표준 라이브러리 본문의 오류를 사용자의 첫 호출
시점으로 밀어낸다.

이 갈등은 테스트 "Every body of the standard modules compiles."(`src/cli.zig:745`, 코드 판독)로 메우고 있다. 표준 모듈
전체를 `use`한 뒤 모든 본문을 검사하게 하는 테스트다. 즉 표준 라이브러리에 대해서는 "모든 본문을 검사한다"를 언어가
아니라 개발 절차로 옮겼다.

0.5.12는 같은 지표를 반대쪽으로 한 번 썼다. MIR을 기본으로 켜면서 `use os` + `print(1)` 시작이 약 9% 늘었고, 사용자
결정으로 1단계 예산을 "트리 대비 5% 안"에서 "startup +10% 이하"로 바꿨다(`project_mid_ir.md` "기본 전환", 기록 인용).
lazy bodies가 벌어 둔 시작 비용의 일부를 본문 실행 속도와 장기 구조에 쓴 셈이다(9.2절 7).

### 4.2 Nim 2 · Lean 4 · Koka: last-use (옛 2절)

옛 검토는 "하나의 분석(A)이 세 구멍을 함께 막는다"고 제안했다. 실제로는 A를 만들지 않고, 소비자 B ~ E를 각각 더 작은
메커니즘으로 넣었다. 결정은 2026-11-21(`project_last_use.md`), 릴리스는 0.4.17(2026-11-22)이다.

| 옛 번호 | 항목 | 판정 | 실제 메커니즘 | 근거 |
| --- | --- | --- | --- | --- |
| 2.4 A | IR 위 역방향 liveness | 기각(ownership 분석으로서). 전제는 0.5.12에 바뀜 | ownership 판정용으로는 만들지 않았다. "뒤에서 다시 쓰면 오류이므로 마지막 사용인지를 미리 알 필요가 없다". `project_mid_ir.md`가 기각의 사정으로 든 "그 분석을 돌릴 CFG가 없다"는 0.5.12의 MIR로 사라졌고, MIR 위의 역방향 값 활성 분석이 레지스터 합치기용으로 생겼다(`src/mir_coalesce.zig`). move · drop을 MIR 데이터 흐름으로 옮기는 일은 계획의 3단계로 남아 있다 | `project_last_use.md` 결정, `project_mid_ir.md` |
| 2.4 B | `Slice` 값 의미 / 버퍼 재사용 | 변형 채택 | 옛날의 틀린 결과는 API를 제자리 `&&` 메서드와 언제나 복사하는 `-ed` 메서드로 나누면서(2026-11-17) 먼저 사라졌다. 그 위에 "받는 쪽이 마지막 사용이면 버퍼 재사용"을 텍스트 조사로 넣었다 | `project_slice_append_aliasing.md` 결정 3, `src/sema_call.zig:367` `reuseSliceBuffer` |
| 2.4 C | borrow의 non-lexical lifetime | 변형 채택 | borrow는 같은 블록에서 그 이름이 마지막으로 나오는 문장까지 산다. liveness가 아니라 문장 텍스트의 단어 검색이다. 0.5.11부터 주석과 문자열의 글자 부분은 빼고 센다 | `project_borrow_model.md` "비어휘적 수명", `src/sema_stmt.zig:169` `lastNamingStmt` |
| 2.4 D | `NoCopy` 값의 암시적 move | 채택(의미는 Rust 쪽) | 값을 넘기는 자리는 모두 move이고 뒤 사용은 오류다. "마지막 사용"을 찾지 않는다 | `src/sema_move.zig:575` `canMoveImplicitly` |
| 2.4 E | 분기 안 move, 런타임 flag 없이 | 채택 | move하지 않은 분기 끝에 소멸을 넣고, 합류 뒤 지역 변수를 죽은 것으로 둔다 | `src/sema_stmt.zig:2766` `joinBranchMoves` |
| 2.7 1 | 정체성 "세 번째 단계 언어"를 적음 | 채택 | `project_direction.md` "정체성"(2026-11-20) | — |

#### 4.2.1 Perceus식 reuse와 Cyber의 버퍼 재사용

두 메커니즘은 "유일한 값의 메모리를 다음 값에 쓴다"는 목표만 같다.

| | Perceus (Koka) | Cyber 0.4.17 ~ 0.5.13 |
| --- | --- | --- |
| ownership 전달의 판정 | 컴파일러가 모든 변수에 대해 `dup` · `drop` 위치를 유도한다(precise RC). 인자는 owned로 넘어가고 callee가 소비한다 | `Slice`의 `appended` · `inserted` · `removed` · `+` 호출 하나에서 수신자 이름을 텍스트로 세고, 조건이 맞으면 `_reuse := move xs`로 바꾼다. 결과를 수신자에 다시 대입하는 꼴(`xs = xs.appended(v)`)은 이름이 지금 문장에 정확히 두 번 나오고 우변에 그 지역 변수가 아직 살아 있는 자리로 건너뛰는 길이 없어야 한다(`canLeaveAssign`이 `break` · `continue`와 바깥 `try` · `scope`로 가는 `!`를 막는다. 함수를 떠나는 `return`과 `!`는 괜찮다). 뒤 문장은 보지 않는다. 그 밖의 꼴은 수신자가 이 블록의 지역 변수이고, 이름이 지금 문장에 한 번만 나오고, 블록의 뒤 문장이 그 이름을 말하지 않아야 한다 |
| 마지막 사용의 정의 | 제어 흐름이 명시적인 core에 대한 syntax-directed 규칙(λ1의 owned 환경 Γ와 borrowed 환경 Δ). "마지막 사용"은 따로 찾는 대상이 아니라 `dup`이 필요 없는 사용이다 | 소스 텍스트의 단어 출현(`countNames`, `src/sema_stmt.zig:204`). 재사용 판정의 "뒤 문장이 이름을 말하는가"는 `lastNamingStmt`라 0.5.11부터 주석 · 문자열 글자 속의 이름을 빼고, 지금 문장 안의 출현 수는 날 텍스트로 센다 |
| 유일성 판정 | 런타임 `is-unique`(RC == 1) | 런타임 버퍼 유일성(제자리 메서드는 버퍼가 유일하지 않으면 먼저 복사) |
| 적용 범위 | `match`로 해체된 cell과 같은 분기의 같은 크기 생성자 할당 쌍 전부 | `Slice` 메서드 넷(`appended` · `inserted` · `removed` · `+`)의 지역 변수 수신자, `xs = xs.appended(v)` 꼴, 멤버 꼴 `s.xs = s.xs.appended(v)` |
| 정적 판정이 빗나갈 때 | 짝을 찾지 못하면 새로 할당한다. 유일하지 않으면 런타임에 복사 경로로 간다. 결과는 같다 | 보수적으로 틀린다: 이름을 더 많이 보면 재사용을 놓칠 뿐 결과는 같다 |
| 보장 | reuse가 언어의 보장이라 그 위에 알고리즘을 쓴다(FBIP) | 보장이 아니다. 같은 문장의 문자열 속 단어 하나, 뒤 문장의 구조체 리터럴 필드 이름 하나로 재사용이 꺼져도 진단이 없다 |

두 메커니즘의 가장 큰 차이는 분석이 놓인 층이다. Perceus는 effect를 evidence translation으로 걷어 낸 뒤의, 제어 흐름이
명시적인 core에서 돈다. Cyber의 조사는 IR을 만들기 전의 소스 텍스트에서 돈다. 0.5.12에 제어 흐름이 명시적인 층(MIR)이
생겼지만 이 조사는 옮겨 가지 않았다(코드 판독: `reuseSliceBuffer`는 sema에 있고 `src/mir_*.zig`에 재사용 판정이 없다).
그래서 Cyber의 last-use는 Perceus의 근사조차 아니다. 같은 목표를 겨눈 다른 종류의 판정이다. 건전성은 정적 판정이 아니라
런타임 버퍼 유일성 검사가 책임진다.

Perceus는 `dup`을 넣어 "마지막 사용이 아닌 사용"을 언제나 허용한다. Cyber의 `NoCopy` 값은 반대로 마지막 사용이 아닌
사용을 오류로 만든다(2.4 D). 즉 Cyber는 Perceus에서 reuse 절반(런타임 유일성 검사로 제자리 갱신)만 가져오고 precise RC는
가져오지 않았다.

옛 2.5의 목표는 "`move`를 프로그래머가 아니라 컴파일러가 다룬다"였다. Cyber는 이 목표를 값의 종류에 따라 갈라서 이뤘다.
복사 가능한 값(`str`, `[]T`)에서는 RC로, `NoCopy` 값에서는 Rust식 affine 규칙으로 이뤘다. Nim 2의 "증명하지 못하면
조용히 복사"는 끝내 받지 않았다. 그 결과 `NoCopy` 타입에는 성능 절벽이 숨지 않는다. 그 대신 프로그램의 뜻이 아니라 줄
하나를 더한 것 때문에 컴파일 오류가 생긴다(7.6절의 `last_use_error.cy`).

#### 4.2.2 NLL과 "이름이 마지막으로 나오는 문장"

Rust의 NLL(RFC 2094, 2017)은 MIR control-flow graph 위의 liveness로 region을 계산한다. Cyber는 sema가 트리 IR을 만들면서
borrow를 세고, 그 시점에는 CFG가 없다(`project_borrow_model.md`). 0.5.12부터 트리 IR 다음에 CFG인 MIR이 생기지만, borrow
검사는 그 앞의 sema에서 끝난다(5.8절).

그래서 CFG 대신 소스 텍스트를 본다. `lastNamingStmt`(`src/sema_stmt.zig:169`)가 같은 블록의 뒤 문장들의 텍스트를 훑어 그
이름이 마지막으로 나오는 문장을 찾고, 그 문장이 끝날 때 borrow 계수를 내린다. 마지막 문장이 반복문이나 `if`면 그 문장
전체가 끝날 때다. 함수, 타입, `const`, `global` 선언처럼 main 블록의 지역 변수를 읽을 수 없는 문장은
건너뛴다(`isStaticDecl`, `:190`). 뒤에 선언한 함수의 본문에 같은 이름이 있으면 borrow가 거기까지 늘어나던 결함을 고친
규칙이다(N-44).

이 근사의 성질:

- 건전성: 보수적이다. 텍스트에 이름이 더 나오면 borrow가 더 오래 살 뿐이다. 멤버 접근 `h.r`의 `r`은 세지 않고 `..r`은
  센다(`countNames`). 다른 지역 변수로 복사한 borrow(`r2 := r`)와 컨테이너에 담은 borrow는 따로
  센다(`docs/releases/0.4.17.md`).
- 예측 가능성: 프로그램의 뜻과 무관한 텍스트가 결과를 바꾼다.
  - 0.5.10까지는 문자열 속 단어도 셌다. 7.6절의 `nll_text.cy`에서는 `print('elem is gone')`의 문자열 속 `elem`이
    borrow를 그 줄까지 늘려, 앞의 `a << 4`가 컴파일 오류였다(0.5.10 바이너리로 다시 실행해 확인).
  - 0.5.11이 이 가운데 주석과 문자열의 글자 부분을 뺐다(`sema_borrow.codeText`, `src/sema_borrow.zig:573`). 보간 `%{x}`
    안은 코드라 센다. 계기는 지역 변수가 메모리를 관리하는 전역 변수를 빌리면, 그 지역 변수가 사는 동안 전역 변수에
    런타임 표시를 두게 한 일이다(N-51). 그 뒤로 이 판정이 런타임 panic까지 좌우하게
    됐다(`project_alias_exclusivity.md`). 0.5.13에서 `nll_text.cy`는 통과한다(실행 확인).
  - 남은 간극은 구조체 리터럴의 필드 이름이다. `P{elem: ...}`의 `elem`은 여전히 지역 변수 `elem`의 언급으로 세어져 'This
    needs exclusive access to `a`, but another borrow of it is alive.'가 된다(`nll_field.cy`, 실행 확인).
    `project_borrow_model.md`가 적은 동작이고 안전 쪽이다.
  - 같은 "이름 세기"가 두 자리에서 다른 규칙을 쓴다. 루프 back-edge 검사의 이름 세기는 필드 이름을
    빼는데(`isLiteralFieldName`, `src/sema_borrow.zig:700`) `lastNamingStmt`는 빼지 않는다. 텍스트 근사를 자리마다
    손으로 다듬은 결과다.
- 비용: 문장마다 뒤 문장의 텍스트를 훑으므로, 블록 길이에 대해 최악 O(n²)의 문자 검색이다. 측정값은 결정 문서에 없다.

### 4.3 Julia 1.13 (옛 3절)

| 옛 번호 | 항목 | 판정 | 0.5.13의 사실 | 근거 |
| --- | --- | --- | --- | --- |
| 3.4 A | 명령을 값으로(`Cmd` · `pipeline`) | 변형 채택(0.4.20, 0.4.21) | `os.cmd`. 실패한 종료는 `error.ExitStatus`, 파이프라인은 어느 단계든 실패하면 실패이고 `SIGPIPE`로 끝난 앞 단계는 성공. `run_status`는 `!ExecResult`. 0.4.21에서 시간 제한 · 중단 · 파일 리다이렉션 | `project_os_cmd.md` |
| 3.4 B 1 | 수 피연산자의 대칭 변환 | 채택(0.4.20) | `int op float`가 `float op int`와 같다. 산술과 비교, 컴파일 타임 평가 모두 | `project_number_operands.md` |
| 3.4 B 2 | 사용자 타입의 양쪽 연산자 조회 | 변형 채택(0.4.21) | 반사 메서드(`__rmul__`)가 아니라 모듈 수준 연산자 자유 함수. 피연산자 타입 하나를 선언한 모듈에만 둔다(orphan rule과 같은 뜻) | `project_operator_lookup.md` |
| 3.4 C | 오버로드 모호성은 오류 | 채택(0.4.21, 0.5.11에 범위 확대) | 먼저 경고로 넣어 걸리는 곳을 센 뒤(의도된 테스트 하나) 같은 날 오류로 올렸다. 0.5.11은 호출식 인자의 모호성도 오류로 했다(O-23). 또 템플릿 오버로드 여럿이 맞으면 선언 순서가 아니라 더 좁은 꼴이 이기게 했다 | `project_overload_exact_match.md` 끝 절, `docs/releases/0.5.11.md` 호환성 |
| 3.4 D | 루프로 낮추는 컬렉션 식 | 기각 | 꼴(`[]int{x * 2 from xs \|x\| if x > limit}`)까지 정한 뒤 넣지 않기로 했다(2026-11-25). `map` · `filter` 메서드도 없다(`src/builtins/core.cy`에 없음, 코드 판독). 다만 걸림돌이던 캡처 제약은 0.5.0의 값 복사 캡처로 사라졌다 | `project_collection_expr.md`(옛 판 3.4 D · 3.7의 결정 기록을 옮긴 것), `project_closure_copy_capture.md` |
| 3.4 E | REPL 조회 명령 | 채택(0.4.20) | `.doc` · `.which` · `.bc` · `.help`. `?name`은 넣지 않음 | `project_repl_commands.md` |
| 3.4 F | 컴파일 타임에 검증되는 리터럴 | 미정(미룸) | 비용이 작은 대안만 넣었다: `regex.compile` · `peg.compile`의 문자열 리터럴을 미리 컴파일해 진단(0.4.21, `CL_HINT_PATTERN_LITERAL`) | `docs/releases/0.4.21.md`, LSP 설계 19절 |

Julia 검토는 세 검토 가운데 채택률이 가장 높다. 이유는 구조적이다. 가져온 것이 모두 언어의 핵심(동적 다중 디스패치, JIT
특수화)이 아니라 "스크립트 언어로 쓰기 좋게 다듬은 바깥"이었다. 그 대부분은 sema의 오버로드 · 연산자 조회 규칙이나 표준
라이브러리라 기존 코드를 깨지 않았다(3.4 C만 깨는 변경이었다).

### 4.4 세 검토의 공통 패턴

- 완결된 메커니즘(liveness, precise RC, 정의 시점 검사, 다중 디스패치)은 가져오지 않았다. 가져온 것은 메커니즘이 지키는
  성질 하나와, 그 성질을 sema의 전진 통과 한 번에서 근사하는 규칙이다.
- 근사는 언제나 보수적인 쪽으로 틀린다. 더 많이 거절하거나 최적화를 놓친다. 그 대가는 건전성이 아니라 예측 가능성과
  표현력이다.
- 채택 순서는 "거절하던 코드를 받아들이는 쪽"이 먼저였다(옛 2.7 3의 추천: C부터). 0.5부터는 원칙 7로 깨는 변경도
  허용됐지만, 실제로 깨는 변경은 대부분 "조용히 틀리던 코드를 오류로 바꾸는" 쪽이다(5절).
- 0.5.11 ~ 0.5.13은 이 패턴의 비용 청구서였다.
  - 근사의 빈칸이 건전성 구멍으로 드러났다. 등록부 6절 N-1 ~ N-61 가운데 30건이 건전성 구멍 ·
    use-after-free다(`project_mid_ir.md`가 2026-12-14에 센 값).
  - 그것을 닫는 규칙은 다시 sema에 표면 문법별로 쌓였다. 2026-12-09에서 12-14 사이에 `sema_alias.zig`는 1,179 → 2,533줄,
    `sema_borrow.zig`는 1,543 → 2,130줄이 됐다. 0.5.13에서는 3,000줄과 2,141줄이다.
  - `project_mid_ir.md`는 이것을 "한 층이 없어서 생긴 증상"이라 부르고, 완결된 메커니즘(CFG 위 데이터 흐름) 쪽으로
    방향을 돌렸다(5.8절).

## 5. 0.5.x의 새 결정과 다른 언어의 원칙

4절의 세 검토는 남의 메커니즘을 놓고 "무엇을 가져올까"를 물었다. 0.5.x의 결정은 방향이 반대다. 예제나 사용자의 질문이
Cyber 안의 마찰을 먼저 드러냈고, 다른 언어는 그 뒤에 설계 공간의 좌표로 불려 나왔다. 그래서 아래 각 절은 같은 순서를
따른다.

1. 계기가 된 문제.
2. 그 문제의 설계 공간(다른 언어가 고른 점).
3. Cyber가 고른 점과 버린 안.
4. 그 선택이 9절의 어느 원칙에서 나왔고 어떤 비용을 남겼는가.

4.4절의 패턴(성질만 가져오고 sema의 전진 통과 한 번으로 근사)이 여기서도 되풀이되는지가 읽는 기준이다.

### 5.1 typed error set (0.5.5 ~ 0.5.11)

결정 문서는 `docs/decisions/project_error_sets.md`(2026-11-30)다. 계기는 effect.ts의 `Effect<A, E, R>` 논의였다. E
채널을 먼저 열고, R 채널(암시적 context)은 같은 규칙을 다시 쓸 다음 과제로 남겼다.

#### 설계 공간

결정 문서가 비교한 여섯 언어에서 Rust를 뺀 다섯과 Cyber를 축으로 다시 쓰면 아래 표와 같다. 이 장에서 SE-0413, KEEP-0441
· 0462, effect.ts의 `catchTag` 문서를 다시 확인했다(2026-12-06). Roc 열은 결정 문서의 조사(Zulip 토론)를 그대로 옮긴
것이고 1차 문서로 확인하지 못했다. 지금 Roc tutorial(Roc 0.1.0 대상)은 오류를 `Try(ok, err)`의 `Err` 태그로 설명하지만,
open tag union이 합쳐지는 것은 다루지 않는다.

| 축 | Zig | Swift SE-0413 | Kotlin rich errors(KEEP-0441 · 0462) | Roc | effect.ts | Cyber 0.5.13 |
| --- | --- | --- | --- | --- | --- | --- |
| 런타임 표현 | 전역 정수 태그 | `Error` 준수 값(boxing 가능) | `error class` 객체 | 태그 + payload(미확인) | JS 객체 | 전역 심볼. `E!T`는 `!T`와 레이아웃이 같다 |
| 집합 | 이름의 집합 | 타입 하나 | 오류 타입의 union | 열린 태그 union(미확인) | TS union | 이름의 집합 |
| 합 | `\|\|` | 없음 | `\|`, 중복 제거 | 열린 union끼리 합쳐짐(미확인) | TS가 계산 | `\|\|`(타입 피연산자의 비트 OR 재해석) |
| 추론 | `!T` 본문에서 추론(inferred error set) | 클로저에 제한 | 일반 타입 추론 | 호출한 함수의 태그를 모음(미확인) | TS 추론 | 선언된 함수는 추론하지 않음. `!else` · `try`의 `err`와 `scope` 블록만 지역적으로 추론 |
| 다형성 | inferred set은 함수 포인터 · 재귀와 맞지 않아 명시 집합이나 `anyerror`를 적음 | 제네릭 `E` 하나 | union 하나에 `E : Error` 하나 | row 다형성(미확인) | TS 제네릭 | `%E!%T` 하나(0.5.10) |
| 데이터 | 없음(`Diagnostics` 관용구) | 있음 | 있음 | 있음 | 있음 | 없음(`Diag` 인자) |

Kotlin rich errors의 상태는 2026-12-06에 다시 확인했다. KEEP-0441 "Rich Errors, aka Error Union Types: Motivation and
Rationale"(M. Zarečenskij · R. Venediktov)은 "Design review", KEEP-0462 "Rich Errors, aka Error Union Types"는 "Public
discussion"이다. Kotlin 2.4.0, 2.4.20, 2.5.0-RC2(2026-11-25)의 what's new에 rich errors는 없다.

두 문서 사이에 설계가 움직였다는 점도 적어 둔다. 0441은 `Error`를 `Any`와 나란한 별도 계층으로 두고 `?.`을 오류에
넓혔다. 0462는 `Error`를 `Any`의 subtype으로 두고 nullability 연산자를 넓히지 않으며, error-safe call `|.`을 새로 둔다.
표의 Kotlin 열은 0462 기준이다.

#### Cyber의 메커니즘

- 타입: error set은 64비트 `.raw` 타입이고 `Raw.err_set: ?*ErrorSet`가 정렬된 심볼 id를 든다(`src/types.zig:889`).
  원소가 같은 집합은 `Sema.err_set_map`으로 같은 타입이 된다(`src/sema.zig:1546` `unionErrorSets`). `Result[T, E]`의
  파라미터가 둘이 됐고 `!T`는 `Result[T, error]`다.
- 검사를 맡는 곳은 다음과 같다.
  - 대상 집합으로의 암시 변환(`fitTarget`, `src/sema_err.zig:236`).
  - `!` 전파의 부분집합 검사(`checkPropagate`, `:348`).
  - 비교 리터럴의 이름 검사(`checkCompareLit`, `:380`).
  - `try` 블록 `err`의 합(`joinErrTypes`, `:394`).
  - `switch` 완전성(`src/sema_switch.zig:787` `reportUnhandledCases`, 빠진 case를 채우는 fix는 `:827`).
- 변성: 함수와 trait 메서드의 반환 집합은 공변이다(0.5.7, `sigFits` · `retFits`, `src/sema_err.zig:151` · `:163`).
  파라미터는 불공변이다. 반공변은 건전하지만, 오버로드 맞추기를 단순하게 두려고 열지 않았다. 컨테이너 안의
  집합(`[]A!T`)은 쓰기가 있어 불공변이다.
- 다형성: `%E!%T`(0.5.10)가 결과 인자의 집합을 `E`로 묶는다(`src/sema_func.zig:3212` `inferCtArgs`의 `.error_union`
  분기, `:3289`). 계기는 `retry(policy, op fn() -> !%T) -> !T`다. 이 함수가 `http.Error!Response`를 열린 `!Response`로
  넓혀 `retry_if`의 `err == error.TimedOt` 오타를 잡지 못했다. Kotlin · Swift처럼 "오류 타입 파라미터 하나"이고 합의
  추론(`E1 || E2`)은 없다.
- FFI 경계: 레이아웃이 같아 Zig 쪽 네이티브 함수는 바뀌지 않는다. 대신 `#[bind]` 함수의 직접 호출 뒤에 opcode
  `chk_err_set`을 넣어, 집합 밖 이름이면 panic한다(`src/bc_emit.zig:507` `push_chk_err_set`, `src/vm.zig:1595`
  `zCheckErrSet`). 원칙 2의 예외다(9.2절).
  - 0.5.10까지는 함수 값과 vtable 호출을 검사하지 않았다. 그래서 집합 밖 이름이 `else` 없는 `switch`에 닿으면 호스트가
    abort했다(등록부 O-15). 0.5.11이 그 자리도 막았다.
  - 함수 포인터, 함수 union, trait 호출 뒤에는 결과 타입이 닫힌 집합일 때 동적 꼴의 검사를 넣는다(`src/bc_emit.zig:518`
    `push_chk_err_set_dyn_reg`, 넣는 자리는 `src/mir_bc.zig:2233` ~ `:2247`. 코드 판독).
  - 회귀 시험도 확인했다. `src/lib_test/api.zig:234` "A bind function that returns an error set panics for an error
    outside the set."가 trait 호출까지 다루고, `adade453`의 lib 시험 214개가 모두 통과한다.

#### 다른 언어의 원칙과의 대조

- Zig와 같은 자리: 오류는 이름뿐이고, 집합은 런타임 표현이 없는 정적 정보다. 다른 점은 추론이다. Zig는 `!T` 본문에서
  집합을 추론하고, 그 추론이 닿지 않는 함수 포인터와 재귀에서는 프로그래머가 명시 집합이나 `anyerror`를 적는다. Cyber는
  선언된 함수의 집합을 추론하지 않고 열린 `!T`를 그대로 둔다. 추론은 호출 순서와 재귀에 의존하는 전역적인 일이라, sema의
  전진 통과 하나에 넣지 않으려는 선택이다.
- Swift SE-0413과 반대 방향: Swift는 typed throws를 "특정한 경우의 도구"로 두고 untyped를 기본으로 권한다. Cyber는 표준
  모듈의 공개 `-> !T`를 실패 경로가 정해져 있으면 닫힌 집합으로 쓰라고 정했다(사양 15).
  - 근거는 용도다. tars-agent에서 모델이 쓴 스크립트는 오류 이름으로 분기하고, 오타 난 이름과의 비교는 컴파일된 채 죽은
    분기가 된다. 7.1절의 `error_set_typo.cy`가 그 구멍이 닫힌 모습이다.
  - Swift의 기본값 논증은 "API 진화 시 오류 타입을 늘리면 깨진다"는 라이브러리 저자 쪽 비용에 무게를 둔다. Cyber는 그
    비용을 원칙 7(1.0 전 깨는 변경 허용)과 `else` 힌트(`CL_HINT_SWITCH_ELSE`, 받는 이름이 셋 이하일 때만)로 받는다.
- Kotlin rich errors와 같은 이유: Kotlin은 `error class`에 superclass, superinterface, generic parameter를 금지한다.
  KEEP-0441이 든 이유는 둘이다. 평평한 계층은 "to form only disjoint unions", generic 금지는 "to keep unions tractable
  and prevent exponential type inference"다. Cyber의 이름뿐인 오류는 처음부터 이 두 성질을 만족한다. 원소가 서로소이고,
  합은 정렬된 id 집합의 합집합이다.
  - 전파 연산자는 Kotlin 쪽이 아직 열려 있다. 0441은 `?` · `try` 꼴을 "exploring options"로 남겼고, 0462는 `|.`과 표준
    함수 `ifError` · `throwIfError`까지만 정했다. Cyber에는 `!`, `!else`, `try`가 error set 이전부터 있었다.
  - 다른 점은 데이터다. Cyber는 payload를 두지 않는다(2026-11-24 결정). 데이터를 실으면 `!T`의 레이아웃, `Sendable`,
    비교, 출력이 모두 바뀌어 원칙 2와 부딪친다.
- effect.ts · effect system과의 거리: effect.ts의 `catchTag`는 처리한 태그를 `E`에서 뺀다. 이것이 좁히기다. 공식 문서의
  예에서 `Effect<string, HttpError | ValidationError, never>`가 `Effect<string, ValidationError, never>`가 된다(v3
  문서로 확인). Cyber에는 좁히기가 없다. `!else |err|`의 `err`는 결과 집합 그대로이고, 처리하고 남은 이름의 집합 타입을
  만드는 연산은 없다. effect system 계보에서 Cyber가 받은 것은 "E 채널을 시그니처에 싣는다"까지다.
- 표기의 원칙: 합 연산자로 새 기호 대신 비트 OR `||`를 재해석했다(원칙 3). 홑 `|`는 캡처 구분자(`|err|`)라, 중위
  연산자로 쓰면 `if opt |v|:`와 부딪친다. Zig의 함정 `A || B!T`(`A || (B!T)`)는 괄호를 쓰라는 컴파일 오류로 막았다.

#### 예제로 보기: 좁히기를 손으로 적기

집합의 이름 셋 가운데 하나(`NotFound`)를 처리하고 나머지 둘만 돌려주는 함수를 적어 본다. effect.ts의 `catchTag`가
타입으로 하는 일이다. 먼저 떠오르는 꼴은 `!else |err|:` 안에서 `if err == .NotFound: return default` 뒤에 `return err`를
두는 것이다. 그러나 이 꼴은 거절된다(`x11_set_narrow_err.cy`): 'Expected `ReadError!int`, found `LoadError`. The error
set `ReadError` does not have `error.NotFound`. Add it to `ReadError`, or handle the error before with `!else`, `try` or
`switch`.' 비교 뒤에도 `err`의 타입은 `LoadError` 그대로다. 받아들여지는 것은 이름을 하나씩 다시 적는 꼴이다.

```cy
-- x11_set_narrow_ok.cy
type LoadError error:
    case NotFound
    case Denied
    case Syntax

type ReadError error:
    case Denied
    case Syntax

fn load(path str) -> LoadError!int:
    if path == '': return .NotFound
    if path == 'x': return .Denied
    return 1

fn load_or(path str, default int) -> ReadError!int:
    return load(path) !else |err|:
        switch err:
            case .NotFound: return default
            case .Denied: return .Denied
            case .Syntax: return .Syntax

print(load_or('', 7)!)
try:
    print(load_or('x', 7)!)
else |err|:
    print(err)
```

```
7
error.Denied
exit=0
```

`case .Denied: return .Denied`는 런타임에 아무것도 바꾸지 않는다. 같은 심볼을 다른 정적 집합의 값으로 다시 만들 뿐이다.
그래도 이 중복으로 얻는 검사가 하나 있다. `LoadError`에 이름을 더하면 이 `switch`가 완전하지 않다는 오류가 난다. 그래서
새 오류를 흘려보낼지 처리할지를 이 자리에서 정하게 된다.

뒤의 두 줄을 `else: return err`로 줄일 수는 없다. `else`의 `err`도 전체 집합이라 위와 같은 오류다(실행 확인). Zig는
`switch`의 `else => |e|`에서 남은 이름만 담은 집합을 준다(일반 지식, 실행하지 않음). Cyber가 그 한 자리만 좁히는 것도
전진 통과와 부딪치지 않는다. 그래서 좁히기의 최소 후보는 흐름 민감 타이핑이 아니라 이 `else` 분기다.

### 5.2 newtype (0.5.4)

결정 문서는 `docs/decisions/project_branded_types.md`(2026-11-30)다. 표기는 네 가지다.

- `type UserId(int)`: 이름 없는 필드 하나를 둔다. 필드 이름은 `0`이다.
- `type Email(-str)`: private 필드.
- `type Title(use str)`: 메서드를 물려받는다.
- `with Ops[`+`, `-`, `<`]`: 연산자를 골라 연다(opt-in).

| 언어 | 메커니즘 | 바탕 연산자 | 메서드 | 변환 |
| --- | --- | --- | --- | --- |
| Haskell `newtype` | 표현 같은 새 타입(Haskell 1.3) | 없음. 연산은 type class 인스턴스다. 표준 `deriving`은 `Eq` · `Ord` · `Show` 등 정해진 class만, GHC 확장 `GeneralizedNewtypeDeriving`은 바탕 타입의 인스턴스(`Num` 등)를 그대로 가져옴 | 해당 없음 | 생성자 · 패턴 |
| Rust tuple struct | 필드 하나 struct, `#[repr(transparent)]` | 없음. `derive`(비교 · 해시), 산술은 `impl Add` 손으로 | 없음 | `UserId(5)`, `.0` |
| Go defined type | 바탕 타입과 같은 표현의 새 타입(Go 1.9부터 "defined type") | 모두 열림(같은 타입끼리) | 물려받지 않음 | `UserID(5)`, `int(u)`, 타입 없는 상수는 암시 변환 |
| Nim `distinct` | 새 원시 타입 | 기본 없음, `{.borrow.}`로 골라 빌려 옴 | 없음 | `UserId(5)`, `int(u)` |
| Cyber | 필드 하나 값 struct | 기본 없음, `with Ops[...]`로 골라 엶 | `use`로 물려받기 선택 | `UserId{5}`, `.0`, `int(u)` |

Cyber의 메커니즘은 Rust의 표현(필드 하나 struct, 할당 없음)에 Nim의 opt-in 연산자를 얹은 것이다. `with Ops[...]`는 trait
구현이 아니다. core의 표지 `Ops`로 풀리면 연산자 목록으로 읽혀 `Struct.field_ops` 비트로 남는다(`src/sema_type.zig:1355`
`resolveOpsImpl`, `:1404` `checkOpsField`). sema는 `a + b`를 `T{a.0 + b.0}`로 낮춘다(`src/sema_expr.zig:3681`
`fieldOpOf`). 새 타입 종류를 두는 안(Nim `distinct`, 결정 문서의 안 C)은 `.int` 종류 분기 34곳 넘게를 모두 통과시켜야
해서 기각했다.

다른 언어의 원칙과의 대조:

- Go는 "바탕 연산자 전부"를 고른다. 단순하지만 `UserID * UserID`처럼 뜻 없는 연산이 열린다. Cyber는 그 안을 기각했고,
  "맨 `with Ops` = 전부"와 "종류별 묶음(`arith` · `ord`)"도 기각했다. 고른 것은 "선언이 이름으로 적은 연산자만"이다(원칙
  1). 근거는 "어떤 연산이 뜻이 있는지는 값의 의미가 정한다"이다. 길이에는 `+ -`만 뜻이 있고, 돈의 `* /`에는 반올림
  정책이 따로 있다.
- Haskell · Rust는 type class · trait의 `deriving`으로 보일러플레이트를 줄인다. Cyber는 `==`, `Map` 키(필드 해시,
  `AutoHash`의 `.struct` 분기), 출력을 선언 없이 열어 같은 효과를 얻었다. 즉 "비교 · 해시는 구조에서, 산술은 선언에서"로
  갈랐다.
- 다른 피연산자 타입이 필요한 연산(`Meters * float`)은 연산자 메서드로 선언한다(7.2절). Rust
  `impl Mul<f64> for Meters`와 같은 자리다.
- 한계는 둘이다.
  - 수가 아닌 필드(`str`)의 `+`와 `<`는 `Ops`로 열 수 없다. 관리형 값의 ownership(복사 · move)을 낮추기에서 다뤄야 하기
    때문이다(코드 판독, 결정 문서 "구현").
  - 필드 둘 이상의 이름 없는 tuple(`(int, str)`)은 받지 않는다. `x.0.1`이 실수 리터럴 토큰과 부딪치기 때문이다. Rust가
    `x.0.1`의 토큰화에서 겪은 문제와 같다(결정 문서의 서술).

### 5.3 integer overflow (0.5.0)

결정 문서는 `docs/decisions/project_int_overflow.md`(2026-11-26)다. Fibonacci 예제에서 F(93)이 `int`를 넘는 자리가
계기였다.

| 언어 | 부호 있는 `+ - *` 넘침 | `MIN / -1` | `x % -1` | 감김 · 확인 |
| --- | --- | --- | --- | --- |
| C | 정의되지 않은 동작 | 정의되지 않은 동작 | 정의되지 않은 동작(`MIN % -1`) | 부호 없는 정수만 감김 |
| Rust (RFC 560) | `debug_assert!` 켠 빌드는 panic, 끈 빌드는 감김 | 언제나 panic | `MIN % -1` 언제나 panic | `wrapping_*`, `checked_*`, `saturating_*`, `overflowing_*` |
| Swift | trap | trap('Division results in an overflow') | `MIN % -1`은 trap('Division results in an overflow in remainder operation'). `remainderReportingOverflow`는 `(0, true)` | `&+ &- &*`, `addingReportingOverflow` |
| Zig | illegal behavior, safe 모드 panic | `@divTrunc`의 caller 조건이 `MIN, -1`을 배제(safe 모드 panic) | `@rem`의 caller 조건은 `denominator != 0`뿐이라 `MIN, -1`을 배제하지 않는다. 값 0은 결정 문서의 서술이고 langref에는 적혀 있지 않다 | `+%`, `+\|`, `@addWithOverflow` |
| Cyber 0.5.0 ~ | 언제나 'Integer overflow.' panic | panic | 언제나 0 | `wrapping_*`, `checked_*`(메서드. 0.5.13에 `checked_div` · `checked_rem` 추가) |

Cyber 쪽의 특징은 셋이다.

1. 빌드 모드와 무관하다. VM이 하나라서(`project_direction.md` "백엔드") Rust처럼 debug와 release의 동작이 갈릴 자리가
   없다. Rust RFC 560이 debug와 release를 가른 이유는 넘침 검사의 런타임 비용이고, Cyber는 그 비용을 언제나 낸다.
   - 비용의 예로, `s += 1` 한 문장이 4칸(`add_i16`)에서 5칸(`add_i16_ovf`)이 됐다(결정 문서 "비용").
   - VM 쪽은 `__builtin_add_overflow` 계열에 폭 검사를 더한 `INT_OVF_BINOP`이다(`src/vm.c:341`, `CASE(AddOvf)`는
     `:1867`). 생성은 `src/bc_emit.zig:590` `ovfBits`와 MIR 쪽 `src/mir_bc.zig:1899` `genBinop`이다. 0.5.10의
     `bc_gen.zig` `gen_int_ovf`는 트리 경로와 함께 지워졌다.
2. `x % -1`은 수학적으로 넘침이 없으므로 0이다. Rust와 Swift는 `MIN % -1`을 넘침으로 보고 각각 panic, trap한다. 둘 다
   나눗셈과 나머지를 한 연산의 두 결과로 본다. Zig langref는 `@rem`에서 이 경우를 배제하지 않는다(위 표).
   `int.min / -1`은 Cyber에서도 panic이다. 0.4.x까지 `int.min / -1`과 `int.min % -1`은 C의 정의되지 않은
   동작이었고(F-220, `IDIV` · `IMOD`), x86_64에서는 SIGFPE로 임베딩 호스트가 죽을 수 있었다.
3. raw 정수(`byte`, `r16`, `r32`, `r64`)는 감긴다. Zig가 부호 없는 정수도 검사하는 것과 다르다. Cyber의 raw는 C의 부호
   없는 정수처럼 해시, 주소, 마스크에 쓰인다는 판단이다. 감김 연산자(`+%`)는 두지 않고 메서드로만 두었다. 연산자를 두면
   토크나이저, 파서, tree-sitter, 포매터를 모두 바꿔야 하는데, 쓰는 자리(해시 · 난수)는 드물기 때문이다.

같은 결정이 float → int 변환에도 이어졌다. NaN이나 범위 밖 값의 결과가 플랫폼마다 다르던 변환이다(F-222). Rust `as`의
포화(NaN은 0)를 따르지 않고, NaN이나 범위 밖이면 panic한다. "포화가 필요하면 범위를 먼저 검사한다." 이것이 9절의 원칙
B("조용히 틀린 값보다 panic")가 가장 선명하게 드러난 자리다.

#### 예제로 보기: 같은 네 식을 아홉 실행 환경에서

정책의 차이는 같은 입력을 넣어 보면 드러난다. 컴파일러가 상수로 접지 않도록 정적 언어에서는 피연산자를 명령줄 인자로
넘겼다. 64비트 정수 기준이고, Linux x86_64에서 모두 실행한 결과다(gcc 13.3 `-O2`, rustc 1.97.0, go 1.27.5, Python 3.13,
Ruby 3.3, Node 22, Perl 5.38).

| 환경 | `MAX + 1` | `1 << 64` | `MIN % -1` | NaN → 정수 |
| --- | --- | --- | --- | --- |
| C | `-9223372036854775808`(UB) | `1`(UB) | SIGFPE, 종료 136(UB) | `-9223372036854775808`(UB) |
| Rust debug | panic | panic | panic | `0` |
| Rust `-O` | `-9223372036854775808` | `1` | panic | `0` |
| Go | `-9223372036854775808` | `0` | `0` | `-9223372036854775808`(구현 정의) |
| Python | `9223372036854775808` | `18446744073709551616` | `0` | `ValueError` |
| Ruby | `9223372036854775808` | `18446744073709551616` | `0` | `FloatDomainError` |
| Node(`Number`) | `9223372036854776000` | `1` | `-0` | `0`(`NaN \| 0`) |
| Perl | `9223372036854775808` | `0` | `0` | `NaN`(`int` 결과) |
| Cyber 0.5.13 | panic | `0` | `0` | panic |

결과를 보면 언어는 세 무리로 나뉜다.

- 정수를 넓혀서 문제를 없앤 언어: Python, Ruby.
- 폭 안에서 감거나 다른 수 표현으로 옮겨 조용한 값을 내는 언어: C, Rust `-O`, Go, Node, Perl.
- 멈추는 언어: Rust debug, Cyber.

Cyber가 대신하려는 언어는 Python · Perl인데 정수 폭은 C · Rust 쪽이다. 넘침 panic이 필요한 까닭이 여기에 있다.
Python에서 옮긴 스크립트가 큰 수에서 조용히 음수를 내는 것이 가장 나쁜 결과이기 때문이다. C의 SIGFPE는 5.3의 2가 적은
"임베딩 호스트가 죽을 수 있었다"의 실물이다.

Cyber 안에서는 같은 원칙이 연산마다 다른 답을 낸다.

```cy
-- x11_b_ladder.cy
fn half(n int) -> int:
    return 100 / n

n := 64
print(1 << n)                 -- 값: 폭 이상의 시프트는 0
print(int.min % -1)           -- 값: 수학적으로 0
print(int.max.checked_add(1)) -- 값: 넘침을 묻는 쪽이 고른다
try:
    print(half(0))            -- panic: 오류 값이 아니므로 try가 받지 않는다
else |err|:
    print(err)
print('unreached')
```

```
0
0
none
panic: Division by zero.

x11_b_ladder.cy:3:12 half:
    return 100 / n
           ^
x11_b_ladder.cy:10:11 main:
    print(half(0))            -- panic: 오류 값이 아니므로 try가 받지 않는다
          ^
exit=1
```

`int.min % -1`은 수학적으로 답이 0 하나다. `1 << 64`는 비트를 밀어내는 연산이라, 64칸을 밀면 0이 남는다고 정했다(5.7절).
넘침과 0 나눗셈은 `int` 안에 답이 없어서 멈춘다.

멈춤이 오류 값이 아니라 panic이라 `try`에 걸리지 않는다는 것도 같은 선이다. `error`는 호출자가 다룰 수 있는 실패이고
panic은 프로그램의 결함이다. 답을 미리 묻고 싶으면 `checked_add`처럼 옵션을 돌려주는 메서드를 부른다. 상수에서는 같은
넘침이 한 단계 앞으로 당겨져 컴파일 오류가 된다.

```cy
-- x11_b_const.cy
const Limit = int.max + 1
print(Limit)
```

```
CompileError: Integer overflow.

x11_b_const.cy:2:15:
const Limit = int.max + 1
              ^~~~~~~~~~~
exit=1
```

### 5.4 연산자 우선순위 재조정 (0.5.3, 0.5.7)

C의 비트 연산 우선순위는 역사적 사고로 알려져 있다. Dennis Ritchie는 1982-10-22 net.lang.c의 글 "Operator
precedence"에서 그 사정을 적었다. 초기 C에는 `&`와 `&&`, `|`와 `||`의 구분이 없었고, "Primarily at the urging of Alan
Snyder, the `&&` and `||` operators were added."라고 했다. 이어서 "In retrospect it would have been better to go ahead
and change the precedence of `&` to higher than `==`"라고 썼다. 그렇게 하지 않은 이유는 이미 `if (a==b & c==d) ...` 같은
프로그램이 많아 "it seemed safer just to split `&` and `&&` without moving `&` past an existing
operator"였다(lysator.liu.se에 보존된 원문 확인). 같은 설명이 HOPL-II 논문 "The Development of the C Language"(1993)에도
있는 것으로 알려져 있지만 이번에는 그 원문을 열지 못했다.

그 결과 C(와 C의 표를 물려받은 C++ · Java · JS · C#)에서 `x & 0xff == 0`은 `x & (0xff == 0)`이다.

| 언어 | `* / %` 대비 시프트 | `&` `^` `\|` 대비 비교 | 비고 |
| --- | --- | --- | --- |
| C | 시프트는 `+ -` 아래 | 비트 연산이 비교 아래 | Ritchie의 사고 |
| Python | `+ -` 아래 | 비트 연산이 비교 위. `&`, `^`, `\|` 순서 | |
| Rust | `+ -` 아래 | 비트 연산이 비교 위. `&`, `^`, `\|` 순서 | |
| Go | 시프트와 `&`는 `*` 단계, `\|` `^`는 `+` 단계 | 비트 연산이 비교 위 | 다섯 단계로 압축(일반 지식) |
| Swift | 시프트가 `*`보다 위 | `&`는 `*` 단계, `\|` `^`는 `+` 단계 | (일반 지식) |
| Cyber 0.4.x | 시프트가 이항 연산 가운데 가장 위 | `&&` `\|\|` `~`가 산술보다 위 | Swift와 비슷한 꼴 |
| Cyber 0.5.7 | `+ -` 아래 | `&&`, `~`, `\|\|` 순서로 시프트 아래 · 비교 위 | Python · Rust와 같음 |

Cyber는 두 번에 나눠 옮겼다. 0.5.3에서 시프트를 `+ -` 아래로 내렸다. `1 << n - 1`이 `1 << (n - 1)`이 되고,
`xs << x + 1`이 `x + 1`을 더하게 됐다. 그때 `&&`, `||`, `~`는 산술보다 높게 남아 `flags && 1 << bit`가
`(flags && 1) << bit`가 되는 새 함정이 생겼다. 0.5.7에서 비트 연산 셋을 시프트 아래, 비교 위의 서로 다른 단계로 내려 이
함정을 닫았다.

지금 표는 `src/parser.zig:6039` `getBinOpPrecedence`다(`**` 11, `* / %` 10, `+ -` 9, 시프트 8, `&&` 7, `~` 6, `||` 5,
비교 3, `and` 2, `or` 1). 0.5.7을 검증할 때는 저장소의 `.cy` 1242개를 tree-sitter 옛 문법과 새 문법으로 파싱해 비교했다.
뜻이 바뀐 정상 파일은 `core/op_precedence.cy` 하나였다(`docs/releases/0.5.7.md` "검증").

원칙의 관점에서 보면, 이 결정은 Ritchie가 하지 못한 일을 1.0 전이라는 조건(원칙 7)으로 한 것이다. C는 1970년대 초에
"기존 코드가 많다"는 이유로 멈췄다. Cyber는 같은 지점에서 "저장소 전체를 두 문법으로 파싱해 뜻이 바뀌는 파일을 센다"로
깨는 변경의 범위를 측정한 뒤 바꿨다.

다만 두 단계로 나눈 탓에 0.5.3 ~ 0.5.6 사이에 새 함정이 한 번 있었다. 이것은 깨는 변경에 원칙 4("작게 시작하고 마찰을 잰
뒤 넓힌다")를 적용할 때의 비용이다. 깨는 변경은 한 번에 하는 편이 사용자에게 싸다.

### 5.5 structured concurrency (0.4.9 ~ 0.5.13)

`scope |s|:` 블록(0.4.9)은 fiber 묶음의 lifetime을 블록에 묶고, 0.5.13부터 스레드도 묶는다(`s.spawn`). 결정과 비교는
`project_coroutines.md`에, 본문 메커니즘은 07장에 있다. 여기서는 원칙 대조만 적는다.

- 합류 의미: 블록 끝, `return`, `break`, `continue`는 모두 fiber 합류를 기다린다. 오류 탈출(fiber의 오류, 본문의 실패한
  `!`)만 형제를 취소한다. 결정 문서의 비교에서 Trio, asyncio, Swift, Kotlin, Rust `thread::scope`가 기다리는 쪽이다.
  결정 문서가 "기억, 미확인"이라 적은 세 칸(Kotlin, asyncio, Rust)은 이번에 공식 문서로 확인했다(2026-12-06).
  - Kotlin `coroutineScope`는 "completes when both the block and all the coroutines launched in the scope complete"이고,
    자식이 실패하면 나머지 자식과 블록을 취소한다. 시그니처가
    `suspend fun <R> coroutineScope(block: suspend CoroutineScope.() -> R): R`로 inline이 아니어서 비지역 `return`은 쓸
    수 없다. 이 대목은 시그니처에서 끌어낸 것이고 문서의 문장은 아니다.
  - asyncio `TaskGroup`은 "All tasks are awaited when the context manager exits"이고, 한 task가 실패하면 나머지를 취소한
    뒤 기다려 `ExceptionGroup`으로 올린다.
  - Rust `thread::scope`는 직접 join하지 않은 스레드를 "automatically joined before this function returns"이고, 그
    가운데 하나라도 panic했으면 `scope`가 panic한다.
  - Swift SE-0304도 남은 child task를 "implicitly awaited"하고, 오류로 나갈 때는 취소한 뒤 기다린다.
  - Java 25의 JEP 505(Fifth Preview)가 `join()` 없는 닫기를 `IllegalStateException`으로 만든다는 칸은 결정 문서의
    "OpenJDK 커밋 설명"을 따랐다. JEP 본문은 이번에 열지 못했다. JEP 525 Sixth Preview가 뒤이어 있다는 것만 검색으로
    보았다.
  - 이 가운데 Cyber와 같은 문제(블록 본문의 `return`이 합류를 기다림)를 실제로 겪는 것은 블록이 문장인 Trio와
    asyncio뿐이다. Kotlin, Swift, Rust는 본문이 closure라 `return`이 closure의 반환이고, 바깥 함수의 제어 흐름이 숨지
    않는다.
- 숨은 제어 흐름: `return expr`이 합류 뒤에 계산된다는 것은 Zig의 "no hidden control flow"와 어긋난다. Cyber는 규칙을
  바꾸지 않고 도구로 드러냈다. sema가 출구 문장을 적어 두고, LSP가 Information 진단과 inlay hint `waits for fibers`를
  낸다(flake8-async ASYNC121과 같은 자리).
- 취소: 예외가 아니라 cancel pad를 통한 강제 unwind다. 정상 실행 경로에 명령을 늘리지 않는다(원칙 2). 0.5.10은 스레드별
  timer와 `Scope.timeout` · `Scope.cancel_after`를 더해 Trio의 cancel scope 시한과 같은 자리를 채웠다.
- 오류 집합: `scope` 블록의 오류 집합은 블록 안에서 그 이름으로 `start`한 fiber들의 반환 집합의 합으로
  추론한다(2026-12-01). 선언된 함수는 추론하지 않는다는 5.1의 원칙에 대한 예외다. 근거는 "블록 안 추론은 지역적이라
  비용이 작다"이다.
  - 본문이 `s`를 `start` · `active()`의 수신자 밖에서 쓰면 건전성을 위해 열린 `error`로
    물러난다(`src/sema_stmt.zig:2173` `OpenScopeBlock`, `:2240` `addScopeFiber`).
  - 0.5.13에서는 `s.spawn`한 스레드의 진입 함수가 돌려주는 `E`도 이 합에 든다(`:2273` `semaScopeSpawn`).
- 스레드(0.5.13): 0.5.10 판은 "스레드에는 블록 합류가 없다"고 적었다. `project_scope_spawn.md`(2026-12-17)가 그 빈칸을
  채웠다.
  - 합류: `s.spawn(func, {args})`는 `Future[T]`를 돌려주고, 블록은 떠나는 모든 길에서 그 스레드가 끝나기를 기다린다.
    버린 future도 기다린다.
  - 취소: 오류, 시한, `abort`에서는 스레드도 기다리는 자리(`await`, `time.sleep`, `suspend`, 중첩 `scope`)에서 취소된다.
    계산만 하는 스레드는 끝까지 돈다(협력 취소. 실행 확인, 7.9절).
  - 다른 언어: 결정 문서의 비교 표에서 Rust `thread::scope`는 join만 하고 취소가 없다. Swift · Kotlin · Java는 협력
    취소이고, Trio는 OS 스레드를 멈추지 못한다. Cyber는 "합류는 Rust처럼 언제나, 취소는 Swift · Kotlin처럼 협력으로"를
    골랐다.
  - 부모 스택 borrow: Rust `thread::scope`의 존재 이유지만 가져오지 않았다. 스레드는 격리 힙이고 통신은 `@send` 복사다.
    그래서 borrow 인자는 블록 이름에서도 'Cannot borrow a value across threads. ...' 컴파일 오류다(실행 확인).
  - fiber와의 구분: Swift는 task group 하나로 같은 actor와 다른 executor를 함께 다룬다. Cyber는 fiber(borrow 허용,
    `s.start`)와 스레드(`Sendable`만, `s.spawn`)를 한 블록에 담되 메서드로 나눈 설계를 지킨다.
  - 문법: 새 키워드나 `spawn:` 블록 꼴 대신, 있는 `scope` 블록에 메서드 하나를 더했다. 원칙 3 · 4의 적용이다. `spawn:`
    블록은 캡처를 인자로 끌어올려야 하고 반환 타입 추론이 필요해 "나중"으로 미뤘다.
- 남은 한계(결정 문서의 N-122 절, 기록 인용)는 둘이다. N-122는 깊게 중첩된 `s.spawn`에 바깥 scope의 취소가 늦게 닿던
  결함이다.
  - 대기 없이 `resume`만 도는 수동 fiber 안의 scope는 취소 뒤에도 블록 뒤 코드가 돈다.
  - 취소 중의 `@deinit`은 그 전에 띄운 스레드를 `await`할 수 없다('The spawned thread was cancelled.').

#### 예제로 보기: `return`이 기다리는 곳

`scope` 블록 안의 `return`에서 합류와 반환식 계산 가운데 무엇이 먼저인지 본다. fiber 하나를 띄우고 곧바로 `return`한다.

```cy
-- x11_scope_return.cy
fn work(log ^ArrayStore[str]) -> !void:
    log << 'work: start'
    suspend
    log << 'work: end'

fn answer(log ^ArrayStore[str], v int) -> int:
    log << 'return expression'
    return v

fn run(log ^ArrayStore[str]) -> !int:
    scope |s|:
        s.start(work, {log})
        log << 'body'
        return answer(log, 42)

log := ^ArrayStore[str]{}
v := run(log)!
log << 'caller got %{v}'
for log |line|: print(line)
```

```
body
work: start
work: end
return expression
caller got 42
exit=0
```

`return answer(log, 42)`에는 `await`도 `suspend`도 없지만, `work`는 처음부터 끝까지 그 줄에서 돈다. 반환식은 합류 뒤에
계산되므로 `return expression`이 `work: end` 다음이다.

순서를 뒤집어 반환식을 먼저 계산하면, fiber가 아직 쓰고 있는 상태에서 값을 읽게 된다. 그러면 블록 안에서 띄운 일의
결과를 반환식에 쓰는 흔한 꼴(`return total.*`)이 틀린다. "보이지 않는 대기"를 받아들인 대가로 얻은 것이 이것이다. 5.5의
LSP inlay hint `waits for fibers`가 붙는 자리도 이 줄이다.

### 5.6 줄 잇기 규칙 (0.5.10)

결정 문서는 `docs/decisions/project_chain_continuation.md`(2026-12-06)다. 강연 자료의 `retry` 정책 체인이 'Unexpected
indentation.'이었던 것이 계기다.

off-side rule(Landin 1966, ISWIM) 계열 언어는 "줄 끝이 문장 끝"을 기본으로 두고 예외를 정한다. Python의 예외는 괄호 안과
`\`뿐이고, Haskell layout은 더 깊이 들여 쓴 줄을 앞 줄의 연속으로 본다. ASI 계열(JS, Go)은 반대로 세미콜론을 넣는 규칙을
정한다. Go는 `.`으로 시작하는 줄 앞에도 세미콜론을 넣으므로 점을 앞 줄 끝에 두어야 한다. JS는 `.` 앞에는 넣지 않는다.

Cyber의 규칙은 이렇다. 문장보다 깊게 들여 쓴 줄이 `.name` · `.?` · `.*` · `.!name` · `?.name`으로 시작하면 앞 줄 식의
후위 체인을 잇는다. 이어진 줄은 한 줄로 쓴 것과 같아서 `1 + s\n    .len()`은 `1 + s.len()`이다(Swift · Kotlin · JS와
같다). 문장과 같은 깊이면 새 문장이다. 덜 들여 쓰면 'Unexpected indentation. A line that continues a chain with `.name`
is indented deeper than the statement it continues.'다(7.5절, 실행 확인). 구현은 `src/parser.zig:4289`
`chainContinuation`과 `:423` `consumeRootEnd`, tree-sitter의 `scanner.c`, LSP 완성의 `chainReceiverEnd`다.

이 규칙이 Python과 갈라질 수 있었던 이유는 블록 문법이다. Cyber의 블록은 `:` 뒤에서만 열리고, `:` 없이 더 깊게 들여 쓴
줄은 원래 오류였다. 그래서 "더 깊음"이라는 한 비트로 이어쓰기를 가려도 블록 규칙과 부딪히지 않는다. 깨지는 것은 줄 끝을
호출 인자 구분으로 쓰던 `f(.red\n    .green)` 하나이고, 저장소의 `.cy`에서 `.`으로 시작하는 줄은 0이었다.

연산자로 시작하는 줄(`a\n    + b`)은 잇지 않기로 했다. `-`, `*`, `&`가 단항으로도 읽히기 때문이다.

줄 잇기 전체로 보면, Go는 ASI 때문에, Python은 문법 단순성 때문에 각각 다른 쪽을 골랐다. Cyber는 이 문제를 "토큰 하나를
보고 모호하지 않은 경우만"으로 좁혀 풀었다.

결정 문서가 적은 사실이 하나 더 있다. 매뉴얼은 "괄호 안의 어떤 토큰이든 다음 줄로 넘길 수 있다"고 적었지만 사실이
아니었고, 이 결정에서 "여는 괄호, 쉼표, 연산자 뒤"로 고쳤다. 예제가 매뉴얼의 거짓 약속을 드러낸 경우다(원칙 C).

### 5.7 그 밖의 0.5.x 결정과 원칙

| 결정 | 릴리스 | 다른 언어 | 원칙 |
| --- | --- | --- | --- |
| 람다의 값 복사 캡처 | 0.5.0 | Rust `move`, Swift 캡처 목록, C++ `[=]`, Java의 effectively final | 반복마다 자기 값(Python의 늦은 바인딩, Go 1.22 전 `for` 변수 문제를 피함). 캡처한 지역 변수에 대입하면 오류. 참조 공유는 `^T`로 드러낸다(원칙 1) |
| 전역 · `^T` 뒤 자리의 런타임 exclusivity 표 | 0.5.8, 확대 0.5.11 · 0.5.13 | Swift law of exclusivity(SE-0176)의 동적 검사, Rust `RefCell` | Rust식 `RefCell`은 타입을 바꿔야 해서 Swift식을 골랐다. 0.5.8의 표시는 호출 · 반복이 진행 중일 때만 걸렸다. 0.5.11은 전역 변수나 `^T` 뒤를 빌려 지역 변수에 담은 borrow의 표시를 마지막 사용까지 두었다(N-1). 0.5.13은 버퍼를 나눠 가진 slice 사본의 원소 borrow도 표에 적는다(N-61). 값 지역 변수만 거치는 코드는 여전히 표를 건드리지 않는다. 원칙 2의 예외 |
| `^T` 순환은 끝에서 panic | 0.5.9 | PHP 5.3의 cycle collector(Bacon & Rajan 2001의 trial deletion), CPython `gc`(컨테이너 객체의 내부 참조를 빼 보는 같은 계열의 방식. Bacon & Rajan에서 온 것인지는 확인하지 못함), Nimony `.acyclic` | 런타임 수거기는 결정적 deinit과 맞지 않아 기각했다. 끝에 힙 객체 수를 한 번 센다 |
| 겹쳐 싣기 모호성은 오류 | 0.4.21, 확대 0.5.11 | Julia `MethodError ... ambiguous` | 선언 순서가 뜻을 정하지 않는다 |
| 읽기 전용 span `[&const]T` | 0.5.11 | Rust `&[u8]` 대 `&mut [u8]`, Zig `[]const u8` 대 `[]u8`, C++ `span<const T>` | `str.span()`이 쓰기 가능한 `[&]byte`를 줘서 리터럴을 바꿀 수 있던 구멍(N-3)을 타입으로 닫았다. `&T`를 읽기 전용으로 바꾸는 안(A안)과 일반 `&const T`(B안)는 기각 · 보류다. Cyber의 `&T`는 "해제를 막는 borrow"이지 "읽기 전용"이 아니다(`project_borrow_mutability.md`). 필요한 자리 하나에만 표시를 더했다(원칙 4). 실행 확인 7.9절 |
| 피연산자 · 대입의 평가 순서를 왼쪽부터로 | 0.4.8 ~ 0.5.13 | Java · C#은 왼쪽부터로 정의, C · C++은 대부분 미지정(일반 지식) | sema가 끌어올린 문장 때문에 순서가 뒤집히던 것(F-98)을 규칙으로 정했다. 0.5.11은 왼쪽 피연산자인 변수 · 필드를 뒤 호출보다 먼저 읽게 했다(N-38: `n + bump(&&n)`이 22에서 12로). 0.5.12 · 0.5.13은 대입의 순서를 "키 → 우변 → 자리"로 정했다(N-64 · N-79, `sema_assign.StorePlace`). 순서가 틀리면 값만 틀리는 것이 아니라 해제된 메모리에 쓰는 경로가 있었으므로 원칙 B의 자리다. 열린 것은 넷이다(등록부 6절. N-133은 0.5.13 뒤 고침). `str` 전역 변수 `+`의 왼쪽을 오른쪽 호출 뒤에 읽는다(N-80). void 인자를 뒤 인자보다 늦게 실행한다(N-81). 제자리 호출의 인자가 borrow를 돌려주는 호출이고 그 안에서 받는 쪽 참조를 바꾸면 값이 옛 객체로 간다(N-136). 전역 변수의 필드에 부른 제자리 메서드가 멈춘 채 fiber가 취소되면 그 필드가 빈 값으로 남는다(N-137) |
| `Dyn[T]` · `Any` · trait을 값 자리에 쓰면 오류 | 0.5.13 | Rust의 `dyn Trait`는 unsized라 값 자리에 못 오고 `Box<dyn Trait>` · `&dyn Trait`로만 쓴다. Go의 interface 값은 반대로 암시 boxing(일반 지식) | 크기 없는 타입을 값 자리에 쓰면 컴파일러가 panic하거나(N-101 · N-102), 선언은 통과하고 값을 만들 때에야 오류가 났다(N-132). 이것을 선언 자리의 오류로 옮겼다(`sema_type.requireValueType`, `src/sema_type.zig:1573`). 암시 boxing(Go)은 숨은 할당이라 원칙 A와 맞지 않아 고르지 않았다. `^Dyn[Shape]`로 적게 한다(원칙 D). 실행 확인 7.9절 |
| 컴파일러 자원 한도를 오류로 | 0.4.4 ~ 0.5.13 | Rust `recursion_limit` · const eval의 `long_running_const_eval` lint, C++ 컴파일러의 `-ftemplate-depth` · `-fconstexpr-steps`, Zig `@setEvalBranchQuota`(일반 지식, 이번에 원문을 열지 않음) | 식 중첩 256단, 소스 16 MiB, 값 타입 65535바이트, 프레임 65535 슬롯, 컴파일 타임 평가 100만 단계 · 256 MiB, 템플릿 인스턴스 5만 개. 폭을 넓히지 않고 세어서 `CompileError`로 한다(`project_compiler_limits.md`). 신뢰하지 않는 스크립트가 호스트를 죽이거나 붙잡는 경로를 막는 임베딩 용도의 결정이다. 한도를 사용자가 올리는 장치(Zig의 quota)는 없다. 0.5.13은 반대로 큰 리터럴(65535바이트 넘는 리스트 · 맵)과 긴 산술 체인의 한도를 풀었다(N-127 · N-128). 정상 프로그램이 닿는 한도는 풀고 병리적 입력만 막는다. 실행 확인 7.9절 |
| spawn 스레드의 관리 타입 전역 접근은 panic | 0.5.11 | Rust는 `static mut`를 `unsafe`로, 공유는 `Sync`로 정적으로 막는다. Swift 6은 전역 변수를 actor 격리 · `Sendable`로 정적으로 막는다(일반 지식) | 호출 그래프를 따라가는 정적 검사는 함수 값 · trait 호출 너머를 보지 못해 기각했다. 대신 관리 타입 전역 변수의 주소를 얻는 명령(`global_addr`)에 스레드 id 비교 하나를 뒀다(`project_spawn_globals.md`). 원칙 2의 다섯째 예외. 실행 확인 7.9절 |
| 클로저가 `fn(...)` 자리에 맞지 않을 때의 진단 | 0.5.13 | Rust의 `fn` 포인터 대 `Fn` trait(캡처 있는 클로저는 `fn`으로 강제 변환되지 않음, 일반 지식) | `Func[F]`를 `Closure[F]`로 바꾸는 안은 버렸다. `Func[F]`는 클로저 전용이 아니라 함수 · 람다 · 클로저를 담는 union이라(`fn` ⊂ `Func` ⊂ `OpaqueFunc`) 이름이 사실과 달라진다. 대신 캡처한 지역 변수의 이름과 쓸 타입을 오류에 붙였다(`sema_hint.funcValueHint`, `src/sema_hint.zig:453`). 이름을 바꾸지 않고 진단을 고친 원칙 5의 사례다. 결정 문서는 없고 `HANDOFF.md`의 기록뿐이다. 실행 확인 7.9절 |
| `[N]T{...}`의 원소 수 불일치는 오류, 시프트 횟수가 폭 이상이면 0 | 0.5.11 | Rust · Zig는 원소 수 불일치를 오류로. 시프트는 Go가 0(왼쪽 시프트와 부호 없는 오른쪽 시프트), Rust는 debug panic · release 마스크, C는 정의되지 않은 동작(일반 지식) | 둘 다 "조용히 틀린 값"을 닫은 것이지만 방향이 다르다. 원소 수는 컴파일 오류로(원칙 B의 앞 절반), 시프트는 panic이 아니라 정의된 값으로 닫았다. 넘침은 panic인데 시프트는 값이라 B의 "그다음 panic"과 어긋나 보인다. 그러나 폭 이상의 시프트는 수학적으로 0이 맞는 값이라는 판단이다(`x % -1`이 0인 것과 같은 논리, 5.3절). 실행 확인 7.9절 |

### 5.8 MIR: 원칙 F에서 벗어나기로 한 결정 (0.5.12 ~ 0.5.13)

이 절은 결정 문서 `docs/decisions/project_mid_ir.md`(2026-12-14)와 계획 문서 `docs/specs/2026-12-14-mid-ir-plan.md`를
다룬다. 계기는 사용자의 질문 "Mojo처럼 MLIR로 가는 것이 맞는가"였다. 답은 "MLIR이 아니라 Swift · Rust처럼 ownership을
아는 중간 IR 한 층"이었다.

설계 공간은 다음과 같다. 결정 문서의 선택지 표를 다른 언어와 나란히 놓은 것이다.

| 언어 | 타입 검사 뒤의 층 | ownership · borrow 분석이 도는 곳 |
| --- | --- | --- |
| Rust | HIR → THIR → MIR(CFG, place 기반, 2016) | MIR 위의 borrowck(NLL, 2018). move 경로 · 초기화도 MIR 데이터 흐름(결정 문서의 서술과 일반 지식) |
| Swift | AST → SIL(SSA, ownership SSA) | SIL의 필수 진단 패스(definite initialization, exclusivity 진단), ARC 최적화(같음) |
| Mojo | MLIR dialect 여럿 | (결정 문서가 기각한 안: 서로 다른 하드웨어 · 추상 수준이라는 동기가 Cyber에 없고, C++ · LLVM 의존이 시작 비용과 부딪친다) |
| Cyber 0.5.10 | AST → 트리 IR → 바이트코드 | sema가 트리 IR을 만드는 전진 통과 안 |
| Cyber 0.5.13 | AST → 트리 IR → MIR(CFG, place 기반, SSA 아님) → 바이트코드 | 여전히 sema의 전진 통과 안. MIR 위에서는 코드 생성용 분석만 돈다 |

0.5.13에서 실제로 옮겨 간 것과 남은 것을 코드에서 가려 보면 이렇다(코드 판독).

- 옮겨 간 것은 코드 생성 전부다. `src/codegen.zig`(78줄)가 함수와 main 블록을 모두 `mir_bc`로 보낸다. 트리에서 바로
  바이트코드를 내던 `bc_gen.zig`는 0.5.13에서 지워졌고 `-Dmir` 옵션도 없다. MIR이 받지 못하는 꼴을 만나면 'Internal
  error: the code generator does not cover ...' 컴파일 오류가 난다(`src/mir_lower.zig:97`). `mir*.zig` 다섯 파일이
  7,493줄이다. 코드 생성을 맡은 파일이 하는 일은 이렇다.
  - `src/mir_lower.zig`: 트리 IR을 MIR로 내린다. 인라인도 이 lowering 중에 한다.
  - `src/mir_opt.zig`: `forwardAddrs`가 `p = &x`인 `p.*.f`를 `x.f`로 바꾼다.
  - `src/mir_coalesce.zig`: 역방향 값 활성 분석을 고정점까지 돌려 간섭을 구하고 복사를 합친다.
  - `src/mir_bc.zig`: MIR을 바이트코드로 내린다. 레지스터는 저장소 수명으로 배정한다.
  - `src/bc_emit.zig`: 공용 방출기다.
- 남은 것은 borrow, move, 별칭 검사 전부다. 'was moved at' · 'This needs exclusive access to' 문구를 내는 파일은
  `sema_assign.zig` · `sema_borrow.zig` · `sema_expr.zig`뿐이고, `mir_*.zig`가 내는 진단은 프레임 한도와 내부
  오류뿐이다. 4.2.2의 텍스트 판정(`lastNamingStmt` · `countNames`), 분기 move의 `joinBranchMoves`, 버퍼 재사용의
  `reuseSliceBuffer`도 sema에 그대로 있다. `src/mir.zig`의 머리 주석은 "the borrow checks that move here are about
  places"라고 미래형으로 적는다. 검사를 옮기는 일은 계획의 3 · 4단계다. 기존 검사와 나란히 돌려(shadow) 진단 차이를 본
  뒤 바꾸기로 돼 있다(결정 항목 3). 3단계에는 시작 전에 사용자에게 물을 항목이 남아 있다(`HANDOFF.md`).

그래서 0.5.10 판 README의 "IR 위에서 다시 도는 분석(liveness, CFG dataflow)은 없다"는 0.5.13에서 절반만 참이다. MIR의 값
활성, 저장소 수명, 주소 전달 분석이 생겼다. 그러나 건전성을 책임지는 분석(borrow · move)은 아직 그 위에 없다. 10장 결함
계통 A("단일 전진 통과 borrow checking")의 원인은 0.5.13에서도 그대로다.

원칙의 관점에서는 이렇게 읽힌다.

- 원칙 F(전진 통과 한 번의 근사)를 처음으로 명시적으로 기각한 결정이다. 선택지 A(현상 유지)를 두고는 "흐름 분석마다
  sema에 임시 장치와 텍스트 판정이 는다"고 판단했다. 결정 문서의 "근거: 한 층이 없어서 생긴 증상"은 4.4절의 패턴이 남긴
  비용을 그대로 열거한다.
  - 분기 move를 `branch_moves`에 쌓고 되돌리고 합치는 데이터 흐름을 손으로 짰다.
  - 루프 back-edge에서 고정점 대신 거부 규칙을 골랐고, 그 규칙은 텍스트 판정(`countNames` · `codeText` ·
    `followedByBreak`)에 기댄다.
  - `deepRef`에 IR 꼴을 하나씩 더한다.
  - 최적화를 코드 생성기가 맡았다.
- 원칙 4(작게 시작)는 지켰다. "의미를 바꾸지 않는 이주부터"(결정 항목 3) 했으므로 0.5.12는 언어의 의미, 진단, 스택
  트레이스가 같고 바이트코드 덤프 모양만 바뀌었다. 트리 경로는 한 릴리스 동안 `-Dmir=false`로 남겼다가 지웠다. Rust가
  MIR을 넣고(2016) 2년 뒤에 borrowck를 옮긴(NLL, 2018) 순서와 같다.
- 원칙 I(시작 비용은 일급 지표)와는 값을 치르고 타협했다. 결정 항목 4는 단계마다 시작 시간을 재고 예산을 넘으면 기본으로
  켜지 않는다고 적었다. 그런데 1단계는 "트리 대비 5% 안"에 닿지 않았고(startup +9%, `cyber compile` 큰 예제 +26 ~ +37%),
  사용자 결정으로 예산을 "startup +10% 이하"로 바꿨다. 근거는 본문 시간 이득(for −9%, heap −10%)과 두 경로를 함께
  유지하는 비용이다. 이 수치는 결정 문서 "기본 전환"의 기록을 인용한 것이고, 이 장에서 다시 재지 않았다.
- 원칙 C(예제가 언어를 고친다)의 예외다. 이 결정은 예제의 마찰이 아니라 등록부의 통계(N-1 ~ N-61 가운데 30건이 건전성
  구멍 · use-after-free)와 sema 파일의 줄 수 증가에서 나왔다. 9.1의 J(결정 문서가 먼저)와 등록부가 설계에 되먹임을 준
  사례다.
- 부수 효과로, MIR을 붙이면서 기존 결함이 드러났다(N-64 ~ N-100, `docs/releases/0.5.12.md`). 대부분 트리 경로에도 있던
  것이다. 스택 이동 뒤 옛 스택 읽기, cancel 때의 이중 해제와 누수, 자리 계산이 두 번 도는 대입이 그런 결함이다. 같은
  의미를 두 경로로 구현해 프레임을 비교한 것이 차분 시험(differential testing) 노릇을 했다. 트리 경로를 지운 뒤에는
  이렇게 결함을 찾는 길도 사라졌다.

## 6. 소스 읽기 지도

| 주제 | 위치(adade453) |
| --- | --- |
| 이항 연산자 우선순위 표 | `src/parser.zig:6039` `getBinOpPrecedence` |
| 체인 줄 잇기 | `src/parser.zig:4289` `chainContinuation`, `:423` `consumeRootEnd` |
| `E!T` 파싱 판정 | `src/parser.zig:4242` `startsErrorUnionChild` |
| newtype 필드 파싱 | `src/parser.zig:1663` `parseUnnamedTupleField` |
| error set 타입 표현 | `src/types.zig:889` `Raw.err_set` |
| 집합 합 | `src/sema.zig:1546` `unionErrorSets` |
| 집합 검사 · 변환 · 변성 | `src/sema_err.zig:151` `sigFits`, `:163` `retFits`, `:236` `fitTarget`, `:348` `checkPropagate`, `:380` `checkCompareLit`, `:394` `joinErrTypes` |
| `switch` 완전성 · fix | `src/sema_switch.zig:787` `reportUnhandledCases`, `:827` `missingCasesFix` |
| `%E!%T` 추론 | `src/sema_func.zig:3212` `inferCtArgs` |
| 식 람다의 반환 타입 | `src/sema_expr.zig:4107` `semaLambdaInferRetBody` |
| 네이티브 반환의 집합 검사 | `src/bc_emit.zig:507` `push_chk_err_set`, `:518` `push_chk_err_set_dyn_reg`, `src/mir_bc.zig:2233` ~ `:2247`, `src/vm.zig:1595` `zCheckErrSet` |
| newtype 연산자 | `src/sema_type.zig:1355` `resolveOpsImpl`, `:1404` `checkOpsField`, `src/sema_expr.zig:3681` `fieldOpOf` |
| 넘침 검사 명령 | `src/vm.c:341` `INT_OVF_BINOP`, `:1804` `IDIV`, `:1845` `IMOD`, `:1867` `AddOvf`; `src/bc_emit.zig:590` `ovfBits`, `src/mir_bc.zig:1899` `genBinop` |
| 암시적 move · 갈래 move | `src/sema_move.zig:556` `semaOwn`, `:575` `canMoveImplicitly`, `:684` `canMoveAcross`, `:755` `semaMove`; `src/sema_stmt.zig:2766` `joinBranchMoves` |
| 텍스트 last-use | `src/sema_stmt.zig:169` `lastNamingStmt`, `:190` `isStaticDecl`, `:204` `countNames`, `:222` `stmtText`; `src/sema_borrow.zig:573` `codeText`, `:700` `isLiteralFieldName` |
| 버퍼 재사용 | `src/sema_call.zig:367` `reuseSliceBuffer` |
| `scope` 블록 · `s.spawn` | `src/sema_stmt.zig:2002` `sema_scope_stmt`, `:2173` `OpenScopeBlock`, `:2240` `addScopeFiber`, `:2273` `semaScopeSpawn`, `:2285` `semaScopeError` |
| 런타임 exclusivity | `src/sema_alias.zig:278` `markCallArgs`, `:1052` `endCallMarks`, `:1140` `noteLoopCapture`, `:2205` `endFreeHolds` |
| 순환 panic | `src/vm.zig:709` `checkCycles`, `src/thread.zig:1675` `check_memory` |
| 인스턴스화 경로 주석 | `src/chunk.zig:881` |
| lazy function bodies | `src/compiler.zig:1465` `needsBody` |
| 코드 생성(MIR) | `src/codegen.zig:15` `genAll`, `src/mir.zig`(모델 · 검증기), `src/mir_lower.zig`, `src/mir_opt.zig`, `src/mir_coalesce.zig`, `src/mir_bc.zig`, `src/bc_emit.zig` |
| 값 자리 타입 검사 | `src/sema_type.zig:1573` `requireValueType`, `:1609` `requireHeldTypes` |
| spawn 스레드의 전역 검사 | `src/vm.c:2029` `GLOBAL_ADDR`, `src/vm.zig:1586` `zPanicGlobalOffMain` |
| 대입의 평가 순서 | `src/sema_assign.zig:452` `StorePlace` |
| 클로저 타입 힌트 | `src/sema_hint.zig:453` `funcValueHint` |
| 중첩 한도 | `src/sema.zig:83` `max_nest` |

## 7. 실험

예제는 세션 scratchpad의 `study0513/ex/11/`에 있다. 저장소 밖이므로 본문의 코드 블록이 원본이다. 0.5.10 판의 예제 파일은
남아 있지 않아 본문의 코드 블록에서 다시 만들었고, 코드를 싣지 않았던 예제(`error_set_switch.cy` 등)는 설명에 맞게 새로
썼다.

예제 37개를 `adade453`의 macOS 바이너리와 Linux 바이너리로 돌렸다. 35개는 오류 위치 줄의 경로 앞부분(macOS는 절대 경로,
Linux 컨테이너는 `/w/`)만 다르고 나머지는 바이트 단위로 같았다. `cycle.cy`와 `overflow.cy`는 줄은 같고 순서만 달랐다.
컨테이너에서는 stdout이 블록 버퍼링이라 stderr의 panic이 `print` 출력보다 먼저 나오기 때문이다. 아래에 실은 출력에서는
경로를 파일 이름만 남겼다. Linux 실행 명령은
`docker run --rm -v <bin-linux>:/c -v <ex/11>:/w -w /w alpine /c/cyber x.cy`다. 7.1 ~ 7.8의 출력은 0.5.10 판과 한
곳(7.6의 `nll_text.cy`)만 다르다.

### 7.1 error set: 합, 점 리터럴, 완전성, 오타, 전파

`error_set.cy`:

```cy
type FsError error:
    case NotFound
    case Denied

type ParseError error:
    case Syntax

type LoadError = FsError || ParseError

fn read(path str) -> FsError!str:
    if path == '': return error.NotFound
    return 'x=1'

fn parse(s str) -> ParseError!int:
    if s != 'x=1': return .Syntax
    return 1

fn load(path str) -> LoadError!int:
    return parse(read(path)!)!

fn describe(err LoadError) -> str:
    switch err:
        case .NotFound: return 'missing'
        case .Denied:   return 'denied'
        case .Syntax:   return 'syntax'

fn run() -> !void:
    print(load('a')!)
    v := load('') !else |err|:
        print(describe(err))
        print(type.name(type.of(err)))
        return
    print(v)

run()!
```

```
1
missing
LoadError
rc=0
```

`switch`가 집합의 세 이름을 모두 다루므로 `else`가 없어도 된다. 이름 없는 합의 타입 이름은 별칭 `LoadError`로 나온다.

`error_set_typo.cy`(비교 리터럴의 이름 검사):

```cy
type FsError error:
    case NotFound
    case Denied

fn read(path str) -> FsError!str:
    return error.NotFound

_ = read('') !else |err|:
    if err == error.NotFoud:
        print('typo')
    ''
```

```
CompileError: `error.NotFoud` is not in the error set `FsError`, so the comparison is always false. Did you mean `error.NotFound`? Its names are `Denied` and `NotFound`.

error_set_typo.cy:9:15:
    if err == error.NotFoud:
              ^~~~~~~~~~~~~
rc=1
```

`error_set_switch.cy`(`case .NotFound`만 다룬 `switch`):

```
CompileError: The `switch` on the error set `FsError` does not handle `error.Denied`. Add a `case` for each, or an `else`.

error_set_switch.cy:6:5:
    switch err:
    ^~~~~~~~~~~
rc=1
```

`error_set_prop.cy`(닫힌 함수 안에서 열린 `!int`를 `!`로 전파):

```cy
type FsError error:
    case NotFound

fn g() -> !int:
    return error.Boom

fn h() -> FsError!int:
    return g()!

print(h()!)
```

```
CompileError: `!` would return any `error` from a function that returns `FsError!int`, but only the names of `FsError` can leave it. The call returns an open `!T`. Handle the error here with `!else` or `try`, or give the function an open `!T` return type.

error_set_prop.cy:8:12:
    return g()!
           ^~~~
rc=1
```

### 7.2 `%E!%T`: 고차 함수가 집합을 지킨다 (0.5.10)

`infer_set.cy`:

```cy
type Fail error:
    case TimedOut
    case Refused

fn attempt(n int) -> Fail!int:
    if n < 2: return .TimedOut
    return n * 10

-- Calls `op` up to `times` times while `when` accepts the error. Keeps the error set of `op`.
fn again(times int, op fn(int) -> %E!%T, when fn(E) -> bool) -> E!T:
    for 0..times-1 |i|:
        v := op(i) !else |err|:
            if not when(err): return err
            continue
        return v
    return op(times - 1)

fn run() -> Fail!void:
    print(again(5, attempt, |err| err == .TimedOut)!)
    print(type.name(type.of(again(1, attempt, |err| err != .Refused))))

run()!
```

```
20
Fail!int
rc=0
```

닫힌 `Fail!void` 함수 안에서 `again(...)!`가 전파된다. 결과 타입이 열린 `!int`로 넓어지지 않았기 때문이다. 같은 꼴에서
람다 안의 오타는 컴파일 오류다(`infer_set_typo.cy`):

```
CompileError: `.TimedOt` is not in the error set `Fail`. Did you mean `.TimedOut`? Its names are `Refused` and `TimedOut`.

infer_set_typo.cy:11:38:
print(first_ok(attempt, |err| err == .TimedOt) !else 0)
                                     ^~~~~~~~
rc=1
```

시험하다가 표기 규칙 두 가지를 알게 됐다. 둘 다 결함이 아니고, 0.5.13에서도 같다(실행 확인).

- 람다의 `|_|`는 매개변수가 0개인 것으로 세어져 `fn(Fail) -> bool` 자리에 맞지 않는다('Expected a lambda with `1`
  parameter(s) for `fn(Fail) -> bool`, found `0`.'). `|_|`는 매뉴얼이 적은 "매개변수 없는 람다"의 표기다.
- `while true:` 본문 안에서만 `return`하는 함수는 'A path through this function ends without a `return`. Return a value
  on every path.' 오류가 난다. 조건 없는 `while:`로 쓰면 통과한다.

### 7.3 newtype

`newtype.cy`:

```cy
type UserId(int)
type OrderId(int)
type Meters(float):
    with Ops[`+`, `-`, `<`]

fn (Meters) `*`(k float) -> Meters:
    return Meters{self.0 * k}

names := Map[UserId, str]{}
names[UserId{7}] = 'ann'
print(names[UserId{7}])
a := Meters{1.5}
b := Meters{2.0}
print(a + b)
print(a < b)
print(-a)
print((a + b) * 2.0)
print(float(a + b))
print(UserId{7} == UserId{7})
```

```
ann
Meters{3.5}
true
Meters{-1.5}
Meters{7.0}
3.5
true
rc=0
```

`Ops`에 `-`를 적으면 단항 `-a`도 열린다. 두 타입을 섞거나 열지 않은 연산자를 쓰면 컴파일 오류다.

```
-- newtype_mix.cy: print(find(OrderId{1})) where fn find(id UserId)
CompileError: Expected argument `UserId`, found `OrderId`, when calling `fn find(UserId) -> int`.

-- newtype_ops.cy: print(a * a) where a Meters
CompileError: Cannot find the symbol `*` for `Meters`.
```

### 7.4 integer overflow와 연산자 우선순위

`overflow.cy`:

```cy
n := int.max
print(n.wrapping_add(1) == int.min)
print(n.checked_add(1))
print(int.min % -1)
b := byte(255)
print(int(b + byte(1)))
r := r64(0xFFFFFFFFFFFFFFFF)
print(r + r64(2))
print(i8(100) + i8(27))
print(i8(-128) % i8(-1))
print(n + 1)
```

```
true
none
0
0
0x1
127
0
panic: Integer overflow.

overflow.cy:11:7 main:
print(n + 1)
      ^
rc=1
```

raw 정수는 감긴다(`byte` 255 + 1 = 0, `r64` 최대 + 2 = 1). `x % -1`은 좁은 정수에서도 0이다. 상수 계산이 넘치면 컴파일
오류다(`overflow_const.cy`의 `const k = int.max + 1` → 'CompileError: Integer overflow.').

`precedence.cy`:

```cy
flags := 0b1010
bit := 3
print(flags && 1 << bit)
print(2 * 3 && 5)
print(1 || 3 ~ 1)
x := 0x100
print(x && 0xff == 0)
n := 4
print(1 << n - 1)
```

```
8
4
3
true
8
rc=0
```

`flags && (1 << bit)` = 8, `(2 * 3) && 5` = 4(0.5.6까지는 2), `1 || (3 ~ 1)` = 3이고, `(x && 0xff) == 0`은 참이다. 같은
식을 C로 쓴 `x & 0xff == 0`은 `x & (0xff == 0)` = 0이다.

### 7.5 체인 줄 잇기

`chain.cy`:

```cy
s := 'Hello, World'
n := 1 + s
    .lower()      -- a comment on a continued line
    .len()
print(n)
```

```
13
rc=0
```

`chain_shallow.cy`(`return s` 다음 줄을 함수 본문보다 덜 들여 쓴 `.len()`):

```
ParseError: Unexpected indentation. A line that continues a chain with `.name` is indented deeper than the statement it continues.

chain_shallow.cy:4:3:
  .len()
  ^
rc=1
```

문장과 같은 깊이에 쓴 `.len()` 줄은 새 문장으로 읽혀 'Cannot resolve `.len` here. The expected type is unknown, or it
has no such member.' 오류가 난다(실행 확인).

### 7.6 last-use의 세 소비자

`last_use.cy`:

```cy
type R struct:
    with NoCopy
    name str

fn (&R) @deinit():
    print('deinit %{self.name}')

fn take(r R):
    print('take %{r.name}')

fn total(xs Array[int]) -> int:
    s := 0
    for xs |x|: s += x
    return s

xs := Array[int]{1, 2, 3}
print(total(xs))       -- last use: moves without `move`

verbose := false
a := R{name: 'a'}
if verbose:
    take(a)            -- moves an outer local inside a branch
print('joined')        -- the implicit `else` destructed `a` before this line

b := R{name: 'b'}
if not verbose:
    take(b)
print('end')
```

```
6
deinit a
joined
take b
deinit b
end
rc=0
```

`a`의 소멸이 블록 끝이 아니라 암시적 `else` 분기의 끝(`joined` 앞)으로 당겨졌다. 그래서 런타임 flag가 없어도 합류
지점에서는 어느 경로로 왔든 `a`가 죽어 있다. 암시적 move는 `NoCopy`에만 적용된다. `R`이 `NoCopy`가 아니면(필드가
`str`뿐인 struct) `take(b)`는 복사이고 `deinit b`가 두 번 찍힌다(`last_use_copy.cy`, 실행 확인).

`last_use_error.cy`(move 뒤 사용):

```
CompileError: `xs` was moved at 4:13. Borrow it with `&xs` or clone it to use it here.

last_use_error.cy:5:7:
print(xs.len())
      ^~
rc=1
```

`nll.cy` · `nll_text.cy` · `nll_field.cy`(4.2.2의 텍스트 근사):

```cy
a := Array[int]{1, 2, 3}
elem := &a[2]
print(elem.*)
a << 4
print(a.len())            -- nll.cy
-- nll_text.cy는 마지막 줄만 print('elem is gone')
-- nll_field.cy는 맨 앞에 `type P:` / `    elem int`를 두고, 마지막 줄 대신
--   p := P{elem: a.len()}
--   print(p.elem)
```

```
-- nll.cy
3
4
rc=0
-- nll_text.cy (0.5.13)
3
elem is gone
rc=0
-- nll_text.cy (0.5.10 바이너리)
CompileError: Expected exclusive access. There is another active borrow to `a`.

nll_text.cy:4:1:
a << 4
^
-- nll_field.cy (0.5.13. 0.5.10도 같은 자리의 같은 오류이고 문구만 위의 옛 꼴이다)
CompileError: This needs exclusive access to `a`, but another borrow of it is alive.

nll_field.cy:6:1:
a << 4
^
rc=1
```

문자열 속의 `elem`은 0.5.11부터 세지 않는다. 보간 안의 이름은 코드이므로 센다. `print('len %{a.len()}, elem is gone')`도
통과하는데, 여기서는 `elem`이 보간 밖의 글자이기 때문이다. 구조체 리터럴의 필드 이름 `elem=`은 지역 변수 `elem`과
무관한데도 borrow를 그 줄까지 늘린다. 멤버 접근 `p.elem`은 `.` 뒤라 세지 않는다. 오류 문구는 여전히 borrow를 살려 둔
줄(7행)을 짚지 않는다.

### 7.7 원칙 2의 예외 둘: 런타임 exclusivity와 순환 panic

`alias.cy`:

```cy
type H:
    xs []str

global g ^H = ^H{xs: {'a', 'b'}}

fn bump():
    g.xs = {}

h := g
for h.xs |x|:
    bump()
    print(x)
```

```
panic: Cannot change `g.xs` while a call or a loop up the stack borrows `h.xs`, which shares its memory, because the borrow would point to freed memory. Change it after that call or loop ends.

alias.cy:7:5 bump:
    g.xs = {}
    ^
alias.cy:11:5 main:
    bump()
    ^
```

`cycle.cy`:

```cy
type Node:
    name str
    next ?^Node

a := ^Node{name: 'a', next: none}
b := ^Node{name: 'b', next: a}
a.next = b
print('built')
```

```
built
panic: Reference cycle: 2 heap objects are still alive after the program ended: `Node` x2. A cycle of `^T` references keeps them alive, and their `@deinit` did not run. Point back to a parent with an index or a key instead of a `^T`.

rc=1
```

### 7.8 제네릭 본문 검사 시점과 structured concurrency

`generic_body.cy`는 trait `Shape`에 없는 `s.perimeter()`를 본문에 쓴 `fn describe(s Shape)`를 선언만 하고 부르지 않는다.
출력은 `defined, not called`이고 rc=0이다. 이 함수를 부르는 `generic_body_call.cy`는 컴파일 오류다.

```
CompileError: Cannot find the symbol `perimeter` in `Circle`.

generic_body_call.cy:12:19:
    return 'p=%{s.perimeter()}'
                  ^~~~~~~~~
While specializing `describe[Circle]` here:
generic_body_call.cy:14:7:
print(describe(Circle{r: 1}))
      ^~~~~~~~~~~~~~~~~~~~~~
rc=1
```

오류가 `Shape`가 아니라 `Circle`에 대해 난다. 본문이 특수화된 구체 타입으로 검사된다는 뜻이다(옛 1.4 C의 2 · 3단계는
채택하지 않았다).

`scope.cy`(매뉴얼 Scope errors 절의 예에 블록 뒤의 기록 한 줄을 더한 것):

```cy
fn slow(log ^ArrayStore[str]) -> !void:
    log << 'slow: start'
    suspend
    suspend
    log << 'slow: end'

fn fail() -> !void:
    suspend
    return error.Failed

fn run(log ^ArrayStore[str]) -> !void:
    scope |s|:
        s.start(slow, {log})
        s.start(fail, {})
    log << 'after scope'

log := ^ArrayStore[str]{}
try:
    run(log)!
else |err|:
    print(err)
for log |line|:
    print(line)
```

```
error.Failed
slow: start
rc=0
```

`fail`의 오류가 `slow`를 두 번째 `suspend`에서 취소했으므로 `slow: end`가 없다. 이 오류는 실패한 `!`처럼 블록을 떠나므로
`after scope`도 없다.

### 7.9 0.5.11 ~ 0.5.13의 결정

모두 `adade453` 바이너리로 돌려 확인한 결과다.

`scope_spawn.cy`(5.5절, `s.spawn`):

```cy
use time

fn fib(n int) -> int:
    if n < 2: return n
    return fib(n - 1) + fib(n - 2)

fn slow() -> int:
    time.sleep(time.seconds(5))
    print('slow: end')
    return 1

fn fail() -> !int:
    time.sleep(time.millis(50))
    return error.Failed

fn run() -> !void:
    scope |s|:
        a := s.spawn(fib, {20})
        b := s.spawn(fib, {21})
        print(a.await() + b.await())
    try:
        scope |s|:
            _ = s.spawn(slow, {})
            _ = s.spawn(fail, {})
    else |err|:
        print(err)
    print('left the block')

run()!
```

```
17711
error.Failed
left the block
rc=0
```

전체 실행은 0.07초가 걸린다. `fail` 스레드의 오류가 블록을 실패시키고, 5초를 자던 `slow` 스레드는 `time.sleep`에서
취소됐다(`slow: end` 없음). 블록은 그 스레드가 끝난 뒤에 떠난다.

스레드에 borrow를 넘기는 `scope_spawn_borrow.cy`(`s.spawn(add, {&total, 1})`, `fn add(out &int, n int)`)는 컴파일
오류다.

```
CompileError: Cannot borrow a value across threads. The parameter type is `&int`. Take the value instead.

scope_spawn_borrow.cy:6:9:
    _ = s.spawn(add, {&total, 1})
        ^~~~~~~~~~~~~~~~~~~~~~~~~
rc=1
```

아래는 5.7절 표의 나머지 결정이다. 예제가 한두 줄이라 핵심 줄과 첫 오류 문구만 싣는다.

```
-- dyn_value.cy: xs := []Any{}
CompileError: `Any` is not the type of a value. It cannot be held by `[]Any`. It only constrains a template parameter, such as `[T Any]`.

-- dyn_value2.cy: type Box: / s Dyn[Shape]
CompileError: The type `Dyn[Shape]` has no size. It cannot be the type of a field.

-- const_span.cy: fn w(d [&]byte): d[0] = 'J' ... w('hello'.span()) 꼴(지역 s에 담아 호출)
CompileError: Expected argument `[&]byte`, found `[&const]byte`, when calling `fn w([&]byte) -> void`.

-- eval_order.cy: fn bump(n &&int) -> int: n.* += 10; return n.*  /  n := 1; print(n + bump(&&n))
12

-- limits.cy: const F = fib(30)
CompileError: Compile-time evaluation takes too many steps. A compile can take at most 1000000 loop iterations and calls at compile time. Move the work to run time.

-- vec_count.cy: a := [2]int{1, 2, 3}
CompileError: `[2]int` takes 2 elements, found 3. Write `[N]T(v)` for `N` copies of `v`, or `[_]T{...}` to count the elements.

-- shift.cy: n := 64; print(1 << n)
0

-- spawn_global.cy: global g []str = {}; fn work() -> int: g = {'x', 'y'}; return 1  /  print(spawn work().await())
panic: Spawned thread panicked: A spawned thread cannot use the global `g`. A global that holds heap values belongs to the main thread. Pass the value as an argument of `spawn`, and send the result back through the future.

-- closure_hint.cy: fn apply(f fn(int) -> int, x int) -> int ... k := 3; print(apply(|x| x + k, 1))
CompileError: Expected argument `fn(int) -> int`, found `Func[fn(int) -> int]`, when calling `fn apply(fn(int) -> int, int) -> int`. The lambda captures `k`, so it is a closure, which `fn(int) -> int` cannot hold. Declare the parameter as `Func[fn(int) -> int]`, or `&OpaqueFunc[fn(int) -> int]` if the function only calls it.
```

`limits.cy`는 0.53초 만에 오류로 끝난다. 0.5.10까지는 컴파일 타임 평가에 예산이 없었다(등록부 O-20). 문구는 대부분
"무엇이 · 어느 이름이 · 어떻게 고치나"의 꼴을 지킨다(원칙 5). 고칠 길을 말하지 않는 것은 둘이다. `dyn_value2.cy`의
문구에는 `^Dyn[Shape]`로 적으라는 말이 없고, `const_span.cy`의 문구는 두 타입이 다르다는 데서 끝난다.

## 8. 0.4.2 → 0.5.13: 이 장의 주제에서 무엇이 왜 바뀌었나

| 릴리스 | 변화 | 계기 · 근거 |
| --- | --- | --- |
| 0.4.16 | OS 오류 고정 어휘, 인스턴스화 경로 오류 주석 | Nimony 검토 1.4 A, 1.4 C 1단계 |
| 0.4.17 | 문장 단위 NLL, 암시적 move, 분기 move, 버퍼 재사용 | last-use 검토 2.4 B ~ E |
| 0.4.20 | 수 피연산자 대칭, `os.cmd`, REPL 조회 명령 | Julia 검토 3.4 A · B 1 · E |
| 0.4.21 | 연산자 자유 함수, 모호한 오버로드는 오류, 패턴 리터럴 진단 | Julia 검토 3.4 B 2 · C · F 대안 |
| 0.5.0 | 부호 있는 정수 넘침 panic, 람다 값 복사 캡처 | Fibonacci · Mortgage 예제 |
| 0.5.3 | 시프트 우선순위를 `+ -` 아래로 | 사용자 결정 |
| 0.5.4 | newtype(`type T(U)`, `with Ops`) | branded type 질문 |
| 0.5.5 | typed error set | effect.ts 논의, Kotlin rich errors |
| 0.5.7 | error set 반환 공변, 점 리터럴, 비트 연산 우선순위 | 0.5.3이 남긴 함정 |
| 0.5.8 | 전역 변수 · `^T` 뒤 자리의 런타임 exclusivity | Data Structures 리뷰(`print`의 `#[view]`) |
| 0.5.9 | `^T` 순환을 끝에서 panic(F-43) | 문서와 구현의 간극 |
| 0.5.10 | `%E!%T`, 체인 줄 잇기, lazy function bodies, 스레드별 timer · scope 시한 | `retry` 모듈, 강연 자료 예제, 시작 비용 |
| 0.5.11 | borrow 검사 확대(N-1 ~ N-58: 지역 변수에 담은 borrow의 런타임 표시, `scope` 호출이 돌려준 borrow, 루프 back-edge), `[&const]T`, 함수 값 · trait 호출의 `chk_err_set`, spawn 스레드가 전역 변수에 접근하면 panic, 컴파일러 한도를 오류로, `[N]T{...}` 원소 수 · 시프트 횟수 · 호출식 인자의 오버로드 모호성, 텍스트 last-use가 주석 · 문자열을 뺌 | 0.5.10 판 등록부의 열린 항목(O-1 ~ O-3 · O-14 ~ O-23)과 그 리뷰, `binary` 모듈 리뷰 |
| 0.5.12 | 코드 생성이 트리 IR → MIR → 바이트코드(기본), 대입 뒤 옛 값 소멸 순서, 임시 값의 필드에 대입하면 오류 | 등록부의 건전성 구멍 통계와 sema borrow 코드의 증가(`project_mid_ir.md`). MIR을 붙이며 드러난 N-64 ~ N-100 |
| 0.5.13 | 트리 경로 삭제, `s.spawn`, `for xs \|&&x\|`, `Dyn` · `Any` · trait을 값 자리에 쓰면 오류, 대입의 평가 순서(키 → 우변 → 자리), slice 사본 원소 borrow의 런타임 검사, 큰 리터럴 · 긴 산술 체인의 한도 풀기, 클로저 타입 힌트 | `tree_size.cy` 예제(재귀 `s.spawn`), 등록부 N-57 ~ N-132의 리뷰, 0.6 배열 모듈 준비 |

옛 판 1.3.1은 "순환은 스레드 끝에 탐지해 panic한다"를 Cyber의 현재 상태로 적었다. 그러나 그때 `Thread.check_memory`는
`num_cyc_objects = 0`을 돌려주는 껍데기였다(`project_ref_cycles.md` "구멍"). 옛 판의 판정("사이버는 순환은 오류로
못박았다")은 0.5.9에서야 사실이 됐다.

## 9. Cyber 설계 원칙의 정식화

### 9.1 귀납한 원칙

이 절은 `project_direction.md`의 일곱 원칙(번호 1 ~ 7)을 그대로 옮기지 않고, 코드와 결정 문서에서 되풀이되는 결정의
모양으로 다시 묶는다. 각 원칙에는 대응하는 공식 원칙 번호와, 그 원칙이 실제로 고른 사례를 붙인다. 열 원칙은 공식
원칙과의 관계에 따라 셋으로 나뉜다.

- A · D · E · G · H는 공식 원칙을 다시 적은 것이다.
- B와 C는 공식 원칙의 한 구절을 넓힌 것이다. B의 "그다음 panic"과 C의 "예제 주도"는 공식 문구에 없다.
- F · I · J는 결정 문서에 원칙으로 적힌 적이 없는, 이 장의 귀납이다. 결정 문서가 뒷받침하는 것은 사례이지 원칙의 문구가
  아니라는 점을 구분해 읽는다.

원칙은 다음과 같다.

- A. 검사는 컴파일 타임, 런타임 표현은 그대로(공식 2). error set은 `!T`와 레이아웃이 같고, newtype은 값 struct이다.
  `with Ops`는 sema에서 낮춰지고, 분기 move에는 drop flag가 없으며, 반환 공변은 bitcast다. `[&const]T`도 표현은 `[&]T`와
  같고 검사만 다르다. 런타임 표현을 바꾸는 안(오류 payload, `distinct` 원시 타입, Rust식 drop flag, `RefCell`, `Dyn`의
  암시 boxing)은 모두 기각되거나 따로 결정으로 미뤄졌다.
- B. 조용히 틀린 값보다 컴파일 오류, 컴파일 오류가 안 되면 panic(공식 6의 뒤 절반). 넘침, `int.min / -1`, float → int,
  순환, 별칭 변경, 네이티브 함수가 내는 집합 밖 이름, 오버로드 모호성, 비교 리터럴의 오타가 모두 이 순서를 따른다.
  0.5.11 ~ 0.5.13은 컴파일 오류로 `[N]T{...}`의 원소 수, 값 자리의 `Dyn` · `Any`, 임시 값의 필드 대입, 컴파일러 한도를
  더했고, panic으로 spawn 스레드의 전역 변수 접근과 slice 사본의 원소 borrow를 더했다. 포화, 감김, "기억하고
  계속"(Nimony OOM)은 고르지 않았다. 예외는 횟수가 폭 이상인 시프트로, panic이 아니라 값 0으로 정했다(5.7절).
- C. 예제가 언어를 고친다(공식 4). 예제를 우회하지 않고 언어 · std를 고친다. 0.5.x의 큰 결정은 대부분 예제가 우회를
  요구한 자리에서 나왔다. Fibonacci(넘침), Mortgage(값 캡처, float 변환), `retry`(`%E!%T`, 블록 람다 추론, 체인 줄
  잇기), Data Structures 리뷰(exclusivity), `tree_size.cy`(`s.spawn`)가 그런 예다. 0.5.11 ~ 0.5.13에는 둘째 원천이
  생겼다. 등록부와 구현 뒤 리뷰다. borrow 검사의 마감(N-1 ~ N-139)과 MIR 결정은 예제가 아니라 리뷰가 찾은 반례와 그
  통계에서 나왔다(5.8절).
- D. 의도는 선언에 드러내고, 열린 기본값을 두지 않는다(공식 1). `with Ops`의 이름 목록, 닫힌 error set, `use` 임베딩의
  선택, 값 캡처와 `^T` 공유의 구분이 사례다. 같은 원칙이 "선언된 함수의 집합은 추론하지 않는다"로도 나타난다.
- E. 있는 문법을 같은 계열의 뜻으로 넓힌다(공식 3). `||`(비트 OR → 집합 합), 전치 `!`(not → 결과 타입), `with`(trait
  구현 → 연산자 목록), `.name`(멤버 → 다음 줄 체인)이 사례다.
- F. sema의 전진 통과 한 번으로 끝나는 근사를 고른다(공식 목록에 없음). 4.4절의 패턴이다. liveness 대신 이름 텍스트를,
  집합 추론 대신 선언을, 정의 시점 검사 대신 인스턴스 검사와 경로 주석을 골랐다. 이 원칙은 문서에 적힌 적이 없지만 결정
  문서들의 "하지 않은 것" 절이 같은 이유를 반복한다. 0.5.13 현재 이 원칙은 "지금의 사실이지만 버리기로 한 방식"이다.
  `project_mid_ir.md`가 현상 유지를 기각했기 때문이다(5.8절). 검사가 MIR로 옮겨 가면 F는 "타입 · 심볼 · 진단은 sema 한
  번, 흐름에 민감한 검사는 MIR 데이터 흐름"으로 바뀐다. 아직 옮겨 가기 전이라 0.5.11 ~ 0.5.13의 borrow 규칙은 모두 F의
  방식(표면 문법별 규칙, 텍스트 판정)으로 더해졌다.
- G. 1.0 전에는 깨는 변경을 허용하고, 경고 단계 없이 오류로 만든다(공식 7). 시프트 · 비트 연산 우선순위, 모호한
  오버로드, 순환 panic, `f(.red\n .green)`이 사례다. 깨는 범위는 저장소 전체 파싱이나 테스트 수로 잰다. 0.5.11은 이
  원칙을 가장 많이 쓴 릴리스다. 호환성 절의 "동작이 바뀌는 것"이 열일곱 항목이고 릴리스 노트가 스스로 "깨지는 변경이
  많다"고 적는다. 그 가운데 여섯이 메모리 안전에 관한 것이다. borrow 검사 확대, 루프 앞 지역 변수(N-46), `[&const]byte`,
  span 리터럴(N-8), spawn 스레드의 전역 변수(N-2), `cunion` payload의 borrow다. 나머지는 연산과 오버로드의 뜻, 컴파일러
  한도, 표준 모듈의 API 같은 것이다.
- H. 진단은 고칠 길을 말하고, 모델도 독자다(공식 5, 6). 7절의 오류 문구는 대부분 "무엇이 · 어느 이름이 · 어떻게
  고치나"를 한 문구에 담는다. 고칠 길이 빠진 것도 있다. 예를 들어 `dyn_value2.cy`와 `const_span.cy`(7.9절),
  `nll_field.cy`(7.6절, 9.2절 3)의 문구가 그렇다. 표기가 늘어 토큰이 느는 설계(Kotlin의 `error class` 데이터, Go식 전부
  열기 대신 `Ops` 목록)는 검사 이득으로 정당화한다.
- I. 실행 파일 하나, 백엔드 하나, 시작 비용은 일급 지표(공식 목록에 없음). `project_direction.md`의 "용도" · "백엔드"와
  `project_startup_compile_cost.md`에서 귀납했다. 앞 문서에는 2026-12-08에 세 번째 용도인 백엔드 서버가, 2026-12-14에
  JIT 관문과 MIR 방향이 더해졌다. 서버 기능에는 `std` 모듈로 넣어 core · VM에 비용을 얹지 않는다는 단서가 붙었다. JIT ·
  C 백엔드 · LLVM 경로를 지웠고, lazy function bodies로 시작 비용을 되돌렸다. 빌드 모드가 의미를 바꾸지 않는다(넘침이
  Rust와 달리 하나인 이유). "백엔드 하나"는 0.5.12 ~ 0.5.13에서 한 번 더 확인됐다. MIR과 트리 두 경로를 한 릴리스만 함께
  두고 트리를 지웠다. JIT는 구현 항목이 아니라 다시 볼 관문으로만 적었고(`project_jit_gate.md`), 미리 컴파일한
  바이트코드는 검토 기록만 남겼다(`project_precompiled_bytecode.md`). "시작 비용은 일급 지표"는 MIR에서 예산을 고쳐 쓰는
  값을 치렀다(9.2절 7).
- J. 결정 문서가 먼저(공식 목록에 없음). 근거는 `project_direction.md` "upstream과의 관계"의 "바꿀 때는
  `docs/decisions`에 결정을 먼저 적는다"이다. 구현 뒤 독립 리뷰를 받는 절차는 원칙으로 적힌 곳이 없고, 결정 문서들의
  "코드 리뷰 수정" · "Fable 리뷰 반영" 절(`project_last_use.md`, `project_alias_exclusivity.md`,
  `project_print_view.md`, `project_net.md`)에 흔적으로 남아 있다. 거버넌스로 보면 단일 결정자와 AI 리뷰의 조합이고,
  Rust RFC · Swift Evolution의 공개 검토와 다르다.

#### 예제로 보기: 원칙 A, 표현은 그대로

error set, newtype, 읽기 전용 span이 런타임에 정말 아무것도 더하지 않는지를 크기와 바이트코드로 확인한다.

```cy
-- x11_a_layout.cy
type Fail error:
    case TimedOut

type Meters(float):
    with Ops[`+`]

fn add_f(a float, b float) -> float:
    return a + b

fn add_m(a Meters, b Meters) -> Meters:
    return a + b

print('%{type.size(!int)} %{type.size(Fail!int)}')
print('%{type.size(float)} %{type.size(Meters)}')
print('%{type.size([&]byte)} %{type.size([&const]byte)}')
print(add_f(1.0, 2.0))
print(add_m(Meters{1.0}, Meters{2.0}))
```

```
16 16
8 8
16 16
3.0
Meters{3.0}
exit=0
```

짝지은 크기가 모두 같다. `cyber compile`로 본 두 함수의 본문도 하는 일이 같다.

```
--0 `fn add_f`
0:601 .chk_stk: ret=1, frame=7
0:604 .fadd: %0 = %5 + %6
0:608 .ret:
--1 `fn add_m`
0:612 .chk_stk: ret=1, frame=8
0:615 .fadd: %7 = %5 + %6
0:619 .mov: %0 = %7
0:622 .ret:
```

`Meters`의 `+`는 메서드 호출이 아니라 `float`와 같은 `fadd`다. sema가 `T{a.0 + b.0}`로 낮췄기 때문이다(5.2절). 남은
`mov` 하나는 그 struct 생성의 흔적으로, 임시에 만든 값을 결과 슬롯으로 옮긴다. 그러므로 "표현은 그대로"는 정확하지만
"비용이 0"은 이 바이트코드에서 명령 하나만큼 틀리다. 네이티브 백엔드라면 레지스터 할당이 지웠을 복사가 VM에서는 명령으로
남는다.

#### 예제로 보기: 원칙 C와 G, 같은 파일을 두 릴리스에서

언어는 예제가 드러낸 함정을 오류로 바꾼다. 같은 파일을 두 릴리스의 바이너리로 돌려 그 과정을 본다. 아래는 0.5.13의
출력이다.

```cy
-- x11_c_copy_capture.cy
type Task:
    name str
    done bool

tasks := []Task{{name: 'a', done: false}, {name: 'b', done: false}}
for tasks |t|:
    t.done = true
print(tasks[0].done)
```

```
CompileError: `t` is a copy of the element, so this changes only the copy. Write `|&&t|` to change the elements in place, or assign the copy to a new variable.

x11_c_copy_capture.cy:8:5:
    t.done = true
    ^~~~~~~~~~~~~
exit=1
```

0.5.10에서는 이 파일이 `false`를 찍고 정상 종료한다(실행 확인). 사용자가 적은 대입이 복사본에만 닿고 사라진 것이다.
고치는 방법은 두 가지다. `for tasks |&&t|:`(0.5.13에 생긴 문법, `x11_c_copy_capture_ok.cy`)로 쓰거나
`tasks[i].done = true`(`x11_c_copy_capture_fix.cy`)로 쓰면 되고, 둘 다 `true`를 찍는다. 오류를 더하면서 그 오류가 가리킬
문법을 함께 넣었다는 점이 원칙 C와 H가 만나는 자리다.

뜻이 바뀐 식은 오류도 없이 다른 값을 낸다.

```cy
-- x11_g_breaks.cy
fn bump(n &&int) -> int:
    n.* += 10
    return n.*

n := 1
print(n + bump(&&n))
s := 64
print(1 << s)
```

```
12
0
exit=0
```

0.5.10의 출력은 `22`와 `1`이다(실행 확인). 첫 줄이 달라진 까닭은 왼쪽 피연산자 `n`을 읽는 시점이 `bump` 뒤에서 앞으로
옮겨졌기 때문이다(N-38). 둘째 줄은 x86_64의 마스크된 시프트가 정의된 0으로 바뀐 결과다.

이 두 변경은 앞의 `|t|` 대입과 성격이 다르다. `|t|` 대입의 변경은 옛 코드를 컴파일 오류로 만들어 고칠 자리를 알려
주지만, 이 둘은 옛 코드가 그대로 컴파일되고 결과만 달라진다. 원칙 G의 "경고 단계 없이"가 비싸지는 쪽은 뒤의 것이고, 1.0
전에만 할 수 있는 변경도 이쪽이다.

#### 예제로 보기: 원칙 D, 연산자를 선언이 고른다

금액 타입에서 어떤 연산이 열리고 어떤 연산이 선언을 요구하는지를 본다.

```cy
-- x11_d_ops.cy
type Won(int):
    with Ops[`+`, `-`, `<`]

-- `Won * Won`은 뜻이 없고 `Won * float`에는 반올림 정책이 필요하다. 그 정책을 선언이 말한다
fn (Won) `*`(rate float) -> Won:
    return Won{int(float(self.0) * rate + 0.5)}

price := Won{1005}
print(price + Won{500})
print(price * 0.1)
print(price < Won{2000})
print(price == Won{1005})      -- 비교 · 해시 · 출력은 구조에서 온다
```

```
Won{1505}
Won{101}
true
true
exit=0
```

요점은 반올림(`+ 0.5`)이 `Won`의 선언 옆에 적혔다는 것이다. Go의 `type Won int64`였다면 `price * 2`와 `price * price`가
함께 열리고, 할인율 계산은 부르는 자리마다 `Won(float64(price)*0.1 + 0.5)`를 적게 된다. 닫힌 기본값은 상수에도 적용된다.

```cy
-- x11_d_ops_err.cy
type Won(int):
    with Ops[`+`, `-`, `<`]

print(Won{1005} + 500)
```

```
CompileError: Expected type `Won`, found `int`.

x11_d_ops_err.cy:5:19:
print(Won{1005} + 500)
                  ^~~
exit=1
```

Go는 타입 없는 상수 `500`을 `Won`으로 바꿔 준다(5.2절의 표). Cyber는 바꾸지 않으므로 `Won{500}`으로 적는다. 토큰 몇 개의
비용으로 "단위를 적지 않은 수"가 금액에 섞이는 길을 닫은 것이다. 9.2절 2가 말하는 D와 H의 긴장이 가장 작은 크기로 나타난
자리이기도 하다.

#### 예제로 보기: 원칙 E, 한 기호의 두 뜻

`||`와 `!`의 뜻이 타입 자리와 값 자리에서 어떻게 갈리는지를 한 파일에 모았다.

```cy
-- x11_e_syntax.cy
type NetError error:
    case TimedOut

type DiskError error:
    case Full

type IoError = NetError || DiskError     -- `||`: 집합의 합

type Bytes(int):
    with Ops[`+`, `<`]                    -- `with`: 연산자 목록

fn save(n Bytes) -> IoError!Bytes:       -- `!`: 결과 타입
    if Bytes{100} < n: return .Full
    return n + Bytes{1}

fn run() -> IoError!void:
    print(save(Bytes{1})!)               -- `!`: 전파
    ok := not false
    print(0b01 || 0b10)                  -- `||`: 비트 OR
    print(ok)
    print(save(Bytes{200})!)

try:
    run()!
else |err|:
    print(err)
```

```
Bytes{2}
3
true
error.Full
exit=0
```

| 표기 | 값 자리 | 타입 자리 | 가르는 것 |
| --- | --- | --- | --- |
| `a \|\| b` | 비트 OR | error set의 합 | 피연산자가 타입인가(sema) |
| `!` | 후위 `f()!`: 전파 | 전치 `!T` · 중위 `E!T`: 결과 타입 | 자리(파서) |
| `with` | 없음 | trait 구현 · 연산자 목록 | 뒤에 오는 이름이 core의 `Ops`로 풀리는가(sema) |

부정은 `not`이 맡으므로 `!`에 셋째 뜻은 없다. 두 뜻이 "같은 계열"이어야 한다는 원칙의 조건도 표에서 확인된다. 비트 OR은
비트 집합의 합집합이고 error set의 합은 이름 집합의 합집합이다.

걱정할 만한 오해는 `||`를 논리 OR로 읽는 C 계열의 습관이지만, 조건 자리에서는 조용히 틀리지 않는다. `if a || b:`는 `a`,
`b`가 `int`면 'Expected type `bool`, found `int`.', `bool`이면 'Cannot find the symbol `||` for `bool`.' 오류가
난다(실행 확인). 정수를 조건으로 받지 않는 규칙이 기호 재사용의 위험을 막아 준다.

#### 예제로 보기: 원칙 F, 이름을 바꾸면 통과한다

프로그램의 뜻은 지역 변수의 이름에 의존하지 않아야 한다(α-동치). 텍스트 판정은 이 성질을 깬다. 아래의 지역 변수 `last`는
구조체 필드 이름과 우연히 같다.

```cy
-- x11_f_name.cy
type P:
    last int

a := Array[int]{1, 2}
last := &a[1]
print(last.*)
a << 3
p := P{last: a.len()}
print(p.last)
```

```
CompileError: This needs exclusive access to `a`, but another borrow of it is alive.

x11_f_name.cy:8:1:
a << 3
^
exit=1
```

지역 변수의 이름만 `last`에서 `tail`로 바꾼 파일은 통과한다.

```cy
-- x11_f_name_ok.cy
type P:
    last int

a := Array[int]{1, 2}
tail := &a[1]
print(tail.*)
a << 3
p := P{last: a.len()}
print(p.last)
```

```
2
3
exit=0
```

9행의 `P{last: ...}`가 borrow를 거기까지 늘렸는데, 오류는 8행을 가리키므로 두 줄의 관계는 문구에 없다. AST의 이름 해소
결과로 판정하면 두 파일이 같은 답을 낸다. CFG 위의 liveness까지 가지 않아도 이 오탐은 사라진다.

이 짝은 두 가지를 보여 준다. 원칙 F의 비용은 표현력 손실(분기 · 반복문)과 예측 가능성 손실(이름) 둘로 나뉜다. 그리고
뒤의 것은 전진 통과를 지키면서도 줄일 수 있다(10절의 "텍스트 last-use의 예측 가능성").

#### 예제로 보기: 원칙 H, 문구만 따라 고치기

원칙 H를 시험하려면 문구가 시키는 대로만 고쳐서 통과하는지 보면 된다. 7.9절의 `closure_hint.cy`를 온전한 파일로 적는다.

```cy
-- x11_h_step1.cy
fn apply(f fn(int) -> int, x int) -> int:
    return f(x)

k := 3
print(apply(|x| x + k, 1))
```

```
CompileError: Expected argument `fn(int) -> int`, found `Func[fn(int) -> int]`, when calling `fn apply(fn(int) -> int, int) -> int`. The lambda captures `k`, so it is a closure, which `fn(int) -> int` cannot hold. Declare the parameter as `Func[fn(int) -> int]`, or `&OpaqueFunc[fn(int) -> int]` if the function only calls it.

x11_h_step1.cy:6:13:
print(apply(|x| x + k, 1))
            ^~~~~~~~~
exit=1
```

'Declare the parameter as `Func[fn(int) -> int]`'를 `apply`의 매개변수 `f`에 그대로 옮기면 끝난다.

```cy
-- x11_h_step2.cy
fn apply(f Func[fn(int) -> int], x int) -> int:
    return f(x)

k := 3
print(apply(|x| x + k, 1))
```

```
4
exit=0
```

문구는 세 가지를 담는다. 원인이 된 지역 변수(`k`), 규칙(그 타입은 클로저를 담지 못한다), 그리고 고칠 표기 둘과 고르는
기준('if the function only calls it')이다. 0.5.10의 문구('A closure is passed to a `Func[fn(...)]` or a
`&OpaqueFunc[fn(...)]` parameter.')에는 원인과 기준이 없었다(실행 확인).

같은 시험에서 떨어지는 예도 있다. 필드 타입을 `Dyn[Shape]`로 적은 `x11_h_dyn_err.cy`의 오류는 'The type `Dyn[Shape]` has
no size. It cannot be the type of a field.'에서 끝나고, 다음에 무엇을 적을지 말하지 않는다. 답은 `^Dyn[Shape]`와
`^Sq{3}`이다.

```cy
-- x11_h_dyn_ok.cy
type Shape trait:
    fn area() -> int

type Sq(int):
    with Shape

fn (&Sq) area() -> int:
    return self.0 * self.0

type Box:
    s ^Dyn[Shape]

b := Box{s: ^Sq{3}}
print(b.s.area())
```

```
9
exit=0
```

매개변수나 원소 자리의 검사(`src/sema_type.zig:1580` · `:1625`)는 같은 상황에서 'Use a reference `^Dyn[Shape]`'까지
말한다. 이 차이는 필드 자리만 별도의 문구(`:903` · `:1132`)를 쓰기 때문에 생겼다. 진단이 검사 자리마다 문자열로 흩어져
있으면 원칙 H는 자리 수만큼 따로 지켜야 한다.

#### 예제로 보기: 원칙 I, 시작 비용

`print(1)` 하나를 실행하는 프로세스의 벽시계 시간이다. Linux x86_64 가상 머신(4코어)에서 환경마다 100번씩 번갈아 돌려
최솟값과 중앙값을 적었다. 다른 작업이 함께 돌고 있었으므로 순위와 크기 정도만 읽는다(비결정적).

| 환경 | 최솟값(ms) | 중앙값(ms) |
| --- | --- | --- |
| `perl -e` | 2.0 | 2.9 |
| `python3 -I -S -c` | 8.0 | 11.5 |
| Cyber 0.5.10 `print(1)` / `use os` + `print(1)` | 7.2 / 11.8 | 11.1 / 18.0 |
| Cyber 0.5.13 `print(1)` / `use os` + `print(1)` | 9.8 / 12.9 | 14.6 / 19.1 |
| `python3 -c` | 11.0 | 16.7 |
| `python3 -c`, `import json, subprocess` | 23.0 | 34.0 |
| `node -e` | 23.4 | 29.3 |
| `ruby -e` | 45.7 | 71.4 |

시작 비용이 일급 지표인 까닭이 표에 있다. Cyber에는 바이트코드 캐시가 없어서 소스에서 바이트코드까지의 컴파일이 매번
숫자에 들어간다. 비교 대상인 Python은 표준 모듈을 `.pyc`로 읽는다. 0.5.10과 0.5.13의 차이는 릴리스 셋의 변화가 섞인
것이라 MIR의 몫만은 아니다(9.2절 7의 약 9%와 견주면 더 크다).

`use os` 한 줄의 차이는 4.1.1의 lazy function bodies가 줄이려는 몫이다. `needsBody`의 주석(`src/compiler.zig:1462`)은 이
두 줄짜리 프로그램에서 본문 696개를 검사했고 실제로 닿는 것은 약 120개였다고 적는다.

원칙 I는 사용자 코드에는 적용되지 않는다. 사용자 함수의 본문은 부르지 않아도 모두
검사한다(`fn f() -> int: return true`를 선언만 해도 'Expected type `int`, found `bool`.', 실행 확인). 시작 비용과 이른
오류가 부딪칠 때 표준 라이브러리는 앞을, 사용자 코드는 뒤를 골랐다.

### 9.2 원칙끼리의 긴장

1. A와 B: 런타임 검사의 예외. B를 지키려면 정적으로 닫지 못한 자리에서 런타임 비용을 내야 한다. 0.5.10까지 그런 예외는
   넷이었다.
   - 넘침 검사: 모든 부호 있는 산술에 명령 하나가 더 든다.
   - exclusivity 표: 전역 변수나 `^T` 뒤에 있는 자리의 borrow에만 쓴다.
   - 네이티브 반환의 `chk_err_set`: 직접 호출에만 붙는다.
   - 순환 검사: 끝에 한 번 한다.

   0.5.13에서는 예외가 다섯이고, 앞의 넷 가운데 둘이 넓어졌다. 다섯째는 spawn 스레드가 관리 타입 전역 변수에 접근하는지
   보는 검사다(`global_addr`, 관리 타입 전역 변수에 접근할 때마다 비교 하나). exclusivity 표는 지역 변수에 담은 borrow의
   마지막 사용까지(0.5.11, N-1), 버퍼를 나눠 가진 slice 사본의 원소 borrow까지(0.5.13, N-61) 넓어졌다. `chk_err_set`은
   결과가 닫힌 집합인 함수 값 · trait 호출 뒤에도 붙는다(0.5.11, O-15).

   귀납하면 예외의 기준은 "정적으로 닫으면 표현력 손실이 크고, 런타임 비용이 정상 경로에서 상수이거나 0인 곳"이다.
   넘침만 그 기준의 경계에 있다. 비용이 상수지만 0이 아니고 모든 산술에 붙는다.

   0.5.11 ~ 0.5.13의 확대는 이 기준을 시험했다. 세 번 모두 정적 검사를 먼저 검토하고("호출 그래프를 따라가야 하고 함수
   값 · trait 호출 너머는 알 수 없다", `project_spawn_globals.md` "버린 안") 런타임으로 물러났다. 0.5.11 릴리스 전
   리뷰는 raw 포인터 인자에 붙은 borrow 표시가 성능 회귀였음을 찾아 고쳤다(`docs/releases/0.5.11.md` 머리말). 런타임
   검사를 넓히는 일이 "정상 경로 비용 상수"를 실제로 넘을 수 있다는 사례다. 이 기준을 공식 원칙 2의 단서로 적을지는
   여전히 열린 질문이고, `project_direction.md`의 원칙 2 문구는 0.5.10 이후 바뀌지 않았다.
2. D와 H: 표기의 비용. 닫힌 error set, `with Ops` 목록, `%E!%T`는 모두 토큰을 늘린다. 공식 원칙 6은 "그만큼의 검사
   이득이 있어야 한다"고 조건을 걸었다. 실제로 오류 이름 오타와 섞인 id에서는 검사 이득이 분명하다. 하지만 집합을
   시그니처마다 적는 비용은 Swift SE-0413이 untyped를 기본으로 권한 바로 그 이유다. Cyber는 열린 `!T`를 남겨 사용자
   코드가 그 비용을 낼지 고르게 하고, 표준 모듈에만 닫힌 집합을 강제했다.
3. F와 예측 가능성: 근사는 보수적이라 건전하지만, 사람이 읽는 뜻과 다르게 동작한다. 0.5.10까지는 문자열 속 단어가
   borrow를 늘렸다. 0.5.11이 주석과 문자열을 뺀 뒤에도 구조체 리터럴의 필드 이름은 borrow를 늘린다(7.6절). 원칙 H(진단이
   고칠 길을 말함)가 이 간극을 메워야 하는데, 오류 문구는 borrow가 왜 아직 살아 있는지(뒤 텍스트에 이름이 있다)를 말하지
   않는다. 0.5.13의 문구는 'Expected exclusive access. There is another active borrow to `a`.'였다. 0.5.13 뒤에 다시 쓴
   'This needs exclusive access to `a`, but another borrow of it is alive.'도 다른 borrow가 살아 있다는 데서 그친다.
   0.5.11의 고침은 근사를 바꾼 것이 아니라 텍스트를 한 번 더 걸러 낸 것이다. 그래서 같은 종류의 간극이 다음 표면
   문법에서 다시 생길 수 있다.
4. C와 G: 예제 주도의 깨는 변경. 예제가 하나씩 마찰을 드러내므로 깨는 변경도 하나씩 온다. 우선순위를 두 번에 나눠 바꾼
   일(5.4절)은 그 중간 상태가 새 함정을 만든 사례다. 원칙 C가 "작게"를 요구하고 원칙 G가 "깨도 된다"를 허용할 때, 깨는
   변경만은 한 번에 크게 하는 편이 싸다.
5. "세 번째 단계 언어" 정체성과 노출 수준: `project_direction.md`는 Cyber를 알고리즘과 메모리를 따로 생각하게 하는
   언어로 두고 `move` · `&&` · `NoCopy`를 선택 도구로 둔다. 그러나 `Array` · `Map`이 `NoCopy`라 첫 스크립트부터 `&` ·
   `&&` · move 오류를 만난다(7.6절의 move 뒤 사용). 2.4 D가 `move` 표기를 없앴지만, Nim의 "조용히 복사"를 고르지
   않았으므로 오류는 남는다. B(조용히 틀리지 않음)와 정체성이 부딪치는 자리이고, Cyber는 B를 골랐다.
6. I와 정의 시점 검사: 시작 비용을 위해 std 본문 검사를 늦춘 일(4.1.1)은 "오류는 이를수록 좋다"는 B의 앞 절반과
   부딪친다. 지금은 표준 모듈 본문 테스트가 그 공백을 메운다.
7. I와 MIR(0.5.12에 새로 생긴 긴장): 시작 비용이 일급 지표라면서 시작을 약 9% 늘리는 층을 넣었다. 결정 문서가 스스로 건
   조건("예산을 넘으면 그 단계를 기본으로 켜지 않는다")을 지키는 대신 예산을 고쳤다. 고친 근거(본문 실행 이득, 두 경로
   유지 비용)는 타당하지만, "일급 지표"가 다른 이득과 맞바꿀 수 있는 값임이 드러났다. 검사가 MIR로 옮겨 가는 3 ·
   4단계에서는 LSP의 `skip_codegen` 경로도 MIR lowering을 돌려야 한다(결정 항목 6). 그래서 같은 맞바꿈이 편집기 응답
   시간에서 한 번 더 온다.
8. F와 B(0.5.11 ~ 0.5.13이 드러낸 긴장): 전진 통과 한 번의 근사로 건전성(B)을 지키려면 규칙을 표면 문법마다 더해야 하고,
   그 규칙은 보수적이라 맞는 프로그램을 거절한다. 0.5.11 호환성 절의
   "`for 0..xs.len() |i|: if xs[i].len() > 3: best = &xs[i]`는 오류"가 그 예다. 루프가 주인을 읽기만 해도 거절하는 것은
   고정점 분석이 없어서다(`project_mid_ir.md` 근거 1). B를 F의 방식으로 지키는 대가가 표현력이고, 그 대가를 줄이는 길로
   MIR을 골랐다.

## 10. 열린 문제 · 건전성 구멍 · 미완 지점

- 원칙 A의 예외 기준을 명문화할 수 있는가. 9.2 1의 기준(표현력 손실이 크고 정상 경로 비용이 상수 또는 0)을 공식 원칙에
  적으면, 넘침 검사는 그 기준을 넘는가. 넘침 검사를 sema의 범위 분석으로 일부 없애는 길(Swift · Rust 최적화기의 일)은 VM
  하나에서 얼마나 얻는가.
- (0.5.11에 닫힘) `chk_err_set`이 함수 값 · vtable 호출을 검사하지 않던 구멍은 닫혔다(5.1절, 등록부 O-15). 남은 질문은
  런타임 검사 없이 정적으로 닫는 방법(바인딩 선언의 집합을 Zig 쪽 반환 타입과 맞대는 검사)이다.
- borrow · move 검사를 MIR로 옮기는 일(계획 3 · 4단계). shadow로 나란히 돌릴 때 두 검사의 진단 차이를 무엇으로
  판정하는가. 지금 sema 검사가 거절하는 프로그램 가운데 MIR 데이터 흐름이 받을 것(루프 back-edge, 텍스트 판정의 오탐)은
  호환된다. 반대로 sema가 받고 MIR이 거절할 것이 나오면 그것은 지금 열려 있는 건전성 구멍이다. 옮기기 전까지 계통 A의
  결함은 표면 문법별 규칙으로만 닫힌다.
- 텍스트 판정의 두 규칙. `lastNamingStmt`는 리터럴 필드 이름을 세고 back-edge 검사는 세지 않는다(4.2.2). 안전 쪽이지만
  같은 프로그램의 두 검사가 "이름이 나온다"를 다르게 본다.
- error set의 좁히기(effect.ts `catchTag`). `!else |err|`에서 일부 이름을 처리하고 나머지를 돌려줄 때, 남은 집합의
  타입을 만들 수 없다. 흐름에 민감한 타이핑이 필요하고, 이것은 원칙 F(전진 통과 한 번)와 맞물린다.
- effect R 채널. 결정 문서가 남긴 다음 과제다. error set이 정한 규칙(선언된 함수는 추론하지 않음, 파라미터 하나의
  다형성, 반환 공변)을 context 파라미터에 그대로 쓸 수 있는가, 아니면 row 다형성이 필요한가.
- 텍스트 last-use의 예측 가능성. 4.2.2의 근사를 AST 이름 해소 기반으로 바꾸면 필드 이름이 일으키는 문제는 물론, 이름이
  같은 람다 매개변수의 문제까지 사라진다. 그 비용(문장마다 하위 트리 순회)과 이득을 재 본 적이 없다. 0.5.11은 텍스트를
  거르는 쪽을 골랐다.
- 1.4 C 2 · 3단계와 lazy bodies. 정의 시점 검사를 trait 제약 함수에만 넣으면 std의 `Any` 템플릿은 늦게 검사하고 trait
  제약 코드는 일찍 검사하는 두 체계가 된다. 0.5.10의 "닿을 때만"과 어떻게 함께 설 수 있는가.
- 스레드용 구조적 병렬(1.4 D). 블록 합류와 취소는 0.5.13의 `s.spawn`으로 생겼다. 남은 것은 borrow다. `Sendable`이 `&T`를
  막는 구조에서 겹치지 않는 slice 조각의 exclusive borrow(`&&T`)를 어떻게 안전하게 넘길 것인가(Rust `thread::scope` +
  `chunks_mut`의 자리). 스레드가 격리 힙을 쓰므로 지금은 조각을 복사해 보내고 결과를 복사해 받는다.
- 열린 평가 순서 항목(등록부 6절). "왼쪽부터"를 규칙으로 정한 뒤에도 네 곳에 어긋남이 남아 있다(N-133은 0.5.13 뒤 고침).
  `str` 전역 변수의 `+`(N-80), `void` 인자(N-81), borrow를 돌려주는 인자(N-136), 취소된 제자리 메서드(N-137)다. 규칙을
  sema의 끌어올리기 자리마다 지키는 방식의 한계다.
- 개발 방식의 효과. 단일 결정자, AI 리뷰, 예제 주도가 언어 일관성에 주는 효과는 측정되지 않았다. 0.5.0 ~ 0.5.13 열네
  릴리스(2026-11-29 ~ 12-22)의 호환성 절 길이와 깨는 변경 수가 그 자료다. 0.5.11(2026-12-14)의 호환성 절은 0.5.0(정수
  넘침 · 값 캡처) 다음으로 길다.

## 11. 이해도 확인 Q&A

Q1. Cyber의 버퍼 재사용은 Perceus의 reuse와 무엇이 같고 무엇이 다른가. A. 둘 다 런타임 유일성 검사로 제자리 갱신을 한다.
Perceus는 precise RC로 모든 생성자에서 ownership 전달 지점을 정확히 계산하고, 마지막 사용이 아닌 곳에는 `dup`을 넣어
언제나 허용한다. Cyber는 `Slice` 메서드 넷에서만 재사용한다. 소스 텍스트의 이름 출현으로 마지막 사용을 근사해
`_reuse := move xs`로 바꾸고, `NoCopy` 값의 마지막이 아닌 사용은 오류로 만든다.

Q2. error set을 "런타임 표현 없는 정적 정보"로 둔 결정이 막은 것과 연 것은. A. 연 것: VM · 바이트코드 · `Future` ·
`spawn` · FFI를 바꾸지 않고 오타 · 완전성 · 전파 검사를 얻었다. 반환 공변이 bitcast라 공짜다. 막은 것은 둘이다. 하나는
오류 payload다. 실패 내용은 `Diag` 인자나 결과 struct로 전한다. 다른 하나는 네이티브 경계에서의 정적 보장이다. 이것은
런타임 `chk_err_set`으로 메우는데, 0.5.10까지는 직접 호출만, 0.5.11부터는 함수 값 · trait 호출까지 검사한다.

Q3. Swift SE-0413은 untyped `throws`를 기본으로 권하는데 Cyber는 표준 모듈에 닫힌 집합을 강제했다. 근거와 대가는. A.
근거는 두 가지다. 모델이 쓴 스크립트가 오류 이름으로 분기한다는 용도와, 오타가 난 비교가 조용히 죽은 분기가 되는
구멍이다. 대가는 API 진화 비용(이름을 더하면 호출자의 완전한 `switch`가 깨짐)이고, 1.0 전 깨는 변경 허용과 `else` 힌트로
받는다.

Q4. Cyber의 넘침 정책이 Rust RFC 560과 갈라지는 지점 둘은.
A. 빌드 모드와 무관하게 언제나 panic이다(VM이 하나). `x % -1`은 언제나 0이다(Rust는 `MIN % -1`에서 panic).

Q5. C의 `&`가 `==`보다 낮은 이유와, Cyber가 그것을 바꾸며 쓴 측정은. A. 초기 C에 `&&`가 없어 `&`가 논리 연산을 겸했다.
`&&`를 나눌 때는 기존 `if (a==b & c==d)` 코드를 깨지 않으려 `&`의 자리를 옮기지 않았다(Ritchie 1982). Cyber는 저장소의
`.cy` 1242개를 옛 tree-sitter 문법과 새 문법으로 파싱해 뜻이 바뀌는 파일(하나)을 센 뒤 바꿨다.

Q6. newtype의 연산자를 Go처럼 전부 열지 않고 `with Ops` 목록으로 연 이유를 원칙으로 말하라. A. 어떤 연산이 뜻이 있는지는
값의 의미가 정하므로 그 판단을 선언에 남긴다(원칙 D). 전부 열면 `UserId + UserId`, `Meters * Meters -> Meters`처럼
단위나 정체성을 깨는 연산이 열린다. 비교 · 해시 · 출력은 구조에서 오므로 선언 없이 연다.

Q7. 체인 줄 잇기가 Python에서는 어렵고 Cyber에서는 쉬운 이유는. A. Cyber의 블록은 `:` 뒤에서만 열리고, `:` 없이 더 깊게
들여 쓴 줄은 원래 오류였다. 그래서 "더 깊음 + `.`으로 시작"을 이어쓰기로 정해도 블록 규칙과 겹치지 않는다. 연산자로
시작하는 줄은 단항 연산자와 모호해 받지 않았다.

Q8. `scope` 블록의 `return`이 합류를 기다리는 것은 Zig의 "no hidden control flow"와 어긋난다. Cyber는 이를 어떻게
다루는가. A. 규칙(합류)을 유지하고 도구로 드러낸다. LSP Information 진단과 inlay hint `waits for fibers`가 그 도구다.
Java JEP 505처럼 오류로 만드는 안은 규칙 1과 맞지 않아 제외했다.

Q9. 원칙 A의 예외 다섯을 들고, 그 공통 기준을 말하라.
A. 예외 다섯은 다음과 같다.

- 넘침 검사
- 전역 변수 · `^T` 뒤 자리의 exclusivity 표(0.5.11 · 0.5.13에 지역 변수에 담은 borrow와 slice 사본까지 확대)
- 네이티브 반환의 `chk_err_set`(0.5.11에 함수 값 · trait 호출까지 확대)
- 끝의 순환 검사
- spawn 스레드의 관리 타입 전역 변수 접근 검사(0.5.11)

공통 기준은 두 가지다. 정적으로 닫으면 표현력이 크게 줄고(전역 별칭 추적, 순환 금지 타입 체계, 호출 그래프 분석), 정상
경로 비용이 상수이거나 0이다. 넘침이 이 기준의 경계에 있다.

Q10. 옛 1.4 C(정의 시점 검사)와 0.5.10의 lazy function bodies는 어떻게 부딪치는가. A. 앞은 오류를 정의 시점으로 당기고,
뒤는 std · core 본문의 검사를 첫 도달로 미룬다. 시작 비용(원칙 I)을 위해 오류를 일찍 내는 것을 포기한 것이다. 그 공백은
표준 모듈 본문 테스트(`src/cli.zig:745`)가 개발 절차로 메운다.

Q11. 0.5.12에 MIR이 들어왔다. 그러면 Cyber의 borrow checker는 이제 Rust처럼 CFG 위에서 도는가. A. 아니다. 0.5.13에서
MIR이 맡은 것은 코드 생성과 그 최적화(인라인, 주소 전달, 값 활성 분석으로 하는 레지스터 합치기)뿐이다. borrow · move ·
별칭 검사와 그 진단은 모두 sema의 전진 통과에 남아 있고, 텍스트 last-use도 그대로다. 검사를 MIR 데이터 흐름으로 옮기는
것은 계획의 3 · 4단계다. "전진 통과 한 번의 근사"를 버리기로 결정했지만, 구현은 의미를 바꾸지 않는 이주부터 했다.

Q12. `s.spawn`은 Rust `thread::scope`에서 무엇을 가져오고 무엇을 두고 왔는가. A. 가져온 것은 블록을 떠나는 모든 길에서의
합류다. 더한 것은 Rust에 없는 협력 취소다. 오류가 나거나 시한이 되면 기다리는 자리에 있는 스레드를 취소한다. 두고 온
것은 `thread::scope`의 존재 이유인 부모 스택 borrow다. Cyber의 스레드는 격리 힙을 쓰므로 borrow 인자는 컴파일 오류이고
값은 `@send`로 복사된다.

## 12. 참고

외부 문헌(이번에 원문을 확인한 것은 "확인"으로 표시):

- D. M. Ritchie, "Operator precedence", net.lang.c, 1982-10-22. https://lysator.liu.se/c/dmr-on-or.html (확인)
- D. M. Ritchie, "The Development of the C Language", HOPL-II, 1993.
  https://www.nokia.com/bell-labs/about/dennis-m-ritchie/chist.html (이번에는 열지 못함. 우선순위 서술의 확인은 위
  1982년 글로 했다)
- Swift SE-0413 "Typed throws"(Implemented, Swift 6.0).
  https://github.com/swiftlang/swift-evolution/blob/main/proposals/0413-typed-throws.md (확인)
- Swift SE-0304 "Structured concurrency".
  https://github.com/swiftlang/swift-evolution/blob/main/proposals/0304-structured-concurrency.md (확인); SE-0176
  "Enforce Exclusive Access to Memory"(결정 문서의 인용을 따름)
- Rust RFC 560 "Integer overflow"(시작일 2014-06-30). https://rust-lang.github.io/rfcs/0560-integer-overflow.html (확인)
- Rust RFC 2094 "Non-lexical lifetimes", 2017
- Haskell 2010 Report 4.2.3 "Datatype Renamings". https://www.haskell.org/onlinereport/haskell2010/haskellch4.html
  (확인); Haskell 1.2 → 1.3 변경 문서. https://www.haskell.org/definition/from12to13.html (확인)
- Go 1.9 type alias와 "defined type" 용어. https://go.dev/blog/alias-names , https://golang.org/design/18130-type-alias
  (검색 결과로 확인)
- Kotlin KEEP-0441 "Rich Errors, aka Error Union Types: Motivation and Rationale"(Design review), KEEP-0462 "Rich
  Errors, aka Error Union Types"(Public discussion).
  https://github.com/Kotlin/KEEP/blob/main/proposals/KEEP-0441-rich-errors-motivation.md ,
  https://github.com/Kotlin/KEEP/blob/main/proposals/KEEP-0462-rich-errors.md (확인, 2026-12-06)
- Effect, "Expected Errors"(`catchTag`). https://effect.website/docs/error-management/expected-errors/ (확인, v3 문서)
- Swift 표준 라이브러리 `IntegerTypes.swift.gyb`(`%`의 넘침 검사).
  https://github.com/swiftlang/swift/blob/main/stdlib/public/core/IntegerTypes.swift.gyb (확인)
- Zig Language Reference의 `@rem` · `@divTrunc`, Errors 절. https://ziglang.org/documentation/master/ (`@rem` ·
  `@divTrunc` 확인. inferred error set 대목은 기억에 따름)
- kotlinx.coroutines `coroutineScope`.
  https://kotlinlang.org/api/kotlinx.coroutines/kotlinx-coroutines-core/kotlinx.coroutines/coroutine-scope.html (확인);
  Python `asyncio.TaskGroup`. https://docs.python.org/3/library/asyncio-task.html#task-groups (확인);
  Rust `std::thread::scope`. https://doc.rust-lang.org/std/thread/fn.scope.html (확인)
- JEP 505 "Structured Concurrency (Fifth Preview)", JDK 25. https://openjdk.org/jeps/505 (열지 못함)
- A. Reinking, N. Xie, L. de Moura, D. Leijen, "Perceus: Garbage Free Reference Counting with Reuse", PLDI 2021.
  https://xnning.github.io/papers/perceus.pdf (확인. 확장판은 MSR-TR-2020-42)
- S. Ullrich, L. de Moura, "Counting Immutable Beans", IFL 2019
- Nim, "Nim Destructors and Move Semantics"(옛 판이 2026-11-15에 2.4.2판을 읽음)
- "Nimony: Design principles", Araq's Musings, 2025-05-03. https://nim-lang.org/araq/nimony.html (확인)
- M. Sústrik, "Structured Concurrency", 2016; N. J. Smith, "Notes on structured concurrency, or: Go statement considered
  harmful", 2018
- J. M. Lucassen, D. K. Gifford, "Polymorphic Effect Systems", POPL 1988
- B. Stroustrup, The Design and Evolution of C++, Addison-Wesley, 1994(열지 못함); "Abstraction and the C++ machine
  model", 2004. https://www.stroustrup.com/abstraction-and-machine.pdf (검색 결과로 확인)
- C. A. R. Hoare, "Hints on Programming Language Design", Stanford AI Memo AIM-224, 1973(열지 못함)
- N. Wirth, "On the Design of Programming Languages", IFIP Congress 1974
- P. J. Landin, "The Next 700 Programming Languages", CACM 1966(off-side rule)

저장소 문서:

- `docs/decisions/project_direction.md`(용도, 백엔드, 정체성, 0.5부터의 설계 원칙)
- `docs/decisions/project_error_sets.md`, `project_branded_types.md`, `project_int_overflow.md`,
  `project_chain_continuation.md`
- `docs/decisions/project_last_use.md`, `project_borrow_model.md`, `project_slice_append_aliasing.md`
- `docs/decisions/project_os_error_names.md`, `project_ref_cycles.md`, `project_alias_exclusivity.md`,
  `project_closure_copy_capture.md`
- `docs/decisions/project_os_cmd.md`, `project_number_operands.md`, `project_operator_lookup.md`,
  `project_overload_exact_match.md`, `project_repl_commands.md`
- `docs/decisions/project_coroutines.md`(scope 블록의 비교 표), `project_planned_features.md`,
  `project_startup_compile_cost.md`
- `docs/decisions/project_mid_ir.md`, `docs/specs/2026-12-14-mid-ir-plan.md`, `project_jit_gate.md`,
  `project_precompiled_bytecode.md`
- `docs/decisions/project_scope_spawn.md`, `project_spawn_globals.md`, `project_const_span.md`,
  `project_borrow_mutability.md`
- `docs/decisions/project_eval_order.md`, `project_compiler_limits.md`
- `docs/releases/0.4.16.md`, `0.4.17.md`, `0.4.20.md`, `0.4.21.md`, `0.5.0.md`, `0.5.3.md`, `0.5.4.md`, `0.5.5.md`,
  `0.5.7.md`, `0.5.8.md`, `0.5.9.md`, `0.5.10.md`, `0.5.11.md`, `0.5.12.md`, `0.5.13.md`
- `HANDOFF.md`(`Closure[F]` 이름 변경을 버린 기록, MIR 3단계의 미결 항목)
- `docs/docs.md`의 Operators, Integer overflow, Newtypes, Moving, Cycle detection, `scope` block 절
