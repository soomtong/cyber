---
aliases: [발견 이슈 종합표, findings, findings register, 결함 등록부]
tags:
  - study
  - cyber
  - bugs
  - soundness
  - language-design
  - maintenance
---

# 10. 발견 등록부: 0.4.2 → 0.5.13의 결함 F 248건 · O 23개 · S 12개 · N 147개와 그 계통, 그리고 0.5.13에 열린 것

## 1. 한줄 요약

`F-01` ~ `F-273`(번호 248개), O-1 ~ O-23, S-1 ~ S-12, N-1 ~ N-147의 모든 항목을 0.5.13(adade453) 기준으로 다시 판정했다.
재현을 만들 수 있는 것은 0.5.13 바이너리로 돌렸다. 바이너리로 돌린 것, 회귀 시험의 존재와 통과로 본 것, 코드만 읽은 것은
행마다 구분해 적었다(3절). N-148부터는 이 재판정 뒤에 등록한 것이다. 6절에만 있고, 1절과 4절의 수와 9절의 표에는 들지
않는다.

- F 번호: 0.5.10 판에서 닫힌 242건 가운데 241건이 0.5.13에서도 닫혀 있다. 나머지 하나인 F-271(Debug 빌드의 cte 호출
  비용)은 0.5.11부터 Debug 빌드에서만 되돌아가서 N-146으로 다시 등록했다. 결함이 아닌 F-60은 그대로다.
- O 항목 23개: 14개가 닫혔다(O-1 ~ O-4 · O-13 ~ O-22, 모두 0.5.11에 든 커밋). 9개가 열려 있다(O-5 ~ O-12 · O-23). O-23은
  호출식 인자만 닫혔다.
- S 항목 12개: 1개가 닫혔고(S-8), 3개는 부분만 닫혔고(S-5 · S-10 · S-12), 8개가 열려 있다.
- N 항목: N-1 ~ N-139 가운데 116개가 닫혔고, 7개는 부분만 닫혔고, 13개가 열려 있다. 나머지 3개(N-124 · N-133 · N-134)는
  0.5.13에서 열려 있었고 그 뒤(f3dd45bc까지)에 고쳤다. 이번 재판정이 N-140 ~ N-147의 8개를 새로 등록했다(6절).

0.5.10 판이 "호스트의 안전에 닿는 넷"으로 꼽은 것은 `meta.load`(O-14), `^T` 별칭 use-after-free(O-3), `#[bind]` 함수
값의 error set(O-15), spawn 스레드와 전역 변수(O-1 · O-2)다. 모두 0.5.11에서 닫혔고, 이번에 실행으로 확인했다.

0.5.13에서 `unsafe` · FFI 없이 스크립트만으로 호스트 프로세스를 끝내거나 해제된 메모리에 닿는 것은 다음이다(5절 머리의
무게 순서).

- choice `switch`에서 본문 없는 `case`가 payload 타입이 다른 캡처 `case`로 이어지면 타입 검사 없이 payload를
  읽는다(N-140, 0.5.13 뒤 고침).
- `persist_main` 세션과 다시 쓰는 VM에서 힙 값 전역 변수가 둘째 eval에 segfault한다(N-134는 0.5.13 뒤 고침, N-135는
  f3dd45bc에서 안전한 panic).
- 별칭 exclusivity의 남은 구멍이 셋이다. trait 객체의 span을 `for`로 도는 중에 그 객체를 바꾸는 것(N-43, 0.5.14 뒤
  고침), 호출이 돌려준 slice에 쓰는 것(N-56), `m[k]` 자리가 부르는 키의 `hash`가 그 맵을 바꾸는 것(N-142, 0.5.13 뒤
  고침)이다.
- 취소된 fiber의 `@deinit`이 panic하면 ReleaseSafe에서 'unexpected 4'가 되고, 같은 VM의 다음 panic이 호스트를
  abort시킨다(N-143, 0.5.13 뒤 고침).
- 프로그램 끝의 순환 panic이 살아 있는 spawn 스레드와 겹치면 abort한다(N-124, 0.5.13 뒤 고침). 사용자 `@send`가 만든
  자원은 보내는 스레드의 정리로 잡힌다(N-126, `File`은 0.5.13 뒤 고침).

닫힌 결함의 약 4분의 1(55건)은 규칙이 없거나 틀린 설계 결함이다. 그 가장 큰 덩어리(22건)는 "sema의 단일 전진 통과로 하는
borrow checking"에서 나왔다. 0.5.10 판의 이 관찰은 그대로다. 0.5.12가 들여온 MIR은 코드 생성 층이고 borrow · move 검사는
여전히 sema에 있다(11장 5.8). 그래서 이 계통은 0.5.11 ~ 0.5.13의 N 항목에서도 가장 큰 덩어리다(7절).

## 2. 이 장이 다루는 설계 문제

형식 의미론도 기계 검증된 타입 건전성 증명도 없는 언어 구현에서, 발견 등록부는 증명의 대용품이다. 증명은 "이 규칙 집합
아래에서 well-typed 프로그램은 정의되지 않은 상태에 들어가지 않는다"를 한 번에 보인다. 등록부는 그 명제의 반례를 하나씩
모아 규칙 집합이 어디서 모자랐는지를 귀납적으로 드러낸다. 그래서 등록부가 설계에 되먹임이 되려면 결함을 증상(crash,
오답)만으로 나누어서는 모자란다. "어느 규칙이 없었는가"와 "어느 표현 선택이 그 규칙을 필요하게 했는가"의 축으로도 나눠야
한다.

계보. 컴파일러 결함의 고전적 분류는 Yang · Chen · Eide · Regehr의 Csmith 논문("Finding and Understanding Bugs in C
Compilers", PLDI 2011)이 쓴 crash와 wrong-code의 구분이다. wrong-code는 컴파일러가 진단 없이 원본과 의미가 다른 코드를
내는 경우다. miscompilation이라고도 하고, 진단이 없다는 점을 강조해 silent miscompilation이라고도 부른다.
accepts-invalid와 rejects-valid는 컴파일러 버그 추적기에서 굳은 어휘다. LLVM 이슈 라벨의 `rejects-valid` ·
`crash-on-valid` · `miscompilation`은 확인했다. GCC Bugzilla의 keyword 목록도 같은 이름을 쓰는 것으로 알지만, 페이지가
자동 접근을 막아 원문을 확인하지 못했다.

건전성(soundness) 쪽의 기준은 Milner(1978)의 "well-typed programs cannot go wrong"과, 그것을 progress · preservation으로
정식화한 Wright · Felleisen(1994)이다. 증명이 없는 구현에서 반례를 공개 목록으로 관리하는 관행은 Rust 저장소의
`I-unsound` 이슈 라벨("A soundness hole (worst kind of bug)")이 선례다. 그 라벨은 safe 코드가 undefined behavior에 닿는
모든 경로를 가리킨다. 타입 규칙의 빈칸과 컴파일러 · 표준 라이브러리의 구현 버그를 가리지 않는다(codegen 쪽에는
`I-miscompile`이 따로 붙는다).

이 등록부는 그 넓은 뜻을 원인으로 둘로 쪼갠다. 규칙이 없어서 뚫린 것만 "건전성 구멍"이라 부른다. 규칙은 있는데 구현이
어겨서 뚫린 것은 증상 이름(use-after-free, double free)으로 부른다(3절).

Csmith의 두 범주는 "호스트 abort"와 "조용한 오답"으로 이어받되 둘 다 넓혔다. 호스트 abort는 컴파일러만이 아니라 VM의
crash도 담는다. 또 crash보다 한 단계 더 무겁게 본다. 임베딩 런타임이라는 용도에서는 컴파일러 panic이 곧 호스트 프로세스
종료이기 때문이다. 조용한 오답은 좁은 뜻의 wrong-code에 표준 라이브러리의 틀린 결과를 더했다.

다른 언어와의 차이는 결함이 "어디서 잡히는가"에 있다. Rust는 borrow checking을 MIR(desugar된 제어 흐름 그래프) 위에서
한다. 그래서 새 표면 문법이 생겨도 MIR로 내려가는 순간 같은 규칙이 적용된다(lowering이 맞는 한). Cyber는 sema가 AST를
IR로 바꾸며 앞에서부터 한 번 지나가는 동안 borrow · move 상태를 기록한다. 그래서 borrow를 만들어 내는 표면 문법마다 주인
전파 규칙을 따로 써야 한다. 이 차이가 7절의 첫째 계통이다.

## 3. 읽는 법

- 기준: 저장소 adade453("Release 0.5.13", 2026-12-22, 태그 `0.5.13`). 소스 위치와 결정 문서의 행 번호는 그 커밋
  기준이다. 그 뒤 커밋은 기록 커밋 d368c76c, 수정 커밋 79662d1f(N-133 · N-134)와 f3dd45bc(N-124), 그리고 master의
  84825676(N-140)이다. adade453 뒤에 고친 것은 0.5.13에서는 열림이고 "(0.5.13 뒤 고침)"으로 적는다. 0.5.10 판(c2e4dbd0
  기준)의 원문은 git 기록에 있다(`git show f3dd45bc:docs/study/10-findings-register.md`).
- 실행: adade453을 `git archive`로 따로 풀어 빌드한 바이너리(`--version`은 `Cyber 0.5.13-DEV build-0-local`). macOS
  aarch64, Zig 0.17.1.
  - `rs13`: ReleaseSafe CLI. 주 바이너리다.
  - `dbg13`: Debug CLI. 누수('leaked N blocks') · 'Retaining untracked heap object' 같은 Debug 전용 검사를 본다.
  - `rs10`: c2e4dbd0(0.5.10) ReleaseSafe. "0.5.10에서는 이랬다"를 확인할 때만 쓴다.
  - `rshead` · `dbghead`: f3dd45bc. "0.5.13 뒤 고침"을 확인한다. N-140 · N-141은 84825676의 Debug 빌드로 봤다.
  - C 호스트가 필요한 항목(O-14 · O-15 · S-7 · N-135 등)은 adade453의 `zig build lib` 산출물(`libcyber.a`)에 호스트
    프로그램을 링크했다.
  - Linux aarch64(musl 정적, alpine 컨테이너)는 플랫폼 차이를 말하는 곳(S-2 · S-3, 9절 표본 재실행)만 다시 돌렸다.
    x86_64는 6절 끝의 0.5.13 · 0.5.14 비교와 N-150부터의 항목만 돌렸다. 다시 돌리지 않은 Linux · x86_64 서술은 지우거나
    0.5.10 판의 기록임을 밝혔다.
  - adade453의 시험 전체: behavior 1,739/1,739(네 shard, 종료 0), lib-test 214/214, cli-test 20/20, lsp-test 69/69.
- 재현 파일. 열린 N 항목의 재현은 저장소의 `docs/study/repro/`에 있다(검증 칸의 `repro/…`). 그 밖의 재현은 O · S 항목이
  `ex/10o/…`, N 항목이 `ex/10n/…`, 닫힌 F 항목이 `ex/10f/fNNN_*.cy`다. 이 파일들은 세션 scratchpad에 두었으므로, 닫힌
  항목은 행의 서술과 회귀 시험이 원본이다. 출력의 예제 경로 접두는 `$EX/`로 줄였다.
- 검증 표기.
  - 실행 확인: 0.5.13 바이너리(rs13, 필요하면 dbg13)로 돌려 출력을 확인했다. `src/test`의 시험 파일을 CLI로 직접 돌린
    것도 여기 넣고 경로를 적었다.
  - 회귀 시험 확인: 그 항목의 회귀 시험이 adade453의 `src/test/`(또는 `src/lib_test/`)에 있고 `src/behavior_test.zig`에
    등록돼 있으며, adade453의 시험 전체가 통과한다. 이 기계에서 그 경로를 돌릴 수 없는 것(wasm32, AVX2, 호스트 메서드)에
    썼다.
  - 코드 판독: 실행하지 않고 adade453의 소스를 읽어 확인했다.
  - 기록 인용: 릴리스 노트 · 결정 문서 · 옛 판의 서술을 옮겼고 0.5.13에서 다시 확인하지 못했다.
- 닫힌 F 항목의 커밋은 등록부 행에 적힌 수정 커밋이 있으면 그것을, 없으면 그 행을 처음 "수정"으로 적은 커밋을 썼다.
  릴리스는 `git describe --contains`로 찾은, 그 커밋을 처음 포함한 태그다. 이번 재판정에서 건전성 구멍 · 메모리 손상 ·
  double free · 조용한 오답의 81행은 릴리스 칸을 모두 다시 대조했고 틀린 것이 없었다. 호스트 abort 표에서는 커밋 하나를
  바로잡았다(F-138: `6a155275` → `118f0c62`, 릴리스는 그대로 0.4.11). 나머지 표의 커밋 칸은 전수 대조하지 않았다.

### 결함 분류(jargon)

| 분류 | 뜻 |
| --- | --- |
| 건전성 구멍(soundness hole) | 타입 · borrow 규칙에 빈칸이 있어, 규칙을 모두 통과한 프로그램이 raw pointer 없이 정의되지 않은 동작에 닿는다. `I-unsound`의 부분집합이다. 그 라벨은 구현 버그로 뚫린 경우도 담지만 여기서는 규칙 쪽만 가리킨다 |
| use-after-free · dangling 등 메모리 손상 | 규칙은 맞는데 구현이 어겨서, 해제된 힙이나 옮겨진 스택을 읽거나 쓴다(temporal safety). 표에는 범위 밖 접근(spatial, F-93)과 type confusion(F-128)도 넣었다. 넓은 뜻에서는 이것도 unsoundness다 |
| double free | 같은 값의 소멸자나 해제가 두 번 돈다(소멸자만 두 번 도는 double drop 포함) |
| data race | 두 스레드가 동기화 없이 같은 메모리에 접근하고 그중 하나 이상이 쓰기다. 닫힌 F 항목에는 없고 O-2가 이것이었다(0.5.11에서 닫힘) |
| 조용한 오답 | 컴파일과 실행이 성공하고 값만 틀린다. 좁은 뜻의 wrong-code(silent miscompilation: 컴파일러 · VM이 의미와 다른 코드를 냄)에 두 가지를 더한 범주다. 표준 라이브러리의 틀린 결과와, 정의된 의미 자체가 함정이던 경우다(9절 표 머리에 내역) |
| 호스트 abort | 컴파일러 · VM이 panic이나 segfault로 호스트 프로세스를 끝낸다. Csmith의 crash를 런타임까지 넓힌 것이다. 메모리 손상의 결과로 abort하는 것은 원인 쪽 분류에 넣었다 |
| 잘못된 프로그램 수용(accepts-invalid) | 오류여야 할 프로그램이 통과하지만 메모리 안전은 깨지지 않는다 |
| 맞는 프로그램 거부(rejects-valid) | 매뉴얼상 맞는 프로그램이 컴파일 오류 |
| 보안(권한 우회) | 호스트가 건 권한 설정(`deny_*`, 모듈 허용 표) 밖의 효과를 스크립트가 낸다. 메모리 안전과는 다른 축이다. O-14가 이것이었다(0.5.11에서 닫힘) |
| 동시성 · 평가 순서 · 누수 · 자원 제한 · 성능 · 플랫폼 · 진단 · API · 문서 불일치 | 이름 그대로 |

축은 둘이다. "설계"는 규칙이 없거나 틀렸던 결함이다. 고치려면 언어 · 표준 라이브러리의 계약을 바꿔야 한다. "구현"은
규칙은 맞고 코드가 그 규칙을 지키지 못한 결함이다. "건전성 구멍"은 정의상 모두 설계 축이다. borrow checking 구멍은
[06장](06-memory-ownership.md)과 `docs/decisions/project_borrow_model.md`의 뿌리 R1 · R3 ~ R6(다섯 개. 결정 문서에 R2는
없다)과 대응시킨다.

## 4. 한눈에 보기

### 4.1 판정 결과

0.5.13(adade453)에서의 상태와, 그 판정을 무엇으로 했는지를 적는다.

| 묶음 | 닫힘 | 부분 | 열림 | 0.5.13 뒤 고침 | 계 | 비고 |
| --- | --- | --- | --- | --- | --- | --- |
| F(0.5.10 판에서 닫힌 242건) | 241 | - | 1 | - | 242 | 다시 열린 것은 F-271(Debug 빌드만, N-146). 2건은 정책 · 문서로 닫음(F-42, F-43) |
| F-60 | - | - | - | - | 1 | 결함 아님(`ptr_table` 용도 오해 정정) |
| O-1 ~ O-23 | 14 | 1 | 8 | - | 23 | 부분은 O-23. F 번호로 열려 있던 다섯(F-54 · F-66 · F-78 · F-225 · F-273) 가운데 F-66(O-13)과 F-273(O-1)이 닫혔다 |
| S-1 ~ S-12 | 1 | 3 | 8 | - | 12 | 5절 끝의 표 |
| N-1 ~ N-139 | 116 | 7 | 13 | 3 | 139 | 6절 |
| N-140 ~ N-147(이번에 등록) | - | - | 2 | 5 | 8 | N-140 · N-142 · N-143 · N-147은 0.5.13 뒤, N-144는 0.5.14 뒤 고침. N-141은 0.5.13에 없는 기능의 한계라 열림에 세지 않았다(84825676 뒤의 것) |

검증 방법별 수(항목마다 가장 강한 방법 하나로 셌다).

| 묶음 | 실행 확인 | 회귀 시험 확인 | 코드 판독 | 기록 인용 |
| --- | --- | --- | --- | --- |
| 닫힌 F 242 + F-60 | 216 | 15 | 11 | 0(F-60은 해당 없음) |
| O 23 | 21 | 0 | 2(O-10 · O-13) | 0 |
| S 12 | 8 | 0 | 4(S-4 · S-6 · S-8 · S-9) | 0 |
| N-1 ~ N-139 | 132 | 1(N-121) | 6(N-4 · N-60 · N-99 · N-112 · N-118 · N-139) | 0 |
| N-140 ~ N-147 | 8 | 0 | 0 | 0 |

실행 확인 가운데 일부는 항목의 한 꼴만 돌렸다. 돌리지 못한 변형은 행에 적었다(예: O-5의 F-225 다른 절반, N-49의 `f15`,
F-129의 문구 10개 중 3개). "기록 인용 0"은 판정 전체를 인용에만 기댄 항목이 없다는 뜻이고, 행 안의 곁가지 서술에는
인용이 남아 있다. O-10은 코드 판독과 결정 문서 인용이다.

### 4.2 닫힌 결함의 분류 · 축

0.5.10 판에서 닫힌 F 242건의 분류다(F-271도 "성능"에 그대로 셌다).

| 분류 | 건수 | 설계 | 구현 |
| --- | --- | --- | --- |
| 호스트 abort | 51 | 2 | 49 |
| 맞는 프로그램 거부 | 38 | 5 | 33 |
| 조용한 오답 | 37 | 7 | 30 |
| 건전성 구멍 | 23 | 23 | 0 |
| 진단 | 16 | 2 | 14 |
| use-after-free · dangling 등 메모리 손상 | 12 | 0 | 12 |
| 누수 | 12 | 2 | 10 |
| API · 문서 불일치 | 11 | 6 | 5 |
| double free | 9 | 2 | 7 |
| 플랫폼 · ABI | 7 | 0 | 7 |
| 잘못된 프로그램 수용 | 5 | 1 | 4 |
| 자원 제한 부재 | 4 | 2 | 2 |
| 평가 순서 | 4 | 0 | 4 |
| 성능 | 3 | 0 | 3 |
| 의미 정의 | 3 | 2 | 1 |
| 동시성 | 2 | 0 | 2 |
| 테스트 체계 · 죽은 코드 · 상태 손상 · 무한 루프 | 5 | 1 | 4 |
| 합계 | 242 | 55 | 187 |

메모리 안전에 직접 닿는 것(건전성 구멍 + 메모리 손상 + double free)은 44건이고, 호스트를 끝내는 것까지 더하면 95건이다.
이 95건은 이번에 모두 0.5.13에서 닫혀 있음을 확인했다(실행 확인 92, 회귀 시험 확인 3: F-138 · F-187 · F-264).

건전성 구멍 23건이 모두 설계 축인 것은 관찰이 아니라 3절의 정의에서 나온다(규칙이 없어서 뚫린 것만 그렇게 불렀다).
정의와 무관한 관찰은 비율과 닫는 방식이다. 메모리 안전을 깬 44건 가운데 25건(건전성 구멍 23 + double free의 설계 2)은
규칙의 빈칸이었다. 이들은 구현을 다듬어서가 아니라, 매번 거절 규칙 하나를 더하는 결정(대개 깨지는 변경)으로 닫혔다.
나머지 19건은 규칙은 있었는데 코드 생성기(당시 `bc_gen`) · VM · core.cy가 그것을 어긴 경우다.

N 항목은 F와 같은 축으로 분류하지 않았다. 6절 표의 "분류" 칸이 행마다 증상을 적고, 7절이 계통으로 묶는다.

### 4.3 릴리스별로 닫힌 수

| 릴리스 | 날짜 | 닫은 수 | 주된 발견 경로 |
| --- | --- | --- | --- |
| 0.4.3 | 11-06 | 7 | 학습 가이드(00 ~ 08장) 재현 |
| 0.4.4 | 11-09 | 33 | 같음. 이 등록부를 로드맵으로 씀 |
| 0.4.5 | 11-11 | 21 | 같음 + 할당 실패 퍼즈 · 탐침 |
| 0.4.6 · 0.4.7 | 11-11 | 2 | `cyber fmt`, 내장 소스 |
| 0.4.8 | 11-12 | 5 | `cyber fmt` 예제 · 호스트 future 작업 |
| 0.4.9 | 11-12 | 12 | fiber · `Scope` 구현과 그 리뷰 |
| 0.4.10 | 11-13 | 7 | 언어 서버(`cyber-lsp`) 구현 |
| 0.4.11 | 11-14 | 22 | tars-agent M0 스파이크(모델이 쓴 스크립트) |
| 0.4.12 | 11-16 | 15 | `json` · `toon` · `time` 모듈 구현 |
| 0.4.13 ~ 0.4.15 | 11-16 ~ 11-18 | 6 | wasm32 · 스택 패치 리뷰 |
| 0.4.16 | 11-21 | 8 | borrow 모델 "남은 구멍 조사"(탐침 132개) |
| 0.4.17 | 11-22 | 0 | |
| 0.4.18 | 11-22 | 24 | `/code-review high` 두 번(0.4.0..0.4.17) |
| 0.4.19 · 0.4.20 | 11-24 | 15 | C 백엔드 정리, 세션 · FFI 작업 |
| 0.4.21 ~ 0.4.23 | 11-25 ~ 11-27 | 11 | `/code-review high` 0.4.20..HEAD, stdin |
| 0.5.0 · 0.5.1 | 11-29 | 6 | 정수 overflow 정책, `random` 모듈 |
| 0.5.2 | 11-29 | 0 | 리뷰 결함 15건을 F 번호 없이 고침 |
| 0.5.3 · 0.5.4 | 11-29 · 11-30 | 13 | `Array` 정렬 작업의 에이전트 보고 |
| 0.5.5 | 12-01 | 0 | |
| 0.5.6 ~ 0.5.8 | 12-01 ~ 12-04 | 23 | 0.5.2 리뷰의 미룬 항목, `/code-review xhigh`, Map 자리 리뷰 |
| 0.5.9 | 12-05 | 12 | Files 예제, 매뉴얼 메타프로그래밍 예제 검증 |
| 0.5.10 | 12-06 | 0 | 번호 없는 고침 2건(10절) |
| 0.5.11 | 12-14 | O 14 + N 55 | 0.5.10 판 학습 가이드 재작성(O · S), 구현마다의 서브에이전트 리뷰(N-3 ~), `binary` · `net` · `http` 모듈, borrow 마감 세션 |
| 0.5.12 | 12-19 | N 21 | MIR 조각마다의 리뷰(N-65 ~ N-98) |
| 0.5.13 | 12-22 | N 40 | MIR M4 감사와 트리 경로 삭제, `s.spawn`, 등록부 재판정(N-101 ~ N-132) |
| 0.5.13 뒤 | 12-22 | N 4 | N-124 · N-133 · N-134(f3dd45bc까지), N-140(84825676) |

0.5.10까지의 수는 F 번호만 센다. 릴리스 노트의 "고침" 절에는 번호 없이 고친 결함이 더 있다(0.5.2의 15건, 0.5.10의 2건
등). 0.5.11부터는 F 번호를 붙이지 않으므로 O · N으로 셌다. O 14개는 수정 커밋을 `git tag --contains`로 확인했다. N의
릴리스는 행에 적힌 고친 날짜를 태그 시각(0.5.11 12-14 09:02, 0.5.12 12-19 16:01, 0.5.13 12-22 16:26)에 맞춘 근사다.
13일까지는 0.5.11, 19일까지는 0.5.12로 보았다. 부분으로 남은 7개와 S 항목은 세지 않았다.

## 5. 열린 항목

0.5.13(adade453)에서 재현되는 것만 적는다. O 항목 23개 가운데 14개는 닫혀 9절 끝("닫힌 O 항목")으로 옮겼다. 남은 O
항목은 아래 표와 그 뒤의 절에 있다. 작은 코드 결함 S-1 ~ S-12는 이 절 끝의 표에, 열린 N 항목은 6절 머리의 현황과 표에
있다.

| ID | 출처 | 분류 | 연구 과제 | 0.5.13 | 검증 |
| --- | --- | --- | --- | --- | --- |
| O-5 | F-225 | 표현력(제네릭 추론) | trait 제약 아래의 infer 매개변수 | 열림 | 실행 확인(일부 변형만) |
| O-6 | F-78 잔여 | 진단 | 오류 복구 · 위치 표현 | 열림(캐럿 위치만 0.5.11에서 고침) | 실행 확인 |
| O-7 | F-31 잔여 | 진단(디버그 도구) | 인라인 · main 프레임의 메타데이터 | 열림 | 실행 확인 |
| O-8 | F-127 잔여 | 표현력(클로저 캡처) | borrow 캡처의 암시적 도입 | 열림(설계) | 실행 확인 |
| O-9 | F-95 잔여 | 조용한 값 변환(문서화됨) | 목표 없는 리터럴의 타입 | 열림(문서화) | 실행 확인 |
| O-10 | F-42 잔여 | 자원 제한 | 호스트 함수 안의 중단 | 열림 | 코드 판독 · 기록 인용 |
| O-11 | F-54 | 성능 | 바이트코드 직렬화 | 열림 | 실행 확인(시작 시간) · 코드 판독 |
| O-12 | F-96 잔여 | 진단 | `main` 오류의 trace 위치 | 열림 | 실행 확인 |
| O-23 | F-21 잔여, [03장](03-sema-and-ir.md) 6.2 | 조용한 오답(문서화됨) | overload 모호성 검사의 범위 | 부분(호출식 인자는 0.5.11에서 닫힘, 연산 · `if` 식 인자는 남음) | 실행 확인 |

닫힌 O 항목(9절 끝): O-1 · O-2(spawn 스레드와 전역 변수, `544fcbab`), O-3(지역 변수에 담은 borrow의 런타임 표시,
`ed97994f`), O-4(조건식 안 `scope` 호출의 오탐, `176ca913`), O-13(역사 문서의 주석, `dfbb595d`), O-14 ~ O-22. 모두
0.5.11에 처음 들었다.

무게 순서. 0.5.13에서 가장 무거운 것은 O · S가 아니라 N 항목에 있다. 스크립트만으로 호스트를 끝내거나 해제된 메모리에
닿는 것이 먼저다.

1. 타입 혼동: choice `switch`의 본문 없는 `case`가 payload 타입이 다른 캡처 `case`로 이어진다(N-140). rs13은 segfault 뒤
   종료 134이고, 반대 방향은 조용한 0이다. 0.5.10에도 있었고 84825676에서 고쳤다.
2. 세션 · 다시 쓰는 VM: 세션 호스트(tars-agent)에 직접 닿는다.
   - N-134: `persist_main` 세션의 힙 값 전역 변수가 둘째 입력에서 segfault한다(0.5.13 뒤 고침).
   - N-135: 세션이 아닌 VM의 둘째 eval이 모듈 전역 변수에서 SIGSEGV로 끝난다. f3dd45bc에서는 안전한 panic이지만(그
     커밋의 lib 시험 기대값으로 읽음), 그 전역 변수를 쓸 수 없다는 한계는 남는다.
3. 별칭 exclusivity의 남은 구멍: 셋 다 use-after-free이고 rs13에서 segfault한다. 결정 문서와 매뉴얼이 한계로 적은
   것이다.
   - N-43: trait 객체의 span을 `for`로 도는 중에 그 객체를 바꾼다(0.5.14 뒤 고침).
   - N-56: 호출이 돌려준 slice에 쓴다(0.5.16 뒤 고침).
   - N-142: `m[k]` 자리가 부르는 키의 `hash`가 그 맵을 바꾼다(0.5.13 뒤 고침).
4. 정리 경로:
   - N-143: 취소된 fiber의 `@deinit`이 panic하면 ReleaseSafe에서 'unexpected 4'가 되고, 같은 VM의 다음 panic이
     abort한다(0.5.13 뒤 고침).
   - N-124: 프로그램 끝의 순환 panic이 살아 있는 spawn 스레드와 겹친다(0.5.13 뒤 고침).
   - N-126: 사용자 `@send`가 만든 자원이 보내는 스레드의 정리로 잡힌다.
5. 조용히 틀리는 것: 평가 순서 N-80 · N-81 · N-136 · N-137, O-23의 남은 인자 꼴, N-133(0.5.13 뒤 고침). N 항목이 각각
   무슨 일인지는 6절 머리의 현황에 있다.
6. 누수와 한계: cancel 경로의 누수 N-65 · N-69 · N-71 · N-81, 그 밖의 누수 N-83(N-125는 2026-12-29 고침), 컴파일러 한도 N-127 · N-128,
   성능 N-144 · N-146.

호스트 설정으로 닫히는 것은 `deny_spawn`이 막는 N-124 · N-125 · N-126뿐이다. 나머지는 deny 셋을 모두 켜도 열려 있다.

### O-5. `AsSpan[%T]` 추론 (F-225)

0.5.13에서 열림(실행 확인, rs13).

```cyber
-- f225_asspan.cy
fn total(xs AsSpan[%T]) -> T:
    var s T = 0
    for xs.span() |x|:
        s += x
    return s

print(total([]int{1, 2, 3}))
```

```text
CompileError: Expected template `AsSpan`. Found `Slice`.

$EX/f225_asspan.cy:7:13:
print(total([]int{1, 2, 3}))
            ^~~~~~~~~~~~~~
```

infer 매개변수는 구조적 템플릿 일치(`Slice[%T]`에 `Slice[int]`)만 한다. trait 같은 "이 인터페이스를 만족하는
타입"으로부터 `T`를 끌어내지 않는다. Rust라면 `impl AsRef<[T]>`의 associated 위치에서, Haskell이라면 type class의
instance resolution이 푸는 문제다. core는 이 자리를 두 가지 꼴로만 쓴다. 타입 메서드의
`with AsSpan[T]`(`src/builtins/core.cy:1402`)와, 수신자의 `T`가 이미 정해진 메서드 매개변수(`:1789`
`` fn (&Slice[]) `+`(arr AsSpan[T]) ``)다.

F-225의 다른 절반("infer 자리만 다른 오버로드 둘이 'already been declared with the same function signature'")은 0.5.10
판에서도 재현하지 못했고 0.5.13에서도 같다. `fn f(xs &&[]%T)`와 `fn f(xs &&Array[%T])`(`f225_infer_overload.cy`)는
컴파일되고 맞는 오버로드를 부른다(`1`, `2`. 실행 확인). 0.5.10 판이 돌린 나머지 변형(`&` · 값 매개변수 · 메서드 · 다른
모듈)은 이번에 다시 돌리지 않았다(기록 인용). 원래 재현 소스가 남아 있지 않아 어느 꼴이었는지, 언제 닫혔는지 확정하지
못했다.

`random.choice` · `shuffle`은 여전히 `[]T`만 받는다(`src/std/random.cy:88` · `:94`, 코드 판독).

### O-6. 토크나이저 · 진단의 잔여 (F-78)

0.5.13에서 열림(실행 확인, rs13). 셋 가운데 캐럿 위치 하나는 0.5.11에서 고쳤다.

`struct`는 이름으로 쓸 수 있는데 `scope`는 아니다. 문구도 내부 토큰 이름(`scope_k`)을 드러낸다(`src/parser.zig:3651`).

```text
-- f78_struct_name.cy: struct := 1 / print(struct)
1

-- f78_scope_name.cy: scope := 1 / print(scope)
ParseError: Unknown token: scope_k

$EX/f78_scope_name.cy:1:1:
scope := 1
^
```

열 번호는 바이트 기준이다. `s := '한글한글' + 1`에서 오류 위치인 `1`은 15번째 글자인데 위치는 `1:23`이다. 0.5.10은
캐럿도 바이트 수만큼(22칸) 밀려 찍혔다. 0.5.11이 캐럿 앞 공백을 글자 수로 세게 고쳐서(`8ed615be`, 2026-12-11, 0.5.11
노트 "caret 앞의 공백을 바이트가 아니라 글자 수로 센다") 지금은 14칸이다. 열 번호 자체는 그대로다. 한글처럼 두 칸을
차지하는 글자의 표시 폭도 그대로라 터미널에서는 여전히 캐럿이 왼쪽으로 어긋난다.

```text
CompileError: Can not apply `+` to `str` and `int`. To join them, write `'한글한글%{1}'`.

$EX/f78_column.cy:1:23:
s := '한글한글' + 1
              ^
```

CLI는 첫 오류에서 멈춘다(`f78_two_errors.cy`: `x := undefined_a` · `y := undefined_b`에서 첫 줄만 보고). 언어 서버는
0.4.10부터 본문마다 첫 오류를 내는 오류 복구를 쓰고(`cl_vm_set_error_recovery`) 위치를 UTF-16으로 준다. 그래서 이것은
CLI 경로에만 남은 한계다.

### O-7. `meta.dump_frame()`의 main · 인라인 프레임 (F-31 잔여)

0.5.13에서 열림(실행 확인, rs13).

```cyber
-- f31_dump_frame_main.cy
use meta

fn f(a int):
    b := a + 1
    meta.dump_frame()

f(1)
x := 42
meta.dump_frame()
```

```text
frame: info=12297829382473034410, ret_pc=bytecode.Inst@1, ret_fp=value.Value@2
  locals: %4=4296000340352, %5=4295999496192, %6=12297829382473034410, %7=12297829382473034410, 
frame: info=12297829382473034410, ret_pc=bytecode.Inst@2a, ret_fp=value.Value@10400
  locals: %4=4295999496192, %5=4295999496192, %6=12297829382473034410, %7=12297829382473034410, 
```

`info=12297829382473034410`은 0xAAAAAAAAAAAAAAAA, 즉 초기화되지 않은 프레임 정보다. 0.5.13에서는 `%6` · `%7`도 그
값이다. locals의 주소 값은 실행마다 다르다. `f`는 인라인되어 main의 프레임을 찍고, main은 읽을 함수 메타데이터가 없다.
`dump_frame`(`src/builtins/meta.zig:306`)은 `get_pc_func_metadata`의 `stack_size` · `ret_size`로 프레임을 자른다.

인라인되지 않게 재귀를 넣은 `f31_dump_frame_fn.cy`에서는 `info=10`과 `locals: %5=7, %6=0, %7=8, …`로 매개변수와 지역
변수가 맞게 나온다. 그 뒤 쓰이지 않은 슬롯은 0xAAAA…로 찍힌다. 디버그 도구라 영향은 낮지만,
인라인(`docs/decisions/project_bc_inline.md`)이 디버그 정보와 어긋나는 사례다.

### O-8. NoCopy 지역의 클로저 캡처 (F-127 잔여)

0.5.13에서 열림(실행 확인, rs13. 설계상의 한계).

```cyber
-- f127_capture_local.cy
counts := Map[str, int]{}
counts['a'] = 3
counts['b'] = 1
counts['c'] = 2
names := Array[str]{'a', 'b', 'c'}
names.sort(|x, y| counts[x] < counts[y])
print(names)
```

```text
CompileError: A lambda captures a copy of a local, but `counts` of the type `Map[str, int]` can not be copied (`NoCopy`). Declare it with `^T`, or borrow it before the lambda (`b := &counts`) and use `b` in the lambda.
```

캡처는 복사이고, borrow 캡처는 사용자가 `b := &counts`로 명시해야 한다(F-127의 "안 B"). 문구가 알려 주는 대로
`b := &counts` 뒤 `names.sort(|x, y| b[x] < b[y])`로 바꾸면 `{'b', 'c', 'a'}`가 나온다(`f127_capture_borrow.cy`, 실행
확인). 등록부가 "안 A"라 부른 일반 지역 변수 캡처는 없다. "안 A"는 Rust 클로저처럼 사용 방식으로 캡처 모드를 추론하는
안이다. 문구가 우회를 정확히 알려 주므로 진단이 아니라 표현력의 과제다.

### O-9. 목표 없는 `float(0xFFFFFFFFFFFFFFFF)` (F-95 잔여)

0.5.13에서 열림(실행 확인, rs13. 문서화된 동작).

```cyber
-- f95_float_hex.cy
print(float(0xFFFFFFFFFFFFFFFF))
var r r64 = 0xFFFFFFFFFFFFFFFF
print(float(r))
```

```text
-1.0
18446744073709552000.0
```

리터럴은 목표가 없으면 `int`로 정해진 뒤 float으로 바뀐다. `r64`를 거치면 부호 없는 값이다(F-101). 매뉴얼에 적힌
동작이지만, 같은 64비트 패턴이 경로에 따라 다른 값이 되는 조용한 변환이다.

### O-10. 호스트 함수 안에서 막힌 호출의 중단 (F-42 잔여)

0.5.13에서 열림(코드 판독 · 기록 인용. 실행으로 재현하지 않았다).

`cl_vm_interrupt`와 fuel은 VM의 검사점(반복 · 호출)에서만 본다. 호스트 함수 안(긴 I/O 등)에서 막히면 끊지 못하고, 호스트
함수가 직접 확인해야 한다(`docs/decisions/project_vm_interrupt.md` "미정" 절, 81행). 그 확인은
`cl_thread_interrupted(t)`로 공개돼 있다. `os.exec` · `os.cmd`는 0.4.21(F-209 · F-210, `33842c2f`)에서 중단을 보게
고쳤다. 0.5.10은 timer만 기다리는 eval이 VM 안에서 자며 100 ms마다 `cl_vm_interrupt`를 본다(0.5.10 노트). 일반 호스트
함수는 여전히 협조적 중단이다.

CLI에는 fuel · interrupt 옵션이 없어(`cyber --help`에 없음, 실행 확인) 스크립트만으로는 재현할 수 없다. 이웃 항목으로,
스레드를 멈추는 동안 들어온 호스트 중단 요청이 유실되는 N-139(6절)가 있다.

### O-11. 바이트코드 직렬화 없음 (F-54)

0.5.13에서 열림(코드 판독, 시작 시간은 실행 확인).

호스트 함수 호출은 함수 주소를 명령의 48비트 즉시값으로 넣는다. 그래서 컴파일 결과를 파일로 캐시할 수 없고 VM마다 core를
다시 컴파일한다. 0.5.13에서 코드 생성이 MIR 경로로 바뀌며 이 코드의 자리가 옮겨졌다. 직접 호출은
`src/bc_emit.zig:1369-1370`(`call_host` 뒤
`c.buf.setOpArgU48(start + 2, @intCast(@intFromPtr(func.data.hostFunc.ptr)))`), 함수 값은 `:667-668`(`fn_host`)이다.

다만 재배치 기반은 일부 있다(코드 판독). extern 함수 포인터 호출(`src/mir_bc.zig:2252-2253`)과 전역 변수
주소(`src/bc_emit.zig:443`)는 `rt_relocations`(`src/chunk.zig:430`)에 적어 실행 전에 채운다. 직렬화를 하려면 호스트 함수
호출도 extern처럼 재배치 목록에 적고 로드 때 채워야 한다(ELF 동적 링크의 재배치와 같은 간접화).

직렬화 대신 0.5.10은 core와 표준 모듈의 함수 본문을 쓰일 때만 컴파일하고(`cl_mod_lazy_bodies`), 0.5.11은 표준 모듈의
extern 함수를 처음 부를 때 묶는다(0.5.11 노트). 지금 바이너리로 잰 시작 시간은 아래와 같다(macOS aarch64,
`hyperfine -N -w 5 -r 30`). 다른 작업이 같은 기계를 쓰는 중이라 대략값이다.

| 측정 | 0.5.13(평균 ± 표준편차, 최솟값) | 0.5.10(같은 조건) |
| --- | --- | --- |
| `print(1)` | 12.9 ms ± 2.5, 9.6 ms | 11.4 ms ± 2.6, 8.4 ms |
| `use os` + `print(1)` | 15.7 ms ± 2.7, 12.0 ms | 13.7 ms ± 2.0, 11.3 ms |

0.5.10 판이 한가한 기계에서 잰 값(0.5.10: 7.3 ms · 9.7 ms)보다 둘 다 크게 나왔다. 그래서 절대값이 아니라 두 버전의
비교로만 읽는다. 0.5.13이 1 ~ 2 ms 느리게 보이지만 표준편차 안이다. Linux 값은 이번에 재지 않았다.

### O-12. `main`이 돌려준 오류의 trace 위치 (F-96 잔여)

0.5.13에서 열림(실행 확인, rs13).

```cyber
-- f96_main_result.cy
fn main() -> !int:
    return error.Boom
```

```text
panic: Unwrapped error `error.Boom`.

core:438:5 panic_unwrap_error:
    panic('Unwrapped error `%{err}`.')
    ^
$EX/f96_main_result.cy:1:1 main:
fn main() -> !int:
^
```

종료 코드는 1이다. F-96이 고친 것은 오류를 버리지 않고 panic하는 것이었다. trace는 오류를 만든 `return` 줄이 아니라
`main`의 선언 줄을 가리킨다. `fn main() -> error`도 같다(`f96_main_error.cy`, 같은 문구와 `1:1`). 오류 값이 생성 위치를
들고 다니지 않는 설계(Zig의 error return trace와 대비)의 결과다. 0.5.13의 HANDOFF 결정 대기 목록에 "`main` 오류 trace
위치"로 올라 있다.

### O-23. 인자가 식이면 overload가 선언 순서를 따른다 (F-21 잔여, 03장 6.2. 부분 닫힘)

0.5.13 판정: 부분. 0.5.10에서 재현한 꼴(인자가 호출식 `h(get())`)은 0.5.11에서 닫혔다(`2aa23e90`, 2026-12-11,
`docs/decisions/project_overload_exact_match.md`). 인자가 그 밖의 식(`n + 1`, `-n`, `if (c) 1 else 2`, lambda, 블록)이면
지금도 모호성 검사를 건너뛰고 선언 순서가 결과를 정한다. 실행으로 확인했다(rs13, macOS aarch64. rshead도 같다).

```cyber
-- overload_hole.cy (03장). overload_hole2.cy는 두 h의 선언 순서만 바꿨다
fn get() -> int:
    return 3

fn h(x ?int) -> str:
    return 'option'
fn h(x !int) -> str:
    return 'result'

print(h(get()))
```

0.5.10은 `overload_hole.cy`가 `option`을, `overload_hole2.cy`가 `result`를 찍었다(종료 0. rs10으로 다시 확인). 0.5.13은
둘 다 컴파일 오류다.

```text
CompileError: The call is ambiguous: both `fn h(?int) -> str` and `fn h(!int) -> str` match, and neither is more specific. Write `h(?int(get()))` or `h(as[!int] get())`.

$EX/overload_hole.cy:9:7:
print(h(get()))
      ^~~~~~~~
```

고친 방식(코드 판독). 호출식 인자는 대상 타입 없이 한 번 분석해, 그 결과 타입으로 후보마다 변환만 맞춰 본다. C++처럼
인자 타입으로 판정하는 것이다(`src/sema_func.zig:1477` `checkAmbiguousCallArgs`). 다만 부모 호출이 후보마다 인자를 다시
분석할 때 안쪽 호출의 검사가 매번 다시 돌면 비용이 중첩 깊이에 지수로 는다. 그래서 한 오버로드 매칭 동안 같은 함수 본문
· 같은 ct 블록의 같은 호출은 한 번만 검사한다(`Chunk.ambiguity_checked`, `src/chunk.zig:302`). 회귀 시험은 behavior
`functions/call_overload_call_arg.cy` · `call_overload_call_arg_error.cy` · `call_overload_call_arg_ct_error.cy` ·
`call_overload_nested_deep.cy`다(모두 `src/behavior_test.zig`에 등록, adade453의 behavior 시험 1739개 통과).

남은 것(실행 확인). 검사는 인자가 이름 · 리터럴 · 멤버 접근(`isProbeSafeArg`, `src/sema_func.zig:1411`)이거나 호출식일
때만 돈다. 그 밖의 식이 하나라도 있으면 `checkAmbiguousCall`(`:1426`)이 검사하지 않고 바로 돌아간다.

```cyber
-- overload_resid3.cy. overload_resid4.cy는 두 h의 선언 순서만 바꿨다
fn h(x ?int) -> str:
    return 'option'
fn h(x !int) -> str:
    return 'result'

n := 2
print(h(n + 1))
print(h(-n))
```

`overload_resid3.cy`는 `option` 두 줄을, `overload_resid4.cy`는 `result` 두 줄을 찍는다(종료 0). 같은 파일에
`print(h(n))`을 더하면 그 줄은 'The call is ambiguous ...' 오류다. `h(if (c) 1 else 2)`도 선언 순서를
따른다(`overload_resid.cy` · `overload_resid2.cy`). 즉 `h(n)`은 오류인데 `h(n + 1)`은 통과하고 선언 순서가 의미가 된다.

결정 문서 81행이 "람다 · 블록과 그 밖의 식(`a + b`, `x!`)은 전처럼 건너뛴다"로 적은 문서화된 구멍이다. 하지만
매뉴얼(`docs/docs.md` "The declaration order does not decide what a call means.")은 이 예외를 말하지 않는다. 분류:
문서화된 조용한 오답(범위가 줄었다).

뿌리는 그대로다. 기대 타입이 인자 분석에 들어가는 bidirectional 검사라 후보마다 인자를 다시 분석해야 하고, 그 재분석이
부작용(인스턴스화, 문장 끌어올림)을 낳는다(7절 O). 이항 · 단항 산술식처럼 피연산자가 이름 · 리터럴뿐인 식은 호출식과
같은 방식(대상 없이 한 번 분석)으로 덮을 수 있어 보인다. 하지만 리터럴이 섞이면 대상에 따라 타입이 달라진다(결정 문서
81행).

### 작은 코드 결함 (S-1 ~ S-12)

다른 장이 찾은 것 가운데 위 항목보다 가벼운 코드 결함이다. 0.5.13 판정은 12개 가운데 열림 8(S-1 · S-2 · S-3 · S-4 · S-6
· S-7 · S-9 · S-11), 부분 3(S-5 · S-10 · S-12), 닫힘 1(S-8)이다. 검증 칸의 "실행"은 rs13(macOS aarch64)으로 이 장에서
다시 돌린 것이고, "코드 판독"은 `adade453` 소스를 읽은 것이다. 예제는 `ex/10o/`에 있다.

| 가칭 | 내용 | 분류 | 발견 장 | 0.5.13 판정 | 검증 |
| --- | --- | --- | --- | --- | --- |
| S-1 | `-DCGOTO=0`(switch dispatch) 경로가 컴파일되지 않는다. `NEXT()`의 `goto beginSwitch` 뒤에 `;`가 빠져서(`src/vm.c:658`) `src/vm.c:679:9: error: expected ';' after goto statement`가 난다(`:690`도 같음). computed goto가 없는 컴파일러로는 빌드할 수 없다. 빌드는 늘 `-DCGOTO=1`을 준다(`build.zig:695`) | 플랫폼(잠재) | [05장](05-vm-runtime.md) D-4 | 열림 | 실행 확인(`zig cc -fsyntax-only -DCGOTO=0 -Isrc src/vm.c`, 종료 1) |
| S-2 | musl처럼 FFI가 꺼진 빌드에서 `os.now()`가 'Calling an extern function requires FFI, which this build disables (-Dffi=false).'로 panic한다. Linux에서 `clock_gettime`을 extern으로 부르기 때문이다(`src/std/os.cy:1481`). 배포 gnu 빌드는 무관하다. 0.5.13의 `os.now()`는 `Error!int`를 돌려주므로 `os.now()!`로 쓴다 | 플랫폼(기능 공백) | [05장](05-vm-runtime.md) D-3 | 열림 | 실행 확인(`os_now.cy`: macOS `true`, Linux aarch64 musl panic · 종료 1) |
| S-3 | 세그폴트 처리기가 'Segmentation fault at address …'를 찍은 뒤 2차 panic 'integer does not fit in destination type'으로 끝난다. macOS에서 종료가 SIGSEGV가 아니라 SIGABRT 134로 보이는 이유다 | 진단 | [09장](09-agent-loop-and-roadmap.md) 8.7 | 열림 | 실행 확인(`segv.cy`: `p := as[Ptr[int]] 8; print(p.*)`. macOS는 두 줄 뒤 종료 134, Linux musl은 같은 두 줄 뒤 종료 139) |
| S-4 | `Type.cast`의 kind 검사가 `cy.Trace` 빌드에만 있다(`src/types.zig:533`). ReleaseSafe에서는 타입 검사기의 논리 오류가 그대로 메모리 해석 오류가 된다. F-22 · F-196이 이 경로다 | 방어 깊이 | [02장](02-symbols-and-types.md) 8절 | 열림 | 코드 판독 |
| S-5 | borrow의 마지막 사용을 소스 텍스트로 판정한다. 0.5.10에서는 주석이나 문자열 속의 이름이 borrow를 늘렸다. 0.5.11부터는 주석과 문자열의 글자 부분을 지우고 센다(`332715c5`, 2026-12-13, `sema_stmt.lastNamingStmt` + `sema_borrow.codeText`, `src/sema_stmt.zig:169` · `src/sema_borrow.zig:573`). 남은 것: 판정은 여전히 텍스트로 한다. 그래서 같은 철자의 리터럴 필드 이름(`p := P{elem: 5}`)이 borrow를 늘린다. 문구('Expected exclusive access. There is another active borrow to `a`.')는 borrow를 살려 둔 줄을 짚지 않는다. 안전한 쪽으로 틀리는 오탐이다 | 맞는 프로그램 거부 · 진단 | [06장](06-memory-ownership.md) 6.2 | 부분 | 실행 확인(`03_nll_comment.cy` · `03_nll_string.cy`는 0.5.10 거부 → 0.5.13 통과. `03_nll_member.cy`는 0.5.13도 `a.append(4)` 줄에서 거부) |
| S-6 | deny 면제 판정이 둘이다. `deny_raw_ptrs`는 uri 이름으로 판정하고(`is_std_module_uri`, `src/compiler.zig:2529`), `deny_spawn` · `deny_ffi`는 `markBuiltinModule`(`src/builtins/core.zig:302`)이 켠 `is_builtin`으로 판정한다. 기본 로더 표의 24개 가운데 `retry` · `url` · `glob`은 앞의 판정에만 든다. 세 모듈의 `bind`가 `markBuiltinModule`을 부르지 않기 때문이다. 지금은 세 `.cy`에 `spawn` · extern이 없어 드러나지 않는다 | 권한 모델(잠재) | [08장](08-embedding-builtins-tests.md) 4.5 | 열림(0.5.10의 `retry` 하나에서 셋으로 늘었다) | 코드 판독(`rg markBuiltinModule src/std src/builtins`, `rg 'spawn\|#\[extern' src/std/{retry,url,glob}.cy`에 결과 없음) |
| S-7 | `persist_main` 세션에서 한 줄 eval마다 `cl_vm_memory_used`가 약 11 KiB씩 는다. 1,000회에 +11,070 KiB다(0.5.10은 약 10.7 KiB, +10,895 KiB). 메모리 한도를 턴마다 `used + N`으로 다시 걸지 않으면 긴 세션이 한도에 닿는다. tars-agent 명세 08은 이 안내를 넣었다 | 자원(세션 누적, 7절 E) | [09장](09-agent-loop-and-roadmap.md) 5.1.3 | 열림 | 실행 확인(`sess_mem.c`: `x := 1` 뒤 `x = x + 1`을 1,000번 eval, libcyber ReleaseSafe) |
| S-8 | 모듈 resolver에 main의 암묵적 `core`도 `curUri = main`으로 들어온다(`src/compiler.zig:1030`). 동작은 그대로이고, 0.5.11이 매뉴얼 "Allowing modules."에 "an allow list must contain `core`, or every eval fails"를 적었다 | API 불일치 | [08장](08-embedding-builtins-tests.md) | 닫힘(0.5.11, 문서로) | 코드 판독(`docs/docs.md` 10071행) |
| S-9 | 버린 분석이 남긴 것이 다 되돌려지지 않는 과대 근사다(`src/sema_func.zig:1686` `undoProbe`의 'TODO: Also remove the statements and expressions generated.'). 모호성 검사 `checkAmbiguousArgs`는 맞는 후보를 8개까지만 센다(`:1520` `matched: [8]*cy.Func`) | 근사 | [03장](03-sema-and-ir.md) | 열림 | 코드 판독 |
| S-10 | 진단 묶음. (닫힘) 'Function body too large.' · 'String literal too long…'이 위치를 두 번 찍던 것은 0.5.13에서 한 번만 찍는다. (열림) 없는 모듈 오류는 'Import path does not exist: …' 뒤에 `in <파일>`만 있고 줄이 없다. resolver 거부도 같다. `src/sema_resolve.zig:258`이 `resolveModuleUriFrom`에 넘기는 `node.spec`이 `use os` 꼴에서는 null이다(코드 판독). 지역 변수 이름의 오타에 'Did you mean'이 없다('Undeclared variable `coutn`.'). 삼항 `?:`에 'Expected `else`.'만 나온다. 문장과 같은 깊이의 `.name` 줄에 'Can not infer symbol from `.to_upper`.'만 나오고 체인 규칙 안내가 없다. `print(type.of(x))` 오류('Unsupported expansion of compile-time value of type: `type`.')가 `type.name`을 안내하지 않는다 | 진단 | 01 · 03 · 04 · 08 · 09장 | 부분(여섯 가운데 하나 닫힘) | 실행 확인(`s10_bigstr.cy` · `s10_bigloop.cy`는 rs10에서 위치 둘, rs13에서 하나. `s10_nomod.cy` · `s10_typo.cy` · `s10_ternary.cy` · `s10_chain.cy` · `s10_typeof.cy`). resolver 거부는 코드 판독 |
| S-11 | 바이트코드 덤프 `write_inst`(`src/bytecode.zig:223`)에 case가 없는 명령(`fn_vm`, `const_32`, `imod`, `f2i` 등)의 피연산자와 `idiv`의 bits가 찍히지 않는다. 0.5.13의 opcode 145개 가운데 case가 없는 것은 29개다. 피연산자가 없는 `ret_0` · `end` · `trap` 등을 넣어 센 수다(0.5.10 판의 21은 세는 법이 달랐다) | 진단(디버그 도구) | [04장](04-bytecode-gen.md) | 열림 | 실행 확인(`s11.cy`의 `cyber compile` 덤프: `.imod: `, `.f2i: `, `.fn_vm: `가 비어 있고 `.idiv: %8 = %2 / %3`에 폭이 없다) · 코드 판독(수) |
| S-12 | 코드 생성에 상수 배의 비효율이 있다. 0.5.12의 MIR 경로가 일부를 없앴다. 인라인 뒤의 mov 사슬과 다중 대입의 임시(`a, b := y, x; z := add(a, b)`가 `add_ovf` 하나), 그리고 `@destruct[str]`의 `add_i16 +0`(`dtor_str`로 바뀜)이다. 남은 것은 둘이다. `x - k`에 즉시값 명령이 없고(`const_16s` + `sub_ovf`), print 보간에서 `copy_str`이 중복된다 | 성능(상수 배) | [04장](04-bytecode-gen.md) | 부분 | 실행 확인(`s12.cy`의 `cyber compile` 덤프 한 개. 측정은 하지 않았다. 상세는 04장) |

### 문서 · 잔재

코드의 동작은 맞고 문서 · 주석 · 죽은 코드가 어긋난 것이다. 0.5.10 판이 적은 20행은 모두 0.5.11에서
고쳤다(`docs/releases/0.5.11.md` "매뉴얼 · 에이전트 안내의 불일치 고침", 죽은 코드는 `dfbb595d` 등). 이번에 `adade453`의
문서와 소스를 `rg`로 다시 찾아 확인했다(코드 판독). 행의 줄 번호는 0.5.10 것이다. 마지막 행은 이번에 새로 본 것이다.

| 대상 | 어긋난 점 | 발견 장 | 0.5.13 판정 |
| --- | --- | --- | --- |
| `docs/agent-guide.md:83` | "Integer overflow wraps around." 0.5.0부터 panic이다 | 00 | 닫힘(지금 85행이 'Integer overflow.' panic을 적는다) |
| `docs/agent-guide.md:195` | "A closure can only capture variables of type ^T or &T." 0.5.0부터 값 복사 캡처다 | 00 | 닫힘(215행 "A closure copies the locals it uses") |
| `docs/docs.md:1355` | `.?`의 panic 문구를 'Option is empty.'로 적었다. 실제는 'Expected active choice tag `1`, found `0`.'다 | 00 | 닫힘('Option is empty'가 매뉴얼에 없다) |
| `docs/docs.md` "Generic types" | `Any`를 generic 함수 매개변수에 쓴다고 적었다 | 02 | 닫힘. 0.5.13은 `fn show(x Any)`가 선언에서 '`Any` is not the type of a value. …' 컴파일 오류이고(N-101) 매뉴얼이 그 문구를 적는다 |
| `docs/docs.md:6357` | 컴파일 타임 정수가 "wraps at its width"라고 적었다. 실제는 'Integer overflow.' 컴파일 오류다 | 05 | 닫힘(7213행: 부호 있는 정수는 오류, raw 정수만 wrap) |
| `docs/docs.md` 키워드 목록 | `spawn` · `as` · `begin` · `const` · `fnsym`이 없다 | 01 | 닫힘(`fnsym`은 확인. 나머지 넷은 01장이 판정) |
| `docs/docs.md` Vectors 절 | `[N]T{...}`의 원소 수 불일치(O-16)를 말하지 않는다 | 07 | 닫힘(1559행에 오류 문구) |
| `docs/docs.md` "Denying raw pointers." | 표준 모듈 목록에 `retry`가 빠졌다 | 08 | 닫힘(`retry`는 들어갔다). 아래 마지막 행을 보라 |
| `docs/docs.md` "Allowing modules." | main의 암묵적 `core`가 resolver에 들어온다는 것(S-8)이 없다 | 08 | 닫힘(10071행) |
| `docs/docs.md` `retry` 예제 | `Policy.delay(0)`이 'Expected a retry of 1 or more' panic이라는 주의가 없다 | 07 | 닫힘(9270행) |
| `docs/releases/0.5.7.md` "비트 연산 우선순위" | "0.5.2에서 시프트만 내리며"라고 적었다. 실제는 0.5.3이다 | 11 | 닫힘(188행 "0.5.3에서") |
| `docs/decisions/project_planned_features.md` | optional chaining이 Planned로 남아 있었다. "스레드 끝의 순환 탐지"는 있는 것으로 적었다 | 11 | 닫힘(19 · 40행) |
| `docs/decisions/project_error_sets.md` 44 · 122행 | Zig inferred error set이 "anyerror로 물러난다"는 서술 | 02 | 닫힘(44 · 123행 "컴파일러가 스스로 `anyerror`로 물러나지는 않는다") |
| `docs/decisions/project_embedding_module_allowlist.md` | `meta.load`를 "부를 수 없었다"는 기록(O-14) | 08 | 닫힘(44 ~ 48행) |
| `project_embedding_agent_loop.md` · `project_tars_agent_runtime_review.md` · tars-agent spec 08 | 기본 로더 모듈을 14개로 적었다. 0.5.10은 `retry`를 더해 15개다 | 09 | 닫힘(0.5.10 기준으로는). 아래 마지막 행을 보라 |
| tars-agent 문서 | 메모리 한도를 턴마다 `used + N`으로 다시 걸라는 안내가 없다(S-7) | 09 | 닫힘(tars-agent `docs/spec/08-cyber-implementation.md` 17행, 그 저장소의 지금 판) |
| `docs/history/embedding_cli.md` | C API 함수 수(O-13) | 10 | 닫힘(48 ~ 49행이 0.4.2 시점의 수임을 밝히고 셈 방법을 적는다) |
| 소스: NaN-boxing 잔재 | `vm.h`의 매크로, `value.zig:40` 주석, 정의되지 않은 `isFloat`를 부르는 함수들, `runtime.zig:263`의 `c.c.curFiber`, `SAVE_STATE` | 05 | 닫힘(`rg -i 'nan.?box\|isFloat\|curFiber\|SAVE_STATE'`에 결과 없음) |
| 소스: 죽은 코드 | parser의 deps 해시, `BinaryExprOp.cast`, `BackendLLVM`의 `error.TODO`, `TokenType.mod_k`, sema가 만들지 않는 IR 코드 6개, `Inst.temp_dst`, 미구현 `CL_JIT` · `CL_LLVM`, 주석 처리된 `cl_run_ready_tasks`와 'Unreachable statement.' 검사 | 01 · 03 · 04 · 08 | 닫힘. `CL_JIT` · `CL_LLVM`은 열거에 남았지만 헤더가 "Only `CL_VM` is implemented"로 밝히고 컴파일은 'The JIT backend is not supported. …' 오류다(`src/compiler.zig:632`) |
| 소스: 낡은 주석 | `bc_gen.zig`의 "u8 indexed" · "u8 register window", `ir.zig` 머리 주석, `examples/libcyber/bind_module.c:7`의 없는 `inject_module.c` | 03 · 04 · 08 | 닫힘(`bc_gen.zig`는 0.5.12에서 지워졌고 `ir.zig` 머리는 MIR 경로를 적는다) |
| `docs/docs.md` "Denying raw pointers." · `project_embedding_agent_loop.md` 31행 · `project_tars_agent_runtime_review.md` 27행 | (이번 판, 신규) 표준 모듈 목록이 15개(`core` … `retry`)에서 멈췄다. 0.5.13의 기본 로더 표(`src/compiler.zig`의 `mods`)는 24개다(`encoding` · `hash` · `url` · `term` · `glob` · `csv` · `binary` · `compress` · `toml`이 더 있다) | 10 | 열림(코드 판독) |

## 6. 새로 재현한 결함

이 표의 처음은 0.5.10 판의 재판정에서 등록부에 없던 동작을 실행으로 확인한 것이다(N-1 · N-2와 번호 없는 세 행). 그 뒤 이
표는 살아 있는 등록부가 됐다. N-3부터는 작업 · 리뷰 중에 찾은 것을 날짜와 출처를 붙여 더하고, 고치면 내용 칸 앞의 괄호에
날짜와 방법을 적는다. F 번호는 더 붙이지 않는다.

이 판은 N-1 ~ N-139의 모든 행을 0.5.13(adade453)으로 다시 판정하고, 이번 재판정이 찾은 N-140 ~ N-147를 더했다. 칸은
다음과 같이 읽는다.

- "0.5.13" 칸은 adade453에서의 상태다: `닫힘`, `부분`(남은 것을 내용 칸에), `열림`, `열림(0.5.13 뒤 고침)`(0.5.14 뒤에
  고친 것은 그렇게 적는다).
- "검증" 칸은 3절의 표기다. `repro/…`는 저장소의 `docs/study/repro/`이고, `ex/10n/…`와 접두 없는 파일 이름은 세션
  scratchpad의 예제이고, `src/test/…`는 adade453의 시험 파일이다. rs13 · dbg13은 0.5.13의 ReleaseSafe · Debug CLI,
  rshead · dbghead는 f3dd45bc, rs10은 0.5.10이다.
- 인용한 오류 문구는 판정할 때의 것이다. 0.5.15 뒤에 많은 문구를 다시 썼으므로 지금 문구는 소스와 시험에서 찾는다.
- 내용 칸 끝의 "발견 당시: …"는 옛 판의 macOS · Linux 칸(발견 당시 증상)을 옮긴 것이고 다시 돌린 것이 아니다.
- "뿌리" 칸의 소스 위치와 `bc_gen.*` 이름은 발견 당시 기록이라 0.5.13의 줄 번호와 다를 수 있다(`bc_gen.zig`는 0.5.13에
  없다).

현황(0.5.13 = adade453, 2026-12-22). N-1 ~ N-139 가운데 닫힘 116, 부분 7, 열림 13, 0.5.13 뒤 고침 3이다. 새로 등록한
N-140 ~ N-147는 8개다. borrow 쪽의 지금 상태는 이 절의 '빌림의 열린 구멍'에 있다.

- 메모리 안전(스크립트만으로 닿음)
  - N-43: trait 객체의 span을 `for`로 도는 중에 그 객체를 바꾼다(0.5.14 뒤 고침).
  - N-56(부분): 호출이 돌려준 slice에 쓰면(`id(xs)[0] = E{...}`) segfault한다(0.5.16 뒤 고침).
  - N-140: choice `switch`에서 이어지는 `case`가 타입을 혼동한다(0.5.13 뒤 고침).
  - N-142: `m[k]` 자리가 부르는 키의 `hash`가 그 맵을 바꾼다(0.5.13 뒤 고침).
  - N-126: 사용자 `@send`가 만든 자원이 보내는 스레드의 정리로 잡힌다(설계).
- 호스트 abort · 세션
  - N-124: 프로그램 끝의 순환 panic이 살아 있는 spawn 스레드와 겹친다(0.5.13 뒤 고침).
  - N-134: 전역 변수의 소멸 순서 문제다. `persist_main` 세션의 힙 값 전역 변수가 둘째 입력에서 segfault한다(0.5.13 뒤
    고침).
  - N-135: 다시 쓰는 VM의 둘째 eval이 모듈 전역 변수에서 SIGSEGV로 끝난다. f3dd45bc에서는 안전한 panic이지만(그 커밋의
    lib 시험 기대값으로 읽음), 그 전역 변수를 못 쓰는 한계는 남는다.
  - N-143: 취소된 fiber의 `@deinit`이 panic하면 'unexpected 4'가 되고, 다음 panic이 abort한다(0.5.13 뒤 고침).
- 평가 순서 · 조용한 오답
  - N-80: `str` 전역 변수 `+`의 왼쪽이 오른쪽 호출 뒤에 읽힌다.
  - N-81: `void` 인자가 뒤 인자보다 늦게 실행된다.
  - N-133: 제자리 호출이 인자보다 먼저 자리를 찾는다(0.5.13 뒤 고침).
  - N-136: borrow를 돌려주는 인자가 받는 쪽을 바꾼다.
  - N-137: 취소된 제자리 메서드의 값이 사라진다.
- 한계 · 오탐
  - N-138: 사용자 `@index_addr` 자리의 제자리 호출이 늘 panic이다.
  - N-139: 스레드를 멈추는 중에 들어온 호스트의 중단 요청이 유실된다(코드 판독).
  - N-141: 84825676 뒤의 한계다. 본문 없는 여러 choice `case`를 컴파일 타임에 평가하면 'CompileError: Unsupported'가
    난다. 0.5.13에는 그 문법이 없다.
  - N-145: 라이브러리 기본 loader의 `glob` · `hash` · `term`이 `use os`에서 실패한다.
- 누수
  - cancel 경로: N-65 · N-69 · N-71 · N-81(취소 쪽).
  - 그 밖: N-83(pinned 클로저의 함수 포인터 사본). N-125(시작 안 된 `Thread`)는 2026-12-29에 고쳤다.
- 부분만 닫힌 것(위에 든 N-43 · N-56 말고)
  - N-88: `two()[0].a = 3`이 오류 없이 통과한다.
  - N-96: 인라인이 두 겹이면 pad 안 panic의 trace에 중간 프레임이 없다.
  - N-103: `never` 문구 둘이 남았다.
  - N-127 · N-128: 컴파일러 한도다. 남은 것은 행에 있다.
- 성능 · 시험 체계
  - N-144: sleep하는 fiber N개의 시작 시간이 N²로 는다. 0.5.10 대비 회귀이고 2026-12-23에 고쳤다.
  - N-146: Debug 빌드의 cte 호출 비용이다(F-271 회귀).
  - N-147: 등록 안 된 behavior 시험 파일이 셋이다(0.5.13 뒤 고침).
- 0.5.13 뒤에 등록한 것(위 수에 넣지 않았다)
  - N-148(건전성 구멍), N-149(의미 불일치), N-150 ~ N-152(수 리터럴의 힌트가 만드는 조용한 오답과 cte의 어긋남),
    N-153(`cyber.h`의 span), N-154 · N-155 · N-157(진단), N-156(보간 토큰화)이다.
  - 0.5.14에서도 그대로다. N-154 · N-157은 macOS arm64의 0.5.14로도 확인했고, N-153은 0.5.13에서만 돌렸다.
  - N-144와 N-148 ~ N-157은 0.5.14 뒤 2026-12-23에 고쳤다.
  - N-158 ~ N-178은 0.5.14 뒤에 등록했다. N-174 · N-175(borrow의 건전성 구멍)만 열려 있고 나머지는 2026-12-23에 고쳤다.
  - N-269 ~ N-271은 2026-12-29에 std 모듈 문서를 쓰며 찾았고 같은 날 고쳤다.
  - N-272 ~ N-292는 2026-12-29 ~ 30에 등록했다. 열린 것은 오버로드 · 컴파일 시간 평가의 N-273 · N-275 · N-277,
    템플릿 별칭의 N-279, 세션의 N-288이다(제네릭 안의 타입 인자 N-292는 2026-12-31에 N-188과 함께 고쳤다). 나머지는 2026-12-30까지 고쳤다(N-282는 행 끝에 남은 꼴이 있다).
    N-285 ~ N-287 · N-290은 다른 기기의 세션(`numeric`, tars-agent 요청)이 고쳤다.
  - N-293 ~ N-297은 2026-12-31에 등록했다. N-293 ~ N-295 · N-297은 고쳤고 N-296(컴파일 시간 오류 문구의 내부
    이름)은 열려 있다.
  - N-300 ~ N-302(전송 검사)는 2026-12-30 ~ 31에 등록하고 고쳤다. 처음엔 N-293 ~ N-299였는데 origin과 겹쳐 두 번 옮겼다.
  - N-303(결과 전송의 사용자 `@send` 검사)은 2026-12-31에 등록하고 고쳤다.
  - N-304 ~ N-309는 2026-12-31에 N-186 · N-188을 고치고 리뷰하다 등록했다. 모두 전부터 있었고 열려 있다. 조용한 오답은 N-304(전역 `const`를 가린 지역 변수)다.
  - N-310 ~ N-313은 2026-12-31에 N-275를 고치고 리뷰하다 등록했다. 모두 전부터 있었다. 조용한 오답은 N-312(템플릿 후보의 `str` 인자를 `int`로 받음)다. N-314 · N-315는 N-311 리뷰에서 등록했다. N-316은 N-310 리뷰에서 등록했다.
  - 2026-12-31에 다시 센 열린 N(부분 포함, 41건 + N-304 ~ N-309): 해제된 메모리를 읽는 빌림 구멍 N-227 · N-232 · N-233 ·
    N-234 · N-239 ~ N-242 · N-43(남은 꼴), 자원 소유 N-126 · N-135. 조용한 오답 N-80 · N-81 · N-136 · N-223(평가 순서),
    N-273 · N-275 · N-277(컴파일 시간 오버로드). 거부 · panic N-220 · N-138 · N-141 · N-279 · N-127 · N-128. 취소 · 누수
    N-65 · N-69 · N-71 · N-83 · N-137. 진단 · 세션 · 기타 N-209 · N-296 · N-103 · N-96 · N-88 · N-210 · N-288 · N-139 · N-145 ·
    N-146 · N-198 · N-147(검사 없음).
  - N-179 ~ N-200은 0.5.15 뒤에 등록했다. N-182 ~ N-188, borrow의 건전성 구멍 N-179 · N-180 · N-190, N-195 · N-196은
    고쳤고 나머지는 열려 있다. 무거운 것은 C 호스트의 스택 넘침(N-191), 컴파일러와 프로세스의 중단(N-189 · N-192)이다.

0.5.10 판 뒤의 기록과 달라진 판정.

- 열림으로 올림: N-43은 등록부가 "일부 고침"으로만 적고 열린 목록에 넣지 않았다. N-88 · N-96 · N-103은 행이 "고침"이지만
  남은 꼴이 재현됐다.
- 0.5.13에서는 열림: N-124 · N-133 · N-134. 행은 고침이지만 고친 커밋이 adade453 뒤다.
- 증상을 고쳐 적음
  - N-134: 0.5.13에서는 세션의 segfault다. 행은 REPL의 'Double free'만 적었다.
  - N-135: 행의 "안전한 panic"은 f3dd45bc의 동작이다.
  - N-71: 저장소 재현의 인덱스 꼴은 N-79 뒤 새지 않는다. `scope` 함수와 사용자 `@index_addr` 자리 호출이 샌다.
  - N-127: 호출 원소 한도는 `h(i)!` 꼴에서만 재현된다.
- 닫힘 그대로: 2026-12-22 재실행이 닫힘으로 본 N-70 · N-76 · N-78 · N-84와, 같은 날 닫은 N-57 · N-64 · N-73 · N-79 ·
  N-101 ~ N-103(문구 둘 빼고) · N-120 ~ N-123 · N-129 ~ N-132다.

| 가칭 | 내용 | 분류 | 뿌리 | 0.5.13 | 검증 |
| --- | --- | --- | --- | --- | --- |
| N-1(O-3) | (2026-12-09 고침: 지역 변수에 담은 borrow의 표시, `project_alias_exclusivity.md` "지역에 담은 빌림") `a := ^Array…; b := a; r := &a.*[0]` 뒤에 `b.* <<`를 반복하면 `r.*`가 해제된 버퍼를 읽는다. 발견 당시(0.5.10): macOS · Linux 모두 쓰레기 값을 내고 종료 0 | 건전성 구멍 · use-after-free | 런타임 exclusivity 기록이 문장 단위다 | 닫힘 | 실행 확인(`n01_ref_alias.cy`, rs13 · dbg13: panic 'Cannot change `b.*` while a local borrows `a.*[0]`, ...', 종료 1) |
| 06장 `17_alias_direct`(O-3) | N-1과 같은 구멍이고 원소가 `str`이다. 발견 당시(0.5.10): Zig 안전 검사 panic, 종료 134(두 플랫폼) | 같음 → 호스트 abort | 같음 | 닫힘 | 실행 확인(`n01b_alias_direct.cy`, rs13 · dbg13: panic 'Cannot change `h2.xs` while a local borrows `h.xs[0]`, ...', 종료 1) |
| N-2(O-2) | (2026-12-11 고침: `global_addr`, `project_spawn_globals.md`) spawn 스레드가 전역 변수를 순회하는 것과 main의 `<<`가 경쟁한다. 발견 당시(0.5.10): macOS는 OOB panic 또는 segfault(134), Linux는 OOB panic · segfault · `Aborted`, 가끔 정상 | 건전성 구멍 · data race | 전역 변수는 VM에 하나인데 sema가 spawn 경로의 전역 변수 접근을 보지 않는다 | 닫힘 | 실행 확인(`n02_spawn_global_race.cy`, rs13 · dbg13: `f.await()`가 panic 'Spawned thread panicked: A spawned thread cannot use the global `names`: ...', 종료 1) |
| F-273 확장(O-1) | (2026-12-11 고침: 같음) spawn 스레드가 관리 타입 전역 변수에 값을 쓴 뒤 그 future를 버리면 전역 변수가 dangling이 되고, 다음 `print(g)`가 segfault한다. 발견 당시(0.5.10) macOS는 segfault 뒤 abort(134)했고, Linux는 segfault(139)했다 | 건전성 구멍 · use-after-free | 스레드 힙을 sweep한다 | 닫힘 | 실행 확인(`f273_no_await.cy`, rs13 · dbg13: 두 `print(g)` 모두 `{}`, 종료 0. future를 버려 스레드의 panic은 보이지 않는다. `f273_spawn_global.cy`는 `await`에서 같은 'A spawned thread cannot use the global `g`' panic) |
| O-14 | deny 셋을 켠 호스트에서도 `meta.load('/etc/hosts')`가 파일을 읽는다. 발견 당시(0.5.10) 두 플랫폼 모두 읽혔고 결과는 `Success`였다 | 보안(권한 우회) | deny가 막을 구문을 열거하는 방식이다 | 닫힘 | 실행 확인(CLI 쪽만: `o14_meta_load.cy` · `o14b_meta_load_dotdot.cy`, rs13: 컴파일 오류 '`meta.load` reads files under the directory of the main source. `/etc/hosts` leaves it. ...'. deny 셋을 켠 호스트 프로그램은 이 행에서 돌리지 않았고 9절 끝 O-14에서 돌렸다) · 회귀 시험 확인(`src/test/meta/load_outside_error.cy`) |
| N-3(2026-12-07, `binary` 리뷰) | (2026-12-08 고침: `[&const]T`, `project_const_span.md`) 문자열 리터럴이 쓰기 가능한 span을 거쳐 바뀐다. `s := 'hello'; w(s.span())`를 돌리면 `fn w(d [&]byte): d[0] = 'J'`가 리터럴을 바꾼다. 그러면 다음 `print('hello')`가 `Jello`를 찍고, Map 키도 깨진다 | 건전성 구멍 · 불변 위반 | `str.span()`이 쓰기 가능한 `[&]byte`를 준다 | 닫힘 | 실행 확인(`n03_str_span_write.cy`, rs13: 컴파일 오류 'Expected argument `[&]byte`, found `[&const]byte`, ...') · 회귀 시험 확인(`src/test/memory/str_span_write_error.cy`) |
| N-4(2026-12-07, `net` 대기 리뷰) | (2026-12-08 고침: `http_client.zig` `connectHost`) spawn 스레드 셋이 로컬 서버에 `http.get`을 3000회씩 하면 가끔 'programmer bug caused syscall error: ISCONN'으로 abort한다. 발견 당시 macOS에서 3 ~ 4번 중 1번꼴로 abort(134)했다 | 외부(Zig std) | `Io/Threaded.zig`의 `posixConnect`는 `EINTR` 뒤에 `connect`를 다시 부르고, 그때 받은 `EISCONN`을 `errnoBug`로 본다. `EINTR`의 출처는 `HostName.connect`가 남은 주소의 태스크를 취소하며 보내는 신호로 본다(`connectHost`의 주석). 감시 태스크의 cancel을 없앤 뒤에도 났다 | 닫힘 | 코드 판독(`src/std/http_client.zig:1511` `connectHost`와 그 위 주석이 N-4를 적는다). 부하를 건 네트워크 재현은 돌리지 않았다 |
| N-5(2026-12-08, `#[runs_script]` 리뷰) | (2026-12-08 고침: `sema_call.instanceRunsScript`) 전역 변수 `G [][]K`의 `G[0].sort()`가 도는 동안 `K`의 `<`가 `G = {}`를 하면 segfault한다(Debug는 'Retaining untracked heap object'). `G[0].contains(...)`는 오답을 낸다 | 건전성 구멍 · use-after-free | 템플릿 타입 인스턴스의 메서드(`List[T]` · `io.Scanner[T]`)를 스크립트를 돌리지 않는 호출로 본다(`sema_alias.callMayRunScript`). 그러나 이런 메서드는 타입 인자의 메서드를 부를 수 있다. 이것을 막으면 모든 `List[T]` 메서드에 기록이 붙는다 | 닫힘 | 실행 확인(`n05_sort_global.cy` · `n05b_sort_global_nested.cy`, rs13 · dbg13: panic 'Cannot change `G` while a call or a loop up the stack borrows ...', 종료 1) · 회귀 시험 확인(`src/test/memory/alias_template_method_global_panic.cy`) |
| N-6(2026-12-08, 같은 리뷰) | (2026-12-08 고침: `sema_alias.scopeReceiver`) `take(G.span())`의 callee가 `G = {}`를 하면 use-after-free가 난다 | 건전성 구멍 | `.span()` 결과의 borrow가 기록되지 않는다 | 닫힘 | 실행 확인(`n06_span_arg_global.cy`, rs13 · dbg13: panic 'Cannot change `G` while a call or a loop up the stack borrows `G.span()`, ...') · 회귀 시험 확인(`src/test/memory/alias_call_span_global_panic.cy`) |
| N-7(2026-12-08, `[&const]T` 리뷰) | (2026-12-08 고침: `_vec`을 먼저 선언하고 나중에 값을 넣음) 원소에 임시 값이 있는 span 리터럴을 지역 변수에 담으면(`y := [&]str{'a' + str(1)}`) 'Expected next IR local to be 1, got 2.' 컴파일 오류가 난다 | 컴파일러 결함(거절) | `semaInitLitTarget`이 `_vec`을 예약한 뒤에 원소의 숨은 지역 변수가 끼어든다 | 닫힘 | 실행 확인(`n07_span_lit_temp.cy`, rs13 · dbg13: `a1`, 누수 없음) · 회귀 시험 확인(`src/test/memory/span_lit_elem_temp.cy`) |
| N-8(같은 리뷰) | (2026-12-08 고침) `H{c: {11, 22, 33}}`(`c [&]int` 필드)의 리터럴 벡터가 문장 끝에 죽어 `h.c[0]`이 다른 값이 된다. 이제 리터럴의 `_vec`을 임시 부모로 기록하므로, 지역 변수에 담으면 컴파일 오류다 | 건전성 구멍 · 댕글링 | 필드 초기화의 span 리터럴은 lifetime을 늘려 주지 않는다 | 닫힘 | 실행 확인(`n08_span_field_lit.cy`, rs13: 컴파일 오류 'Cannot assign to local `h` with a value that has a shorter lifetime.') |
| N-9(2026-12-08, 매뉴얼 Spans 절 작성) | (2026-12-10 고침) span을 출력하면 원소가 아니라 내부 필드가 나온다. `print(nums.span())` · `print(s[1..])`가 원소(`{1, 2, 3}`)가 아니라 `[&]int{base: 1, length: 3}`를 찍는다. `base`는 첫 원소의 값이라 주소처럼도 보이지 않는다. `[&const]T`도 같아서 `print('ab'.span())`가 `[&const]byte{base: a, length: 2}`를 찍는다. 보간 `'%{s}'`도 같다. `str(s)`는 'Can not convert `[&]int` to `str`.' 컴파일 오류다. 고칠 때 `to_print_string`에 `Span` · `ConstSpan` 분기를 더했고, `str(s)`는 `str([]T)`처럼 오류로 두었다 | 사용성 · 출력 불일치 | `Span` · `ConstSpan`에 `[]T` · `Array`처럼 원소를 찍는 `text`가 없어 기본 구조체 출력으로 떨어진다. 고칠 때 `str(s)`도 함께 본다 | 닫힘 | 실행 확인(`n09_print_span.cy`, rs13 · dbg13: `{1, 2, 3}` · `{2, 3}` · `{a, b}` · 보간 `{1, 2, 3}`. `n09b_str_span.cy`: `str(s)`는 안내가 붙은 컴파일 오류 'Can not convert `[&]int` to `str`. Interpolate it in a string ...') · 회귀 시험 확인(`src/test/core/print_span.cy`) |
| N-10(2026-12-09, N-1 리뷰) | (2026-12-09 고침) 참조를 빌린 borrow 너머의 자리를 다시 빌리면 컴파일러가 panic한다. `hr := &h`(`h ^H`) 뒤의 `r := &hr.xs[0]`이 'attempt to use null value'를 낸다(`bc_gen.zig` `genAddressOfField`). 발견 당시 N-1(지역 변수에 담은 borrow의 표시) 수정 전 CLI도 같은 panic을 냈다. 이제 멤버 접근은 참조가 한 겹 남을 때까지 푼다(`sema_expr.derefToOneRef`) | 컴파일러 결함 | 필드 찾기는 모든 참조를 벗기지만(`getBaseType`) IR의 rec는 `&^H` 그대로다. 그래서 `bc_gen`이 한 겹만 벗긴다. 읽기, 대입, `fn f(hr &^H)`도 같고, 메서드는 컴파일 오류가 난다 | 닫힘 | 실행 확인(`n10_borrow_of_ref.cy`, rs13 · dbg13: `1` · `2`) · 회귀 시험 확인(`src/test/memory/borrow_of_ref_member.cy`) |
| N-11(2026-12-09, N-10 리뷰) | (2026-12-09 고침) `scope` 메서드가 돌려준 borrow를 지역 변수에 담은 뒤 같은 객체를 다른 이름으로 바꾸면, 그 borrow가 쓰레기 값을 읽고 종료 코드는 0이다. `fn (scope &H) first() -> scope &int`가 있을 때 `r := h.first()`(`h ^H`, 수신자를 스스로 빌림), `h2.xs = {9}`(같은 객체), `r.*`를 차례로 돌리면 그렇다. `hr.first()`(`hr &^H`)도 같다. 이제 `sema_alias.scopeReceiver`가 `^T` 인자의 자리를 `h.*`로 준다 | 건전성 구멍 · use-after-free | `scope` 메서드가 암묵으로 빌린 수신자는 N-1의 실행 시간 표시를 받지 않는다. `h.*.first()`는 panic한다 | 닫힘 | 실행 확인(`n11_scope_recv_ref.cy` · `n11b_scope_recv_borrow_ref.cy`, rs13 · dbg13: panic 'Cannot change `h2.xs` while a local borrows `h`, ...'(둘째는 `hr`), 종료 1) · 회귀 시험 확인(`src/test/memory/alias_scope_ref_panic.cy`) |
| N-12(같은 리뷰) | (2026-12-09 고침) `scope` 함수가 `&^T` 매개변수의 `^` 너머를 빌려 돌려주면, 호출자가 같은 객체를 다른 이름으로 바꾼 뒤 쓰레기 값을 읽는다. `fn pick2(scope hr &^H) -> scope &int: return &hr.xs[0]` 뒤의 `q := pick2(&h); h2.xs = {3}; q.*`가 그렇다. 이제 호출자는 `&^T` 인자의 대상 `h.*`도 표시한다. `scope` 함수가 그보다 깊은 `^` 너머를 돌려주면 컴파일 오류다(`sema_alias.checkReturnHops`) | 건전성 구멍 · use-after-free | 호출자 쪽 자리 `&h`가 포인터를 지나지 않아 anchor가 없다. 포인터 뒤의 자리는 callee 안에서만 보인다 | 닫힘 | 실행 확인(`n12_pick2.cy`, rs13 · dbg13: panic 'Cannot change `h2.xs` while a local borrows `h`, ...'. 더 깊은 `^` 너머 반환은 `src/test/memory/scope_return_deep_if_error.cy` 등을 rs13으로 돌려 'Can not return a borrow of a place behind `hr.next.?`. ...' 확인) · 회귀 시험 확인(`src/test/memory/alias_scope_ref_target_panic.cy`) |
| N-13(같은 리뷰) | (2026-12-09 고침) `nx := &n.next.?`(`next ?^N`)가 'TODO: unwrap_nz' 컴파일 오류를 낸다. 이제 `genAddressOf2`의 `unwrap_nz` 분기가 옵션 자리의 주소를 구한 뒤 none을 검사한다. `anchorOf`도 `.?`를 지나 옵션 자리를 표시한다 | 컴파일러 결함(거절) | `bc_gen.genAddressOf2`에 `unwrap_nz` 분기가 없다 | 닫힘 | 실행 확인(`n13_unwrap_addr.cy`, rs13 · dbg13: `2`) · 회귀 시험 확인(`src/test/memory/borrow_unwrap_ref_addr.cy`). 수정 자리 `bc_gen.genAddressOf2`는 0.5.13에 없다. MIR 경로로 옮겨졌고, 위치는 다시 찾지 않았다 |
| N-14(같은 리뷰) | (2026-12-10 고침) cunion을 가리키는 참조 너머의 case를 찾지 못한다. `ur := &u; ur.a`(`u` cunion)가 'Type `U` does not have a field named `a`.' 오류다. 이제 `semaAccessFieldName`이 `cunion`을 가리키는 참조를 한 번 풀고, `semaAssignToAccessStmt`가 case 대입을 offset 0 `set_field`로 바꾼다 | 컴파일러 결함(거절) | `semaAccessFieldName`의 `c_union` 분기는 값 타입일 때만 탄다 | 닫힘 | 실행 확인(`ex/10n/n14_cunion_ref_field.cy`, `&u` · `&&u` 너머의 case 읽기 · 대입: rs13 · dbg13 모두 `5` · `8`) |
| N-15(같은 리뷰) | (2026-12-10 고침. 두 겹 임베딩은 남김) 임베딩 멤버가 `^H` · `&H` 너머에서는 읽기만 된다. `h.ea()`는 'Can not find the symbol `ea` in `^H`.', `h.a = 8`은 'Field `a` does not exist in `^H`.' 오류다. 이제 메서드 찾기는 `derefToOneRef`의 바탕 타입을 보고, 대입은 임베딩 멤버로 `semaField`를 한 뒤 되풀이한다 | 컴파일러 결함(거절) | 메서드 · 대입 경로의 `has_embeddings`가 참조 타입을 보지 않는다 | 닫힘 | 실행 확인(`ex/10n/n15_embedding_through_ref.cy`, `^H` 너머의 `h.ea()` · `h.a = 8`: rs13 · dbg13 모두 `2` · `8`). 두 겹 임베딩은 돌리지 않았다 |
| N-16(2026-12-09, N-11 · N-12 리뷰) | (2026-12-13 남은 꼴 고침. 오탐 둘은 남음, `project_alias_exclusivity.md` 끝 절) `scope` 함수가 돌려준 borrow를 callee 검사나 호출자 표시가 놓치는 꼴이 남아 있다(재현 `/private/tmp/claude-501/s/789359087698/scratchpad/review2/`). 발견 당시 해제된 `str`을 읽었고, Debug는 'integer does not fit' 134였다. callee 검사를 우회하는 꼴은 지역 구조체 변수의 필드 `b := B{p: &hr.next.?.xs[0]}; return b.p`(i2 · i15), 옵션 지역 변수 `o := hr.next.?.opt(); return o.?`(i11), `if o \|v\|` · `for ... \|&x\|` 바인딩(i12 · i17), `?else` · `if` 식 안의 `scope` 호출(i19 · a4)이다. 호출자 표시가 빠지는 꼴은 `&^H` 값 인자 `p := &h; first_of(p)`와 매개변수 `hr`(b1 · c2), 중첩 호출 `first_of(href(&w))`(c9), 원소 `first_of(&hs[0])` · `&m['a']`(c4 · c5, 조용히 target을 버림), trait 객체 `d.fst()`(g4), `if` 식의 분기(c12 · d3), `if (opt_of(&h)) \|r\|`(c14)다. 수정은 세 번에 나눠 했다. 처음(2026-12-09)에는 호출자 쪽을 일부 고쳤다. `&^H` 값 인자, 원소, `if` 식, 캡처는 표시하고, 중첩 호출은 컴파일 오류로 했다. 곁에 callee 쪽의 i19 · a4 · i12도 고쳤다. 이때 trait g4와 callee i2 · i15 · i11 · i17이 남았고, 상수가 아닌 인덱스 `first_of(&hs[i+1])`는 오류였다(재현 `scratchpad/review3/`). 같은 날(2026-12-09) 이어서 다음을 고쳤다. 같은 문장의 뒤쪽 호출 `r, k := first_of(&h), grow(h2)`, 뒤쪽 인자 `take(first_of(&h), grow(h2))`와 분기 값 · 구조체 인자, 바깥의 `?&T` 지역 변수나 구조체 지역 변수에 담는 `out = r`, 분기 값을 담는 `out = if (c) r else r`이다. 곁에 분기 사이의 `later` 오탐도 고쳤다. 이때 `!else \|e\|:` 블록 결과 인자와, 전부터 있던 오탐 `ident(if (c) &h.xs[0] else first_of(&h))`가 남았다. 마지막(2026-12-13)에는 callee 쪽 지역 변수의 필드, 옵션, `for` 캡처(`deepRef` · `alias_deep_locals`)와 `!else \|e\|:` 블록 결과 인자를 고쳤다. trait 객체의 결과는 지역 변수나 인자가 담으면 컴파일 오류로 했다 | 건전성 구멍 · use-after-free | callee의 `deepRef`는 지역 변수를 `AliasHold.deep`으로만 보고 필드, unwrap, 바인딩을 따라가지 않는다. 호출자의 `scopeReceiver`는 `&p`와 `^T` 값만 안다 | 닫힘 | 실행 확인(회귀 시험을 rs13으로 직접 실행: `src/test/memory/scope_return_ref.cy` · `alias_scope_ref_ok.cy` 통과, `scope_return_deep_option_error.cy` · `scope_return_deep_for_error.cy` · `scope_return_deep_branch_error.cy`는 'Can not return a borrow of a place behind …', `alias_trait_scope_error.cy` · `alias_scope_later_arg_error.cy`는 컴파일 오류, `alias_scope_ref_borrow_arg_panic.cy`는 'Cannot change `h2.xs` while a local borrows `hr` …' panic) · 회귀 시험 확인(같은 파일들). 원래 재현 디렉터리(`review2/` · `review3/`)는 남아 있지 않고, 안전 쪽 오탐 둘이 남았다는 서술은 다시 만들지 않았다(기록 인용) |
| N-17(2026-12-09, N-13 작업) | (2026-12-09 고침) `^M` 값을 `&M` 매개변수에 넘기고(`usem(m)`, `r := first(m)`) 다른 이름으로 바꾸면 해제된 `str`을 읽었다. 암묵 변환(`bitcast`) 때문에, 호출하는 동안에도 지역 변수가 담은 동안에도 표시가 없었다. 명시로 쓴 `usem(&m.*)`은 panic했다. 이제 `scopeReceiver` · `markCallArgs` · `collectPlaces`가 `bitcast` 안의 `^`를 본다 | 건전성 구멍 · use-after-free | 표시 코드가 인자 타입이 포인터인지만 보고 변환 IR을 몰랐다 | 닫힘 | 실행 확인(`n17_ref_conv.cy`, rs13: panic 'Cannot change `G.xs` while a call or a loop up the stack borrows `m`, ...') · 회귀 시험 확인(`src/test/memory/alias_ref_conv_local_panic.cy`) |
| N-18(2026-12-09, N-13 리뷰) | (2026-12-10 고침) borrow를 감싼 값을 값 매개변수로 넘기면(`usew(W{p: &m.*})`, `n ?&M`에 `usem(&m.*)`) 호출 동안 표시가 없다. 그래서 호출 안에서 전역 변수를 거쳐 값을 바꾼 뒤 해제된 `str`을 읽는다(재현 `scratchpad/review13/f2.cy` · `f2b.cy` · `f3.cy`). 이제 `sema_alias.wrappedPlaces`가 값 인자 안의 `&p`, `^` 변환, `scope` 호출을 호출 동안 표시한다. 앞선 호출 뒤에 `^`를 읽어야 하는 인자와 분기 식으로 된 값 인자는 컴파일 오류다 | 건전성 구멍 · use-after-free | `sema_alias.markCallArgs`의 값 매개변수 분기가 `scopeReceiver`만 보고 구조체 · 옵션 안의 borrow(`collectPlaces`)를 보지 않는다 | 닫힘 | 실행 확인(`n18_wrapped_arg.cy` · `n18b_option_arg.cy`, rs13: panic 'Cannot change `G.xs` while a call or a loop up the stack borrows `m.*`, ...'. 옛 재현 `scratchpad/review13/`은 남아 있지 않아 행의 꼴로 다시 썼다) · 회귀 시험 확인(`src/test/memory/alias_wrapped_arg_panic.cy`) |
| N-19(2026-12-10, N-18 리뷰) | (2026-12-10 고침, 결정 문서 끝 절) N-18(borrow를 감싼 값을 값 매개변수로 넘기는 구멍)을 고친 뒤 남은 꼴이다. 임시 값의 필드를 borrow 인자로 넘기면(`usem(W{p: &m.*}.p)`, `n &M`) 표시가 없어 해제된 `str`을 읽는다(재현 `scratchpad/n18/rev/fieldtemp.cy`). 호출이 돌려준 `^M`을 `&M`으로 변환하면(`rdm(getg())`, `var r &M = getg()`, `W{p: getg()}`) 'Reference cycle: 3 heap objects are still alive' 누수가 난다(`leak2` · `leak5` · `leak6`). 오탐도 있다. `r := pick(W{p: &m.*})`(`scope w W`)는 '... a later call or change of this statement ...' 오류가 나고(`pickkeep`), `usex(X{p: &&m.*}, rd(W{p: &m.*}))`는 뒤 인자 오류가 난다(`seq3`). 최상위 꼴은 통과한다. 이제 `sema_alias.tempFieldSlot`이 리터럴의 필드 값을 표시하고, `^`→`&` 변환이 호출 결과를 문장 동안 숨은 지역 변수에 담는다. `pickkeep`의 오탐은 `clearWrapped`가 없앤다. `seq3`은 N-16의 규칙대로라 오탐이 아니다 | 건전성 구멍 · 누수 · 오탐 | borrow 분기는 `address_of` · 포인터 · `scope` 호출만 본다. 변환 `bitcast`는 호출 결과 `^`의 ownership을 놓친다. `noteCallOfCreated`는 최상위의 `address_of` · 호출 · 지역 변수 인자만 `later`를 지운다 | 닫힘 | 실행 확인(`n19_field_temp.cy`, rs13: 같은 panic. `n19b_conv_call_leak.cy`(`rdm(getg())`), rs13 · dbg13: `1`, 누수 보고 없음. `n19c_conv_call_local.cy`(`var r &M = getg()`): 컴파일 오류 'Cannot assign to local `r` with a value that has a shorter lifetime.'). 오탐 꼴(`pickkeep` · `seq3`)은 다시 돌리지 않음 · 회귀 시험 확인(`src/test/memory/alias_wrapped_field_arg_panic.cy`, `alias_ref_conv_call_local_error.cy`) |
| N-20(2026-12-10, N-19 리뷰) | (2026-12-10 고침, 결정 문서 끝 절) 리터럴 너머의 borrow에 표시가 없는 꼴이 남아 있다. 해제된 `str`을 읽거나 'integer does not fit'으로 abort한다. 표시가 없는 꼴은 `usem(O{o: &m.*}.o.?)`(옵션 필드 `.?`), `W{p: &m.*}.wfirst()`(리터럴이 `&W` 수신자), `uses(&W{p: &m.*}.p.xs)` · `&W{..}.p.xs[0]`(리터럴의 borrow 필드를 지나는 `&p`), `usem([1]W{W{p: &m.*}}[0].p)`(벡터 리터럴의 인덱스), `usem((if (c) W{..} else W{..}).p)`(분기 값의 필드, `checkBranchArg`가 `.field` 안을 보지 않음), `uss(VS{..}.sp[..])`다. 또 `scope` 호출 중에 참조를 바꾸면 돌려준 borrow가 댕글링이 된다(`r := idswap(&h.m.*)`에서 callee가 `GH.m = ...`, `r := pickswap(W{p: &h.m.*})`). 호출 동안 `_ref`가 옛 대상을 문장 끝까지만 잡고, `keptPlaces`는 새 대상을 표시하기 때문이다. 발견 당시의 옛 재현은 `scratchpad/review/c5` · `c8` · `c13` ~ `c16` · `g11` · `f1` · `d11`이다(남아 있지 않음). 이제 `sema_alias.tempSlot` · `lentTempSlot`이 인덱스, 옵션 풀기, 수신자, borrow 필드 너머의 자리를 따라 리터럴의 borrow를 표시한다. `scope` 메서드를 값으로 거친 꼴은 `scopeValueBase`로 사슬 끝의 인자를 찾아 표시한다. 분기 값의 필드는 `rootLocal`과 `checkBranchArg`로 오류를 낸다. `scope` 매개변수의 인자는 마지막 홉의 참조도 표시한다(`markArg`). 결과를 담지 않아도 panic하는 보수적인 규칙이다 | 건전성 구멍 | `tempFieldSlot`은 `.field` 인자만 보고, `anchorOf`는 borrow 너머에서 멈춘다 | 닫힘 | 실행 확인(`n20_lit_option_field.cy` · `n20b_lit_receiver.cy` · `n20c_lit_index.cy` · `n20e_idswap.cy`, rs13: 모두 'Cannot change ... while a call or a loop up the stack borrows ...' panic. `n20d_branch_field.cy`: 컴파일 오류 'An argument borrows `m.*` behind a reference through the value of an `if` or `switch` expression, ...'). `uses(&W{..}.p.xs)` · `uss(VS{..}.sp[..])` · `pickswap`은 다시 쓰지 않음 · 회귀 시험 확인(`src/test/memory/alias_lit_receiver_panic.cy`, `alias_scope_ref_swap_panic.cy`) |
| N-21(2026-12-11, O-17 리뷰) | (2026-12-11 고침, `project_compiler_limits.md`) 한 줄에 `+`를 300개 이상 이은 `x := 1 + 1 + ... + 3`이 출력 없이 segfault한다(종료 139). 200 · 250개는 정상이고, 변경 전 빌드도 같다. 발견 당시 Debug에서 segfault(139)했다. 이제 sema는 중첩 256단, 파서는 1000단을 넘으면 컴파일 오류를 낸다. 블록 깊이는 u14로, 실행 파일의 메인 스택은 64 MiB로 두었다 | 호스트 crash(컴파일러) | sema의 식 재귀가 네이티브 스택을 넘긴다(Debug 프레임이 큼). 체인 뒤의 파스 오류는 정상으로 보고된다. 호출하지 않는 함수 안의 체인도 139이고, `const` 초기값 경로는 통과한다. 괄호 400겹도 sema에서 넘치고, 3000겹은 parser에서도 넘친다 | 닫힘 | 실행 확인(`n21_chain300.cy`(`+` 399개): rs13 · dbg13 `400`. `n21_chain5000.cy` · `n21_paren3000.cy`: 'ParseError: The code nests too deeply. The parser can nest at most 1000 levels ...'. `n21_paren400.cy`: rs13 · dbg13 'CompileError: The code nests too deeply. Expressions and statements can nest at most 256 levels. ...'. 산술 체인이 256단에 걸리지 않는 것은 N-128의 반복 처리) · 회귀 시험 확인(`src/lib_test/compile.zig`의 N-21 시험, lib 시험 214개 통과) |
| N-22(2026-12-11, N-21 리뷰) | (2026-12-11 고침) `fn f(a ^^^...int)`의 컴파일 시간이 `^` 개수에 지수로 는다(Debug 14개 5 s · 16개 17 s · 18개 63 s, ReleaseSafe 24개 3.7 s, 30개 60 s 넘음). `[]` 990겹 타입도 Debug에서 40 s를 넘는다. `cyber fmt`는 즉시 끝나므로 sema 쪽이다. 이제 cte의 `.ref`가 자식을 한 번 평가하고 그 값으로 `Ref`를 펼친다. Debug에서 `^` 16개는 17 s에서 1.1 s(빈 스크립트와 같음)로 줄었고, 200개는 1.4 s(빈 스크립트보다 0.3 s 더 걸림)다. `[]`는 겹마다 약 35 ms로 선형이다. 별칭으로 따로 만든 100개도 같으므로 중첩의 병리가 아니라 `Slice` 인스턴스의 비용이다 | 성능 병리(컴파일 시간) | `cte.evalExprNoCheck`의 `.ref` 분기가 `^` 뒤를 `eval`로 검사한 뒤, `expand_template_ast`에 AST를 넘겨 다시 평가한다. 그래서 겹마다 두 배가 된다(투기적 재분석 계통 O) | 닫힘 | 실행 확인(`n22_ref18.cy` · `n22_ref200.cy`: rs13 0.01 ~ 0.02 s, dbg13 3.5 s · 5.3 s(같은 시각 dbg13의 한 줄 스크립트가 2 ~ 4 s). `n22_slice990.cy`: rs13 0.9 s) · 회귀 시험 확인(`src/lib_test/compile.zig`의 N-22 시험) |
| N-23(2026-12-11, N-22 리뷰) | (2026-12-11 고침) `fn float()`가 있는 모듈에서 `^float`만 'Expected child type. Cannot lift values during const evaluation.' 오류가 난다. `?float` · `[]float` · `&float`는 내장 타입으로 풀린다. 이제 `cte.evalTypeOperand`가 `^T` · `!T` · `E!T`의 피연산자에도 `builtinTypeOverFunc`를 적용한다. `!float` · `error!float`도 같은 결함이었다 | 컴파일러 결함(거절) | cte의 `.ref`가 자식을 `eval`(initInfer)로 평가해 `builtinTypeOverFunc` 보정을 받지 못한다. 다른 접두는 `resolveTemplateArgs` 경로를 탄다 | 닫힘 | 실행 확인(`n23_float_fn.cy`, rs13 · dbg13: `^float` · `!float` · `?float` · `[]float` · `&float` 매개변수가 모두 컴파일되고 `1`) · 회귀 시험 확인(`src/test/functions/func_named_like_type.cy`) |
| N-24(2026-12-11, N-22 리뷰) | (2026-12-11 고침, `project_compiler_limits.md`) 큰 값 타입이 컴파일러를 panic시킨다. `fn f(a [2][2]...int)` 16겹(값 512 KiB)이 `bc_emit.reserve_reg`(`bc_gen.zig:2954`)의 'integer does not fit in destination type'으로 호스트 panic을 낸다. 12겹은 정상이다. 발견 당시 Debug에서 호스트 panic이었다. 같은 계통으로 `[9000]int`의 `^` 승격(`gen_lift`), `[70000]int` 지역 변수, 큰 지역 변수 여럿의 'integer overflow'도 panic이었다. 이제 값 타입은 65535바이트(`sema_type.checkValueSize`), 함수 프레임은 65535슬롯(`bc_emit.reserve_reg_at`)을 넘으면 컴파일 오류다. 리뷰가 조용한 오답도 찾았다. 오프셋이 32768바이트 이상인 필드의 주소가 `add_i16`의 부호 확장 때문에 레코드 앞을 가리켰고, `const_64` + `add`로 고쳤다. bc_gen 오류에서는 파일 첫 줄의 trace를 없앴고, 임시 값 때문에 프레임 한도를 넘은 오류는 현재 식의 위치에 보고한다 | 호스트 crash(컴파일러) | 값 하나의 레지스터 슬롯 수에 한계 검사가 없다(`project_compiler_limits.md` 표에 없음) | 닫힘 | 실행 확인(`n24_arr16.cy`, rs13 · dbg13: 컴파일 오류 'The type `[2]...int` is too large: 65536 bytes. A value can be at most 65535 bytes. ...'. `n24_arr12.cy`는 정상. `n24b_big_local.cy`(`[70000]int`) · `n24c_lift.cy`(`[9000]int` 필드)도 같은 오류. `n24d_far_field.cy`(오프셋 40000의 필드 주소): `42` · `42`) · 회귀 시험 확인(`src/test/types/vector_too_large_error.cy`, `struct_too_large_error.cy`). 함수 프레임 65535슬롯 한도는 다시 돌리지 않음 |
| N-25(2026-12-11, N-23 리뷰) | (2026-12-11 고침) `fn float()`가 있는 모듈에서 매개변수 타입을 괄호로 감싼 `fn g(x (float))`가 컴파일러 panic 'TODO: .func_sym size'를 낸다(`genChunkInner`). `^(float)` · `?(float)` · `[](float)` · `!(float)`는 함수로 풀려 컴파일 오류가 난다. panic은 괄호와 무관하게 `fn g(x foo)`로도 났다. 이제 `builtinTypeOverFunc`가 괄호를 지난다. `deriveCtExprType2`에서는 해석된 함수 심볼을 `funcsym` 타입으로 바꾸던 분기를 지워, 언제나 'Can not derive type from `foo`. Found `func`.' 오류를 낸다 | 호스트 crash(컴파일러) · 거절 | `builtinTypeOverFunc`가 `.ident`만 보고 괄호 식을 지나지 않는다. 맨 괄호 타입은 함수 심볼을 타입으로 받아 bc_gen까지 간다 | 닫힘 | 실행 확인(`n25_paren_float.cy`, rs13 · dbg13: `fn g(x (float))`가 내장 타입으로 풀려 `2`. `n25b_func_as_type.cy`: 컴파일 오류 'Can not derive type from `foo`. Found `func`.') · 회귀 시험 확인(`src/test/functions/func_as_param_type_error.cy`) |
| N-26(같은 리뷰) | (2026-12-11 고침) `fn float()`를 오버로드한 모듈에서 값 자리의 `w := !float`이 문구 없이 'CompileError: AmbiguousSymbol'만 낸다. 원인은 `sema_expr.symbol2`가 문구 자리에 'AmbiguousSymbol'을 넣은 것이었다. 이제 오버로드된 이름을 값으로 쓰면 대상 함수 타입에 맞는 오버로드 하나를 고른다(`overloadForTarget`). 고를 수 없으면 이름, 개수, 대안을 적은 오류를 낸다 | 진단(문구 없음) | sema 경로가 `AmbiguousSymbol`을 보고하지 않고 그대로 올린다 | 닫힘 | 실행 확인(`n26_ambig.cy`, rs13: 컴파일 오류 '`float` names 2 overloaded functions and can not be used as a value without a function type. Write the type to pick one: ...') · 회귀 시험 확인(`src/test/functions/overload_func_value.cy`) |
| N-27(2026-12-11, N-25 리뷰) | (2026-12-11 고침) `docs/docs.md`의 예 `type IntMap[K Any, const HASH fnsym(K)->int]`가 'ParseError: Expected type specifier.' 오류를 낸다(0.5.10도 같음). 별칭 `type Fn1 = fnsym(int) -> int`를 거치면 동작한다. 발견 당시 0.5.10도 같은 ParseError를 냈다. 이제 `fnsym`은 타입 자리와 식 어디서나 `parseFuncSymType`으로 파싱한다. 곁에 함수 매개변수 · 반환 타입의 `fnsym`(별칭 포함)이 'TODO: .func_sym size' panic을 내던 것을 `sema_type.evalTypeInferMode`의 오류로 바꿨다. 문서 예제의 빠진 `struct:`와 널 포인터도 고쳤다. Fable 리뷰를 반영해 람다의 매개변수 · 반환에 온 `fnsym`도 오류로 막는다. 벡터의 원소, 결과(error union)의 payload, case payload에 온 크기 없는 타입은 `sema_type.requireSize`가 막는다. 남긴 것은 셋이다. 함수 타입 안의 `fn(Fn1) -> int`은 통과한다. `!Fn1`의 오류 위치가 core 안으로 나온다. 함수 템플릿 `fn k[T Any, const F fnsym(T) -> T]`는 앞선 매개변수를 찾지 못한다 | 파서 결함 · 문서 불일치 | const 템플릿 매개변수의 타입 자리에서 인라인 `fnsym(...)`을 파싱하지 않는다 | 닫힘 | 실행 확인(`n27_fnsym.cy`, rs13 · dbg13: `type IntMap[K Any, const HASH fnsym(K) -> int] struct:`가 컴파일되고 `62`. 남김 가운데 함수 템플릿 `fn k[T Any, const F fnsym(T) -> T]`는 0.5.13에도 'Could not find the symbol `T`.'(`n27b_fnsym_fn_tmpl.cy`). 나머지 남김 둘은 다시 돌리지 않음) · 회귀 시험 확인(`src/test/functions/funcsym_type.cy`) |
| N-28(2026-12-11, N-26 리뷰) | (2026-12-13 고침) `const FN fnsym(int) -> int` 템플릿 매개변수에 오버로드된 이름을 주면(`Foo[twice]`) 'Unsupported conversion to compile-time value: func' 오류가 난다. 오버로드가 없는 함수를 준 `Foo[one]`은 동작한다. 이제 대상이 함수 타입(`fnsym` 포함)이면 `cte.evalExpr2`가 `sema_expr.overloadForTarget`으로 고른다 | 진단 · 기능 결손 | 템플릿 인자는 `prefer_ct_sym` 경로라 오버로드 묶음을 그대로 cte에 넘긴다. 매개변수의 서명으로 고르는 `overloadForTarget` 규칙이 이 경로에 없다 | 닫힘 | 실행 확인(`n28_overload_targ.cy`, rs13 · dbg13: `Foo[twice]` `8`, `Foo[one]` `4`) · 회귀 시험 확인(`src/test/functions/overload_template_arg.cy`) |
| N-29(같은 리뷰) | (2026-12-13 고침) 함수 이름을 빌리면 오버로드 여부에 따라 문구가 다르고, `f := one`으로 쓰라는 기대한 안내도 없다. `&twice`(오버로드)는 'Expected value expression. Found a compile-time symbol.', `&one`은 'Cannot borrow a temporary value.'다. 이제 함수 이름의 `&` · `&&`는 모두 'Cannot borrow the function `one`. A function is already a value: `f := one`.' 오류다. 인자로 넘긴 `&one`이 `sema_alias.tempSlot`에서 내던 panic도 없어졌다 | 진단 | `&`의 피연산자 경로가 함수 심볼을 따로 다루지 않는다 | 닫힘 | 실행 확인(`n29_borrow_fn.cy`: 'Cannot borrow the function `one`. A function is already a value: `f := one`.', `n29b_borrow_fn_overload.cy`: 'Cannot exclusively borrow the function `twice`. ...') · 회귀 시험 확인(`src/test/functions/borrow_func_error.cy`, `borrow_overload_func_error.cy`) |
| N-30(2026-12-11, O-20 리뷰) | (2026-12-11 고침, 결정 `project_compiler_limits.md`, behavior `meta/ct_eval_memory_error` · `meta/ct_eval_alloc_error`) 컴파일 타임 평가의 메모리에 상한이 없다. `s = s + s`를 31번 되풀이하는 `const S = dbl(31)`이 RSS 7.4 GB를 쓰고, `heap.zig:916`의 `@intCast` panic 'integer does not fit in destination type'로 호스트가 abort한다(`cte.zig` `init_astr` 경유). `dbl(34)`는 36초가 걸린다. 발견 당시 Debug에서 RSS 7.4 GB를 쓴 뒤 호스트가 abort했다. 이제 컴파일러 힙의 allocator를 `Compiler.eval_account`로 감싼다. `Heap.reserve`는 컴파일 하나에 늘어난 살아 있는 바이트를 256 MiB에서, 할당 누계를 4 GiB에서 끊는다. 가장 안쪽의 cte 식은 이것을 'Compile-time evaluation uses too much memory. ...' · 'Compile-time evaluation allocates too much memory. ...' 컴파일 오류로 바꾼다(`cte.reportEvalMemory`) | 자원 제한 부재 · 호스트 crash(컴파일러) | O-20(컴파일 타임 평가의 자원 한도)의 단계 한도는 반복 · 호출 수만 세고 값의 크기는 보지 않는다. VM에는 메모리 한도가 있지만 cte 값은 그 밖에 있다 | 닫힘 | 실행 확인(`n30_ct_mem.cy`(`dbl(31)`), rs13: 0.1 s 안에 컴파일 오류 'Compile-time evaluation uses too much memory. A compile can hold at most 256 MiB of compile-time values at once. ...') · 회귀 시험 확인(`src/test/meta/ct_eval_memory_error.cy`, `ct_eval_alloc_error.cy`) |
| N-31(2026-12-11, O-20 보안 리뷰 · Fable 리뷰) | (2026-12-12 남은 두 꼴 고침) (2026-12-11 고침, 결정 `project_overload_exact_match.md`) 겹친 오버로드 호출의 분석 시간이 깊이에 지수로 는다. 후보가 셋인 `foo`의 `print(foo(foo(...foo(1)...)))`가 Debug에서 10겹 1.6초, 13겹 5초, 14겹 12초다(겹마다 약 2.4배). ct 평가가 없어도 그렇다. 발견 당시 Debug 14겹이 12초였다. 처음(2026-12-11)에는 안쪽 호출이 고른 오버로드를 가장 바깥 매칭 동안 `Chunk.overload_picked`에 기억하고, 그 하나만 다시 맞추게 했다. 14겹이 12초에서 0.6초로 줄었다. 이때 템플릿 후보가 섞인 집합(14겹 8초)과 오버로드 호출의 lambda 인자 안에 중첩한 호출(6겹 15.7초)이 남았다. 이 두 꼴은 2026-12-12에 고쳤다. 템플릿 후보가 섞인 집합도 기억하고, lambda는 노드와 서명의 사슬로 식별하며(`bodyId`), 맞은 단계도 기억한다. 템플릿 꼴은 30겹 1.4초, lambda 꼴은 12겹 1.9초가 됐다. 후보마다 다른 매개변수 타입을 받는 추론 lambda의 겹침은 남겼다(7겹 8.6초) | 자원 제한 부재 · 컴파일러 정지(DoS) | 모호성 프로브(`checkAmbiguousCallArgs`)가 인자를 미리 분석하고, 본 매칭(`tryRtOverload`)이 후보마다 인자를 다시 분석한다. 안쪽 호출도 같은 일을 하므로 겹마다 곱해진다. ct 단계는 `ct_eval_work`(4000000)가 묶지만 분석 횟수는 묶이지 않는다 | 닫힘 | 실행 확인(`n31_overload14.cy` · `n31_overload30.cy`(후보 셋, 14겹 · 30겹): rs13 0.01 s, dbg13 30겹 3.5 s(기본 시작 시간과 같음). 추론 lambda 겹침은 `n31_lambda9.cy`(후보 둘 `fn(int) -> int` · `fn(str) -> int`, 9겹)가 rs13 0.01 s, dbg13 4.7 s라 이 꼴로는 남김(7겹 8.6초)을 재현하지 못했다. 원래 재현 꼴은 미확인) · 회귀 시험 확인(`src/test/functions/call_overload_nested_deep.cy`) |
| N-32(2026-12-11, N-31 작업) | (2026-12-11 고침) 한 글자 문자열 리터럴을 인자로 주면 `int` · `str` 오버로드가 선언 순서로 갈린다. `fn foo(a int)`를 먼저 선언하면 `foo('a')`가 `int` 판(rune 97)을, `str`을 먼저 선언하면 `str` 판을 부른다. 매뉴얼("Function overloading")은 '한 글자 리터럴은 먼저 문자열'이라 `v['n']`이 `str` 키를 고른다고 적었다. 이제 정확 단계에서 문자열 리터럴은 정수 · raw 매개변수에 정확히 맞는 것으로 치지 않는다(`literal_fits_exact`, 정수 리터럴의 거울). 변환 단계와 모호성 프로브에서는 리터럴을 rune으로 받을 후보(`?T` · `!T` 안 포함, `literalRound`)를 뒤로 미룬다. `interchangeableSigs`는 `int` 대 `?str`도 면제한다. 곁에 `regex.Captures['y']` panic도 고쳤다. 괄호로 감싼 리터럴, 컴파일 타임 호출, 템플릿 후보가 섞인 집합은 남겼다(2026-12-31 N-312에서 템플릿이 추론하지 않는 자리로 넓힘) | 매뉴얼 불일치 · 선언 순서 의존 | 정확 단계가 리터럴을 rune으로도 정확히 맞는다고 보는 듯하다. 모호성 검사는 이 쌍을 `interchangeableSigs`로 면제하므로 오류도 나지 않는다 | 닫힘 | 실행 확인(`n32_rune_overload_a.cy` · `_b.cy`: 선언 순서와 무관하게 `str`. 남김인 괄호 리터럴 `foo(('a'))`는 0.5.13에도 `int` 먼저 선언이면 `int`(`n32c_paren_lit.cy`)) · 회귀 시험 확인(`src/test/functions/call_overload_literal.cy`) |
| N-33(2026-12-12, N-30 작업) | (2026-12-12 고침) 컴파일 타임 함수에서 `str` 타입 지역 변수의 메서드를 부르면 'Unsupported ct_var' 오류가 난다. `t := ''`, `t = s + s` 뒤의 `return t.len()`이 `const N = churn(3)`에서 컴파일 오류다. 변경 전 바이너리도 같다. 이제 `cte.evalCallExpr`의 메서드 호출이 `.ct_var` 수신자를 빌려 넘긴다. 인자는 callee로 복사되고, `&self`는 지역 변수를 바꾼다. 매개변수는 대입될 때 변수로 올리고(`funcParamSlot`), 메서드 수신자일 때 슬롯을 빌린다. `str` · `&str` 수신자는 `EvalStr`에 있는 메서드(`len` · `@index`)를 그쪽으로 부른다(`strRecvForCt`, `s[1]`도). 컴파일 타임 본문이 없는 함수는 'Inline eval: `str.upper` can not run at compile time.' 오류다. Fable 리뷰를 반영해, 대입의 우변이 캡처를 선언해 `ct_params`가 재해시되면 슬롯 포인터가 해제된 메모리를 가리키던 것도 고쳤다(지역 변수에도 있던 결함). 다음은 남겼다. 대입 타입 오류에서 우변이 샌다(N-35와 같은 경로). `str` 매개변수의 `==`는 'Unsupported str.', 필드 대입은 'Unsupported accessExpr.' 오류다. `str`의 다른 메서드(`upper` 등)는 컴파일 타임에 부르지 못한다. `s.len(1)`의 오류 문구에 `EvalStr`가 보인다. `type` · `fnsym` 매개변수는 `ct_var` 경로 여럿이 'TODO ct_var'라 변수로 올리지 않는다 | 기능 결손(거절) | cte의 메서드 호출 경로가 지역 변수(`ct_var`) 수신자를 다루지 않는 듯하다. 분석하지 않았다 | 닫힘 | 실행 확인(`n33_ct_var_method.cy`, rs13 · dbg13: `4`. 남김 가운데 `str` 매개변수의 `==`는 0.5.13에도 'Unsupported str.'(`n33b_ct_str_eq.cy`), `upper`는 'Inline eval: `str.upper` can not run at compile time.'(`n33c_ct_str_upper.cy`). 나머지 남김은 다시 돌리지 않음) · 회귀 시험 확인(`src/test/meta/ct_local_method.cy`) |
| N-34(2026-12-12, O-21 리뷰) | (2026-12-12 고침) choice 값의 `const`가 컴파일러를 panic시킨다. `const CM = Shape.mid(7)`은 'access of union field 'ct_value' while field 'value' is active'(`src/cte.zig:802`), choice 필드가 있는 struct `const CO = Outer{tag: 1, s: Shape.none}`은 'Unsupported: Shape .choice'를 낸다. 변경 전 바이너리도 같다. 이제 cte가 choice case 호출을 직접 만든다(`cte.callSymCt`, `heap.newChoice`). `copyValueTo` · `ct_inline.value`에 choice 분기를 더했고, `isConstExpandable` · `isConstEligible`이 choice · option을 받는다. `cunion` 상수와 변수 너머의 호출은 컴파일 오류다. ct 비교 `A == Shape.mid(7)`이 'Unsupported Shape.' 오류인 것, `.mid(8)`의 점 추론을 지원하지 않는 것, 타입보다 앞선 상수의 선언 순서는 남겼다 | 컴파일러 결함(panic · 거절) | cte의 choice 값 표현이 struct · option 경로를 따르지 않는 듯하다. 분석하지 않았다 | 닫힘 | 실행 확인(`n34_choice_const.cy`, rs13 · dbg13: `7` · `1`. 남김인 ct 비교 `A == Shape.mid(7)`은 0.5.13에도 'Unsupported Shape.'(`n34b_ct_choice_cmp.cy`)) · 회귀 시험 확인(`src/test/types/choice_const.cy`) |
| N-35(2026-12-12, N-34 작업) | (2026-12-12 고침) 컴파일 타임 값에서 문자열 리터럴이 `?str` 자리에 맞지 않는다. `type P: s ?str` 뒤의 `const X = P{s: 'o'}`(choice payload `Shape.opt('o')`도)가 'Expected type `?str`. Found `EvalStr`.' 컴파일 오류다. 그 오류 경로에서 리터럴 1바이트가 샌다(`leaked`). 변경 전 바이너리도 같다. 이제 `cte.evalFitTarget`의 옵션 분기가 자식 타입으로 재귀해 맞춘 값을 `newSome`으로 감싼다. `evalExpr2`의 타입 오류 경로와 trait 오류 경로는 `res_val`을 해제하고, `.ct_var` 결과의 복사본도 해제한다. Fable 리뷰가 오버로드 회귀(`?str` 판이 `str` 판을 가로챔)를 찾아 두 곳에서 막았다. 컴파일 타임 호출의 정확 단계는 인자를 옵션으로 감싸지 않고, 문자열 리터럴을 rune으로 보지 않는다(`ct_exact_arg`). 런타임의 정확 단계는 옵션이 아닌 const를 `?T`에 주는 것을 거절한다. 재리뷰도 반영했다. 정확 단계의 표시가 고른 후보의 본문 평가로 새던 것을 막고, 컴파일 타임의 일반 단계에도 rune 라운드를 두었다. 뒤 후보의 서명이 그 상수를 쓰면 순환이 생기던 것은 후보를 순서대로 resolve해 막았다. 맞지 않은 후보의 step은 되돌린다. 남긴 것은 둘이다. `??str` · `?str` 둘 다 감쌀 때는 선언 순서로 갈린다. `const A ?float = 3`은 여전히 'Expected type `?float`. Found `int`.' 오류다 | 기능 결손(거절) · 누수 | `cte.evalCheck`가 `EvalStr`을 옵션으로 감싸는 변환(`evalFitTarget`)을 거치지 않는 듯하다. 분석하지 않았다 | 닫힘 | 실행 확인(`n35_ct_optstr.cy`, rs13 · dbg13: `o`, 누수 보고 없음. 남김 `const A ?float = 3`은 0.5.13에도 'Expected type `?float`. Found `int`.'(`n35b_optfloat.cy`)) · 회귀 시험 확인(`src/test/meta/ct_overload_option.cy`) |
| N-36(2026-12-12, N-33 리뷰) | (2026-12-12 고침, behavior `meta/ct_scope_temp_recv`) 컴파일 타임에 임시 수신자의 메서드가 돌려준 borrow가 해제된 값을 가리킨다. `fn (scope &P) me() -> scope &P` 뒤의 `P{x: 5, s: 'abc'}.me().x`가 컴파일 타임에 0, 런타임에 5다. 변경 전 바이너리도 같다. 이제 `scope` 수신자 메서드(오버로드 중 하나라도)를 부른 임시 수신자는 호출 뒤 바로 해제하지 않고 `Compiler.ct_temps`에 둔다. 해제는 그 문장이 끝날 때(`cte.evalStmts`) 하고, 문장 밖이면 컴파일이 끝날 때 한다. 필드 · 메서드 · 인자 · `.*` · 반복문 안에서 런타임과 같다. Fable 리뷰가 찾은 같은 결함도 고쳤다. `scope` 연산자 메서드의 왼쪽(`(mk(5) + 1).x`)과 `scope` `@index`의 수신자(`W{p: mk(5)}[0].x`)다 | 컴파일 타임 · 런타임 결과 불일치(해제 후 사용) | `cte.evalCallExpr`의 `.value` 수신자는 호출 뒤 `defer deinitExpr`로 해제되는데, 결과 borrow가 그 임시 값을 가리킨다. 분석하지 않았다 | 닫힘 | 실행 확인(`n36_ct_scope_temp.cy`, rs13 · dbg13: 컴파일 타임 · 런타임 모두 `5`) · 회귀 시험 확인(`src/test/meta/ct_scope_temp_recv.cy`) |
| N-37(2026-12-12, N-33 리뷰) | (2026-12-12 고침) `&&self` 메서드를 컴파일 타임에 부르면 컴파일러가 panic한다. `fn (&&P) reset()`의 `P{...}.reset()`(지역 변수 수신자도)이 `heap_value.zig:220`에서 'Unsupported: ExBorrow .ex_borrow'를 낸다. managed 필드가 있는 타입은 `&P`로 `self.* =`를 쓰지 못하므로, 그런 지역 변수를 메서드로 바꾸는 길이 모두 막힌다. 변경 전 바이너리도 같다. `sema_func.matchPreArgCt`의 수신자 분기는 맞지 않으면 `out_match = false` 뒤 함수 끝으로 흘러, `true`와 정의되지 않은 값을 돌려줬다. 이제 바로 돌아가고, `&&T` 매개변수는 `&T`처럼 box 포인터를 받는다. `heap_value`의 복사 · 해제와 cte의 필드 접근은 `.ex_borrow`를 `.borrow`처럼 다룬다. Fable 리뷰를 반영한 것은 셋이다. 필드 · 원소 수신자는 그 자리를 빌린다(`evalRecvPlace`, 복사본을 바꿔 ct 1 · 런타임 9이던 것). `const` 초기식의 상수 수신자에 `&&` 메서드를 부르면 런타임의 문구로 오류를 낸다(`checkExBorrowConstRecv`). `&&T → &T` · `&T → T` 수신자 강등을 받는다. 재리뷰를 반영한 것도 셋이다. place인지를 인덱스를 평가하지 않고 먼저 판정한다(`placeType`, `a[c.inc()].x.fmt()`가 `inc`를 두 번 부르던 것). 모듈로 한정한 상수(`m.K.bump()`)와 괄호 수신자의 문구를 고쳤다. `copyValueTo`의 borrow 필드 panic을 고쳤다. 남긴 것은 필드 대입 `self.x = n`('Unsupported accessExpr.'), 박스가 아닌 값(enum)의 `&` 수신자, 최상위 `const`의 ct 오버로드다. 마지막 것은 모호성 검사가 없어, `fn (P) dup()` · `fn (&&P) dup()`에서 먼저 선언된 쪽을 고른다 | 컴파일러 결함(panic) | 컴파일 타임 값 복사가 `ExBorrow` 타입을 다루지 않는다. 분석하지 않았다 | 닫힘 | 실행 확인(`n37_ct_exborrow.cy`(지역 변수 수신자의 `&&P` `reset()`을 `const`로), rs13 · dbg13: `0`) · 회귀 시험 확인(`src/test/meta/ct_ex_borrow_method.cy`). 남김 셋은 다시 돌리지 않음 |
| N-38(2026-12-12, N-37 리뷰) | (2026-12-12 고침, `project_eval_order.md`) 런타임의 이항 식이 왼쪽의 필드를 오른쪽 `&&self` 호출 뒤에 읽는다. `k.x + k.bump()`(`bump`가 `x`를 1 올림)가 런타임에 8, 컴파일 타임에 7이다. `a := k.x` 뒤의 `a + k.bump()`는 런타임에도 7이다. 이제 왼쪽 피연산자, 리터럴 원소, 범위 시작의 자리를 바꿀 수 있는 호출이 뒤 피연산자에 있으면, 그 자리를 숨은 지역 변수 `_seq`로 먼저 읽는다(`sema_move.seqSettle` · `seqMayChange`). 지역 변수를 읽는 `n + inc(&n)`, 다른 지역 변수가 쥔 borrow, borrow 뒤의 `p.*` · `self.x`, `[]int{n, inc(&n)}`, `for` 범위 시작, `with Ops` newtype도 같은 결함이었다. 복합 대입 좌변의 키가 지역 변수인 `xs[i] += inc(&i)`는 남겼다 | 평가 순서 불일치 | 왼쪽 필드 접근이 값으로 읽히지 않고 자리(place)로 남아 오른쪽 호출 뒤에 읽히는 듯하다. 분석하지 않았다 | 닫힘 | 실행 확인(`n38_eval_order.cy`, rs13 · dbg13: `k.x + k.bump()` `7`, `n + inc(&&n)` `7`, `[]int{n, inc(&&n)}` `{8, 0}`. 남김이던 `xs[i] += inc(&&i)`는 0.5.13에서 키를 먼저 읽어 `{11, 2, 3}`(`n38b_compound_key.cy`, N-57 · N-79의 대입 순서 변경)) · 회귀 시험 확인(`src/test/functions/eval_order_place.cy`) |
| N-39(2026-12-12, N-38 작업) | (2026-12-12 고침, 사용자 결정 "배타성 오류", `project_eval_order.md`) 메서드 수신자는 인자가 borrow를 거쳐 바꾼 뒤의 값을 본다. `v.add(mutv(&v))`(`&self` 수신자)가 8이고, `st + put(&&st)`(`str`의 `` `+` ``는 `&self` 연산자 메서드)가 `'zzb'`다. 수신자의 공유 borrow가 대기하는 동안 같은 지역 변수의 `&&` borrow를 인자로 넘기는 것도 오류가 아니다. 이제 바깥 호출의 수신자나 앞 인자가 빌린 자리를 뒤 인자 안에서 `&&`로 빌리면 컴파일 오류다(`sema_borrow.checkOuterHeld`, `self`를 거친 borrow 포함). 읽기만 하는 안쪽 호출, 다른 필드, `&&self` 수신자, 인덱스 대입 · 원소 수신자는 허용한다. Fable 리뷰를 반영했다 | 별칭 배타성 · 평가 순서 | 수신자는 `address_of`로 넘어가 호출 시점에 읽힌다. 값 피연산자처럼 미리 읽을지(연산자 메서드만이라도), 배타성 오류로 막을지 정해야 한다 | 닫힘 | 실행 확인(`n39_outer_held.cy` · `n39b_str_plus.cy`, rs13: 컴파일 오류 'Cannot borrow `v` exclusively while the receiver `v` is still borrowed in this expression: it would see the change. Assign the inner call to a local first.') · 회귀 시험 확인(`src/test/memory/nested_ex_borrow_receiver_error.cy`) |
| N-40(2026-12-12, N-36 작업) | (2026-12-12 고침) 컴파일 타임 함수의 본문에서 `&`를 붙인 임시 구조체를 인자로 주면 'Expected type `Any`. Found `P`.' 오류가 난다. `fn id(scope p &P) -> scope &P` 뒤에 `const B = g1()`이 부르는 `return id(&P{x: 3, s: 'abc'}).x`가 그렇다. 런타임은 3이다. 임시 리스트 리터럴 인자(`first({4, 5})`)는 'Unsupported compile-time expression: `init_lit`' 오류다. 발견 당시 변경 전 바이너리도 같았다. 이제 cte의 `&` · `&&`는 대상이 borrow 타입이거나 피연산자가 지역 변수 · 매개변수 · 리터럴 · 자리면 borrow 값을 만든다(`evalBorrowValue`). 임시 값은 `Compiler.ct_temps`에 따로 할당한 칸에 문장 끝까지 둔다. span 리터럴은 임시 벡터를 빌리고(`initSpanLit`), span 인덱싱은 cte가 직접 한다(`ctSpanElemPtr`). 상수의 `&&K`는 런타임의 문구로 오류를 낸다 | 진단 · 기능 결손 | cte의 `&` 피연산자가 임시 값을 빌리지 못한다. 분석하지 않았다 | 닫힘 | 실행 확인(`n40_ct_borrow_temp.cy`, rs13 · dbg13: `id(&P{...}).x`가 `3`, span 매개변수의 `first({4, 5})`가 `4`. 매개변수가 `[]int`면 'Expected eval eligible type, found `[]int`.') · 회귀 시험 확인(`src/test/meta/ct_borrow_arg.cy`) |
| N-41(2026-12-12, N-40 보안 리뷰) | (2026-12-13 고침) 컴파일 타임 평가가 정수로 만든 `Ptr[T]`를 역참조하면 컴파일러가 segfault한다. `p := as[Ptr[int]] 4096` 뒤 `return p.*`를 `const A = peek()`로 부르면 'Segmentation fault at address 0x1000'이 난다. 런타임이라면 그 프로그램의 메모리지만, 컴파일 타임은 컴파일러(임베딩 호스트)의 메모리다. 발견 당시 컴파일러가 segfault했다(N-40 전 바이너리도 같음). 이제 cte의 `.deref` 읽기 · 대입, `@index_addr` 결과, `Ptr[RawBuffer]` 인덱싱이 `ctRefBytes`를 거친다. `Ptr`은 컴파일 타임 host 함수(`EvalBuffer.@index_addr`)가 만든 것만 읽는다. 나머지는 'Cannot dereference `Ptr[int]` at compile time.' 오류고, null도 오류다. `&T` · `&&T` 메서드의 `Ptr` 수신자(`sema_func.matchPreArgCt`)도 같은 오류다. 컴파일 타임 본문이 `deny_raw_ptrs` 검사를 건너뛰던 것도 고쳐, `cte.evalExpr2`가 검사한다. 곁에 `Ptr + 음수`의 `@intCast` panic도 고쳤다 | 메모리 안전 · 컴파일러 정지 | cte의 `.deref`가 포인터 값을 그대로 읽는다. 컴파일러가 만든 할당인지는 확인하지 않는다 | 닫힘 | 실행 확인(`n41_ct_ptr.cy`, rs13: 컴파일 오류 'Cannot dereference `Ptr[int]` at compile time.') · 회귀 시험 확인(`src/test/meta/ct_ptr_deref_error.cy`, `src/lib_test/compile.zig`의 N-41 시험). `deny_raw_ptrs` 쪽은 lib 시험으로만 확인 |
| N-42(2026-12-13, N-16 리뷰) | (2026-12-13 고침, `project_alias_exclusivity.md` 끝 절) `scope` 함수가 다른 `^` 너머의 borrow를 지역 변수의 흐름을 거쳐 돌려준다(재현 `/private/tmp/claude-501/s/537490130627/scratchpad/review/`). 발견 당시 'Retaining untracked heap object', 134였다(두 플랫폼). 꼴은 분기 값(`return if (c) x else &hr.xs[0]`, `switch` 식 캡처), `o ?else &hr.xs[0]` · `o !else ...` 기본값, borrow의 borrow(`pp := &r; return pp.*`, `bb := &b; return bb.p`), 변환 옵션(`o := ?&str(x); return o.?`), 다중 대입 복사(`y, k := r, 1`), 벡터 리터럴 원소(`[2]&str{&hr.next.?.xs[0], ...}[0]`)다. 안전 쪽 오탐도 있다. 재대입한 지역 변수(`y = &hr.xs[0]`)에도 깊은 표시가 남는다. 이제 borrow 검사기의 전파에 깊은 비트 `Local.borrow_deep` · `BorrowOwner.deep`과 `sema_alias.valueDeep`을 둔다. 재현 18개가 모두 컴파일 오류가 됐고, 재대입 오탐도 닫혔다. `alias_deep_locals` · `AliasHold.deep`은 걷어냈다 | 건전성 구멍 · use-after-free | `deepRef`가 꼴별로 대조하므로 지역 변수의 흐름을 다 따라가지 못한다. 후보는 borrow 검사기의 loan · owner 전파에 "다른 `^`를 지남" 비트를 얹는 것이다 | 닫힘 | 실행 확인(회귀 시험 일곱(`src/test/memory/scope_return_deep_if_error.cy` · `_borrow_of_borrow_error` · `_vector_error` · `_option_conv_error` · `_result_else_error` · `_switch_capture_error` · `_loop_error`)을 rs13으로 직접 돌려 모두 'Can not return a borrow of a place behind ...' 꼴 컴파일 오류. 첫 홉 borrow의 borrow를 돌려주는 `n42b_deep_bb.cy`는 호출자 쪽 panic 'Cannot change `h2.xs` while a local borrows `h`, ...'). 옛 재현 18개는 남아 있지 않음 · 회귀 시험 확인(같은 파일들, 모두 등록) |
| N-43(2026-12-13, N-16 리뷰) | (2026-12-13 일부 고침. 2026-12-13 세션 1 고침, `project_alias_exclusivity.md` 끝 절. 2026-12-23 나머지 고침, `project_alias_exclusivity.md` 'trait 객체 span의 순회' 절. N-47 · N-48은 따로 닫힘) `scope` 호출의 결과를 거친 borrow에 표시가 없는 꼴이 셋 있다. 호출 결과 span의 원소 borrow를 지역 변수에 담는 것(`r := &hh.items()[0]`, `hh ^H3`, trait 객체 `&d.items()[0]`도), trait 메서드가 돌려준 span의 `for`(`for d.items() \|x\|`, 루프 표시 없음), 변환 옵션에 담은 trait 결과(`o := ?&str(d.fst())`)다. 발견 당시 'Retaining untracked heap object', 134였다. 처음에는 숨은 `_temp`가 담은 `scope` 호출을 `Chunk.alias_temp_src`로 되짚고, `?T(...)` 변환과 옵션 리터럴 안을 보게 했다(리뷰 재현 `scratchpad/review43/`). 세션 1에서는 분기 값 안의 `&hh.items()[0]`, `&hh.fst().*` · `&hh.efst().name`, `hh.elems()[0].tags.span()`, 값 타입 전역 변수의 `&G.items()[0]` · `?&str(G.fst())`, 전역 리스트를 빌린 분기 값 · 구조체 리터럴을 지역 변수에 담는 것, `if` · `while` 조건의 오탐을 고쳤다. 2026-12-23에는 trait span의 `for`를 객체 헤더의 타입 크기로 표시하게 했다 | 건전성 구멍 · use-after-free | 원소 주소가 숨은 지역 변수를 거치므로 `collectPlaces`가 호출을 보지 못한다. trait 호출은 대상의 크기를 모른다 | 부분(0.5.14 뒤 고침) | 실행 확인(`n43_call_span_elem.cy`: panic 'Cannot change `h2.xs` while a local borrows `hh`, ...'. `n43c_trait_option_conv.cy`: 컴파일 오류 'A method of the trait object `d` returns a borrow, which a local or a call that can change the object can not keep: ...'. 구체 타입의 순회 `n43d_concrete_span_for.cy`도 panic으로 잡힌다. 남은 trait span `for`는 0.5.13에도 use-after-free다: `n43b_trait_span_for.cy`가 rs13에서 `30` 뒤 'Segmentation fault at address 0xaaaaaaaaaaaaaaa6', 종료 134, dbg13 · f3dd45bc Debug는 'Retaining untracked heap object'. `project_alias_exclusivity.md`가 한계로 두고 `docs.md` trait 절에 적었다) · 회귀 시험 확인(`src/test/memory/alias_trait_span_elem_error.cy`, `alias_trait_option_conv_error.cy`, `alias_scope_call_field_panic.cy`) |
| N-44(2026-12-13, N-16 작업) | (2026-12-13 고침: `lastNamingStmt`가 함수 · 타입 선언 문장을 건너뜀) 뒤에 선언한 최상위 함수의 본문에 같은 이름의 지역 변수가 있으면(`fn later(): r := 5`) 맞는 프로그램이 panic한다. main의 지역 변수 `r`이 담은 borrow의 표시가 그 함수까지 이어진다. 그래서 `r`을 마지막으로 쓴 뒤의 `h2.xs = {7}`가 'Cannot change `h2.xs` while a local borrows `h`, ...'로 panic한다. 발견 당시 panic, 종료 1이었다 | 맞는 프로그램 거부(실행 시간) | main 지역 변수의 마지막 사용을 이름으로 찾으면서 최상위 함수의 본문까지 본다(추정) | 닫힘 | 실행 확인(`n44_later_decl.cy`, rs13 · dbg13: `1` · `7` · `5`, panic 없음) · 회귀 시험 확인(`src/test/memory/alias_local_later_decl.cy`) |
| N-45(2026-12-13, N-43 리뷰) | (2026-12-13 고침) 호출 결과 span의 원소 borrow가 컴파일 타임 borrow 검사도 지나간다(`^T` 없음). `xs := {...}; r := &xs.span()[0]; xs = {'zz'}; print(r.*)`, `r := &h.items()[0]; h.xs = {...}`(`h` 값 지역 변수), `&h.elems()[0].name`이 그렇다. `r := h.items()` · `?&str(h.fst())`는 'Expected exclusive access'로 거절된다. 발견 당시 'Retaining untracked heap object', 134였다. 이제 `Span.@index_addr`의 `Ptr[T]` 결과에 span 수신자의 `parent_local`을 잇는다. `sp := xs.span(); r := &sp[0]`도 같은 구멍이었다 | 건전성 구멍 · use-after-free | 실제 원인은 `Span.@index_addr`가 주인 없는 `Ptr[T]`를 돌려주는 것이다. 처음에는 `_temp`를 원인으로 보았다. `@index_addr`에 `&span`을 넘기려고 호출 결과를 식이 끝날 때까지 사는 `_temp`에 담으므로(`sema_move.semaEnsureAddressable`), 원소 borrow가 원래 주인이 아니라 곧 사라지는 `_temp`에 걸린다. 그러나 `_temp`에 `bindBorrowLocal`을 거는 것만으로는 닫히지 않았다(시도) | 닫힘 | 실행 확인(`n45_span_elem.cy` · `n45b_span_local_elem.cy`, rs13: 컴파일 오류 'Expected exclusive access. There is another active borrow to `xs`.') · 회귀 시험 확인(`src/test/memory/borrow_span_elem_error.cy`, `borrow_span_call_elem_error.cy`) |
| N-46(2026-12-13, N-42 리뷰) | (2026-12-13 고침, `project_borrow_model.md` 끝 절) `scope` 함수가 루프 back-edge를 거쳐 프레임 지역 변수의 borrow를 돌려준다. 루프 앞에 선언한 `q` · `t`에서 `for 0..2 \|i\|: q = t; t = &s` 뒤에 `return q`를 하면 그렇다(`s`는 함수 지역 변수). 단일 패스는 다음 반복의 `q = t`를 보지 못하므로, 이 코드가 owner 검사('Expected to return a borrow from the same scope as `hr`.')를 지나간다(재현 `scratchpad/review_n42/y_frame_loop.cy`). 발견 당시 'Retaining untracked heap object', 134였다. 이제 `sema_borrow.checkLoopOwners`가 루프 앞 지역 변수를 본다. 그 지역 변수가 루프 안에서 전에 없던 주인 · 필드의 borrow를 받고, 루프에 그 지역 변수의 이름이 또 나오거나 새 주인의 이름이 대입 밖에 나오면 컴파일 오류다. 루프가 빌린 iterable은 예외다. 일반 함수의 use-after-free(`q = t; t = &s2[0]` 뒤 `s2 = {...}`)도 같은 구멍이었다 | 건전성 구멍 · use-after-free | owner · loan 전파가 루프 back-edge를 한 번만 본다. N-42의 깊은 비트는 루프 안에서 바깥 지역 변수가 처음 깊어지면 오류로 막았다(`checkLoopDeep`). owner도 같은 꼴(루프 앞 지역 변수가 루프 안에서 더 짧은 owner를 받음)을 막거나 고정점까지 전파해야 한다 | 닫힘 | 실행 확인(`ex/10n/n46_loop_backedge.cy`: '`t` gets a borrow of `s` in this loop that it did not hold when the loop began, …' 컴파일 오류. 시험 `memory/borrow_loop_gain_*_error.cy` 넷을 직접 돌려 같은 오류) · 회귀 시험 확인 |
| N-47(2026-12-13, N-43 세션 1 리뷰) | (2026-12-13 세션 2 고침. 남은 꼴은 N-50) 전역 리스트나 맵 안을 빌린 값이 지역 변수의 바인딩 검사(`checkBindBorrow`)를 거치지 않는 자리가 있었다. 하나는 unwrap 캡처다. `if ?&str(&G.xs[0]) \|v\|: G.xs = {}; print(v.*)`가 그렇고, 분기 값으로 감싼 꼴도 같다. 다른 하나는 분기 값을 넘기는 호출 인자다. `take(if (c) &G.xs[0] else &G.xs[1])`에서 callee가 `G.xs = {}`를 실행하는 꼴이다. 분기가 아닌 `take(&G.xs[0])`은 실행 시간 panic으로 잡힌다. 고친 뒤에는 unwrap 캡처는 `semaCaptureUnwrap`이, 호출 인자는 `markCallArgs`의 `borrowsIntoGlobalBufferByLocal`이 컴파일 오류로 막는다. 덤으로 `take(G.get_or_put(k, v))`도 막힌다. 재현 `scratchpad/review_s1/g18.cy` · `g19.cy` · `x23.cy`. 발견 당시: 'Retaining untracked heap object', 134 | 건전성 구멍 · use-after-free | 전역 버퍼 규칙이 지역 변수의 선언과 대입(`checkBindBorrow`)에만 걸린다. 호출 인자 표시는 분기 값 안의 전역 자리를 보지 않는다 | 닫힘 | 실행 확인(시험 `core/global_capture_buffer_error.cy` · `global_capture_branch_buffer_error.cy` · `global_branch_arg_buffer_error.cy` · `global_take_res_arg_error.cy`를 직접 돌림: '… borrows into a list or a map that a global holds …' 컴파일 오류) · 회귀 시험 확인 |
| N-48(2026-12-13, N-43 세션 1 리뷰) | (2026-12-13 세션 2 고침. 남은 꼴은 N-49) 분기 값이 `scope` 호출의 span이면, 그 원소를 빌리거나 그 span을 순회하는 것을 검사가 놓쳤다. 원소 쪽은 `r := &(if (c) hh.items() else hh.items())[0]` 뒤에 `h2.xs = {...}`를 실행하는 꼴이다. 순회 쪽은 `for (if (c) hh.items() else hh.items()) \|it\|: h2.xs = {}`이고, 전역 변수의 `G.items()`도 같다. 고친 뒤에는 원소의 경우 `keptPlaces`가 앵커 없는 자리를 버린 다음 분기 항목으로 되돌아간다. 순회는 `markLoopBranches`가 표시한다. 재현 `scratchpad/review_s1/s12.cy` · `h05.cy` · `g29.cy`. 발견 당시: 'Retaining untracked heap object', 134 | 건전성 구멍 · use-after-free | 원소 borrow와 루프의 표시가, 분기 결과를 담은 숨은 지역 변수 너머의 `scope` 호출을 보지 않는다(`tempCallUnder`는 `alias_temp_src`만) | 닫힘 | 실행 확인(시험 `memory/alias_branch_span_elem_panic.cy` · `alias_branch_span_loop_panic.cy` · `alias_global_branch_loop_panic.cy`를 직접 돌림: 'Cannot change `h2.xs` while … borrows `hh`, which shares its memory …' panic) · 회귀 시험 확인 |
| N-49(2026-12-13, N-47 · N-48 세션 2 리뷰) | (2026-12-13 세션 2 고침. 남은 꼴: 구조체 리터럴 분기의 필드 `f15`) 루프가 도는 동안 iterable의 주인을 바꿔도 검사가 놓치는 꼴이 두 부류 있었다. 하나는 iterable이 분기 결과 지역 변수 자체가 아닌 꼴이다(`for (if (c) hh.items() else ...)[0..] \|it\|`, `.span()`, `.?`, `Wp{s: if ...}.s`, `(if (c) hh.elems() else ...)[0].tags`). 다른 하나는 iterable이 전역 리스트나 맵의 원소를 거친 꼴이다(`for M['a'].span() \|it\|: M = {}`, `for L[0].tags.span()`, `for M.get_or_put(k, {}) \|it\|`). 이쪽은 분기로 감싼 꼴도 같다. 고친 뒤에는 `readsBranchResult`, `globalOfPlace`, `for` 머리의 `globalBufferRoot`가 이 꼴들을 본다. 재현 `scratchpad/review_s2/e03` ~ `f15`, `e14`, `i01` ~ `i09`. 발견 당시: 'Retaining untracked heap object', 134 | 건전성 구멍 · use-after-free | `markLoopBranches`는 iterable이 `.local`일 때만 보고, `fieldsOfGlobal`은 필드 경로만 본다. `for` 머리에는 전역 버퍼 규칙이 없다 | 닫힘 | 실행 확인(시험 `core/global_take_res_loop_error.cy` 컴파일 오류, `memory/alias_branch_span_path_loop_panic.cy` · `alias_global_map_span_loop_panic.cy` panic, `alias_global_loop_place.cy` 통과) · 회귀 시험 확인. 남은 꼴 `f15`(구조체 리터럴 분기의 필드)는 재현 파일이 없어 다시 보지 못함 |
| N-50(2026-12-13, N-47 · N-48 세션 2 리뷰) | (2026-12-13 세션 2 고침. 남은 꼴: 옵션 분기의 `.?` 원소 인자 `k09`) 분기 값이 전역 자리 자체(`&G.xs`)이거나 전역 변수의 `scope` 호출이 준 span이고, 그 뒤에 원소나 경로가 붙으면 검사가 놓쳤다. 지역 변수에 담는 꼴은 `r := &(if (c) G.items() else G.items())[0]` 뒤에 `G.xs = {}`를 실행하는 것이다. 분기가 `&G.xs`, `G.xs.span()`, `?else`, `M['a'].span()`이어도 같고, `W{p: &(if ...)[0]}`도 같다. unwrap 캡처 `if ?&str(&(if ...)[0]) \|v\|`와 인자 `take(&(if (c) &G.xs else &G.xs)[0])`도 놓쳤다. 고친 뒤에는 `_temp` 사본을 되짚고, 전역 자리를 빌린 분기 결과를 `Chunk.global_place_res`에 올린다. 재현 `review_s2/h17`, `j01` ~ `j08`, `i12`, `k02` ~ `k09`. 발견 당시: 'Retaining untracked heap object', 134 | 건전성 구멍 · use-after-free | 분기 결과의 사본 `_temp`를 `borrowsIntoGlobalBuffer`가 원래 선언까지 되짚지 않는다. 전역 자리를 빌린 분기 결과는 `global_take_res`에 오르지 않는다 | 닫힘 | 실행 확인(시험 `core/global_branch_span_elem_error.cy` · `global_branch_place_arg_error.cy`를 직접 돌림: 컴파일 오류) · 회귀 시험 확인 |
| N-51(2026-12-13, N-47 · N-48 세션 2 리뷰) | (2026-12-13 세션 2 고침) 전역 변수의 borrow를 지역 변수에 담은 뒤 그 안의 버퍼를 빌리면 검사가 놓쳤다. 호출에서는 `gg := &G; take(&gg.xs[0])`의 callee가 `G.xs = {}`를 실행하는 꼴이다. 호출이 없으면 `gg := &G; r := &gg.xs[0]; G.xs = {}; print(r.*)`이다. 고친 뒤에는 `keptAnchor`가 메모리를 관리하는 전역 자리도 앵커로 삼는다. 재현 `review_s2/d01` · `d02` · `c11`. 발견 당시: 'Retaining untracked heap object', 134 | 건전성 구멍 · use-after-free | 지역 변수 `gg`의 주인이 전역 변수라 borrow 검사기도 실행 시간 표시도 보지 않는다 | 닫힘 | 실행 확인(시험 `memory/alias_global_local_borrow_panic.cy` · `alias_global_vector_local_panic.cy`를 직접 돌림: 'Cannot change `G.xs` while a local borrows `G`, …' panic) · 회귀 시험 확인 |
| N-52(2026-12-13, N-49 ~ N-51 재리뷰) | (2026-12-13 세션 3 고침) 표시된 전역 리스트의 원소를 통째로 대입하면 검사가 놓쳤다. `r := &G.es[0].tags[0]` 같은 borrow의 표시가 있거나, 호출이나 `for ... \|&t\|`가 `G.es[0]`을 빌린 동안 `G.es[0] = E{...}`를 실행하는 꼴이다. `G.es[0].tags = {}`와 `G.es.remove(0)`은 panic으로 잡힌다. 고친 뒤에는 `@set_index` 경로도 `checkWrite`로 컨테이너의 표시를 본다. 재현 `scratchpad/review_s3/k01` · `k03` · `j15`. 발견 당시: 'Retaining untracked heap object', 134 | 건전성 구멍 · use-after-free | 리스트 원소를 통째로 대입할 때 쓰기 쪽의 표시 검사가 없다 | 닫힘 | 실행 확인(시험 `memory/alias_global_elem_set_panic.cy` · `alias_global_elem_set_loop_panic.cy` panic, `alias_ref_list_elem_set.cy` 통과) · 회귀 시험 확인 |
| N-53(2026-12-13, N-49 ~ N-51 재리뷰) | (2026-12-13 세션 3 고침. 남은 오탐: 다시 묶은 지역 변수의 캡처 거부) 전역 자리를 빌린 값이 검사를 피해 흐르는 길이 더 있었다. 분기 값을 지역 변수에 묶는 꼴(`gg := if (c) &G else &G`, `o ?else &G`), 다중 선언(`gg, n := &G, 1`), 분기가 빌린 전역 자리를 borrow로 순회하는 꼴(`for (if (c) &G.xs else &G.xs) \|&x\|`)이 있다. 인자로 넘긴 중첩 분기(`(if (c) (if (d) &G else &G) else &loc).xs[0]`)와 옵션 분기의 `.?`(`take(&(if (c) ?&H(&G) else none).?.xs[0])`)도 있다. 옵션 분기는 N-50의 `k09`와 뿌리가 같다. 클로저가 캡처한 `gg`와 out 매개변수(`setp(&&w, &G)` 뒤 `w.p`)도 놓쳤다. 고친 방법은 이렇다. 전역 자리의 borrow를 `Chunk.alias_global_created`에 따로 적고, `keptPlaces`와 `markLoopBranches`가 그것을 줍는다. `readsBranchResult`는 `global_place_res`를, `borrowsGlobalPlace`는 안쪽 분기의 지역 변수를, `borrowsIntoGlobalBuffer2`는 `.unwrap_addr`를 따라간다. `&&` 매개변수에 주인 없는 borrow를 써 넣으면 `keepLocalBorrow`로 표시한다. 표시를 가진 지역 변수를 lambda가 캡처하면 컴파일 오류다. 리뷰를 반영해, 분기 값만 적어 조건이나 인자에 쓴 `&G`의 오탐을 없앴다. 리터럴 안의 분기도 본다(`readsGoneLocal`). callee의 `out.p = &G`는 컴파일 오류로 만들었다. 재현 `review_s3/a16` · `b01` ~ `b11` · `d02` · `n01` ~ `n10` · `g01` ~ `g05`. 발견 당시: 'Retaining untracked heap object', 134 | 건전성 구멍 · use-after-free | `keptAnchor`와 `global_place_res`가 지역 변수 바인딩의 분기와 `_multi`, 호출 없는 경로(`through_call` 거짓), 클로저, out 매개변수를 보지 않는다 | 닫힘 | 실행 확인(시험 `core/global_branch_option_arg_error.cy` · `global_out_param_store_error.cy` · `global_out_param_reborrow_error.cy` · `lambda_capture_global_borrow_error.cy`를 직접 돌림: 컴파일 오류) · 회귀 시험 확인(`memory/alias_global_*_panic.cy` 넷은 등록만 확인) |
| N-54(2026-12-13, N-52 리뷰) | (2026-12-13 세션 3 고침. 남은 꼴: 호출 결과 참조를 수신자로 한 `getRef()[0] = E{...}`(`review_s6/r/d02`)) 참조가 가리키는 리스트의 원소를 빌린 동안 그 원소를 바꿔도 검사가 놓쳤다. `p ^[]E`에서 `tk(&p[0].tags[0], p)`를 부르고 callee가 `p[0] = E{...}`나 `p[0].tags = {}`를 실행하는 꼴이다. `p`가 지역 변수일 때, 전역 변수 `GP`일 때, 필드 `n.es`일 때, `^Array[E]`일 때 모두 같다. `p.*[0]`으로 쓰면 panic으로 잡힌다. 고친 뒤에는 `anchorOf`가 참조 수신자의 대상을 새 `deref`로 앵커 삼는다. `findAnchor`는 참조를 돌려주고, 표시하는 쪽이 그것을 `refTarget`으로 감싼다. `@set_index` 쓰기도 그 대상으로 `checkWrite`를 부른다. 재현 `/private/tmp/claude-501/review_s4/c01` · `c02` · `c04` ~ `c06` · `c13` · `c14`. 발견 당시: 'Retaining untracked heap object', 134 | 건전성 구멍 · use-after-free | `anchorOf`와 `findAnchor`의 원소 분기가 `@index_addr`의 첫 인자로 `address_of`만 받는다. 자동 역참조한 참조(`p`)는 앵커가 없다 | 닫힘 | 실행 확인(시험 `memory/alias_ref_list_elem_panic.cy` · `alias_ref_list_local_panic.cy` panic, `alias_ref_field_slot_borrow.cy` 통과) · 회귀 시험 확인. 남은 꼴 `getRef()[0] = E{...}`는 재현 파일이 없어 다시 보지 못함(N-56의 호출 결과 slice 쓰기와 같은 부류) |
| N-55(2026-12-13, N-52 리뷰) | (2026-12-13 세션 3 고침) span이나 부분 slice를 거쳐 원소를 통째로 대입하면 검사가 놓쳤다. `tk(&G.es[0].tags[0])` 뒤에 `G.es.span()[0] = E{...}`, `G.es[0..][0] = ...`, `G.elems()[0] = ...`, `p.es.span()[0] = ...`(`p ^H`)를 실행하는 꼴이다. `for G.es[0].tags \|&t\|` 안에서 실행해도 같다. 필드 대입(`G.es.span()[0].tags = {}`)은 컴파일 오류다. 고친 뒤에는 `placeThroughShared`가 호출 결과 span의 원소를 `.span`으로 보아 컴파일 오류를 낸다. `G.es[0..][0] = ...`는 slice 사본에 쓰는 것이라 N-56에서 다룬다. 재현 `review_s4/a05` · `a06` · `a11` · `b03` · `b04`. 발견 당시: 'Retaining untracked heap object', 134 | 건전성 구멍 · use-after-free | `Span.@index_addr` 결과의 `deref(call)`은 첫 인자가 `address_of`가 아니라 앵커가 없다. span의 원소를 통째로 대입할 때는 관리 값의 교체를 막는 검사가 없다 | 닫힘 | 실행 확인(시험 `memory/span_call_assign_managed_error.cy`를 직접 돌림: 'Cannot replace a managed value through a span `[&]T`, which is a shared borrow of its elements. Take the slice as `&&[]T`.') · 회귀 시험 확인 |
| N-56(2026-12-13, N-52 리뷰) | (2026-12-22 대부분 고침, 2026-12-26 고침) 버퍼를 나눠 가진 `[]T` 사본으로 원소를 대입하면, 다른 이름으로 그 원소를 빌린 쪽이 해제된 메모리를 읽는다. 전역 변수가 없어도 일어난다. `tk(&xs[0].tags[0], xs)`에서 callee가 `es[0] = E{...}`를 실행하는 꼴, `ys := xs; r := &xs[0].tags[0]; ys[0] = E{...}; print(r.*)`, `es := G.es; es[0].tags = {}`가 그렇다. N-61의 실행 시간 표시가 사본, 인자, 구조체, 전역 변수를 거친 쓰기를 주소로 잡는다. 남은 것은 다섯 가지다. 첫째는 인덱스가 상수나 지역 변수가 아니거나 맵 키가 문자열 리터럴이 아닐 때 그 아래의 slice다(`&xs[f()][0][0]`, `&m[key][0][0]`은 바깥만 표시). 둘째는 호출이나 그런 키의 맵이 돌려준 slice에 쓰는 것이다(`id(xs)[0] = v`, `m[key][0] = v`). 셋째는 안쪽 블록에서 바깥 지역 변수에 담은 borrow다. 넷째는 `scope` 함수가 인자 아래에서 돌려준 borrow다(2026-12-23 N-172에서 고침). 다섯째는 `&` 인자를 callee가 다른 사본으로 바꾸는 것이다. 2026-12-26에 남은 꼴을 닫았다(`project_alias_exclusivity.md` '지역 목록의 루프 · 인자 기록' 절). 값 캡처 루프와 borrow 인자도 원소를 표시하고, 호출이나 맵이 돌려준 slice에 쓰기는 그 slice를 숨은 지역 변수에 담아 검사한다. 안쪽 블록에서 바깥 지역 변수에 담은 borrow는 그 변수의 숨은 `_hold` 지역 변수에 표시를 둔다. `&&` 원소를 받은 함수의 borrow는 원소 자리를 표시한다. 계산한 인덱스 꼴은 N-222에서 닫혔다. `str` 지역 변수 키의 맵 아래는 N-226으로 따로 적는다. 재현 `review_s4/b01` · `b02` · `b05` · `b07` · `a13`. 발견 당시: 'Retaining untracked heap object', 134 | 건전성 구멍 · use-after-free(설계) | `[]T` 사본은 버퍼를 공유하는데(`project_slice_append_aliasing.md` 결정 4), borrow 검사기와 실행 시간 표시는 이름 단위로 본다 | 닫힘 | 실행 확인(2026-12-26 macOS Debug: `repro/n56_*.cy` 여섯이 모두 panic. `n56_call_slice_write.cy` 'Cannot change `id(xs)[0]` while a local borrows `xs[0].tags[0]`, …', `n56_ref_arg.cy` 'Cannot change `v[0]` while a call or a loop up the stack borrows `xs[0][0]`, …'. 결정 문서의 `G` 예제 'Cannot change `G[0]` while a call or a loop up the stack borrows `steps`, …'. 시험 `memory/slice_share_loop_value_panic.cy` · `slice_share_loop_global_panic.cy` · `slice_share_arg_by_value_panic.cy` · `slice_share_inner_block_panic.cy` 등) · 회귀 시험 확인 |
| N-57(2026-12-13, 세션 3 리뷰) | (2026-12-22 고침, 시험 `memory/alias_loop_capture_error` 등 다섯) 참조 뒤의 리스트를 borrow로 순회하면서 원소의 borrow를 루프 앞에 선언한 지역 변수에 담고, 루프 뒤에 다른 참조로 리스트를 바꾸면 검사가 놓쳤다. `p := ^[]str{...}; q := p; var prev ?&str = none; for p.* \|&x\|: prev = x` 뒤에 `q.* = {}; print(prev.?.*)`를 실행하는 꼴이다. 전역 변수의 같은 꼴(`for G.xs \|&x\|: prev = x`)은 '`prev` can not outlive `_iterable`'로 막힌다. 고친 뒤에는 루프 표시보다 오래 사는 지역 변수에 담으면 컴파일 오류다(`sema_alias.noteLoopCapture`, `project_alias_exclusivity.md` '루프 캡처를 루프 뒤까지 담기' 절). 재현 `/private/tmp/claude-501/review_s6/r/p04b`. 발견 당시: 'Retaining untracked heap object', 134 | 건전성 구멍 · use-after-free | 루프 표시는 루프와 함께 끝난다. `prev = x`는 루프의 지역 변수 `x`를 읽으므로 `keepLocalBorrow`가 표시할 자리를 찾지 못한다 | 닫힘 | 실행 확인(`ex/10n/n57_loop_capture.cy`: '`prev` would keep a borrow of a loop capture past the loop, …' 컴파일 오류. 시험 `memory/alias_loop_capture_error.cy` 등 넷도 직접 돌림) · 회귀 시험 확인 |
| N-58(2026-12-13, 세션 3 리뷰) | (2026-12-13 고침) borrow를 담은 지역 변수를 다중 대입으로 전역 변수의 borrow에 다시 묶으면 컴파일러가 panic으로 멈췄다. `var g &H = &K; var n int = 0; g, n = &G, 1; take(&g.xs[0])`이 그렇다. 고친 뒤에는 다중 대입의 숨은 지역 변수가 주인 지역 변수 없이 borrow를 받았으면(`sema_assign.isOwnerlessMultiTemp`) `borrowOwner`가 그것을 주인으로 치지 않는다. 그래서 `g`는 `g = &G`처럼 주인 없이 묶이고, 전역 변수의 표시가 panic으로 잡는다. 루프 안의 `g, n = &G, i`에서 나던 '`g` can not outlive `_multi`' 오탐도 단일 대입과 같은 오류가 된다. 리뷰를 반영해 셋을 더 고쳤다. 숨은 지역 변수도 선언처럼 `checkBindBorrow`로 본다. 이것으로 막은 `r, n := &G.xs[0], 1`의 use-after-free는 고치기 전부터 있던 구멍이다. 필드 쓰기 검사는 `PlaceSubst.orig`로 원래 값을 본다(`out.p, n = &G, 1`). 단일 필드 대입 `w.p = &G.xs[0]`에 전부터 있던 use-after-free도 `addFieldBorrowLoan`에서 컴파일 오류로 만들었다. 2차 리뷰를 반영한 것은 둘이다. `borrowsIntoGlobalBuffer2`가 첫 번째가 아닌 `scope` 인자도 따라간다(`pick2(1, &G.xs[0])`, 기존 구멍). 다중 선언은 임시 값의 borrow를 거부한다(`r, n := &mkh().xs[0], 1`). `&W` 수신자의 `w.set(&G.xs[0])`은 계속 거부한다. `&W` 메서드도 borrow 필드를 쓸 수 있기 때문이다. 재현 `review_s6/r/m05b`. 발견 당시: Zig 'integer overflow' panic, 134 | 컴파일러 결함(panic) | 다중 대입이 `g`의 `parent_local`을 옛 주인에 남긴다. 그래서 `otherBorrows`와 `unbindBorrowLocal`이 borrow 수를 뺄 때 넘친다 | 닫힘 | 실행 확인(`ex/10n/n58_multi_rebind.cy`: 컴파일러 panic 없이 전역 문자열 출력, 종료 0. 시험 `core/global_multi_assign_rebind.cy` 통과, `global_multi_assign_rebind_panic.cy` panic, `global_multi_assign_buffer_error.cy` · `global_out_param_multi_error.cy` 컴파일 오류) · 회귀 시험 확인 |
| N-59(2026-12-14, 0.5.11 리뷰) | (닫힘 2026-12-21, 시험 `concurrency/spawn_panic_cleanup.cy`, lib `cl_thread_add_cleanup runs ...`) spawn 스레드가 `os.trap({.user2})` 뒤에 panic하고 그 future를 await하지 않으면 Trap이 프로그램 끝까지 남는다. 그 뒤로 SIGUSR2가 프로세스를 끝내지 않는다. `.interrupt`였다면 Ctrl-C가 듣지 않는다. 고친 뒤에는 정리를 등록한 스레드를 기록하고, spawn 스레드가 panic하면 자기가 등록한 정리를 부른다(`cl_thread_add_cleanup`, `VM.runThreadCleanups`). 스레드를 해제할 때와 결과를 drop하기 직전에는 남은 것을 VM 소유로 넘긴다(`disownThreadCleanups`). 결과의 `@deinit`이 panic하면 받는 쪽의 fd를 닫던 꼴은 세 번째 리뷰에서 나왔다(`rev59c_cases/r3.cy`). '해제 때도 부르기'와 '`@send` 중 등록은 `dst`의 것'이라는 안은 두 번의 Fable 리뷰로 버렸다. `@send`가 만든 자원의 소유는 N-126이다. 재현 `review_conc/s1.cy`. 발견 당시: 'still alive'(Linux는 추정) | 자원 누수 · 신호 동작 | cleanup(`trapCleanup`)이 main 스레드가 panic할 때만 돈다(`thread.zig` 80행) | 닫힘 | 실행 확인(시험 `concurrency/spawn_panic_cleanup.cy`를 rs13으로 직접 돌려 종료 0) · 회귀 시험 확인 · 코드 판독(`vm.zig` `runThreadCleanups` · `disownThreadCleanups`). lib 시험은 `test-0513-lib-test.log`로만 |
| N-60(2026-12-14, 0.5.11 리뷰) | (닫힘 2026-12-21) (코드 읽기) `trapWait`는 `trap_lock`을 푼 뒤 `state`를 20 ms마다 읽는데, main panic의 `trapCleanup`이 그 state를 해제한다. 종료 직전의 짧은 창에서 생기는 일이다. 고친 뒤에는 `trapWait`가 폴링마다 `trap_lock` 아래에서 id로 다시 찾는다. 같은 꼴의 `Process`(`procLookup`의 raw `*CmdProc`)는 N-124로 남겼다. 발견 당시: 재현 없음 | use-after-free(종료 경로) | 폴링이 id로 다시 찾지 않는다(`os.zig` 1611행) | 닫힘 | 코드 판독(`src/std/os.zig` `trapWait` 1627 ~ 1629행: 폴링마다 `trap_lock`을 잡고 `trap_table.get(id)`로 다시 찾음). 종료 직전의 창이라 재현은 만들지 못함 |
| N-61(2026-12-14, 0.5.11 리뷰) | (2026-12-22 고침) 범위 slice가 버퍼를 공유하기 때문에, 루프가 없는 직선 코드에서도 `t := &xs[0][0]; v := xs[0..1]; v[0] = {...}; print(t.*)`가 통과하고 해제된 메모리를 읽는다. 루프 검사(N-46)는 범위 slice를 주인 이름으로 세어 막는다. 고친 뒤에는 관리형 원소 slice에서 원소의 borrow를 담은 지역 변수와 `for \|&x\|` · `\|&&x\|`가, 그 slice가 보는 원소를 실행 시간 표에 적는다. 원소 쓰기와 `&&` 원소 호출이 그 표를 검사한다(`project_alias_exclusivity.md` '버퍼를 나눠 가진 슬라이스의 실행 시간 표시' 절). 처음에 만든 정적 묶음 500a6faf는 리뷰가 구멍 여섯을 찾아 되돌렸다. 세 번째 확인 ac63d6e1에서는 Debug segfault를 고쳤다. 순회 대상이 계산한 인덱스 아래에 있으면(`for rows[k - 1] \|&r\|`) 루프가 바깥 slice도 표시하지 않던 것이다. 이제 대상을 표시할 수 없어도 바깥은 표시한다(시험 `memory/slice_share_loop_index_panic.cy`). 재현 `fixrev_cases/b_slice_line.cy`. 발견 당시: 'Retaining untracked heap object', 134(Linux는 추정) | use-after-free | `[]T` 사본과 slice가 버퍼를 공유한다(N-56) | 닫힘 | 실행 확인(`ex/10n/n61_slice_line.cy`: 'Cannot change `v[0]` while a local borrows `xs[0][0]`, which shares its memory …' panic, rs13 · dbg13 같음. 시험 `memory/slice_share_after_ex_panic.cy` · `slice_share_ex_elem_panic.cy` · `slice_share_ex_loop_panic.cy` · `slice_share_loop_index_panic.cy`도 직접 돌림) · 회귀 시험 확인. 남은 구멍은 N-56 행 |
| N-62(2026-12-14, MIR 1단계 리뷰) | (닫힘 2026-12-19 `acfa7f09`, M4b B4, 시험 `control_flow/switch_fallthrough_else_error.cy`) `switch`에서 `fallthrough` 분기 바로 뒤가 `else`이면 Debug 컴파일러가 panic한다. `case 0` 다음 줄에 `else: ...`가 오는 꼴이고, 문구는 'access of union field 'jumpToEndPc' while field 'pc' is active'다. `bc_gen.gen_switch_stmt`가 남은 일치 점프를 본문 끝 점프로 읽는 것이 원인이다. Release에서는 일치가 `switch` 끝으로 갈 것으로 보인다(미확인). MIR은 이 꼴을 트리 경로에 남긴다. 고친 뒤에는 몸체 없는 마지막 case와 `else` 앞의 몸체 없는 case가 sema 오류 'A case without a body needs a `case` after it to fall through to.'다. 발견 당시: panic | crash-on-valid(Debug) | `listDataStack` 항목의 종류를 혼동한다 | 닫힘 | 실행 확인(`ex/10n/n62_fallthrough_else.cy`: 'A case without a body needs a `case` after it to fall through to.', dbg13도 panic 없이 같은 오류) · 회귀 시험 확인(`control_flow/switch_fallthrough_else_error.cy`) |
| N-63(2026-12-14, MIR 1단계 리뷰) | (닫힘 2026-12-21, 시험 `control_flow/switch_range_after_locals.cy`, Fable 리뷰 결함 없음) `switch`에서 지역 변수를 선언하는 분기 본문 뒤에 범위 분기가 오면 컴파일되지 않는다. `case 0: t := 100 ...` 뒤에 `case 2..3:`가 오면 'Expected next IR local to be 5, got 4.' 컴파일 오류가 난다(Debug). 0.5.12의 문구는 'the code generator does not cover `declare_local`'이다. 범위 조건(`semaLogicAnd2`)이 숨은 지역 변수를 분기 블록 밖의 순서로 선언하는 것으로 보인다. 고친 뒤에는 범위 조건도 다른 분기 조건처럼 `pushStmtBlock` 안에서 낮추고, `finishCaseCond`로 `_cond`에 담는다. 발견 당시: 컴파일 오류 | rejects-valid | 범위 분기 조건이 지역 변수를 선언하는 위치 | 닫힘 | 실행 확인(`ex/10n/n63_range_after_locals.cy`: `101` · `23` · `-1`, rs13 · dbg13) · 회귀 시험 확인(`control_flow/switch_range_after_locals.cy`) |
| N-64(2026-12-14, MIR 1단계 세 번째 조각 리뷰) | (2026-12-22 닫음) 받는 쪽 포인터를 읽는 시점이 인라인에 따라 다르다. `fn f2(h &&Holder, b Ptr[Box]): h.p.n = seth(h, b)`(`seth`가 `h.p = b`)는 트리 경로 인라인 빌드에서 새 포인터에 쓰고, `-Dno-inline`과 MIR에서는 옛 포인터에 쓴다. 매개변수 포인터를 거친 필드 포인터가 인라인 몸체에서 다르게 읽히는 것으로 보인다. 평가 순서 규칙(`project_eval_order.md`)에는 받는 쪽 포인터를 언제 읽는지가 없다. 2026-12-15: 트리 경로도 받는 쪽 포인터가 부작용 없는 place(지역 변수에서 필드나 `p.*`로 닿는 곳)이면 오른쪽 값 뒤에 읽는다(`bc_gen.isPlacePath`). 전에는 메모리에 있는 포인터(wasm32의 4바이트 포인터 필드)를 먼저 읽어 `functions/call_struct_places.cy`가 wasm에서만 실패했다. 2026-12-20: 트리 경로를 지워 경로 사이의 차이는 사라졌다. MIR은 인라인 여부와 관계없이 옛 포인터에 쓴다. 남은 것은 평가 순서 규칙에 받는 쪽 포인터를 읽는 시점이 없다는 것이다. 2026-12-22: 규칙을 '대입의 자리는 우변 뒤에 찾는다'로 정했고(N-79), 재현은 새 포인터에 쓴다. 발견 당시(옛 표의 두 칸 그대로, 기대 / 관찰로 보임): 새 포인터에 씀 / 옛 포인터에 씀 | 조용한 오답(드묾) | 인라인 몸체에서 받는 쪽 place를 평가하는 시점 | 닫힘 | 실행 확인(`ex/10n/n64_recv_ptr_order.cy`: 'old 1 new 7', 새 포인터에 씀. rs13 · dbg13 같음) · 회귀 시험 확인(`memory/store_place_after_right.cy`) |
| N-65(2026-12-14, MIR 1단계 네 번째 조각 리뷰) | (2027-01-02 닫힘, 0.5.13 재실행: `StrBuffer` 1개가 'Reference cycle' panic으로 드러남) 반환값을 쓴 뒤 지역 변수의 스크립트 `@deinit`이 `suspend`하고, 그 fiber를 cancel하면 반환 칸의 값이 샌다. `fn f1(a str) -> str: r := ^Res{id: 1}; return a + '...긴 문자열'`이 그렇다(`Res.@deinit`이 `suspend`). 발견 당시: `StrBuffer` 1개 누수 | 누수 | `release` 지점의 cancel pad가 이미 쓰인 반환 칸을 정리하지 않는 것으로 보인다(`sema_local.semaReleaseLocal`, `sema_call.semaCancelPad`). 재현 `repro/n65_ret_slot_cancel.cy` | 닫힘(2027-01-02): 지역 변수를 정리할 `return`의 관리 값은 숨은 지역 `_ret`에 두고, 정리가 끝난 뒤 반환 칸에 옮긴다. 정리하는 소멸자의 cancel pad가 `_ret`도 정리한다(`sema_stmt.semaReturnExpr2`, `sema_call.semaCancelPad`의 `cancel_pad_ret`). 패드 안에서 소멸자 호출이 선언한 지역(`_mark`)은 패드 끝에서 치운다. 시험 `concurrency/fiber_cancel_return_value`. 빌림을 담은 값(borrow_only)을 반환하는 꼴은 N-373으로 남김 | 실행 확인(`repro/n65_ret_slot_cancel.cy`: rs13 · dbg13 모두 `end` 뒤 'Reference cycle: 1 heap object is still alive after the program ended: `StrBuffer` x1. …', 종료 1) |
| N-66(같은 리뷰) | (닫힘, N-68과 같이 고침) `&&S`로 호출자의 지역 변수를 덮어쓰는 `p.* = v`에서, 옛 값의 `@deinit`이 `suspend`하고 그 fiber를 cancel하면 'Double free'(134)가 난다. `S{name str, r ^Res}`에 `set(&&a, S{...})`를 부르는 꼴이다. 지역 변수에 바로 `a = S{...}`로 쓰면 재현되지 않는다. 발견 당시: 134 | double free | 호출자의 pad가 반쯤 소멸된 `a`를 다시 소멸시키는 것으로 보인다 | 닫힘 | 실행 확인(`ex/10n/n66_deref_set_cancel.cy`: 'Double free' 없이 `2`, 종료 0, dbg13 누수 없음) · 회귀 시험 확인(`memory/assign_managed_place_once.cy`) |
| N-67(같은 리뷰) | (닫힘 2026-12-20: 트리 경로를 지움(M5)) `^Res{id: work()}`의 필드 호출 안에서 cancel하면 box가 샌다. MIR 경로는 필드를 먼저 계산한 뒤 `new`를 해서 새지 않는다. 발견 당시: `Res` 1개 누수 | 누수 | `bc_gen.gen_lift`가 `push_new`를 `gen_init_to`보다 먼저 한다. 그래서 초기화 전의 box가 pad가 모르는 레지스터에 남는다 | 닫힘 | 실행 확인(`ex/10n/n67_lift_field_cancel.cy`: `0`, 종료 0, 누수 panic 없음). 트리 경로(`bc_gen.zig`)는 adade453에 없음 |
| N-68(2026-12-15, MIR 벡터 조각 리뷰) | (닫힘) 관리 타입의 자리에 대입하면 자리 식이 두 번 평가됐다. `v[next(c)] = ^Res{id: 5}`가 `next`를 두 번 불러 `v[0]`을 해제하고 `v[1]`에 써서, fiber 없이도 'panic: Double free.'가 났다. `v[next(c)].r = ...`, `[3]?str` 원소, `pick(c).* = ...`도 같다. 발견 당시: 134 | double free | `sema_assign`이 자리 포인터 IR을 옛 값 읽기(`_temp`)와 `set_deref`에 둘 다 넣는다. 고침: `replaceManaged`가 포인터를 숨은 `_place`에 한 번만 담고, 새 값을 쓴 뒤 옛 값을 소멸시킨다(`memory/assign_managed_place_once.cy`) | 닫힘 | 실행 확인(`ex/10n/n68_place_once.cy`: `next`가 자리마다 한 번(`1` · `1` · `1`), 'Double free' 없음. rs13 · dbg13 같음) · 회귀 시험 확인(`memory/assign_managed_place_once.cy`) |
| N-69(같은 리뷰) | (2027-01-02 닫힘, 0.5.13 재실행: `Res` 2개 누수) 원소를 읽는 인자가 뒤 인자보다 늦게 평가된다. `two(q[one(1)], nr(1), nr(2))`는 'nr 1', 'nr 2', 'one 1' 순으로 돈다. `one` 안에서 cancel하면 앞서 만든 `nr` 결과 둘이 샌다. 발견 당시: `Res` 2개 누수 | 평가 순서 · 누수 | 인덱스 호출이 뒤로 밀린 자리의 cancel pad가 앞 인자를 모른다(추정). 재현 `repro/n69_index_arg_order.cy` | 닫힘(2027-01-02 확인): 다른 변경으로 이미 고쳐졌다. 재현이 'one 1' · 'nr 1' · 'nr 2' 순서로 돌고 cancel 뒤 누수가 없다(종료 0) | 실행 확인(`repro/n69_index_arg_order.cy`: 'nr 1' · 'nr 2' · 'one 1' 순서, cancel 뒤 'Reference cycle: 2 heap objects … `Res` x2', 종료 1. rs13 · dbg13 같음) |
| N-70(같은 리뷰) | (닫힘, 재현 안 됨: 0.5.13 Debug 빌드에서 b1 · b2 · b3 모두 새지 않는다. 고친 커밋은 찾지 않았다) `?else`로 만든 인자 뒤의 인자에서 cancel하면 `?else`가 만든 복사본이 샌다. `id3(-42, (l0 ?else 'abc'), ev(81))`에서 `ev`가 중단된 뒤 cancel하는 꼴이다. 발견 당시: `StrBuffer` 1개 누수 | 누수 | 미추적. 인자가 그냥 `str` 지역 변수이면 새지 않는다. 재현 `repro/n70_else_arg_cancel.cy` | 닫힘 | 실행 확인(`repro/n70_else_arg_cancel.cy`: `b1` · `b2` · `b3`, 종료 0, dbg13에서도 누수 없음). 고친 커밋은 찾지 않았고 이름 붙은 회귀 시험도 없다 |
| N-71(2026-12-15, N-68 수정 리뷰) | (2027-01-02 닫힘, 0.5.13 재실행) 자리 호출이 `suspend`한 뒤 cancel되면 우변 값 `_res`가 샌다. 처음 찾은 것은 인덱스 꼴 `v[idx()] = mk(3)`과 `v[idx()].r = ^Res{id: 3}`이다. 0.5.13에서 다시 돌리면 이 인덱스 꼴은 새지 않는다. N-79의 "키, 우변, 자리" 순서 뒤로 키 호출이 우변보다 먼저 돌기 때문이다. 우변 뒤에 도는 자리 호출 `pick(&&a).* = mk(3)`(`scope` 함수가 `suspend`)과 사용자 `@index_addr` 자리 `p[0] = mk(3)`은 `Res`와 `StrBuffer`가 샌다. 발견 당시: 'Reference cycle' `Res` 1개 | 누수 | 자리 IR(호출)은 우변을 분석하기 전에 만들어진다. 그래서 `sema_call.semaCancelPad`가 그 뒤에 선언된 `_res`를 모른다. 재현 `repro/n71_scope_place_call_cancel.cy`(옛 인덱스 꼴은 `repro/n71_place_call_cancel.cy`) | 닫힘(2027-01-02 확인): 다른 변경으로 이미 고쳐졌다. `repro/n71_scope_place_call_cancel.cy`가 `2`를 찍고 누수 없이 끝난다(종료 0) | 실행 확인(`repro/n71_scope_place_call_cancel.cy`: `1` 뒤 'Reference cycle: 2 heap objects … `Res` x1, `StrBuffer` x1', 종료 1. rs13 · dbghead 같음. 옛 재현 `repro/n71_place_call_cancel.cy`의 인덱스 꼴은 `2`, 종료 0으로 새지 않음) |
| N-72(같은 리뷰) | (닫힘, N-66 부류) 옛 `@deinit`이 suspend한 뒤 cancel되면 이중 해제가 나는 대입이 둘 남아 있다. 전역 변수 대입(`GS = mk(2)`, `GH = none`, `semaAssignToGlobal`)과, 부분 move된 멤버 되살리기(`h.in = T2{...}`, `sema_call_partial_destruct_member` 뒤 `set_field`)다. 둘은 아직 "옛 값 소멸 → 쓰기" 순서다. 발견 당시: 134 | double free | 두 분기가 `replaceManaged`를 쓰지 않는다. 고침: 옛 값을 `_temp`에 꺼내고, 새 값을 쓴 뒤 소멸시킨다. 되살리기는 멤버를 먼저 살아 있다고 표시한다. 그래야 pad가 새 값을 소멸시킨다. 부분 소멸은 옛 상태의 사본으로 하고, `_temp`는 `cancel_pad_skip`으로 pad에서 뺀다(`memory/assign_managed_place_once.cy`). 재현 `repro/n72_global_assign_cancel.cy` · `n72_revive_cancel.cy` | 닫힘 | 실행 확인(`repro/n72_global_assign_cancel.cy`: `end`, `repro/n72_revive_cancel.cy`: `3` · `4` · `4`. 모두 종료 0, dbg13 누수 없음) · 회귀 시험 확인(`memory/assign_managed_place_once.cy`) |
| N-73(같은 리뷰) | (2026-12-22 고침, 시험 `memory/store_place_after_right.cy`) `.?`를 지나는 복합 대입이 인덱스 호출을 두 번 돈다. `iv[n(c)].o.?.name += 'y'`가 원소 0을 읽어 원소 1에 쓴다. 비관리 타입은 반대다. `v[n(c)].name += 'x'`는 정상이다. 고친 뒤에는 `sema_assign.stabilizeOpAssignLeft`가 `.?` 아래의 인덱스도 한 번만 계산한다. 발견 당시: 틀린 값 | wrong-code | 미추적. | 닫힘 | 실행 확인(`ex/10n/n73_opt_index_once.cy`: '1 ay b', 인덱스 호출 한 번이고 읽은 원소에 씀) · 회귀 시험 확인(`memory/store_place_after_right.cy`) |
| N-74(같은 리뷰) | (닫힘) `^[]T`의 원소에 대입하면 새 값이 바로 소멸된다. `q := ^[]Pair{mkp(1)}; q[0] = mkp(9)`는 'drop 1' 직후에 'drop 9'를 찍고, 함수 끝에서 'Double free'를 낸다. 사용자 `@deinit`이 있을 때 드러난다. `[]Pair`와 `^[]^Res`는 정상이다. 발견 당시: 134 | double free | 참조 수신자의 `@set_index` 호출은 `sema_alias.endCallMarks`가 수신자 표시와 함께 이미 내보냈다. 그런데 `semaAssignToIndexStmt`가 `_res`로 또 내보냈다. 그래서 관리 값이 아니어도 사용자 `@set_index`가 두 번 돌았다. 고침: 내보낸 호출(void `ct_value`)은 다시 내보내지 않는다. 리뷰가 찾은 `@set` 훅(`g.*.x = v`, `b ^Foo`의 `b.x = 5`)도 같다(`memory/set_index_ref_receiver_once.cy`) | 닫힘 | 실행 확인(`repro/n74_ref_list_set.cy`: 'drop 1' · 'ok 1' · 'drop 9' · 'done 2', 종료 0) · 회귀 시험 확인(`memory/set_index_ref_receiver_once.cy`) |
| N-75(2026-12-15, N-72 · N-74 수정 리뷰) | (닫힘) 부분 move와 다시 대입 사이에 호출이 있으면 낡은 cancel pad를 재사용했다. `h := ...; nop(); eat(move h.in.a)`의 `eat` 안에서 cancel하면 'Double free'(134)가 난다. `x := move h.in.a; nop(); h.in = T2{...}`의 옛 `@deinit` 안에서 cancel하면 새 멤버가 샌다. 발견 당시: 134 · `Res` 1개 누수 | double free · 누수 | `sema_call.semaCancelPad`의 서명이 지역 변수의 (인덱스, 타입, id)만 해시하고 부분 move 상태(`var_active_struct_fields`)를 보지 않는다. 고침: 그 상태를 서명에 넣는다(`memory/assign_managed_place_once.cy`의 `w6` · `w7`) | 닫힘 | 실행 확인(`ex/10n/n75_partial_move_pad.cy`의 `w6` 꼴: `2`, 'Double free' 없이 종료 0. 새 멤버가 새던 `w7` 꼴은 따로 만들지 않음) · 회귀 시험 확인(`memory/assign_managed_place_once.cy`) |
| N-76(2026-12-15, MIR 함수 값 조각 리뷰) | (닫힘 2026-12-16, 등록부 갱신은 2026-12-22) 함수 union을 담은 지역 변수를 부를 때 인자가 그 변수를 바꾸면 segfault가 난다. `var f Func[...] = adder(1); return f(swap_u(&&f, x))`에서 `swap_u`가 `f.* = adder(1000)`을 실행하는 꼴이다. 트리와 MIR 두 경로에서 같다. 함수 포인터는 참조를 세지 않아 정상이다. N-87의 `sema_call.holdCallee`가 이것을 고쳤다(d1f507ea). callee가 값 지역 변수이고 인자가 그것을 빌렸으면 그 사본을 쥔다. 재현은 이제 `6`이다. 발견 당시: 'Segmentation fault' | use-after-free | `sema_call.semaCallUnion`의 `semaManage`가 지역 변수 callee를 retain 없이 빌린 채 둔다. callee 값을 칸에 복사한 뒤 인자가 원본을 release한다. 고칠 곳은 sema다(callee를 retain하거나 별칭 오류로 거부). 재현 `repro/n76_callee_union_replaced.cy` | 닫힘 | 실행 확인(`repro/n76_callee_union_replaced.cy`: `6`, 종료 0. rs13 · dbg13) · 회귀 시험 확인(`functions/call_callee_replaced_by_arg.cy`) |
| N-77(2026-12-15, MIR extern 조각 리뷰) | (닫힘 2026-12-20, 시험 `ffi/ffi.cy` 끝. 남은 제약: C가 콜백을 가로질러 쥔 VM 지역 변수 포인터) extern 콜백 안에서 VM 스택이 자라면 죽는다. `test_callback(1, 100000, grow_cb)`에서 `grow_cb`가 깊이 재귀하는 꼴이다. 빌드마다 'incorrect alignment', 'integer does not fit in destination type', segfault로 다르게 죽는다. 트리와 MIR 두 경로에서 같다. 고친 뒤에는 호스트 호출 뒤에 `stack`과 fp를 오프셋으로 다시 읽는다(`vm.c` `CALL_HOST`, `thread.zig` 호스트 분기 셋). C 연결 코드는 결과 칸을 호출 뒤에 구한다(`cgen.genWriteRet`). `callFunc2` 프레임(`ret_flag`)의 호출자는 호스트 프레임이다(`FrameInfo.prev_context`). Fable 리뷰로 trampoline(`ffi_tramp.callSlot`)의 같은 결함과, 콜백 진입 `CHK_STK`에서 난 'Stack overflow.'를 어느 호출의 것으로 보고하는지(`stack_panic`)도 고쳤다. 발견 당시: panic · 'Segmentation fault' | 메모리 손상 | 스택이 옮겨진 뒤에도 바깥 VM 루프와 호스트 호출 분기가 옛 fp를 쓰고, C 연결 코드가 미리 구한 결과 칸을 쓴다. 프레임 걷기는 `callFunc2` 프레임의 반환 pc(C 스택 위 `end`)로 함수 메타데이터를 찾는다. 재현 `repro/n77_extern_callback_stack_grow.cy` | 닫힘 | 실행 확인(`repro/n77_extern_callback_stack_grow.cy`를 `src0513` 루트에서: `101` · `100001`, 종료 0. rs13 · dbg13) · 회귀 시험 확인(`ffi/ffi.cy`) |
| N-78(같은 리뷰) | (닫힘 2026-12-20: 622de9d4) 본문이 있는 `#[extern]` 함수를 Cyber에서 바로 부르면 메시지 없이 'error: EvalError'로 끝난다. `print(add_callback(3, 1))`이 그렇다. 함수 포인터로 부르거나 C 쪽 콜백으로 부르면 정상이다. 고친 뒤에는 본문 있는 extern 함수의 직접 호출이 Cyber 몸체를 바로 부른다. 저장소 루트에서 재현이 `4`다. 발견 당시: 'error: EvalError' | 진단 없는 실패 | 원인 미조사. 재현 `repro/n78_extern_with_body_direct_call.cy` | 닫힘 | 실행 확인(`repro/n78_extern_with_body_direct_call.cy`를 `src0513` 루트에서: `4`, 종료 0. rs13 · dbg13) |
| N-79(2026-12-15, MIR 전역 조각 리뷰) | (2026-12-22 고침, 시험 `memory/store_place_after_right.cy`) `^T` 전역 변수의 필드에 쓸 때 우변이 그 전역 변수를 바꾸면 해제된 객체에 쓴다. `R.v = newq()`(`newq`가 `R = ^N{v: 200}`) 뒤에 `R.v`는 200이다. 트리와 MIR 두 경로에서 같다. 뿌리는 전역 변수에 borrow 검사가 없는 것이다. `&S` borrow가 살아 있는 동안 전역 변수에 써도 받는다. 고친 뒤에는 대입을 키, 우변, 자리 순서로 평가한다. 전역 변수만이 아니라 옵션, 원소, 지역 리스트(`xs[0].v = grow(&&xs)`)와 builtin 호출의 수신자(`R.s + f()`)도 같은 구멍이었고 함께 고쳤다(`sema_assign.StorePlace` · `sema_alias.holdArgPlace`, `project_eval_order.md` "모든 대입으로 넓힘"). 발견 당시: 해제된 객체에 씀 | use-after-free | 받는 쪽 포인터를 우변 전에 읽고 retain하지 않는다. 고칠 곳은 sema다(전역 변수를 거친 자리의 포인터를 붙잡거나 우변 뒤에 읽기). | 닫힘 | 실행 확인(`ex/10n/n79_global_ref_field.cy`: `R.v`가 `5`(새 객체에 씀), `xs[0].v`가 `77`. rs13 · dbg13 같음) · 회귀 시험 확인(`memory/store_place_after_right.cy`) |
| N-80(같은 리뷰) | (2026-12-31 고침. 0.5.13 재실행: 'zzza3') `+`의 왼쪽에 쓴 `str` 전역 변수가 오른쪽 호출 뒤에 읽힌다. `Name = Name + cat(Name, rename())`(`rename`이 `Name = 'zzz'`)가 'zzza3'이다. `int` 전역 변수는 왼쪽을 먼저 읽는다. 트리와 MIR 두 경로에서 같다. 발견 당시(옛 표의 두 칸 그대로, 기대 / 관찰로 보임): 'aa3' / 'zzza3' | 평가 순서(조용한 오답) | `str` `+`의 왼쪽이 주소(`&Name`)로 넘어가는 것으로 보인다. 재현 `repro/n80_str_global_plus_order.cy` 고침: `==` · `!=`는 `seqPushValue`가 관리형 전역을 뺐고, `+` · `<`는 `&self` 연산자 메서드라 수신자처럼 인자 뒤에 읽었다. 이제 복사가 retain 하나인 타입(`lentByCaller`)의 전역 · `^T` 뒤 자리는 제 차례에 읽는다(`seqHoldOperatorLeft`, `project_eval_order.md` 끝 절). 메서드 호출 수신자는 그대로다 | 고침(2026-12-31, 시험 `functions/eval_order_global_operator.cy`) | 실행 확인(`repro/n80_str_global_plus_order.cy`: 'zzza3'. rs13 · dbg13 같음) |
| N-81(2026-12-15, MIR `void` 조각 리뷰) | (2026-12-31 고침. 0.5.13 재실행: 'bac', 취소 쪽 `StrBuffer` 누수) `void` 호출 인자가 뒤 인자보다 늦게 실행된다. `take(note('a'), noteS('b'), noteI('c', 1))`의 기록이 'bac'이다. 같은 까닭으로, `void` 인자 안에서 suspend한 fiber를 취소하면 이미 만든 뒤 인자가 새어 'Reference cycle ... `StrBuffer` x1'이 난다. 트리와 MIR 두 경로에서 같다. 발견 당시(옛 표의 두 칸 그대로, 기대 / 관찰로 보임): 'abc' / 'bac' | 평가 순서(조용한 오답) · 누수 | `sema_move.seqPushEntry`가 `void`와 `never` 피연산자를 pending에 넣지 않는다. 그래서 `seqFlush`가 managed 임시 값만 `_seq` 지역 변수로 끌어올린다. 재현 `repro/n81_void_arg_order.cy`, `repro/n81_void_arg_cancel_leak.cy`. 이제 무언가 하는 `void` 피연산자(`seqOrderFree`가 아닌 것, builtin 호출 `xs.append(1)` 포함. 처음엔 `runsCode`로 걸렀는데 리뷰가 builtin을 놓친다고 찾음)도 등록해 `void` 타입의 `_seq` 지역 변수에 담는다(`T = void` 제네릭 지역 변수처럼 코드 생성이 이미 다룬다). `never`는 그대로 뺀다 | 고침(2026-12-31, 시험 `functions/call_void_arg_order.cy`). 남은 것: 빌림을 돌려주는 앞 인자(N-223)와 섞이면 `link(first(&o), note('a'), ...)`가 'abfc'(기대 'fabc'). 한 식의 `void` 인자마다 지역 칸을 하나 쓴다 | 실행 확인(`repro/n81_void_arg_order.cy`: `31` · 'bac'. `repro/n81_void_arg_cancel_leak.cy`: `0` · `1` 뒤 'Reference cycle: 1 heap object … `StrBuffer` x1', 종료 1. rs13 · dbg13 같음) |
| N-82(같은 리뷰) | (2026-12-16 고침, 시험 `vars/global_empty.cy`) `void` 전역 변수(`global GV void = tick()`)를 선언하면 컴파일러가 'integer does not fit in destination type'으로 panic한다. 트리와 MIR 두 경로에서 같다. 고친 뒤에는 `bc_emit.prepareSym`이 크기 0인 전역 변수에도 8바이트를 잡는다. 발견 당시(옛 표의 두 칸 그대로, 기대 / 관찰로 보임): 실행 / 134 | 컴파일러 결함(crash) | 크기 0인 전역 변수의 `value.ptr`가 `bc_emit.finishAll`의 `.global` 재배치 `u48`에 들어가지 않는다. 재현 `repro/n82_void_global.cy` | 닫힘 | 실행 확인(`repro/n82_void_global.cy`: `1`, 종료 0) · 회귀 시험 확인(`vars/global_empty.cy`) |
| N-83(2026-12-16, MIR 람다 조각 리뷰) | (2027-01-02 닫힘, 0.5.13 재실행: `funcptr_t` 누수) pinned 클로저(borrow나 다른 클로저를 캡처)가 함수 포인터 지역 변수의 사본도 가지면 그 `^fn` 상자가 샌다. 문구는 'Reference cycle: 1 heap object ... `funcptr_t` x1'이다. pinned가 아닌 클로저는 새지 않는다. 트리와 MIR 두 경로에서 같다. 발견 당시(옛 표의 두 칸 그대로, 기대 / 관찰로 보임): 11 / 11 뒤 panic | 누수 | pinned 클로저의 소유 사본은 `heap.release`로 풀린다(`builtins/core.zig` 1597행 근처). 그런데 일반 소멸자(`heap_value.zig`의 `.func_ptr => {}`)가 상자를 해제하지 않는 것으로 보인다. 재현 `repro/n83_pinned_funcptr_copy_leak.cy` | 닫힘(2027-01-02): 힙 해제의 `.func_ptr` 갈래가 상자(`allocBoxValue`의 pool 객체)를 놓아 준다(`heap_value.zig`). 시험 `functions/closure_pinned_funcptr_copy` | 실행 확인(`repro/n83_pinned_funcptr_copy_leak.cy`: `11` 뒤 'Reference cycle: 1 heap object … `funcptr_t` x1', 종료 1. rs13 · dbg13 같음) |
| N-84(같은 리뷰) | (닫힘 2026-12-20: N-119의 `sema_borrow.holdRefTarget`, 재현은 이제 `2` · `2`) 람다 안에서 캡처한 `^T`의 필드를 `&&`로 빌리면(`swp(&&s.a)`) 'Expected parent local.' 오류가 난다. 람다 밖에서는 같은 식이 컴파일된다. 두 경로에서 같다(sema). 발견 당시(옛 표의 두 칸 그대로, 기대 / 관찰로 보임): 3 · 3 / CompileError | 컴파일러 결함(거부) | 캡처한 값에는 부모 지역 변수가 없는데 `&&` borrow의 기록이 그것을 찾는다. 재현 `repro/n84_captured_field_ex_borrow.cy` | 닫힘 | 실행 확인(`repro/n84_captured_field_ex_borrow.cy`: `2` · `2`, 종료 0. rs13 · dbg13) |
| N-85(같은 리뷰) | (닫힘 2026-12-19) 캡처한 `^T` 변수 자체의 주소를 얻으면(`rdpp(&n)`) 'TODO: captured'가, 그 변수에 대입하면(`n = ^5`) 'error.Unsupported'가 나온다. 내부 문구라 사용자가 무엇을 바꿔야 할지 모른다. 두 경로에서 같다. 발견 당시(옛 표의 두 칸 그대로, 기대 / 관찰로 보임): 사용자 문구의 오류 또는 실행 / 내부 문구 | 미구현 · 오류 문구 | `setCaptured`에서는 `bc_gen.gen_set_captured`의 `Cstr.toCaptured`를 `selectReg`가 받지 않는다. 대입을 막을지(사본 캡처처럼 컴파일 오류) 지원할지 정해야 한다. MIR은 이 람다를 트리 경로로 넘긴다. 고침: 값 캡처처럼 막는다. 람다는 참조나 borrow의 사본을 가진다. 그래서 대입(`sema_assign.checkConstPart`)과 써 넣은 `&n` · 모든 `&&n` · `*n`(`sema_move.checkSharedCaptureBorrow`)이 sema 오류다. `setCaptured` IR과 `Cstr.captured`는 삭제했다. 자리가 필요한 읽기(`switch n:`, `&OpaqueFunc` 인자에 넘긴 잡은 `Func`)는 사본 임시 지역 변수로 읽는다(`semaEnsureAddressable`). 리뷰는 회귀를 하나 찾았다. 필드 기본값 람다가 같은 이름의 전역 변수에 대입하면 오류가 났다. `parentLocalToCapture`로 `lookupIdent2`와 맞춰 고쳤고, `isCopyCapture`에 전부터 있던 같은 결함도 고쳤다. 시험 `functions/closure_ref_assign_error` · `closure_borrow_assign_error` · `closure_ref_borrow_error` · `closure_ref_shared_change` · `closure_default_global_assign` | 닫힘 | 실행 확인(`ex/10n/n85_captured_ref.cy`: 'Cannot borrow `n` itself in the lambda: it is the lambda's own copy of the reference. …', `n85_captured_assign.cy`: 'Cannot assign to `n` in the lambda. …') · 회귀 시험 확인(`functions/closure_ref_borrow_error.cy` · `closure_ref_assign_error.cy` · `closure_ref_shared_change.cy`를 직접 돌림) |
| N-86(2026-12-16, MIR trait 조각 중) | (2026-12-16 고침) 스택 값을 빌린 trait 객체(`var s &Dyn[Shape] = &sq`)를 쥔 채 스택이 옮겨지면 수신자가 해제된 스택을 가리킨다. 결과는 'Integer overflow' 또는 'write after free'다. 트리와 MIR 두 경로에서 같다. 고친 뒤에는 `bc_emit.mark_stack_ptr_bytes`와 `may_hold_stack_ptr`가 `borrow_trait`의 두 번째 레지스터를 표시한다. MIR 호출 지점에서는 `setSiteLayout`의 `trait_obj`가 그 일을 한다. 발견 당시(옛 표의 두 칸 그대로, 기대 / 관찰로 보임): 실행 / 'write after free' | 메모리 안전(UAF) | 프레임 포인터 배치가 `&T`(`is_stack_ptr`)만 보았다. trait 객체 `{vtable, 수신자}`의 수신자는 표시하지 않았다. 시험 `functions/trait_borrow_stack_grow.cy` | 닫힘 | 실행 확인(시험 `functions/trait_borrow_stack_grow.cy`를 rs13 · dbg13으로 직접 돌려 종료 0) · 회귀 시험 확인 |
| N-87(2026-12-16, MIR trait 조각 리뷰) | (2026-12-16 고침, 시험 `functions/call_callee_replaced_by_arg.cy`) trait 호출의 인자가 수신자를 쥔 자리를 바꾸면 해제된 객체로 메서드가 돈다. `h.s.grow(replace(h))`(`replace`가 `h.s = mk(50)`으로 옛 `^Dyn[Shape]`의 마지막 참조를 놓음)가 'sq1 grows' 대신 ' grows'를 찍는다. `^H`와 `&&H` 둘 다 그렇고, 트리와 MIR 두 경로에서 같다. trait가 아닌 `^Square` 필드 수신자는 안전하다. 고친 뒤에는 `sema_call.holdCallee`가 `^Dyn[T]` 수신자와 함수 값(`Func`) callee의 사본을 쥔다. `^T` · `&&T` · 전역 변수를 거치는 자리는 인자 전에 쥔다. 값 지역 변수는 인자가 그 변수를 빌렸을 때만 쥔다. 공유 borrow 뒤(`less.*`)는 쥐지 않는다. 같은 구멍이던 `h.f(rf(h))`(함수 값 필드를 인자가 바꿈, segfault)도 고쳤다. Fable 리뷰로 셋을 더 고쳤다. 첫째, `^T` 필드의 뿌리를 지역 변수로 잘못 분류해, 별칭이나 전역 변수를 거쳐 바꾸면 결함이 남았다. 이제 `calleeRoot`가 `.field`의 rec 타입을 본다. 둘째, 인자 전에 만든 `&&` borrow다. 이제 `localMayChange`가 `active_borrows`도 본다. 셋째, 인자 0개 호출과 연산자 경로(`semaCallFuncSymRec2`)의 바뀔 수 있는 자리다. 발견 당시(옛 표의 두 칸 그대로, 기대 / 관찰로 보임): 실행 / 조용한 오답 | 메모리 안전(UAF) | trait 객체를 인자보다 먼저 임시 값으로 복사하지만 참조를 잡지 않는다(`bc_gen.gen_call_trait`, MIR은 `lowerArgs`의 임시 값). | 닫힘 | 실행 확인(시험 `functions/call_callee_replaced_by_arg.cy`를 rs13 · dbg13으로 직접 돌려 종료 0) · 회귀 시험 확인. 행의 `h.s.grow(replace(h))`를 그대로 옮긴 재현은 만들지 못함 |
| N-88(2026-12-16, MIR cunion 조각 리뷰) | (2026-12-16 고침, 시험 `types/cunion_call_case.cy`, `types/assign_temp_*_error.cy`) 호출 결과의 `cunion` case를 인덱싱하면(`mku().v[1]`, `print(mkw(-1).h)`) 트리 경로에서만 'CompileError: TODO'가 난다. 같은 꼴의 struct(`mk().v[1]`)는 된다. `-Dmir`로 내려간 함수는 옳은 값(`2`)을 낸다. 고친 뒤에는 `sema_access`의 cunion case가, 받는 쪽이 자리일 때만 `addressable`이다. 구조체의 `semaField`와 같다. 같이 임시 값의 필드와 case에 대입하는 것을 'Cannot assign to a field of a temporary value. ...'로 거절한다. `+=`가 쓰기를 조용히 버리던 것도 여기에 든다. Fable 리뷰로 둘을 더 고쳤다. 한 단계 깊은 `mk().i.a += 3`도 거절한다(`isHeldOperand`가 값 안 `.field` 사슬을 따라감). 임시 값 안 배열의 원소 대입 `mku().v[1] = 5`는 'Cannot assign to an element of a temporary value. ...'로 거절한다. 이것은 N-88을 고친 뒤 TODO 대신 조용히 통과하던 것이다. 남은 것은 값 배열 결과의 원소 필드에 대입하는 `two()[0].a = 3`이다. 여전히 조용히 통과한다(`@index_addr` 호출 결과의 deref라 자리로 보임). 발견 당시(옛 표의 두 칸 그대로, 기대 / 관찰로 보임): 컴파일 / 'TODO' | 컴파일러 결함(내부 문구) | `bc_gen.genAddressOf2`의 `.call` 분기가 호출 결과를 임시 값에 받고 주소를 내지 않는다. cunion case에 접근할 때만 호출 결과가 그 길로 간다(sema 쪽 원인 미확인). | 부분 | 실행 확인(`ex/10n/n88_cunion_call_case.cy`: `2` · `-1`. `n88_temp_field_assign.cy`: 'Cannot assign to a field of a temporary value. Assign the value to a variable first.'. 남은 꼴 `repro/n88_array_elem_field_assign.cy`의 `two()[0].a = 3`은 여전히 오류 없이 통과) · 회귀 시험 확인(`types/cunion_call_case.cy`, `types/assign_temp_*_error.cy` 넷) |
| N-89(2026-12-16, MIR cunion 조각 리뷰) | (2026-12-16 고침, 시험 `types/cunion_stack_grow.cy`) `cunion` case에 스택 주소를 담은 채(`R.p(&x)`, `Ptr[int]` case) 스택이 옮겨지면 낡은 스택을 읽는다. 42 대신 0x5555…가 나온다. 같은 포인터를 cstruct 필드나 지역 변수에 두면 옳다. 트리와 MIR 두 경로에서 같다. 고친 뒤에는 `mark_stack_ptr_bytes`와 `may_hold_stack_ptr`의 `c_union` 분기가 모든 case의 포인터 자리를 조건 없이 표시한다. 값이 옮겨진 범위 안일 때만 보정하므로 정수 case도 그 범위의 값만 바뀐다. 발견 당시(옛 표의 두 칸 그대로, 기대 / 관찰로 보임): 거절 또는 실행 / 조용한 오답 | 메모리 안전(UAF) | `bc_emit.mark_stack_ptr_bytes`와 `may_hold_stack_ptr`에 `c_union` 분기가 없다(MIR `setSiteLayout`도 같은 함수). 활성 case를 모르므로 보수적으로 표시하면 정수 case를 잘못 옮길 수 있다. 스택 주소 저장을 sema에서 거절하는 편이 단순하다. | 닫힘 | 실행 확인(시험 `types/cunion_stack_grow.cy`를 rs13 · dbg13으로 직접 돌려 종료 0) · 회귀 시험 확인 |
| N-90(2026-12-16, MIR never 대입 리뷰) | (2026-12-16 고침) `if` 식의 분기가 조기에 반환하거나(`x := if (c) mk(6) else bad()!`) 분기 안에서 cancel되면, 아직 쓰지 않은 결과를 해제했다. 증상은 'attempt to use null value'와 'double free'다. `if` 식의 결과 임시 값이 분기를 도는 동안 살아 있었기 때문이다. 트리와 MIR 두 경로에서 같다. 고친 뒤에는 `sema_expr`의 `if_expr`가 결과 지역 변수를 `!else`처럼 `.dead`로 두고, 읽을 때만 살린다. 발견 당시(옛 표의 두 칸 그대로, 기대 / 관찰로 보임): 실행 / crash | 메모리 안전 | 시험 `memory/if_expr_result_early_return.cy` | 닫힘 | 실행 확인(`ex/10n/n90_if_expr_early_return.cy`: 'drop 6' · `6` · `-1`, 종료 0. rs13 · dbg13) · 회귀 시험 확인(`memory/if_expr_result_early_return.cy`) |
| N-91(2026-12-16, MIR never 대입 리뷰) | (2026-12-16 고침, 시험 `memory/branch_results_many.cy`) 구조체 리터럴 필드의 `!else` 결과가 뒤 필드의 `suspend`에서 cancel되면 샌다. `W{b: rget(3) !else panic('x'), n: susp()}`가 'Reference cycle: ... `Res` x1'을 낸다. `!else bget(9)`도 샌다. `b=bget(1)`로 직접 호출하면 정상이다. 트리와 MIR 두 경로에서 같다. 고친 뒤에는 `sema_expr.takeHiddenResult`가 분기 결과의 읽기를 move로 표시한다. 그러면 `sema_move.seqPush`가 그것을 대기 피연산자로 잡는다. `sema_alias`의 `_res`와 같은 방식이다. Fable 리뷰로 회귀도 고쳤다. 한 식의 분기 결과가 120개 남짓이면 지역 변수 한도에 걸리던 것이다. 이제 move 표시는 관리 타입에만 한다. 잡을 때도 `_seq`를 새로 두지 않고 그 숨은 지역 변수를 다시 살린다(`sema_move.seqHold`). 발견 당시: 누수 panic | 메모리 누수 | 분기 결과를 담은 지역 변수(`_temp`)를 읽은 뒤 `.dead`로 두면서 그 읽기를 move로 표시하지 않았다. 그래서 대기 피연산자가 약한 항목(`weak`)이 되어 hold와 cancel pad에서 빠졌다. `?else`, `if` 식, `or` 등 같은 꼴이 9곳이다. 시험 `concurrency/fiber_cancel_init_branch_result.cy` | 닫힘 | 실행 확인(회귀 시험 `src/test/concurrency/fiber_cancel_init_branch_result.cy`를 rs13 · dbg13로 직접 실행, 통과. `memory/branch_results_many.cy`는 rs13 통과, dbg13은 40초 안에 끝나지 않음) · 회귀 시험 확인(두 파일) |
| N-92(2026-12-16, N-91 고치는 중) | (2026-12-16 고침) `^T{...}`의 필드 호출에서 fiber가 cancel되면 먼저 만든 상자가 샜다(`^Res{id: susp()}`). 트리 경로만 그렇다. MIR은 피연산자를 먼저 계산해 정상이다. 고친 뒤에는 `bc_gen.gen_lift`가 필드를 계산한 뒤에 상자를 만든다(`gen_init_to`의 `new_box`). 발견 당시: 누수 panic | 메모리 누수 | 상자 레지스터는 cancel pad가 모른다. 시험 `concurrency/fiber_cancel_init_branch_result.cy` | 닫힘 | 실행 확인(같은 시험의 `^Res{id: susp() + 8}` 분기, rs13 · dbg13 통과) · 회귀 시험 확인(`src/test/concurrency/fiber_cancel_init_branch_result.cy`). 트리 경로(`bc_gen.zig`)는 0.5.13에 없다 |
| N-93(2026-12-16, MIR 열다섯 번째 조각 리뷰) | (2026-12-16 고침, 시험 `control_flow/switch_range_negative.cy` · `switch_range_bound_fit_error.cy`) 범위 case가 음수로 시작하면(`case -5..5`) 'Integer literal does not fit the target type.' 오류로 컴파일되지 않았다. 좁은 정수 `switch`에서 범위 끝값이 타입을 넘으면(`i8`의 `case 6..1000`), 비교할 때 왼쪽 폭으로 잘려 `6..-24`로 맞았다. 트리와 MIR 두 경로에서 같다. 고친 뒤에는 `cte.evalSignedLiteral`의 `EvalInt`가 음수 리터럴을 `i64`로 읽고, `sema_switch.semaCaseCond`가 범위 끝값이 제어 타입에 맞는지 본다(`rangeBoundFits`). `r64`는 끝값을 `r64`로 평가하고 부호 없이 비교한다. 이것은 리뷰가 찾은 회귀를 고친 것이다. 음수 리터럴 파싱을 고치자 `r64`의 `case -5..5`가 조용히 통과했다. 발견 당시: 컴파일 오류 · 잘못된 분기 | 컴파일러 결함 · 조용한 오동작 | 음수 리터럴은 `u64`로 파싱해 넘친다. 범위 끝값은 `EvalInt`로 평가하고, 타입 검사 없이 `bc_gen.genCompare`가 폭을 자른다 | 닫힘 | 실행 확인(`src/test/control_flow/switch_range_negative.cy` rs13 · dbg13 통과, `switch_range_bound_fit_error.cy`는 'Range end `1000` does not fit `i8`.') · 회귀 시험 확인(두 파일) |
| N-94(2026-12-17, MIR 제너레이터 조각 리뷰) | (2026-12-17 고침, 시험 `concurrency/generator_values.cy`) generator 함수를 함수 값으로 부르면 프레임이 호출자의 지역 변수를 덮었다. 증상은 'Retaining untracked heap object' abort와 'Generator is already running.'이다. `?T`가 1 레지스터인 generator는 정상이다. 트리와 MIR 두 경로에서 같다. 고친 뒤에는 `bc_emit.callRetSlotType`가, 반환 타입이 `^Generator[...]`면 `?T` 크기까지 반환 칸을 잡는다. 트리의 `gen_call` · `gen_call_ptr` · `gen_call_union` · `gen_call_trait`과 MIR의 `genCall`이 이것을 쓴다. 발견 당시: crash | 메모리 안전 | generator 몸체의 `chk_stk`는 반환 칸을 max(포인터, `?T`)로 잡는다(`emit.pushFuncBlockCommon`). 그런데 직접 호출만 그만큼 예약하고, 간접 호출은 `sig.ret`(1 레지스터)만 예약했다 | 닫힘 | 실행 확인(`src/test/concurrency/generator_values.cy` rs13 · dbg13 통과) · 회귀 시험 확인(같은 파일) |
| N-95(2026-12-17, MIR `[..N]T` 조각) | (2026-12-17 고침, 시험 `types/partial_vector_stack_grow.cy`) 지역 변수의 borrow를 담은 `[..N]&T`가, 깊은 호출로 스택이 옮겨진 뒤 옛 스택을 읽었다. 42 대신 `6148914691236517205`가 나오거나 'Integer overflow'가 났다. 트리와 MIR 두 경로에서 같다. 고친 뒤에는 `bc_emit.mark_stack_ptr_bytes`와 `may_hold_stack_ptr`가 `partial_vector`의 원소(8부터)를 표시한다. 발견 당시: 해제된 스택 읽기 | 메모리 안전 | 스택이 옮겨질 때 고칠 자리를 표시하는 두 함수가 `[N]T`만 보고 `[..N]T`를 건너뛰었다 | 닫힘 | 실행 확인(`src/test/types/partial_vector_stack_grow.cy` rs13 · dbg13 통과) · 회귀 시험 확인(같은 파일) |
| N-96(2026-12-17, MIR 인라인 조각 리뷰) | (2026-12-20 트리 경로를 지움(M5)) 인라인된 몸체 안에서 멈춘 fiber를 cancel할 때, 그 몸체의 pad 안(`@deinit`)에서 panic하면 트레이스가 `12:1 outer:` 한 줄로 뭉개진다. 위치는 callee의 것인데 이름은 바깥 함수이고, 중간 인라인 프레임이 없다. 0.5.13에서 실행한 결과, MIR 경로는 위치와 이름이 callee의 것으로 맞지만 인라인이 두 겹이면 중간 프레임(`outer`)이 trace에 없다. ReleaseSafe에서는 pad 안 `@deinit`의 panic 자체가 'unexpected 4'가 된다(N-143). 원래 재현 `d1.cy`는 남아 있지 않아 `repro/n96_inline_pad_panic_trace.cy`로 다시 만들었다. 발견 당시: 잘못된 트레이스 | 진단 | `bc_gen.gen_cancel_pads`가 pad를 몸체 뒤에서 `inline_ctx` 없이 생성한다. 그래서 pad 코드가 `inline_sites` 구간 밖에 놓이고, 디버그 심볼의 프레임이 `cur_proc.id`가 된다. MIR은 pad 문장에도 inline site를 달아 펼친다 | 부분 | 실행 확인(`repro/n96_inline_pad_panic_trace.cy`. dbg13 · trace13: `R.@deinit` → `@destruct[R]` → `7:1 inner` → `14:9 run` → …, `12:12 outer` 없음. 한 겹 인라인 `ex/10n/n96_single_inline.cy`는 `inner` → `run`으로 옳음. rs13 · rshead · rs10: `unexpected 4`, 종료 1) |
| N-97(2026-12-17, MIR 호출 칸 배치 리뷰) | (2026-12-17 고침, 시험 `concurrency/generator_returned_by_func.cy`) generator를 돌려주는 일반 함수(`fn make() -> ^Generator[...]`)를 부르면 호출자가 결과를 엉뚱한 레지스터에서 읽었다. Debug에서는 'Retaining untracked heap object' abort가, ReleaseSafe에서는 'Segmentation fault'가 났다. 스택에 남은 값 덕에 우연히 통과하기도 했다. 트리와 MIR 두 경로가 같았다. 이제 `emit.pushFuncBlockCommon`이 반환 칸을 `callRetSlotType`으로 잡는다. 발견 당시: crash | 메모리 안전 | N-94를 고친 뒤로 호출자는 반환 타입이 `^Generator`면 반환 칸을 `?T` 크기로 잡는다. 그런데 callee는 `func.info.generator`일 때만 반환 칸을 넓혔다. 그래서 callee는 `base - 1`에 썼고 호출자는 `base - 2`에서 읽었다 | 닫힘 | 실행 확인(`src/test/concurrency/generator_returned_by_func.cy` rs13 · dbg13 통과) · 회귀 시험 확인(같은 파일) |
| N-98(2026-12-17, MIR 호출 칸 배치 리뷰) | (닫힘 2026-12-20: 트리 경로를 지움(M5), 시험 `functions/call_dest_address.cy`는 이제 모든 빌드) `s = f(&s)`의 결과에 다른 쓰기가 섞인다. `f`가 결과를 만든 뒤에 도는 코드(지역 변수의 `@deinit`)가 포인터로 `s`를 바꾸면 그 쓰기가 결과에 들어가, `S{a: 8, b: 9}` 대신 `100 9`가 나온다. MIR은 주소가 잡힌 목적지를 반환 칸에 두지 않는다. 재현 `/private/tmp/claude-501/s/170231659952/scratchpad/review_frame/t/a7.cy`. 발견 당시: 잘못된 값 | 조용한 오동작 | `emit.beginCall`은 목적지 지역 변수가 프레임 맨 위면 그 레지스터를 반환 칸으로 쓴다(`vm.c` `CHK_STK`의 'a = foo(&a)' 주석). 이때 그 지역 변수의 주소가 잡혔는지 보지 않는다 | 닫힘 | 실행 확인(`src/test/functions/call_dest_address.cy` rs13 · dbg13 통과) · 회귀 시험 확인(같은 파일). 원래 재현 `a7.cy`는 남아 있지 않다 |
| N-99(2026-12-18, MIR wasm32 덮기) | (2026-12-18 고침, 드러낸 시험 `memory/move_scope.cy`(wasm MIR)) wasm32에서 4바이트 포인터의 `==` · `!=` · none 검사 · `.?`가 레지스터 위 절반까지 비교했다. 호스트 함수가 돌려준 포인터(`@scope_first`)의 위 절반에 앞선 값이 남으면 `child != none`이 참이 된다. 그러면 `scope`를 떠날 때 없는 fiber를 취소하다 'cast causes pointer to be null'(Debug)이나 'Reference cycle: ... `ScopeState` x1'(ReleaseSafe)이 났다. 트리와 MIR 두 경로가 같고, MIR이 프레임을 다르게 놓아 드러났다. 고친 자리는 넷이다. `bc_emit.pushCmp`의 포인터 · 함수 포인터 · enum 분기는 8바이트 미만이면 양쪽을 `zext`한다. `bc_emit.push_is_zero`는 8바이트 미만 값을 넓혀 검사한다. VM의 `UnwrapNZ` · `ReleaseOpt`는 값을 `uintptr_t`로 본다. `@unsafeCast(int, p)`는 모든 포인터를 `zext`한다. 발견 당시: 잘못된 분기 · crash | 조용한 오동작 · crash | 4바이트 값은 레지스터 아래 절반만 쓰는 것이 규칙이다(dev-notes 구현 함정 wasm32). 그런데 `cmp` · `is_zero` · `UnwrapNZ`는 64비트 전체를 본다. `zext`한 것은 `R32`의 비교뿐이었다 | 닫힘 | 코드 판독(`src/bc_emit.zig` `pushCmp`의 `push_zext` 분기 545 ~ 576줄, `push_zext` 1497줄) · 회귀 시험 확인(`src/test/memory/move_scope.cy`, 네이티브 rs13 · dbg13로는 통과). wasm32 빌드로는 다시 돌리지 않았다 |
| N-100(2026-12-19, MIR M4 롤백 리뷰) | (닫힘 2026-12-20: `growStackPrecise`가 base 없는 fiber 뿌리 프레임의 base를 ret 칸 위로 셈) 큰 구조체(`[8000]int` 필드)를 인자로 받는 fiber 진입 함수를 `resume`하면 VM이 'attempt to use null value'로 죽는다(`thread.zig` `growStackPrecise`의 `frame.base.?`). 트리 · MIR · `-Dno-inline` 모두 같다. 재현은 `fn fib_body(a Big): suspend; ...`와 `fiber fib_body(mk(3))`의 첫 `resume`이다. 발견 당시: crash | crash | 시작 전 fiber의 스택을 키울 때 프레임의 `base`가 없다고 봄 | 닫힘 | 실행 확인(`ex/10n/n100_fiber_big_arg.cy`: rs13 · dbg13 모두 `3` · `done`) |
| N-101(2026-12-19, MIR M4b 감사) | (닫힘, 2026-12-22) `Dyn[T]`를 값으로 쓰는 파라미터 · 반환 · 지역 변수 · 전역 변수의 타입이 sema를 지나가고, 그 뒤 컴파일러가 'TODO: Dyn'(`sema_local.zig`) 또는 'TODO: .dyn_trait size'(`types.zig`)로 panic한다. 재현 `fn f(s Dyn[Shape]) -> int`. 코드 생성 전이라 트리와 MIR 두 경로가 같다. 이제 `sema_type.requireValueType`이 선언 자리에서 '... has no size. It can not be the type of a parameter. ...' 오류를 낸다. trait 반환 타입과 `&&Shape`의 같은 panic도 닫았다. 발견 당시: 컴파일러 crash | 컴파일러 결함 | 시그니처 검사가 크기를 요구하지 않는다(`requireSize`) | 닫힘 | 실행 확인(`ex/10n/n101_dyn_value_param.cy`: 'The type `Dyn[Shape]` has no size. It can not be the type of a parameter. Use a reference `^Dyn[Shape]` or a borrow `&Dyn[Shape]`.') |
| N-102(2026-12-19, MIR M4b 감사) | (닫힘, 2026-12-22) `fn f(x Any) -> int`를 `f(3)`로 부르면 컴파일러가 'Expected .generic_trait, found .generic.'(`sema_func.zig`)로 panic한다. 트리와 MIR 두 경로가 같다. 이제 선언 자리에서 '`Any` is not the type of a value. ...' 오류를 낸다. `Any`는 `has_size`도 거짓이라 필드 · 옵션 · 벡터에서도 오류다. 발견 당시: 컴파일러 crash | 컴파일러 결함 |  | 닫힘 | 실행 확인(`ex/10n/n102_any_param.cy`: '`Any` is not the type of a value. It can not be the type of a parameter. …') |
| N-103(2026-12-19, MIR M4b 감사) | (2026-12-22 고침, 문구 둘은 남음, 시험 `functions/never_operand_errors.cy` · `control_flow/if_expr_never.cy`) `never` 값이 맞지 않는 자리에 오면 내부용 오류 문구가 나온다. `float(panic())`은 'unsupported', `i32(panic())`은 'Unsupported: never', `s == panic()`(`str`)은 '`@eq` 인자' 오류, `panic() == 1`은 'Expected type `never`, got `int`.'이다. 구조체 안 `cunion` 필드의 `==`는 'Unsupported: U'로, B5의 '`U` has no `==` operator.'와 다르다. `switch`의 대상이 `never`면 트리와 MIR 모두 코드 생성에서 실패한다. 고친 뒤로는 `sema_expr.checkNeverOperand`가 연산자의 피연산자를 검사하고, 변환과 `cunion` `==`의 문구는 `core.cy`가 낸다. `if` 식의 `never` 가지와 `switch` 식의 첫 `never` 분기는 다른 가지의 타입을 따른다. 남은 것은 `panic().?` · `panic()!`의 문구와 `g() !else 5`(`g`가 `!never`)의 문구다. `switch` 대상이 `never`인 것은 이미 컴파일되고 실행 때 panic한다. 발견 당시: 나쁜 문구 | 진단 |  | 부분 | 실행 확인(`ex/10n/n103_a.cy` ~ `n103_f.cy`: `float(panic())` · `i32(panic())`은 'Can not convert `never` to `float`.' 꼴, `==`는 'This operand of `==` has the type `never`, which has no value. …'. 남은 것도 확인: `g() !else 5`는 'Expected type `never`, got `int`.', `panic('a').?`는 'Expected type instance of `Option`, found `never`.') · 회귀 시험 확인(`src/test/functions/never_operand_errors.cy` · `control_flow/if_expr_never.cy`, 직접 실행도 통과) |
| N-104(2026-12-20, M5 리뷰) | (닫힘 2026-12-20, 결함은 트리 때부터 있었음) 몸체가 있는 `#[extern]` 함수를 Cyber에서 직접 부르면 깨진다. `fn main(): print(add(1, 2))`는 메시지 없는 'error: EvalError'로 끝난다. 다른 꼴은 'integer does not fit in destination type'(`thread.zig` `getStackOffset`, 트리는 'NoDebugSym' panic)이고, 몸체에 루프가 있으면 멈춘다. C에서 콜백으로 부르는 것은 옳다(`ffi/ffi.cy`는 콜백만 시험). 이제 직접 호출은 `call`로 VM 몸체를 부른다(`bc_emit.pushCall`). 재현 `/private/tmp/claude-501/s/808907766064/scratchpad/review_m5/t/z1.cy` · `x3.cy` · `x4.cy`(`review_m5/src`에서 실행). 발견 당시: 오류 · 멈춤 | 오동작 | 직접 호출이 `call_host`(`rt_relocations`의 `.func`)로 C 트램펄린을 거쳐 VM에 다시 들어가는 길을 의심했다(발견 당시의 추정) | 닫힘 | 실행 확인(`ex/10n/n104_extern_body_direct.cy`, 저장소 루트에서: rs13 · dbg13 모두 `3` · `45`) |
| N-105(같은 리뷰) | (닫힘 2026-12-20: `cgen.genExternToVmFunc`가 void 반환을 다룸, 결함은 트리 때부터 있었음) 반환이 `void`인 `#[extern]` 함수에 몸체가 있으면 TinyCC에 넘기는 C가 깨진다. '<string>:106: error: ';' expected (got "vbody")' 뒤에 'Failed to compile c source.' panic이 난다. 재현 `review_m5/t/ext1.cy`의 `noret`. 발견 당시: panic | 오동작 | 트램펄린 C 생성이 void 반환을 다루지 않는다 | 닫힘 | 실행 확인(`ex/10n/n105_extern_body_void.cy`: rs13 · dbg13 모두 `3`) |
| N-106(2026-12-20, N-104 리뷰) | (닫힘 2026-12-20: `core.call`이 extern 함수 포인터 타입의 `extern_is_called`를 세움) `#[extern]` 함수를 `spawn` · `fiber` 진입점으로 쓰면 'integer does not fit in destination type'(`c.zig` `performRtRelocations`)이 난다. C 디스패치가 묶이지 않기 때문이고, 몸체가 있든 없든 같다. 발견 당시: crash | crash | `@fiber_entry` · `@thread_entry`의 `@call`이 `semaCallPtr`를 거치지 않는다 | 닫힘 | 실행 확인(`ex/10n/n106_extern_entry.cy`, `spawn testAdd(1, 2)`: rs13 · dbg13 모두 `3`) |
| N-107(같은 날, N-106을 고치다 찾음) | (닫힘 2026-12-20: `exec_auto`가 `cur_thread`를 되돌림) `spawn f().await()` 뒤에 메인 스레드가 C 콜백(몸체 있는 extern)을 부르면 대부분 실행에서 C 연결 코드 안에서 segfault가 난다. `await`는 spawn 스레드를 기다리는 OS 스레드에서 그 작업을 직접 돌리기도 한다. 그러면 `vmc.cur_thread`가 spawn 스레드로 남아 `host_ensure_thread`가 그 상태를 썼다. 발견 당시: crash | crash(경쟁) | `exec_auto`가 `cur_thread`를 설정만 하고 되돌리지 않는다 | 닫힘 | 실행 확인(`ex/10n/n107_callback_after_spawn_await.cy`, `spawn` · `await` 뒤 콜백 50회: rs13 세 번과 dbg13 한 번 모두 `1425`). 경쟁이라 재현 안 됨이 증명은 아니다 |
| N-108(같은 날) | (닫힘 2026-12-20) C 콜백(몸체 있는 extern을 C가 부름) 안의 panic이 trace를 기록하다 'integer does not fit in destination type' · 'integer overflow'(`thread.zig` `allocContextTrace`의 `getStackOffset`)로 죽는다. 콜백 안의 `suspend`('Cannot suspend across a host call.')도 같다. C가 아니라 Cyber가 몸체 있는 extern을 함수 값으로 불러도(`fp := f; fp(x)`, 값으로 넘긴 `spawn` · `fiber` · `s.start` 진입점) 같은 C 진입점을 거치므로 결과가 같다. 이 길의 깊은 재귀는 N-77로 죽는다(2026-12-20 Fable 리뷰). 재현은 `fn bad(a, b int) -> int: panic('x')`를 `test_callback(1, 2, bad)`로 부르는 것이다. 스택 걷기는 N-77 수정으로 바르게 되었다. `host_call_func`는 panic을 두 번 처리해, fiber를 떠난 뒤 trace를 다시 기록했다. 이제 `callFunc3(.., false)`로 실행해 한 번만 처리하고, 보고한 뒤 종료 코드 1로 끝낸다. 콜백 안의 중단(`error.Interrupted`)은 콜백이 resume한 fiber를 떠나(`exitFibersTo`) C에 0을 돌려주고, 바깥 VM은 `CALL_HOST`가 돌아오자마자 멈춘다(시험 `cli.zig` 'A stop in a C callback ...'). 함수 포인터 dispatch의 trace 이름도 고쳤다(`debug.compactToStackFrame`). panic 시험은 프로세스가 끝나므로 behavior 시험에 넣지 않고 손으로 돌렸다. 발견 당시: crash | crash | 호스트 프레임(`callFunc2`)을 가로지르는 되감기다. `host_call_func`는 원래 panic을 치명 오류로 끝낸다(ffi.cy 주석의 TODO) | 닫힘 | 실행 확인(`repro/n108_callback_panic.cy`, 저장소 루트에서: rs13 · dbg13 모두 'panic: x'와 `bad` → `<host>: test_callback` → `main` trace, 종료 1). 콜백 안 중단 시험은 `src/cli.zig`의 'A stop in a C callback …'(cli-test, 이번에 돌리지 않음) |
| N-109(2026-12-20, 예제 `parser_monad.cy` 작성 중) | (닫힘 2026-12-20) `^`로 올린 `Func` 값이 풀리지 않는다. `var p F = \|x\| x > 1; g := ^p; print(g.*(3))`가 `true`를 찍고 끝에서 'Reference cycle: 1 heap object is still alive after the program ended: `Func` x1.'이 난다. 캡처도 다른 참조도 없으므로 순환이 아니다. 같은 값을 구조체에 담아 올리면(`^Box{f: p}`) 풀린다. 지역 변수 · 필드 · 리스트 · `Map` · 옵션 · 캡처에서 모두 같았다. 0.5.12 릴리스 바이너리(`build-599-c6c4e67`)에서 확인했고, 경로별 확인은 하지 않았다. 상자는 안 값의 타입 id로 표시하는데, `Func`는 함수 객체 자신의 표시라 둘이 겹쳤다. 이제 `Func`와 그것을 가리키는 참조(`^Func` · `^^Func` ...)의 상자는 제 참조 타입으로 표시하고(`types.boxMarkedByRef`, `mir_bc` lift) `@deinitObject[^Func]`가 안의 값을 푼다. `@destruct`의 `.ref` 분기와 지역 변수의 해제(`sema_local.boxMark`)가 같은 규칙을 따른다. 리뷰가 회귀 둘을 찾았다. `^^Func`가 `^Func`와 표시가 겹쳐서 규칙을 사슬 전체로 넓혔다. `Object.downcast(^Func)`은 표시가 달라 늘 panic해서 `downcast`도 표시 타입과 비교하게 했다(Fable 리뷰). 발견 당시: `true` 뒤 'Reference cycle' panic | 누수 | N-83과 같은 자리로 보인다(`heap_value.zig`의 함수 값 소멸자). 원인 미조사. 재현 `repro/n109_lifted_func_leak.cy` | 닫힘 | 실행 확인(`repro/n109_lifted_func_leak.cy`: rs13 · dbg13 모두 `true`, 종료 0) |
| N-110(같은 작성 중) | (닫힘 2026-12-20: 직접 캡처를 고침) `Func` 파라미터를 직접 캡처한 람다가 `OpaqueFunc`가 되어 돌려줄 수 없다. `fn wrap(pred F) -> F: return \|i\| !pred(i)`가 'Expected type `Func[fn(int) -> bool]`, got `OpaqueFunc[fn(int) -> bool]`.' 오류다. 같은 값을 구조체 필드에 담아 캡처하면(`b := Box{f: pred}`) `Func`로 남아 돈다. 두 꼴의 결과가 다르고, `project_closure_copy_capture.md` 5항(복사만 캡처한 람다는 `Func[F]`)과도 어긋난다. 예제 `parser_monad.cy`는 구조체 `Fn[A, B]`로 우회했다. 이제 `OpaqueFunc`가 아닌 `Func` 캡처는 `^T`처럼 retain하므로 pinned가 아니다(`sema_local` 람다 분류). 예제의 우회도 걷어냈다. 발견 당시: CompileError | 의미 정의 · 일관성 | 다른 클로저 값을 캡처하면 pinned로 보는 규칙(N-83 재현 주석)이 구조체 안의 클로저에는 적용되지 않는다. 직접 캡처도 복사(`Func`)로 하는 길과 구조체 안의 클로저도 pinned로 하는 길 가운데 앞의 것을 골랐다. 재현 `repro/n110_func_capture_opaque.cy` | 닫힘 | 실행 확인(`repro/n110_func_capture_opaque.cy`: rs13 · dbg13 모두 `false` · `false`) |
| N-111(2026-12-20, N-109 · N-110 Fable 리뷰) | (닫힘 2026-12-20: `semaGeneratorPrologue`가 `isObjectLike()` 파라미터를 붙잡음, 시험 `concurrency/generator_func_param.cy`) `Func` 파라미터를 받는 `generator fn`이 함수 객체를 두 번 푼다. `generator fn g(f F) -> int: yield f(1)`을 `g(inc)`로 돌리면 Debug에서 `2` · `done` 뒤에 'double free: ... freed: (Func) ... core `@freeObject(obj, 24)`'가 난다. 람다를 바로 넘기면(`g(\|x\| x + 1)`) 'Segmentation fault at address 0x0'이다(0.5.12도 같음). `^F` · `[]int` 파라미터는 괜찮다. 수정 전 `a7f00158`에서도 같다. 재현 `repro/n111_generator_func_param_double_free.cy`. 발견 당시: double free · segfault | 메모리 오류 | 보통 호출 규약은 객체 같은 파라미터(`^T` · `Func`)를 빌려준다. generator는 끝에서 그것을 푸는데(`semaDestructLocal`), 프롤로그는 `isRefPointer()`인 것만 retain했다 | 닫힘 | 실행 확인(`repro/n111_generator_func_param_double_free.cy`: rs13 · dbg13 모두 `2` · `done`, 종료 0) · 회귀 시험 확인(`src/test/concurrency/generator_func_param.cy`) |
| N-112(2026-12-20, N-104~N-107 Fable 리뷰) | (닫힘 2026-12-20: CAS가 실패하면 상태를 다시 읽음, `sync.zig` `RWLock` · `SeqLock`) 여러 스레드가 extern 함수 포인터를 얻다가(`zGetExternFunc`의 `RWLock.read_lock`) 가끔 영영 멈춘다. 실패한 `cmpxchgWeak`를 옛 상태로만 되풀이해, 다른 reader가 오가면 맞을 일이 없었다. `write_lock`도 같다. 발견 당시: 멈춤 | 멈춤(경쟁) |  | 닫힘 | 코드 판독(`src/sync.zig` `SeqLock.write_lock` · `RWLock.read_lock` · `write_lock`: 루프마다 상태를 다시 읽고 `cmpxchgWeak`). 경쟁 재현은 시도하지 않았다 |
| N-113(같은 리뷰) | (닫힘 2026-12-20: 컴파일 오류로 막음, `sema_call.entrySig`) 몸체 있는 `#[extern]` 함수를 `spawn` · `fiber` 진입점으로 쓰면 crash가 난다. N-106을 고친 뒤로 몸체가 C 디스패치를 거쳐 `host_call_func` 안에서 돌기 때문이다. 100단 재귀는 segfault, `suspend`는 'NoDebugSym', panic은 'integer overflow'다(N-77 · N-108 경로). VM 몸체로 돌리려면 함수 포인터 값이 C 진입점이라 손이 많이 간다. 그래서 이렇게 쓰는 것을 막았다. 막히는 것은 이름으로 쓴 진입점뿐이다. 함수 값(`fp := f; spawn fp(x)`)과 `s.start(f, {..})`는 sema가 몸체 유무를 모른다. 함수 값으로 부르는 평범한 호출(`fp(x)`)도 같은 C 진입점을 거친다. 이 경로들은 N-77 · N-108에 남는다(Fable 리뷰). 발견 당시: crash | crash |  | 닫힘 | 실행 확인(`ex/10n/n113_extern_body_entry.cy`: 'An extern function with a body can not be the entry of `spawn`. …') · 회귀 시험 확인(`src/test/ffi/extern_body_entry_error.cy`). 함수 값 진입점의 남은 경로(N-77 · N-108)는 그 행에서 |
| N-114(같은 리뷰) | (닫힘 2026-12-20: `core.start_thread`가 옮기기 전에 스택을 키움) `spawn`의 인자나 결과가 새 스레드 스택(511칸)보다 크면 `@memcpy`가 끝을 넘겨 쓴다. 'resize of invalid memory' · segfault · 'cast causes pointer to be null'이 난다. N-100과 같은 일이 spawn에서 나는 것이다. 발견 당시: crash | 메모리 오류 |  | 닫힘 | 실행 확인(`ex/10n/n114_spawn_big_arg.cy`, `[2000]int` 인자 · 결과: rs13 · dbg13 모두 `42`) |
| N-115(같은 리뷰) | (닫힘 2026-12-20: `declareType` 뒤에 다시 찾음) `?int`를 돌려주는 extern 몸체에서 끝에 'write after free'가 난다. `cgen.genFuncForwardDecl`이 심볼 표 포인터를 잡아 두었다가, `declareType`이 표를 키운 뒤에 그 포인터로 쓴다. 발견 당시: write after free | 메모리 오류 |  | 닫힘 | 실행 확인(`ex/10n/n115_extern_body_opt.cy`의 `?int` 몸체: rs13 · dbg13 모두 `1`, dbg13에 'write after free' 없음) |
| N-116(같은 리뷰) | (닫힘 2026-12-20: `.result` 선언이 `error` 타입도 선언) `!int`를 돌려주는 extern 몸체에서 컴파일러가 'Missing csym: error'(`cgen.declareType`의 `.result`)로 panic한다. 발견 당시: 컴파일러 panic | 컴파일러 결함 |  | 닫힘 | 실행 확인(같은 파일의 `!int` 몸체: rs13 · dbg13 모두 `2`) |
| N-117(2026-12-20, M5 Fable 리뷰) | (닫힘 2026-12-20) M5 회귀다. 한 문장에서 큰 호출 결과의 필드를 여럿 읽으면(`mk(0).x + ... + mk(8).x`, `[8000]int`) 임시값을 문장 끝까지 잡아 'too large' 오류가 난다. 트리 경로는 컴파일했다. 이제 호출 결과의 스칼라 필드는 작은 임시값으로 복사하고 결과를 그 자리에서 끝낸다(`mir_lower.lowerOperand`). 이 수정은 직접 필드 읽기만 덮는다. `mko(i).?.x` · `mkr(i)!.x` · 관리 타입 · `mk(i).get()` · `mk(i).pad[i]`는 여전히 'too large'이고 0.5.12도 같다. 발견 당시: CompileError(기대 `36`) | 회귀 |  | 닫힘 | 실행 확인(`ex/10n/n117_big_result_fields.cy`: rs13 · dbg13 모두 `36`. 남은 꼴 `ex/10n/n117_leftover_opt.cy`의 `mko(i).?.x` 아홉 개는 'The function's locals and temporaries are too large. …') |
| N-118(같은 리뷰) | (닫힘 2026-12-20: `mir_lower.lowerStmt`가 `breakpoint`를 냄) IR `breakpoint` 문(`@breakpoint()`)을 쓰면 'Internal error'가 난다. MIR이 이 문을 내리지 않기 때문이다. 스크립트는 `checkIntrinsicUse`가 막아 닿지 않았다 | 컴파일러 결함(잠재) |  | 닫힘 | 코드 판독(`src/mir_lower.zig:291` `.breakpoint => try self.push(.breakpoint, node)`). 스크립트로는 닿지 않아 실행하지 않았다 |
| N-119(2026-12-20, N-85 Fable 리뷰) | (닫힘 2026-12-20: `sema_borrow.holdRefTarget`이 참조로 바로 읽는 필드도 숨은 지역 변수로) 람다가 잡은 `p ^P`의 `&&p.x`가 'Expected parent local.' 오류다. `&&p.*.x`는 됐다. 전역 변수 `^P`의 `&&G.x`도 같은 오류였다. N-85 전부터 있었다. 발견 당시: CompileError(기대 `202`) | 컴파일러 결함(거절) |  | 닫힘 | 실행 확인(`ex/10n/n119_captured_ref_field_exborrow.cy`: rs13 · dbg13 모두 `202` · `101`) · 회귀 시험 확인(`src/test/functions/closure_ref_field_ex_borrow.cy`) |
| N-120(2026-12-20, `s.spawn` 시험 중) | (닫힘 2026-12-21, 시험 `memory/undef_local*.cy`, `concurrency/spawn_undef_future.cy`) `var fut Future[T] = undef` 뒤에 `fut = spawn f()`처럼 관리 값을 대입하면, 대입이 정의되지 않은 옛 값을 해제한다. Debug에서 `heap.checkDoubleFree`의 'attempt to use null value'가 난다. `s.spawn` 전부터 있었다(HEAD에서 재현). 재현은 `fn plain() -> int:` 안의 `var fut Future[Map[str, int]] = undef` · `fut = spawn build(3)`이다. 이제 `undef`로 선언한 관리 타입 지역 변수는 첫 대입 전까지 죽은 상태다(`sema.Local.undef_init`, 이동된 지역 변수와 같은 길). 첫 대입은 해제하지 않는다. 값 없이 읽거나 바깥 블록에서 대입하면 컴파일 오류다. `*x`는 값이 생긴 것으로 본다. 발견 당시: Debug panic | 컴파일러 결함 |  | 닫힘 | 실행 확인(`ex/10n/n120_undef_future.cy`: rs13 · dbg13 모두 `3`. `src/test/memory/undef_local.cy` · `concurrency/spawn_undef_future.cy` 통과, `undef_local_read_error.cy`는 '`s` has no value yet: it was declared with `undef` at 2:17. …') · 회귀 시험 확인(같은 파일들) |
| N-121(2026-12-21, `s.spawn` verify 중) | (닫힘 2026-12-21, 회귀 시험 lib 'A stop right after a buffer is allocated frees the buffer with its length.') lib 시험 'cl_vm_interrupt stops a peg match without a failed match.'가 가끔(ReleaseSafe 30번에 2번) Bus error로 죽고, 시그널 처리기가 다시 fault를 내면 멈춘다. Debug 스택은 `handleStop` → `handleInterrupt` → `thread.panic` → `freeHeapPages` → `destroyObject` → `Heap.freeBigObject` → `Allocator.free`이고 여기서 fault가 난다. 처음에는 interrupt가 peg 매칭 중 닿을 때 이미 풀린 큰 객체를 다시 푸는 것으로 보았다. `s.spawn` 전부터 있었다(HEAD worktree에서 재현). 밝혀진 원인은 버퍼의 할당과 길이 대입이 나뉜 것이다. `RawBuffer.@init` · `new_slice_buffer` · `@init_astr_undef` 등이 `@new_object_undef` 호출과 길이 대입을 따로 해서, 호스트 호출 직후의 정지(vm.c)가 길이 없는 버퍼를 sweep에 남겼다. 이제 바인딩 `@new_buffer_undef`가 할당과 함께 길이를 쓴다. 발견 당시: Bus error · 멈춤 | 런타임 결함(경쟁) |  | 닫힘 | 회귀 시험 확인(`src/lib_test/limits.zig`의 'A stop right after a buffer is allocated frees the buffer with its length.', adade453 lib-test 214개 통과). 30번에 2번꼴이던 경쟁이라 따로 재현하지 않았다 |
| N-122(2026-12-21, 예제 `tree_size.cy` 리뷰) | (닫힘 2026-12-21, `project_scope_spawn.md` 끝 절, 시험 `concurrency/scope_spawn_cancel_deep.cy`) 깊게 중첩된 `s.spawn`(스레드 안의 scope가 다시 `s.spawn`)에서 바깥 scope의 deadline과 취소가 아래 단계에 늦게 닿는다. 취소 요청은 직계 자식 스레드의 상태(`FutureSyncState.cancel`)에만 쓰인다. 손자는 제 부모가 자기 scope의 `run`에서 그 요청을 보고 다시 취소할 때 받는다. 부모가 큐 작업을 돕거나 계산 중이면 그동안 아래가 계속 돈다. 재현은 `review_tree/syn.cy`다(depth 12 fan 2, `timeout(50ms)`가 전체 스캔과 같은 1.66s). 고칠 길로는 자식 상태에 조상 상태를 이어 `cancelRequested()`가 조상 체인을 보게 하는 것을 적었다. 이제 조상 취소 체인 `FutureSyncState.parent`가 있고, 먼저 취소된 future의 `await`는 취소를 기다린다. 발견 당시: 취소 지연 | 런타임 한계 |  | 닫힘 | 실행 확인(`src/test/concurrency/scope_spawn_cancel_deep.cy` 직접 실행: rs13 4.3초, dbg13 21.9초에 통과) · 회귀 시험 확인(같은 파일) |
| N-123(같은 작성 중) | (닫힘 2026-12-21, 시험 `control_flow/for_iter_ex_borrow.cy` 외 여덟) `for xs \|d\|: d.path = ...`가 복사본의 필드만 바꾸고 아무 오류 없이 지나간다. 원소는 그대로다. 원소를 고치며 도는 캡처(`\|&&d\|`)는 없어서 'Expected a variable name in `\|x\|`.' 파싱 오류다. 예제는 `for 0..xs.len() \|i\|: xs[i].path = ...`로 썼다. 이제 `for xs \|&&x\|`를 쓸 수 있다. 파서가 이것을 색인 반복으로 풀고 본문 처음에 `x := &&xs[i]`, 끝에 `_ = x`를 둔다(`ForRangeStmt.ex_iterable`, sema `checkExIterable`). 리스트와 벡터의 복사 캡처에서 필드에 대입하면 컴파일 오류다(`Local.elem_copy`). 발견 당시: 조용한 오동작 | 언어 마찰 |  | 닫힘 | 실행 확인(`ex/10n/n123_for_copy_capture.cy`의 `\|&&d\|`: `a!b!`. `n123_for_copy_capture_error.cy`: '`d` is a copy of the element, and this changes only the copy. Write `\|&&d\|` to change the elements in place, or assign the copy to a new variable.') · 회귀 시험 확인(`src/test/control_flow/for_iter_ex_borrow.cy`) |
| N-124(2026-12-21, N-59 리뷰) | (0.5.13 뒤 고침, 2026-12-22 `f3dd45bc`, 시험 `concurrency/ref_cycle_live_thread.cy`) 실제 구멍은 프로그램 끝의 순환 panic이었다. `VM.checkCycles`가 스레드를 멈추지 않고 힙을 쓸고 `runCleanups`를 불렀다. future를 버렸을 때와 순환 안의 객체가 쥐고 있을 때 모두 크래시했다. 이제 먼저 `stopSpawnedThreads`를 부른다. `os_watch`도 같은 길로 닫혔다(코드 근거, 수정 전 크래시는 재현 못 함). main panic과 중단은 `handleInterrupt`가 spawn 스레드를 멈춘 뒤 정리하므로 처음부터 안전했다. (처음 적은 추정) `Process`의 메서드(`procOp`)가 `procLookup`으로 받은 raw `*CmdProc`를 표 잠금 밖에서 쓰며 막힐 수 있다(`read_line` · `wait`). 그 사이 다른 스레드의 정리(main panic의 `runCleanups`)가 `procCleanup`으로 해제하면 use-after-free다. N-60과 같은 일이 `Process`에서 나는 것이다. `os_watch`의 `lookup`도 같은 꼴인지 볼 것 | use-after-free(종료 경로) | 사용 중 표시 없이 해제 | 열림(0.5.13 뒤 고침) | 실행 확인(`repro/n124_ref_cycle_live_thread.cy`: rs13 · dbg13은 'panic: reached unreachable code'(`std/Io.zig` `toIndex`의 assert) 뒤 종료 134, rshead · dbghead는 'Reference cycle: 2 heap objects … `Node` x2' panic, 종료 1) |
| N-125(2026-12-21, N-59 재리뷰) | (`File`을 보내다 핸들 한도로 복제가 실패하는 panic도 이 길을 탄다, 2026-12-22 `File.@send` 리뷰) (기존. 2026-12-29 고침. 원래 재현 `rev59b_cases/f2.cy` · `f3.cy` 대신 `repro/n125_thread_leak_send_panic.cy`) `@new_thread` 뒤에 인자의 `@send`가 panic하거나 스레드 시작이 실패하면 그 `Thread`가 해제되지 않는다(Debug 'leaked ... thread.zig'). `spawn`을 되풀이하던 스레드가 그 사이에서 멈출 때(프로그램 끝, main의 panic)도 같다(2026-12-29). | 누수 | 시작 전 실패 경로에 `deinit`이 없다 | 고침(`@new_thread`가 만든 스레드를 만든 쪽 `Thread.unstarted`에 두고 `@start_thread`가 성공하면 뺀다. 만든 쪽의 힙을 panic · 멈춤으로 쓸 때(`freeHeapPages`) 남은 스레드의 힙을 쓸고, 그 스레드 몫의 cleanup을 바로 돌리고(먼저 보낸 `Conn` · `File`의 핸들이 닫힌다), 해제한다. `spawn` · `s.spawn`은 인자를 보내는 동안 `@no_suspend_scope`를 잡아, fiber가 그 사이에서 멈추거나 취소되지 않는다(리뷰: 버려진 fiber가 남긴 스레드가 VM 끝에서 abort). `VM.deinit`은 `data`를 놓기 전에 main의 남은 것을 푼다. 시험 `concurrency/spawn_unstarted_thread` · `spawn_unstarted_main_panic` · `spawn_send_suspend_panic`) | 실행 확인(`repro/n125_thread_leak_send_panic.cy`: dbg13이 'panic: bad send' 뒤 'leaked' 블록 5개, 할당 자리 `core.zig` `new_thread` · `thread.zig` `init` · `stackGrowTotalCapacityPrecise` · `heap.zig` `growHeapPages`. rs13은 panic만 보인다) |
| N-126(2026-12-21, N-59 리뷰) | (0.5.13 뒤 `File`은 고침, 2026-12-22, 시험 `concurrency/spawn_send_file.cy`, 2026-12-23 실제 x86_64 Windows PC에서도 통과. `os.trap`과 `f.@send(dst)`를 부르지 않은 파일은 남음) 사용자 `@send(dst)`가 만든 자원(다시 연 `File`, `os.trap`)은 보내는 스레드의 정리로 잡힌다. 그 뒤 보내는 spawn 스레드가 panic하면 받는 쪽이 쥔 fd가 닫힌다. 번호가 재사용되어 다른 파일에 쓰일 수 있다. 받는 스레드의 panic은 그 자원을 정리하지 않는다. main이 보낸 것도 같다. `File`은 `File.@send`가 핸들을 복제해 `dst`의 정리로 등록하게 고쳤다(`os._fd_guard_for`). 사용자 `@send`는 `f.@send(dst)`로 넘긴다. 재현 `repro/n126_send_resource_owner.cy`(`rev59_cases/b4.cy`의 부모를 panic하게 바꾼 꼴) | 자원 소유 | 정리의 owner를 옮기는 길이 없다. `File` · `Trap`에 owner를 `dst`로 옮기는 `@send`를 두는 것이 근본이다. 지금은 그 길이 없는 대가로, 결과를 drop하기 전의 disown이 결과가 쥔 자원을 결과 `@deinit`의 panic에서 정리하지 않는다(`rev59d_cases/d1af.cy`). 이 결함이 풀리면 그것도 되돌릴 수 있다 | 열림 | 실행 확인(`repro/n126_send_resource_owner.cy`: rs13 · dbg13 · rshead 모두 `child wrote -1`, 파일은 빔. 보내는 스레드의 panic이 자식이 쥔 fd를 닫았다) |
| N-127(2026-12-14, 0.5.11 리뷰 후보) | (2026-12-22 고침, 한도 일부는 남음, f5d93cc8 · e5934ece · f42e17fa, `project_compiler_limits.md` "큰 리터럴", 시험 `types/literal_large*.cy`) 리스트 · 맵 리터럴이 65535바이트(정수 8191개)를 넘으면 컴파일 오류였다. 원소를 먼저 프레임 벡터 `[N]T`에 담기 때문이다. 이제 원소 전체가 값 크기 한도보다 크면 `sema_init.LargeLit`이 힙의 `[]T`에 넣는다(`Slice.@lit_new`). 단순 원소는 `min(32, 65535 / 크기)`개씩 조각 벡터에 모아 `@lit_push_span`으로 옮긴다. 호출이 든 원소는 하나씩 `@lit_push`로 넣고 그 식의 숨은 지역 변수를 바로 끝낸다. Fable 리뷰 두 차례가 조각 벡터의 옛 원소 누수, `@lit_push` 인자의 참조 누수, 2047바이트 넘는 원소의 조각 한도, 식별자 원소 10만 개가 0.8초 · 1.5 GB를 쓰는 것을 찾아 고쳤다. 남은 것은 셋이다. 한도 아래에서 원소마다 호출이 있으면 약 250개부터 'Too many local variables'다. 원소마다 호출이나 분기가 있으면 MIR 배정(`mir_bc.assignRegs`)이 원소 수의 제곱이다(5만 개 1.1초 · 2.8 GB, 문장으로 써도 같음). 복사할 수 없는 원소와 지역 변수에 담는 span 리터럴은 한도를 그대로 뒀다. 발견 당시: 컴파일 오류 | 맞는 프로그램 거부(자원 한도) | 리터럴이 언제나 프레임 벡터를 거친다 | 부분 | 실행 확인(`repro/n127_n128_gen.py`로 만든 파일: 정수 20000개 리스트 · 9000쌍 맵 · 호출 원소 9000개는 rs13 · dbg13 통과. 남은 것: `h(i)!` 원소 300개는 'Too many local variables. A function can have at most 256 locals, including hidden temporaries.', `if` 식 원소 20000개는 rs13 컴파일이 1.2초 만에 RSS 3 GB를 넘어 중단. `src/test/types/literal_large_nocopy_error.cy` · `literal_large_span_local_error.cy`의 오류 문구도 확인) · 회귀 시험 확인(`src/test/types/literal_large*.cy`) |
| N-128(2026-12-14, 0.5.11 리뷰 후보) | (2026-12-22 고침, 한도 일부는 남음, a15b7059 · 3cadbd43, `project_compiler_limits.md` "산술 체인", lib-test `A chain of 900 arithmetic operators compiles on a 4 MiB stack.`) `a + b + c ...`가 257항부터 중첩 한도 오류였다. sema가 왼쪽으로 재귀하기 때문이다. sema만 풀면 MIR 낮추기의 재귀가 Debug 16 MiB worker(`cy.eval`)에서 800항부터 크래시였다(리뷰가 찾음). 이제 sema `semaArithLeft`가 왼쪽 가지를 모아 안쪽부터 반복으로 분석하고(a15b7059), `mir_lower.lowerChainLeft`가 64단 넘는 체인을 반복으로 낮춘다(3cadbd43). 한도는 파서의 것(약 990항)이다. Fable 리뷰 두 차례가 256항 미만의 출력 동등성과 29가지 형태의 낮추기 동등성을 확인했다. 남은 것은 셋이다. `const X = Y + Y + ...` 초기값은 cte가 재귀해 Debug 4 MiB에서 250항, 16 MiB에서 990항이 넘친다(전부터). `str` `+`와 연산자 메서드 체인은 단마다 숨은 지역 변수가 생겨 약 250항에서 지역 변수 한도에 걸린다(N-127 남은 것과 같은 뿌리). `and` · `or`는 단마다 중첩이 한 단 는다. 발견 당시: 컴파일 오류 | 맞는 프로그램 거부(자원 한도) · 호스트 crash(잠재) | 왼쪽 결합 트리를 재귀로 도는 sema · MIR · cte | 부분 | 실행 확인(같은 스크립트: 900항 `+`는 rs13 · dbg13 모두 `900`, 1100항은 'The code nests too deeply. The parser can nest at most 1000 levels …'. 남은 것: `str` `+` 300항은 'Too many local variables. …', `and` 300항은 '… can nest at most 256 levels …'. `const X = Y + …` 300항은 CLI에서 통과했고 4 MiB 스택 호스트 조건은 돌리지 않았다) · 회귀 시험 확인(`src/lib_test/compile.zig`의 'A chain of 900 arithmetic operators compiles on a 4 MiB stack.') |
| N-129(2026-12-22, N-101 리뷰) | (닫힘, 2026-12-22: `sema_type.requireFuncTypeArg`가 `Generator` · `Func` · `OpaqueFunc`의 인자를 검사) `Generator[int]`처럼 인자가 함수 타입이 아닌 것을 파라미터로 쓰면 컴파일러가 'Expected .func_ptr, found .int.'(`mir_lower.zig` `generatorNextType`)로 panic한다. 재현 `fn f(x Generator[int])`. `Func[int]`는 문구 없이 'error: EvalError'만 낸다. 발견 당시: 컴파일러 crash | 컴파일러 결함 | 템플릿 인자가 함수 타입인지 검사하지 않는다 | 닫힘 | 실행 확인(`ex/10n/n129_a.cy` · `n129_b.cy`: '`Generator` takes a function type, such as `Generator[fn() -> int]`. Found `int`.', `Func`도 같은 꼴) |
| N-130(2026-12-22, N-101 리뷰) | (닫힘, 2026-12-22) `fn (&Dyn[Shape]) foo()`처럼 `Dyn`을 수신자로 선언하면 'CompileError: TODO'(`sema_resolve.zig` `ensureDeclNamePath`)가 난다. `Set[Any]` · `Map[str, Any]`의 'Error: FoundDependentType'도 내부 문구가 새는 같은 부류다. 이제 `reportDeclParent`가 이유별로 문구를 낸다. 묶이지 않은 템플릿 파라미터의 자리표시자는 `Any`에서 `dependent`로 바꿔, 사용자가 쓴 `Any`와 구분한다. 발견 당시: 내부 문구 | 컴파일러 진단 |  | 닫힘 | 실행 확인(`ex/10n/n130_dyn_receiver.cy`: '`foo` can not be declared for `Dyn[Shape]`. Declare a default method in the trait, or a function that takes a `&Dyn[Shape]`.'. `n130_b.cy`의 `Set[Any]`: '`Any` is not the type of a value. It can not be held by `Set[Any]`. …') |
| N-131(2026-12-22, N-130 리뷰) | (닫힘, 2026-12-22, 시험 `modules/cy_session_failed_template.cy`) 세션(`persist_main`)에서 `fn f(x Set[Any])`가 실패한 뒤, 유효한 다음 입력(`a + 1`) 하나가 'The template could not be expanded with these arguments because of an earlier error.'로 실패한다. 그다음은 정상이다(N-130 전에는 세션 끝까지 'FoundDependentType'). 실패한 컴파일이 남긴 `Map[Any, bool]`을 `resolveCarriedTypes`가 다시 풀다 오류를 올리는 것으로 보인다(추측). 또 세션에서는 `fn f(x Map[str, Any]) -> int`가 오류 없이 통과한다(파일 모드는 오류). 고치면서 원인이 추측대로임을 확인했다. 이제 이월한 타입이 풀리지 않으면, 그 사이 새로 펼친 것 중 풀리지 않는 심볼과 함수를 `Chunk.dropped_syms` · `dropped_funcs`로 옮긴다(`compiler.dropFailedExpansions`). 리뷰가 찾은 변형도 고쳤다. 다른 오류로 먼저 멈춰 `Set[Any]`가 예약만 된 뒤 그 메서드 `text`가 남는 경우다. 이월 단계 뒤에는 `compile_seq`를 올려, 같은 실패가 연달아 와도 제 오류를 낸다. 뒤쪽 `Map[str, Any]`는 세션 차이가 아니라 파일 모드도 같아 N-132로 옮겼다. 발견 당시: 유효한 입력 거부 | 컴파일러 결함(세션) | 실패한 인스턴스의 이월 | 닫힘 | 실행 확인(회귀 시험 `src/test/modules/cy_session_failed_template.cy`를 rs13 · dbg13로 직접 실행, 통과) · 회귀 시험 확인(같은 파일) |
| N-132(2026-12-22, N-131 확인 중) | (닫힘, 2026-12-22, 시험 `types/unsized_type_args.cy`) 크기 없는 타입을 넣은 템플릿 인스턴스가 선언만 있으면 통과한다. `fn f(x Map[str, Any]) -> int`, `fn f(x []Any)`, `type T: m Map[str, Any]`가 그렇다. 값을 만들 때(`Map[str, Any]{}`, `f({})`)에야 'The type `Any` has no size. It can not be the type of a field.'가 난다. 파일과 세션 모두 같다. `Set[Any]` · `?Any`는 선언에서 오류다. 이제 `sema_type.requireHeldTypes`가 core 구조체 템플릿의 타입 인자를, `requirePointee`가 `^T` · `&T` · `Ptr[T]`의 대상을 검사한다. trait 선언 안의 `&Self`도 거부한다. `Self`가 trait 자신이라 구현할 수 없던 선언이다. 확인 중에 찾은 `[]Shape{Sq{w: 1}}`의 컴파일러 panic('TODO: .generic_trait size')도 함께 닫았다. 발견 당시: 늦은 오류 | 컴파일러 진단 | 템플릿 인자의 크기를 선언에서 검사하지 않았다 | 닫힘 | 실행 확인(`ex/10n/n132_a.cy` ~ `n132_d.cy`: `Map[str, Any]` 파라미터 · `[]Any` · 필드 모두 선언에서 '`Any` is not the type of a value. It can not be held by …', `[]Shape{Sq{w: 1}}`는 'The trait `Shape` is not the type of a value. It can not be held by `[]Shape`. Use a reference `^Dyn[Shape]`.') · 회귀 시험 확인(`src/test/types/unsized_type_args.cy`) |
| N-133(2026-12-22, N-79 리뷰) | (0.5.13 뒤 고침, 2026-12-22 `79662d1f`: 자리를 인자 뒤에 찾음, `sema_move.finishGlobalTake`, 시험 `memory/global_take_after_args.cy`) 우변이 참조를 바꾸면 `Map` 쓰기와 `<<`의 값이 옛 객체로 가서 사라진다. `swap`이 `^T` 전역 변수 `R`을 바꿀 때의 `R.m['a'] = swap()`, `R.xs << swap()`이 그렇다. `^Map`을 거친 `R.mm[k].*[k2] = swap()`도 같다. 필드와 리스트 원소의 대입은 새 객체에 쓴다. 메모리는 안전하다 | 조용한 오답(드묾) | `&&` 수신자를 꺼내 두는 `sema_move.takeGlobal`이 인자 전에 자리를 정한다(`checkWrite`가 참조를 잡음) | 열림(0.5.13 뒤 고침) | 실행 확인(`repro/n133_global_take_after_args.cy`: rs13 · dbg13은 `false` · `0`(값이 옛 객체로), rshead · dbghead는 `true` · `1`) |
| N-134(2026-12-22, 0.5.13 준비) | (0.5.13 뒤 고침, 2026-12-22 `79662d1f`, `project_program_deinit_order.md` 끝 절, 시험 `memory/global_deinit_order` 등) 뒤에 선언한 전역 변수의 `@deinit`이 앞에 선언한 전역 변수에 쓰면(`global DONE []int = {}`, `global G D = ...`, `@deinit`에서 `DONE << 1`) 이미 소멸한 리스트에 넣는다. 프로그램 끝에서 전역 변수를 선언 순서로 소멸하기 때문이다. 0.5.12 뒤 HEAD(`b9348c11`)도 같다. 순서를 바꿔 선언하면 정상이다. 0.5.13에서는 세션(`persist_main`)의 힙 값 전역 변수가 둘째 입력에서 use-after-free로 호스트를 죽인다(같은 뿌리, 검증 칸). 이제 선언 역순으로 소멸하고, 소멸한 전역 변수를 쓰면 panic한다(`vm.zCheckGlobal`). REPL이 입력마다 전역 변수를 소멸해 다음 입력이 'Double free'로 죽던 것도 같은 뿌리로 고쳤다 | 메모리 안전(종료 때만) | `emit_chunk_deinit_func`가 전역 변수를 선언 순서로 소멸한다 | 열림(0.5.13 뒤 고침) | 실행 확인(`repro/n134_global_deinit_order.cy`: rs13 · dbg13은 `end` 뒤 'Reference cycle: 1 heap object … `RawBuffer` x1' panic, rshead · dbghead는 `end`, 종료 0. 세션 쪽 `repro/n134_session_global.cy`: rs13은 둘째 입력에서 'Segmentation fault at address 0xaaaaaaaaaaaaaaa6' 뒤 종료 134, dbg13은 'Retaining untracked heap object', rshead는 `1` · `2` · `3`) |
| N-135(2026-12-22, N-134 리뷰) | (열림. 0.5.13에서는 use-after-free, 0.5.13 뒤 `79662d1f`가 안전한 panic으로 바꿨고 한계는 남음) 불러온 모듈의 힙 값 전역 변수는 세션의 panic 뒤, 또는 세션이 아닌 VM의 다음 eval에서 `cl_vm_reset` 전까지 쓸 수 없다. `use`를 다시 해도 초기화하지 않는다. 0.5.13은 그 전역 변수의 해제된 값을 그대로 써서 호스트 프로세스가 segfault한다. `79662d1f` 뒤로는 'Cannot use the global …' panic이다 | 한계 | `rt_inited`가 스윕 뒤에도 남는다(`global_init.runsInit`). 0.5.13에는 소멸한 전역 변수의 표시(`vm.zCheckGlobal`)도 없다 | 열림 | 실행 확인(`repro/n135_module_global_next_eval_host.c`, 0.5.13 `libcyber.a`에 링크: 첫 eval은 성공, 같은 모듈을 쓰는 둘째 eval에서 프로세스가 SIGSEGV(종료 139)) · 코드 판독(f3dd45bc의 동작은 `src/lib_test/session.zig` 'A global that holds heap values lives through a session, until a panic.'의 기대값으로 읽음. HEAD libcyber로는 돌리지 않았다) |
| N-136(2026-12-22, N-133 리뷰) | (0.5.13과 f3dd45bc 모두. 2026-12-31 고침) 제자리 호출의 인자가 borrow를 돌려주는 호출이고 그 안에서 받는 쪽 참조를 바꾸면 값이 옛 객체로 간다. `viewx`가 `R = mk()` 뒤 `b.span()`을 돌려주는 `R.xs.append(viewx(&loc))`가 그렇다. `L[0].xs.append(vf(&loc))`에서 `vf`가 `L` 앞에 넣으면, 돌려놓는 자리가 새 원소라 그 원소의 리스트를 덮어쓴다. 전부터 있었다. 메모리 오류는 보지 못했다 | 조용한 오답(드묾) | borrow는 `_seq`에 담을 수 없어 인자가 `finishGlobalTake` 뒤에 돈다. 고침: N-223 1단계로 빌림을 돌려주는 호출을 제 차례에 빌림 타입 `_seq`에 담는다(`holdLateCall`). `finishGlobalTake`는 그 지역 변수를 원래 호출로 본다(`heldBorrowOrig`) | 고침(2026-12-31, 시험 `functions/eval_order_borrow_call_arg.cy`) | 실행 확인(`repro/n136_borrow_arg_replaces_receiver.cy`: rs13 · dbg13 · rshead 모두 `0`. 값이 옛 객체로 갔다) |
| N-137(2026-12-22, N-133 리뷰) | (2027-01-02 닫힘, 0.5.13과 f3dd45bc 모두) 전역 변수의 필드 `R.b`에 부른 `&&self` 메서드가 suspend한 채 fiber가 취소되면 `R.b`가 빈 값으로 남는다. 전부터 있었다 | 값 유실(취소 때만) | 취소 경로가 `sema_move.restoreGlobal`의 되돌리기를 하지 않는다 | 닫힘(2027-01-02 확인): 원소 `@deinit` 안의 `suspend`가 이제 'Cannot suspend while a list or a map runs the `hash`, `==`, `@copy` or `@deinit` of an element, ...' panic이라 그 상태로 취소될 수 없다 | 실행 확인(`repro/n137_cancel_inplace_method.cy`, `R.b.remove(1)`이 원소 `@deinit`에서 멈춘 채 취소: rs13 · dbg13 · rshead 모두 `suspended: 0` · `cancelled: 0`. 남은 원소 둘이 사라진다) |
| N-138(2026-12-22, N-133 리뷰) | (2027-01-02 닫힘, 0.5.13과 f3dd45bc 모두) 사용자 `@index_addr`가 돌려준 자리의 제자리 호출이 늘 panic이다. 전역 변수 `v`의 `v[0].arr << 4`가 'Cannot change `v[0].arr` while a call or a loop up the stack borrows `v`'다. 전부터 있었다 | 멀쩡한 코드 거부 | `@index_addr`의 수신자 표시가 문장 끝까지 남는다(추정) | 닫힘(2027-01-02 확인): 다른 변경으로 이미 고쳐졌다. `repro/n138_index_addr_place_call.cy`가 `1`을 찍고 끝난다(종료 0) | 실행 확인(`repro/n138_index_addr_place_call.cy`: rs13 · dbg13 · rshead 모두 'Cannot change `v[0].arr` while a call or a loop up the stack borrows `v`, which shares its memory: …' panic) |
| N-139(2026-12-22, N-124 리뷰) | (열림, 코드 판독) `VM.stopSpawnedThreads`가 스레드를 멈추는 동안 호스트가 `cl_vm_interrupt`를 부르면 그 요청이 지워진다. eval이 panic으로 끝나는 중이라 영향은 작다 | 중단 요청 유실(드묾) | 플래그를 2로 바꾼 뒤 값을 보지 않고 0으로 되돌린다. 2일 때만 되돌리면 된다 | 열림 | 코드 판독(`src/vm.zig:611` `stopSpawnedThreads`: `cmpxchgStrong(0 → 2)`가 성공하면 `wait_idle` 뒤 값을 보지 않고 0을 쓴다. 0.5.13에서는 `handleInterrupt`(`thread.zig:917`)와 `vm.zig:260`이 부른다). 시간 창이 좁아 재현을 만들지 못했다 |
| N-140(2026-12-22, 여러 choice `case` 구현 리뷰) | (0.5.13 뒤 고침: 84825676 `sema_switch.CasePayloads`, 시험 `control_flow/switch_choice_fall_capture_error.cy`) choice `switch`에서 본문 없는 `case .c`가 payload 타입이 다른 `case .s \|x\|: ...`로 이어지면, 타입 검사 없이 `.c`의 `int`를 `str` 포인터로 읽는다. `g(.c(123456))`이 'Segmentation fault at address 0x1e23c' 뒤 2차 panic을 내고 종료 134로 끝난다(dbg13은 'Retaining untracked heap object: heap.HeapObject@1e240'). 반대 방향(`case .s` 뒤 `case .c \|x\|: return x`에 `.s('abc')`)은 조용히 `0`이다. 0.5.10(rs10)도 같다. 84825676은 'One capture takes payloads of one type: `.c` has `int` and `.s` has `str`. Give each its own `case`, or leave out the capture.' 컴파일 오류를 낸다 | 건전성 구멍 · type confusion → 호스트 abort, 조용한 오답 | 본문 없는 `case`는 다음 `case`의 본문으로 이어진다. 그런데 캡처의 타입은 캡처를 적은 `case`의 payload로만 정했고, 이어져 온 `case`의 payload 타입과 맞춰 보지 않았다 | 열림(0.5.13 뒤 고침) | 실행 확인(`repro/n140_switch_fall_int_as_str.cy`: rs13 `abc!` 뒤 segfault · 134, dbg13 'Retaining untracked heap object', rs10 같음. `repro/n140_switch_fall_str_as_int.cy`: rs13 · dbg13 · rs10 `7` · `0`, 종료 0. 84825676 Debug 빌드는 둘 다 위 컴파일 오류) |
| N-141(2026-12-22, 같은 리뷰) | (열림, 84825676 뒤의 한계. 0.5.13에는 해당 없음) 본문 없는 `case .a, .b`가 든 함수를 `const A = f(V.b(5))`로 평가하면 84825676에서 'CompileError: Unsupported'(위치는 그 `case`와 `const` 줄)가 난다. 같은 호출의 실행 시간 결과는 맞다(`5`). 한 `case`에 choice의 case 여럿(`case .a, .b`)을 적는 문법은 84825676이 들였고, 0.5.13에서는 그 문법이 'CompileError: TODO'다. 본문 없는 `case`가 하나뿐이면(`case .a` 뒤 `case .b \|x\|`) 0.5.13의 cte도 맞게 평가한다 | 맞는 프로그램 거부(컴파일 타임 한정) | cte의 `switch` 해석기(`cte.zig` `switchCaseInner`)가 choice의 case를 여럿 적은 본문 없는 `case`를 다루지 않는다(계통 D: 두 번째 해석기) | 해당 없음(0.5.13 뒤 생긴 한계, 열림) | 실행 확인(`repro/n141_cte_multi_case_fall.cy`: 84825676 Debug 빌드 'CompileError: Unsupported', `const` 줄을 뺀 꼴은 `5`. rs13 · rshead는 'CompileError: TODO'. choice의 case가 하나인 꼴 `ex/10new/fall_cte.cy`는 rs13 · dbg13 `5`, rs10은 컴파일러 panic 'access of union field 'ct_value' while field 'value' is active' · 134) |
| N-142(2026-12-22, 06장 재검증) | (0.5.13 뒤 고침, 2026-12-23, 시험 `memory/map_index_hash_change_panic.cy` · `map_get_or_put_eq_change_panic.cy`) `h.m[k].append(v)`의 `m[k]` 자리(`Map.@index_addr`)는 키의 사용자 `hash`를 부른다. 그 `hash`가 전역 변수를 거친 별칭으로 그 맵을 바꾸면(`g.?.m = {}`) 해제된 버퍼에 쓴다. 'Segmentation fault at address 0x1' 뒤 2차 panic이 나고 종료 134다(Linux musl 139). 같은 `hash`를 `h.m.contains(k)`로 부르면 panic 'Cannot change `g.?.m` while a call or a loop up the stack borrows `h.m`, …'으로 잡힌다. `==` 쪽은 돌리지 않았다. 매뉴얼("Changing a borrowed place through another name")과 `project_io_blocking_model.md` "남은 구멍"이 한계로 적었지만 번호가 없었다. 고친 방법은 자리를 찾는 동안만 유효한 borrow 기록이다(`sema_alias.markMapEntry`). 맵이 버리는 키 · 값의 `@deinit`과 `HashMap`의 프로그램 함수도 본다(`map_index_key_deinit_change_panic.cy` · `map_index_hash_fn_change_panic.cy`) | 건전성 구멍 · use-after-free → 호스트 abort | 타입 인자가 훅을 가진 builtin 템플릿 메서드의 호출은 실행 시간 표에 표시한다(`sema_call.instanceRunsScript`, `src/sema_call.zig:629`). 그러나 borrow를 돌려주는 메서드(`@index_addr`, `span`)는 일부러 뺐다(`:633`). 표시가 문장 끝까지 남아 `G[0].name = v`를 막기 때문이다. 그래서 `Map.@index_addr` → `HashMap.find_slot` → `key.hash()` 동안 표시가 없다 | 열림(0.5.13 뒤 고침) | 실행 확인(`repro/n142_map_index_hash_mutates.cy`: rs13 segfault · 134, dbg13 segfault, rshead · rs10 같음, musl13 139) |
| N-143(2026-12-22, N-96 재실행 중) | (0.5.13 뒤 고침, 2026-12-23, 시험 `concurrency/fiber_cancel_deinit_panic.cy` · `fiber_cancel_deinit_panic_vm.cy`) 멈춘 fiber를 `cancel`할 때 cancel pad가 돌린 지역 변수의 `@deinit`이 panic하면, ReleaseSafe CLI가 panic 문구도 trace도 없이 'unexpected 4'(`CL_ERROR_UNKNOWN`)로 끝난다(종료 1). 같은 VM을 다시 쓰면(`cy.VM`으로 eval 세 번) 호스트가 abort한다. 첫 eval은 `code=4`와 trace 없는 한 줄 요약을 낸다. 둘째 eval의 `panic('second')`에서 'thread … panic: Panic during unwinding. TODO: Abort.'가 나고 종료 134로 끝난다. Debug · trace 빌드는 'panic: deinit 7'과 온전한 trace(`R.@deinit` → `@destruct[R]` → `run` → `@fiber_entry` → `fiber_cancel` → `Fiber.cancel` → `main`)를 낸다. 0.5.10 · f3dd45bc도 같다. 고칠 때 보니 cancel이 반환 주소를 cancel pad의 시작으로 바꾸는데, 릴리스 빌드에는 그 pc의 심볼이 없었다. 이제 멈춘 자리의 심볼을 쓴다(`debug.getCancelledSiteSym`). trace 실패가 panic을 바꾸지 않으며, `unwinding`을 늘 되돌린다 | 호스트 abort(VM을 다시 쓰는 호스트 · 세션), 진단 유실 | 추정(코드로 확인하지 않음): ReleaseSafe는 디버그 심볼을 일부 명령에만 내므로 cancel pad 안의 호출 자리에 심볼이 없다. 그래서 trace 기록이 `error.NoDebugSym`으로 끝나고, eval이 `CL_ERROR_UNKNOWN`을 돌려주며 `unwinding`이 켜진 채 남는다. `project_memory_limit.md` · `project_coroutines.md`가 적은 옛 결함(`gen_next` · `gen_end`)과 같은 꼴이다 | 열림(0.5.13 뒤 고침) | 실행 확인(`repro/n143_cancel_deinit_panic.cy`: rs13 · rshead 'unexpected 4' · 종료 1, dbg13 · trace13은 정상 panic 보고. `repro/n143_cancel_deinit_panic_host.cy`: rs13 · rshead · rs10 `code=4` 뒤 'Panic during unwinding. TODO: Abort.' · 134, dbg13은 `code=3`과 trace) |
| N-144(2026-12-22, 07장 재검증) | (0.5.14 뒤 고침, 2026-12-23) `scope` 안 fiber N개가 각자 `time.sleep`하면 시작 구간이 N에 대해 제곱이다. 결과는 맞다. 0.5.10은 N과 무관하게 약 52 ms다. 0.5.13은 250 / 500 / 1000 / 2000 / 4000개에서 57 / 98 / 296 / 1120 / 4554 ms다(기계를 같이 쓰는 중의 대략값). 타이머를 fiber 밖에서 만들어 넘기면 2000개가 51 ms다. 스택을 키우는 fiber로 재면 0.5.10도 같은 제곱이므로 비용 구조는 전부터 있었다. 달라진 점은 0.5.13에서 `time.sleep` 한 번이 새 fiber 스택(64칸)을 넘기게 된 것이다(프레임 크기를 직접 재지는 않은 추정). 이제 다른 fiber를 시작한 적이 없는 스택이 옮겨질 때는 멈춘 fiber를 걷지 않는다(4000개 53 ms). 다른 fiber를 시작한 스택이 옮겨지면 여전히 전부 걷는다 | 성능 병리(0.5.10 대비 회귀) | `Thread.growStackPrecise`는 스택을 옮길 때 `Thread.patchFiberPtrs`(`src/thread.zig:1475`)로 그 스레드의 멈춘 fiber 전부의 프레임을 걷는다. scope fiber가 다른 스택을 빌릴 수 있어서다. fiber마다 첫 성장이 한 번이면 N개 × O(N)이다 | 열림(0.5.14 뒤 고침 2026-12-23, 시험 `concurrency/scope_nested_borrow_stack_grow.cy`) | 실행 확인(`repro/n144_fiber_sleep_quadratic.cy`: rs13 위 수치, rs10 51 ~ 56 ms, rshead 64 / 79 / 165 / 925 / 3928 ms) |
| N-145(2026-12-22, 08장 재검증) | (열림) 라이브러리 기본 loader가 싣는 표준 모듈 `glob` · `hash` · `term`이 libcyber 호스트에서 `use os`에 걸려 실패한다. `use hash` 한 줄이 'CompileError: Failed to load module: os' 오류다(위치는 사용자의 줄이 아니라 모듈 안 `hash:2:1`). CLI는 정상이다(CLI loader에는 `os`가 있다). `encoding` · `url` · `csv` · `binary` · `compress` · `toml` · `retry`는 라이브러리에서 실린다. lib 시험에는 `use hash` · `use glob` · `use term`이 없다 | API · 문서 불일치(기능 공백) | `compiler.default_loader`의 `mods` 표(`src/compiler.zig:2500-2525`)와 `cyber.h`의 `cl_mod_bind_glob` · `cl_mod_bind_hash` · `cl_mod_bind_term`은 세 모듈을 라이브러리 표준 모듈로 내놓는다. 그런데 그 소스가 CLI 전용 모듈 `os`를 가져온다(`src/std/glob.cy:2`, `hash.cy:2`, `term.cy:1`) | 열림 | 실행 확인(`repro/n145_lib_loader_use_hash.cy`를 adade453 `libcyber.a`의 기본 loader 호스트(`cl_vm_init` + `cl_vm_eval`)로 eval: 위 오류. rs13 CLI는 sha256 값을 찍음. f3dd45bc는 코드 판독으로 같음) |
| N-146(2026-12-22, F-271 재판정) | (열림, Debug 빌드만) F-271의 회귀다. Debug CLI로 도는 개발과 시험에서 cte 재귀가 깊은 스크립트만 느려진다. `const F = fib(25)`가 0.5.10 Debug에서 2.0 s, 0.5.13 Debug에서 29.6 s, f3dd45bc Debug에서 29.2 s 걸린다. ReleaseSafe는 0.5.10 · 0.5.13 모두 0.13 s라 배포 바이너리는 영향이 없다 | 성능(Debug 빌드, 컴파일 시간) | `1e7303fb`(N-40, 0.5.11)가 컴파일 타임 매개변수와 지역 변수의 값을 따로 할당한 칸 `*CtParam`으로 바꿨다(`src/sema_resolve.zig:385` `newSlot`). 그래서 컴파일 타임 호출마다 매개변수와 지역 변수의 수만큼 할당과 해제가 생긴다. Debug 할당기는 할당마다 스택을 기록한다(`sample`로 확인). F-271이 `Chunk.inline_eval_pool`로 없앤 것과 같은 꼴이다 | 열림 | 실행 확인(`repro/n146_cte_debug_fib.cy`: 위 시간, 출력은 모두 `75025`. 기계 부하가 큰 상태의 대략값) |
| N-147(2026-12-22, F-64 · F-139 재판정) | (0.5.13 뒤 고침, 2026-12-23: 셋을 등록함. 목록에 없는 파일을 잡는 검사는 여전히 없음) behavior 시험 파일 셋이 `src/behavior_test.zig`에 등록되지 않아 돌지 않는다: `functions/inline_arg_order.cy`, `functions/inline_ptr_args_stack_move.cy`, `memory/coalesce_ptr_stack_move.cy`. 모두 `efc4409b`(2026-12-18)가 더했고, `docs/specs/2026-12-14-mid-ir-plan.md`가 시험으로 든다. 직접 돌리면 셋 다 통과한다. `control_flow/unreachable_error.cy`는 여전히 주석으로 막혀 있다(`behavior_test.zig:1826`). 지금 문법으로는 ParseError가 나는 죽은 시험이다. f3dd45bc도 같다 | 테스트 체계 | behavior 시험은 손으로 적는 목록이고(F-64 · F-139와 같은 꼴), 목록에 없는 파일을 잡는 검사가 없다 | 열림(0.5.13 뒤 고침) | 실행 확인(`repro/n147_unregistered_tests.sh`의 대조: `.cy` 1,770개, 등록된 케이스 1,739개, 등록 안 된 것은 bench · `cli_test.cy` · `main.cy` · `stdin/stdin.cy` 말고 위 셋. 셋을 rs13으로 직접 돌려 통과) |
| N-300(2026-12-30, 박스 전송 리뷰) | (2026-12-30 고침) 인자를 보내는 사용자 `@send`가 복사본을 버리면(`_ = self.s.@send(dst)`, `_ = dst.send(&self.a)`) 보내는 스레드가 받는 스레드 힙의 객체를 해제했다. Debug는 `checkDoubleFree`의 null unwrap으로 abort했고, ReleaseSafe는 남의 힙을 고쳤다. 박스 전송 전에도 `str.@send`로 같았다 | 건전성 구멍 · 다른 힙 해제 | 복사본은 `dst`의 힙에 있는데 보내는 스레드의 지역 값처럼 release된다. 전송 표가 다른 힙에 만든 객체를 적고, 해제와 추적 개수를 주인 힙으로 돌려 고쳤다(`send_memo.zig`) | 닫힘 | 실행 확인(`a2.cy`, `a2s.cy`, `spawn_send_drop_copy.cy`: 고치기 전 Debug abort, 고친 뒤 Debug · ReleaseSafe 통과) |
| N-301(2026-12-30, N-300 리뷰) | (2026-12-31 고침) 인자를 보내는 사용자 `@send`가 복사본을 전송 밖에 두면(`g = dst.send(&self.b)` 뒤 spawn이 끝나고 `g = none`) 보내는 스레드가 실행 중인 스레드 힙의 객체를 해제한다. Debug는 `checkDoubleFree`에서 abort하고, ReleaseSafe는 박스면 조용히 망가지고 Array면 `unreachable`로 끝난다. 복사본을 보내는 스레드에서 고치면(`c += ...`) 새 버퍼가 보내는 스레드 힙에 생기고 받는 스레드가 그것을 해제한다 | 건전성 구멍 · 다른 힙 해제 | N-300의 수정은 전송 동안만 기록을 갖는다. 표가 닫히면 그 객체가 다른 힙의 것임을 모른다. 인자 전송 끝에 보낸 값을 훑어 복사본의 refcount와 참조 수를 비교하고, 남의 객체를 찾으면 `spawn`에서 panic한다(`project_send_verify.md`). 위반한 새 스레드는 VM 끝까지 버린다 | 닫힘 | 실행 확인(N-300 리뷰의 `esc.cy`, `esc_box.cy`, `esc_arr.cy`, `mut.cy`) |
| N-302(2026-12-31, `^Dyn` 전송 조사) | (2026-12-31 고침) N-301 검사(`@send_verify`)가 사용자 `@send`가 반환하는 값의 `^Dyn[T]` 필드를 몰라 첫 워드(vtable 번호)를 객체 포인터로 읽었다. 번호가 0이면 건너뛰어, 원본 객체를 새 스레드에 넘기는 섞임을 놓친다 | 건전성 구멍 · 다른 힙 해제 | 검사가 `type.info`의 `#else`로 `^Dyn`을 처리했다. `^Dyn` 전송(`project_dyn_send.md`)이 `.ref_trait`을 더해 `impl`을 세고, 복사본이면 그 타입의 `@sendObject`로 payload를 훑는다 | 닫힘 | 코드 읽기, 고친 뒤 `spawn_send_dyn_mix_panic.cy` · `spawn_send_dyn_escape_panic.cy` |
| N-303(2026-12-31, Sendable 문서 리뷰) | (2026-12-31 고침) 결과 타입의 사용자 `@send`가 필드를 보내지 않고 그대로 돌려주면(`return R{s: self.s}`) 받는 스레드가 끝난 스레드 힙의 문자열을 쥔다. Debug는 VM이 'Retaining untracked heap object'로 죽고, ReleaseSafe는 'Memory leak: 1 heap object is still alive after the thread ended: `StrBuffer` x1.' panic이다 | 건전성 구멍 · 다른 힙 참조 | N-301 검사(`@send_verify`)가 `@send_args`에만 있고 결과 전송(`Future.@take_result`)에는 없다. 결과 전송도 사용자 `@send`에 닿으면 원본을 복사 전후로 훑어, 끝난 스레드의 값을 쥐거나 바꾼 것을 잡는다(`project_send_verify.md` 결과 전송 절). 위반하면 받는 스레드가 panic하고 끝난 스레드는 VM 끝까지 버린다 | 닫힘 | 실행 확인, 고친 뒤 `spawn_send_result_mix_panic.cy` · `_mix_box_panic` · `_keep_panic` · `_change_panic` · `spawn_send_result_verify.cy` |
| N-304(2026-12-31, N-186 리뷰) | (전부터 있음. 2026-12-31 고침) 지역 변수가 같은 이름의 전역 `const`를 가리면 컴파일 시간 매개변수의 인자가 `const`를 읽는다. `const s = 5` 뒤 함수 안에서 `s := 'abcd'`, `g(s, 3)`(`fn g(%N int, x int)`)이 `N = 5`로 돈다. 오버로드에 `a str` 판이 있어도 `%N int` 판이 뽑힌다 | 조용한 오답 | `cte.eval_ident`와 호출 대상 이름이 정적 이름(`lookupStaticIdent`)만 보고 지역 변수를 보지 않았다. 지역 `const X = s`와 배열 길이 `[s]int`, 템플릿 타입 메서드의 `self.m(s)`도 같았다. 이제 `cte.lookupCtIdent`가 값 심볼(`const` · 함수 · 전역 변수)을 찾았을 때 resolve 문맥이 분석 중인 본문이면(`sema_local.ctSeesBodyLocals`: 스택의 proc의 함수나 main, 컴파일 시간 함수 펼치기 `is_inline_eval`는 아님) 보이는 지역 변수(`namesLocal`, `hide_locals_below` 존중)를 앞세워 'The local `s` hides the top-level `s` here, ...'로 보고한다(평가할 수 없음 표시라 오버로드는 다음 판으로). 지역 변수가 가린 모듈 · 타입 아래의 값(`m.k`, `E.a`)도 같다(`.accessExpr`, 리뷰가 찾음). 타입 자리의 이름은 가리지 않는다. 지역 `const`는 늦게 계산돼 선언 뒤의 지역 변수를 읽은 것으로 오판하므로 선언 자리에서 계산한다(`declareLocalConst`). 리뷰가 그 오판과 재귀 함수의 컴파일 시간 펼치기 오탐을 찾아 고쳤다 | 고침(2026-12-31, 시험 `vars/const_shadowed_by_local*.cy`). 남은 것: 두 겹 람다는 실행 시간에 전역을 읽는데(N-306) 컴파일 시간은 거부한다 | 실행 확인(`repro/n304_local_shadows_const_ct_arg.cy`) |
| N-305(2026-12-31, N-186 확인 중) | (등록, 열림, 전부터 있음) `fn g(a P, b ?int)`와 `fn g(a str, b ?int)`가 있을 때 `g({x: 1}, 3)`이 'Field `x` does not exist in `str`.'로 끝나고 `P` 판으로 가지 않는다. 정확한 판을 찾는 첫 패스에서 `str` 판이 먼저 분석된다 | 맞는 프로그램 거부 | `sema_init.semaInitLitTarget`의 `.struct_t` 분기가 `return_infer_error`에도 필드 이름을 `checkSymInitField`로 바로 보고한다(`str`은 struct 타입이다) | 열림 | 실행 확인(`repro/n305_record_lit_str_overload.cy`) |
| N-306(2026-12-31, N-186 리뷰) | (등록, 열림, 전부터 있음) 람다 안의 람다가 두 단계 위 함수의 지역 변수를 잡지 못한다. `ap(\|x\| ap(\|z\| z + i, x), 1)`이 'Undeclared variable `i`.'다. 오버로드와 상관없다. 매뉴얼에는 이 제약이 없다 | 맞는 프로그램 거부 | `sema_local.lookupParentLocal`이 바로 위 블록만 본다(주석 'Only check one block above.') | 열림 | 실행 확인(`repro/n306_nested_lambda_capture.cy`) |
| N-307(2026-12-31, N-188 리뷰) | (등록, 열림, 전부터 있음) 템플릿의 타입 매개변수가 더 큰 인자 식 안에 있으면(`tp(T == int, 1)`, `tp`에 `a bool` 판) 'A compile-time value of the type `type` cannot be expanded here.'다. 맞는 판이 없는 `h(T, 1)`(`a str` · `a int` 판)도 타입 오류 대신 같은 문구다. 지역 변수 `k`를 넘긴 `g(k, 3)`에 맞는 판이 없을 때도 'Cannot find the symbol `k`.'로 컴파일 시간 판의 문구가 남는다 | 맞는 프로그램 거부 · 진단 | N-188의 고침은 `T` 한 이름만 맞지 않음으로 본다. 식 안의 `T`는 `ct_inline.value`가 펼치다가 보고한다 | 열림 | 실행 확인(`repro/n307_type_param_in_expr_arg.cy`) |
| N-308(2026-12-31, N-186 리뷰) | (등록, 열림, 전부터 있음) 컴파일 시간 호출에서 문자열 식 인자로 추론한 템플릿이 `EvalStr`로 만들어진다. `const CE = g(mk('abc' + 'd'), 1)`(`fn mk(x %T) -> Box[T]`, `fn g(a Box[str], ...)`)이 'Expected argument `Box[str]`, found `Box[EvalStr]`'다. 실행 시간 호출은 된다 | 맞는 프로그램 거부 | 추정: 템플릿 인자 추론이 컴파일 시간 값의 타입(`EvalStr`)을 `str`로 바꾸지 않는다 | 열림 | 실행 확인(`repro/n308_ct_infer_evalstr.cy`) |
| N-309(2026-12-31, N-186 리뷰) | (등록, 열림, 전부터 있음) 결과가 `int`인 컴파일 시간 호출에 slice 리터럴을 넘기면(`const CA = h([]str{'a', 'b'})`) 'A slice cannot be a constant, because its copies share one buffer. ...'로 끝난다. 상수의 값은 slice가 아니다 | 맞는 프로그램 거부 · 진단 | 확인하지 않았다. 인자를 컴파일 시간 값으로 만들 때 상수 검사를 쓰는 것으로 추정한다 | 열림 | 실행 확인(`repro/n309_ct_call_slice_arg.cy`) |
| N-310(2026-12-31, N-275 리뷰) | (등록, 전부터 있음, 2026-12-31 고침) 런타임에 `k(b3())`는 모호한 호출 오류인데(`fn k(a int)` · `fn k(a ?byte)`, `b3() -> byte`), `k((b3()))`와 `k(b3() + 1)`은 선언 순서대로 첫 후보를 고른다. 컴파일 시간 호출은 N-275 뒤 세 꼴 모두 모호성 오류다 | 의미 불일치 | `checkAmbiguousCall`이 맨 `callExpr` 인자만 값으로 검사하고 다른 꼴이면 검사를 건너뛰었다. 고침: 컴파일 시간 쪽과 같은 기준(`isCtOnceArg`: 호출을 품고 타입이 매개변수에 매이지 않는 꼴)으로 넓혔다(깨지는 변경). 리뷰에서 `~call()`과 이항식 안의 `-call()`은 매개변수 타입이 피연산자를 넓혀 값이 달라지므로 `onceArgForm`에서 `.target`으로 돌렸다. 이것으로 N-275 경로의 컴파일 시간 오답(`k(~gb())`가 런타임 -4, 상수 252)도 풀렸다 | 고침(2026-12-31, 시험 `functions/call_overload_wrapped_call_ambiguous_error.cy`) | 실행 확인(`repro/n310_rt_ambiguity_wrapped_call_arg.cy`: `1` · `1`) |
| N-311(2026-12-31, N-275 리뷰) | (등록, 전부터 있음, 2026-12-31 고침) 컴파일 시간 호출에서 추론하는 템플릿 후보가 큰 struct 인자를 잡은 뒤 다음 인자에서 맞지 않으면 한 블록이 샌다. `fn v(a %T, b int)` · `fn v(a %T, b str)`에 `const A = v(mks(), ab())`(필드 5개, `ab()`는 `str`을 돌려줌. 리터럴 `'ab'`는 N-312 뒤 `b str`이 먼저라 이 경로를 타지 않는다)가 `6`을 내고 'leaked ... len: 88'. 필드 하나인 struct는 새지 않는다 | 누수 | `matchGenericFuncCt`가 호출되지 않은 인자 중 참조 타입만 해제했다. 고침: 호출 전에 멈추면(불일치 · 오류) 모든 인자를 `destructValue2`로 해제한다(`matchFuncSigCt`처럼). 호스트 함수 호출 뒤는 예전 규칙(참조 타입과 수신자 복사본만)을 지킨다. 모두 해제하면 호스트 함수가 넘긴 벡터가 두 번 해제됐다. 리뷰가 찾은 값 수신자 템플릿 메서드의 'Double free.'(`fn (Box) get(a %T, b int)`를 컴파일 시간에 부름, 불일치 없이도 남)도 함께 고쳤다: `matchTemplateArgCt`가 수신자 값을 `matchPreArgCt`처럼 복사한다 | 고침(2026-12-31, 시험 `meta/ct_template_mismatch_args_free.cy`) | 실행 확인(`repro/n311_ct_template_mismatch_struct_leak.cy`) |
| N-312(2026-12-31, N-275 리뷰) | (등록, 전부터 있음, 2026-12-31 고침) 컴파일 시간 호출과 런타임 호출 `v(S{name: 'x'}, 'y')`가 `fn v(a %T, b int)`를 골라 `5`를 낸다(기대 `fn v(a %T, b str)`의 `6`). `'y'`를 `int`로 받는다 | 조용한 오답 | 리터럴 라운드(N-32 · N-150)가 템플릿이 섞인 집합에서 꺼져 있었다(`plainRtOverloads`). 고침: 인자 자리마다 라운드를 정한다(`literalRoundPositions`, 템플릿이 추론하는 자리는 빼서 `byte('/')`는 그대로). float 라운드도 넓혀 `numeric`의 `(7 / 2) + a`가 `4.0`(깨지는 변경, `project_number_operands.md` 끝 절). 남은 것: 메서드 집합에 컴파일 타임 후보가 있을 때, 리터럴을 못 받는 제네릭 컨테이너 자리(`[]%T`) | 고침(2026-12-31, 시험 `functions/call_overload_template_literal.cy`) | 실행 확인(`repro/n312_ct_template_second_arg_str_as_int.cy`: `5`) |
| N-313(2026-12-31, N-275 리뷰) | (등록, 전부터 있음. 2027-01-01 진단 고침) 컴파일 시간에 도는 함수 안에서 `%N int` 매개변수의 인자가 그 함수의 지역 변수를 쓰면(`kn(bump(&&n) * 0 + 3, 1)`) 'Cannot find the symbol `n`.'이다. 런타임에는 맞게 거부되거나 돈다 | 맞는 프로그램 거부 · 진단 | 컴파일 시간 매개변수의 인자는 `evalCtArg`가 함수 본문 밖처럼 평가한다(인라인 평가에서 `ctSeesBodyLocals`가 거짓). 다시 보니 런타임도 같은 'Cannot find the symbol `n`.'으로 `w`를 거부해(컴파일 시간 매개변수의 인자는 지역 변수를 읽을 수 없다) 프로그램은 어느 쪽으로도 돌지 않는다. 결함은 진단이었다. 고침: 지역 변수를 읽는 컴파일 시간 평가는 '`n` is a local, so its value is not known at compile time.'로 알린다(`cte.reportMissingSymbol`) | 고침(2027-01-01, 시험 `meta/ct_param_local_arg_error.cy`) | 실행 확인(`repro/n313_ct_param_arg_local_of_ct_fn.cy`) |
| N-314(2026-12-31, N-311 리뷰) | (등록, 전부터 있음, 2026-12-31 고침) 컴파일 시간 함수 안에서 payload가 struct인 choice에 `meta.choice_tag`를 부르면 한 블록이 샌다('leaked ... len: 64') | 누수 | `choice_tag_eval`이 `cte.eval`로 받은 choice를 해제하지 않았다. 고침: 태그를 읽은 뒤 해제한다 | 고침(2026-12-31, 시험 `meta/ct_choice_tag_free.cy`) | 실행 확인(`repro/n314_ct_choice_tag_struct_payload_leak.cy`) |
| N-315(2026-12-31, N-311 리뷰) | (등록, 전부터 있음, 2026-12-31 고침) 컴파일 시간 함수 안의 `meta.log(mks())`(struct 인자)가 'Internal error: the code generator does not cover `call of a function` in `f`.'로 끝난다 | 진단 · 맞는 프로그램 거부 | `meta.log`는 `%T` 템플릿이라 런타임 매칭에서 `host_const_eval` 인스턴스가 IR 호출로 남았다(`const_eval_only`는 인스턴스에만 붙음). 고침: `matchGenericFuncRt`가 그런 인스턴스면 '`meta.log` runs only at compile time. Write `#meta.log(...)` ...'를 낸다. 값을 돌려주는 `meta.enum_case` · `enum_values` · `enum_int_values` · `enum_name_eval`도 걸리고 힌트는 `#{...}` 꼴이다(리뷰). 컴파일 시간에 도는 함수라도 본문은 런타임으로도 컴파일되므로 `#meta.log(...)`를 써야 하는데, 인자가 그 함수의 지역 변수면 런타임 sema에서 'Cannot find the symbol'이라 지역 값을 로그할 방법은 없다(남김) | 고침(2026-12-31, 시험 `meta/log_runtime_error.cy`) | 실행 확인(`repro/n315_ct_meta_log_struct_internal_error.cy`) |
| N-316(2026-12-31, N-310 리뷰) | (등록, 전부터 있음. 2027-01-01 고침, 남은 꼴은 N-317) 런타임에는 `int` 매개변수가 `-g32() * 1000000000`의 `g32()`를 먼저 넓혀 -3000000000인데, 컴파일 시간 호출(`const W = w()`)은 `i32`로 계산해 'Integer overflow.'로 끝난다 | 맞는 프로그램 거부 · 의미 불일치 | 컴파일 시간 평가기는 이항식의 왼쪽에 기대 타입을 넘기지 않았고, 단항 `-`는 피연산자를 기대 타입으로 넓히지 않았다. 고침: `cte.eval_bin_expr`가 왼쪽이 `-` · `~`(또는 그것으로 시작하는 사슬)이면 `operandTarget`을 힌트로 넘기고(`sema_expr.semaArithLeft`와 같게), `eval_un_expr`의 `-`가 피연산자를 기대 수 타입으로 넓힌다(정확 단계의 인자 자체는 괄호 안이어도 넓히지 않음, `- -x`의 안쪽도, `byte`는 예외). `- -m`처럼 피연산자가 다시 `-` · `~`이면 그것도 타깃을 받고, float 리터럴 왼쪽의 오른쪽 `-b`(`1.5 * -b`)도 float로 계산한다. `k(str)`가 앞에 있는 원래 재현은 후보 시도가 인자를 `i32`로 계산해 여전히 오버플로해 N-317로 따로 등록 | 고침(2027-01-01, 시험 `meta/ct_neg_operand_widen.cy`) | 실행 확인(`repro/n316_ct_neg_mul_widen_overflow.cy`) |
| N-317(2027-01-01, N-316 작업) | (등록, 열림, 전부터 있음) 컴파일 시간 오버로드 호출은 매개변수 타입에 따라 값이 달라지는 인자를 후보마다 계산한다. `fn k(a str)`가 `fn k(a int)`보다 앞이면 `k(-g32() * 1000000000)`의 `k(str)` 시도가 인자를 `i32`로 계산해 'Integer overflow.'로 끝난다. 런타임은 타입으로 `k(str)`를 거르고 `k(int)`에서 -3000000000이다. 같은 부류(N-316 리뷰): exact pass 자체의 오버플로(`h2(-m)`, `m`이 `i32` 최솟값), float 후보 시도의 오버플로(`h4(-g32() * 1000000000)`), 맨 위 `-g()`가 한 번 평가 꼴(`.ct_once`)이라 타깃 없이 계산돼 `h(-gb())`가 'byte.-' 오류인 것 | 맞는 프로그램 거부 · 의미 불일치 | 컴파일 시간 평가기에는 인자의 정적 타입이 없어 후보를 거르기 전에 값을 계산하고, 계산 중의 오류는 되돌릴 수 없다. N-277과 뿌리가 같다(정적 타입이 있어야 런타임과 같게 고른다) | 열림 | 실행 확인(`repro/n317_ct_overload_trial_arg_overflow.cy`) |
| N-318(2027-01-01, N-223 2단계 리뷰) | (등록, 전부터 있음. 2027-01-01 고침) 지역 변수가 `&inner(&ys[k + 0][0]).*`를 잡으면 `ys`를 빌린다는 표시가 빠져, 뒤의 `put(&&xs[0][0])`가 가리키는 것을 해제하고 `v.*`가 해제된 메모리를 읽는다. 감싸지 않은 `inner(&ys[k + 0][0])`, 상수 인덱스, 맨 지역 변수 인덱스(`&ys[k][0]`)는 panic한다 | 메모리 안전(use-after-free) | `holdElemIndexes`가 `&(...).*` 감싸기 안의 호출 인자를 따라가지 않았다. 고침: `sema_alias.placeCallRoot`가 자리의 뿌리인 빌림 호출(인덱스 `@index_addr`를 지나, trait 호출 포함)을 찾고, `holdElemIndexesIn` · `hasElemIndexesToHold`가 그 호출의 인자, trait 호출의 인자, 호출 결과의 필드(`mkw(inner(&ys[k + 0][0])).a`)까지 따라간다. 리뷰가 찾은 `&same(&ys[k + 0][0]).ns[1]` · trait · 필드 꼴도 함께 고쳤다. 절충: 잡아야 할 인덱스가 있는 중첩 빌림 호출(`first(&same(&zs[k + 0][0]).*)`)은 N-223의 `_seq`에 담지 않아, 문장이 더해지면 뒤 인자보다 늦게 돈다. `if` 식 꼴은 N-319 | 고침(2027-01-01, 시험 `memory/borrow_call_deref_computed_index_panic.cy` 외 셋) | 실행 확인(`repro/n318_wrapped_borrow_call_computed_index_unmarked.cy`) |
| N-319(2027-01-01, N-318 리뷰) | (등록, 전부터 있음. 2027-01-01 고침) 지역 변수가 `if` 식의 빌림을 잡으면(`v := if (k == 0) &ys[k + 0][0].ns[0] else &ys[k + 1][0].ns[0]`, 가지가 빌림 호출이어도 같음) 계산된 인덱스를 잡지 않아, 뒤의 `put(&&xs[0][0])` 뒤 `v.*`가 해제된 메모리를 읽는다 | 메모리 안전(use-after-free) | `holdElemIndexesIn`이 `if` 식의 가지를 따라가지 않는다. 인덱스를 잡는 문장은 가지 안에 들어가야 해서 단순히 따라갈 수 없다(추정). 고침(보수적 오류): 문장 끝의 표시는 가지의 자리를 다시 읽는데, 다시 읽을 수 없는 인덱스(`slicePath`가 아닌) 뒤의 리스트 원소가 메모리를 가지면 그 리스트의 버퍼가 표시되지 않는다(`holdSliceBuffers`). `noteBranchValue`가 그런 가지 값(`sema_alias.branchUnmarked`)을 적고, 가지 식이 끝날 때 `noteBranchResult2`가 자기 가지의 기록을 거두어 숨은 지역 변수에 넘긴다(`Chunk.alias_branch_locals`, IR id와 선언으로 찾음, 바깥 가지 값이 그 지역 변수이거나 그것을 품은 값이면 다시 전파). `?.` 체인의 본문도 가지라 체인 끝이 기록을 거둔다(`noteChainResult`, 체인 결과를 잡는 `w := o?.pick(&ys[k + 0][0])`도 오류). 가지 안 블록의 지역 변수(`switch` 캡처)를 인덱스로 쓰는 자리도 다시 읽을 수 없는 것으로 본다(`readsStmtLocal`). 지역 변수가 그 숨은 지역 변수나 그 안의 자리(`&(if ...).ns[0]`)를 잡으면 '`&ys[k + 0][0].ns[0]` borrows into the elements of a list in a branch that cannot be found again after the statement (a computed index or a call), ...'. 맨 바깥 리스트의 계산 인덱스(`&zs[k + 0].ns[0]`), 마지막 인덱스, 조건이나 인덱스 안의 가지 식은 그대로 통과한다. 리뷰 · 재리뷰 · 보안 리뷰가 찾은 거짓 양성(조건 · 인덱스 안의 가지, `_multi`, IR id 재사용, `?.` 체인의 기록)과 구멍(감싼 안쪽 가지, unwrap, 캡처 인덱스)을 반영했다. 남은 보수적 오류: scope가 아닌 인자로 넘긴 가지(`two(if ..., &zs[0])`). 리스트 값 가지를 인덱싱하거나 `for`로 도는 꼴은 N-320에서 고쳤다 | 고침(2027-01-01, 시험 `memory/borrow_branch_computed_index_error.cy` 외 둘) | 실행 확인(`repro/n319_if_expr_borrow_computed_index_unmarked.cy`) |
| N-320(2027-01-01, N-319 리뷰) | (등록, 전부터 있음. 2027-01-01 고침) 가지 식의 값이 리스트이고 뒤에서 인덱싱하거나(`v := &(if (k == 0) &ys[k + 0] else &ys[k + 1])[0].ns[0]`) `for`가 빌림 캡처로 돌면(`for (if ...).ns |&v| 가지 식의 숨은 지역 변수는 문장 끝에 사라져 그것을 거친 경로(`(hidden)[0]`)는 `liveSlicePath`가 아니라 표시를 건너뛰었다. 고침: `noteBranchValue`가 가지 값을 기록하고(`Chunk.alias_branch_vals`), 가지 식이 끝날 때 시작 시점의 목록 길이부터 값을 거두어(보안 리뷰: `alias_created` 길이로 가르면 앞 식의 값을 가져갈 수 있었다, `alias_branch_unheld`도 이 목록으로 합침) 값마다 빌린 리스트(`&ys[0]`, `&ws`, `&m['a']`, 안쪽 가지 식이 준 리스트)를 숨은 지역 변수에 넘긴다(`BranchLocal.lists`). `holdSliceBuffers`는 잡힌 자리가 가지 값의 리스트를 바로 인덱싱하면 그 리스트들을 표시하고(다시 읽을 수 없으면 N-319 오류), 리스트가 아닌 가지 값(`r`, `firstl(&ys)`, `?else`의 옵션)이나 가지 값에서 더 들어간 리스트(`(if ...).p`, `(if ...)[0][0]`, `?.` 결과)면 '... borrows into the elements of a list that a branch expression gives, ... Keep the value of the branch expression in a local first.' 오류를 낸다. `for`의 iterable이 표시할 수 없는 가지를 거치면 `markLoopBranches`가 N-319 오류를 낸다. 리뷰에서 함께 고친 것: 두 가지의 자리가 같은 리스트에 있으면 배타 빌림이 그 리스트를 두 번 표시해 선언에서 panic하던 문제(전부터 있음, `if (c) &&ys[0][0] else &&ys[1][0]`)는 한 번만 표시한다(공유 표시가 배타 표시를 대신하지는 않는다). 2차 리뷰 반영: 가지 리스트의 경로에 맵 항목이 있으면 안 돈 가지의 키를 다시 찾아 panic하므로 오류, 가지 지역 변수는 값의 포인터로 먼저 찾는다(표시가 선언한 `_mark` · `_ref`가 IR id를 다시 써도 찾음, `memory/borrow_branch_ref_list_panic.cy`, `memory/borrow_branch_map_list_error.cy`, `memory/borrow_shared_ex_same_list_panic.cy`). 지역 옵션의 `?else`(`(o ?else &ys[1])[0]`)와 지역 빌림 가지는 보수적 오류다 | 고침(2027-01-01, 시험 `memory/borrow_branch_list_index_panic.cy`, `memory/borrow_branch_whole_list_panic.cy`, `memory/borrow_branch_list_field_error.cy`, `memory/borrow_branch_loop_index_error.cy`, `memory/borrow_branch_ex_same_list.cy`) | 가지 값 자체(`&ys[k + 0]`)는 맨 바깥 리스트 `ys`의 원소라 표시되지만, 그 뒤 인덱스로 내려간 안쪽 리스트의 버퍼는 가지 식의 숨은 지역 변수를 거쳐 다시 읽을 수 없다(추정) | 열림 | 실행 확인(`repro/n320_branch_list_indexed_unmarked.cy`) |
| N-321(2027-01-01, N-320 리뷰) | (등록, 전부터 있음. 2027-01-01 고침) `scope` 호출이 준 리스트의 원소를 지역 변수가 잡으면(`v := &firstl(&ys)[0].ns[0]`, `firstl`은 `&a[0]`을 돌려줌) 그 리스트(`ys[0]`)의 원소 버퍼가 표시되지 않아, 복사본으로 원소를 바꾸면(`put(&&xs[0][0])`) 해제된 메모리를 읽는다. 재현 `repro/n321_scope_call_list_unmarked.cy` | 메모리 안전 | `holdSliceBuffers`가 호출 결과를 거친 경로를 `slicePath`로 다시 읽지 못해 건너뛰었다. 고침: 가지가 아닌 자리가 원소가 관리되는 리스트를 다시 찾을 수 없으면 '... borrows into the elements of a list that cannot be found again after the statement, ... Keep the list in a local first.' 오류다. 시험 모음에서 이 길로 건너뛰던 자리는 이것뿐이었다(가지 자리는 N-319가 맡는다). 리스트를 지역 변수에 두면(`r := firstl(&ys)`) 표시된다. 리뷰 반영: 호출 결과가 다른 호출의 인자로 숨은 지역에 담긴 꼴(`pick(&firstl(&ys)[0])`, `!liveSlicePath`이고 자리의 노드가 호출)도 오류. 맵의 비지역 키도 이 오류가 되어 N-242 일부를 닫는다. 남은 것: span을 돌려주는 호출(N-323), 호출 결과를 도는 `for`(N-324) | 고침(2027-01-01, 시험 `memory/borrow_scope_call_list_error.cy`) |
| N-322(2027-01-01, N-320 리뷰) | (등록, 전부터 있음. 2027-01-01 고침) 조건 안의 `?.` 본문이 상수 인덱스 자리를 빌려도(`if (cnt3(o?.pick(&ys[0][0])) > 0) &zs[0][0].ns[0] else ...`) 'A later call or change in this statement could replace the element ...' 오류가 난다. 재현 `repro/n322_chain_in_condition_later_call.cy` | 거짓 양성 | 숨은 지역 변수에서 읽은 값을 잡으면 `holdSliceBuffers`가 문장 시작부터의 모든 빌림 기록을 가지의 자리로 모아, 조건 안의 빌림(일반 `if` 식의 것도)까지 나중 호출 검사를 받았다. 고침: 값이 가지 식의 숨은 지역 변수에서 오면 그 가지들이 쓴 범위(`BranchLocal.created`, 조건 제외)만 모은다. `?.` 체인도 본문의 범위를 갖는다. 보안 리뷰: 캡처가 control에서 빌리는 `switch` 식은 control이 빌린 것이 값으로 흘러가므로 범위를 control 앞에서 시작한다(`memory/borrow_switch_control_capture_panic.cy`) | 고침(2027-01-01, 시험 `memory/borrow_branch_cond_later_call.cy`) |
| N-323(2027-01-01, N-321 리뷰) | (등록, 전부터 있음. 2027-01-01 고침) span을 돌려주는 `scope` 호출(`fn spl(scope a &[][]It) -> scope [&][]It`)의 원소를 지역 변수가 잡으면(`v := &spl(&ys)[0][0].ns[0]`) 안쪽 리스트가 표시되지 않아 해제된 메모리를 읽는다. 원소의 span(`a[0].span()`, `&spi(&ys)[0].ns[0]`)도 같았다. 재현 `repro/n323_span_scope_call_unmarked.cy` | 메모리 안전 | span은 호출 결과의 숨은 지역에 담겨 그 안 리스트나 span 자체를 다시 찾을 수 없다. 고침: N-321 규칙을 자리가 `scope` 호출 결과를 거쳐 읽히는 경우(`tempCallUnder`)와 span으로 넓혔다. span의 원소가 호출이 빌린 리스트의 원소와 같은 타입이면(`a.span()`) 그 리스트가 표시되므로 그대로 둔다(`spanElemsMarked`, 그 호출의 `scope` 인자에서 모은 리스트만 본다). 보안 리뷰: 가지 안의 같은 꼴도 `branchUnmarked`로 막는다. 같은 원소 타입의 리스트가 인자 더 안쪽에 있으면(재귀 타입, `[]It`와 `[][]It`을 함께 가진 구조체) 구별하지 못하는데, 이는 `&T`를 돌려주는 `scope` 호출도 같아 N-325로 나눴다. Fable 리뷰 · 2차 보안 리뷰: 가지 안에서 switch 캡처나 계산 인덱스의 리스트를 빌려주는 `scope` 호출(`&pk(&ys[i]).ns[0]`, `&spx(&ys[i])[0]`, `lentListUnmarked`), 가지가 주는 span(`(if (c) ys[0].span() else zs[0].span())[0]`은 그 리스트를 표시하고 `spi(&ys)`나 `ys[k + 0].span()`은 오류, `spannedList` · `branchLocalOf`)도 막았다 | 고침(2027-01-01, 시험 `memory/borrow_scope_span_inner_error.cy`) |
| N-324(2027-01-01, N-321 리뷰) | (등록, 전부터 있음. 2027-01-01 고침) `for`가 `scope` 호출이 준 리스트를 돌면(`for firstl(&ys) |&it| `markLoopSlice`는 다시 읽을 수 없는 경로(호출, 계산 인덱스)의 버퍼를 표시하지 않고 바깥 리스트만 표시했다. 고침: 그런 루프는 iterable을 담은 숨은 지역(`_iterable`, 리스트의 빌림)을 거쳐 버퍼를 표시한다(`loopSliceUnmarked`). 표시는 루프 동안 산다 | 고침(2027-01-01, 시험 `memory/loop_scope_call_list_panic.cy`, `memory/loop_computed_index_elem_panic.cy`) | 루프의 iterable 표시(`markLoopSlice`)가 호출 결과 리스트를 다시 찾지 못한다. N-321처럼 오류로 막거나 숨은 지역의 버퍼를 표시해야 한다 | 열림 |
| N-325(2027-01-01, N-323 보안 리뷰) | (고침 2027-01-01, 전부터 있음) `scope` 호출의 결과를 잡은 지역 변수는 `scope` 인자의 맨 위 리스트(필드의 리스트 포함)만 표시한다(`collectArgSlices`). 함수가 그 안쪽 리스트의 원소를 돌려주면(`fn (scope &H) fst() -> scope &int: return &self.es[0].items[0].ns[0]`, span이면 `self.es[0].items.span()`) 안쪽 리스트의 버퍼가 표시되지 않아, 복사본으로 원소를 바꾸면(`t := h.es[0].items; t[0] = mk(100)`) 해제된 메모리를 읽는다. 같은 원소 타입의 형제 필드(`Bag{its []It, rows [][]It}`의 `b.rows[0].span()`)나 재귀 타입(`a[0].kids.span()`)의 span도 같은 원인이다(`spanElemsMarked`가 원소 타입만 본다). 재현 `repro/n325_scope_call_nested_list_unmarked.cy` | 메모리 안전 · 설계 | 호출 쪽은 함수가 어느 리스트를 돌려주는지 모른다. 함수 쪽 요약 `Func.scope_inner`(`return`에서 `innerChain`, 다른 `scope` 호출은 간선 `Compiler.scope_edges`, 따라가지 않는 꼴은 매개변수 타입 `typeInner`)과 호출 쪽 기록 `Compiler.scope_keeps`(지역 변수 · 루프)를 모든 본문 검사 뒤 `checkScopeKeeps`가 고정점으로 판정해 오류로 한다. 안쪽 리스트의 칸 자체를 돌려주는 경우(`&cs[0][0]`)도 다음 문장의 `&v0.ns[0]`이 표시 없이 빌리므로 오류(N-230 시험 두 개 `span_recursive_elem_error` · `span_scope_pick_slice_error`로 바뀜). 결정 `decisions/project_scope_return_summary.md` | 고침(2027-01-01, 시험 `memory/borrow_scope_inner_list_error.cy`) |
| N-326(2027-01-01, N-325 보안 리뷰) | (고침 2027-01-01, 전부터 있음) 호출 쪽이 `scope` 인자에서 모으는 리스트(`collectHeldSlices`)는 벡터 필드(`vs [2][]It`) 안을 보지 않는다. `fn f(scope e &H) -> scope &It: return &e.vs[0][0]`의 결과를 잡은 `v := &f(&h).ns[0]`는 `vs[0]`을 표시하지 않아, 복사본(`t := h.vs[0]; t[0] = mk(100)`)으로 바꾸면 해제된 메모리를 읽는다. 직접 빌린 `&h.vs[0][0].ns[0]`은 panic한다. 재현 `repro/n326_scope_call_vector_list_unmarked.cy` | 메모리 안전 | 벡터 안의 리스트를 N-325의 안쪽 리스트와 같이 센다(`inVector`, `typeInner`의 벡터 원소는 리스트 원소처럼). 그런 함수의 결과를 잡는 곳은 N-325 오류 | 고침(2027-01-01, 시험 `memory/borrow_scope_vector_list_error.cy`) |
| N-327(2027-01-01, N-323 Fable 리뷰) | (고침 2027-01-01, 전부터 있음) span을 값으로 도는 루프가 span이 가리키는 버퍼를 표시하지 않는 꼴이 남았다. 가지가 주는 span(`for (if (k == 0) us[0].span() else zs[0].span()) \|it\|`), 계산 인덱스 리스트의 span(`for us[k + 0].span() \|it\|`, `us[0].span()[0..]`, `o ?else us[0].span()`), trait 메서드가 준 안쪽 리스트의 span(`for ds[0].items() \|it\|`)에서 본문이 복사본으로 리스트를 바꾸면 'Retaining untracked heap object'로 멈춘다. `for us[0].span()`, `for spx(&us[k + 0])`, `for us[k + 0]`은 panic한다. 재현 `repro/n327_loop_branch_span_unmarked.cy` · `n327_loop_computed_span_unmarked.cy` · `n327_loop_trait_span_unmarked.cy` | 메모리 안전 | 루프의 iterable 표시(`markLoopSlice`)가 관리 리스트만 보고 span은 건너뛰었다. span iterable은 숨은 `_span` 지역 변수에 담기므로, 그 span이 가리키는 버퍼를 실행 시간에 표시한다 | 고침(2027-01-01, 시험 `memory/loop_span_computed_list_panic.cy` · `loop_trait_span_inner_panic.cy`) |
| N-328(2027-01-01, N-323 Fable 리뷰) | (고침 2027-01-01, 전부터 있음) 가지가 주는 span의 원소를 지역 변수가 잡으면 표시가 빠지는 꼴: 메서드 span(`&(if (k == 0) hh.items() else h3.items())[0].ns[0]`, N-48 표시가 가지 안에서는 없다), 지역 span과 섞인 가지(`(if (k == 0) ys[0].span() else sp)`, `takeBranchLists`가 일찍 빠져 다른 가지의 리스트도 잃는다), `?else`의 기본값 span(`(o ?else ys[0].span())`), 빌림 지역 변수의 span(`(if (k == 0) r.span() else zs[0].span())`, `spannedList`가 `address_of`만 본다). 재현 `repro/n328_*.cy` | 메모리 안전 | `takeBranchLists`가 span 가지의 리스트를 기록한다: 리스트의 span(빌림 지역 변수 `r.span()` 포함, `spannedList`), `scope` 호출의 span(빌려준 리스트 중 원소 타입이 같은 것, `appendSpanCallLists`, 안쪽 리스트면 N-325가 막는다), 지역 span(그 자체로 버퍼를 표시). 리스트를 정할 수 없는 span 가지(`?else`의 기본값)는 N-320 오류 | 고침(2027-01-01, 시험 `memory/borrow_branch_span_kinds_panic.cy` · `borrow_else_span_error.cy`) |
| N-329(2027-01-01, N-323 Fable 리뷰) | (고침 2027-01-01, `a977a469`에서 생김) 가지가 주는 계산 인덱스 리스트의 span을 지역 변수가 잡으면(`sp := if (i > 0) rows[i - 1].span() else dflt.span()`) 가지 오류가 난다. 앞에서는 지역 span이 실행 시간에 버퍼를 표시해 맞게 panic했다. 가지 없는 `sp := spx(&ys[k + 0])`은 허용된다. 재현 `repro/n329_branch_span_local_refused.cy` | 안전 쪽 오탐 | span 값을 그대로 잡는 지역 변수는 뒤 문장에서 그것을 거쳐 빌릴 때 버퍼를 표시하고, 리스트 자체는 호출 · 문장이 표시한 바깥 리스트를 거쳐야 해제된다. 그래서 그 주인이 표시되면 span 값 자체는 허용한다: N-325 요약을 `scope_inner` · `scope_inner_deep` 두 단계로 나눠 그대로 잡는 곳은 `deep`만 보고(N-230 시험 `span_recursive_elem_panic`을 되돌림), 가지 span은 모든 가지의 리스트 주인이 다시 읽을 수 있을 때만(`BranchLocal.span_ok`) 가지 오류를 걸지 않는다. 보안 리뷰: 두 단계 안쪽 span(`borrow_scope_span_deep_error`), 계산 인덱스의 주인(`borrow_branch_span_owner_error`), 가지 span 호출의 keep 기록(`borrow_branch_span_call_inner_error`). 두 번째 보안 리뷰: 요약은 반환 중 가장 엄한 단계를 잡고(앞의 얕은 반환이 뒤의 깊은 반환을 가리지 않음, 따라가지 못한 부분은 타입 규칙으로 `deep`까지, `borrow_scope_summary_levels_error`), 다른 `scope` 호출 결과의 builtin span(`midl(a).span()`)은 그 호출을 `through`로 센다(`borrow_scope_span_of_call_panic`). 가지 값인 프로그램 함수 호출은 `BranchLocal.calls`로 남겨 그대로 잡을 때도 keep으로 기록한다. 가지 span 리스트의 주인 확인은 호출 결과 안의 자리를 모른다고 본다(`ownersReadable`). Fable 리뷰(N-327 ~ N-334): 가지 span을 `scope` 호출에 넘기는 꼴(`first(if ...)`)은 그대로 잡는 것이 아니므로 가지 오류를 건다(`holdElemIndexesIn`의 `kept`, `borrow_branch_span_scope_arg_error`) | 고침(2027-01-01, 시험 `memory/borrow_branch_span_local_panic.cy`) |
| N-330(2027-01-01, N-325 Fable 리뷰) | (고침 2027-01-01, 전부터 있음) 안쪽 리스트를 `scope` 호출 결과를 거쳐 합성하면 요약이 놓친다: 맨 위 리스트의 원소를 돌려주는 `e0()`와 인자의 맨 위 리스트 원소를 돌려주는 `it0()`는 둘 다 `scope_inner`가 거짓인데, `return &self.e0().items[0]`, `return it0(self.e0())`, 호출 쪽 `&h.e0().it0().ns[0]`, `&it0(h.e0()).ns[0]`은 `es[0].items`(안쪽 리스트)에 닿는다. 재현 `repro/n330_scope_call_elem_composed.cy` · `n330_keep_scope_call_of_scope_call.cy` | 메모리 안전 | 요약에 `Func.scope_elem`(원소 자리를 돌려준다)을 두고, 호출 결과 안으로 빌리는 간선은 `elem_level`(결과 안의 리스트를 표시되지 않은 것으로 본 단계)을, 간선 · keep은 호출 사슬(`it0(id(self.e0()))`, `self.e0().sub()`)을 기록해 고정점에서 안쪽부터 접는다(`chainState`, 보안 리뷰 반영). 벡터 원소도 `scope_elem`. 결정 `project_scope_return_summary.md` | 고침(2027-01-01, 시험 `memory/borrow_scope_compose_return_error.cy` · `borrow_scope_compose_call_error.cy` · `borrow_scope_compose_chain_error.cy` · `borrow_scope_compose_vector_error.cy`) |
| N-331(2027-01-01, N-325 Fable 리뷰) | (고침 2027-01-01, N-325에서 생김) trait 메서드를 부르는 `scope` 함수의 간선이 구현을 찾지 못한다: `GenericTrait.zimpls()`는 `implements()` 질의의 캐시라서 `&b.*`를 `&Dyn[Fst]`로 넘기는 것만으로는 채워지지 않는다(`return d.fst()`). 가지로 돌려주면 타입 규칙도 `&Dyn[Fst]`에 거짓을 낸다. 재현 `repro/n331_trait_impl_edge_missed.cy` · `n331_trait_branch_type_fallback.cy` | 메모리 안전 | `calleeInner`가 `compiler.sema.types`의 `Type.impls()`에서 그 trait의 구현 함수(`Impl.funcs[idx]`)를 모두 본다. `typeInner`는 trait 객체(`ref_trait` · `borrow_trait` · `dyn_trait`)를 참으로 본다 | 고침(2027-01-01, 시험 `memory/borrow_scope_trait_impl_error.cy`) |
| N-332(2027-01-01, N-325 Fable 리뷰) | (고침 2027-01-01, 전부터 있음) 루프 · `switch`가 `scope` 호출 결과를 바로 잡으면 N-325 keep이 기록되지 않는다: `markLiteralBorrows`가 `literalRoot(c, expr) orelse return`으로 시작한다(`for h.fst() \|&v\|`, `for h.fst() \|x\|`(span), `for h.fst().ns \|&v\|`, `switch h.fst(): case .a \|it\|`). 재현 `repro/n332_loop_over_scope_call_list.cy` · `n332_loop_value_over_scope_call_span.cy` · `n332_switch_capture_scope_call.cy` | 메모리 안전 | `markLiteralBorrows`가 먼저 `noteIterKeeps`로 대상을 따라 내려가(필드 · 역참조 · builtin 수신자 · `scope` 인자 · 숨은 리터럴 지역 변수) 프로그램의 `scope` 호출을 keep으로 기록한다. span을 돌려주는 호출을 바로 도는 루프는 그 버퍼를 표시하므로(N-327) `exact_span`으로 기록한다(N-327 시험 `loop_trait_span_inner_panic`이 그대로 panic). Fable 리뷰: 가지 식을 거친 `switch` 대상(`switch (if (k == 0) d.ch() else ...)`)도 가지의 호출을 keep으로 기록한다(`borrow_scope_switch_branch_error`) | 고침(2027-01-01, 시험 `memory/borrow_scope_loop_inner_error.cy` · `borrow_scope_switch_inner_error.cy`) |
| N-333(2027-01-01, N-325 Fable 리뷰) | (고침 2027-01-01, `2856018f`에서 생김) 타입 규칙 `typeInner`의 깊이 상한(`depth > 8 → true`)에 `str`이 걸려, 안쪽 리스트가 없는 타입(`S{its []It, idx Map[str, int]}`, `E4{e E2}`, `E2{name str}`)을 가진 `scope` 함수가 지역 변수 · 가지를 거쳐 돌려주면 거부된다. `str → ?^StrBuffer → StrBuffer → RawBuffer[byte]`가 깊이 5를 쓴다(추정). 재현 `repro/n333_type_rule_str_depth.cy` · `n333_type_rule_map_str_key.cy` | 안전 쪽 오탐 | `typeInner`가 `str`을 잎(거짓)으로 본다. 깊이 상한은 그대로 둔다 | 고침(2027-01-01, 시험 `memory/borrow_scope_type_rule_str.cy`) |
| N-334(2027-01-01, N-325 Fable 리뷰) | (고침 2027-01-01, 전부터 있음) 리스트 원소의 필드 리스트를 빌려 도는 루프(`for xs[0].ns \|&v\|`)가 `xs`의 버퍼를 표시하지 않아, 본문에서 복사본으로 `xs`의 원소를 바꾸면(`t := xs; t[0] = mk(100)`) 해제된 메모리를 읽는다. 전역 변수 쪽(`alias_global_elem_set_loop_panic`)은 막혀 있다. 재현 `repro/n334_loop_elem_field_list.cy` | 메모리 안전 | `markLoopSlice`가 원소가 표시 대상이 아닌 리스트 · 값으로 복사되는 원소에서도 `markOuterSlices`로 바깥 리스트를 표시한다. Fable 리뷰: 원소 필드 리스트의 span을 값으로 도는 루프(`for xs[0].ns.span() |v|`)는 `markOuterSlices`가 숨은 지역 변수와 builtin span을 거슬러 바깥 리스트를 표시한다(`loop_span_elem_field_panic`). 버퍼 전체 표시라 다른 원소를 바꿔도 panic한다(보수적) | 고침(2027-01-01, 시험 `memory/loop_elem_field_list_panic.cy`) |
| N-335(2027-01-01, N-327 ~ N-334 Fable 리뷰) | (고침 2027-01-01, 전부터 있음) trait의 default method가 `scope` 결과를 돌려주면(`fn via() -> scope &It: return self.fst()`) 타입에 복사한 메서드의 시그니처에 `scope` 매개변수가 없어(`scope_param_idx` 255), `v := &b.via().ns[0]`이 `b`의 리스트를 표시하지 않고 N-325 요약 · keep도 건너뛰었다. 맨 위 리스트(`&self.its[0]`)여도 해제된 메모리를 읽었다. 재현 `repro/n335_trait_default_scope_unmarked.cy` | 메모리 안전 | `reserveDefaultMethods`가 trait 선언이 `scope` 반환이고 `scope` 매개변수가 없으면 수신자(0)를 `scope` 매개변수로 둔다. 본문의 `self`(`$self`를 보는 지역 변수)는 `Proc.default_self`로 기록해 반환 검사와 요약이 `$self`와 같게 본다 | 고침(2027-01-01, 시험 `memory/borrow_trait_default_scope_panic.cy` · `borrow_trait_default_scope_inner_error.cy`) |
| N-336(2027-01-01, N-330 · N-335 Fable 리뷰) | (등록, 전부터 있음, 2027-01-01 대부분 고침) `scope` 호출의 인자가 가지 식이고 결과를 지역 변수가 잡으면(`v := &first(if (k == 0) &a else &b).ns[0]`, 가지가 `scope` 호출인 `&it0(if (k == 0) h.e0() else h.e1()).ns[0]`, `?else`, 수신자 꼴 `(if ...).mit0()`, 루프 `for firstl(if ...).ns \|&x\|`) 표시가 없어 사본으로 바꾸면 해제된 메모리를 읽는다 | 건전성 구멍 · use-after-free | `appendChain` · `scopeCallIn`이 가지 지역 변수를 따라가지 않아 N-330 keep도 바깥 호출만 본다. N-234와 같은 뿌리 | 고침(2027-01-01, 지역 변수가 잡는 꼴: `holdSliceBuffers`가 `scope` 인자인 가지 지역의 자리를 갈래 조건과 함께 모은다(`collectBranchPlaces`, `Chunk.alias_branch_places`). 호출 · 루프 꼴은 `markBranchArg`가 호출 동안 표시하고 가지의 `later`를 지운다(`clearBranchCreated`). 시험 `memory/borrow_branch_scope_arg_panic.cy`. 가지가 `scope` 호출인 꼴 · 수신자 꼴은 따로 확인하지 않았다) | 실행 확인(`repro/n336_scope_call_branch_arg.cy`) |
| N-337(같은 리뷰) | (등록, 2027-01-01 고침, 전부터 있음) `scope` 호출 결과 원소의 필드 리스트를 빌림으로 도는 루프(`for g0(&g).ns \|&x\|`, `for b.fst().ns \|&x\|`, default method `for b.via().ns \|&x\|`)가 호출이 빌린 맨 위 리스트를 표시하지 않는다 | 건전성 구멍 · use-after-free | N-324는 iterable 버퍼만, N-334의 `markOuterSlices`는 프로그램 호출에서 멈춘다 | 고침(2027-01-01): `markOuterSlices`가 경로 아래의 프로그램 `scope` 호출을 찾아 그 호출이 빌려 준 리스트를 루프 동안 표시한다(`markCallLists`). 결과 자체를 도는 루프는 N-172가 이미 표시하므로 건너뛴다. 시험 `memory/loop_scope_call_elem_field_panic.cy`, `memory/loop_scope_method_elem_field_panic.cy` | 실행 확인(`repro/n337_loop_scope_call_elem_field.cy`) |
| N-338(같은 리뷰) | (등록, 고침, 전부터 있음) 가지가 주는 원소 필드 span을 값으로 도는 루프(`for (if (k == 0) xs[0].ns.span() else xs[1].ns.span()) \|v\|`)가 `xs`를 표시하지 않는다. 가지 없는 꼴은 N-334로 panic | 건전성 구멍 · use-after-free | `markOuterSlices`의 숨은 지역 추적이 가지 지역에서 끊긴다 | 고침(2027-01-01): `markLoopBranches`가 가지 지역이면 `markBranchOuterSlices`로 각 갈래 자리의 바깥 리스트를 그 갈래가 돌았을 때만 표시(`guardRange`). slice 항목만 있는 가지는 `readsBranchResult`가 거짓이라 루프 표시가 없었다. 보안 리뷰 반영: 가지 값의 builtin span · 잘라내기(`(if ...).span()`, `(if ...)[1..]`)도 따라가고(`branchLocalUnder`), 갈래의 `scope` 호출이 빌려 준 리스트는 통째로 표시. 시험 `memory/borrow_branch_loop_span_panic.cy`, `memory/borrow_branch_loop_span_guard.cy`, `memory/borrow_branch_loop_span_of_panic.cy`, `memory/borrow_branch_loop_scope_call_panic.cy`. 표시할 리스트를 모두 찾은 뒤 표시한다(표시의 숨은 지역이 끝난 갈래 지역의 IR id를 다시 쓸 수 있어서). 남은 한계: 가지 식이 17개를 넘어 필드가 없는 갈래는 가드 없이 표시해 돌지 않은 갈래의 인덱스를 읽는다('The index 9 is out of bounds.', 지역 변수 꼴과 같은 한계, 해제된 메모리는 읽지 않음) | 실행 확인(`repro/n338_loop_branch_span_elem_field.cy`) |
| N-339(같은 리뷰) | (등록, 2027-01-01 고침, 전부터 있음) trait 객체를 거친 `scope` 호출(`var d &Dyn[Sel] = &s; v := &d.it(&e).ns[0]`, `fn viad(scope d &Dyn[Fst]) -> scope &It: return d.via()`의 `&viad(&b).ns[0]`)이 표시되지 않는다 | 건전성 구멍 · use-after-free | N-335는 구체 타입 호출만 덮는다 | 고침(2027-01-01): `collectSlicePlaces`가 trait 메서드의 `scope` 인자(`CallTrait.scope_idx`)를 따라가고, `collectArgSlices`가 trait 객체로 빌려 준 borrow(`.trait`)를 벗긴다. 시험 `memory/borrow_dyn_scope_param_panic.cy`, `memory/borrow_dyn_scope_arg_panic.cy` | 실행 확인(`repro/n339_dyn_scope_param.cy`) |
| N-340(같은 리뷰) | (등록, 고침, 전부터 있음) 가지 식을 거친 `switch` 대상의 캡처(`switch (if (k == 0) c0(&c) else c1(&c)).*: case .a \|&it\|`)가 표시되지 않는다. 다른 case로 바꾸면 'The index 0 is out of bounds.'(타입 혼동) | 건전성 구멍 · use-after-free | N-332 후속은 가지의 keep만 기록하고 표시는 하지 않는다 | 고침(2027-01-01): `collectCaptureMarks`가 가지 지역이면 `markBranchOuterSlices`로 각 갈래 자리의 바깥 리스트와 갈래의 `scope` 호출이 빌려 준 리스트를 `CaptureMark.slice`(새 `cond`)에 담고, 빌리는 case가 그 갈래가 돌았을 때만 표시한다(`markCapture`, `guardRange`). `scope` 호출 없는 꼴(`(if (k == 0) &cs[0] else &cd).*`)도 같다. Fable 리뷰 반영: 끝난 호출 임시값 건너뛰기는 그 임시값 자체에만(안쪽 리스트 `&hs.span()[0].its[0]`는 오류), 경로 지역은 가지 결과 지역보다 먼저 선언된 것만 살아 있다고 본다(`branchLimit`: 끝난 지역의 IR id를 뒤 지역이 다시 써서 가지 인자 둘에서 컴파일러가 죽었다). 시험 `memory/borrow_branch_switch_capture_panic.cy`, `memory/borrow_branch_switch_capture_guard.cy`, `memory/borrow_branch_arg_inner_branch_error.cy`, `memory/borrow_branch_arg_span_temp_error.cy` | 실행 확인(`repro/n340_switch_branch_scope_call.cy`) |
| N-341(같은 리뷰) | (등록, `5d851dac`에서 생김, 2027-01-01 고침) 맨 위 리스트의 span을 주는 `scope` 호출의 원소(`fn (scope &H) g() -> scope &It: return &self.all()[0]`, `all`이 `self.es.span()`)를 지역 변수가 잡으면 '... can borrow into a list inside an element ...'로 거부했다 | 맞는 프로그램 거부 | `innerChain`이 `root_elem`일 때 호출 결과 자체(span)의 첫 인덱스까지 안쪽으로 셌다. 고침: 프로그램 `scope` 호출이 돌려준 span 자체(`spanCallResult`)는 `root_elem`으로 안쪽이 되지 않는다. 그 span의 원소 수준은 호출의 요약이 정한다. 리스트 빌림 결과(`&self.es[0].items`를 `&[]It`로)는 요약이 자리만 세므로 그대로 안쪽이다(보안 리뷰) | 고침(2027-01-01, 시험 `memory/borrow_scope_span_elem_return_panic.cy`, `memory/borrow_scope_list_elem_return_error.cy`) | 리뷰 재현 `rev335/repro/fp1_*` |
| N-342(같은 리뷰) | (등록, `ab91aad4`에서 생김, 2027-01-01 고침) default method가 가지 식이나 `?else`를 돌려주면(`return if (k == 0) self.fst() else self.fst()`) 'The returned borrow must point to what the `scope` parameter `$self` borrows.'로 거부했다. 문구에 숨은 이름 `$self`가 드러났다 | 맞는 프로그램 거부 · 오류 문구 | `checkReturnOwners`의 가지 owner(`borrow_pending`) · loan 검사가 `Proc.default_self`를 몰랐다. 고침: `isScopeOwner`로 세 검사를 묶고, 문구의 `$self`는 `self`로 | 고침(2027-01-01, 시험 `memory/borrow_trait_default_scope_branch_panic.cy`) | 리뷰 재현 `rev335/repro/fp2_*` |
| N-343(같은 리뷰) | (등록, 2027-01-02 닫힘, `5d851dac`에서 생김, 보수적) (a) `idi(&g.g0().ns[0])`가 `!direct` 규칙으로 거부된다(`ns`의 원소가 `int`라 맨 위 표시로 충분). (b) 필드를 지역 변수로 거쳐 돌려주는 함수(`r := &self.f; return r`)가 `acc.unknown`으로 원소 취급되어 `it0(g.fldl())`이 거부된다 | 맞는 프로그램 거부 | 사슬 판정이 간접 인자와 지역 변수 반환을 보수적으로 본다 | 닫힘(2027-01-02): 지역이 keep한 값이 가리키는 곳을 표시하면(`holdScopeResult`) 그 keep의 사슬 오류를 건너뛴다(`ScopeKeep.value_marked`). (a) · (b) 모두 받아들이고, 리스트 원소 안 리스트를 돌려주는 호출의 오류 시험 11개가 pass 시험이 됐다(`borrow_scope_{inner_list,span_deep,span_in_call,summary_levels,compose_chain,compose_return,compose_call,vector_list,list_elem_return}`, `borrow_branch_span_call_inner`, `borrow_trait_default_scope_inner`, `borrow_scope_result_value_mark_panic`). 보안 리뷰 후속: 값의 모든 호출을 모으고(`scopeResultCalls`) 빌려 준 타입이 다르면 모든 빌림을 표시, keep 표시는 이 문장의 keep(`alias_stmt_keeps`) 중 따라간 호출 노드만, 가지 식의 struct 값(`alias_branch_values`)도 따라감(`memory/plain_elem_scope_branch_value_panic`, 전부터 있던 구멍). rev378 후속: 타입 필터가 빌림을 버렸는데 타입이 안쪽 리스트를 다 말하지 못하면(벡터 필드 · map · `&Dyn[T]`, `typesSeeLists`, 지나간 호출의 `unjudged`) 값의 모든 빌림을 표시. 리스트 원소 자리를 빌려 준 호출은 그 리스트 타입으로 본다(`elemListOf`, 전부터 있던 구멍 `vf(&hs.*[0])`). 테스트 `memory/plain_elem_scope_{vector_field,map_value,dyn_branch,elem_field}_panic` | 리뷰 재현 `repro/n343_chain_place_in_elem_refused.cy` |
| N-344(2027-01-01, N-241 Fable 리뷰) | (등록, 2027-01-01 고침, `8404e307`에서 생김) 재귀 원소 타입(`type N: kids []N`)에서 `fn fs() -> scope [&]N: return self.kids[0].kids.span()`의 결과를 바로 넘기면(`hs(t.fs())`) 바깥 리스트를 span 자신의 리스트로 보고 표시하지 않는다 | 건전성 구멍 · use-after-free | `markScopeResultLists`의 `own_elems`가 원소 타입만 비교한다 | 고침(2027-01-01): 원소가 같은 타입의 리스트를 가질 수 있으면(`holdsListOf`) 둘을 가르지 않고 표시한다. 시험 `memory/borrow_scope_result_recursive_span_panic.cy` | 실행 확인(`repro/n344_span_result_recursive_type.cy`) |
| N-345(같은 리뷰) | (등록, 2027-01-01 고침, 전부터 있음) 배타 결과 `scope &&int`를 바로 넘기면(`h(1, t.fm())`, `h(a int, r &&int)`) 표시하지 않는다 | 건전성 구멍 · use-after-free | `&&` 매개변수는 `.ex_borrow` 길을 타서 `markReceiver`에 닿지 않는 것으로 보인다 | 고침(2027-01-01): 바깥 리스트는 공유 표시로 걸고 인자 자신이 표시한 자리(`ScopeReceiver.place`)는 건너뛴다(배타 표시 두 번은 `rename(cell(&&zs[1], 0))`에서 충돌). 시험 `memory/borrow_scope_result_ex_arg_panic.cy` | 실행 확인(`repro/n345_ex_result_arg.cy`) |
| N-346(같은 리뷰) | (등록, 2027-01-01 고침, 전부터 있음) `scope` 결과 아래의 필드 · 인덱스 · span(`h(&t.fit().v)`, `h(&t.fit().ns[0])`, `hsp(t.fit().ns.span())`)을 넘기면 표시하지 않는다. `h(&t.fit().*)`는 panic | 건전성 구멍 · use-after-free | `markCallArgs`가 `place.code == .deref`일 때만 `markScopeResultLists`를 부른다 | 고침(2027-01-01): `markScopeResultLists`가 builtin 호출 · 자리 아래의 프로그램 `scope` 호출을 찾는다(`tempCallUnder`). 시험 `memory/borrow_scope_result_place_arg_panic.cy` | 실행 확인(`repro/n346_place_under_scope_result.cy`) |
| N-347(같은 리뷰) | (등록, 2027-01-01 고침, 전부터 있음) 전역 참조를 수신자나 `scope` 인자로 한 결과를 바로 넘기면(`h(1, gp.fm())`, `h(1, fstp(gp))`) 표시하지 않는다 | 건전성 구멍 · use-after-free | 확인하지 않음 | 고침(2027-01-01): 호출 동안의 표시는 `liveSlicePath`(문장 뒤에도 읽히는가)를 보지 않는다. 숨은 `_ref` 사본은 문장 동안 산다. 시험 `memory/borrow_scope_result_global_ref_arg_panic.cy` | 실행 확인(`repro/n347_global_ref_straight_arg.cy`) |
| N-348(같은 리뷰) | (등록, 2027-01-01 고침, `8404e307`의 빈틈) `globalRefCopyRoot`가 `^P`를 직접 든 전역만 본다. `global gp ?^P`의 `r := fstp(gp.?)`, 전역 struct의 참조 필드 `r := fstp(gh.r)`는 컴파일되고 해제된 메모리를 읽는다 | 건전성 구멍 · use-after-free | `.global` 갈래가 `cur.type.isRefPointer()`를 요구한다 | 고침(2027-01-01): 숨은 지역을 지나 닿은 전역 뿌리는 모두 잡는다. 시험 `memory/borrow_scope_global_opt_ref_error.cy` | 실행 확인(`repro/n348_global_opt_ref_kept.cy`) |
| N-349(같은 리뷰) | (등록, 2027-01-01 고침, 전부터 있음) 전역 리스트를 공유하는 임시 수신자(`h(1, P{rows: gr}.fm())`)가 표시되지 않는다. 지역 변수가 잡으면 'shorter lifetime' 오류 | 건전성 구멍 · use-after-free | 확인하지 않음 | 고침(2027-01-01, N-347과 같은 고침으로 바로 넘기는 꼴이 panic) | 실행 확인(`repro/n349_literal_receiver_arg.cy`) |
| N-350(같은 리뷰) | (등록, 고침, 전부터 있음) 지역 struct의 참조 필드를 수신자로 한 결과(`r := hd.r.fm()`, `h(1, hd.r.fm())`, `hd := H{r: ^P{rows: rs}}`)가 표시되지 않는다 | 건전성 구멍 · use-after-free | `holdPointer`가 수신자 `hd.r`을 문장의 숨은 지역에 옮겨, 표시 경로가 문장 뒤에 없는 그 지역에서 시작해 `holdSliceBuffers`가 버린다 | 고침(2027-01-02): 바로 넘기는 꼴은 N-347로 panic. 지역이 잡는 꼴은 경로를 `alias_ptr_subst`로 원래 자리(`hd.r`)에서 다시 읽는다(`unsubstPlace`, 프로그램 지역에서 시작할 때만, 전역은 N-241처럼 오류). 시험 `memory/borrow_scope_recv_local_ref_field_panic.cy` | 실행 확인(`repro/n350_local_ref_field_receiver.cy`) |
| N-351(같은 리뷰) | (등록, 고침, 전부터 있음) 람다가 잡은 참조를 수신자로 한 결과(`f := fn() => h(1, p.fm())`, 람다 안의 지역 변수 꼴도)가 표시되지 않는다 | 건전성 구멍 · use-after-free | N-350과 같다. 원래 자리가 잡힌 변수(`.captured`)라 `placeLocalRoot`가 루트를 찾지 못했다 | 고침(2027-01-02): 바로 넘기는 꼴은 N-347로 panic. 지역이 잡는 꼴은 `unsubstPlace`가 잡힌 변수에서 다시 읽는다. 시험 `memory/borrow_scope_recv_lambda_captured_panic.cy` | 실행 확인(`repro/n351_lambda_captured_ref.cy`) |
| N-352(같은 리뷰) | (등록, 2027-01-02 닫힘, `8404e307`에서 생김, 낮음) 리스트를 건드리지 않는 빌림(`fn cnt(scope t &P) -> scope &int: return &t.n`)도 `P`에 `[][]int`가 있으면 `c := cnt(gp)`가 '... cannot be found again ...' 오류다 | 맞는 프로그램 거부 | 지역 변수는 호출이 빌려 준 리스트를 모두 표시하므로(`collectSlicePlaces`) 요약을 보지 않는다. `q := gp`로 우회 | 닫힘(2027-01-02): 전역 참조 사본을 지나 빌려 준 리스트는 바로 거부하지 않고 `ScopeKeep.unfound`로 남겨, `checkScopeKeeps`가 사슬 요약(`elem` · `inner` · `deep` · `case_*`)이 있을 때만 거부한다 | 리뷰 재현 `repro/n352_global_ref_no_list_refused.cy` |. 테스트 `memory/borrow_scope_global_ref_field`, `memory/borrow_scope_global_ref_elem_error`
| N-353(2027-01-01, N-341 ~ N-349 Fable 리뷰) | (등록, 일부는 `2150c15d`에서 생김, 2027-01-01 고침) `scope` 결과를 바로 인자로 넘기는 꼴의 남은 것. 오탐(새로 생김): 배타 결과를 바꾸는 함수에 넘기면(`repE(t.el())` of `&&self.es`, `setE(ide(&&t.es[0]))`) callee의 맞는 쓰기가 panic했다. 구멍(전부터): (1) builtin이 겹친 자리(`hsp(t.fit().ns.span()[1..])`, `h(&t.fit().ns.span()[0])`), (2) 빌려 준 리스트보다 두 층 안쪽의 결과(`show(t.g())`, `&self.ms[0].es[0].items[0]`), (3) 옵션 · 컨테이너 결과나 그것으로 감싼 것(`ho(t.fit())`, `hi(t.ofit().?)`, `hv(t.vw())`, `hv(V{r: t.fit()})`), (4) 빌림 수신자(`hn(t.n0())` of `t &P`, `p := &t`) | 건전성 구멍 · 맞는 프로그램 거부 | 오탐: 공유 표시가 callee가 배타로 받은 버퍼에 걸렸다. (1) `tempCallUnder`가 builtin `.span()`에서 멈췄다. (2) 호출은 빌려 준 리스트만 표시한다. (3) `lift` · `init` · 옵션 타입을 따라가지 않았다. (4) `scopeReceiver`가 null이라 표시 함수에 닿지 않았다. 고침: 배타 결과는 그 대상 타입이 담을 수 있는 리스트를 표시하지 않고(`mayHold`) 안쪽 keep도 기록하지 않는다(배타 원소 인자처럼 `checkSliceElemWrite`). `markScopeResultLists`가 builtin을 거듭 내려가고 `lift` · `init_case` · `init`을 따라가며 `borrow_only` 타입을 받는다. 인자로 넘긴 결과도 `ScopeKeep`(`arg`)으로 기록해 안쪽이면 '... while the call that takes it runs. ...' 오류. 수신자 자리가 없으면 결과의 리스트를 직접 표시한다(값으로 받는 매개변수의 리터럴 `hv(V{r: t.fit()})`도). Fable 재리뷰: 배타 결과도 `ScopeKeep`을 기록해 안쪽 리스트의 결과(`setN(t.n0())` of `&&self.es[0].items[0].ns[0]`, 재귀 `&&self.kids[0].kids[0]`, `bb.first().first()`)는 오류로 하고, 그래서 배타 대상 타입의 리스트는 표시하지 않는다(보안 리뷰가 넣은 `typeContains`는 대상 리스트 자체를 표시해 `r[0] = ...`가 panic하던 오탐이었다). 리터럴 안의 트레이트 객체(`VD{d: t.e0c()}`)를 따라가고 builtin 깊이 제한(16, 넘으면 표시 없이 통과)을 없앴다. `-> scope &Dyn[T]`로 원소를 돌려주는 반환(`&self.es[0]`)을 `.trait` 안까지 보아 안쪽으로 잘못 보던 거부도 풀었다. 보안 리뷰: 원소의 payload인 배타 대상(`&&self.es[0].?`)은 그 리스트를 계속 표시한다(`payloadElem`) | 고침(2027-01-01, 시험 `memory/borrow_scope_ex_result_write.cy`, `memory/borrow_scope_ex_result_recursive_error.cy`, `memory/borrow_scope_borrow_receiver_literal_panic.cy`, `memory/borrow_scope_result_dyn_arg_panic.cy`, `memory/borrow_scope_ex_result_payload_panic.cy`, `memory/borrow_scope_result_wrapped_arg_panic.cy`, `memory/borrow_scope_result_inner_arg_error.cy`, `memory/borrow_scope_borrow_receiver_arg_panic.cy`, `memory/borrow_scope_result_place_arg_panic.cy`) | 리뷰 재현 `repro/n353_*` |
| N-354(2027-01-01, N-353 재리뷰) | (등록, 고침, 전부터 있음) 리스트 원소 안 리스트로의 배타 빌림을 인자로 넘기기. `setN(&&xs[0].ns[0])`(`gi = xs`)에서 callee가 `gi[0] = mk(100)` 뒤 `r.*`를 읽으면 해제된 메모리를 읽는다. `setN(&&t.e0().items[0].ns[0])`(scope 결과 아래 자리)도 같다. 원소의 payload(`setE(&&t.es[0].?)` of `es []?E`, callee가 `ge[0] = none`)도 해제된 메모리를 읽는다(scope 결과 꼴 `setE(t.e0())`는 N-353에서 표시) | 건전성 구멍 | 배타 원소 인자는 표시하지 않는다(`checkSliceElemWrite`만). 공유 표시로 바깥 리스트를 덮으면 callee가 빌림으로 쓰는 것과 겹쳐 오탐이다. 대상보다 바깥에 있는 리스트만(대상이 든 리스트는 빼고) 표시해야 한다 | 고침(2027-01-01): `markExArgOuter`가 배타 원소 인자의 자리를 바로 담은 리스트(경로의 첫 인덱스, `directList`)는 두고 그 바깥 리스트의 원소를 호출 동안 공유 표시한다. 자리가 원소의 payload 안이면(`es[0].?`) 그 원소도 표시한다. 리스트 경로가 숨은 지역에 옮겨졌으면 원래 경로를 따른다(`hiddenSrcPlace`). 시험 `memory/borrow_ex_arg_inner_list_panic.cy`, `memory/borrow_ex_arg_payload_elem_panic.cy`, `memory/borrow_ex_arg_under_scope_result_panic.cy` | 리뷰 재현 `repro/n354_*` |
| N-355(2027-01-01, N-353 재리뷰) | (등록, 고침, 전부터 있음) `scope` 결과에 대한 `switch`. `switch idc(t.c0()).*: case .a \|&it\|`(중첩 호출)나 빌림 수신자(`t &H`)의 `switch t.c0().*`에서 본문이 `gc[0] = C.b(1)`로 바꾸면 'The index 0 is out of bounds.'(해제된 메모리). 지역 수신자의 `switch t.c0().*`는 panic한다 | 건전성 구멍 | `CaptureMark`가 N-353의 중첩 호출 · 빌림 수신자 꼴을 따라가지 않는다(N-340의 형제) | 고침(2027-01-01): `collectCaptureMarks`가 대상 아래 `scope` 호출이면 인자처럼 `markCallLists`로 그 호출이 빌려 준 리스트를 캡처 표시에 담는다(배타 결과는 `ex_t`로 대상 리스트를 뺀다). 시험 `memory/switch_scope_result_borrow_recv_panic.cy`, `memory/switch_scope_result_nested_panic.cy` | 리뷰 재현 `repro/n355_*` |
| N-356(2027-01-01, N-234 · N-336 Fable 리뷰) | (등록, 고침, 전부터 있음) 가지 값 인자의 남은 꼴. (1) `?else` · `!else`의 값 쪽이 `scope` 호출일 때(`g(fo(&xs, 0) ?else &d)`, `g(fe(&a, 0) !else &d)`) 표시가 없다. (2) `scope` 인자로 `?else` · `!else`를 준 결과를 지역이 잡는 꼴(`v := &first(o ?else &a).ns[0]`, `fl(&b, 9) !else &a`). (3) 리터럴 안의 가지(`gv(V{r: if (k == 1) &xs[0].ns[0] else &d})`). (4) 가지 인자 안의 `scope` 호출(`g(if (k == 0) &first(if (k == 0) &a else &b).ns[0] else &d)`). 모두 callee가 사본으로 바꾸면 해제된 메모리를 읽는다 | 건전성 구멍 | 가지 값이 `scope` 호출이면 `alias_branch_calls`에만 있고 리스트 · 자리로 모이지 않는다(`collectBranchPlaces`). 리터럴은 `wrappedPlaces`가 가지 지역을 따라가지 않는다. 안쪽 `scope` 호출의 인자 가지는 `markBranchArg`가 모으지 않는다 | 고침(2027-01-01): (1)은 갈래의 `scope` 호출이 빌려 준 리스트를 통째로 표시하면서 막혔다(`lentList`). (2)는 `?else` · `!else`의 값 쪽 항목에도 갈래 조건을 주고(태그 범위를 값 쪽 앞에서 시작), 값 쪽이 프로그램 지역의 리스트 빌림(`o ?&[]It`, `heldListOf`)이거나 리스트 빌림을 돌려주는 `scope` 호출(`scope !&[]It`, `appendCallLists`)이면 그 리스트를 `BranchLocal.lists`에 넣어 막았다(전에는 모르는 값 하나가 모든 리스트를 버렸다). (4)는 '... through a local of a branch that has ended ...' 컴파일 오류로 안전하다. (3)은 인자가 만드는 리터럴 안의 가지 지역도 모아 막았다(`collectArgBranchPlaces`). 보안 리뷰 반영: 값 쪽이 result 지역(`r !else &a`)이면 payload 경로를 다시 읽을 수 없어 '... cannot be found again after the statement ...' 컴파일 오류로 닫고, 피연산자가 지역에 보관한 빌림에는 갈래 조건을 붙이지 않고 필드 없는 갈래로 둔다(`siblingStart`, `markUntaggedBetween`: 가드 없이 표시하고 계산 인덱스는 오류). 리터럴 안 trait 객체(`&Dyn[T]`)도 따라간다. 시험 `memory/borrow_branch_else_scope_arg_panic.cy`, `memory/borrow_branch_err_else_scope_arg_panic.cy`, `memory/borrow_branch_else_scope_arg_guard.cy`, `memory/borrow_branch_literal_arg_panic.cy`, `memory/borrow_branch_err_else_local_scope_arg_error.cy`, `memory/borrow_branch_literal_trait_arg_panic.cy`. 리뷰 후속(2027-01-02): 값 쪽이 다른 빌림 인자에 저장한 빌림이 기본값 쪽에서 빠지던 회귀는 `scope` 인자를 다른 인자에 빌려 주는 호출의 표시(`AliasPending.lend_t`)로, 같은 문장이 옵션 지역을 다시 대입하면 표시가 다른 리스트를 읽던 회귀는 컴파일 오류(`rootWritten`)로 고쳤다. 그 리뷰 반영: `&&x` 인자(`it := firstm(&&xs)`)는 대입으로 치지 않고(`ir.LocalWrite`), 빌림이 지나지 않는 필드(`v, h.n = ...`)도 치지 않는다(`writeCovers`). 대입되는 지역이 빌림을 담는 값이면(`h.q, h.p = ...`, `v = V{...}`) 면제 없이 오류. 시험 `memory/borrow_scope_ex_keep_same_stmt.cy`, `memory/borrow_scope_arg_reassign_target_*_error.cy`, `memory/borrow_branch_list_reassign_target_error.cy` | 리뷰 재현 `repro/n356_*` |
| N-357(2027-01-01, N-340 Fable 리뷰) | (등록, 고침, 전부터 있음) 가지 값을 인자로 받은 `scope` 호출의 결과를 루프 · 지역이 소비하는 꼴. `for dsp(if (k == 0) &c else &e) \|v\|`, `v := &d0(if (k == 0) &c else &e).ns[0]`(`c`는 리스트 필드 `its`를 가진 struct, 호출은 그 원소 안 리스트를 빌려 준다). 본문이 `t := c.its; t[0] = ...`로 바꾸면 해제된 메모리를 읽는다. 가지 없는 `d0(&c)`는 panic, `switch c0(if ...).*`는 N-355로 panic | 건전성 구멍 | 가지 인자 안의 struct 자리가 빌려 준 리스트(`c.its`)를 `collectBranchPlaces`가 모으지 않는다(리스트 자체를 빌린 `&a`만 `BranchLocal.lists`) | 고침(2027-01-01): 리스트가 아닌 자리의 빌림인 가지 값(`&c`)을 `BranchLocal.borrows`(`Chunk.alias_branch_borrows`)에 남기고, `scope` 인자로 받으면 `collectArgSlices`로 그 안의 리스트를 갈래 조건과 함께 모은다(`collectBranchArgSlices`). 지역이 잡는 꼴(`holdSliceBuffers`), 루프(`markLoopArgSlices`, 수신자를 못 찾아도), 호출 인자 · `switch`(`markCallLists`가 가지 자리도 모으고 가드로 표시)에 쓴다. 시험 `memory/borrow_branch_struct_scope_arg_panic.cy`, `memory/borrow_branch_struct_scope_loop_panic.cy`. 리뷰 반영(2027-01-02): `lend_t`는 dst가 담는 빌림 타입으로 좁히고(`collectLentSlices` · `lentTargets`, `Bs{p &str}`는 표시 없음), 리스트 가지 인자도 모은다. 옵션 지역의 `oc ?else &e`는 payload를 읽고(`heldPayload`), 계산 인덱스 가지(`&cl[k + 0]`)는 지역이 잡으면 컴파일 오류(루프는 전처럼 호출 동안 표시). 시험 `memory/borrow_scope_arg_lent_other_type.cy`, `memory/borrow_scope_arg_lent_branch_list_panic.cy`, `memory/borrow_branch_struct_scope_index_error.cy`. 2차 리뷰 반영: 지역이 아닌 옵션 · result 지역 · 리터럴 부분 · struct 빌림 `scope` 호출의 갈래도 닫고(표시 또는 오류), 값을 만든 옵션 · `none`은 표시, 호출 · 루프 소비는 오류 없음(`Chunk.alias_keep_places`). 가지 리터럴 수신자(`(if ...).show()`)도 표시 | 리뷰 재현 `repro/n357_*` |
| N-358(2027-01-01, N-340 Fable 리뷰) | (등록, 고침, 전부터 있음) `scope` 호출 결과를 거쳐 닿는 안쪽 리스트. `switch xc(&x).cs[0]:`(`xc`가 `&x.xs[0]` 반환) 뒤 `t := x.xs[0].cs; t[0] = ...`, `for fh(&hs).its[0].ns.span() \|v\|` 뒤 `t := hs[0].its; t[0] = ...`가 해제된 메모리를 읽는다. 가지와 무관 | 건전성 구멍 | 루프 · 캡처 표시가 호출이 빌려 준 리스트만 보고 결과 아래 자리의 바깥 리스트(`x.xs[0].cs`)는 보지 않는다 | 고침(2027-01-02): `markOuterSlices`가 다시 읽을 수 없는 바깥 리스트가 `scope` 호출 결과 아래에 있고 원소가 관리 타입이면 지역 꼴(N-321)과 같은 컴파일 오류를 낸다. 시험 `memory/borrow_loop_scope_result_inner_list_error.cy`, `memory/borrow_switch_scope_result_inner_list_error.cy` | 리뷰 재현 `repro/n358_*` |
| N-359(2027-01-02, N-356 Fable 리뷰) | (등록, 고침, 전부터 있음) 지역이 아닌 옵션을 값 쪽으로 둔 `?else`. `v := &first(h.o ?else &a).ns[0]`(필드), `os[1] ?else &a`(배열 원소), `(oo ?else none) ?else &a`, `if (k == 1) o.? else &a` 뒤 `ga[0] = ...`가 해제된 메모리를 읽는다 | 건전성 구멍 | `heldListOf`가 지역만 따라가 리스트를 못 찾으면 기본값 쪽 리스트(`a`)까지 빠진다 | 고침(2027-01-02): `scope` 인자 자리에서 리스트를 모르는 가지(`BranchLocal.lists == null`, 계산 인덱스가 아닌)를 컴파일 오류로(`checkBranchArgLists`). 시험 `memory/borrow_branch_else_field_scope_arg_error.cy` | 리뷰 재현 `repro/n359_*` |
| N-360(2027-01-02, N-356 Fable 리뷰) | (등록, 고침, 전부터 있음) 원소 타입이 다른 안쪽 리스트를 주는 `scope` 호출을 `?else` 값 쪽으로. `inner(scope xs &[]Out, n int) -> scope ?&[]It`가 `&xs[0].its`를 줄 때 `&first(inner(&os, n) ?else &a).ns[0]`가 값 쪽 · 기본값 쪽 모두 해제된 메모리를 읽는다 | 건전성 구멍 | `appendCallLists`가 false면 `takeBranchLists`가 리스트를 모두 버린다 | 고침(2027-01-02): N-359와 같은 검사. 시험 `memory/borrow_branch_else_inner_list_scope_arg_error.cy` | 리뷰 재현 `repro/n360_*` |
| N-361(2027-01-02, N-356 Fable 리뷰) | (등록, 고침, 전부터 있음) 재귀 타입의 안쪽 리스트. `kidsof(scope xs &[]N, n int) -> scope ?&[]N`가 `&xs[0].kids`를 줄 때 `&firstn(kidsof(&ns, n) ?else &da).ns[0]` 뒤 `gk[0] = ...`가 해제된 메모리를 읽는다 | 건전성 구멍 | 원소 타입이 같아 바깥 `ns`만 표시한다. N-344와 같은 모양 | 고침(2027-01-02): `takeBranchLists`가 원소가 제 타입의 리스트를 가질 수 있으면(`holdsListOf`) 호출이 빌려 준 리스트를 가지 리스트로 적지 않아, N-359 검사(`checkBranchArgLists`)가 컴파일 오류를 낸다. 가지 값을 지역에 먼저 두면 표시된다. 시험 `memory/borrow_branch_else_recursive_scope_arg_error.cy`. 리뷰 반영: 다른 원소 타입의 리스트가 제 원소 타입의 리스트를 가질 수 있을 때도(`S{xs []It, outs []Out}`) `appendCallLists`가 가지 리스트로 적지 않는다. 시험 `memory/borrow_branch_else_inner_same_elem_error.cy` | 리뷰 재현 `repro/n361_*` |
| N-362(2027-01-02, N-356 Fable 리뷰) | (등록, 2027-01-02 닫힘, 전부터 있음) 리터럴 인자의 뒤 필드가 자리를 바꿈. `gvnn(VN{r: &xs[0].ns[0], n: clob()})`(가지 있든 없든, 중첩 리터럴도) | 건전성 구멍 | 뒤 인자 규칙이 같은 리터럴의 뒤 필드는 보지 않는다. 뒤 인자와 같은 컴파일 오류가 기대 | 열림. 시도(2027-01-02): 인자가 만드는 값 안 `&p`의 `later`를 보고 컴파일 오류로 막으면 N-218 시험(`memory/slice_share_arg_literal_value_panic.cy`, `slice_share_arg_early_borrow_order.cy`, `slice_share_arg_other_index.cy`의 `take(Named{p: &zs[0], n: five()}, ...)`)이 깨져 되돌렸다. 빌림을 만든 뒤 뒤 코드가 도는 동안 표시를 두거나(식 중간 문장, `seqFlush`), `&p` 필드를 뒤 인자처럼 늦게 잡아야 한다. 닫음(2027-01-02): 가지 없는 `&p` 필드는 이미 뒤로 미뤄 잡는다(F-260, 출력 101). 가지 식이 끝날 때의 호출 수(`BranchLocal.end_calls`, `ir.Buffer.code_call_count`: 프로그램 코드를 돌리지 않는 `@destruct`와 옵션을 감싸는 builtin `@init`만 제외, `str(x)`는 셈)가 호출 시점과 다르면 뒤 인자와 같은 꼴의 오류다. 처음의 IR 모양 검사(`literalLaterCode`)는 `[1]VN{..}[0]`, 옮겨진 피연산자를 놓쳐 바꿨다(보안 리뷰) | 리뷰 재현 `repro/n362_*`, 테스트 `memory/borrow_branch_literal_later_field_*` |
| N-363(2027-01-02, N-356 Fable 리뷰) | (등록, 고침, 전부터 있음) 리터럴 인자의 다른 꼴. 빌림 수신자 `V{r: &xs[0].ns[0]}.show()`(`fn (&V) show()`), 필드 읽기 `gr(V{r: ...}.r)`, 명시 변환 `gov(?V(V{r: ...}))`가 가지가 있든 없든 해제된 메모리를 읽는다 | 건전성 구멍 | `collectArgBranchPlaces`와 평범한 인자 표시가 이 꼴을 따라가지 않는다 | 고침(2027-01-02): 가지 없는 꼴(`gv(V{r: &xs[0].ns[0]})`)부터 표시가 없었다. `addLiteralSlices`가 값 인자 · 리터럴 수신자 · 리터럴에서 읽은 빌림 인자 안의 `&p`를 `slice_args`로 표시하고(`hiddenInit`로 숨은 지역의 리터럴을 따라감), `collectArgBranchPlaces`가 필드 읽기 · 수신자 · 내장 변환을 따라간다. 시험 `memory/borrow_literal_*_panic.cy`. 리뷰 반영: deref · unwrap · payload · 내장 `@index` 호출을 거친 리터럴 부분과 배타 리터럴 수신자도 따라간다 | 리뷰 재현 `repro/n363_*` |
| N-364(2027-01-02, N-356 리뷰 반영의 Fable 리뷰) | (등록, 고침, 전부터 있음) 빌림 커서가 제가 닿는 리스트의 원소 안으로 걸어감. `while i < 2: cur = &cur.kids[0]` 뒤 사본으로 바꾸면 segfault, `cur = &cur.kids[0].kids[0]`는 쓰기 없이도 'The index 0 is out of bounds.' panic. 옵션 커서(`cur = &cur.?.kids[0]`)는 1247f83c부터 오류라 꼴이 갈렸다 | 건전성 구멍 · 거짓 panic | `rootWritten`이 빌림을 잡는 지역 자신의 대입을 면제했는데, 표시는 문장 뒤에 경로를 새 `cur`로 다시 읽는다 | 고침(2027-01-02): 면제를 없애 컴파일 오류('`cur` is set to a borrow into the elements of a list that it reaches itself, ...', `isCursorLocal`). `scope` 호출로 걷는 꼴(`cur = kid(cur)`)도 같다. 매뉴얼은 전부터 커서를 참조로 두라고 안내했다. 시험 `memory/borrow_cursor_reassign_loop_error.cy`, `memory/borrow_cursor_reassign_option_error.cy`, `memory/borrow_scope_param_reassign_error.cy`(문구 바뀜). 리뷰 반영: 참조 뒤 자리로 걷는 커서(`cur = &cur.next.?.*`, segfault였음)와 참조 뒤 자리의 루트를 같은 문장이 바꾸는 꼴도 `holdPending`에서 오류. 시험 `memory/borrow_cursor_reassign_ref_error.cy`, `memory/borrow_ref_place_reassign_same_stmt_error.cy` | 재현 `repro/n364_*` |
| N-365(2027-01-02, N-357 2차 리뷰) | (등록, 2027-01-02 닫힘, 전부터 있음) `scope` 함수가 인자의 옵션 · case 필드에 든 빌림을 돌려주는 꼴. `fn hodd(scope h &HH) -> scope &D: return h.od.?`(`od ?&D`) 뒤 `v := &dd(hodd(&h)).ns[0]`, `v := &hodi(&h).ns[0]`(`return &h.od.?.its[0]`), `&self.q.?.rows[0][1]`를 돌려주는 메서드, 옵션 매개변수 payload로 빌리는 `d3(h.op)`가 표시 없이 해제된 메모리를 읽는다 | 건전성 구멍 · use-after-free | `collectHeldSlices`는 옵션 · case 안의 빌림을 따라가지 않는다(다른 갈래면 포인터가 쓰레기, N-174) | 닫힘. 반환 요약 `Func.scope`(`ScopeSummary`)에 `case_ref` · `case_inner` · `case_param`을 더하고 `checkScopeKeeps`에서 판정한다. 가지 안 호출(`hod(&h) ?else &e`)도 요약으로 판정해 af28345a의 과잉 거부(`getd(&h)`, `unw(oc)`)를 풀었다. 갈래를 확인하며 따라가는 표시는 하지 않았다(결정 `project_scope_return_summary.md`) | 재현 `repro/n365_*`, 테스트 `memory/borrow_scope_case_*` |
| N-148(2026-12-23, N-142 후속 리뷰) | (0.5.13 뒤 등록, 0.5.14 뒤 고침 2026-12-23) 지역 변수에 borrow를 담는 선언문 `r := &h.xs[idx(^T{id: 1})]`에서 임시 `^T`는 문장 끝에 해제된다. 그 `@deinit`이 전역 별칭으로 `h.xs`를 바꾸면 `r`이 해제된 메모리를 읽는다. `r`에 쓰면 Debug가 'write after free'로 죽는다. `Map` · `HashMap` · 리스트가 같다. borrow를 지역 변수에 담지 않는 문장은 안전하다. 고친 뒤에는 borrow를 지역 변수에 담는 문장이 빌린 자리를 먼저 표시하고, `@deinit`이 스크립트를 돌릴 수 있는 임시는 그 뒤에 해제한다. 분기 식 안에 그런 임시가 있으면 컴파일 오류다 | 건전성 구멍 | 선언문 자신의 임시를 해제하는 일이 지역 변수에 담은 borrow의 기록에 걸리지 않는다 | 고침(2026-12-23, 시험 `memory/alias_local_temp_deinit_*`) | 실행 확인(`repro/n148_borrow_decl_temp_deinit.cy`: 40a22b6c Debug가 `1` 대신 `6148914691236517205`) |
| N-149(2026-12-23, N-142 후속 리뷰) | (0.5.13 뒤 등록, 0.5.14 뒤 고침 2026-12-23) 전역 변수나 람다가 잡은 참조에서 시작하는 `g.?.c.get_or_put(k, v)`는 키의 `hash`가 그 맵에 한 변경을 panic 없이 버린다. 지역 변수 `^H`에서 시작하면 N-142의 panic이 난다. 메모리는 안전하다. 고친 뒤에는 꺼낸 자리를 호출 동안 표시해, 그 자리를 바꾸면 panic한다. 다른 컨테이너 속 자리는 호출 뒤에 비었는지 본다 | 의미 불일치 | `sema_move.finishGlobalTake`가 맵을 자리에서 꺼내 호출하고 되돌려 놓는다 | 고침(2026-12-23, 시험 `memory/global_take_*`) | 실행 확인(`repro/n149_get_or_put_take_drops_hook_change.cy`: `hash` 안에서는 `has7=true`, 뒤에는 `has7=false`) |
| N-150(2026-12-23, 03장 예제 확충) | (0.5.13 뒤 등록, 2026-12-23 고침) 리터럴 이항식을 인자로 넘기면 overload의 선언 순서에 따라 부르는 함수와 계산 값이 바뀐다. `g(7 / 2)`는 `g(x float)`를 먼저 선언하면 `float 3.5`, `g(x int)`를 먼저 선언하면 `int 3`이다. 모호성 오류도 없다. O-23의 "인자가 식"과 같은 계열이지만, 감싸는 타입이 아니라 값이 달라진다. 고친 뒤에는 정수 리터럴 식이면 정수 overload가 먼저다(`literal_fits_exact` · `literalRound`, `project_number_operands.md` "숫자 리터럴만의 식" 절) | 조용한 오답 | 정확 일치 패스에서 매개변수 타입이 리터럴 피연산자의 힌트로 넘어간다. `literal_fits_exact`(`src/sema_func.zig:2891`)는 맨 리터럴만 보므로 이항식은 모호성 검사에서 빠진다 | 고침 | 실행 확인(`repro/n150_overload_literal_expr_order.cy`: Linux x86_64 배포 바이너리 0.5.10 · 0.5.13 · 0.5.14 모두 같음) |
| N-151(2026-12-23, 03장 예제 확충) | (0.5.13 뒤 등록, 2026-12-23 고침) 더하기의 두 항을 바꾸면 값이 달라진다. 기대 타입 `float`의 힌트가 리터럴 피연산자에만 닿기 때문이다. `i`가 7일 때 `var a float = 7 / 2 + i / 2`는 6.5, `i / 2 + 7 / 2`는 6.0이다. 고친 뒤에는 리터럴만의 식에만 기대 타입 float가 닿는다(`sema_lit.operandTarget`, `project_number_operands.md` "숫자 리터럴만의 식" 절) | 조용한 오답(의미 정의) | N-150과 같은 힌트다. `docs/decisions/project_number_operands.md`는 목표 타입이 식 안으로 번지지 않는다고 적는데, 리터럴은 목표 타입을 따른다 | 고침 | 실행 확인(`repro/n151_literal_hint_operand_order.cy`: Linux x86_64 배포 바이너리 0.5.10 · 0.5.13 · 0.5.14 모두 같음) |
| N-152(2026-12-23, 03장 예제 확충) | (0.5.13 뒤 등록, 2026-12-23 고침) cte와 런타임의 수 변환이 다르다. (1) 같은 `g(7 / 2)`가 `const`에서는 `int` 쪽을, 런타임에서는 `float` 쪽을 부른다. (2) `fn half(n int) -> float: return n / 2`는 런타임에 되지만 `const H = half(7)`은 'Expected type `float`. Found `int`.'다. 고친 뒤에는 cte가 같은 규칙을 쓰고 `evalFitTarget`이 암시적 수 변환을 한다(`project_number_operands.md` "숫자 리터럴만의 식" 절) | 조용한 오답(1) · rejects-valid(2) | cte에는 리터럴 힌트가 없고, `evalFitTarget`(`src/cte.zig:1632`)에는 `int` → `float` 변환이 없다. 계통 D(두 번째 해석기)에 든다 | 고침 | 실행 확인(`repro/n152_cte_runtime_overload.cy`, `repro/n152_cte_no_int_to_float.cy`: Linux x86_64 배포 바이너리 0.5.10 · 0.5.13 · 0.5.14 모두 같음) |
| N-153(2026-12-23, 08장 예제 확충) | (0.5.13 뒤 등록, 2026-12-23 고침: `cyber.h`에 `CLSpan`과 `cl_thread_span`을 더했다) `cyber.h`에 `[&]T` 매개변수를 읽는 구조체와 접근자가 없다. 헤더는 빌리기만 할 때 `[&]T`로 선언하라고 한다. 그런데 그 매개변수를 `cl_thread_slice`로 읽으면 두 워드 자리에서 네 워드 `CLSlice`를 읽어 segfault한다(종료 139). `{ptr, len}`을 직접 선언해 `cl_thread_param(t, 16)`으로 읽으면 된다 | API · 문서 불일치 | span의 C 쪽 표현이 공개 API에 없다 | 고침 | 실행 확인(되는 꼴은 08장 4.3의 `x08_host_bind.c`, 0.5.13 Linux x86_64 `libcyber.a`) |
| N-154(2026-12-23, 08장 예제 확충) | (0.5.13 뒤 등록, 2026-12-23 고침) 호스트 함수가 값으로 받은 `str`에 `cl_str_deinit`을 빠뜨리면 eval이 'Reference cycle: 1 heap object is still alive ... `StrBuffer` x1 ...' panic으로 끝난다. 순환이 아니라 호스트의 누수인데, 문구는 스크립트의 `^T`를 고치라고 안내한다. 고친 뒤에는 참조를 담지 않는 객체만 남으면 순환이라고 하지 않고 'Memory leak: ...'으로 호스트의 누수를 말한다. 내장 타입만 남아 둘을 가를 수 없으면 두 원인을 다 적는다(`Thread.allocCycleMsg`) | 진단 | 종료할 때의 순환 검사는 남은 객체의 수만 보고 원인을 가르지 않는다 | 고침 | 실행 확인(08장 4.3의 `x08_host_bind.c`, `size_leak`) |
| N-155(2026-12-23, 09장 예제 확충) | (0.5.13 뒤 등록, 2026-12-23 고침) 오류 문구를 그대로 따르면 틀린 값을 내는 코드가 된다. `m.get(w) + 1`의 오류 문구는 '... or give a default with `?else`.'다. 이를 따른 `m.get(w) ?else 0 + 1`은 컴파일되지만 `+ 1`이 기본값 쪽에 붙어 세기가 늘 1이다. `(m.get(w) ?else 0) + 1`이 맞는 꼴이다. 고친 문구는 괄호를 쓴 꼴 `(x ?else y)`를 보인다. `!else`도 같다. `not`은 `?bool` · `!bool`일 때만 `not (x ?else y)`를 권한다. 우선순위는 그대로다 | 진단 | `?else`의 우선순위가 `+`보다 낮은데 문구에 괄호 안내가 없다 | 고침 | 실행 확인(`repro/n155_else_default_precedence.cy`: Linux x86_64 배포 바이너리 0.5.10 · 0.5.13 · 0.5.14 모두 같음) |
| N-156(2026-12-23, 01장 예제 확충) | (0.5.13 뒤 등록, 2026-12-23 고침: 보간의 중괄호 뒤에서 `after_whitespace`를 지운다) 문자열 보간의 `}` 앞에 공백이 있으면 뒤에 오는 보간의 인덱스가 깨진다. `'%{a} %{xs[0]}'`는 되고 `'%{a } %{xs[0]}'`는 'Expected right brace.'다 | rejects-valid | `tokenizeOne`이 보간 중 중괄호에서 `after_whitespace`가 선 상태를 그대로 넘긴다. 그래서 다음 `[`가 `space_left_bracket`이 된다(`src/tokenizer.zig:334-360`) | 고침 | 실행 확인(`repro/n156_interp_space_bracket.cy`: Linux x86_64 배포 바이너리 0.5.10 · 0.5.13 · 0.5.14 모두 같음) |
| N-157(2026-12-23, 01장 예제 확충) | (0.5.13 뒤 등록, 2026-12-23 고침) 복구 모드(`cyber-lsp`)에서 문장 뒤에 토큰이 남는 오류(`z := x 1`)가 나면, 그 함수의 나머지 줄에 있는 오류가 진단에서 빠진다. 고친 뒤에는 문장 뒤에 남은 토큰을 바깥의 어느 구문도 받지 않으면 최상위 문장을 다시 읽는다. 이때 그 본문에서 오류를 보고하고 다음 줄부터 잇는다(`Parser.parseBodyStatements`의 `body_ends`). 괄호를 세어 미리 판단하는 방법은 정상 코드에 거짓 오류를 낸다. 람다 인자의 본문에서는 아직 나머지 줄을 건너뛴다 | 진단 | `parseBodyStatements`가 본문을 닫은 뒤 최상위에서 들여쓰기 0으로 재동기화한다 | 고침 | 실행 확인(01장 4.8의 `x01_recover.cy`, 0.5.13 `cyber-lsp`) |
| N-158(2026-12-23, N-43 리뷰) | (0.5.14 뒤 등록, 전부터 있음. 2026-12-23 고침) `^Dyn[T]` 수신자의 trait 호출(`d.walk()`)은 객체를 표시하지 않는다. 그래서 기본 메서드 `walk`가 `self.items()`를 도는 동안 부른 메서드가 전역 변수로 객체를 바꾸면 해제된 메모리를 읽는다. `^H` 수신자는 panic한다. 고친 뒤에는 trait 호출이 `^Dyn[T]` 수신자의 객체를 호출 동안 표시한다(`sema_alias.markTraitReceiver`, `project_alias_exclusivity.md` 'trait 호출의 수신자 표시' 절) | 건전성 구멍 · use-after-free | trait 호출은 `markCallArgs`의 수신자 표시를 거치지 않는다. N-43의 `@borrow_mark_dyn`을 호출 동안 걸면 된다(모든 trait 호출의 비용을 잰 뒤) | 고침 | 실행 확인(`repro/n158_default_method_self_loop.cy`, 24e3de3b 뒤 Debug: 해제된 메모리 읽기로 중단) |
| N-159(2026-12-23, N-43 리뷰) | (0.5.14 뒤 등록, 전부터 있음. 2026-12-23 고침) trait 메서드가 돌려준 borrow 뒤에 오는 피연산자나 인덱스가 객체를 바꿀 수 있다: `d.first().* + wipe(h2)`, `d.items()[wipe(h2)]`. `^H`에서는 각각 컴파일 오류와 panic이다. 고친 뒤에는 호출이 borrow를 돌려주면 N-158의 표시가 문장 끝까지 간다(`project_alias_exclusivity.md` 'trait 호출의 수신자 표시' 절) | 건전성 구멍 · use-after-free | 같은 문장 안에서 쓰는 것은 표시도 거부도 하지 않는다(`scopeReceiver`의 `unheld`) | 고침 | 실행 확인(`repro/n159_trait_borrow_later_operand.cy`, 24e3de3b 뒤 Debug: 해제된 메모리 읽기로 중단) |
| N-160(2026-12-23, N-43 리뷰) | (0.5.14 뒤 등록, 전부터 있음. 2026-12-23 고침) `scope` 메서드가 trait 객체의 borrow를 돌려줄 수 있다. 필드의 객체(`return self.d.items()`)와 함수의 지역 변수가 가리키는 객체(`var d ^Dyn[Fst] = mk()` 뒤 `return d.items()`)가 그렇다. `^H` 필드는 컴파일 오류다. 고친 뒤에는 `traitCallResult` · `deepRef`가 `call_trait`의 수신자를 보고 컴파일 오류를 낸다(`project_alias_exclusivity.md` 'trait 호출의 수신자 표시' 절) | 건전성 구멍 · use-after-free | 반환 검사(`checkReturnHops`와 borrow의 주인 검사)가 `call_trait`의 수신자를 보지 않는다 | 고침 | 실행 확인(`repro/n160_scope_return_trait_borrow.cy`, 24e3de3b 뒤 Debug: 해제된 메모리 읽기로 중단) |
| N-161(2026-12-23, N-43 리뷰) | (0.5.14 뒤 등록, 전부터 있음. 2026-12-23 고침) `s := h.res()!`(`res() -> scope ![&]str`)를 담은 뒤 다른 참조로 `h`를 바꾸면 `s[0]`이 해제된 메모리를 읽는다. 구체 타입과 trait 객체가 같다. `scope` 함수의 `return self.d.res()!`도 반환 검사를 지난다. 고친 뒤에는 `noteTempSrc` · `tempCallUnder`가 payload와 숨은 `_res_addr`을 지나 호출까지 따라간다. 지역 변수에 담은 것은 panic, 반환은 컴파일 오류다(`project_alias_exclusivity.md` '`scope` 호출 결과의 나머지 길' 절) | 건전성 구멍 · use-after-free | `!`의 payload는 `.case`와 숨은 `_res_addr`을 거치므로 `collectPlaces`가 호출을 보지 못한다 | 고침 | 실행 확인(`repro/n161_result_borrow_local.cy`, 24e3de3b 뒤 Debug: 해제된 메모리 읽기로 중단) |
| N-162(2026-12-23, N-43 리뷰) | (0.5.14 뒤 등록, 전부터 있음. 2026-12-23 고침) `for its(&d) \|x\|`(`fn its(scope d &^H)`가 `d.*.items()`를 돌려줌)의 본문이 다른 참조로 객체를 바꾸면 해제된 메모리를 읽는다. 구체 타입과 `&^Dyn[T]`가 같다. 값으로 받는 `scope d ^H` · `scope d ^Dyn[T]`의 루프와 뒤 피연산자(`go(d)[set(h)]`)도 같다. 고친 뒤에는 루프가 값 · `&^T` · `^Dyn[T]`로 받은 `scope` 인자와 내장 `span()`의 대상을 표시한다(`markLoopCalls`). 뒤 인덱스는 컴파일 오류다(`checkUnmarkedLater`). `project_alias_exclusivity.md` '`scope` 호출 결과의 나머지 길' 절에 적었다 | 건전성 구멍 · use-after-free | 조사하지 않았다. 루프가 `scope &^H` 인자 너머의 대상(`ScopeReceiver.target`)을 표시하지 않는 것으로 추정한다 | 고침 | 실행 확인(`repro/n162_loop_scope_ref_param.cy`, 24e3de3b 뒤 Debug: 해제된 메모리 읽기로 중단) |
| N-163(2026-12-23, N-43 리뷰) | (0.5.14 뒤 등록, 전부터 있음. 2026-12-23 고침) `for d.items()[swap(&&d)..] \|x\|`에서 뒤 인덱스가 지역 변수 `d ^H`에 새 값을 넣어, 순회할 객체를 해제한다. 고친 뒤에는 `scope` 호출의 결과가 수신자면 그 원본 지역 변수도 호출 동안 빌린 것으로 센다(`scopeCallSource`). 위의 꼴은 컴파일 오류다(`project_alias_exclusivity.md` '`scope` 호출 결과의 나머지 길' 절) | 건전성 구멍 · use-after-free | 조사하지 않았다. 수신자인 지역 변수 참조를 문장 동안 붙잡지 않는 것으로 추정한다 | 고침 | 실행 확인(`repro/n163_loop_index_replaces_owner.cy`, 24e3de3b 뒤 Debug: 해제된 메모리 읽기로 중단) |
| N-164(2026-12-23, N-158 리뷰) | (0.5.14 뒤 등록, 전부터 있음. 2026-12-23 고침) `(if (c) d.items() else d.items()[1..])[set(h)]`처럼 분기가 고른 borrow를 쓰는 동안, 뒤 피연산자가 다른 참조로 객체를 바꿀 수 있다. 구체 타입과 trait 객체가 같다. 고친 뒤에는 표시가 끝난 분기의 borrow 뒤에 스크립트 코드를 부르는 인덱스나 인자가 오면 컴파일 오류다(`checkUnmarkedLater`, `project_alias_exclusivity.md` '`scope` 호출 결과의 나머지 길' 절) | 건전성 구멍 · use-after-free | 분기 안 호출의 표시가 분기 블록과 함께 끝나는 것으로 추정한다 | 고침 | 실행 확인(`repro/n164_branch_borrow_later_operand.cy`, Debug: 해제된 메모리 읽기로 중단) |
| N-165(2026-12-23, N-158 리뷰) | (0.5.14 뒤 등록, 전부터 있음. 2026-12-23 고침) `scope` 메서드가 borrow 캡처를 거쳐 참조 뒤의 borrow를 반환할 수 있다: `for self.ds \|&q\|: return q.*.items()`. `&self.h.items()[0]`(`h ^H`)도 반환된다. 고친 뒤에는 반환 검사 `deepRef` · `deepPlace`가 borrow 캡처와 `scope` 호출 결과의 일부를 따라가 컴파일 오류를 낸다(`project_alias_exclusivity.md` '`scope` 호출 결과의 나머지 길' 절) | 건전성 구멍 · use-after-free | 반환 검사(`isParamRef`)가 holder 없는 borrow 지역 변수를 매개변수로 보는 것으로 추정한다 | 고침 | 실행 확인(`repro/n165_return_through_borrow_capture.cy`, Debug: 해제된 메모리 읽기로 중단). `&self.h.items()[0]`는 리뷰가 실행 확인 |
| N-166(2026-12-23, N-151 조사) | (0.5.14 뒤 등록, 전부터 있음. 2026-12-23 고침) 좁은 정수 옆의 리터럴 식이 그 타입으로 계산되어 조용히 감긴다. `b`가 `byte` 5일 때 `b + 100 * 3`은 런타임에 49(`byte`)다. `100 * 3 + b`와 `const`의 두 순서는 305(`int`)다. `i8`이면 앞의 것은 'Integer overflow.' panic이다. 맨 리터럴 `300 + b`는 컴파일 오류다. `const A byte = 200 + 50`은 'Expected type `byte`. Found `int`.'이고, 런타임 `var`는 된다. 고친 뒤에는 정수 리터럴 식을 정확히 계산해 상대나 대상의 타입에 맞추고, 들어가지 않으면 컴파일 오류다(`sema_lit.intLitText`). 양쪽 순서와 `const`가 같다(`project_number_operands.md` '정수 리터럴 식' 절) | 조용한 오답 · rejects-valid | `semaArithOp`가 오른쪽 리터럴 식에 왼쪽의 정수 타입을 힌트로 준다. 상수 식의 값이 그 타입에 들어가는지는 보지 않는다 | 고침 | 실행 확인(`repro/n166_literal_expr_narrow_int.cy`) |
| N-167(2026-12-23, N-160 리뷰) | (0.5.14 뒤 등록, 전부터 있음. 2026-12-23 고침) `scope` 호출이 돌려준 구조체나 option에서 borrow를 꺼내 지역 변수에 담거나 호출에 넘기면(`k := rw(d).p`, `use1(rw(d).p, h)`, `use1(ro(d).?, h)`, `&rws(d).p[0]`), 다른 참조로 객체를 바꿔도 막지 않아 해제된 메모리를 읽는다. 먼저 `w := rw(d)`로 담으면 막는다. `&E` 인자, 메서드, trait 객체도 같다. 고친 뒤에는 `scopeReceiver`가 필드와 unwrap을 지나 호출까지 따라가므로 panic한다(`project_alias_exclusivity.md` '`scope` 호출 결과의 나머지 길' 절) | 건전성 구멍 · use-after-free | `sema_alias.scopeReceiver`가 맨 앞이 호출일 때만 따라가고, `.field`나 unwrap이면 null이다(읽기) | 고침 | 실행 확인(`repro/n167_scope_result_field.cy`) |
| N-168(2026-12-23, N-160 리뷰) | (0.5.14 뒤 등록, 전부터 있음. 2026-12-23 고침) 호출의 앞 인자가 빌린 것을 뒤 인자가 해제한다: `two(&go(d)[0], wipes(h))`(`go(scope d ^E)`). 표시는 인자를 모두 평가한 뒤에 시작한다. N-162의 `go(d)[set(h)]`와 가깝다. 고친 뒤에는 뒤 인자가 스크립트 코드를 부르면 컴파일 오류다(`checkUnmarkedLater`, `project_alias_exclusivity.md` '`scope` 호출 결과의 나머지 길' 절) | 건전성 구멍 · use-after-free | 조사하지 않았다 | 고침 | 실행 확인(`repro/n168_scope_elem_later_arg.cy`) |
| N-169(2026-12-23, N-161 ~ N-168 리뷰) | (0.5.14 뒤 등록, 전부터 있음. 2026-12-23 고침) `scope` 함수를 함수 값으로 부르면(`g := go`, `g(d)[set(h)]`, `for g(d) \|x\|`, `k := g(d).p`), 결과가 빌린 객체를 다른 참조로 바꿔도 막지 않아 해제된 메모리를 읽는다. 지역 변수의 move와 변경, 지역 변수를 가리키는 borrow의 반환도 막지 않는다. 고친 뒤에는 함수 값 호출의 결과가 borrow이면 컴파일 오류다(`sema_call.checkFuncValueRet`, `project_alias_exclusivity.md` '함수 값 호출의 결과' 절) | 건전성 구멍 · use-after-free | `sema_alias`의 `tempCallUnder` · `scopeArgOf` · `scopeReceiver`와 `sema_borrow`의 `scope` 검사가 `.call` · `.call_trait`만 보고 `.call_ptr` · `.call_union`은 보지 않는다 | 고침 | 실행 확인(`repro/n169_scope_func_value.cy`, Debug: 해제된 메모리 읽기로 중단) |
| N-170(2026-12-23, N-148 리뷰) | (0.5.14 뒤 등록, 전부터 있음. 2026-12-23 고침: borrow를 반환하는 `return`이 지역 변수를 해제하는 동안 자리를 표시한다) 참조를 값으로 받는 `scope` 함수가 borrow를 반환할 때(`fn pick(scope h ^H) -> scope &int: return &h.xs[qn(^Q{n: 1})]`), 그 문장의 임시나 함수의 지역 변수는 borrow를 계산한 뒤에 해제된다. 그 `@deinit`이 `h.xs`를 바꾸면 부른 쪽이 해제된 메모리를 읽는다. `(scope &H)` 수신자는 부르는 쪽 표시가 막는다 | 건전성 구멍 | 값으로 받은 참조의 대상은 부르는 쪽이 호출 동안 표시하지 않는다. 함수 안에도 반환값의 표시가 없다 | 고침(2026-12-23, 시험 `memory/alias_return_*`, `concurrency/scope_return_borrow_cancel.cy`) | 실행 확인(`repro/n170_return_borrow_temp_deinit.cy`: `1` 대신 `-6148914691236517206`) |
| N-171(2026-12-23, N-170 리뷰) | (0.5.14 뒤 등록, 전부터 있음. 2026-12-23 고침) `switch b.c: case .s \|&x\|:`가 참조로 잡은 payload를 case 본문이나 `return` 때의 `@deinit`이 다른 참조로 바꿔도(`c.c = Ch.n(5)`) 막지 않아 해제된 메모리를 읽는다. payload가 `str`이면 중단된다. 고친 뒤에는 borrow 캡처가 있는 case가 payload의 자리를 표시하고, 캡처를 마지막으로 쓴 문장 뒤에 푼다 | 건전성 구멍 | 참조 뒤 자리를 잡는 `\|&x\|` 캡처를 순회에서는 표시하지만(`noteLoopCapture`) `switch`에서는 표시하지 않는다 | 고침(2026-12-23, 시험 `memory/alias_switch_capture_*`) | 실행 확인(`repro/n171_switch_ref_capture.cy`: `7` 대신 `-6148914691236517206`) |
| N-172(2026-12-23, N-170 리뷰) | (0.5.14 뒤 등록, 전부터 있음. 2026-12-23 고침) 관리형 slice 원소의 borrow를 `scope` 호출의 결과로 받거나(`r := pick(rs)`) 뒤 호출이 있는 리터럴에 담으면(`P{p: &rs[0][1], k: chg()}`, `return`에서도 같다), slice의 복사본으로 원소를 바꿔도(`gr[0] = {}`) 막지 않는다. 고친 뒤에는 `scope` 호출의 인자가 빌려 준 slice를 표시한다. borrow 뒤의 호출과 값 매개변수 원소의 반환은 컴파일 오류다 | 건전성 구멍 | `holdSliceBuffers`는 문장이 끝난 뒤에 표시하고, `checkNoLaterCall`은 참조 뒤 자리만 본다. 값으로 넘긴 slice에서 `scope` 함수가 무엇을 빌렸는지 부르는 쪽은 모른다 | 고침(2026-12-23, 시험 `memory/slice_share_scope_*` · `slice_share_later_call_*` · `scope_return_value_*`). 원소를 `&` 인자로 직접 넘기는 동안은 표시하지 않는다(문서화된 한계) | 실행 확인(`repro/n172_slice_elem_later_call.cy`) |
| N-173(2026-12-23, N-170 리뷰) | (0.5.14 뒤 등록, 전부터 있음. 2026-12-23 고침: 옮긴 필드 기록을 지역 변수마다 따로 두고, 지역 변수를 선언할 때 지운다) 블록 안에서 구조체 지역 변수의 필드를 옮긴 뒤(`z := move w.a`), 블록 밖에서 같은 스택 자리를 쓰는 구조체 지역 변수가 다른 필드를 옮기면(`z := move w.b`) 이중 해제가 일어나 VM이 'integer overflow'로 중단된다 | 크래시 | 옮긴 필드 기록(`proc.var_active_struct_fields`)이 스택 번호로 남아 다음 지역 변수가 이어받았다. 기록의 버퍼가 커지면 앞 지역 변수의 기록도 옛 메모리를 가리켰다 | 고침(2026-12-23, 시험 `memory/partial_move_slot_reuse.cy`) | 실행 확인(`repro/n173_moved_field_slot_reuse.cy`) |
| N-174(2026-12-23, N-172 리뷰) | (0.5.14 뒤 등록, 전부터 있음. 2026-12-28 고침, `project_alias_exclusivity.md` 끝 절) 관리형 slice(`rows ?[][]int`)가 구조체 필드의 옵션 · choice · 벡터 · 맵 안에 있거나 구조체 6겹 아래에 있을 때의 일이다. `scope` 메서드가 그 원소를 빌려 주면(`r := t.fst()`) 복사본으로 원소를 바꿔도(`gr[0] = {}`) 막지 않는다 | 건전성 구멍 | `collectHeldSlices`가 구조체 필드만 따라간다. 옵션과 choice는 표시할 때 payload가 있는지 실행 시간에 봐야 한다 | 고침(옵션 · choice · result와 깊은 구조체. 벡터 · 맵은 N-240) | 실행 확인(`repro/n174_scope_slice_in_option.cy`: `2` 대신 `-6148914691236517206`) |
| N-175(2026-12-23, N-171 리뷰) | (0.5.14 뒤 등록, 전부터 있음. 2026-12-28 고침, `project_alias_exclusivity.md` 끝 절) borrow를 담은 리터럴을 지역 변수에 담지 않고 바로 `switch`하거나(`switch V.r(&h.xs[0]):`) 돌면(`for HP{s: h.xs.span()}.s \|x\|:`), 본문이 다른 참조로 자리를 바꿔도 막지 않는다 | 건전성 구멍 | `collectCaptureMarks`와 `markLoopCalls`가 자리와 `scope` 호출만 따라가고 리터럴의 인자는 보지 않는다. 지역 변수에 담은 리터럴(`v := V.r(..)`)은 표시된다 | 고침(`markLiteralBorrows`) | 실행 확인(`repro/n175_switch_literal_borrow.cy`) |
| N-176(2026-12-23, Windows PC 점검) | (닫힘 2026-12-23, `CmdRelay` · `CmdSink`, 시험 `modules/os_cmd_pipe.cy`. `detach`와 함께면 `error.Unsupported`, 사용자 결정) Windows에서 `os.cmd(..).stdout_append(p)`가 파일 끝이 아니라 처음부터 덮어쓴다. 'old1', 'old2'가 든 파일에 'new'를 더하면 'new', '', 'old2'가 된다. `stdout_file(p).stderr_to_stdout()`은 두 스트림이 서로 덮어쓰고, `stderr_to_stdout().read()`는 `error.Unknown`이다 | 데이터 손실 | Zig 0.17.1 `processSpawnWindows`가 `.file` 핸들을 물려주지 않고 다시 연다. 그래서 위치가 0이 되고 파이프는 열지 못한다. `pipe`는 `CmdRelay`로 고쳤다(`src/std/os.zig`). 나머지도 같은 길로 고쳤다 | 닫힘 | 실행 확인(x86_64 Windows PC, ReleaseSafe) |
| N-177(2026-12-23, Windows PC 점검) | (닫힘 2026-12-23, `cmdCancelReads`, 시험 `modules/os_cmd_pipe.cy`) Windows에서 `os.cmd({'sh', '-c', 'exec sleep 12'}).timeout(time.millis(300)).read()`가 `error.TimedOut`을 12초 뒤에 줬다. 남은 것이 하나 있다. 손자 프로세스가 읽지 않는 stdin을 쥐고 있고 파이프가 차 있으면, 쓰는 스레드(`cmdFeedInput`, Windows `CmdRelay`)는 여전히 기다린다(`finish` · `destroy`) | 시간 제한 지연 | Zig 0.17.1 `batchCancel`이 Windows에서 읽기를 취소하기 전에 APC를 무한정 기다린다 | 닫힘 | 실행 확인(x86_64 Windows PC) |
| N-178(2026-12-23, CI 멈춤 추적) | (닫힘 2026-12-23, `Pool.runTaskOf` · `beginWait`, 시험 `concurrency/await_queued_server.cy`) spawn 작업의 `await` · `Future.wait_any` · `Fiber.wait_ready` · `scope`가 기다리는 동안, 큐에 있는 다른 작업을 그 스레드에서 실행했다. 그 작업이 기다리는 스레드가 뒤에 할 일(접속, 쓰기)을 기다리면 영원히 멈춘다. CI에서 `modules/http_proxy.cy`가 Linux release에서 1시간 넘게 멈춘 까닭이 이것이다. 이 시험은 서버 둘을 띄우고 첫째를 `await`한다 | 교착 | `vm.zig` `zAwait`에서 `worker.zig` `run_queued_task`로 가는 경로다. fiber의 대기는 같은 까닭으로 큐의 작업을 돌리지 않는다(`project_io_blocking_model.md`). 고친 뒤에는 기다리는 그 작업이 아직 큐에 있을 때만 직접 돌리고, 아니면 블로킹 호출처럼 워커 자리를 내준다. 워커 한도(256)를 다 쓰면 전처럼 돕는다(`project_spawn_nested_await.md`) | 닫힘 | 실행 확인(`repro/n178_await_runs_other_task.cy`: macOS Debug 4/4, Linux arm64 ReleaseSafe 3/4 멈춤. gdb 스택으로 확인) |
| N-179(2026-12-24, 결정 문서 검토) | (0.5.15 뒤 등록, 전부터 있음. 2026-12-25 고침, `project_alias_exclusivity.md` 끝 절) 계산한 인덱스로 `^T` 원소를 빌려 준 `scope` 호출(`swap(&es[i - 1])`)이나 그 결과를 도는 `for`에서, 함수가 `es = {}`를 해도 막지 않는다. 상수나 지역 변수 인덱스를 쓴 것과 borrow를 돌려주지 않는 함수는 panic한다 | 건전성 구멍 | `holdScopeRef`가 원소의 주소를 숨은 지역 변수에 담아, 경로에서 컨테이너가 사라진다. 이제 인덱스를 담아 경로에 컨테이너가 남는다. 시험 `memory/alias_scope_computed_index_panic` | 고침(2026-12-25) | 실행 확인(`repro/n179_scope_computed_index.cy`: macOS Debug segfault, 134) |
| N-180(2026-12-24, 결정 문서 검토) | (0.5.15 뒤 등록, 전부터 있음. 2026-12-25 고침, `project_alias_exclusivity.md` 끝 절) `r := via(&j.n)`(`scope n &^N`) 뒤에 다른 이름으로 대상을 바꿔도(`j2.n.xs = {}`) 막지 않는다. 바로 빌린 `r := &j.n.xs[0]`과 호출 인자 `chg(via(&j.n), j2)`는 panic한다 | 건전성 구멍 | `collectPlaces`가 자리와 대상을 같은 노드로 적고, `holdPending`이 노드만 비교해 대상을 버린다. 이제 자리까지 견준다(`samePath`). 시험 `memory/alias_scope_ref_target_local_panic` | 고침(2026-12-25) | 실행 확인(`repro/n180_scope_ref_target_local.cy`: macOS Debug 'Retaining untracked heap object', 134) |
| N-181(2026-12-24, 결정 문서 검토) | (0.5.15 뒤 등록, 전부터 있음. 2026-12-28 고침, `project_alias_exclusivity.md` 끝 절) `hash`를 정의하고 메모리를 소유하는 키로, 전역 변수나 참조 뒤의 맵에 `G[k] += 1` · `G[k].n += 1`을 하면 키의 복사가 실행마다 하나씩 샌다. 단순 대입, `append`, 지역 변수인 맵, `str` 키는 괜찮다. 12d265af부터 `str` 필드 하나짜리 키는 매개변수에 빌려 주어 새지 않았고, `[]int` 필드가 있는 키는 지역 변수인 맵에서도 샜다 | 누수 | `op=`의 왼쪽을 시험 삼아 분석하는 두 곳(`sema_call.semaOpAssignMethodOn`이 `op=` 메서드를 찾을 때, `sema_assign.holdOperand`가 자리인지 볼 때)이 결과를 버리는데, 사용자 `hash`가 도는 동안의 표시(`markMapEntry` → `seqFlush`)가 키 사본을 숨은 지역 변수 `_seq`에 담는 문장을 그 사이에 내보냈다. 그 사본을 가져갈 호출은 버려졌다. 이제 버릴 때 오버로드 후보처럼 문장 · 지역 변수 · 이동을 되돌린다(`sema_func.Probe`). 시험 `memory/map_key_op_assign_hash` | 고침(2026-12-28) | 실행 확인(`repro/n181_map_key_op_assign_leak.cy`: 고치기 전에는 제자리 연산마다 키 사본의 `StrBuffer` · `RawBuffer`가 하나씩 샜다) |
| N-182(2026-12-24, 소스 주석 검토) | (0.5.15 뒤 등록, 전부터 있음. 2026-12-24 고침) `fn g(%T type, x T)`와 `fn g(a str, b ?int)`가 있을 때 `g('ab', 3)`이 'Expected type `type`, found `EvalStr`.'로 끝나고 둘째 오버로드를 시도하지 않는다. `%N int`도 같다. 컴파일 타임 호출(`const A = g('ab', 3)`)은 됐다 | 맞는 프로그램 거부 | `sema_func.matchTemplateArg`의 `template_param` 분기가 `overloaded`를 보지 않고 `cte.evalCheck`로 바로 보고했다. 이제 컴파일 타임 쪽(`matchTemplateArgCt`)처럼 `evalCtArg`를 쓰고 `.incompat`을 돌려준다 | 고침(2026-12-24, 시험 `functions/call_overload_ct_param*.cy`) | 실행 확인 |
| N-183(2026-12-24, 소스 주석 검토) | (0.5.15 뒤 등록, 전부터 있음. 2026-12-24 고침) `src/tokenizer.cy`가 `%{...}`가 든 문자열의 첫머리에 `stringt` 토큰을 넣지 않고, 끝에서도 `stringt_part`와 `stringt` 대신 보통 문자열 토큰을 넣는다. 시험의 기대값(`'i=??i?E10'`)이 틀린 결과에 맞춰져 있었다 | 조용한 오답(예제 코드) | `if state.has_template_expr:`의 조건이 `src/tokenizer.zig`와 반대였다 | 고침(2026-12-24, `tokenizer.cy` 안의 토큰 이름 검사) | 실행 확인 |
| N-184(2026-12-24, 소스 주석 검토) | (0.5.15 뒤 등록, 전부터 있음. 2026-12-24 고침) `src/tools/vm-test.sh`의 사용법이 머리 주석 뒤의 빈 줄과 `root=...` 줄까지 찍는다 | 도구 출력 | `usage()`가 2 ~ 20줄을 찍는데 머리 주석은 18줄에서 끝난다 | 고침(2026-12-24) | 실행 확인 |
| N-185(2026-12-24, 소스 주석 검토) | (0.5.15 뒤 등록, 전부터 있음. 2026-12-24 고침) `scope` 블록 이름을 다른 방식으로 썼을 때의 오류 문구가 `start` · `spawn` · `active`만 든다. 똑같이 허용되는 `timeout` · `cancel_after`는 빠져 있다. 매뉴얼의 같은 목록에는 `spawn`이 없었다 | 진단 | `sema_stmt.sema_scope_stmt`의 문구가 `sema_call.zig`가 세는 이름(`noteScopeNameUse` · `noteScopeTimeout`)을 따라가지 않았다 | 고침(2026-12-24, 시험 `concurrency/scope_error_set_borrow_error.cy`) | 실행 확인 |
| N-186(2026-12-24, N-182 수정 중) | (0.5.15 뒤 등록, 전부터 있음. 2026-12-31 고침) 템플릿 매개변수 자리의 인자가 실행 시간 값이면(`s := 'ab'` 뒤 `g(s, 3)`, `g`는 N-182의 것) 다음 오버로드로 가지 않고 'Cannot find the symbol `s`.'로 끝난다. 람다와 `{...}` 리터럴도 'This compile-time expression is not supported: `lambda_expr`.'(`init_lit`)로 끝난다. `%T type`이 없는 오버로드를 먼저 정확히 맞는 형태로 부르면 된다(`b int`) | 맞는 프로그램 거부 | `evalCtArg`가 인자를 컴파일 타임 식으로 평가하다가 난 오류를 바로 보고한다. 인자가 실행 시간 값인지 먼저 알아내는 길이 없다. 이제 cte가 '평가할 수 없음'을 보고하는 자리(실행 시간 지역 변수의 이름, 지원하지 않는 식인 람다, 컴파일 시간에 만들 수 없는 초기화 · 타입, 컴파일 시간 몸체가 없는 함수, 전역 변수)가 `Compiler.ct_unevaluable`에 보고를 적는다. 오버로드된 호출의 `evalCtArg`는 그 보고가 마지막이고 자리가 인자 안일 때만 보고를 지우고 그 후보를 맞지 않음으로 본다. 처음엔 모든 컴파일 오류를 지웠는데, 리뷰가 두 회귀를 찾았다: 컴파일 시간 호출 본문의 템플릿 전개 실패가 원인 없이 'because of an earlier error'만 남았고, `10 / K` · 범위 밖 인덱스 · overflow 같은 평가 실패가 런타임 후보로 넘어가 런타임 panic이 됐다. 둘 다 시험에 넣었다 | 고침(2026-12-31, 시험 `functions/call_overload_ct_param.cy` · `call_overload_ct_param_rt_error.cy` · `call_overload_ct_param_eval_error.cy` · `call_overload_ct_param_instance_error.cy`). 남은 꼴: 인자가 부르는 함수의 본문 안에서 평가할 수 없는 것을 만나면(`fn up(s str) -> str: return s.upper()` 뒤 `g(up('ab'), 3)`, 전역을 읽는 함수, `while`을 쓰는 함수의 'Inline eval: Unsupported whileCondStmt.') 보고 자리가 인자 밖이라 다음 판으로 가지 않는다. 선언의 평가와 불린 함수의 본문을 구분해야 한다 | 실행 확인(`repro/n186_overload_ct_param_local.cy`) |
| N-187(2026-12-24, N-183 확인 중) | (0.5.15 뒤 등록, 전부터 있음) 보간의 `}` 앞 공백에 관한 N-156의 고침이 `src/tokenizer.cy`에는 없다. `'%{a } %{xs[0]}'`의 `[`가 `left_bracket`이 아니라 `space_left_bracket` 토큰이 된다. 컴파일러(`src/tokenizer.zig`)는 괜찮다 | 조용한 오답(예제 코드) | `tokenizeOne`의 `{` · `}` 분기가 보간 중에 `after_whitespace`를 지우지 않는다 | 고침(2026-12-30. `{` · `}` 분기가 `tokenizer.zig`처럼 `after_whitespace`를 지운다. 시험은 `src/tokenizer.cy` 안의 자체 검사) | 실행 확인(`tokenNames`로 토큰 이름을 찍음) |
| N-188(2026-12-24, N-182 리뷰) | (0.5.15 뒤 등록, 전부터 있음. 2026-12-31 고침) 템플릿 함수 안에서 타입 매개변수를 오버로드된 템플릿에 넘기면, 첫 판이 맞는데도 'A compile-time value of the type `type` cannot be expanded here.'다. `fn wrap(%T type)`의 `g(T, 1)`이 그렇고, `g`에는 `%T type` 판과 `a str, b ?int` 판이 있다. `%T type` 판 하나만 있으면 된다. `%N int`의 `n(N, 1)`도 된다 | 맞는 프로그램 거부 | 정확한 판을 먼저 찾는 첫 패스에서 `a str` 판이 `T`를 실행 시간 인자로 분석하고, `semaIdent2`의 `.ct_value` 분기가 `ct_inline.value`로 펼치다가 보고했다. 타입 심벌(`int`)은 `.static` 분기가 `return_infer_error`면 맞지 않음(`error.CtSymbol`)으로 돌려줬다. 이제 `type` 타입의 컴파일 시간 값과 ct 변수도 그렇게 한다 | 고침(2026-12-31, 시험 `functions/call_overload_ct_param.cy`) | 실행 확인(`repro/n188_overload_type_param_arg.cy`) |
| N-189(2026-12-24, N-182 리뷰) | (0.5.15 뒤 등록, 전부터 있음. 2026-12-28 고침) 함수의 템플릿 매개변수가 `%S str`, `%F float`, `%N ?int`이면 부를 때 컴파일러가 'Unsupported value hash: .struct_t 23'으로 중단된다(`h('ab', 1)`) | 호스트 abort | `src/template.zig`의 변형 표 해시(`VariantKeyContext`)가 이 타입의 값을 모른다. 타입 템플릿의 `const` 매개변수는 `check_const_param_type`으로 막았지만 함수의 `%X T`는 그 검사를 거치지 않았다 | 고침(선언을 해소할 때 `sema_resolve`가, 다른 매개변수에 따르는 타입은 부를 때 `sema_func.matchTemplateArg` · `matchTemplateArgCt`가 `template.check_ct_param_type`으로 검사해 컴파일 오류) | 실행 확인(`repro/n189_template_param_hash.cy`) |
| N-190(2026-12-24, 소스 주석 검토) | (0.5.15 뒤 등록, 전부터 있음. 2026-12-25 고침, `project_alias_exclusivity.md` 끝 절) `scope` 매개변수가 첫째가 아니면, 호출이 돌려준 공유 borrow로 쓰는 것을 막지 않는다. `fn pick2(n int, scope h &H) -> scope &H`일 때 `pick2(1, h).xs = {...}`와 `pick2(1, h).xs.append(...)`가 컴파일된다. 그러면 앞에서 만든 `s := &h.xs[0]`이 해제된 메모리를 읽는다. 순서가 반대인 `pick1(h, 1).xs = {...}`는 'Cannot replace a managed value through a shared borrow. ...'로 막힌다 | 건전성 구멍 | `sema_borrow.placeThroughShared`가 호출의 `args[0]`만 따라간다. 같은 파일의 `borrowsIntoUnmarkedBranch` · `storesManagedGlobal`도 `args[0]`만 본다(이 둘은 시험하지 않음). 이제 `scope` 인자를 따라간다(`borrowSource`). 시험 `memory/scope_arg_not_first_shared_*_error` | 고침(2026-12-25) | 실행 확인(`repro/n190_shared_borrow_call_arg.cy`: macOS Debug 'Retaining untracked heap object', 134) |
| N-191(2026-12-24, 소스 주석 검토) | (0.5.15 뒤 등록, 전부터 있음. 2026-12-28 고침) 자체 resolver가 없는 C 호스트에서 `use x '<5000자>'`를 만나면 스택이 넘쳐 프로세스가 죽는다. 4,000자까지는 보통의 컴파일 오류이고, 4,097자부터 버퍼 밖에 쓴다. `cyber` 명령은 길이를 보는 자체 resolver를 쓰므로 해당하지 않는다 | 메모리 손상(호스트 abort) | `compiler.zig` `default_resolver`가 `params.bufLen`을 보지 않고 `params.uri`를 4,096바이트 스택 버퍼에 `@memcpy`한다. 부르는 쪽도 호스트의 resolver가 준 길이로 `buf[0..res_uri_len]`을 자르면서 버퍼 크기와 비교하지 않는다(코드 판독). 고치면 `cyber.h`의 `cl_default_resolver` 주석에서 'does not check `params.bufLen`'을 지운다 | 고침(`default_resolver`가 길이를 보고, 부르는 쪽도 돌려받은 길이를 버퍼와 비교) | 실행 확인(`repro/n191_default_resolver_overflow_host.c`: macOS Debug, 4,097자와 5,000자는 'index out of bounds: index 5000, len 4096' 꼴의 panic 134, 20,000자는 139) |
| N-192(2026-12-24, 소스 주석 검토) | (0.5.15 뒤 등록, 전부터 있음. 2026-12-28 고침) `math.mul32`와 `math.clz32`가 `i32` 범위 밖의 값에서 Zig panic 'integer part of floating point value out of bounds'로 프로세스를 끝낸다(`math.mul32(4294967295.0, 5.0)`, `math.clz32(4294967295.0)`) | 호스트 abort | `src/std/math.zig`의 `@as(i32, @intFromFloat(...))`가 원인이다. 두 함수는 JavaScript의 `Math.imul` · `Math.clz32`를 따른다. 그러니 ToInt32처럼 2^32로 나눈 나머지를 쓰고, NaN과 무한대는 0으로 한다. 다른 호스트 함수의 같은 변환도 확인한다 | 고침(`math.zig` `toInt32`) | 실행 확인(`repro/n192_math_i32_cast.cy`, 134) |
| N-193(2026-12-24, 소스 주석 검토) | (0.5.15 뒤 등록, 전부터 있음) `Array.ensure_unused_cap(unused)`가 `unused`개의 자리를 만들지 않는다. `Array[int]{1}`에 `ensure_unused_cap(100)`을 불러도 `cap()`은 20이다. 그 뒤의 `append`는 스스로 늘리므로 결과는 맞다. 미리 늘리는 효과만 없다 | 성능(API · 문서 불일치) | `core.cy`가 `self.ensure_cap(cap + 1)`을 부른다. `self.length + unused`를 넘겨야 한다. 음수 인자와 넘침도 확인한다 | 고침(2026-12-30. `ensure_cap(len + unused)`를 부른다. `unused`가 2^60보다 크면 그대로 넘겨 할당이 'Invalid allocation length ...'를 낸다. 시험 `core/Array_ensure_unused_cap.cy`) | 실행 확인 |
| N-194(2026-12-24, 소스 주석 검토) | (0.5.15 뒤 등록, 전부터 있음) `time.parse_duration('1000000000000000000ns')`(10^9초)가 범위 안인데 `error.Range`다. `999999999999999999ns`는 읽는다 | 조용한 오답(맞는 입력 거부) | `time.cy` `Scan.duration`이 정수부를 18자리까지만 받는다. 19자리가 범위에 드는 단위는 `ns`뿐이다 | 고침(2026-12-30. 정수부를 `hi * 10^9 + lo`로 읽어 `ns`도 `MaxDurSec`초(21자리)까지 받는다. 시험 `modules/time.cy`) | 실행 확인 |
| N-195(2026-12-24, 소스 주석 검토) | (0.5.15 뒤 등록, 전부터 있음. 2026-12-27 고침) Linux에서 `os.num_cpus()`가 affinity를 읽는 데 성공하면 늘 'TODO: pop_count' panic이다. 읽지 못하면 오류 번호가 CPU 수로 나온다(macOS 분기도 같음, N-235) | 미구현 | `os.cy`의 Linux 분기가 affinity 비트를 세지 않았다. 이제 비트를 세고, 읽지 못하면 1이다. `vm.zig`의 `getCpuCount`도 오류를 돌려주면 1로 보아, affinity 읽기를 `EPERM`으로 거부하는 샌드박스에서 VM이 시작하지 못하던 것도 고쳤다. `EINVAL`(CPU가 1024개를 넘는 기계 등)은 Zig std가 `unreachable`로 처리해 여전히 중단된다(코드 판독) | 고침(2026-12-27, 시험 `modules/os.cy`가 `/proc/self/status`의 `Cpus_allowed_list`와 비교) | 실행 확인(Linux arm64 컨테이너, cpuset · taskset · seccomp) |
| N-196(2026-12-24, 소스 주석 검토) | (0.5.15 뒤 등록, 전부터 있음. 2026-12-27 고침) Windows의 `os.get_env`가 ASCII가 아닌 이름과 값을 틀리게 다룬다. 이름이 ASCII가 아니면 `none`이고, 값 `값é`는 깨진 2바이트가 된다. 빈 값도 `''`가 아니라 `none`이다(macOS는 `''`) | 조용한 오답 | `os.windows.cy` `getEnvWindows`가 이름의 UTF-8 바이트를 하나씩 UTF-16 단위로 넓힌다. 값은 단위마다 아래 바이트만 남긴다. 빈 값은 둘째 호출의 0을 없음으로 보아서 생겼다. 이제 `utf8ToUtf16Le` · `utf16LeToUtf8`을 쓰고, 크기를 묻는 첫 호출이 끝의 NUL을 세므로 크기 1은 빈 값, 0은 없음으로 가른다 | 고침(2026-12-27, 시험 `modules/os.cy`) | 실행 확인(2026-12-27, Windows x64, `33a57474`. `set_env`와 `get_env_all`은 맞다) |
| N-197(2026-12-24, `::` 표기 검토) | (0.5.15 뒤 등록, 전부터 있음. 2026-12-30 고침) 타입 아래에 선언한 별칭에 타입 매개변수가 있으면 쓸 수 없다. `type P::Two[K Any] = [2]K` 뒤 `P.Two[int]{1, 2}`는 'Cannot find the symbol `Two` in `P`.'다. core의 `StaticMap.Auto[...]`도 같다. 매개변수가 없는 `type M::Auto = M[int]`는 된다 | 맞는 프로그램 거부 | 확인하지 않음 | 고침(`sema_resolve.reserveTemplate`이 부모가 있는 별칭을 `ensureDeclNamePath`로 그 타입 아래에 예약한다. 전에는 모듈 맨 위에 두었다. core의 `StaticMap.Auto[...]`도 이름은 찾지만, `StaticMap` 자체가 'Expected a generic type, found `type`.'로 인스턴스를 못 만든다(전부터, 쓰이지 않는 타입). 시험 `types/type_alias_member_template.cy`) | 실행 확인(`repro/n197_template_alias_member.cy`) |
| N-198(2026-12-24, 전체 검증) | (0.5.15 뒤 등록, 열림, 전부터 있음) 시험 `concurrency/fiber_sleep.cy`가 부하가 큰 컴퓨터에서 가끔 실패한다(80행, 기대 '5 10 20', 실제 '5 20 10'). 검증 단계를 두 줄로 나눠 동시에 돌린 날 두 번 나왔고, 단독으로는 매번 통과했다 | 시험 체계 | 시험은 20 ms와 5 ms fiber를 먼저 띄우고 10 ms fiber를 띄운다. 그 사이가 10 ms 넘게 벌어지면 순서가 바뀐다(추정). 시간 간격을 넓힌다 | 열림 | 실행 확인(로그) |
| N-199(2026-12-24, 소스 주석 검토) | (0.5.15 뒤 등록, 전부터 있음. 2026-12-30 고침) C API `cl_vm_freez`가 끝의 0을 뺀 `strlen` 바이트만 해제한다. 0까지 넣어 할당한 블록이면 `cl_vm_memory_used`에 1바이트가 남고, 호스트의 `free`는 틀린 크기를 받는다. 저장소 안에는 부르는 곳이 없다 | API · 문서 불일치 | `lib.zig` `cl_vm_freez`가 `std.mem.sliceTo(str, 0)`을 해제한다. 어떤 문자열을 넘기는 함수인지부터 정한다 | 고침(`cl_vm_freez`를 없앴다. 0으로 끝나는 문자열을 돌려주는 API가 없다) | 코드 판독 |
| N-200(2026-12-24, 소스 주석 검토) | (0.5.15 뒤 등록, 전부터 있음. 2026-12-30 고침) 죽은 코드가 세 곳 있다. `ir.Field.member_cont`는 `sema_assign.zig`가 값을 넣기만 하고 읽는 곳이 없다. `TryCtx.track_moves`는 값을 넣는 두 곳이 모두 참을 넣으므로 거짓 분기가 돌지 않는다. `parser.zig` `parseOptTypeSpec2`의 `.at` 분기도 죽은 코드다 | 죽은 코드 | - | 고침(`ir.Field.member_cont`, `TryCtx.track_moves`와 거짓 분기, 부르는 곳이 없던 `parseOptTypeSpec2`를 없앴다) | 코드 판독 |
| N-201(2026-12-24, Flix 글 검토) | (0.5.15 뒤 등록, 전부터 있음. 2026-12-24 고침) URL import의 경로에 `..`이 있으면 내려받은 내용을 `~/.cyber` 밖에 쓴다(`use m 'http://host/../../../x.cy'`). 실행, `cyber check`, `cyber-lsp`에서 파일 열기에서 모두 일어난다 | 보안(임의 경로에 쓰기) | `cache.saveNewSpecFile`이 URL에서 scheme만 떼고 `~/.cyber`에 이어 붙였다. 이제 파일 이름은 SHA-256이고, URL에서는 글자와 숫자뿐인 확장자만 쓴다 | 고침(2026-12-24, 시험 `src/cache.zig` 'a URL cannot name a path outside of the cache') | 실행 확인(0.5.15 Linux x86_64에서 재현, 고친 뒤 밖에 파일이 없음) |
| N-202(2026-12-24, Flix 글 검토) | (0.5.15 뒤 등록, 전부터 있음. 2026-12-24 고침) `http://`로 받은 내용을 같은 주소의 `https://` import가 확인 없이 쓴다. `https`에서 `http`로 가는 redirect도 따라간다 | 보안(전송 보호 우회) | `cache.toCacheSpec`이 키에서 scheme을 뺐다. 이제 키는 URL 전체다. 이 컴퓨터가 아닌 곳의 `http://` import는 컴파일 오류이고, `https`나 이 컴퓨터를 벗어나는 redirect는 `src/http.zig`가 거부한다 | 고침(2026-12-24, 시험 `src/cache.zig` 'URLs that differ do not share an entry', `src/http.zig` 'a redirect does not leave https or this computer', `src/cli.zig` 'Import URL.') | 실행 확인. redirect는 단위 시험만 |
| N-203(2026-12-24, Flix 글 검토) | (0.5.15 뒤 등록, 전부터 있음. 2026-12-24 고침) 캐시의 파일이 바뀌거나 잘려도 그대로 컴파일한다. `Content-Length`보다 짧게 끊긴 응답도 성공으로 보고 캐시에 넣는다 | 조용한 오답 | 제자리에 잘라 썼고 내용의 해시가 없었다. std의 HTTP client는 일찍 끊긴 연결을 본문의 끝으로 본다. 이제 rename으로 두고, 읽을 때 SHA-256을, 받을 때 길이를 대조한다. 길이를 알리지 않고 연결을 닫는 응답은 여전히 가려내지 못한다 | 고침(2026-12-24, 시험 `src/cache.zig` 'a damaged entry is an error until it is downloaded again', `src/http.zig` 'the client refuses a response that is cut and a redirect loop') | 실행 확인 |
| N-204(2026-12-24, Flix 글 검토) | (0.5.15 뒤 등록, 전부터 있음. 2026-12-24 고침) `#c.bind_lib('https://...')`를 받지 못하면 'panic: error'로, `use a 'https:///x'`는 'attempt to use null value'로 프로세스가 중단된다 | 호스트 abort | `cli.dl_resolver`가 `catch @panic("error")`였고 `zResolve`가 host가 없는 URL에서 `uri.host.?`를 읽었다 | 고침(2026-12-24, 시험 `src/cli.zig` 'Import URL.'은 host가 없는 URL만) | 실행 확인 |
| N-205(2026-12-24, Flix 글 검토) | (0.5.15 뒤 등록, 전부터 있음. 2026-12-24 고침) `https://notgithub.com/a/b`의 import가 `raw.githubusercontent.com/a/b/master/mod.cy`를 받는다. GitHub 주소를 바꿀 때마다 새 주소를 stderr에 찍는다 | 조용한 오답 | `zResolve`가 host를 `endsWith("github.com")`으로 봤다. 이제 `github.com`과 `www.github.com`만 맞고, 출력은 `-v`에서만 한다 | 고침(2026-12-24, 시험 `src/cli.zig` 'Import URL.') | 실행 확인(0.5.15에서 재현) |
| N-206(2026-12-24, N-201 리뷰) | (0.5.15 뒤 등록, 전부터 있음. 2026-12-24 고침) 응답이 204나 304이고 서버가 연결을 닫지 않으면 URL import와 `os.cache_url`이 끝나지 않는다 | 멈춤 | std의 HTTP client가 본문이 없는 상태에서도 연결이 닫힐 때까지 읽는다. 이제 200이 아니면 본문을 읽지 않는다 | 고침(2026-12-24) | 실행 확인(0.5.15에서 재현, 고친 뒤 바로 오류) |
| N-207(2026-12-24, Flix 글 검토) | (0.5.16 뒤 등록, 전부터 있음. 2026-12-24 고침) `cyber-lsp`의 완성이 값 뒤의 `s.`에 `str::from_utf8`처럼 수신자가 없는 타입 함수를 낸다. 고르면 컴파일 오류다('Expected `1` arguments, found `2`') | 도구의 틀린 안내 | `refs.members`가 값과 타입을 가리지 않고 타입 모듈의 심볼을 모두 줬다. 이제 값이면 필드, 메서드, 첫 매개변수가 그 타입인 함수(`fn P::twice(p P)`)만 준다. C API `cl_vm_members_at`도 같다 | 고침(2026-12-24, 시험 `src/lib_test/compile.zig` 'cl_vm_members_at and cl_vm_names_at list what can be written at a place', `src/lsp/test.zig` 'Completion orders the names by what the place takes') | 실행 확인 |
| N-208(2026-12-24, Flix 글 검토) | (0.5.16 뒤 등록, 전부터 있음. 2026-12-24 고침) `cyber-lsp`의 완성이 주석과 문자열 안, `use ` 뒤에서도 core의 이름 170개를 낸다 | 도구의 틀린 안내 | 커서의 자리를 가리지 않았다. 이제 `complete.placeOf`가 토큰으로 자리를 정한다. 주석과 문자열 안은 빈 목록이고(`%{...}` 안은 식이다), `use ` 뒤는 표준 모듈의 이름이다 | 고침(2026-12-24, 시험 `src/lsp/complete.zig` 'The place of a completion is told from the tokens before it') | 실행 확인 |
| N-209(2026-12-24, N-207 작업의 리뷰) | (0.5.16 뒤 등록, 2027-01-02 닫힘, 전부터 있음) `[2]V`를 받는 함수에 다른 타입 `W`의 값을 담은 목록을 넘기면(`v3({W{x: 1}, W{x: 1}})`) 타입 오류 대신 'Internal error: the code generator does not cover `init` in `main`.'이 난다 | 내부 오류 | 확인하지 않음. 목록 리터럴의 원소 타입 검사를 지나친다(추정) | 닫힘(2027-01-02): 벡터 · 부분 벡터 리터럴의 원소를 `semaExprCstr`로 분석해 타입을 검사한다(`sema_init.semaInitVector`, 시험 `types/vector_elem_type_error`). 'Expected type `V`, found `W`.' | 실행 확인(0.5.16) |
| N-210(2026-12-24, N-207 작업의 리뷰) | (0.5.16 뒤 등록, 열림, 전부터 있음) 세션에서 타입을 다시 선언한 입력이 컴파일에 실패하면 앞 입력의 타입까지 사라진다. `type V:` 뒤에 모르는 타입의 필드로 `V`를 다시 선언하면 다음 입력의 `V{x: 1}`이 'Undeclared variable `V`.'다 | 맞는 프로그램 거부 | 확인하지 않음 | 열림 | 실행 확인(0.5.16) |
| N-211(2026-12-25, VM 빠른 길 리뷰) | (0.5.16 뒤 등록, 전부터 있음. 2026-12-25 고침, `project_eval_order.md` 끝 절) `^T`나 함수 값 지역 변수를 인자로 넘기면서 뒤 인자가 그 지역 변수를 바꾸면(`show(r, set(&&r))`) 부르기 전에 객체가 해제된다. 함수 값이면 0.5.16도 'Segmentation fault'다. `if opt |r|`의 캡처는 옵션이 참조를 하나 더 쥐어 괜찮다 | 건전성 구멍 · use-after-free | `sema_func.ownOrManageArg`가 이런 인자를 참조를 세지 않고 넘기고, `sema_move`는 뒤 인자가 그 자리를 바꿀 수 있는지 보지 않는다. 이제 뒤 인자의 구문 트리에 `&&r`이 있으면 등록할 때 복사본을 쥔다(`sema_move.seqHoldNow`). 시험 `memory/arg_replaced_by_later_arg` | 고침(2026-12-25) | 실행 확인(0.5.16) |
| N-212(2026-12-25, 같은 작업의 리뷰) | (0.5.16 뒤 등록, 전부터 있음. 2026-12-25 고침, `project_eval_order.md` 끝 절) 정수 지역 변수 인자가 뒤 인자가 바꾼 값으로 넘어간다. `three(y, inc(&y, 1), opt(6) ?else 2)`는 `8 9 2`여야 하는데 `9 9 2`다. 뒤에 `?else`처럼 문장을 더하는 인자가 있을 때만이다 | 평가 순서(조용한 오답) | 관리되지 않는 자리 인자가 `seq_pending`에 등록되지 않는다(`sema_move.seqPushTakeArg`). `seqFlush`가 앞의 호출만 먼저 평가한다. 전역 변수, 원소, `^T`의 필드 인자도 같았다. 이제 `seqPushPlaceArg`가 등록한다. 시험 `functions/eval_order_flushed_arg` | 고침(2026-12-25) | 실행 확인(0.5.16) |
| N-213(2026-12-25, 같은 작업의 리뷰) | (0.5.16 뒤 등록, 전부터 있음. 2026-12-25 고침, `project_eval_order.md` 끝 절) `^Dyn[T]` 수신자의 trait 호출(`t.go(rep(&&t))`)에서 인자의 호출이 멈춘 fiber를 취소하면 수신자의 복사본이 샌다. 끝에 'Reference cycle: 3 heap objects are still alive ...'가 난다 | 누수 | 수신자의 복사본은 인자를 모두 본 뒤에 선언되어(`sema_move.seqPushPlaceValue`) 앞에서 만든 그 호출의 cancel pad에 없다. 이제 인자를 보기 전에 쥔다. 버려진 오버로드 후보 때문에 앞 인자가 pad에서 빠지는 누수(`P{r: mk(), n: over(r, text())}`)도 같이 고쳤다. 시험 `concurrency/fiber_cancel_replaced_arg` | 고침(2026-12-25) | 실행 확인(0.5.16) |
| N-214(2026-12-25, 같은 작업의 리뷰) | (0.5.16 뒤 등록, 전부터 있음. 2026-12-28 고침) 오버로드 함수에 호출이 든 `if` 식을 인자로 넘기면 첫 후보의 타입으로 오류가 난다. `fn pick(a int, b str)`와 `fn pick(a int, b int)`가 있을 때 `pick(1, if (c) g(2) else 3)`(`g`는 `int`를 돌려줌)이 'Expected type `str`, found `int`.'다 | 맞는 프로그램 거부 | `if` 식이 오버로드 인자로 분석될 때(`return_infer_error`) 분기를 첫 후보의 매개변수 타입을 요구하며 분석해, 맞지 않으면 다음 후보로 넘어가지 않고 보고했다 | 고침(`sema_expr.semaExprNoCheck2`가 이때 분기를 `soft_fits`로 분석하고, 맞지 않으면 `infer_error`를 돌려준다) | 실행 확인(0.5.16) |
| N-215(2026-12-25, N-211 작업의 리뷰) | (0.5.16 뒤 등록, 전부터 있음. 2026-12-25 고침, `project_eval_order.md` 끝 절) 리스트나 맵의 원소인 함수 값을 부를 때 인자가 그 리스트를 바꾸면(`fs[0](set(&&fs))`) 해제된 닫힘을 불러 'Segmentation fault'가 난다 | 건전성 구멍 · use-after-free | `sema_call.calleeRoot`가 `@index_addr`이 돌려준 빌림 뒤를 바뀌지 않는 자리로 봤다. 이제 부르기 전에 쥔다. 시험 `memory/arg_replaced_by_later_arg` | 고침(2026-12-25) | 실행 확인 |
| N-216(2026-12-25, 같은 작업의 리뷰) | (0.5.16 뒤 등록, 전부터 있음. 2026-12-25 고침, `project_alias_exclusivity.md` 끝 절) `^T` 지역 변수를 `&T` 매개변수에 넘기면서 그 변수의 배타 빌림도 넘기면(`show(r, &&r)`) 검사가 놓치고, 함수가 `r`을 바꾼 뒤 해제된 객체를 읽는다. `show(&r.*, &&r)`은 바르게 거부된다. 주인이 둘인 빌림(`b := if (c) &&q else &&r`)이나 배타 빌림을 든 구조체를 넘겨도 같다 | 건전성 구멍 · use-after-free | `sema_lit.semaFitTarget`의 `^T` → `&T` 변환이 주인을 남기지 않았다. 배타 빌림을 든 값은 `ArgBorrows.check`가 다른 인자와 견주지 않았다. 시험 `memory/ref_as_borrow_*` | 고침(2026-12-25) | 실행 확인(0.5.16 뒤 빌드에서 'Segmentation fault'), `repro/n216_auto_borrow_ref_arg.cy` |
| N-217(2026-12-25, N-216 작업의 리뷰와 커밋 보안 점검) | (0.5.16 뒤 등록, 전부터 있음. 2026-12-25 고침, `project_alias_exclusivity.md`) 리터럴 하나에 든 배타 빌림과 다른 빌림이 겹칠 수 있지만 확실하지 않으면 통과시킨다. `if` 식의 결과(`P{o: r, p: if (c) &&r else &&q}`), 변수 인덱스(`P{o: &xs[0][0], p: &&xs[i]}`), `scope` 호출의 결과(`P{o: at(&xs), p: &&xs}`)가 그렇다. 함수가 배타 빌림으로 바꾼 뒤 다른 빌림을 읽으면 해제된 메모리를 읽는다 | 건전성 구멍 · use-after-free | `sema_borrow.checkLiteralPart`가 확실히 겹칠 때만 막았다. 이제 `addLiteralPart`가 주인이 같고 겹칠 수 있으면 막는다. 대신 겹치지 않는 `O2{p: &&g[i], q: &&g[j]}` 같은 리터럴도 오류다. 시험 `memory/literal_borrow_*` | 고침(2026-12-25) | 실행 확인(0.5.16 뒤 빌드에서 세 꼴 모두 'Segmentation fault'), `repro/n217_literal_if_borrow.cy` |
| N-218(2026-12-25, N-216 작업의 리뷰) | (0.5.16 뒤 등록, 전부터 있음. 2026-12-25 고침, `project_alias_exclusivity.md` 끝 절) 버퍼를 나눠 쓰는 리스트의 빌림을 원본의 배타 빌림과 함께 넘기면(`show(&xs[1..2][0][0], &&xs[1])`, `ys := xs` 뒤의 `show(&ys[1][0], &&xs[1])`) 검사가 놓친다. 함수가 `xs[1]`을 바꾼 뒤 앞 인자를 읽으면 해제된 원소를 읽는다 | 건전성 구멍 · use-after-free | 자른 결과와 사본은 주인이 따로라 정적 검사가 견주지 못하고, 실행 시간 표시는 `&` 인자에 두지 않았다. 이제 배타 인자가 있는 호출은 인자의 빌림끼리 실행 중에 견준다(`sema_alias.checkArgBorrows`). 남은 꼴은 N-221이다. 시험 `memory/slice_share_arg_*` | 고침(2026-12-25) | 실행 확인(0.5.16 뒤 빌드에서 'Segmentation fault'), `repro/n218_slice_shares_owner.cy` |
| N-219(2026-12-25, 캡처 이동의 리뷰) | (0.5.16 뒤 등록, 고침, 전부터 있음) 함수 값을 `&OpaqueFunc`로 빌려 주면 빌림의 주인을 잊는다. 그래서 `var o &OpaqueFunc[...] = f` 뒤의 `move f`, `apply(f, &&f)`, 안쪽 블록의 `f`를 바깥 `o`에 넣는 것이 통과하고, 해제된 클로저를 부른다 | 건전성 구멍 · use-after-free | `sema_lit.semaFitTarget`이 빌림의 타입을 바꾸며 `parent_local`을 버렸다. `semaBorrowAsOpaque`가 이어 주고, `sema_borrow.borrowField2`가 `bitcast`를 지나 필드를 찾는다 | 고침 | `functions/opaque_func_borrow`, `functions/opaque_func_borrow_arg_error`, `functions/opaque_func_borrow_move_error` |
| N-220(2026-12-25, N-218 작업) | (0.5.16 뒤 등록, 전부터 있음, 2027-01-01 고침) `if` 식이 고른 원소 빌림을 지역 변수에 담으면 고르지 않은 쪽의 인덱스도 읽는다. `i`가 9일 때 `o := if (i < 1) &xs[i][0] else &d`가 'The index 9 is out of bounds.'로 panic한다 | 맞는 프로그램이 panic | `sema_alias.holdSliceBuffers`가 갈래마다의 빌림(`Chunk.alias_created`)을 모두 표시하면서 그 경로를 다시 읽는다 | 고침(2027-01-01, `docs/decisions/project_branch_marks.md` 안 B: 갈래가 끝날 때 문장 앞에 둔 `_branch` 지역의 필드에 번호를 쓰고(`endBranchTag`), 지역 변수의 표시는 그 갈래가 돌았을 때만 경로를 읽는다(`guardRange`). 맵 항목 갈래(N-320의 오류)도 받는다. 시험 `memory/borrow_branch_index_guard_panic.cy`, `memory/borrow_branch_switch_guard_panic.cy`, `memory/borrow_branch_map_list.cy`. 호출 인자 · 루프 · `switch` 소비처(N-234 · N-336 · N-338 · N-340)와 `?.` 사슬은 남음) | 실행 확인(0.5.16), `repro/n220_branch_index_read.cy` |
| N-221(2026-12-25, N-218 작업의 리뷰) | (0.5.16 뒤 등록, 전부터 있음. 2026-12-28 고침, `project_alias_exclusivity.md` 끝 절) N-218의 검사가 놓치는 꼴이다. 공유 빌림이 slice를 든 그릇이고 배타 빌림이 사본의 원소인 것(`show(&ys, &&xs[1])`), 함수가 받은 빌림을 다시 넘기는 것(`fn via(o &It, xs [][]It): show(o, &&xs[1])`), 맵의 원소를 `if` 식으로 고른 것(`show(if (c) &m[k][1][0] else &d, &&xs[1])`), 그릇과 그 원소를 넘기는 호출이 빌림을 돌려주는 호출 뒤의 인자인 것(`eat(pick(&o), l.add(&xs[1][0]))`), 검사를 두면 인자의 순서가 바뀌는 호출(`link(first(&o), &&ys, second(), &xs[1][0])`). 다섯째에는 코드를 돌리는 값 필드가 든 리터럴(`take(P2{p: &o, r: f()}, f() + show(&ys[0], &&xs[0]))`)이나 인덱스가 코드를 돌리는 빌림(`eat(&zs[f()], idx[1] + show(..))`)이 앞에 있는 것, 수신자를 `scope` 메서드나 `@index_addr`로 찾으면서 그 인자가 코드를 돌리는 것(`r.at(f()).add(show(..))`)도 든다. 마지막 것은 수신자를 인자보다 늦게 찾으므로 `flushReorders`가 `keys` 항목을 세지 않으면 풀릴 수 있다(시험하지 않음) | 건전성 구멍 · use-after-free | 첫째는 타입으로 막으면 `self.update(&&items[i])`(`items := self.items`)처럼 흔한 코드가 panic한다. 셋째는 갈래의 경로를 읽지 않는데 맵을 지난 slice를 바깥 버퍼로 견줄 수 없다 | 고침(둘째 · 넷째 · 다섯째 꼴은 그 사이의 작업이 막았고, 첫째 · 셋째 꼴은 혼자 가진 버퍼를 해제하는 순간의 검사 `check_drop`이 잡는다. 평범한 데이터 원소는 N-239) | 실행 확인(0.5.16 뒤 빌드에서 'Segmentation fault'), `repro/n221_share_container.cy` |
| N-222(2026-12-25, 커밋 보안 점검을 확인하던 무작위 시험) | (0.5.16 뒤 등록, 전부터 있음. 2026-12-25 고침, `project_alias_exclusivity.md` 끝 절) 지역 변수가 계산한 인덱스를 거쳐 안쪽 slice의 원소를 빌리면(`ys := xs`, `o := &ys[k + 0][0]`) 사본으로 그 원소를 바꾸는 호출(`put(&&xs[0][0])`)을 막지 못한다. `o`는 해제된 메모리를 읽는다 | 건전성 구멍 · use-after-free | `sema_alias.holdSliceBuffers`는 다시 읽을 수 있는 바깥 slice만 표시하고, `checkSliceIndexWrite`는 가장 가까운 안쪽 slice만 견준다. 인덱스를 지역 변수에 담으면(`j := k + 0`) 잡는다. 이제 계산한 인덱스를 숨은 지역 변수에 담아 안쪽 slice도 표시한다(`holdElemIndexes`). 담을 수 없는 꼴(제자리 코드 뒤의 빌림)은 컴파일 오류다. 빌림 둘을 든 리터럴은 첫 커밋 ac118a01이 놓쳤고 커밋 보안 점검이 찾았다. 시험 `memory/slice_share_local_computed_index_*` | 고침(2026-12-25) | 실행 확인(0.5.16 뒤 빌드), `repro/n222_local_nested_index.cy` |
| N-223(2026-12-25, N-218 회귀의 순서 시험) | (0.5.16 뒤 등록, 전부터 있음. 2026-12-31 1단계, 2027-01-01 2단계 고침, 남은 꼴 열림) 빌림을 돌려주는 인자가 뒤 인자보다 늦게 실행된다. 호출이 빌림을 표시하면 `xs[1].join(first(&other), second())`가 `second`를 먼저 부른다. 인덱스도 같다. `set(&&xs[1 - k], &ys[k][next(&&k)])`는 바뀐 `k`를 읽는다. 코드를 돌리는 필드가 있는 리터럴(`P2{p: &zs[k], r: next(&&k)}`), 관리되는 맵 키(`mm[q]`), 호출 결과의 필드 뒤의 값(`two(mkr(&&k).r, k + 0)`), 범위의 시작(`zs[k..next(&&k)]`), 선언 순서로 도는 리터럴의 필드(`DF{b: v(1), a: v(2)}`가 `a`를 먼저 계산)도 같은 부류다 `^N` 원소를 빌려 주는 `scope` 인자의 인덱스도 늦다: `twor(&rs[pr(0)], pr(1))`(`scope n &^N`)가 `pr 1`을 먼저 찍는다(2026-12-25 N-179 리뷰, `repro/n223_ref_elem_index_order.cy`. `[]N`은 맞다) | 평가 순서(조용한 오답) | 표시는 호출 앞의 문장이라 값 인자를 먼저 계산하는데(`sema_move.seqFlush`), 빌림은 지역 변수에 담지 못해 호출 자리에 남는다. 1단계(2026-12-31): 문장이 더해질 때 빌림을 돌려주는 프로그램 호출(`@` 훅 제외)은 결과를 빌림 타입 `_seq`에 담고 `alias_temp_src`로 호출에 잇는다(`sema_move.holdLateCode`). 첫 재현과 N-136, N-81의 남은 꼴(`link(first(&o), note('a'), ...)`가 'fabc')이 고쳐졌다. N-222 오류 시험 하나는 전제(인덱스가 코드보다 먼저 계산됨)가 사라져 통과 시험이 됐다. 계산 인덱스로 관리형 slice 원소를 빌리는 호출(`inner(&ys[k + 0][0])`)은 인덱스를 잡아야 해 예전처럼 제자리에 둔다(리뷰가 찾은 use-after-free 회귀를 막음, 시험 `memory/borrow_call_arg_computed_index_panic.cy`). 남은 것(2단계, Plan 설계 `project_eval_order.md` 끝 절): 빌림 자리의 인덱스 · 키 · 리터럴 필드(`&rs[pr(0)]`, `P2{p: &zs[k], r: next(&&k)}`), 호출 결과의 필드(`mkr(&&j).r`), 수신자가 빌림 호출인 꼴(`first(&o).both(maybe() ?else 1)`), 빌림 호출 결과 뒤의 자리(`first(&o).s + '%{maybe() ?else 0}'`), 경로 안의 호출과 키의 순서. `DF{b: v(1), a: v(2)}`는 '타입의 필드 순서' 결정 아래 결함이 아니다. `n223_ref_elem_index_order`의 `[]N` 쪽도 틀린다(전에 맞다고 적은 것은 잘못). 2단계(2027-01-01): 빌림 호출이 아닌 늦은 항목은 자리를 따라 걸으며(`holdCodeIn`) 인덱스 · 키 · 리터럴 필드 값을 `_seq`에 담고, 경로 안의 빌림 호출도 담는다. 사용자 `@index_addr`, 관리형 결과의 호출, trait 호출, 잡아야 할 계산 인덱스가 있는 빌림 호출에서 멈춘다. 다 담기면 그 항목은 코드를 돌리지 않는 것으로 본다. 버려진 오버로드 후보 뒤에는 `undoMoves`가 `runs`를 다시 계산한다(리뷰가 찾은 블로커). `twor(&rs[pr(0)], pr(1))` · `n223_ref_elem_index_order` 고침. 남은 것: 수신자가 빌림 호출인 꼴, 빌림 호출 결과 뒤의 자리 | 대부분 고침(시험 `functions/eval_order_borrow_call_arg.cy`, `functions/eval_order_borrow_place_parts.cy`) | 실행 확인(0.5.16 뒤 빌드), `repro/n223_borrow_arg_order.cy` |
| N-224(2026-12-25, 커밋 보안 점검을 확인하던 시험) | (0.5.16 뒤 등록, 전부터 있음. 2026-12-25 고침) 바깥 호출의 앞 인자가 바꾸는 인덱스를 거쳐 안쪽 호출이 원소를 배타로 빌리면(`eat(first(&o, &&k), put(&o, &&vs[k].t[0]))`) 검사가 바뀌기 전의 `vs[k].t`를 견준다. 바뀐 뒤의 원소를 빌린 지역 변수는 해제된 메모리를 읽는다. 한 호출의 인자끼리(`put(first(&o, &&k), &&vs[k].t[0])`)는 막는다 | 건전성 구멍 · use-after-free | `sema_alias.checkSliceIndexWrite`가 slice의 경로를 바로 읽는다고 보고(`slicePath`의 `writes`가 null) 그 안의 인덱스가 바뀌는지 보지 않았다. 이제 바뀔 수 있는 인덱스 위의 slice를 검사한다(`checkSliceElemWrite`). 시험 `memory/slice_share_arg_outer_index_panic` | 고침(2026-12-25) | 실행 확인(0.5.16 뒤 빌드) |
| N-225(2026-12-25, N-190 작업의 리뷰) | (0.5.16 뒤 등록, 전부터 있음. 2026-12-28 고침, `project_alias_exclusivity.md` 끝 절) 공유 빌림을 구조체 리터럴에 싸서 `scope` 인자로 넘기면 그 결과로 쓰는 것을 막지 않는다. `type W: p &H`, `fn pw2(n int, scope w W) -> scope &H`일 때 `f(h &H)` 안의 `pw2(1, W{p: h}).xs = {...}`가 컴파일되고, 앞에서 만든 `s := &h.xs[0]`이 해제된 메모리를 읽는다. `scope` 인자가 첫째여도 같다 | 건전성 구멍 · use-after-free | `sema_borrow.placeThroughShared`가 `scope` 인자(`borrowSource`)까지 따라가지만 리터럴(`.init`) 안의 빌림은 보지 않는다. 이제 리터럴은 부분마다, 그 밖의 값(지역 변수, 값을 돌려주는 호출, 빌린 값)은 타입으로 공유 빌림을 찾는다(`sema_borrow.walkShared` · `sharedInType`). 시험 `memory/scope_arg_*` | 고침(2026-12-28) | 실행 확인(macOS Debug 'Retaining untracked heap object'), `repro/n225_scope_arg_in_literal.cy` |
| N-226(2026-12-26, N-56 작업) | (전부터 있음. `+=` 꼴은 N-221로, 나머지는 2026-12-28 고침) `str` 지역 변수 키로 맵 안의 관리형 slice 원소를 빌리면 맵의 바깥만 표시한다. `t := &m[key][0][0]` 뒤에 `v := m['a']; v[0] = {...}`가 통과하고 `t`가 해제된 메모리를 읽는다. 문자열 리터럴 키(`&m['a'][0][0]`)는 표시된다. 같은 키로 원소에 `+=`를 하는 꼴(`m[key][0] += {...}`, `Slice.+=`가 제자리에서 키운다)도 다른 사본의 borrow와 견주지 않는다(커밋 뒤 보안 리뷰) | 건전성 구멍 · use-after-free | `slicePath`가 관리형 인덱스 지역 변수를 모두 거부해(`_seq`로 가져가는 키를 위한 규칙) `holdSliceBuffers`가 그 경로를 건너뛰었다. `str`은 부르는 쪽이 빌려 주므로(`lentByCaller`) 키가 지역 변수에 그대로 남는다. 등록 때 적은 "숨은 사본"은 이 꼴의 원인이 아니었다 | 고침(빌려 주는 키는 받아들인다. 맵이 프로그램의 `hash`를 부르는 키와 호출에서 나온 키(N-242)는 그대로) | 실행 확인(macOS Debug 'Retaining untracked heap object'), `repro/n226_map_key_borrow.cy` · `n226_map_key_op_assign.cy` |
| N-227(2026-12-26, N-56 커밋 뒤 보안 리뷰) | (등록, 2027-01-02 닫힘 확인, 전부터 있음) 앞 인자가 borrow를 돌려주는 호출이면(`show(pick(&&ns), &xs[0][0], xs)`) 뒤의 원소 borrow 인자를 표시하지 않는다. callee가 받은 사본으로 그 원소를 바꾸면 해제된 메모리를 읽는다. 앞 인자의 코드가 인덱스에만 있으면(`&&ns[change(&&ms)]`) 그 코드를 숨은 지역 변수로 먼저 계산하고 표시한다 | 건전성 구멍 · use-after-free | 표시는 호출 앞의 문장이라 인자보다 먼저 넣는다. borrow를 돌려주는 호출은 숨은 지역 변수로 옮기지 않고 호출 안에서 돌므로(N-218), 표시가 그 코드 동안 걸려 맞는 프로그램이 panic할 수 있어 건너뛴다. 컴파일 오류로 하면 `link(grow(&other), &&row, count(), &zs[0])` 같은 맞는 꼴(N-218 시험)이 막힌다 | 닫힘(2027-01-02 확인): 이후의 인자 순서 작업(빌림 인자 `&p`를 뒤 인자 뒤에 잡음, F-260)과 `markCallArgs`의 호출 중 표시로 재현이 바른 panic이고, 앞 인자의 호출이 원소를 바꾸는 맞는 꼴(`show(pick2(&&ns, xs), &xs[0][0], xs)`)도 새 원소를 읽는다. 테스트 `memory/borrow_arg_after_scope_call_*` | 실행 확인(macOS Debug 'Retaining untracked heap object'), `repro/n227_scope_call_arg.cy` |
| N-228(2026-12-26, 루프 원소 쌍 지우기의 리뷰) | (등록, 전부터 있음, 2026-12-26 고침) 버퍼를 나눠 쓰는 더 긴 목록의 순서 바꾸기(`reverse` · `sort` · `sort_by_key`)가 빌린 원소를 표시 밖 칸으로 옮긴 뒤 그 칸을 바꾸면 빌린 쪽이 해제된 메모리를 읽는다. `xs := all; _ = xs.pop(); t := &xs[0][0]; all.reverse(); all[2] = {'z'}`, 원소 하나를 빌린 인자 `go(&xs[0][0], xs)` 안의 `ys.reverse()`. 비교 함수가 멈춘 fiber를 깨워 루프 표시가 새로 생기는 꼴과 `PtrSpan` 원소 쓰기, 사용자 `@copy`가 있는 원소의 `reverse`(복사한 뒤 옛 원소를 파괴해 원소 안의 빌림이 풀린다), payload를 칸 안에 가진 원소(`switch xs[0]: case .s |&x|` 뒤 사본의 `reverse`, 다른 case의 값을 읽는 type confusion, 커밋 뒤 보안 리뷰)도 같은 계통이다 | 건전성 구멍 · use-after-free | 순서 바꾸기는 원소를 풀지 않는다고 보고 표시와 견주지 않았다. 이제 옮기는 원소의 일부만 덮는 표시가 있으면 panic하고(`Span.reorder_buf` · `reorder_apply`, `@borrow_check_reorder`), `PtrSpan` 쓰기는 `@borrow_check`를 거친다(`PtrSpan.elem_to_set`). `reverse`는 관리형 원소를 바이트로 옮긴다(`reverse_moves`). payload를 칸 안에 가진 원소 타입은 표시가 모두 덮어도 panic한다(`core.zig` `holdsPayloadInPlace`, `Pair[str, C]` 같은 내장 제네릭 구조체 포함, `str` · `Slice`만 뺌, 그 둘의 `buf` 필드는 비공개로 바꿔 `&xs[0].buf.?` 빌림을 막음, partial vector와 모르는 타입 종류는 막음). 시험 `memory/alias_reorder_local_panic` · `elem_reorder_loop_panic` · `elem_ptr_span_loop_panic`, `concurrency/fiber_sort_callback_loop_panic`, `memory/alias_reverse_copy_elem`, `memory/alias_reorder_payload_panic` · `alias_reorder_pair_payload_panic` · `str_buf_private_error`, `core/slice_reverse_moves` | 고침(2026-12-26) | 실행 확인(master Debug 'Retaining untracked heap object') |
| N-229(2026-12-26, N-228 수정의 리뷰) | (고침, 전부터 있음) 관리되지 않는 원소 타입은 표시도 검사도 없다. payload에 함수 포인터나 `Ptr`을 가진 `enum`(`case f fn() -> int; case n int`)의 `switch xs[0]: case .f |&x|` 뒤에 사본으로 `ys[0] = C.n(123456)`이나 `ys.reverse()`를 하면 `x.*()`가 정수를 함수 포인터로 부른다 | 건전성 구멍 · type confusion | 원소 표시(`sema_alias.isManagedSlice`)와 순서 바꾸기 검사(`Span.reorder_buf`의 `type.managed(T)`)가 관리형 원소만 본다. payload를 칸 안에 가진 원소 타입으로 조건을 넓혀야 한다. 고침: 대상을 `Type.isBorrowMarked`(관리형 또는 payload가 평범한 데이터가 아닌 case, `holdsUnsafeCase`)로 넓혔다. 시험 `memory/elem_case_write_panic` · `elem_option_arg_write_panic` | 고침(2026-12-26, `project_case_payload_borrows.md`) | 실행 확인(macOS Debug segfault), `repro/n229_unmanaged_payload.cy` |
| N-230(2026-12-26, N-228 수정의 리뷰) | (고침, 전부터 있음) `[&]T` 매개변수로 넘긴 slice의 원소는 호출 동안 표시되지 않는다. `fn f(cs [&]C, ys []C)`에 `f(xs, xs)`를 넘기고 안에서 `switch cs[0]: case .s |&x|`나 `t := &cs[0][0]`을 든 채 `ys[0] = ...` 또는 `ys.reverse()`를 하면 type confusion이나 해제된 메모리 읽기가 난다. `&xs[0]`을 `&C`로 넘기면 표시된다 | 건전성 구멍 · use-after-free · type confusion | 호출자가 `[&]T` 인자의 원소 범위를 표시하지 않고, 피호출자의 빌림은 빌림 매개변수 뒤라 표시를 만들지 않는 것으로 보인다(소스 위치 미확인). 고침: 피호출자가 span 원소를 빌리는 순간 표시한다(`sema_alias.isMarkedSpan`), 원소인 목록을 span으로 넘기면 바깥 원소를 표시한다(`addSpanSource`). 시험 `memory/span_param_elems_panic` | 고침(2026-12-26, `project_case_payload_borrows.md`) | 실행 확인(macOS Debug 'Retaining untracked heap object'), `repro/n230_span_param_elems.cy` |
| N-231(2026-12-26, N-229 수정의 리뷰) | (고침, 전부터 있음) slice가 아닌 자리의 case 변경. `c := C.f(one); switch c: case .f |&x|: c = C.n(1); x.*()`가 segfault했다. 필드, `[N]T` 원소, `^H` 너머, 전역도 같다. 관리형 payload는 정적 검사가 막았다 | 건전성 구멍 · type confusion | 대입의 정적 배타 검사와 실행 시간 검사(`checkUnmanagedWrite`)가 관리형 값(과 `?fn` 옵션)에만 걸렸다. `sema_assign.staticCaseCheck`와 `holdsUnsafeCase`로 넓혔다 | 고침(2026-12-26, `project_case_payload_borrows.md`) | 시험 `memory/case_local_write_error` · `case_ref_field_write_panic`, 재현 `repro/n231_local_case_write.cy` |
| N-232(2026-12-26, N-231 수정의 리뷰) | (등록, 2027-01-02 닫힘, 전부터 있음) borrow만 담는 옵션 · choice의 payload borrow. `var w ?&int = &n; p := &w.?; w = none; p.*.*`와 `case r &int; case n int`의 `switch b: case .r |&x|: b = B.n(4096)`이 segfault한다 | 건전성 구멍 | 빌림 검사기는 그런 지역 변수를 그것이 든 borrow로 보고 값 캡처(`while w |q|`)를 borrow의 사본으로 본다. 그래서 `sema_assign.staticCaseCheck`가 struct가 아닌 borrow_only 타입을 뺐다. 칸 자체를 가리키는 `&w.?`와 `|&x|`는 loan을 따로 걸어야 한다 | 닫음(2027-01-02): 쓰기 검사를 켜는 대신, 쓰기를 검사하지 않는 컨테이너(`sema_borrow.uncheckedBorrowPayload`)의 plain data가 아닌 payload를 칸째 빌리는 `&w.?`와 `|&x|`를 컴파일 오류로 막았다. 보안 리뷰 뒤 `&&w.?`, payload 안쪽 자리(`&w.?.a`, 안의 벡터 원소, 빌림을 거치면 멈춤), `&self` 수신자(`w.?.slot()`, span 수신자는 버퍼를 빌리므로 제외)도 막았다(`checkPayloadSlotBorrow`). rev369 리뷰 뒤 plain data 자리의 배타 빌림(`&&b.!n`)도 막고, 수신자 검사는 `scope &self` 호출로 좁혔다(`w.?.get()`, `w.?[0]`은 통과). 테스트 `memory/borrow_*_borrow_payload_*` | 리뷰 재현 `review13/t/d3.cy` · `d4.cy` · `d9.cy` |
| N-233(2026-12-26, N-231 수정의 리뷰) | (등록, 2027-01-02 닫힘, 전부터 있음) 정적 검사만 받는 자리의 case 원소. 지역 `[N]C`(또는 지역 struct의 `[2]C` 필드)의 span을 든 채 `switch arr[0]: case .f |&x|` 뒤에 span으로 `reverse` · `set`하면 segfault한다. `g(&id(&xs).*[0], xs)`(scope 호출 결과 안의 원소를 `&T`로 넘김)와 `t := &W{s: cs}.s[0][0]`(리터럴 임시값의 span 필드)도 해제된 메모리를 읽는다 | 건전성 구멍 | 지역 `[N]T`의 원소 borrow는 표시가 없고 span과 함께 공유 borrow로 산다. 관리형 원소는 `Span.set`이 컴파일 오류라 막힌다. span을 만들 때 배타 borrow로 세거나 원소 borrow를 표시해야 한다 | 닫힘(2027-01-02): case를 담는 제어식의 payload를 `|&x|`로 잡으면 제어식 메모리를 런타임 표시해(`sema_alias.addControlMark`, 빌림 지역 `e.*` · 중첩 payload 포함, 보안 리뷰 반영) span의 재배열 · 쓰기가 panic한다. 처음엔 case 벡터 span에 배타 접근을 요구했으나(8906208d) rev370 리뷰가 구멍 3갈래(span 복사 · 공유 빌림 매개변수 · 같은 호출)와 회귀 4건을 찾아 런타임 표시로 바꿨다. 리터럴 임시값의 span 필드 꼴은 `literalTempRoot`로 컴파일 오류. 테스트 `memory/borrow_vector_case_*`, `memory/borrow_literal_span_field_elem*` | 리뷰 재현 `review14/t/b1.cy` ~ `b4.cy` · `r5.cy` · `j6.cy` · `n12.cy` |
| N-234(2026-12-26, N-230 수정의 리뷰) | (등록, 전부터 있음, 2027-01-01 고침) `if` 식을 인자로 바로 넘긴 원소 borrow. `g(if (b) &xs[0][0] else &xs[1][0], xs)`나 `g(if (b) xs[0].span() else xs[1].span(), xs)`에서 `g`가 `ys[0] = ...`를 하면 해제된 메모리를 읽는다. 지역 변수에 두면 막힌다 | 건전성 구멍 | 인자가 `if` 식의 숨은 지역 변수라 호출 인자 표시(`markCallArgs`)를 타지 않는 것으로 보인다. `holdSliceBuffers`의 `alias_created`처럼 갈래가 빌린 자리를 모아 호출 동안 표시한다 2027-01-01 검토: 가지 인자를 컴파일 오류로 하면(참조 가지의 `checkBranchArg`처럼) N-218 시험(`memory/slice_share_arg*.cy`)이 확인하는 인자 사이 겹침 검사(실제 포인터를 읽어 고르지 않은 가지를 읽지 않음)와 맞는 프로그램을 막아 되돌렸다. 갈래의 경로를 다시 읽어 표시하면 N-220(고르지 않은 가지의 인덱스 읽기)을 옮긴다. 남은 길은 각 갈래 안에서 표시 범위를 정하는 것(갈래가 고른 주소 · 크기를 숨은 지역에 쓰고, 고르지 않은 갈래는 크기 0)이다. N-220 · N-336도 같은 장치로 닫힌다 | 고침(2027-01-01, N-220의 `_branch` 조건으로 호출 동안 갈래가 빌린 리스트를 표시한다(`markBranchArg`, `.initTemp()`). 고르지 않은 갈래는 읽지 않는다. 인자 사이 겹침 검사(`checkArgBorrows`) 뒤에 표시하고, 갈래의 빌림에 `arg_only`를 두지 않아 그 검사가 계속 본다. 배타 인자는 표시하지 않는다. Fable 리뷰 반영: 보통 인자처럼 자리를 담은 원소만 좁혀 표시하고(`elemOfPlace`, 값이 리스트 · span 자체면 그 버퍼는 두지 않음), 배타 인자 뒤로 미루며(`branch_args`), 뒤 인자가 호출하면 오류(`ArgSeq.calls`로 판단해 `seqFlush`로 숨은 지역에 옮긴 인자도 센다), `scope` 호출이 빌려 준 원소면 그 리스트를 통째로 표시, 계산 인덱스는 N-319처럼 오류, 끝난 갈래 지역을 읽는 경로는 오류. 시험 `memory/borrow_branch_arg_panic.cy`, `memory/borrow_branch_arg_elem.cy`, `memory/borrow_branch_arg_later_error.cy`, `memory/borrow_branch_arg_later_flush_error.cy`, `memory/borrow_branch_arg_scope_list_panic.cy`. 남은 꼴은 N-356) | 리뷰 재현 `review16/t/f1.cy` · `f2.cy` · `d7.cy` |
| N-235(2026-12-27, N-195 수정 중) | (전부터 있음. 2026-12-27 고침) `error` 값이 `int` 자리에 조용히 들어간다. `var x int = error.Foo`와 `fn f() -> int`의 `return error.Foo`가 컴파일되고 값은 오류 이름의 번호다(`53`). 오류를 돌려주려던 함수에서 `!`를 빠뜨리면 틀린 수가 나온다. `symbol`과 `n ?else error.Foo`도 같다 | 조용한 오답 | `sema_lit.semaFitTarget`의 `.int` 분기가 `distinct` raw 타입(`symbol`, `error`, error set)을 거르지 않았다. `.float`과 `.raw` 분기는 걸렀다. 이제 `int`도 거르고, `int(x)`와 `as`만 번호를 준다. 같은 구멍이던 `switch`의 `case`(`sema_switch.semaCaseCond`, 정수에 `case error.Foo`가 번호로 맞았다)와 `Ptr[int]` · `Ptr[error]` 사이의 변환도 막았다(`types.isNameType`) | 고침(2026-12-27, 시험 `core/error_to_int_error` · `error_default_int_error` · `symbol_to_int_error` · `error_ptr_to_int_error` · `int_ptr_to_symbol_error` · `symbols`, `control_flow/switch_int_error_case_error` 등 넷) | 실행 확인(macOS Debug) |
| N-236(2026-12-28, N-181 작업의 리뷰) | (전부터 있음. 2026-12-28 고침) 빌림을 돌려주는 호출을 키로 쓴 제자리 연산이 그 호출을 두 번 부른다. `M[pick(&ss).*] += 1`(`Map[str, int]`)에서 `pick`이 2번 돈다. N-181 전에는 버려진 시험 분석의 문장까지 돌아 3번이었다 | 평가 순서 · 조용한 오동작 | `stabilizeOpAssignLeft`가 키마다 `holdOperand`를 부르지만, 키가 자리면(`pick(&ss).*`는 deref라 자리다) `if (res.addressable) break :held false`에서 빠져 읽기와 쓰기가 각각 키를 계산한다. 관리형이 아닌 키(`M[ss[f()]]`, `xs[pickp(&ps).n]`)도 같다. 등록 때 적은 "소유하지 않은 관리형 값"은 원인이 아니었다 | 고침(키인 자리는 `sema_copy`로 숨은 지역 변수에 복사해 담는다) | 실행 확인(`repro/n236_op_assign_key_call_twice.cy`) |
| N-237(2026-12-28, N-181 작업의 리뷰) | (전부터 있음. 2026-12-28 고침) 맵의 사용자 `hash`가 `suspend`한 동안 fiber를 취소하면, 맵 원소에 하는 대입과 제자리 연산이 값을 흘린다. `GV[k].s = 'x%{sus(1)}'`은 `StrBuffer` 2개, `GL[k].append(sus(3))` · `GL[k] += {3}`은 10개, `GV[k].s += 'x'`는 1개(N-181 전 7개) | cancel 누수 | (2026-12-28 조사) 자리를 나중에 찾는 호출의 취소 정리(cancel pad)가 호출 IR을 만든 순간의 지역 변수로 고정된다(`sema_call.semaCancelPad`, `mir_lower.lowerCancel`은 IR 포인터로 찾는다). 대입 `GV[k].s = rhs`는 `sema_assign.StorePlace`가 왼쪽 자리 IR을 먼저 만들고 오른쪽을 분석한 뒤 `replaceManaged`에서 자리를 찾으므로 `_res`와 오른쪽 임시값이 정리에 없다. `GL[k].append(..)`는 `sema_move.takeGlobal`의 through_call 경로가 같은 `@index_addr` IR을 네 번 방출해 모두 옛 정리를 쓴다(`_key`, 교환 뒤 `_global`). 맵 없이 사용자 `@index_addr`가 suspend해도 샌다. 고치려면 사용처마다 정리를 다시 만들거나, 정리를 MIR 낮추기에서 실제 위치의 지역 변수로 만든다 | 고침(`sema_call.semaPlacePads`가 자리를 실제로 찾기 직전의 지역 변수로 취소 정리를 다시 만든다. 대입 · `replaceManaged`, 전역 take의 through_call(자리를 `_place`에 한 번 담고 두 번째는 `clonePlace`로 복제. N-249를 고친 뒤 취소 시험(`concurrency/fiber_cancel_place_global.cy`)으로 누수와 이중 해제가 없음을 확인했다. 값을 되돌리려 자리를 두 번째로 찾는 `@index_addr`에서 취소하면 전역의 값이 사라지던 것은 그 안의 suspend를 금지해 닫았다(사용자 결정, `sema_move.restoreGlobal`의 `@no_suspend`, `core.zig` `no_suspend_global`)), 제자리에 남은 피연산자(`semaOperandPads`). `call_ptr` 등 함수 값 소비자와 대입의 `written` · revive 경로는 남음) | 실행 확인(`repro/n237_cancel_in_hash_leak.cy`) |
| N-238(2026-12-28, N-181 작업의 리뷰) | (전부터 있음. 2026-12-28 고침) 같은 취소 반복에서 `G[k] = G[k] + 1`과 `GL[k] = GL[k] + {sus(3)}`이 'The map does not have this key.'로 panic한다. 취소 없이 끝까지 돌리면 정상이다 | cancel · 맞는 프로그램의 panic | (2026-12-28 조사) 맵의 탐사 상태와는 무관하다. `G[k] = v`는 `sema_move.finishGlobalTake`가 전역의 맵을 숨은 지역 `_global`로 옮기고 전역에 빈 맵을 둔 채 `@set_index`를 부른다. 되돌리는 `restoreGlobal`은 정상 경로에만 있어, 취소되면 정리가 `_global`을 파괴하고 전역은 빈 맵으로 남는다. hash 없이 전역 리스트의 `L.remove(0)`과 suspend하는 `@deinit`으로도 재현된다. 취소 정리에 복원을 넣어야 하는데, through_call(`GL[k]...`)은 복원하려면 정리 안에서 `@index_addr`를 다시 불러야 해서 설계 결정이 필요하다. (2026-12-28 시도) 취소 정리가 빼 둔 값을 제자리로 되돌리게 해 보았으나 닫히지 않았다. hash를 막은 뒤 리스트 · 맵 메서드 안에서 suspend할 수 있는 사용자 코드는 원소의 `@deinit` · `@copy`뿐이고, 그 중간에 취소되면 원소가 반쯤 소멸하거나 반쯤 복사된 채 남는다(`remove`는 `@destruct`가 keep으로 끝난 뒤 자기 정리로 돌아가 `memmove`와 `len` 갱신을 하지 않는다). 되돌리면 해제된 메모리를, 지금처럼 파괴하면 이중 소멸을 만든다(`repro/n238_deinit_suspend_in_remove.cy`). 닫으려면 리스트 · 맵이 부르는 원소의 `@deinit` · `@copy`에도 `@no_suspend_scope`를 두거나, 그런 메서드를 취소 때 끝까지 돌게(keep) 해야 한다. 사용자 결정 대기 | 고침(사용자 결정: 리스트 · 맵의 변경 메서드와 키 찾기가 원소의 `hash` · `==` · `@copy` · `@deinit`을 부르는 동안 `suspend` · `await`가 panic한다. `core.cy` `@no_suspend_scope`) | 실행 확인(`repro/n238_cancel_in_hash_key_lost.cy`) |
| N-245(2026-12-28, N-237 · N-238 조사) | (전부터 있음. 2026-12-28 고침) 맵의 사용자 `hash`가 `suspend`한 동안 `HashMap.resize`에서 취소하면 옮기지 않은 원소가 새고, 맵은 `len`만 맞고 원소가 없다(6개 든 맵이 자라다 취소되면 살아 있는 칸 2개, `StrBuffer` 4개 누수) | cancel 누수 · 데이터 손실 | `core.cy` `HashMap.resize`가 버퍼를 새것으로 바꾼 뒤 재해시 루프에서 `HASH(old_keys[i])`를 부른다. 해시를 먼저 모두 계산해 두고 버퍼를 바꾸는 두 단계로 나누거나, 키의 `hash` · `==` 안의 `suspend`를 금지하면 닫힌다 | 고침(키의 `hash` · `==` 안의 `suspend` · `await`가 panic한다. `core.cy` `@no_suspend_scope`, `vm.c` `Fiber.no_suspend`) | 조사 실행 확인(scratchpad `n237/z.cy`) |
| N-246(2026-12-28, N-238 작업의 리뷰) | (전부터 있음. 2026-12-28 고침) `@deinit` 없이 `@copy`만 있는 원소 타입은 리스트를 복제할 때(`clone`, `+`, 공유 버퍼의 `append`가 버퍼를 가질 때) `@copy`가 불리지 않는다. 원소 3개 리스트를 복제해도 `@copy` 횟수가 늘지 않고, `@deinit`을 더하면 3번 불린다. 또 `L += C{..}`는 임시값을 옮기지 않고 `@copy`를 두 번 부른다(`L.append(C{..})`는 한 번) | 사용자 훅 누락 · 조용한 오동작 | `PtrSpan.init`이 `type.managed(T)`일 때만 원소를 하나씩 복사하고 나머지는 바이트로 옮겼다. `Slice.+=` · `<<`는 받은 값을 옮기지 않고 `append`에 넘겼다 | 고침(`PtrSpan.init`은 `type.runs_script(T)`도 하나씩 복사한다. 리터럴의 `@init_sequence`는 `init_lit`로 바이트를 옮긴다. `+=` · `<<` · `appended` · `inserted` · `Map.set` · `Set.add` · `Heap.push`는 값을 `move`로 넘긴다. `insert`는 `remove`처럼, 혼자 가진 버퍼를 키우는 `append(span)`은 `reserve_own`처럼 원소를 바이트로 옮기고, `PtrSpan.set`도 하나씩 복사한다. `removed`는 남는 원소만 복사한다. `HashMap.set`이 키를 값으로 넘겨 `Set.add`가 키를 세 번 복사하는 것은 성능 문제로 남김. `Slice.@send`의 바이트 복사와 큰 리터럴(`LargeLit`)의 나머지 원소 복사도 남김) | 리뷰 실행 확인 |
| N-247(2026-12-28, N-237 조사) | (전부터 있음. 2026-12-28 고침) `b[0].xs[0] = v`처럼 사용자 `@index_addr`를 거친 자리의 리스트 원소 대입에서 그 `@index_addr` 안에 suspend한 fiber는 `cancel()`이 false를 돌려주고, Fiber가 사라질 때 'The fiber is still in progress.'로 panic한다(`repro/n247_cancel_false_index_addr.cy`). `for d[skk(1)].xs |e|:`의 루프 자리도 같다 | 취소 불가 · panic | 쓰기 검사가 자리를 다시 읽으려 호출 IR을 복제할 때(`sema_alias.cloneSlicePath`) 취소 정리를 옮기지 않아 취소 지점이 없는 호출이 되었다. 루프는 반복 대상의 호출 정리가 루프 표시보다 먼저 만들어져, 취소되면 표시를 끝내지 않고 원소를 해제해 panic했다 | 고침(복제 호출에 정리를 옮기고 그 자리의 지역 변수로 다시 만든다. 소비자 `@set_index`가 가질 오른쪽 값은 살아 있는 것으로 친다(`sema_call.semaPlacePadsBefore`, `Chunk.alias_pad_consumer`). 참조 · 전역 수신자처럼 검사 전에 이미 나간 호출의 피연산자는 살아 있지 않다(리뷰로 고침). 루프는 `_iterable`을 선언하기 직전에 정리를 다시 만든다(`sema_stmt`)) | 조사 에이전트 실행 확인 |
| N-248(2026-12-28, N-237 조사) | (닫음, 2026-12-28 규칙대로의 동작) `x := b[0] + mk(3)`에서 사용자 `@index_addr`가 `mk(3)`보다 뒤에 돈다. 사용자 코드를 부르는 자리 읽기가 소스 순서를 어긴다(`repro/n248_index_addr_order.cy`) | 평가 순서 | `str`의 `+`는 `b[0]`을 수신자로 받는 메서드이고, 원소 수신자의 자리는 인자 뒤에 찾는다(`project_eval_order.md`). 값으로 읽는 자리는 이미 소스 순서다. `op=`는 읽기와 쓰기에 두 번 찾는다(세 번째 `index`는 다음 줄 `print`) | 닫음(규칙 유지. 사용자 코드가 찾는 수신자만 제 차례에 찾는 시제품은 규칙이 갈려 버렸다. 매뉴얼에 예시를 더했다) | 조사 에이전트 실행 확인 |
| N-249(2026-12-28, N-237 조사) | (전부터 있음. 2026-12-28 고침) 전역에 사용자 `scope &T @index_addr`로 대입하면(`GB[0] = 'x'`) suspend 없이도 'Cannot change `GB[0]` while a call or a loop up the stack borrows `GB` ...'로 panic한다. 메서드 호출 · `+=`(`GL[mk(1)].append(..)`)와 지역 `^W` 필드 · 리스트 원소를 거친 자리(`p.b[k].s = ..`, `ws[0].b[k].s = ..`)도 같다(`repro/n249_global_index_addr_assign.cy`) | 정상 프로그램 panic | 빌림을 돌려주는 `scope` 호출의 수신자 표시(`_mark`)가 문장 끝까지 남고(`sema_alias.endCallMarks`), 그 문장의 쓰기 검사(`@borrow_check`)가 자기 표시를 만난다. `first(&GB).* = v`, 전역 · 지역 `^Box`의 `p[0] = v`도 같았다. 내장 `@index_addr`는 표시를 만들지 않고, 맵 탐색 표시는 `entry`로 건너뛰어 되었다 | 고침(표시 플래그 `own`: 쓰기 검사 바로 앞뒤로 `@borrow_own(id, true/false)`가 문장 자신의 scope 표시를 켜고 끈다(`sema_alias.pushCheck`, 주소와 크기는 먼저 숨은 지역에 담는다). 처음 커밋은 그 구간에서 `@index_addr`를 불러 해제된 메모리를 읽었고 리뷰로 고쳤다. 대입은 문장의 scope 표시 전부, 전역 take와 내장 배타 인자는 자리로 가는 길 위 호출의 표시만 뺀다. 스택 위 루프 · 호출, 다른 fiber, 오른쪽 · `@index_addr` 안에서 `GB`를 바꾸는 것은 여전히 panic. 오른쪽이 같은 전역에 쓰는 정상 프로그램(`GB[0] = memo(n - 1)`)은 표시가 자리 분석 때 만들어져 여전히 panic하고, trait 메서드가 돌려준 빌림을 통한 쓰기는 확인하지 않음. 인자 쪽 `@index_addr` 표시는 take의 경로 표시가 아니라서 `GI[1].xs.append(GI[1].xs[0])`는 여전히 거짓 panic한다) | 조사 에이전트 실행 확인 |
| N-250(2026-12-28, N-247 리뷰) | (전부터 있음. 2026-12-28 고침) 인덱스를 호출로 계산하는 사용자 `@index_addr` 자리에 대입하고(`b[sidx(0)].rs[1] = mkR(3)`, `b[sidx(0)].xs[1] = 'q%{1}'`) 그 `@index_addr` 안에서 fiber를 취소하면 오른쪽 값이 샌다(`repro/n250_cancel_computed_index_leak.cy`, R은 live +1, str은 `StrBuffer` 2개). 인덱스를 먼저 지역에 담으면(`i := sidx(0)`) 깨끗하다 | cancel 누수 | 인덱스를 계산하는 대입은 `sema_alias.holdWrittenSlice`가 인덱스와 오른쪽을 `_index` · `_val`에 담은 뒤 자리의 포인터를 `holdPointer`로 `_ref`에 담는다. 그 `@index_addr` 호출의 취소 정리는 자리를 분석하던 때의 것이라 `_val`이 없었다. 호출 인자로 넘기는 자리(`take(&b[idx(0)].rs, mkR(5))`, `move r`)도 같다: `holdScopeRef` · `markCallArgs`가 포인터를 인자보다 먼저 담는데, 정리에는 뒤 인자를 담은 `_seq` · 옮겨진 지역이 없었다. 구조체 필드 이동(`move w.a`)은 지역을 죽이지 않고 필드 상태만 꺼서, 다시 만든 정리에서 그 필드가 빠졌다(값 수신자 `b[0].rs[0] = move w.a`는 전부터, 참조 수신자는 처음 커밋의 회귀) | 고침(`holdPointer`가 남은 피연산자를 먼저 담고(`seqFlush`) 포인터를 담기 직전에 정리를 다시 만든다(`sema_call.semaPlacePadsBefore`). `markCallArgs`는 인자 전체를 소비자(`Chunk.alias_pad_consumer`)로 두어, 처음 커밋이 죽은 것으로 세던 `move r` 인자를 살아 있게 센다(리뷰로 고침. 필드 이동은 `Chunk.member_moves`에 IR로 기록하고, 소비자의 직접 피연산자이면 숨은 지역처럼 소비자 전까지 살아 있게 센다(`sema_call.RevivedMembers`, 재리뷰로 고침)) | 리뷰 에이전트 실행 확인 |
| N-251(2026-12-29, N-250 리뷰) | (전부터 있음. 2026-12-29 고침) `@copy` 없이 `@deinit`만 있는 비관리 타입을 리스트 리터럴에 넣으면(`^H{rs: {mkR(1)}}`) `@deinit`이 두 번 돈다. 리터럴 임시값의 destruct와 원소의 destruct(`repro/n251_literal_deinit_twice.cy`). N-246 전(`86a4c7c3^`)에도 같다 | 이중 hook | `core.cy` `init_lit`은 비관리 원소의 바이트를 옮기고 "컴파일러가 뒤에 destruct해도 비관리 원소에는 아무것도 돌지 않는다"고 가정했는데, 사용자 `@deinit`이 있으면 돈다(`sema_init.sema_call_init_span`은 복사할 수 있는 원소의 임시 `_vec`을 destruct한다) | 고침(내장 리스트 Slice · Buffer · ArrayStore · Array에 리터럴 전용 `-fn @lit_sequence`를 두어 바이트를 옮기고, 컴파일러는 그것을 불러 `_vec`을 죽은 것으로 둔다. 프로그램이 부르는 `@init_sequence`는 `@copy`로 복사한다. `@lit_*` 함수는 private으로 바꾸고 컴파일러는 `module.getCompilerSym`으로 찾는다. 큰 리터럴(`LargeLit`)의 Slice 밖 타입은 여전히 span을 복사한다. 빈 리터럴도 `@lit_sequence`를 불러, 복사하는 인스턴스는 프로그램이 부를 때만 만들어진다(리뷰)) | 리뷰 에이전트 실행 확인 |
| N-252(2026-12-29, N-250 재리뷰) | (전부터 있음. 2026-12-29 고침) 호출 인자로 옮긴 구조체 필드(`move w.a`)는 뒤 인자나 바깥 호출의 뒤 인자에서 fiber를 취소하면 샌다. `outer(move w.a, sidx(1))`, `outer(move w.a, take(&b[sidx(0)].rs, mkR(1)))`, `tk3(&b[sidx(0)].rs, move w.c, swrap(mkR(1)))`, `tki(&b[0].rs, move w.a, sidx(2))`. 지역 `move q`는 깨끗하다 | cancel 누수 | 원인: 옮긴 필드는 자리 인자로 다뤄져(`sema_func`의 인자 등록이 `isTempValue`만 값으로 봤다) 대기 피연산자에 오르지 않았다. 그래서 뒤 인자의 호출이 `semaCancelHoist`로 `_seq`에 붙잡지 못했고, 필드는 지역 상태에서 이미 비활성이라 정리가 소멸시키지 않았다 | 고침(`sema_move.isMovedMember`: `Chunk.member_moves`에 있는 소유 결과는 호출 결과처럼 `seqPush`한다. 뒤 인자의 호출이 `_seq`로 붙잡고 그 정리가 소멸시킨다. 뒤 인자의 `f()!`가 오류로 돌아갈 때의 누수(fiber와 무관)도 같이 고쳐졌다(리뷰). 구조체 · 리스트 리터럴의 원소는 전에도 깨끗했다. 시험 `concurrency/fiber_cancel_member_move`, 재현 `repro/n252_member_move_cancel_leak.cy`) | 리뷰 에이전트 실행 확인(`/private/tmp` 시나리오) |
| N-253(2026-12-29, N-250 재리뷰) | (전부터 있음. 2026-12-29 고침) 옮긴 필드의 필드를 읽으면(`x := (move w.a).n`) 옮긴 값이 destruct되지 않는다. fiber와 무관하다(`repro/n253_moved_member_read_leak.cy`, live 1) | 누수 | 원인: 필드 이동의 결과가 자리(`addressable`)로 남아, 필드 접근(`sema_access.semaField`)이 그것을 지역 안에서 그대로 읽었다. 필드는 지역 상태에서 이미 비활성이라 아무도 소멸시키지 않았다. 지역 이동(`initOwned`)이나 호출 결과는 자리가 아니라 `semaManage`가 임시에 옮기고 소멸시킨다 | 고침(`sema_move`의 필드 이동이 `res.addressable = false`를 둔다. 언랩 · 빌림 · 보간 · 비교에서도 샜고 `str` · 리스트 필드는 힙이 남았다. N-252의 `isMovedMember`는 이제 `isTempValue`가 덮어 지웠다. 시험 `memory/move_member_value`). 리뷰: `@copy` 없이 `@deinit`만 있는 부분을 꺼내는 `(move w.nc).r` · `(move v.d).!r` · `switch (move v.d)`는 전에 우연히 깨끗했고 이제 `@deinit`이 두 번 돈다. 호출 결과 `mkN(1).r`과 같은 길이며 뿌리는 N-260이다) | 리뷰 에이전트 실행 확인 |
| N-254(2026-12-29, N-250 재리뷰) | (전부터 있음. 2026-12-29 고침) 인덱스나 뒤 인자 안의 필드 이동이 거짓 컴파일 오류를 낸다: `b[sidx(0)].rs[(move w.b).n - 6] = smkR(1)`, `takeb3(&b[sidx(0)].rs, move w.a, (move w.b).n == 6)` → 'This member was moved and is no longer alive.' 문장 수준 `y := (move w.b).n + sidx(1)`, `o3(move w2.a, (move w2.b).n, sidx(1))`도 같다(N-252 리뷰) | 거짓 거절 | 원인(N-253 리뷰): 필드 이동 결과에 `check_struct_field_access`가 남아, 같은 지역에서 앞서 필드 이동이 있으면 뒤의 `(move w.b).n`은 `check_struct_access_path`가, `&(move w.b)`는 `checkPartialMoveWhole`이 방금 꺼진 상태를 보고 거절한다. 인덱스나 뒤 인자에 한정되지 않는다(`x := move w.a` 다음 문장의 `y := (move w.b).n`도). 리뷰가 찾은 한 줄 수정: 필드 이동 분기에서 `res.check_struct_field_access = false`. 2026-12-29: 그 한 줄로 고쳤다. 그 뒤 `move o.inner`(`move o.inner.s` 뒤)가 통과하면서 옮긴 부분을 다시 소멸시키는 것이 드러나(수정 전에도 `y := move o.inner`는 live -1) 멤버 이동에도 `checkPartialMoveWhole`을 더했다 | 닫힘 | 리뷰 에이전트 실행 확인 |
| N-255(2026-12-29, N-251 리뷰) | (전부터 있음. 2026-12-29 N-260으로 닫힘) `@copy` 없이 `@deinit`만 있는 값을 맵 리터럴에 넣으면 `@deinit`이 세 번 돈다(`Map[str, R]{'a': R{n: 1}}`, 두 번은 리터럴 문장에서). N-251과 같은 종류가 `@init_record`에 남았다(`repro/n255_map_literal_deinit_thrice.cy`) | 이중 hook | N-260: 그런 타입은 `Copyable`이 아니어서 맵에 담을 수 없다(컴파일 오류). `@copy`를 주면 복사와 소멸 수가 맞는다 | 닫힘 | 실행 확인 |
| N-256(2026-12-29, N-251 리뷰) | (전부터 있음. 2026-12-29 N-260으로 닫힘) `@copy` 없이 `@deinit`만 있는 원소를 값으로 잡는 루프(`for xs |r|:`)는 반복마다 `@deinit`을 두 번 돌린다(`repro/n256_for_value_deinit_twice.cy`) | 이중 hook | N-260: 그런 원소는 `[]T`에 담을 수 없다(컴파일 오류). `@copy`가 있으면 반복마다 복사와 소멸 수가 맞는다 | 닫힘 | 실행 확인 |
| N-257(2026-12-28, 네트워크 조사) | (전부터 있음. 2026-12-29 고침) `spawn` 스레드가 panic하면 그 스레드가 가진 `net.Conn`의 소켓이 닫히지 않는다. 상대는 EOF를 받지 못하고 시간 제한까지 기다린다 | 자원 누수 | panic은 `@deinit`을 부르지 않는다. `os.File`은 `_fd_guard`로 정리를 등록하지만 `net`은 쓰지 않는다. `Listener` · `UdpSocket`도 같았다 | 고침(`net.cy`의 소켓 값은 모두 `new_conn` · `new_listener` · `new_udp`나 `@send`가 만들고, 거기서 `os._socket_guard`로 닫는 cleanup을 등록한다. Windows는 `closesocket`이라 `_fd_guard`와 따로 둔다. 시험 `modules/net_thread_panic`) | 실행 확인, `repro/n257_conn_panic_leak.cy` |
| N-258(2026-12-29, N-125 작업) | (전부터 있음, 2026-12-29 고침) `Scope.spawn`(`s.spawn(f, {move d})`)에 `@deinit`이 있는 `NoCopy` 인자(`net.Conn` 포함)를 주면 'Cannot copy `D`: the type implements `NoCopy`.'로 컴파일되지 않는다. `@deinit`이 없는 `NoCopy`나 그냥 `spawn`은 된다(`repro/n258_scope_spawn_nocopy_deinit.cy`) | 컴파일 거절 | 미조사. `@scope_thread_entry`가 `s.start(@scope_thread_body[Sig], {func, state, out, move args})`를 특수화하는 중에 인자 튜플을 복사하려 한다 | 고침(안쪽 함수 `@scope_thread_body` · `@scope_thread_call`이 인자 튜플을 `sink`로 받고, `@call`이 튜플 안의 `FnTuple`을 옮긴다. 시험 `concurrency/scope_spawn_nocopy`) | 실행 확인 |
| N-259(2026-12-29, N-125 재리뷰) | (전부터 있음, 2026-12-29 고침) spawn 스레드의 panic 중 정적 문구인 것(0으로 나누기, fiber의 no-suspend panic)은 `outcome()`과 `await`에 'Spawned thread did not finish.'로만 온다. 원인 문구와 trace가 보이지 않는다. `panic('x')`와 인덱스 범위 panic은 문구가 온다(`repro/n259_thread_static_panic_msg.cy`) | 진단 | 미조사. `worker.zig` `run_task`가 `thread.panic_msg()`로 문구를 받는데 `PANIC_STATIC_MSG` 꼴은 빠지는 것으로 보인다. 스레드에서 도는 네트워크 핸들러의 진단에 걸린다 | 고침(`Thread.panic_text`가 정적 문구와 `OutOfMemory`도 준다. 결과의 `@deinit`이 낸 panic도 같다. 시험 `concurrency/spawn_static_panic_msg`) | 리뷰 에이전트 실행 확인 |
| N-260(2026-12-29, N-253 리뷰) | (전부터 있음. 2026-12-29 고침) `@copy` 없이 `@deinit`만 있는 타입의 값을 복사하면 바이트로 복사되고 두 값이 모두 소멸된다: `z := x`, `z := x.r`, `z := N{...}.r`, `(move w.nc).r`가 모두 `@deinit`을 두 번 돌린다(`repro/n260_deinit_without_copy_copied.cy`). N-251 리뷰 노트의 사용자 `@init_sequence`, N-255(맵 리터럴), N-256(값 루프)도 같은 뿌리로 보인다 | 이중 hook | 복사(`sema_expr.sema_copy`)가 `@copy` 없는 관리 타입을 비트 복사로 본다. 사용자 결정으로 `NoCopy`처럼 다룬다: `sema_type.resolve_type_info`가 core 밖 타입의 `@deinit` + `@copy` 없음을 `no_copy`로 표시한다. 지역은 옮겨지고, 옮길 수 없는 복사 · `[]T` · 맵은 원인 타입을 적은 컴파일 오류다 | 닫힘 | 실행 확인 |
| N-261(2026-12-29, N-253 리뷰) | (전부터 있음. 2026-12-29 고침) `@deinit`이나 관리 필드가 있는 임시의 필드에 대입하면 컴파일되고 아무 효과가 없다: `mkR(1).n = 4`, `(move w.a).n = 3`. 관리 필드가 없는 구조체는 'Cannot assign to a field of a temporary value. Assign the value to a variable first.'다(`repro/n261_assign_temp_field_managed.cy`) | 구멍 | 관리 타입 임시는 숨은 지역에 담겨 자리가 되어 `sema_assign.zig` 약 313행의 검사를 지난다. 고침: 대입 대상이 참조를 거치지 않고 임시 수명의 숨은 지역(필드 · choice 페이로드 · 고정 배열 원소의 사슬. 고정 배열 원소를 거친 쓰기 `mkArr()[0].n = 4`는 평범한 구조체에서도 샜다)에 닿으면 거절한다(`sema_assign.isTempPart`) | 닫힘 | 실행 확인 |
| N-262(2026-12-29, N-260 리뷰) | (전부터 있음. 2026-12-29 고침) 페이로드 없는 enum에 `@deinit`을 선언하면 컴파일러가 'TODO: E'로 죽는다(`sema_local.semaDestructLocal`, `repro/n262_enum_deinit_crash.cy`). `cunion`의 `@deinit`은 한 번도 돌지 않는다. 같은 리뷰의 기록: `fn (&R) ==(o R)`처럼 값을 받는 `==`는 `NoCopy` 오른쪽 피연산자를 옮긴다(`<`는 선언에서 막는다). `with Copyable`이라 적고 `@deinit`만 둔 타입은 조용히 `NoCopy`가 된다 | 컴파일러 crash | 페이로드 없는 enum과 `cunion`은 값이 비트로 복사되고 소멸되지 않는데 hook 선언을 막지 않았다. 고침: 선언에서 `@deinit` · `@copy`를 거절한다(`sema_type.checkNoValueHooks`). `==` 값 피연산자와 `with Copyable` 기록은 남은 메모 | 닫힘 | 실행 확인 |
| N-263(2026-12-29, `serve_parallel` 구현) | (2026-12-29 고침) `sink` 파라미터의 타입이 `!`로 시작하면(`fn a(sink x !int)`) 'Expected a parameter name.'으로 파싱되지 않는다(`repro/n263_sink_result_param.cy`). `scope` · `const`도 같았다. `sink`를 빼면 되었다 | 거짓 거절 | `parseFuncParam`이 수식어 뒤의 이름을 `parseTermExpr`로 읽어 `x !int`의 `!`가 이름에 붙는 후위 연산자가 되었다(`?`는 띄어 쓰면 붙지 않아 문제없었다). 고침: 수식어 뒤에서도 스페이스가 따르는 이름은 수식어 없는 경우처럼 이름으로 끊는다(`parseParamNameAfterModifier`). 시험 `functions/param_modifier_result_type.cy` | 닫힘 | 실행 확인 |
| N-264(2026-12-29, N-262 리뷰) | (전부터 있음. 2026-12-29 고침) 페이로드가 메모리를 갖지 않는 choice(`type Slot enum: case id int; case none`)의 `@deinit` · `@copy`가 돌지 않는다. 메모리를 갖는 choice도 `@copy`는 무시된다(`repro/n264_choice_plain_payload_hooks.cy`) | 조용한 무시 | `resolve_choice_type`이 `managed`를 페이로드로만 정했고, core의 `@copy` 템플릿 choice 분기가 `@copy` 선언을 보지 않았다. 고침: 둘 다 구조체처럼 | 닫힘 | 실행 확인 |
| N-265(2026-12-29, N-263 리뷰) | (전부터 있음. 2026-12-29 고침) 람다가 파라미터의 `sink`를 함수 타입에서 뺀다. `var h fn(sink ?int) -> int = fn(sink x ?int) => 1`이 'Expected type `fn(sink ?int) -> int`, found `fn(?int) -> int`.'로 거절된다(`repro/n265_lambda_sink_param_type.cy`). 블록 형태 람다를 `sink` 파라미터가 있는 함수 타입의 인자로 넘겨도 같다. 함수 선언은 `sink`를 지킨다. 타입을 추론하는 `f := fn(sink x !int) -> int:`는 통과한다 | 거짓 거절 | `sema_resolve.pushLambdaFuncParams`가 파라미터를 `sink` 없이(`FuncParam.init`) 쌓았다. 그래서 `sink` 람다에 넘긴 지역 변수는 옮겨지지 않고 복사되었다. 고침: `init2(type_, param.sink_param)`. 시험 `functions/lambda_sink_param.cy` · `lambda_sink_param_moved_error.cy` · `lambda_sink_param_mismatch_error.cy` | 닫힘 | 실행 확인 |
| N-266(2026-12-29, N-265 확인) | (전부터 있음. 2026-12-29 고침) `Func[...]` 파라미터가 있는 람다를 람다 인자로 부르면 컴파일러가 'Expected resolved type Func.'로 panic했다(`h := fn(k Func[fn(int) -> int]) -> int: ...` 뒤 `h(\|n\| n)`, `repro/n266_lambda_func_param_panic.cy`). 릴리스 빌드(0.5.17 build-917)는 panic 대신 'Memory leak: ... `Func` x1.'로 끝났다. 같은 원인으로 `fn(k Wrap[int]) => k.x`가 'Field `x` does not exist in `Wrap[int]`.'로 거절되었다. 람다를 선언만 하거나 함수 선언에 같은 파라미터를 두면 괜찮았다 | 컴파일러 panic · 누수 · 거짓 거절 | `sema_resolve.pushLambdaFuncParams`가 파라미터 타입을 `cte.eval_type2(c, false, ..)`로 읽어, 람다 파라미터에서 처음 이름이 나온 템플릿 인스턴스가 resolve되지 않았다. 인자를 넘길 때 `semaManage`의 `isManaged`가 panic했다. 고침: 지역 변수 타입처럼 `true`로 읽는다. 시험 `functions/lambda_func_param.cy` | 닫힘 | 실행 확인 |
| N-267(2026-12-29, `http_server` 리뷰) | (전부터 있음. 2026-12-29 고침) 65,536바이트 이상의 panic 문구가 잘린 길이로 읽히고 그 길이로 해제된다. `(spawn f(70000)).outcome()`에서 `f`가 `panic('P'.repeat(n))`을 하면 Debug의 할당자가 'free of invalid memory'로 프로세스를 끝냈다. 정확히 65,536바이트면 문구가 비고 메모리가 샌다. `serve_parallel`의 핸들러가 요청 내용을 문구에 넣으면 원격에서 일으킬 수 있었다 | 프로세스 종료 · 메모리 손상 | `panic_payload`가 주소 48비트와 길이 16비트를 한 워드에 담았다. 고침: 길이를 `panic_len` 필드에 따로 둔다(`vm.h`, `thread.zig` `setPanicMsg` · `setPanicStaticMsg`). 시험 `concurrency/spawn_long_panic_msg.cy` | 닫힘 | 실행 확인(Debug) |
| N-268(2026-12-29, `http_server` 리뷰) | (전부터 있음. 2026-12-29 고침) fiber가 `Conn.read`로 기다리는 소켓을 다른 fiber가 닫고 바로 `accept`하면, 새 연결이 같은 fd 번호를 받고 기다리던 fiber가 그 데이터를 가져간다. `write` · `Listener.accept`도 같다. `UdpSocket`은 기다린 뒤 필드를 다시 읽어 괜찮았다 | 연결 사이에 데이터가 섞임 | `sock_recv` · `sock_send` · `sock_accept`가 번호를 값으로 받아 기다린 뒤에도 그대로 썼다. 고침: 핸들의 필드를 빌려 받고 기다린 뒤 다시 본다(`net.check_open`). `wakeFd`에서 표시하는 것으로는 이미 준비되어 깨어났지만 아직 돌지 않은 fiber를 놓친다. 시험 `modules/net_fiber.cy` | 닫힘 | 실행 확인(macOS) |
| N-269(2026-12-29, std 모듈 문서) | (2026-12-29 고침) macOS에서 `os.file_info(p)!.mode`가 일반 파일에 음수다. `0o100644`인 파일에서 `mode.fmt(.oct)`가 `-77134`다. `&& 0o777`로 가린 권한 비트는 맞다 | 조용한 오답 | `libc.macos.cy`가 `mode`를 `i16`으로 선언하고 `os.macos.cy`의 `i32(cstat.mode)`가 부호를 늘린다 | 고침(`libc.macos.cy`의 `Stat.mode`와 `IF*` 상수를 `r16`으로. 시험 `modules/os_files.cy`) | 실행 확인(macOS, 0.5.17-DEV) |
| N-270(2026-12-29, std 모듈 문서) | (2026-12-29 고침) `test.eq_near(1.0, math.nan)`이 통과한다. 한쪽이 NaN이면 어떤 값과도 같다고 본다 | 조용한 오답(시험) | `test.cy`의 `(exp - act).abs() >= epsilon`이 NaN에서 거짓이다 | 고침(`test.cy`의 `eq_near`가 같은 값이면 통과하고, 아니면 `!(diff < epsilon)`으로 실패한다. NaN은 어떤 값과도, NaN과도 가깝지 않다. 시험 `modules/test.cy`, `modules/test_eq_near_nan_panic.cy`) | 실행 확인(macOS, 0.5.17-DEV) |
| N-271(2026-12-29, std 모듈 문서) | (2026-12-29 고침) 스크립트가 부른 `cli.repl()`의 `.doc`과 `cli.repl_doc(...)`이 'The manual is not available here.'를 낸다. `repl_doc`의 doc comment는 `cyber doc`이 내는 것을 낸다고 적는다 | 문서와 동작 불일치 | `cli.doc_hook`은 `main.zig`의 REPL만 정한다 | 고침(`main.zig`가 시작할 때 `cli.doc_hook`을 정한다. 시험은 `src/tools/verify.sh` 15단계의 `src/test/stdin/repl_doc.cy`) | 실행 확인(macOS, 0.5.17-DEV) |
| N-272(2026-12-29, N-244 작업의 리뷰) | (전부터 있음. 2026-12-29 고침) 컴파일 시간 호출은 오버로드의 모호성 검사를 받지 않는다. `fn p(a float)` · `fn p(a ?int)`에서 런타임 `p(1)`은 'The call is ambiguous: ...'인데 `const E = p(1)`은 리터럴 순서로 `?int` 후보(2)를 고른다 | 오버로드 선택 · 조용한 오동작 | `matchFuncSymAll`이 `req_value`면 `checkAmbiguousCall`을 부르지 않는다. 런타임과 같은 검사를 컴파일 시간 매칭(`matchOverloadedFuncCt`)으로 돌려야 한다(추정) | 고침(`checkAmbiguousCtCall`: 후보마다 `matchFuncSigCt`로 맞춰 보고 평가한 인자는 버린다. 판정은 런타임과 같은 `reportIfAmbiguous`. 정확 일치 단계처럼 후보를 차례로 resolve하고, 정확히 맞는 후보가 나온 뒤에는 아직 resolve되지 않은 후보를 빼서 `const RN = r('x')`와 `fn r(a ?[RN]int)`가 계속 된다. 호출이 든 인자는 검사가 그 호출을 한 번 더 실행하게 되므로 검사하지 않는다. 깨지는 변경: `const E = p(1)`, `??str`가 먼저인 `g('x')`. 재현 `docs/study/repro/n272_ct_call_ambiguous.cy`) | 리뷰 실행 확인 |
| N-273(2026-12-29, N-272 작업의 리뷰) | (열림, N-272의 남은 구멍) top-level `const`의 컴파일 시간 호출은 정확히 맞는 후보 뒤의 아직 resolve되지 않은 후보를 모호성 검사에서 뺀다. 그래서 결과가 다른 곳의 사용에 따라 바뀐다. `fn tag(x ?str)` · `fn tag(x ?int)`에서 `const T = tag(none)`은 1인데, 앞에 `const U = tag(?int(3))`이 있으면 'The call is ambiguous: ...'다. 함수 본문의 `const`는 늘 오류다 | 오버로드 선택 · 순서에 따른 결과 | 뒤 후보의 매개변수가 계산 중인 상수를 쓸 수 있어(`const RN = r('x')`와 `fn r(a ?[RN]int)`, `meta/ct_overload_option.cy`) resolve하지 않는다. 순환일 때만 빼려면 resolve 실패를 되돌릴 수 있어야 한다(추정) | 열림 | 리뷰 실행 확인 |
| N-274(2026-12-29, N-272 작업의 리뷰) | (전부터 있음. 2026-12-30 고침) 컴파일 시간 오버로드 호출이 호출 인자를 후보마다 다시 평가해, 그 호출의 부작용이 여러 번 일어난다. `fn h(a float)` · `fn h(a int)` 순서에서 `bump(&&n)`이 `n`을 1 늘리고 그 값을 내면, `n := 0`, `x := h(bump(&&n))`, `n * 100 + x`를 돌려주는 `w()`가 런타임에는 101인데 `const W = w()`는 202다 | 컴파일 시간 평가 · 조용한 오동작 | `matchFuncSymAll`의 컴파일 시간 경로(`matchOverloadedFuncCt` → `matchFuncSigCt` → `matchArgCt`)가 후보마다 인자를 평가하고, 맞지 않은 후보의 평가를 되돌리지 않는다. 런타임 `checkAmbiguousCallArgs`처럼 호출 인자를 한 번 평가해 값으로 넘기면 될 것으로 추정 | 고침(`ctOnceArgs`: 직접 호출 인자(괄호 포함)를 `.ct_once` 인자로 넘기고, 템플릿이 아닌 첫 후보가 `matchPreArgCt`에서 타깃 없이 한 번 평가해 저장한다. 다른 후보는 `cte.evalFitNumber`로 맞추고, 정확 일치 단계에서는 `ct_exact_arg`로 감싸기 · 수 변환을 막는다. `Code` 매개변수는 식을 그대로 받는다. 타깃 없이 평가되지 않으면 후보마다 전처럼 평가한다. 남은 형태는 N-275. 시험 `meta/ct_overload_call_arg_once.cy`, `meta/ct_overload_call_arg_ambiguous_error.cy`) | 리뷰 실행 확인 |
| N-275(2026-12-30, N-274 작업의 리뷰) | (전부터 있음. 2026-12-31 고침) N-274의 남은 형태. 컴파일 시간 오버로드 호출에서 더 큰 인자 안의 호출(`h(bump(&&n) + 0)`, `h(-bump(&&n))`, `h(P{x: bump(&&n)})`)과, 템플릿 후보가 받는 호출 인자(`fn t(a str)` · `fn t(a %T)`에 `t(bump(&&n))`)는 후보마다 다시 평가된다. `fn h(a float)` · `fn h(a int)`에서 `h(bump(&&n) + 0)`을 쓰는 `w()`가 런타임 101, `const W = w()`는 202 | 컴파일 시간 평가 · 조용한 오동작 | 미리 평가하는 것은 직접 호출 인자뿐이다(`ctOnceArgs`). 템플릿 후보는 인자에서 추론하므로 식이 필요하다. 인자 전체를 한 번 평가해 값으로 넘기고, 추론에는 그 값의 타입을 쓰는 방법을 검토. 템플릿 후보가 뒤에 오면 앞 후보가 평가한 step도 남아 두 번 센다(`fn u(a %T)` · `fn u(a str)`에서 `u(spin(600000))`이 step 한도에 걸린다. 전에는 통과) 고침: `isCtOnceArg`가 인자를 훑어(`onceArgForm`) 호출을 품고 타깃에 매이지 않는 꼴(호출 · 괄호 · 단항 · `as` · 접근 · `.?` · 이항 · 인덱스 · 타입 있는 `P{...}`)이면 `.ct_once`로 넘긴다. `{...}` · 람다 · `none` · 문자열 템플릿은 예전처럼 후보마다 맞춘다. 템플릿 후보(`matchTemplateArgCt`)와 `tryNarrower`도 그 값을 쓰고, 추론은 값의 타입으로 한다. 리뷰에서 타깃 없는 `as`(`hf(as n3())`)를 `.target`으로 돌렸고, 타입 있는 리터럴 안의 `{...}` 필드는 필드 타입을 따르니 넓혔다. 넓힌 인자는 직접 호출 인자처럼 값으로 모호성을 본다(`p(n() + 1)`이 모호성 오류, 런타임과 갈리는 것은 N-310). 남은 것: `none` · `.a` · 문자열 템플릿 · 타깃 없는 `as`가 섞인 인자, 맞는 후보가 없을 때 다시 맞추는 오류 경로(`rematch`) | 고침(2026-12-31, 시험 `meta/ct_overload_call_arg_once.cy`의 `wide`, `meta/ct_overload_call_arg_wide_ambiguous_error.cy`) | 리뷰 실행 확인 |
| N-276(2026-12-30, N-274 작업의 리뷰) | (전부터 있음. 2026-12-30 고침) `fn k(x EvalStr)` · `fn k(x int)`에서 `const C = k('ab')`가 Debug에서 'panic: Double free', ReleaseSafe에서 'panic: integer overflow'로 죽는다. 호출 인자가 없어도 재현된다 | 컴파일 시간 평가 · 메모리 | `sema_func.matchOverloadedFuncCt`가 `cte.evalCall` 뒤 참조형 인자(`isObjectLike`, 컴파일 시간에 닿는 것은 `EvalStr` · `EvalBuffer`)를 해제했다. 인자는 callee가 가진다: 본문의 매개변수(`setCtParam`)와 host 함수(`EvalStr_len` 등)가 해제한다. 오버로드가 아닌 호출은 해제하지 않는다 | 고침(오버로드 경로도 스택만 되돌린다. `cte.evalFunc`는 바인딩 전에 실패하면(`pushInlineEvalFuncContext`의 깊이 한도) 남은 인자를 해제한다. 전에는 오버로드가 아닌 호출에서도 한 블록이 샜다. 남은 구멍: host 함수의 '`x` cannot run at compile time.'은 인자를 해제하지 않는다(참조형으로 닿는 입력은 못 만듦). 시험 `meta/ct_overload_eval_str_arg.cy`, `ct_overload_eval_str_arg_error.cy`, `ct_eval_str_arg_deep_error.cy`) | 리뷰 실행 확인 |
| N-277(2026-12-30, N-274 작업의 리뷰) | (전부터 있음, 열림) 컴파일 시간 오버로드 호출에서 `if` 식 인자가 런타임과 다른 후보를 고른다. `fn h(a float)` · `fn h(a int)`에서 `h(if (true) bump(&&n) else 0)`을 쓰는 `w()`가 런타임 101(int), `const W = w()`는 99(float) | 컴파일 시간 평가 · 오버로드 | 런타임은 정적 규칙이다: 첫 가지의 타입이 정확히 맞아야 하고 다른 가지는 그 타입에 들어가면 된다. 컴파일 시간 정확 일치 단계는 인자 노드(`if` 식)만 수 변환 · 감싸기를 막고(`ct_exact_arg`), 가지는 `evalTarget(branch, target)`으로 맞춘다. 고른 가지에 막음을 넘기는 수정은 두 가지의 타입이 섞이면 반대로 틀려(`k(if (false) none else n())`가 10에서 20) 되돌렸다. 고르지 않은 가지의 정적 타입(sema)이 있어야 런타임과 같게 고를 수 있다. 고른 가지가 리터럴인 `h(if (false) n() else 0)`(런타임 1, ct -1), `g(if (true) n() else 1.5)`(런타임 200, ct 100)도 같은 뿌리다 | 열림 | 리뷰 실행 확인 |
| N-278(2026-12-30, N-197 작업의 리뷰) | (전부터 있음. 2026-12-30 고침) 자기를 참조하는 템플릿 타입 별칭이 컴파일러를 죽인다. `type L[K Any] = ?^L[K]`와 `var x L[int] = none`은 Debug에서 'panic: switch on corrupt value', ReleaseSafe에서 segfault다. 서로 참조하는 `type A[K Any] = B[K]` · `type B[K Any] = A[K]`도 segfault다. 타입 아래의 형태(`type P::L[K Any] = ?^P.L[K]`)도 N-197 뒤로 같은 곳에 닿는다 | 컴파일러 크래시 | `template.expand_template2`가 캐시에서 아직 풀고 있는 별칭 인스턴스를 그대로 돌려주어, 호출자가 정해지지 않은 대상을 읽었다 | 고침(캐시에서 풀리지 않은 별칭 인스턴스를 찾으면 'The type alias is used before its target is known: ...'를 보고한다. 별칭이 막 만들어지면 바로 풀고 실패한 것은 `failed`이므로, 풀리지 않은 것은 지금 풀고 있는 것이다. 템플릿이 아닌 `type A = ?^A`는 전처럼 'The declarations use each other too deeply. ...'. 시험 `types/type_alias_template_self_error.cy`, `type_alias_template_mutual_error.cy`, `type_alias_template_value_cycle_error.cy`, `type_alias_template_field_error.cy`, `type_alias_template_recursive.cy`. 필드가 별칭을 쓰는 정상 형태는 N-279) | 리뷰 실행 확인(`repro/n278_self_ref_template_alias.cy`) |
| N-279(2026-12-30, N-278 작업) | (전부터 있음, 열림) 템플릿 별칭의 대상이 만드는 타입의 필드가 그 별칭을 쓰면 컴파일되지 않는다. `type Node[K Any]:`의 `next L[K]`와 `type L[K Any] = ?^Node[K]`를 함수 본문에서 쓰면 'The type alias is used before its target is known: ...'다(전에는 컴파일러가 죽었다, N-278). 템플릿이 아닌 `type L = ^Node`와 `next ?L`은 된다. 필드에 대상 타입(`next ?^Node[K]`)을 쓰면 된다 | 맞는 프로그램 거절 | 함수 본문에서 `L[int]`를 펼치면 대상이 만든 `Node[int]`를 바로 풀고(`expand_template2`의 `resolve_new_types`), 그 필드가 아직 풀리는 중인 `L[int]`를 찾는다. 대상을 평가하는 동안 새 인스턴스를 풀지 않고 별칭이 풀린 뒤 푸는 방법(`Compiler.alias_targets`)을 시도했지만, 대상 안의 컴파일 시간 호출(`[type.size(Box[K])]K`), 대상이 읽는 `const`의 타입 표기, 같은 대상에서 먼저 캐시된 인스턴스(`[C]Box[i16]`와 `const C = type.size(Box[i16])`)가 풀리지 않은 타입을 읽어 틀린 크기 · panic이 났다. 리뷰 네 번 뒤 되돌렸다. 풀리는 중인 별칭은 대상의 핸들만 미리 정할 수 있으면(포인터 · option 뒤) 되도록 하는 쪽을 검토 | 열림 | 실행 확인(`types/type_alias_template_field_error.cy`) |
| N-280(2026-12-30, N-278 작업의 리뷰) | (전부터 있음. 2026-12-30 고침) Debug 빌드에서 `const T type = int`가 'panic: Expected resolved type type.'로 죽는다. ReleaseSafe는 'A constant cannot have the type `type`.' 오류다 | 컴파일러 크래시(Debug) | `sema_resolve.resolveConst`가 `cte.eval_type2` 뒤 풀리지 않은 타입으로 `isConstEligible`(→ `isManaged`)을 불렀다. `type`은 처음 쓰일 때까지 풀리지 않는다 | 고침(`isConstEligible` 전에 `ensure_resolved_type`. 타입 선언보다 앞선 typed const(`const A Box`, `[2]Box`, `?Box`, choice)의 같은 Debug panic도 함께 닫힌다. `type` 타입 상수는 타입 별칭을 안내한다(네임스페이스면 `type Box::T`, 본문 · 템플릿 네임스페이스면 안내 없음). 시험 `vars/const_type_type_error.cy`, `const_type_type_ns_error.cy`, `const_type_type_local_error.cy`, `const_typed_before_type.cy`, `const_typed_self_cycle_error.cy`. 따로 본 기존 구멍: `type Box[]::U = int`는 위치 없는 'Error: TODO') | 리뷰 실행 확인 |
| N-281(2026-12-30, N-278 작업의 리뷰) | (전부터 있음. 2026-12-30 고침) 컴파일 시간에 `i16` · `r16` 값을 담은 struct · 배열을 만들면 컴파일러가 죽는다. type const 본문의 `q := [2]Box[T]{...}`, 함수 본문의 `Box[i16]{a: 1}`, `const V = [_]i16{1, -2, 3}`이 'panic: Unsupported: Int .int'다. `error` · `symbol` 필드는 'Unsupported: error .raw'다 | 컴파일러 크래시 | `heap_value.copyValueTo`에 `i16` · `r16` 분기와 `.raw` 종류(`error`, `symbol`) 분기가 없었다. 값을 만드는 순간 죽는다(`evalInitStruct`, `initVector`) | 고침(2바이트 복사 분기와 `.raw`의 크기만큼 복사를 더했다. 리뷰가 찾은 같은 종류: `writeValue`(`meta.log`)가 `i16` · `r8` · `r16` · `r32` · `r64`를 타입 이름으로 찍고 `i8`의 음수를 253처럼 찍던 것을 `print`의 형식으로, `unbox2`에 16비트 분기. 정렬은 리뷰가 확인했다(필드 오프셋 · 원소 크기 · option `+8`). 시험 `meta/ct_struct_i16_field.cy`, `ct_struct_raw_field.cy`, `log.cy`. 따로 본 기존 제약은 N-283) | 리뷰 실행 확인 |
| N-282(2026-12-30, N-277 작업의 리뷰) | (전부터 있음. 2026-12-30 고침) 런타임 오버로드 호출에서 `x := 5`, `h(-x)`가 먼저 선언된 `fn h(a float)`를 고른다. `h(x)` · `h(0 - x)`는 `fn h(a int)`다 | 오버로드 · 조용한 오동작 | `sema_expr.semaUnExpr`의 `-`가 피연산자를 언제나 `fit_target = true`로 분석해, 정확 일치 단계(`fit_target = false`)에서도 `int`를 `float`로 바꿨다 | 고침(오버로드 인자의 정확 일치 단계(`return_infer_error`이고 `fit_target`이 아님)에서만 피연산자를 타깃에 맞추지 않는다. 다른 hint 자리(`var i int = -x32 * 1000000000`)는 그대로 넓힌다. `-`가 없는 `byte`는 전처럼 타깃 수로 바꾼 뒤 부호를 바꾼다. 단항식을 `isProbeSafeArg` · `isCtProbeSafeArg`에 넣어 모호성 검사도 피연산자와 같다. 이중 부정 `- -x`는 안쪽 `-`에도 정확 일치 단계를 넘긴다. 남은 형태: `fn q(a ?float)` · `fn q(a ?int)`의 `q(-x)`는 '?float'(`q(x)`는 '?int'), `h(-(if (c) y else 2))`는 float, `p(-n())`는 모호성 검사 없이 첫 후보, 이항식 왼쪽의 `k(-x32 * 2)`는 'int'(`k(x32 * 2)`는 'i32', ct는 'i32'), ct의 `h(-yb)`(`byte`)는 '`byte.-` is reserved' 오류인데 런타임은 float, `fn s(a str)` · `fn s(a int)`의 `s(-xb)`는 같은 오류로 다음 후보를 보지 않는다(전부터 있음). 시험 `functions/call_overload_neg_arg.cy`, `call_overload_neg_arg_ambiguous_error.cy`) | 리뷰 실행 확인 |
| N-283(2026-12-30, N-281 작업) | (전부터 있음. 2026-12-30 고침) 컴파일 시간에 `?T` 타깃의 수 리터럴은 `T`가 `int`일 때만 맞는다. `type P: z ?i32`의 `P{z: 5}`가 함수 본문을 컴파일 시간에 돌릴 때(`const A = f()`) 'Expected type `?i32`, found `int`.'다. 런타임은 된다. `?i8` · `?i16` · `?byte` · `?r16` · `?f32` · `?float`도 같고, 함수 본문이 아니어도(`const B = P{z: 5}`, 컴파일 시간 지역 `var a ?i32 = 5`) 난다. 또 컴파일 시간 `?T` 값 비교(`p.z == none`)는 'Unsupported ?int.'다. 런타임도 `var g ?f32 = 1.5`가 'Expected type `?f32`, found `float`.'였다 | 컴파일 시간 평가 | `cte`의 `.decLit` 등이 `evalSignedLiteral(target_t)`에 option 타깃을 그대로 넘겨 `int`로 떨어지고, `evalFitTarget`의 option 분기는 수 변환을 하지 않는다. `evalCompare`에 option 분기가 없다. 런타임 `sema_expr`의 `.floatLit`도 option 타깃을 풀지 않았다 | 고침(컴파일 시간 수 리터럴(`floatLit` · `hexLit` · `octLit` · `dec_u` · `decLit` · `-<decLit>`)과 런타임 `floatLit`이 `unaryOperandTarget`으로 `?T` · `!T`를 푼다. `evalCompare`에 option 분기(둘 다 `none`이거나 payload가 같음)와 `str` 분기. 런타임 오버로드 변화: `fn j(a ?f32)` · `fn j(a ?float)`의 `j(1.5)`가 `?f32`. 남은 것: 컴파일 시간 값은 `!T`로 감싸지 않는다(`-> !i32`의 `return 5`를 const로 평가하면 'Expected type `!i32`, found `i32`.'), `??int`의 `5`는 런타임도 안 됨, 컴파일 시간 `.?`는 지원하지 않음. 시험 `meta/ct_option_lit_compare.cy`) | 실행 확인 |
| N-284(2026-12-29, `numeric` 1단계 리뷰) | (전부터 있음. 2026-12-30 고침) wasm32에서 4 GiB를 넘는 리스트를 만들면(`[]int(600000000, 0)`) 스크립트의 panic이 아니라 프로세스가 trap으로 죽는다 | 크래시(wasm32) | `core.zig` `new_buffer_undef` · `new_buffer_undef2`의 `@intCast(t.param(u64))`가 32비트 `usize`에 들지 않는다. `std.math.cast`로 바꿔 'OutOfMemory' panic을 낸다 | 닫힘 | 리뷰가 wasmtime으로 재현, 고친 뒤 wasmtime으로 panic 확인(회귀 시험은 없음) |
| N-285(2026-12-30, tars-agent push의 보안 리뷰) | (릴리스 전 결함. 2026-12-30 고침) `numeric.zeros(int.max, 0)`에 `+`, `>`, `equal`, `copy` 등을 하면 끝나지 않고 interrupt와 fuel로도 멈추지 않는다. 원소가 없어 메모리 상한에도 걸리지 않는다 | 중단 안 됨(네이티브 루프) | 원소별 커널이 열이 0개여도 행의 수만큼 돌았다. `numeric.zig`의 `shapeOf`가 원소가 없는 모양을 0 x 0으로 읽는다. 축별 통계 · `quantile` · `matmul`은 빈 배열이면 바로 돌아온다 | 닫힘 | 회귀 시험 `modules/numeric_empty_long.cy` |
| N-286(2026-12-30, tars-agent 요청서 `cyber-948b3d9e-main-in-session.md`) | (전부터 있음. 2026-12-30 고침) REPL과 `persist_main` 세션에서 `fn main()`이 든 입력이 돈 뒤(panic해도 같다) `main` 없는 입력이 모두 'Expected `main` to be a function.'으로 거절된다 | 맞는 프로그램 거부(세션) | 앞 입력의 이름은 선언 없는 별칭(`UseAlias.decl == null`)으로 이어지는데, `Compiler.compileInner`가 별칭 `main`을 함수가 아닌 `main`으로 봤다. 이어받은 별칭은 이번 입력의 진입점으로 보지 않는다 | 닫힘 | lib 시험 'An input after one with a `main` function runs its own statements.' |
| N-287(2026-12-30, N-286 작업의 리뷰) | (전부터 있음. 2026-12-30 고침) 지역 변수가 있는 `persist_main` 세션에서 값을 돌려주는 `main`의 결과가 앞 입력의 첫 지역 변수다. `y := 5` 뒤 `fn main() -> int`의 42가 5로, `str`은 깨진 글자나 호스트의 'integer does not fit in destination type' panic으로 나온다. N-286을 고치면서 닿기 쉬워졌다 | 틀린 결과 · 크래시(세션) | `VM.exec_bytecode`가 결과를 늘 스택의 1번 칸에서 읽었는데, 세션은 앞 입력의 지역 변수를 그 앞에 둔다. 세션에서는 REPL의 식 결과처럼 `@mainResult`로 자리를 알린다 | 닫힘 | lib 시험 'The result of `main` in a session with locals.' |
| N-288(2026-12-30, N-286 작업의 리뷰) | (전부터 있음, 열림) 세션에서 있는 함수를 다시 선언한 입력이 실패하면 앞의 함수가 사라진다. `fn foo()` 뒤 본문이 틀린 `fn foo()`를 넣으면 다음 `foo()`가 'Undeclared variable'이다. `main`도 같다. 타입의 N-210과 같은 꼴이다 | 세션 | 실패한 입력의 심볼 맵에서 새 선언이 이어받은 별칭을 덮어쓰고, 다음 입력이 그 맵에서 이어받는다 | 열림 | 실행 확인 |
| N-289(2026-12-30, N-286 작업의 리뷰) | (전부터 있음) 세션에서 실패한 입력의 `use` 별칭이 다음 입력에 남는다. `use a = b2`(`b2`는 그 입력에서 선언) 뒤 오류가 나면, 다음 `a()`가 'Internal error: `b2` is reached in a module that is not loaded.'다 | 세션 | 이어받기 루프가 실패한 입력에서도 `use_alias`를 `decl`이 있든 없든 넘긴다. 앞 입력에서 이어받은 것(`decl == null`)만 넘겨야 한다 | 고침(2026-12-30): 실패하거나 버린 입력에서는 `decl`이 없는 별칭만 이어받는다. 시험 `lib_test/session.zig` | 실행 확인 |
| N-290(2026-12-30, `5ec41316`의 CI) | (전부터 있음. 2026-12-30 고침) x86_64에서 `0.0 / 0.0`이나 `inf - inf`로 생긴 NaN이 `nan`이 아니라 `-nan`으로 찍힌다. `numeric`의 시험 두 개가 x86_64와 wasm32 CI에서 실패했다 | 플랫폼마다 다른 출력 | x86_64는 새로 만든 NaN의 부호 비트를 세우고 aarch64는 세우지 않는데, `std.fmt.float.render`가 부호를 적는다. `renderFloat` · `renderSignificant` · `renderExp`와 `places` 경로가 NaN을 부호 없이 적는다 | 닫힘 | `src/test/core/float_to_str.cy`, fmt.zig 'renderFloat' |
| N-291(2026-12-30, `numeric`의 `int` 배열 시험) | (전부터 있음. 2026-12-30 고침) 정수의 `1 ** -2`와 `(-1) ** -2`가 1이 아니라 0이다. `(-1) ** -3`도 -1이 아니라 0이다. 컴파일 타임 계산도 같다 | 틀린 결과 | `Int.**`과 `cte.evalIntPow`가 밑 1과 -1을 지수가 -1일 때만 따로 봤다. 밑이 1이나 -1이면 지수의 홀짝으로 정한다 | 닫힘 | `src/test/core/arithmetic_ops.cy` |
| N-292(2026-12-30, `numeric.ones(int, n)` 작업) | (전부터 있음. 2026-12-31 N-188과 함께 고침) 제네릭 함수 안에서 타입 파라미터를 오버로드된 함수의 타입 인자로 넘기면 컴파일 오류다. `fn f(n int, v float)`와 `fn f(%T type, n int)`가 있을 때 `fn g(%T type) -> int: return f(T, 3)`의 `g(int)`가 'A compile-time value of the type `type` cannot be expanded here.'다. 제네릭 밖의 `f(int, 3)`은 된다 | 맞는 프로그램 거부 | 값 파라미터의 오버로드를 먼저 맞춰 볼 때 `T`를 값으로 펼치다 불일치 대신 바로 오류를 냈다. N-188과 같은 원인으로, `semaIdent2`가 `type` 타입의 컴파일 시간 값을 실행 시간 후보에서 맞지 않음으로 돌려준다 | 고침(2026-12-31, 시험 `functions/call_overload_ct_param.cy`). `numeric`이 피해 둔 내부 함수는 그대로 둔다 | 실행 확인 |
| N-293(2026-12-31, `cyber-lsp`의 'error.Unexpected'를 고치다가) | (전부터 있음. 2026-12-31 고침) 타입 인자를 준 함수 템플릿을 컴파일 시간에 부르면 'Unsupported index_expr'다. `fn id[X Any](a X) -> X`의 `const K = id[int](1)`, 모듈의 `m.id[int](1)`, 배열 길이 `[id[int](3)]int`, 컴파일 시간에 도는 함수 안의 `id[int](n)`이 모두 그렇다. 실행 시간과 추론하는 `fn id(a %T)`는 된다 | 맞는 프로그램 거부 | `cte.evalCallExpr`이 부르는 쪽을 펼친 함수(`.func`)를 얻고도 부르는 코드가 없었다. `sema_func.matchFunc`로 그 함수를 컴파일 시간에 부른다 | 닫힘 | `src/test/functions/template_functions.cy` |
| N-294(2026-12-31, N-293 리뷰) | (전부터 있음. 2026-12-31 고침) 함수를 상수에 담을 수 없다. `const K = h`와 `const K = id[int]`가 'A compile-time value of the type `funcsym(int) -> int` cannot be expanded here.'다. 변수(`k := h`, `k := id[int]`)와 `const f fn(int) -> int` 매개변수에 넘기는 것은 된다 | 맞는 프로그램 거부 | 상수를 식으로 펼치는 `ct_inline.value`에 `funcsym` 타입의 경우가 없었다. 상수는 함수 자체를 값으로 갖고(`resolveConst`), 쓰는 자리마다 함수 이름을 쓴 것처럼 펼친다. 호출은 `callSym`이 그 함수를 바로 부른다. 남은 것: 상수 구조체의 필드와 배열의 원소(`const A = [2]fn(int) -> int{h, h}`)는 여전히 오류다 | 닫힘(남은 꼴 있음) | `src/test/functions/func_const.cy`, `func_const_type_error.cy` |
| N-295(2026-12-31, N-293 리뷰) | (전부터 있음. 2026-12-31 고침, 깨지는 변경) 반환값이 없는 함수의 결과를 이름에 담아도 오류가 없다. `fn v(a int)`의 `const K = v(1)`과 `k := v(1)`이 모두 컴파일되고 `print(k)`는 `void`를 찍는다. 템플릿인지, 컴파일 시간인지와 관계없다 | 실수를 알리지 않음 | `void` 값을 막는 검사가 선언에 없었다. 타입을 적지 않은 선언만 막는다. `void` 값 자체는 N-82와 제네릭 코드 때문에 일부러 허용하므로 `var k void = v(1)`, `_ = v(1)`, `k := _`, 템플릿 인스턴스의 본문은 그대로 된다(`sema_local.reportNoValue`) | 닫힘 | `src/test/vars/no_value_error.cy`, `const_no_value_error.cy`, `functions/call_void_values.cy` |
| N-296(2026-12-31, N-293 리뷰) | (전부터 있음, 열림) 컴파일 시간 평가의 오류 문구에 내부 이름이 나온다. `const K = f(a: 3, b: 1)`은 'This compile-time expression is not supported: `namedArg`.'(실행 시간은 'A call cannot have named arguments.'), `const K = id[int](1)(2)`는 'Unsupported callExpr'(실행 시간은 'Expected something to call, found int.')다. 문자열 리터럴의 타입도 `str`이 아니라 `EvalStr`로 적는다('Expected argument `int`, found `EvalStr`, ...') | 오류 문구 | `cte.evalExprNoCheck`과 `evalCallExpr`의 마지막 가지가 AST 노드의 태그 이름을 그대로 적는다. 이름 붙인 인자 자체는 아직 없는 기능이다(매뉴얼의 'Planned Feature'). 2026-12-31: 이름 붙인 인자를 계획에서 빼면서 그 꼴은 실행 시간과 같은 문구가 되었다('Cyber has no named arguments. ...', `project_planned_features.md` 끝 절). `Unsupported callExpr`와 `EvalStr`는 남았다 | 열림 | 실행 확인 |
| N-297(2026-12-31, N-294 리뷰) | (전부터 있음. 2026-12-31 고침) 타입 인자를 준 함수 템플릿의 호출이 돌려준 빌림을 추적하지 않는다. `fn first[X Any](scope p &P) -> scope &int`의 `r := first[int](&p)` 뒤에 `p.xs = {...}`를 해도 오류가 없고 `r.*`가 해제된 메모리를 읽는다. `return first[int](p)`는 맞는데도 'Cannot tell which value the returned borrow points into.'다 | 해제된 메모리 읽기, 맞는 프로그램 거부 | `sema_call.semaCallFuncResult`가 `ret_parent_scope_local`을 버렸다. 이름 호출(`sema_func.matchFuncSym2`)처럼 결과의 `parent_local`에 싣는다. 함수를 담은 상수의 호출(N-294)도 같은 길이다 | 닫힘 | `src/test/memory/func_template_ret_borrow_error.cy`, `func_const_ret_borrow_error.cy`, `func_template_ret_borrow.cy` |
| N-239(2026-12-28, N-221 작업 중) | (2027-01-02 닫힘, 전부터 있음) 평범한 데이터 원소의 빌림(`t := &o.*[1][0]`, `o &[][]int`)이 빌림을 거친 안쪽 slice의 교체(`p.* = {}`, `p &&[]int`, `show(&ys, &&xs[1])`) 뒤에 해제된 메모리를 읽는다 | 건전성 구멍 · use-after-free | 그런 빌림은 바깥 버퍼만 표시해서 안쪽 버퍼를 해제하는 검사(`check_drop`)가 보지 못한다. 칸(`p.*`)을 검사하면 반복문이 표시한 버퍼 안의 맞는 쓰기(`for xs \|&&x\|: x.* = {}`)가 panic한다 | 닫힘(2027-01-02): 지역 빌림은 `holdPlainElems`(`plainSliceOfPlace`)가, 루프는 `markLoopSlice`가 안쪽 평범한 slice의 원소를 표시한다. `core.cy`의 `check_free`가 `@deinit` · `move_grow`에서 버퍼를 넘기고, `borrowCheck2`는 what 첫 바이트 2일 때 버퍼가 혼자일 때만 그 자리를 검사한다. 표시가 없으면 `BORROW_CHECK` opcode가 `marks_len`만 본다(서브에이전트 상의, 새 opcode 없음) | 실행 확인(Debug에서 6148914691236517205 출력), `repro/n239_plain_elem_buffer_free.cy` |. 테스트 `memory/plain_elem_{free_through_borrow,grow_through_borrow,loop_free}_panic`, `memory/plain_elem_buffer_marks`. 리뷰(보안 · rev374) 후속: span · 루프 span · `scope` 결과 · 빌림 지역 · 계산 색인(지역의 빌림으로 표시) · 안쪽 벡터. 테스트 `memory/plain_elem_{span_local,span_loop,scope_result,via_local,computed_index,vector_in_list}_panic`, `memory/plain_elem_span_marks`. 리뷰 rev375 후속: 빌림 지역을 거친 span · 필드(`collectBorrowLocalSlice`, `behindBorrowLocal`), 값 수신 span 호출 · 프로그램 `scope` 호출 · 가지 식의 루프(`plainSliceUnder`), 바깥 리스트를 받는 `scope` 함수 결과(`holdScopeResult`). 테스트 `memory/plain_elem_{borrow_local_span,borrow_local_field,loop_scope_call,loop_branch,scope_outer_result}_panic`. 리뷰 rev376 후속: `scopeResultCall`(view · 중첩 · 가지 · `&g.g0().ns[0]`, 결과 타입이 안쪽 원소를 가리킬 수 있을 때만, `pointsIntoInner`), 못 읽는 값이면 오류, `borrowFromLocal`(필드 · 옵션 · 벡터), 루프의 trait 메서드. 테스트 `memory/plain_elem_{borrow_field_span,borrow_option_span,loop_trait,scope_view_result,scope_nested_result,scope_method_elem}_panic`, `memory/span_scope_result_managed_panic`, `memory/plain_elem_scope_result_struct_error`. 보안 리뷰: 후보 호출마다 결과 타입을 보고(`scopeResultCall`에 `t`), trait 메서드의 `scope` 인자 · `.init_case` · `.case` 갈래를 더함(`memory/plain_elem_scope_trait_result_panic`). 지역에 담은 trait 빌림(`&Dyn[T]`)은 가리키는 곳을 표시할 수 없어, 안쪽 리스트 원소가 그 trait를 구현하면 오류다(`dynInInner`, 보안 리뷰, `memory/plain_elem_scope_dyn_{result,field}_error`). rev377 후속: 값 표시(`valueRanges`: 필드 · 옵션 · choice payload, `caseFactor`), 복사 값은 따라가지 않음, 깊이 한도 너머는 모두 표시, partial vector · choice payload 리스트. 테스트 `memory/plain_elem_scope_{option_result,choice_result,result_struct}_panic`, `memory/plain_elem_scope_result_marks`. 남은 것은 N-370
| N-240(2026-12-28, N-174 작업 중) | (2027-01-02 닫힘, 전부터 있음) `scope` 호출이 인자의 벡터(`rows [2][][]int`)나 맵 값 안, 또는 옵션 · choice payload에 든 빌림 너머의 관리형 리스트 원소를 빌려 주면 그 원소를 표시하지 않아, 사본으로 바꾸면(`gr[0] = {}`) 해제된 메모리를 읽는다 | 건전성 구멍 · use-after-free | `collectHeldSlices`가 벡터 원소의 경로(`@index_addr` 호출)를 만들지 않고, 맵은 값의 수를 컴파일 때 모른다 | 닫힘(2027-01-02): 벡터 꼴은 이전 작업(`Func.scope.inner_deep`)으로 이미 컴파일 오류였고, 맵 값 꼴(`&self.m['a'][0][1]`)도 `inVector`가 맵 값을 표시 없는 그릇으로 보게 해 같은 오류로 막았다. 옵션 payload 꼴은 panic. 테스트 `memory/borrow_scope_map_value_list_error` | 실행 확인(`repro/n240_scope_slice_in_vector.cy`: `2` 대신 6148914691236517205) |
| N-366(2027-01-02, N-233 rev371 리뷰) | (등록, 2027-01-02 닫힘, 전부터 있음) `switch` capture 밖에서 벡터 원소의 case payload를 빌린 것은 표시가 없다. switch 값으로 capture를 내보낸 지역(`p := switch arr[0]: case .s \|&x\| => x`, `=> H{r: x}`), payload를 빌려 주는 `scope` 호출 결과(`p := pay(&arr[0])`), 같은 호출의 인자(`g(&arr[0].!s, &arr)`, `g(arr[0].pay(), &arr)`) 뒤 `arr.reverse()`가 다른 case를 읽는다 | 건전성 구멍 · 타입 혼동 | capture 표시(`addControlMark`)는 case와 함께 끝나고, 지역 · 인자의 표시는 리스트 버퍼에만 있다(`holdSliceBuffers`, `markCallArgs`). 벡터 원소 자리를 그 범위로 표시하면 닫힐 것 | 닫힘(2027-01-02): 지역이 잡은 빌림은 `vectorElemPlace`로 찾은 원소(계산한 인덱스면 벡터 전체)를 `holdSliceBuffers`가 리스트 표시처럼 holder · `_hold` 기준으로 표시하고, 인자는 `markArg`가 `seqFlush` 전에 찾은 자리(`BorrowedPlace.vec_at`)로 호출 중 표시한다. 빌림 매개변수 · `self` 필드 뒤 벡터 포함. 리뷰(rev372)의 계산 인덱스 컴파일 실패 · 벡터 전체 표시 · 잘못된 문구도 고쳤다. span이 살아 있으면 표시가 owner 기준으로 남는 것은 리스트와 같다 | 실행 확인('Retaining untracked heap object'), `repro/n366_vector_payload_outside_capture.cy`, 리뷰 재현 `rev371/p/h4 · i10 · k7 · j2 · k8` |, `memory/borrow_vector_case_{param_kept,method_kept,param_arg,index_changed}_panic`, `memory/borrow_vector_case_elem_mark`, `memory/borrow_vector_case_later_call_error`
| N-367(N-366 리뷰 rev373) | (등록, 2027-01-02 닫힘, 전부터 있음) `vectorElemPlace`가 따라가지 못하는 경로의 벡터 case 원소 빌림은 표시가 없다. (a) 벡터나 그 소유자를 통째로 `scope` 호출에 빌려준 결과(`p := w.first()`의 `&self.arr[0].!s`, `fst(&arr)`, `g(fst(&arr), &arr)`, `pay(&id(&arr)[0])`), (b) struct 필드에 든 빌림을 거친 벡터(`q.a[0]`, `q := Q{a: &arr}`), (c) 빌림의 빌림(`b.*[i]`, `b := &a`). 재배열 뒤 'Retaining untracked heap object'나 빈 줄(`[2]?str`) | 건전성 구멍 · use-after-free | `collectArgSlices`는 인자 타입이 가진 관리형 slice만 모으고 case 원소의 벡터는 모으지 않는다. `vectorElemPlace`는 수신자가 `address_of`나 빌림 local일 때만 따라간다 | 닫힘(2027-01-02): 프로그램의 `scope` 함수에 빌려 준 값이 case 원소 벡터를 가지면(`holdsCaseVector`) 그 값 전체를 표시한다. 지역은 `collectSlicePlaces`의 호출 갈래(`vectorOwnerTarget`, `BorrowedPlace.vec`+`elems`)로, 인자는 `markReceiver` · `markCallLists`로. 결과가 표시되는 span이거나 callee가 배타로 받으면 표시하지 않는다. `vectorElemPlace`는 빌림 필드 · 빌림의 빌림도 따라간다. case 판정은 `str` · `Slice`의 비공개 `-buf`만 빼는 `caseInPlace`(리스트의 `?^RawBuffer` 때문에 `[2]E`가 잡히던 것, `Pair` 같은 공개 필드는 따라감). 보안 리뷰로 빌려 준 값의 빌림 필드 뒤 벡터(`collectBorrowedVectors`)와 `.call_trait` 갈래도 더했다 | 리뷰 재현 `repro/n367_vector_lent_whole.cy` |. 테스트 `memory/borrow_vector_case_{lent_kept,lent_method_kept,lent_arg,lent_index_arg,field_borrow,borrow_borrow}_panic`, `memory/borrow_vector_case_lent`, `memory/borrow_vector_case_{lent_field_borrow,pair}_panic`
| N-368(N-367 리뷰 rev373) | (등록, 2027-01-02 닫힘, 전부터 있음, 낮음) case payload를 지역에 담는 꼴(`p := &arr[0].!s`, `q := &xs[0].!s`)이 '... borrows a place behind a reference that is read with a call or an index, ...'로 거부된다. 참조가 없는 코드인데 문구가 참조를 말하고, `switch` 캡처로는 같은 빌림이 된다 | 맞는 프로그램 거부 · 잘못된 문구 | `findAnchor`가 `.!s`의 `unwrap_addr` 포인터를 참조로 보고 자리를 anchor로 돌려줘 `holdPlace`의 `cloneAnchor`가 실패한다 | 닫힘(2027-01-02): `findAnchor`가 `unwrap_addr`를 옵션 `.?`처럼 선택지 자리로 따라간다. 지역 · 전역 · 리스트 · 참조 뒤 원소의 payload 빌림이 받아들여지고, 바꾸면 정적 오류나 런타임 panic이 난다(`memory/payload_local_borrow`, `memory/payload_local_borrow_copy_panic`) | 리뷰 재현 `rev373/p/a13.cy` |
| N-369(N-239 리뷰 rev374) | (등록, 2027-01-02 닫힘, 전부터 있음, 중간) 관리 원소를 가진 안쪽 리스트의 span을 지역에 담으면(`s := o.*[1].span()`, `o &[][]str`) 빌림을 거친 안쪽 리스트의 교체(`p.* = {}`, `show(&ys, &&xs[1])`) 뒤에 해제된 메모리를 읽는다('Retaining untracked heap object') | 건전성 구멍 · use-after-free | `holdSliceBuffers`의 `spanOfElems` 예외가 span이 원소를 직접 보는 지역이라며 표시를 건너뛴다. 표시하면 span을 거친 쓰기(`s[0] = v`)가 panic하므로 그 예외를 지키면서 해제만 검사할 표시가 필요하다 | 닫힘(2027-01-02): 그런 span 지역은 안쪽 리스트 버퍼의 헤더(count 칸, `buf+8`)를 표시한다(`holdSliceHeader`). 원소 범위 밖이라 span을 거친 쓰기와 겹치지 않고, 해제 · 이동 검사(`check_free`, 이제 관리 원소 리스트의 `@deinit` · `move_grow`도 부름)와 제자리 파괴 검사(`check_header`, `drop_tail` · `remove`)만 본다. 경로를 다시 읽을 수 없으면(`hh.elems()[0].tags.span()`) 지역이 가진 span의 원소를 표시한다 | 재현 `docs/study/repro/n369_span_local_managed.cy`. 테스트 `memory/span_local_managed_{free,grow}_panic`, `memory/span_local_managed_marks`, `memory/span_local_managed_{pop,unfound}_panic`
| N-370(N-239 리뷰 rev377) | (등록, 2027-01-02 닫힘, 전부터 있음 · 일부 미확인, 중간) 안쪽 리스트(`o &[][]int`)를 가리키는 빌림의 남은 꼴이 빌림을 거친 해제(`p.* = {}`) 뒤 해제된 메모리를 읽는다. (1) 지역을 자기 자신에서 다시 대입(`r = idi(r)`, `s = s[0..1]`, `r = r`)하면 표시가 사라진다. (2) 지역에 담지 않고 `&&` 인자와 같이 넘기는 `scope` 결과(`usr(first(o), p)`, trait 꼴 포함). (3) 빌림의 벡터(`v := [2]&[]int{&o.*[0], &o.*[1]}` 뒤 `&v[1].*[0]`, `v[1].span()`, `for v[1].* \|x\|`). (4) 빌림을 가진 struct를 빌려 준 `scope` 함수 결과(`qq(&b).span()`, `b := Q{q: &o.*[1]}`) | 건전성 구멍 · use-after-free | (1) 대입이 옛 표시를 끝내고 새 값의 출처를 지역 자신으로 본다. (2) 호출 인자 검사(`markCallArgs`)가 결과의 출처를 따라가지 않는다. (3) `vectorIndexRec`가 빌림 원소 벡터의 색인 모양을 모른다. (4) `holdsInnerList`가 빌림 뒤를 보지 않는다 | (1) 닫힘(2027-01-02): 정적 검사에서도 구멍이었다(`var r &int = &xs[0]; r = idi(r); xs = {}`가 통과). 대입이 옛 빌림을 푼 뒤 새 값의 주인을 지역 자신으로 찾아 빌림이 사라졌다. 새 값이 지역 자신의 빌림에서 나오면(`derivesFromLocal`) 옛 주인 · 대출 · 빌림 상태를 유지한다(`sema_assign.zig`). 테스트 `memory/borrow_self_reassign{,_error,_span_error}`, `memory/plain_elem_self_reassign_panic`. (2) 닫힘(2027-01-02): 인자 검사의 공유 빌림이 `scope` 결과면(`reachesInner`) 배타 인자가 그 타입으로 이어질 때 호출 동안 결과가 가리키는 곳을 표시한다(`ArgBorrow.scope_inner`, `memory/plain_elem_scope_arg_{panic,marks}`). (3) 닫힘: `borrowFromLocal`이 빌림 벡터의 원소(`vectorIndexRec`)와 프로그램 `scope` 호출의 인자를 따라간다(`memory/plain_elem_vector_borrow{,_loop}_panic`). 색인을 계산하는 span(`v[k + 1].span()`)은 '... cannot be found again ...' 오류. (4) 닫힘: 빌려 준 값 안의 빌림 대상을 리스트 원소로 본다(`holdsInnerList` · `pointeeInInner` · `dynInInner`의 빌림 갈래, `memory/plain_elem_scope_struct_{lent,borrow_span}_panic`). rev379 리뷰: 빌림 · span · 옵션 · 빌림 뒤 필드로 빌려 준 원소(`Lent.in_elems`, `memory/plain_elem_scope_{borrow_lent,span_elem_lent}_panic`), trait 객체로 바꾼 결과(`.trait` 갈래, `memory/plain_elem_scope_dyn_upcast_error`), 관계없는 trait 빌림 필드의 과잉 거부(`memory/plain_elem_scope_dyn_marks`) | 재현 `docs/study/repro/n370/`(`c01` (1), `a05` (2), `k01` · `k05` (3), `j09` (4)) |
| N-371(보안 리뷰, 2027-01-02) | (등록, 2027-01-02 닫힘, 전부터 있음, 높음) 매개변수를 본문에서 다시 묶으면(`q = &o.*[1]`, `h = &hs.*[0]`) 그 뒤 `scope` 호출에 빌려 준 결과를 지역에 담아도 표시하지 않아, 빌림을 거친 해제(`p.* = {}`) 뒤 해제된 메모리를 읽었다. 매개변수는 호출자가 검사한다는 예외(`borrowFromLocal`, N-218)가 다시 묶은 매개변수에도 적용됐다 | 빌림 | 매개변수 예외가 본문의 재대입을 보지 않음 | 닫힘(2027-01-02): `sema_alias.keptParam`이 본문 전체에서 `sema_move.replacesVar`로 다시 묶는지 한 번 보고, 다시 묶지 않은 매개변수만 예외로 둔다(`borrowFromLocal`, `lentType`의 `isParamLocal`). 시험 `memory/plain_elem_scope_param_rebound_panic`, `memory/borrow_scope_param_rebound_panic`. `B`가 빌림을 담는 `&&B` 매개변수는 빌림을 얻은 코드가 바꿀 수 있으므로(`setq(b, &x)`, `bb := b`) 예외로 두지 않는다(시험 `memory/plain_elem_ex_param_rebound_panic`) | `repro/n371_param_rebound.cy`
| N-372(N-370 리뷰 rev380) | (등록, 2027-01-02 닫힘, 전부터 있음, 높음) 지역에 담지 않고 호출 인자로 바로 넘긴 빌림이 안쪽 리스트를 가리킬 때의 남은 꼴이 빌림을 거친 해제 뒤 해제된 메모리를 읽는다. 지역 빌림 뒤의 평범한 리스트(`q := &o.*[1]` 뒤 `usr(head(q), p)`, `usr(&q.*[0], p)`, `usrh(vf(h), p)`), 빌림 벡터 뒤(`usr(&v[1].*[0], p)`, `w[1].span()`, `for v[1].span() \|x\|`), 가지 식 인자(`usr(if (c) first(o) else first(o), p)`), 바깥 호출의 앞 인자(`eat2(first(o), usr2(first(o), p))`), 뒤 인자가 코드를 실행(`usr5(first(o), p, g())`), 지역 빌림 뒤 place를 trait 객체로 올림(`var d &Dyn[Sh] = &q.*[0]`) | 빌림 | `checkArgBorrows`의 range가 관리 리스트(`sliceOfPlace`)만 찾고, 평범한 리스트 · 빌림 벡터 · 가지 · 바깥 호출 · 재정렬 경로에서 `scope_inner` mark를 잃음 | 닫힘(2027-01-02): (1) 지역 빌림 뒤의 평범한 리스트(`&q.*[0]`, `head(q)`, `vf(h)`, `&v[1].*[0]`, `head(v[1])`)는 `addPlaceRanges`의 `plainElemSlice`와 `addCallRanges`의 `addPlainLentRanges`가 그 buffer를 호출 동안 표시한다. 배타 빌림 · 이름으로 다시 찾을 수 없는 리스트(옵션 · choice · 벡터 안, 깊이 초과)는 그 자리를 target range로 더해 `comparePair`가 비교한다. 벡터 원소는 벡터를 지나 리스트를 찾는다(시험 `memory/plain_elem_arg_*`). (2) trait 객체로 올림(`collectSlicePlaces`의 `.trait`), 빌림 벡터의 빌림(`vectorIndexRec`이 `w[1]`의 `w`를 돌려줌), 지역 빌림이나 빌림 벡터 원소의 span 루프(`plainSliceUnder`의 `plainSliceBehind`, `for q.span()`도 포함). (3) 바깥 호출의 앞 인자가 코드를 실행하면 flush 뒤 `outer`를 다시 계산해 mark한다(a32). 순서 때문에 검사를 건너뛰는 호출(`flushReorders`)은 mark가 필요하면(`needsMarks`) 컴파일 오류다(a33, 시험 `memory/plain_elem_scope_arg_late_error`, `memory/slice_share_arg_late_mark_error`). 빌림 필드를 거친 struct(`hq(b)`의 `b.q.*`)도 따라간다. (4) 가지 식 인자(a24)는 `collectBranch`가 `scope_inner`를 정하고, 가지 값이 든 숨은 지역의 target을 호출 동안 표시한다(시험 `memory/plain_elem_scope_branch_arg_panic`). 보안 리뷰 후속: mark가 필요한데 할 수 없는 경로(`outer`가 남음, 가지 값 포인터 없음, 가지가 아닌 borrow의 `steadyPath` · `readyRange` 실패)는 컴파일 오류, `needsChecks`가 mark도 센다, 벡터 · 옵션 · choice 안 빌림 뒤의 리스트는 `unmarkable`로 거부(시험 `memory/plain_elem_scope_vector_borrow_error`, `memory/plain_elem_scope_branch_float_panic`), 안에 빌림을 담은 `&&` 빌림을 품은 매개변수(`W{b &&B}`)는 예외로 두지 않음(`holdsExBorrowOfBorrows`). 가지 값이 지역 빌림 뒤 plain list의 원소를 빌리는 꼴(`if (c) &q.*[0] else &q.*[1]`, `W{r: &q.*[0]}`)은 인자로는 `collectBranch`가 `BranchLocal.values`에서 그 리스트를 찾아 표시하고(`ArgRange.plain`, 표시할 수 없으면 오류), 지역에 담으면 `holdPlainElems`가 표시한다(시험 `memory/plain_elem_branch_{local_borrow,field_local_borrow,local_borrow_kept}_panic`). 보안 리뷰 후속: 가지 값을 따라가는 `walkBranchPlain`이 literal · choice case · 옵션 · trait · 필드 읽기 안의 가지도 찾고(인자는 `collectBranch`와 `collectArgBorrows` 끝, 지역은 `holdSliceBuffers`), 따라갈 수 없는 빌림은 인자면 `unmarkable`, 지역이면 오류(시험 `memory/plain_elem_branch_{case_local_borrow,in_literal_kept,field_read_kept,field_read_arg}_panic`). Opus 리뷰 rev384 후속: `&&` `scope` 결과(`usrx(firstx(o), p)`)도 대상을 표시(`exclusiveLeadsBut`로 자기는 빼고 셈), `walkBranchPlain`이 프로그램 `scope` 호출의 인자를 따라감(`r := id(if (c) &q.*[0] else ...)`), `scope` 결과를 담은 가지 값의 필드 읽기 인자는 값 포인터로 표시(`ArgBorrow.mark_ptr`, 시험 `memory/plain_elem_scope_{ex_arg,ex_branch_arg,branch_kept,branch_field_arg}_panic`). rev384 회귀 반영: 가지 값의 plain 자리를 지역에 담을 때 리스트마다 공유 표시 하나(두 가지의 배타 표시가 충돌하던 `r := if (k > 0) &&q.*[0] else &&q.*[1]`), `unmarkable`은 빌려 준 지역이 plain 지역의 빌림만 담은 literal로 초기화되고 함수가 바꾸지 않을 때만 지운다(`plainBorrowsOnly`, `B{v: {&x, &y}}` 오탐 해소, 시험 `memory/plain_elem_branch_ex_kept`. 처음의 "표시가 없으면 안전" 판정은 보안 리뷰가 복사 · 빌림 · 지역 빌림 꼴의 구멍을 찾아 바꿈, 시험 `memory/plain_elem_scope_vector_{copy,ref,local_borrow}_error`). fiber 오류 문구는 literal 인자를 가리킨다(`first(&ys)`) | `repro/n372/`
| N-373(N-65 리뷰 rev381) | (등록, 2027-01-02 닫힘, 전부터 있음, 낮음) `scope` 결과처럼 빌림을 담은 값(borrow_only)을 반환하는 `return`이 지역을 정리하는 동안 소멸자가 `suspend`하고 fiber를 cancel하면, 반환 칸의 값(`V{r: x, s: '...'}`의 `str`)이 샌다. N-65의 `_ret` 경로가 borrow_only 값에는 적용되지 않는다 | 동시성 | borrow_only 반환은 `holdReturn` · `destructBeforeMarks` 경로로 가고, 그 pad가 이미 쓴 반환 칸을 풀지 않음 | 닫힘(2027-01-02): borrow_only 값도 `_ret` 숨은 지역에 두고, `holdReturn`의 표시 뒤에 지역을 정리한다(`destructBeforeMarks`는 `_ret`를 건너뛰고, 표시가 없으면 `destructAllBut`). pad는 `_ret`보다 위의 소멸자에선 남은 지역으로, 아래에선 `cancel_pad_ret`으로 그것을 푼다(시험 `concurrency/fiber_cancel_return_scope_value`) | `repro/n373_scope_return_cancel.cy`
| N-374(N-372 리뷰 rev383) | (등록, 2027-01-02 닫힘, 전부터 있음, 높음) `scope` 블록의 `s.start`로 서로 다른 fiber에 넘긴 인자는 인자 쌍 검사('Cannot pass an exclusive borrow ...')를 거치지 않는다. 그래서 `s.start(kept, {&ys[1]})`과 `s.start(free, {&&xs[1]})`(`ys := xs`)처럼 같은 안쪽 리스트를 가리키면, `kept`가 `suspend`한 동안 `free`가 리스트를 풀어 `kept`가 해제된 메모리를 읽는다. 매개변수는 호출자가 검사한다는 전제(N-218, N-371)가 깨진다 | 동시성 | `s.start`의 인자가 `checkArgBorrows`를 거치지 않음 | 닫힘(2027-01-02): `s.start`의 인자 literal을 `Scope` 지역이 쥔 빌림으로 `alias_pending`에 넣고(`keepFiberBorrows`), 지역이라면 런타임 표시가 필요했을 빌림(리스트 원소 · 지역 빌림 뒤 plain list · 참조 뒤 자리, 표시를 쥔 지역의 빌림)은 컴파일 오류로 거부한다(`checkFiberHolds`). 본문이 `s.start` 뒤에 리스트를 바꾸는 꼴(`xs[1] = {}`)도 같이 막힌다. 리스트와 색인을 넘기면 된다(시험 `concurrency/scope_fiber_{list_elem,param_elem,ref_place,kept_borrow}_error`) | `repro/n374_scope_fiber_param.cy`
| N-241(2026-12-28, N-174 작업의 리뷰) | (등록, 전부터 있음. 2027-01-01 고침) `scope` 호출의 결과를 지역 변수에 담지 않고 바로 인자로 넘기거나(`h(1, t.fm())`, `h`가 `gr[0] = {}`), 전역 참조를 `scope` 인자로 넘기면(`r := fstp(gp)`, `gp ^P`) 결과가 빌린 원소를 표시하지 않아 해제된 메모리를 읽었다. `pickp(setsome(), gp)`는 인자가 먼저 돌아 문제없음을 확인했다 | 건전성 구멍 · use-after-free | 지역 변수의 초기값만 `scope` 결과의 원소를 표시했다(`holdSliceBuffers`). 전역 참조 인자는 호출이 숨은 `_ref` 사본(`holdRefTarget`, `holdPointer`의 `@borrow_mark`)에 잡아 경로가 문장 끝에 죽는다. 고침: `markReceiver`가 `scope` 인자가 아닌 인자로 넘긴 결과의 리스트 버퍼를 호출 동안 표시한다(`markScopeResultLists`, `&t.fm().*`도). 리스트 자기 원소의 span은 그 리스트를 빼고 바깥만 표시해 span으로 쓰기는 그대로다. 전역 참조 사본에서 시작하는 경로(`globalRefCopyRoot`)는 N-321 규칙으로 '... cannot be found again after the statement, ...' 오류. 맵 경로(`via(&g.m[s])`)는 전부터 표시되어 그대로다. 가지 식 인자(`h(1, if (c) t.fm() else t.fm())`)는 N-234로 남음 | 고침(2027-01-01, 시험 `memory/borrow_scope_result_arg_panic.cy`, `memory/borrow_scope_result_span_arg_panic.cy`, `memory/borrow_scope_global_ref_arg_error.cy`) | 실행 확인(`repro/n241_scope_result_unmarked.cy`) |
| N-242(2026-12-28, N-226 작업과 리뷰) | (2027-01-02 닫힘, 전부터 있음. 2027-01-01 일부 고침: 지역 변수가 아닌 키(`&m[h.name][0]`, `&m[k()][0][0]`)는 N-321 규칙으로 '... a list that cannot be found again after the statement, ...' 오류. 분기 안 지역 변수 키는 남음) `str` 키가 지역 변수가 아니면(호출 `&m[k()][0][0]`, 필드 `&m[h.k][0][0]`, 전역 `&m[gk][0][0]`, 빌림 `&m[key.*][0][0]`), 또는 지역 변수 키라도 분기 안에서 빌리면(`if (m.contains(key)) &m[key][0][0] else &d[0][0]`, 표시가 고르지 않은 분기의 경로까지 다시 읽어 맞는 프로그램이 panic하므로 건너뛴다. N-220과 함께 고칠 것) 맵 안 리스트 원소를 표시하지 않아, 사본의 쓰기(`v[0] = {...}`) 뒤에 `t`가 해제된 메모리를 읽는다 | 건전성 구멍 · use-after-free | 인덱스가 호출이거나 호출이 가져간 숨은 사본이라 `slicePath`가 경로를 다시 읽지 못한다. `indexesCanBeHeld`가 빌려 주는 키를 `_index`에 담게 하면 될 수 있지만, 사본의 소유권을 IR로 확인해야 한다 | 닫힘(2027-01-02): 지역 변수가 아닌 키는 N-321 규칙의 오류, 분기 안의 지역 변수 키(`if`, `switch`, 중첩 `if`)는 분기 경로 표시(N-336)로 panic한다. 분기 안의 비지역 키는 '... in a branch that cannot be found again ...' 오류 | 실행 확인(`repro/n242_map_call_key_elem.cy`, macOS Debug 'Retaining untracked heap object') |. 테스트 `memory/map_str_key_branch_panic`
| N-243(2026-12-28, N-214 작업의 리뷰) | (전부터 있음. 2026-12-28 고침) 오버로드 인자의 `if` 식 분기에는 정확 일치 단계(exact pass)가 적용되지 않아, 선언 순서에 따라 다른 후보를 고른다. `fn h3(a float)` · `fn h3(a int)` 순서에서 `h3(1)`은 `int` 후보인데 `h3(if (c) 1 else 2)`는 `float` 후보다. `fn k1(a int)` · `fn k1(a str)`에서 `k1(if (c) 'a' else 'b')`는 `int`(rune) 후보다(N-32 취지와 어긋남) | 오버로드 선택 · 조용한 오동작 | 분기는 늘 `fit_target = true`로 분석되고 `matchArg`의 `literal_fits_exact`가 분기의 리터럴을 보지 않았다 | 고침(`Cstr.soft_exact`: 정확 일치 단계에서 `if` · `switch` 식의 첫 분기를 `literal_fits_exact`로 보고 `fit_target` 없이 분석한다. 식의 타입을 첫 분기가 정하므로 나머지 분기는 변환한다. `literal_fits_exact`가 `if` 식의 첫 분기를 보므로 컴파일 시간 호출도 같다) | 리뷰 실행 확인 |
| N-244(2026-12-28, N-243 작업의 리뷰) | (전부터 있음. 2026-12-29 고침) 오버로드의 맞춤 단계(`lit_rounds`)와 모호성 검사(`checkAmbiguousArgs`)가 `if` 식 인자의 분기를 보지 않는다. `fn q(a int)` · `fn q(a ?str)`에서 `q('a')`는 `?str`인데 `q(if (c) 'a' else 'b')`는 `int`(rune)다. `fn p(a float)` · `fn p(a ?int)`에서 `p(1)`은 'The call is ambiguous...'인데 `p(if (c) 1 else 2)`는 선언 순서로 고른다. 괄호 친 리터럴(`q(('a'))`)과 `-1` 같은 수 리터럴 식도 같았다. 모호성 검사가 이름 · 리터럴 · 호출이 아닌 인자를 건너뛰었다 | 오버로드 선택 · 조용한 오동작 | `sema_func.hasLiteralRounds` · `literalRound` · `checkAmbiguousArgs`가 인자 노드만 본다. N-243처럼 첫 분기를 보면 된다(추정). 포인터 분기와 `*void` 매개변수는 정확 일치에서 떨어질 수 있다(미확인) | 고침(`literalArg`: 괄호와 `if` 식의 첫 분기를 벗겨 리터럴 순서를 정하고 `interchangeableSigs`도 그것을 본다. `literal_fits_exact`가 괄호 안을 본다. `isProbeSafeArg`가 괄호, 분기가 이름 · 리터럴인 `if` 식(조건은 `isProbeSafeCond`로 비교 · 호출도), 수 리터럴 식을 받아 모호성을 검사한다. 깨지는 변경: `p(-1)` · `p((1))` · `p(if (c) 1 else 2)`도 모호성 오류. 재현 `docs/study/repro/n244_if_expr_overload_round.cy`) | 리뷰 실행 확인 |

표의 번호 없는 세 행(06장 `17_alias_direct`, F-273 확장, O-14)은 0.5.10 판이 O 항목의 재현으로 실은 것이고, 셋 다
0.5.13에서 닫혀 있다. 0.5.10 판이 이 표 끝에 붙였던 O-15 ~ O-23의 두 플랫폼 요약 행은 뺐다. 그 항목들의 0.5.13 판정과
출력은 5절(O-23)과 9절 끝(닫힌 O 항목)에 있다.

N-1은 결정 문서가 "남은 구멍"으로 이미 적은 것이라, 엄밀히는 "알려진 구멍의 첫 실행 재현"이었다. N-2는 F-273과 뿌리가
같지만 말하는 증상이 다르다. F-273은 쓰기와 스레드 종료 뒤의 dangling을, N-2는 두 스레드가 살아 있는 동안의 경쟁을
말한다. 둘은 0.5.11의 `global_addr` 검사로 함께 닫혔다. 이 검사는 spawn 스레드가 힙 값인 전역 변수를 쓰면 panic 'A
spawned thread cannot use the global …'을 낸다. 힙 값이 아닌 전역 변수(`global n int`)는 spawn 스레드가 그대로 읽고
쓴다(O-1 절의 남은 한계).

같은 꼴이 되풀이된다. N-43 · N-56 · N-142는 모두 결정 문서나 매뉴얼이 "한계"로 적어 두고 등록부의 열린 목록에는 올리지
않았던 것이다. 이번에 돌려 보니 셋 다 rs13에서 segfault였다. 문서화된 한계와 열린 결함을 다른 목록에 두면 무게가
가려진다는 것이 이번 재판정의 관찰이다.

플랫폼. 이 표는 macOS aarch64에서만 다시 돌렸다. 0.5.10 판이 적은 플랫폼 차이는 다음과 같다.

- 해제된 메모리나 미초기화 메모리를 읽은 값
- abort의 종료 코드. macOS는 2차 panic 뒤 SIGABRT 134이고 Linux musl 정적 빌드는 139다(S-3).
- 경쟁 결과의 분포
- 컨테이너 안 stdout의 블록 버퍼링. 이 때문에 프로그램 끝의 panic이 앞의 `print`보다 먼저 보인다.

이 차이들은 S-2 · S-3과 9절의 표본 재실행에서만 0.5.13으로 다시 확인했다.

### 빌림의 열린 구멍 (2026-12-24)

결정 문서와 이 등록부에 흩어져 있던 것을 모았다. 87c46964의 macOS Debug 빌드로 모두 다시 돌렸다(N-221 · N-225는 0.5.16 뒤).
2026-12-25에 N-179 · N-180 · N-190 · N-222를 닫아 표에서 뺐다. 2026-12-26에 N-56의 여섯 꼴을 닫아 빼고 N-226 · N-227을 더했다. 2026-12-28에 N-225 · N-181 · N-221 · N-174 · N-175 · N-226을 닫아 빼고 N-239 ~ N-242를 더했다. 2026-12-31에 이미 닫혀 있던 N-229 · N-230 · N-231(2026-12-26) · N-54를 표에서 뺐고, 표에 없던 열린 구멍 N-232 · N-233 · N-234를 더했다. 남은 것은 모두 해제된 메모리를 읽는다. 구멍을
닫거나 새로 찾으면 이 표와 해당 행을 고친다. 재현 파일은 `docs/study/repro/`에 있다.

| 항목 | 꼴 | 재현 |
| --- | --- | --- |
| N-242 | 지역 변수가 아닌 `str` 키의 맵 안 slice 원소를 빌린 것: `&m[k()][0][0]`, `&m[h.k][0][0]` | `n242_map_call_key_elem.cy` |
| N-227 | 앞 인자가 borrow를 돌려주는 호출일 때 뒤의 원소 borrow 인자: `show(pick(&&ns), &xs[0][0], xs)` | `n227_scope_call_arg.cy` |
| N-240 | 벡터 · 맵 안의 관리형 slice를 빌려 준 `scope` 호출 | `n240_scope_slice_in_vector.cy` |
| N-241 | `scope` 호출의 결과를 바로 인자로 넘기거나 전역 참조를 인자로 준 것: `h(1, t.fm())`, `fstp(gp)` | `n241_scope_result_unmarked.cy` |
| N-239 | 평범한 데이터 원소를 빌린 채 빌림으로 안쪽 slice 교체: `t := &o.*[1][0]`, `p.* = {}` | `n239_plain_elem_buffer_free.cy` |
| N-232 | borrow만 담는 옵션 · choice의 payload borrow: `p := &w.?; w = none`, `case .r \|&x\|: b = B.n(4096)` | 리뷰 재현(행에) |
| N-233 | 정적 검사만 받는 자리의 case 원소: 지역 `[N]C`의 span을 든 채 `switch arr[0]: case .f \|&x\|` 뒤 `reverse` | 리뷰 재현(행에) |
| N-234 | `if` 식을 인자로 바로 넘긴 원소 borrow: `g(if (b) &xs[0][0] else &xs[1][0], xs)` | 행에 |

### Linux x86_64에서 0.5.13과 0.5.14 견주기

위 표의 "0.5.13" 칸은 macOS aarch64의 판정이다. 같은 재현 파일을 배포 바이너리(Linux x86_64 glibc, `build-670-adade45`와
`build-700-40a22b6`)로 다시 돌렸다. 플랫폼이 바뀌어도 판정이 그대로인지와 0.5.14가 무엇을 바꿨는지를 함께 보려는 것이다.
아래는 두 판의 결과가 다르거나, 둘 다 프로세스를 끝내는 것만 추린 것이다(실행 확인). 종료 코드 134는 SIGABRT, 1은 문구가
있는 panic이나 컴파일 오류다.

| 재현(`repro/`) | 0.5.13 | 0.5.14 | 0.5.14가 바꾼 것 |
| --- | --- | --- | --- |
| `n124_ref_cycle_live_thread.cy` | 134 | 1 | 스레드를 멈춘 뒤 정리한다. 남는 것은 원래의 'Reference cycle' panic이다 |
| `n133_global_take_after_args.cy` | 0, `false` · `0` | 0, `true` · `1` | 제자리 호출이 인자 뒤에 자리를 찾아 값이 새 객체로 간다. 종료 코드로는 보이지 않던 오답 |
| `n134_global_deinit_order.cy` | 1 | 0 | 전역 변수를 선언 역순으로 소멸한다 |
| `n134_session_global.cy` | 134 | 0 | 세션의 전역 변수가 세션 끝까지 산다 |
| `n140_switch_fall_int_as_str.cy` | 134 | 1 | 컴파일 오류가 됐다 |
| `n140_switch_fall_str_as_int.cy` | 0, 틀린 값 | 1 | 같은 오류. 반대 방향은 조용한 오답이었다 |
| `n142_map_index_hash_mutates.cy` | 134 | 1 | 자리를 찾는 동안만 유효한 borrow 기록에 걸려 panic한다 |
| `n143_cancel_deinit_panic_host.cy` | 134 | 0 | 취소 중 panic도 문구와 trace를 남기고, 같은 VM을 이어 쓴다 |
| `n43_trait_span_for.cy` | 134 | 134 | 0.5.14에도 열려 있다(그 뒤 고침) |
| `n56_call_slice_write.cy` | 134 | 134 | 그대로 열려 있다 |

0.5.13에서 134인 것 가운데 다섯(N-43 · N-56 · N-124 · N-140 · N-142)을 네 번씩 돌렸고 매번 134였다. 다만
use-after-free의 결과는 할당기의 재사용 순서에 달리므로 "늘 죽는다"가 보장은 아니다. 종료 코드가 0인 두 행(N-133,
N-140의 반대 방향)이 더 고약하다. 시험이 출력까지 대조하지 않으면 아무 신호도 없다. crash만 찾는 퍼저도 이 부류를
놓친다.

### 예제로 보기: 같은 별칭, 잡히는 꼴과 새는 꼴 (N-43)

0.5.14까지의 동작이다. N-43은 그 뒤에 고쳤으므로 아래의 새는 꼴도 이제 panic이다.

열린 두 구멍은 규칙이 아예 없는 자리가 아니라, 옆 구문에는 있는 표시가 그 구문에만 없는 자리다. 그래서 조금 고쳐 쓰면
검사가 살아난다. N-43의 재현은 trait 객체의 메서드가 돌려준 span을 `for`로 돈다. 같은 일을 구체 타입의 필드로 하면
이렇다.

```cy
-- x10_direct_span.cy
type H3:
    xs []str

fn direct(h1 ^H3, h2 ^H3):
    for h1.xs |x|:
        h2.xs = {'zz'}
        print(x.len())

h := ^H3{xs: {'a'.repeat(30), 'b'.repeat(30)}}
direct(h, h)
```

```
panic: Cannot change `h2.xs` while a call or a loop up the stack borrows `h1.xs`, which shares its memory: the borrow would point to freed memory. Change it after that call or loop ends.

x10_direct_span.cy:7:9 direct:
        h2.xs = {'zz'}
        ^
x10_direct_span.cy:11:1 main:
direct(h, h)
^
exit=1
```

`h1`과 `h2`는 같은 객체를 가리키는 두 `^H3`이다. 이름이 다르므로 지역 변수 단위의 borrow 계수로는 충돌이 보이지
않는다(06장 4.9). 대신 `for`가 순회 대상 `h1.xs`의 자리를 실행 시간 표에 적어 둔다. 그 덕에 `h2.xs = …`가 같은 메모리를
보고 panic한다(`markLoop`, `src/sema_alias.zig:1131`). 순회 대상이 필드가 아니라 메서드의 결과여도, 수신자가 구체
타입이면 잡힌다.

```cy
-- x10_method_span.cy
type H3:
    xs []str
fn (scope &H3) items() -> scope [&]str:
    return self.xs.span()
fn viadyn(d ^H3, h2 ^H3):
    for d.items() |x|:
        h2.xs = {'zz'}
        print(x.len())
h := ^H3{xs: {'a'.repeat(30), 'b'.repeat(30)}}
viadyn(h, h)
```

```
panic: Cannot change `h2.xs` while a call or a loop up the stack borrows `d`, which shares its memory: the borrow would point to freed memory. Change it after that call or loop ends.

x10_method_span.cy:8:9 viadyn:
        h2.xs = {'zz'}
        ^
x10_method_span.cy:11:1 main:
viadyn(h, h)
^
exit=1
```

문구의 borrow 대상이 `h1.xs`에서 `d`로 넓어졌다. 시그니처 `-> scope [&]str`은 "결과가 수신자에 묶인다"까지만 말한다.
어느 필드인지 모르는 호출자는 수신자가 가리키는 객체 전체를 표시한다. 그러려면 주소와 크기가 필요하고, 크기는 타입
`H3`에서 정적으로 나온다.

`d`가 `^Dyn[Fst]`이면 그 크기를 모른다. 실제 타입이 실행 시간에 정해지기 때문이다. 0.5.13은 이 경우를 둘로 나눴다.
결과를 지역 변수에 담는 꼴은 'A method of the trait object `d` returns a borrow, which a local or a call that can change
the object can not keep: ...' 컴파일 오류로 막는다(`:1032`). `for`로 바로 도는 꼴은 표시 없이 통과한다. 결정 문서가 든
이유는 둘이다(`docs/decisions/project_alias_exclusivity.md`). 흔하고 대개 맞는 코드라 오류로 막기 어렵고, 표시하려면
VM이 객체 헤더의 type id로 크기를 찾아야 한다. 그 자리가 use-after-free로 남았다.

| 순회 대상 | 호출자가 아는 것 | 0.5.13의 처리 |
| --- | --- | --- |
| `h1.xs` | 필드의 주소와 크기 | 필드를 표시, 충돌은 panic |
| `d.items()`, `d ^H3` | 수신자의 주소와 크기 | 객체 전체를 표시, 충돌은 panic |
| `s := d.items()`, `d ^Dyn[Fst]` | 주소뿐 | 컴파일 오류 |
| `for d.items()`, `d ^Dyn[Fst]` | 주소뿐 | 표시 없음, 충돌은 use-after-free |

Rust라면 `items(&self) -> &[String]`의 결과가 살아 있는 동안 `self` 전체가 borrow된다. 그 판정은 lifetime으로 하므로
`dyn Fst`여도 크기가 필요 없다. 대신 `Rc` 두 개로 같은 객체를 바꾸는 코드는 `RefCell`을 거쳐야 하고, 그때의
`borrow_mut()` panic이 Cyber의 이 panic과 같은 자리다.

고칠 때까지 쓸 수 있는 꼴은 span을 꺼내지 않는 것이다. trait에 개수와 원소를 묻는 메서드를 두면 매번 값을 복사해 받는다.
그래서 도는 중에 객체가 바뀌어도 읽을 버퍼가 없다.

```cy
-- x10_trait_span_index.cy
type Fst trait:
    fn count() -> int
    fn item(i int) -> str

type H3:
    with Fst
    xs []str

fn (&H3) count() -> int:
    return self.xs.len()

fn (&H3) item(i int) -> str:
    return self.xs[i]

fn viadyn(d ^Dyn[Fst], h2 ^H3):
    i := 0
    while i < d.count():
        x := d.item(i)
        h2.xs = {'zz'}
        print(x.len())
        i += 1

h := ^H3{xs: {'a'.repeat(30), 'b'.repeat(30)}}
viadyn(h, h)
```

```
30
exit=0
```

둘째 반복에서 `count()`가 1을 돌려주어 루프가 끝난다. 안전해진 대가는 둘이다. 반복마다 동적 호출 둘과 원소 복사
하나(`str`은 참조 계수 증가)가 든다. 순회의 의미도 "시작할 때의 목록"에서 "지금의 목록"으로 바뀐다.

### 예제로 보기: 식의 모양이 검사를 끄는 경우 (N-56)

N-56은 `id(xs)[0] = E{…}`처럼 호출의 결과에 바로 쓰는 대입이다. 호출의 결과를 지역 변수에 담기만 해도 동작이 달라진다.

```cy
-- x10_slice_write.cy
type E:
    tags []str

fn id(es []E) -> []E:
    return es

xs := []E{E{tags: {'tag long string that is on the heap for sure'}}}
r := &xs[0].tags[0]
ys := id(xs)
ys[0] = E{tags: {'replaced long string that is on the heap'}}
print(r.*)
```

```
panic: Cannot change `ys[0]` while a local borrows `xs[0].tags[0]`, which shares its memory: the borrow would point to freed memory. Change it after the last use of that local.

x10_slice_write.cy:11:1 main:
ys[0] = E{tags: {'replaced long string that is on the heap'}}
^
exit=1
```

slice `[]E`를 값으로 돌려주면 버퍼는 복사되지 않고 공유된다. `ys[0]`과 `xs[0]`은 같은 메모리이고, `r`은 그 안의 `tags`
버퍼를 가리킨다. 이 꼴에서는 대입의 뿌리가 지역 변수 `ys`라서 표시와 검사가 모두 붙는다. `id(xs)[0]`에서는 뿌리가 이름
없는 임시 값이라 검사가 견줄 바깥 slice가 없다(`docs/decisions/project_alias_exclusivity.md` '남은 것'). 두 프로그램의
데이터 흐름은 같은데 하나는 panic, 하나는 segfault다. 7.1절이 말하는 "검사의 단위가 표면 문법"이 이 차이다. MIR처럼 임시
값에도 이름이 붙은 표현 위에서 검사하면 `id(xs)[0]`과 `ys[0]`은 같은 문장이 된다.

원래 하려던 일이 "바꾸기 전 값을 기억하기"였다면 borrow 대신 값을 잡는 것이 맞는 꼴이다.

```cy
-- x10_slice_write_ok.cy
type E:
    tags []str

fn id(es []E) -> []E:
    return es

xs := []E{E{tags: {'tag long string that is on the heap for sure'}}}
old := xs[0].tags[0]
ys := id(xs)
ys[0] = E{tags: {'replaced long string that is on the heap'}}
print(old)
print(xs[0].tags[0])
```

```
tag long string that is on the heap for sure
replaced long string that is on the heap
exit=0
```

`old`는 `str` 값의 복사다. 그래서 참조 계수로 자기 버퍼를 붙들고, `ys[0]` 대입이 옛 `E`를 해제해도 살아 있다. 마지막
줄이 새 문자열인 것이 `xs`와 `ys`가 버퍼를 나눠 갖는다는 증거다.

### 예제로 보기: 평가 순서가 값을 버리는 경우 (N-136)

메모리는 안전하지만 값이 사라지는 쪽이다. 0.5.14가 N-133을 고쳤는데도 인자가 borrow를 돌려주면 옛 순서가 남아 있다.

```cy
-- x10_borrow_arg_split.cy
type N:
    xs []int = {}

fn mk() -> ^N:
    return ^N{}

global R ^N = mk()

fn viewx(scope b &[]int) -> scope [&]int:
    R = mk()
    return b.span()

loc := []int{1, 2, 3}
R.xs.append(viewx(&loc))
print(R.xs.len())

v := viewx(&loc)
R.xs.append(v)
print(R.xs.len())
```

```
0
3
exit=0
```

첫 `append`를 단계로 풀면 다음과 같다.

| 단계 | 하는 일 | `R`이 가리키는 객체 | 값이 가는 곳 |
| --- | --- | --- | --- |
| 1 | 받는 쪽 `R.xs`의 자리를 찾는다 | 옛 객체 | |
| 2 | `viewx(&loc)`가 `R = mk()`를 한다 | 새 객체 | |
| 3 | 결과 span을 1의 자리에 덧붙인다 | 새 객체 | 옛 객체의 `xs`(곧 해제) |
| 4 | `R.xs.len()`을 읽는다 | 새 객체 | 0 |

인자를 지역 변수 `v`에 먼저 담은 둘째 `append`는 2가 1보다 앞서므로 3이 나온다. 사용자가 손으로 한 이 재배열을 N-133의
수정은 컴파일러가 하게 했다. 그 수정에서 빠진 것이 인자가 borrow를 돌려주는 호출이다. borrow는 미룬 계산을 담는 `_seq`에
넣을 수 없기 때문이다(위 표의 N-136 행).

언어 비교로는, 받는 쪽을 먼저 평가하는 것 자체는 흔한 선택이다(Java, Python은 받는 쪽 객체 참조를 먼저 잡는다).
Cyber에서 문제가 되는 것은 비일관성이다. 필드 대입 `R.xs = f()`는 새 객체에 쓰고 `R.xs.append(f())`는 옛 객체에 쓴다.
어느 순서든 하나로 정해져 있으면 함정이 아니라 규칙이다.

## 7. 결함 계통 분석

닫힌 242건과 열린 항목을 증상이 아니라 "어느 설계 선택이 그 결함을 가능하게 했는가"로 묶는다. 한 결함이 두 계통에 걸치면
더 가까운 쪽 하나에만 넣었다(F-11은 G가 아니라 M, F-158은 I가 아니라 B, F-166 · F-172는 A가 아니라 C). 건수는 표에 적은
닫힌 F 번호의 수이고, 열린 항목은 따로 적었다. 묶음의 근거가 되는 코드 위치는 각 소절에 있다(adade453 기준으로 다시
찾음, 코드 판독). 닫힌 F 항목의 묶음은 0.5.10 판 그대로다. 0.5.13의 상태는 "0.5.13에 열린 항목" 칸과 7.11절에 있다(닫힌
O 항목은 괄호 안에 적었다).

| 계통 | 설계 선택 | 닫힌 항목 | 건수 | 0.5.13에 열린 항목 |
| --- | --- | --- | --- | --- |
| A. 단일 전진 통과 borrow checking의 규칙 누락 | borrow · move를 sema가 AST → IR 한 번의 전진 통과로 검사, CFG 위 dataflow 없음 | F-14 · F-25 · F-100 · F-105 · F-162 · F-164 · F-165 · F-167 ~ F-170 · F-173 · F-174 · F-182 · F-183 · F-194 · F-216 · F-221 · F-227 · F-228 · F-239 · F-257(건전성 구멍 22), F-260 · F-261 | 24 | S-5(부분), N-43(0.5.14 뒤 고침) · N-56 · N-142(0.5.13 뒤 고침), N-136 · N-138, N-88(닫힘: O-3 · O-4) |
| B. 스택 이동 뒤 내부 포인터 | 스레드 스택을 연속 배열로 키우며 옮기고, `&T`는 그 안의 raw 주소 | F-01 · F-02 · F-10 · F-104 · F-136 · F-140 · F-156 ~ F-159 | 10 | 없음 |
| C. 사용자가 닿는 컴파일러 assert | 파서가 sema보다 넓게 받고, sema · bc_gen이 불변식 위반을 `panic`으로 처리 | F-12 · F-81 · F-89 · F-91 · F-92 · F-94 · F-103 · F-115 · F-117 · F-131 · F-149 · F-166 · F-172 · F-205 · F-223 · F-226 · F-238 · F-247 · F-250 · F-267 · F-270 | 21 | S-4, N-140(타입 검사의 빈칸, 0.5.13 뒤 고침) |
| D. 두 번째 해석기(cte) | 컴파일 타임 평가를 AST 해석기로 따로 구현 | F-20 · F-28 · F-112 · F-153 · F-197 · F-206 · F-207 · F-219 · F-242 · F-268 ~ F-272 | 14 | N-141(0.5.13 뒤), N-146(닫힘: O-20) |
| E. 실패 원자성 없는 세션 컴파일 | `persist_main` 세션이 컴파일러 상태를 이어 쓰고, 실패한 컴파일을 되감지 않음 | F-04 · F-05 · F-114 · F-118 · F-120 · F-177 · F-199 · F-202 · F-203, 0.5.10의 'Func already completed' | 9 + 1 | S-7, N-135, N-134(0.5.13 뒤 고침), N-143(0.5.13 뒤 고침) |
| F. 라이브러리로 쓴 복사 · 소멸 의미 | `@copy` · `@destruct`를 core.cy 템플릿이 `type.info` 종류로 갈라 구현 | F-26 · F-74 · F-79 · F-102 · F-148 · F-155 · F-161 · F-175 · F-233 · F-249 | 10 | 없음 |
| G. 고정 폭 인코딩 | IR · 바이트코드 · 토큰 필드를 u8 · i16 · u16 · 24비트로 압축 | F-08 · F-09 · F-24 · F-147 · F-190 | 5 | N-127 · N-128(부분)(닫힘: O-17) |
| H. 좁은 값의 64비트 칸 | `i8` · `i32` · `byte` 등을 64비트 칸에 두고 나머지 비트를 정의하지 않음 | F-82 · F-84 · F-85 · F-86 · F-87 | 5 | 없음(닫힘: O-21) |
| I. fiber 취소 패드 | 취소를 호출 지점마다의 cancel pad로 unwind | F-106 · F-107 · F-108 · F-110 | 4 | N-65 · N-69 · N-71 · N-81(누수), N-137, N-96(부분), N-143(0.5.13 뒤 고침) |
| J. 전역과 스레드 | 전역 변수는 VM에 하나이고 힙은 스레드마다 있는데, spawn은 인자만 검사 | F-188 · F-193 | 2 | N-124(0.5.13 뒤 고침), N-125 · N-126 · N-139(닫힘: O-1 · O-2) |
| K. 임시 끌어올림과 평가 순서 | sema가 임시 값을 앞 문장으로 끌어올림 | F-98 · F-176 · F-184 · F-191 | 4 | N-80 · N-81, N-133(0.5.13 뒤 고침) |
| L. 표면 문법의 우선순위 · 모호성 | Python에서 온 키워드 연산자와 C 계열 기호 연산자의 혼합, 괄호 없는 호출 · 타입 표기 | F-123 · F-154 · F-235 · F-244 · F-254 | 5 | 없음 |
| M. C로 쓴 VM의 undefined behavior · 플랫폼 상수 | `vm.c`의 정수 연산을 C 의미에 맡김, 아키텍처별 상수 | F-11 · F-99 · F-143 · F-152 · F-160 · F-220 · F-222 · F-258 · F-263 | 9 | S-1 · S-2(닫힘: O-22) |
| N. 구문 자리에 둔 신뢰 경계 검사 | 권한은 위험한 구문의 열거(`deny_*`)로, FFI 결과 검사는 직접 호출 자리에만 | F-06 · F-130 | 2 | S-6, N-145(닫힘: O-14 · O-15) |
| O. 단일 통과 안의 투기적 재분석 | 타입을 모르는 본문 · 인자를 한 번 분석해 보고 버린 뒤 다시 분석 | F-213 | 1 | O-23(부분), S-9(닫힘: O-19) |

나머지(진단 문구, API · 문서 불일치, 기능 결손)는 계통이라 부를 만한 공통 원인이 없다. O-16(vector 리터럴)과 O-18(탭
문구)은 한 자리의 실수라서 계통에 넣지 않았다. 둘 다 0.5.11에서 닫혔다. 다음 넷도 계통 밖에 두었다.

- N-83: pinned 클로저의 함수 포인터 사본이 샌다.
- N-103: `never` 값이 맞지 않는 자리의 오류 문구다.
- N-144: fiber 스택이 커질 때 드는 비용이 제곱으로 는다. B의 "옮기는 스택"이 낸 성능 쪽 대가다.
- N-147: 시험이 등록되지 않았다.

### 7.1 A. 단일 전진 통과 borrow checking

메커니즘. borrow 상태는 sema가 지역 변수마다 공유 계수와 배타 계수로 들고 다닌다(`src/sema_borrow.zig:966`
`bindBorrowLocal`, `:1058` `unbindBorrowLocal`). 검사는 borrow가 쓰이는 꼴에 따라 나뉜다.

- 지역 변수에 담는 borrow: `checkBindBorrow`(`:1363`)
- 필드나 원소에 넣는 borrow의 lifetime: `checkFieldBorrowOutlives`(`:1613`)
- shared borrow(`&T`)를 거친 쓰기: `placeThroughShared`(`:1249`) · `readThroughShared`(`:1222`)

lifetime의 끝은 이름의 마지막 사용이다. 결정 문서는 "IR 위 역방향 활성 분석을 따로 만들지 않는다"고
적었다(`docs/decisions/project_last_use.md` 결정 A). sema가 앞에서부터 상태를 따라가고, 뒤에서 다시 쓰면 오류로 잡는
방식이다.

결함이 생기는 꼴. borrow를 만들어 내는 표면 구문이 늘 때마다 "이 식의 결과는 누구를 borrow하는가(주인)"를 전파하는
규칙을 그 구문에 따로 써야 한다. 등록부의 구멍은 거의 모두 그 규칙이 빠진 구문이다. 옵션 감싸기와 `if` 식과 필드
대입(F-165), 여러 분기를 가진 식(F-170 · F-173 · F-174), `switch` 캡처(F-172), 클로저 캡처(F-162), 템플릿 함수
호출(F-182), `[N]&T`(F-183), span(F-221), choice payload(F-227), generator의 `yield`(F-228), 람다 반환(F-239),
`?.`(F-257), 맵 자리(F-260 · F-261)가 그렇다. fiber는 borrow를 받는 진입점이 하나 더 생긴 경우다(F-100 · F-105).

0.4.16의 "남은 구멍 조사"는 뿌리를 R1 · R3 ~ R6의 다섯으로 정리했다.

- R1: exclusive borrow(`&&T`)를 담은 컨테이너를 공유로 센다.
- R3: 힙 버퍼 속의 borrow를 보지 않는다.
- R4: 지역 변수마다 주인을 하나만 기록한다.
- R5: shared borrow를 거쳐 읽은 `&&`를 배타로 쓸 수 있다.
- R6: `&T`로 값을 바꿀 수 있다.

F-168이 R1 · R3 · R4 · R5를, F-169가 R6을 닫았다. 둘 다 깨지는 변경이었다(R6은 저장소에서 179곳 이상을 고침).

비교. Rust의 borrow checker는 MIR 위에서 돈다. 표면 문법은 HIR → MIR lowering에서 place · rvalue · 기본 블록 몇 종류로
줄어들고, NLL(RFC 2094, 2017)은 그 CFG 위의 liveness로 region을 계산한다. 새 문법이 생겨도 MIR로 내려가면 같은 검사가
적용된다. 그래서 검사해야 할 대상이 표면 구문의 수가 아니라 MIR 연산의 수로 묶인다. lowering이 틀리면 Rust에서도 구멍이
나지만, 그때 고칠 곳은 lowering 하나다.

Cyber는 sema 단계에서 이름과 문장 텍스트로 lifetime을 끊는다. 비용은 낮다(추가 패스 없음, 컴파일 시간에 거의 영향 없음).
대신 각 구문이 검사의 증명 의무를 하나씩 진다. 건전성 구멍 22건이 한 번에 닫히지 않고 구문마다 하나씩, 아홉 릴리스(0.4.4
~ 0.5.7)에 걸쳐 나온 이유가 이 차이다.

동적 보완. 정적 검사가 이름을 넘지 못하는 곳(전역 변수, `^T` 별칭)은 0.5.8 ~ 0.5.9에서 실행 시간 배타성 표시로
막았다(`src/sema_alias.zig`, `project_alias_exclusivity.md`). Swift SE-0176의 동적 exclusivity enforcement와 같은
방향이다. 다만 기록의 lifetime을 문장과 호출의 경계로 근사해서 0.5.10에서는 양쪽으로 어긋났다. 지역 변수에 담은
borrow에는 너무 짧았고(O-3, use-after-free와 호스트 abort), 조건식의 borrow에는 너무 길었다(O-4, 오탐). 둘은 0.5.11에서
닫혔다. 지역 변수에 담은 borrow는 그 지역 변수가 사는 동안 표에 남고(`ed97994f`), 조건식의 기록은 조건이 끝나면
지운다(`176ca913`).

정적 검사가 lifetime을 소스 텍스트로 근사하는 쪽의 오차는 안전 쪽으로만 난다(S-5). 0.5.11이 주석과 문자열은 뺐고, 같은
철자의 리터럴 필드 이름과 lambda 매개변수는 남았다.

동적 표는 0.5.11 ~ 0.5.13에 크게 넓어졌다(`sema_alias.zig` 288줄 → 3,000줄, 06장 4.9). 그동안 표시가 닿지 않는 자리마다
구멍이 하나씩 나왔다.

- slice 사본(N-56)
- trait 객체의 span 순회(N-43)
- builtin이 부르는 사용자 훅(N-5 · N-142)
- 루프 캡처(N-57)

정적 lifetime과 동적 기록을 한 lifetime 모델로 잇는 것이 남은 연구 과제다.

### 7.2 B. 스택 이동 뒤 내부 포인터

메커니즘. 스레드 스택은 `Value` 배열이고 넘치면 새 배열로 옮긴다(`src/thread.zig:1412` `growStackAuto`, `:1499`
`growStackPrecise`). `&T`는 그 배열 안의 raw 주소다. 옮길 때 고칠 포인터를 찾으려고 코드 생성기가 호출 지점마다 포인터
칸의 배치를 남긴다. 0.5.13은 `src/mir_bc.zig:2291` `setSiteLayout`이 그 지점에 살아 있는 MIR 지역 변수로 배치를
계산하고, `src/bc_emit.zig:1399` `push_site_ptr_layout`과 `:854` `mark_stack_ptr_regs`가 적는다. 0.5.10까지는
`bc_gen.zig`가 같은 일을 했다. 이 stack map에 빠진 칸이 하나라도 있으면 옮긴 뒤 옛 스택을 읽는다.

결함이 생기는 꼴. 포인터가 놓일 수 있는 새 표현이 생길 때마다 stack map을 넓혀야 했다.

- main 프레임과 간접 호출(F-10)
- `&&T` 지역 변수와 struct 안 포인터(F-104)
- pinned closure의 캡처(F-136)
- choice payload(F-140 · F-157)
- wasm32의 반쪽 레지스터(F-156 · F-159)
- 취소된 fiber의 프레임(F-158)
- generator 프레임(F-01 · F-02)

F-140과 F-159는 특히 교훈적이다. choice의 같은 칸이 case에 따라 포인터이기도 정수이기도 해서, 태그를 보지 않고 고치면
정수 값을 바꿔 버린다. 그래서 칸마다 태그 조건을 함께 기록한다(0.4.11).

비교. Go는 1.3에서 segmented stack을 버리고 contiguous stack으로 바꿨고, 스택을 복사할 때 컴파일러가 낸 정밀한 pointer
bitmap으로 포인터를 고친다. 같은 설계이고 같은 의무(모든 포인터 칸을 아는 것)를 진다. Go에는 태그 없는 union이 없어
F-140 꼴의 모호성이 생기지 않는다. 대안은 고정 크기 스택 + guard page(Rust 네이티브 스레드), 프레임을 힙에 두는
stackless coroutine, borrow를 (base, offset)으로 표현하는 것이다. Cyber는 깊은 재귀와 많은 fiber를 같이 싸게 하려고
옮기는 스택을 골랐고, 그 대가가 이 계통이다.

0.5.10 판은 "0.4.13 이후 새 항목이 없으므로 수렴한 것으로 보인다"고 적었지만 틀렸다. 0.5.12의 MIR이 레이아웃 계산을 새로
쓰면서 같은 꼴이 다시 나왔다. C 콜백 아래의 스택 이동(N-77)과, 포인터가 든 칸을 map이 빠뜨린 것(N-86의 trait 객체 둘째
레지스터, N-89의 `cunion` case, N-95의 `[..N]&T`)이다. 모두 0.5.12 ~ 0.5.13에서 닫혔다. 수렴한 것은 표현 집합이 아니라
생성기 구현이었다. 성능 쪽 대가도 하나 드러났다. 스택을 옮길 때마다 멈춘 fiber 전부를 걷는다(N-144).

### 7.3 C. 사용자가 닿는 컴파일러 assert

사용자가 쓴 소스가 컴파일러의 panic에 닿는 경로다. 세 가지가 있다.

- 파서가 받은 모양을 sema가 다 다루지 않는다(F-89 · F-92: 매개변수 · 캡처 자리의 이름 아닌 식).
- 선언 해석 중의 반쯤 만든 상태를 읽는다(F-205 · F-267 · F-270).
- 내부 불변식을 `std.debug.panic` · `unreachable`로 처리했다(F-81 · F-94 · F-172 · F-226).

임베딩 런타임에서는 컴파일러 panic이 호스트 abort다. rustc는 같은 상황을 ICE(internal compiler error)로 보고하고
컴파일을 끝내지만, 별도 프로세스라 호스트를 죽이지 않는다. Cyber는 같은 주소 공간이라 모든 AST 모양에 오류 경로가 있는
total한 sema가 필요하다.

0.4.4 ~ 0.4.5에서 이 계통을 몰아서 컴파일 오류로 바꿨다. 언어 서버는 키 입력마다 치다 만 소스를 받으므로(F-117) 이
경로의 퍼저 역할을 했다.

### 7.4 D. 두 번째 해석기

컴파일 타임 평가(cte)는 함수 본문의 AST 문장을 직접 해석한다(`src/cte.zig:29` `evalFunc`, `:59` `evalFuncBody`).
런타임은 같은 함수를 IR → 바이트코드 → VM으로 돈다. 두 구현이 같은 의미를 따로 구현하므로 어긋남이 조용한 오답이 된다.

- 복합 대입을 버렸다(F-20, 런타임 15, const 5).
- float × 정수 상수의 비트를 재해석했다(F-197).
- 0 나누기와 overflow가 Zig panic으로 호스트를 끝냈다(F-206 · F-219).
- `#var`의 타입 표기를 무시했다(F-242).
- 템플릿 깊이 제한을 호출 깊이에 썼다(F-268).

비교. Rust의 CTFE는 codegen과 같은 MIR을 Miri 계열 해석기로 돌려 의미를 공유한다. Clang의 constexpr
평가기(`ExprConstant.cpp`)는 Cyber처럼 AST 해석기이고 런타임 의미와 따로 유지된다. Zig의 comptime은 Sema가 ZIR을
해석하며 같은 분석기가 런타임 코드도 만든다. Cyber의 대안은 cte를 VM 위에서 바이트코드로 돌리는 것이다. 그런데 그러려면
선언 해석 중에, 곧 타입이 아직 다 정해지지 않은 때에 코드 생성을 해야 한다는 순환이 걸린다.

의미만이 아니라 자원 제한도 두 번 구현해야 한다는 것이 O-20이었다. VM의 fuel · interrupt · 스택 한도는 cte에 닿지 않아,
0.5.11이 cte에 평가 예산을 따로 넣어 닫았다(`project_compiler_limits.md`). 0.5.11 ~ 0.5.13의 N 항목에도 이 계통이
이어진다. cte 쪽의 어긋남(N-22 · N-33 · N-34 · N-40), 84825676 뒤의 N-141, N-40의 수정이 만든 Debug 빌드의
비용(N-146)이다.

### 7.5 E. 실패 원자성 없는 세션 컴파일

`persist_main` 세션은 앞 eval의 컴파일러 상태(심볼, 템플릿 인스턴스, 컴파일 타임 힙) 위에 다음 eval을 컴파일한다. 실패한
컴파일은 반쯤 만든 상태를 남긴다. 고친 방식은 대부분 되감기가 아니라 "다음 컴파일이 이어서 완성" 또는 "처음부터
reset"이었다(`src/compiler.zig:241` `first_compile_failed`, `:254` `last_compile_failed`, F-119 · F-120의 "Complete what
a failed compile left in caches"). 0.5.10의 고침(코드 생성 도중 실패한 컴파일 뒤 'Func already completed')도 같은
계통이다.

비교. Roslyn은 불변 `Compilation` 스냅샷에서 새 컴파일을 만들고, rust-analyzer는 salsa의 revision 기반 질의 DB로 실패를
격리한다. `project_compile_alloc_failure.md` "남은 것"은 "컴파일을 세션의 사본 위에서 하는 쪽"을 후보로 적었다.

0.5.13에도 같은 계통이 나왔다.

- 세션에서 실패한 템플릿 확장이 다음 입력을 실패시켰다(N-131, `compiler.dropFailedExpansions`로 닫힘).
- 세션이나 다시 쓰는 VM에서 전역 변수의 lifetime이 문제가 됐다(N-134 · N-135).
- 정리 도중의 panic이 VM을 `unwinding` 상태로 남겼다(N-143).

### 7.6 F. 라이브러리로 쓴 복사 · 소멸 의미

값의 복사와 소멸은 컴파일러가 만든 glue가 아니라 core.cy의 템플릿이 `type.info`의 종류로 갈라 구현한다. 종류 하나를
빠뜨리면 그 종류는 비트 복사가 된다.

- `^Dyn` 복사가 retain을 빠뜨렸다(F-74).
- NoCopy 원소의 vector가 `no_copy`를 물려받지 않았다(F-233).
- 지역 변수 `^T`를 `^Dyn`으로 감쌀 때 `semaOwn`이 없었다(F-249).
- 필드 기본값이 전역 변수를 공유했다(F-175).
- `p.* = r`이 관리 값을 복사하지 않고 넣었다(F-161).

Rust의 drop glue와 `Clone` derive, C++의 special member function, Swift의 value witness table은 컴파일러가 모든 타입
종류에 대해 빠짐없이 만든다. 라이브러리 방식은 확장할 수 있지만 `#switch`의 완전성(exhaustiveness) 검사가 없어, 빠진
분기가 조용히 기본 동작으로 떨어진다.

### 7.7 G · H. 표현 폭

G는 IR과 바이트코드를 작게 하려고 고른 필드 폭(지역 변수 id u8, 점프 i16, 문자열 길이 16비트, `Init.nargs` u8)이 넘칠 때
검사 없이 캐스트한 것이다. 닫힌 다섯 가운데 F-08 · F-09 · F-24는 한계를 컴파일 오류로 보고하는 것으로
닫았다(`src/chunk.zig:769` `checkJump`, `src/sema_local.zig:284` 'Too many local variables.',
`docs/decisions/project_compiler_limits.md`의 한계 표). Lua가 레지스터와 지역 변수 수의 한계를 컴파일 오류로 내는 것과
같은 선택이다. F-147은 원소가 300개인 리터럴도 바르게 만들도록 고쳤고, F-190은 지원하지 않는 비트 크기를 오류로
거절한다.

같은 꼴이 0.5.10의 토큰에 하나 남아 있었다. 시작 위치 24비트를 formatter만 검사했고(O-17), 0.5.11이 tokenizer에서 16 MiB
넘는 소스를 TokenError로 거절해 닫았다. 0.5.11 ~ 0.5.13은 한도를 더 채웠다. 값 크기 65535바이트(N-24), 큰 리터럴(N-127),
산술 체인(N-128)이다. 뒤의 둘은 남은 한도가 행에 있다.

H는 좁은 정수를 64비트 칸에 두고 상위 비트를 쓰레기로 두는 표현에서 나왔다. F-82 · F-84는 상위 비트를 보는 연산(`/` `%`
`>>`, float 변환)이 확장 없이 돈 조용한 오답이다. F-85 ~ F-87은 같은 표현에서 좁은 타입의 분기(`**`, `~`, `Map` 키)를
아예 구현하지 않은 rejects-valid다. 고친 방식은 "쓰는 자리에서 확장"이다(0.5.13은 `src/mir_bc.zig:1981` `widthBin`.
0.5.10까지는 `bc_gen.zig`의 `gen_width_binop` · `gen_i2f`). LLVM의 정수 type legalization(promote)이 같은 방식이고,
RV64의 W 명령은 반대로 정의 자리에서 부호 확장해 정규형을 유지한다. 쓰는 자리에서 확장하면 정의가 싸지만, 사용 자리를
모두 알아야 한다.

같은 선택이 struct의 칸에도 있어서, 좁은 필드가 든 워드의 나머지 바이트가 초기화되지 않았다(O-21). 0.5.11이 값을 만들 때
빈칸을 0으로 채워 닫았다(`src/bc_emit.zig:1427` `push_zero_gaps`). 레지스터에서는 모든 사용 자리가 컴파일러 안에 있지만,
메모리의 struct에는 raw pointer와 FFI라는 컴파일러 밖의 사용 자리가 있다.

### 7.8 I · J · K. fiber, 스레드, 평가 순서

I는 취소를 호출 지점마다의 cancel pad로 unwind하는 설계에서 나온 결함이다. 인라인이 패드를 잃거나(F-107) 패드 안의
`@deinit`이 다시 멈추는(F-106 · F-108) 경로다. 패드 안에서 스택이 옮겨지는 F-158은 B에 넣었다. C++ 예외의 landing pad와
같은 구조이고, Kotlin coroutine처럼 취소를 예외로 표현하지 않아 생긴 특수 경로들이다. cancel pad도 MIR에서 CFG 간선으로
다시 쓰이며 새 항목을 남겼다. 누수 넷(N-65 · N-69 · N-71 · N-81), 전역 변수의 필드에 부른 `&&self` 메서드가 멈춘 채
취소되면 그 필드가 빈 값으로 남는 것(N-137), 패드 안 `@deinit`의 panic(N-143)이다.

J는 spawn 스레드가 전역 변수를 쓰는 O-1 · O-2였다. F-188(spawn 결과를 부모 힙에 잠금 없이 복사)과 F-193(sync state
누적)은 값의 이동 경계에서 닫았다. 전역 변수라는 두 번째 공유 경로는 0.5.11이 실행 시간 검사로 닫았다(`GLOBAL_ADDR`:
spawn 스레드가 힙 값 전역 변수를 쓰면 panic). 0.5.13의 `s.spawn`(scope 스레드)이 이 계통에 새 표면을 더했고, 남은 것은
스레드의 끝과 정리가 겹치는 자리다(N-124 · N-125 · N-126 · N-139).

K는 sema가 임시 값을 앞 문장으로 끌어올리며 왼쪽 → 오른쪽 순서를 바꾼 것이다(`project_eval_order.md`가 왼쪽 → 오른쪽으로
정함). C는 피연산자 · 인자의 평가 순서를 정하지 않고, C++은 C++17이 일부 연산자의 순서를 정한 뒤에도 함수 인자 사이의
순서는 정하지 않았다. Java · C#은 정했다. Cyber는 정했으므로 끌어올림이 순서를 보존해야 한다는 의무가 생겼다. 0.5.13은
대입의 순서를 "키 → 우변 → 자리"로 정했다(N-64 · N-73 · N-79, `sema_assign.StorePlace`). 남은 어긋남은 셋이다.

- N-80: 문자열 전역 변수를 이어 붙일 때 왼쪽이 오른쪽 호출 뒤에 읽힌다.
- N-81: void 호출 인자가 뒤 인자보다 늦게 실행된다.
- N-133: 우변이 참조를 바꾸면 값이 옛 객체로 간다. 0.5.13 뒤에 고쳤다.

### 7.9 M · N · O. 열린 항목이 드러낸 계통

M은 `vm.c`가 정수 연산의 의미를 C에 맡긴 자리다. C의 undefined behavior(0으로 나누기, `INT64_MIN / -1`, 폭 이상의
시프트, 범위 밖 float → int)는 대상 명령의 동작이 우연히 같으면 드러나지 않다가 다른 아키텍처나 최적화에서 갈린다.
0.5.0이 나눗셈과 float 변환을 정의된 panic으로 바꿨고(F-220 · F-222), 시프트 횟수가 남아 있었다. 시프트는 0.5.11이 폭
이상이면 0으로 정의해 닫았다(O-22, `src/vm.c:1750` `CASE(LSL)`). 이 계통을 닫는 길은 Java · Go · WebAssembly처럼 언어
명세가 모든 정수 연산의 결과를 정하고, 구현이 그것을 명시적으로 계산하는 것이다.

N은 0.5.10 판에서 이름이 붙은 계통이다. 신뢰 경계의 검사를 "경계를 넘는 모든 값"이 아니라 "경계를 넘는 것으로 알려진
구문"에 두었다. 두 곳에서 드러났고 둘 다 0.5.11에서 닫혔다.

- 권한. `deny_raw_ptrs` · `deny_spawn` · `deny_ffi`는 각각 타입 · 키워드 · extern 호출이라는 구문을 막는 열거다(F-06을
  닫은 방식). 열거에 없는 효과인 컴파일 타임 파일 읽기는 통과했다(O-14, `src/builtins/meta.zig:577` `load_`). 0.5.11부터
  `meta.load`는 main 소스 디렉터리 밖의 경로를 거절한다.
- FFI 결과. error set 검사가 직접 호출 자리에만 붙어, 함수가 값이 되어 넘어가는 경로를 놓쳤다(O-15). 0.5.11부터
  `chk_err_set`은 함수 값 · 함수 union · trait 경로의 호출에도 붙는다(`src/mir_bc.zig:2236` 부근).

다만 둘 다 빈칸 하나를 메운 것이고 검사의 단위는 그대로 구문이다. 면제 판정은 여전히 uri 이름과 `is_builtin` 둘로 갈려
있고 대상 모듈이 늘었다(S-6: `retry` · `url` · `glob`). A와 같은 병이다. 검사의 단위가 구문이면 구문이 늘 때마다 빈칸이
생긴다.

대안의 계보는 capability다. 권한을 금지 목록이 아니라 전달되는 값으로 표현하면, 받지 않은 권한은 구문과 무관하게 쓸 수
없다. 이것이 object-capability 모델이다. 08장 8절 1번은 이 모델을 `project_error_sets.md`의 R 채널과 잇는다.

O는 03장 4.2가 "통과는 하나지만 국소적으로 투기한다"고 부른 패턴의 비용이다. 결과 타입을 추론하는 lambda는 본문을 검사해
보고 버린 뒤 다시 검사한다. overload는 후보마다 인자를 다시 분석하고, 모호성 검사는 probe로 후보를 맞춰 본다. 비용은 세
가지다.

- 재분석이 중첩되면 곱으로 는다(O-19, 0.5.11이 추론 결과를 메모해 닫음. 겹친 overload 인자는 N-31).
- 재분석에 부작용이 있으면 건너뛰어야 해서 검사에 빈칸이 생긴다(O-23). 호출식 인자는 0.5.11에서 닫혔고 연산 · `if` 식
  인자는 남았다. 닫힌 F-213은 반대로 템플릿 후보의 probe가 낸 거짓 모호 오류였다.
- 버린 분석의 흔적이 남는다(S-9).

대안은 분석을 부작용 없는 질의로 만들어 메모하는 것이고, rustc의 query 시스템이 가는 방향이다. 그러나 AST → IR을 한
통과로 만들며 문장을 끌어올리는 Cyber sema의 구조와 부딪친다.

### 7.10 설계자에게 주는 패턴

- 검사의 단위가 표면 문법이면 문법이 늘 때마다 구멍이 는다(A, C, L, N). 검사 단위를 작은 중간 표현이나 경계를 넘는 값
  자체로 내리면 구멍이 문법 수에서 IR 연산 수로 줄어든다.
- 표현을 아끼는 선택(옮기는 스택, 좁은 칸, 압축 필드, 라이브러리 복사 의미)은 모두 "모든 사용 자리를 안다"는 증명 의무를
  남긴다(B, F, G, H). 의무를 기계적으로 만드는 장치(stack map 생성기, 완전성 검사, 한계 검사)가 생긴 뒤에야 계통이
  수렴했다.
- 같은 의미를 두 번 구현하면 어긋난다(D). 의미만이 아니라 자원 제한도 두 번 구현해야 한다(O-20). 세션처럼 상태를 이어
  쓰면 실패의 원자성이 따로 필요하다(E).
- 의미를 구현 언어에 맡긴 자리는 그 언어의 undefined behavior를 물려받는다(M). 지금 값이 맞아 보여도 정의가 없으면
  결함이다.

### 7.11 0.5.11 ~ 0.5.13이 계통에 한 일

N 항목 147개를 같은 계통으로 읽으면 세 가지가 보인다. 행의 "뿌리" 칸으로 나눈 근사이고, F 항목처럼 하나씩 계통을
매기지는 않았다.

- A는 정적 규칙에서 동적 표로 무대를 옮겼을 뿐 같은 병이다. 0.5.11의 "빌림 마감"은 정적 검사의 빈칸(N-42 · N-46 · N-52 ~
  N-55의 back-edge · 깊은 borrow)과 동적 표의 빈칸(N-5 · N-6 · N-16 · N-43의 일부)을 구문 하나씩 닫았고, 0.5.13이 N-56의
  일부와 N-57 · N-61을 이었다. 표시가 닿는 구문을 열거하는 방식이라, 열거에서 빠진 자리가 0.5.13에 열려 있다. trait
  객체의 span(N-43), 호출이 돌려준 slice(N-56), borrow를 돌려주는 builtin 메서드 안의 사용자 훅(N-142)이다. 반대쪽
  오차는 오탐이다(N-138, 자리 자체의 borrow `r := &h.xs`).
- 코드 생성기를 다시 쓰면 닫힌 계통이 다시 열린다. 0.5.12의 MIR은 B(스택 map: N-77 · N-86 · N-89 · N-95), I(cancel pad:
  N-65 ~ N-67 · N-69 ~ N-72 · N-75 · N-81 · N-96 · N-137), K(평가 순서와 두 번 평가: N-64 · N-68 · N-73 · N-74 · N-79 ·
  N-80 · N-81 · N-133 · N-136)의 항목을 한꺼번에 냈다. 대부분은 조각마다의 리뷰가 바로 잡았고(0.5.12에 21개, 0.5.13에
  40개 닫힘), 남은 것은 cancel 경로의 누수와 평가 순서 몇이다. 0.5.13에서 트리 경로를 지운 뒤로는 두 생성기의 차분
  비교를 더 쓸 수 없다.
- E와 J는 "끝"에서 만난다. 프로그램 · eval · 스레드 · fiber가 끝날 때의 정리 순서가 0.5.13의 무거운 항목을 냈다. 전역
  변수의 소멸 순서와 세션(N-134 · N-135), 순환 panic과 살아 있는 스레드(N-124), 취소 중 `@deinit`의 panic(N-143), 시작
  안 된 `Thread`(N-125)다. 정상 경로의 의미는 시험이 촘촘하지만, 정리 경로는 경우의 수가 곱으로 늘어 시험이 성기다.

N-140은 어느 계통에도 깔끔히 들지 않는다. 이어지는 `case`의 payload 타입을 맞춰 보지 않은, 타입 검사 자체의 빈칸이다.
0.5.10에도 있었는데 세 번의 재판정과 리뷰가 지나쳤다. 건전성 구멍이 borrow 쪽에만 있다고 보고 탐침을 그쪽에 모은 것이
이유로 보인다.

## 8. 발견 경로와 방법론의 변화

옛 판의 등록부 행에 있던 "발견 경위"를 키워드로 나눈 근사치다. 지금 표에는 그 칸이 없다.

| 시기 | 주된 경로 | 성격 |
| --- | --- | --- |
| 0.4.3 ~ 0.4.5 | 이 학습 가이드(00 ~ 08장)의 소스 읽기와 재현, 할당 실패 퍼즈 | 약 60건. 호스트 abort와 조용한 오답이 대부분. 0.4.4는 이 표를 직접 입력으로 썼다 |
| 0.4.8 ~ 0.4.13 | 새 기능(fiber · `Scope`, 언어 서버, `json` · `time`) 구현 중 발견과 그 리뷰 | 구현 결함 위주 |
| 0.4.11 | tars-agent M0 스파이크(모델이 쓴 스크립트 실패 분석) | 약 15건. 진단 문구와 Python 습관(F-123 `not`, F-126 없는 메서드) |
| 0.4.16 | borrow 모델 "남은 구멍 조사"(탐침 132개) | 건전성 구멍. R1 · R3 ~ R6 |
| 0.4.18, 0.4.22, 0.5.2, 0.5.6 ~ 0.5.8 | `/code-review high` · `xhigh` 리뷰 라운드 | 약 60건. 0.4.18에서만 17건 |
| 0.5.3, 0.5.9 | 예제 작업 중의 에이전트 보고, 매뉴얼 예제 검증 | 표준 라이브러리 · 메타프로그래밍 |
| 0.5.9 이후 | Fable 서브에이전트 리뷰(구현 하나마다) | F-273 |
| 0.5.10(학습 가이드 재작성) | 학습 가이드 00 ~ 11장을 0.5.10 기준으로 다시 쓰며 한 소스 읽기와 재현 | O-14 ~ O-23, S-1 ~ S-12. 0.4.3 ~ 0.4.5와 같은 경로가 다시 열 건 남짓을 냈다 |
| 0.5.11 ~ 0.5.13 | 구현 하나마다의 서브에이전트 리뷰(N 행의 "… 리뷰"), MIR 조각 리뷰와 M4 감사, 열린 항목의 재실행(2026-12-22) | N-3 ~ N-139. 한 수정의 리뷰가 다음 항목을 내는 사슬이 길다(N-42 → N-46 → N-52 → N-56) |
| 0.5.13(이번 재판정) | 모든 항목을 0.5.13 바이너리로 다시 돌림, 학습 가이드 재검증 | N-140 ~ N-147. 문서화된 "한계"를 돌려 보니 segfault인 것 셋(N-43 · N-56 · N-142), 닫힌 항목의 회귀 하나(F-271 → N-146), 닫혔다고 적힌 행의 남은 꼴 셋(N-88 · N-96 · N-103) |

0.4.18 이후에는 코드 리뷰가 발견의 주된 원천이 됐다. 다음 릴리스 노트가 보여 준다.

- 0.4.18(`docs/releases/0.4.18.md` 5행): 두 번의 `/code-review high`
- 0.5.2(그 릴리스 노트의 5행): `0.4..0.5.1` 전체 리뷰에서 15건
- 0.5.6: 0.5.2 리뷰에서 미룬 여덟 가지 F-239 ~ F-246
- 0.5.7(149행): `/code-review xhigh`

리뷰는 특정 차분(diff) 범위를 읽으므로 "직전 기능이 만든 구멍"을 찾는 데 강하고, 탐침(0.4.16)은 "규칙의 빈칸"을 찾는 데
강했다. 건전성 구멍 23건 중 다수가 탐침과 리뷰에서 나왔고, 학습 가이드 단계의 발견은 crash와 wrong-code가 대부분이었다.

## 9. 닫힌 항목

닫힌 항목을 분류별로 나눴다. "축"은 3절의 설계 / 구현이다. 행의 한 줄은 증상이고, 고친 방식과 테스트는 커밋과
`docs/releases/<릴리스>.md`에 있다. 옛 판(0.4.2 기준 장문 표)의 상세 서술은 git
기록(`git show 4c1687af:docs/study/10-findings-register.md`)에 남아 있다.

0.5.13 재판정. 표마다 다섯째 칸 "0.5.13 검증"에 그 항목을 무엇으로 다시 확인했는지 적었다(3절의 표기). 재현 파일
이름(`fNNN_*.cy`)은 세션 scratchpad의 `ex/10f/`에 있고, 시험 경로는 adade453의 `src/test/` 기준이다. "시험 … 직접
실행"은 behavior 러너가 아니라 rs13 · dbg13 CLI로 그 시험 파일을 돌렸다는 뜻이다.

243행(닫힌 242 + F-60) 가운데 실행 확인 216, 회귀 시험 확인 15, 코드 판독 11, 해당 없음 1(F-60)이다. 다시 열린 것은
F-271 하나다(Debug 빌드만, "성능" 표와 N-146). 옛 재현이 지금 문법으로 컴파일되지 않으면 지금 문법으로 옮겼다. 그 뒤의
의도된 언어 변경으로 꼴이 바뀐 것은 행에 적었다(F-252의 trait 메서드 `o &Self`, F-119의 `print(!T)`, 좁은 정수 덧셈의
overflow panic).

macOS aarch64에서만 돌렸다. wasm32 · x86_64(AVX2) · Windows · Linux 전용 경로는 회귀 시험 확인이나 코드 판독이다.

### 건전성 구멍 (23)

| 번호 | 내용 | 축 | 닫은 릴리스 · 커밋 | 0.5.13 검증 |
| --- | --- | --- | --- | --- |
| F-06 | `as[Ptr[int]] 8` 역참조로 스크립트가 프로세스를 죽임(호스트 옵션 `deny_raw_ptrs`로 닫음) | 설계 | 0.4.4 · `534a0a9d` | 실행 확인(`f006_raw_ptr.cy`: CLI 기본은 지금도 'Segmentation fault at address 0x8', 의도된 상태) · 회귀 시험 확인(lib 시험 `src/lib_test/compile.zig` "deny_raw_ptrs rejects raw pointers in script chunks." 통과) · 코드 판독(`sema_expr.zig:978` `check_raw_ptr`) |
| F-14 | borrow 매개변수를 받는 generator의 use-after-return, `?&T`가 borrow로 취급되지 않음 | 설계 | 0.4.4 · `a7418c29` | 실행 확인(`f014_gen_borrow.cy`: 'A `generator fn` can not take the borrow type `&int` as a parameter. …' 컴파일 오류. 시험 `concurrency/generator_borrow_param_error.cy` · `generator_borrow_option_param_error.cy` · `memory/lift_borrow_option_error.cy` 직접 실행) |
| F-25 | borrow 계수가 죽은 코드라 과잉 거부와 과소 거부가 함께 남 | 설계 | 0.4.4 · `77d3e881` | 실행 확인(`f025a_ex_then_shared.cy`: 'Cannot borrow `a`. There is an active exclusive borrow to it.', `f025b_arg_borrow_ends.cy`: 인자 borrow 뒤 `a << 4` 통과. 시험 `memory/borrow_outlive_error.cy` 외 5개 직접 실행) |
| F-100 | 타입 경로 fiber 진입점이 borrow 매개변수 검사를 건너뜀 | 설계 | 0.4.9 · `83236a55` | 실행 확인(`f100_fiber_path.cy`: 'Cannot borrow a stack value across fibers. The parameter type is `&Job`. Use `^T`.' 시험 `concurrency/fiber_borrow_receiver_error.cy` 직접 실행) |
| F-105 | `Scope.start`가 borrow 인자를 검사 없이 받음 | 설계 | 0.4.9 · `ade55268` | 실행 확인(시험 `concurrency/scope_start_borrow_error.cy` · `scope_block_borrow.cy` · `scope_block_borrow_inner_error.cy` · `scope_block_borrow_exclusive_error.cy` 직접 실행. 따로 만든 재현은 없음: `Scope{}`를 직접 만들 수 없게 됨) |
| F-162 | `&T`를 캡처한 클로저와 borrow 필드를 둔 struct가 블록 밖으로 탈출 | 설계 | 0.4.16 · `17bf7879` | 실행 확인(`f162b_global_borrow.cy`: 'A global cannot hold the borrow type `?&int`. …' 시험 `memory/closure_borrow_return_error.cy` · `closure_borrow_outlive_error.cy` · `closure_borrow_scope.cy` · `borrow_struct_lit_outlive_error.cy` · `global_borrow_error.cy` 직접 실행) |
| F-164 | exclusive borrow 지역 변수를 거친 borrow의 dangling | 설계 | 0.4.16 · `d196b605` | 실행 확인(`f164_reborrow.cy`: `s := &r.xs[0]`에서 'Cannot borrow `f`. There is an active exclusive borrow to it.' 시험 `memory/reborrow_bind_error.cy` · `reborrow_ex_bind_error.cy` · `reborrow_scope_result_bind_error.cy` · `reborrow_temp.cy` 직접 실행) |
| F-165 | borrow를 담은 값이 option · if 식 · 필드 대입을 거쳐 lifetime을 벗어남 | 설계 | 0.4.16 · `d196b605` | 실행 확인(`f165_option_outlive.cy`: '`o` can not outlive `y`.' 시험 `memory/borrow_option_outlive_error.cy` · `borrow_if_expr_outlive_error.cy` · `borrow_field_outlive_error.cy` · `borrow_param_field_outlive_error.cy` · `borrow_store_outlive.cy` · `closure_borrow_field_outlive_error.cy` 직접 실행) |
| F-167 | 이미 만든 `&&T`의 사용 자리와 대입에 borrow checking이 없음 | 설계 | 0.4.16 · `5f5a130a` | 실행 확인(`f167_param_ex_use.cy`: 'Expected exclusive access. There is another active borrow to `r`.', `f167b_assign_while_borrowed.cy`: 같은 문구(`g`). 시험 `memory/ex_borrow_use*.cy` · `assign_*_while_borrowed_error.cy` 등 12개 직접 실행) |
| F-168 | exclusive borrow를 담은 값, 버퍼 속 borrow, 주인이 여럿인 컨테이너(R1 · R3 · R4 · R5) | 설계 | 0.4.16 · `c864481d` | 실행 확인(`f168_buffer_borrow.cy`: '`[]&int` keeps values of the borrow type `&int` in a buffer, …', `f168b_holder.cy`: 'Cannot borrow `f`. There is an active exclusive borrow to it.' 시험 `memory/borrow_in_buffer_error.cy` · `borrow_container_two_owners_error.cy` 등 6개 직접 실행) |
| F-169 | `&T`를 거친 관리형 값 변경(R6) | 설계 | 0.4.16 · `12056a81` | 실행 확인(`f169_shared_write.cy`: 'Cannot borrow exclusively through a shared borrow. Declare the borrow as `&&T`.', `f169b_shared_deref_assign.cy`: 'Cannot replace a managed value through a shared borrow. …' 시험 `memory/shared_borrow_*` 5개 · `deref_assign_local.cy` 직접 실행) |
| F-170 | 여러 분기의 borrow 식이 주인을 잃음 | 설계 | 0.4.18 · `4afd6761` | 실행 확인(`f170_switch_borrow.cy` · `f170b_if_expr.cy`: `a << i`에서 'Expected exclusive access. There is another active borrow to `a`.' 시험 `memory/borrow_switch_expr_*_error.cy` · `borrow_else_*_owner_error.cy` · `borrow_result_*_error.cy` 등 11개 직접 실행) |
| F-173 | `scope` 함수가 분기로 지역 변수의 borrow를 반환 | 설계 | 0.4.18 · `4da2b11b` | 실행 확인(`f173_scope_branch.cy`: 'Expected to return a borrow from the same scope as `p`.' 분기 순서를 바꿔도 같음. 시험 `memory/scope_return_*` 7개 직접 실행) |
| F-174 | 분기 식의 borrow를 필드에 넣으면 첫 주인만 대여 | 설계 | 0.4.18 · `f4cca264` | 실행 확인(`f174_branch_field.cy`: `a << i`에서 'Expected exclusive access. There is another active borrow to `a`.' 시험 `memory/borrow_branch_*` 5개 직접 실행) |
| F-182 | 템플릿 함수 호출의 인자 사이의 배타 충돌을 검사하지 않음 | 설계 | 0.4.18 · `378d9213` | 실행 확인(`f182_generic_args.cy`: 'Cannot pass an exclusive borrow of `a` with another argument that borrows `a`.' 시험 `memory/borrow_generic_*` 4개 직접 실행) |
| F-183 | `[N]&T`가 borrow 컨테이너가 아님 | 설계 | 0.4.18 · `26f2c7d8` | 실행 확인(`f183_vec_borrow.cy`: '`v` can not outlive `y`.' 시험 `memory/borrow_copy_out*` · `borrow_copy_loan_outlive_error.cy` 12개 직접 실행) |
| F-194 | borrow 컨테이너의 구멍 일곱 | 설계 | 0.4.18 · `5061296c` | 실행 확인(시험 `memory/borrow_place_assign_error.cy` · `borrow_place_copy_error.cy` · `borrow_place_field_copy_error.cy` · `borrow_place_valid.cy` · `borrow_unwrap_place_error.cy` · `borrow_via_copy_error.cy` · `borrow_via_place_error.cy` 직접 실행. 일곱 구멍의 원래 재현은 옛 판에 코드가 없어 따로 만들지 않음) |
| F-216 | 늦게 자리를 받은 컨테이너의 borrow가 마지막 사용 뒤 끝남 | 설계 | 0.4.23 · `394458a6` | 실행 확인(`f216_late_place.cy`: `a << 3`에서 'Expected exclusive access. There is another active borrow to `a`.' 시험 `memory/borrow_last_use_place*` 4개 직접 실행) |
| F-221 | span `[&]T`를 거친 관리형 원소 쓰기 | 설계 | 0.5.0 · `516c4091` | 실행 확인(`f221_span_managed.cy`: 'Cannot replace a managed value through a span `[&]T`, …', `f221b_span_append.cy`: 'Cannot borrow exclusively through a span `[&]T`, …' 시험 `memory/span_*` 4개 직접 실행) |
| F-227 | borrow payload를 담은 choice가 `scope` 없이 반환 | 설계 | 0.5.3 · `c183d0d1` | 실행 확인(`f227_choice_borrow.cy`: 'Returning a borrow container requires a `scope` modifier.' 시험 `memory/return_borrow_choice_scope_missing_error.cy` · `lift_borrow_choice_error.cy` 직접 실행) |
| F-228 | generator 변수의 borrow가 `yield`를 건넘 | 설계 | 0.5.3 · `c183d0d1` | 실행 확인(`f228_gen_borrow_yield.cy`: '`x` is borrowed across a `yield`. …' 시험 `concurrency/generator_borrow_across_yield_error.cy` · `generator_borrow_before_yield.cy` 직접 실행) |
| F-239 | 람다 · 함수 타입의 borrow 반환을 검사하지 않음 | 설계 | 0.5.6 · `4dd9d718` | 실행 확인(`f239_lambda_borrow.cy`: 'A lambda can not return a borrow (`&int`). …', `f239b_fn_type_borrow.cy`: 'A function type can not return a borrow. …' 시험 `memory/lambda_return_borrow*_error.cy` 3개 · `func_type_return_borrow_error.cy` 직접 실행) |
| F-257 | `r := n?.name_ref()` 뒤 `n = none`이 통과 | 설계 | 0.5.7 · `f96d3c2d` | 실행 확인(`f257_chain_borrow.cy`: `n = none`에서 'Expected exclusive access. There is another active borrow to `n`.' 시험 `memory/option_chain_borrow_assign_error.cy` · `types/option_chain.cy` 직접 실행) |

### use-after-free · dangling 등 메모리 손상 (12)

| 번호 | 내용 | 축 | 닫은 릴리스 · 커밋 | 0.5.13 검증 |
| --- | --- | --- | --- | --- |
| F-02 | `yield`를 넘는 관리 타입 지역 변수가 segfault | 구현 | 0.4.3 · `a2236c78` | 실행 확인(`f002_gen_managed.cy`: `ab1` · `ab1x` · `ab1x!`, 종료 0, dbg13 누수 없음. 시험 `concurrency/generator.cy` 직접 실행) |
| F-10 | 스택 재할당 때 main 프레임 · 간접 호출 지점의 포인터를 패치하지 않음 | 구현 | 0.4.4 · `c94f1569` | 실행 확인(`f010_main_ptr_patch.cy`: 깊이 20000 · 30000 재귀 뒤 main의 `&x`가 `43`을 읽음, 함수 값 호출 경로 포함. 시험 `functions/stack_grow_ptr_patch.cy` 직접 실행) |
| F-74 | `^Dyn[Trait]` 복사가 impl을 retain하지 않음 | 구현 | 0.4.4 · `e2a7515d` | 실행 확인(`f074_dyn_copy.cy`: `xs += d` · `xs << d` · `Array` 뒤 `27`, 종료 0, dbg13 이중 해제 없음. 시험 `types/trait.cy` 직접 실행) |
| F-93 | 컨테이너 범위 검사 누락으로 segfault · 조용한 메모리 손상(out-of-bounds, spatial) | 구현 | 0.4.5 · `0242bc25` | 실행 확인(`f093_case1.cy` ~ `f093_case12.cy`: `remove(5)` · `remove(-1)` · `a[-1..]`는 'Out of bounds index: …', `size_up(-1, 0)`은 'Invalid argument.', 음수 · `1 << 62` 길이는 'Invalid allocation length: …', `repeat(1 << 40)`은 'InvalidArgument' panic, `index_rune`은 `none`. 모두 종료 1 또는 0, abort 없음. 시험 `core/*_panic.cy` 12개 · `Array.cy` · `Buffer.cy` · `strings.cy` 직접 실행) |
| F-104 | 스택 이동 때 `&&T` 지역 변수와 struct 안 포인터를 패치하지 않음 | 구현 | 0.4.9 · `5f050c55`, 0.4.11(payload 칸) | 실행 확인(시험 `concurrency/fiber.cy` · `scope.cy` · `fiber_await.cy`를 rs13 · dbg13 CLI로 직접 실행. 스택 이동 배치에 기대는 결함이라 따로 만든 재현은 없음) |
| F-128 | `^[]T` 복합 대입이 타입 검사 없이 메모리 손상(type confusion) | 구현 | 0.4.11 · `f62dbfe2` | 실행 확인(`f128_ref_opassign.cy`: 'Expected type `^[]int`, got `[]int`. To change the value that `out` points to, write `out.* += ...`.' 시험 `vars/op_assign.cy` · `op_assign_ref_error.cy` 직접 실행) |
| F-136 | pinned closure 캡처가 스택 이동 뒤 옛 스택을 읽음 | 구현 | 0.4.11 · `a80b07ee` | 실행 확인(`f136_pinned_closure.cy`: 깊이 40000 재귀 뒤 클로저가 `10`을 읽음. 시험 `functions/closure_borrow_stack_grow.cy` 직접 실행) |
| F-156 | wasm32 스택 이동 때 4바이트 포인터가 둘 든 칸이 손상됨 | 구현 | 0.4.13 · `54b19355` | 실행 확인(native aarch64만: 시험 `functions/packed_borrow_stack_grow.cy` · `concurrency/scope_block_borrow_cancel.cy` 직접 실행) · 코드 판독(`thread.zig` · `mir_bc.zig`의 `ptr_hi`). wasm32 빌드로는 돌리지 않았다(결함이 드러나던 대상) |
| F-157 | choice 뒤 case의 벡터 payload에서 첫 원소만 패치 | 구현 | 0.4.13 · `6358b87b` | 실행 확인(시험 `functions/payload_borrow_stack_grow.cy` 직접 실행. 따로 만든 재현은 없음) |
| F-158 | 취소 패드의 `@deinit`이 스택을 옮긴 뒤 borrow가 옛 스택을 가리킴 | 구현 | 0.4.13 · `b506aa6f` | 실행 확인(시험 `concurrency/fiber_cancel_stack_grow.cy` 직접 실행. 따로 만든 재현은 없음) |
| F-260 | 자리 주소를 인자보다 먼저 계산(맵 재해시) | 구현 | 0.5.8 · `375de22e` | 실행 확인(`f260_place_order.cy`: `m['a'] += ins(&&m)`이 `11`, `xs[0].append(grow(&&xs))`가 `{1, 5}`, `f260b_global_place_order.cy`: 전역 변수 `G['a'].append(grow())`가 `{1, 5}`. dbg13도 같음. 시험 `core/map_place_order.cy` · `map_place_removed_panic.cy` 직접 실행) |
| F-261 | 전역 맵의 borrow를 지역 변수에 담기 | 구현 | 0.5.8 · `375de22e` | 실행 확인(`f261_global_place.cy`: '`&G['a']` borrows into a list or a map that a global holds, …' 컴파일 오류. 시험 `core/global_place_borrow_error.cy` · `global_get_or_put_borrow_error.cy` · `global_get_or_put_arg_error.cy` · `global_element_ex_borrow_error.cy` 직접 실행) |

### double free (9)

| 번호 | 내용 | 축 | 닫은 릴리스 · 커밋 | 0.5.13 검증 |
| --- | --- | --- | --- | --- |
| F-26 | `Array.append`가 복사해 `@deinit` 3회, NoCopy 원소 불가 | 구현 | 0.4.4 · `3979bb13`, 0.4.5 · `e46d0e39` | 실행 확인(`f026_append_deinit.cy`: 원소마다 `@deinit` 1회. 시험 `memory/array_append_move.cy` · `array_nocopy_elem.cy`와 `array_nocopy_*_error.cy` 4개 직접 실행) |
| F-79 | 부분 move 뒤 멤버에 다시 대입하면 값이 이중 파괴되거나 샘 | 설계 | 0.4.4 · `96007fe5` | 실행 확인(`f079_partial_move_reassign.cy`: `a2` · `a` 뒤 `deinit a` · `deinit a2` · `deinit b` 각 1회. 시험 `memory/partial_move_struct_fields.cy` · `partial_move_member_assign_block_error.cy` 직접 실행) |
| F-106 | `@deinit` 안에서 멈춘 fiber 취소가 `@deinit`을 한 번 더 부름 | 구현 | 0.4.9 · `46a0a4d1`, 0.4.11 · `a8bfc87f` | 실행 확인(`f106_deinit_suspend_cancel.cy`: `@deinit` 호출 수 `1`. 시험 `concurrency/fiber_cancel.cy` · `fiber_cancel_deinit.cy` · `fiber_in_progress_panic.cy` 직접 실행) |
| F-161 | `p.* = r`이 관리 값을 복사하지 않고 넣음 | 구현 | 0.4.15 · `e323ebaf` | 실행 확인(`f161_deref_assign.cy`: `p.* = r` 뒤 두 대상 모두 `{7, 8, 9}`, dbg13 이중 해제 없음. 시험 `memory/deref_assign_local.cy` · `slice_shared_buffer.cy` · `core/Slice.cy` · `Slice_resize_receiver.cy` 직접 실행) |
| F-175 | 필드 기본값이 global을 복사 없이 공유 | 구현 | 0.4.18 · `668ff8ea` | 실행 확인(`f175_field_default_global.cy`: `glob1` 다섯 줄, dbg13 이중 해제 없음. 시험 `types/struct_default_initializer.cy` · `struct_default_nocopy_global_error.cy` 직접 실행) |
| F-187 | `cyber-lsp` 쓰기 실패 시 응답 이중 해제, wasm32 overflow | 구현 | 0.4.18 · `3825c1e1` | 회귀 시험 확인(`src/lsp/transport.zig`의 "A failed write frees every queued message once and empties the queue."는 `zig build lsp-test` 69개 통과, `src/lib.zig`의 "A limit of the C API that does not fit a 32-bit usize is the largest one."는 lib 시험 214개 통과) · 코드 판독(`transport.sendAll`, `lib.stackLimitSlots`). wasm32로는 돌리지 않음 |
| F-233 | NoCopy 원소 vector가 비트 복사 | 설계 | 0.5.3 · `7a14a771` | 실행 확인(`f233_vec_nocopy.cy`: `w := v; take(w)`에서 원소마다 `@deinit` 1회, `f233b_vec_nocopy_use_after.cy`: '`v` was moved at 7:6. …' 컴파일 오류, `f233c_vec_array_elem.cy`: `[2]Array[int]` 이동 뒤 dbg13 이중 해제 없음. 시험 `memory/vector_nocopy_move.cy` · `vector_nocopy_copy_error.cy` 직접 실행) |
| F-249 | 지역 변수 `^T`를 `^Dyn`으로 넣으면 이중 해제 | 구현 | 0.5.7 · `871b82dc` | 실행 확인(`f249_dyn_local.cy`: `21` · `end`, dbg13 'double free' 없음. 시험 `types/dyn_ref_local.cy` 직접 실행) |
| F-251 | 중복 error set 선언 뒤 정리 segfault | 구현 | 0.5.7 · `62b1532a` | 실행 확인(`f251_error_set_twice.cy`: '`E` has already been declared as a `type`' 컴파일 오류, 종료 1, segfault 없음. 시험 `types/error_set_redeclare_error.cy` 직접 실행) |

### 조용한 오답 (37)

좁은 뜻의 wrong-code(컴파일러 · VM이 의미와 다른 코드를 냄)는 19건이다. 표준 라이브러리의 틀린 결과가 11건이다(F-71 ·
F-142 · F-150 · F-151 · F-160 · F-186 · F-198 · F-215 · F-218 · F-246 · F-266). 설계 축의 7건은 정의된 의미 자체가
함정이어서 의미를 바꿔 닫은 것이다. 행의 한 줄 증상으로 나눈 것이라 경계는 근사다.

| 번호 | 내용 | 축 | 닫은 릴리스 · 커밋 | 0.5.13 검증 |
| --- | --- | --- | --- | --- |
| F-01 | generator의 지역 변수가 `yield`를 넘어 보존되지 않음(10, 11, 11) | 구현 | 0.4.3 · `a2236c78` | 실행 확인(`f001_gen_locals.cy`: 10, 11, 12) |
| F-20 | cte가 복합 대입을 버림(런타임 15, const 5) | 구현 | 0.4.4 · `02f39e67` | 실행 확인(`f020_cte_op_assign.cy`: 런타임 15, `const` 15, 루프 합 45) |
| F-21 | 오버로드가 선언 순서로 첫 후보를 고름(잔여는 O-23) | 설계 | 0.4.4 · `cf4aa84a` | 실행 확인(`f021_overload.cy`: `float`을 먼저 선언해도 `show(n)`이 `int`. `f021b_ret_only.cy`: 반환만 다른 overload는 '`f` has already been declared with the same parameters. …' 컴파일 오류) |
| F-23 | 템플릿 캐시가 비-Type 인자에서 조기 return(`Buf[1,47]`이 `Buf[1,45]`) | 구현 | 0.4.4 · `1ec8d581` | 실행 확인(`src/test/types/template_const_params.cy`를 rs13으로 직접 실행, 종료 0. 지금 문법은 `type Buf[const A int, const N int]`) |
| F-24 | 65536바이트 이상 문자열 리터럴의 길이가 잘림 | 구현 | 0.4.4 · `10f8290b` | 실행 확인(`f024_long_str.cy`: 70000바이트 리터럴이 'String literal too long. A string literal can have at most 65535 bytes. …' 컴파일 오류) |
| F-71 | `int.parse('-5')`가 오류이고 빈 문자열은 0 | 구현 | 0.4.4 · `dfaab96a` | 실행 확인(`f071_int_parse.cy`: `-5` · `+7`은 값, 빈 문자열 · `-`만은 오류) |
| F-73 | `&&self` 메서드의 `Array` 필드 변경이 틀린 결과 · segfault | 구현 | 0.4.4 · `b8e9f759` | 실행 확인(`f073_exself_array.cy`: 앞에 `n int` 필드를 둔 struct에서 3, `{1, 2, 3}`. `src/test/types/method_mut_self_array_field.cy` 직접 실행도 종료 0) |
| F-76 | 64비트 초과 정수 리터럴이 조용히 wrap | 설계 | 0.4.4 · `aeded5b1` | 실행 확인(`f076_big_lit.cy`: 'Integer literal does not fit the target type.' 컴파일 오류. `f076b_big_lit_u.cy`: `r64` 목표는 `0xffffffffffffffff`, `u` 접미는 비트 패턴 -1) |
| F-82 | 좁은 정수 `/` `%` `>>`가 상위 비트를 읽음 | 구현 | 0.4.5 · `7af466ad` | 실행 확인(`f082_narrow_div.cy`: -4, -4, -3, 22, `0xfff`. `wrapping_add`로 넘친 `i8`의 `/` · `%`도 -28, -1) |
| F-84 | 좁은 정수 → float 변환이 넘친 상위 비트를 읽음 | 구현 | 0.4.5 · `ea8e2044` | 실행 확인(`f084_narrow_i2f.cy`: `float(i8 넘친 값)`이 -56.0, `float(byte(200) + byte(100))`이 44.0) |
| F-95 | 16진 리터럴을 float 목표가 10진으로 읽음, 위치 없는 오류(잔여는 O-9) | 구현 | 0.4.8 · `8d12090d` | 실행 확인(`f095_hex_float.cy`: 16.0, 5.0, 15.0, 255.0, 9223372036854776000.0. `f095b_range_noend.cy`: 위치 있는 'Expected range end. A range without an end is only allowed as a slice index.') |
| F-101 | r64 ↔ float 변환이 부호 있는 경로를 거침 | 구현 | 0.4.9 · `ec426a11` | 실행 확인(`f101_r64_float.cy`: `float(r64.ones)`가 18446744073709552000.0, `r64(1.0e19)`가 `0x8ac7230489e80000`) |
| F-113 | URL import의 해석된 uri가 쓰레기 | 구현 | 0.4.10 · `be7f11c1` | 실행 확인(`f113_url_import.cy`: 오류 문구에 uri가 그대로, 'Can not load `https://localhost:1/nonexistent_mod.cy`. error.ConnectionRefused'. 닫힌 로컬 포트로만 확인) |
| F-121 | 범위식이 포함 끝 · 방향을 잃음 | 구현 | 0.4.11 · `64ac86bc` | 실행 확인(`f121_range.cy`: `a[1..=2]`가 `{1, 2}`, `0..=3`이 `Range{start: 0, end: 4}`. `f121b_dec.cy` · `f121c_dec.cy`: 감소 범위는 컴파일 오류) |
| F-123 | `not`이 뒤 식 전체를 받음(`not a and b`) | 설계 | 0.4.11 · `b6c7f713` | 실행 확인(`f123_not.cy`: `not a and b`가 false, `not x or true`가 true) |
| F-132 | `'\0'`이 0x22 | 구현 | 0.4.11 · `bf5967db` | 실행 확인(`f132_nul.cy`: 길이 1, 바이트 0) |
| F-135 | `{1, 'a'}`가 `{1, 97}` | 설계 | 0.4.11 · `5de6c83a` | 실행 확인(`f135_mixed_list.cy` · `f135b_mixed_list.cy`: 'Expected type `int`, got `str`. A list literal without a type takes the type of its first element …' 컴파일 오류) |
| F-140 | choice payload 칸을 태그 없이 포인터로 패치(정수 값 변조) | 구현 | 0.4.11 · `04e9a60f` | 실행 확인(`src/test/functions/payload_borrow_stack_grow.cy`를 rs13으로 직접 실행, 종료 0. aarch64만) |
| F-142 | `int.parse`가 넘침을 검사하지 않음 | 구현 | 0.4.12 · `59da874e` | 실행 확인(`f142_parse_overflow.cy`: 20자리 수와 2^63이 `error.Overflow`, `int.min` · `int.max`는 값) |
| F-147 | 원소 256개 이상 리터럴의 뒤 원소가 틀림(u8 `nargs`) | 구현 | 0.4.12 · `7a0c9015` | 실행 확인(`f147_many_elems.cy`: 원소 300개 `[]int` · `Map[str, int]` 리터럴의 256 · 299번째가 맞음) |
| F-150 | `json`이 2^63 이상 `r64`를 음수로 냄 | 구현 | 0.4.12 · `715ec6e7` | 실행 확인(`f150_json_r64.cy`: `json.encode(r64.ones)`가 18446744073709551615, `json.to(r64, …)` 왕복 true) |
| F-151 | 대문자 지수를 쓴 JSON 수의 오류 종류가 다름 | 구현 | 0.4.12 · `715ec6e7` | 실행 확인(`f151_json_exp.cy`: `1E-999…`와 `1e-999…` 모두 `error.Type`, `1E+999…`는 `error.Overflow`) |
| F-154 | 괄호 묶음이 뒤 연산자를 모두 가져감(`a - (b) / 2 + 1`) | 구현 | 0.4.12 · `ea14352a` | 실행 확인(`f154_paren.cy`: `a - (b) / 2 + 1`이 9, `-(2) + 5`가 3) |
| F-159 | wasm32 choice 칸 반쪽 패치가 다른 case 값을 변조 | 구현 | 0.4.13 · `5f73444a` | 회귀 시험 확인(`src/test/functions/packed_borrow_stack_grow.cy`. wasm32 전용 결함이라 aarch64에서 직접 돌린 것(종료 0)은 그 경로를 지나지 않는다. wasm32 실행은 하지 못함) |
| F-160 | AVX2 바이트 검색이 128바이트 블록 넷째 조각을 놓침 | 구현 | 0.4.14 · `4d47ac76` | 회귀 시험 확인(`src/test/core/str_index_char_blocks.cy`, aarch64 직접 실행도 종료 0) · 코드 판독(`src/string.zig:141` `indexOfCharSimdFixed4`가 inline asm 없이 `@Vector` 코드). AVX2 x86_64 실행은 하지 못함 |
| F-171 | 필드 기본값을 리터럴 청크에서 해석 | 구현 | 0.4.18 · `23df09eb` | 실행 확인(`f171_field_default.cy`: 같은 이름의 지역 변수 `K := 100`이 있어도 기본값 7, 템플릿 `v T = T(3)`이 3 · 3.0. 다른 모듈의 기본값은 돌리지 않음) |
| F-186 | 음수 Duration의 곱이 panic, `json.to(f32)`가 inf | 구현 | 0.4.18 · `b98cbf23` | 실행 확인(`f186_duration.cy`: `time.seconds(-1) * 1000000`이 `-277h46m40s`, `json.to(f32, 1e39)`가 `error.Overflow`) |
| F-197 | cte float × 정수 상수가 비트 재해석 | 구현 | 0.4.20 · `07294398` | 실행 확인(`f197_cte_float_int.cy`: `2.5 * k`와 `k * 2.5` 모두 7.5) |
| F-198 | `os.set_env`가 자식 프로세스에 전달되지 않음 | 구현 | 0.4.20 · `b04c282a` | 실행 확인(`f198_set_env.cy`: `os.set_env` 뒤 `os.exec({'sh', '-c', 'echo $F198_X'})`의 출력이 1) |
| F-215 | 공개 `closed` 조작으로 다른 핸들을 닫음 | 구현 | 0.4.22 · `9165b1aa` | 실행 확인(`f215_closed.cy`: `f.closed = true`가 'Can not access the private field `closed` in `File`. …' 컴파일 오류) |
| F-218 | `Scanner.next_line()`이 끝나지 않거나 줄을 자름 | 구현 | 0.4.23 · `30800fda` | 실행 확인(`f218_scanner.cy`: 16바이트 버퍼로 9000바이트 줄이 든 파일을 읽어 네 줄(3, 3, 9000, 4바이트)을 내고 끝남) |
| F-222 | `int(NaN)` · 범위 밖 float이 플랫폼마다 다름 | 설계 | 0.5.0 · `5e60661f` | 실행 확인(`f222_float_to_int.cy` · `f222b_nan.cy`: 'The float is NaN or out of the range of `int`.' panic. `f222c_const.cy`: `const`에서는 같은 문구의 컴파일 오류. aarch64만) |
| F-235 | 시프트 우선순위(`1 << n - 1`) | 설계 | 0.5.3 · `7a14a771` | 실행 확인(`f235_shift_prec.cy`: `1 << n - 1`(n = 4)이 8, `a << seed % 1000`이 6) |
| F-242 | `#var x i32` 타입 표기를 무시하고, 다중 선언을 지원하지 않음 | 구현 | 0.5.6 · `2a863006` | 실행 확인(`f242_ct_var.cy`: `#var y str = 1`이 'Expected type `str`. Found `int`.' `f242b_ct_multi.cy`: `#a, b := 1, a + 1`이 3, `#var x i32`의 타입이 `i32`) |
| F-246 | `parse_duration`이 긴 소수에서 1 ns 틀림 | 구현 | 0.5.6 · `20978241` | 실행 확인(`f246_parse_duration.cy`: `0.00000000000089h`가 `3ns`, `0.000000000099999m`이 `5ns`) |
| F-259 | `m[k].append(x)`가 임시 복사에 적용 | 설계 | 0.5.8 · `fff4f48f` | 실행 확인(`f259_map_place.cy`: `m['a'].append`가 맵에 남아 `{1, 2}`, `&&` 메서드와 `c['k'].n += 5` 뒤 7) |
| F-266 | NUL 바늘 SIMD 검색이 끝 너머를 맞힘 | 구현 | 0.5.9 · `145d5672` | 실행 확인(`f266_nul_needle.cy`: `contains('\x00')`가 false, `'abc'.index('\x00')`가 none, 실제 NUL은 위치 2) |

0.5.13 검증 칸: 37건 모두 0.5.13(rs13, macOS aarch64)에서 닫혀 있다. 35건은 실행 확인이다(예제는 `ex/10f/`, 시험 파일을
직접 돌린 것은 경로를 적음). wasm32 전용 F-159와 AVX2 전용 F-160은 이 기계에서 그 경로를 돌릴 수 없어 회귀 시험 확인과
코드 판독으로 적었다. 두 시험 모두 `src/behavior_test.zig`에 등록돼 있고, adade453의 behavior 시험 1,739개가 통과한다(네
shard 합).

### 호스트 abort (51)

0.5.13(rs13, 표시한 것은 dbg13도)에서 다시 판정했다. 51건 모두 닫혀 있다. 실행 확인이 49건이고 회귀 시험 확인이
2건(F-138 · F-264)이다. 재현 파일은 `$EX/10f/`의 `fNNN_*.cy`이고, 시험 파일을 직접 돌린 것은 경로를 적었다. 세션
항목(F-04 · F-118 · F-120 · F-177)은 `cy.VM()`의 `persist_main` 세션을 스크립트에서 돌렸다. adade453의 behavior 시험
1,739개와 lib 시험 214개는 모두 통과한다. F-138의 커밋은 바로잡았다. 옛 판에는 같은 시각의 이웃 커밋인 `6a155275`가 적혀
있었고, 실제로 고친 커밋은 `118f0c62`("Set fp_end on every host call path, put bind methods in vtables")다.

| 번호 | 내용 | 축 | 닫은 릴리스 · 커밋 | 0.5.13 검증 |
| --- | --- | --- | --- | --- |
| F-03 | generator 안에서 난 panic의 unwind가 반환 슬롯을 1개로 가정해 abort | 구현 | 0.4.3 · `c8d85d6f` | 실행 확인(`f003_gen_panic.cy`: 'panic: boom'과 `gen` · `Generator.next` · `main` 프레임, 종료 1. dbg13도 같음) |
| F-04 | 첫 eval의 컴파일이 실패한 뒤 다음 eval이 SIGSEGV | 구현 | 0.4.4 · `f5f2d241` | 실행 확인(`f004_session.cy`: `cy.VM()` `persist_main` 세션에서 첫 eval이 구문 · 의미 오류로 실패한 뒤 다음 eval이 값 `3` · `10`, 실패한 `fn broken` 뒤의 eval도 `6`. dbg13도 같음). lib 시험 'Evals after a failed first compile.' 통과 |
| F-07 | spawn 스레드 안의 `await`가 `@panic("TODO")` | 구현 | 0.4.4 · `56af553f` | 실행 확인(`f007_spawn_await.cy`: spawn 스레드 안의 `await`가 `42`, panic은 'Spawned thread panicked: boom'으로 전달, 종료 1) |
| F-08 | u8 폭의 한계(지역 변수 257개 등)를 넘으면 컴파일러가 panic | 구현 | 0.4.4 · `04096230` | 실행 확인(`f008_locals257.cy`: 'Too many local variables. A function can have at most 256 locals, including hidden temporaries.', `f008_fields300.cy`: 'Too many fields. A struct can have at most 255 fields.', 지역 변수 200개는 정상) |
| F-09 | 점프 오프셋이 i16을 넘으면 런타임에 크래시 | 구현 | 0.4.4 · `8560b025` | 실행 확인(`f009_loop9000.cy`: 루프 본문 12,000줄이 'Function body too large. A jump can span at most 32767 bytecode slots. …', `f009_if17000.cy`: if 본문 40,000줄이 같은 문구의 65535) |
| F-11 | 호스트 함수를 값으로 호출할 때 `addr \| (1<<63)`의 UB로 segfault | 구현 | 0.4.4 · `dfaab96a` | 실행 확인(`f011_hostfn_value.cy`: `g := math.sqrt; g(16.0)`이 `4.0`) |
| F-12 | generator 밖의 `yield`가 컴파일러를 segfault시킴 | 구현 | 0.4.3 · `3aa5b400` | 실행 확인(`f012_yield_outside.cy`: '`yield` is only allowed in a `generator fn`.') |
| F-28 | `bool` · `EvalStr` · enum 타입의 `const` 템플릿 매개변수가 panic. 결과 타입의 이름이 바뀜 | 구현 | 0.4.3 · `ab8163bc`, 0.4.4 · `bb5d1a05` | 실행 확인(`f028_const_params.cy`: `bool` · `EvalStr` · enum `const` 매개변수의 인스턴스가 만들어지고, 그 이름이 `Flag[true]` · `Tag['hi']` · `Paint[Color.red]`. 이름이 바뀌던 쪽은 `src/test/meta/type_const.cy`를 직접 돌려 통과) |
| F-80 | 일부를 move한 값의 하위 필드를 읽으면 index out of bounds | 구현 | 0.4.4 · `96007fe5` | 실행 확인(`f080_partial_move_sub.cy`: `move t.b` 뒤 `t.a.name`이 `a`이고 소멸자는 두 번 돈다. dbg13도 같음) |
| F-81 | case나 필드의 이름이 중복되면 `Unsupported` panic | 구현 | 0.4.5 · `c02451d3` | 실행 확인(`f081_dup_enum.cy` · `f081_dup_field.cy` · `f081_dup_choice.cy`: '`red` has already been declared as a `enum_case`' 등 컴파일 오류). cunion은 회귀 시험 `types/cunion_dup_case_error.cy` |
| F-88 | 전역 변수의 초기화식이 초기화되지 않은 전역 변수를 읽으면 프로세스가 종료 | 설계 | 0.4.5 · `426a42a7` | 실행 확인(`f088_ginit_str.cy`: 'The initializer of `a` can reach `foo`, which accesses the global `b`. `b` is initialized after `a`.', `f088_ginit_self.cy`: '… which accesses `a` before it is initialized.') |
| F-89 | 잘못 쓴 선언 네 가지가 컴파일러를 종료시킴 | 구현 | 0.4.5 · `8da899db` | 실행 확인(`f089_1a` ~ `f089_4.cy` 일곱 개: 'Expected parameter name.' · 'Expected field name.' · 'Expected key value pair.' · 'Only a case of a choice can capture a payload.') |
| F-90 | `Array`에 `Slice`를 붙이면 stack overflow | 구현 | 0.4.5 · `ff5832f6` | 실행 확인(`f090_array_append_slice.cy`: `a.append(s)` · `a << s` · `a.append(s[..])` 뒤 `{2, 3, 2, 3, 2, 3}`) |
| F-91 | `#[cond]`로 빠진 선언을 쓰면 컴파일러가 종료 | 구현 | 0.4.5 · `ff5832f6` | 실행 확인(`f091_cond_fn.cy`: 'Undeclared variable `foo`.', `f091_cond_method.cy`: 'Can not find the symbol `foo` in `A`.'). 템플릿 인스턴스 쪽 (2) · (3)은 회귀 시험 `functions/cond_attr.cy` |
| F-92 | `for`의 인덱스 캡처 자리에 이름이 아닌 식을 쓰면 segfault | 구현 | 0.4.5 · `0242bc25` | 실행 확인(`f092_for_idx_a.cy` · `f092_for_idx_b.cy`: 'Expected a variable name for the index.') |
| F-94 | 타입 · 함수 심볼을 잘못 쓴 여덟 경우가 컴파일러를 종료시킴 | 구현 | 0.4.5 · `2e941e63` | 실행 확인(`f094_1a` ~ `f094_8.cy` 열다섯 개가 모두 컴파일 오류이거나 정상 종료. `type.info(Shape)`는 이제 값을 낸다(F-103). `[]Shape{}` · `Map[Shape, int]{}`의 문구는 0.5.13의 'The trait `Shape` is not the type of a value. …'(N-132)) |
| F-103 | `type.info`가 먼저 평가되면 abort. 최상위 `#switch` | 구현 | 0.4.9 · `0afc3e31` | 실행 확인(`f103_1.cy`: 맨 위 `#a := type.info(int)`가 정상, `f103_2.cy` · `f103_2b.cy`: 'Only compile-time statements are allowed in this context.') |
| F-108 | 취소 패드에서 `Scope.@deinit`의 합류가 다시 멈춰 panic | 구현 | 0.4.9 · `06b0cd7b` | 실행 확인(`f108_cancel_join.cy`: future를 기다리는 자식을 둔 `scope` fiber가 취소돼도 panic 없이 `error.Late`. dbg13도 같음). `src/test/concurrency/scope_block.cy`도 직접 돌려 통과 |
| F-110 | `scope` 블록을 일찍 빠져나간 뒤 fiber의 오류가 'Unwrapped error' panic | 구현 | 0.4.9 · `06b0cd7b` | 실행 확인(`f110_scope_exit.cy`: `return` · `break`로 나간 뒤 fiber의 오류가 `error.Inner` · `error.Loop`로 전파. dbg13도 같음) |
| F-112 | 컴파일 타임 호출에 문자열 인자를 넘기면 abort | 구현 | 0.4.10 · `414cdf74` | 실행 확인(`f112.cy`: '`type.info` does not support the type `EvalStr`.', `f112_b.cy`: `#a := f('abc')`가 정상 종료) |
| F-115 | 함수가 없는 trait에서 `Node.end()`가 overflow | 구현 | 0.4.10 · `84058918` | 실행 확인(`f115.cy`: 함수 없는 trait 선언을 짚는 오류의 캐럿 줄이 panic 없이 찍힘). 언어 서버의 hover 경로는 돌리지 않았다 |
| F-117 | 치다 만 소스가 컴파일러를 종료시킴(언어 서버 경로) | 구현 | 0.4.10 · `6f52fe32` | 실행 확인(`f117_1` ~ `f117_6.cy` 일곱 개: 'Expected type specifier.' · 'Expected an expression after `return`.' · 'Expected an attribute.' 등의 오류이거나 정상 종료). lib 시험 'Source that stops in the middle is a compile error, not a crash.' 통과. 언어 서버 시험(`src/lsp/test.zig` 'Half-typed source never crashes the server.')은 있지만 `lsp-test`는 돌리지 않았다 |
| F-118 | 해석에 실패한 템플릿 메서드가 인스턴스에 남아 세션이 abort | 구현 | 0.4.10 · `6f52fe32` | 실행 확인(`f118_session.cy`: 세션에서 `w.bad()`를 세 번 eval해도 같은 'Can not find the symbol `nope` in `int`.', 그 뒤 `w.v`가 `1`. dbg13도 같음) |
| F-120 | 세션에서 실패한 컴파일이 남긴 캐시 때문에 다음 컴파일이 종료 | 구현 | 0.4.11 · `dcedfc48` | 실행 확인(`f120_session.cy`: `Map` · `sort`를 펼치다 실패한 컴파일 뒤에 같은 템플릿을 쓰는 eval이 `9`, 없는 모듈의 `use`가 실패한 뒤 `use math`를 쓰는 eval이 `3.0`. dbg13도 같음). extern 모듈의 `redefinition` 쪽은 lib 시험 'A compile that fails leaves no state that the next compile trips on.' 통과 |
| F-131 | 잘못된 이스케이프가 맨 Zig 오류로 새어 나감 | 구현 | 0.4.11 · `bf5967db` | 실행 확인(`f131_a.cy` · `f131_b.cy`: 위치가 있는 'Invalid escape sequence `\\|`. …' · 'Invalid escape sequence `\xZZ`. …' 컴파일 오류). 세션을 유지하는 쪽은 회귀 시험 확인(`src/lib_test/session.zig`, lib 시험 전체 통과) |
| F-138 | `#[bind]` 메서드로 trait을 구현하면 vtable을 채울 때 panic | 구현 | 0.4.11 · `118f0c62` | 회귀 시험 확인(`src/lib_test/api.zig` 'A host function called through a function value reads its parameters first.'의 `#[bind] fn (&Box) measure`를 trait으로 호출하는 부분, lib 시험 214개 통과). 호스트 프로그램이 필요해 스크립트 재현은 만들지 않았다 |
| F-149 | 줄바꿈 없이 끝나는 파일에서 타입 선언을 안내하는 오류가 index out of bounds | 구현 | 0.4.12 · `715ec6e7` | 실행 확인(`f149_a` ~ `f149_c.cy`, 줄바꿈 없는 파일: 'To declare a typed variable, write `var x int = 5` or `x := int(5)`.' 등) |
| F-166 | 다른 모듈의 템플릿 본문이 전역 변수에 제자리 메서드를 부르면 index out of bounds | 구현 | 0.4.16 · `d196b605` | 실행 확인(`src/test/modules/import_template_take.cy`를 직접 돌려 통과, 종료 0) |
| F-172 | `switch` case의 캡처를 그대로 내주는 식이 index out of bounds | 구현 | 0.4.18 · `581cdfe8` | 실행 확인(`f172.cy`: `case .one \|p\| => p`가 `3`. dbg13도 같음) |
| F-177 | 세션에서 본문 컴파일에 실패한 함수를 값으로 쓰면 panic | 구현 | 0.4.18 · `2a13b2b1` | 실행 확인(`f177_session.cy`: 세션에서 `f := bad[bool]`이 실패한 뒤 `g := bad[bool]`, 호출, 함수 안에서의 사용이 모두 같은 컴파일 오류이고 `bad[int]`는 `7`. dbg13도 같음) |
| F-179 | `str.index_rune`이 surrogate에 panic하고 2 · 3바이트 rune을 찾지 못함 | 구현 | 0.4.18 · `3973f6ed` | 실행 확인(`f179.cy`: `'aé€b'`에서 `é`가 1, `€`가 3, surrogate `0xD800`은 `none`) |
| F-180 | toon의 `indent`가 0이면 0으로 나눔 | 구현 | 0.4.18 · `cde51cef` | 실행 확인(`f180.cy`: `toon.decode(…, {indent: 0}, …)`가 `error.Range`) |
| F-185 | `str.init_rune` 등에 범위 밖의 값을 넣으면 호스트가 종료 | 구현 | 0.4.18 · `9f876bb2` | 실행 확인(`f185_a.cy` · `f185_b.cy`: 'panic: Invalid rune: 2097152' · 'Invalid rune: 55296', 종료 1). `seek_pos(-1)`과 width가 큰 `Raw.fmt`는 다시 돌리지 않았다(기록 인용) |
| F-190 | 지원하지 않는 비트 크기, `meta.eval` 등이 호스트를 종료시킴 | 구현 | 0.4.18 · `85588116` | 실행 확인(`f190_a` ~ `f190_c.cy`: 'Unsupported bit size `24` for `Int`. Expected 8, 16, 32 or 64.' · 'Unsupported bit size `16` for `Float`. …' · '`meta.eval` is not supported yet. …'). `bind_lib` 거부와 4 GB 문자열은 기록 인용 |
| F-199 | 세션에서 앞 입력의 타입에 뒤 입력이 메서드를 선언하면 abort | 구현 | 0.4.20 · `618e58f5` | 실행 확인(`src/test/modules/cy_session_methods.cy`를 직접 돌려 통과, 종료 0) |
| F-203 | 세션에서 쓴 extern 함수가 호스트를 종료시킴 | 구현 | 0.4.20 · `01ae9f1d` | 실행 확인(`src/test/ffi/session.cy`를 직접 돌려 통과, 종료 0. macOS FFI 빌드) |
| F-204 | 가변 인자 extern 호출의 C glue가 컴파일되지 않아 abort | 구현 | 0.4.20 · `99d9849b` | 실행 확인(`src/test/ffi/variadic.cy`를 직접 돌려 통과, 종료 0) |
| F-205 | 이름으로 부르는 템플릿의 `type.info`가 panic | 구현 | 0.4.20 · `cba72701` | 실행 확인(`f205.cy`: 필드 타입이 `N[int]`인 struct의 맨 위 `type.info`가 정상. `src/test/meta/type_info_in_decl.cy`도 통과) |
| F-206 | cte에서 정수를 0으로 나누거나 overflow가 나면 호스트가 종료 | 구현 | 0.4.20 · `fae39ecb` | 실행 확인(`f206_a.cy`: 'Division by zero.', `f206_b.cy`: 'Integer overflow.' 컴파일 오류, `f206_c.cy`: `const z = 1 << 70`은 0. 시프트 횟수가 폭 이상이면 0이라는 것은 O-22를 고친 뒤의 의미다) |
| F-207 | cte에서 `symbol` const를 읽으면 panic | 구현 | 0.4.20 · `fae39ecb` | 실행 확인(`f207.cy`: `const z = s == symbol.a`가 `true`) |
| F-219 | cte의 `-(int.min)`이 panic | 구현 | 0.5.0 · `b38209a3` | 실행 확인(`f219.cy`: `const z = -m`이 'Integer overflow.' 컴파일 오류) |
| F-220 | 런타임의 `int.min / -1`이 C의 UB(x86에서 SIGFPE) | 설계 | 0.5.0 · `b38209a3` | 실행 확인(`f220_a.cy`: `int.min / -1`이 'panic: Integer overflow.', `f220_b.cy`: `int.min % -1`이 `0`. aarch64에서만 돌렸다. x86_64에서 SIGFPE가 나지 않는지는 다시 돌리지 않았다) |
| F-223 | `fn float() -> float`가 incorrect alignment panic | 구현 | 0.5.1 · `4d6f26b3` | 실행 확인(`f223.cy`: `fn float() -> float`가 `1.5`, `f223_b.cy`: 'Can not derive type from `foo`. Found `func`.') |
| F-226 | borrow를 거쳐 멤버를 `move`하면 index out of bounds | 구현 | 0.5.3 · `c183d0d1` | 실행 확인(`f226_a.cy` · `f226_b.cy`: 'Cannot move a member from a borrow. Move it from the variable that owns the value.') |
| F-238 | tuple 필드를 `use`로 임베딩하면 panic | 구현 | 0.5.4 · `34007acc` | 실행 확인(`f238.cy`: `type W(b use B)` · `type Name(v use str)`의 임베딩 메서드가 `7` · `3`) |
| F-247 | 연산자 메서드를 백틱 이름으로 호출하면 panic | 구현 | 0.5.7 · `95bc3b0d` | 실행 확인(`f247.cy`: ``a.`<`(b)``가 `true`) |
| F-250 | `?.` 결과가 임시 옵션을 borrow하면 panic | 구현 | 0.5.7 · `62b1532a` | 실행 확인(`f250.cy`: 'The result of `?.` can not borrow from a temporary option. Keep the option in a local first (`o := f()`, then `o?.x`).') |
| F-262 | `'A\xffΣ'.lower()`가 Zig assert에 걸림 | 구현 | 0.5.8 · `375de22e` | 실행 확인(`f262.cy`: `'A\xffΣ'.lower()`가 중단 없이 4바이트 문자열) |
| F-264 | 빈 span의 null 포인터를 캐스트 | 구현 | 0.5.9 · `0d67ab54` | 회귀 시험 확인(`src/test/core/empty_span_end.cy`). 스크립트의 `[]byte{}.span().len()`은 `0`(`f264.cy`)이지만, span을 네이티브 함수에 넘기는 원래 경로는 따로 돌리지 않았다 |
| F-267 | 맨 위 `#` 문의 `type.info`가 segfault | 구현 | 0.5.9 · `c277641e` | 실행 확인(`f267.cy`: 맨 위 `#info := type.info(Point).!struct`가 정상 종료) |
| F-270 | 해석하는 중에 undefined인 `TypeConst.type`을 읽음 | 구현 | 0.5.9 · `af54b747` | 실행 확인(`f270_a.cy` · `f270_b.cy`: 'The type `S` can not be used before its `const` body returns it.') |

### 잘못된 프로그램 수용(accepts-invalid) (5)

다섯 건 모두 0.5.13에서 컴파일 오류로 거부된다(실행 확인 5).

| 번호 | 내용 | 축 | 닫은 릴리스 · 커밋 | 0.5.13 검증 |
| --- | --- | --- | --- | --- |
| F-22 | trait 구현 검사가 매개변수의 타입과 개수를 보지 않음 | 구현 | 0.4.4 · `40bfa711` | 실행 확인(`f022_a` ~ `f022_c.cy`: 매개변수의 타입이 다르거나, 수가 적거나, 많은 경우가 모두 '`A` does not implement `fn scale(Scaler, float) -> float` from `Scaler`.') |
| F-30 | `-` 가시성이 함수 · 필드 · 변수에 강제되지 않음 | 설계 | 0.4.4 · `2646638d` | 실행 확인(`f030_a` ~ `f030_c.cy`: 다른 모듈의 `-fn` · `-` 필드 · `-global`이 'Can not access the private symbol `hidden` in `priv`. …' · 'Can not access the private field `x` in `T`. …') |
| F-196 | 왼쪽이 float인 산술이 오른쪽 타입을 검사하지 않음 | 구현 | 0.4.20 · `07294398` | 실행 확인(`f196_a.cy`: 'Expected `float`, found `str`.', `f196_b.cy`: 'Expected `float`, found `bool`.', `f196_c.cy`: `g += f`가 'Expected type `f32`, got `float`.') |
| F-201 | float 자리에 쓴 `symbol` · `error`가 수로 변환됨 | 구현 | 0.4.20 · `657d60fa` | 실행 확인(`f201_a.cy`: 'Expected `float`, found `symbol`.', `f201_b.cy`: 'Expected type `float`, got `symbol`.') |
| F-237 | 다른 모듈의 tuple이 가진 private 필드를 위치로 초기화할 수 있음 | 구현 | 0.5.4 · `07cb6a11` | 실행 확인(`f237.cy`: `p.Email{'x'}`가 'Can not access the private field `v` in `Email`. …') |

### 맞는 프로그램 거부(rejects-valid) (38)

0.5.13 검증 칸의 파일은 세션 scratchpad의 `ex/10f/`에 있다. 38건 모두 0.5.13 ReleaseSafe로 돌렸다. Debug 빌드로도 한 번
더 돌려 누수와 panic이 없음을 봤다. Debug에서 느린 것은 F-268의 `fib(25)` 하나다. ReleaseSafe는 0.12초, Debug는 약
30초이고 결과는 같다. "회귀 시험 확인"의 시험은 `src/behavior_test.zig`에 등록돼 있고, adade453의 behavior 시험
전체(1,739개)가 통과한다.

| 번호 | 내용 | 축 | 닫은 릴리스 · 커밋 | 0.5.13 검증 |
| --- | --- | --- | --- | --- |
| F-27 | 관리되는 구조체의 부분 move가 컴파일되지 않음 | 구현 | 0.4.4 · `19873949` | 실행 확인(`f027_partial_move.cy`: `move f.b` 뒤 `abc` · `123`) |
| F-72 | `Map.keys()`가 옛 문법이라 컴파일되지 않음 | 구현 | 0.4.4 · `dfaab96a` | 실행 확인(`f072_map_keys.cy`: `m.keys().len()`이 `2`) |
| F-83 | `Int.asr()`가 bc_gen의 TODO에 걸림 | 구현 | 0.4.5 · `c1485c82` | 실행 확인(`f083_asr.cy`: `(-8).asr(1)`이 `-4`, `i8(-8).asr(1)`이 `-4`, `(-1).asr(100)`이 `-1`) |
| F-85 | 좁은 정수의 `**`가 컴파일되지 않음 | 구현 | 0.4.5 · `ea8e2044` | 실행 확인(`f085_narrow_pow.cy`: `i8(2) ** i8(3)`이 `8`, `i16` · `i32`도 됨) |
| F-86 | 목표 타입이 float인 `~`가 컴파일되지 않음 | 구현 | 0.4.5 · `ea8e2044` | 실행 확인(`f086_float_bitnot.cy`: `float(~x)` · `var f float = ~x`가 `-6.0`, 목표가 `?int`이면 `-6`) |
| F-87 | `Map`이 `int` 외의 정수와 bool을 키로 받지 않음 | 구현 | 0.4.5 · `b63f36ee` | 실행 확인(`f087_map_keys_types.cy`: `i8` · `bool` · `byte` · `symbol` · `r32` · `i16` 키) |
| F-116 | private 필드가 있는 값의 `print`가 컴파일 오류 | 설계 | 0.4.10 · `6bb7ff8a` | 실행 확인(`f116_private_print.cy`: `print(v)` · `'%{v}'`가 `Vec2{x: 1, secret: 2}`) |
| F-119 | 관리 타입을 담은 `!T` 결과를 복사하지 못함 | 구현 | 0.4.11 · `dcedfc48` | 실행 확인(`f119_result_copy.cy`: `!str` 결과를 `y := x`로 복사해 `abc`. `print(g())`는 그 뒤의 결정으로 'Can not print `!str`. …' 컴파일 오류가 되어, 재현을 `print(g()!)`로 바꿨다). `Future[!str]`의 `await`는 lib 시험 `lib_test/await.zig` 'A host future of a result with a managed payload …'(lib 시험 214개 통과) |
| F-127 | 캡처가 있는 클로저를 `sort`에 넘길 수 없음(잔여는 O-8) | 설계 | 0.4.11 · `b6d7ca70` | 실행 확인(`f127_sort_closure.cy`: `^Map`을 캡처한 람다로 `keys.sort(…)`, 인자 없는 `sort()`, `'a' < 'b'`) |
| F-130 | 참조에 쓴 산술 연산자, `deny_raw_ptrs` 가드 | 구현 | 0.4.11 · `63e35e88` | 실행 확인(`f130_ref_arith.cy`: `n += 2`가 'Can not use `+` on `^int`. To change the value that `n` points to, write `n.* += ...`.'로 안내하는 오류, `f130b_ref_arith_ok.cy`: `n.* += 2`는 `3`). `deny_raw_ptrs` 가드는 lib 시험 `lib_test/compile.zig`(deny 설정 아래 `'xay'.trim({'x', 'y'})`, 통과) |
| F-144 | `?T` · `!T`를 반환하는 함수에서 단항 `-` | 구현 | 0.4.12 · `59da874e` | 실행 확인(`f144_unary_neg_ret.cy`: `!int` · `?int` · `?i8`을 반환하는 함수의 `return -x` · `return -5`) |
| F-145 | `!else` 블록이 NoCopy 결과를 복사 | 구현 | 0.4.12 · `59da874e` | 실행 확인(`f145_else_nocopy.cy`: `f() !else …` · `!else \|e\|:`이 `!Map[str, int]` 결과를 옮김) |
| F-146 | `meta.access`에 넘긴 `%T type` 인자 | 구현 | 0.4.12 · `59da874e` | 실행 확인(`f146_meta_access_type.cy`: `meta.access(T, meta.enum_name_eval(Tag))`, `%T type` 인자) |
| F-148 | private choice의 복사 · 해제가 오류 | 구현 | 0.4.12 · `7a0c9015` | 실행 확인(`f148_private_choice.cy`: 다른 모듈과 같은 모듈의 `-type … enum`을 복사하고 해제해 `3` · `2`) |
| F-155 | bool · enum 필드가 있는 구조체의 `==`가 'Unsupported' | 구현 | 0.4.12 · `dce3a707` | 실행 확인(`f155_struct_eq.cy`: `bool` · enum · `error` · `byte` · `r64` 필드가 있는 구조체의 `==` · `!=`) |
| F-192 | 수신자가 `&T`인 단항 연산자 | 구현 | 0.4.18 · `a8c26afa` | 실행 확인(`f192_unary_borrow_recv.cy`: ``fn (&Ix) `-`()``를 선언하면 `-a`가 `-3`) |
| F-200 | REPL에서 `use os` 실패 | 구현 | 0.4.20 · `01ae9f1d` | 실행 확인(`f200_repl_use_os.cy`: `cy.REPL.new(cli.new_vm())`에 `use os`와 `os.cwd()!`를 입력하면 '`bool` true') |
| F-202 | eval이 받는 소스를 `cl_vm_validate`가 거절 | 구현 | 0.4.20 · `618e58f5` | 실행 확인(`f202_which_private.cy`: uri가 다른 eval 뒤 `vm.which('t.a')`가 `a int  at turn1.cy:2:6`, 다음 eval의 `t.a`가 `1`). `cl_vm_validate` 쪽은 lib 시험 `lib_test/session.zig`의 F-202 부분(`vm_validate(vm, "_ = v.secret")`, 통과) |
| F-211 | 모듈 수준 연산자의 오른쪽에 온 리터럴 | 구현 | 0.4.21 · `3ad0cd31` | 실행 확인(`f211_free_op_right_lit.cy`: `c * 2` · `2 * c` · `c * -2`) |
| F-212 | 오른쪽 타입이 속한 모듈의 연산자 함수를 찾지 않음 | 구현 | 0.4.21 · `3ad0cd31` | 실행 확인(`f212_free_op_import.cy`: 다른 모듈 `Vec2`의 `3.0 * a` · `2 * a` · `'abc' * a`) |
| F-213 | 런타임 템플릿 오버로드에 모호하다는 거짓 오류가 남 | 구현 | 0.4.22 · `9165b1aa` | 실행 확인(`f213_template_overload.cy`: `pick(n)`이 `template`) |
| F-224 | infer 매개변수 `&&[]%T`가 제네릭으로 인식되지 않음 | 구현 | 0.5.1 · `4d6f26b3` | 실행 확인(`f224_infer_ex_borrow.cy`: `fn push_twice(xs &&[]%T, v T)`에 `&&nums`를 넘겨 `{1, 5, 5}`) |
| F-229 | 모듈 연산자의 왼쪽에 온 음수 리터럴 | 구현 | 0.5.3 · `f3b26613` | 실행 확인(`f229_neg_lit_left.cy`: `-2 * v`가 `-2.0`, `-2.5 * v`) |
| F-232 | NoCopy 원소의 `sort` · `reverse` · `join` | 구현 | 0.5.3 · `73a63ef9` | 실행 확인(`f232_nocopy_sort.cy`: `NoCopy` 원소 `Array`의 `sort(less)` · `reverse()`). `join`과 인자 없는 `sort()`를 거부하는 문구는 회귀 시험 확인(`src/test/memory/array_nocopy_join_error.cy` · `array_nocopy_sort_default_error.cy`) |
| F-236 | NoCopy 타입의 `<` 비교 | 구현 | 0.5.3 · `7a14a771` | 실행 확인(`f236_nocopy_less.cy`: `NoCopy` 타입의 `a < b`가 `true`) |
| F-240 | 전역 struct의 exclusive borrow를 거부 | 설계 | 0.5.6 · `da7c37b0` | 실행 확인(`f240_global_ex_borrow.cy`: 전역 struct의 `G.inc()` · `bump(&&G)`와 전역 `int`의 `bumpi(&&k)`가 `2 1`) |
| F-241 | 캡처하거나 전역 변수에 둔 `^T`의 `.*` 메서드가 'Expected parent local' | 구현 | 0.5.6 · `583a19be` | 실행 확인(`f241_ref_target.cy`: 캡처의 `acc.*.add(x)`, 전역 변수의 `G.*.add(2)`, `p &&int`의 `p.*`, 수신자를 값으로 받는 메서드를 borrow로 부른 `p.val()`) |
| F-243 | `Map[Object, V]`가 'Cannot cast a struct type' | 구현 | 0.5.6 · `f2b88651` | 실행 확인(`f243_map_object.cy`: `Map[Object, int]` 넣기 · 읽기) |
| F-244 | 한 줄 람다 본문이 인자 목록의 쉼표를 삼킴 | 구현 | 0.5.6 · `2db4ddcf` | 실행 확인(`f244_lambda_comma.cy`: `run(fn(): print(3), 2)`, 여러 줄 리터럴의 `f=fn(): g(), n=5,`, 인자 목록의 `o ?else: panic('x'), 2,`) |
| F-252 | `<`가 있는 trait을 선언만 해도 resolve depth 오류(회귀) | 구현 | 0.5.7 · `7bb77fb9` | 실행 확인(`f252_trait_less.cy`: trait의 ``fn `<`(o &Dyn[Less]) -> bool`` 선언이 컴파일됨). 원래 꼴인 `o &Self`는 0.5.10까지 컴파일됐다. 0.5.13은 이것을 'The trait `Less` is not the type of a value. It can not be the target of a borrow. …'로 거부한다(`f252b_trait_less_self.cy`). N-101 · N-102에서 의도한 변경이고, 'Maximum resolve depth reached.' 오류는 아니다 |
| F-253 | `== {..}`에서 오른쪽 리터럴이 대상 타입을 받지 못함(회귀) | 구현 | 0.5.7 · `651735fe` | 실행 확인(`f253_eq_literal.cy`: `[]i32{1, 2} == {1, 2}`, `xs == {{x: 1, y: 2}}`, `m == {b: 2, a: 1}` 모두 `true`) |
| F-254 | `(f !int)`를 newtype `f!int`로 읽음(회귀) | 설계 | 0.5.7 · `2f22d21d` | 실행 확인(`f254_field_bang.cy`: `type P(f !int)`의 `p.f!`가 `5`) |
| F-255 | `b.0.0`의 파싱 | 구현 | 0.5.7 · `9d6a6049` | 실행 확인(`f255_nested_newtype.cy`: `b.0.0`이 `4`) |
| F-256 | `with Ops` 연산자가 borrow를 거치지 못함 | 구현 | 0.5.7 · `cc01283b` | 실행 확인(`f256_ops_borrow.cy`: `ra < rb`, `ra + b`, `-ra`, `for xs \|&m\|: m < b`) |
| F-265 | `[N]T`의 끝에서 자른 빈 조각이 panic | 구현 | 0.5.9 · `0d67ab54` | 실행 확인(`f265_empty_end.cy`: `[3]int`의 `v[3..3]` · `v[3..]`의 길이가 `0`) |
| F-268 | cte의 호출 깊이가 템플릿 깊이 한도 20을 함께 씀 | 구현 | 0.5.9 · `c277641e` | 실행 확인(`f268_ct_depth.cy`: `const F = fib(25)`가 `75025`) |
| F-269 | cte의 문자열 연결과 `type_const` 초기화 | 구현 | 0.5.9 · `c277641e` | 실행 확인(`f269_ct_str.cy`: cte의 `'field' + str(i)`와 `Renamed[Foo]{field0: 1, field1: 'x'}`, `str(7) + 'th'`) |
| F-272 | type const의 이름 조회와 메서드 | 설계 | 0.5.9 · `728eb0a0` | 실행 확인(`f272_type_const.cy`: `Al.make().a`, `const C = Al.seven()`, `Box[Foo].seven()`). const 이름으로 선언한 메서드는 회귀 시험 확인(`src/test/meta/type_const_members.cy`) |

### 동시성 (2)

| 번호 | 내용 | 축 | 닫은 릴리스 · 커밋 | 0.5.13 검증 |
| --- | --- | --- | --- | --- |
| F-111 | `Fiber.wait_ready`가 다른 Future의 완료에 깨어남 | 구현 | 0.4.9 · `03d24f4e` | 실행 확인(`f111_wait_ready.cy`: 루트 블록에 그룹, 다른 Future를 기다리는 fiber, 완료하는 fiber를 두어도 멈추지 않고 `6`) |
| F-188 | spawn의 결과를 부모 힙에 잠금 없이 복사하고, 버린 Future에 씀 | 구현 | 0.4.18 · `d6a93539` | 실행 확인(`f188_spawn_send_test.cy`: 회귀 시험 `src/test/concurrency/spawn_send.cy`를 그대로 돌려 통과, `f188b_drop_future.cy`: Future 200개를 버린 뒤에도 정상). 경쟁 자체는 관찰할 수 없어 결과만 봤다 |

### 평가 순서 (4)

| 번호 | 내용 | 축 | 닫은 릴리스 · 커밋 | 0.5.13 검증 |
| --- | --- | --- | --- | --- |
| F-98 | 한 식 안에서 임시 수신자의 호출이 왼쪽→오른쪽 순서가 아님 | 구현 | 0.4.8 · `18dde37c` | 실행 확인(`f098_temp_recv_order.cy`: `mk 1` · `get 1` · `mk 2` · `get 2`, `say 3` 뒤 `mk 4`) |
| F-176 | 맵 키, 범위의 시작, callee가 뒤의 피연산자보다 늦게 계산됨 | 구현 | 0.4.18 · `621cabf3` | 실행 확인(`f176_key_callee_order.cy`: 맵 키 → 값, 범위 시작 → 끝, slice의 수신자 → 시작 → 끝, callee → 인자 순서. 포인터 인덱스는 회귀 시험 확인 `src/test/functions/eval_order.cy`) |
| F-184 | 복합 대입이 좌변을 두 번 계산 | 구현 | 0.4.18 · `d8d53a75` | 실행 확인(`f184_opassign_once.cy`: `ia[say(1)] += say(2)` · `geta(ha)[say(1)] += 1` · `ms[key('a')] += 10`에서 좌변을 한 번만 계산) |
| F-191 | 복합 대입의 좌변에 있는 사용자 연산자가 두 번 실행됨 | 구현 | 0.4.18 · `06782308` | 실행 확인(`f191_opassign_user_op.cy`: 인덱스 식의 사용자 `+` · `@index`가 한 번만 실행됨(`plus`, `index 0`)) |

### 누수 (12)

| 번호 | 내용 | 축 | 닫은 릴리스 · 커밋 | 0.5.13 검증 |
| --- | --- | --- | --- | --- |
| F-43 | `^T` 순환을 수거하거나 탐지하지 않음(끝에서 panic하기로 정책을 정했고 Weak는 두지 않음) | 설계 | 0.5.9 · `0cea0d33` | 실행 확인(`f043_cycle.cy`: `end` 뒤 'panic: Reference cycle: 2 heap objects are still alive after the program ended: `Node` x2. …', 종료 1. Linux musl도 같음). 회귀 시험 `memory/ref_cycle_panic.cy` · `concurrency/ref_cycle_spawn_panic.cy`도 등록돼 있고 통과한다 |
| F-97 | `yield` 식의 임시 값이 샘 | 구현 | 0.4.8 · `8de18b05` | 실행 확인(`f097_yield_temp.cy`: `yield mk(i).?`를 끝까지 돈 것과 첫 `yield`에서 버린 것 모두 dbg13에서 종료 0이고 남은 객체가 없다. `concurrency/generator.cy`도 dbg13으로 직접 돌려 통과) |
| F-102 | `main() -> T`가 돌려준 힙 결과가 해제되지 않음 | 구현 | 0.4.9 · `8e180b9e` | 실행 확인(`f102_main_result.cy`: `fn main() -> str`가 힙 문자열을 돌려줘도 dbg13 종료 0). lib 시험 'The VM owns what main returns and releases it.' 통과 |
| F-107 | 다른 청크에서 인라인된 코드의 호출 지점이 취소 패드를 잃음 | 구현 | 0.4.9 · `06b0cd7b` | 실행 확인(`src/test/concurrency/scope_block.cy`를 dbg13으로 직접 돌림: `check_group_cancel` · `check_join_cancel` 포함 통과, 종료 0) |
| F-114 | `cl_vm_compile`을 되풀이할 때마다 컴파일 타임 힙이 커짐 | 구현 | 0.4.10 · `6bb7ff8a` | 회귀 시험 확인(lib 시험 `src/lib_test/compile.zig` 'Compiling again and again with one VM does not grow its memory.', lib-test 214/214) |
| F-141 | `.?` · `!`로 꺼낸 관리 타입의 임시 값이 `==` · `for`에서 샘 | 구현 | 0.4.12 · `260f48e0` | 실행 확인(`f141_unwrap_temp.cy`: `g().? == 'x1'` · `!=` · `for f()! \|x\|:` 뒤 dbg13 종료 0. `core/unwrap_temp_release.cy`도 직접 돌려 통과) |
| F-153 | 타입이 맞지 않는 컴파일 타임 인자의 값이 샘 | 구현 | 0.4.12 · `f0300aa8` | 실행 확인(`f153_ct_arg.cy`: 'CompileError: Expected argument `type`, found `EvalStr`, when calling `fn size(type) -> int`.', dbg13 출력에 누수를 알리는 줄이 없음). 회귀 시험 `meta/type_size_str_arg_error.cy` |
| F-163 | 캡처가 둘 이상인 pinned closure가 샘 | 구현 | 0.4.16 · `17bf7879` | 실행 확인(`src/test/memory/closure_borrow_scope.cy`를 dbg13으로 직접 돌림: borrow 둘을 잡은 클로저 포함 통과, 종료 0). 비슷하지만 다른 누수는 N-83(함수 포인터 사본)이고 열려 있다 |
| F-193 | spawn으로 보내는 규칙이 서로 맞지 않고 `FutureSyncState`가 쌓임 | 설계 | 0.4.18 · `761270ae` | 회귀 시험 확인(lib 시험 `src/lib_test/limits.zig` 'The sync states of spawned threads are freed when both sides are done.') |
| F-209 | Linux에서 `os.resolve_path`의 fd가 샘 | 구현 | 0.4.21 · `33842c2f` | 코드 판독(`src/std/os.cy:1901-1903` `resolve_path`의 Linux 분기가 `File{fd: fd}`로 감쌈). macOS는 `f209_resolve.cy`(5,000회, `ulimit -n 256`)가 통과하지만 결함은 Linux 분기에 있었다. musl 빌드는 FFI가 꺼져 `lc.open`에서 panic하므로 Linux에서는 돌리지 못했다 |
| F-210 | panic하거나 중단된 eval의 파일 핸들이 닫히지 않음 | 구현 | 0.4.21 · `33842c2f` | 회귀 시험 확인(`src/cli.zig:774` 'A file that a panic sweeps is closed.'. 이번에 adade453에서 `zig build cli-test`를 돌려 20/20 통과) |
| F-248 | `type.of(...)`가 피연산자를 실행함 | 구현 | 0.5.7 · `4a40209f` | 실행 확인(`f248_typeof.cy`: `type.of(if (c) side() else 'y')` · `type.of(side())` · `type.of(c and side() == 'x1')`가 `str` · `str` · `bool`만 찍는다. `side`의 `ran`은 한 번도 찍히지 않는다. dbg13 종료 0) |

### 자원 제한 부재 (4)

| 번호 | 내용 | 축 | 닫은 릴리스 · 커밋 | 0.5.13 검증 |
| --- | --- | --- | --- | --- |
| F-40 | 스택 성장에 상한이 없음 | 설계 | 0.4.4 · `f03cf24c` | 실행 확인(`f040_recurse.cy`: 'panic: Stack overflow. The stack limit is 134217728 bytes.', 종료 1, 0.25 s, RSS 상한 1 GiB 안. Linux musl도 같음) |
| F-41 | C 호스트가 할당 상한을 걸 수 없음 | 설계 | 0.4.5 · `b7fdf554`, 0.4.23 · `7e095a84` | 회귀 시험 확인(lib 시험 `src/lib_test/limits.zig` 'cl_vm_set_memory_limit turns runaway allocation into a panic.' · '… covers spawned threads.' · 'cl_vm_init_mem runs a VM on the C memory functions of a host.', `alloc_fail.zig` 'An allocation that fails during an eval is an error, and the VM can be used again.'). CLI에는 한도 옵션이 없어 스크립트로는 돌리지 못했다 |
| F-181 | regex가 캡처 그룹 수에 비례해 GB 단위의 메모리를 씀 | 구현 | 0.4.18 · `48a12914` | 실행 확인(`f181_regex.cy`: 빈 그룹 `()` 4,000개짜리 패턴의 `regex.compile`이 `error.TooBig`, 300그룹 패턴은 컴파일과 검색이 됨, 0.04 s). 회귀 시험 `modules/regex.cy` |
| F-208 | 본문이 `pass`뿐인 `while:`을 interrupt · fuel이 멈추지 못함 | 구현 | 0.4.21 · `10f68eaa` | 회귀 시험 확인(lib 시험 `src/lib_test/limits.zig` 'cl_vm_set_fuel stops runaway loops and recursion.'). CLI에는 fuel · interrupt 옵션이 없음 |

### 무한 루프(hang) (1)

| 번호 | 내용 | 축 | 닫은 릴리스 · 커밋 | 0.5.13 검증 |
| --- | --- | --- | --- | --- |
| F-70 | `[]T.index`가 자기 자신을 불러 무한 루프 | 구현 | 0.4.4 · `dfaab96a` | 실행 확인(`f070_index.cy`: `[]int{3, 1, 2}.index(1)`이 `1`, 0.01 s) |

### 성능 (3)

| 번호 | 내용 | 축 | 닫은 릴리스 · 커밋 | 0.5.13 검증 |
| --- | --- | --- | --- | --- |
| F-109 | `Scope.run`이 끝난 fiber를 라운드마다 다시 훑음(제곱) | 구현 | 0.4.9 · `06b0cd7b` | 실행 확인(`f109_scope.cy`: 끝난 fiber k개와, k번 `suspend`하는 fiber 하나. k = 10,000에서 2 ms, 20,000에서 5 ms로 선형이다. rs10도 같음) |
| F-245 | 다중 대입의 `appended`가 버퍼를 재사용하지 않음(O(n²)) | 구현 | 0.5.6 · `9fb6e8b0` | 실행 확인(`f245_multi.cy`: `xs, n = xs.appended(i), n + 1`이 3만 · 6만 · 12만 번에서 4.8 · 3.3 · 6.6 ms로 제곱이 아님). 회귀 시험 `memory/slice_reuse_multi_assign.cy` |
| F-271 | 디버그 빌드에서 cte 호출의 할당에 51초 | 구현 | 0.5.9 · `af54b747` | 다시 열림(Debug 빌드만, 0.5.11부터). 실행 확인(`f271_cte.cy`: `const F = fib(25)`가 0.5.10 Debug 2.0 s, 0.5.13 Debug 29.6 s, f3dd45bc Debug 29.2 s. ReleaseSafe는 0.5.10 · 0.5.13 모두 0.13 s). `1e7303fb`(N-40)가 컴파일 타임 매개변수와 지역 변수마다 `CtParam` 칸을 할당하게 했다(`src/sema_resolve.zig:385` `newSlot`). 그래서 Debug 할당기가 스택 트레이스를 기록하는 비용이 돌아왔다. `Chunk.inline_eval_pool` 재사용은 그대로 있다. 이 회귀는 N-146이다 |

### 플랫폼 · ABI (7)

| 번호 | 내용 | 축 | 닫은 릴리스 · 커밋 | 0.5.13 검증 |
| --- | --- | --- | --- | --- |
| F-99 | wasm32에서 `CLValue`를 값으로 넘기는 ABI가 헤더와 다름 | 구현 | 0.4.8 · `8de18b05` | 코드 판독(`src/lib.zig:966` `cl_thread_retain(t, val: u64)`, `:1011` `cl_array_empty … u64`, `:1059` `cl_lift … u64`). wasm32 빌드는 돌리지 않았다 |
| F-143 | wasm32에서 `str.is_utf8` 등의 정수 캐스트가 panic | 구현 | 0.4.12 · `260f48e0` | 코드 판독(`src/heap.zig:901` `PtrSpan.items`가 `@truncate(self.ptr)`, `src/builtins/string.zig`의 `initPtrSpan` · `isUtf8`이 `span.items`를 씀). wasm32는 돌리지 않았다 |
| F-152 | wasm32에서 줄 읽기의 캐스트가 panic | 구현 | 0.4.12 · `715ec6e7` | 코드 판독(`src/std/io.zig:25` `indexOfNewLine(buf.items(u8))`가 같은 `PtrSpan.items`를 씀). wasm32는 돌리지 않았다 |
| F-189 | wasm32-freestanding 빌드 실패(지원 철회) | 구현 | 0.4.19 · `aeb58b66` | 코드 판독(`build.zig` · `docs/build.md`에 freestanding 타깃 없음, `docs/decisions/project_drop_wasm_freestanding.md`). 빌드는 돌리지 않았다 |
| F-217 | `os.stdin()` 등이 쓰레기 핸들을 돌려줌 | 구현 | 0.4.23 · `30800fda` | 실행 확인(`f217_std.cy`, macOS: `os.stdout().write` · `os.stderr().write`의 출력이 그대로 나오고 종료 0). Windows의 `GetStdHandle` 분기는 확인하지 못했다 |
| F-258 | aarch64 Linux의 `O_DIRECTORY` 값 | 구현 | 0.5.9 · `f6ee09dc` | 코드 판독(`src/std/libc.cy:121-126`: `linux_arm`이면 `O_DIRECTORY` 0x4000, 아니면 0x10000). musl 빌드는 FFI가 꺼져 `os.open_dir`을 Linux에서 돌리지 못했다 |
| F-263 | Linux의 `os.copy_file`이 구현되지 않아 panic | 구현 | 0.5.9 · `f6ee09dc` | 코드 판독(`src/std/os.cy` `copy_file`의 `#else` 분기가 읽고 쓰는 방식으로 복사). macOS 분기는 실행 확인(`f263_copy.cy`: `copy me`). Linux musl은 FFI가 꺼져 `lc.open`에서 panic하므로 돌리지 못했다. 회귀 시험 `modules/os_files.cy`는 macOS에서 통과 |

### 상태 손상 (1)

| 번호 | 내용 | 축 | 닫은 릴리스 · 커밋 | 0.5.13 검증 |
| --- | --- | --- | --- | --- |
| F-05 | `cl_vm_validate`가 VM을 reset해 세션의 변수를 지움 | 설계 | 0.4.4 · `707b03e1` | 회귀 시험 확인(lib 시험 `src/lib_test/session.zig` 'cl_vm_validate checks against the session without resetting it.') |

### 의미 정의 (3)

| 번호 | 내용 | 축 | 닫은 릴리스 · 커밋 | 0.5.13 검증 |
| --- | --- | --- | --- | --- |
| F-29 | 종료할 때 전역 변수의 `@deinit`이 main의 지역 변수보다 먼저 실행됨 | 설계 | 0.4.4 · `19873949` | 실행 확인(`f029_deinit_order.cy`: `end of main` → `deinit local b` → `deinit local a` → `deinit global`). 회귀 시험 `memory/program_deinit_order.cy`. 전역 변수끼리의 순서는 0.5.13 뒤에 선언의 역순으로 바뀌었다(N-134) |
| F-96 | `main() -> !T`의 오류가 버려짐. `trim`의 다중 구분자(trace 위치는 O-12) | 설계 | 0.4.8 · `a14e33c7` | 실행 확인(`f096_main_err.cy`: `fn main() -> !int`의 오류가 'panic: Unwrapped error `error.NotFound`.', 종료 1. `f096_trim.cy`: `'abc  \r'.trim_right({' ', '\r', '\t'})`가 `abc`, `'abc'.trim('')`이 끝남, 10만 개 `join`이 0.05 s). trace 위치는 O-12 |
| F-214 | 중단 요청에 멈추지 않는 스레드에서 `os.cmd`가 다시 실행됨 | 구현 | 0.4.22 · `9165b1aa` | 코드 판독(`src/std/os.zig:206` `cmdFailFor`, 호출 `:383` · `:397` · `:402`). 경로를 만드는 시험은 여전히 없음 |

### 진단 (16)

| 번호 | 내용 | 축 | 닫은 릴리스 · 커밋 | 0.5.13 검증 |
| --- | --- | --- | --- | --- |
| F-13 | 끝난 generator의 `next()`가 'unexpected 4' | 구현 | 0.4.3 · `a2236c78` | 실행 확인(`f013_gen_done.cy`: 끝난 뒤 첫 `next()`는 `none`, 그다음은 'panic: Generator is already done.', 종료 1) |
| F-31 | `meta.stack_trace()`가 바깥 프레임 둘을 지움(잔여는 O-7) | 구현 | 0.4.3 · `0ea223d9`, 0.4.4 · `ca4ea5b8`(`dump_frame`) | 실행 확인(`f031_stack_trace.cy`: `inner` · `outer` · `main` 세 프레임이 모두 찍힘). `dump_frame` 잔여는 O-7 |
| F-52 | 오류 요약에 ANSI 코드가 들어감. 맨 표현식의 값 반환을 적은 주석이 틀림 | 구현 | 0.4.5 · `ea06b925` | 실행 확인(`f052_ansi.cy`: 파이프로 받은 오류 출력에 ESC 바이트 없음). lib 시험 'Compile error summaries have no escape codes unless the host asks.' · 'cl_vm_compile_error returns the location of a compile error.' 통과 |
| F-62 | 덤프의 피연산자 위치가 명령이 1바이트이던 때를 기준으로 함 | 구현 | 0.4.4 · `ca4ea5b8` | 실행 확인(`f062_dump.cy`의 `cyber compile` 덤프: 뒤로 가는 `jump`가 `jmp @184`, `lnot` · `new` · `release` · `unwrap_addr`의 피연산자가 레지스터로 찍힘). 피연산자가 찍히지 않는 명령은 S-11 |
| F-63 | 트레이스에 찍힌 main 스택 크기가 0xAAAA(undefined 읽기) | 구현 | 0.4.3 · `07e66fad` | 실행 확인(trace13 `-v one.cy`: `vm: main stack size: 15`. 코드는 `src/vm.zig:916`) |
| F-75 | `print(slice)`가 타입 이름을 찍고, 정수 값인 float을 소수점 없이 출력 | 설계 | 0.4.19 · `cadd32f0` | 실행 확인(`f075_print.cy`: `print([]int{1, 2, 3})`이 `{1, 2, 3}`, `add(1.0, 2.0)`이 `3.0`, `1e21`이 `1000000000000000000000.0`, `dump(xs)`가 원소를 찍음) |
| F-122 | 리터럴 오류가 원인을 말하지 않음 | 구현 | 0.4.11 · `64ac86bc` | 실행 확인(`f122_a.cy`: 'Expected `=` between a key and a value. An initializer uses `key=value`, not `key: value`.', `f122_b.cy`: 'A list literal uses braces: `{a, b}` or `[]T{a, b}`.', `f122_c.cy`: 타입 없는 `{'a', 'b'}`가 `{'a', 'b'}`로 찍힘) |
| F-124 | `print(f())`가 `!T` 값 대신 타입 이름을 찍음 | 설계 | 0.4.11 · `b6c7f713` | 실행 확인(`f124.cy`: 'CompileError: Can not print `!str`. Unwrap it with `!` first, or handle the error with `!else` or `try`.') |
| F-125 | Python 습관(`for x in xs`)으로 쓴 코드의 오류 문구 | 구현 | 0.4.11 · `78b23f89` | 실행 확인(`f125_a.cy`: 'Expected `:` or `\|x\|:`. A `for` loop is written `for xs \|x\|:` or `for 0..n \|i\|:`, not `for x in xs:`.', `f125_b.cy`: 'Expected the element type of `[n]T`. A list literal uses braces: …') |
| F-126 | 없는 메서드 오류가 대안을 말하지 않음 | 구현 | 0.4.11 · `d91b0d35` | 실행 확인(`f126.cy`: 'Can not find the symbol `find` in `str`. Did you mean `index`?') |
| F-129 | 고칠 방법을 말하지 않는 오류 문구 10개 | 구현 | 0.4.11 · `63e35e88` | 실행 확인(10개 가운데 셋: `f129_a.cy` 'Undeclared variable `x`. To declare a new variable, write `x := ...`.', `f129_b.cy` 'Write `else cond:`, not `else if cond:`.', `f129_c.cy` 'Field `length` does not exist in `[]int`. Did you mean the method `len()`?'). 나머지 일곱은 기록 인용 |
| F-134 | 세션의 오류 문구 넷이 틀린 곳으로 이끎 | 구현 | 0.4.11 · `bf5967db` | 실행 확인(넷 가운데 셋: `f134_a.cy` 'Field `len` does not exist in `[]int`. Did you mean the method `len()`?', `f134_b.cy` '`not` takes a `bool`. Found `?int`. For an option, compare with `none` …', `f134_c.cy` 'Can not find the symbol `to_upper` in `str`. Did you mean `upper`?'). `persist_main` 캡처 문구는 기록 인용 |
| F-178 | 언어 서버가 오류가 있는 모듈의 진단을 빈 목록으로 덮음 | 구현 | 0.4.18 · `4b8d1e1b` | 코드 판독(`src/lsp/server.zig`의 `if (self.docs.contains(related)) continue;`, 시험 `src/lsp/test.zig:1812` 'Opening or closing a module with an error keeps its diagnostics.'). lsp-test는 이번에 돌리지 않았다 |
| F-230 | `print(Map)`이 내부 구조를 찍음 | 구현 | 0.5.3 · `73a63ef9` | 실행 확인(`f230.cy`: `print(m)` · `'%{m}'`가 `{'a': 1}`, `Array`가 `{1, 2}`, `print(&bag)`가 `Bag{m: {'k': 2}, a: {3}}`) |
| F-231 | NoCopy 원소의 `Array.pop` 힌트가 없는 메서드를 권함 | 구현 | 0.5.3 · `73a63ef9` | 실행 확인(`f231.cy`: 'Can not find the symbol `pop` in `Array[R]`. `pop` would copy the element out, and `R` can not be copied. Borrow an element with `&xs[i]` or `for xs \|&e\|:`, and remove it with `remove(i)`.') |
| F-234 | `str(Point)`의 오류 문구가 'Unsupported passStmt' | 구현 | 0.5.3 · `7a14a771` | 실행 확인(`f234.cy`: 'Can not convert `Point` to `str`. Interpolate it in a string for the text that `print` shows, or declare the type `with Display` and give it a `text()` method.') |

### API · 문서 불일치 (11)

| 번호 | 내용 | 축 | 닫은 릴리스 · 커밋 | 0.5.13 검증 |
| --- | --- | --- | --- | --- |
| F-32 | 문서에 있는 `try` 블록을 sema가 항상 거부 | 설계 | 0.4.4 · `e2998e91` | 실행 확인(`f032_try.cy`: `try:` … `else \|err\|:`가 `caught error.Negative`). 회귀 시험 `control_flow/try_block*.cy` |
| F-33 | `-cc` · `-tcc`가 실패하고 `cyber fmt`가 TODO panic | 설계 | 0.4.6 · `d81cd187` | 실행 확인(`cyber fmt f033_fmt.cy`가 파일을 제자리에서 다시 서식하고 종료 0. `cyber -cc one.cy`는 'error: The C backend (-cc) was removed. Run without the option.', 종료 1) |
| F-42 | fuel의 off-by-one(문서로 확정, 잔여는 O-10) | 설계 | 0.4.4 · 문서 | 코드 판독(`src/include/cyber.h:588` 'Limits each following eval to `fuel` checkpoints …', `docs/decisions/project_vm_interrupt.md` 17행 "n+1번째 검사점에서 멈춘다"). 잔여는 O-10 |
| F-50 | print 콜백의 첫 인자가 `CLThread*`가 아니라 VM | 구현 | 0.4.5 · `85a0f229` | 회귀 시험 확인(lib 시험 `src/lib_test/api.zig` 'print and eprint callbacks receive the running thread.') |
| F-51 | 헤더에만 있는 함수와 죽은 매크로 | 구현 | 0.4.5 · `85a0f229` | 회귀 시험 확인(lib 시험 `src/lib_test/api.zig` 'Every function declared in cyber.h is exported.') |
| F-53 | CLI가 내장된 소스 대신 디스크의 `core.cy`를 읽음 | 구현 | 0.4.7 · `919667f7` | 실행 확인(이 장의 모든 실행이 저장소 밖 디렉터리에서 `src/` 없이 rs13 하나로 돈다. 트레이스의 core 위치도 파일 경로가 아니라 `core:6783:12` 꼴) |
| F-65 | `Sendable` · `Future.get` · `aio` 등에서 문서와 코드가 다름 | 설계 | 0.4.5 · `5deafb4c` | 실행 확인(일부: `f065_spawn.cy`가 `float` · `bool` · enum · `symbol` 인자를 `spawn`으로 보내 `3.0`, 결과 타입 `Future[float]`) · 코드 판독(`docs/build.md` 22행 `zig build trace-test`, `docs/docs.md`에 `Future.get` 없음). 나머지 문서 정정은 기록 인용 |
| F-77 | 매뉴얼 예제 여럿이 실제 문법과 다름 | 설계 | 0.4.5 · `fa37ffdb` | 실행 확인(`f077_enum.cy`: `int(Color.green)`이 `1`, `var f Func[FN] = \|a\| a + k`가 동작, `print([]int{1, 2, 3})`, 끝에서 빠져나가는 `!else \|err\|:` 블록). 끝에 닿는 `!else` 블록은 'An `!else` block must not reach its end. …' 오류로 안내한다 |
| F-133 | `cl_thread_ret` 전에 매개변수를 읽으면 segfault | 구현 | 0.4.11 · `bf5967db` | 회귀 시험 확인(lib 시험 `src/lib_test/api.zig` 'A host function can read its parameters before it takes the return slot.') |
| F-137 | 함수 값으로 부른 호스트 함수에서 매개변수 순서 문제 | 구현 | 0.4.11 · `6a155275` | 회귀 시험 확인(lib 시험 `src/lib_test/api.zig` 'A host function called through a function value reads its parameters first.') |
| F-195 | C 백엔드가 아무것도 컴파일하지 못함(백엔드를 삭제) | 설계 | 0.4.19 · `54ce4f2e` | 실행 확인(`cyber -cc one.cy`가 'error: The C backend (-cc) was removed. Run without the option.', `cyber help`에 `-cc` · `-tcc` · 'Experimental' 없음) |

### 테스트 체계 (2)

| 번호 | 내용 | 축 | 닫은 릴리스 · 커밋 | 0.5.13 검증 |
| --- | --- | --- | --- | --- |
| F-64 | 수작업으로 적는 behavior 테스트 목록에서 빠진 파일과 죽은 테스트 | 구현 | 0.4.5 · `1f99ac64` | 실행 확인(목록 대조: `src/test`의 `.cy` 1,770개, 등록된 케이스 1,739개, behavior 통과 1,739/1,739). 당시의 미등록 · 죽은 파일은 정리된 그대로다(`control_flow/unreachable_error.cy`만 주석 처리로 남음). 다만 같은 꼴이 새로 생겼다. 0.5.13에는 등록되지 않은 시험 파일이 셋 있다(N-147) |
| F-139 | 오류 테스트 여덟 개가 등록되지 않음 | 구현 | 0.4.11 · `b450f535` | 실행 확인(같은 대조: 당시 여덟 개는 모두 등록돼 있음). 같은 꼴로 새로 생긴 미등록 파일 셋은 N-147 |

### 죽은 코드 (1)

| 번호 | 내용 | 축 | 닫은 릴리스 · 커밋 | 0.5.13 검증 |
| --- | --- | --- | --- | --- |
| F-61 | 죽은 코드와 모듈(`fiber.zig`, `map.zig`, `jit/` 등) | 구현 | 0.4.4 · `7a7ee183` | 코드 판독(`src/fiber.zig` · `src/map.zig` · `src/llvm_gen.zig` · `src/jit/` 없음, `getOrPushConst` · `consts_ptr` 없음. `src/vm.h:451`의 `Fiber`는 0.4.7에 되살린 stackful fiber가 쓰는 것이라 잔재가 아니다) |

### 결함 아님 (1)

| 번호 | 내용 | 축 | 닫은 릴리스 · 커밋 | 0.5.13 검증 |
| --- | --- | --- | --- | --- |
| F-60 | `ptr_table`의 용도를 오해함(결함이 아니고 문서를 바로잡음) | - | 해당 없음 | 해당 없음(0.5.13에서도 `ptr_table`은 스택 이동 보정용) |

### 닫힌 항목의 표본 재실행

닫힌 항목 몇 개를 0.5.13으로 다시 돌렸다(실행 확인). macOS aarch64의 rs13과 Linux aarch64 musl의 musl13에서 출력이 같다.

```cyber
-- closed_sample.cy
-- F-01: generator locals survive yield
generator fn gen() -> int:
    i := 10
    yield i
    i += 1
    yield i
    i += 1
    yield i
for gen() |v|:
    print(v)

-- F-20: compile-time compound assignment
fn sum() -> int:
    total := 0
    for 0..10 |i|:
        total += i
    return total
const k = sum()
print(k)

-- F-82: narrow int division
print(i8(-8) / i8(2))
print(i32(-7) % i32(4))

-- F-123: not binds like a unary operator
a := false
b := false
print(not a and b)

-- F-154: parenthesized group in the middle
x := 10
y := 4
print(x - (y) / 2 + 1)

-- F-266: NUL needle
print('abc'.index('\x00'))
```

```text
10
11
12
45
-4
-3
false
9
none
```

다음 셋은 panic으로 끝난다. 모두 종료 1이고 두 플랫폼에서 같다. 예제는 `f220.cy` · `f040_recurse.cy` ·
`f043_cycle.cy`다.

- F-220(`int.min / -1`): 'panic: Integer overflow.'
- F-40(끝없는 재귀): 'panic: Stack overflow. The stack limit is 134217728 bytes.'
- F-43(`^Node` 둘의 순환): 'panic: Reference cycle: 2 heap objects are still alive after the program ended: `Node` x2.
  …'

이 절 위 표들(누수부터 결함 아님까지 62건)의 `0.5.13 검증` 칸을 방법으로 세면 실행 확인 40, 회귀 시험 확인 10, 코드 판독
11, 해당 없음 1(F-60)이다.

- 실행 확인은 0.5.13 ReleaseSafe(rs13)로 했고, 누수 항목은 Debug(dbg13)로도 돌렸다. 0.5.13에서 프로그램 끝에 남은 힙
  객체는 빌드 모드와 무관하게 'Reference cycle: …' panic이 된다. N-83의 재현이 그렇게 끝난다. 그래서 종료 0이 곧 남은
  객체가 없다는 뜻이다. 예제 파일은 scratchpad의 `ex/10f/`에 있다.
- 회귀 시험 확인은 adade453에서 돌린 behavior 1,739/1,739 · lib-test 214/214 · cli-test 20/20 통과에 기댄다.
- Linux에서만 나던 결함(F-209 · F-258 · F-263)은 다시 돌리지 못했다. musl 빌드는 FFI가 꺼져 `os`의 libc 호출이 panic하기
  때문이다(S-2).

판정이 뒤집힌 것은 F-271(Debug 빌드의 cte 호출 비용) 하나다. 0.5.9에 닫혔지만, 0.5.11의 `1e7303fb`가 같은 꼴의 할당을
다른 자리에 다시 들였다. 그래서 0.5.13 Debug 빌드에서 `const F = fib(25)`가 약 30초 걸린다. 0.5.10 Debug는 2초였다. 배포
바이너리(ReleaseSafe)는 영향이 없다.

F-64 · F-139는 닫혀 있지만, 두 항목이 고친 것과 같은 꼴의 "등록되지 않아 돌지 않는 시험"이 새로 셋 생겼다.
`functions/inline_arg_order.cy` · `functions/inline_ptr_args_stack_move.cy` · `memory/coalesce_ptr_stack_move.cy`이고,
직접 돌리면 통과한다.

### 닫힌 O 항목 (14)

0.5.10 판이 5절에 열린 항목으로 실었지만 0.5.13에서는 닫혀 있는 O 항목이다. 14개 모두 0.5.11에 처음 든 커밋으로 닫혔다.
O-13만 코드 판독이고 나머지는 0.5.13 바이너리로 다시 돌렸다(O-14 · O-15는 adade453의 `libcyber.a`에 링크한 C 호스트로).
각 절은 원래 결함, 닫은 커밋과 결정 문서, 0.5.13의 동작, 남은 한계를 적는다. 예제는 세션 scratchpad의 `ex/10o/`에 있다.

#### O-1. spawn 스레드가 쓴 관리 타입 전역 (F-273)

닫힘. 0.5.11(`544fcbab`, 2026-12-11, `docs/decisions/project_spawn_globals.md`). 검증: 실행 확인(rs13 · dbg13) + 회귀
시험 확인(`src/test/concurrency/spawn_global_write_panic.cy` · `spawn_global_read_panic.cy` ·
`spawn_global_deinit_panic.cy` · `spawn_global_plain.cy`, 모두 `behavior_test.zig`에 등록).

원래 결함. spawn 스레드가 관리 타입 전역 변수에 새 값을 넣으면, 스레드가 끝난 뒤 그 전역 변수가 해제된 메모리를
가리켰다. 전역 변수는 VM에 하나이고(`src/vm.zig:78` `globals`) 힙은 스레드마다 따로다. 그래서 새 값은 spawn 스레드의
힙에 있고, 스레드가 끝나면 그 힙이 정리된다. `spawn`은 인자와 결과의 sendability만 보았다(core `@check_sendable`).

0.5.10에서 future를 await하면 0.5.9의 순환 검사가 틀린 진단('Reference cycle: 1 heap object is still alive after the
thread ended: …')으로 우연히 멈췄다. future를 버리면(`f273_no_await.cy`) 다음 `print(g)`가 'Segmentation fault at
address 0xaaaaaaaaaaaaaaa6'으로 호스트를 끝냈다(macOS 134, Linux 139). 스크립트만으로 호스트 프로세스를 끝내는 경로였다.

고친 방식. 힙 값을 담은 전역 변수(`Type.isManaged()`)는 main 스레드의 것으로 정했다. 그런 전역 변수의 주소를 얻는 명령
`GLOBAL_ADDR`(`src/vm.c:2029`)은 스레드 id가 0이 아니면 `zPanicGlobalOffMain`(`src/vm.zig:1586`)으로 panic한다. 컴파일
타임에 거절하는 안(호출 그래프 분석)과 전역 변수를 thread-local로 만드는 안은 버렸다(결정 문서 "버린 안").

```cyber
-- f273_spawn_global.cy
global g []str = {}

fn writer() -> int:
    g = {'x', 'y'}
    return 1

f := spawn writer()
print(f.await())
print(g)
```

0.5.13(종료 1):

```text
panic: Spawned thread panicked: A spawned thread cannot use the global `g`: a global that holds heap values belongs to the main thread. Pass the value as an argument of `spawn`, and send the result back through the future.

core:6476:5 Future.await:
    @await_(as[&FutureValue[T]] self.inner)
    ^
$EX/f273_spawn_global.cy:8:7 main:
print(f.await())
      ^
```

future를 버리는 `f273_no_await.cy`는 0.5.13에서 `{}` 두 줄을 찍고 종료 0이다(rs13 · dbg13 같음). spawn 스레드는 대입하기
전에 panic하고, await 없이 버린 future의 panic은 보고되지 않는다(`dropThreadResultQuiet`, `src/worker.zig:411`).

남은 한계(결정 문서 "남은 것", 일부 실행 확인). 검사는 접근할 때 하므로 스레드가 그 줄에 닿지 않으면 보고도 없다.
`Ptr[T]`는 검사 밖이다. 힙 값을 담지 않은 전역 변수(`global n int`)는 spawn 스레드가 그대로 읽고 쓴다.
`spawn_global_int.cy`에서 spawn 스레드가 `n += 1`을 한 뒤 main의 `print(n)`은 `1`이다. 이때 메모리 안전은 지켜지지만,
워드 하나를 두고 벌이는 경쟁은 언어가 막지 않는다. 버린 future의 panic이 조용한 것과 panic trace가 await 자리만 가리키는
것도 그대로다. 공유 가변 상태를 위한 동기화 타입은 계획으로만 있다.

#### O-2. spawn 스레드와 main이 같은 전역을 동시에 쓴다 (신규 N-2)

닫힘. 0.5.11(`544fcbab`, O-1과 같은 커밋 · 결정 문서). 검증: 실행 확인(rs13, 여섯 번 순차 실행 모두 같은 panic) + 회귀
시험 확인(`src/test/concurrency/spawn_global_read_panic.cy`).

원래 결함. O-1과 뿌리가 같다. 쓰기가 아니라 읽기만 해도, 다른 스레드가 같은 전역 컨테이너를 키우면 data race였다.

```cyber
-- probe_spawn_global_race.cy
global names Array[str] = {'a', 'b'}

fn reader() -> int:
    total := 0
    for 0..2000:
        for names |&s|:
            total += s.len()
    return total

f := spawn reader()
for 0..20000 |i|:
    names << 'item%{i}'
print(f.await())
```

0.5.10에서는 결과가 실행마다 달랐다. macOS에서는 아홉 번 가운데 여덟 번이 'Out of bounds index: N'이었고, 한 번은
'Segmentation fault at address 0x148' 뒤에 abort했다. Linux에서는 가끔 정상으로 끝났다. 0.5.13에서는 여섯 번 모두
결정적으로 다음 panic이다(종료 1).

```text
panic: Spawned thread panicked: A spawned thread cannot use the global `names`: a global that holds heap values belongs to the main thread. Pass the value as an argument of `spawn`, and send the result back through the future.
```

읽기도 `GLOBAL_ADDR`을 거치므로 O-1의 검사 하나가 읽기 경쟁까지 막는다. F-273의 행이 적었던 첫째 후보(쓰기만 컴파일
오류로 하는 안)는 이 읽기 경쟁을 막지 못했다.

비교(연구 과제로서는 그대로 남는다). Rust의 `static`은 `Sync`여야 하고 `static mut` 접근은 `unsafe`다. Swift 6의 strict
concurrency는 전역 가변 변수를 global actor에 격리하거나 `nonisolated(unsafe)`로 표시하게 한다. Go는 허용하고 race
detector로 사후에 잡는다.

Cyber가 고른 것은 "힙 값을 담은 전역 변수는 main 스레드에 격리, 위반은 실행 시간 panic"이다. Swift의 actor 격리를 정적
검사 없이 동적 검사 하나로 줄인 꼴이다. 대가는 둘이다. 오류가 컴파일할 때가 아니라 그 줄에 닿을 때 나고, 스레드 사이의
공유 가변 상태를 표현할 수단(동기화 타입)이 아직 없다.

#### O-3. 두 `^T` 핸들과 지역에 담은 borrow (신규 N-1)

닫힘. 0.5.11(`ed97994f`, 2026-12-09, `docs/decisions/project_alias_exclusivity.md` "지역에 담은 빌림"). 검증: 실행
확인(rs13 · dbg13, 아래 예제 일곱) + 회귀 시험 확인(`src/test/memory/alias_local_borrow.cy`,
`alias_local_borrow_panic.cy` 등 `alias_local_*` 12개, `behavior_test.zig`에 등록).

원래 결함. 버퍼 안을 가리키는 borrow를 지역 변수에 담고, 쓰기는 다른 `^T` 지역 변수(또는 그 별칭에 닿는 호출)로 하면
use-after-free였다. 정적 borrow checking은 이름 단위라 `a`와 `b`가 같은 객체라는 것을 모른다. 0.5.8의 실행 시간 배타성
표시는 호출이나 반복이 진행 중인 동안만 걸렸다.

0.5.10에서 `probe_ref_alias.cy`는 종료 0으로 쓰레기 값을 찍었다. 원소가 `str`인 06장의 `17_alias_direct.cy`는 Zig 안전
검사 'integer does not fit in destination type'으로 호스트가 abort했다(134). raw pointer, spawn, FFI 없이 스크립트만으로
닿았다.

고친 방식. 지역 변수에 담은 borrow의 표시를 그 지역 변수의 마지막 사용까지 둔다. 사용자 결정 2026-12-09의 1안이다. 정적
거절은 너무 많은 코드를 막아 버렸다.

문장이 borrow를 지역 변수에 담으면 sema가 빌린 자리를 모아(`src/sema_alias.zig:1801` `endStmtHolds`) 문장 뒤에 숨은 표시
지역 변수를 선언한다. 정적 계수가 그 borrow를 더 세지 않게 되는 문장에서 표시를 끝낸다(`:2205` `endFreeHolds`). 바깥
블록의 지역 변수가 안쪽 블록에서 그런 borrow를 받으면 표시가 먼저 끝나므로 컴파일 오류다(`:2320` `checkHoldOutlives`).
호출의 표시는 `:278` `markCallArgs`, 반복의 표시는 `:1131` `markLoop`가 맡는다.

```cyber
-- probe_ref_alias.cy
a := ^Array[int]{1, 2, 3}
b := a
r := &a.*[0]
for 0..100 |i|:
    b.* << i
print(r.*)
```

0.5.13(종료 1):

```text
panic: Cannot change `b.*` while a local borrows `a.*[0]`, which shares its memory: the borrow would point to freed memory. Change it after the last use of that local.

$EX/probe_ref_alias.cy:5:5 main:
    b.* << i
    ^
```

`print(r.*)`를 반복 앞으로 옮기면(`probe_ref_alias_lastuse.cy`) 표시가 마지막 사용에서 끝나 `1`과 `103`을 찍고 종료
0이다. 06장의 예제와 변형도 다시 돌렸다(모두 rs13, 실행 확인).

| 예제 | 꼴 | 0.5.10 | 0.5.13 |
| --- | --- | --- | --- |
| `17_alias_direct.cy` | `h2 := h; r := &h.xs[0]; h2.xs = {'zz'}` | 호스트 abort(134) | panic 'Cannot change `h2.xs` while a local borrows `h.xs[0]`, …'(종료 1) |
| `17_alias_ref_hole.cy` | `h2`를 함수에 넘겨 그 안에서 `o.xs = {...}` | 같은 abort | panic 'Cannot change `o.xs` while a local borrows `h.xs[0]`, …'(종료 1) |
| `17_alias_local_hole.cy` | 전역 변수 `g`를 지역 변수 `h`로 받아 borrow하고, 전역 변수를 바꾸는 함수를 호출 | 같은 abort | panic 'Cannot change `g.xs` while a local borrows `h.xs[0]`, …'(종료 1) |
| `17_alias_call_panic.cy` | borrow를 지역 변수에 담지 않고 호출 인자로 넘김 | 호출 표시가 잡음 | 같음: 'Cannot change `o.xs` while a call or a loop up the stack borrows `h.xs[0]`, …' |
| `17_alias_same_name_err.cy` | 같은 이름으로 `h.xs = {...}` | 컴파일 오류 | 같음: 'Expected exclusive access. There is another active borrow to `h`.' |
| `probe_ref_alias_fn.cy` | 같은 일을 함수 경계로 옮김(`peek(&a.*[0], a)`) | 호출 표시가 잡음 | 같음: 'Cannot change `b.*` while a call or a loop up the stack borrows `a.*[0]`, …' |

06장의 세 변형 파일은 0.5.10 판의 표에 적힌 꼴대로 이번에 다시 쓴 것이라 원본과 글자까지 같지는 않다.

남은 한계. 이 항목이 가리킨 꼴(`^T` 뒤 자리의 borrow를 지역 변수에 담기)은 닫혔다. 그러나 같은 계통의 구멍은 그 뒤 6절의
N-행으로 이어졌다.

- N-11 ~ N-20: `scope` 호출이 돌려준 borrow
- N-42 ~ N-58: 분기 값, span, 전역 변수 자리
- N-56 · N-61: 버퍼를 나눠 가진 `[]T` 사본

0.5.13의 결정 문서가 구멍으로 남긴 것은 "버퍼를 나눠 가진 슬라이스" 절의 '남은 것'이다. 호출이나 계산 키의 맵이 돌려준
slice에 쓰기(`id(xs)[0] = v`), 안쪽 블록에서 바깥 지역 변수에 담은 slice 원소 borrow 등이다. 이 목록은 기록 인용이고 이
절에서는 돌리지 않았다(6절 N-56 행). 표시는 여전히 문장 단위로 끝난다.

비교. Swift의 SE-0176은 접근(access)마다 구간을 둔다. class property, 전역 변수, escaping closure가 잡은 변수는 그
구간을 실행 시간에 기록한다. 지역 변수, `inout` 매개변수, struct property는 대개 정적으로 검사한다. Swift에서는 `inout`
접근을 지역 변수에 담아 둘 수 없어 구간이 항상 호출이나 식 하나로 닫힌다. 그래서 기록의 lifetime이 접근의 실제
lifetime과 같다.

Cyber는 borrow를 지역 변수에 담을 수 있고 그 lifetime은 이름의 마지막 사용까지다. 그런데 0.5.10의 기록은 선언 문장에서
끝났다. 0.5.11은 0.5.10 판이 적은 두 길 가운데 "sema가 아는 lifetime을 런타임 표와 잇는" 쪽을 골랐다. 대가는 표시를
끝내는 시점이 sema의 마지막 사용 판정(소스 텍스트 기준, 5절 S-5)에 달려 있다는 것이다. 이제 그 판정의 오차는 컴파일
오류가 아니라 실행 시간 panic의 유무를 좌우한다. N-51의 고침이 주석과 문자열 속 이름을 건너뛰게 한 것도 이 때문이다.

#### O-4. 조건식 안의 `scope` borrow 호출 (문서화된 안전 쪽 오탐)

닫힘. 0.5.11(`176ca913`, 2026-12-13, `docs/decisions/project_alias_exclusivity.md` "`scope` 호출을 거친 빌림의 남은 꼴과
조건 오탐"). 검증: 실행 확인(rs13 · dbg13, 비교 rs10) + 회귀 시험 확인(`src/test/memory/alias_scope_branch_cond.cy`).

```cyber
-- probe_alias_false_positive.cy
type G:
    xs Array[int]

fn first(scope xs &Array[int]) -> scope &int:
    return &xs[0]

g := ^G{xs: {1, 2}}
if first(&g.xs).* == 1:
    g.xs = {9}
print(g.xs)
```

원래 결함. 조건에서 끝난 borrow가 본문의 대입을 막았다. borrow를 돌려주는 호출의 표시는 그 문장 끝까지 가는데, `if` ·
`while`의 문장 끝은 본문 뒤이기 때문이다. 0.5.10(rs10으로 다시 확인)은 'Cannot change `g.xs` while a call or a loop up
the stack borrows it: …'로 panic했다(종료 1). 안전 쪽 오탐이었다.

0.5.13(종료 0):

```text
{9}
```

고친 방식. `semaCondExpr`(`src/sema_stmt.zig:1544`)가 조건 값을 숨은 `_cond` 지역 변수에 담고, 조건이 만든 숨은 지역
변수를 본문 전에 소멸시키고 borrow를 해제한다. 부수 효과로 조건 임시 값의 `@deinit`이 본문 전에 돈다. unwrap 캡처
조건(`if e |v|`)은 그대로다(결정 문서).

O-3과 짝이던 항목이다. O-3은 표시가 너무 짧았고 O-4는 너무 길었다. 둘 다 "표시의 lifetime을 문장 경계로 근사한다"는 같은
선택에서 나왔고, 문장보다 정밀한 경계(마지막 사용, 조건식의 끝)를 따로 넣어 닫았다. 같은 종류의 안전 쪽 오탐은 분기 값
쪽에 남아 있다. `ident(if (c) &h.xs[0] else first_of(&h))` 등은 고치지 않기로 했다(결정 문서 "마감 판정", 기록 인용).

#### O-13. `docs/history/embedding_cli.md`의 C API 수 (F-66)

닫힘. 0.5.11(`dfbb595d`, 2026-12-06, 문서 주석으로). 검증: 코드 판독.

역사 문서는 "C API 함수 수 101개"라고 적었고 0.5.10의 `src/include/cyber.h`와 맞지 않았다. `dfbb595d`가 그 줄(48행)에
"이 절은 0.4.2 시점의 기록이다. 0.5.10의 `src/include/cyber.h`에서 같은 정규식으로 센 고유 이름은 150개이고 주석 속
이름도 들어가므로, 수는 셈 방법과 함께 읽는다"를 덧붙였다. 역사 문서를 고치지 않고 시점을 밝히는 저장소의 관행대로 닫은
것이다.

0.5.13의 헤더에서 `cl_*(` 꼴의 고유 이름은 161개다(`rg -o '\bcl_[a-z0-9_]+\(' src/include/cyber.h | sort -u | wc -l`,
주석 속 이름 포함). 0.5.10 판의 "155개"는 `cl*(` 꼴로 센 값이고, 같은 방법으로 세면 0.5.13은 166개다.

#### O-14. `meta.load`: deny 셋 밖의 컴파일 타임 파일 읽기 (신규, 08장 E7. 0.5.11에서 닫힘)

원래 결함(0.5.10). `meta.load(path)`는 컴파일 타임에 main 소스 uri의 디렉터리를 기준으로 파일을 읽어 문자열 상수로
돌려준다. 그런데 경로를 거르지 않아 절대 경로와 `..`가 그대로 통했다. `meta.load`는 `deny_raw_ptrs` · `deny_spawn` ·
`deny_ffi` 어느 것의 대상도 아니었다.

세 deny를 모두 켠 라이브러리 호스트가 `/tmp/turn.cy` 같은 경로꼴 uri로 eval하면 `meta.load('/etc/hosts')`가
읽혔다(`ex/08/lib_meta2`, 0.5.10 판의 실행 확인). CLI는 rs10으로 다시 돌려 `true`를 확인했다. uri가 디렉터리 없는
`main`이면 'CompileError: Cannot determine root path.'였으므로, 방어는 uri 모양에 기댄 우연이었다.

닫힘. `bffa976e`(2026-12-11, "Restrict meta.load to the main source directory and deny it with deny_ffi"), 처음 포함한
릴리스 0.5.11, 결정 `docs/decisions/project_meta_load_root.md`. 두 가지를 함께 했다. (1) main 소스 디렉터리 밖을
가리키는 경로는 컴파일 오류다(`src/builtins/meta.zig:577` `load_`, 문구는 `:590` · `:614`). (2) `deny_ffi`가 스크립트
chunk의 `meta.load` 호출 자체를 막는다(`:583`).

0.5.13의 동작(실행 확인, rs13 CLI와 libcyber ReleaseSafe 호스트 `ex/10o/lib_meta`, macOS aarch64).

```cyber
-- meta_load.cy (08장)
use meta
const s = meta.load('/etc/hosts')
print(s.len() > 0)
```

```text
CompileError: `meta.load` reads files under the directory of the main source. `/etc/hosts` leaves it. Copy the file next to the script, or pass its contents to the script.

$EX/meta_load.cy:2:11:
const s = meta.load('/etc/hosts')
          ^~~~~~~~~~~~~~~~~~~~~~~
```

종료 코드는 1이다. `meta.load('../10n/x.txt')`도 같은 오류이고(`meta_dotdot.cy`), 같은 디렉터리의 `inside.txt`는
읽힌다(`meta_inside.cy`, `true`). 호스트 쪽은 다음과 같다.

| 호스트 설정 | uri | 경로 | 결과 |
| --- | --- | --- | --- |
| deny 셋 켬 | `main` | `/etc/hosts` | 'CompileError: `meta.load` is not allowed. The host disabled C FFI for this script (`deny_ffi`), which also keeps it from reading files at compile time. Pass the file's contents to the script instead.' |
| deny 셋 켬 | `$EX/turn.cy` | `/etc/hosts` · `inside.txt` | 같은 오류(디렉터리 안의 파일도 막힌다) |
| deny 없음 | `$EX/turn.cy` | `/etc/hosts` · `../10o_linux/os_now.cy` | '`meta.load` reads files under the directory of the main source. `…` leaves it. …' |
| deny 없음 | `$EX/turn.cy` | `inside.txt` | `out: true`, `Success` |
| deny 없음 | `$EX/turn.cy` | `link_out.txt`(`/etc/hosts`로 가는 symlink) | 'leaves it' 오류. symlink로도 나가지 못한다 |

회귀 시험: behavior `meta/load_outside_error.cy`(등록됨, 1739개 통과), lib-test `src/lib_test/compile.zig:2481`의
`deny_ffi` 케이스(lib-test 214개 통과).

남은 한계: 막는 것은 `deny_ffi`이지 따로 이름 붙은 "컴파일 타임 I/O" 권한이 아니다. `deny_ffi`를 켜지 않은 호스트에서는
main 소스 디렉터리 안의 파일을 스크립트가 읽을 수 있다. 한 번에 읽는 크기의 상한은 여전히 1e9바이트다(`:624`).
매뉴얼("Allowing modules.")은 resolver에서 `meta`를 빼는 방법을 계속 권한다.

분류(0.5.10 판의 분석). 메모리 안전은 깨지지 않으므로 건전성 구멍이 아니라 권한 모델의 구멍이다. capability(Dennis · Van
Horn, 1966)의 용어로는 스크립트가 컴파일 타임 내장 함수를 통해 호스트 프로세스의 ambient authority(파일 시스템 전체)를
쓰는 것이다. deny 목록은 위험한 구문을 하나씩 세는 방식이라, 세지 않은 효과가 통과한다. 0.4.4가 F-06을 닫은
방식(`deny_raw_ptrs`)과 같은 틀이고, 이 항목은 같은 틀의 다음 빈칸이다.

비교: Rust의 `include_str!`은 경로를 제한하지 않지만 빌드가 신뢰 경계 안이라는 전제에 선다. Deno는 파일 읽기를 실행 시간
권한(`--allow-read`)으로 묶는다. Cyber는 컴파일이 곧 신뢰하지 않는 스크립트의 실행 일부이므로 컴파일 타임 효과도 권한의
대상이어야 한다. 0.5.11은 두 길(`load`를 deny의 대상으로 넣기, main uri의 디렉터리 밖을 거절하기)을 모두 골랐다. 효과를
세는 방식으로 바꾼 것이 아니라 목록에 한 칸을 더한 것이므로, 7절 N의 틀(구문 열거)은 그대로다.

#### O-15. 함수 값으로 부른 `#[bind]` 함수의 error set 무검사 (신규, 08장 E6. 0.5.11에서 닫힘)

원래 결함(0.5.10). `#[bind] fn check(name str) -> Err`처럼 닫힌 error set을 돌려주는 호스트 함수는 C 쪽에서 `cl_error`로
아무 이름이나 돌려줄 수 있다. 0.5.7의 `chk_err_set`은 피호출자를 정적으로 아는 직접 호출에만 붙었다(옛
`src/bc_gen.zig:1757`). 그래서 같은 함수를 `f := host.check`로 부르면 집합 밖 `error.Gone`이 `host.Err` 타입의 값으로
통과했다. 그 값이 `else` 없는 `switch`에 닿으면 Zig 안전 검사 'integer does not fit in destination type'으로 호스트
프로세스가 끝났다(종료 134). 이것은 0.5.10 판의 실행 확인이고, 이번에 0.5.10 라이브러리는 다시 빌드하지 않았다.

닫힘. `3217b991`(2026-12-11, "Check error sets of bind functions called through values and traits (O-15)"), 처음 포함한
릴리스 0.5.11, 결정 `docs/decisions/project_error_sets.md` "함수 값으로 부른 `#[bind]`". 함수 값, 함수 union, trait를
거친 호출도 시그니처의 반환 집합으로 검사한다. 0.5.12의 MIR 경로에서 검사를 붙이는 자리는 `src/mir_bc.zig:2236`(직접
호출, `push_chk_err_set`)과 `:2242` · `:2247`(`call_ptr` · `call_union` · `call_trait` 뒤의
`push_chk_err_set_dyn_reg`)이다. 두 함수는 `src/bc_emit.zig:507` · `:518`에 있다.

0.5.13의 동작(실행 확인, libcyber ReleaseSafe 호스트 `ex/10o/probe_fv`, macOS aarch64. 케이스마다 별도 프로세스).

```cyber
-- 호스트 모듈 host: type Err error: case Busy / case Denied,  #[bind] fn check(name str) -> Err
-- check('gone')은 집합 밖 이름 error.Gone을 돌려준다
-- [1]
use host
f := host.check
print(f('gone'))

-- [3]
use host
fn d(e host.Err) -> str:
    switch e:
        case .Busy: return 'busy'
        case .Denied: return 'denied'
f := host.check
print(d(f('gone')))
```

```text
[1] error 3
panic: A native function called through a function value or a trait returned `error.Gone`, which is not in `host.Err`.

eval:3:7 main:
print(f('gone'))
      ^

[3] error 3
panic: A native function called through a function value or a trait returned `error.Gone`, which is not in `host.Err`.

eval:7:9 main:
print(d(f('gone')))
        ^
```

둘 다 `CL_ERROR_PANIC`(3)이고 호스트 프로세스는 종료 0으로 끝난다. 나머지 케이스는 다음과 같다.

- [0] 직접 호출: 전처럼 'Native function `host.check` returned `error.Gone`, which is not in `host.Err`.'이다.
- [2] 집합 안의 이름을 함수 값으로 받는다: `out: error.Denied`.
- [4] 함수 타입 매개변수를 거친다(`fn call(f fn(str) -> host.Err, s str)`): [1] · [3]과 같은 panic이다.

회귀 시험: lib-test `src/lib_test/api.zig:234` "A bind function that returns an error set panics for an error outside
the set."(`:342`의 함수 값 · trait 문구 포함, lib-test 214개 통과).

남은 한계(기록 인용, `docs/releases/0.5.11.md` 764행 절). 다른 타입 안의 집합(`?E`, 필드), 결과를 버리는 호출, 컴파일
타임 호출은 전처럼 검사하지 않는다. 반환이 닫힌 집합인 함수 값 호출마다 검사 명령이 하나 더해진다.

분류(0.5.10 판의 분석). 0.5.10의 [1]에서 `host.Err` 타입의 값이 `Err`의 case가 아닌 이름을 들고 있다. 타입이 약속한
불변식(닫힌 집합)이 깨진 것이다. [3]의 `else` 없는 `switch`는 그 불변식을 믿고 컴파일됐으므로, 정의되지 않은 분기로
떨어져 Zig 안전 검사에서 호스트가 abort한다. Rust에서 enum 자리에 유효하지 않은 discriminant를 넣는 것이 undefined
behavior인 것과 같은 종류다. 다만 불변식을 깨는 쪽이 스크립트가 아니라 호스트(신뢰 경계 안쪽)라서, O-3처럼
스크립트만으로 닿는 구멍은 아니다. 호스트의 실수 하나가 panic이 아니라 프로세스 종료가 된다는 방어 깊이의 문제다.

이론 쪽 이름은 higher-order cast다. 정적 · 동적 경계를 넘는 값의 검사(gradual typing의 cast, Siek · Taha 2006)는 1차
값이면 넘는 순간 한 번 하면 된다. 함수는 넘는 순간에는 검사할 수 없고, 부를 때마다 결과를 검사하는 wrapper로 감싸야
한다(Findler · Felleisen, "Contracts for Higher-Order Functions", ICFP 2002). Cyber는 직접 호출 자리에만 검사를 두어,
함수가 값이 되어 경계를 넘는 경로를 놓쳤다.

0.5.11의 처방은 wrapper가 아니라 그 반대쪽이다. 함수 값을 감싸지 않고, 반환 타입이 닫힌 집합인 모든 간접 호출 자리에
검사를 붙였다(피호출자가 스크립트 함수여도 검사가 돈다). 호출 자리 수에 비례하는 비용을 치르고 값의 표현을 그대로 둔
선택이다.

#### O-16. 원소 수가 맞지 않는 `[N]T{...}`가 조용히 `[k]T`가 된다 (신규, 07장 8절. 0.5.11에서 닫힘)

원래 결함(0.5.10). 목표 타입이 vector인 초기화 리터럴에서 원소 수가 `N`과 다르면 오류 없이 타입을 원소 수에 맞춰 바꿨다.
`a := [4]int{}`는 `[0]int`, `[4]int{1}`은 `[1]int`, `[2]int{1, 2, 3}`은 `[3]int`였다. 뒤의 `a[0] = 1`은 'Out of bounds
index: 0' panic이었다(0.5.10 판의 실행 확인). accepts-invalid이자 조용한 오답이고 메모리 안전은 깨지지 않았다.

닫힘. `dfbb595d`(2026-12-06, "Reject a wrong vector literal count and clear the remaining dead code"), 처음 포함한
릴리스 0.5.11. Rust · Zig처럼 개수가 맞지 않으면 컴파일 오류를 내게 했다(`src/sema_init.zig:398` ~ `:404`). 중첩
vector의 원소도 같다(`docs/releases/0.5.11.md` 103행).

0.5.13의 동작(실행 확인, rs13).

```cyber
-- vec_short.cy
use meta

a := [4]int{}
print(type.name(type.of(a)))
print(a.len())
b := [4]int{1}
print(type.name(type.of(b)))
c := [2]int{1, 2, 3}
print(type.name(type.of(c)))
a[0] = 1
```

```text
CompileError: `[4]int` takes 4 elements, found 0. Write `[N]T(v)` for `N` copies of `v`, or `[_]T{...}` to count the elements.

$EX/vec_short.cy:3:12:
a := [4]int{}
           ^~
```

종료 코드는 1이다. 원소가 넘치는 쪽도 '`[2]int` takes 2 elements, found 3. …'이다(`vec_over.cy`). 문구가 안내하는 두
꼴은 동작한다. `[4]int(0)`은 `[4]int`이고 `[_]int{1, 2, 3}`은 `[3]int`다(`vec_ok.cy`). 회귀 시험: behavior
`core/Vector_count_error.cy` · `Vector_count_empty_error.cy` · `Vector_count_nested_error.cy`(첫째의 등록을 확인, 1739개
통과). 남은 한계는 찾지 못했다.

#### O-17. 토큰 시작 위치 24비트의 조용한 넘침 (신규, 01장 6.10. 0.5.11에서 닫힘)

원래 결함(0.5.10). `Token`은 시작 위치를 24비트에 넣고 `Token.init`이 검사 없이 `start_pos << 8`을 했다. 그래서 16 MiB를
넘는 소스에서 두 가지가 틀렸다. 오류 위치는 2^24로 나눈 나머지가 됐다. 17 MiB 파일 끝의 구문 오류가 `13108:79`로
보고됐다(rs10으로 다시 확인). 맞는 프로그램은 이름의 텍스트를 "잘린 시작 ~ 온전한 끝"으로 읽어 'Could not find the
symbol …'로 거부됐다(0.5.10 판의 실행 확인).

닫힘. `7d9d07d5`(2026-12-11, "Reject sources over 16 MiB instead of wrapping token positions (O-17)"), 처음 포함한
릴리스 0.5.11, 결정 `docs/decisions/project_compiler_limits.md` 한계 표. tokenizer가 시작할 때 소스의 길이를
본다(`src/tokenizer.zig:696`, `MaxSrcLen = (1 << 24) - 1`은 `:1210`).

0.5.13의 동작(실행 확인, rs13). 0.5.10 판과 같은 생성식(80바이트 주석 줄 222,823개 뒤에 두 줄)으로 두 파일을 만들었고,
둘 다 같은 오류다. 파일은 실험 뒤 지웠다.

```text
TokenError: The source is 17825856 bytes. A source can be at most 16 MiB (16777215 bytes). Split it into modules, or read large data at run time.

$EX/big17.cy:1:1:
-- xxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxx
^
```

종료 코드는 1이다. `big17_rt.cy`는 17825869바이트이고 문구는 같다. 한계 바로 아래(16 MiB − 약 200바이트)의 주석 파일
끝에 둔 `print(1)`은 `1`을 찍는다(`big16ok.cy`). 회귀 시험: `src/tokenizer.zig:1300`의 단위 시험이 문구를 비교한다. 이
시험이 도는 스텝은 이번에 돌리지 않았다.

남은 한계: 한 소스 16 MiB라는 한계 자체는 남고, 이제 문구로 보고된다. 큰 데이터는 실행 시간에 읽으라는 것이 처방이다.

#### O-18. 탭 · 공백 들여쓰기 오류의 문구가 반대다 (신규, 01장 6.3. 0.5.11에서 닫힘)

원래 결함(0.5.10). 공백 4칸으로 시작한 블록의 셋째 줄만 탭이면 'Expected tabs for indentation.'이 나왔다. 탭으로 시작한
블록의 셋째 줄만 공백이면 'Expected spaces for indentation.'이 나왔다. `consumeNextLineIndent`가 기대값 `req_indent`가
아니라 방금 읽은 줄의 탭 비트로 문구를 골랐기 때문이다(rs10으로 다시 확인).

닫힘. `ac761782`(2026-12-11, "Name the block's indentation style in the mixed tabs error (O-18)"), 처음 포함한 릴리스
0.5.11. 이제 기대값의 탭 비트로 문구를 고른다(`src/parser.zig:291` ~ `:295`). 같은 커밋이 최상위 탭 줄에서 나던
'Expected spaces'도 'Unexpected indentation.'으로 바꿨다. 이것은 리뷰가 찾았다.

0.5.13의 동작(실행 확인, rs13).

```text
-- e02b_tabs.cy: 블록은 공백 4칸으로 시작하고 셋째 줄만 탭
ParseError: Expected spaces for indentation.

$EX/e02b_tabs.cy:3:2:
	return x
 ^

-- e02c_tabs_rev.cy: 블록은 탭으로 시작하고 셋째 줄만 공백
ParseError: Expected tabs for indentation.

$EX/e02c_tabs_rev.cy:3:5:
    return x
    ^
```

둘 다 종료 코드는 1이다. 회귀 시험: behavior `syntax/next_line_spaces_error.cy` · `next_line_tabs_error.cy` ·
`root_tab_indent_error.cy`(셋 다 등록, 1739개 통과).

#### O-19. 결과 타입을 추론하는 블록 lambda의 재검사가 중첩 깊이에 지수 (신규, 03장 6.6. 0.5.11에서 닫힘)

원래 결함(0.5.10). 결과 타입을 추론하는 블록 lambda는 본문을 한 번 검사해 타입만 얻고 버린 뒤, 정해진 시그니처로 다시
검사했다. 안쪽 lambda는 바깥을 검사할 때마다 다시 두 번 검사되므로, 깊이 d에서 본문 검사가 2^(d+1) − 2번이었다.
`r := apply(1, |x0|):` 안에 `y1 := apply(x0 + 1, |x1|):`를 d단 겹친 파일(`ex/10o/gen_nest.py`가 만든다)의 전체 실행
시간은 다음과 같다.

| 깊이 d | 0.5.10(rs10, 이번에 다시 잼) | 0.5.13(rs13) |
| --- | --- | --- |
| 16 | 0.18 s | 0.01 s |
| 18 | 0.71 s | 0.01 s |
| 20 | 3.37 s | 0.01 s |
| 22 | 재지 않음(0.5.10 판은 11.75 s) | 0.01 s |
| 40 | 재지 않음 | 0.01 s |

macOS aarch64에서 한 번씩 잰 값이고, 기계를 같이 쓰는 중이라 대략의 값이다. 출력은 모두 맞다(d + 1).

닫힘. `f78d0834`(2026-12-11, "Reuse inferred result types of nested lambdas across re-checks (O-19)"), 처음 포함한
릴리스 0.5.11, 결정 `docs/decisions/project_compiler_limits.md`.

lambda마다 문맥 id `Proc.lambda_ctx`를 둔다(`src/sema_local.zig:634` ~ `:670`). lambda 안의 lambda는 부모 문맥, 노드,
서명, form을 intern한 id를 받으므로 바깥을 검사할 때마다 같은 id다. 결과 타입을 추론하는 lambda는 그 id로 결과 타입을
메모한다(`Chunk.infer_ret_memo`). 메모가 있으면 추론 검사 없이 서명 검사만 한 번 한다. 그래서 깊이 k의 본문 검사가 k +
1번이고, 전체는 d²에 비례한다.

회귀 시험: lib-test "Nested lambdas that infer their result type compile in polynomial
time."(`src/lib_test/compile.zig:289`, 블록 · 식 lambda 40겹, lib-test 214개 통과), behavior
`functions/lambda_infer_nested.cy`(등록됨).

계보(0.5.10 판의 분석). 타입 추론의 비용이 식의 모양에 따라 지수로 느는 것은 낯선 일이 아니다. ML의 let-polymorphism은
최악의 경우 DEXPTIME-complete이고(Mairson, POPL 1990), Swift의 제약 풀이기는 지수 탐색을 예산으로 끊는다. Cyber의 원인은
탐색이 아니라 재검사의 곱이어서 메모로 다항이 됐다.

남은 한계: sema 자체는 여전히 `interrupt` · `fuel`을 보지 않는다(O-20의 남은 것). 오버로드 후보마다 다시 분석하는 비용이
곱으로 느는 다른 경로는 N-31에 있다.

#### O-20. cte에 평가 예산이 없다 (신규, 03장 6.7. 0.5.11에서 닫힘)

원래 결함(0.5.10). 컴파일 타임 평가에 상한이 없었다. `const N = spin(3000000)`(범위 `for`로 3백만 번 더하기)은
`3000000`을 찍고 종료 0이었다. 시간은 반복 수에 선형이며 얼마든지 늘릴 수 있었다. 런타임의 fuel, `cl_vm_interrupt`, 스택
한도, 메모리 한도 가운데 어느 것도 컴파일 타임 평가를 보지 않았다.

닫힘. `c1647e2e`(2026-12-11, "Limit compile-time evaluation steps and template instances (O-20)")와 뒤따른
`77cf64e0`("Bound compile-time work that overload probes discard"), 처음 포함한 릴리스 0.5.11, 결정
`docs/decisions/project_compiler_limits.md`.

컴파일 하나가 컴파일 타임에 쓰는 반복과 호출을 `Compiler.ct_eval_steps`로 세고 1000000에서
끊는다(`src/sema_resolve.zig:564` `countInlineEvalStep`). 오버로드 후보 매칭이 버린 분석의 단계는
되돌린다(`src/sema_func.zig:1196` · `:1492`). 대신 되돌리지 않는 `ct_eval_work`를 4000000에서 끊어, 겹친 오버로드 인자의
곱을 막는다. 템플릿 인스턴스는 컴파일 하나에 50000개로 따로 묶는다('Too many template instances. …', `:587`).

0.5.13의 동작(실행 확인, rs13).

```cyber
-- cte_budget.cy (03장)
fn spin(n int) -> int:
    s := 0
    for 0..n |i|:
        s += 1
    return s

const N = spin(3000000)
print(N)
```

```text
CompileError: Compile-time evaluation takes too many steps. A compile can take at most 1000000 loop iterations and calls at compile time. Move the work to run time.

$EX/cte_budget.cy:3:5:
    for 0..n |i|:
    ^~~~~~~~~~~~~
$EX/cte_budget.cy:7:11:
const N = spin(3000000)
          ^~~~~~~~~~~~~
```

종료 코드는 1이고 0.19 s 걸렸다. 회귀 시험: behavior `meta/ct_eval_steps_error.cy` · `meta/ct_eval_work_error.cy`(둘 다
등록, 1739개 통과).

남은 한계(기록 인용, 결정 문서와 `docs/releases/0.5.11.md` 907 · 952행 절). 세는 것은 반복과 호출이지 내장 함수 하나의
비용이나 값의 크기가 아니다(값 크기는 N-30). 호스트의 `cl_vm_interrupt`는 컴파일 중에 보지 않는다. 한도는 고정값이고
Zig의 `@setEvalBranchQuota` 같은 조절 수단은 없다. 이번에 큰 `repeat`를 시험하려 했으나 `'ab'.repeat(200000000)`은
'Inline eval: `str.repeat` can not run at compile time.'으로 거부돼 그 경로는 확인하지 못했다.

분류(0.5.10 판): 자원 제한 부재의 컴파일 타임 판이다. 두 번째 해석기(7절 D)를 따로 두어 VM의 자원 제한을 물려받지 못한
데서 나왔다. 처방도 그 계통대로 두 번째 한도를 따로 구현한 것이다.

#### O-21. struct의 좁은 필드가 든 워드의 나머지 바이트가 초기화되지 않는다 (신규, 02장 6.11. 0.5.11에서 닫힘)

원래 결함(0.5.10). `Mixed{a byte, b int, c byte}`에서 `c`가 든 셋째 워드의 나머지 7바이트에는 앞서 그 자리를 쓴 값이
남아 있었다. raw pointer로 워드를 통째로 읽으면 `p[2] && 0xff`는 3인데 `p[2] == 3`은 `false`였다(rs10으로 다시 확인).
관찰 경로가 raw pointer뿐이라 건전성 구멍은 아니다. 문제는 struct를 바이트로 통째로 다루는 경로(메모리 비교, 직렬화,
FFI)의 비결정성과 정보 노출 가능성이었다.

닫힘. `d7aaaa1c`(2026-12-12, "Zero the padding bytes of a value when it is made (O-21)"), 처음 포함한 릴리스 0.5.11.
값을 만들 때 필드가 덮지 않는 바이트를 첫 빈칸부터 마지막 빈칸까지 `memsetz` 한 번으로 0으로 채운다. 이 코드는 지금
`src/bc_emit.zig:1427` `push_zero_gaps`에 있다. 0.5.12에서 `bc_gen.zig`가 없어지며 옮겨졌다. struct, 옵션, choice,
result, `cunion`, 배열이 같다(기록 인용).

0.5.13의 동작(실행 확인, rs13).

```cyber
-- old_padding.cy (02장)
type Mixed:
    a byte
    b int
    c byte
fn main():
    m := Mixed{a: 1, b: 2, c: 3}
    p := as[Ptr[int]] &m
    print(p[2] && 0xff)
    print(p[2] == 3)
```

```text
3
true
```

종료 코드는 0이다. 회귀 시험: behavior `types/struct_padding_zeroed.cy`(등록됨, 1739개 통과). 남은 한계: 값을 만드는
자리마다 `memsetz`가 하나 더 붙는 비용이 있다(재지 않았다). 좁은 정수 레지스터의 상위 비트를 정의하지 않는 7절 H의
선택은 그대로다.

#### O-22. `<<` · `>>`의 시프트 횟수 64 ~ 255가 C undefined behavior다 (신규, 05장 8절. 0.5.11에서 닫힘)

원래 결함(0.5.10). 언어가 의미를 정하지 않은 것이 결함이었다. `LSL` · `LSR` 핸들러는 횟수를 `right & 0xff`로만 자르고
C의 `<<` · `>>`에 넘겼다. C11 6.5.7은 횟수가 피연산자 폭 이상이면 동작을 정의하지 않는다. 그래서 64 ~ 255의 결과는
컴파일러와 대상 명령의 우연이었다. aarch64 · x86_64 모두 횟수 mod 64가 관찰됐다(`1 << 64`가 1).

닫힘. `360a947d`(2026-12-11, "Shift out every bit when a shift amount reaches the width (O-22)"), 처음 포함한 릴리스
0.5.11. Go의 의미를 골랐다. 횟수가 폭 이상이면 `<<` · `>>`는 0이고, 음수 횟수는 부호 없는 큰 수로 본다. 핸들러가
`right > 63 ? 0 : …`을 명시적으로 계산한다(`src/vm.c:1750` ~ `:1759`). cte와 상수 접기도 같다(기록 인용). 매뉴얼도 "a
shift of the width or more gives `0`"이라고 적는다(`docs/docs.md` 7213행).

0.5.13의 동작(실행 확인, rs13, aarch64).

```cyber
-- shift_count.cy
one := 1
for {63, 64, 65, 127, 128, 255, 256, 257} |n|:
    print('1 << %{n} = %{one << n}, -1 >> %{n} = %{-1 >> n}')
const c64 = 1 << 64
print(c64)
```

```text
1 << 63 = -9223372036854775808, -1 >> 63 = 1
1 << 64 = 0, -1 >> 64 = 0
1 << 65 = 0, -1 >> 65 = 0
1 << 127 = 0, -1 >> 127 = 0
1 << 128 = 0, -1 >> 128 = 0
1 << 255 = 0, -1 >> 255 = 0
1 << 256 = 0, -1 >> 256 = 0
1 << 257 = 0, -1 >> 257 = 0
0
```

종료 코드는 0이다. 마지막 줄은 컴파일 타임 평가(`const c64 = 1 << 64`)이고 런타임과 같은 0이다. 회귀 시험: behavior
`core/int_shift_count.cy`(등록됨, 1739개 통과). x86_64는 이번에 돌리지 않았다. 계산이 명시적이라 아키텍처에 기대지
않지만, 실행으로 확인한 것은 aarch64뿐이다.

## 10. 번호 없이 고친 0.5.10의 결함

0.5.10 판의 기록이다. 세 행 모두 0.5.13에서 다시 돌리지 않았다(기록 인용). 0.5.11부터는 번호 없이 고친 것도 6절 표에 N
번호로 오른다.

출처는 0.5.10 노트의 "고침" 절이다(기록 인용). 등록부에 번호가 없다.

| 내용 | 분류 | 계통 |
| --- | --- | --- |
| panic(또는 `cl_vm_abandon`) 뒤 `cl_vm_reset` 하고 `cl_vm_deinit`하면 panic 메시지를 두 번 해제(Debug allocator abort) | double free | E |
| 세션에서 코드 생성 도중 실패한 컴파일 뒤 다음 eval이 템플릿 함수를 다시 생성하며 'Func already completed'로 호스트 정지 | 호스트 abort | E |
| (0.5.10 뒤, 2026-12-07) `x := f() !else local`의 관리 지역 기본값을 복사하지 않아 끝에 'Double free.'(`?else`는 복사함) | double free | E |

## 11. 0.4.2 → 0.5.13: 이 표가 한 일

- 0.4.4는 이 표를 로드맵으로 썼다. 노트 첫 문단: "학습 가이드의 발견 이슈 표(`docs/study/10-findings-register.md`)에서
  호스트 프로세스가 죽는 경로, 컴파일은 되는데 답이 틀리는 경로, VM · 소유권 상태가 깨지는 경로를 모두 닫았고, 문서에만
  있던 `-` 가시성과 `try` 블록을 구현했다." 0.4.4 한 릴리스가 33건을 닫았다.
- 이후 등록부는 학습 기록에서 유지보수 기록으로 바뀌었다. F-79부터는 수정 커밋이 행을 직접 더했다. 저장소 규칙("버그
  수정 · 언어 제약은 릴리스 노트와 매뉴얼에 남긴다")에 따라 노트, 매뉴얼, 등록부를 같이 갱신하게 됐다.
- 고친 방식은 계통에 따라 갈렸다. 호스트 abort는 거의 모두 컴파일 오류나 panic으로 바꿨다(C, G). 건전성 구멍은 규칙을
  더하는 깨지는 변경(A: F-168 · F-169 · F-194)이나 실행 시간 검사(전역 변수 · `^T` 별칭)로 닫았다. 문서와 코드의
  불일치는 코드를 문서에 맞추거나(F-30 가시성, F-32 `try`) 기능을 거둬들였다(F-195 C 백엔드 삭제, F-189
  wasm32-freestanding 철회).
- 1.0 전에는 깨지는 변경을 허용하고 구멍은 경고 단계 없이 오류로 만든다는 정책이 이 방식들을 가능하게 했다. 예를 들어
  F-43의 선택지를 비교할 때 이 정책이 "경고만"이 아니라 panic을 고른 근거였다(`docs/decisions/project_ref_cycles.md`).
- 0.5.10 판부터 옛 장문 표를 분류별 요약 표로 바꾸고, 결함을 설계 / 구현 축과 계통으로 다시 묶었다.
- 0.5.10 판이 연 O 항목은 다음 릴리스의 입력이 됐다. 0.5.11은 O-1 ~ O-4 · O-13 ~ O-22의 14개를 닫았다. 그 수정들의
  리뷰가 6절의 N 사슬을 시작했다(N-1 리뷰 → N-10, `[&const]T` 리뷰 → N-7 · N-8). 0.5.11 ~ 0.5.13에 N 116개가 닫혔다.
- 이 판(0.5.13)은 판정마다 방법을 적었다. 닫힌 F 242건 가운데 216건, N-1 ~ N-139 가운데 132건을 0.5.13 바이너리로 다시
  돌렸다. 그 결과로 등록부의 기록이 실제와 달랐던 곳을 바로잡았다. 열린 목록에서 빠진 N-43, 고쳤다고 적힌 N-88 · N-96 ·
  N-103, 0.5.13에 들지 않은 N-124 · N-133 · N-134의 수정, Debug에서 되돌아간 F-271이 그것이다. 등록부는 고칠 때만
  갱신하면 낡는다. 릴리스마다 열린 항목과 "부분" 항목을 다시 돌리는 일이 필요하다.

## 12. 열린 문제 · 연구 과제

1. 전역 변수의 스레드 ownership(O-1 · O-2, 0.5.11에서 실행 시간 검사로 닫힘). 정적으로 풀려면 spawn이 닿는 전역 변수를
   sema가 알아야 하고, 그러려면 호출 그래프 위의 effect 분석이 필요하다. 전역 변수를 thread-local로 바꾸는 것은 싸지만
   의미를 바꾼다. Swift처럼 전역 변수를 global actor에 격리하거나 불변 · `Sendable`로 요구하는 안(SE-0412), Pony처럼
   전역 가변 상태를 두지 않는 안도 후보다. 0.5.11은 이 가운데 어느 것도 아닌 동적 검사를 골랐다. 힙 값을 담은 전역
   변수에 닿는 spawn 스레드는 panic한다. 힙 값이 아닌 전역 변수는 여전히 검사 없이 공유된다.
2. 정적 lifetime과 동적 배타성의 통합(O-3 · O-4는 0.5.11에서 닫힘. 남은 것은 N-43 · N-56 · N-142와 오탐 N-138). 기록의
   lifetime을 문장 경계가 아니라 sema가 계산한 마지막 사용 지점까지로 하면 두 방향의 오차가 같이 줄어든다. 쟁점은 기록을
   지우는 명령을 마지막 사용 뒤에 넣는 비용과, 분기 · 반복에서의 정확성이다. 0.5.11은 지역 변수에 담은 borrow를 그 지역
   변수의 lifetime 동안 표에 남기는 쪽으로 O-3을 닫았다.
3. borrow checking의 IR 이전(계통 A). 같은 검사를 IR 위 CFG dataflow로 옮기면 검사 대상이 구문 수에서 IR 연산 수로
   줄어든다. 대가는 컴파일 시간과, 오류 위치를 표면 문법으로 되돌리는 진단 비용이다. 결정 문서는 "쓸 곳이 생기면 다시
   본다"로 미뤘다. 0.5.12에 MIR이 생겨 옮길 곳은 마련됐다. 그러나 0.5.13의 MIR은 코드 생성, 인라인, 칸 합치기만 맡고
   borrow · move · 별칭 검사는 sema에 그대로다(11장 5.8). MIR 3단계(데이터 흐름, move · drop 정리)는 계획으로만
   있다(`docs/specs/2026-12-14-mid-ir-plan.md` 4절).
4. cte와 VM의 의미 공유(계통 D). 차분 테스트(같은 함수를 `const`와 런타임에서 돌려 비교)는 어긋남을 싸게 찾는다.
   등록부의 cte 조용한 오답(F-20 · F-197 · F-242)은 그 테스트로 잡히는 꼴이다. 84825676 뒤의 N-141(런타임은 맞고 cte는
   'Unsupported')도 그렇다. 자원 제한(O-20)은 차분 테스트로 잡히지 않고 예산을 따로 넣어야 했다(0.5.11).
5. 컴파일 단계의 자원 모델(O-19 · O-20, O-14의 1e9바이트 읽기. 셋 다 0.5.11에서 닫힘). 0.5.10까지 런타임에는 fuel,
   interrupt, 스택 한도, 메모리 한도가 있었지만 컴파일에는 없었다. 0.5.11이 한도를 항목별로
   넣었다(`project_compiler_limits.md`: cte 예산, parser 중첩, 소스 크기, 값 크기). 남은 것은 N-127 · N-128의 한도와
   컴파일 중 interrupt다.

   신뢰하지 않는 스크립트를 호스트가 컴파일하는 용도에서는 컴파일도 실행이다. 선택지는 둘이다. 컴파일러 전체에 하나의
   단계 예산(sema 노드 수와 cte 단계 수를 같이 세는)을 두는가, 호스트의 벽시계 interrupt를 컴파일러가 듣게 하는가.
6. 권한을 열거에서 값으로(계통 N). deny flag는 구문을 세고, 세지 않은 효과는 통과한다. O-14가 그 예였다. 0.5.11이 경로
   검사와 `deny_ffi`로 O-14를 닫았지만 열거라는 구조는 그대로다. 파일, 프로세스, 컴파일 타임 I/O의 권한을 전달되는
   값으로 표현하고 그것이 시그니처에 드러나게 하는 길이 있다. 이것은 typed error set의 다음 과제로 적힌 R 채널과 같은
   문제다(08장 8절 1번). FFI 경계의 검사를 호출 자리가 아니라 경계를 넘는 함수 값에 붙이는 것(O-15의 wrapper)도 같은
   방향이다.
7. 수렴의 추정. 릴리스별 닫힌 수(4.3절)는 감소 곡선이 아니라 리뷰 · 탐침 라운드에 맞춘 군집이다. 소프트웨어 신뢰도 성장
   모델(SRGM, 예: Goel–Okumoto의 NHPP 모델, 1979)은 시험 노력이 시간에 고르게 든다고 가정한다. 여기서는 발견 노력이
   라운드마다 크게 다르고 새 기능이 계속 들어오므로 그대로 맞지 않는다. 계통별로 "마지막 발견 이후의 릴리스 수"를 보는
   편이 실용적이다(B는 0.4.13 뒤로 없다가 0.5.12의 MIR에서 다시 나왔고, A는 0.5.8의 F-261과 O-3, 0.5.13의 N-142까지
   이어졌다).

   0.5.10 판을 다시 쓰면서 같은 경로(소스 읽기와 재현)로 다시 열 건 남짓을 찾았다. 이 사실은 닫힌 수의 감소가 결함의
   고갈이 아니라 그 경로에 든 노력의 감소였다는 반례다. 0.5.11 ~ 0.5.13의 N 139개(16일 동안)는 같은 결론을 더 세게
   말한다. 큰 재작성(MIR, borrow 마감)과 구현마다의 리뷰가 겹치면 발견 수는 릴리스 수가 아니라 리뷰 횟수를 따른다.
8. 어느 발견 경로가 가장 생산적이었나. 건수로는 리뷰와 학습 가이드가 비슷하다. 그러나 설계 결함(규칙의 빈칸)은 탐침과
   리뷰에서, 진단의 결함은 모델이 쓴 코드에서 주로 나왔다. 경로마다 잡는 계통이 다르다는 것이 이 등록부의 관찰이다.
   이번에 나온 N(권한)과 O(재분석 비용)는 차분 리뷰가 잡기 어려운 꼴이다. 한 diff의 결함이 아니라 여러 릴리스에 걸친
   구조의 성질이기 때문이다.

## 13. 이해도 확인 Q&A

Q1. 건전성 구멍 23건이 전부 "설계" 축인 것은 분류자의 편향 아닌가?
A. 편향이 아니라 정의다. 이 장은 `I-unsound`의 넓은 뜻(safe 코드가 undefined behavior에 닿는 모든 경로)을 원인으로
쪼개, 규칙이 없어서 뚫린 것만 건전성 구멍이라 불렀다. 그러니 "전부 설계"는 관찰이 아니다. 관찰은 둘이다. 첫째, 메모리
안전을 깬 44건 가운데 25건이 규칙의 빈칸이었고 19건이 구현의 위반이었다. 둘째, 앞의 25건은 모두 새 거절 규칙(대개 깨지는
변경)으로 닫혔다. 구현 축으로 분류한 메모리 결함(메모리 손상 12, double free 7)은 규칙은 이미 있었고 bc_gen · core.cy가
그것을 놓친 경우다.

경계가 흐린 사례는 F-233(vector가 `no_copy`를 물려받지 않음)과 F-261(전역 맵 borrow를 지역 변수에 담기)이다. F-233은
"vector는 원소의 복사 가능성을 따른다"는 규칙이 없었으므로 설계로 두었다. F-261은 새 컴파일 오류로 닫혔으니 설계로 볼
수도 있다(계통은 A에 넣었다).

Q2. 계통 A를 MIR 같은 IR로 옮기면 O-3도 닫히는가?
A. 아니다. O-3은 0.5.11에서 IR 이전이 아니라 동적 기록의 lifetime을 늘려 닫혔다. O-3은 두 `^T` 핸들이 같은 객체라는
별칭 정보가 정적으로 없다는 문제다. Rust는 `Rc<RefCell<T>>`처럼 공유 가변을 타입으로 드러내고 동적 검사(`RefCell`의
borrow flag)를 값에 붙인다. flag는 `Ref` · `RefMut` guard가 사는 동안 서 있으므로 guard를 지역 변수에 담아도 기록이
따라간다. Cyber는 `^T`가 공유와 가변을 둘 다 허용하므로 동적 기록이 필요하다. O-3은 그 기록이 borrow를 담은 지역 변수의
lifetime을 따라가지 않는다는 문제다. IR 이전은 A의 규칙 커버리지를 해결하고, O-3은 12절 2번이 해결한다.

Q3. 스택을 옮기는 대신 fiber마다 고정 크기 스택을 쓰면 계통 B가 사라지는데 왜 그렇게 하지 않았나?
A. 고정 크기로는 깊은 재귀(기본 상한 128 MiB, `src/thread.zig:387`)와 많은 fiber를 동시에 싸게 할 수 없다. 가상 메모리
예약 + guard page는 wasm32 대상에서 쓸 수 없다. 옮기는 스택은 두 요구를 같이 만족하지만, 모든 포인터 칸을 아는 정밀
stack map을 갖춰야 하는 의무를 진다. 그 의무를 F-140 이후 태그 조건까지 포함해 채웠다.

Q4. F-20(cte 복합 대입)과 F-197(float × 정수 상수)은 같은 계통인데 왜 한 번에 잡히지 않았나?
A. 두 결함은 cte의 서로 다른 분기(대입 vs 이항 연산)에 있고, 회귀 테스트는 각 증상만 고정했다. 계통 D의 근본 대책은
분기별 수정이 아니라 런타임과의 차분 테스트다(12절 4번).

Q5. O-1을 "spawn 스레드에서 관리 타입 전역 변수 쓰기 금지"로 막으면 충분한가?
A. 아니다. O-2(spawn 스레드가 읽고 main이 쓰는 경쟁)가 남는다. 금지로 막으려면 "spawn이 닿는 함수의 전역 변수 접근
전체"를 금지해야 하고, 그러려면 간접 호출(함수 값, trait)까지 따라가는 보수적 분석이 필요하다. 0.5.11이 고른 것도 쓰기
금지가 아니라 읽기와 쓰기 모두를 실행 시간에 검사하는 것이었다.

Q6. 등록부의 커밋 열을 그대로 믿어도 되나?
A. 릴리스는 믿어도 된다(`git describe --contains`). 커밋은 행에 적힌 수정 커밋이 있으면 그것이고, 없으면 그 행을 처음
"수정"으로 적은 커밋이다. 여러 행을 한 번에 적은 커밋은 같은 릴리스의 다른 수정 커밋일 수 있다. 정확한 diff가 필요하면
`git log -S'<테스트 파일 이름>'`으로 회귀 테스트를 더한 커밋을 찾는다.

Q7. deny 셋을 모두 켠 호스트에서 지금 열려 있는 것은 무엇이고, 각각 왜 deny가 닿지 않는가?
A. 0.5.10에서는 넷이었고 넷 다 0.5.11에서 닫혔다. 0.5.13에서 deny 셋을 켜도 열려 있는 것 가운데 호스트의 안전에 닿는
것은 5절 머리의 무게 순서 1 ~ 3과 N-143이다. 모두 권한이 아니라 규칙 · 구현의 구멍이다.

0.5.10의 넷에 deny가 닿지 않은 까닭은 이랬다. O-14(`meta.load`)는 deny가 세는 구문(raw pointer 타입, `spawn`, extern
호출)에 컴파일 타임 I/O가 없어서다. O-3(`^T` 별칭)은 권한이 아니라 borrow 규칙의 구멍이라 deny와 무관하다. O-19 · O-20은
실행이 아니라 컴파일 단계의 비용이어서 fuel · interrupt도 닿지 않는다. 앞의 둘은 계통 N과 A, 뒤의 둘은 O와 D다. deny는
"스크립트가 호스트 밖으로 나가는 구문"을 막는 장치이고, 넷은 모두 그 정의 밖에서 호스트에 닿는다.

Q8. O-15의 abort는 누구의 결함인가. 호스트가 계약을 어겼는데 왜 언어 쪽 항목으로 올리나?
A. 계약을 어긴 것은 호스트다. 그러나 같은 위반이 직접 호출에서는 panic으로 격리되고 함수 값 호출에서는 프로세스 종료가
된다. 검사가 있는 경로와 없는 경로가 갈리는 것이 언어 쪽 결함이다. higher-order contract의 관점에서는 함수가 경계를 넘을
때 검사가 함수와 함께 넘어가야 한다(wrapper). Cyber는 검사를 호출 자리의 바이트코드로 두어, 피호출자를 정적으로 아는
경우에만 붙인다. 닫힌 error set을 믿는 exhaustive `switch`가 방어 분기 없이 컴파일되는 것과 합쳐져 abort가 된다.

Q9. O-16 · O-17 · O-22는 메모리 안전을 깨지 않는데 왜 결함인가?
A. 셋 다 "언어가 약속한 의미와 구현이 내는 의미가 다르거나, 약속이 없다"는 종류다. O-16은 적은 타입 `[4]int`가
무시된다. O-17은 한계를 넘는 입력을 거절하지 않고 틀린 결과를 낸다. O-22는 결과를 C의 정의되지 않은 동작에 맡긴다.
건전성 증명이 없는 구현에서 등록부가 증명의 대용품이라면(2절), 의미가 정의되지 않은 자리는 반례를 셀 수조차 없는 자리다.

## 14. 참고

- Xuejun Yang, Yang Chen, Eric Eide, John Regehr, "Finding and Understanding Bugs in C Compilers", PLDI 2011(crash와
  wrong-code의 구분).
- Robin Milner, "A Theory of Type Polymorphism in Programming", JCSS 1978. Andrew K. Wright, Matthias Felleisen, "A
  Syntactic Approach to Type Soundness", Information and Computation 1994.
- Rust RFC 2094 "Non-lexical lifetimes"(2017). Rust 저장소의 이슈 라벨 `I-unsound`("A soundness hole (worst kind of
  bug)") · `I-miscompile`("Correct Rust code lowers to incorrect machine code"). LLVM 저장소의 이슈 라벨 `rejects-valid`
  · `crash-on-valid` · `miscompilation`.
- Swift Evolution SE-0176 "Enforce Exclusive Access to Memory"(Swift 4), SE-0412 "Strict concurrency for global
  variables"(Swift 5.10).
- Go 1.3 릴리스 노트(goroutine 스택을 segmented에서 contiguous로), Go 1.4 릴리스 노트(완전히 정밀한 GC).
- Jack B. Dennis, Earl C. Van Horn, "Programming Semantics for Multiprogrammed Computations", CACM 1966(capability).
- Jeremy G. Siek, Walid Taha, "Gradual Typing for Functional Languages", Scheme Workshop 2006. Robert Bruce Findler,
  Matthias Felleisen, "Contracts for Higher-Order Functions", ICFP 2002(함수 값이 경계를 넘을 때의 wrapper).
- Harry G. Mairson, "Deciding ML Typability is Complete for Deterministic Exponential Time", POPL 1990.
- A. L. Goel, K. Okumoto, "Time-Dependent Error-Detection Rate Model for Software Reliability and Other Performance
  Measures", IEEE Transactions on Reliability, 1979.
- 저장소: `docs/releases/0.4.3.md` ~ `0.5.13.md` · `unreleased.md`, `docs/history/handoff-archive-2026-11.md` ·
  `2026-12.md`, `HANDOFF.md` "남은 작업".
- 결정 문서: `project_borrow_model.md`("남은 구멍 조사" R1 · R3 ~ R6), `project_alias_exclusivity.md`("남은 구멍"),
  `project_last_use.md`, `project_ref_cycles.md`, `project_compiler_limits.md`, `project_compile_alloc_failure.md`,
  `project_vm_interrupt.md`, `project_stack_ptr_patch.md`, `project_eval_order.md`, `project_spawn_globals.md`,
  `project_scope_spawn.md`, `project_meta_load_root.md`, `project_error_sets.md`, `project_overload_exact_match.md`. MIR
  계획: `docs/specs/2026-12-14-mid-ir-plan.md`.
- 관련 장: [01 파이프라인 앞단](01-pipeline-front-end.md)(O-17 · O-18), [02 심볼과 타입](02-symbols-and-types.md)(O-21),
  [03 sema와 IR](03-sema-and-ir.md) (O-19 · O-20 · O-23), [05 VM 런타임](05-vm-runtime.md)(O-22), [06 메모리 ·
  ownership](06-memory-ownership.md)(O-3), [07 코루틴 · 동시성](07-coroutines-concurrency.md) (O-1 · O-2 · O-16), [08
  임베딩 · 내장 · 테스트](08-embedding-builtins-tests.md)(O-14 · O-15), [11 설계 원칙
  검토](11-design-principles-review.md).
