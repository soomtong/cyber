---
aliases: [Cyber 언어 설계 연구 자료, study index, docs/study 입구]
tags:
  - study
  - cyber
  - index
  - language-design
---

# Cyber 0.5.10 언어 설계 연구 자료

> 기준: soomtong/cyber fork, 태그 `0.5.10` = 커밋 `c2e4dbd0`("Release 0.5.10", 2026-12-06). 모든 소스 위치(`src/file.zig:123`)와 동작은 이 커밋 기준이다. HEAD `4c1687af`는 기록 커밋 하나를 더했을 뿐 `src/`는 같다.
> 범위: 0.4.2(`b40531a1`, 2026-11-03)에서 0.5.10까지 881커밋. 이 폴더의 옛 판은 0.4.2 기준, Node.js/TS 웹 개발자용 1주 학습 가이드였다. 지금 판은 그것을 대체한다.
> 빌드 도구: Zig 0.17.1 이상(`build.zig.zon`의 `minimum_zig_version`).

## 1. 이 자료는 무엇인가

Cyber라는 작은 정적 타입 스크립트 언어의 구현을 따라가며, 그 언어가 고른 메커니즘을 다른 언어의 메커니즘과 나란히 놓고 대가(건전성 구멍, 표현력 손실, 시간 · 공간 · 컴파일 시간 비용)를 재는 연구 자료다. 학습 자료이면서, 언어 설계 연구의 토대로 쓰도록 쓰였다.

대상 독자와 전제.

- C/C++, Rust, Zig, OCaml/Haskell, Ruby, Perl, Python, JS/TS 가운데 여럿에 익숙하고 시스템 설계 경험이 긴 개발자. 현대 타입 시스템과 비동기 시스템 프로그래밍의 전문가를 포함한다.
- 컴파일러 · 인터프리터의 기본 구조(AST, IR, 바이트코드, dispatch 루프)와 Rust의 ownership 모델은 안다고 가정한다. 쉬운 비유는 쓰지 않는다.
- Zig와 C를 읽을 수 있어야 소스 읽기 지도를 따라갈 수 있다. 언어 자체는 [00장](00-language-tour.md)이 기능별로 훑는다.

용어 정책. 주요 jargon(affine type, borrow checker, NLL, structured concurrency, NaN-boxing 등)은 번역하지 않고 원어로 쓰며, 처음 나오는 장에서 한 번 계보(누가 · 어디서 · 언제)와 함께 설명한다. 그 정의를 [용어집](00-glossary.md)에 모았고, 소스 식별자의 약어는 [약어집](00-abbreviations.md)에 있다. Cyber 고유 개념어도 번역하지 않는다. borrow · shared borrow(`&T`) · exclusive borrow(`&&T`) · borrow checking · move · ownership · owner · lifetime을 장 본문에서 원어로 쓰고, Rust의 같은 이름 장치(borrow checker, two-phase borrow)와 구별해야 할 때는 어느 언어의 것인지 문맥에 밝힌다. Cyber의 borrow checker는 독립 pass가 아니라 sema 안의 검사다.

## 2. 책 전체의 서사

0.4.2의 Cyber는 upstream(fubark/cyber)이 2025-11의 대규모 재설계 커밋(`b751ca6c`)에서 방향만 틀어 놓고 멈춘 언어였다. 0.3의 동적 · 정적 혼합 gradual typing, NaN-boxing VM, ARC 단일 모델, stackful fiber 하나에서, 정적 타입 전용 · 태그 없는 unboxed 슬롯 · 값 ownership과 borrow · stackless generator와 별도 힙의 스레드로 옮겨 가는 도중이었다(`docs/history/cyber_0_3_to_0_4_overview.md`). 문서는 NLL, 순환 탐지, `try` 블록, `Fiber`, error set을 약속했지만 구현은 없었고, borrow checking은 서로 맞물리지 않는 세 조각이었다(`docs/decisions/project_borrow_model.md` "배경").

0.4.3 ~ 0.4.15는 그 약속을 구현으로 메운 구간이다. 호스트 프로세스를 죽이는 경로와 조용히 틀린 값을 내는 경로를 닫았고(0.4.4, 0.4.5), generator의 프레임 보존을 고쳤고, 임베딩 호스트를 위한 자원 한도(fuel, interrupt, stack limit, memory limit)를 채웠다. 0.4.16 이후, 특히 0.5.x는 fork가 언어의 모양을 직접 정한 구간이다. 이 흐름이 네 축으로 나뉜다.

