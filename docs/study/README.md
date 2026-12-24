---
aliases: [Cyber 언어 설계 연구 자료, study index, docs/study 입구]
tags:
  - study
  - cyber
  - index
  - language-design
---

# Cyber 0.5.13 언어 설계 연구 자료

> 기준: soomtong/cyber fork의 태그 `0.5.13`, 곧 커밋 `adade453`("Release 0.5.13", 2026-12-22)이다. 모든 소스
> 위치(`src/file.zig:123`)와 동작은 이 커밋을 기준으로 적었다. 그 뒤의 커밋(`79662d1f` · `f3dd45bc` · `84825676`)이 고친
> 것은 0.5.13에서는 열린 것으로 적고 "(0.5.13 뒤 고침)"이라 밝힌다.
> 범위: 0.4.2(`b40531a1`, 2026-11-03)에서 0.5.13까지 1,265커밋이다. 이 폴더의 첫 판은 0.4.2 기준의 1주 학습 가이드였고,
> 둘째 판은 0.5.10(`c2e4dbd0`, 2026-12-06) 기준으로 다시 썼다. 지금 판은 둘째 판의 모든 장을 0.5.13으로 다시 검증해 고친
> 것이다. 예제를 다시 실행했고, 소스 위치와 숫자를 다시 확인했고, 결함을 다시 판정했다.
> 확충(2026-12-23): 각 장에 `예제로 보기` 소제목으로 실행 예제와 해설을 더했다. 기준 판은 그대로 0.5.13이고, 더한 예제는
> 배포된 Linux x86_64 바이너리로 돌렸다(9절). 0.5.14가 닫은 결함은 5.4절에 모았다.
> 오류 문구: 0.5.13 뒤에 다시 쓴 새 문구로 인용한다. 0.5.13의 출력이라고 적은 곳도 그렇다. 소스의 문구는 `1f4e64c2`가
> 바꿨고 이 자료의 인용은 `6b6cab88`부터 맞췄다. 옛 버전의 출력이라고 밝힌 자리에는 그 버전의 문구를 둔다. 10장에는
> 판정할 때의 문구를 그대로 둔 행이 많다.
> 빌드 도구: Zig 0.17.1 이상(`build.zig.zon`의 `minimum_zig_version`).

## 1. 이 자료는 무엇인가

Cyber라는 작은 정적 타입 스크립트 언어의 구현을 따라가는 연구 자료다. 그 언어가 고른 메커니즘을 다른 언어의 메커니즘과
나란히 놓고 대가를 잰다. 여기서 대가는 건전성 구멍, 표현력 손실, 시간 · 공간 · 컴파일 시간 비용이다. 학습 자료이면서,
언어 설계 연구의 토대로도 쓸 수 있게 썼다.

대상 독자와 전제는 다음과 같다.

- C/C++, Rust, Zig, OCaml/Haskell, Ruby, Perl, Python, JS/TS 가운데 여럿에 익숙하고 시스템 설계 경험이 긴 개발자가
  대상이다. 현대 타입 시스템과 비동기 시스템 프로그래밍의 전문가를 포함한다.
- 컴파일러 · 인터프리터의 기본 구조(AST, IR, 바이트코드, dispatch 루프)와 Rust의 ownership 모델은 안다고 가정한다. 쉬운
  비유는 쓰지 않는다.
- Zig와 C를 읽을 수 있어야 소스 읽기 지도를 따라갈 수 있다. 언어 자체는 [00장](00-language-tour.md)이 기능별로 훑는다.

용어 정책은 다음과 같다. 주요 jargon(affine type, borrow checker, NLL, structured concurrency, NaN-boxing 등)은 번역하지
않고 원어로 쓴다. 처음 나오는 장에서 한 번 계보(누가 · 어디서 · 언제)와 함께 설명한다. 그 정의는
[용어집](00-glossary.md)에 모았고, 소스 식별자의 약어는 [약어집](00-abbreviations.md)에 있다.

Cyber 고유 개념어도 번역하지 않는다. 장 본문에서는 borrow, shared borrow(`&T`), exclusive borrow(`&&T`), borrow
checking, move, ownership, owner, lifetime을 원어로 쓴다. Rust에도 이름이 같은 장치(borrow checker, two-phase borrow)가
있으므로, 구별해야 할 때는 어느 언어의 것인지 문맥에 밝힌다. Cyber의 borrow checker는 독립 pass가 아니라 sema 안의
검사다.

## 2. 책 전체의 서사

0.4.2의 Cyber는 upstream(fubark/cyber)이 2025-11의 대규모 재설계 커밋(`b751ca6c`)에서 방향만 틀어 놓고 멈춘 언어였다.
0.3은 동적 타입과 정적 타입을 섞은 gradual typing, NaN-boxing VM, ARC 단일 모델, stackful fiber 하나로 이루어져 있었다.
0.4.2는 거기서 정적 타입 전용, 태그 없는 unboxed 슬롯, 값 ownership과 borrow, stackless generator와 별도 힙의 스레드로
옮겨 가는 도중이었다(`docs/history/cyber_0_3_to_0_4_overview.md`). 문서는 NLL, 순환 탐지, `try` 블록, `Fiber`, error
set을 약속했지만 구현은 없었다. borrow checking은 서로 맞물리지 않는 세
조각이었다(`docs/decisions/project_borrow_model.md` "배경").

0.4.3 ~ 0.4.15는 그 약속을 구현으로 메운 구간이다. 호스트 프로세스를 죽이는 경로와 조용히 틀린 값을 내는 경로를
닫았고(0.4.4, 0.4.5), generator의 프레임 보존을 고쳤다. 임베딩 호스트를 위한 자원 한도(fuel, interrupt, stack limit,
memory limit)도 채웠다.

0.4.16 이후, 특히 0.5.x는 fork가 언어의 모양을 직접 정한 구간이다. 이 흐름은 네 축으로 나뉜다.

1. 메모리 안전. GC나 전면 ARC가 아니라 컴파일 타임 ownership 검사로 메모리 안전을 얻되, Rust의 region(lifetime) 추론은
   들이지 않는다. borrow는 지역 변수 단위의 shared · exclusive 계수와 블록 깊이로 검사하고, 함수 경계의 lifetime 관계는
   `scope` 수식어 하나로만 적는다(0.4.16). 0.4.17에서는 `NoCopy` 값의 암시적 move, 런타임 drop flag 없이 처리하는 분기
   move, `xs = xs.appended(v)`의 버퍼 재사용, 문장 단위로 borrow를 끝내는 non-lexical 규칙이 들어왔다.

   받아들인 계보는 둘이다. 하나는 substructural type(linear logic, uniqueness typing)에서 Cyclone · Rust로 이어진다.
   다른 하나는 Nim 2 · Lean 4 · Koka가 보여 준 "ownership은 컴파일러의 last-use 판정이 다룬다"는 계보다. 둘 다 sema의 한
   번 전진 통과 안에서 끝나는 근사로 들였다. 정적으로 닫지 못한 자리(전역 변수, `^T` 뒤의 별칭)는 Swift의 law of
   exclusivity처럼 런타임 표로 검사한다(0.5.8). [06장](06-memory-ownership.md)이 중심이다.