1. 메모리 안전. GC나 전면 ARC가 아니라 컴파일 타임 ownership 검사로 얻되, Rust의 region(lifetime) 추론은 들이지 않는다. borrow는 지역 변수 단위의 공유 · 배타 계수와 블록 깊이로 검사하고, 함수 경계의 lifetime 관계는 `scope` 수식어 하나로만 적는다(0.4.16). 0.4.17에서 `NoCopy` 값의 암시적 move, 런타임 drop flag 없는 갈래 move, `xs = xs.appended(v)`의 버퍼 재사용, 문장 단위의 non-lexical borrow 종료가 들어왔다. substructural type(linear logic, uniqueness typing)에서 Cyclone · Rust로 이어지는 계보와, Nim 2 · Lean 4 · Koka가 보여 준 "ownership은 컴파일러의 last-use 판정이 다룬다"는 계보를 함께 받되, 둘 다 sema의 한 번 전진 통과 안에서 끝나는 근사로 들였다. 정적으로 닫지 못한 자리(전역, `^T` 뒤의 별칭)는 Swift의 law of exclusivity처럼 런타임 표로 검사한다(0.5.8). [06장](06-memory-ownership.md)이 중심이다.
2. 동시성. upstream이 지운 stackful fiber를 되살려 역할을 나눴다. 값을 내는 쪽은 stackless generator, 기다리는 쪽은 stackful fiber이고, `Future`가 fiber · spawn 스레드 · 호스트를 잇는 단일 대기 인터페이스다. `await`는 색이 없다(colorless). `scope |s|:` 블록이 structured concurrency를 들여왔고(0.4.9), 취소는 예외가 아니라 cancel pad를 통한 강제 unwind다. 스케줄러는 0.4.22의 준비 큐와 0.5.10의 스레드별 timer로 pull에서 push로 바뀌었다. [07장](07-coroutines-concurrency.md).
3. 타입 시스템. 방향이 일관된다: "검사는 컴파일 타임에, 런타임 표현은 그대로"(`docs/decisions/project_direction.md` "0.5부터의 설계 원칙" 2). 부호 있는 정수 overflow는 panic(0.5.0), 람다는 값 복사 캡처(0.5.0), newtype은 할당 없는 struct(0.5.4), typed error set은 Zig처럼 정적 정보뿐이고 `!T`와 레이아웃이 같다(0.5.5), 반환 타입의 오류 집합은 covariant(0.5.7), 고차 함수는 `%E!%T`로 집합을 보존한다(0.5.10). effect system을 전면 수용하지 않고, effect.ts `Effect<A, E, R>`의 E 채널만 먼저 연 자리다. [02장](02-symbols-and-types.md), [03장](03-sema-and-ir.md), [11장](11-design-principles-review.md).
4. 용도. 이 fork는 Python · Perl · Shell 대용의 스크립트 CLI이고, LLM 에이전트(tars-agent)가 도구 호출을 JSON으로 나열하는 대신 스크립트를 써서 실행하는 CodeAct 방식의 실행 언어다. 그래서 백엔드는 바이트코드 VM 하나로 줄였고(JIT · C 백엔드 · wasm freestanding 삭제), 시작 비용이 일급 지표이며(0.5.10의 lazy function bodies), 임베딩 API는 Lua C API 계보 위에 컴파일 타임 거부(`deny_*`)와 모듈 허용 표, 호스트 대기(`CL_AWAIT`/`cl_vm_resume`)를 얹었다. "모델이 쓰는 스크립트도 설계 기준"이라는 조건은 언어 설계 문헌에 선례가 거의 없는 제약이다. [08장](08-embedding-builtins-tests.md), [09장](09-agent-loop-and-roadmap.md).

각 장의 서사는 같은 틀을 쓴다. (1) 그 문제 공간의 원류, (2) 주류 언어가 고른 메커니즘, (3) Cyber가 고른 더 작은 메커니즘과 그 대가, (4) 그 대가가 실제로 드러난 결함(F-xx)과 릴리스. Cyber의 선택은 대체로 "이론적으로 완결된 메커니즘보다 sema 한 번의 전진 통과에서 끝나는 근사"이고, 그 근사가 어디서 새는지가 이 자료의 연구 가치다. 건전성은 증명이 아니라 탐침 · 코드 리뷰 · 발견 등록부로 좁혀 왔고, 남은 구멍은 각 장 8절과 [10장](10-findings-register.md)에 반례와 함께 있다.

## 3. 장 지도

| 장 | 핵심 설계 질문 | 주요 메커니즘 |
|---|---|---|
| [00 언어 투어](00-language-tour.md) | 정적 타입 스크립트 언어는 어디까지 "적지 않아도 되게" 할 수 있는가. 값 · 유일 소유 · 공유 소유 · borrow가 공존할 때 기본은 무엇인가 | 기능별 투어와 다른 언어 대조. 뒤 장의 색인 |
| [01 파이프라인과 프런트엔드](01-pipeline-front-end.md) | 들여쓰기 언어에서 줄 경계와 식의 계속을 누가 정하는가. 우선순위 표는 왜 세 번 바뀌었나. 컴파일러 · formatter · LSP가 문법을 어떻게 공유하는가 | `indent` 토큰, parser의 off-side rule, precedence climbing, `.name` 체인 잇기(0.5.10), `cyber fmt`, `cyber-lsp` |
| [02 심볼 · 모듈 · 타입 시스템](02-symbols-and-types.md) | 오류 집합을 어디까지 타입에 싣는가. nominal 구분을 비용 없이 얻는 법. 다형성을 monomorphization과 동적 dispatch 중 어디에 두는가 | reserve/resolve, 태그 없는 슬롯 레이아웃, typed error set, newtype, trait + `Dyn`, template와 `%T` |
| [03 sema와 IR](03-sema-and-ir.md) | 타입 검사 · ownership 연산 삽입 · IR 생성을 한 번의 전진 통과로 묶으면 무엇을 못 하게 되는가. overload 모호성은 오류인가 순서인가. cte는 런타임과 같은 의미를 내는가 | single forward pass, `Cstr` · `ExprResult`, overload resolution, 평가 순서, cte, lazy function bodies |
| [04 바이트코드 생성](04-bytecode-gen.md) | 레지스터 할당 알고리즘 없이 트리형 IR을 레지스터 VM 명령으로 어떻게 펴는가. 정상 경로에 명령을 더하지 않는 취소 · 트레이스 | `reg_end`, frame overlap 호출 규약, inline, superinstruction, cancel pad, pc 키 부가 표 |
| [05 VM 런타임](05-vm-runtime.md) | 정적 타입 인터프리터는 동적 언어 VM과 무엇이 다른가. overflow의 기본 의미. 신뢰하지 않는 스크립트를 멈추는 수단의 비용 | token-threaded computed goto, unboxed slot, overflow panic, fuel · interrupt · stack · memory limit, panic sweep |
| [06 값 ownership과 borrow checking](06-memory-ownership.md) | region 없는 borrow checker는 어디까지 가는가. 조건부 move를 drop flag 없이 처리하는 법. 추적 못 하는 별칭과 ARC 순환 | affine `NoCopy`, 전진 상태 추적 move, 지역 계수 borrow, 문장 단위 텍스트 종료, `scope`, 런타임 exclusivity, 순환 panic |
| [07 코루틴과 동시성](07-coroutines-concurrency.md) | stackless와 stackful을 한 언어에 둘 때 역할 분담. `await`의 색. structured concurrency와 borrow. 취소의 의미. 호스트 이벤트 루프와의 경계 | generator, fiber, colorless `await`, `scope`, cancel pad, 대기 표와 준비 큐, timer heap, 격리 힙 `spawn` |
| [08 임베딩 · 표준 라이브러리 · 테스트](08-embedding-builtins-tests.md) | 임베딩 경계에서 ownership · 오류 · 대기를 어떻게 넘기는가. 권한을 무엇으로 제한하는가. 증명 없이 건전성을 좁히는 테스트 체계 | `cyber.h`, `#[bind]` 슬롯 규약, `deny_*`, resolver 허용 표, `CHK_ERR_SET`, 내장 std 소스, golden 테스트 · 퍼즈 |
| [09 에이전트 루프의 실행 언어](09-agent-loop-and-roadmap.md) | LLM이 쓰는 코드의 실행 언어에 필요한 성질. 승인처럼 긴 호스트 대기를 실행 한도와 어떻게 분리하는가 | CodeAct, `persist_main` 세션, `CL_AWAIT`, 진단 설계, 로드맵 |
| [10 발견 등록부](10-findings-register.md) | 형식 증명이 없는 구현에서 결함 등록부는 무엇의 대용인가. 결함을 어떤 축으로 나눠야 설계에 되먹임이 되는가 | F-01 ~ F-273 재판정, 열린 항목 O-1 ~ O-23과 S-1 ~ S-12, 결함 계통 A ~ O |
| [11 설계 원칙 검토](11-design-principles-review.md) | 0.5의 설계 원칙은 서로 충돌하지 않는가. 다른 언어에서 가져온 것과 두고 온 것의 사후 평가 | Nimony · Nim 2 · Lean 4 · Koka · Julia 검토의 결과, error set · newtype · overflow · 우선순위 · scope 결정, 원칙의 정식화 |
| [용어집](00-glossary.md) · [약어집](00-abbreviations.md) | | jargon의 계보와 Cyber 대응, 소스 약어 |

## 4. 읽는 순서

기본 순서는 00 → 01 → … → 11이다. 장마다 같은 구성(1 한줄 요약, 2 설계 문제, 3 계보, 4 메커니즘, 5 소스 읽기 지도, 6 실험, 7 0.4.2 → 0.5.10 변경, 8 열린 문제, 9 Q&A, 10 참고)이라 3절과 8절만 이어 읽어도 책의 논지가 선다. 관심에 따라 다음 순서를 권한다.

- 타입 시스템 연구자: [00](00-language-tour.md) 4.3 ~ 4.12 → [02](02-symbols-and-types.md) → [03](03-sema-and-ir.md) 3 · 4.3 ~ 4.5(bidirectional이라 부를 수 있는가, `%T`는 왜 unification이 아닌가) → [06](06-memory-ownership.md) 전체 → [11](11-design-principles-review.md) 5.1 ~ 5.3 · 9절 → [10](10-findings-register.md) 7.1(단일 전진 통과 borrow checking 계통).
- 비동기 · 동시성 연구자: [00](00-language-tour.md) 4.13 ~ 4.14 → [07](07-coroutines-concurrency.md) 전체 → [04](04-bytecode-gen.md) 4.9 · 4.10(cancel pad, 스택 이동) → [05](05-vm-runtime.md) 4.7 ~ 4.9(스택 성장, panic sweep, interrupt) → [06](06-memory-ownership.md) 4.9(런타임 exclusivity) → [10](10-findings-register.md) O-1 · O-2(spawn과 전역).
- 임베딩 호스트를 쓰는 사람: [08](08-embedding-builtins-tests.md) → [05](05-vm-runtime.md) 4.9 ~ 4.11(fuel · interrupt · 한도 · `cl_vm_validate`) → [07](07-coroutines-concurrency.md) 4.8(`CL_AWAIT`과 timer) → [09](09-agent-loop-and-roadmap.md) 3 · 5절(세션 호스트 실험) → [10](10-findings-register.md) 5절과 아래 5절의 발견.
- 건전성 연구(반례 수집): [10](10-findings-register.md) 4 · 5 · 7절 → [06](06-memory-ownership.md) 8절 → [07](07-coroutines-concurrency.md) 8절 → [03](03-sema-and-ir.md) 4.8(cte와 런타임의 어긋남).
- 언어 설계 방법론: [11](11-design-principles-review.md) → [10](10-findings-register.md) 8절(발견 경로의 변화) → [09](09-agent-loop-and-roadmap.md) 3.6 · 8.4(모델이 독자인 진단).