2. 동시성. upstream이 지운 stackful fiber를 되살려 역할을 나눴다. 값을 내는 쪽은 stackless generator, 기다리는 쪽은
   stackful fiber다. fiber, spawn 스레드, 호스트는 `Future`라는 단일 대기 인터페이스가 잇는다. `await`는 색이
   없다(colorless). `scope |s|:` 블록이 structured concurrency를 들여왔고(0.4.9), 취소는 예외가 아니라 cancel pad를 통한
   강제 unwind다. 스케줄러는 0.4.22의 준비 큐와 0.5.10의 스레드별 timer를 거치며 pull에서 push로 바뀌었다.
   [07장](07-coroutines-concurrency.md)이 다룬다.
3. 타입 시스템. 방향이 일관된다: "검사는 컴파일 타임에, 런타임 표현은 그대로"(`docs/decisions/project_direction.md`
   "0.5부터의 설계 원칙" 2).

   - 부호 있는 정수의 overflow는 panic이다(0.5.0).
   - 람다는 값을 복사해 캡처한다(0.5.0).
   - newtype은 할당 없는 struct다(0.5.4).
   - typed error set은 Zig처럼 정적 정보뿐이고, 레이아웃은 `!T`와 같다(0.5.5).
   - 반환 타입의 오류 집합은 covariant다(0.5.7).
   - 고차 함수는 `%E!%T`로 오류 집합을 보존한다(0.5.10).

   effect system을 전면 수용하지는 않고, effect.ts `Effect<A, E, R>`의 E 채널만 먼저 연 자리다.
   [02장](02-symbols-and-types.md), [03장](03-sema-and-ir.md), [11장](11-design-principles-review.md)이 다룬다.
4. 용도. 이 fork는 Python · Perl · Shell 대용의 스크립트 CLI다. 동시에 CodeAct 방식의 실행 언어다. LLM
   에이전트(tars-agent)가 도구 호출을 JSON으로 나열하는 대신 Cyber 스크립트를 써서 실행한다. 그래서 백엔드는 바이트코드
   VM 하나로 줄였고(JIT · C 백엔드 · wasm freestanding 삭제), 시작 비용을 일급 지표로 다룬다(0.5.10의 lazy function
   bodies). 임베딩 API는 Lua C API의 계보 위에 컴파일 타임 거부(`deny_*`), 모듈 허용 표, 호스트
   대기(`CL_AWAIT`/`cl_vm_resume`)를 얹었다. "모델이 쓰는 스크립트도 설계 기준"이라는 조건은 언어 설계 문헌에 선례가
   거의 없는 제약이다. [08장](08-embedding-builtins-tests.md), [09장](09-agent-loop-and-roadmap.md)이 다룬다.

각 장의 서사는 같은 틀을 쓴다.

- (1) 그 문제 공간의 원류
- (2) 주류 언어가 고른 메커니즘
- (3) Cyber가 고른 더 작은 메커니즘과 그 대가
- (4) 그 대가가 실제로 드러난 결함(F-xx)과 릴리스

Cyber의 선택은 대체로 "이론적으로 완결된 메커니즘보다 sema 한 번의 전진 통과에서 끝나는 근사"다. 그 근사가 어디서
새는지가 이 자료의 연구 가치다. 건전성은 증명하지 않았고, 탐침, 코드 리뷰, 발견 등록부로 좁혀 왔다. 남은 구멍은 각 장
8절과 [10장](10-findings-register.md)에 반례와 함께 있다.

0.5.11 ~ 0.5.13(2026-12-14 ~ 12-22)은 앞의 세 축을 한 걸음씩 밀었고, 구현에서도 큰 변화가 있었다.

- 메모리 안전 쪽은 "빌림 마감"이다. 0.5.10 판이 찾은 `^T` 별칭 use-after-free를, 지역 변수에 담은 borrow를 런타임에
  표시하는 방법으로 닫았다. 불변 span `[&const]T`, 반복문 back-edge 규칙, 깊은 borrow 전파, 대입의 평가 순서(키 → 우변 →
  자리)도 넣었다.
- 동시성 쪽은 spawn 스레드가 힙 값을 담은 전역 변수에 닿으면 panic으로 막고(0.5.11), scope 스레드 `s.spawn`을
  더했다(0.5.13).
- 타입 쪽은 값이 될 수 없는 `Dyn[T]` · `Any` · trait을 선언에서 거부한다(0.5.13).
- 구현 쪽의 가장 큰 변화는 코드 생성이다. 트리 IR에서 바로 바이트코드를 내던 `bc_gen.zig`가 없어지고, 트리 IR → MIR →
  바이트코드가 됐다(0.5.12 도입, 0.5.13에서 트리 경로 삭제).

다만 MIR은 코드 생성, 인라인, 칸 합치기만 맡는다. borrow · move 검사는 여전히 sema의 한 번 통과에 있다. 그래서 "검사는
sema의 전진 통과에서 끝난다"는 이 책의 중심 서술은 그대로다([04장](04-bytecode-gen.md),
[11장](11-design-principles-review.md) 5.8).

## 3. 장 지도