## 5. 가장 중요한 발견

[10장](10-findings-register.md)이 0.5.10으로 다시 판정한 결과에서 골랐다. 번호 248개(F-01 ~ F-273) 가운데 242건이 닫혔고, 지금 열린 것은 O-1 ~ O-23의 23개와 그보다 가벼운 코드 결함 S-1 ~ S-12다. 아래 "실행 확인"은 10장이 macOS aarch64와 Linux aarch64(musl) 두 곳에서 다시 돌린 것이다. 10장 5절의 무게 순서를 그대로 따른다.

### 5.1 호스트의 안전에 닿는 넷

1. `meta.load`는 세 `deny_*`를 모두 켜도 파일을 읽는다(O-14). 컴파일 타임에 main 소스 디렉터리 기준으로 파일을 읽으면서 절대 경로와 `..`를 거르지 않는다(`src/builtins/meta.zig:577`, `meta.cy:95`의 TODO). deny 셋을 모두 켠 라이브러리 호스트가 `/tmp/turn.cy` 같은 경로꼴 uri로 eval하면 `/etc/hosts`를 읽었다. uri를 디렉터리 없는 `main`으로 주면 'CompileError: Cannot determine root path.'로 실패하니, 지금의 방어는 uri 모양에 기댄 우연이다. 메모리 안전이 아니라 권한 모델의 구멍이고, 당장의 방어는 resolver에서 `meta`를 막는 것이다. [08장](08-embedding-builtins-tests.md) 4.5 · E7. 실행 확인.
2. `^T` 두 핸들과 지역에 담은 borrow → use-after-free(O-3). `b := a` 뒤 `r := &a.*[0]`을 지역에 두고 `b.* << i`로 버퍼를 키우면 `r`이 해제된 버퍼를 읽는다. 정적 검사는 이름 단위라 `a`와 `b`가 같은 객체임을 모르고, 0.5.8의 런타임 exclusivity 표시는 호출 · 반복이 진행 중일 때만 걸린다(같은 일을 함수 경계로 옮기면 잡힌다). 10장의 예제는 종료 0으로 쓰레기 값을 찍고, 06장의 다른 예제는 abort한다. `unsafe` 없이 스크립트만으로 닿고 deny 셋으로 닫히지 않는다. [06장](06-memory-ownership.md) 6.9 · 8.1, 10장 O-3. 실행 확인.
3. 함수 값으로 부른 `#[bind]` 함수의 error set 무검사(O-15). 0.5.7의 `CHK_ERR_SET`은 직접 호출 자리에만 붙는다(`src/bc_gen.zig:1757`). 같은 호스트 함수를 `f := host.check`로 부르면 집합 밖 `error.Gone`이 통과하고, 그 값이 `else` 없는 `switch`에 닿으면 'integer does not fit in destination type'으로 호스트 프로세스가 끝난다(rc 134). 직접 호출이면 panic이고 호스트는 산다. 불변식을 깨는 쪽이 호스트라 O-3보다 가볍지만, 호스트의 실수 하나가 프로세스 종료가 된다. 10장은 이것을 higher-order cast(Findler · Felleisen, ICFP 2002)의 빈칸으로 읽는다. [08장](08-embedding-builtins-tests.md) 4.3 · E6. 실행 확인.
4. spawn 스레드와 전역(O-1 · O-2). 전역은 VM에 하나인데 힙은 스레드마다 따로다. spawn 스레드가 관리 타입 전역에 대입한 값은 그 스레드 힙에 있다. future를 await하면 0.5.9 순환 검사가 먼저 멈추지만(틀린 'Reference cycle' 진단), 버리면 스레드 힙이 sweep되어 다음 `print(g)`가 segfault한다(F-273 확장). main과 spawn 스레드가 같은 전역 컨테이너를 동시에 쓰는 data race도 재현된다. `@check_sendable`은 인자 · 결과만 보고 본문의 전역 접근은 보지 않는다. `deny_spawn`이 둘을 닫는다. [07장](07-coroutines-concurrency.md) 4.9, 10장 O-1 · O-2. 실행 확인.

### 5.2 조용히 틀리거나 컴파일을 붙잡는 것