| 장 | 핵심 설계 질문 | 주요 메커니즘 |
|---|---|---|
| [00 언어 투어](00-language-tour.md) | 정적 타입 스크립트 언어는 어디까지 "적지 않아도 되게" 할 수 있는가. 값 · 유일 소유 · 공유 소유 · borrow가 공존할 때 기본은 무엇인가 | 기능별 투어와 다른 언어 대조. 뒤 장의 색인 |
| [01 파이프라인과 프런트엔드](01-pipeline-front-end.md) | 들여쓰기 언어에서 줄 경계와 식의 계속을 누가 정하는가. 우선순위 표는 왜 세 번 바뀌었나. 컴파일러 · formatter · LSP가 문법을 어떻게 공유하는가 | `indent` 토큰, parser의 off-side rule, precedence climbing, `.name` 체인 잇기(0.5.10), `cyber fmt`, `cyber-lsp` |
| [02 심볼 · 모듈 · 타입 시스템](02-symbols-and-types.md) | 오류 집합을 어디까지 타입에 싣는가. nominal 구분을 비용 없이 얻는 법. 다형성을 monomorphization과 동적 dispatch 중 어디에 두는가 | reserve/resolve, 태그 없는 슬롯 레이아웃, typed error set, newtype, trait + `Dyn`, template와 `%T` |
| [03 sema와 IR](03-sema-and-ir.md) | 타입 검사 · ownership 연산 삽입 · IR 생성을 한 번의 전진 통과로 묶으면 무엇을 못 하게 되는가. overload 모호성은 오류인가 순서인가. cte는 런타임과 같은 의미를 내는가 | single forward pass, `Cstr` · `ExprResult`, overload resolution, 평가 순서, cte, lazy function bodies |
| [04 바이트코드 생성](04-bytecode-gen.md) | 트리형 IR을 중간 IR(MIR)을 거쳐 레지스터 VM 명령으로 어떻게 펴는가. 0.5.10까지의 "레지스터 할당 없는 직접 생성"과 무엇이 달라졌나. 정상 경로에 명령을 더하지 않는 취소 · 트레이스 | MIR(낮추기 · 인라인 · 칸 합치기), 저장소 수명 linear scan, frame overlap 호출 규약, superinstruction, cancel pad, pc 키 부가 표 |
| [05 VM 런타임](05-vm-runtime.md) | 정적 타입 인터프리터는 동적 언어 VM과 무엇이 다른가. overflow의 기본 의미. 신뢰하지 않는 스크립트를 멈추는 수단의 비용 | token-threaded computed goto, unboxed slot, overflow panic, fuel · interrupt · stack · memory limit, panic sweep |
| [06 값 ownership과 borrow checking](06-memory-ownership.md) | region 없는 borrow checker는 어디까지 가는가. 조건부 move를 drop flag 없이 처리하는 법. 추적 못 하는 별칭과 ARC 순환 | affine `NoCopy`, 전진 상태 추적 move, 지역 계수 borrow, 문장 단위 텍스트 종료, `scope`, 런타임 exclusivity, 순환 panic |
| [07 코루틴과 동시성](07-coroutines-concurrency.md) | stackless와 stackful을 한 언어에 둘 때 역할 분담. `await`의 색. structured concurrency와 borrow. 취소의 의미. 호스트 이벤트 루프와의 경계 | generator, fiber, colorless `await`, `scope`, cancel pad, 대기 표와 준비 큐, timer heap, 격리 힙 `spawn`, scope 스레드 `s.spawn` |
| [08 임베딩 · 표준 라이브러리 · 테스트](08-embedding-builtins-tests.md) | 임베딩 경계에서 ownership · 오류 · 대기를 어떻게 넘기는가. 권한을 무엇으로 제한하는가. 증명 없이 건전성을 좁히는 테스트 체계 | `cyber.h`, `#[bind]` 슬롯 규약, `deny_*`, resolver 허용 표, `CHK_ERR_SET`, 내장 std 소스, golden 테스트 · 퍼즈 |
| [09 에이전트 루프의 실행 언어](09-agent-loop-and-roadmap.md) | LLM이 쓰는 코드의 실행 언어에 필요한 성질. 승인처럼 긴 호스트 대기를 실행 한도와 어떻게 분리하는가 | CodeAct, `persist_main` 세션, `CL_AWAIT`, 진단 설계, 로드맵 |
| [10 발견 등록부](10-findings-register.md) | 형식 증명이 없는 구현에서 결함 등록부는 무엇의 대용인가. 결함을 어떤 축으로 나눠야 설계에 되먹임이 되는가 | F-01 ~ F-273 · O-1 ~ O-23 · S-1 ~ S-12 · N-1 ~ N-147의 0.5.13 재판정(검증 방법 표기)과 그 뒤 등록한 N-148 ~ N-157, 결함 계통 A ~ O |
| [11 설계 원칙 검토](11-design-principles-review.md) | 0.5의 설계 원칙은 서로 충돌하지 않는가. 다른 언어에서 가져온 것과 두고 온 것의 사후 평가 | Nimony · Nim 2 · Lean 4 · Koka · Julia 검토의 결과, error set · newtype · overflow · 우선순위 · scope 결정, 원칙의 정식화 |
| [용어집](00-glossary.md) · [약어집](00-abbreviations.md) | | jargon의 계보와 Cyber 대응, 소스 약어 |

`예제로 보기`는 각 장 4절의 메커니즘 설명 바로 뒤에 있는 실행 예제다. 통과하는 꼴, 거부되는 꼴, 고쳐 쓰는 꼴을 나란히
놓고 그 결과를 소스의 함수와 잇는다. 6절의 실험이 이 판의 판정 기록이라면, 이쪽은 규칙을 코드로 먼저 보고 싶을 때의
입구다. 용어를 한 프로그램 안에서 이어 보려면 [용어집 12절](00-glossary.md)을 본다. 결함의 반례를 단계별로 따라가려면
[10장](10-findings-register.md) 6절 끝을 본다.

## 4. 읽는 순서

기본 순서는 00 → 01 → … → 11이다. 장의 구성은 모두 같다. 1 한줄 요약, 2 설계 문제, 3 계보, 4 메커니즘, 5 소스 읽기 지도,
6 실험, 7 0.4.2 → 0.5.13 변경, 8 열린 문제, 9 Q&A, 10 참고의 순서다. 그래서 3절과 8절만 이어 읽어도 책의 논지가 선다.
관심에 따라서는 다음 순서를 권한다.

- 타입 시스템 연구자: [00](00-language-tour.md) 4.3 ~ 4.12 → [02](02-symbols-and-types.md) → [03](03-sema-and-ir.md) 3 ·
  4.3 ~ 4.5(bidirectional이라 부를 수 있는가, `%T`는 왜 unification이 아닌가) → [06](06-memory-ownership.md) 전체 →
  [11](11-design-principles-review.md) 5.1 ~ 5.3 · 9절 → [10](10-findings-register.md) 7.1(단일 전진 통과 borrow
  checking 계통).
- 비동기 · 동시성 연구자: [00](00-language-tour.md) 4.13 ~ 4.14 → [07](07-coroutines-concurrency.md) 전체 →
  [04](04-bytecode-gen.md) 4.9 · 4.10(cancel pad, 스택 이동) → [05](05-vm-runtime.md) 4.7 ~ 4.9(스택 성장, panic sweep,
  interrupt) → [06](06-memory-ownership.md) 4.9(런타임 exclusivity) → [10](10-findings-register.md) 9절 끝의 O-1 ·
  O-2(spawn 스레드와 전역 변수)와 6절의 스레드 · fiber 항목 N-124 ~ N-126 · N-143 · N-144.
- 임베딩 호스트를 쓰는 사람: [08](08-embedding-builtins-tests.md) → [05](05-vm-runtime.md) 4.9 ~ 4.11(fuel · interrupt ·
  한도 · `cl_vm_validate`) → [07](07-coroutines-concurrency.md) 4.8(`CL_AWAIT`과 timer) →
  [09](09-agent-loop-and-roadmap.md) 3 · 5절(세션 호스트 실험) → [10](10-findings-register.md) 5절 머리의 무게
  순서(세션과 다시 쓰는 VM의 전역 변수 N-134 · N-135, fiber 취소 중의 panic N-143, 기본 loader N-145)와 아래 5절의 발견.
- 건전성 연구(반례 수집): [10](10-findings-register.md) 4 · 5 · 7절 → [06](06-memory-ownership.md) 8절 →
  [07](07-coroutines-concurrency.md) 8절 → [03](03-sema-and-ir.md) 4.8(cte와 런타임의 어긋남).
- 언어 설계 방법론: [11](11-design-principles-review.md) → [10](10-findings-register.md) 8절(발견 경로의 변화) →
  [09](09-agent-loop-and-roadmap.md) 3.6 · 8.4(모델이 독자인 진단).

## 5. 가장 중요한 발견

아래는 [10장](10-findings-register.md)이 0.5.13으로 다시 판정한 결과에서 고른 것이다. 10장은 F-01 ~ F-273(번호 248개),
O-1 ~ O-23, S-1 ~ S-12, N-1 ~ N-147의 모든 항목을 다시 판정했다. 항목마다 실행 확인, 회귀 시험 확인, 코드 판독 가운데
무엇으로 봤는지도 적었다. 요약하면 이렇다.