- 원소 수가 맞지 않는 `[N]T{...}`가 조용히 `[k]T`가 된다(O-16). `a := [4]int{}`는 `[0]int`, `[2]int{1, 2, 3}`은 `[3]int`다(`src/sema_init.zig:354-359`). 메모리 안전은 지켜지지만 적은 타입 표기가 무시된다. Rust · Zig는 개수 불일치를 컴파일 오류로 한다. [07장](07-coroutines-concurrency.md) 8절.
- 토큰 시작 위치 24비트가 16 MiB에서 조용히 넘친다(O-17). 큰 생성 소스에서 오류 위치가 틀리고, 맞는 프로그램이 'Could not find the symbol' 오류로 거부된다. `cyber fmt`만 이 한계를 안다. [01장](01-pipeline-front-end.md) 6.10.
- 인자가 호출식이면 overload가 선언 순서를 따른다(O-23). 0.4.21의 모호성 검사가 호출식 인자를 재분석하지 못해 건너뛰므로, 리터럴 인자면 오류일 프로그램이 `h(get())` 꼴로 바꾸면 통과하고 선언 순서가 결과를 정한다. [03장](03-sema-and-ir.md) 6.2.
- 결과 타입을 추론하는 블록 lambda의 재검사가 중첩 깊이에 지수다(O-19). 깊이 d에서 본문 검사가 2^(d+1) − 2번이고, d = 22에서 실행이 11.75초 걸렸다. [03장](03-sema-and-ir.md) 6.6.
- cte에 평가 예산이 없다(O-20). 컴파일 타임 호출 하나가 컴파일을 얼마든지 붙든다. deny 셋으로 닫히지 않는다. [03장](03-sema-and-ir.md) 6.7.
- 표현의 구멍 둘: struct의 좁은 필드가 든 워드의 나머지 바이트가 초기화되지 않고 raw pointer로 읽힌다(O-21, [02장](02-symbols-and-types.md) 6.11). `<<` · `>>`의 시프트 횟수 64 ~ 255가 C의 undefined behavior 그대로다(O-22, `src/vm.c:1741`, [05장](05-vm-runtime.md) 8절). (2026-12-11 고침: 폭 이상이면 `<<` · `>>`는 0, O-22)
- 작은 결함 가운데 눈여겨볼 것: `-DCGOTO=0` switch dispatch 경로가 컴파일되지 않는다(S-1). FFI가 꺼진 musl 빌드에서 `os.now()`가 panic한다(S-2). segfault 처리 뒤 2차 panic이 이어진다(S-3). borrow의 마지막 사용을 소스 텍스트로 판정해 주석 · 문자열 속 이름이 borrow를 늘린다(S-5, [06장](06-memory-ownership.md) 4.4 · 6.2). `persist_main` 세션이 eval마다 약 10.7 KiB씩 는다(S-7).

### 5.3 계통이 주는 교훈

10장은 결함을 증상이 아니라 "어느 설계 선택이 그 결함을 가능하게 했는가"로 계통 A ~ O에 묶는다. 설계자에게 가장 큰 되먹임은 넷이다.

- A. 단일 전진 통과 borrow checking(닫힌 24건, 그 가운데 건전성 구멍 22). borrow · move를 CFG 위 dataflow 없이 sema의 한 번 통과에서 검사하므로, borrow를 만드는 표면 문법마다 규칙을 따로 써야 하고 그 빈칸이 구멍이 된다. 열린 O-3 · O-4 · S-5가 여기 속한다.
- D. 두 번째 해석기(닫힌 14건, 열린 O-20). 같은 의미를 cte와 VM에서 두 번 구현하면 어긋나고, 자원 제한도 두 번 구현해야 한다.
- N. 구문 자리에 둔 신뢰 경계 검사(이번 판에서 이름 붙음, 열린 O-14 · O-15 · S-6). 권한은 위험한 구문의 열거(`deny_*`)로, FFI 결과 검사는 직접 호출 자리에만 두었다. 열거하지 않은 효과와 경로가 통과한다. 10장은 대안의 계보로 capability를 든다.
- O. 단일 통과 안의 투기적 재분석(이번 판에서 이름 붙음, 열린 O-19 · O-23 · S-9). "해 보고 버리는" 재분석이 중첩되면 곱으로 늘고, 부작용이 있으면 건너뛰어 검사에 빈칸이 생긴다.

공통된 교훈은 "검사의 단위가 표면 문법이면 문법이 늘 때마다 구멍이 는다"(10장 7.10)이다. 그 밖에 등록부에 번호로 오르지 않은 설계 질문도 있다. panic은 스레드 힙을 sweep할 뿐 `scope` 안 형제 fiber가 쥔 값의 `@deinit`을 돌지 않는다. 이것이 scope borrow의 건전성 논증과 어떻게 맞물리는지는 [07장](07-coroutines-concurrency.md) 8절 1이 열린 문제로 남겼다.

옛 판의 "가장 중요한 발견"(generator 지역 보존 F-01, cte 복합 대입 F-20, 지역 257개 · 거대 루프 본문의 호스트 사망 F-08 · F-09, 메모리 한도 부재 F-41 등)은 모두 0.4.3 ~ 0.4.5에 닫혔다. 닫힌 시점과 커밋은 [10장](10-findings-register.md) 9절에 있다.

## 6. 0.4.2 → 0.5.10 한눈에 보기

옛 판 머리의 "코루틴 0.3 → 0.4 표"와 "타입 개편 요약"을 0.5.10 현재 상태로 바꾼 표다. 자세한 변경 이력과 근거는 각 장 7절에 있다.