- 0.5.10 판에서 닫힌 F 242건을 다시 판정했다(실행 확인 216, 회귀 시험 확인 15, 코드 판독 11). 241건은 그대로 닫혀 있다.
  Debug 빌드의 cte 호출 비용(F-271)만 0.5.11부터 Debug에서 되돌아갔다(N-146).
- 0.5.10 판이 연 O 23개 가운데 14개가 0.5.11에서 닫혔다. 그 판이 "호스트의 안전에 닿는 넷"으로 꼽은 것이 모두 여기 든다.
  `meta.load`(O-14), `^T` 별칭 use-after-free(O-3), `#[bind]` 함수 값의 error set(O-15), spawn 스레드와 전역 변수(O-1 ·
  O-2)다. 이번에 넷 다 0.5.13 바이너리와 C 호스트로 다시 돌려 닫힘을 확인했다.
- 0.5.10 뒤에 쌓인 N-1 ~ N-139는 116개가 닫혔고, 7개가 부분만 닫혔고, 13개가 열려 있다. 나머지 3개(N-124 · N-133 ·
  N-134)는 0.5.13에서 열려 있다가 그 뒤에 고쳤다. 이번 재판정에서 N-140 ~ N-147을 새로 등록했다.

다음은 0.5.13에서 열린 것이다. 10장 5절 머리의 무게 순서를 따른다.

### 5.1 호스트의 안전에 닿는 것

`unsafe`나 FFI 없이 스크립트만으로 호스트 프로세스를 끝내거나 해제된 메모리에 닿는 것들이다. deny 셋을 모두 켜도 열려
있다.

1. choice `switch`의 타입 혼동(N-140, 0.5.13 뒤 고침). 본문 없는 `case .c`가 payload 타입이 다른 `case .s |x|: ...`로
   이어지면, 타입을 검사하지 않고 `int`를 `str` 포인터로 읽어 segfault한다(종료 134). 반대 방향은 오류 없이 값 0을 낸다.
   0.5.10에도 있었고 `84825676`이 컴파일 오류로 닫았다. 이 책의 건전성 구멍 가운데 borrow와 무관한 드문 예다. 10장 6절.
2. 세션과 다시 쓰는 VM의 전역 변수(N-134 · N-135). `persist_main` 세션에서 힙 값 `global`을 선언한 뒤 다음 eval이 그것을
   쓰면 segfault한다(N-134, `79662d1f`가 고침). 세션이 아닌 VM을 다시 쓸 때의 모듈 전역 변수도 같다(N-135). N-135는
   `f3dd45bc`에서는 안전한 panic이 되지만, 그 전역 변수를 쓸 수 없다는 한계는 남는다. 두 결함은 에이전트 루프의 세션
   호스트에 직접 닿는다. [09장](09-agent-loop-and-roadmap.md) 5.1.4.
3. 별칭 exclusivity의 남은 구멍 셋. 0.5.11의 "빌림 마감"은 런타임 표시를 크게 넓혔지만, 표시가 닿지 않는 자리가 남아
   있다.

   - trait 객체의 span을 `for`로 도는 중에 객체를 바꾸는 것(N-43, 0.5.14 뒤 고침)
   - 호출이 돌려준 slice에 쓰는 `id(xs)[0] = E{...}`(N-56)
   - `m[k]` 자리가 부르는 키의 사용자 `hash`가 그 맵을 바꾸는 것(N-142, 0.5.13 뒤 고침)

   셋 다 use-after-free이고 0.5.13 ReleaseSafe에서 segfault한다. 결정 문서와 매뉴얼은 셋을 "한계"로 적어 두었고,
   등록부의 열린 목록에는 없었다. [06장](06-memory-ownership.md) 6.12 · 8절.
4. 정리 경로의 abort. 멈춘 fiber를 취소할 때 그 지역 변수의 `@deinit`이 panic하면 ReleaseSafe는 'unexpected 4'로 끝난다.
   그 뒤 같은 VM의 다음 panic이 'Panic during unwinding. TODO: Abort.'로 호스트를 끝낸다(N-143, 0.5.13 뒤 고침).
   프로그램 끝의 순환 panic이 살아 있는 spawn 스레드와 겹쳐도 abort한다(N-124, `f3dd45bc`가 고침).
   [07장](07-coroutines-concurrency.md) 8절, [09장](09-agent-loop-and-roadmap.md) 5.1.5.

### 5.2 조용히 틀리거나 느려지는 것

- 평가 순서가 아직 어긋나는 자리가 있다. 0.5.13은 대입의 순서를 키 → 우변 → 자리로 정했고, 그 밖의 자리가 남았다.
  [03장](03-sema-and-ir.md).
  - `str` 전역 변수의 `+`는 왼쪽 피연산자를 오른쪽의 호출보다 늦게 읽는다(N-80).
  - `void` 인자는 뒤의 인자보다 늦게 실행된다(N-81).
  - borrow를 돌려주는 인자가 받는 쪽을 바꾸면 값이 옛 객체로 간다(N-136).
  - 제자리 메서드가 취소되면 값이 사라진다(N-137).
- 인자가 연산이나 `if` 식이면 overload가 여전히 선언 순서를 따른다(O-23, 부분). 호출식 인자 `h(get())`는 0.5.11에서
  모호성 오류가 됐다. [03장](03-sema-and-ir.md) 6.2.
- 누수가 남아 있다. fiber를 취소하는 경로의 것(N-65 · N-69 · N-71 · N-81)과 그 밖의 것(pinned 클로저의 함수 포인터 사본
  N-83, 시작하지 못한 스레드 N-125)이다. Debug 빌드가 'leaked N blocks'로 보고한다.
- 자는 fiber N개를 시작하는 시간이 N에 대해 제곱이다(N-144, 0.5.14 뒤 고침). 0.5.10은 N과 무관하게 약 52 ms였고 0.5.13은
  2000개에 약 1초다. 스택을 옮길 때마다 멈춘 fiber 전부를 걷는 구조는 전부터 있었다. 달라진 것은 0.5.13에서 `time.sleep`
  한 번이 새 fiber의 첫 스택을 넘기게 된 점이다. [07장](07-coroutines-concurrency.md) 6.18.
- 라이브러리 기본 loader의 `glob` · `hash` · `term`은 `use os`에서 실패한다(N-145). CLI에서는 된다.
  [08장](08-embedding-builtins-tests.md) 4.4.
- 작은 결함 가운데 그대로인 것은 다음과 같다.
  - `-DCGOTO=0` switch dispatch 경로가 컴파일되지 않는다(S-1).
  - FFI가 꺼진 musl 빌드에서 `os.now()`가 panic한다(S-2).
  - segfault 처리 뒤 2차 panic이 이어진다(S-3).
  - `persist_main` 세션이 eval마다 약 11 KiB씩 는다(S-7).
  - deny 면제를 판정하는 곳이 둘로 갈려 있다(S-6).
  - borrow의 마지막 사용을 소스 텍스트로 판정하는 근사가 남아 있다(S-5). 0.5.11에서 주석과 문자열은 판정에서 빠졌다.
    구조체 리터럴의 필드 이름이나 lambda 매개변수는 borrow를 담은 지역 변수와 철자가 같으면 여전히 사용으로 세어
    borrow를 늘린다([06장](06-memory-ownership.md) 4.4 · 6.2).
- 시험 체계에서는 behavior 시험 파일 셋이 등록되지 않아 돌지 않는다(N-147, 0.5.13 뒤 고침).

### 5.3 계통이 주는 교훈

10장은 결함을 증상이 아니라 "어느 설계 선택이 그 결함을 가능하게 했는가"에 따라 계통 A ~ O로 묶는다. 0.5.13 판정이 더한
관찰은 넷이다.

- A(단일 전진 통과 borrow checking)는 무대를 옮겼을 뿐 계속된다. 닫힌 F 24건(건전성 구멍 22)은 정적 규칙의 빈칸이었고,
  0.5.11 ~ 0.5.13의 N 항목은 정적 규칙을 보완하는 런타임 표시의 빈칸이다. 표시가 닿는 구문을 열거하는 방식이라, 열거에서
  빠진 자리가 구멍이 된다(5.1의 셋, N-43 · N-56 · N-142). MIR이 생겼지만 검사는 옮겨 가지 않았다.
- 코드 생성기를 다시 쓰면 닫힌 계통이 다시 열린다. 0.5.10 판은 B(스택 이동 뒤 내부 포인터)가 수렴했다고 적었다. 그러나
  0.5.12의 MIR이 스택 map, cancel pad, 평가 순서의 항목을 다시 냈다(N-57 ~ N-98의 대부분). 그 대부분은 조각마다의 리뷰가
  바로 잡았다.
- 끝의 순서가 무겁다. 0.5.13의 무거운 항목은 프로그램 · eval · 스레드 · fiber가 끝날 때의 정리에서 나왔다(N-124 · N-125
  · N-134 · N-135 · N-143). 정상 경로는 시험이 촘촘하고 정리 경로는 성기다.
- 문서화된 한계와 열린 결함을 다른 목록에 두면 무게가 가려진다. 별칭 exclusivity의 세 구멍(N-43 · N-56 · N-142)은 문서에
  "한계"로 있었고, 돌려 보니 셋 다 segfault였다. 고쳤다고 적힌 행에도 남은 꼴이 있었다. 임시 값의 원소 필드에 하는
  대입(N-88), 두 겹으로 인라인된 자리의 trace(N-96), never 값의 오류 문구(N-103)다. 등록부는 릴리스마다 열린 것과
  "부분"을 다시 돌려야 한다.

0.5.10 판의 교훈 "검사의 단위가 표면 문법이면 문법이 늘 때마다 구멍이 는다"(10장 7.10)는 그대로다. 그 판이 이름 붙인
계통 N(구문 자리에 둔 신뢰 경계 검사)과 O(투기적 재분석)는 열린 항목이 대부분 닫혔지만 구조는 바뀌지 않았다. 둘로 갈린
deny 면제 판정(S-6)과 선언 순서를 따르는 overload(O-23)가 그 예다.

옛 판들의 "가장 중요한 발견"은 닫혔다. 0.4.2 판의 것은 0.4.3 ~ 0.4.5에 닫혔다. generator의 지역 변수가 보존되지 않던
것(F-01), cte가 복합 대입을 버리던 것(F-20), 지역 변수 257개나 거대한 루프 본문이 호스트를 죽이던 것(F-08 · F-09),
메모리 한도가 없던 것(F-41) 등이다. 0.5.10 판의 넷은 0.5.11에 닫혔다. 닫힌 시점과 커밋, 0.5.13에서 다시 확인한 방법은
[10장](10-findings-register.md) 9절에 있다.

### 5.4 0.5.14가 닫은 것과 새로 찾은 것

0.5.14(`40a22b6c`, 2026-12-23)는 0.5.13에서 열린 것 가운데 다음을 닫았다.

- 순환 panic이 살아 있는 spawn 스레드와 겹칠 때의 abort(N-124)
- 다른 스레드로 보낸 자원의 소유(N-126, `File`만)
- 제자리 호출이 인자보다 먼저 자리를 찾던 것(N-133)
- 세션의 힙 값 전역 변수를 다음 eval이 쓸 때의 segfault(N-134)
- choice `switch`의 타입 혼동(N-140)
- 키의 `hash`가 맵을 바꾸는 use-after-free(N-142)
- 취소 중에 `@deinit`이 panic할 때의 abort(N-143)

`repro/`의 재현을 Linux x86_64의 두 배포 바이너리로 돌려 견준 표가 10장 6절 끝에 있다. 5.1의 것 가운데 스크립트만으로
프로세스가 죽는 재현이 0.5.14에 남은 것은 N-43과 N-56이다(N-43은 0.5.14 뒤 고침).

예제를 확충하며 여덟 항목을 새로 등록했다(N-150 ~ N-157). 무거운 것은 조용한 오답이다. `7 / 2`처럼 리터럴로만 된 식은
기대 타입을 따라간다. 그래서 overload의 선언 순서나(N-150) 더하기 두 항의 순서가(N-151) 값을 바꾼다. 같은 호출이
`const`와 런타임에서 다른 함수를 고르기도 한다(N-152). 나머지는 `cyber.h`에 `[&]T`를 읽는 길이 없는 것(N-153), 보간의
공백이 뒤 인덱스를 깨뜨리는 것(N-156), 진단 셋(N-154 · N-155 · N-157)이다. 여덟 모두 0.5.14 뒤 고쳤다. N-157은 lambda
인자의 본문에서만 남아 있다.

## 6. 0.4.2 → 0.5.13 한눈에 보기

옛 판 머리의 "코루틴 0.3 → 0.4 표"와 "타입 개편 요약"을 0.5.13 현재 상태로 바꾼 표다. 자세한 변경 이력과 근거는 각 장
7절에 있다.