| 주제 | 0.4.2 | 0.5.10 | 장 |
|---|---|---|---|
| 코루틴 | `#[generator]` 하나. 본문 지역이 `yield`를 넘어 보존되지 않음(F-01). `src/fiber.zig`는 죽은 잔재 | stackless generator(`generator fn`, 프레임 보존 0.4.3) + stackful fiber(0.4.7, VM 명령 세 개로 전환) 병존 | 07 |
| 대기 · 수명 | `Future.await()`만. 비-main 스레드의 `await`는 `@panic("TODO")` | colorless `await`, `scope \|s\|:`(0.4.9), cancel pad 강제 unwind, 호스트 대기 `CL_AWAIT`(0.4.8), 준비 큐(0.4.22), 스레드별 timer와 scope 시한(0.5.10) | 07 |
| 타입 | 정적 타입 전용, struct · choice · `?T` · `!T` · trait + `Dyn` · template | + newtype(0.5.4), typed error set(0.5.5), 반환 집합 covariance(0.5.7), `%E!%T`(0.5.10), 모호한 overload는 오류(0.4.21), lambda 결과 타입 추론(0.5.10) | 02, 03 |
| ownership | 맞물리지 않는 borrow checking 세 조각, NLL은 문서에만 | borrow 모델 R1 ~ R6(0.4.16), 암시적 move · 갈래 move · 버퍼 재사용 · 문장 단위 borrow 종료(0.4.17), 람다 값 복사 캡처(0.5.0), 람다 · 함수 타입의 borrow 반환 금지(0.5.6), 런타임 exclusivity(0.5.8), 종료 시 순환 panic(0.5.9) | 06 |
| 정수 | 넘치면 wrap | 부호 있는 정수는 빌드 모드와 무관하게 'Integer overflow.' panic, `wrapping_*` · `checked_*` 메서드, raw 정수 `r8` ~ `r64`는 wrap(0.5.0) | 05 |
| 문법 | 우선순위 표의 알고리즘 버그 | 우선순위 수정(0.4.6, 0.4.11, 0.4.12, 0.5.3, 0.5.7), symbol 리터럴 `symbol.usd`(0.4.7), 더 깊은 `.name` 줄의 체인 잇기(0.5.10) | 01 |
| 임베딩 | 첫 eval 실패 뒤 SIGSEGV, 재개 API 없음, 한도 없음 | stack · memory limit(0.4.4 · 0.4.5), `deny_raw_ptrs`(0.4.4), `deny_spawn`(0.4.11), `deny_ffi`(0.4.23), resolver 허용 표(0.4.13), `CL_AWAIT`/`cl_vm_resume`(0.4.8), `CHK_ERR_SET`(0.5.7), `cl_mod_lazy_bodies`(0.5.10) | 08, 09 |
| 백엔드 | 바이트코드 VM + 동작하지 않는 JIT · C 백엔드 | 바이트코드 VM 하나(JIT 0.4.3, C 백엔드 0.4.19 삭제), opcode 132 → 144, lazy function bodies(0.5.10) | 04, 03 |
| 도구 | REPL, `compile` 덤프 | + `cyber fmt`(0.4.6), `cyber-lsp`(0.4.10), `cyber doc --for-agents`, 표준 모듈 소스를 실행 파일에 내장(0.4.7) | 01, 08 |

## 7. 한 장으로 보는 전체 구조

```
  소스(.cy)
     |
     v
 +-------------+   +-------------+   +--------------------+   +-----------------------------+
 | Tokenizer   |-->| parser      |-->| Chunk / sym        |-->| sema (sema_*.zig 18개 파일)  |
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
   | 런타임                                       |          | bc_gen (04)                   |
   |  vm.c execBytecode: token-threaded (05)     |  u16 명령 | reg_end 배정, frame overlap,  |
   |  스레드별 힙 · ARC · 순환 panic (06)          |<---------| inline, 부가 표(ptr_table,    |
   |  generator · fiber · 대기 표 · timer (07)    |          | cancel_table, inline_sites)   |
   |  spawn 스레드: 격리 힙 + @send 복사 (07)       |          +-------------------------------+
   |  CALL_HOST <-> #[bind] 호스트 함수 (08)       |
   +---------------------------------------------+
        ^                         |
        | cl_vm_eval(x) · resume  | CL_AWAIT · 한도 · interrupt
        |                         v
   호스트(CLI, cyber-lsp, tars-agent 등 libcyber 사용자) (08, 09)

   보조: src/builtins/core.cy(6.7K줄)와 src/std/*.cy를 실행 파일에 내장하고 매 실행 소스에서 컴파일한다.
        0.5.10부터 core · 표준 모듈은 IR이 처음 가리킨 함수 본문만 검사 · 생성한다(03, 08).
```

핵심은 셋이다.

- 검사는 거의 전부 sema의 한 번 전진 통과에서 끝나고, 그 결과인 IR에는 copy · move · destruct가 이미 박혀 있다. IR 위에서 다시 도는 분석(liveness, CFG dataflow)은 없다. 이 결정이 06장의 근사들과 10장 결함 계통 A의 공통 원인이다.
- VM은 레지스터 기반 token-threaded 인터프리터이고 루프는 C(`src/vm.c`)로 쓰였다. 값은 태그 없는 8바이트 슬롯 여러 개이므로, 슬롯이 포인터인지는 컴파일러가 만든 표만 안다. 스택을 옮기는 VM에서 그 표의 누락이 10장 결함 계통 B다.
- 정상 경로 밖의 일(panic 위치, 스택 이동 보정, fiber 취소 정리, 인라인 프레임 복원)은 모두 pc로 찾는 부가 표에 맡긴다.

## 8. 환경 준비

아래 명령은 이 판을 쓰며 macOS aarch64(Zig 0.17.1)에서 실행해 확인했다.

```sh
zig version                                          # 0.17.1 (build.zig.zon: minimum_zig_version = "0.17.1")

# CLI 빌드. 첫 빌드는 build.zig.zon의 의존 패키지를 받으므로 네트워크가 필요하다
zig build cli -Doptimize=ReleaseSafe                  # zig-out/bin/cyber
./zig-out/bin/cyber --version                         # Cyber 0.5.10-DEV build-0-local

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

빌드 스텝(`zig build -l`): `cli`, `lsp`, `lib`, `test`(전체), `behavior-test`, `lib-test`, `lib-standalone-test`, `cli-test`, `trace-test`, `lsp-test`, `build-test`, `version`. 유용한 옵션은 `-Dtrace`, `-Dffi`, `-Dmalloc`, `-Dtest-filter`(behavior 케이스는 경로로 이름이 붙는다), `-Dtest-shards`다. 이 판을 쓰는 동안 전체 `zig build test`는 돌리지 않았다. 08장이 테스트 체계와 개별 스텝의 결과를 다룬다.

Linux 실행은 같은 커밋에서 만든 정적 aarch64 musl 바이너리를 alpine 컨테이너로 돌렸다.

```sh
docker run --rm -v <bin 디렉터리>:/c -v <예제 디렉터리>:/w -w /w alpine /c/cyber x.cy
```

musl 빌드는 FFI가 기본으로 꺼져 있어 `os.now()`처럼 extern을 부르는 함수가 'Calling an extern function requires FFI, ...' panic을 낸다(05장 D-3). 배포용 gnu 빌드에는 해당하지 않는다.

## 9. 검증 방법과 표기

- 실행 확인: 예제를 `c2e4dbd0`에서 ReleaseSafe로 빌드한 macOS aarch64 바이너리와 Linux aarch64(musl, 정적) 바이너리 둘로 돌려 출력을 그대로 실었다. 두 출력이 다르면 차이를 적었다(경로, 스레드 번호, 쓰레기 값, 종료 코드 134 대 139 등). 마지막 단계에서 배포판 Linux x86_64 glibc 바이너리(0.5.10 `build-286-c2e4dbd`, docker `linux/amd64` 에뮬레이션)로 00 · 01 · 02 · 03 · 06 · 07 · 11장 예제와 10장 재현 예제를 다시 돌려, 시간 값 외에는 같은 출력을 확인했다. 06장의 `^T` 별칭 use-after-free도 x86_64에서 호스트 abort로 재현된다. 예제 파일은 저장소 밖(세션 scratchpad의 `ex/<장>/`)에 두었으므로 본문의 코드 블록이 원본이다.
- 코드 판독: 실행하지 않고 `c2e4dbd0`의 소스를 읽어 확인한 것. 본문에 "코드 판독"이라 적는다.
- 기록 인용: 릴리스 노트(`docs/releases/0.4.3.md` ~ `0.5.10.md`), 결정 문서(`docs/decisions/*.md`), 옛 등록부의 서술을 옮기고 다시 실행하지 않은 것. 10장이 이 셋을 구분해 표기한다.
- 이론 · 서지 검증: 각 장의 3절(계보)과 다른 언어 비교는 장 작성과 별도로 Fable 서브에이전트가 검증했다(`docs/study` 재작성 공통 지침의 검증 절차). 논문 · RFC · SE 번호 · 연도를 원문으로 확인하고, 확인하지 못한 주장은 단정을 풀거나 "확인하지 못함"으로 적었다. 계보 서술의 "확인하지 못함"은 그 뜻이다. 장을 쓴 뒤에도 장마다 Fable 서브에이전트가 한 번 더 계보 · 서지 · 다른 언어 비교를 원문과 대조해 틀린 곳을 고쳤다.
- 소스 위치는 `src/file.zig:123` 꼴로 적었다. 줄 번호가 어긋나면 `rg -n 'fn 이름' src/`로 다시 찾는다.
- 오류 · panic 문구는 '...'로 인용한다.

## 10. 소스 지도

줄 수는 `c2e4dbd0`의 `wc -l`이다.

| 영역 | 파일 | 줄 수 | 역할 | 장 |
|---|---|---|---|---|
| 진입 | `main.zig`, `cli.zig`, `format_cli.zig`, `doc_cli.zig`, `lsp_main.zig` | 0.5K, 1.1K, 0.3K, 0.6K, 0.1K | CLI 명령, `fmt`, `doc`, 언어 서버 진입 | 01, 08 |
| 프런트엔드 | `tokenizer.zig`, `parser.zig`, `ast.zig`, `format.zig` | 1.3K, 6.0K, 2.2K, 1.3K | 토큰, 구문 분석, AST, formatter | 01 |
| 지휘 | `compiler.zig` | 2.8K | 단계 순서, 청크 로딩, 기본 loader, lazy bodies의 고정점 | 01, 03 |
| 심볼 · 타입 | `sym.zig`, `chunk.zig`, `module.zig`, `types.zig`, `template.zig` | 1.9K, 1.2K, 1.1K, 1.6K, 0.8K | 이름 공간, 타입 표현, template 인스턴스 | 02 |
| 의미 분석 | `sema.zig`와 `sema_*.zig` 17개, `global_init.zig` | 합 25.6K, 0.3K | 타입 검사, overload, ownership 연산 삽입, borrow checking, 별칭 표시, IR 생성, 전역 초기화 검사 | 03, 06 |
| 컴파일 타임 | `cte.zig`, `ct_inline.zig` | 3.2K, 0.5K | AST 인터프리터, IR 상수화 | 03 |
| IR · 코드젠 | `ir.zig`, `bc_gen.zig`, `bytecode.zig` | 1.0K, 4.4K, 1.3K | IR, 바이트코드 생성, 명령 정의와 덤프 | 03, 04 |
| 실행 | `vm.c`, `vm.h`, `vm.zig`, `thread.zig`, `runtime.zig`, `debug.zig` | 2.1K, 1.0K, 1.8K, 1.9K, 0.4K, 1.3K | 인터프리터 루프, 스레드 · 스택 · panic, 트레이스 | 05 |
| 메모리 | `heap.zig`, `heap_value.zig`, `string.zig`, `mem_account.zig` | 1.9K, 1.2K, 0.8K, 0.1K | 힙 · ARC · 객체 해제, 문자열, memory limit | 05, 06 |
| 동시성 | `fiber_wait.zig`, `worker.zig`, `sync.zig` (generator · fiber 명령은 `vm.c` · `thread.zig`) | 0.5K, 0.5K, 0.1K | 대기 표 · 준비 큐 · timer, spawn 스레드 풀 | 07 |
| 임베딩 | `lib.zig`, `capi.zig`, `include/cyber.h`, `lib_test/`, `refs.zig` | 1.1K, 0.5K, 1.2K, -, 1.3K | libcyber와 C API, lib 테스트, LSP용 참조 기록 | 08 |
| 내장 · 표준 | `builtins/core.cy`, `core.zig`, `meta.zig`, `cy.cy`, `std/*.cy` · `*.zig` | 6.8K, 3.3K, 1.3K, 1.5K, std `.cy` 14.5K | 표준 타입, 호스트 함수, 표준 모듈 15개(기본 loader) | 08 |
| FFI | `cgen.zig`, `builtins/c.zig` | 1.0K, 0.5K | `#[extern]` 접착 C 코드 생성과 TinyCC | 08 |
| 언어 서버 | `src/lsp/` | | `cyber-lsp` | 01, 08 |
| 테스트 | `src/test/` 아래 `.cy` 1,274개, `behavior_test.zig`, `trace_test.zig`, `tools/*_fuzz_*` | | 동작 명세(`--cytest`), 퍼즈 | 08 |

0.4.2 이후 지워진 것: `fiber.zig` · `llvm_gen.zig` · `dce.zig` 같은 죽은 코드(`bc169c5b`, 0.4.3), `src/jit/`(`b4145397`, 0.4.3), C 백엔드와 그 런타임 `aot.c` · `aot.h`, CLI의 `-cc` · `-tcc`(`54ce4f2e`, 0.4.19). `cgen.zig`는 FFI 접착 코드 생성만 남았다.

## 11. 저장소의 다른 문서와의 관계

| 위치 | 내용 | 이 자료와의 관계 |
|---|---|---|
| `docs/docs.md` | 언어 매뉴얼. `cyber doc`이 출력한다 | 문법의 상세는 이쪽. 장들이 매뉴얼과 어긋나는 곳을 찾아 적었다(예: 05장 D-1, 06장 8.1) |
| `docs/agent-guide.md` | 모델용 요약 안내. `cyber doc --for-agents` | 00장 Q8, 09장 3.6 |
| `docs/decisions/*.md` | 설계 결정과 비교 검토(125개) | 각 장 3 · 4 · 7절의 근거. 새 결정은 여기에 먼저 적는다 |
| `docs/releases/*.md` | 릴리스 노트(0.4.3 ~ 0.5.10) | 각 장 7절, 10장 4.3 |
| `docs/specs/*.md` | 착수 설계(generator와 fiber 공존, LSP 등) | 01 · 07장 |
| `docs/history/*.md` | 0.3 → 0.4 변화와 handoff 기록 | 2절의 출발점, 10장의 발견 경로 |

## 12. 한계

- 실험은 aarch64(macOS, Linux musl)에서만 했다. x86-64, Windows, wasm32, ReleaseFast · Debug 빌드의 동작은 대부분 확인하지 않았다. 장마다 아키텍처 의존이 의심되는 곳(시프트 UB, float → int 변환, 스택 상한)에 그 사실을 적었다.
- 일부 결함과 설계 서술은 코드 판독이나 기록 인용에 기댄다. 10장의 검증 열과 각 장의 표기를 보라. 고치기 전에 재현부터 한다.
- 계보 서술은 Fable의 검증을 거쳤지만, 원문을 열지 못한 문헌(예: Hoare AIM-224, Wirth 1974, Clarke의 Research Report 383의 연도)은 장마다 "확인하지 못함"으로 남겼다.
- 장은 서로 병렬로 쓰였다. 같은 개념의 정의는 [용어집](00-glossary.md)과 대조해 맞췄지만, 증상 서술처럼 장마다 다른 예제에서 온 차이는 남아 있다(예: 06장과 10장의 `^T` 별칭 use-after-free는 서로 다른 예제라 증상이 abort와 쓰레기 출력으로 다르다).
- 측정값(시작 시간, 전환 비용, 인라인 효과)은 한 기계의 ReleaseSafe 빌드에서 잰 것이다. 비교는 같은 장 안에서만 의미가 있다.
- 로드맵(09장 7절)과 연구 과제(각 장 8절)는 설계 의견이며 구현이나 측정으로 검증되지 않았다.