| 주제 | 0.4.2 | 0.5.13 | 장 |
|---|---|---|---|
| 코루틴 | `#[generator]` 하나. 본문의 지역 변수가 `yield`를 넘어 보존되지 않음(F-01). `src/fiber.zig`는 죽은 잔재 | stackless generator(`generator fn`, 프레임 보존 0.4.3) + stackful fiber(0.4.7, VM 명령 세 개로 전환) 병존. scope 스레드 `s.spawn`(0.5.13) | 07 |
| 대기 · 수명 | `Future.await()`만. 비-main 스레드의 `await`는 `@panic("TODO")` | colorless `await`, `scope \|s\|:`(0.4.9), cancel pad 강제 unwind, 호스트 대기 `CL_AWAIT`(0.4.8), 준비 큐(0.4.22), 스레드별 timer와 scope 시한(0.5.10), fiber 안의 소켓 대기(0.5.11), 힙 값 전역 변수에 spawn 스레드가 접근하면 panic(0.5.11) | 07 |
| 타입 | 정적 타입 전용, struct · choice · `?T` · `!T` · trait + `Dyn` · template | + newtype(0.5.4), typed error set(0.5.5), 반환 집합 covariance(0.5.7), `%E!%T`(0.5.10), 모호한 overload는 오류(0.4.21), lambda 결과 타입 추론(0.5.10), 불변 span `[&const]T`(0.5.11), 값이 될 수 없는 `Dyn[T]` · `Any` · trait을 선언에서 거부(0.5.13) | 02, 03 |
| ownership | 맞물리지 않는 borrow checking 세 조각, NLL은 문서에만 | borrow 모델 R1 ~ R6(0.4.16), 암시적 move · 분기 move · 버퍼 재사용 · 문장 단위 borrow 종료(0.4.17), 람다 값 복사 캡처(0.5.0), 람다 · 함수 타입의 borrow 반환 금지(0.5.6), 런타임 exclusivity(0.5.8), 종료 시 순환 panic(0.5.9), 지역 변수에 담은 borrow의 런타임 표시 · back-edge 규칙 · 깊은 borrow 전파(0.5.11), 대입 순서 키 → 우변 → 자리와 `\|&&x\|` 캡처(0.5.13) | 06 |
| 정수 | 넘치면 wrap | 부호 있는 정수는 빌드 모드와 무관하게 'Integer overflow.' panic, `wrapping_*` · `checked_*` 메서드, raw 정수 `r8` ~ `r64`는 wrap(0.5.0), 폭 이상의 시프트는 0(0.5.11) | 05 |
| 문법 | 우선순위 표의 알고리즘 버그 | 우선순위 수정(0.4.6, 0.4.11, 0.4.12, 0.5.3, 0.5.7), symbol 리터럴 `symbol.usd`(0.4.7), 더 깊은 `.name` 줄의 체인 잇기(0.5.10), 소스 16 MiB · 중첩 1000단 한도(0.5.11) | 01 |
| 임베딩 | 첫 eval 실패 뒤 SIGSEGV, 재개 API 없음, 한도 없음 | stack · memory limit(0.4.4 · 0.4.5), `deny_raw_ptrs`(0.4.4), `deny_spawn`(0.4.11), `deny_ffi`(0.4.23), resolver 허용 표(0.4.13), `CL_AWAIT`/`cl_vm_resume`(0.4.8), `CHK_ERR_SET`(0.5.7, 함수 값 호출까지 0.5.11), `cl_mod_lazy_bodies`(0.5.10), `meta.load`의 경로 제한과 cte 평가 예산(0.5.11) | 08, 09 |
| 백엔드 | 바이트코드 VM + 동작하지 않는 JIT · C 백엔드 | 바이트코드 VM 하나(JIT 0.4.3, C 백엔드 0.4.19 삭제), opcode 132 → 145, lazy function bodies(0.5.10), 트리 IR → MIR → 바이트코드(0.5.12, 트리 경로 삭제 0.5.13) | 04, 03 |
| 도구 | REPL, `compile` 덤프 | + `cyber fmt`(0.4.6), `cyber-lsp`(0.4.10), `cyber doc --for-agents`, 표준 모듈 소스를 실행 파일에 내장(0.4.7), 표준 모듈 15 → 24개(0.5.11: `binary` · `net` · `http` · `url` · `hash` · `glob` 등) | 01, 08 |

## 7. 한 장으로 보는 전체 구조

```
  소스(.cy)
     |
     v
 +-------------+   +-------------+   +--------------------+   +-----------------------------+
 | Tokenizer   |-->| parser      |-->| Chunk / sym        |-->| sema (sema*.zig 18개 파일)   |
 | indent 토큰  |   | arena AST   |   | reserve -> resolve |   | 단일 전진 통과:              |
 | (01)        |   | (01)        |   | 타입 · template(02) |   |  타입 검사 · overload ·       |
 +-------------+   +-------------+   +--------------------+   |  ownership · borrow 검사 ·    |
                                                              |  평가 순서 · cancel pad      |
                                       cte (AST 인터프리터) <---|  -> 트리형 IR (03, 06)       |
                                       ct_inline (03)         |  lazy bodies: 닿은 본문만    |
                                                              +--------------+--------------+
                                                                             |
                                                                             v
   +---------------------------------------------+          +-------------------------------+
   | 런타임                                       |          | codegen (04)                  |
   |  vm.c execBytecode: token-threaded (05)     |  u16 명령 | mir_lower: 트리 IR -> MIR,    |
   |  스레드별 힙 · ARC · 순환 panic (06)          |<---------|  인라인. mir_opt · coalesce.  |
   |  generator · fiber · 대기 표 · timer (07)    |          | mir_bc + bc_emit: 칸 배정,    |
   |  spawn · s.spawn 스레드: 격리 힙 (07)         |          |  frame overlap, 부가 표       |
   |  CALL_HOST <-> #[bind] 호스트 함수 (08)       |          |  (ptr_table, cancel_table)    |
   +---------------------------------------------+          +-------------------------------+
        ^                         |
        | cl_vm_eval(x) · resume  | CL_AWAIT · 한도 · interrupt
        |                         v
   호스트(CLI, cyber-lsp, tars-agent 등 libcyber 사용자) (08, 09)

   보조: src/builtins/core.cy(7.6K줄)와 src/std/*.cy를 실행 파일에 내장하고 매 실행 소스에서 컴파일한다.
        0.5.10부터 core · 표준 모듈은 IR이 처음 가리킨 함수 본문만 검사 · 생성한다(03, 08).
```

핵심은 셋이다.

- 검사는 거의 전부 sema의 한 번 전진 통과에서 끝나고, 그 결과인 트리 IR에는 copy · move · destruct가 이미 박혀 있다.
  0.5.12부터는 그 뒤에 MIR이 있고, MIR 위에서 저장소 수명(liveness)과 칸 합치기 분석이 돈다. 그 분석은 코드 생성을 위한
  것이고 borrow · move 검사를 다시 하지 않는다. 검사를 한 번의 통과에 둔 이 결정이 06장의 근사들과 10장 결함 계통 A의
  공통 원인이다.
- VM은 레지스터 기반 token-threaded 인터프리터이고 루프는 C(`src/vm.c`)로 쓰였다. 값은 태그 없는 8바이트 슬롯 여러 개다.
  그래서 슬롯이 포인터인지는 컴파일러가 만든 표만 안다. 스택을 옮기는 VM에서 그 표에 누락이 생긴 것이 10장 결함 계통
  B다.
- 정상 경로 밖의 일(panic 위치, 스택 이동 보정, fiber 취소 정리, 인라인 프레임 복원)은 모두 pc로 찾는 부가 표에 맡긴다.

## 8. 환경 준비

아래 명령은 이 판을 쓰며 macOS aarch64(Zig 0.17.1)에서 실행해 확인했다.

```sh
zig version                                          # 0.17.1 (build.zig.zon: minimum_zig_version = "0.17.1")

# CLI 빌드. 첫 빌드는 build.zig.zon의 의존 패키지를 받으므로 네트워크가 필요하다
zig build cli -Doptimize=ReleaseSafe                  # zig-out/bin/cyber
./zig-out/bin/cyber --version                         # Cyber 0.5.13-DEV build-0-local

# 실험용으로 산출물을 다른 곳에 두기
zig build cli -Doptimize=ReleaseSafe --prefix /path/to/rs

# trace 빌드: 컴파일 각 단계 로그, 바이트코드 덤프, 런타임 호출 트레이스(-v). 처음 빌드는 1분 남짓
zig build cli -Dtrace=true -Doptimize=ReleaseSafe --prefix /path/to/trace
/path/to/trace/bin/cyber -v file.cy > trace.txt 2>&1  # 세 줄짜리 프로그램도 3만 줄을 넘는다. rg로 거른다

# 실행과 바이트코드 덤프(덤프는 표준 오류로 나온다)
./zig-out/bin/cyber file.cy
./zig-out/bin/cyber compile file.cy 2>&1 | less

# 도구
./zig-out/bin/cyber fmt file.cy                       # 제자리 재서식
./zig-out/bin/cyber doc --for-agents                  # 에이전트용 안내(docs/agent-guide.md 내장본)
zig build lsp                                         # cyber-lsp

# 무한 루프가 걱정되는 실험(macOS에는 timeout이 없다)
perl -e 'alarm 5; exec @ARGV' ./zig-out/bin/cyber file.cy
```

빌드 스텝(`zig build -l`)은 `cli`, `lsp`, `lib`, `test`(전체), `behavior-test`, `lib-test`, `lib-standalone-test`,
`cli-test`, `trace-test`, `lsp-test`, `build-test`, `version`이다. 유용한 옵션은 `-Dtrace`, `-Dffi`, `-Dmalloc`,
`-Dtest-filter`(behavior 케이스는 경로로 이름이 붙는다), `-Dtest-shards`다. 이 판에서는 adade453의
`behavior-test`(1,739/1,739) · `lib-test`(214) · `cli-test`(20) · `lsp-test`(69)를 돌려 모두 통과함을 확인했다. 08장이
테스트 체계를 다룬다.

Linux에서는 같은 커밋에서 만든 정적 aarch64 musl 바이너리를 alpine 컨테이너로 돌렸다.

```sh
docker run --rm -v <bin 디렉터리>:/c -v <예제 디렉터리>:/w -w /w alpine /c/cyber x.cy
```

이 판에서 Linux는 플랫폼 차이를 말하는 예제만 다시 돌렸다(9절). musl 빌드는 FFI가 기본으로 꺼져 있다. 그래서
`os.now()`처럼 extern을 부르는 함수가 'Calling an extern function requires FFI, ...' panic을 낸다(05장 D-3). 배포용 gnu
빌드에는 해당하지 않는다.

## 9. 검증 방법과 표기

- 실행 확인: `adade453`을 `git archive`로 따로 풀어 macOS aarch64 바이너리를 빌드하고, 그것으로 예제를 돌려 출력을
  실었다.
  - 주 바이너리는 ReleaseSafe다. 누수나 'Retaining untracked heap object' 같은 Debug 전용 검사는 Debug 빌드로,
    바이트코드 덤프와 `-v`는 `-Dtrace=true` 빌드로 봤다.
  - "0.5.10에서는 이랬다"는 `c2e4dbd0`의 ReleaseSafe 빌드로, "0.5.13 뒤 고침"은 `f3dd45bc`(N-140은 `84825676`) 빌드로
    확인했다.
  - C 호스트 실험(08 · 09장, 10장 O-14 · O-15 · N-135)은 adade453의 `libcyber.a`에 링크했다.
  - 예제 파일은 저장소 밖(세션 scratchpad의 `ex/<장>/`)에 두었으므로 본문의 코드 블록이 원본이다. 열린 N 항목의 재현만
    `docs/study/repro/`에 있다.
- `예제로 보기`의 예제: 배포된 0.5.13 Linux x86_64 glibc 바이너리(`build-670-adade45`)로 돌린 출력이고, 0.5.14에서
  달라지는 것은 그 자리에 적었다. Cyber 코드 블록은 파일 전체이고, 첫 줄(`-- x06_count.cy`)이 파일 이름이다. 바로 뒤
  출력 블록은 표준 출력과 표준 오류를 합친 것이고 `exit=`는 종료 코드다. 경로는 파일 이름만 남겼다. 그래서 블록을 저장해
  돌리면 그대로 대조된다. C 호스트 예제는 같은 릴리스의 `libcyber-linux-x64.a`에 `zig cc`로 링크했다. 다른 언어의 출력은
  실제로 돌린 것만 실었다.
- 플랫폼: 이 판은 macOS aarch64가 기준이다. Linux aarch64(musl, 정적, alpine 컨테이너)로는 플랫폼 차이를 말하는 곳과
  일부 장의 예제만 다시 돌렸다. 00 · 06 · 11장은 예제 대부분, 02 · 05장은 일부다. 다시 돌리지 않은 Linux 서술은 지우거나
  "0.5.10 판의 기록"이라 밝혔다. x86_64로는 `예제로 보기`의 예제와 `repro/`의 재현만 돌렸다(0.5.10 판은 배포판 x86_64
  glibc 바이너리로 한 번 돌렸다).
- 회귀 시험 확인(10장): 그 결함의 회귀 시험이 adade453의 `src/test/`에 있고, `src/behavior_test.zig`에 등록돼 있으며,
  adade453의 시험 전체가 통과한다는 뜻이다. 이 기계에서 돌릴 수 없는 경로(wasm32, AVX2, 호스트 메서드)에 썼다.
- 코드 판독: 실행하지 않고 `adade453`의 소스를 읽어 확인한 것이다. 본문에 "코드 판독"이라 적는다.
- 기록 인용: 릴리스 노트(`docs/releases/0.4.3.md` ~ `0.5.13.md`), 결정 문서(`docs/decisions/*.md`), 옛 판의 서술을
  옮기고 다시 실행하지 않은 것이다. 10장은 항목마다 이 넷 가운데 무엇으로 판정했는지 적는다.
- 이론 · 서지 검증: 각 장의 3절(계보)과 다른 언어 비교는 0.5.10 판에서 Fable 서브에이전트가 원문과 대조해 검증했다. 논문
  · RFC · SE 번호 · 연도를 원문으로 확인하고, 확인하지 못한 주장은 단정을 풀거나 "확인하지 못함"으로 적었다. 이 판은
  계보를 다시 검증하지 않았다. 이 판에서 새로 더한 비교는 원문과 대조하지 않은 일반 지식이다. 04장 3.8의 중간 IR 계보,
  07장 4.11의 scope 스레드 비교 표, 11장 5.7의 새 행, 용어집의 새 항목 넷이 여기 든다.
- 소스 위치는 `src/file.zig:123` 꼴로 적었다. 줄 번호가 어긋나면 `rg -n 'fn 이름' src/`로 다시 찾는다.
- 오류 · panic 문구는 '...'로 인용한다.

## 10. 소스 지도

줄 수는 `adade453`의 `wc -l`이다.

| 영역 | 파일 | 줄 수 | 역할 | 장 |
|---|---|---|---|---|
| 진입 | `main.zig`, `cli.zig`, `format_cli.zig`, `doc_cli.zig`, `lsp_main.zig` | 0.5K, 1.1K, 0.3K, 0.6K, 0.1K | CLI 명령, `fmt`, `doc`, 언어 서버 진입 | 01, 08 |
| 프런트엔드 | `tokenizer.zig`, `parser.zig`, `ast.zig`, `format.zig` | 1.3K, 6.1K, 2.2K, 1.3K | 토큰, 구문 분석, AST, formatter | 01 |
| 지휘 | `compiler.zig` | 3.0K | 단계 순서, 청크 로딩, 기본 loader, lazy bodies의 고정점 | 01, 03 |
| 심볼 · 타입 | `sym.zig`, `chunk.zig`, `module.zig`, `types.zig`, `template.zig` | 1.9K, 1.2K, 1.1K, 1.6K, 0.8K | 이름 공간, 타입 표현, template 인스턴스 | 02 |
| 의미 분석 | `sema.zig`와 `sema_*.zig` 17개, `global_init.zig` | 합 32.4K, 0.3K | 타입 검사, overload, ownership 연산 삽입, borrow checking, 별칭 표시, IR 생성, 전역 변수 초기화 검사 | 03, 06 |
| 컴파일 타임 | `cte.zig`, `ct_inline.zig` | 3.8K, 0.5K | AST 인터프리터, IR 상수화 | 03 |
| IR · 코드젠 | `ir.zig`, `codegen.zig`, `mir.zig`, `mir_lower.zig`, `mir_opt.zig`, `mir_coalesce.zig`, `mir_bc.zig`, `inline_policy.zig`, `bc_emit.zig`, `bytecode.zig` | 1.0K, 0.1K, 1.5K, 2.4K, 0.5K, 0.7K, 2.4K, 0.2K, 1.5K, 1.3K | 트리 IR, 드라이버, MIR과 낮추기 · 최적화 · 칸 합치기, MIR → 바이트코드, 인라인 정책, 방출기, 명령 정의와 덤프 | 03, 04 |
| 실행 | `vm.c`, `vm.h`, `vm.zig`, `thread.zig`, `runtime.zig`, `debug.zig` | 2.1K, 1.0K, 1.9K, 2.0K, 0.4K, 1.4K | 인터프리터 루프, 스레드 · 스택 · panic, 트레이스 | 05 |
| 메모리 | `heap.zig`, `heap_value.zig`, `string.zig`, `mem_account.zig` | 2.0K, 1.2K, 0.8K, 0.1K | 힙 · ARC · 객체 해제, 문자열, memory limit | 05, 06 |
| 동시성 | `fiber_wait.zig`, `worker.zig`, `sync.zig` (generator · fiber 명령은 `vm.c` · `thread.zig`) | 0.9K, 0.5K, 0.2K | 대기 표 · 준비 큐 · timer, spawn 스레드 풀 | 07 |
| 임베딩 | `lib.zig`, `capi.zig`, `include/cyber.h`, `lib_test/`, `refs.zig` | 1.2K, 0.5K, 1.2K, -, 1.3K | libcyber와 C API, lib 테스트, LSP용 참조 기록 | 08 |
| 내장 · 표준 | `builtins/core.cy`, `core.zig`, `meta.zig`, `cy.cy`, `std/*.cy` · `*.zig` | 7.6K, 3.7K, 1.3K, 1.5K, std `.cy` 19.7K | 표준 타입, 호스트 함수, 표준 모듈 24개(기본 loader) | 08 |
| FFI | `cgen.zig`, `builtins/c.zig`, `builtins/ffi_tramp.zig` | 1.1K, 0.6K, 0.2K | `#[extern]` 접착 C 코드 생성과 TinyCC, 콜백 trampoline | 08 |
| 언어 서버 | `src/lsp/` | | `cyber-lsp` | 01, 08 |
| 테스트 | `src/test/` 아래 `.cy` 1,770개(`behavior_test.zig`에 등록된 케이스 1,739개), `behavior_test.zig`, `trace_test.zig`, `tools/*_fuzz_*` | | 동작 명세(`--cytest`), 퍼즈 | 08 |

0.4.2 이후 지워진 것은 다음과 같다.

- `fiber.zig` · `llvm_gen.zig` · `dce.zig` 같은 죽은 코드(`bc169c5b`, 0.4.3)
- `src/jit/`(`b4145397`, 0.4.3)
- C 백엔드와 그 런타임 `aot.c` · `aot.h`, CLI의 `-cc` · `-tcc`(`54ce4f2e`, 0.4.19). `cgen.zig`에는 FFI 접착 코드 생성만
  남았다.

0.5.10 뒤에 지워진 것은 다음과 같다.

- 트리 IR에서 바로 바이트코드를 내던 `bc_gen.zig`(4.4K줄, `8086228f`, 0.5.13). 방출 부분은 `bc_emit.zig`로 남았다.
- NaN-boxing 시절의 죽은 매크로와 `BackendLLVM` 분기 등(`dfbb595d`, 0.5.11)

## 11. 저장소의 다른 문서와의 관계

| 위치 | 내용 | 이 자료와의 관계 |
|---|---|---|
| `docs/docs.md` | 언어 매뉴얼. `cyber doc`이 출력한다 | 문법의 상세는 이쪽. 장들이 매뉴얼과 어긋나는 곳을 찾아 적었다(예: 05장 D-1, 06장 8.1) |
| `docs/agent-guide.md` | 모델용 요약 안내. `cyber doc --for-agents` | 00장 Q8, 09장 3.6 |
| `docs/decisions/*.md` | 설계 결정과 비교 검토(156개) | 각 장 3 · 4 · 7절의 근거. 새 결정은 여기에 먼저 적는다 |
| `docs/releases/*.md` | 릴리스 노트(0.4.3 ~ 0.5.13, 미릴리스는 `unreleased.md`) | 각 장 7절, 10장 4.3 |
| `docs/specs/*.md` | 착수 설계(generator와 fiber 공존, LSP, MIR 계획 `2026-12-14-mid-ir-plan.md` 등) | 01 · 04 · 07장 |
| `docs/history/*.md` | 0.3 → 0.4 변화와 handoff 기록 | 2절의 출발점, 10장의 발견 경로 |

## 12. 한계

- 이 판의 실험은 macOS aarch64가 기준이다. Linux aarch64(musl)는 일부만, Linux x86_64는 `예제로 보기`와 `repro/`만
  돌렸다. Windows, wasm32, ReleaseFast 빌드의 동작은 확인하지 않았다(Debug 빌드는 누수 · 내부 검사 확인에 썼다). 장마다
  아키텍처 의존이 의심되는 곳(시프트 UB, float → int 변환, 스택 상한)에 그 사실을 적었다.
- 일부 결함과 설계 서술은 코드 판독이나 기록 인용에 기댄다. 10장의 검증 열과 각 장의 표기를 보라. 고치기 전에 재현부터
  한다.
- 계보 서술은 0.5.10 판에서 Fable의 검증을 거쳤다. 이 판에서 더한 비교는 9절에 적은 대로 검증하지 않았다. 원문을 열지
  못한 문헌(예: Hoare AIM-224, Wirth 1974, Clarke의 Research Report 383의 연도)은 장마다 "확인하지 못함"으로 남겼다.
- 장은 서로 병렬로 쓰였다. 같은 개념의 정의는 [용어집](00-glossary.md)과 대조해 맞췄지만, 증상 서술처럼 장마다 다른
  예제에서 온 차이는 남아 있다. 예를 들어 여러 장이 같은 O · S · N 항목을 서로 다른 예제로 다시 돌렸다. 판정이 갈리면
  10장이 기준이다.
- 측정값(시작 시간, 전환 비용, 인라인 효과)은 한 기계의 ReleaseSafe 빌드에서 잰 것이다. 이 판의 측정은 다른 작업과
  기계를 같이 쓰는 중에 재서 잡음이 크다. 그래서 같은 장 안에서, 같이 잰 0.5.10 값과 비교할 때만 의미가 있다.
- 로드맵(09장 7절)과 연구 과제(각 장 8절)는 설계 의견이며 구현이나 측정으로 검증되지 않았다.
