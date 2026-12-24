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

`F-01` ~ `F-273`(번호 248개), O-1 ~ O-23, S-1 ~ S-12, N-1 ~ N-147의 모든 항목을 0.5.13(adade453) 기준으로 다시 판정했다. 재현을 만들 수
있는 것은 0.5.13 바이너리로 돌렸고, 돌린 것 · 회귀 시험의 존재와 통과로 본 것 · 코드만 읽은 것을 행마다 구분해 적었다(3절).

- F 번호: 0.5.10 판에서 닫힌 242건 가운데 241건이 0.5.13에서도 닫혀 있다. F-271(Debug 빌드의 cte 호출 비용) 하나가 0.5.11부터 Debug
  빌드에서만 되돌아갔다(N-146으로 다시 등록). 결함이 아닌 F-60은 그대로다.
- O 항목 23개: 14개가 닫혔다(O-1 ~ O-4 · O-13 ~ O-22, 모두 0.5.11에 든 커밋). 9개가 열려 있다(O-5 ~ O-12, 그리고 호출식 인자만 닫힌 O-23).
- S 항목 12개: 1개 닫힘(S-8), 3개 부분(S-5 · S-10 · S-12), 8개 열림.
- N 항목: N-1 ~ N-139 가운데 116개 닫힘, 7개 부분, 13개 열림, 3개는 0.5.13에서 열려 있었고 그 뒤(f3dd45bc까지)에 고쳤다(N-124 · N-133 ·
  N-134). 이번 재판정이 N-140 ~ N-147의 8개를 새로 등록했다(6절).

0.5.10 판이 "호스트의 안전에 닿는 넷"으로 꼽은 `meta.load`(O-14), `^T` 별칭 use-after-free(O-3), `#[bind]` 함수 값의 error set(O-15),
spawn 스레드와 전역(O-1 · O-2)은 모두 0.5.11에서 닫혔고, 이번에 실행으로 확인했다. 0.5.13에서 `unsafe` · FFI 없이 스크립트만으로 호스트
프로세스를 끝내거나 해제된 메모리에 닿는 것은 다음이다(5절 머리의 무게 순서).

- choice `switch`에서 본문 없는 `case`가 payload 타입이 다른 캡처 `case`로 이어지면 타입 검사 없이 payload를 읽는다(N-140, 0.5.13 뒤 고침).
- `persist_main` 세션과 다시 쓰는 VM에서 힙 값 전역이 둘째 eval에 segfault한다(N-134는 0.5.13 뒤 고침, N-135는 f3dd45bc에서 안전한 panic).
- 별칭 exclusivity의 남은 구멍 셋: trait 객체의 span을 `for`로 도는 중의 변경(N-43, 0.5.14 뒤 고침), 호출이 돌려준 슬라이스에 쓰기(N-56), `m[k]` 자리가 부르는
  키의 `hash`가 그 맵을 바꿈(N-142).
- 취소된 fiber의 `@deinit` panic이 ReleaseSafe에서 'unexpected 4'가 되고 같은 VM의 다음 panic이 호스트를 abort시킨다(N-143).
- 프로그램 끝의 순환 panic이 살아 있는 spawn 스레드와 겹치면 abort한다(N-124, 0.5.13 뒤 고침). 사용자 `@send`가 만든 자원의 소유(N-126, `File`은 0.5.13 뒤 고침).

닫힌 결함의 약 4분의 1(55건)은 규칙이 없거나 틀린 설계 결함이고, 그 가장 큰 덩어리(22건)가 "sema의 단일 전진 통과로 하는 borrow
checking"에서 나왔다는 0.5.10 판의 관찰은 그대로다. 0.5.12가 들여온 MIR은 코드 생성 층이고 borrow · move 검사는 여전히 sema에 있어서
(11장 5.8), 이 계통은 0.5.11 ~ 0.5.13의 N 항목에서도 가장 큰 덩어리다(7절).

## 2. 이 장이 다루는 설계 문제

형식 의미론도 기계 검증된 타입 건전성 증명도 없는 언어 구현에서, 발견 등록부는 증명의 대용품이다. 증명은 "이 규칙 집합 아래에서
well-typed 프로그램은 정의되지 않은 상태에 들어가지 않는다"를 한 번에 보이지만, 등록부는 그 명제의 반례를 하나씩 모아 규칙 집합이
어디서 모자랐는지를 귀납적으로 드러낸다. 그래서 등록부가 설계에 되먹임이 되려면 결함을 증상(crash, 오답)만이 아니라 "어느 규칙이
없었는가" · "어느 표현 선택이 그 규칙을 필요하게 했는가"의 축으로도 나눠야 한다.

계보. 컴파일러 결함의 고전적 분류는 Yang · Chen · Eide · Regehr의 Csmith 논문("Finding and Understanding Bugs in C Compilers", PLDI 2011)이
쓴 crash와 wrong-code의 구분이다. wrong-code는 컴파일러가 진단 없이 원본과 의미가 다른 코드를 내는 경우이고 miscompilation(진단이 없다는
점을 강조해 silent miscompilation)이라고도 부른다. accepts-invalid · rejects-valid는 컴파일러 버그 추적기에서 굳은 어휘다(LLVM 이슈 라벨의
`rejects-valid` · `crash-on-valid` · `miscompilation`은 확인했고, 같은 이름을 쓰는 것으로 아는 GCC Bugzilla의 keyword 목록은 페이지가 자동
접근을 막아 원문을 확인하지 못했다). 건전성(soundness) 쪽의 기준은 Milner(1978)의 "well-typed programs cannot go wrong"과 그것을 progress ·
preservation으로 정식화한 Wright · Felleisen(1994)이다. 증명이 없는 구현에서 반례를 공개 목록으로 관리하는 관행은 Rust 저장소의 `I-unsound`
이슈 라벨("A soundness hole (worst kind of bug)")이 선례다. 그 라벨은 safe 코드가 undefined behavior에 닿는 모든 경로를 가리켜, 타입 규칙의
빈칸과 컴파일러 · 표준 라이브러리의 구현 버그를 가리지 않는다(codegen 쪽에는 `I-miscompile`이 따로 붙는다). 이 등록부는 그 넓은 뜻을 원인으로
둘로 쪼갠다. 규칙이 없어서 뚫린 것만 "건전성 구멍"이라 부르고, 규칙은 있는데 구현이 어겨서 뚫린 것은 증상 이름(use-after-free, double
free)으로 부른다(3절). Csmith의 두 범주는 "호스트 abort"와 "조용한 오답"으로 이어받되 둘 다 넓혔다. crash는 컴파일러만이 아니라 VM의 crash도
담고, 임베딩 런타임이라는 용도 때문에 한 단계 더 무겁게 본다. 컴파일러 panic이 곧 호스트 프로세스 종료이기 때문이다. 조용한 오답은 좁은
뜻의 wrong-code에 표준 라이브러리의 틀린 결과를 더했다.

다른 언어와의 차이는 결함이 "어디서 잡히는가"에 있다. Rust는 borrow checking을 MIR(desugar된 제어 흐름 그래프) 위에서 하므로, 새 표면 문법이
생겨도 MIR로 내려가는 순간 같은 규칙이 적용된다(lowering이 맞는 한). Cyber는 sema가 AST를 IR로 바꾸며 앞에서부터 한 번 지나가는 동안 borrow · move 상태를
기록하므로, borrow를 만들어 내는 표면 문법마다 주인 전파 규칙을 따로 써야 한다. 이 차이가 7절의 첫째 계통이다.

## 3. 읽는 법

- 기준: 저장소 adade453("Release 0.5.13", 2026-12-22, 태그 `0.5.13`). 소스 위치는 그 커밋 기준이다. 그 뒤 커밋은 기록 커밋 d368c76c와
  수정 커밋 79662d1f(N-133 · N-134) · f3dd45bc(N-124), 그리고 master의 84825676(N-140)이다. adade453 뒤에 고친 것은 0.5.13에서는 열림이고
  "(0.5.13 뒤 고침)"으로 적는다. 0.5.10 판(c2e4dbd0 기준)의 원문은 git 기록에 있다(`git show f3dd45bc:docs/study/10-findings-register.md`).
- 실행: adade453을 `git archive`로 따로 풀어 빌드한 바이너리(`--version`은 `Cyber 0.5.13-DEV build-0-local`). macOS aarch64, Zig 0.17.1.
  - `rs13`: ReleaseSafe CLI. 주 바이너리다.
  - `dbg13`: Debug CLI. 누수('leaked N blocks') · 'Retaining untracked heap object' 같은 Debug 전용 검사를 본다.
  - `rs10`: c2e4dbd0(0.5.10) ReleaseSafe. "0.5.10에서는 이랬다"를 확인할 때만 쓴다.
  - `rshead` · `dbghead`: f3dd45bc. "0.5.13 뒤 고침"을 확인한다. N-140 · N-141은 84825676의 Debug 빌드로 봤다.
  - C 호스트가 필요한 항목(O-14 · O-15 · S-7 · N-135 등)은 adade453의 `zig build lib` 산출물(`libcyber.a`)에 호스트 프로그램을 링크했다.
  - Linux aarch64(musl 정적, alpine 컨테이너)는 플랫폼 차이를 말하는 곳(S-2 · S-3, 9절 표본 재실행)만 다시 돌렸다. x86_64는 6절 끝의
    0.5.13 · 0.5.14 비교와 N-150부터의 항목만 돌렸다. 다시 돌리지 않은 Linux · x86_64 서술은 지우거나 0.5.10 판의 기록임을 밝혔다.
  - adade453의 시험 전체: behavior 1,739/1,739(네 shard, 종료 0), lib-test 214/214, cli-test 20/20, lsp-test 69/69.
- 재현 파일. 열린 N 항목의 재현은 저장소의 `docs/study/repro/`에 있다(검증 칸의 `repro/…`). 그 밖의 재현(`ex/10o/…` O · S 항목,
  `ex/10n/…` N 항목, `ex/10f/fNNN_*.cy` 닫힌 F 항목)은 세션 scratchpad에 두었으므로, 닫힌 항목은 행의 서술과 회귀 시험이 원본이다. 출력의
  예제 경로 접두는 `$EX/`로 줄였다.
- 검증 표기.
  - 실행 확인: 0.5.13 바이너리(rs13, 필요하면 dbg13)로 돌려 출력을 확인했다. `src/test`의 시험 파일을 CLI로 직접 돌린 것도 여기 넣고 경로를 적었다.
  - 회귀 시험 확인: 그 항목의 회귀 시험이 adade453의 `src/test/`(또는 `src/lib_test/`)에 있고 `src/behavior_test.zig`에 등록돼 있으며,
    adade453의 시험 전체가 통과한다. 이 기계에서 그 경로를 돌릴 수 없는 것(wasm32, AVX2, 호스트 메서드)에 썼다.
  - 코드 판독: 실행하지 않고 adade453의 소스를 읽어 확인했다.
  - 기록 인용: 릴리스 노트 · 결정 문서 · 옛 판의 서술을 옮겼고 0.5.13에서 다시 확인하지 못했다.
- 닫힌 F 항목의 커밋은 등록부 행에 적힌 수정 커밋이 있으면 그것을, 없으면 그 행을 처음 "수정"으로 적은 커밋을 썼다. 릴리스는
  `git describe --contains`로 그 커밋을 처음 포함한 태그다. 이번 재판정에서 건전성 구멍 · 메모리 손상 · double free · 조용한 오답의 81행은
  릴리스 칸을 모두 다시 대조했고 틀린 것이 없었다. 호스트 abort 표에서 커밋 하나를 바로잡았다(F-138: `6a155275` → `118f0c62`, 릴리스는 그대로
  0.4.11). 나머지 표의 커밋 칸은 전수 대조하지 않았다.

### 결함 분류(jargon)

| 분류 | 뜻 |
| --- | --- |
| 건전성 구멍(soundness hole) | 타입 · borrow 규칙에 빈칸이 있어, 규칙을 모두 통과한 프로그램이 raw pointer 없이 정의되지 않은 동작에 닿는다. `I-unsound`의 부분집합이다. 그 라벨은 구현 버그로 뚫린 경우도 담지만 여기서는 규칙 쪽만 가리킨다 |
| use-after-free · dangling 등 메모리 손상 | 규칙은 맞는데 구현이 어겨서, 해제된 힙 · 옮겨진 스택을 읽거나 쓴다(temporal safety). 표에는 범위 밖 접근(spatial, F-93)과 type confusion(F-128)도 넣었다. 넓은 뜻에서는 이것도 unsoundness다 |
| double free | 같은 값의 소멸자 · 해제가 두 번 돈다(소멸자만 두 번 도는 double drop 포함) |
| data race | 두 스레드가 동기화 없이 같은 메모리에 접근하고 그중 하나 이상이 쓰기다. 닫힌 F 항목에는 없고 O-2가 이것이었다(0.5.11에서 닫힘) |
| 조용한 오답 | 컴파일 · 실행이 성공하고 값만 틀린다. 좁은 뜻의 wrong-code(silent miscompilation: 컴파일러 · VM이 의미와 다른 코드를 냄)에, 표준 라이브러리의 틀린 결과와 정의된 의미 자체가 함정이던 경우를 더한 범주다(9절 표 머리에 내역) |
| 호스트 abort | 컴파일러 · VM이 panic · segfault로 호스트 프로세스를 끝낸다. Csmith의 crash를 런타임까지 넓힌 것. 메모리 손상의 결과로 abort하는 것은 원인 쪽 분류에 넣었다 |
| 잘못된 프로그램 수용(accepts-invalid) | 오류여야 할 프로그램이 통과하지만 메모리 안전은 깨지지 않는다 |
| 맞는 프로그램 거부(rejects-valid) | 매뉴얼상 맞는 프로그램이 컴파일 오류 |
| 보안(권한 우회) | 호스트가 건 권한 설정(`deny_*`, 모듈 허용 표) 밖의 효과를 스크립트가 낸다. 메모리 안전과는 다른 축이다. O-14가 이것이었다(0.5.11에서 닫힘) |
| 동시성 · 평가 순서 · 누수 · 자원 제한 · 성능 · 플랫폼 · 진단 · API · 문서 불일치 | 이름 그대로 |

축은 둘이다. "설계"는 규칙이 없거나 틀렸던 결함(고치려면 언어 · 표준 라이브러리의 계약을 바꿔야 함), "구현"은 규칙은 맞고 코드가 그
규칙을 지키지 못한 결함이다. "건전성 구멍"은 정의상 모두 설계 축이다. borrow checking 구멍은 [06장](06-memory-ownership.md)과
`docs/decisions/project_borrow_model.md`의 뿌리 R1 · R3 ~ R6(다섯 개. 결정 문서에 R2는 없다)과 대응시킨다.

## 4. 한눈에 보기

### 4.1 판정 결과

0.5.13(adade453)에서의 상태와, 그 판정을 무엇으로 했는가다.

| 묶음 | 닫힘 | 부분 | 열림 | 0.5.13 뒤 고침 | 계 | 비고 |
| --- | --- | --- | --- | --- | --- | --- |
| F(0.5.10 판에서 닫힌 242건) | 241 | - | 1 | - | 242 | 다시 열린 것은 F-271(Debug 빌드만, N-146). 2건은 정책 · 문서로 닫음(F-42, F-43) |
| F-60 | - | - | - | - | 1 | 결함 아님(`ptr_table` 용도 오해 정정) |
| O-1 ~ O-23 | 14 | 1 | 8 | - | 23 | 부분은 O-23. F 번호로 열린 다섯(F-54 · F-66 · F-78 · F-225 · F-273) 가운데 F-66(O-13) · F-273(O-1)이 닫혔다 |
| S-1 ~ S-12 | 1 | 3 | 8 | - | 12 | 5절 끝의 표 |
| N-1 ~ N-139 | 116 | 7 | 13 | 3 | 139 | 6절 |
| N-140 ~ N-147(이번에 등록) | - | - | 6 | 1 | 8 | N-140은 0.5.13 뒤 고침. N-141은 0.5.13에 없는 기능의 한계라 열림에 세지 않았다(84825676 뒤의 것) |

검증 방법별 수(항목마다 가장 강한 방법 하나로 셌다).

| 묶음 | 실행 확인 | 회귀 시험 확인 | 코드 판독 | 기록 인용 |
| --- | --- | --- | --- | --- |
| 닫힌 F 242 + F-60 | 216 | 15 | 11 | 0(F-60은 해당 없음) |
| O 23 | 21 | 0 | 2(O-10 · O-13) | 0 |
| S 12 | 8 | 0 | 4(S-4 · S-6 · S-8 · S-9) | 0 |
| N-1 ~ N-139 | 132 | 1(N-121) | 6(N-4 · N-60 · N-99 · N-112 · N-118 · N-139) | 0 |
| N-140 ~ N-147 | 8 | 0 | 0 | 0 |

실행 확인 가운데 일부는 항목의 한 꼴만 돌렸고, 돌리지 못한 변형은 행에 적었다(예: O-5의 F-225 다른 절반, N-49의 `f15`, F-129의 문구 10개 중
3개). "기록 인용 0"은 판정 전체를 인용에만 기댄 항목이 없다는 뜻이고, 행 안의 곁가지 서술에는 인용이 남아 있다. O-10은 코드 판독과 결정
문서 인용이다.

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

메모리 안전에 직접 닿는 것(건전성 구멍 + 메모리 손상 + double free)은 44건, 호스트를 끝내는 것까지 더하면 95건이다. 건전성 구멍 23건이
모두 설계 축인 것은 관찰이 아니라 3절의 정의에서 나온다(규칙이 없어서 뚫린 것만 그렇게 불렀다). 정의와 무관한 관찰은 비율과 닫는 방식이다.
메모리 안전을 깬 44건 가운데 25건(건전성 구멍 23 + double free의 설계 2)이 규칙의 빈칸이었고, 구현을 다듬어서가 아니라 매번 거절 규칙
하나를 더하는 결정(대개 깨지는 변경)으로 닫혔다. 나머지 19건은 규칙은 있었는데 코드 생성기(당시 `bc_gen`) · VM · core.cy가 그것을 어긴 경우다.
이 95건은 이번에 모두 0.5.13에서 닫혀 있음을 확인했다(실행 확인 92, 회귀 시험 확인 3: F-138 · F-187 · F-264).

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
| 0.5.11 | 12-14 | O 14 + N 55 | 0.5.10 판 학습 가이드 재작성(O · S), 구현마다의 서브에이전트 리뷰(N-3 ~), `binary` · `net` · `http` 모듈, 빌림 마감 세션 |
| 0.5.12 | 12-19 | N 21 | MIR 조각마다의 리뷰(N-65 ~ N-98) |
| 0.5.13 | 12-22 | N 40 | MIR M4 감사와 트리 경로 삭제, `s.spawn`, 등록부 재판정(N-101 ~ N-132) |
| 0.5.13 뒤 | 12-22 | N 4 | N-124 · N-133 · N-134(f3dd45bc까지), N-140(84825676) |

0.5.10까지의 수는 F 번호만 센다. 릴리스 노트의 "고침" 절에는 번호 없이 고친 결함이 더 있다(0.5.2의 15건, 0.5.10의 2건 등). 0.5.11부터는
F 번호를 붙이지 않으므로 O · N으로 셌다. O 14개는 수정 커밋을 `git tag --contains`로 확인했다. N의 릴리스는 행에 적힌 고친 날짜를 태그
시각(0.5.11 12-14 09:02, 0.5.12 12-19 16:01, 0.5.13 12-22 16:26)에 맞춘 근사다(13일까지 0.5.11, 19일까지 0.5.12). 부분으로 남은 7개와 S
항목은 세지 않았다.

## 5. 열린 항목

0.5.13(adade453)에서 재현되는 것만 적는다. O 항목 23개 가운데 14개는 닫혀 9절 끝("닫힌 O 항목")으로 옮겼다. 남은 O 항목은 아래 표와
그 뒤의 절에, 작은 코드 결함 S-1 ~ S-12는 이 절 끝의 표에, 열린 N 항목은 6절 머리의 현황과 표에 있다.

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

닫힌 O 항목(9절 끝): O-1 · O-2(spawn 스레드와 전역, `544fcbab`), O-3(지역에 담은 borrow의 런타임 표시, `ed97994f`), O-4(조건식 안 `scope` 호출의
오탐, `176ca913`), O-13(역사 문서의 주석, `dfbb595d`), O-14 ~ O-22. 모두 0.5.11에 처음 들었다.

무게 순서. 0.5.13에서 가장 무거운 것은 O · S가 아니라 N 항목에 있다. 스크립트만으로 호스트를 끝내거나 해제된 메모리에 닿는 것이 먼저다.

1. 타입 혼동: N-140(choice `switch`의 본문 없는 `case`가 payload 타입이 다른 캡처 `case`로 이어짐. rs13은 segfault 뒤 종료 134, 반대 방향은
   조용한 0. 0.5.10에도 있었고 84825676에서 고침).
2. 세션 · 다시 쓰는 VM: N-134(`persist_main` 세션의 힙 값 전역이 둘째 입력에서 segfault, 0.5.13 뒤 고침), N-135(세션이 아닌 VM의 둘째 eval이
   모듈 전역에서 SIGSEGV. f3dd45bc에서는 안전한 panic(그 커밋의 lib 시험 기대값으로 읽음)이지만 그 전역을 쓸 수 없다는 한계는 남음). 세션 호스트(tars-agent)에 직접 닿는다.
3. 별칭 exclusivity의 남은 구멍: N-43(trait 객체의 span을 `for`로 도는 중 객체 변경, 0.5.14 뒤 고침), N-56(호출이 돌려준 슬라이스에 쓰기), N-142(`m[k]` 자리가
   부르는 키의 `hash`가 그 맵을 바꿈). 셋 다 use-after-free이고 rs13에서 segfault한다. 결정 문서와 매뉴얼이 한계로 적은 것이다.
4. 정리 경로: N-143(취소된 fiber의 `@deinit` panic이 ReleaseSafe에서 'unexpected 4', 같은 VM의 다음 panic이 abort), N-124(프로그램 끝 순환
   panic과 살아 있는 spawn 스레드, 0.5.13 뒤 고침), N-126(사용자 `@send`가 만든 자원의 소유).
5. 조용히 틀리는 것: 평가 순서 N-80 · N-81 · N-136 · N-137, O-23의 남은 인자 꼴, N-133(0.5.13 뒤 고침).
6. 누수와 한계: cancel 경로의 누수 N-65 · N-69 · N-71 · N-81, N-83 · N-125, 컴파일러 한도 N-127 · N-128, 성능 N-144 · N-146.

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

infer 매개변수는 구조적 템플릿 일치(`Slice[%T]`에 `Slice[int]`)만 하고, trait 같은 "이 인터페이스를 만족하는 타입"
으로부터 `T`를 끌어내지 않는다. Rust라면 `impl AsRef<[T]>`의 associated 위치에서, Haskell이라면 type class의 instance resolution이
푸는 문제다. core는 이 자리를 타입 메서드의 `with AsSpan[T]`(`src/builtins/core.cy:1402`)와 수신자의 `T`가 이미 정해진 메서드
매개변수(`:1789` `` fn (&Slice[]) `+`(arr AsSpan[T]) ``)로만 쓴다.

F-225의 다른 절반("infer 자리만 다른 오버로드 둘이 'already been declared with the same function signature'")은 0.5.10 판에서도
재현하지 못했고 0.5.13에서도 같다. `fn f(xs &&[]%T)`와 `fn f(xs &&Array[%T])`(`f225_infer_overload.cy`)는 컴파일되고 맞는
오버로드를 부른다(`1`, `2`. 실행 확인). 0.5.10 판이 돌린 나머지 변형(`&` · 값 매개변수 · 메서드 · 다른 모듈)은 이번에 다시 돌리지
않았다(기록 인용). 원래 재현 소스가 남아 있지 않아 어느 꼴이었는지, 언제 닫혔는지 확정하지 못했다. `random.choice` · `shuffle`은
여전히 `[]T`만 받는다(`src/std/random.cy:88` · `:94`, 코드 판독).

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

열 번호는 바이트 기준이다. `s := '한글한글' + 1`에서 오류 위치인 `1`은 15번째 글자인데 위치는 `1:23`이다. 0.5.10은 캐럿도 바이트
수만큼(22칸) 밀려 찍혔다. 0.5.11이 캐럿 앞 공백을 글자 수로 세게 고쳐(`8ed615be`, 2026-12-11, 0.5.11 노트 "caret 앞의 공백을
바이트가 아니라 글자 수로 센다") 지금은 14칸이다. 열 번호 자체와, 한글처럼 두 칸을 차지하는 글자의 표시 폭은 그대로라 터미널에서는
여전히 캐럿이 왼쪽으로 어긋난다.

```text
CompileError: Can not apply `+` to `str` and `int`. To join them, write `'한글한글%{1}'`.

$EX/f78_column.cy:1:23:
s := '한글한글' + 1
              ^
```

CLI는 첫 오류에서 멈춘다(`f78_two_errors.cy`: `x := undefined_a` · `y := undefined_b`에서 첫 줄만 보고). 언어 서버는 0.4.10부터
본문마다 첫 오류를 내는 오류 복구를 쓰고(`cl_vm_set_error_recovery`) 위치를 UTF-16으로 준다. CLI 경로에만 남은 한계다.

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

`info=12297829382473034410`은 0xAAAAAAAAAAAAAAAA, 즉 초기화되지 않은 프레임 정보다(0.5.13에서는 `%6` · `%7`도 그 값이다. locals의
주소 값은 실행마다 다르다). `f`는 인라인되어 main의 프레임을 찍고, main은 읽을 함수 메타데이터가 없다(`src/builtins/meta.zig:306`
`dump_frame`이 `get_pc_func_metadata`의 `stack_size` · `ret_size`로 프레임을 자른다). 인라인되지 않게 재귀를 넣은
`f31_dump_frame_fn.cy`에서는 `info=10`과 `locals: %5=7, %6=0, %7=8, …`로 매개변수와 지역이 맞게 나오고, 그 뒤 쓰이지 않은 슬롯은
0xAAAA…로 찍힌다. 디버그 도구라 영향은 낮지만, 인라인(`docs/decisions/project_bc_inline.md`)이 디버그 정보와 어긋나는 사례다.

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

캡처는 복사이고, borrow 캡처는 사용자가 `b := &counts`로 명시해야 한다(F-127의 "안 B"). 문구가 알려 주는 대로 `b := &counts` 뒤
`names.sort(|x, y| b[x] < b[y])`로 바꾸면 `{'b', 'c', 'a'}`가 나온다(`f127_capture_borrow.cy`, 실행 확인). 등록부가 "안 A"라 부른
일반 지역 캡처(Rust 클로저처럼 사용 방식으로 캡처 모드를 추론)는 없다. 문구가 우회를 정확히 알려 주므로 진단이 아니라 표현력의 과제다.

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

리터럴은 목표가 없으면 `int`로 정해진 뒤 float으로 바뀐다. `r64`를 거치면 부호 없는 값(F-101)이다. 매뉴얼에 적힌
동작이지만, 같은 64비트 패턴이 경로에 따라 다른 값이 되는 조용한 변환이다.

### O-10. 호스트 함수 안에서 막힌 호출의 중단 (F-42 잔여)

0.5.13에서 열림(코드 판독 · 기록 인용. 실행으로 재현하지 않았다).

`cl_vm_interrupt`와 fuel은 VM의 검사점(반복 · 호출)에서만 본다. 호스트 함수 안(긴 I/O 등)에서 막히면 끊지 못하고 호스트 함수가 직접
확인해야 한다(`docs/decisions/project_vm_interrupt.md` "미정" 절, 81행). 그 확인은 `cl_thread_interrupted(t)`로 공개돼 있고,
`os.exec` · `os.cmd`는 0.4.21(F-209 · F-210, `33842c2f`)에서 중단을 보게 고쳤으며, 0.5.10은 timer만 기다리는 eval이 VM 안에서 자며
100 ms마다 `cl_vm_interrupt`를 본다(0.5.10 노트). 일반 호스트 함수는 여전히 협조적 중단이다. CLI에는 fuel · interrupt 옵션이 없어
(`cyber --help`에 없음, 실행 확인) 스크립트만으로는 재현할 수 없다. 이웃 항목으로 N-139(스레드를 멈추는 동안 들어온 호스트 중단
요청의 유실, 6절)가 있다.

### O-11. 바이트코드 직렬화 없음 (F-54)

0.5.13에서 열림(코드 판독, 시작 시간은 실행 확인).

호스트 함수 호출은 함수 주소를 명령의 48비트 즉시값으로 넣는다. 0.5.13에서 코드 생성이 MIR 경로로 바뀌며 자리가 옮겨졌다:
직접 호출은 `src/bc_emit.zig:1369-1370`(`call_host` 뒤 `c.buf.setOpArgU48(start + 2, @intCast(@intFromPtr(func.data.hostFunc.ptr)))`),
함수 값은 `:667-668`(`fn_host`)이다. 그래서 컴파일 결과를 파일로 캐시할 수 없고 VM마다 core를 다시 컴파일한다. 다만 extern 함수
포인터 호출(`src/mir_bc.zig:2252-2253`)과 전역 주소(`src/bc_emit.zig:443`)는 `rt_relocations`(`src/chunk.zig:430`)에 적어 실행 전에
채우므로, 재배치 기반은 일부 있다(코드 판독). 직렬화 대신 0.5.10은 core와 표준 모듈의 함수 본문을 쓰일 때만 컴파일하고
(`cl_mod_lazy_bodies`), 0.5.11은 표준 모듈의 extern 함수를 처음 부를 때 묶는다(0.5.11 노트). 지금 바이너리로 잰 시작 시간
(macOS aarch64, `hyperfine -N -w 5 -r 30`, 다른 작업이 같은 기계를 쓰는 중이라 대략값이다):

| 측정 | 0.5.13(평균 ± 표준편차, 최솟값) | 0.5.10(같은 조건) |
| --- | --- | --- |
| `print(1)` | 12.9 ms ± 2.5, 9.6 ms | 11.4 ms ± 2.6, 8.4 ms |
| `use os` + `print(1)` | 15.7 ms ± 2.7, 12.0 ms | 13.7 ms ± 2.0, 11.3 ms |

0.5.10 판이 한가한 기계에서 잰 값(0.5.10: 7.3 ms · 9.7 ms)보다 둘 다 크게 나왔으므로 절대값이 아니라 두 버전의 비교로만 읽는다.
0.5.13이 1 ~ 2 ms 느리게 보이지만 표준편차 안이다. Linux 값은 이번에 재지 않았다. 직렬화를 하려면 호스트 함수 호출도 extern처럼
재배치 목록에 적고 로드 때 채워야 한다(ELF 동적 링크의 재배치와 같은 간접화).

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

(종료 1.) F-96이 고친 것은 오류를 버리지 않고 panic하는 것이었다. trace는 오류를 만든 `return` 줄이 아니라 `main`의
선언 줄을 가리킨다. `fn main() -> error`도 같다(`f96_main_error.cy`, 같은 문구와 `1:1`). 오류 값이 생성 위치를 들고 다니지 않는
설계(Zig의 error return trace와 대비)의 결과이고, 0.5.13의 HANDOFF 결정 대기 목록에 "`main` 오류 trace 위치"로 올라 있다.

### O-23. 인자가 식이면 overload가 선언 순서를 따른다 (F-21 잔여, 03장 6.2. 부분 닫힘)

0.5.13 판정: 부분. 0.5.10에서 재현한 꼴(인자가 호출식 `h(get())`)은 0.5.11에서 닫혔다(`2aa23e90`, 2026-12-11,
`docs/decisions/project_overload_exact_match.md`). 인자가 그 밖의 식(`n + 1`, `-n`, `if (c) 1 else 2`, lambda, 블록)이면 지금도 모호성 검사를
건너뛰고 선언 순서가 결과를 정한다. 실행 확인(rs13, macOS aarch64. rshead도 같다).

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

0.5.10은 `overload_hole.cy`가 `option`, `overload_hole2.cy`가 `result`를 찍었다(종료 0. rs10으로 다시 확인). 0.5.13은 둘 다 컴파일 오류다.

```text
CompileError: The call is ambiguous: both `fn h(?int) -> str` and `fn h(!int) -> str` match, and neither is more specific. Write `h(?int(get()))` or `h(as[!int] get())`.

$EX/overload_hole.cy:9:7:
print(h(get()))
      ^~~~~~~~
```

고친 방식(코드 판독). 호출식 인자는 대상 타입 없이 한 번 분석해 그 결과 타입으로 후보마다 변환만 맞춰 본다(C++처럼 인자 타입으로 판정,
`src/sema_func.zig:1477` `checkAmbiguousCallArgs`). 부모 호출이 후보마다 인자를 다시 분석할 때 안쪽 호출의 검사가 매번 다시 돌면 중첩
깊이에 지수로 늘므로, 한 오버로드 매칭 동안 같은 함수 본문 · 같은 ct 블록의 같은 호출은 한 번만 검사한다(`Chunk.ambiguity_checked`,
`src/chunk.zig:302`). 회귀 시험은 behavior `functions/call_overload_call_arg.cy` · `call_overload_call_arg_error.cy` ·
`call_overload_call_arg_ct_error.cy` · `call_overload_nested_deep.cy`(모두 `src/behavior_test.zig`에 등록, adade453의 behavior 시험 1739개 통과).

남은 것(실행 확인). 검사는 인자가 이름 · 리터럴 · 멤버 접근(`isProbeSafeArg`, `src/sema_func.zig:1411`)이거나 호출식일 때만 돈다. 그 밖의
식이 하나라도 있으면 `checkAmbiguousCall`(`:1426`)이 바로 돌아간다.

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

`overload_resid3.cy`는 `option` 두 줄, `overload_resid4.cy`는 `result` 두 줄이다(종료 0). 같은 파일에 `print(h(n))`을 더하면 그 줄은
'The call is ambiguous ...' 오류다. `h(if (c) 1 else 2)`도 선언 순서를 따른다(`overload_resid.cy` · `overload_resid2.cy`). 즉 `h(n)`은 오류인데
`h(n + 1)`은 통과하고 선언 순서가 의미가 된다. 결정 문서 81행이 "람다 · 블록과 그 밖의 식(`a + b`, `x!`)은 전처럼 건너뛴다"로 적은
문서화된 구멍이지만, 매뉴얼(`docs/docs.md` "The declaration order does not decide what a call means.")은 이 예외를 말하지 않는다.
분류: 문서화된 조용한 오답(범위가 줄었다). 뿌리는 그대로다. 기대 타입이 인자 분석에 들어가는 bidirectional 검사라 후보마다 인자를
다시 분석해야 하고, 그 재분석이 부작용(인스턴스화, 문장 끌어올림)을 갖는다(7절 O). 이항 · 단항 산술식처럼 피연산자가 이름 · 리터럴뿐인
식은 호출식과 같은 방식(대상 없이 한 번 분석)으로 덮을 수 있어 보이지만 리터럴이 섞이면 대상에 따라 타입이 달라진다(결정 문서 81행).

### 작은 코드 결함 (S-1 ~ S-12)

다른 장이 찾은 것 가운데 위 항목보다 가벼운 코드 결함이다. 0.5.13 판정은 12개 가운데 열림 8(S-1 · S-2 · S-3 · S-4 · S-6 · S-7 · S-9 · S-11),
부분 3(S-5 · S-10 · S-12), 닫힘 1(S-8)이다. "실행"은 rs13(macOS aarch64)으로 이 장에서 다시 돌린 것, "코드 판독"은
`adade453` 소스를 읽은 것이다. 예제는 `ex/10o/`에 있다.

| 가칭 | 내용 | 분류 | 발견 장 | 0.5.13 판정 | 검증 |
| --- | --- | --- | --- | --- | --- |
| S-1 | `-DCGOTO=0`(switch dispatch) 경로가 컴파일되지 않는다. `NEXT()`의 `goto beginSwitch` 뒤 `;` 누락(`src/vm.c:658`)으로 `src/vm.c:679:9: error: expected ';' after goto statement`(`:690`도 같음). computed goto가 없는 컴파일러로는 빌드할 수 없다. 빌드는 늘 `-DCGOTO=1`을 준다(`build.zig:695`) | 플랫폼(잠재) | [05장](05-vm-runtime.md) D-4 | 열림 | 실행 확인(`zig cc -fsyntax-only -DCGOTO=0 -Isrc src/vm.c`, 종료 1) |
| S-2 | musl처럼 FFI가 꺼진 빌드에서 `os.now()`가 panic 'Calling an extern function requires FFI, which this build disables (-Dffi=false).'(Linux에서 `clock_gettime`을 extern으로 부름, `src/std/os.cy:1481`). 배포 gnu 빌드는 무관. 0.5.13의 `os.now()`는 `Error!int`를 돌려줘 `os.now()!`로 쓴다 | 플랫폼(기능 공백) | [05장](05-vm-runtime.md) D-3 | 열림 | 실행 확인(`os_now.cy`: macOS `true`, Linux aarch64 musl panic · 종료 1) |
| S-3 | 세그폴트 처리기가 'Segmentation fault at address …'를 찍은 뒤 2차 panic 'integer does not fit in destination type'으로 끝난다(macOS에서 종료가 SIGSEGV가 아니라 SIGABRT 134로 보이는 이유) | 진단 | [09장](09-agent-loop-and-roadmap.md) 8.7 | 열림 | 실행 확인(`segv.cy`: `p := as[Ptr[int]] 8; print(p.*)`. macOS는 두 줄 뒤 종료 134, Linux musl은 같은 두 줄 뒤 종료 139) |
| S-4 | `Type.cast`의 kind 검사가 `cy.Trace` 빌드에만 있다(`src/types.zig:533`). ReleaseSafe에서는 타입 검사기의 논리 오류가 그대로 메모리 해석 오류가 된다(F-22 · F-196이 이 경로) | 방어 깊이 | [02장](02-symbols-and-types.md) 8절 | 열림 | 코드 판독 |
| S-5 | borrow의 마지막 사용을 소스 텍스트로 판정한다. 0.5.10에서는 주석 · 문자열 속 이름이 borrow를 늘렸다. 0.5.11이 주석과 문자열의 글자 부분을 지우고 센다(`332715c5`, 2026-12-13, `sema_stmt.lastNamingStmt` + `sema_borrow.codeText`, `src/sema_stmt.zig:169` · `src/sema_borrow.zig:573`). 남은 것: 판정은 여전히 텍스트라, 같은 철자의 리터럴 필드 이름(`p := P{elem=5}`)이 borrow를 늘린다. 문구('Expected exclusive access. There is another active borrow to `a`.')는 borrow를 살려 둔 줄을 짚지 않는다. 안전 쪽 오탐 | 맞는 프로그램 거부 · 진단 | [06장](06-memory-ownership.md) 6.2 | 부분 | 실행 확인(`03_nll_comment.cy` · `03_nll_string.cy`는 0.5.10 거부 → 0.5.13 통과. `03_nll_member.cy`는 0.5.13도 `a.append(4)` 줄에서 거부) |
| S-6 | deny 면제 판정이 둘이다. `deny_raw_ptrs`는 uri 이름(`is_std_module_uri`, `src/compiler.zig:2529`), `deny_spawn` · `deny_ffi`는 `markBuiltinModule`(`src/builtins/core.zig:302`)이 켠 `is_builtin`. 기본 로더 표의 24개 가운데 `retry` · `url` · `glob`은 앞에만 든다(세 모듈의 `bind`가 `markBuiltinModule`을 부르지 않는다). 지금 세 `.cy`에 `spawn` · extern이 없어 드러나지 않는다 | 권한 모델(잠재) | [08장](08-embedding-builtins-tests.md) 4.5 | 열림(0.5.10의 `retry` 하나에서 셋으로 늘었다) | 코드 판독(`rg markBuiltinModule src/std src/builtins`, `rg 'spawn\|#\[extern' src/std/{retry,url,glob}.cy`에 결과 없음) |
| S-7 | `persist_main` 세션에서 한 줄 eval마다 `cl_vm_memory_used`가 약 11 KiB씩 는다(1,000회에 +11,070 KiB. 0.5.10은 약 10.7 KiB, +10,895 KiB). 메모리 한도를 턴마다 `used + N`으로 다시 걸지 않으면 긴 세션이 한도에 닿는다. tars-agent 명세 08은 이 안내를 넣었다 | 자원(세션 누적, 7절 E) | [09장](09-agent-loop-and-roadmap.md) 5.1.3 | 열림 | 실행 확인(`sess_mem.c`: `x := 1` 뒤 `x = x + 1`을 1,000번 eval, libcyber ReleaseSafe) |
| S-8 | 모듈 resolver에 main의 암묵적 `core`도 `curUri = main`으로 들어온다(`src/compiler.zig:1030`). 동작은 그대로이고, 0.5.11이 매뉴얼 "Allowing modules."에 "an allow list must contain `core`, or every eval fails"를 적었다 | API 불일치 | [08장](08-embedding-builtins-tests.md) | 닫힘(0.5.11, 문서로) | 코드 판독(`docs/docs.md` 10071행) |
| S-9 | 버린 분석이 남긴 것이 다 되돌려지지 않는다(과대 근사, `src/sema_func.zig:1686` `undoProbe`의 'TODO: Also remove the statements and expressions generated.'). 모호성 검사 `checkAmbiguousArgs`는 맞는 후보를 8개까지만 센다(`:1520` `matched: [8]*cy.Func`) | 근사 | [03장](03-sema-and-ir.md) | 열림 | 코드 판독 |
| S-10 | 진단 묶음. (닫힘) 'Function body too large.' · 'String literal too long…'이 위치를 두 번 찍던 것은 0.5.13에서 한 번만 찍는다. (열림) 없는 모듈 오류는 'Import path does not exist: …' 뒤에 `in <파일>`만 있고 줄이 없다. resolver 거부도 `src/sema_resolve.zig:258`이 `resolveModuleUriFrom`에 넘기는 `node.spec`이 `use os` 꼴에서는 null이다(코드 판독). 지역 이름 오타에 'Did you mean'이 없다('Undeclared variable `coutn`.'). 삼항 `?:`에 'Expected `else`.'만 나온다. 문장과 같은 깊이의 `.name` 줄에 'Can not infer symbol from `.to_upper`.'만 나오고 체인 규칙 안내가 없다. `print(type.of(x))` 오류('Unsupported expansion of compile-time value of type: `type`.')가 `type.name`을 안내하지 않는다 | 진단 | 01 · 03 · 04 · 08 · 09장 | 부분(여섯 가운데 하나 닫힘) | 실행 확인(`s10_bigstr.cy` · `s10_bigloop.cy`는 rs10에서 위치 둘, rs13에서 하나. `s10_nomod.cy` · `s10_typo.cy` · `s10_ternary.cy` · `s10_chain.cy` · `s10_typeof.cy`). resolver 거부는 코드 판독 |
| S-11 | 바이트코드 덤프 `write_inst`(`src/bytecode.zig:223`)에 case가 없는 명령(`fn_vm`, `const_32`, `imod`, `f2i` 등)의 피연산자와 `idiv`의 bits가 찍히지 않는다. 0.5.13의 opcode 145개 가운데 case 없는 것은 29개다(피연산자가 없는 `ret_0` · `end` · `trap` 등을 넣어 센 수. 0.5.10 판의 21은 세는 법이 달랐다) | 진단(디버그 도구) | [04장](04-bytecode-gen.md) | 열림 | 실행 확인(`s11.cy`의 `cyber compile` 덤프: `.imod: `, `.f2i: `, `.fn_vm: `가 비어 있고 `.idiv: %8 = %2 / %3`에 폭이 없다) · 코드 판독(수) |
| S-12 | 코드 생성의 상수 배 비효율. 0.5.12의 MIR 경로가 일부를 없앴다: 인라인 뒤의 mov 사슬과 다중 대입의 임시(`a, b := y, x; z := add(a, b)`가 `add_ovf` 하나), `@destruct[str]`의 `add_i16 +0`(`dtor_str`로 바뀜). 남은 것: `x - k` 즉치 명령 없음(`const_16s` + `sub_ovf`), print 보간의 `copy_str` 중복 | 성능(상수 배) | [04장](04-bytecode-gen.md) | 부분 | 실행 확인(`s12.cy`의 `cyber compile` 덤프 한 개. 측정은 하지 않았다. 상세는 04장) |

### 문서 · 잔재

코드의 동작은 맞고 문서 · 주석 · 죽은 코드가 어긋난 것이다. 0.5.10 판이 적은 19행은 모두 0.5.11에서 고쳤다(`docs/releases/0.5.11.md`
"매뉴얼 · 에이전트 안내의 불일치 고침", 죽은 코드는 `dfbb595d` 등). 이번에 `adade453`의 문서와 소스를 `rg`로 다시 찾아 확인했다(코드 판독).
행의 줄 번호는 0.5.10 것이다. 마지막 행은 이번에 새로 본 것이다.

| 대상 | 어긋난 점 | 발견 장 | 0.5.13 판정 |
| --- | --- | --- | --- |
| `docs/agent-guide.md:83` | "Integer overflow wraps around." 0.5.0부터 panic이다 | 00 | 닫힘(지금 85행이 'Integer overflow.' panic을 적는다) |
| `docs/agent-guide.md:195` | "A closure can only capture variables of type ^T or &T." 0.5.0부터 값 복사 캡처다 | 00 | 닫힘(215행 "A closure copies the locals it uses") |
| `docs/docs.md:1355` | `.?`의 panic 문구를 'Option is empty.'로 적음. 실제는 'Expected active choice tag `1`, found `0`.' | 00 | 닫힘('Option is empty'가 매뉴얼에 없다) |
| `docs/docs.md` "Generic types" | `Any`를 generic 함수 매개변수에 쓴다고 함 | 02 | 닫힘. 0.5.13은 `fn show(x Any)`가 선언에서 '`Any` is not the type of a value. …' 컴파일 오류이고(N-101) 매뉴얼이 그 문구를 적는다 |
| `docs/docs.md:6357` | 컴파일 타임 정수가 "wraps at its width". 실제는 'Integer overflow.' 컴파일 오류 | 05 | 닫힘(7213행: 부호 있는 정수는 오류, raw 정수만 wrap) |
| `docs/docs.md` 키워드 목록 | `spawn` · `as` · `begin` · `const` · `fnsym`이 없다 | 01 | 닫힘(`fnsym`은 확인. 나머지 넷은 01장이 판정) |
| `docs/docs.md` Vectors 절 | `[N]T{...}`의 원소 수 불일치(O-16)를 말하지 않는다 | 07 | 닫힘(1559행에 오류 문구) |
| `docs/docs.md` "Denying raw pointers." | 표준 모듈 목록에 `retry`가 빠졌다 | 08 | 닫힘(`retry`는 들어갔다). 아래 마지막 행을 보라 |
| `docs/docs.md` "Allowing modules." | main의 암묵적 `core`가 resolver에 들어온다는 것(S-8)이 없다 | 08 | 닫힘(10071행) |
| `docs/docs.md` `retry` 예제 | `Policy.delay(0)`이 'Expected a retry of 1 or more' panic이라는 주의가 없다 | 07 | 닫힘(9270행) |
| `docs/releases/0.5.7.md` "비트 연산 우선순위" | "0.5.2에서 시프트만 내리며". 실제는 0.5.3 | 11 | 닫힘(188행 "0.5.3에서") |
| `docs/decisions/project_planned_features.md` | optional chaining이 Planned로 남음. "스레드 끝의 순환 탐지"를 있는 것으로 서술 | 11 | 닫힘(19 · 40행) |
| `docs/decisions/project_error_sets.md` 44 · 122행 | Zig inferred error set이 "anyerror로 물러난다"는 서술 | 02 | 닫힘(44 · 123행 "컴파일러가 스스로 `anyerror`로 물러나지는 않는다") |
| `docs/decisions/project_embedding_module_allowlist.md` | `meta.load`를 "부를 수 없었다"는 기록(O-14) | 08 | 닫힘(44 ~ 48행) |
| `project_embedding_agent_loop.md` · `project_tars_agent_runtime_review.md` · tars-agent spec 08 | 기본 로더 모듈 14개. 0.5.10은 `retry`를 더해 15개 | 09 | 닫힘(0.5.10 기준으로는). 아래 마지막 행을 보라 |
| tars-agent 문서 | 메모리 한도를 턴마다 `used + N`으로 다시 걸라는 안내가 없다(S-7) | 09 | 닫힘(tars-agent `docs/spec/08-cyber-implementation.md` 17행, 그 저장소의 지금 판) |
| `docs/history/embedding_cli.md` | C API 함수 수(O-13) | 10 | 닫힘(48 ~ 49행이 0.4.2 시점의 수임을 밝히고 셈 방법을 적는다) |
| 소스: NaN-boxing 잔재 | `vm.h`의 매크로, `value.zig:40` 주석, 정의되지 않은 `isFloat`를 부르는 함수들, `runtime.zig:263`의 `c.c.curFiber`, `SAVE_STATE` | 05 | 닫힘(`rg -i 'nan.?box\|isFloat\|curFiber\|SAVE_STATE'`에 결과 없음) |
| 소스: 죽은 코드 | parser의 deps 해시, `BinaryExprOp.cast`, `BackendLLVM`의 `error.TODO`, `TokenType.mod_k`, sema가 만들지 않는 IR 코드 6개, `Inst.temp_dst`, 미구현 `CL_JIT` · `CL_LLVM`, 주석 처리된 `cl_run_ready_tasks`와 'Unreachable statement.' 검사 | 01 · 03 · 04 · 08 | 닫힘. `CL_JIT` · `CL_LLVM`은 열거에 남았지만 헤더가 "Only `CL_VM` is implemented"로 밝히고 컴파일은 'The JIT backend is not supported. …' 오류다(`src/compiler.zig:632`) |
| 소스: 낡은 주석 | `bc_gen.zig`의 "u8 indexed" · "u8 register window", `ir.zig` 머리 주석, `examples/libcyber/bind_module.c:7`의 없는 `inject_module.c` | 03 · 04 · 08 | 닫힘(`bc_gen.zig`는 0.5.12에서 지워졌고 `ir.zig` 머리는 MIR 경로를 적는다) |
| `docs/docs.md` "Denying raw pointers." · `project_embedding_agent_loop.md` 31행 · `project_tars_agent_runtime_review.md` 27행 | (이번 판, 신규) 표준 모듈 목록이 15개(`core` … `retry`)에서 멈췄다. 0.5.13의 기본 로더 표(`src/compiler.zig`의 `mods`)는 24개다(`encoding` · `hash` · `url` · `term` · `glob` · `csv` · `binary` · `compress` · `toml`이 더 있다) | 10 | 열림(코드 판독) |

## 6. 새로 재현한 결함

0.5.10 판의 재판정에서 등록부에 없던 동작을 실행으로 확인한 것이 이 표의 처음이다(N-1 · N-2와 번호 없는 세 행). 그 뒤 이 표는 살아 있는
등록부가 됐다. N-3부터는 작업 · 리뷰 중에 찾은 것을 날짜와 출처를 붙여 더하고, 고치면 내용 칸 앞의 괄호에 날짜와 방법을 적는다. F 번호는
더 붙이지 않는다.

이 판은 N-1 ~ N-139의 모든 행을 0.5.13(adade453)으로 다시 판정하고, 이번 재판정이 찾은 N-140 ~ N-147를 더했다. 표의 "0.5.13" 칸은
adade453에서의 상태다: `닫힘`, `부분`(남은 것을 내용 칸에), `열림`, `열림(0.5.13 뒤 고침)`. "검증" 칸은 3절의 표기다. 검증 칸의
`repro/…`는 저장소의 `docs/study/repro/`, `ex/10n/…` · 접두 없는 파일 이름은 세션 scratchpad의 예제, `src/test/…`는 adade453의 시험 파일이다.
rs13 · dbg13은 0.5.13의 ReleaseSafe · Debug CLI, rshead · dbghead는 f3dd45bc, rs10은 0.5.10이다. 내용 칸 끝의 "발견 당시: …"는 옛 판의 macOS ·
Linux 칸(발견 당시 증상)을 옮긴 것이고 다시 돌린 것이 아니다. "뿌리" 칸의 소스 위치와 `bc_gen.*` 이름은 발견 당시 기록이라 0.5.13의 줄
번호와 다를 수 있다(`bc_gen.zig`는 0.5.13에 없다).

현황(0.5.13 = adade453, 2026-12-22). N-1 ~ N-139 가운데 닫힘 116, 부분 7, 열림 13, 0.5.13 뒤 고침 3이다. 새로 등록한 N-140 ~ N-147는
8개다. 빌림 쪽의 지금 상태는 이 절의 '빌림의 열린 구멍'에 있다.

- 메모리 안전(스크립트만으로 닿음): N-43(trait 객체의 span을 `for`로 도는 중 객체 변경, 0.5.14 뒤 고침), N-56(부분: 호출이 돌려준 슬라이스에 쓰기
  `id(xs)[0] = E{...}`, segfault), N-140(choice `switch` 이어지는 `case`의 타입 혼동, 0.5.13 뒤 고침), N-142(`m[k]` 자리가 부르는 키의 `hash`가
  그 맵을 바꿈), N-126(사용자 `@send`가 만든 자원의 소유, 설계)
- 호스트 abort · 세션: N-124(프로그램 끝 순환 panic과 살아 있는 spawn 스레드, 0.5.13 뒤 고침), N-134(전역 소멸 순서. `persist_main` 세션의 힙
  값 전역이 둘째 입력에서 segfault, 0.5.13 뒤 고침), N-135(다시 쓰는 VM의 둘째 eval이 모듈 전역에서 SIGSEGV. f3dd45bc에서는 안전한 panic(그 커밋의 lib 시험 기대값으로 읽음),
  그 전역을 못 쓰는 한계는 남음), N-143(취소된 fiber의 `@deinit` panic이 'unexpected 4', 다음 panic이 abort)
- 평가 순서 · 조용한 오답: N-80(`str` 전역 `+`), N-81(`void` 인자), N-133(제자리 호출이 인자보다 먼저 자리를 찾음, 0.5.13 뒤 고침),
  N-136(빌림을 돌려주는 인자가 받는 쪽을 바꿈), N-137(취소된 제자리 메서드의 값 유실)
- 한계 · 오탐: N-138(사용자 `@index_addr` 자리의 제자리 호출), N-139(멈춤 중 호스트 중단 요청 유실, 코드 판독), N-141(84825676 뒤: 본문 없는
  여러 choice `case`를 컴파일 타임에 평가하면 'CompileError: Unsupported'. 0.5.13에는 그 문법이 없다), N-145(라이브러리 기본 loader의 `glob` ·
  `hash` · `term`이 `use os`에서 실패)
- cancel 경로 누수: N-65 · N-69 · N-71 · N-81(취소 쪽). 그 밖의 누수 N-83(pinned 클로저의 함수 포인터 사본) · N-125(시작 안 된 `Thread`)
- 부분만 닫힌 것(위에 든 N-43 · N-56 말고): N-88(`two()[0].a = 3`이 오류 없이 통과), N-96(인라인이 두 겹이면 pad 안 panic의 trace에 중간
  프레임이 없음), N-103(`never` 문구 둘), N-127 · N-128(컴파일러 한도, 남은 것은 행에)
- 성능 · 시험 체계: N-144(sleep하는 fiber N개가 N², 0.5.10 대비 회귀, 2026-12-23에 고쳤다), N-146(Debug 빌드의 cte 호출 비용, F-271 회귀), N-147(등록 안 된 behavior
  시험 파일 셋)
- 0.5.13 뒤에 등록한 것(위 수에 넣지 않았다): N-148(건전성 구멍), N-149(의미 불일치), N-150 ~ N-152(수 리터럴의 힌트가 만드는 조용한 오답과
  cte의 어긋남), N-153(`cyber.h`의 span), N-154 · N-155 · N-157(진단), N-156(보간 토큰화). 0.5.14에서도 그대로다. N-154 · N-157은 macOS arm64의 0.5.14로도 확인했고, N-153은 0.5.13에서만 돌렸다. N-144 · N-148 ~ N-157은 0.5.14 뒤 2026-12-23에 고쳤다

0.5.10 판 뒤의 기록과 달라진 판정.

- 열림으로 올림: N-43(등록부는 "일부 고침"으로만 적고 열린 목록에 넣지 않았다), N-88 · N-96 · N-103(행은 "고침"이지만 남은 꼴이 재현됨).
- 0.5.13에서는 열림: N-124 · N-133 · N-134(행은 고침. 고친 커밋이 adade453 뒤다).
- 증상을 고쳐 적음: N-134(0.5.13에서는 세션의 segfault. 행은 REPL의 'Double free'만 적었다), N-135(행의 "안전한 panic"은 f3dd45bc의 동작),
  N-71(저장소 재현의 인덱스 꼴은 N-79 뒤 새지 않는다. `scope` 함수 · 사용자 `@index_addr` 자리 호출이 샌다), N-127(호출 원소 한도는 `h(i)!`
  꼴에서만 재현).
- 닫힘 그대로: 2026-12-22 재실행이 닫힘으로 본 N-70 · N-76 · N-78 · N-84, 같은 날 닫은 N-57 · N-64 · N-73 · N-79 · N-101 ~ N-103(문구 둘
  빼고) · N-120 ~ N-123 · N-129 ~ N-132.

| 가칭 | 내용 | 분류 | 뿌리 | 0.5.13 | 검증 |
| --- | --- | --- | --- | --- | --- |
| N-1(O-3) | (2026-12-09 고침: 지역에 담은 빌림의 표시, `project_alias_exclusivity.md` "지역에 담은 빌림") `a := ^Array…; b := a; r := &a.*[0]` 뒤 `b.* <<` 반복, `r.*`가 해제된 버퍼를 읽음. 발견 당시(0.5.10): macOS · Linux 모두 쓰레기 값, 종료 0 | 건전성 구멍 · use-after-free | 런타임 exclusivity 기록이 문장 단위 | 닫힘 | 실행 확인(`n01_ref_alias.cy`, rs13 · dbg13: panic 'Cannot change `b.*` while a local borrows `a.*[0]`, ...', 종료 1) |
| 06장 `17_alias_direct`(O-3) | 같은 구멍, 원소가 `str`. 발견 당시(0.5.10): Zig 안전 검사 panic, 종료 134(두 플랫폼) | 같음 → 호스트 abort | 같음 | 닫힘 | 실행 확인(`n01b_alias_direct.cy`, rs13 · dbg13: panic 'Cannot change `h2.xs` while a local borrows `h.xs[0]`, ...', 종료 1) |
| N-2(O-2) | (2026-12-11 고침: `global_addr`, `project_spawn_globals.md`) spawn 스레드의 전역 순회와 main의 `<<`가 경쟁. 발견 당시(0.5.10): macOS는 OOB panic 또는 segfault(134), Linux는 OOB panic · segfault · `Aborted`, 가끔 정상 | 건전성 구멍 · data race | 전역은 VM에 하나, sema가 spawn 경로의 전역 접근을 보지 않음 | 닫힘 | 실행 확인(`n02_spawn_global_race.cy`, rs13 · dbg13: `f.await()`가 panic 'Spawned thread panicked: A spawned thread cannot use the global `names`: ...', 종료 1) |
| F-273 확장(O-1) | (2026-12-11 고침: 같음) 관리 전역에 쓴 spawn 스레드의 future를 버리면 전역이 dangling, 다음 `print(g)`가 segfault. 발견 당시(0.5.10): macOS는 segfault 뒤 abort(134), Linux는 segfault(139) | 건전성 구멍 · use-after-free | 스레드 힙 sweep | 닫힘 | 실행 확인(`f273_no_await.cy`, rs13 · dbg13: 두 `print(g)` 모두 `{}`, 종료 0. future를 버려 스레드의 panic은 보이지 않는다. `f273_spawn_global.cy`는 `await`에서 같은 'A spawned thread cannot use the global `g`' panic) |
| O-14 | deny 셋을 켠 호스트에서 `meta.load('/etc/hosts')`. 발견 당시(0.5.10): 두 플랫폼 모두 읽힘, `Success` | 보안(권한 우회) | deny가 구문 열거 | 닫힘 | 실행 확인(CLI 쪽만: `o14_meta_load.cy` · `o14b_meta_load_dotdot.cy`, rs13: 컴파일 오류 '`meta.load` reads files under the directory of the main source. `/etc/hosts` leaves it. ...'. deny 셋을 켠 호스트 프로그램은 이 행에서 다시 돌리지 않았다, 5절 O-14) · 회귀 시험 확인(`src/test/meta/load_outside_error.cy`) |
| N-3(2026-12-07, `binary` 리뷰) | (2026-12-08 고침: `[&const]T`, `project_const_span.md`) `s := 'hello'; w(s.span())`에서 `fn w(d [&]byte): d[0] = 'J'`이 리터럴을 바꾼다(다음 `print('hello')`가 `Jello`, Map 키도 깨짐) | 건전성 구멍 · 불변 위반 | `str.span()`이 쓰기 가능한 `[&]byte`를 준다 | 닫힘 | 실행 확인(`n03_str_span_write.cy`, rs13: 컴파일 오류 'Expected argument `[&]byte`, found `[&const]byte`, ...') · 회귀 시험 확인(`src/test/memory/str_span_write_error.cy`) |
| N-4(2026-12-07, `net` 대기 리뷰) | (2026-12-08 고침: `http_client.zig` `connectHost`) spawn 스레드 셋이 로컬 서버에 `http.get` 3000회씩 하면 가끔 'programmer bug caused syscall error: ISCONN'으로 abort. 발견 당시: macOS에서 3 ~ 4번 중 1번 abort(134) | 외부(Zig std) | `Io/Threaded.zig` `posixConnect`가 `EINTR` 뒤 `connect`를 다시 불러 `EISCONN`을 `errnoBug`로 본다. `EINTR`의 출처는 미확인(감시 태스크 cancel을 없앤 뒤에도 남) | 닫힘 | 코드 판독(`src/std/http_client.zig:1511` `connectHost`와 그 위 주석이 N-4를 적는다). 부하를 건 네트워크 재현은 돌리지 않았다 |
| N-5(2026-12-08, `#[runs_script]` 리뷰) | (2026-12-08 고침: `sema_call.instanceRunsScript`) 전역 `G []K`의 `G[0].sort()`에서 `K`의 `<`가 `G = {}`를 하면 segfault(Debug는 'Retaining untracked heap object'). `G[0].contains(...)`는 오답 | 건전성 구멍 · use-after-free | 템플릿 타입 인스턴스의 메서드(`List[T]` · `io.Scanner[T]`)를 스크립트를 돌리지 않는 호출로 본다(`sema_alias.callMayRunScript`). 타입 인자의 메서드를 부를 수 있다. 막으면 모든 `List[T]` 메서드에 기록이 붙는다 | 닫힘 | 실행 확인(`n05_sort_global.cy` · `n05b_sort_global_nested.cy`, rs13 · dbg13: panic 'Cannot change `G` while a call or a loop up the stack borrows ...', 종료 1) · 회귀 시험 확인(`src/test/memory/alias_template_method_global_panic.cy`) |
| N-6(2026-12-08, 같은 리뷰) | (2026-12-08 고침: `sema_alias.scopeReceiver`) `take(G.span())`에서 callee가 `G = {}`를 하면 use-after-free | 건전성 구멍 | `.span()` 결과의 빌림이 기록되지 않는다 | 닫힘 | 실행 확인(`n06_span_arg_global.cy`, rs13 · dbg13: panic 'Cannot change `G` while a call or a loop up the stack borrows `G.span()`, ...') · 회귀 시험 확인(`src/test/memory/alias_call_span_global_panic.cy`) |
| N-7(2026-12-08, `[&const]T` 리뷰) | (2026-12-08 고침: `_vec`을 먼저 선언하고 나중에 값을 넣음) span 리터럴을 지역에 담을 때 원소에 임시가 있으면(`y := [&]str{'a' + str(1)}`) 'Expected next IR local to be 1, got 2.' 컴파일 오류 | 컴파일러 결함(거절) | `semaInitLitTarget`이 `_vec`을 예약한 뒤 원소의 숨은 지역이 끼어듦 | 닫힘 | 실행 확인(`n07_span_lit_temp.cy`, rs13 · dbg13: `a1`, 누수 없음) · 회귀 시험 확인(`src/test/memory/span_lit_elem_temp.cy`) |
| N-8(같은 리뷰) | (2026-12-08 고침: 리터럴의 `_vec`을 임시 부모로 기록해 지역에 담으면 컴파일 오류) `H{c={11, 22, 33}}`(`c [&]int` 필드)의 리터럴 벡터가 문장 끝에 죽어 `h.c[0]`이 다른 값 | 건전성 구멍 · 댕글링 | 필드 초기화의 span 리터럴은 수명 연장이 없음 | 닫힘 | 실행 확인(`n08_span_field_lit.cy`, rs13: 컴파일 오류 'Cannot assign to local `h` with a value that has a shorter lifetime.') |
| N-9(2026-12-08, 매뉴얼 Spans 절 작성) | (2026-12-10 고침: `to_print_string`에 `Span` · `ConstSpan` 갈래, `str(s)`는 `str([]T)`처럼 오류로 둠) `print(nums.span())` · `print(s[1..])`가 원소(`{1, 2, 3}`)가 아니라 내부 필드 `[&]int{base=1, length=3}`를 찍는다. `base`는 첫 원소 값이라 주소처럼도 보이지 않는다. `[&const]T`도 같다(`print('ab'.span())`가 `[&const]byte{base=a, length=2}`). 보간 `'%{s}'`도 같고, `str(s)`는 'Can not convert `[&]int` to `str`.' 컴파일 오류 | 사용성 · 출력 불일치 | `Span` · `ConstSpan`에 `[]T` · `Array`처럼 원소를 찍는 `text`가 없어 기본 구조체 출력으로 떨어진다. 고칠 때 `str(s)`도 함께 본다 | 닫힘 | 실행 확인(`n09_print_span.cy`, rs13 · dbg13: `{1, 2, 3}` · `{2, 3}` · `{a, b}` · 보간 `{1, 2, 3}`. `n09b_str_span.cy`: `str(s)`는 안내가 붙은 컴파일 오류 'Can not convert `[&]int` to `str`. Interpolate it in a string ...') · 회귀 시험 확인(`src/test/core/print_span.cy`) |
| N-10(2026-12-09, N-1 리뷰) | (2026-12-09 고침: `sema_expr.derefToOneRef`, 멤버 접근이 참조가 한 겹 남을 때까지 푼다) `hr := &h`(`h ^H`) 뒤 `r := &hr.xs[0]`이 컴파일러 panic 'attempt to use null value'(`bc_gen.zig` `genAddressOfField`). 발견 당시: N-1 수정 전 CLI도 같은 panic | 컴파일러 결함 | 필드 찾기는 모든 참조를 벗기지만(`getBaseType`) IR의 rec는 `&^H` 그대로라 `bc_gen`이 한 겹만 벗긴다. 읽기 · 대입 · `fn f(hr &^H)`도 같고, 메서드는 컴파일 오류 | 닫힘 | 실행 확인(`n10_borrow_of_ref.cy`, rs13 · dbg13: `1` · `2`) · 회귀 시험 확인(`src/test/memory/borrow_of_ref_member.cy`) |
| N-11(2026-12-09, N-10 리뷰) | (2026-12-09 고침: `sema_alias.scopeReceiver`가 `^T` 인자를 `h.*`로) `fn (scope &H) first() -> scope &int` 뒤 `r := h.first()`(`h ^H`, 수신자를 스스로 빌림), `h2.xs = {9}`(같은 객체), `r.*`가 쓰레기 값을 읽고 종료 0. `hr.first()`(`hr &^H`)도 같다 | 건전성 구멍 · use-after-free | `scope` 메서드의 암묵 빌림 수신자가 N-1 실행 시간 표시를 받지 않는다. `h.*.first()`는 panic한다 | 닫힘 | 실행 확인(`n11_scope_recv_ref.cy` · `n11b_scope_recv_borrow_ref.cy`, rs13 · dbg13: panic 'Cannot change `h2.xs` while a local borrows `h`, ...'(둘째는 `hr`), 종료 1) · 회귀 시험 확인(`src/test/memory/alias_scope_ref_panic.cy`) |
| N-12(같은 리뷰) | (2026-12-09 고침: 호출자가 `&^T` 인자의 대상 `h.*`도 표시, `scope` 함수는 그보다 깊은 `^` 너머를 돌려주면 컴파일 오류 `sema_alias.checkReturnHops`) `fn pick2(scope hr &^H) -> scope &int: return &hr.xs[0]` 뒤 `q := pick2(&h); h2.xs = {3}; q.*`가 쓰레기 값 | 건전성 구멍 · use-after-free | 호출자 쪽 자리 `&h`가 포인터를 지나지 않아 anchor가 없다(포인터 뒤 자리는 callee 안에서만 보임) | 닫힘 | 실행 확인(`n12_pick2.cy`, rs13 · dbg13: panic 'Cannot change `h2.xs` while a local borrows `h`, ...'. 더 깊은 `^` 너머 반환은 `src/test/memory/scope_return_deep_if_error.cy` 등을 rs13으로 돌려 'Can not return a borrow of a place behind `hr.next.?`. ...' 확인) · 회귀 시험 확인(`src/test/memory/alias_scope_ref_target_panic.cy`) |
| N-13(같은 리뷰) | (2026-12-09 고침: `genAddressOf2`의 `unwrap_nz` 갈래, 옵션 자리 주소 뒤 none 검사. `anchorOf`도 `.?`를 지나 옵션 자리를 표시) `nx := &n.next.?`(`next ?^N`)가 'TODO: unwrap_nz' 컴파일 오류 | 컴파일러 결함(거절) | `bc_gen.genAddressOf2`에 `unwrap_nz` 갈래 없음 | 닫힘 | 실행 확인(`n13_unwrap_addr.cy`, rs13 · dbg13: `2`) · 회귀 시험 확인(`src/test/memory/borrow_unwrap_ref_addr.cy`). 수정 자리 `bc_gen.genAddressOf2`는 0.5.13에 없다(MIR 경로로 옮겨짐, 위치는 다시 찾지 않음) |
| N-14(같은 리뷰) | (2026-12-10 고침: `semaAccessFieldName`이 `cunion`을 가리키는 참조를 한 번 풀고, `semaAssignToAccessStmt`가 case 대입을 offset 0 `set_field`로) `ur := &u; ur.a`(`u` cunion)가 'Type `U` does not have a field named `a`.' | 컴파일러 결함(거절) | `semaAccessFieldName`의 `c_union` 갈래가 값 타입일 때만 탄다 | 닫힘 | 실행 확인(`ex/10n/n14_cunion_ref_field.cy`, `&u` · `&&u` 너머의 case 읽기 · 대입: rs13 · dbg13 모두 `5` · `8`) |
| N-15(같은 리뷰) | (2026-12-10 고침: 메서드 찾기는 `derefToOneRef`의 바탕 타입을 보고, 대입은 임베딩 멤버로 `semaField` 후 되풀이. 두 겹 임베딩은 남김) 임베딩 멤버가 `^H` · `&H` 너머에서 읽기만 된다. `h.ea()`는 'Can not find the symbol `ea` in `^H`.', `h.a = 8`은 'Field `a` does not exist in `^H`.' | 컴파일러 결함(거절) | 메서드 · 대입 경로의 `has_embeddings`가 참조 타입을 보지 않는다 | 닫힘 | 실행 확인(`ex/10n/n15_embedding_through_ref.cy`, `^H` 너머의 `h.ea()` · `h.a = 8`: rs13 · dbg13 모두 `2` · `8`). 두 겹 임베딩은 돌리지 않았다 |
| N-16(2026-12-09, N-11 · N-12 리뷰) | (2026-12-13 남은 꼴 고침: callee 지역 필드 · 옵션 · `for` 캡처(`deepRef` · `alias_deep_locals`), trait 객체 결과는 지역 · 인자 보관 시 컴파일 오류, `!else \|e\|:` 블록 결과 인자. 오탐 둘은 남음, `project_alias_exclusivity.md` 끝 절) `scope` 함수가 돌려준 빌림의 남은 꼴(재현 `/private/tmp/claude-501/s/789359087698/scratchpad/review2/`). callee 검사 우회: 지역 구조체 필드 `b := B{p=&hr.next.?.xs[0]}; return b.p`(i2 · i15), 옵션 지역 `o := hr.next.?.opt(); return o.?`(i11), `if o \|v\|` · `for ... \|&x\|` 바인딩(i12 · i17), `?else` · `if` 식 안의 `scope` 호출(i19 · a4). 호출자 표시 누락: `&^H` 값 인자 `p := &h; first_of(p)` · 매개변수 `hr`(b1 · c2), 중첩 `first_of(href(&w))`(c9), 원소 `first_of(&hs[0])` · `&m['a']`(c4 · c5, 조용히 target을 버림), trait 객체 `d.fst()`(g4), `if` 식 갈래(c12 · d3), `if (opt_of(&h)) \|r\|`(c14). 일부 고침(2026-12-09, 호출자 쪽): `&^H` 값 인자 · 원소 · `if` 식 · 캡처는 표시, 중첩 호출은 컴파일 오류, 곁에 callee i19 · a4 · i12. 남음: trait g4, callee i2 · i15 · i11 · i17, 상수 아닌 인덱스 `first_of(&hs[i+1])`는 오류(재현 `scratchpad/review3/`). 또 고침(2026-12-09): 같은 문장 뒤쪽 호출 `r, k := first_of(&h), grow(h2)`, 뒤쪽 인자 `take(first_of(&h), grow(h2))` · 갈래 값 · 구조체 인자, 바깥 `?&T` · 구조체 지역 `out = r` · 갈래 값 `out = if (c) r else r`, 곁에 갈래 사이 `later` 오탐. 남음: `!else \|e\|:` 블록 결과 인자, `ident(if (c) &h.xs[0] else first_of(&h))` 오탐(기존). 발견 당시: 해제된 `str` 읽기, Debug는 'integer does not fit' 134 | 건전성 구멍 · use-after-free | callee `deepRef`가 지역은 `AliasHold.deep`만 보고 필드 · unwrap · 바인딩을 따라가지 않는다. 호출자 `scopeReceiver`는 `&p`와 `^T` 값만 안다 | 닫힘 | 실행 확인(회귀 시험을 rs13으로 직접 실행: `src/test/memory/scope_return_ref.cy` · `alias_scope_ref_ok.cy` 통과, `scope_return_deep_option_error.cy` · `scope_return_deep_for_error.cy` · `scope_return_deep_branch_error.cy`는 'Can not return a borrow of a place behind …', `alias_trait_scope_error.cy` · `alias_scope_later_arg_error.cy`는 컴파일 오류, `alias_scope_ref_borrow_arg_panic.cy`는 'Cannot change `h2.xs` while a local borrows `hr` …' panic) · 회귀 시험 확인(같은 파일들). 원래 재현 디렉터리(`review2/` · `review3/`)는 남아 있지 않고, 안전 쪽 오탐 둘이 남았다는 서술은 다시 만들지 않았다(기록 인용) |
| N-17(2026-12-09, N-13 작업) | (2026-12-09 고침: `scopeReceiver` · `markCallArgs` · `collectPlaces`가 `bitcast` 안의 `^`를 본다) `^M` 값을 `&M` 매개변수에 넘기면(`usem(m)`, `r := first(m)`) 암묵 변환(`bitcast`) 때문에 호출 동안 · 지역이 담은 동안 표시가 없어, 다른 이름으로 바꾼 뒤 해제된 `str`을 읽었다. 명시 `usem(&m.*)`은 panic했다 | 건전성 구멍 · use-after-free | 표시 코드가 인자 타입이 포인터인지만 보고 변환 IR을 몰랐다 | 닫힘 | 실행 확인(`n17_ref_conv.cy`, rs13: panic 'Cannot change `G.xs` while a call or a loop up the stack borrows `m`, ...') · 회귀 시험 확인(`src/test/memory/alias_ref_conv_local_panic.cy`) |
| N-18(2026-12-09, N-13 리뷰) | (2026-12-10 고침: `sema_alias.wrappedPlaces`가 값 인자 안 `&p` · `^` 변환 · `scope` 호출을 호출 동안 표시, 앞선 호출 뒤 `^`를 읽어야 하면 · 갈래 식 값 인자는 컴파일 오류) 빌림을 감싼 값을 값 매개변수로 넘기면(`usew(W{p=&m.*})`, `n ?&M`에 `usem(&m.*)`) 호출 동안 표시가 없어, 호출 안에서 전역으로 바꾼 뒤 해제된 `str`을 읽는다(재현 `scratchpad/review13/f2.cy` · `f2b.cy` · `f3.cy`) | 건전성 구멍 · use-after-free | `sema_alias.markCallArgs`의 값 매개변수 갈래가 `scopeReceiver`만 보고 구조체 · 옵션 안 빌림(`collectPlaces`)을 보지 않는다 | 닫힘 | 실행 확인(`n18_wrapped_arg.cy` · `n18b_option_arg.cy`, rs13: panic 'Cannot change `G.xs` while a call or a loop up the stack borrows `m.*`, ...'. 옛 재현 `scratchpad/review13/`은 남아 있지 않아 행의 꼴로 다시 썼다) · 회귀 시험 확인(`src/test/memory/alias_wrapped_arg_panic.cy`) |
| N-19(2026-12-10, N-18 리뷰) | (2026-12-10 고침: `sema_alias.tempFieldSlot`이 리터럴 필드 값을 표시, `^`→`&` 변환이 호출 결과를 문장 동안 숨은 지역에 담음, `clearWrapped`. `seq3`은 N-16 규칙대로라 오탐 아님, 결정 문서 끝 절) N-18 뒤 남은 꼴. 임시 값의 필드를 빌림 인자로(`usem(W{p=&m.*}.p)`, `n &M`): 표시가 없어 해제된 `str`을 읽는다(재현 `scratchpad/n18/rev/fieldtemp.cy`). 호출이 돌려준 `^M`을 `&M`으로 변환(`rdm(getg())`, `var r &M = getg()`, `W{p=getg()}`)하면 'Reference cycle: 3 heap objects are still alive' 누수(`leak2` · `leak5` · `leak6`). 오탐: `r := pick(W{p=&m.*})`(`scope w W`)가 '... a later call or change of this statement ...'(`pickkeep`), `usex(X{p=&&m.*}, rd(W{p=&m.*}))`가 뒤 인자 오류(`seq3`), 최상위 꼴은 통과 | 건전성 구멍 · 누수 · 오탐 | 빌림 갈래는 `address_of` · 포인터 · `scope` 호출만 본다. 변환 `bitcast`가 호출 결과 `^`의 소유를 놓친다. `noteCallOfCreated`는 최상위 `address_of` · 호출 · 지역 인자만 `later`를 지운다 | 닫힘 | 실행 확인(`n19_field_temp.cy`, rs13: 같은 panic. `n19b_conv_call_leak.cy`(`rdm(getg())`), rs13 · dbg13: `1`, 누수 보고 없음. `n19c_conv_call_local.cy`(`var r &M = getg()`): 컴파일 오류 'Cannot assign to local `r` with a value that has a shorter lifetime.'). 오탐 꼴(`pickkeep` · `seq3`)은 다시 돌리지 않음 · 회귀 시험 확인(`src/test/memory/alias_wrapped_field_arg_panic.cy`, `alias_ref_conv_call_local_error.cy`) |
| N-20(2026-12-10, N-19 리뷰) | (2026-12-10 고침: `sema_alias.tempSlot` · `lentTempSlot`이 인덱스 · 옵션 풀기 · 수신자 · 빌림 필드 너머 자리를 따라 리터럴의 빌림을 표시, `scopeValueBase`, 갈래 값 필드는 `rootLocal` + `checkBranchArg` 오류, `scope` 매개변수 인자는 마지막 홉 참조도 표시(`markArg`, 결과를 담지 않아도 panic하는 보수적 규칙). 결정 문서 끝 절) 리터럴 너머 빌림의 남은 꼴, 표시 없음(해제된 `str` 읽기, 'integer does not fit' abort): `usem(O{o=&m.*}.o.?)`(옵션 필드 `.?`), `W{p=&m.*}.wfirst()`(리터럴이 `&W` 수신자), `uses(&W{p=&m.*}.p.xs)` · `&W{..}.p.xs[0]`(리터럴 빌림 필드를 지나는 `&p`), `usem([1]W{W{p=&m.*}}[0].p)`(벡터 리터럴 인덱스), `usem((if (c) W{..} else W{..}).p)`(갈래 값의 필드, `checkBranchArg`가 `.field` 안을 안 봄), `uss(VS{..}.sp[..])`. 또 `scope` 호출 중 참조를 바꾸면 돌려준 빌림이 댕글링(`r := idswap(&h.m.*)`에서 callee가 `GH.m = ...`, `r := pickswap(W{p=&h.m.*})`): 호출 동안 `_ref`가 옛 대상을 문장 끝까지만 잡고 `keptPlaces`가 새 대상을 표시. 발견 당시: 옛 재현은 `scratchpad/review/c5` · `c8` · `c13` ~ `c16` · `g11` · `f1` · `d11`(남아 있지 않음) | 건전성 구멍 | `tempFieldSlot`은 `.field` 인자만, `anchorOf`는 빌림 너머에서 멈춤 | 닫힘 | 실행 확인(`n20_lit_option_field.cy` · `n20b_lit_receiver.cy` · `n20c_lit_index.cy` · `n20e_idswap.cy`, rs13: 모두 'Cannot change ... while a call or a loop up the stack borrows ...' panic. `n20d_branch_field.cy`: 컴파일 오류 'An argument borrows `m.*` behind a reference through the value of an `if` or `switch` expression, ...'). `uses(&W{..}.p.xs)` · `uss(VS{..}.sp[..])` · `pickswap`은 다시 쓰지 않음 · 회귀 시험 확인(`src/test/memory/alias_lit_receiver_panic.cy`, `alias_scope_ref_swap_panic.cy`) |
| N-21(2026-12-11, O-17 리뷰) | (2026-12-11 고침: sema 중첩 256단 · 파서 1000단 컴파일 오류, 블록 깊이 u14, 실행 파일 메인 스택 64 MiB. `project_compiler_limits.md`) `x := 1 + 1 + ... + 3`(`+` 300개 이상, 한 줄)이 출력 없이 segfault(종료 139). 200 · 250개는 정상. 변경 전 빌드도 같음. 발견 당시: Debug에서 segfault(139) | 호스트 crash(컴파일러) | sema의 식 재귀가 네이티브 스택을 넘김(Debug 프레임이 큼). 체인 뒤 파스 오류는 정상 보고, 호출하지 않는 함수 안 체인도 139, `const` 초기값 경로는 통과. 괄호 400겹도 sema에서, 3000겹은 parser에서도 넘침 | 닫힘 | 실행 확인(`n21_chain300.cy`(`+` 399개): rs13 · dbg13 `400`. `n21_chain5000.cy` · `n21_paren3000.cy`: 'ParseError: The code nests too deeply. The parser can nest at most 1000 levels ...'. `n21_paren400.cy`: rs13 · dbg13 'CompileError: The code nests too deeply. Expressions and statements can nest at most 256 levels. ...'. 산술 체인이 256단에 걸리지 않는 것은 N-128의 반복 처리) · 회귀 시험 확인(`src/lib_test/compile.zig`의 N-21 시험, lib 시험 214개 통과) |
| N-22(2026-12-11, N-21 리뷰) | (2026-12-11 고침: cte의 `.ref`가 자식을 한 번 평가하고 그 값으로 `Ref`를 펼친다. Debug `^` 16개 17 s → 1.1 s(빈 스크립트와 같음), 200개 1.4 s(빈 스크립트보다 0.3 s). `[]`는 겹마다 약 35 ms로 선형이고 별칭으로 따로 만든 100개도 같아 중첩 병리가 아니라 `Slice` 인스턴스 비용) `fn f(a ^^^...int)`의 컴파일 시간이 `^` 개수에 지수(Debug 14개 5 s · 16개 17 s · 18개 63 s, ReleaseSafe 24개 3.7 s, 30개 60 s 넘음). `[]` 990겹 타입도 Debug 40 s 넘음. `cyber fmt`는 즉시 끝나 sema 쪽 | 성능 병리(컴파일 시간) | `cte.evalExprNoCheck`의 `.ref` 갈래가 `^` 뒤를 `eval`로 검사한 뒤 `expand_template_ast`에 AST를 넘겨 다시 평가해 겹마다 두 배(투기적 재분석 계통 O) | 닫힘 | 실행 확인(`n22_ref18.cy` · `n22_ref200.cy`: rs13 0.01 ~ 0.02 s, dbg13 3.5 s · 5.3 s(같은 시각 dbg13의 한 줄 스크립트가 2 ~ 4 s). `n22_slice990.cy`: rs13 0.9 s) · 회귀 시험 확인(`src/lib_test/compile.zig`의 N-22 시험) |
| N-23(2026-12-11, N-22 리뷰) | (2026-12-11 고침: `cte.evalTypeOperand`가 `^T` · `!T` · `E!T`의 피연산자에도 `builtinTypeOverFunc`를 적용. `!float` · `error!float`도 같은 결함이었다) `fn float()`가 있는 모듈에서 `?float` · `[]float` · `&float`는 내장 타입으로 풀리지만 `^float`만 'Expected child type. Cannot lift values during const evaluation.' | 컴파일러 결함(거절) | cte `.ref`가 자식을 `eval`(initInfer)로 평가해 `builtinTypeOverFunc` 보정을 받지 못한다(다른 접두는 `resolveTemplateArgs` 경로) | 닫힘 | 실행 확인(`n23_float_fn.cy`, rs13 · dbg13: `^float` · `!float` · `?float` · `[]float` · `&float` 매개변수가 모두 컴파일되고 `1`) · 회귀 시험 확인(`src/test/functions/func_named_like_type.cy`) |
| N-24(2026-12-11, N-22 리뷰) | (2026-12-11 고침: 값 타입 65535바이트 `sema_type.checkValueSize`, 함수 프레임 65535슬롯 `bc_emit.reserve_reg_at` 컴파일 오류. 같은 계통으로 `[9000]int`의 `^` 승격 `gen_lift`, `[70000]int` 지역, 큰 지역 여럿의 'integer overflow'도 panic이었다. 리뷰가 찾은 조용한 오답: 32768바이트 이상 오프셋 필드의 주소가 `add_i16` 부호 확장으로 레코드 앞을 가리켰다(`const_64` + `add`로 고침). bc_gen 오류의 파일 첫 줄 trace 제거, 임시 값은 현재 식 위치. `project_compiler_limits.md`) `fn f(a [2][2]...int)` 16겹(값 512 KiB)이 `bc_emit.reserve_reg`(`bc_gen.zig:2954`)의 'integer does not fit in destination type'로 호스트 panic. 12겹은 정상. 발견 당시: Debug에서 호스트 panic | 호스트 crash(컴파일러) | 값 하나의 레지스터 슬롯 수에 한계 검사가 없다(`project_compiler_limits.md` 표에 없음) | 닫힘 | 실행 확인(`n24_arr16.cy`, rs13 · dbg13: 컴파일 오류 'The type `[2]...int` is too large: 65536 bytes. A value can be at most 65535 bytes. ...'. `n24_arr12.cy`는 정상. `n24b_big_local.cy`(`[70000]int`) · `n24c_lift.cy`(`[9000]int` 필드)도 같은 오류. `n24d_far_field.cy`(오프셋 40000의 필드 주소): `42` · `42`) · 회귀 시험 확인(`src/test/types/vector_too_large_error.cy`, `struct_too_large_error.cy`). 함수 프레임 65535슬롯 한도는 다시 돌리지 않음 |
| N-25(2026-12-11, N-23 리뷰) | (2026-12-11 고침: `deriveCtExprType2`가 해석된 함수 심볼을 `funcsym` 타입으로 바꾸던 갈래를 지워 언제나 'Can not derive type from `foo`. Found `func`.', `builtinTypeOverFunc`가 괄호를 지난다. panic은 괄호와 무관하게 `fn g(x foo)`로도 났다) `fn float()`가 있는 모듈에서 `fn g(x (float))`(괄호로 감싼 매개변수 타입)가 컴파일러 panic 'TODO: .func_sym size'(`genChunkInner`). `^(float)` · `?(float)` · `[](float)` · `!(float)`는 함수로 풀려 컴파일 오류 | 호스트 crash(컴파일러) · 거절 | `builtinTypeOverFunc`가 `.ident`만 보고 괄호 식을 지나지 않으며, 맨 괄호 타입은 함수 심볼을 타입으로 받아 bc_gen까지 간다 | 닫힘 | 실행 확인(`n25_paren_float.cy`, rs13 · dbg13: `fn g(x (float))`가 내장 타입으로 풀려 `2`. `n25b_func_as_type.cy`: 컴파일 오류 'Can not derive type from `foo`. Found `func`.') · 회귀 시험 확인(`src/test/functions/func_as_param_type_error.cy`) |
| N-26(같은 리뷰) | (2026-12-11 고침: 원인은 `sema_expr.symbol2`가 문구 자리에 'AmbiguousSymbol'을 넣은 것. 오버로드된 이름 값은 대상 함수 타입에 맞는 오버로드 하나를 고르고(`overloadForTarget`), 아니면 이름 · 개수 · 대안을 적은 오류) `fn float()`를 오버로드한 모듈의 값 자리 `w := !float`이 문구 없이 'CompileError: AmbiguousSymbol' | 진단(문구 없음) | sema 경로가 `AmbiguousSymbol`을 보고하지 않고 그대로 올림 | 닫힘 | 실행 확인(`n26_ambig.cy`, rs13: 컴파일 오류 '`float` names 2 overloaded functions and can not be used as a value without a function type. Write the type to pick one: ...') · 회귀 시험 확인(`src/test/functions/overload_func_value.cy`) |
| N-27(2026-12-11, N-25 리뷰) | (2026-12-11 고침: `fnsym`은 타입 자리 · 식 어디서나 `parseFuncSymType`. 곁에 함수 매개변수 · 반환 타입의 `fnsym`(별칭 포함)이 'TODO: .func_sym size' panic이던 것을 `sema_type.evalTypeInferMode`의 오류로, 문서 예제의 빠진 `struct:` · 널 포인터도 고침. Fable 리뷰 반영: 람다 매개변수 · 반환, 벡터 원소 · 결과 · case payload의 크기 없는 타입 `sema_type.requireSize`. 남김: 함수 타입 안 `fn(Fn1) -> int`은 통과, `!Fn1` 오류 위치가 core 안, 함수 템플릿 `fn k[T Any, const F fnsym(T) -> T]`의 앞선 매개변수를 못 찾음) `docs/docs.md`의 예 `type IntMap[K Any, const HASH fnsym(K)->int]`가 'ParseError: Expected type specifier.'(0.5.10도 같음). 별칭 `type Fn1 = fnsym(int) -> int`를 거치면 동작. 발견 당시: 0.5.10도 같은 ParseError | 파서 결함 · 문서 불일치 | const 템플릿 매개변수 타입 자리에서 인라인 `fnsym(...)`을 파싱하지 않음 | 닫힘 | 실행 확인(`n27_fnsym.cy`, rs13 · dbg13: `type IntMap[K Any, const HASH fnsym(K) -> int] struct:`가 컴파일되고 `62`. 남김 가운데 함수 템플릿 `fn k[T Any, const F fnsym(T) -> T]`는 0.5.13에도 'Could not find the symbol `T`.'(`n27b_fnsym_fn_tmpl.cy`). 나머지 남김 둘은 다시 돌리지 않음) · 회귀 시험 확인(`src/test/functions/funcsym_type.cy`) |
| N-28(2026-12-11, N-26 리뷰) | (2026-12-13 고침: `cte.evalExpr2`가 함수 타입 대상(`fnsym` 포함)이면 `sema_expr.overloadForTarget`으로 고름) `const FN fnsym(int) -> int` 템플릿 매개변수에 오버로드된 이름을 주면(`Foo[twice]`) 'Unsupported conversion to compile-time value: func'. 단일 함수 `Foo[one]`은 동작 | 진단 · 기능 결손 | 템플릿 인자는 `prefer_ct_sym` 경로라 오버로드 묶음을 그대로 cte에 넘긴다. 매개변수 서명으로 고르는 `overloadForTarget` 규칙이 없다 | 닫힘 | 실행 확인(`n28_overload_targ.cy`, rs13 · dbg13: `Foo[twice]` `8`, `Foo[one]` `4`) · 회귀 시험 확인(`src/test/functions/overload_template_arg.cy`) |
| N-29(같은 리뷰) | (2026-12-13 고침: 함수 이름의 `&` · `&&`는 모두 'Cannot borrow the function `one`. A function is already a value: `f := one`.'. 인자로 넘긴 `&one`의 `sema_alias.tempSlot` panic도 없어짐) 함수 이름을 빌리면 오버로드 여부에 따라 문구가 다르고 안내가 없다: `&twice`(오버로드)는 'Expected value expression. Found a compile-time symbol.', `&one`은 'Cannot borrow a temporary value.'. `f := one`으로 쓰라는 안내가 기대 | 진단 | `&`의 피연산자 경로가 함수 심볼을 따로 다루지 않는다 | 닫힘 | 실행 확인(`n29_borrow_fn.cy`: 'Cannot borrow the function `one`. A function is already a value: `f := one`.', `n29b_borrow_fn_overload.cy`: 'Cannot exclusively borrow the function `twice`. ...') · 회귀 시험 확인(`src/test/functions/borrow_func_error.cy`, `borrow_overload_func_error.cy`) |
| N-30(2026-12-11, O-20 리뷰) | (2026-12-11 고침: 컴파일러 힙의 allocator를 `Compiler.eval_account`로 감싸 `Heap.reserve`가 컴파일 하나에 늘어난 살아 있는 바이트 256 MiB · 할당 누계 4 GiB에서 끊고, 가장 안쪽 cte 식이 'Compile-time evaluation uses too much memory. ...' · 'Compile-time evaluation allocates too much memory. ...' 컴파일 오류로 바꾼다(`cte.reportEvalMemory`). 결정 `project_compiler_limits.md`. behavior `meta/ct_eval_memory_error` · `meta/ct_eval_alloc_error`) 컴파일 타임 평가의 메모리에 상한이 없다: `s = s + s`를 31번 되풀이하는 `const S = dbl(31)`이 RSS 7.4 GB를 쓰고 `heap.zig:916`의 `@intCast` panic 'integer does not fit in destination type'로 호스트 abort(`cte.zig` `init_astr` 경유). `dbl(34)`는 36초. 발견 당시: Debug에서 RSS 7.4 GB 뒤 호스트 abort | 자원 제한 부재 · 호스트 crash(컴파일러) | O-20의 단계 한도는 반복 · 호출 수만 세고 값의 크기는 보지 않는다. VM은 메모리 한도가 있지만 cte 값은 그 밖이다 | 닫힘 | 실행 확인(`n30_ct_mem.cy`(`dbl(31)`), rs13: 0.1 s 안에 컴파일 오류 'Compile-time evaluation uses too much memory. A compile can hold at most 256 MiB of compile-time values at once. ...') · 회귀 시험 확인(`src/test/meta/ct_eval_memory_error.cy`, `ct_eval_alloc_error.cy`) |
| N-31(2026-12-11, O-20 보안 리뷰 · Fable 리뷰) | (2026-12-12 남은 두 꼴 고침: 템플릿 후보가 섞인 집합도 기억, lambda는 노드 · 서명 사슬로 식별(`bodyId`), 맞은 단계도 기억. 템플릿 꼴 30겹 1.4초, lambda 꼴 12겹 1.9초. 남김: 후보마다 다른 매개변수 타입을 받는 추론 lambda의 겹침, 7겹 8.6초) (2026-12-11 고침: 안쪽 호출이 고른 오버로드를 가장 바깥 매칭 동안 `Chunk.overload_picked`에 기억하고 그 하나만 다시 맞춘다. 14겹 12초 → 0.6초. 결정 `project_overload_exact_match.md`. 남김: 템플릿 후보가 섞인 집합(14겹 8초), 오버로드 호출의 lambda 인자 안 중첩(6겹 15.7초)) 겹친 오버로드 호출의 분석이 깊이에 지수다: 후보 셋인 `foo`의 `print(foo(foo(...foo(1)...)))`가 Debug에서 10겹 1.6초, 13겹 5초, 14겹 12초(겹마다 약 2.4배). ct 평가가 없어도 그렇다. 발견 당시: Debug 14겹 12초 | 자원 제한 부재 · 컴파일러 정지(DoS) | 모호성 프로브(`checkAmbiguousCallArgs`)가 인자를 미리 분석하고, 본 매칭(`tryRtOverload`)이 후보마다 인자를 다시 분석한다. 안쪽 호출도 같은 일을 하므로 겹마다 곱해진다. ct 단계는 `ct_eval_work`(4000000)가 묶지만 분석 횟수는 묶이지 않는다 | 닫힘 | 실행 확인(`n31_overload14.cy` · `n31_overload30.cy`(후보 셋, 14겹 · 30겹): rs13 0.01 s, dbg13 30겹 3.5 s(기본 시작 시간과 같음). 추론 lambda 겹침은 `n31_lambda9.cy`(후보 둘 `fn(int) -> int` · `fn(str) -> int`, 9겹)가 rs13 0.01 s, dbg13 4.7 s라 이 꼴로는 남김(7겹 8.6초)을 재현하지 못했다. 원래 재현 꼴은 미확인) · 회귀 시험 확인(`src/test/functions/call_overload_nested_deep.cy`) |
| N-32(2026-12-11, N-31 작업) | (2026-12-11 고침: 정확 단계에서 문자열 리터럴은 정수 · raw 매개변수에 정확 일치가 아니고(`literal_fits_exact`, 정수 리터럴의 거울), 변환 단계 · 모호성 프로브에서 리터럴을 rune으로 받을 후보(`?T` · `!T` 안 포함, `literalRound`)를 뒤로 미룬다. `interchangeableSigs`가 `int` 대 `?str`도 면제. 곁에 `regex.Captures['y']` panic 고침. 남김: 괄호 리터럴, 컴파일 타임 호출, 템플릿 후보가 섞인 집합) 한 글자 문자열 리터럴 인자에서 `int` · `str` 오버로드가 선언 순서로 갈린다: `fn foo(a int)`를 먼저 선언하면 `foo('a')`가 `int` 판(rune 97), `str`을 먼저 선언하면 `str` 판. 매뉴얼("Function overloading")은 '한 글자 리터럴은 먼저 문자열'이라 `v['n']`이 `str` 키를 고른다고 적었다 | 매뉴얼 불일치 · 선언 순서 의존 | 정확 단계가 리터럴을 rune으로도 정확히 맞는다고 보는 듯하다. 모호성 검사는 이 쌍을 `interchangeableSigs`로 면제하므로 오류도 없다 | 닫힘 | 실행 확인(`n32_rune_overload_a.cy` · `_b.cy`: 선언 순서와 무관하게 `str`. 남김인 괄호 리터럴 `foo(('a'))`는 0.5.13에도 `int` 먼저 선언이면 `int`(`n32c_paren_lit.cy`)) · 회귀 시험 확인(`src/test/functions/call_overload_literal.cy`) |
| N-33(2026-12-12, N-30 작업) | (2026-12-12 고침: `cte.evalCallExpr`의 메서드 호출이 `.ct_var` 수신자를 빌려 넘긴다(인자는 callee로 복사되고 `&self`는 지역을 바꾼다). 매개변수는 대입될 때 변수로 올리고(`funcParamSlot`) 메서드 수신자일 때 슬롯을 빌린다. `str` · `&str` 수신자는 `EvalStr`에 있는 메서드(`len` · `@index`)를 그쪽으로 부르고(`strRecvForCt`, `s[1]`도), 컴파일 타임 본문이 없는 함수는 'Inline eval: `str.upper` can not run at compile time.'. Fable 리뷰 반영: 대입 우변이 캡처를 선언해 `ct_params`가 재해시되면 슬롯 포인터가 해제된 메모리를 가리키던 것(지역에도 있던 결함)도 고침. 남김: 대입 타입 오류의 우변 누수(N-35와 같은 경로), `str` 매개변수의 `==`는 'Unsupported str.', 필드 대입 'Unsupported accessExpr.', `str`의 다른 메서드(`upper` 등)는 컴파일 타임에 못 부른다, `s.len(1)` 오류 문구에 `EvalStr`가 보인다, `type` · `fnsym` 매개변수는 `ct_var` 경로 여럿이 'TODO ct_var'라 변수로 올리지 않는다) 컴파일 타임 함수의 지역 `str`에 메서드를 부르면 'Unsupported ct_var': `t := ''`, `t = s + s` 뒤 `return t.len()`이 `const N = churn(3)`에서 컴파일 오류. 변경 전 바이너리도 같다 | 기능 결손(거절) | cte의 메서드 호출 경로가 지역 변수(`ct_var`) 수신자를 다루지 않는 듯하다. 미분석 | 닫힘 | 실행 확인(`n33_ct_var_method.cy`, rs13 · dbg13: `4`. 남김 가운데 `str` 매개변수의 `==`는 0.5.13에도 'Unsupported str.'(`n33b_ct_str_eq.cy`), `upper`는 'Inline eval: `str.upper` can not run at compile time.'(`n33c_ct_str_upper.cy`). 나머지 남김은 다시 돌리지 않음) · 회귀 시험 확인(`src/test/meta/ct_local_method.cy`) |
| N-34(2026-12-12, O-21 리뷰) | (2026-12-12 고침: cte가 choice case 호출을 직접 만들고(`cte.callSymCt`, `heap.newChoice`), `copyValueTo` · `ct_inline.value`에 choice 갈래, `isConstExpandable` · `isConstEligible`이 choice · option을 받는다. `cunion` 상수와 변수 너머 호출은 컴파일 오류. 남김: ct 비교 `A == Shape.mid(7)`은 'Unsupported Shape.', `.mid(8)` 점 추론 미지원, 타입보다 앞선 상수의 선언 순서) choice 값의 `const`가 컴파일러 panic: `const CM = Shape.mid(7)`은 'access of union field 'ct_value' while field 'value' is active'(`src/cte.zig:802`), choice 필드를 가진 struct `const CO = Outer{tag=1, s=Shape.none}`은 'Unsupported: Shape .choice'. 변경 전 바이너리도 같다 | 컴파일러 결함(panic · 거절) | cte의 choice 값 표현이 struct · option 경로를 따르지 않는 듯하다. 미분석 | 닫힘 | 실행 확인(`n34_choice_const.cy`, rs13 · dbg13: `7` · `1`. 남김인 ct 비교 `A == Shape.mid(7)`은 0.5.13에도 'Unsupported Shape.'(`n34b_ct_choice_cmp.cy`)) · 회귀 시험 확인(`src/test/types/choice_const.cy`) |
| N-35(2026-12-12, N-34 작업) | (2026-12-12 고침: `cte.evalFitTarget`의 옵션 갈래가 자식 타입으로 재귀 fit한 값을 `newSome`으로 감싼다. `evalExpr2`의 타입 오류 경로 · trait 오류 경로가 `res_val`을 해제하고, `.ct_var` 결과의 복사본도 해제한다. Fable 리뷰가 찾은 오버로드 회귀(`?str` 판이 `str` 판을 가로챔)는 컴파일 타임 호출의 정확 단계(`ct_exact_arg`: 인자를 옵션으로 감싸지 않음, 문자열 리터럴은 rune 아님)와 런타임 정확 단계의 '옵션 아닌 const를 `?T`에' 거절로 막았다. 재리뷰 반영: 정확 단계 표시가 고른 후보의 본문 평가로 새던 것, 컴파일 타임 일반 단계의 rune 라운드, 후보를 순서대로 resolve(뒤 후보 서명이 그 상수를 쓸 때의 순환), 맞지 않은 후보의 step 되돌림. 남김: `??str` · `?str` 둘 다 감쌀 때는 선언 순서, `const A ?float = 3`은 여전히 'Expected type `?float`. Found `int`.') 컴파일 타임 값에서 문자열 리터럴이 `?str` 자리에 맞지 않는다: `type P: s ?str` 뒤 `const X = P{s='o'}`(choice payload `Shape.opt('o')`도)가 'Expected type `?str`. Found `EvalStr`.' 컴파일 오류이고, 그 오류 경로에서 리터럴 1바이트가 샌다(`leaked`). 변경 전 바이너리도 같다 | 기능 결손(거절) · 누수 | `cte.evalCheck`가 `EvalStr`을 옵션으로 감싸는 변환(`evalFitTarget`)을 거치지 않는 듯하다. 미분석 | 닫힘 | 실행 확인(`n35_ct_optstr.cy`, rs13 · dbg13: `o`, 누수 보고 없음. 남김 `const A ?float = 3`은 0.5.13에도 'Expected type `?float`. Found `int`.'(`n35b_optfloat.cy`)) · 회귀 시험 확인(`src/test/meta/ct_overload_option.cy`) |
| N-36(2026-12-12, N-33 리뷰) | (2026-12-12 고침: `scope` 수신자 메서드(오버로드 중 하나라도)를 부른 임시 수신자는 호출 뒤 바로 해제하지 않고 `Compiler.ct_temps`에 두었다가 그 문장이 끝날 때(`cte.evalStmts`), 문장 밖이면 컴파일이 끝날 때 해제한다. 필드 · 메서드 · 인자 · `.*` · 반복문 안에서 런타임과 같다. Fable 리뷰 반영: `scope` 연산자 메서드의 왼쪽(`(mk(5) + 1).x`)과 `scope` `@index`의 수신자(`W{p=mk(5)}[0].x`)도 같은 결함이었다. behavior `meta/ct_scope_temp_recv`) 컴파일 타임에 임시 수신자의 메서드가 돌려준 빌림이 해제된 값을 가리킨다: `fn (scope &P) me() -> scope &P` 뒤 `P{x=5, s='abc'}.me().x`가 컴파일 타임에 0, 런타임에 5다. 변경 전 바이너리도 같다 | 컴파일 타임 · 런타임 결과 불일치(해제 후 사용) | `cte.evalCallExpr`의 `.value` 수신자는 호출 뒤 `defer deinitExpr`로 해제되는데, 결과 빌림이 그 임시를 가리킨다. 미분석 | 닫힘 | 실행 확인(`n36_ct_scope_temp.cy`, rs13 · dbg13: 컴파일 타임 · 런타임 모두 `5`) · 회귀 시험 확인(`src/test/meta/ct_scope_temp_recv.cy`) |
| N-37(2026-12-12, N-33 리뷰) | (2026-12-12 고침: `sema_func.matchPreArgCt`의 수신자 갈래가 맞지 않으면 `out_match = false` 뒤 함수 끝으로 흘러 `true`와 정의되지 않은 값을 돌려줬다. 이제 바로 돌아가고, `&&T` 매개변수는 `&T`처럼 box 포인터를 받는다. `heap_value`의 복사 · 해제와 cte 필드 접근이 `.ex_borrow`를 `.borrow`처럼 다룬다. Fable 리뷰 반영: 필드 · 원소 수신자는 그 자리를 빌린다(`evalRecvPlace`, 복사본을 바꿔 ct 1 · 런타임 9이던 것), `const` 초기식의 상수 수신자에 `&&` 메서드는 런타임 문구로 오류(`checkExBorrowConstRecv`), `&&T → &T` · `&T → T` 수신자 강등. 재리뷰 반영: place 여부를 인덱스 평가 없이 먼저 판정(`placeType`, `a[c.inc()].x.fmt()`가 `inc`를 두 번 부르던 것), 모듈 한정 상수(`m.K.bump()`)와 괄호 수신자 문구, `copyValueTo`의 borrow 필드 panic. 남김: 필드 대입 `self.x = n`('Unsupported accessExpr.'), 박스가 아닌 값(enum)의 `&` 수신자, 최상위 `const`의 ct 오버로드는 모호성 검사가 없다(`fn (P) dup()` · `fn (&&P) dup()`에서 먼저 선언된 쪽)) `&&self` 메서드를 컴파일 타임에 부르면 컴파일러 panic: `fn (&&P) reset()`의 `P{...}.reset()`(지역 수신자도)이 `heap_value.zig:220`에서 'Unsupported: ExBorrow .ex_borrow'. managed 필드가 있는 타입은 `&P`로 `self.* =`를 못 쓰므로 그런 지역을 메서드로 바꾸는 길이 모두 막힌다. 변경 전 바이너리도 같다 | 컴파일러 결함(panic) | 컴파일 타임 값 복사가 `ExBorrow` 타입을 다루지 않는다. 미분석 | 닫힘 | 실행 확인(`n37_ct_exborrow.cy`(지역 수신자의 `&&P` `reset()`을 `const`로), rs13 · dbg13: `0`) · 회귀 시험 확인(`src/test/meta/ct_ex_borrow_method.cy`). 남김 셋은 다시 돌리지 않음 |
| N-38(2026-12-12, N-37 리뷰) | (2026-12-12 고침: 왼쪽 피연산자 · 리터럴 원소 · 범위 시작의 자리 읽기를 뒤 피연산자에 그 자리를 바꿀 수 있는 호출이 있을 때 숨은 지역 `_seq`로 먼저 읽는다(`sema_move.seqSettle` · `seqMayChange`). 지역 `n + inc(&n)`, 다른 지역이 쥔 빌림, 빌림 뒤 `p.*` · `self.x`, `[]int{n, inc(&n)}`, `for` 범위 시작, `with Ops` newtype도 같은 결함이었다. 남김: 복합 대입 좌변의 지역 키 `xs[i] += inc(&i)`. `project_eval_order.md`) 런타임의 이항 식이 왼쪽 필드 읽기를 오른쪽 `&&self` 호출 뒤에 한다: `k.x + k.bump()`(`bump`가 `x`를 1 올림)가 런타임 8, 컴파일 타임 7이다. `a := k.x` 뒤 `a + k.bump()`는 런타임도 7 | 평가 순서 불일치 | 왼쪽 필드 접근이 값으로 읽히지 않고 자리(place)로 남아 오른쪽 호출 뒤에 읽히는 듯하다. 미분석 | 닫힘 | 실행 확인(`n38_eval_order.cy`, rs13 · dbg13: `k.x + k.bump()` `7`, `n + inc(&&n)` `7`, `[]int{n, inc(&&n)}` `{8, 0}`. 남김이던 `xs[i] += inc(&&i)`는 0.5.13에서 키를 먼저 읽어 `{11, 2, 3}`(`n38b_compound_key.cy`, N-57 · N-79의 대입 순서 변경)) · 회귀 시험 확인(`src/test/functions/eval_order_place.cy`) |
| N-39(2026-12-12, N-38 작업) | (2026-12-12 고침, 사용자 결정 "배타성 오류": 바깥 호출의 수신자 · 앞 인자가 빌린 자리를 뒤 인자 안에서 `&&`로 빌리면 컴파일 오류(`sema_borrow.checkOuterHeld`, `self`를 거친 빌림 포함). 읽기만 하는 안쪽 호출, 다른 필드, `&&self` 수신자, 인덱스 대입 · 원소 수신자는 허용. Fable 리뷰 반영. `project_eval_order.md`) 메서드 수신자는 인자가 빌림으로 바꾼 값을 본다: `v.add(mutv(&v))`(`&self` 수신자)가 8, `st + put(&&st)`(`str`의 `` `+` ``는 `&self` 연산자 메서드)가 `'zzb'`다. 수신자의 공유 빌림이 대기하는 동안 같은 지역의 `&&` 빌림을 인자로 넘기는 것도 오류가 아니다 | 별칭 배타성 · 평가 순서 | 수신자는 `address_of`로 넘어가 호출 시점에 읽힌다. 값 피연산자처럼 미리 읽을지(연산자 메서드만이라도), 배타성 오류로 막을지 정할 것 | 닫힘 | 실행 확인(`n39_outer_held.cy` · `n39b_str_plus.cy`, rs13: 컴파일 오류 'Cannot borrow `v` exclusively while the receiver `v` is still borrowed in this expression: it would see the change. Assign the inner call to a local first.') · 회귀 시험 확인(`src/test/memory/nested_ex_borrow_receiver_error.cy`) |
| N-40(2026-12-12, N-36 작업) | (2026-12-12 고침: cte의 `&` · `&&`가 대상이 빌림 타입이거나 피연산자가 지역 · 매개변수 · 리터럴 · 자리면 빌림 값(`evalBorrowValue`), 임시 값은 `Compiler.ct_temps`의 따로 할당한 칸에 문장 끝까지. span 리터럴은 임시 벡터를 빌리고(`initSpanLit`), span 인덱싱은 cte가 직접(`ctSpanElemPtr`). 상수의 `&&K`는 런타임 문구로 오류) 컴파일 타임 함수 본문에서 `&` 붙인 임시 구조체를 인자로 주면 'Expected type `Any`. Found `P`.'다: `fn id(scope p &P) -> scope &P` 뒤 `const B = g1()`의 `return id(&P{x=3, s='abc'}).x`. 런타임은 3. 임시 리스트 리터럴 인자(`first({4, 5})`)는 'Unsupported compile-time expression: `init_lit`'. 발견 당시: 변경 전 바이너리도 같음 | 진단 · 기능 결손 | cte의 `&` 피연산자가 임시 값을 빌리지 못한다. 미분석 | 닫힘 | 실행 확인(`n40_ct_borrow_temp.cy`, rs13 · dbg13: `id(&P{...}).x`가 `3`, span 매개변수의 `first({4, 5})`가 `4`. 매개변수가 `[]int`면 'Expected eval eligible type, found `[]int`.') · 회귀 시험 확인(`src/test/meta/ct_borrow_arg.cy`) |
| N-41(2026-12-12, N-40 보안 리뷰) | (2026-12-13 고침: cte의 `.deref` 읽기 · 대입, `@index_addr` 결과, `Ptr[RawBuffer]` 인덱싱이 `ctRefBytes`를 거친다. `Ptr`은 컴파일 타임 host 함수(`EvalBuffer.@index_addr`)가 만든 것만 읽고 나머지는 'Cannot dereference `Ptr[int]` at compile time.', null도 오류. `&T` · `&&T` 메서드의 `Ptr` 수신자(`sema_func.matchPreArgCt`)도 같은 오류. 컴파일 타임 본문이 `deny_raw_ptrs` 검사를 건너뛰던 것도 `cte.evalExpr2`가 검사. 곁에 `Ptr + 음수`의 `@intCast` panic) 컴파일 타임 평가가 정수로 만든 `Ptr[T]`를 역참조하면 컴파일러가 segfault한다: `p := as[Ptr[int]] 4096` 뒤 `return p.*`를 `const A = peek()`로 부르면 'Segmentation fault at address 0x1000'. 런타임은 그 프로그램의 메모리지만 컴파일 타임은 컴파일러(임베딩 호스트) 메모리다. 발견 당시: 컴파일러 segfault(N-40 전 바이너리도 같음) | 메모리 안전 · 컴파일러 정지 | cte의 `.deref`가 포인터 값을 그대로 읽는다. 컴파일러가 만든 할당인지 확인하지 않는다 | 닫힘 | 실행 확인(`n41_ct_ptr.cy`, rs13: 컴파일 오류 'Cannot dereference `Ptr[int]` at compile time.') · 회귀 시험 확인(`src/test/meta/ct_ptr_deref_error.cy`, `src/lib_test/compile.zig`의 N-41 시험). `deny_raw_ptrs` 쪽은 lib 시험으로만 확인 |
| N-42(2026-12-13, N-16 리뷰) | (2026-12-13 고침: 빌림 검사기 전파에 깊은 비트 `Local.borrow_deep` · `BorrowOwner.deep`, `sema_alias.valueDeep`. 재현 18개 모두 컴파일 오류, 재대입 오탐도 닫힘. `alias_deep_locals` · `AliasHold.deep` 걷어냄. `project_alias_exclusivity.md` 끝 절) `scope` 함수가 다른 `^` 너머 빌림을 지역 흐름을 거쳐 돌려준다(재현 `/private/tmp/claude-501/s/537490130627/scratchpad/review/`). 갈래 값(`return if (c) x else &hr.xs[0]`, `switch` 식 캡처), `o ?else &hr.xs[0]` · `o !else ...` 기본값, 빌림의 빌림(`pp := &r; return pp.*`, `bb := &b; return bb.p`), 변환 옵션(`o := ?&str(x); return o.?`), 다중 대입 복사(`y, k := r, 1`), 벡터 리터럴 원소(`[2]&str{&hr.next.?.xs[0], ...}[0]`). 오탐(안전 쪽): 재대입한 지역(`y = &hr.xs[0]`)도 깊은 표시가 남는다. 발견 당시: 'Retaining untracked heap object', 134(두 플랫폼) | 건전성 구멍 · use-after-free | `deepRef`가 꼴별 대조라 지역 흐름을 다 따라가지 못한다. 후보: 빌림 검사기의 loan · owner 전파에 "다른 `^`를 지남" 비트를 얹는다 | 닫힘 | 실행 확인(회귀 시험 일곱(`src/test/memory/scope_return_deep_if_error.cy` · `_borrow_of_borrow_error` · `_vector_error` · `_option_conv_error` · `_result_else_error` · `_switch_capture_error` · `_loop_error`)을 rs13으로 직접 돌려 모두 'Can not return a borrow of a place behind ...' 꼴 컴파일 오류. 첫 홉 빌림의 빌림을 돌려주는 `n42b_deep_bb.cy`는 호출자 쪽 panic 'Cannot change `h2.xs` while a local borrows `h`, ...'). 옛 재현 18개는 남아 있지 않음 · 회귀 시험 확인(같은 파일들, 모두 등록) |
| N-43(2026-12-13, N-16 리뷰) | (2026-12-13 일부 고침: 숨은 `_temp`가 담은 `scope` 호출을 `Chunk.alias_temp_src`로 되짚고, `?T(...)` 변환 · 옵션 리터럴 안을 본다. 리뷰 재현 `scratchpad/review43/`. 2026-12-13 세션 1 고침: 갈래 값 안의 `&hh.items()[0]`, `&hh.fst().*` · `&hh.efst().name`, `hh.elems()[0].tags.span()`, 값 타입 전역 `&G.items()[0]` · `?&str(G.fst())`, 전역 리스트를 빌린 갈래 값 · 구조체 리터럴을 지역에 담기, `if` · `while` 조건 오탐. `project_alias_exclusivity.md` 끝 절. 2026-12-23 나머지 고침: trait span `for`는 객체 헤더의 타입 크기로 표시, `project_alias_exclusivity.md` 'trait 객체 span의 순회' 절. N-47 · N-48은 따로 닫힘) 호출 결과 span의 원소 빌림을 지역에 담음(`r := &hh.items()[0]`, `hh ^H3`, trait 객체 `&d.items()[0]`도), trait 메서드가 돌려준 span의 `for`(`for d.items() \|x\|`, 루프 표시 없음), 변환 옵션에 담은 trait 결과(`o := ?&str(d.fst())`). 발견 당시: 'Retaining untracked heap object', 134 | 건전성 구멍 · use-after-free | 원소 주소가 숨은 지역을 거쳐 `collectPlaces`가 호출을 보지 못한다. trait 호출은 대상 크기를 모름 | 닫힘 | 실행 확인(`n43_call_span_elem.cy`: panic 'Cannot change `h2.xs` while a local borrows `hh`, ...'. `n43c_trait_option_conv.cy`: 컴파일 오류 'A method of the trait object `d` returns a borrow, which a local or a call that can change the object can not keep: ...'. 구체 타입의 순회 `n43d_concrete_span_for.cy`도 panic으로 잡힌다. 남은 trait span `for`는 0.5.13에도 use-after-free다: `n43b_trait_span_for.cy`가 rs13에서 `30` 뒤 'Segmentation fault at address 0xaaaaaaaaaaaaaaa6', 종료 134, dbg13 · f3dd45bc Debug는 'Retaining untracked heap object'. `project_alias_exclusivity.md`가 한계로 두고 `docs.md` trait 절에 적었다) · 회귀 시험 확인(`src/test/memory/alias_trait_span_elem_error.cy`, `alias_trait_option_conv_error.cy`, `alias_scope_call_field_panic.cy`) |
| N-44(2026-12-13, N-16 작업) | (2026-12-13 고침: `lastNamingStmt`가 함수 · 타입 선언 문장을 건너뜀) 뒤에 선언한 최상위 함수 본문에 같은 이름 지역이 있으면(`fn later(): r := 5`) main 지역 `r`이 담은 빌림의 표시가 그 함수까지 이어져, 마지막 사용 뒤 `h2.xs = {7}`가 panic 'Cannot change `h2.xs` while a local borrows `h`, ...'. 발견 당시: panic, 종료 1 | 맞는 프로그램 거부(실행 시간) | main 지역의 마지막 사용을 이름으로 찾으며 최상위 함수 본문까지 본다(추정) | 닫힘 | 실행 확인(`n44_later_decl.cy`, rs13 · dbg13: `1` · `7` · `5`, panic 없음) · 회귀 시험 확인(`src/test/memory/alias_local_later_decl.cy`) |
| N-45(2026-12-13, N-43 리뷰) | (2026-12-13 고침: `Span.@index_addr`의 `Ptr[T]` 결과에 span 수신자의 `parent_local`을 잇는다. `sp := xs.span(); r := &sp[0]`도 같은 구멍이었다) 호출 결과 span의 원소 빌림이 컴파일 타임 빌림 검사도 지난다(`^T` 없음): `xs := {...}; r := &xs.span()[0]; xs = {'zz'}; print(r.*)`, `r := &h.items()[0]; h.xs = {...}`(`h` 값 지역), `&h.elems()[0].name`. `r := h.items()` · `?&str(h.fst())`는 'Expected exclusive access'로 거절된다. 발견 당시: 'Retaining untracked heap object', 134 | 건전성 구멍 · use-after-free | `@index_addr`에 `&span`을 넘기려 호출 결과를 식 수명의 `_temp`에 담아(`sema_move.semaEnsureAddressable`), 원소 빌림이 원래 주인이 아니라 곧 사라지는 `_temp`에 걸린다. `_temp`에 `bindBorrowLocal`을 거는 것만으로는 안 닫힘(시도). 실제 원인은 `Span.@index_addr`가 주인 없는 `Ptr[T]`를 돌려주는 것 | 닫힘 | 실행 확인(`n45_span_elem.cy` · `n45b_span_local_elem.cy`, rs13: 컴파일 오류 'Expected exclusive access. There is another active borrow to `xs`.') · 회귀 시험 확인(`src/test/memory/borrow_span_elem_error.cy`, `borrow_span_call_elem_error.cy`) |
| N-46(2026-12-13, N-42 리뷰) | (2026-12-13 고침: `sema_borrow.checkLoopOwners`. 루프 앞 지역이 루프 안에서 전에 없던 주인 · 필드의 빌림을 받고, 루프가 그 지역을 또 부르거나 새 주인을 대입 밖에서 부르면(루프가 빌린 iterable은 예외) 컴파일 오류. 일반 함수의 use-after-free(`q = t; t = &s2[0]` 뒤 `s2 = {...}`)도 같은 구멍이었다. `project_borrow_model.md` 끝 절) `scope` 함수의 루프 back-edge로 프레임 지역 빌림을 돌려준다: 루프 앞에 선언한 `q` · `t`에서 `for 0..2 \|i\|: q = t; t = &s` 뒤 `return q`(`s`는 함수 지역). 단일 패스가 다음 반복의 `q = t`를 보지 못해 owner 검사('Expected to return a borrow from the same scope as `hr`.')를 지나간다(재현 `scratchpad/review_n42/y_frame_loop.cy`) 발견 당시: 'Retaining untracked heap object', 134 | 건전성 구멍 · use-after-free | owner · loan 전파가 루프 back-edge를 한 번만 본다. N-42의 깊은 비트는 루프 안에서 바깥 지역이 처음 깊어지면 오류로 막았다(`checkLoopDeep`). owner도 같은 꼴(루프 앞 지역이 루프 안에서 더 짧은 owner를 받음)을 막거나 고정점까지 전파 | 닫힘 | 실행 확인(`ex/10n/n46_loop_backedge.cy`: '`t` gets a borrow of `s` in this loop that it did not hold when the loop began, …' 컴파일 오류. 시험 `memory/borrow_loop_gain_*_error.cy` 넷을 직접 돌려 같은 오류) · 회귀 시험 확인 |
| N-47(2026-12-13, N-43 세션 1 리뷰) | (2026-12-13 세션 2 고침: unwrap 캡처는 `semaCaptureUnwrap`, 호출 인자는 `markCallArgs`의 `borrowsIntoGlobalBufferByLocal`이 컴파일 오류. 덤으로 `take(G.get_or_put(k, v))`. 남은 꼴은 N-50) 전역 리스트 · 맵 안을 빌린 값이 지역 바인딩 검사(`checkBindBorrow`)를 거치지 않는 자리: `if ?&str(&G.xs[0]) \|v\|: G.xs = {}; print(v.*)`(unwrap 캡처, 갈래 값으로 감싼 꼴도), `take(if (c) &G.xs[0] else &G.xs[1])`에서 callee가 `G.xs = {}`(갈래가 아닌 `take(&G.xs[0])`은 실행 시간 panic으로 잡힌다). 재현 `scratchpad/review_s1/g18.cy` · `g19.cy` · `x23.cy` 발견 당시: 'Retaining untracked heap object', 134 | 건전성 구멍 · use-after-free | 전역 버퍼 규칙이 지역 선언 · 대입(`checkBindBorrow`)에만 걸린다. 호출 인자 표시는 갈래 값 안의 전역 자리를 보지 않는다 | 닫힘 | 실행 확인(시험 `core/global_capture_buffer_error.cy` · `global_capture_branch_buffer_error.cy` · `global_branch_arg_buffer_error.cy` · `global_take_res_arg_error.cy`를 직접 돌림: '… borrows into a list or a map that a global holds …' 컴파일 오류) · 회귀 시험 확인 |
| N-48(2026-12-13, N-43 세션 1 리뷰) | (2026-12-13 세션 2 고침: 원소는 `keptPlaces`가 앵커 없는 자리를 버린 뒤 갈래 항목으로 되돌아감, 순회는 `markLoopBranches`. 남은 꼴은 N-49) 갈래 값이 `scope` 호출의 span일 때 그 원소 빌림 · 순회: `r := &(if (c) hh.items() else hh.items())[0]` 뒤 `h2.xs = {...}`, `for (if (c) hh.items() else hh.items()) \|it\|: h2.xs = {}`(전역 `G.items()`도). 재현 `scratchpad/review_s1/s12.cy` · `h05.cy` · `g29.cy` 발견 당시: 'Retaining untracked heap object', 134 | 건전성 구멍 · use-after-free | 원소 빌림 · 루프 표시가 갈래 결과 숨은 지역 너머의 `scope` 호출을 보지 않는다(`tempCallUnder`는 `alias_temp_src`만) | 닫힘 | 실행 확인(시험 `memory/alias_branch_span_elem_panic.cy` · `alias_branch_span_loop_panic.cy` · `alias_global_branch_loop_panic.cy`를 직접 돌림: 'Cannot change `h2.xs` while … borrows `hh`, which shares its memory …' panic) · 회귀 시험 확인 |
| N-49(2026-12-13, N-47 · N-48 세션 2 리뷰) | (2026-12-13 세션 2 고침: `readsBranchResult`, `globalOfPlace`, `for` 머리의 `globalBufferRoot`. 남은 꼴: 구조체 리터럴 갈래의 필드 `f15`) 루프 iterable이 갈래 결과 지역 자체가 아닌 꼴(`for (if (c) hh.items() else ...)[0..] \|it\|`, `.span()`, `.?`, `Wp{s=if ...}.s`, `(if (c) hh.elems() else ...)[0].tags`)과, 전역 리스트 · 맵의 원소를 거친 iterable(`for M['a'].span() \|it\|: M = {}`, `for L[0].tags.span()`, `for M.get_or_put(k, {}) \|it\|`, 갈래판도). 재현 `scratchpad/review_s2/e03` ~ `f15`, `e14`, `i01` ~ `i09` 발견 당시: 'Retaining untracked heap object', 134 | 건전성 구멍 · use-after-free | `markLoopBranches`는 iterable이 `.local`일 때만, `fieldsOfGlobal`은 필드 경로만 본다. `for` 머리에 전역 버퍼 규칙이 없다 | 닫힘 | 실행 확인(시험 `core/global_take_res_loop_error.cy` 컴파일 오류, `memory/alias_branch_span_path_loop_panic.cy` · `alias_global_map_span_loop_panic.cy` panic, `alias_global_loop_place.cy` 통과) · 회귀 시험 확인. 남은 꼴 `f15`(구조체 리터럴 갈래의 필드)는 재현 파일이 없어 다시 보지 못함 |
| N-50(2026-12-13, N-47 · N-48 세션 2 리뷰) | (2026-12-13 세션 2 고침: `_temp` 사본 되짚기, `Chunk.global_place_res`. 남은 꼴: 옵션 갈래의 `.?` 원소 인자 `k09`) 갈래 값이 전역 자리 자체(`&G.xs`)나 전역 `scope` 호출의 span이고 그 뒤에 원소 · 경로가 붙는 꼴: `r := &(if (c) G.items() else G.items())[0]` 뒤 `G.xs = {}`(`&G.xs` · `G.xs.span()` · `?else` · `M['a'].span()` 갈래, `W{p=&(if ...)[0]}`도), unwrap 캡처 `if ?&str(&(if ...)[0]) \|v\|`, 인자 `take(&(if (c) &G.xs else &G.xs)[0])`. 재현 `review_s2/h17`, `j01` ~ `j08`, `i12`, `k02` ~ `k09` 발견 당시: 'Retaining untracked heap object', 134 | 건전성 구멍 · use-after-free | 갈래 결과의 사본 `_temp`를 `borrowsIntoGlobalBuffer`가 원래 선언까지 되짚지 않고, 전역 자리를 빌린 갈래 결과는 `global_take_res`에 오르지 않는다 | 닫힘 | 실행 확인(시험 `core/global_branch_span_elem_error.cy` · `global_branch_place_arg_error.cy`를 직접 돌림: 컴파일 오류) · 회귀 시험 확인 |
| N-51(2026-12-13, N-47 · N-48 세션 2 리뷰) | (2026-12-13 세션 2 고침: `keptAnchor`가 메모리를 관리하는 전역 자리도 앵커로) 전역의 빌림을 지역에 담은 뒤 그 안 버퍼를 빌림: `gg := &G; take(&gg.xs[0])`(callee가 `G.xs = {}`), `gg := &G; r := &gg.xs[0]; G.xs = {}; print(r.*)`. 재현 `review_s2/d01` · `d02` · `c11` 발견 당시: 'Retaining untracked heap object', 134 | 건전성 구멍 · use-after-free | 지역 `gg`의 주인이 전역이라 빌림 검사기도 실행 시간 표시도 보지 않는다 | 닫힘 | 실행 확인(시험 `memory/alias_global_local_borrow_panic.cy` · `alias_global_vector_local_panic.cy`를 직접 돌림: 'Cannot change `G.xs` while a local borrows `G`, …' panic) · 회귀 시험 확인 |
| N-52(2026-12-13, N-49 ~ N-51 재리뷰) | (2026-12-13 세션 3 고침: `@set_index` 경로도 `checkWrite`로 컨테이너 표시를 본다) 표시된 전역 리스트의 원소를 통째로 대입: `r := &G.es[0].tags[0]`류 표시가 있거나 호출 · `for ... \|&t\|`가 `G.es[0]`을 빌린 동안 `G.es[0] = E{...}`. `G.es[0].tags = {}`와 `G.es.remove(0)`은 panic. 재현 `scratchpad/review_s3/k01` · `k03` · `j15` 발견 당시: 'Retaining untracked heap object', 134 | 건전성 구멍 · use-after-free | 리스트 원소 통째 대입에 쓰기 쪽 표시 검사가 없다 | 닫힘 | 실행 확인(시험 `memory/alias_global_elem_set_panic.cy` · `alias_global_elem_set_loop_panic.cy` panic, `alias_ref_list_elem_set.cy` 통과) · 회귀 시험 확인 |
| N-53(2026-12-13, N-49 ~ N-51 재리뷰) | (2026-12-13 세션 3 고침: 전역 자리 빌림을 `Chunk.alias_global_created`에 따로 적어 `keptPlaces` · `markLoopBranches`가 줍고, `readsBranchResult`가 `global_place_res`를, `borrowsGlobalPlace`가 안쪽 갈래 지역을, `borrowsIntoGlobalBuffer2`가 `.unwrap_addr`를 따라간다. 주인 없는 빌림의 `&&` 매개변수 쓰기는 `keepLocalBorrow`, 표시를 가진 지역의 lambda 캡처는 컴파일 오류. 리뷰 반영: 갈래 값만 적어 조건 · 인자의 `&G` 오탐을 없애고, 리터럴 안 갈래(`readsGoneLocal`), callee의 `out.p = &G` 컴파일 오류. 남은 오탐: 다시 묶은 지역의 캡처 거부) 전역 자리를 빌린 값의 남은 흐름: 갈래 값을 지역에 묶음(`gg := if (c) &G else &G`, `o ?else &G`), 다중 선언(`gg, n := &G, 1`), 갈래가 빌린 전역 자리의 빌림 순회(`for (if (c) &G.xs else &G.xs) \|&x\|`), 중첩 갈래(`(if (c) (if (d) &G else &G) else &loc).xs[0]` 인자), 옵션 갈래 `.?`(`take(&(if (c) ?&H(&G) else none).?.xs[0])`, N-50 `k09`와 같은 뿌리), 클로저가 캡처한 `gg`, out 매개변수(`setp(&&w, &G)` 뒤 `w.p`). 재현 `review_s3/a16` · `b01` ~ `b11` · `d02` · `n01` ~ `n10` · `g01` ~ `g05` 발견 당시: 'Retaining untracked heap object', 134 | 건전성 구멍 · use-after-free | `keptAnchor` · `global_place_res`가 지역 바인딩의 갈래 · `_multi`, 호출 없는 경로(`through_call` 거짓), 클로저 · out 매개변수를 보지 않는다 | 닫힘 | 실행 확인(시험 `core/global_branch_option_arg_error.cy` · `global_out_param_store_error.cy` · `global_out_param_reborrow_error.cy` · `lambda_capture_global_borrow_error.cy`를 직접 돌림: 컴파일 오류) · 회귀 시험 확인(`memory/alias_global_*_panic.cy` 넷은 등록만 확인) |
| N-54(2026-12-13, N-52 리뷰) | (2026-12-13 세션 3 고침, 남은 꼴: 호출 결과 참조를 수신자로 한 `getRef()[0] = E{...}`(`review_s6/r/d02`): `anchorOf`가 참조 수신자의 대상을 새 `deref`로 앵커 삼고, `findAnchor`는 참조를 돌려 표시 쪽이 `refTarget`으로 감싼다. `@set_index` 쓰기도 대상으로 `checkWrite`) 참조가 가리키는 리스트의 원소: `p ^[]E`(지역 · 전역 `GP` · 필드 `n.es`, `^Array[E]`)에서 `tk(&p[0].tags[0], p)` 뒤 callee가 `p[0] = E{...}` 또는 `p[0].tags = {}`. `p.*[0]`으로 쓰면 panic으로 잡힌다. 재현 `/private/tmp/claude-501/review_s4/c01` · `c02` · `c04` ~ `c06` · `c13` · `c14` 발견 당시: 'Retaining untracked heap object', 134 | 건전성 구멍 · use-after-free | `anchorOf` · `findAnchor`의 원소 갈래가 `@index_addr`의 첫 인자로 `address_of`만 받는다. 자동 역참조한 참조(`p`)는 앵커가 없다 | 닫힘 | 실행 확인(시험 `memory/alias_ref_list_elem_panic.cy` · `alias_ref_list_local_panic.cy` panic, `alias_ref_field_slot_borrow.cy` 통과) · 회귀 시험 확인. 남은 꼴 `getRef()[0] = E{...}`는 재현 파일이 없어 다시 보지 못함(N-56의 호출 결과 슬라이스 쓰기와 같은 부류) |
| N-55(2026-12-13, N-52 리뷰) | (2026-12-13 세션 3 고침: `placeThroughShared`가 호출 결과 span의 원소를 `.span`으로 봐 컴파일 오류. `G.es[0..][0] = ...`는 슬라이스 사본이라 N-56) span · 부분 슬라이스를 거친 원소 통째 대입: `tk(&G.es[0].tags[0])` 뒤 `G.es.span()[0] = E{...}`, `G.es[0..][0] = ...`, `G.elems()[0] = ...`, `p.es.span()[0] = ...`(`p ^H`), 같은 꼴을 `for G.es[0].tags \|&t\|` 안에서. 필드 대입(`G.es.span()[0].tags = {}`)은 컴파일 오류. 재현 `review_s4/a05` · `a06` · `a11` · `b03` · `b04` 발견 당시: 'Retaining untracked heap object', 134 | 건전성 구멍 · use-after-free | `Span.@index_addr` 결과의 `deref(call)` 첫 인자가 `address_of`가 아니라 앵커가 없다. span 원소 통째 대입에는 관리 값 교체 검사가 없다 | 닫힘 | 실행 확인(시험 `memory/span_call_assign_managed_error.cy`를 직접 돌림: 'Cannot replace a managed value through a span `[&]T`, which is a shared borrow of its elements. Take the slice as `&&[]T`.') · 회귀 시험 확인 |
| N-56(2026-12-13, N-52 리뷰) | (2026-12-22 대부분 고침: N-61의 실행 시간 표시가 사본 · 인자 · 구조체 · 전역을 거친 쓰기를 주소로 잡음. 남은 것은 상수 · 지역이 아닌 인덱스나 문자열 리터럴이 아닌 맵 키 아래 슬라이스(`&xs[f()][0][0]`, `&m[key][0][0]`은 바깥만 표시), 호출이나 그런 키의 맵이 돌려준 슬라이스에 쓰기(`id(xs)[0] = v`, `m[key][0] = v`), 안쪽 블록에서 바깥 지역에 담은 빌림, `scope` 함수가 인자 아래에서 돌려준 빌림(2026-12-23 N-172에서 고침), `&` 인자를 callee가 다른 사본으로 바꾸는 것) 버퍼를 나눠 가진 `[]T` 사본으로 원소 대입(전역 없이도): `tk(&xs[0].tags[0], xs)`에서 callee가 `es[0] = E{...}`, `ys := xs; r := &xs[0].tags[0]; ys[0] = E{...}; print(r.*)`, `es := G.es; es[0].tags = {}`. 재현 `review_s4/b01` · `b02` · `b05` · `b07` · `a13` 발견 당시: 'Retaining untracked heap object', 134 | 건전성 구멍 · use-after-free(설계) | `[]T` 사본이 버퍼를 공유하는데(`project_slice_append_aliasing.md` 결정 4) 빌림 검사기와 실행 시간 표시가 이름 단위다 | 부분 | 실행 확인(닫힌 쪽 `ex/10n/n56_copy_closed.cy`: 'Cannot change `ys[0]` while a local borrows `xs[0].tags[0]`, which shares its memory …' panic, 시험 `memory/slice_share_copy_panic.cy` · `slice_share_arg_panic.cy`. 남은 쪽 `repro/n56_call_slice_write.cy`의 `id(xs)[0] = E{...}`: rs13은 'Segmentation fault at address 0xaaaaaaaaaaaaaaa6' 134, dbg13은 'Retaining untracked heap object'. 맵 키 꼴 `m[key][0] = v`는 지역 빌림이 살아 있으면 'Expected exclusive access. There is another active borrow to `m`.' 컴파일 오류였고 나머지 남은 꼴은 다시 돌리지 않음) |
| N-57(2026-12-13, 세션 3 리뷰) | (2026-12-22 고침: 루프 표시보다 오래 사는 지역에 담으면 컴파일 오류, `sema_alias.noteLoopCapture`, `project_alias_exclusivity.md` 끝 절. 시험 `memory/alias_loop_capture_error` 등 다섯) 참조 뒤 리스트를 빌림 순회하며 원소 빌림을 루프 앞 지역에 담고, 루프 뒤 다른 참조로 리스트를 바꿈: `p := ^[]str{...}; q := p; var prev ?&str = none; for p.* \|&x\|: prev = x` 뒤 `q.* = {}; print(prev.?.*)`. 전역(`for G.xs \|&x\|: prev = x`)은 '`prev` can not outlive `_iterable`'로 막힌다. 재현 `/private/tmp/claude-501/review_s6/r/p04b` 발견 당시: 'Retaining untracked heap object', 134 | 건전성 구멍 · use-after-free | 루프 표시는 루프와 함께 끝나고, `prev = x`는 루프 지역 `x`를 읽어 `keepLocalBorrow`가 표시할 자리를 찾지 못한다 | 닫힘 | 실행 확인(`ex/10n/n57_loop_capture.cy`: '`prev` would keep a borrow of a loop capture past the loop, …' 컴파일 오류. 시험 `memory/alias_loop_capture_error.cy` 등 넷도 직접 돌림) · 회귀 시험 확인 |
| N-58(2026-12-13, 세션 3 리뷰) | (2026-12-13 고침: `borrowOwner`가 주인 지역 없이 빌림을 받은 다중 대입의 숨은 지역(`sema_assign.isOwnerlessMultiTemp`)을 주인으로 치지 않는다. `g`는 `g = &G`처럼 주인 없이 묶이고 전역 표시가 panic으로 잡는다. 루프 안 `g, n = &G, i`의 '`g` can not outlive `_multi`' 오탐도 단일 대입과 같은 오류가 된다. 리뷰 반영: 숨은 지역을 선언처럼 `checkBindBorrow`로 보고(`r, n := &G.xs[0], 1`의 use-after-free는 고치기 전부터 있던 구멍), 필드 쓰기 검사는 `PlaceSubst.orig`로 원래 값을 본다(`out.p, n = &G, 1`). 곁에 단일 필드 대입 `w.p = &G.xs[0]`의 기존 use-after-free도 `addFieldBorrowLoan`에서 컴파일 오류로. 2차 리뷰 반영: `borrowsIntoGlobalBuffer2`가 첫 번째가 아닌 `scope` 인자를 따라가고(`pick2(1, &G.xs[0])`, 기존 구멍), 다중 선언이 임시값 빌림을 거부한다(`r, n := &mkh().xs[0], 1`). `&W` 수신자의 `w.set(&G.xs[0])` 거부는 `&W` 메서드도 빌림 필드를 쓸 수 있어 유지) 빌림 지역을 다중 대입으로 전역 빌림에 다시 묶으면 컴파일러가 멈춤: `var g &H = &K; var n int = 0; g, n = &G, 1; take(&g.xs[0])`. 재현 `review_s6/r/m05b` 발견 당시: Zig 'integer overflow' panic, 134 | 컴파일러 결함(panic) | 다중 대입이 `g`의 `parent_local`을 옛 주인에 남겨 `otherBorrows` · `unbindBorrowLocal`의 빌림 수 빼기가 넘친다 | 닫힘 | 실행 확인(`ex/10n/n58_multi_rebind.cy`: 컴파일러 panic 없이 전역 문자열 출력, 종료 0. 시험 `core/global_multi_assign_rebind.cy` 통과, `global_multi_assign_rebind_panic.cy` panic, `global_multi_assign_buffer_error.cy` · `global_out_param_multi_error.cy` 컴파일 오류) · 회귀 시험 확인 |
| N-59(2026-12-14, 0.5.11 리뷰) | (닫힘 2026-12-21: 정리에 등록한 스레드를 기록하고 spawn 스레드의 panic이 제 것을 부른다(`cl_thread_add_cleanup`, `VM.runThreadCleanups`). 스레드 해제와 결과 drop 직전은 남은 것을 VM 소유로 넘긴다(`disownThreadCleanups`, 결과 `@deinit`의 panic이 받는 쪽 fd를 닫던 꼴은 세 번째 리뷰 `rev59c_cases/r3.cy`). 두 번의 Fable 리뷰로 '해제 때도 부르기'와 '`@send` 중 등록은 `dst`의 것'을 버림, `@send`가 만든 자원의 소유는 N-126. 시험 `concurrency/spawn_panic_cleanup.cy`, lib `cl_thread_add_cleanup runs ...`) spawn 스레드가 `os.trap({.user2})` 뒤 panic하고 그 future를 await하지 않으면 Trap이 프로그램 끝까지 남는다. 그 뒤 SIGUSR2가 프로세스를 끝내지 않고, `.interrupt`였다면 Ctrl-C가 듣지 않는다. 재현 `review_conc/s1.cy` 발견 당시: 'still alive'(Linux는 추정) | 자원 누수 · 신호 동작 | cleanup(`trapCleanup`)이 main 스레드 panic 때만 돈다(`thread.zig` 80행) | 닫힘 | 실행 확인(시험 `concurrency/spawn_panic_cleanup.cy`를 rs13으로 직접 돌려 종료 0) · 회귀 시험 확인 · 코드 판독(`vm.zig` `runThreadCleanups` · `disownThreadCleanups`). lib 시험은 `test-0513-lib-test.log`로만 |
| N-60(2026-12-14, 0.5.11 리뷰) | (닫힘 2026-12-21: `trapWait`가 폴링마다 `trap_lock` 아래에서 id로 다시 찾는다. 같은 꼴의 `Process`(`procLookup`의 raw `*CmdProc`)는 N-124로 남김) (코드 읽기) `trapWait`가 `trap_lock`을 푼 뒤 `state`를 20 ms마다 읽는데, main panic의 `trapCleanup`이 그 state를 해제한다. 종료 직전의 짧은 창 발견 당시: 재현 없음 | use-after-free(종료 경로) | 폴링이 id로 다시 찾지 않는다(`os.zig` 1611행) | 닫힘 | 코드 판독(`src/std/os.zig` `trapWait` 1627 ~ 1629행: 폴링마다 `trap_lock`을 잡고 `trap_table.get(id)`로 다시 찾음). 종료 직전의 창이라 재현은 만들지 못함 |
| N-61(2026-12-14, 0.5.11 리뷰) | (2026-12-22 고침: 관리형 원소 슬라이스의 원소 빌림을 담은 지역 · `for \|&x\|` · `\|&&x\|`가 슬라이스가 보는 원소를 실행 시간 표에 적고, 원소 쓰기와 `&&` 원소 호출이 검사, `project_alias_exclusivity.md` 끝 절. 처음의 정적 묶음 500a6faf는 리뷰가 구멍 여섯을 찾아 되돌림. 세 번째 확인 ac63d6e1: 순회 대상이 계산 인덱스 아래(`for rows[k - 1] \|&r\|`)면 루프가 바깥 슬라이스도 표시하지 않아 Debug segfault였다. 이제 대상을 표시할 수 없어도 바깥은 표시한다. 시험 `memory/slice_share_loop_index_panic.cy`) 범위 슬라이스가 버퍼를 공유해 직선 코드에서도 `t := &xs[0][0]; v := xs[0..1]; v[0] = {...}; print(t.*)`가 통과하고 해제된 메모리를 읽는다. 루프 검사(N-46)는 범위 슬라이스를 주인 이름으로 세어 막는다. 재현 `fixrev_cases/b_slice_line.cy` 발견 당시: 'Retaining untracked heap object', 134(Linux는 추정) | use-after-free | `[]T` 사본 · 슬라이스의 버퍼 공유(N-56) | 닫힘 | 실행 확인(`ex/10n/n61_slice_line.cy`: 'Cannot change `v[0]` while a local borrows `xs[0][0]`, which shares its memory …' panic, rs13 · dbg13 같음. 시험 `memory/slice_share_after_ex_panic.cy` · `slice_share_ex_elem_panic.cy` · `slice_share_ex_loop_panic.cy` · `slice_share_loop_index_panic.cy`도 직접 돌림) · 회귀 시험 확인. 남은 구멍은 N-56 행 |
| N-62(2026-12-14, MIR 1단계 리뷰) | (닫힘 2026-12-19 `acfa7f09`, M4b B4: 몸체 없는 마지막 case와 `else` 앞 몸체 없는 case는 sema 오류 'A case without a body needs a `case` after it to fall through to.', 시험 `control_flow/switch_fallthrough_else_error.cy`) `fallthrough` 갈래 바로 뒤가 `else`인 `switch`: `case 0` 다음 줄 `else: ...`에서 Debug 컴파일러가 'access of union field 'jumpToEndPc' while field 'pc' is active'로 panic한다(`bc_gen.gen_switch_stmt`가 남은 일치 점프를 본문 끝 점프로 읽음). Release는 일치가 `switch` 끝으로 갈 것으로 보임(미확인). MIR은 이 꼴을 트리 경로에 남긴다 발견 당시: panic | crash-on-valid(Debug) | `listDataStack` 항목 종류 혼동 | 닫힘 | 실행 확인(`ex/10n/n62_fallthrough_else.cy`: 'A case without a body needs a `case` after it to fall through to.', dbg13도 panic 없이 같은 오류) · 회귀 시험 확인(`control_flow/switch_fallthrough_else_error.cy`) |
| N-63(2026-12-14, MIR 1단계 리뷰) | (닫힘 2026-12-21: 범위 조건을 다른 갈래 조건처럼 `pushStmtBlock` 안에서 낮추고 `finishCaseCond`로 `_cond`에 담음. 0.5.12의 문구는 'the code generator does not cover `declare_local`'. 시험 `control_flow/switch_range_after_locals.cy`, Fable 리뷰 결함 없음) 지역을 선언하는 갈래 본문 뒤에 범위 갈래가 오는 `switch`: `case 0: t := 100 ...` 뒤 `case 2..3:`가 'Expected next IR local to be 5, got 4.' 컴파일 오류(Debug). 범위 조건(`semaLogicAnd2`)이 숨은 지역을 갈래 블록 밖 순서로 선언하는 것으로 보임. 발견 당시: 컴파일 오류 | rejects-valid | 범위 갈래 조건의 지역 선언 위치 | 닫힘 | 실행 확인(`ex/10n/n63_range_after_locals.cy`: `101` · `23` · `-1`, rs13 · dbg13) · 회귀 시험 확인(`control_flow/switch_range_after_locals.cy`) |
| N-64(2026-12-14, MIR 1단계 세 번째 조각 리뷰) | (2026-12-22 닫음: 규칙을 '대입의 자리는 우변 뒤에 찾는다'로 정했고(N-79), 재현은 새 포인터에 쓴다. 이전 기록: 2026-12-20 트리 경로 삭제로 경로 사이 차이는 사라짐. MIR은 인라인 여부와 관계없이 옛 포인터에 쓴다. 남은 것은 평가 순서 규칙에 받는 쪽 포인터를 읽는 시점이 없다는 것) 받는 쪽 포인터를 읽는 시점이 인라인에 따라 다르다. `fn f2(h &&Holder, b Ptr[Box]): h.p.n = seth(h, b)`(`seth`가 `h.p = b`)는 트리 경로 인라인 빌드에서 새 포인터에 쓰고, `-Dno-inline`과 MIR은 옛 포인터에 쓴다. 매개변수 포인터를 거친 필드 포인터가 인라인 몸체에서 다르게 읽히는 것으로 보임. 평가 순서 규칙(`project_eval_order.md`)에 받는 쪽 포인터를 언제 읽는지가 없다. 2026-12-15: 트리 경로도 받는 쪽 포인터가 부작용 없는 place(지역에서 필드 · `p.*`로 닿는 곳)이면 오른쪽 값 뒤에 읽는다(`bc_gen.isPlacePath`). 전에는 메모리에 있는 포인터(wasm32의 4바이트 포인터 필드)를 먼저 읽어 `functions/call_struct_places.cy`가 wasm에서만 실패했다 발견 당시(옛 표의 두 칸 그대로, 기대 / 관찰로 보임): 새 포인터에 씀 / 옛 포인터에 씀 | 조용한 오답(드묾) | 인라인 몸체의 받는 쪽 place 평가 시점 | 닫힘 | 실행 확인(`ex/10n/n64_recv_ptr_order.cy`: 'old 1 new 7', 새 포인터에 씀. rs13 · dbg13 같음) · 회귀 시험 확인(`memory/store_place_after_right.cy`) |
| N-65(2026-12-14, MIR 1단계 네 번째 조각 리뷰) | (열림, 0.5.13 재실행: `StrBuffer` 1개가 'Reference cycle' panic으로 드러남) 반환값을 쓴 뒤 지역의 스크립트 `@deinit`이 `suspend`하고 그 fiber를 cancel하면 반환 칸의 값이 샌다. `fn f1(a str) -> str: r := ^Res{id=1}; return a + '...긴 문자열'`(`Res.@deinit`이 `suspend`) 발견 당시: `StrBuffer` 1개 누수 | 누수 | `release` 지점의 cancel pad가 이미 쓰인 반환 칸을 정리하지 않는 것으로 보임(`sema_local.semaReleaseLocal`, `sema_call.semaCancelPad`). 재현 `repro/n65_ret_slot_cancel.cy` | 열림 | 실행 확인(`repro/n65_ret_slot_cancel.cy`: rs13 · dbg13 모두 `end` 뒤 'Reference cycle: 1 heap object is still alive after the program ended: `StrBuffer` x1. …', 종료 1) |
| N-66(같은 리뷰) | (닫힘, N-68과 같이 고침) `&&S`로 호출자 지역을 덮어쓰는 `p.* = v`에서 옛 값의 `@deinit`이 `suspend`하고 fiber를 cancel하면 'Double free'(134). `S{name str, r ^Res}`, `set(&&a, S{...})`. 지역에 바로 `a = S{...}`로 쓰면 재현되지 않음 발견 당시: 134 | double free | 호출자 pad가 반쯤 소멸된 `a`를 다시 소멸시키는 것으로 보임 | 닫힘 | 실행 확인(`ex/10n/n66_deref_set_cancel.cy`: 'Double free' 없이 `2`, 종료 0, dbg13 누수 없음) · 회귀 시험 확인(`memory/assign_managed_place_once.cy`) |
| N-67(같은 리뷰) | (닫힘 2026-12-20: 트리 경로를 지움(M5)) `^Res{id=work()}`의 필드 호출 안에서 cancel하면 box가 샌다. MIR 경로는 필드를 먼저 계산하고 `new`를 해서 새지 않는다 발견 당시: `Res` 1개 누수 | 누수 | `bc_gen.gen_lift`가 `push_new`를 `gen_init_to`보다 먼저 해서 초기화 전 box가 pad가 모르는 레지스터에 남음 | 닫힘 | 실행 확인(`ex/10n/n67_lift_field_cancel.cy`: `0`, 종료 0, 누수 panic 없음). 트리 경로(`bc_gen.zig`)는 adade453에 없음 |
| N-68(2026-12-15, MIR 벡터 조각 리뷰) | (닫힘) 관리 타입 자리 대입에서 자리 식이 두 번 평가됐다. `v[next(c)] = ^Res{id=5}`가 `next`를 두 번 불러 `v[0]`을 해제하고 `v[1]`에 써서 'panic: Double free.'(fiber 없이). `v[next(c)].r = ...`, `[3]?str` 원소, `pick(c).* = ...`도 같음 발견 당시: 134 | double free | `sema_assign`이 자리 포인터 IR을 옛 값 읽기(`_temp`)와 `set_deref`에 둘 다 넣음. 고침: `replaceManaged`가 포인터를 숨은 `_place`에 한 번 담고 새 값을 쓴 뒤 옛 값을 소멸(`memory/assign_managed_place_once.cy`) | 닫힘 | 실행 확인(`ex/10n/n68_place_once.cy`: `next`가 자리마다 한 번(`1` · `1` · `1`), 'Double free' 없음. rs13 · dbg13 같음) · 회귀 시험 확인(`memory/assign_managed_place_once.cy`) |
| N-69(같은 리뷰) | (열림, 0.5.13 재실행: `Res` 2개 누수) 원소 읽기 인자가 뒤 인자보다 늦게 평가된다: `two(q[one(1)], nr(1), nr(2))`가 'nr 1', 'nr 2', 'one 1' 순. `one` 안에서 cancel하면 앞서 만든 `nr` 결과 둘이 샌다 발견 당시: `Res` 2개 누수 | 평가 순서 · 누수 | 인덱스 호출이 뒤로 밀린 자리의 cancel pad가 앞 인자를 모름(추정). 재현 `docs/study/repro/n69_index_arg_order.cy` | 열림 | 실행 확인(`repro/n69_index_arg_order.cy`: 'nr 1' · 'nr 2' · 'one 1' 순서, cancel 뒤 'Reference cycle: 2 heap objects … `Res` x2', 종료 1. rs13 · dbg13 같음) |
| N-70(같은 리뷰) | (닫힘, 재현 안 됨: 0.5.13 Debug 빌드에서 b1 · b2 · b3 모두 새지 않는다. 고친 커밋은 찾지 않았다) `?else`로 만든 인자 뒤의 인자에서 cancel하면 그 복사본이 샌다: `id3(-42, (l0 ?else 'abc'), ev(81))`에서 `ev` 중단 뒤 cancel 발견 당시: `StrBuffer` 1개 누수 | 누수 | 미추적. 인자가 그냥 `str` 지역이면 새지 않음. 재현 `repro/n70_else_arg_cancel.cy` | 닫힘 | 실행 확인(`repro/n70_else_arg_cancel.cy`: `b1` · `b2` · `b3`, 종료 0, dbg13에서도 누수 없음). 고친 커밋은 찾지 않았고 이름 붙은 회귀 시험도 없다 |
| N-71(2026-12-15, N-68 수정 리뷰) | (열림, 0.5.13 재실행: 인덱스 꼴 `v[idx()] = mk(3)` · `v[idx()].r = ^Res{id=3}`은 N-79의 "키, 우변, 자리" 순서 뒤로 키 호출이 우변보다 먼저 돌아 새지 않는다. 우변 뒤에 도는 자리 호출 `pick(&&a).* = mk(3)`(`scope` 함수가 `suspend`)과 사용자 `@index_addr` 자리 `p[0] = mk(3)`은 `Res` · `StrBuffer`가 샌다) 자리 호출이 `suspend`한 뒤 cancel되면 우변 값 `_res`가 샌다: `v[idx()] = mk(3)`, `v[idx()].r = ^Res{id=3}` 발견 당시: 'Reference cycle' `Res` 1개 | 누수 | 자리 IR(호출)은 우변 분석 전에 만들어져 `sema_call.semaCancelPad`가 그 뒤 선언된 `_res`를 모름. 재현 `repro/n71_scope_place_call_cancel.cy`(옛 인덱스 꼴은 `repro/n71_place_call_cancel.cy`) | 열림 | 실행 확인(`repro/n71_scope_place_call_cancel.cy`: `1` 뒤 'Reference cycle: 2 heap objects … `Res` x1, `StrBuffer` x1', 종료 1. rs13 · dbghead 같음. 옛 재현 `repro/n71_place_call_cancel.cy`의 인덱스 꼴은 `2`, 종료 0으로 새지 않음) |
| N-72(같은 리뷰) | (닫힘, N-66 부류) 전역 대입(`GS = mk(2)`, `GH = none`, `semaAssignToGlobal`)과 부분 이동된 멤버 되살리기(`h.in = T2{...}`, `sema_call_partial_destruct_member` 뒤 `set_field`)는 아직 "옛 값 소멸 → 쓰기" 순서라, 옛 `@deinit`이 suspend 후 cancel되면 이중 해제 발견 당시: 134 | double free | 두 갈래가 `replaceManaged`를 쓰지 않음. 고침: 옛 값을 `_temp`에 꺼내고 새 값을 쓴 뒤 소멸. 되살리기는 멤버를 먼저 살아 있다고 표시하고(그래야 pad가 새 값을 소멸) 옛 상태 사본으로 부분 소멸, `_temp`는 `cancel_pad_skip`(`memory/assign_managed_place_once.cy`). 재현 `repro/n72_global_assign_cancel.cy` · `n72_revive_cancel.cy` | 닫힘 | 실행 확인(`repro/n72_global_assign_cancel.cy`: `end`, `repro/n72_revive_cancel.cy`: `3` · `4` · `4`. 모두 종료 0, dbg13 누수 없음) · 회귀 시험 확인(`memory/assign_managed_place_once.cy`) |
| N-73(같은 리뷰) | (2026-12-22 고침: `sema_assign.stabilizeOpAssignLeft`가 `.?` 아래의 인덱스도 한 번만 계산. 시험 `memory/store_place_after_right.cy`) `.?`를 지나는 복합 대입이 인덱스 호출을 두 번 돈다: `iv[n(c)].o.?.name += 'y'`가 원소 0을 읽어 원소 1에 쓴다(비관리 타입은 반대). `v[n(c)].name += 'x'`는 정상 발견 당시: 틀린 값 | wrong-code | 미추적. | 닫힘 | 실행 확인(`ex/10n/n73_opt_index_once.cy`: '1 ay b', 인덱스 호출 한 번이고 읽은 원소에 씀) · 회귀 시험 확인(`memory/store_place_after_right.cy`) |
| N-74(같은 리뷰) | (닫힘) `^[]T` 원소 대입이 새 값을 바로 소멸한다: `q := ^[]Pair{mkp(1)}; q[0] = mkp(9)`가 'drop 1' 직후 'drop 9', 함수 끝에서 'Double free'(사용자 `@deinit`이 있을 때 드러남). `[]Pair` · `^[]^Res`는 정상 발견 당시: 134 | double free | 참조 수신자의 `@set_index` 호출은 `sema_alias.endCallMarks`가 수신자 표시와 함께 이미 내보냈는데 `semaAssignToIndexStmt`가 `_res`로 또 내보냄. 관리 값이 아니어도 사용자 `@set_index`가 두 번 돌았다. 고침: 내보낸 호출(void `ct_value`)은 다시 내보내지 않음. 리뷰가 찾은 `@set` 훅(`g.*.x = v`, `b ^Foo`의 `b.x = 5`)도 같음(`memory/set_index_ref_receiver_once.cy`) | 닫힘 | 실행 확인(`repro/n74_ref_list_set.cy`: 'drop 1' · 'ok 1' · 'drop 9' · 'done 2', 종료 0) · 회귀 시험 확인(`memory/set_index_ref_receiver_once.cy`) |
| N-75(2026-12-15, N-72 · N-74 수정 리뷰) | (닫힘) 부분 이동과 다시 대입 사이에 호출이 있으면 cancel pad가 낡은 것을 재사용했다: `h := ...; nop(); eat(move h.in.a)`의 `eat` 안에서 cancel하면 'Double free'(134), `x := move h.in.a; nop(); h.in = T2{...}`의 옛 `@deinit` 안에서 cancel하면 새 멤버가 샘 발견 당시: 134 · `Res` 1개 누수 | double free · 누수 | `sema_call.semaCancelPad`의 서명이 지역의 (인덱스, 타입, id)만 해시하고 부분 이동 상태(`var_active_struct_fields`)를 보지 않음. 고침: 그 상태를 서명에 넣음(`memory/assign_managed_place_once.cy`의 `w6` · `w7`) | 닫힘 | 실행 확인(`ex/10n/n75_partial_move_pad.cy`의 `w6` 꼴: `2`, 'Double free' 없이 종료 0. 새 멤버가 새던 `w7` 꼴은 따로 만들지 않음) · 회귀 시험 확인(`memory/assign_managed_place_once.cy`) |
| N-76(2026-12-15, MIR 함수 값 조각 리뷰) | (닫힘 2026-12-16: N-87의 `sema_call.holdCallee`가 인자가 빌린 값 지역 callee의 사본을 쥔다(d1f507ea). 등록부 갱신은 2026-12-22. 재현은 이제 `6`) 함수 union 지역을 부르는 호출에서 인자가 그 지역을 바꾸면 segfault: `var f Func[...] = adder(1); return f(swap_u(&&f, x))`(`swap_u`가 `f.* = adder(1000)`). 트리 · MIR 두 경로 같음. 함수 포인터는 계수가 없어 정상 발견 당시: 'Segmentation fault' | use-after-free | `sema_call.semaCallUnion`의 `semaManage`가 지역 callee를 retain 없이 빌린 채 둔다. callee 값을 칸에 복사한 뒤 인자가 원본을 release. 고칠 곳은 sema(callee를 retain하거나 별칭 오류로 거부). 재현 `repro/n76_callee_union_replaced.cy` | 닫힘 | 실행 확인(`repro/n76_callee_union_replaced.cy`: `6`, 종료 0. rs13 · dbg13) · 회귀 시험 확인(`functions/call_callee_replaced_by_arg.cy`) |
| N-77(2026-12-15, MIR extern 조각 리뷰) | (닫힘 2026-12-20: 호스트 호출 뒤 `stack` · fp를 오프셋으로 다시 읽음(`vm.c` `CALL_HOST`, `thread.zig` 호스트 갈래 셋), C 연결 코드가 결과 칸을 호출 뒤에 구함(`cgen.genWriteRet`), `callFunc2` 프레임(`ret_flag`)의 호출자는 호스트 프레임(`FrameInfo.prev_context`). Fable 리뷰로 trampoline(`ffi_tramp.callSlot`)의 같은 결함과 콜백 진입 `CHK_STK`의 'Stack overflow.' 귀속(`stack_panic`)도. 시험 `ffi/ffi.cy` 끝. 남은 제약: C가 콜백을 가로질러 쥔 VM 지역 포인터) extern 콜백 안에서 VM 스택이 자라면 죽는다: `test_callback(1, 100000, grow_cb)`(`grow_cb`가 깊이 재귀). 'incorrect alignment' · 'integer does not fit in destination type' · segfault(빌드마다 다름). 트리 · MIR 두 경로 같음 발견 당시: panic · 'Segmentation fault' | 메모리 손상 | 스택이 옮겨진 뒤 바깥 VM 루프 · 호스트 호출 갈래가 옛 fp를, C 연결 코드가 미리 구한 결과 칸을 씀. 프레임 걷기는 `callFunc2` 프레임의 반환 pc(C 스택 위 `end`)로 함수 메타데이터를 찾음. 재현 `repro/n77_extern_callback_stack_grow.cy` | 닫힘 | 실행 확인(`repro/n77_extern_callback_stack_grow.cy`를 `src0513` 루트에서: `101` · `100001`, 종료 0. rs13 · dbg13) · 회귀 시험 확인(`ffi/ffi.cy`) |
| N-78(같은 리뷰) | (닫힘 2026-12-20: 622de9d4가 본문 있는 extern 함수의 직접 호출을 Cyber 몸체로 바로 부른다. 저장소 루트에서 재현이 `4`) 본문이 있는 `#[extern]` 함수를 Cyber에서 바로 부르면 메시지 없이 'error: EvalError'로 끝난다: `print(add_callback(3, 1))`. 함수 포인터로 부르거나 C 쪽 콜백으로는 정상 발견 당시: 'error: EvalError' | 진단 없는 실패 | 원인 미조사. 재현 `repro/n78_extern_with_body_direct_call.cy` | 닫힘 | 실행 확인(`repro/n78_extern_with_body_direct_call.cy`를 `src0513` 루트에서: `4`, 종료 0. rs13 · dbg13) |
| N-79(2026-12-15, MIR 전역 조각 리뷰) | (2026-12-22 고침: 대입은 키, 우변, 자리 순서. 전역만이 아니라 옵션 · 원소 · 지역 리스트(`xs[0].v = grow(&&xs)`)와 builtin 호출의 수신자(`R.s + f()`)도 같은 구멍이었다. `sema_assign.StorePlace` · `sema_alias.holdArgPlace`, `project_eval_order.md` "모든 대입으로 넓힘", 시험 `memory/store_place_after_right.cy`) `^T` 전역의 필드에 쓰는 우변이 그 전역을 바꾸면 해제된 객체에 쓴다: `R.v = newq()`(`newq`가 `R = ^N{v=200}`) 뒤 `R.v`는 200. 트리 · MIR 두 경로 같음. 전역에 대한 빌림 검사가 없는 것이 뿌리(`&S` 빌림이 살아 있는 동안 전역에 써도 받는다) 발견 당시: 해제된 객체에 씀 | use-after-free | 받는 쪽 포인터를 우변 전에 읽고 retain하지 않는다. 고칠 곳은 sema(전역을 거친 자리의 포인터를 붙잡거나 우변 뒤에 읽기). | 닫힘 | 실행 확인(`ex/10n/n79_global_ref_field.cy`: `R.v`가 `5`(새 객체에 씀), `xs[0].v`가 `77`. rs13 · dbg13 같음) · 회귀 시험 확인(`memory/store_place_after_right.cy`) |
| N-80(같은 리뷰) | (열림, 0.5.13 재실행: 'zzza3') `str` 전역 `+`의 왼쪽이 오른쪽 호출 뒤에 읽힌다: `Name = Name + cat(Name, rename())`(`rename`이 `Name = 'zzz'`)가 'zzza3'. `int` 전역은 왼쪽을 먼저 읽는다. 트리 · MIR 두 경로 같음 발견 당시(옛 표의 두 칸 그대로, 기대 / 관찰로 보임): 'aa3' / 'zzza3' | 평가 순서(조용한 오답) | `str` `+`의 왼쪽이 주소(`&Name`)로 넘어가는 것으로 보임. 재현 `repro/n80_str_global_plus_order.cy` | 열림 | 실행 확인(`repro/n80_str_global_plus_order.cy`: 'zzza3'. rs13 · dbg13 같음) |
| N-81(2026-12-15, MIR `void` 조각 리뷰) | (열림, 0.5.13 재실행: 'bac', 취소 쪽 `StrBuffer` 누수) `void` 호출 인자가 뒤 인자보다 늦게 실행된다: `take(note('a'), noteS('b'), noteI('c', 1))`의 기록이 'bac'. 같은 까닭으로 `void` 인자 안에서 suspend한 fiber를 취소하면 이미 만든 뒤 인자가 새어 'Reference cycle ... `StrBuffer` x1'. 트리 · MIR 두 경로 같음 발견 당시(옛 표의 두 칸 그대로, 기대 / 관찰로 보임): 'abc' / 'bac' | 평가 순서(조용한 오답) · 누수 | `sema_move.seqPushEntry`가 `void` · `never` 피연산자를 pending에 넣지 않아, `seqFlush`가 managed 임시만 `_seq` 지역으로 끌어올린다. 재현 `repro/n81_void_arg_order.cy`, `repro/n81_void_arg_cancel_leak.cy` | 열림 | 실행 확인(`repro/n81_void_arg_order.cy`: `31` · 'bac'. `repro/n81_void_arg_cancel_leak.cy`: `0` · `1` 뒤 'Reference cycle: 1 heap object … `StrBuffer` x1', 종료 1. rs13 · dbg13 같음) |
| N-82(같은 리뷰) | (2026-12-16 고침: `bc_emit.prepareSym`이 크기 0 전역에도 8바이트를 잡음. 시험 `vars/global_empty.cy`) `void` 전역(`global GV void = tick()`)이 컴파일러 panic 'integer does not fit in destination type'. 트리 · MIR 두 경로 같음 발견 당시(옛 표의 두 칸 그대로, 기대 / 관찰로 보임): 실행 / 134 | 컴파일러 결함(crash) | 크기 0 전역의 `value.ptr`가 `bc_emit.finishAll`의 `.global` 재배치 `u48`에 들어가지 않는다. 재현 `repro/n82_void_global.cy` | 닫힘 | 실행 확인(`repro/n82_void_global.cy`: `1`, 종료 0) · 회귀 시험 확인(`vars/global_empty.cy`) |
| N-83(2026-12-16, MIR 람다 조각 리뷰) | (열림, 0.5.13 재실행: `funcptr_t` 누수) pinned 클로저(빌림이나 다른 클로저를 캡처)가 함수 포인터 지역의 사본도 가지면 그 `^fn` 상자가 샌다: 'Reference cycle: 1 heap object ... `funcptr_t` x1'. pinned가 아닌 클로저는 새지 않는다. 트리 · MIR 두 경로 같음 발견 당시(옛 표의 두 칸 그대로, 기대 / 관찰로 보임): 11 / 11 뒤 panic | 누수 | pinned 클로저의 소유 사본은 `heap.release`로 풀리는데(`builtins/core.zig` 1597행 근처), 일반 소멸자(`heap_value.zig`의 `.func_ptr => {}`)가 상자를 해제하지 않는 것으로 보임. 재현 `repro/n83_pinned_funcptr_copy_leak.cy` | 열림 | 실행 확인(`repro/n83_pinned_funcptr_copy_leak.cy`: `11` 뒤 'Reference cycle: 1 heap object … `funcptr_t` x1', 종료 1. rs13 · dbg13 같음) |
| N-84(같은 리뷰) | (닫힘 2026-12-20: N-119의 `sema_borrow.holdRefTarget`, 재현은 이제 `2` · `2`) 람다 안에서 캡처한 `^T`의 필드를 `&&`로 빌리면(`swp(&&s.a)`) 'Expected parent local.'. 람다 밖의 같은 식은 된다. 두 경로 같음(sema) 발견 당시(옛 표의 두 칸 그대로, 기대 / 관찰로 보임): 3 · 3 / CompileError | 컴파일러 결함(거부) | 캡처한 값에 부모 지역이 없는데 `&&` 빌림 기록이 부모 지역을 찾는다. 재현 `repro/n84_captured_field_ex_borrow.cy` | 닫힘 | 실행 확인(`repro/n84_captured_field_ex_borrow.cy`: `2` · `2`, 종료 0. rs13 · dbg13) |
| N-85(같은 리뷰) | (닫힘 2026-12-19) 캡처한 `^T` 변수 자체의 주소(`rdpp(&n)`)는 'TODO: captured', 그 변수에 대입(`n = ^5`)은 'error.Unsupported'. 내부 문구라 사용자가 무엇을 바꿔야 할지 모른다. 두 경로 같음 발견 당시(옛 표의 두 칸 그대로, 기대 / 관찰로 보임): 사용자 문구의 오류 또는 실행 / 내부 문구 | 미구현 · 오류 문구 | `setCaptured`는 `bc_gen.gen_set_captured`의 `Cstr.toCaptured`를 `selectReg`가 받지 않는다. 대입을 막을지(사본 캡처처럼 컴파일 오류) 지원할지 정해야 한다. MIR은 이 람다를 트리 경로로 넘긴다. 고침: 값 캡처처럼 막는다. 람다는 참조 · 빌림의 사본을 가지므로 대입(`sema_assign.checkConstPart`)과 써 넣은 `&n` · 모든 `&&n` · `*n`(`sema_move.checkSharedCaptureBorrow`)이 sema 오류, `setCaptured` IR · `Cstr.captured` 삭제. 자리가 필요한 읽기(`switch n:`, `&OpaqueFunc` 인자에 넘긴 잡은 `Func`)는 사본 임시 지역으로 읽는다(`semaEnsureAddressable`). 리뷰가 찾은 회귀(필드 기본값 람다가 같은 이름 전역에 대입하면 오류)는 `parentLocalToCapture`로 `lookupIdent2`와 맞춰 고침(`isCopyCapture`의 같은 기존 결함도). 시험 `functions/closure_ref_assign_error` · `closure_borrow_assign_error` · `closure_ref_borrow_error` · `closure_ref_shared_change` · `closure_default_global_assign` | 닫힘 | 실행 확인(`ex/10n/n85_captured_ref.cy`: 'Cannot borrow `n` itself in the lambda: it is the lambda's own copy of the reference. …', `n85_captured_assign.cy`: 'Cannot assign to `n` in the lambda. …') · 회귀 시험 확인(`functions/closure_ref_borrow_error.cy` · `closure_ref_assign_error.cy` · `closure_ref_shared_change.cy`를 직접 돌림) |
| N-86(2026-12-16, MIR trait 조각 중) | (2026-12-16 고침: `bc_emit.mark_stack_ptr_bytes` · `may_hold_stack_ptr`가 `borrow_trait`의 두 번째 레지스터를 표시, MIR 호출 지점은 `setSiteLayout`의 `trait_obj`) 스택 값을 빌린 trait 객체(`var s &Dyn[Shape] = &sq`)를 쥔 채 스택이 옮겨지면 수신자가 해제된 스택을 가리킨다: 'Integer overflow' 또는 'write after free'. 트리 · MIR 두 경로 같음 발견 당시(옛 표의 두 칸 그대로, 기대 / 관찰로 보임): 실행 / 'write after free' | 메모리 안전(UAF) | 프레임 포인터 배치가 `&T`(`is_stack_ptr`)만 보고 trait 객체 `{vtable, 수신자}`의 수신자를 표시하지 않았다. 시험 `functions/trait_borrow_stack_grow.cy` | 닫힘 | 실행 확인(시험 `functions/trait_borrow_stack_grow.cy`를 rs13 · dbg13으로 직접 돌려 종료 0) · 회귀 시험 확인 |
| N-87(2026-12-16, MIR trait 조각 리뷰) | (2026-12-16 고침: `sema_call.holdCallee`가 `^Dyn[T]` 수신자와 함수 값(`Func`) callee의 사본을 쥠. `^T` · `&&T` · 전역을 거치는 자리는 인자 전에, 값 지역은 인자가 그 지역을 빌렸을 때만, 공유 빌림 뒤(`less.*`)는 쥐지 않음. 같은 구멍이던 `h.f(rf(h))`(함수 값 필드를 인자가 바꿈, segfault)도 고침. Fable 리뷰로 더 고침: `^T` 필드를 지역 루트로 잘못 분류해 별칭 · 전역으로 바꾸면 남던 것(`calleeRoot`가 `.field`의 rec 타입을 봄), 인자 전 `&&` 빌림(`localMayChange`가 `active_borrows`도 봄), 인자 0개 호출과 연산자 경로(`semaCallFuncSymRec2`)의 바뀔 수 있는 자리. 시험 `functions/call_callee_replaced_by_arg.cy`) trait 호출의 인자가 수신자를 쥔 자리를 바꾸면 해제된 객체로 메서드가 돈다: `h.s.grow(replace(h))`(`replace`가 `h.s = mk(50)`으로 옛 `^Dyn[Shape]`의 마지막 참조를 놓음)가 'sq1 grows' 대신 ' grows'. `^H` · `&&H` 둘 다. 트리 · MIR 두 경로 같음. trait가 아닌 `^Square` 필드 수신자는 안전 발견 당시(옛 표의 두 칸 그대로, 기대 / 관찰로 보임): 실행 / 조용한 오답 | 메모리 안전(UAF) | trait 객체를 인자보다 먼저 임시로 복사하지만 참조를 잡지 않는다(`bc_gen.gen_call_trait`, MIR은 `lowerArgs`의 임시). | 닫힘 | 실행 확인(시험 `functions/call_callee_replaced_by_arg.cy`를 rs13 · dbg13으로 직접 돌려 종료 0) · 회귀 시험 확인. 행의 `h.s.grow(replace(h))`를 그대로 옮긴 재현은 만들지 못함 |
| N-88(2026-12-16, MIR cunion 조각 리뷰) | (2026-12-16 고침: `sema_access`의 cunion case가 받는 쪽이 자리일 때만 `addressable`, 구조체 `semaField`와 같음. 같이 임시 값의 필드 · case 대입을 'Cannot assign to a field of a temporary value. ...'로 거절, `+=`가 쓰기를 조용히 버리던 것 포함. Fable 리뷰로 더 고침: 한 단계 깊은 `mk().i.a += 3`(`isHeldOperand`가 값 안 `.field` 사슬을 따라감), 임시 값 안 배열의 원소 대입 `mku().v[1] = 5`('Cannot assign to an element of a temporary value. ...', N-88 고침 뒤 TODO 대신 조용히 통과하던 것). 남음: 값 배열 결과의 원소 필드 `two()[0].a = 3`은 여전히 조용히 통과(`@index_addr` 호출 결과의 deref라 자리로 보임). 시험 `types/cunion_call_case.cy`, `types/assign_temp_*_field_error.cy`) 호출 결과의 `cunion` case를 인덱싱하면(`mku().v[1]`, `print(mkw(-1).h)`) 트리 경로만 'CompileError: TODO'. 같은 꼴의 struct(`mk().v[1]`)는 된다. `-Dmir`로 내려간 함수는 옳은 값(`2`) 발견 당시(옛 표의 두 칸 그대로, 기대 / 관찰로 보임): 컴파일 / 'TODO' | 컴파일러 결함(내부 문구) | `bc_gen.genAddressOf2`의 `.call` 갈래가 호출 결과를 임시에 받고 주소를 내지 않는다. cunion case 접근에서만 호출 결과가 그 길로 간다(sema 쪽 원인 미확인). | 부분 | 실행 확인(`ex/10n/n88_cunion_call_case.cy`: `2` · `-1`. `n88_temp_field_assign.cy`: 'Cannot assign to a field of a temporary value. Assign the value to a variable first.'. 남은 꼴 `repro/n88_array_elem_field_assign.cy`의 `two()[0].a = 3`은 여전히 오류 없이 통과) · 회귀 시험 확인(`types/cunion_call_case.cy`, `types/assign_temp_*_error.cy` 넷) |
| N-89(2026-12-16, MIR cunion 조각 리뷰) | (2026-12-16 고침: `mark_stack_ptr_bytes` · `may_hold_stack_ptr`의 `c_union` 갈래가 모든 case의 포인터 자리를 조건 없이 표시. 보정은 값이 옮겨진 범위 안일 때만이라 정수 case도 그 범위의 값만 바뀜. 시험 `types/cunion_stack_grow.cy`) `cunion` case에 스택 주소를 담은 채(`R.p(&x)`, `Ptr[int]` case) 스택이 옮겨지면 낡은 스택을 읽는다: 42 대신 0x5555…. 같은 포인터를 cstruct 필드나 지역에 두면 옳다. 트리 · MIR 두 경로 같음 발견 당시(옛 표의 두 칸 그대로, 기대 / 관찰로 보임): 거절 또는 실행 / 조용한 오답 | 메모리 안전(UAF) | `bc_emit.mark_stack_ptr_bytes` · `may_hold_stack_ptr`에 `c_union` 갈래가 없다(MIR `setSiteLayout`도 같은 함수). 활성 case를 모르므로 보수적 표시는 정수 case를 잘못 옮길 수 있다. 스택 주소 저장을 sema에서 거절하는 편이 단순. | 닫힘 | 실행 확인(시험 `types/cunion_stack_grow.cy`를 rs13 · dbg13으로 직접 돌려 종료 0) · 회귀 시험 확인 |
| N-90(2026-12-16, MIR never 대입 리뷰) | (2026-12-16 고침: `sema_expr`의 `if_expr`가 결과 지역을 `!else`처럼 `.dead`로 두고 읽을 때만 살림) `if` 식의 결과 임시가 갈래를 도는 동안 살아 있어, 갈래의 조기 반환(`x := if (c) mk(6) else bad()!`)이나 갈래 안 cancel이 쓰지 않은 결과를 해제했다: 'attempt to use null value' · 'double free'. 트리 · MIR 두 경로 같음 발견 당시(옛 표의 두 칸 그대로, 기대 / 관찰로 보임): 실행 / crash | 메모리 안전 | 시험 `memory/if_expr_result_early_return.cy` | 닫힘 | 실행 확인(`ex/10n/n90_if_expr_early_return.cy`: 'drop 6' · `6` · `-1`, 종료 0. rs13 · dbg13) · 회귀 시험 확인(`memory/if_expr_result_early_return.cy`) |
| N-91(2026-12-16, MIR never 대입 리뷰) | (2026-12-16 고침: `sema_expr.takeHiddenResult`가 갈래 결과의 읽기를 이동으로 표시해 `sema_move.seqPush`가 대기 피연산자로 잡음, `sema_alias`의 `_res`와 같음. Fable 리뷰로 더 고침: 이동 표시를 관리 타입만 하고, 잡을 때 `_seq`를 새로 두지 않고 그 숨은 지역을 다시 살림(`sema_move.seqHold`). 한 식의 갈래 결과가 120개 남짓에서 지역 한도에 걸리던 회귀. 시험 `memory/branch_results_many.cy`) 구조체 리터럴 필드의 `!else` 결과가 뒤 필드의 `suspend`에서 cancel되면 샌다: `W{b=rget(3) !else panic('x'), n=susp()}`가 'Reference cycle: ... `Res` x1'. `b=bget(1)` 직접 호출은 정상, `!else bget(9)`도 샌다. 트리 · MIR 두 경로 같음. 발견 당시: 누수 panic | 메모리 누수 | 갈래 결과 지역(`_temp`)을 읽은 뒤 `.dead`로 두면서 읽기를 이동으로 표시하지 않아, 대기 피연산자가 약한 항목(`weak`)이 되어 hold · cancel pad에서 빠졌다. `?else` · `if` 식 · `or` 등 같은 꼴 9곳. 시험 `concurrency/fiber_cancel_init_branch_result.cy` | 닫힘 | 실행 확인(회귀 시험 `src/test/concurrency/fiber_cancel_init_branch_result.cy`를 rs13 · dbg13로 직접 실행, 통과. `memory/branch_results_many.cy`는 rs13 통과, dbg13은 40초 안에 끝나지 않음) · 회귀 시험 확인(두 파일) |
| N-92(2026-12-16, N-91 고치는 중) | (2026-12-16 고침: `bc_gen.gen_lift`가 상자를 필드 계산 뒤 만듦, `gen_init_to`의 `new_box`) `^T{...}`의 필드 호출에서 fiber가 cancel되면 먼저 만든 상자가 샜다(`^Res{id=susp()}`). 트리 경로만, MIR은 피연산자를 먼저 계산해 정상. 발견 당시: 누수 panic | 메모리 누수 | 상자 레지스터는 cancel pad가 모른다. 시험 `concurrency/fiber_cancel_init_branch_result.cy` | 닫힘 | 실행 확인(같은 시험의 `^Res{id=susp() + 8}` 갈래, rs13 · dbg13 통과) · 회귀 시험 확인(`src/test/concurrency/fiber_cancel_init_branch_result.cy`). 트리 경로(`bc_gen.zig`)는 0.5.13에 없다 |
| N-93(2026-12-16, MIR 열다섯 번째 조각 리뷰) | (2026-12-16 고침: `cte.evalSignedLiteral`의 `EvalInt`가 음수 리터럴을 `i64`로 읽고, `sema_switch.semaCaseCond`가 범위 끝값이 제어 타입에 맞는지 봄(`rangeBoundFits`). `r64`는 끝값을 `r64`로 평가하고 부호 없이 비교(리뷰가 찾은 회귀: 음수 리터럴 파싱을 고치자 `r64`의 `case -5..5`가 조용히 통과). 시험 `control_flow/switch_range_negative.cy` · `switch_range_bound_fit_error.cy`) 범위 case가 음수로 시작하면(`case -5..5`) 'Integer literal does not fit the target type.'로 컴파일되지 않았다. 좁은 정수 `switch`의 범위 끝값이 타입을 넘으면(`i8`의 `case 6..1000`) 비교 때 왼쪽 폭으로 잘려 `6..-24`로 맞았다. 트리 · MIR 두 경로 같음. 발견 당시: 컴파일 오류 · 잘못된 갈래 | 컴파일러 결함 · 조용한 오동작 | 음수 리터럴은 `u64`로 파싱해 넘침. 범위 끝값은 `EvalInt`로 평가하고 타입 검사 없이 `bc_gen.genCompare`가 폭을 자름 | 닫힘 | 실행 확인(`src/test/control_flow/switch_range_negative.cy` rs13 · dbg13 통과, `switch_range_bound_fit_error.cy`는 'Range end `1000` does not fit `i8`.') · 회귀 시험 확인(두 파일) |
| N-94(2026-12-17, MIR 제너레이터 조각 리뷰) | (2026-12-17 고침: `bc_emit.callRetSlotType`가 반환 타입이 `^Generator[...]`면 `?T` 크기까지 반환 칸을 잡음. 트리 `gen_call` · `gen_call_ptr` · `gen_call_union` · `gen_call_trait`과 MIR `genCall`이 씀. 시험 `concurrency/generator_values.cy`) 제너레이터 함수를 함수 값으로 부르면 프레임이 호출자의 지역을 덮었다: 'Retaining untracked heap object' abort, 'Generator is already running.'. `?T`가 1 레지스터인 제너레이터는 정상. 트리 · MIR 두 경로 같음. 발견 당시: crash | 메모리 안전 | 제너레이터 몸체의 `chk_stk`는 반환 칸을 max(포인터, `?T`)로 잡는데(`emit.pushFuncBlockCommon`), 직접 호출만 그만큼 예약하고 간접 호출은 `sig.ret`(1 레지스터)만 예약했다 | 닫힘 | 실행 확인(`src/test/concurrency/generator_values.cy` rs13 · dbg13 통과) · 회귀 시험 확인(같은 파일) |
| N-95(2026-12-17, MIR `[..N]T` 조각) | (2026-12-17 고침: `bc_emit.mark_stack_ptr_bytes` · `may_hold_stack_ptr`가 `partial_vector`의 원소(8부터)를 표시. 시험 `types/partial_vector_stack_grow.cy`) 지역의 borrow를 담은 `[..N]&T`가 깊은 호출로 스택이 옮겨진 뒤 옛 스택을 읽었다: 42 대신 `6148914691236517205`, 'Integer overflow'. 트리 · MIR 두 경로 같음. 발견 당시: 해제된 스택 읽기 | 메모리 안전 | 스택 이동 때 고칠 자리를 표시하는 두 함수가 `[N]T`만 보고 `[..N]T`를 건너뛰었다 | 닫힘 | 실행 확인(`src/test/types/partial_vector_stack_grow.cy` rs13 · dbg13 통과) · 회귀 시험 확인(같은 파일) |
| N-96(2026-12-17, MIR 인라인 조각 리뷰) | (2026-12-20 트리 경로를 지움(M5). 0.5.13 실행 결과: MIR 경로는 위치와 이름이 callee의 것으로 맞지만, 인라인이 두 겹이면 중간 프레임(`outer`)이 trace에 없다. ReleaseSafe에서는 pad 안 `@deinit`의 panic 자체가 'unexpected 4'가 된다(N-143)) 인라인된 몸체 안에서 멈춘 fiber를 cancel할 때 그 몸체의 pad 안(`@deinit`)에서 panic하면 트레이스가 `12:1 outer:` 한 줄로 뭉개진다: 위치는 callee의 것인데 이름은 바깥 함수, 중간 인라인 프레임이 없음.. 원래 재현 `d1.cy`는 남아 있지 않아 `repro/n96_inline_pad_panic_trace.cy`로 다시 만들었다. 발견 당시: 잘못된 트레이스 | 진단 | `bc_gen.gen_cancel_pads`가 pad를 몸체 뒤에서 `inline_ctx` 없이 생성해 pad 코드가 `inline_sites` 구간 밖에 놓이고 디버그 심볼의 프레임이 `cur_proc.id`가 된다. MIR은 pad 문장에도 inline site를 달아 펼친다 | 부분 | 실행 확인(`repro/n96_inline_pad_panic_trace.cy`. dbg13 · trace13: `R.@deinit` → `@destruct[R]` → `7:1 inner` → `14:9 run` → …, `12:12 outer` 없음. 한 겹 인라인 `ex/10n/n96_single_inline.cy`는 `inner` → `run`으로 옳음. rs13 · rshead · rs10: `unexpected 4`, 종료 1) |
| N-97(2026-12-17, MIR 호출 칸 배치 리뷰) | (2026-12-17 고침: `emit.pushFuncBlockCommon`이 반환 칸을 `callRetSlotType`으로 잡음. 시험 `concurrency/generator_returned_by_func.cy`) 제너레이터를 돌려주는 일반 함수(`fn make() -> ^Generator[...]`)를 부르면 호출자가 결과를 엉뚱한 레지스터에서 읽었다: 'Retaining untracked heap object' abort(Debug), 'Segmentation fault'(ReleaseSafe). 스택에 남은 값 덕에 우연히 통과하기도 함. 트리 · MIR 두 경로 같음. 발견 당시: crash | 메모리 안전 | N-94 고침 뒤 호출자는 반환 타입이 `^Generator`면 반환 칸을 `?T` 크기로 잡는데, callee는 `func.info.generator`일 때만 넓혀 `base - 1`에 썼고 호출자는 `base - 2`에서 읽었다 | 닫힘 | 실행 확인(`src/test/concurrency/generator_returned_by_func.cy` rs13 · dbg13 통과) · 회귀 시험 확인(같은 파일) |
| N-98(2026-12-17, MIR 호출 칸 배치 리뷰) | (닫힘 2026-12-20: 트리 경로를 지움(M5). MIR은 주소가 잡힌 목적지를 반환 칸에 두지 않음, 시험 `functions/call_dest_address.cy`는 이제 모든 빌드) `s = f(&s)`에서 `f`가 결과를 만든 뒤 도는 코드(지역의 `@deinit`)가 포인터로 `s`를 바꾸면 그 쓰기가 결과에 섞인다: `S{a=8, b=9}` 대신 `100 9`. 재현 `/private/tmp/claude-501/s/170231659952/scratchpad/review_frame/t/a7.cy`. 발견 당시: 잘못된 값 | 조용한 오동작 | `emit.beginCall`이 목적지 지역이 프레임 맨 위면 그 레지스터를 반환 칸으로 쓴다(`vm.c` `CHK_STK`의 'a = foo(&a)' 주석). 지역의 주소가 잡혔는지 보지 않는다 | 닫힘 | 실행 확인(`src/test/functions/call_dest_address.cy` rs13 · dbg13 통과) · 회귀 시험 확인(같은 파일). 원래 재현 `a7.cy`는 남아 있지 않다 |
| N-99(2026-12-18, MIR wasm32 덮기) | (2026-12-18 고침: `bc_emit.pushCmp`의 포인터 · 함수 포인터 · enum 갈래가 8바이트 미만이면 양쪽을 `zext`, `bc_emit.push_is_zero`가 8바이트 미만 값을 넓혀 검사, VM `UnwrapNZ` · `ReleaseOpt`가 `uintptr_t`로 봄, `@unsafeCast(int, p)`가 모든 포인터를 `zext`. 드러낸 시험 `memory/move_scope.cy`(wasm MIR)) wasm32에서 4바이트 포인터의 `==` · `!=` · none 검사 · `.?`가 레지스터 위 절반까지 비교했다. 호스트 함수가 돌려준 포인터(`@scope_first`)의 위 절반에 앞선 값이 남아 `child != none`이 참이 되어, `scope`를 떠날 때 없는 fiber를 취소하다 'cast causes pointer to be null'(Debug)이나 'Reference cycle: ... `ScopeState` x1'(ReleaseSafe). 트리 · MIR 두 경로 같음(MIR이 프레임을 다르게 놓아 드러남). 발견 당시: 잘못된 분기 · crash | 조용한 오동작 · crash | 4바이트 값은 레지스터 아래 절반만 쓰는 규칙(dev-notes 구현 함정 wasm32)인데 `cmp` · `is_zero` · `UnwrapNZ`는 64비트 전체를 본다. `R32`의 비교만 `zext`했다 | 닫힘 | 코드 판독(`src/bc_emit.zig` `pushCmp`의 `push_zext` 갈래 545 ~ 576줄, `push_zext` 1497줄) · 회귀 시험 확인(`src/test/memory/move_scope.cy`, 네이티브 rs13 · dbg13로는 통과). wasm32 빌드로는 다시 돌리지 않았다 |
| N-100(2026-12-19, MIR M4 롤백 리뷰) | (닫힘 2026-12-20: `growStackPrecise`가 base 없는 fiber 뿌리 프레임의 base를 ret 칸 위로 셈) 큰 구조체(`[8000]int` 필드)를 인자로 받는 fiber 진입 함수를 `resume`하면 VM이 'attempt to use null value'로 죽는다(`thread.zig` `growStackPrecise`의 `frame.base.?`). 트리 · MIR · `-Dno-inline` 모두 같다. 재현: `fn fib_body(a Big): suspend; ...`, `fiber fib_body(mk(3))`의 첫 `resume`. 발견 당시: crash | crash | 시작 전 fiber의 스택을 키울 때 프레임의 `base`가 없다고 봄(원인 미조사) | 닫힘 | 실행 확인(`ex/10n/n100_fiber_big_arg.cy`: rs13 · dbg13 모두 `3` · `done`) |
| N-101(2026-12-19, MIR M4b 감사) | (닫힘, 2026-12-22: 선언 자리에서 '... has no size. It can not be the type of a parameter. ...', `sema_type.requireValueType`. trait 반환 타입과 `&&Shape`의 같은 panic도 닫음) `Dyn[T]`를 값으로 쓰는 파라미터 · 반환 · 지역 · 전역 타입이 sema를 지나 컴파일러가 'TODO: Dyn'(`sema_local.zig`) 또는 'TODO: .dyn_trait size'(`types.zig`)로 panic한다. 재현 `fn f(s Dyn[Shape]) -> int`. 트리 · MIR 두 경로 같음(코드 생성 전). 발견 당시: 컴파일러 crash | 컴파일러 결함 | 시그니처 검사가 크기를 요구하지 않는다(`requireSize`) | 닫힘 | 실행 확인(`ex/10n/n101_dyn_value_param.cy`: 'The type `Dyn[Shape]` has no size. It can not be the type of a parameter. Use a reference `^Dyn[Shape]` or a borrow `&Dyn[Shape]`.') |
| N-102(2026-12-19, MIR M4b 감사) | (닫힘, 2026-12-22: 선언 자리에서 '`Any` is not the type of a value. ...', `Any`는 `has_size`도 거짓이라 필드 · 옵션 · 벡터에서도 오류) `fn f(x Any) -> int`를 `f(3)`로 부르면 컴파일러가 'Expected .generic_trait, found .generic.'(`sema_func.zig`)로 panic한다. 트리 · MIR 두 경로 같음. 발견 당시: 컴파일러 crash | 컴파일러 결함 |  | 닫힘 | 실행 확인(`ex/10n/n102_any_param.cy`: '`Any` is not the type of a value. It can not be the type of a parameter. …') |
| N-103(2026-12-19, MIR M4b 감사) | (2026-12-22 고침, 문구 둘은 남음: `sema_expr.checkNeverOperand`가 연산자의 피연산자를 검사, 변환 · `cunion` `==`의 문구는 `core.cy`, `if` 식의 `never` 가지와 `switch` 식의 첫 `never` 갈래는 다른 가지의 타입을 따름. 남은 것: `panic().?` · `panic()!`와 `g() !else 5`(`g`가 `!never`)의 문구. `switch` 대상이 `never`인 것은 이미 컴파일되고 실행 때 panic. 시험 `functions/never_operand_errors.cy` · `control_flow/if_expr_never.cy`) `never` 값이 맞지 않는 자리의 오류 문구가 내부 것이다: `float(panic())`은 'unsupported', `i32(panic())`은 'Unsupported: never', `s == panic()`(`str`)은 '`@eq` 인자' 오류, `panic() == 1`은 'Expected type `never`, got `int`.'. 구조체 안 `cunion` 필드의 `==`는 'Unsupported: U'(B5의 '`U` has no `==` operator.'와 다름). `switch`의 대상이 `never`면 트리 · MIR 모두 코드 생성에서 실패. 발견 당시: 나쁜 문구 | 진단 |  | 부분 | 실행 확인(`ex/10n/n103_a.cy` ~ `n103_f.cy`: `float(panic())` · `i32(panic())`은 'Can not convert `never` to `float`.' 꼴, `==`는 'This operand of `==` has the type `never`, which has no value. …'. 남은 것도 확인: `g() !else 5`는 'Expected type `never`, got `int`.', `panic('a').?`는 'Expected type instance of `Option`, found `never`.') · 회귀 시험 확인(`src/test/functions/never_operand_errors.cy` · `control_flow/if_expr_never.cy`, 직접 실행도 통과) |
| N-104(2026-12-20, M5 리뷰) | (닫힘 2026-12-20: 직접 호출은 `call`로 VM 몸체를 부름(`bc_emit.pushCall`), 트리 때부터) 몸체가 있는 `#[extern]` 함수를 Cyber에서 직접 부르면 깨진다: `fn main(): print(add(1, 2))`는 메시지 없는 'error: EvalError', 다른 꼴은 'integer does not fit in destination type'(`thread.zig` `getStackOffset`, 트리는 'NoDebugSym' panic), 몸체에 루프가 있으면 멈춤. C에서 콜백으로 부르는 것은 옳다(`ffi/ffi.cy`는 콜백만 시험). 재현 `/private/tmp/claude-501/s/808907766064/scratchpad/review_m5/t/z1.cy` · `x3.cy` · `x4.cy`(`review_m5/src`에서 실행). 발견 당시: 오류 · 멈춤 | 오동작 | 미조사. 직접 호출이 `call_host`(`rt_relocations`의 `.func`)로 C 트램펄린을 거쳐 VM에 다시 들어가는 길 의심 | 닫힘 | 실행 확인(`ex/10n/n104_extern_body_direct.cy`, 저장소 루트에서: rs13 · dbg13 모두 `3` · `45`) |
| N-105(같은 리뷰) | (닫힘 2026-12-20: `cgen.genExternToVmFunc`가 void 반환을 다룸, 트리 때부터) 반환이 `void`인 `#[extern]` 함수에 몸체가 있으면 TinyCC에 넘기는 C가 깨진다: '<string>:106: error: ';' expected (got "vbody")' 뒤 'Failed to compile c source.' panic. 재현 `review_m5/t/ext1.cy`의 `noret`. 발견 당시: panic | 오동작 | 트램펄린 C 생성이 void 반환을 다루지 않음(미조사) | 닫힘 | 실행 확인(`ex/10n/n105_extern_body_void.cy`: rs13 · dbg13 모두 `3`) |
| N-106(2026-12-20, N-104 리뷰) | (닫힘 2026-12-20: `core.call`이 extern 함수 포인터 타입의 `extern_is_called`를 세움) `#[extern]` 함수(몸체 유무 무관)를 `spawn` · `fiber` 진입점으로 쓰면 C 디스패치가 묶이지 않아 'integer does not fit in destination type'(`c.zig` `performRtRelocations`). 발견 당시: crash | crash | `@fiber_entry` · `@thread_entry`의 `@call`이 `semaCallPtr`를 거치지 않음 | 닫힘 | 실행 확인(`ex/10n/n106_extern_entry.cy`, `spawn testAdd(1, 2)`: rs13 · dbg13 모두 `3`) |
| N-107(같은 날, N-106을 고치다 찾음) | (닫힘 2026-12-20: `exec_auto`가 `cur_thread`를 되돌림) `spawn f().await()` 뒤 메인 스레드의 C 콜백(몸체 있는 extern)이 대부분 실행에서 C 연결 코드 안 segfault. `await`가 spawn 스레드를 기다리는 OS 스레드에서 직접 돌리면 `vmc.cur_thread`가 spawn 스레드로 남아 `host_ensure_thread`가 그 상태를 썼다. 발견 당시: crash | crash(경쟁) | `exec_auto`가 `cur_thread`를 설정만 함 | 닫힘 | 실행 확인(`ex/10n/n107_callback_after_spawn_await.cy`, `spawn` · `await` 뒤 콜백 50회: rs13 세 번과 dbg13 한 번 모두 `1425`). 경쟁이라 재현 안 됨이 증명은 아니다 |
| N-108(같은 날) | (닫힘 2026-12-20: 걷기는 N-77 수정으로 바름. `host_call_func`가 panic을 두 번 처리하던 것(fiber를 떠난 뒤 trace를 다시 기록)을 빼고 보고 뒤 종료 코드 1로 끝냄(`callFunc3(.., false)`로 실행해 한 번만 처리). 콜백 안의 중단(`error.Interrupted`)은 콜백이 resume한 fiber를 떠나(`exitFibersTo`) C에 0을 돌려주고, 바깥 VM은 `CALL_HOST`가 돌아오자마자 멈춤(시험 `cli.zig` 'A stop in a C callback ...'). 함수 포인터 dispatch의 trace 이름(`debug.compactToStackFrame`). panic 시험은 프로세스가 끝나 behavior 밖, 손 시험) C 콜백(몸체 있는 extern을 C가 부름) 안의 panic이 trace를 기록하다 'integer does not fit in destination type' · 'integer overflow'(`thread.zig` `allocContextTrace`의 `getStackOffset`)로 죽는다. 콜백 안의 `suspend`('Cannot suspend across a host call.')도 같다. C가 아니라 Cyber가 몸체 있는 extern을 함수 값으로 불러도(`fp := f; fp(x)`, 값으로 넘긴 `spawn` · `fiber` · `s.start` 진입점) 같은 C 진입점을 거쳐 같고, 깊은 재귀는 N-77로 죽는다(2026-12-20 Fable 리뷰). 재현 `fn bad(a, b int) -> int: panic('x')`를 `test_callback(1, 2, bad)`로. 발견 당시: crash | crash | 호스트 프레임(`callFunc2`)을 가로지르는 되감기. `host_call_func`는 원래 panic을 치명 오류로 끝냄(ffi.cy 주석의 TODO) | 닫힘 | 실행 확인(`repro/n108_callback_panic.cy`, 저장소 루트에서: rs13 · dbg13 모두 'panic: x'와 `bad` → `<host>: test_callback` → `main` trace, 종료 1). 콜백 안 중단 시험은 `src/cli.zig`의 'A stop in a C callback …'(cli-test, 이번에 돌리지 않음) |
| N-109(2026-12-20, 예제 `parser_monad.cy` 작성 중) | (닫힘 2026-12-20: 상자는 안 값의 타입 id로 표시하는데 `Func`는 함수 객체 자신의 표시라 겹쳤다. 이제 `Func`와 그것을 가리키는 참조(`^Func` · `^^Func` ...)의 상자는 제 참조 타입으로 표시하고(`types.boxMarkedByRef`, `mir_bc` lift) `@deinitObject[^Func]`가 안의 값을 푼다. `@destruct`의 `.ref` 갈래와 지역 해제(`sema_local.boxMark`)가 같은 규칙을 따른다. 지역 · 필드 · 리스트 · `Map` · 옵션 · 캡처 모두 같았다. 리뷰에서 `^^Func`가 `^Func`와 표시가 겹치는 회귀를 찾아 사슬 전체로 넓힘. Fable 리뷰가 `Object.downcast(^Func)`이 표시가 달라 늘 panic하는 회귀를 찾아 `downcast`도 표시 타입과 비교) `^`로 올린 `Func` 값이 풀리지 않는다: `var p F = \|x\| x > 1; g := ^p; print(g.*(3))`가 `true`를 찍고 끝에서 'Reference cycle: 1 heap object is still alive after the program ended: `Func` x1.'. 캡처도 다른 참조도 없어 순환이 아니다. 같은 값을 구조체에 담아 올리면(`^Box{f = p}`) 풀린다. 0.5.12 릴리스 바이너리(`build-599-c6c4e67`)에서 확인, 경로별 확인은 안 함. 발견 당시: `true` 뒤 'Reference cycle' panic | 누수 | N-83과 같은 자리로 보임(`heap_value.zig`의 함수 값 소멸자). 원인 미조사. 재현 `repro/n109_lifted_func_leak.cy` | 닫힘 | 실행 확인(`repro/n109_lifted_func_leak.cy`: rs13 · dbg13 모두 `true`, 종료 0) |
| N-110(같은 작성 중) | (닫힘 2026-12-20: 직접 캡처를 고침. `OpaqueFunc`가 아닌 `Func` 캡처는 `^T`처럼 retain해 pinned가 아님(`sema_local` 람다 분류). 예제의 우회를 걷어냄) `Func` 파라미터를 직접 캡처한 람다가 `OpaqueFunc`가 되어 돌려줄 수 없다: `fn wrap(pred F) -> F: return \|i\| !pred(i)`가 'Expected type `Func[fn(int) -> bool]`, got `OpaqueFunc[fn(int) -> bool]`.'. 같은 값을 구조체 필드에 담아 캡처하면(`b := Box{f = pred}`) `Func`로 남아 돈다. `project_closure_copy_capture.md` 5항(복사만 캡처한 람다는 `Func[F]`)과 어긋나고, 두 꼴의 결과가 다르다. 예제 `parser_monad.cy`가 구조체 `Fn[A, B]`로 우회한다. 발견 당시: CompileError | 의미 정의 · 일관성 | 다른 클로저 값을 캡처하면 pinned로 보는 규칙(N-83 재현 주석)이 구조체 안의 클로저에는 적용되지 않는다. 어느 쪽이 맞는지 결정 필요: 직접 캡처도 복사(`Func`)로 하거나, 구조체 안의 클로저도 pinned로 하거나. 재현 `repro/n110_func_capture_opaque.cy` | 닫힘 | 실행 확인(`repro/n110_func_capture_opaque.cy`: rs13 · dbg13 모두 `false` · `false`) |
| N-111(2026-12-20, N-109 · N-110 Fable 리뷰) | (닫힘 2026-12-20: `semaGeneratorPrologue`가 `isObjectLike()` 파라미터를 붙잡음, 시험 `concurrency/generator_func_param.cy`) `Func` 파라미터를 받는 `generator fn`이 함수 객체를 두 번 푼다: `generator fn g(f F) -> int: yield f(1)`을 `g(inc)`로 돌리면 Debug에서 `2` · `done` 뒤 'double free: ... freed: (Func) ... core `@freeObject(obj, 24)`'. 람다를 바로 넘기면(`g(\|x\| x + 1)`) 'Segmentation fault at address 0x0'(0.5.12도 같음). `^F` · `[]int` 파라미터는 괜찮다. 수정 전 `a7f00158`에서도 같다. 재현 `repro/n111_generator_func_param_double_free.cy`. 발견 당시: double free · segfault | 메모리 오류 | 보통 호출 규약은 객체 같은 파라미터(`^T` · `Func`)를 빌려주고 제너레이터는 끝에서 그것을 푸는데(`semaDestructLocal`), 프롤로그가 `isRefPointer()`만 retain했다 | 닫힘 | 실행 확인(`repro/n111_generator_func_param_double_free.cy`: rs13 · dbg13 모두 `2` · `done`, 종료 0) · 회귀 시험 확인(`src/test/concurrency/generator_func_param.cy`) |
| N-112(2026-12-20, N-104~N-107 Fable 리뷰) | (닫힘 2026-12-20: CAS가 실패하면 상태를 다시 읽음, `sync.zig` `RWLock` · `SeqLock`) 여러 스레드가 extern 함수 포인터를 얻다(`zGetExternFunc`의 `RWLock.read_lock`) 가끔 영영 멈춤. 실패한 `cmpxchgWeak`를 옛 상태로만 되풀이해 다른 reader가 오가면 맞을 일이 없었다. `write_lock`도 같음. 발견 당시: 멈춤 | 멈춤(경쟁) |  | 닫힘 | 코드 판독(`src/sync.zig` `SeqLock.write_lock` · `RWLock.read_lock` · `write_lock`: 루프마다 상태를 다시 읽고 `cmpxchgWeak`). 경쟁 재현은 시도하지 않았다 |
| N-113(같은 리뷰) | (닫힘 2026-12-20: 컴파일 오류로 막음, `sema_call.entrySig`) 몸체 있는 `#[extern]` 함수를 `spawn` · `fiber` 진입점으로 쓰면 N-106 뒤로 C 디스패치 → `host_call_func` 안에서 몸체가 돌아, 100단 재귀는 segfault, `suspend`는 'NoDebugSym', panic은 'integer overflow'(N-77 · N-108 경로). VM 몸체로 돌리려면 함수 포인터 값이 C 진입점이라 손이 커 막았다. 이름으로 쓴 진입점만 막힌다: 함수 값(`fp := f; spawn fp(x)`)과 `s.start(f, {..})`는 sema가 몸체 유무를 모르고, 함수 값으로 부르는 평범한 호출(`fp(x)`)도 같은 C 진입점을 거치므로 N-77 · N-108에 남는다(Fable 리뷰). 발견 당시: crash | crash |  | 닫힘 | 실행 확인(`ex/10n/n113_extern_body_entry.cy`: 'An extern function with a body can not be the entry of `spawn`. …') · 회귀 시험 확인(`src/test/ffi/extern_body_entry_error.cy`). 함수 값 진입점의 남은 경로(N-77 · N-108)는 그 행에서 |
| N-114(같은 리뷰) | (닫힘 2026-12-20: `core.start_thread`가 옮기기 전에 스택을 키움) `spawn`의 인자 · 결과가 새 스레드 스택(511칸)보다 크면 `@memcpy`가 끝을 넘겨 써 'resize of invalid memory' · segfault · 'cast causes pointer to be null'. N-100의 spawn 판. 발견 당시: crash | 메모리 오류 |  | 닫힘 | 실행 확인(`ex/10n/n114_spawn_big_arg.cy`, `[2000]int` 인자 · 결과: rs13 · dbg13 모두 `42`) |
| N-115(같은 리뷰) | (닫힘 2026-12-20: `declareType` 뒤에 다시 찾음) `cgen.genFuncForwardDecl`이 잡아 둔 심볼 표 포인터에 `declareType`이 표를 키운 뒤 씀: `?int`를 돌려주는 extern 몸체에서 끝에 'write after free'. 발견 당시: write after free | 메모리 오류 |  | 닫힘 | 실행 확인(`ex/10n/n115_extern_body_opt.cy`의 `?int` 몸체: rs13 · dbg13 모두 `1`, dbg13에 'write after free' 없음) |
| N-116(같은 리뷰) | (닫힘 2026-12-20: `.result` 선언이 `error` 타입도 선언) `!int`를 돌려주는 extern 몸체가 컴파일러 panic 'Missing csym: error'(`cgen.declareType`의 `.result`). 발견 당시: 컴파일러 panic | 컴파일러 결함 |  | 닫힘 | 실행 확인(같은 파일의 `!int` 몸체: rs13 · dbg13 모두 `2`) |
| N-117(2026-12-20, M5 Fable 리뷰) | (닫힘 2026-12-20: 호출 결과의 스칼라 필드는 작은 임시값으로 복사하고 결과를 그 자리에서 끝냄, `mir_lower.lowerOperand`. 직접 필드 읽기만 덮는다: `mko(i).?.x` · `mkr(i)!.x` · 관리 타입 · `mk(i).get()` · `mk(i).pad[i]`는 여전히 'too large'이고 0.5.12도 같다) M5 회귀: 한 문장의 큰 호출 결과 필드 읽기 여럿(`mk(0).x + ... + mk(8).x`, `[8000]int`)이 문장 끝까지 임시값을 잡아 'too large'. 트리 경로는 컴파일했다. 발견 당시: CompileError(기대 `36`) | 회귀 |  | 닫힘 | 실행 확인(`ex/10n/n117_big_result_fields.cy`: rs13 · dbg13 모두 `36`. 남은 꼴 `ex/10n/n117_leftover_opt.cy`의 `mko(i).?.x` 아홉 개는 'The function's locals and temporaries are too large. …') |
| N-118(같은 리뷰) | (닫힘 2026-12-20: `mir_lower.lowerStmt`가 `breakpoint`를 냄) IR `breakpoint` 문(`@breakpoint()`)을 MIR이 내리지 않아 쓰면 'Internal error'. 스크립트는 `checkIntrinsicUse`가 막아 닿지 않았다 | 컴파일러 결함(잠재) |  | 닫힘 | 코드 판독(`src/mir_lower.zig:291` `.breakpoint => try self.push(.breakpoint, node)`). 스크립트로는 닿지 않아 실행하지 않았다 |
| N-119(2026-12-20, N-85 Fable 리뷰) | (닫힘 2026-12-20: `sema_borrow.holdRefTarget`이 참조로 바로 읽는 필드도 숨은 지역으로) 람다가 잡은 `p ^P`의 `&&p.x`가 'Expected parent local.'. `&&p.*.x`는 됐다. 전역 `^P`의 `&&G.x`도 같았다. N-85 전부터. 발견 당시: CompileError(기대 `202`) | 컴파일러 결함(거절) |  | 닫힘 | 실행 확인(`ex/10n/n119_captured_ref_field_exborrow.cy`: rs13 · dbg13 모두 `202` · `101`) · 회귀 시험 확인(`src/test/functions/closure_ref_field_ex_borrow.cy`) |
| N-120(2026-12-20, `s.spawn` 시험 중) | (닫힘 2026-12-21: `undef`로 선언한 관리 타입 지역은 첫 대입 전까지 죽은 상태(`sema.Local.undef_init`, 이동된 지역과 같은 길). 첫 대입은 해제하지 않고, 값 없이 읽거나 바깥 블록에서 대입하면 컴파일 오류, `*x`는 값이 생긴 것으로 본다. 시험 `memory/undef_local*.cy`, `concurrency/spawn_undef_future.cy`) `var fut Future[T] = undef` 뒤 `fut = spawn f()`처럼 관리 값을 대입하면 대입이 정의되지 않은 옛 값을 해제한다. Debug에서 `heap.checkDoubleFree`의 'attempt to use null value'. `s.spawn` 전부터(HEAD에서 재현). 재현: `fn plain() -> int:` 안의 `var fut Future[Map[str, int]] = undef` · `fut = spawn build(3)`. 발견 당시: Debug panic | 컴파일러 결함 |  | 닫힘 | 실행 확인(`ex/10n/n120_undef_future.cy`: rs13 · dbg13 모두 `3`. `src/test/memory/undef_local.cy` · `concurrency/spawn_undef_future.cy` 통과, `undef_local_read_error.cy`는 '`s` has no value yet: it was declared with `undef` at 2:17. …') · 회귀 시험 확인(같은 파일들) |
| N-121(2026-12-21, `s.spawn` verify 중) | (닫힘 2026-12-21: 바인딩 `@new_buffer_undef`가 할당과 함께 길이를 쓴다. 원인은 `RawBuffer.@init` · `new_slice_buffer` · `@init_astr_undef` 등이 `@new_object_undef` 호출과 길이 대입을 따로 해서, 호스트 호출 직후의 정지(vm.c)가 길이 없는 버퍼를 sweep에 남긴 것. 회귀 시험 lib 'A stop right after a buffer is allocated frees the buffer with its length.') lib 시험 'cl_vm_interrupt stops a peg match without a failed match.'가 가끔(ReleaseSafe 30번에 2번) Bus error로 죽고, 시그널 처리기가 다시 fault를 내면 멈춘다. Debug 스택: `handleStop` → `handleInterrupt` → `thread.panic` → `freeHeapPages` → `destroyObject` → `Heap.freeBigObject` → `Allocator.free`에서 fault. interrupt가 peg 매칭 중 닿을 때 이미 풀린 큰 객체를 다시 푸는 것으로 보인다. `s.spawn` 전부터(HEAD worktree에서 재현). 발견 당시: Bus error · 멈춤 | 런타임 결함(경쟁) |  | 닫힘 | 회귀 시험 확인(`src/lib_test/limits.zig`의 'A stop right after a buffer is allocated frees the buffer with its length.', adade453 lib-test 214개 통과). 30번에 2번꼴이던 경쟁이라 따로 재현하지 않았다 |
| N-122(2026-12-21, 예제 `tree_size.cy` 리뷰) | (닫힘 2026-12-21: 조상 취소 체인 `FutureSyncState.parent`, 먼저 취소된 future의 `await`는 취소를 기다림, `project_scope_spawn.md` 끝 절, 시험 `concurrency/scope_spawn_cancel_deep.cy`) 깊게 중첩된 `s.spawn`(스레드 안의 scope가 다시 `s.spawn`)에서 바깥 scope의 deadline · 취소가 아래 단계에 늦게 닿는다. 취소 요청은 직계 자식 스레드의 상태(`FutureSyncState.cancel`)에만 쓰이고, 손자는 제 부모가 자기 scope의 `run`에서 그 요청을 보고 다시 취소할 때 받는다. 부모가 큐 작업을 돕거나 계산 중이면 그동안 아래가 계속 돈다. 재현: `review_tree/syn.cy`(depth 12 fan 2, `timeout(50ms)`가 전체 스캔과 같은 1.66s). 고칠 길: 자식 상태에 조상 상태를 이어 `cancelRequested()`가 조상 체인을 보게 한다. 발견 당시: 취소 지연 | 런타임 한계 |  | 닫힘 | 실행 확인(`src/test/concurrency/scope_spawn_cancel_deep.cy` 직접 실행: rs13 4.3초, dbg13 21.9초에 통과) · 회귀 시험 확인(같은 파일) |
| N-123(같은 작성 중) | (닫힘 2026-12-21: `for xs \|&&x\|`를 파서가 색인 반복으로 풀고 본문 처음에 `x := &&xs[i]`, 끝에 `_ = x`를 둔다(`ForRangeStmt.ex_iterable`, sema `checkExIterable`). 리스트 · 벡터의 복사 캡처 필드 대입은 컴파일 오류(`Local.elem_copy`). 시험 `control_flow/for_iter_ex_borrow.cy` 외 여덟) `for xs \|d\|: d.path = ...`가 복사본의 필드만 바꾸고 아무 오류 없이 지나간다(원소는 그대로). 원소를 고치며 도는 캡처(`\|&&d\|`)는 없어 'Expected a variable name in `\|x\|`.' 파싱 오류다. 예제는 `for 0..xs.len() \|i\|: xs[i].path = ...`로 썼다. 발견 당시: 조용한 오동작 | 언어 마찰 |  | 닫힘 | 실행 확인(`ex/10n/n123_for_copy_capture.cy`의 `\|&&d\|`: `a!b!`. `n123_for_copy_capture_error.cy`: '`d` is a copy of the element, and this changes only the copy. Write `\|&&d\|` to change the elements in place, or assign the copy to a new variable.') · 회귀 시험 확인(`src/test/control_flow/for_iter_ex_borrow.cy`) |
| N-124(2026-12-21, N-59 리뷰) | (0.5.13 뒤 고침, 2026-12-22 `f3dd45bc`: main panic · 중단은 `handleInterrupt`가 spawn 스레드를 멈춘 뒤 정리하므로 안전했다. 실제 구멍은 프로그램 끝의 순환 panic으로, `VM.checkCycles`가 스레드를 멈추지 않고 힙을 쓸고 `runCleanups`를 불렀다. 이제 먼저 `stopSpawnedThreads`를 부른다. future를 버렸을 때와 순환 안의 객체가 쥐고 있을 때 모두 크래시했다. `os_watch`도 같은 길로 닫힘(코드 근거, 수정 전 크래시는 재현 못 함). 시험 `concurrency/ref_cycle_live_thread.cy`) (처음 적은 추정) `Process`의 메서드(`procOp`)가 `procLookup`으로 받은 raw `*CmdProc`를 표 잠금 밖에서 쓰며 막힐 수 있다(`read_line` · `wait`). 그 사이 다른 스레드의 정리(main panic의 `runCleanups`)가 `procCleanup`으로 해제하면 use-after-free. N-60의 `Process` 판. `os_watch`의 `lookup`도 같은 꼴인지 볼 것 | use-after-free(종료 경로) | 사용 중 표시 없이 해제 | 열림(0.5.13 뒤 고침) | 실행 확인(`repro/n124_ref_cycle_live_thread.cy`: rs13 · dbg13은 'panic: reached unreachable code'(`std/Io.zig` `toIndex`의 assert) 뒤 종료 134, rshead · dbghead는 'Reference cycle: 2 heap objects … `Node` x2' panic, 종료 1) |
| N-125(2026-12-21, N-59 재리뷰) | (`File`을 보내다 핸들 한도로 복제가 실패하는 panic도 이 길을 탄다, 2026-12-22 `File.@send` 리뷰) (열림, 기존. 원래 재현 `rev59b_cases/f2.cy` · `f3.cy` 대신 `repro/n125_thread_leak_send_panic.cy`) `@new_thread` 뒤 인자의 `@send`가 panic하거나 스레드 시작이 실패하면 그 `Thread`가 해제되지 않는다(Debug 'leaked ... thread.zig'). 재현 `rev59b_cases/f2.cy` · `f3.cy` | 누수 | 시작 전 실패 경로에 `deinit`이 없음 | 열림 | 실행 확인(`repro/n125_thread_leak_send_panic.cy`: dbg13이 'panic: bad send' 뒤 'leaked' 블록 5개, 할당 자리 `core.zig` `new_thread` · `thread.zig` `init` · `stackGrowTotalCapacityPrecise` · `heap.zig` `growHeapPages`. rs13은 panic만 보인다) |
| N-126(2026-12-21, N-59 리뷰) | (0.5.13 뒤 `File`은 고침, 2026-12-22: `File.@send`가 핸들을 복제해 `dst`의 정리로 등록(`os._fd_guard_for`), 사용자 `@send`는 `f.@send(dst)`로 넘김, 시험 `concurrency/spawn_send_file.cy`, 2026-12-23 실제 x86_64 Windows PC에서도 통과. `os.trap`과 `f.@send(dst)`를 부르지 않은 파일은 남음) 사용자 `@send(dst)`가 만든 자원(다시 연 `File`, `os.trap`)은 보내는 스레드의 정리로 잡힌다. 보내는 spawn 스레드가 그 뒤 panic하면 받는 쪽이 쥔 fd가 닫히고(번호 재사용으로 다른 파일에 쓰일 수 있음), 받는 스레드의 panic은 그것을 정리하지 않는다. main이 보낸 것도 같다. 재현 `repro/n126_send_resource_owner.cy`(`rev59_cases/b4.cy`의 부모를 panic하게 바꾼 꼴) | 자원 소유 | 정리의 owner를 옮기는 길이 없음. `File` · `Trap`에 owner를 `dst`로 옮기는 `@send`를 두는 것이 근본. 그 대가로 결과 drop 전 disown이 결과가 쥔 자원을 결과 `@deinit`의 panic에서 정리하지 않는 것(`rev59d_cases/d1af.cy`)도 이것이 풀리면 되돌릴 수 있다 | 열림 | 실행 확인(`repro/n126_send_resource_owner.cy`: rs13 · dbg13 · rshead 모두 `child wrote -1`, 파일은 빔. 보내는 스레드의 panic이 자식이 쥔 fd를 닫았다) |
| N-127(2026-12-14, 0.5.11 리뷰 후보) | (2026-12-22 고침, 한도 일부는 남음: 원소가 값 크기 한도보다 크면 `sema_init.LargeLit`이 힙의 `[]T`에 넣는다(`Slice.@lit_new`). 단순 원소는 `min(32, 65535 / 크기)`개씩 조각 벡터에 모아 `@lit_push_span`으로 옮기고, 호출이 든 원소는 하나씩 `@lit_push`로 넣으며 그 식의 숨은 지역을 바로 끝낸다(f5d93cc8 · e5934ece · f42e17fa, `project_compiler_limits.md` "큰 리터럴". 시험 `types/literal_large*.cy`. Fable 리뷰 두 차례가 조각 벡터의 옛 원소 누수, `@lit_push` 인자의 참조 누수, 2047바이트 넘는 원소의 조각 한도, 식별자 원소 10만 개 0.8초 · 1.5 GB를 찾아 고침) 리스트 · 맵 리터럴의 원소가 먼저 프레임 벡터 `[N]T`라 65535바이트(정수 8191개)를 넘으면 컴파일 오류였다. 남은 것: 한도 아래에서 원소마다 호출이 있으면 약 250개부터 'Too many local variables', 원소마다 호출 · 분기가 있으면 MIR 배정(`mir_bc.assignRegs`)이 원소 수의 제곱(5만 개 1.1초 · 2.8 GB, 문장으로 써도 같음), 복사할 수 없는 원소와 지역에 담는 span 리터럴은 한도를 그대로 둠. 발견 당시: 컴파일 오류 | 맞는 프로그램 거부(자원 한도) | 리터럴이 언제나 프레임 벡터를 거침 | 부분 | 실행 확인(`repro/n127_n128_gen.py`로 만든 파일: 정수 20000개 리스트 · 9000쌍 맵 · 호출 원소 9000개는 rs13 · dbg13 통과. 남은 것: `h(i)!` 원소 300개는 'Too many local variables. A function can have at most 256 locals, including hidden temporaries.', `if` 식 원소 20000개는 rs13 컴파일이 1.2초 만에 RSS 3 GB를 넘어 중단. `src/test/types/literal_large_nocopy_error.cy` · `literal_large_span_local_error.cy`의 오류 문구도 확인) · 회귀 시험 확인(`src/test/types/literal_large*.cy`) |
| N-128(2026-12-14, 0.5.11 리뷰 후보) | (2026-12-22 고침, 한도 일부는 남음: sema `semaArithLeft`가 왼쪽 가지를 모아 안쪽부터 반복으로 분석하고(a15b7059), `mir_lower.lowerChainLeft`가 64단 넘는 체인을 반복으로 낮춘다(3cadbd43). 한도는 파서(약 990항). lib-test `A chain of 900 arithmetic operators compiles on a 4 MiB stack.`, `project_compiler_limits.md` "산술 체인". Fable 리뷰 두 차례가 256항 미만 출력 동등성과 29가지 형태의 낮추기 동등성을 확인) `a + b + c ...`가 sema의 왼쪽 재귀로 257항부터 중첩 한도 오류였다. sema만 풀면 MIR 낮추기 재귀가 Debug 16 MiB worker(`cy.eval`)에서 800항부터 크래시였다(리뷰가 찾음). 남은 것: `const X = Y + Y + ...` 초기값은 cte가 재귀해 Debug 4 MiB에서 250항, 16 MiB에서 990항이 넘친다(전부터), `str` `+` · 연산자 메서드 체인은 단마다 숨은 지역이라 약 250항에서 지역 한도(N-127 남은 것과 같은 뿌리), `and` · `or`는 단마다 중첩 한 단. 발견 당시: 컴파일 오류 | 맞는 프로그램 거부(자원 한도) · 호스트 crash(잠재) | 왼쪽 결합 트리를 재귀로 도는 sema · MIR · cte | 부분 | 실행 확인(같은 스크립트: 900항 `+`는 rs13 · dbg13 모두 `900`, 1100항은 'The code nests too deeply. The parser can nest at most 1000 levels …'. 남은 것: `str` `+` 300항은 'Too many local variables. …', `and` 300항은 '… can nest at most 256 levels …'. `const X = Y + …` 300항은 CLI에서 통과했고 4 MiB 스택 호스트 조건은 돌리지 않았다) · 회귀 시험 확인(`src/lib_test/compile.zig`의 'A chain of 900 arithmetic operators compiles on a 4 MiB stack.') |
| N-129(2026-12-22, N-101 리뷰) | (닫힘, 2026-12-22: `sema_type.requireFuncTypeArg`가 `Generator` · `Func` · `OpaqueFunc`의 인자를 검사) 함수 타입이 아닌 인자의 `Generator[int]`를 파라미터로 쓰면 컴파일러가 'Expected .func_ptr, found .int.'(`mir_lower.zig` `generatorNextType`)로 panic한다. 재현 `fn f(x Generator[int])`. `Func[int]`는 문구 없이 'error: EvalError'만 낸다. 발견 당시: 컴파일러 crash | 컴파일러 결함 | 템플릿 인자가 함수 타입인지 검사하지 않는다 | 닫힘 | 실행 확인(`ex/10n/n129_a.cy` · `n129_b.cy`: '`Generator` takes a function type, such as `Generator[fn() -> int]`. Found `int`.', `Func`도 같은 꼴) |
| N-130(2026-12-22, N-101 리뷰) | (닫힘, 2026-12-22: `reportDeclParent`가 이유별 문구. 묶이지 않은 템플릿 파라미터의 자리표시자를 `Any`에서 `dependent`로 바꿔 사용자가 쓴 `Any`와 구분) `fn (&Dyn[Shape]) foo()`처럼 `Dyn`을 수신자로 선언하면 'CompileError: TODO'(`sema_resolve.zig` `ensureDeclNamePath`). `Set[Any]` · `Map[str, Any]`의 'Error: FoundDependentType'도 내부 문구가 새는 같은 부류. 발견 당시: 내부 문구 | 컴파일러 진단 |  | 닫힘 | 실행 확인(`ex/10n/n130_dyn_receiver.cy`: '`foo` can not be declared for `Dyn[Shape]`. Declare a default method in the trait, or a function that takes a `&Dyn[Shape]`.'. `n130_b.cy`의 `Set[Any]`: '`Any` is not the type of a value. It can not be held by `Set[Any]`. …') |
| N-131(2026-12-22, N-130 리뷰) | (닫힘, 2026-12-22: 이월한 타입이 풀리지 않으면 그 사이 새로 펼친 것 중 풀리지 않는 심볼 · 함수를 `Chunk.dropped_syms` · `dropped_funcs`로 옮김, `compiler.dropFailedExpansions`. 리뷰가 찾은 변형(다른 오류로 먼저 멈춰 `Set[Any]`가 예약만 된 뒤 그 메서드 `text`가 남음)도 고침. 이월 단계 뒤 `compile_seq`를 올려 같은 실패가 연달아 와도 제 오류를 냄. 원인은 추측대로 확인. 뒤쪽 `Map[str, Any]`는 세션 차이가 아니라 파일 모드도 같아 N-132로 옮김. 시험 `modules/cy_session_failed_template.cy`) 세션(`persist_main`)에서 `fn f(x Set[Any])`가 실패한 뒤 유효한 다음 입력(`a + 1`) 하나가 'The template could not be expanded with these arguments because of an earlier error.'로 실패한다. 그다음은 정상(N-130 전에는 세션 끝까지 'FoundDependentType'). 실패한 컴파일이 남긴 `Map[Any, bool]`을 `resolveCarriedTypes`가 다시 풀다 오류를 올리는 것으로 보인다(추측). 또 세션에서는 `fn f(x Map[str, Any]) -> int`가 오류 없이 통과한다(파일 모드는 오류). 발견 당시: 유효한 입력 거부 | 컴파일러 결함(세션) | 실패한 인스턴스의 이월 | 닫힘 | 실행 확인(회귀 시험 `src/test/modules/cy_session_failed_template.cy`를 rs13 · dbg13로 직접 실행, 통과) · 회귀 시험 확인(같은 파일) |
| N-132(2026-12-22, N-131 확인 중) | (닫힘, 2026-12-22: `sema_type.requireHeldTypes`가 core 구조체 템플릿의 타입 인자를, `requirePointee`가 `^T` · `&T` · `Ptr[T]`의 대상을 검사. trait 선언 안의 `&Self`도 거부(`Self`가 trait 자신이라 구현할 수 없던 선언). 확인 중에 `[]Shape{Sq{w=1}}`의 컴파일러 panic('TODO: .generic_trait size')도 찾아 함께 닫음. 시험 `types/unsized_type_args.cy`) 크기 없는 타입을 넣은 템플릿 인스턴스가 선언만 있으면 통과한다: `fn f(x Map[str, Any]) -> int`, `fn f(x []Any)`, `type T: m Map[str, Any]`. 값을 만들 때(`Map[str, Any]{}`, `f({})`)에야 'The type `Any` has no size. It can not be the type of a field.'가 난다. 파일 · 세션 모두 같다. `Set[Any]` · `?Any`는 선언에서 오류. 발견 당시: 늦은 오류 | 컴파일러 진단 | 템플릿 인자의 크기를 선언에서 검사하지 않는 것으로 보인다(코드 미확인) | 닫힘 | 실행 확인(`ex/10n/n132_a.cy` ~ `n132_d.cy`: `Map[str, Any]` 파라미터 · `[]Any` · 필드 모두 선언에서 '`Any` is not the type of a value. It can not be held by …', `[]Shape{Sq{w=1}}`는 'The trait `Shape` is not the type of a value. It can not be held by `[]Shape`. Use a reference `^Dyn[Shape]`.') · 회귀 시험 확인(`src/test/types/unsized_type_args.cy`) |
| N-133(2026-12-22, N-79 리뷰) | (0.5.13 뒤 고침, 2026-12-22 `79662d1f`: 자리를 인자 뒤에 찾음, `sema_move.finishGlobalTake`, 시험 `memory/global_take_after_args.cy`) 우변이 참조를 바꾸면 `Map` 쓰기와 `<<`의 값이 옛 객체로 가서 사라진다: `R.m['a'] = swap()`, `R.xs << swap()`(`swap`이 `^T` 전역 `R`을 바꿈), `^Map`을 거친 `R.mm[k].*[k2] = swap()`도 같다. 필드 · 리스트 원소 대입은 새 객체에 쓴다. 메모리는 안전 | 조용한 오답(드묾) | `&&` 수신자를 꺼내 두는 `sema_move.takeGlobal`이 인자 전에 자리를 정한다(`checkWrite`가 참조를 잡음) | 열림(0.5.13 뒤 고침) | 실행 확인(`repro/n133_global_take_after_args.cy`: rs13 · dbg13은 `false` · `0`(값이 옛 객체로), rshead · dbghead는 `true` · `1`) |
| N-134(2026-12-22, 0.5.13 준비) | (0.5.13 뒤 고침, 2026-12-22 `79662d1f`: 선언 역순으로 소멸하고, 소멸한 전역을 쓰면 panic(`vm.zCheckGlobal`). REPL이 입력마다 전역을 소멸해 다음 입력이 'Double free'로 죽던 것도 같은 뿌리로 고침, `project_program_deinit_order.md` 끝 절, 시험 `memory/global_deinit_order` 등) 프로그램 끝에서 전역을 선언 순서로 소멸하므로, 뒤 전역의 `@deinit`이 앞 전역에 쓰면(`global DONE []int = {}`, `global G D = ...`, `@deinit`에서 `DONE << 1`) 이미 소멸한 리스트에 넣는다. 0.5.12 뒤 HEAD(`b9348c11`)도 같음. 순서를 바꿔 선언하면 정상. 0.5.13에서는 세션(`persist_main`)의 힙 값 전역이 둘째 입력에서 use-after-free로 호스트를 죽인다(같은 뿌리, 검증 칸) | 메모리 안전(종료 때만) | `emit_chunk_deinit_func`가 전역을 선언 순서로 소멸 | 열림(0.5.13 뒤 고침) | 실행 확인(`repro/n134_global_deinit_order.cy`: rs13 · dbg13은 `end` 뒤 'Reference cycle: 1 heap object … `RawBuffer` x1' panic, rshead · dbghead는 `end`, 종료 0. 세션 쪽 `repro/n134_session_global.cy`: rs13은 둘째 입력에서 'Segmentation fault at address 0xaaaaaaaaaaaaaaa6' 뒤 종료 134, dbg13은 'Retaining untracked heap object', rshead는 `1` · `2` · `3`) |
| N-135(2026-12-22, N-134 리뷰) | (열림. 0.5.13에서는 use-after-free, 0.5.13 뒤 `79662d1f`가 안전한 panic으로 바꿨고 한계는 남음) 불러온 모듈의 힙 값 전역은 세션의 panic 뒤, 또는 세션이 아닌 VM의 다음 eval에서 `cl_vm_reset` 전까지 쓸 수 없다. `use`를 다시 해도 초기화하지 않는다. 0.5.13은 그 전역의 해제된 값을 그대로 써서 호스트 프로세스가 segfault한다. `79662d1f` 뒤로는 'Cannot use the global …' panic이다 | 한계 | `rt_inited`가 스윕 뒤에도 남음(`global_init.runsInit`). 0.5.13에는 소멸한 전역의 표시(`vm.zCheckGlobal`)도 없다 | 열림 | 실행 확인(`repro/n135_module_global_next_eval_host.c`, 0.5.13 `libcyber.a`에 링크: 첫 eval은 성공, 같은 모듈을 쓰는 둘째 eval에서 프로세스가 SIGSEGV(종료 139)) · 코드 판독(f3dd45bc의 동작은 `src/lib_test/session.zig` 'A global that holds heap values lives through a session, until a panic.'의 기대값으로 읽음. HEAD libcyber로는 돌리지 않았다) |
| N-136(2026-12-22, N-133 리뷰) | (열림, 0.5.13과 f3dd45bc 모두) 제자리 호출의 인자가 빌림을 돌려주는 호출이고 그 안에서 받는 쪽 참조를 바꾸면 값이 옛 객체로 간다: `R.xs.append(viewx(&loc))`(`viewx`가 `R = mk()` 뒤 `b.span()`). `L[0].xs.append(vf(&loc))`에서 `vf`가 `L` 앞에 넣으면 돌려놓는 자리가 새 원소라 그 원소의 리스트를 덮어쓴다. 전부터 있음. 메모리 오류는 보지 못함 | 조용한 오답(드묾) | 빌림은 `_seq`에 담을 수 없어 인자가 `finishGlobalTake` 뒤에 돈다 | 열림 | 실행 확인(`repro/n136_borrow_arg_replaces_receiver.cy`: rs13 · dbg13 · rshead 모두 `0`. 값이 옛 객체로 갔다) |
| N-137(2026-12-22, N-133 리뷰) | (열림, 0.5.13과 f3dd45bc 모두) 전역의 필드 `R.b`에 부른 `&&self` 메서드가 suspend한 채 fiber가 취소되면 `R.b`가 빈 값으로 남는다. 전부터 있음 | 값 유실(취소 때만) | 취소 경로가 `sema_move.restoreGlobal`의 되돌리기를 하지 않음 | 열림 | 실행 확인(`repro/n137_cancel_inplace_method.cy`, `R.b.remove(1)`이 원소 `@deinit`에서 멈춘 채 취소: rs13 · dbg13 · rshead 모두 `suspended: 0` · `cancelled: 0`. 남은 원소 둘이 사라진다) |
| N-138(2026-12-22, N-133 리뷰) | (열림, 0.5.13과 f3dd45bc 모두) 사용자 `@index_addr`가 돌려준 자리의 제자리 호출이 늘 panic이다: 전역 `v`의 `v[0].arr << 4`가 'Cannot change `v[0].arr` while a call or a loop up the stack borrows `v`'. 전부터 있음 | 멀쩡한 코드 거부 | `@index_addr`의 수신자 표시가 문장 끝까지 남음(추정) | 열림 | 실행 확인(`repro/n138_index_addr_place_call.cy`: rs13 · dbg13 · rshead 모두 'Cannot change `v[0].arr` while a call or a loop up the stack borrows `v`, which shares its memory: …' panic) |
| N-139(2026-12-22, N-124 리뷰) | (열림, 코드 판독) `VM.stopSpawnedThreads`가 스레드를 멈추는 동안 호스트가 `cl_vm_interrupt`를 부르면 그 요청이 지워진다. eval이 panic으로 끝나는 중이라 영향은 작다 | 중단 요청 유실(드묾) | 플래그를 2로 바꾼 뒤 값을 보지 않고 0으로 되돌린다. 2일 때만 되돌리면 된다 | 열림 | 코드 판독(`src/vm.zig:611` `stopSpawnedThreads`: `cmpxchgStrong(0 → 2)`가 성공하면 `wait_idle` 뒤 값을 보지 않고 0을 쓴다. 0.5.13에서는 `handleInterrupt`(`thread.zig:917`)와 `vm.zig:260`이 부른다). 시간 창이 좁아 재현을 만들지 못했다 |
| N-140(2026-12-22, 여러 choice `case` 구현 리뷰) | (0.5.13 뒤 고침: 84825676 `sema_switch.CasePayloads`, 시험 `control_flow/switch_choice_fall_capture_error.cy`) choice `switch`에서 본문 없는 `case .c`가 payload 타입이 다른 `case .s \|x\|: ...`로 이어지면 타입 검사 없이 `.c`의 `int`를 `str` 포인터로 읽는다: `g(.c(123456))`이 'Segmentation fault at address 0x1e23c' 뒤 2차 panic, 종료 134(dbg13은 'Retaining untracked heap object: heap.HeapObject@1e240'). 반대 방향(`case .s` 뒤 `case .c \|x\|: return x`에 `.s('abc')`)은 조용히 `0`. 0.5.10(rs10)도 같다. 84825676은 'One capture takes payloads of one type: `.c` has `int` and `.s` has `str`. Give each its own `case`, or leave out the capture.' 컴파일 오류 | 건전성 구멍 · type confusion → 호스트 abort, 조용한 오답 | 본문 없는 `case`는 다음 `case`의 본문으로 이어지는데, 캡처의 타입은 캡처를 적은 `case`의 payload로만 정하고 이어져 온 `case`의 payload 타입과 맞춰 보지 않았다 | 열림(0.5.13 뒤 고침) | 실행 확인(`repro/n140_switch_fall_int_as_str.cy`: rs13 `abc!` 뒤 segfault · 134, dbg13 'Retaining untracked heap object', rs10 같음. `repro/n140_switch_fall_str_as_int.cy`: rs13 · dbg13 · rs10 `7` · `0`, 종료 0. 84825676 Debug 빌드는 둘 다 위 컴파일 오류) |
| N-141(2026-12-22, 같은 리뷰) | (열림, 84825676 뒤의 한계. 0.5.13에는 해당 없음) 한 `case`에 choice 갈래 여럿(`case .a, .b`)을 적는 문법은 84825676이 들였다. 0.5.13은 그 문법이 'CompileError: TODO'다. 84825676에서 본문 없는 `case .a, .b`가 든 함수를 `const A = f(V.b(5))`로 평가하면 'CompileError: Unsupported'(위치는 그 `case`와 `const` 줄)이고, 같은 호출의 실행 시간 결과는 맞다(`5`). 본문 없는 `case`가 하나뿐이면(`case .a` 뒤 `case .b \|x\|`) 0.5.13의 cte도 맞게 평가한다 | 맞는 프로그램 거부(컴파일 타임 한정) | cte의 `switch` 해석기(`cte.zig` `switchCaseInner`)가 갈래 여럿인 본문 없는 `case`를 다루지 않는다(계통 D: 두 번째 해석기) | 해당 없음(0.5.13 뒤 생긴 한계, 열림) | 실행 확인(`repro/n141_cte_multi_case_fall.cy`: 84825676 Debug 빌드 'CompileError: Unsupported', `const` 줄을 뺀 꼴은 `5`. rs13 · rshead는 'CompileError: TODO'. 갈래 하나짜리 꼴 `ex/10new/fall_cte.cy`는 rs13 · dbg13 `5`, rs10은 컴파일러 panic 'access of union field 'ct_value' while field 'value' is active' · 134) |
| N-142(2026-12-22, 06장 재검증) | (0.5.13 뒤 고침, 2026-12-23: 자리를 찾는 동안만 유효한 빌림 기록(`sema_alias.markMapEntry`), 시험 `memory/map_index_hash_change_panic.cy` · `map_get_or_put_eq_change_panic.cy`. 맵이 버리는 키 · 값의 `@deinit`과 `HashMap`의 프로그램 함수도 봄, `map_index_key_deinit_change_panic.cy` · `map_index_hash_fn_change_panic.cy`) `h.m[k].append(v)`처럼 `m[k]` 자리(`Map.@index_addr`)가 부르는 키의 사용자 `hash`가 전역 별칭으로 그 맵을 바꾸면(`g.?.m = {}`) 해제된 버퍼에 쓴다: 'Segmentation fault at address 0x1' 뒤 2차 panic, 종료 134(Linux musl 139). 같은 `hash`를 `h.m.contains(k)`로 부르면 panic 'Cannot change `g.?.m` while a call or a loop up the stack borrows `h.m`, …'으로 잡힌다. `==` 쪽은 돌리지 않았다. 매뉴얼("Changing a borrowed place through another name")과 `project_io_blocking_model.md` "남은 구멍"이 한계로 적었지만 번호가 없었다 | 건전성 구멍 · use-after-free → 호스트 abort | 타입 인자가 훅을 가진 builtin 템플릿 메서드 호출은 실행 시간 표에 표시하지만(`sema_call.instanceRunsScript`, `src/sema_call.zig:629`), borrow를 돌려주는 메서드(`@index_addr`, `span`)는 표시가 문장 끝까지 남아 `G[0].name = v`를 막기 때문에 일부러 뺐다(`:633`). 그래서 `Map.@index_addr` → `HashMap.find_slot` → `key.hash()` 동안 표시가 없다 | 열림 | 실행 확인(`repro/n142_map_index_hash_mutates.cy`: rs13 segfault · 134, dbg13 segfault, rshead · rs10 같음, musl13 139) |
| N-143(2026-12-22, N-96 재실행 중) | (0.5.13 뒤 고침, 2026-12-23: cancel이 반환 주소를 cancel pad의 시작으로 바꾸는데 릴리스 빌드에는 그 pc의 심볼이 없었다. 멈춘 자리의 심볼을 쓰고(`debug.getCancelledSiteSym`), trace 실패가 panic을 바꾸지 않으며 `unwinding`을 늘 되돌린다. 시험 `concurrency/fiber_cancel_deinit_panic.cy` · `fiber_cancel_deinit_panic_vm.cy`) 멈춘 fiber를 `cancel`할 때 cancel pad가 돌린 지역의 `@deinit`이 panic하면 ReleaseSafe CLI가 panic 문구도 trace도 없이 'unexpected 4'(`CL_ERROR_UNKNOWN`)로 끝난다(종료 1). 같은 VM을 다시 쓰면(`cy.VM`으로 eval 세 번) 첫 eval이 `code=4`와 trace 없는 한 줄 요약을 내고, 둘째 eval의 `panic('second')`에서 'thread … panic: Panic during unwinding. TODO: Abort.'로 호스트가 abort한다(종료 134). Debug · trace 빌드는 'panic: deinit 7'과 온전한 trace(`R.@deinit` → `@destruct[R]` → `run` → `@fiber_entry` → `fiber_cancel` → `Fiber.cancel` → `main`)를 낸다. 0.5.10 · f3dd45bc도 같다 | 호스트 abort(VM을 다시 쓰는 호스트 · 세션), 진단 유실 | 추정(코드로 확인하지 않음): ReleaseSafe는 디버그 심볼을 일부 명령에만 내고 cancel pad 안의 호출 자리에 심볼이 없어 trace 기록이 `error.NoDebugSym`으로 끝나, eval이 `CL_ERROR_UNKNOWN`을 돌려주며 `unwinding`이 켜진 채 남는다. `project_memory_limit.md` · `project_coroutines.md`가 적은 옛 결함(`gen_next` · `gen_end`)과 같은 꼴 | 열림 | 실행 확인(`repro/n143_cancel_deinit_panic.cy`: rs13 · rshead 'unexpected 4' · 종료 1, dbg13 · trace13은 정상 panic 보고. `repro/n143_cancel_deinit_panic_host.cy`: rs13 · rshead · rs10 `code=4` 뒤 'Panic during unwinding. TODO: Abort.' · 134, dbg13은 `code=3`과 trace) |
| N-144(2026-12-22, 07장 재검증) | (0.5.14 뒤 고침, 2026-12-23: 다른 fiber를 시작한 적이 없는 스택이 옮겨질 때는 멈춘 fiber를 걷지 않는다. 4000개 53 ms. 다른 fiber를 시작한 스택이 옮겨지면 여전히 전부 걷는다) `scope` 안 fiber N개가 각자 `time.sleep`하면 시작 구간이 N에 대해 제곱이다. 0.5.10은 N과 무관하게 약 52 ms, 0.5.13은 250 / 500 / 1000 / 2000 / 4000개에서 57 / 98 / 296 / 1120 / 4554 ms(기계를 같이 쓰는 중의 대략값). 결과는 맞다. 타이머를 fiber 밖에서 만들어 넘기면 2000개가 51 ms다. 스택을 키우는 fiber로 재면 0.5.10도 같은 제곱이라, 비용 구조는 전부터 있었고 0.5.13에서 `time.sleep` 한 번이 새 fiber 스택(64칸)을 넘기게 된 것이 달라진 점이다(프레임 크기를 직접 재지는 않은 추정) | 성능 병리(0.5.10 대비 회귀) | `Thread.growStackPrecise`가 스택을 옮길 때 `Thread.patchFiberPtrs`(`src/thread.zig:1475`)로 그 스레드의 멈춘 fiber 전부의 프레임을 걷는다(scope fiber가 다른 스택을 빌릴 수 있어서). fiber마다 첫 성장이 한 번이면 N개 × O(N) | 고침(2026-12-23, 시험 `concurrency/scope_nested_borrow_stack_grow.cy`) | 실행 확인(`repro/n144_fiber_sleep_quadratic.cy`: rs13 위 수치, rs10 51 ~ 56 ms, rshead 64 / 79 / 165 / 925 / 3928 ms) |
| N-145(2026-12-22, 08장 재검증) | (열림) 라이브러리 기본 loader가 싣는 표준 모듈 `glob` · `hash` · `term`이 libcyber 호스트에서 `use os`에 걸려 실패한다: `use hash` 한 줄이 'CompileError: Failed to load module: os'(위치는 사용자의 줄이 아니라 모듈 안 `hash:2:1`). CLI는 정상이다(CLI loader에는 `os`가 있다). `encoding` · `url` · `csv` · `binary` · `compress` · `toml` · `retry`는 라이브러리에서 실린다. lib 시험에 `use hash` · `use glob` · `use term`이 없다 | API · 문서 불일치(기능 공백) | `compiler.default_loader`의 `mods` 표(`src/compiler.zig:2500-2525`)와 `cyber.h`의 `cl_mod_bind_glob` · `cl_mod_bind_hash` · `cl_mod_bind_term`은 세 모듈을 라이브러리 표준 모듈로 내놓는데, 그 소스가 CLI 전용 모듈 `os`를 가져온다(`src/std/glob.cy:2`, `hash.cy:2`, `term.cy:1`) | 열림 | 실행 확인(`repro/n145_lib_loader_use_hash.cy`를 adade453 `libcyber.a`의 기본 loader 호스트(`cl_vm_init` + `cl_vm_eval`)로 eval: 위 오류. rs13 CLI는 sha256 값을 찍음. f3dd45bc는 코드 판독으로 같음) |
| N-146(2026-12-22, F-271 재판정) | (열림, Debug 빌드만) F-271의 회귀. `const F = fib(25)`가 0.5.10 Debug 2.0 s, 0.5.13 Debug 29.6 s, f3dd45bc Debug 29.2 s다. ReleaseSafe는 0.5.10 · 0.5.13 모두 0.13 s라 배포 바이너리는 영향이 없다. Debug CLI로 도는 개발과 시험에서 cte 재귀가 깊은 스크립트만 느려진다 | 성능(Debug 빌드, 컴파일 시간) | `1e7303fb`(N-40, 0.5.11)가 컴파일 타임 매개변수 · 지역의 값을 따로 할당한 칸 `*CtParam`으로 바꿨다(`src/sema_resolve.zig:385` `newSlot`). 컴파일 타임 호출마다 매개변수 · 지역 수만큼 할당 · 해제가 생기고 Debug 할당기가 할당마다 스택을 기록한다(`sample`로 확인). F-271이 `Chunk.inline_eval_pool`로 없앤 것과 같은 꼴 | 열림 | 실행 확인(`repro/n146_cte_debug_fib.cy`: 위 시간, 출력은 모두 `75025`. 기계 부하가 큰 상태의 대략값) |
| N-147(2026-12-22, F-64 · F-139 재판정) | (0.5.13 뒤 고침, 2026-12-23: 셋을 등록함. 목록에 없는 파일을 잡는 검사는 여전히 없음) behavior 시험 파일 셋이 `src/behavior_test.zig`에 등록되지 않아 돌지 않는다: `functions/inline_arg_order.cy`, `functions/inline_ptr_args_stack_move.cy`, `memory/coalesce_ptr_stack_move.cy`. 모두 `efc4409b`(2026-12-18)가 더했고 `docs/specs/2026-12-14-mid-ir-plan.md`가 시험으로 든다. 직접 돌리면 셋 다 통과한다. `control_flow/unreachable_error.cy`는 여전히 주석 처리(`behavior_test.zig:1826`)이고 지금 문법으로는 ParseError인 죽은 시험이다. f3dd45bc도 같다 | 테스트 체계 | behavior 시험은 수작업 목록이고(F-64 · F-139와 같은 꼴) 목록에 없는 파일을 잡는 검사가 없다 | 열림 | 실행 확인(`repro/n147_unregistered_tests.sh`의 대조: `.cy` 1,770개, `run.case` 1,738개, 등록 안 된 것은 bench · `cli_test.cy` · `main.cy` · `stdin/stdin.cy` 말고 위 셋. 셋을 rs13으로 직접 돌려 통과) |
| N-148(2026-12-23, N-142 후속 리뷰) | (0.5.13 뒤 등록, 0.5.14 뒤 고침 2026-12-23: 빌림을 지역에 담는 문장은 `@deinit`이 스크립트를 돌릴 수 있는 임시를 표시한 뒤에 해제한다. 갈래 식 안의 임시는 컴파일 오류) 지역 borrow 선언문 `r := &h.xs[idx(^T{id=1})]`의 임시 `^T`는 문장 끝에 해제된다. 그 `@deinit`이 전역 별칭으로 `h.xs`를 바꾸면 `r`이 해제된 메모리를 읽고, `r`에 쓰면 Debug가 'write after free'로 죽는다. `Map` · `HashMap` · 리스트가 같다. borrow를 지역에 담지 않는 문장은 안전하다 | 건전성 구멍 | 선언문 자신의 임시 해제가 지역 borrow의 기록에 걸리지 않는다 | 고침(2026-12-23, 시험 `memory/alias_local_temp_deinit_*`) | 실행 확인(`repro/n148_borrow_decl_temp_deinit.cy`: 40a22b6c Debug가 `1` 대신 `6148914691236517205`) |
| N-149(2026-12-23, N-142 후속 리뷰) | (0.5.13 뒤 등록, 0.5.14 뒤 고침 2026-12-23: 꺼낸 자리를 호출 동안 표시해 바꾸면 panic. 다른 컨테이너 속 자리는 호출 뒤 비었는지 본다) 전역이나 람다가 잡은 참조에서 시작하는 `g.?.c.get_or_put(k, v)`는 키의 `hash`가 그 맵에 한 변경을 panic 없이 버린다. 지역 `^H`에서 시작하면 N-142의 panic이 난다. 메모리는 안전하다 | 의미 불일치 | `sema_move.finishGlobalTake`가 맵을 자리에서 꺼내 호출하고 되돌려 놓는다 | 고침(2026-12-23, 시험 `memory/global_take_*`) | 실행 확인(`repro/n149_get_or_put_take_drops_hook_change.cy`: `hash` 안에서는 `has7=true`, 뒤에는 `has7=false`) |
| N-150(2026-12-23, 03장 예제 확충) | (0.5.13 뒤 등록, 2026-12-23 고침: 정수 리터럴 식은 정수 overload가 먼저다(`literal_fits_exact` · `literalRound`). `project_number_operands.md` "숫자 리터럴만의 식" 절) 리터럴 이항식을 인자로 넘기면 overload 선언 순서가 부르는 함수와 계산 값을 바꾼다. `g(7 / 2)`가 `g(x float)`를 먼저 선언하면 `float 3.5`, `g(x int)`를 먼저 선언하면 `int 3`이다. 모호성 오류도 없다. O-23의 "인자가 식"과 같은 계열이지만 감싸는 타입이 아니라 값이 달라진다 | 조용한 오답 | 정확 일치 패스에서 매개변수 타입이 리터럴 피연산자의 힌트로 넘어간다. `literal_fits_exact`(`src/sema_func.zig:2891`)는 맨 리터럴만 보고 이항식은 모호성 검사에서 빠진다 | 고침 | 실행 확인(`repro/n150_overload_literal_expr_order.cy`: Linux x86_64 배포 바이너리 0.5.10 · 0.5.13 · 0.5.14 모두 같음) |
| N-151(2026-12-23, 03장 예제 확충) | (0.5.13 뒤 등록, 2026-12-23 고침: 리터럴만의 식에만 기대 타입 float가 닿는다(`sema_lit.operandTarget`). `project_number_operands.md` "숫자 리터럴만의 식" 절) 기대 타입 `float`의 힌트가 리터럴 피연산자에만 닿아, 더하기의 두 항을 바꾸면 값이 달라진다. `i`가 7일 때 `var a float = 7 / 2 + i / 2`는 6.5, `i / 2 + 7 / 2`는 6.0이다 | 조용한 오답(의미 정의) | N-150과 같은 힌트. `docs/decisions/project_number_operands.md`는 목표 타입이 식 안으로 번지지 않는다고 적는데 리터럴은 따른다 | 고침 | 실행 확인(`repro/n151_literal_hint_operand_order.cy`: Linux x86_64 배포 바이너리 0.5.10 · 0.5.13 · 0.5.14 모두 같음) |
| N-152(2026-12-23, 03장 예제 확충) | (0.5.13 뒤 등록, 2026-12-23 고침: cte가 같은 규칙을 쓰고 `evalFitTarget`이 암시적 수 변환을 한다. `project_number_operands.md` "숫자 리터럴만의 식" 절) cte와 런타임의 수 변환이 갈린다. (1) 같은 `g(7 / 2)`가 `const`에서는 `int` 쪽, 런타임에서는 `float` 쪽을 부른다. (2) `fn half(n int) -> float: return n / 2`는 런타임에 되지만 `const H = half(7)`은 'Expected type `float`. Found `int`.'다 | 조용한 오답(1) · rejects-valid(2) | cte에 리터럴 힌트가 없고 `evalFitTarget`(`src/cte.zig:1632`)에 `int` → `float` 변환이 없다. 계통 D(두 번째 해석기) | 고침 | 실행 확인(`repro/n152_cte_runtime_overload.cy`, `repro/n152_cte_no_int_to_float.cy`: Linux x86_64 배포 바이너리 0.5.10 · 0.5.13 · 0.5.14 모두 같음) |
| N-153(2026-12-23, 08장 예제 확충) | (0.5.13 뒤 등록, 2026-12-23 고침: `cyber.h`에 `CLSpan`과 `cl_thread_span`을 더했다) `cyber.h`에 `[&]T` 매개변수를 읽는 구조체와 접근자가 없다. 헤더는 빌리기만 할 때 `[&]T`로 선언하라고 하지만, 그것을 `cl_thread_slice`로 읽으면 두 워드 자리에서 네 워드 `CLSlice`를 읽어 segfault한다(종료 139). `{ptr, len}`을 직접 선언해 `cl_thread_param(t, 16)`으로 읽으면 된다 | API · 문서 불일치 | span의 C 쪽 표현이 공개 API에 없다 | 고침 | 실행 확인(되는 꼴은 08장 4.3의 `x08_host_bind.c`, 0.5.13 Linux x86_64 `libcyber.a`) |
| N-154(2026-12-23, 08장 예제 확충) | (0.5.13 뒤 등록, 2026-12-23 고침: 참조를 담지 않는 객체만 남으면 순환이라고 하지 않고 'Memory leak: ...'으로 호스트의 누수를 말한다. 내장 타입만 남아 가를 수 없으면 두 원인을 다 적는다(`Thread.allocCycleMsg`)) 호스트 함수가 값으로 받은 `str`에 `cl_str_deinit`을 빠뜨리면 eval이 'Reference cycle: 1 heap object is still alive ... `StrBuffer` x1 ...' panic으로 끝난다. 순환이 아니라 호스트의 누수인데 문구가 스크립트의 `^T`를 고치라고 안내한다 | 진단 | 종료 시 순환 검사는 남은 객체의 수만 보고 원인을 가르지 않는다 | 고침 | 실행 확인(08장 4.3의 `x08_host_bind.c`, `size_leak`) |
| N-155(2026-12-23, 09장 예제 확충) | (0.5.13 뒤 등록, 2026-12-23 고침: 문구가 괄호를 쓴 꼴 `(x ?else y)`를 보인다. `!else`도 같고, `not`은 `?bool` · `!bool`일 때만 `not (x ?else y)`를 권한다. 우선순위는 그대로다) `m.get(w) + 1`의 오류 문구 '... or give a default with `?else`.'를 그대로 따른 `m.get(w) ?else 0 + 1`은 컴파일되지만 `+ 1`이 기본값 쪽에 붙어 세기가 늘 1이다. `(m.get(w) ?else 0) + 1`이 맞는 꼴이다 | 진단 | `?else`의 우선순위가 `+`보다 낮고 문구에 괄호 안내가 없다 | 고침 | 실행 확인(`repro/n155_else_default_precedence.cy`: Linux x86_64 배포 바이너리 0.5.10 · 0.5.13 · 0.5.14 모두 같음) |
| N-156(2026-12-23, 01장 예제 확충) | (0.5.13 뒤 등록, 2026-12-23 고침: 보간의 중괄호 뒤에서 `after_whitespace`를 지운다) 문자열 보간의 `}` 앞 공백이 뒤 보간의 인덱스를 깨뜨린다. `'%{a} %{xs[0]}'`는 되고 `'%{a } %{xs[0]}'`는 'Expected right brace.'다 | rejects-valid | `tokenizeOne`이 보간 중 중괄호에서 `after_whitespace`가 선 상태를 그대로 넘겨, 다음 `[`가 `space_left_bracket`이 된다(`src/tokenizer.zig:334-360`) | 고침 | 실행 확인(`repro/n156_interp_space_bracket.cy`: Linux x86_64 배포 바이너리 0.5.10 · 0.5.13 · 0.5.14 모두 같음) |
| N-157(2026-12-23, 01장 예제 확충) | (0.5.13 뒤 등록, 2026-12-23 고침: 문장 뒤에 남은 토큰을 바깥의 어느 구문도 받지 않으면 최상위 문장을 다시 읽으며 그 본문에서 보고하고 다음 줄부터 잇는다(`Parser.parseBodyStatements`의 `body_ends`). 괄호를 세어 미리 판단하면 정상 코드에 거짓 오류가 난다. 람다 인자의 본문에서는 아직 나머지 줄을 건너뛴다) 복구 모드(`cyber-lsp`)에서 문장 뒤에 토큰이 남는 오류(`z := x 1`)가 나면 그 함수의 나머지 줄의 오류가 진단에서 빠진다 | 진단 | `parseBodyStatements`가 본문을 닫은 뒤 최상위에서 들여쓰기 0으로 재동기화한다 | 고침 | 실행 확인(01장 4.8의 `x01_recover.cy`, 0.5.13 `cyber-lsp`) |
| N-158(2026-12-23, N-43 리뷰) | (0.5.14 뒤 등록, 전부터 있음. 2026-12-23 고침: trait 호출이 `^Dyn[T]` 수신자의 객체를 호출 동안 표시한다(`sema_alias.markTraitReceiver`). `project_alias_exclusivity.md` 'trait 호출의 수신자 표시' 절) `^Dyn[T]` 수신자의 trait 호출(`d.walk()`)은 객체를 표시하지 않는다. 기본 메서드 `walk`가 `self.items()`를 도는 동안 부른 메서드가 전역으로 객체를 바꾸면 해제된 메모리를 읽는다. `^H` 수신자는 panic | 건전성 구멍 · use-after-free | trait 호출은 `markCallArgs`의 수신자 표시를 거치지 않는다. N-43의 `@borrow_mark_dyn`을 호출 동안 걸면 된다(모든 trait 호출의 비용을 잰 뒤) | 고침 | 실행 확인(`repro/n158_default_method_self_loop.cy`, 24e3de3b 뒤 Debug: 해제된 메모리 읽기로 중단) |
| N-159(2026-12-23, N-43 리뷰) | (0.5.14 뒤 등록, 전부터 있음. 2026-12-23 고침: N-158의 표시가 빌림을 돌려주는 호출이면 문장 끝까지 간다. `project_alias_exclusivity.md` 'trait 호출의 수신자 표시' 절) trait 메서드가 돌려준 빌림 뒤의 피연산자 · 인덱스가 객체를 바꾼다: `d.first().* + wipe(h2)`, `d.items()[wipe(h2)]`. `^H`는 각각 컴파일 오류와 panic | 건전성 구멍 · use-after-free | 같은 문장 안의 사용은 표시도 거부도 하지 않는다(`scopeReceiver`의 `unheld`) | 고침 | 실행 확인(`repro/n159_trait_borrow_later_operand.cy`, 24e3de3b 뒤 Debug: 해제된 메모리 읽기로 중단) |
| N-160(2026-12-23, N-43 리뷰) | (0.5.14 뒤 등록, 전부터 있음. 2026-12-23 고침: `traitCallResult` · `deepRef`가 `call_trait`의 수신자를 본다. 컴파일 오류. `project_alias_exclusivity.md` 'trait 호출의 수신자 표시' 절) `scope` 메서드가 trait 객체의 빌림을 돌려줄 수 있다: 필드(`return self.d.items()`)와 함수의 지역(`var d ^Dyn[Fst] = mk()` 뒤 `return d.items()`). `^H` 필드는 컴파일 오류 | 건전성 구멍 · use-after-free | 반환 검사(`checkReturnHops` · 빌림 주인)가 `call_trait`의 수신자를 보지 않는다 | 고침 | 실행 확인(`repro/n160_scope_return_trait_borrow.cy`, 24e3de3b 뒤 Debug: 해제된 메모리 읽기로 중단) |
| N-161(2026-12-23, N-43 리뷰) | (0.5.14 뒤 등록, 전부터 있음. 2026-12-23 고침: `noteTempSrc` · `tempCallUnder`가 payload와 숨은 `_res_addr`을 지나 호출까지 따라간다. 지역은 panic, 반환은 컴파일 오류. `project_alias_exclusivity.md` '`scope` 호출 결과의 나머지 길' 절) `s := h.res()!`(`res() -> scope ![&]str`)를 담은 뒤 다른 참조로 `h`를 바꾸면 `s[0]`이 해제된 메모리를 읽는다. 구체 타입과 trait 객체가 같다. `scope` 함수의 `return self.d.res()!`도 반환 검사를 지난다 | 건전성 구멍 · use-after-free | `!`의 payload는 `.case`와 숨은 `_res_addr`을 거쳐 `collectPlaces`가 호출을 보지 못한다 | 고침 | 실행 확인(`repro/n161_result_borrow_local.cy`, 24e3de3b 뒤 Debug: 해제된 메모리 읽기로 중단) |
| N-162(2026-12-23, N-43 리뷰) | (0.5.14 뒤 등록, 전부터 있음. 2026-12-23 고침: 루프가 값 · `&^T` · `^Dyn[T]`로 받은 `scope` 인자와 내장 `span()`의 대상을 표시한다(`markLoopCalls`). 뒤 인덱스는 컴파일 오류(`checkUnmarkedLater`). `project_alias_exclusivity.md` '`scope` 호출 결과의 나머지 길' 절) `for its(&d) \|x\|`(`fn its(scope d &^H)`가 `d.*.items()`를 돌려줌)의 본문이 다른 참조로 객체를 바꾸면 해제된 메모리를 읽는다. 구체 타입과 `&^Dyn[T]`가 같다. 값으로 받는 `scope d ^H` · `scope d ^Dyn[T]`의 루프와 뒤 피연산자(`go(d)[set(h)]`)도 같다 | 건전성 구멍 · use-after-free | 조사 안 함. 루프가 `scope &^H` 인자 너머의 대상(`ScopeReceiver.target`)을 표시하지 않는 것으로 추정 | 고침 | 실행 확인(`repro/n162_loop_scope_ref_param.cy`, 24e3de3b 뒤 Debug: 해제된 메모리 읽기로 중단) |
| N-163(2026-12-23, N-43 리뷰) | (0.5.14 뒤 등록, 전부터 있음. 2026-12-23 고침: `scope` 호출 결과가 수신자면 그 원본 지역도 호출 동안 빌린 것으로 센다(`scopeCallSource`). 컴파일 오류. `project_alias_exclusivity.md` '`scope` 호출 결과의 나머지 길' 절) `for d.items()[swap(&&d)..] \|x\|`: 뒤 인덱스가 지역 `d ^H`에 새 값을 넣어 순회할 객체를 해제한다 | 건전성 구멍 · use-after-free | 조사 안 함. 지역 참조 수신자를 문장 동안 붙잡지 않는 것으로 추정 | 고침 | 실행 확인(`repro/n163_loop_index_replaces_owner.cy`, 24e3de3b 뒤 Debug: 해제된 메모리 읽기로 중단) |
| N-164(2026-12-23, N-158 리뷰) | (0.5.14 뒤 등록, 전부터 있음. 2026-12-23 고침: 표시가 끝난 갈래의 빌림 뒤에 스크립트 코드를 부르는 인덱스 · 인자가 오면 컴파일 오류(`checkUnmarkedLater`). `project_alias_exclusivity.md` '`scope` 호출 결과의 나머지 길' 절) `(if (c) d.items() else d.items()[1..])[set(h)]`: 갈래가 고른 빌림을 쓰는 동안 뒤 피연산자가 다른 참조로 객체를 바꾼다. 구체 타입과 trait 객체가 같다 | 건전성 구멍 · use-after-free | 갈래 안 호출의 표시가 갈래 블록과 함께 끝나는 것으로 추정 | 고침 | 실행 확인(`repro/n164_branch_borrow_later_operand.cy`, Debug: 해제된 메모리 읽기로 중단) |
| N-165(2026-12-23, N-158 리뷰) | (0.5.14 뒤 등록, 전부터 있음. 2026-12-23 고침: 반환 검사 `deepRef` · `deepPlace`가 빌림 캡처와 `scope` 호출 결과의 일부를 따라간다. 컴파일 오류. `project_alias_exclusivity.md` '`scope` 호출 결과의 나머지 길' 절) `scope` 메서드가 빌림 캡처를 거쳐 참조 뒤의 빌림을 반환한다: `for self.ds \|&q\|: return q.*.items()`. `&self.h.items()[0]`(`h ^H`)도 반환된다 | 건전성 구멍 · use-after-free | 반환 검사(`isParamRef`)가 holder 없는 빌림 지역을 매개변수로 보는 것으로 추정 | 고침 | 실행 확인(`repro/n165_return_through_borrow_capture.cy`, Debug: 해제된 메모리 읽기로 중단). `&self.h.items()[0]`는 리뷰가 실행 확인 |
| N-166(2026-12-23, N-151 조사) | (0.5.14 뒤 등록, 전부터 있음. 2026-12-23 고침: 정수 리터럴 식을 정확히 계산해 상대나 대상의 타입에 맞추고, 들어가지 않으면 컴파일 오류(`sema_lit.intLitText`). 양쪽 순서와 `const`가 같다. `project_number_operands.md` '정수 리터럴 식' 절) 좁은 정수 옆의 리터럴 식이 그 타입으로 계산되어 조용히 감긴다. `b`가 `byte` 5일 때 `b + 100 * 3`은 런타임에 49(`byte`), `100 * 3 + b`와 `const`의 두 순서는 305(`int`)다. `i8`이면 앞의 것은 'Integer overflow.' panic이다. 맨 리터럴 `300 + b`는 컴파일 오류다. `const A byte = 200 + 50`은 'Expected type `byte`. Found `int`.'이고 런타임 `var`는 된다 | 조용한 오답 · rejects-valid | `semaArithOp`가 오른쪽 리터럴 식에 왼쪽의 정수 타입을 힌트로 주고, 상수 식의 값이 타입에 들어가는지 보지 않는다 | 고침 | 실행 확인(`repro/n166_literal_expr_narrow_int.cy`) |
| N-167(2026-12-23, N-160 리뷰) | (0.5.14 뒤 등록, 전부터 있음. 2026-12-23 고침: `scopeReceiver`가 필드 · unwrap을 지나 호출까지 따라간다. panic. `project_alias_exclusivity.md` '`scope` 호출 결과의 나머지 길' 절) `scope` 호출이 돌려준 구조체 · option에서 꺼낸 빌림(`k := rw(d).p`, `use1(rw(d).p, h)`, `use1(ro(d).?, h)`, `&rws(d).p[0]`)을 지역에 담거나 호출에 넘기면, 다른 참조로 객체를 바꿔도 막지 않아 해제된 메모리를 읽는다. 먼저 `w := rw(d)`로 담으면 막는다. `&E` 인자, 메서드, trait 객체도 같다 | 건전성 구멍 · use-after-free | `sema_alias.scopeReceiver`가 맨 앞이 호출일 때만 따라가고 `.field` · unwrap이면 null이다(읽기) | 고침 | 실행 확인(`repro/n167_scope_result_field.cy`) |
| N-168(2026-12-23, N-160 리뷰) | (0.5.14 뒤 등록, 전부터 있음. 2026-12-23 고침: 뒤 인자가 스크립트 코드를 부르면 컴파일 오류(`checkUnmarkedLater`). `project_alias_exclusivity.md` '`scope` 호출 결과의 나머지 길' 절) 호출의 앞 인자가 빌린 것을 뒤 인자가 해제한다: `two(&go(d)[0], wipes(h))`(`go(scope d ^E)`). 표시는 인자를 모두 평가한 뒤 시작한다. N-162의 `go(d)[set(h)]`와 가깝다 | 건전성 구멍 · use-after-free | 조사 안 함 | 고침 | 실행 확인(`repro/n168_scope_elem_later_arg.cy`) |
| N-169(2026-12-23, N-161 ~ N-168 리뷰) | (0.5.14 뒤 등록, 전부터 있음. 2026-12-23 고침: 함수 값 호출의 결과가 빌림이면 컴파일 오류(`sema_call.checkFuncValueRet`). `project_alias_exclusivity.md` '함수 값 호출의 결과' 절) `scope` 함수를 함수 값으로 부르면(`g := go`, `g(d)[set(h)]`, `for g(d) \|x\|`, `k := g(d).p`) 결과가 빌린 객체를 다른 참조로 바꿔도 막지 않아 해제된 메모리를 읽는다. 지역의 이동 · 변경과 지역을 가리키는 빌림의 반환도 막지 않는다 | 건전성 구멍 · use-after-free | `sema_alias`의 `tempCallUnder` · `scopeArgOf` · `scopeReceiver`와 `sema_borrow`의 `scope` 검사가 `.call` · `.call_trait`만 보고 `.call_ptr` · `.call_union`을 보지 않는다 | 고침 | 실행 확인(`repro/n169_scope_func_value.cy`, Debug: 해제된 메모리 읽기로 중단) |
| N-170(2026-12-23, N-148 리뷰) | (0.5.14 뒤 등록, 전부터 있음. 2026-12-23 고침: 빌림을 반환하는 `return`이 지역을 해제하는 동안 자리를 표시한다) 참조를 값으로 받는 `scope` 함수가 빌림을 반환할 때(`fn pick(scope h ^H) -> scope &int: return &h.xs[qn(^Q{n=1})]`) 그 문장의 임시나 함수의 지역은 빌림을 계산한 뒤에 해제된다. 그 `@deinit`이 `h.xs`를 바꾸면 부른 쪽이 해제된 메모리를 읽는다. `(scope &H)` 수신자는 부르는 쪽 표시가 막는다 | 건전성 구멍 | 값으로 받은 참조의 대상은 부르는 쪽이 호출 동안 표시하지 않고, 함수 안에도 반환값의 표시가 없다 | 고침(2026-12-23, 시험 `memory/alias_return_*`, `concurrency/scope_return_borrow_cancel.cy`) | 실행 확인(`repro/n170_return_borrow_temp_deinit.cy`: `1` 대신 `-6148914691236517206`) |
| N-171(2026-12-23, N-170 리뷰) | (0.5.14 뒤 등록, 전부터 있음. 2026-12-23 고침: 빌림 캡처가 있는 case가 payload의 자리를 표시하고, 캡처를 마지막으로 쓴 문장 뒤에 푼다) `switch b.c: case .s \|&x\|:`가 참조로 잡은 payload를 case 본문이나 `return` 때의 `@deinit`이 다른 참조로 바꿔도(`c.c = Ch.n(5)`) 막지 않아 해제된 메모리를 읽는다. payload가 `str`이면 중단된다 | 건전성 구멍 | 참조 뒤 자리의 `\|&x\|` 캡처를 순회(`noteLoopCapture`)와 달리 `switch`에서는 표시하지 않는다 | 고침(2026-12-23, 시험 `memory/alias_switch_capture_*`) | 실행 확인(`repro/n171_switch_ref_capture.cy`: `7` 대신 `-6148914691236517206`) |
| N-172(2026-12-23, N-170 리뷰) | (0.5.14 뒤 등록, 전부터 있음. 2026-12-23 고침: `scope` 호출의 인자가 빌려 준 슬라이스를 표시하고, 빌림 뒤의 호출과 값 매개변수 원소의 반환은 컴파일 오류) 관리형 슬라이스 원소의 빌림을 `scope` 호출의 결과로 받거나(`r := pick(rs)`) 뒤 호출이 있는 리터럴에 담으면(`P{p=&rs[0][1], k=chg()}`, `return`에서도 같다) 슬라이스의 복사본으로 원소를 바꿔도(`gr[0] = {}`) 막지 않는다 | 건전성 구멍 | `holdSliceBuffers`는 문장이 끝난 뒤 표시하고 `checkNoLaterCall`은 참조 뒤 자리만 본다. 값으로 넘긴 슬라이스에서 `scope` 함수가 무엇을 빌렸는지 부르는 쪽이 모른다 | 고침(2026-12-23, 시험 `memory/slice_share_scope_*` · `slice_share_later_call_*` · `scope_return_value_*`). 원소를 `&` 인자로 직접 넘기는 동안은 표시하지 않는다(문서화된 한계) | 실행 확인(`repro/n172_slice_elem_later_call.cy`) |
| N-173(2026-12-23, N-170 리뷰) | (0.5.14 뒤 등록, 전부터 있음. 2026-12-23 고침: 옮긴 필드 기록을 지역마다 따로 두고, 지역을 선언할 때 지운다) 블록 안 구조체 지역의 필드를 옮긴 뒤(`z := move w.a`) 블록 밖에서 같은 스택 자리의 구조체 지역이 다른 필드를 옮기면(`z := move w.b`) 이중 해제로 VM이 'integer overflow'로 중단된다 | 크래시 | 옮긴 필드 기록(`proc.var_active_struct_fields`)이 스택 번호로 남아 다음 지역이 이어받았다. 기록의 버퍼가 커지면 앞 지역의 기록도 옛 메모리를 가리켰다 | 고침(2026-12-23, 시험 `memory/partial_move_slot_reuse.cy`) | 실행 확인(`repro/n173_moved_field_slot_reuse.cy`) |
| N-174(2026-12-23, N-172 리뷰) | (0.5.14 뒤 등록, 열림, 전부터 있음) 구조체 필드의 옵션 · choice · 벡터 · 맵 안에 있거나 구조체 6겹 아래에 있는 관리형 슬라이스(`rows ?[][]int`)의 원소를 `scope` 메서드가 빌려 주면(`r := t.fst()`) 복사본으로 원소를 바꿔도(`gr[0] = {}`) 막지 않는다 | 건전성 구멍 | `collectHeldSlices`가 구조체 필드만 따라간다. 옵션과 choice는 표시할 때 payload가 있는지 실행 시간에 봐야 한다 | 열림(`docs/docs.md`에 한계로 적음) | 실행 확인(`repro/n174_scope_slice_in_option.cy`: `2` 대신 `-6148914691236517206`) |
| N-175(2026-12-23, N-171 리뷰) | (0.5.14 뒤 등록, 열림, 전부터 있음) 빌림을 담은 리터럴을 지역에 담지 않고 바로 `switch`하거나(`switch V.r(&h.xs[0]):`) 돌면(`for HP{s=h.xs.span()}.s \|x\|:`) 본문이 다른 참조로 자리를 바꿔도 막지 않는다 | 건전성 구멍 | `collectCaptureMarks`와 `markLoopCalls`가 자리와 `scope` 호출만 따라가고 리터럴의 인자는 보지 않는다. 지역에 담은 리터럴(`v := V.r(..)`)은 표시된다 | 열림 | 실행 확인(`repro/n175_switch_literal_borrow.cy`) |
| N-176(2026-12-23, Windows PC 점검) | (닫힘 2026-12-23, `CmdRelay` · `CmdSink`, 시험 `modules/os_cmd_pipe.cy`. `detach`와 함께면 `error.Unsupported`, 사용자 결정) Windows에서 `os.cmd(..).stdout_append(p)`가 파일 끝이 아니라 처음부터 덮어쓴다('old1', 'old2'가 든 파일에 'new'를 더하면 'new', '', 'old2'). `stdout_file(p).stderr_to_stdout()`은 두 스트림이 서로 덮어쓰고, `stderr_to_stdout().read()`는 `error.Unknown` | 데이터 손실 | Zig 0.17.1 `processSpawnWindows`가 `.file` 핸들을 물려주지 않고 다시 연다(위치 0, 파이프는 못 엶). `pipe`는 `CmdRelay`로 고쳤다(`src/std/os.zig`). 나머지도 같은 길로 고쳤다 | 닫힘 | 실행 확인(x86_64 Windows PC, ReleaseSafe) |
| N-177(2026-12-23, Windows PC 점검) | (닫힘 2026-12-23, `cmdCancelReads`, 시험 `modules/os_cmd_pipe.cy`) Windows에서 `os.cmd({'sh', '-c', 'exec sleep 12'}).timeout(time.millis(300)).read()`가 `error.TimedOut`을 12초 뒤에 줬다. 남은 것: 손자 프로세스가 읽지 않는 stdin을 쥐고 파이프가 차 있으면 쓰는 스레드(`cmdFeedInput`, Windows `CmdRelay`)는 여전히 기다린다(`finish` · `destroy`) | 시간 제한 지연 | Zig 0.17.1 `batchCancel`이 Windows에서 읽기를 취소하기 전에 APC를 무한정 기다린다 | 닫힘 | 실행 확인(x86_64 Windows PC) |
| N-178(2026-12-23, CI 멈춤 추적) | (닫힘 2026-12-23, `Pool.runTaskOf` · `beginWait`, 시험 `concurrency/await_queued_server.cy`) spawn 작업의 `await` · `Future.wait_any` · `Fiber.wait_ready` · `scope`가 기다리는 동안 큐에 있는 다른 작업을 그 스레드에서 실행했다. 그 작업이 기다리는 스레드가 뒤에 할 일(접속, 쓰기)을 기다리면 영원히 멈춘다. CI에서 `modules/http_proxy.cy`가 Linux release에서 1시간 넘게 멈춘 까닭이다(서버 둘을 띄우고 첫째를 `await`) | 교착 | `vm.zig` `zAwait` → `worker.zig` `run_queued_task`. fiber의 대기는 같은 까닭으로 큐의 작업을 돌리지 않는다(`project_io_blocking_model.md`). 고침: 기다리는 그 작업이 아직 큐에 있을 때만 직접 돌리고, 아니면 블로킹 호출처럼 워커 자리를 내준다. 워커 한도(256)를 다 쓰면 전처럼 돕는다(`project_spawn_nested_await.md`) | 닫힘 | 실행 확인(`repro/n178_await_runs_other_task.cy`: macOS Debug 4/4, Linux arm64 ReleaseSafe 3/4 멈춤. gdb 스택으로 확인) |
| N-179(2026-12-24, 결정 문서 검토) | (0.5.15 뒤 등록, 열림, 전부터 있음) 계산한 인덱스로 `^T` 원소를 빌려 준 `scope` 호출(`swap(&es[i - 1])`)이나 그 결과를 도는 `for`에서 함수가 `es = {}`를 해도 막지 않는다. 상수 · 지역 인덱스와 빌림을 돌려주지 않는 함수는 panic한다 | 건전성 구멍 | `holdScopeRef`가 원소의 주소를 숨은 지역에 담아 경로에서 컨테이너가 사라진다 | 열림('빌림의 열린 구멍' 절) | 실행 확인(`repro/n179_scope_computed_index.cy`: macOS Debug segfault, 134) |
| N-180(2026-12-24, 결정 문서 검토) | (0.5.15 뒤 등록, 열림, 전부터 있음) `r := via(&j.n)`(`scope n &^N`) 뒤 다른 이름으로 대상을 바꿔도(`j2.n.xs = {}`) 막지 않는다. 바로 빌린 `r := &j.n.xs[0]`과 호출 인자 `chg(via(&j.n), j2)`는 panic한다 | 건전성 구멍 | `collectPlaces`가 자리와 대상을 같은 노드로 적고, `holdPending`이 노드만 비교해 대상을 버린다 | 열림('빌림의 열린 구멍' 절) | 실행 확인(`repro/n180_scope_ref_target_local.cy`: macOS Debug 'Retaining untracked heap object', 134) |
| N-181(2026-12-24, 결정 문서 검토) | (0.5.15 뒤 등록, 열림, 전부터 있음) `hash`를 정의하고 메모리를 소유하는 키로 전역이나 참조 뒤의 맵에 `G[k] += 1` · `G[k].n += 1`을 하면 키의 복사가 실행마다 하나씩 샌다. 단순 대입, `append`, 지역 맵, `str` 키는 괜찮다 | 누수 | 확인하지 않음. `hash`가 없는 키는 새지 않으므로 맵을 찾는 동안의 표시(`markMapEntry`)와 얽힌 것으로 추정 | 열림('빌림의 열린 구멍' 절) | 실행 확인(`repro/n181_map_key_op_assign_leak.cy`: 5번에 `StrBuffer` 5개) |
| N-182(2026-12-24, 소스 주석 검토) | (0.5.15 뒤 등록, 전부터 있음. 2026-12-24 고침) `fn g(%T type, x T)`와 `fn g(a str, b ?int)`에서 `g('ab', 3)`이 'Expected type `type`, found `EvalStr`.'로 끝나고 둘째 오버로드를 시도하지 않는다. `%N int`도 같다. 컴파일 타임 호출(`const A = g('ab', 3)`)은 됐다 | 맞는 프로그램 거부 | `sema_func.matchTemplateArg`의 `template_param` 갈래가 `overloaded`를 보지 않고 `cte.evalCheck`로 바로 보고했다. 컴파일 타임 쪽(`matchTemplateArgCt`)처럼 `evalCtArg`를 쓰고 `.incompat`을 돌려준다 | 고침(2026-12-24, 시험 `functions/call_overload_ct_param*.cy`) | 실행 확인 |
| N-183(2026-12-24, 소스 주석 검토) | (0.5.15 뒤 등록, 전부터 있음. 2026-12-24 고침) `src/tokenizer.cy`가 `%{...}`가 든 문자열의 첫머리에 `stringt` 토큰을 넣지 않고, 끝에서도 `stringt_part`와 `stringt` 대신 보통 문자열 토큰을 넣는다. 시험의 기대값(`'i=??i?E10'`)이 틀린 결과에 맞춰져 있었다 | 조용한 오답(예제 코드) | `if state.has_template_expr:`의 조건이 `src/tokenizer.zig`와 반대였다 | 고침(2026-12-24, `tokenizer.cy` 안의 토큰 이름 검사) | 실행 확인 |
| N-184(2026-12-24, 소스 주석 검토) | (0.5.15 뒤 등록, 전부터 있음. 2026-12-24 고침) `src/tools/vm-test.sh`의 사용법이 머리 주석 뒤의 빈 줄과 `root=...` 줄까지 찍는다 | 도구 출력 | `usage()`가 2 ~ 20줄을 찍는데 머리 주석은 18줄에서 끝난다 | 고침(2026-12-24) | 실행 확인 |
| N-185(2026-12-24, 소스 주석 검토) | (0.5.15 뒤 등록, 전부터 있음. 2026-12-24 고침) `scope` 블록 이름을 다른 방식으로 썼을 때의 오류 문구가 `start` · `spawn` · `active`만 들고, 똑같이 허용되는 `timeout` · `cancel_after`를 빠뜨린다. 매뉴얼의 같은 목록에는 `spawn`이 없었다 | 진단 | `sema_stmt.sema_scope_stmt`의 문구가 `sema_call.zig`가 세는 이름(`noteScopeNameUse` · `noteScopeTimeout`)을 따라가지 않았다 | 고침(2026-12-24, 시험 `concurrency/scope_error_set_borrow_error.cy`) | 실행 확인 |
| N-186(2026-12-24, N-182 수정 중) | (0.5.15 뒤 등록, 열림, 전부터 있음) 템플릿 매개변수 자리의 인자가 실행 시간 값이면(`s := 'ab'` 뒤 `g(s, 3)`, `g`는 N-182의 것) 다음 오버로드로 가지 않고 'Cannot find the symbol `s`.'로 끝난다. 람다와 `{...}` 리터럴도 'This compile-time expression is not supported: `lambda_expr`.'(`init_lit`)로 끝난다. `%T type`이 없는 오버로드를 먼저 정확히 맞는 형태로 부르면 된다(`b int`) | 맞는 프로그램 거부 | `evalCtArg`가 인자를 컴파일 타임 식으로 평가하다 난 오류를 바로 보고한다. 인자가 실행 시간 값인지 먼저 알아내는 길이 없다 | 열림 | 실행 확인(`repro/n186_overload_ct_param_local.cy`) |
| N-187(2026-12-24, N-183 확인 중) | (0.5.15 뒤 등록, 열림, 전부터 있음) N-156의 고침이 `src/tokenizer.cy`에는 없다. `'%{a } %{xs[0]}'`의 `[`가 `left_bracket`이 아니라 `space_left_bracket` 토큰이 된다. 컴파일러(`src/tokenizer.zig`)는 괜찮다 | 조용한 오답(예제 코드) | `tokenizeOne`의 `{` · `}` 갈래가 보간 중에 `after_whitespace`를 지우지 않는다 | 열림 | 실행 확인(`tokenNames`로 토큰 이름을 찍음) |
| N-188(2026-12-24, N-182 리뷰) | (0.5.15 뒤 등록, 열림, 전부터 있음) 템플릿 함수 안에서 타입 매개변수를 오버로드된 템플릿에 넘기면(`fn wrap(%T type)`의 `g(T, 1)`, `g`는 `%T type` 판과 `a str, b ?int` 판) 첫 판이 맞는데도 'A compile-time value of the type `type` cannot be expanded here.'다. `%T type` 판 하나만 있으면 되고, `%N int`의 `n(N, 1)`도 된다 | 맞는 프로그램 거부 | 확인하지 않음. `a str` 판이 `T`를 실행 시간 인자로 평가하다 `ct_inline.zig`에서 보고하는 것으로 추정 | 열림 | 실행 확인(`repro/n188_overload_type_param_arg.cy`) |
| N-189(2026-12-24, N-182 리뷰) | (0.5.15 뒤 등록, 열림, 전부터 있음) 함수의 템플릿 매개변수가 `%S str`, `%F float`, `%N ?int`이면 부를 때 컴파일러가 'Unsupported value hash: .struct_t 23'으로 중단된다(`h('ab', 1)`) | 호스트 abort | `src/template.zig:213`의 해시가 이 타입의 값을 모른다. 선언에서 거부하거나 해시를 더해야 한다 | 열림 | 실행 확인(`repro/n189_template_param_hash.cy`) |
| N-190(2026-12-24, 소스 주석 검토) | (0.5.15 뒤 등록, 열림, 전부터 있음) 호출이 돌려준 공유 빌림으로 쓰는 것을, `scope` 매개변수가 첫째가 아니면 막지 않는다. `fn pick2(n int, scope h &H) -> scope &H`일 때 `pick2(1, h).xs = {...}`와 `pick2(1, h).xs.append(...)`가 컴파일되고, 앞에서 만든 `s := &h.xs[0]`이 해제된 메모리를 읽는다. 순서가 반대인 `pick1(h, 1).xs = {...}`는 'Cannot replace a managed value through a shared borrow. ...'로 막힌다 | 건전성 구멍 | `sema_borrow.placeThroughShared`가 호출의 `args[0]`만 따라간다. 같은 파일의 `borrowsIntoUnmarkedBranch` · `storesManagedGlobal`도 `args[0]`만 본다(이 둘은 시험하지 않음) | 열림('빌림의 열린 구멍' 절) | 실행 확인(`repro/n190_shared_borrow_call_arg.cy`: macOS Debug 'Retaining untracked heap object', 134) |
| N-191(2026-12-24, 소스 주석 검토) | (0.5.15 뒤 등록, 열림, 전부터 있음) 자체 resolver가 없는 C 호스트에서 `use x '<5000자>'`를 만나면 스택이 넘쳐 프로세스가 죽는다. 4,000자까지는 보통의 컴파일 오류이고 4,097자부터 버퍼 밖에 쓴다. `cyber` 명령은 길이를 보는 자체 resolver를 써서 해당하지 않는다 | 메모리 손상(호스트 abort) | `compiler.zig` `default_resolver`가 `params.uri`를 4,096바이트 스택 버퍼에 `@memcpy`하면서 `params.bufLen`을 보지 않는다. 부르는 쪽도 호스트의 resolver가 준 길이로 `buf[0..res_uri_len]`을 자르면서 버퍼 크기와 비교하지 않는다(코드 판독). 고치면 `cyber.h`의 `cl_default_resolver` 주석에서 'does not check `params.bufLen`'을 지운다 | 열림 | 실행 확인(`repro/n191_default_resolver_overflow_host.c`: macOS Debug, 4,097자와 5,000자는 'index out of bounds: index 5000, len 4096' 꼴의 panic 134, 20,000자는 139) |
| N-192(2026-12-24, 소스 주석 검토) | (0.5.15 뒤 등록, 열림, 전부터 있음) `math.mul32`와 `math.clz32`가 `i32` 범위 밖의 값에서 Zig panic 'integer part of floating point value out of bounds'로 프로세스를 끝낸다(`math.mul32(4294967295.0, 5.0)`, `math.clz32(4294967295.0)`) | 호스트 abort | `src/std/math.zig`의 `@as(i32, @intFromFloat(...))`. JavaScript의 `Math.imul` · `Math.clz32`를 따르는 함수이니 ToInt32처럼 2^32로 나눈 나머지를 쓰고 NaN과 무한대는 0으로 한다. 다른 호스트 함수의 같은 변환도 확인한다 | 열림 | 실행 확인(`repro/n192_math_i32_cast.cy`, 134) |
| N-193(2026-12-24, 소스 주석 검토) | (0.5.15 뒤 등록, 열림, 전부터 있음) `Array.ensure_unused_cap(unused)`가 `unused`개의 자리를 만들지 않는다. `Array[int]{1}`에 `ensure_unused_cap(100)`을 부르면 `cap()`이 20이다. 그 뒤의 `append`는 스스로 늘리므로 결과는 맞고, 미리 늘리는 효과만 없다 | 성능(API · 문서 불일치) | `core.cy`가 `self.ensure_cap(cap + 1)`을 부른다. `self.length + unused`여야 한다. 음수 인자와 넘침도 확인한다 | 열림 | 실행 확인 |
| N-194(2026-12-24, 소스 주석 검토) | (0.5.15 뒤 등록, 열림, 전부터 있음) `time.parse_duration('1000000000000000000ns')`(10^9초)가 범위 안인데 `error.Range`다. `999999999999999999ns`는 읽는다 | 조용한 오답(맞는 입력 거부) | `time.cy` `Scan.duration`이 정수부를 18자리까지만 받는다. 19자리가 범위에 드는 단위는 `ns`뿐이다 | 열림 | 실행 확인 |
| N-195(2026-12-24, 소스 주석 검토) | (0.5.15 뒤 등록, 열림, 전부터 있음) Linux에서 `os.num_cpus()`가 늘 'TODO: pop_count' panic이다 | 미구현 | `os.cy`의 Linux 갈래가 affinity 비트를 세지 않는다. 비트를 세거나 `vm.zig`처럼 `std.Thread.getCpuCount`를 쓰는 호스트 함수로 바꾼다 | 열림 | 코드 판독 |
| N-196(2026-12-24, 소스 주석 검토) | (0.5.15 뒤 등록, 열림, 전부터 있음) Windows의 `os.get_env`가 ASCII가 아닌 이름과 값을 틀리게 다룬다 | 조용한 오답 | `os.windows.cy` `getEnvWindows`가 이름의 UTF-8 바이트를 하나씩 UTF-16 단위로 넓히고, 값은 단위마다 아래 바이트만 남긴다. `getEnvAllWindows`처럼 `utf8ToUtf16Le` · `utf16LeToUtf8`을 쓴다 | 열림 | 코드 판독 |
| N-197(2026-12-24, `::` 표기 검토) | (0.5.15 뒤 등록, 열림, 전부터 있음) 타입 아래에 선언한 별칭에 타입 매개변수가 있으면 쓸 수 없다. `type P::Two[K Any] = [2]K` 뒤 `P.Two[int]{1, 2}`는 'Cannot find the symbol `Two` in `P`.'다. core의 `StaticMap.Auto[...]`도 같다. 매개변수가 없는 `type M::Auto = M[int]`는 된다 | 맞는 프로그램 거부 | 확인하지 않음 | 열림 | 실행 확인(`repro/n197_template_alias_member.cy`) |
| N-198(2026-12-24, 전체 검증) | (0.5.15 뒤 등록, 열림, 전부터 있음) 시험 `concurrency/fiber_sleep.cy`가 부하가 큰 컴퓨터에서 가끔 실패한다(80행, 기대 '5 10 20', 실제 '5 20 10'). 검증 두 갈래를 함께 돌린 날 두 번 나왔고, 단독으로는 매번 통과했다 | 시험 체계 | 20 ms와 5 ms fiber를 먼저 띄우고 10 ms fiber를 띄운다. 그 사이가 10 ms 넘게 벌어지면 순서가 바뀐다(추정). 시간 간격을 넓힌다 | 열림 | 실행 확인(로그) |
| N-199(2026-12-24, 소스 주석 검토) | (0.5.15 뒤 등록, 열림, 전부터 있음) C API `cl_vm_freez`가 끝의 0을 뺀 `strlen` 바이트만 해제한다. 0까지 넣어 할당한 블록이면 `cl_vm_memory_used`에 1바이트가 남고 호스트의 `free`가 틀린 크기를 받는다. 저장소 안에서 부르는 곳은 없다 | API · 문서 불일치 | `lib.zig` `cl_vm_freez`가 `std.mem.sliceTo(str, 0)`을 해제한다. 어떤 문자열을 넘기는 함수인지부터 정한다 | 열림 | 코드 판독 |
| N-200(2026-12-24, 소스 주석 검토) | (0.5.15 뒤 등록, 열림, 전부터 있음) 죽은 코드: `ir.Field.member_cont`(`sema_assign.zig`가 쓰기만 함), `TryCtx.track_moves`의 거짓 갈래(만드는 곳 둘이 모두 참), `parser.zig` `parseOptTypeSpec2`의 `.at` 갈래 | 죽은 코드 | - | 열림 | 코드 판독 |

표의 번호 없는 세 행(06장 `17_alias_direct`, F-273 확장, O-14)은 0.5.10 판이 O 항목의 재현으로 실은 것이고, 셋 다 0.5.13에서 닫혀 있다. 0.5.10
판이 이 표 끝에 붙였던 O-15 ~ O-23의 두 플랫폼 요약 행은 뺐다. 그 항목들의 0.5.13 판정과 출력은 5절(O-23)과 9절 끝(닫힌 O 항목)에 있다.

N-1은 결정 문서가 "남은 구멍"으로 이미 적은 것이라 엄밀히는 "알려진 구멍의 첫 실행 재현"이었다. N-2는 F-273과 뿌리가 같지만 F-273은
쓰기와 스레드 종료 뒤의 dangling을, N-2는 두 스레드가 살아 있는 동안의 경쟁을 말한다. 둘은 0.5.11의 `global_addr` 검사(spawn 스레드가 힙 값
전역을 쓰면 panic 'A spawned thread cannot use the global …')로 함께 닫혔다. 힙 값이 아닌 전역(`global n int`)은 spawn 스레드가 그대로 읽고
쓴다(O-1 절의 남은 한계).

같은 꼴이 되풀이된다. N-43 · N-56 · N-142는 모두 결정 문서나 매뉴얼이 "한계"로 적어 두고 등록부의 열린 목록에는 올리지 않았던 것이고,
이번에 돌려 보니 셋 다 rs13에서 segfault였다. 문서화된 한계와 열린 결함을 다른 목록에 두면 무게가 가려진다는 것이 이번 재판정의 관찰이다.

플랫폼. 이 표는 macOS aarch64에서만 다시 돌렸다. 0.5.10 판이 적은 플랫폼 차이(해제 · 미초기화 메모리를 읽은 값, abort의 종료 코드가
macOS는 2차 panic 뒤 SIGABRT 134이고 Linux musl 정적 빌드는 139인 것(S-3), 경쟁 결과의 분포, 컨테이너 안 stdout의 블록 버퍼링으로 프로그램
끝 panic이 앞의 `print`보다 먼저 보이는 것)는 S-2 · S-3과 9절의 표본 재실행에서만 0.5.13으로 다시 확인했다.

### 빌림의 열린 구멍 (2026-12-24)

결정 문서와 이 등록부에 흩어져 있던 것을 모았다. 87c46964의 macOS Debug 빌드로 모두 다시 돌렸다(N-190은 4a43512c). N-181은 누수이고 나머지는 해제된
메모리를 읽는다. 구멍을 닫거나 새로 찾으면 이 표와 해당 행을 고친다. 재현 파일은 `docs/study/repro/`에 있다.

| 항목 | 꼴 | 재현 |
| --- | --- | --- |
| N-179 | 계산한 인덱스로 `^T` 원소를 빌려 준 `scope` 호출: `swap(&es[i - 1])` | `n179_scope_computed_index.cy` |
| N-180 | 지역에 담은 `scope` 호출 결과의 대상: `r := via(&j.n)` | `n180_scope_ref_target_local.cy` |
| N-181 | `hash`를 정의하고 메모리를 소유하는 키의 제자리 연산: `G[k] += 1` | `n181_map_key_op_assign_leak.cy` |
| N-190 | 호출이 돌려준 공유 빌림으로 쓰기: `pick2(1, h).xs = v` | `n190_shared_borrow_call_arg.cy` |
| N-174 | 옵션 · choice · 벡터 · 맵 안의 관리형 슬라이스를 빌려 준 `scope` 호출 | `n174_scope_slice_in_option.cy` |
| N-175 | 빌림을 담은 리터럴을 바로 `switch`하거나 도는 것 | `n175_switch_literal_borrow.cy` |
| N-56 | 호출이 돌려준 슬라이스에 쓰기: `id(xs)[0] = v` | `n56_call_slice_write.cy` |
| N-56 | 계산한 키의 맵이 돌려준 슬라이스에 쓰기: `m[key][0] = v` | `n56_map_key_write.cy` |
| N-56 | 계산한 인덱스 아래의 슬라이스를 빌린 것: `&xs[i - 1][0][0]` | `n56_computed_index_borrow.cy` |
| N-56 | 안쪽 블록에서 처음 빌림을 받은 바깥 지역: `if c: best = &xs[0][0]` | `n56_inner_block_borrow.cy` |
| N-56 | `&`로 원소를 받은 함수가 다른 사본으로 그 원소를 바꿈: `go(&xs[0][0], xs)` | `n56_ref_arg.cy` |
| N-56 | `&&`로 원소를 받은 함수가 그 안을 빌린 채 다른 사본을 바꿈: `go(&&xs[0], v)` | `n56_ex_arg.cy` |
| N-54 | 호출이 돌려준 참조로 원소를 통째로 대입: `getRef()[0] = E{...}` | `n54_call_ref_elem_set.cy` |

### Linux x86_64에서 0.5.13과 0.5.14 견주기

위 표의 "0.5.13" 칸은 macOS aarch64의 판정이다. 같은 재현 파일을 배포 바이너리(Linux x86_64 glibc, `build-670-adade45`와
`build-700-40a22b6`)로 다시 돌려, 플랫폼이 바뀌어도 판정이 서는지와 0.5.14가 무엇을 바꿨는지를 함께 봤다. 아래는 두 판에서 결과가
갈리거나, 둘 다 프로세스를 끝내는 것만 추린 것이다(실행 확인). 종료 코드 134는 SIGABRT, 1은 문구가 있는 panic이나 컴파일 오류다.

| 재현(`repro/`) | 0.5.13 | 0.5.14 | 0.5.14가 바꾼 것 |
| --- | --- | --- | --- |
| `n124_ref_cycle_live_thread.cy` | 134 | 1 | 스레드를 멈춘 뒤 정리한다. 남는 것은 원래의 'Reference cycle' panic이다 |
| `n133_global_take_after_args.cy` | 0, `false` · `0` | 0, `true` · `1` | 제자리 호출이 인자 뒤에 자리를 찾아 값이 새 객체로 간다. 종료 코드로는 보이지 않던 오답 |
| `n134_global_deinit_order.cy` | 1 | 0 | 전역을 선언 역순으로 소멸한다 |
| `n134_session_global.cy` | 134 | 0 | 세션 전역이 세션 끝까지 산다 |
| `n140_switch_fall_int_as_str.cy` | 134 | 1 | 컴파일 오류가 됐다 |
| `n140_switch_fall_str_as_int.cy` | 0, 틀린 값 | 1 | 같은 오류. 반대 방향은 조용한 오답이었다 |
| `n142_map_index_hash_mutates.cy` | 134 | 1 | 자리를 찾는 동안만 유효한 borrow 기록에 걸려 panic한다 |
| `n143_cancel_deinit_panic_host.cy` | 134 | 0 | 취소 중 panic도 문구와 trace를 남기고, 같은 VM을 이어 쓴다 |
| `n43_trait_span_for.cy` | 134 | 134 | 0.5.14에도 열려 있다(그 뒤 고침) |
| `n56_call_slice_write.cy` | 134 | 134 | 그대로 열려 있다 |

0.5.13에서 134인 것 가운데 다섯(N-43 · N-56 · N-124 · N-140 · N-142)를 네 번씩 돌렸고 매번 134였다. use-after-free의 결과는 할당기의 재사용
순서에 달리므로 "늘 죽는다"가 보장은 아니다. 종료 코드 0인 두 행(N-133, N-140의 반대 방향)이 더 고약하다. 시험이 출력까지 대조하지 않으면
아무 신호도 없다. crash만 찾는 퍼저도 이 부류를 놓친다.

### 예제로 보기: 같은 별칭, 잡히는 꼴과 새는 꼴 (N-43)

0.5.14까지의 동작이다. N-43은 그 뒤 고쳐 아래의 새는 꼴도 panic이다.

열린 두 구멍은 규칙이 아예 없는 자리가 아니라, 옆 구문에는 있는 표시가 그 구문에만 없는 자리다. 그래서 조금 고쳐 쓰면 검사가 살아난다.
N-43의 재현은 trait 객체의 메서드가 돌려준 span을 `for`로 돈다. 같은 일을 구체 타입의 필드로 하면 이렇다.

```cy
-- x10_direct_span.cy
type H3:
    xs []str

fn direct(h1 ^H3, h2 ^H3):
    for h1.xs |x|:
        h2.xs = {'zz'}
        print(x.len())

h := ^H3{xs={'a'.repeat(30), 'b'.repeat(30)}}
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

`h1`과 `h2`는 같은 객체를 가리키는 두 `^H3`이다. 이름이 다르므로 지역 단위 borrow 계수로는 충돌이 보이지 않고(06장 4.9), `for`가 순회 대상
`h1.xs`의 자리를 실행 시간 표에 적어 둔 덕에 `h2.xs = …`가 같은 메모리를 보고 panic한다(`markLoop`, `src/sema_alias.zig:1131`). 순회 대상이
필드가 아니라 메서드의 결과여도, 수신자가 구체 타입이면 잡힌다.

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
h := ^H3{xs={'a'.repeat(30), 'b'.repeat(30)}}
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

문구의 borrow 대상이 `h1.xs`에서 `d`로 넓어졌다. 시그니처 `-> scope [&]str`은 "결과가 수신자에 묶인다"까지만 말하므로, 어느 필드인지 모르는 호출자는
수신자가 가리키는 객체 전체를 표시한다. 그러려면 주소와 크기가 필요하고, 크기는 타입 `H3`에서 정적으로 나온다.

`d`가 `^Dyn[Fst]`이면 그 크기를 모른다. 실제 타입이 실행 시간에 정해지기 때문이다. 0.5.13은 이 경우를 둘로 나눴다. 결과를 지역에 담는 꼴은 'A method
of the trait object `d` returns a borrow, which a local or a call that can change the object can not keep: ...' 컴파일 오류로 막는다(`:1032`).
`for`로 바로 도는 꼴은 표시 없이 통과한다. 흔하고 대개 맞는 코드라 오류로 막기 어렵고, 표시하려면 VM이 객체 헤더의 type id로 크기를 찾아야 한다는 것이
결정 문서의 이유다(`docs/decisions/project_alias_exclusivity.md`). 그 자리가 use-after-free로 남았다.

| 순회 대상 | 호출자가 아는 것 | 0.5.13의 처리 |
| --- | --- | --- |
| `h1.xs` | 필드의 주소와 크기 | 필드를 표시, 충돌은 panic |
| `d.items()`, `d ^H3` | 수신자의 주소와 크기 | 객체 전체를 표시, 충돌은 panic |
| `s := d.items()`, `d ^Dyn[Fst]` | 주소뿐 | 컴파일 오류 |
| `for d.items()`, `d ^Dyn[Fst]` | 주소뿐 | 표시 없음, 충돌은 use-after-free |

Rust라면 `items(&self) -> &[String]`의 결과가 살아 있는 동안 `self` 전체가 borrow되고, 그 판정은 lifetime으로 하므로 `dyn Fst`여도 크기가 필요 없다. 대신
`Rc` 두 개로 같은 객체를 바꾸는 코드는 `RefCell`을 거쳐야 하고, 그때의 `borrow_mut()` panic이 Cyber의 이 panic과 같은 자리다.

고칠 때까지 쓸 수 있는 꼴은 span을 꺼내지 않는 것이다. trait에 개수와 원소를 묻는 메서드를 두면 매번 값을 복사해 받으므로, 도는 중에 객체가 바뀌어도
읽을 버퍼가 없다.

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

h := ^H3{xs={'a'.repeat(30), 'b'.repeat(30)}}
viadyn(h, h)
```

```
30
exit=0
```

둘째 반복에서 `count()`가 1을 돌려주어 루프가 끝난다. 안전해진 대가는 반복마다 동적 호출 둘과 원소 복사 하나(`str`은 참조 계수 증가)이고, 순회의
의미도 "시작할 때의 목록"에서 "지금의 목록"으로 바뀐다.

### 예제로 보기: 식의 모양이 검사를 끄는 경우 (N-56)

N-56은 `id(xs)[0] = E{…}`처럼 호출의 결과에 바로 쓰는 대입이다. 결과를 지역에 담기만 해도 결과가 달라진다.

```cy
-- x10_slice_write.cy
type E:
    tags []str

fn id(es []E) -> []E:
    return es

xs := []E{E{tags={'tag long string that is on the heap for sure'}}}
r := &xs[0].tags[0]
ys := id(xs)
ys[0] = E{tags={'replaced long string that is on the heap'}}
print(r.*)
```

```
panic: Cannot change `ys[0]` while a local borrows `xs[0].tags[0]`, which shares its memory: the borrow would point to freed memory. Change it after the last use of that local.

x10_slice_write.cy:11:1 main:
ys[0] = E{tags={'replaced long string that is on the heap'}}
^
exit=1
```

슬라이스 `[]E`를 값으로 돌려주면 버퍼는 복사되지 않고 공유된다. `ys[0]`과 `xs[0]`은 같은 메모리이고, `r`은 그 안의 `tags` 버퍼를 가리킨다. 이 꼴에서는
대입의 뿌리가 지역 `ys`라서 표시와 검사가 모두 붙는다. `id(xs)[0]`에서는 뿌리가 이름 없는 임시 값이라 검사가 견줄 바깥 슬라이스가 없다(`docs/decisions/project_alias_exclusivity.md` '남은 것').
두 프로그램의 데이터 흐름은 같은데 하나는 panic, 하나는 segfault다. 7.1절이 말하는 "검사의 단위가 표면 문법"이 이 차이다. MIR처럼 임시 값에도 이름이
붙은 표현 위에서 검사하면 `id(xs)[0]`과 `ys[0]`은 같은 문장이 된다.

원래 하려던 일이 "바꾸기 전 값을 기억하기"였다면 borrow 대신 값을 잡는 것이 맞는 꼴이다.

```cy
-- x10_slice_write_ok.cy
type E:
    tags []str

fn id(es []E) -> []E:
    return es

xs := []E{E{tags={'tag long string that is on the heap for sure'}}}
old := xs[0].tags[0]
ys := id(xs)
ys[0] = E{tags={'replaced long string that is on the heap'}}
print(old)
print(xs[0].tags[0])
```

```
tag long string that is on the heap for sure
replaced long string that is on the heap
exit=0
```

`old`는 `str` 값의 복사라 참조 계수로 자기 버퍼를 붙들고, `ys[0]` 대입이 옛 `E`를 해제해도 살아 있다. 마지막 줄이 새 문자열인 것이 `xs`와 `ys`가 버퍼를 나눠
갖는다는 증거다.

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

인자를 지역 `v`에 먼저 담은 둘째 `append`는 2가 1보다 앞서므로 3이 나온다. 사용자가 손으로 한 이 재배열을 N-133의 수정은 컴파일러가 하게 했다.
그 수정에서 빠진 것이 인자가 borrow를 돌려주는 호출이다(borrow는 미룬 계산을 담는 `_seq`에 넣을 수 없다. 위 표의 N-136 행). 언어 비교로는, 받는 쪽을 먼저 평가하는 것 자체는 흔한 선택이다(Java, Python은 받는 쪽 객체 참조를 먼저 잡는다).
Cyber에서 문제가 되는 것은 필드 대입 `R.xs = f()`는 새 객체에 쓰고 `R.xs.append(f())`는 옛 객체에 쓴다는 비일관성이다. 어느 순서든 하나로 정해져 있으면
함정이 아니라 규칙이다.

## 7. 결함 계통 분석

닫힌 242건과 열린 항목을 증상이 아니라 "어느 설계 선택이 그 결함을 가능하게 했는가"로 묶는다. 한 결함이 두 계통에 걸치면 더 가까운
쪽 하나에만 넣었다(F-11은 G가 아니라 M, F-158은 I가 아니라 B, F-166 · F-172는 A가 아니라 C). 건수는 표에 적은 닫힌 F 번호의 수이고, 열린
항목은 따로 적었다. 묶음의 근거가 되는 코드 위치는 각 소절에 있다(adade453 기준으로 다시 찾음, 코드 판독). 닫힌 F 항목의 묶음은 0.5.10 판 그대로이고,
"0.5.13에 열린 항목" 칸과 7.11절이 0.5.13의 상태다(닫힌 O 항목은 괄호 안에 적었다).

| 계통 | 설계 선택 | 닫힌 항목 | 건수 | 0.5.13에 열린 항목 |
| --- | --- | --- | --- | --- |
| A. 단일 전진 통과 borrow checking의 규칙 누락 | borrow · move를 sema가 AST → IR 한 번의 전진 통과로 검사, CFG 위 dataflow 없음 | F-14 · F-25 · F-100 · F-105 · F-162 · F-164 · F-165 · F-167 ~ F-170 · F-173 · F-174 · F-182 · F-183 · F-194 · F-216 · F-221 · F-227 · F-228 · F-239 · F-257(건전성 구멍 22), F-260 · F-261 | 24 | S-5(부분), N-43 · N-56 · N-142, N-136 · N-138, N-88(닫힘: O-3 · O-4) |
| B. 스택 이동 뒤 내부 포인터 | 스레드 스택을 연속 배열로 키우며 옮기고, `&T`는 그 안의 raw 주소 | F-01 · F-02 · F-10 · F-104 · F-136 · F-140 · F-156 ~ F-159 | 10 | 없음 |
| C. 사용자가 닿는 컴파일러 assert | 파서가 sema보다 넓게 받고, sema · bc_gen의 불변식 위반을 `panic`으로 처리 | F-12 · F-81 · F-89 · F-91 · F-92 · F-94 · F-103 · F-115 · F-117 · F-131 · F-149 · F-166 · F-172 · F-205 · F-223 · F-226 · F-238 · F-247 · F-250 · F-267 · F-270 | 21 | S-4, N-140(타입 검사의 빈칸, 0.5.13 뒤 고침) |
| D. 두 번째 해석기(cte) | 컴파일 타임 평가를 AST 해석기로 따로 구현 | F-20 · F-28 · F-112 · F-153 · F-197 · F-206 · F-207 · F-219 · F-242 · F-268 ~ F-272 | 14 | N-141(0.5.13 뒤), N-146(닫힘: O-20) |
| E. 실패 원자성 없는 세션 컴파일 | `persist_main` 세션이 컴파일러 상태를 이어 쓰고, 실패한 컴파일을 되감지 않음 | F-04 · F-05 · F-114 · F-118 · F-120 · F-177 · F-199 · F-202 · F-203, 0.5.10의 'Func already completed' | 9 + 1 | S-7, N-135, N-134(0.5.13 뒤 고침), N-143 |
| F. 라이브러리로 쓴 복사 · 소멸 의미 | `@copy` · `@destruct`를 core.cy 템플릿이 `type.info` 종류로 갈라 구현 | F-26 · F-74 · F-79 · F-102 · F-148 · F-155 · F-161 · F-175 · F-233 · F-249 | 10 | 없음 |
| G. 고정 폭 인코딩 | IR · 바이트코드 · 토큰 필드를 u8 · i16 · u16 · 24비트로 압축 | F-08 · F-09 · F-24 · F-147 · F-190 | 5 | N-127 · N-128(부분)(닫힘: O-17) |
| H. 좁은 값의 64비트 칸 | `i8` · `i32` · `byte` 등을 64비트 칸에 두고 나머지 비트를 정의하지 않음 | F-82 · F-84 · F-85 · F-86 · F-87 | 5 | 없음(닫힘: O-21) |
| I. fiber 취소 패드 | 취소를 호출 지점마다의 cancel pad로 unwind | F-106 · F-107 · F-108 · F-110 | 4 | N-65 · N-69 · N-71 · N-81(누수), N-137, N-96(부분), N-143 |
| J. 전역과 스레드 | 전역은 VM에 하나, 힙은 스레드마다, spawn은 인자만 검사 | F-188 · F-193 | 2 | N-124(0.5.13 뒤 고침), N-125 · N-126 · N-139(닫힘: O-1 · O-2) |
| K. 임시 끌어올림과 평가 순서 | sema가 임시를 앞 문장으로 끌어올림 | F-98 · F-176 · F-184 · F-191 | 4 | N-80 · N-81, N-133(0.5.13 뒤 고침) |
| L. 표면 문법의 우선순위 · 모호성 | Python에서 온 키워드 연산자와 C 계열 기호 연산자의 혼합, 괄호 없는 호출 · 타입 표기 | F-123 · F-154 · F-235 · F-244 · F-254 | 5 | 없음 |
| M. C로 쓴 VM의 undefined behavior · 플랫폼 상수 | `vm.c`의 정수 연산을 C 의미에 맡김, 아키텍처별 상수 | F-11 · F-99 · F-143 · F-152 · F-160 · F-220 · F-222 · F-258 · F-263 | 9 | S-1 · S-2(닫힘: O-22) |
| N. 구문 자리에 둔 신뢰 경계 검사 | 권한은 위험한 구문의 열거(`deny_*`)로, FFI 결과 검사는 직접 호출 자리에만 | F-06 · F-130 | 2 | S-6, N-145(닫힘: O-14 · O-15) |
| O. 단일 통과 안의 투기적 재분석 | 타입을 모르는 본문 · 인자를 한 번 분석해 보고 버린 뒤 다시 분석 | F-213 | 1 | O-23(부분), S-9(닫힘: O-19) |

나머지(진단 문구, API · 문서 불일치, 기능 결손)는 계통이라 부를 만한 공통 원인이 없다. O-16(vector 리터럴)과 O-18(탭 문구)은 한 자리의
실수이고 계통에 넣지 않았다(둘 다 0.5.11에서 닫힘). N-83(pinned 클로저의 함수 포인터 사본 누수), N-103(`never` 문구), N-144(fiber 스택 성장의
제곱 비용. B의 "옮기는 스택"이 낸 성능 쪽 대가다), N-147(시험 등록)도 계통 밖에 두었다.

### 7.1 A. 단일 전진 통과 borrow checking

메커니즘. borrow 상태는 sema가 지역마다 공유 · 배타 계수로 들고 다닌다(`src/sema_borrow.zig:966` `bindBorrowLocal`, `:1058`
`unbindBorrowLocal`). 지역에 담는 borrow는 `checkBindBorrow`(`:1363`)가, 필드 · 원소에 넣는 borrow의 lifetime은 `checkFieldBorrowOutlives`(`:1613`)가,
shared borrow(`&T`)를 거친 쓰기는 `placeThroughShared`(`:1249`) · `readThroughShared`(`:1222`)가 본다. lifetime의 끝은 이름의 마지막 사용이다. 결정 문서는
"IR 위 역방향 활성 분석을 따로 만들지 않는다"고 적었다(`docs/decisions/project_last_use.md` 결정 A). sema가 앞에서부터 상태를 따라가고,
뒤에서 다시 쓰면 오류로 잡는 방식이다.

결함이 생기는 꼴. borrow를 만들어 내는 표면 구문이 늘 때마다 "이 식의 결과는 누구를 borrow하는가(주인)"를 전파하는 규칙을 그 구문에 따로
써야 한다. 등록부의 구멍은 거의 모두 그 규칙이 빠진 구문이다: 옵션 감싸기 · `if` 식 · 필드 대입(F-165), 여러 갈래 식(F-170 · F-173 · F-174),
`switch` 캡처(F-172), 클로저 캡처(F-162), 템플릿 함수 호출(F-182), `[N]&T`(F-183), span(F-221), choice payload(F-227), 제너레이터의 `yield`
(F-228), 람다 반환(F-239), `?.`(F-257), 맵 자리(F-260 · F-261), 그리고 borrow를 받는 진입점이 하나 더 생긴 fiber(F-100 · F-105). 0.4.16의
"남은 구멍 조사"는 뿌리를 R1 · R3 ~ R6의 다섯으로 정리했다(exclusive borrow(`&&T`)를 담은 컨테이너를 공유로 셈, 힙 버퍼 속 borrow, 지역당 주인 하나, 공유를
거친 `&&`, `&T`로 쓰기). F-168이 R1 · R3 · R4 · R5를, F-169가 R6을
닫았다. 둘 다 깨지는 변경이었다(R6은 저장소에서 179곳 이상을 고침).

비교. Rust의 borrow checker는 MIR 위에서 돈다. 표면 문법은 HIR → MIR lowering에서 place · rvalue · 기본 블록 몇 종류로 줄어들고,
NLL(RFC 2094, 2017)은 그 CFG 위의 liveness로 region을 계산한다. 새 문법이 생겨도 MIR로 내려가면 같은 검사가 적용되므로, 검사해야 할
대상이 표면 구문의 수가 아니라 MIR 연산의 수로 묶인다(lowering이 틀리면 Rust에서도 구멍이 난다. 다만 그때 고칠 곳은 lowering 하나다).
Cyber는 sema 단계의 이름 · 문장 텍스트로 lifetime을 끊는다. 비용은 낮다(추가 패스 없음, 컴파일 시간에 거의 영향 없음). 대신 각 구문이 검사의
증명 의무를 하나씩 진다. 이 차이가 건전성 구멍 22건이 한 번에 닫히지 않고 구문마다 하나씩, 아홉 릴리스(0.4.4 ~ 0.5.7)에 걸쳐 나온 이유다.

동적 보완. 정적 검사가 이름을 넘지 못하는 곳(전역, `^T` 별칭)은 0.5.8 ~ 0.5.9에서 실행 시간 배타성 표시로 막았다(`src/sema_alias.zig`,
`project_alias_exclusivity.md`). Swift SE-0176의 동적 exclusivity enforcement와 같은 방향이다. 다만 기록의 lifetime을 문장 · 호출 경계로
근사해서, 0.5.10에서는 지역에 담은 borrow에는 너무 짧고(O-3, use-after-free와 호스트 abort) 조건식의 borrow에는 너무 길었다(O-4, 오탐). 둘은
0.5.11에서 닫혔다. 지역에 담은 borrow는 그 지역이 사는 동안 표에 남고(`ed97994f`), 조건식의 기록은 조건이 끝나면 지운다(`176ca913`). 정적 검사가
lifetime을 소스 텍스트로 근사하는 쪽의 오차는 안전 쪽으로만 난다(S-5. 0.5.11이 주석과 문자열은 뺐고 리터럴 필드 이름 · 같은 철자의 lambda
매개변수는 남았다). 동적 표는 0.5.11 ~ 0.5.13에 크게 넓어졌고(`sema_alias.zig` 288줄 → 3,000줄, 06장 4.9), 표시가 닿지 않는 자리마다 구멍이
하나씩 나왔다: 슬라이스 사본(N-56), trait 객체의 span 순회(N-43), builtin이 부르는 사용자 훅(N-5 · N-142), 루프 캡처(N-64 · N-73). 정적 lifetime과
동적 기록을 한 lifetime 모델로 잇는 것이 남은 연구 과제다.

### 7.2 B. 스택 이동 뒤 내부 포인터

메커니즘. 스레드 스택은 `Value` 배열이고 넘치면 새 배열로 옮긴다(`src/thread.zig:1412` `growStackAuto`, `:1499` `growStackPrecise`).
`&T`는 그 배열 안의 raw 주소다. 옮길 때 고칠 포인터를 찾으려고 코드 생성기가 호출 지점마다 포인터 칸의 배치를 남긴다
(0.5.13은 `src/mir_bc.zig:2291` `setSiteLayout`이 그 지점에 살아 있는 MIR 지역으로 계산하고 `src/bc_emit.zig:1399` `push_site_ptr_layout`,
`:854` `mark_stack_ptr_regs`가 적는다. 0.5.10까지는 `bc_gen.zig`가 같은 일을 했다). 이 stack map에 빠진 칸이 하나라도 있으면 옮긴 뒤 옛 스택을
읽는다.

결함이 생기는 꼴. 포인터가 놓일 수 있는 새 표현이 생길 때마다 stack map을 넓혀야 했다: main 프레임과 간접 호출(F-10), `&&T` 지역 · struct
안 포인터(F-104), pinned closure의 캡처(F-136), choice payload(F-140 · F-157), wasm32의 반쪽 레지스터(F-156 · F-159), 취소된 fiber의
프레임(F-158), 제너레이터 프레임(F-01 · F-02). F-140과 F-159는 특히 교훈적이다. choice의 같은 칸이 case에 따라 포인터이기도 정수이기도
해서, 태그를 보지 않고 고치면 정수 값을 바꿔 버린다. 그래서 칸마다 태그 조건을 함께 기록한다(0.4.11).

비교. Go는 1.3에서 segmented stack을 버리고 contiguous stack으로 바꿨고, 스택을 복사할 때 컴파일러가 낸 정밀한 pointer bitmap으로 포인터를
고친다. 같은 설계이고 같은 의무(모든 포인터 칸을 아는 것)를 진다. Go에는 태그 없는 union이 없어 F-140 꼴의 모호성이 생기지 않는다.
대안은 고정 크기 스택 + guard page(Rust 네이티브 스레드), 프레임을 힙에 두는 stackless coroutine, borrow를 (base, offset)으로 표현하는 것이다.
Cyber는 깊은 재귀와 많은 fiber를 같이 싸게 하려고 옮기는 스택을 골랐고, 그 대가가 이 계통이다. 0.5.10 판은 "0.4.13 이후 새 항목이 없으므로
수렴한 것으로 보인다"고 적었지만 틀렸다. 0.5.12의 MIR이 레이아웃 계산을 새로 쓰면서 같은 꼴이 다시 나왔다: C 콜백 아래의 스택 이동(N-77),
인라인 · 합친 칸의 포인터(N-86 · N-89 · N-95)가 모두 0.5.12 ~ 0.5.13에서 닫혔다. 수렴은 표현 집합이 아니라 생성기 구현에 대한 것이었다. 성능 쪽
대가도 하나 드러났다(N-144: 스택을 옮길 때마다 멈춘 fiber 전부를 걷는다).

### 7.3 C. 사용자가 닿는 컴파일러 assert

파서가 받은 모양을 sema가 다 다루지 않거나(F-89 · F-92: 매개변수 · 캡처 자리의 이름 아닌 식), 선언 해석 중의 반쯤 만든 상태를 읽거나(F-205 ·
F-267 · F-270), 내부 불변식을 `std.debug.panic` · `unreachable`로 처리한(F-81 · F-94 · F-172 · F-226) 경로다. 임베딩 런타임에서는 컴파일러
panic이 호스트 abort다. rustc는 같은 상황을 ICE(internal compiler error)로 보고하고 컴파일을 끝내지만 별도 프로세스라 호스트를 죽이지 않는다.
Cyber는 같은 주소 공간이라 모든 AST 모양에 오류 경로가 있는 total한 sema가 필요하다. 0.4.4 ~ 0.4.5에서 이 계통을 몰아서 컴파일 오류로
바꿨고, 언어 서버(키 입력마다 치다 만 소스를 받음, F-117)가 이 경로의 퍼저 역할을 했다.

### 7.4 D. 두 번째 해석기

컴파일 타임 평가(cte)는 함수 본문의 AST 문장을 직접 해석한다(`src/cte.zig:29` `evalFunc`, `:59` `evalFuncBody`). 런타임은 같은 함수를
IR → 바이트코드 → VM으로 돈다. 두 구현이 같은 의미를 따로 구현하므로 어긋남이 조용한 오답이 된다: 복합 대입을 버림(F-20, 런타임 15, const
5), float × 정수 상수의 비트 재해석(F-197), 0 나누기 · overflow가 Zig panic으로 호스트를 끝냄(F-206 · F-219), `#var` 타입 무시(F-242), 템플릿
깊이 제한을 호출 깊이에 씀(F-268). 비교: Rust의 CTFE는 codegen과 같은 MIR을 Miri 계열 해석기로 돌려 의미를 공유한다. Clang의 constexpr
평가기(`ExprConstant.cpp`)는 Cyber처럼 AST 해석기이고 런타임 의미와 따로 유지된다. Zig의 comptime은 Sema가 ZIR을 해석하며 같은 분석기가
런타임 코드도 만든다. Cyber의 대안은 cte를 VM 위에서 바이트코드로 돌리는 것인데, 선언 해석 중(타입이 아직 다 정해지지 않은 때)에 코드
생성을 해야 한다는 순환이 걸린다. 의미만이 아니라 자원 제한도 두 번 구현해야 한다는 것이 O-20이었다. VM의 fuel · interrupt · 스택 한도는
cte에 닿지 않아, 0.5.11이 cte에 평가 예산을 따로 넣어 닫았다(`project_compiler_limits.md`). 0.5.11 ~ 0.5.13의 N 항목에도 이 계통이 이어진다
(N-22 · N-33 · N-34 · N-40의 cte 쪽 어긋남, 84825676 뒤의 N-141, N-40의 수정이 만든 Debug 비용 N-146).

### 7.5 E. 실패 원자성 없는 세션 컴파일

`persist_main` 세션은 앞 eval의 컴파일러 상태(심볼, 템플릿 인스턴스, 컴파일 타임 힙) 위에 다음 eval을 컴파일한다. 실패한 컴파일은 반쯤
만든 상태를 남긴다. 고친 방식은 대부분 되감기가 아니라 "다음 컴파일이 이어서 완성" 또는 "처음부터 reset"이었다(`src/compiler.zig:241`
`first_compile_failed`, `:254` `last_compile_failed`, F-119 · F-120의 "Complete what a failed compile left in caches"). 0.5.10의 고침(코드
생성 도중 실패한 컴파일 뒤 'Func already completed')도 같은 계통이다. 비교: Roslyn은 불변 `Compilation` 스냅샷에서 새 컴파일을 만들고,
rust-analyzer는 salsa의 revision 기반 질의 DB로 실패를 격리한다. `project_compile_alloc_failure.md` "남은 것"이 "컴파일을 세션의 사본 위에서
하는 쪽"을 후보로 적었다. 0.5.13에도 같은 계통이 나왔다. 세션에서 실패한 템플릿 확장이 다음 입력을 실패시키던 것(N-131,
`compiler.dropFailedExpansions`로 닫힘), 세션 · 다시 쓰는 VM의 전역 수명(N-134 · N-135), 정리 도중의 panic이 VM을 `unwinding` 상태로 남기는 것(N-143)이다.

### 7.6 F. 라이브러리로 쓴 복사 · 소멸 의미

값의 복사 · 소멸은 컴파일러가 만든 glue가 아니라 core.cy의 템플릿이 `type.info`의 종류로 갈라 구현한다. 종류 하나를 빠뜨리면 그 종류는
비트 복사가 된다: `^Dyn` 복사가 retain을 빠뜨림(F-74), NoCopy 원소의 vector가 `no_copy`를 물려받지 않음(F-233), 지역 `^T`를 `^Dyn`으로
감쌀 때 `semaOwn` 없음(F-249), 필드 기본값의 전역 공유(F-175), `p.* = r`(F-161). Rust의 drop glue와 `Clone` derive, C++의 special member
function, Swift의 value witness table은 컴파일러가 모든 타입 종류에 대해 빠짐없이 만든다. 라이브러리 방식은 확장 가능하지만
`#switch`의 완전성(exhaustiveness) 검사가 없어 빠진 갈래가 조용히 기본 동작으로 떨어진다.

### 7.7 G · H. 표현 폭

G는 IR · 바이트코드를 작게 하려고 고른 필드 폭(지역 id u8, 점프 i16, 문자열 길이 16비트, `Init.nargs` u8)이 넘칠 때의 무검사 캐스트다.
닫힌 다섯은 모두 한계를 컴파일 오류로 보고하는 것으로 닫았다(`src/chunk.zig:769` `checkJump`, `src/sema_local.zig:284` 'Too many local
variables.', `docs/decisions/project_compiler_limits.md`의 한계 표). Lua가 레지스터 · 지역 수 한계를 컴파일 오류로 내는 것과 같은 선택이다.
같은 꼴이 0.5.10의 토큰에 하나 남아 있었다. 시작 위치 24비트를 formatter만 검사했고(O-17), 0.5.11이 tokenizer에서 16 MiB 넘는 소스를 TokenError로
거절해 닫았다. 0.5.11 ~ 0.5.13은 한도를 더 채웠다(값 크기 65535바이트 N-24, 큰 리터럴 N-127, 산술 체인 N-128. 뒤의 둘은 남은 한도가 행에 있다).
H는 좁은 정수를 64비트 칸에 두고 상위 비트를 쓰레기로 두는 표현에서 나왔다. F-82 · F-84는 상위 비트를 보는 연산(`/` `%` `>>`, float 변환)이
확장 없이 돈 조용한 오답이고, F-85 ~ F-87은 같은 표현에서 좁은 타입의 갈래(`**`, `~`, `Map` 키)를 아예 구현하지 않은 rejects-valid다. 고친
방식은 "쓰는 자리에서 확장"이다(0.5.13은 `src/mir_bc.zig:1981` `widthBin`. 0.5.10까지는 `bc_gen.zig`의 `gen_width_binop` · `gen_i2f`). LLVM의 정수 type legalization(promote)이 같은
방식이고, RV64의 W 명령은 반대로 정의 자리에서 부호 확장해 정규형을 유지한다. 쓰는 자리 확장은 정의가 싸고 사용 자리를 모두 알아야 한다.
같은 선택이 struct의 칸에도 있어서, 좁은 필드가 든 워드의 나머지 바이트는 초기화되지 않았다(O-21, 0.5.11에서 닫힘: 값을 만들 때 빈칸을 0으로, `src/bc_emit.zig:1427` `push_zero_gaps`). 레지스터에서는 모든 사용 자리가
컴파일러 안에 있지만, 메모리의 struct는 raw pointer · FFI라는 컴파일러 밖의 사용 자리를 갖는다.

### 7.8 I · J · K. fiber, 스레드, 평가 순서

I는 취소를 호출 지점마다의 cancel pad로 unwind하는 설계에서, 인라인이 패드를 잃거나(F-107) 패드 안의 `@deinit`이 다시 멈추는(F-106 · F-108)
경로다. 패드 안에서 스택이 옮겨지는 F-158은 B에 넣었다. C++ 예외의 landing pad와 같은 구조이고, Kotlin coroutine처럼 취소를 예외로 표현하지
않아 생긴 특수 경로들이다. J는 O-1 · O-2였다. F-188(spawn 결과를 부모 힙에 잠금 없이 복사)과 F-193(sync state 누적)은 값의 이동 경계에서
닫았고, 전역이라는 두 번째 공유 경로는 0.5.11이 실행 시간 검사(`GLOBAL_ADDR`: spawn 스레드가 힙 값 전역을 쓰면 panic)로 닫았다. 0.5.13의
`s.spawn`(scope 스레드)이 이 계통에 새 표면을 더했고, 남은 것은 스레드의 끝과 정리가 겹치는 자리다(N-124 · N-125 · N-126 · N-139). I의
cancel pad도 MIR에서 CFG 간선으로 다시 쓰이며 누수 넷(N-65 · N-69 · N-71 · N-81)과 N-137 · N-143을 남겼다. K는 sema가 임시를 앞 문장으로 끌어올리며 왼쪽 → 오른쪽 순서를 바꾼 것이다
(`project_eval_order.md`가 왼쪽 → 오른쪽으로 정함). C는 피연산자 · 인자의 평가 순서를 정하지 않고, C++은 C++17이 일부 연산자의 순서를
정한 뒤에도 함수 인자 사이의 순서는 정하지 않았다. Java · C#은 정했다. Cyber는 정했으므로 끌어올림이 순서를 보존해야 한다는 의무가 생겼다. 0.5.13은 대입의 순서를 "키 → 우변 → 자리"로
정했고(N-57 · N-79, `sema_assign.StorePlace`), 남은 어긋남은 N-80 · N-81과 0.5.13 뒤에 고친 N-133이다.

### 7.9 M · N · O. 열린 항목이 드러낸 계통

M은 `vm.c`가 정수 연산의 의미를 C에 맡긴 자리다. C의 undefined behavior(0으로 나누기, `INT64_MIN / -1`, 폭 이상의 시프트, 범위 밖 float →
int)는 대상 명령의 동작이 우연히 같으면 드러나지 않다가 다른 아키텍처나 최적화에서 갈린다. 0.5.0이 나눗셈과 float 변환을 정의된 panic으로
바꿨고(F-220 · F-222), 시프트 횟수가 남아 있었다(O-22, 0.5.11에서 닫힘: 폭 이상이면 0으로 정의, `src/vm.c:1750` `CASE(LSL)`). Java · Go · WebAssembly처럼 언어 명세가 모든 정수 연산의 결과를 정하고
구현이 그것을 명시적으로 계산하는 쪽이 이 계통을 닫는 길이다.

N은 0.5.10 판에서 이름이 붙은 계통이다. 신뢰 경계의 검사를 "경계를 넘는 모든 값"이 아니라 "경계를 넘는 것으로 알려진 구문"에 두었다.
권한은 `deny_raw_ptrs` · `deny_spawn` · `deny_ffi`가 각각 타입 · 키워드 · extern 호출이라는 구문을 막는 열거이고(F-06을 닫은 방식), 열거에
없는 효과인 컴파일 타임 파일 읽기는 통과했다(O-14, `src/builtins/meta.zig:577` `load_`). FFI 결과의 error set 검사는 직접 호출 자리에만 붙어, 함수가
값이 되어 넘어가는 경로를 놓쳤다(O-15). 둘은 0.5.11에서 닫혔다. `meta.load`는 main 소스 디렉터리 밖의 경로를 거절하고, `chk_err_set`은 함수 값 ·
함수 union · trait 경로의 호출에도 붙는다(`src/mir_bc.zig:2236` 부근). 다만 둘 다 빈칸 하나를 메운 것이고 검사의 단위는 그대로 구문이다. 면제 판정은
여전히 uri 이름과 `is_builtin` 둘로 갈려 있고 대상 모듈이 늘었다(S-6: `retry` · `url` · `glob`). A와 같은 병이다.
검사의 단위가 구문이면 구문이 늘 때마다 빈칸이 생긴다. 대안의 계보는 capability다. 권한을 금지 목록이 아니라 전달되는 값으로 표현하면
(object-capability 모델. 08장 8절 1번이 `project_error_sets.md`의 R 채널과 이은 것) 받지 않은 권한은 구문과 무관하게 쓸 수 없다.

O는 03장 4.2가 "통과는 하나지만 국소적으로 투기한다"고 부른 패턴의 비용이다. 결과 타입을 추론하는 lambda는 본문을 검사해 보고 버린 뒤
다시 검사하고, overload는 후보마다 인자를 다시 분석하며, 모호성 검사는 probe로 후보를 맞춰 본다. 재분석이 중첩되면 곱으로 늘고(O-19, 0.5.11이 추론 결과를 메모해 닫음),
재분석에 부작용이 있으면 건너뛰어야 해서 검사에 빈칸이 생기며(O-23. 호출식 인자는 0.5.11에서 닫혔고 연산 · `if` 식 인자는 남았다. 닫힌 F-213은
반대로 템플릿 후보의 probe가 낸 거짓 모호 오류였다), 버린 분석의 흔적이 남는다(S-9, N-31). 대안은 분석을 부작용 없는 질의로 만들어 메모하는 것(rustc의 query 시스템이 가는 방향)인데, AST → IR을
한 통과로 만들며 문장을 끌어올리는 Cyber sema의 구조와 부딪친다.

### 7.10 설계자에게 주는 패턴

- 검사의 단위가 표면 문법이면 문법이 늘 때마다 구멍이 는다(A, C, L, N). 검사 단위를 작은 중간 표현이나 경계를 넘는 값 자체로 내리면
  구멍이 문법 수에서 IR 연산 수로 줄어든다.
- 표현을 아끼는 선택(옮기는 스택, 좁은 칸, 압축 필드, 라이브러리 복사 의미)은 모두 "모든 사용 자리를 안다"는 증명 의무를 남긴다(B, F, G,
  H). 의무를 기계적으로 만드는 장치(stack map 생성기, 완전성 검사, 한계 검사)가 생긴 뒤에야 계통이 수렴했다.
- 같은 의미를 두 번 구현하면 어긋난다(D). 의미만이 아니라 자원 제한도 두 번 구현해야 한다(O-20). 세션처럼 상태를 이어 쓰면 실패의
  원자성이 따로 필요하다(E).
- 의미를 구현 언어에 맡긴 자리는 그 언어의 undefined behavior를 물려받는다(M). 지금 값이 맞아 보여도 정의가 없으면 결함이다.

### 7.11 0.5.11 ~ 0.5.13이 계통에 한 일

N 항목 147개를 같은 계통으로 읽으면 세 가지가 보인다(행의 "뿌리" 칸으로 나눈 근사다. F 항목처럼 하나씩 계통을 매기지는 않았다).

- A는 정적 규칙에서 동적 표로 무대를 옮겼을 뿐 같은 병이다. 0.5.11의 "빌림 마감"은 정적 검사의 빈칸(N-42 · N-46 · N-52 ~ N-55의 back-edge ·
  깊은 borrow)과 동적 표의 빈칸(N-5 · N-6 · N-16 · N-43 · N-56 · N-61 · N-64 · N-73)을 구문 하나씩 닫았다. 표시가 닿는 구문을 열거하는 방식이라,
  열거에서 빠진 자리(trait 객체의 span, 호출이 돌려준 슬라이스, borrow를 돌려주는 builtin 메서드 안의 사용자 훅)가 0.5.13에 열려 있다(N-43 ·
  N-56 · N-142). 반대쪽 오차는 오탐이다(N-138, 자리 자체의 borrow `r := &h.xs`).
- 코드 생성기를 다시 쓰면 닫힌 계통이 다시 열린다. 0.5.12의 MIR은 B(스택 map: N-77 · N-86 · N-89 · N-95), I(cancel pad: N-65 ~ N-75 · N-81 ·
  N-96 · N-137), K(평가 순서: N-57 · N-79 · N-80 · N-81 · N-133 · N-136)의 항목을 한꺼번에 냈다. 대부분은 조각마다의 리뷰가 바로 잡았고
  (0.5.12에 21개, 0.5.13에 40개 닫힘), 남은 것은 cancel 경로의 누수와 평가 순서 몇이다. 트리 경로를 지운 뒤(0.5.13)로는 두 생성기의 차분
  비교를 더 쓸 수 없다.
- E와 J는 "끝"에서 만난다. 프로그램 · eval · 스레드 · fiber가 끝날 때의 정리 순서가 0.5.13의 무거운 항목을 냈다: 전역 소멸 순서와 세션(N-134 ·
  N-135), 순환 panic과 살아 있는 스레드(N-124), 취소 중 `@deinit`의 panic(N-143), 시작 안 된 `Thread`(N-125). 정상 경로의 의미는 시험이 촘촘하고,
  정리 경로는 경우의 수가 곱으로 늘어 시험이 성기다.

N-140은 어느 계통에도 깔끔히 들지 않는다. 타입 검사 자체의 빈칸(이어지는 `case`의 payload 타입을 맞춰 보지 않음)이고, 0.5.10에도 있었는데 세
번의 재판정과 리뷰가 지나쳤다. 건전성 구멍이 borrow 쪽에만 있다고 보고 탐침을 그쪽에 모은 것이 이유로 보인다.

## 8. 발견 경로와 방법론의 변화

등록부 행의 "발견 경위" 칸을 키워드로 나눈 근사치다.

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

0.4.18(`docs/releases/0.4.18.md` 5행: 두 번의 `/code-review high`), 0.5.2(같은 문서 5행: `0.4..0.5.1` 전체 리뷰에서 15건), 0.5.6(0.5.2
리뷰에서 미룬 여덟 가지 F-239 ~ F-246), 0.5.7(149행: `/code-review xhigh`)이 보여 주듯, 0.4.18 이후에는 코드 리뷰가 발견의 주된 원천이 됐다.
리뷰는 특정 차분(diff) 범위를 읽으므로 "직전 기능이 만든 구멍"을 찾는 데 강하고, 탐침(0.4.16)은 "규칙의 빈칸"을 찾는 데 강했다. 건전성
구멍 23건 중 다수가 탐침과 리뷰에서 나왔고, 학습 가이드 단계의 발견은 crash와 wrong-code가 대부분이었다.

## 9. 닫힌 항목

분류별로 나눴다. "축"은 3절의 설계 / 구현이다. 행의 한 줄은 증상이고, 고친 방식과 테스트는 커밋과 `docs/releases/<릴리스>.md`에 있다.
옛 판(0.4.2 기준 장문 표)의 상세 서술은 git 기록(`git show 4c1687af:docs/study/10-findings-register.md`)에 남아 있다.

0.5.13 재판정. 표마다 다섯째 칸 "0.5.13 검증"에 그 항목을 무엇으로 다시 확인했는지 적었다(3절의 표기). 재현 파일 이름(`fNNN_*.cy`)은 세션
scratchpad의 `ex/10f/`에 있고, 시험 경로는 adade453의 `src/test/` 기준이다. "시험 … 직접 실행"은 behavior 러너가 아니라 rs13 · dbg13 CLI로 그 시험
파일을 돌렸다는 뜻이다. 243행(닫힌 242 + F-60) 가운데 실행 확인 216, 회귀 시험 확인 15, 코드 판독 11, 해당 없음 1(F-60)이다. 다시 열린 것은
F-271 하나다(Debug 빌드만, "성능" 표와 N-146). 옛 재현이 지금 문법으로 컴파일되지 않는 것은 지금 문법으로 옮겼고, 그 뒤의 의도된 언어 변경으로
꼴이 바뀐 것은 행에 적었다(F-252의 trait 메서드 `o &Self`, F-119의 `print(!T)`, 좁은 정수 덧셈의 overflow panic). macOS aarch64에서만 돌렸다.
wasm32 · x86_64(AVX2) · Windows · Linux 전용 경로는 회귀 시험 확인이나 코드 판독이다.

### 건전성 구멍 (23)

| 번호 | 내용 | 축 | 닫은 릴리스 · 커밋 | 0.5.13 검증 |
| --- | --- | --- | --- | --- |
| F-06 | `as[Ptr[int]] 8` 역참조로 스크립트가 프로세스를 죽임(호스트 옵션 `deny_raw_ptrs`로 닫음) | 설계 | 0.4.4 · `534a0a9d` | 실행 확인(`f006_raw_ptr.cy`: CLI 기본은 지금도 'Segmentation fault at address 0x8', 의도된 상태) · 회귀 시험 확인(lib 시험 `src/lib_test/compile.zig` "deny_raw_ptrs rejects raw pointers in script chunks." 통과) · 코드 판독(`sema_expr.zig:978` `check_raw_ptr`) |
| F-14 | borrow 매개변수를 받는 제너레이터의 use-after-return, `?&T`가 borrow로 취급되지 않음 | 설계 | 0.4.4 · `a7418c29` | 실행 확인(`f014_gen_borrow.cy`: 'A `generator fn` can not take the borrow type `&int` as a parameter. …' 컴파일 오류. 시험 `concurrency/generator_borrow_param_error.cy` · `generator_borrow_option_param_error.cy` · `memory/lift_borrow_option_error.cy` 직접 실행) |
| F-25 | borrow 계수가 죽은 코드(과잉 거부와 과소 거부 동시) | 설계 | 0.4.4 · `77d3e881` | 실행 확인(`f025a_ex_then_shared.cy`: 'Cannot borrow `a`. There is an active exclusive borrow to it.', `f025b_arg_borrow_ends.cy`: 인자 borrow 뒤 `a << 4` 통과. 시험 `memory/borrow_outlive_error.cy` 외 5개 직접 실행) |
| F-100 | 타입 경로 fiber 진입점이 borrow 매개변수 검사를 건너뜀 | 설계 | 0.4.9 · `83236a55` | 실행 확인(`f100_fiber_path.cy`: 'Cannot borrow a stack value across fibers. The parameter type is `&Job`. Use `^T`.' 시험 `concurrency/fiber_borrow_receiver_error.cy` 직접 실행) |
| F-105 | `Scope.start`가 borrow 인자를 검사 없이 받음 | 설계 | 0.4.9 · `ade55268` | 실행 확인(시험 `concurrency/scope_start_borrow_error.cy` · `scope_block_borrow.cy` · `scope_block_borrow_inner_error.cy` · `scope_block_borrow_exclusive_error.cy` 직접 실행. 따로 만든 재현은 없음: `Scope{}`를 직접 만들 수 없게 됨) |
| F-162 | `&T` 캡처 클로저 · borrow 필드 struct가 블록 밖으로 탈출 | 설계 | 0.4.16 · `17bf7879` | 실행 확인(`f162b_global_borrow.cy`: 'A global cannot hold the borrow type `?&int`. …' 시험 `memory/closure_borrow_return_error.cy` · `closure_borrow_outlive_error.cy` · `closure_borrow_scope.cy` · `borrow_struct_lit_outlive_error.cy` · `global_borrow_error.cy` 직접 실행) |
| F-164 | exclusive borrow 지역을 거친 borrow의 dangling | 설계 | 0.4.16 · `d196b605` | 실행 확인(`f164_reborrow.cy`: `s := &r.xs[0]`에서 'Cannot borrow `f`. There is an active exclusive borrow to it.' 시험 `memory/reborrow_bind_error.cy` · `reborrow_ex_bind_error.cy` · `reborrow_scope_result_bind_error.cy` · `reborrow_temp.cy` 직접 실행) |
| F-165 | borrow 담은 값이 option · if 식 · 필드 대입으로 lifetime 탈출 | 설계 | 0.4.16 · `d196b605` | 실행 확인(`f165_option_outlive.cy`: '`o` can not outlive `y`.' 시험 `memory/borrow_option_outlive_error.cy` · `borrow_if_expr_outlive_error.cy` · `borrow_field_outlive_error.cy` · `borrow_param_field_outlive_error.cy` · `borrow_store_outlive.cy` · `closure_borrow_field_outlive_error.cy` 직접 실행) |
| F-167 | 이미 만든 `&&T`의 사용 자리 · 대입에 borrow checking 없음 | 설계 | 0.4.16 · `5f5a130a` | 실행 확인(`f167_param_ex_use.cy`: 'Expected exclusive access. There is another active borrow to `r`.', `f167b_assign_while_borrowed.cy`: 같은 문구(`g`). 시험 `memory/ex_borrow_use*.cy` · `assign_*_while_borrowed_error.cy` 등 12개 직접 실행) |
| F-168 | exclusive borrow 담은 값 · 버퍼 속 borrow · 다주인 컨테이너(R1 · R3 · R4 · R5) | 설계 | 0.4.16 · `c864481d` | 실행 확인(`f168_buffer_borrow.cy`: '`[]&int` keeps values of the borrow type `&int` in a buffer, …', `f168b_holder.cy`: 'Cannot borrow `f`. There is an active exclusive borrow to it.' 시험 `memory/borrow_in_buffer_error.cy` · `borrow_container_two_owners_error.cy` 등 6개 직접 실행) |
| F-169 | `&T`를 거친 관리형 값 변경(R6) | 설계 | 0.4.16 · `12056a81` | 실행 확인(`f169_shared_write.cy`: 'Cannot borrow exclusively through a shared borrow. Declare the borrow as `&&T`.', `f169b_shared_deref_assign.cy`: 'Cannot replace a managed value through a shared borrow. …' 시험 `memory/shared_borrow_*` 5개 · `deref_assign_local.cy` 직접 실행) |
| F-170 | 여러 갈래 borrow 식이 주인을 잃음 | 설계 | 0.4.18 · `4afd6761` | 실행 확인(`f170_switch_borrow.cy` · `f170b_if_expr.cy`: `a << i`에서 'Expected exclusive access. There is another active borrow to `a`.' 시험 `memory/borrow_switch_expr_*_error.cy` · `borrow_else_*_owner_error.cy` · `borrow_result_*_error.cy` 등 11개 직접 실행) |
| F-173 | `scope` 함수가 갈래로 지역 borrow 반환 | 설계 | 0.4.18 · `4da2b11b` | 실행 확인(`f173_scope_branch.cy`: 'Expected to return a borrow from the same scope as `p`.' 갈래 순서를 바꿔도 같음. 시험 `memory/scope_return_*` 7개 직접 실행) |
| F-174 | 갈래 borrow를 필드에 넣으면 첫 주인만 대여 | 설계 | 0.4.18 · `f4cca264` | 실행 확인(`f174_branch_field.cy`: `a << i`에서 'Expected exclusive access. There is another active borrow to `a`.' 시험 `memory/borrow_branch_*` 5개 직접 실행) |
| F-182 | 템플릿 함수 호출의 인자 간 배타 충돌 미검사 | 설계 | 0.4.18 · `378d9213` | 실행 확인(`f182_generic_args.cy`: 'Cannot pass an exclusive borrow of `a` with another argument that borrows `a`.' 시험 `memory/borrow_generic_*` 4개 직접 실행) |
| F-183 | `[N]&T`가 borrow 컨테이너가 아님 | 설계 | 0.4.18 · `26f2c7d8` | 실행 확인(`f183_vec_borrow.cy`: '`v` can not outlive `y`.' 시험 `memory/borrow_copy_out*` · `borrow_copy_loan_outlive_error.cy` 12개 직접 실행) |
| F-194 | borrow 컨테이너 구멍 일곱 | 설계 | 0.4.18 · `5061296c` | 실행 확인(시험 `memory/borrow_place_assign_error.cy` · `borrow_place_copy_error.cy` · `borrow_place_field_copy_error.cy` · `borrow_place_valid.cy` · `borrow_unwrap_place_error.cy` · `borrow_via_copy_error.cy` · `borrow_via_place_error.cy` 직접 실행. 일곱 구멍의 원래 재현은 옛 판에 코드가 없어 따로 만들지 않음) |
| F-216 | 늦게 자리를 받은 컨테이너의 borrow가 마지막 사용 뒤 끝남 | 설계 | 0.4.23 · `394458a6` | 실행 확인(`f216_late_place.cy`: `a << 3`에서 'Expected exclusive access. There is another active borrow to `a`.' 시험 `memory/borrow_last_use_place*` 4개 직접 실행) |
| F-221 | span `[&]T`를 거친 관리형 원소 쓰기 | 설계 | 0.5.0 · `516c4091` | 실행 확인(`f221_span_managed.cy`: 'Cannot replace a managed value through a span `[&]T`, …', `f221b_span_append.cy`: 'Cannot borrow exclusively through a span `[&]T`, …' 시험 `memory/span_*` 4개 직접 실행) |
| F-227 | borrow payload choice가 `scope` 없이 반환 | 설계 | 0.5.3 · `c183d0d1` | 실행 확인(`f227_choice_borrow.cy`: 'Returning a borrow container requires a `scope` modifier.' 시험 `memory/return_borrow_choice_scope_missing_error.cy` · `lift_borrow_choice_error.cy` 직접 실행) |
| F-228 | 제너레이터 변수 borrow가 `yield`를 건넘 | 설계 | 0.5.3 · `c183d0d1` | 실행 확인(`f228_gen_borrow_yield.cy`: '`x` is borrowed across a `yield`. …' 시험 `concurrency/generator_borrow_across_yield_error.cy` · `generator_borrow_before_yield.cy` 직접 실행) |
| F-239 | 람다 · 함수 타입의 borrow 반환 미검사 | 설계 | 0.5.6 · `4dd9d718` | 실행 확인(`f239_lambda_borrow.cy`: 'A lambda can not return a borrow (`&int`). …', `f239b_fn_type_borrow.cy`: 'A function type can not return a borrow. …' 시험 `memory/lambda_return_borrow*_error.cy` 3개 · `func_type_return_borrow_error.cy` 직접 실행) |
| F-257 | `r := n?.name_ref()` 뒤 `n = none`이 통과 | 설계 | 0.5.7 · `f96d3c2d` | 실행 확인(`f257_chain_borrow.cy`: `n = none`에서 'Expected exclusive access. There is another active borrow to `n`.' 시험 `memory/option_chain_borrow_assign_error.cy` · `types/option_chain.cy` 직접 실행) |

### use-after-free · dangling 등 메모리 손상 (12)

| 번호 | 내용 | 축 | 닫은 릴리스 · 커밋 | 0.5.13 검증 |
| --- | --- | --- | --- | --- |
| F-02 | `yield`를 넘는 관리 타입 지역이 segfault | 구현 | 0.4.3 · `a2236c78` | 실행 확인(`f002_gen_managed.cy`: `ab1` · `ab1x` · `ab1x!`, 종료 0, dbg13 누수 없음. 시험 `concurrency/generator.cy` 직접 실행) |
| F-10 | 스택 재할당 때 main 프레임 · 간접 호출 지점의 포인터 미패치 | 구현 | 0.4.4 · `c94f1569` | 실행 확인(`f010_main_ptr_patch.cy`: 깊이 20000 · 30000 재귀 뒤 main의 `&x`가 `43`을 읽음, 함수 값 호출 경로 포함. 시험 `functions/stack_grow_ptr_patch.cy` 직접 실행) |
| F-74 | `^Dyn[Trait]` 복사가 impl을 retain하지 않음 | 구현 | 0.4.4 · `e2a7515d` | 실행 확인(`f074_dyn_copy.cy`: `xs += d` · `xs << d` · `Array` 뒤 `27`, 종료 0, dbg13 이중 해제 없음. 시험 `types/trait.cy` 직접 실행) |
| F-93 | 컨테이너 범위 검사 누락으로 segfault · 조용한 메모리 손상(out-of-bounds, spatial) | 구현 | 0.4.5 · `0242bc25` | 실행 확인(`f093_case1.cy` ~ `f093_case12.cy`: `remove(5)` · `remove(-1)` · `a[-1..]`는 'Out of bounds index: …', `size_up(-1, 0)`은 'Invalid argument.', 음수 · `1 << 62` 길이는 'Invalid allocation length: …', `repeat(1 << 40)`은 'InvalidArgument' panic, `index_rune`은 `none`. 모두 종료 1 또는 0, abort 없음. 시험 `core/*_panic.cy` 12개 · `Array.cy` · `Buffer.cy` · `strings.cy` 직접 실행) |
| F-104 | 스택 이동 때 `&&T` 지역 · struct 안 포인터 미패치 | 구현 | 0.4.9 · `5f050c55`, 0.4.11(payload 칸) | 실행 확인(시험 `concurrency/fiber.cy` · `scope.cy` · `fiber_await.cy`를 rs13 · dbg13 CLI로 직접 실행. 스택 이동 배치에 기대는 결함이라 따로 만든 재현은 없음) |
| F-128 | `^[]T` 복합 대입이 타입 검사 없이 메모리 손상(type confusion) | 구현 | 0.4.11 · `f62dbfe2` | 실행 확인(`f128_ref_opassign.cy`: 'Expected type `^[]int`, got `[]int`. To change the value that `out` points to, write `out.* += ...`.' 시험 `vars/op_assign.cy` · `op_assign_ref_error.cy` 직접 실행) |
| F-136 | pinned closure 캡처가 스택 이동 뒤 옛 스택을 읽음 | 구현 | 0.4.11 · `a80b07ee` | 실행 확인(`f136_pinned_closure.cy`: 깊이 40000 재귀 뒤 클로저가 `10`을 읽음. 시험 `functions/closure_borrow_stack_grow.cy` 직접 실행) |
| F-156 | wasm32 스택 이동 때 4바이트 포인터 둘 든 칸 손상 | 구현 | 0.4.13 · `54b19355` | 실행 확인(native aarch64만: 시험 `functions/packed_borrow_stack_grow.cy` · `concurrency/scope_block_borrow_cancel.cy` 직접 실행) · 코드 판독(`thread.zig` · `mir_bc.zig`의 `ptr_hi`). wasm32 빌드로는 돌리지 않았다(결함이 드러나던 대상) |
| F-157 | choice 뒤 case의 벡터 payload 첫 원소만 패치 | 구현 | 0.4.13 · `6358b87b` | 실행 확인(시험 `functions/payload_borrow_stack_grow.cy` 직접 실행. 따로 만든 재현은 없음) |
| F-158 | 취소 패드의 `@deinit`이 스택을 옮긴 뒤 옛 스택 borrow | 구현 | 0.4.13 · `b506aa6f` | 실행 확인(시험 `concurrency/fiber_cancel_stack_grow.cy` 직접 실행. 따로 만든 재현은 없음) |
| F-260 | 자리 주소를 인자보다 먼저 계산(맵 재해시) | 구현 | 0.5.8 · `375de22e` | 실행 확인(`f260_place_order.cy`: `m['a'] += ins(&&m)`이 `11`, `xs[0].append(grow(&&xs))`가 `{1, 5}`, `f260b_global_place_order.cy`: 전역 `G['a'].append(grow())`가 `{1, 5}`. dbg13도 같음. 시험 `core/map_place_order.cy` · `map_place_removed_panic.cy` 직접 실행) |
| F-261 | 전역 맵 borrow를 지역에 담기 | 구현 | 0.5.8 · `375de22e` | 실행 확인(`f261_global_place.cy`: '`&G['a']` borrows into a list or a map that a global holds, …' 컴파일 오류. 시험 `core/global_place_borrow_error.cy` · `global_get_or_put_borrow_error.cy` · `global_get_or_put_arg_error.cy` · `global_element_ex_borrow_error.cy` 직접 실행) |

### double free (9)

| 번호 | 내용 | 축 | 닫은 릴리스 · 커밋 | 0.5.13 검증 |
| --- | --- | --- | --- | --- |
| F-26 | `Array.append`가 복사해 `@deinit` 3회, NoCopy 원소 불가 | 구현 | 0.4.4 · `3979bb13`, 0.4.5 · `e46d0e39` | 실행 확인(`f026_append_deinit.cy`: 원소마다 `@deinit` 1회. 시험 `memory/array_append_move.cy` · `array_nocopy_elem.cy`와 `array_nocopy_*_error.cy` 4개 직접 실행) |
| F-79 | 부분 move 뒤 멤버 재대입이 이중 파괴 · 누수 | 설계 | 0.4.4 · `96007fe5` | 실행 확인(`f079_partial_move_reassign.cy`: `a2` · `a` 뒤 `deinit a` · `deinit a2` · `deinit b` 각 1회. 시험 `memory/partial_move_struct_fields.cy` · `partial_move_member_assign_block_error.cy` 직접 실행) |
| F-106 | `@deinit` 안에서 멈춘 fiber 취소가 `@deinit`을 한 번 더 부름 | 구현 | 0.4.9 · `46a0a4d1`, 0.4.11 · `a8bfc87f` | 실행 확인(`f106_deinit_suspend_cancel.cy`: `@deinit` 호출 수 `1`. 시험 `concurrency/fiber_cancel.cy` · `fiber_cancel_deinit.cy` · `fiber_in_progress_panic.cy` 직접 실행) |
| F-161 | `p.* = r`이 관리 값을 복사하지 않고 넣음 | 구현 | 0.4.15 · `e323ebaf` | 실행 확인(`f161_deref_assign.cy`: `p.* = r` 뒤 두 대상 모두 `{7, 8, 9}`, dbg13 이중 해제 없음. 시험 `memory/deref_assign_local.cy` · `slice_shared_buffer.cy` · `core/Slice.cy` · `Slice_resize_receiver.cy` 직접 실행) |
| F-175 | 필드 기본값이 global을 복사 없이 공유 | 구현 | 0.4.18 · `668ff8ea` | 실행 확인(`f175_field_default_global.cy`: `glob1` 다섯 줄, dbg13 이중 해제 없음. 시험 `types/struct_default_initializer.cy` · `struct_default_nocopy_global_error.cy` 직접 실행) |
| F-187 | `cyber-lsp` 쓰기 실패 시 응답 이중 해제, wasm32 overflow | 구현 | 0.4.18 · `3825c1e1` | 회귀 시험 확인(`src/lsp/transport.zig`의 "A failed write frees every queued message once and empties the queue."는 `zig build lsp-test` 69개 통과, `src/lib.zig`의 "A limit of the C API that does not fit a 32-bit usize is the largest one."는 lib 시험 214개 통과) · 코드 판독(`transport.sendAll`, `lib.stackLimitSlots`). wasm32로는 돌리지 않음 |
| F-233 | NoCopy 원소 vector가 비트 복사 | 설계 | 0.5.3 · `7a14a771` | 실행 확인(`f233_vec_nocopy.cy`: `w := v; take(w)`에서 원소마다 `@deinit` 1회, `f233b_vec_nocopy_use_after.cy`: '`v` was moved at 7:6. …' 컴파일 오류, `f233c_vec_array_elem.cy`: `[2]Array[int]` 이동 뒤 dbg13 이중 해제 없음. 시험 `memory/vector_nocopy_move.cy` · `vector_nocopy_copy_error.cy` 직접 실행) |
| F-249 | 지역 `^T`를 `^Dyn`으로 넣으면 이중 해제 | 구현 | 0.5.7 · `871b82dc` | 실행 확인(`f249_dyn_local.cy`: `21` · `end`, dbg13 'double free' 없음. 시험 `types/dyn_ref_local.cy` 직접 실행) |
| F-251 | 중복 error set 선언 뒤 정리 segfault | 구현 | 0.5.7 · `62b1532a` | 실행 확인(`f251_error_set_twice.cy`: '`E` has already been declared as a `type`' 컴파일 오류, 종료 1, segfault 없음. 시험 `types/error_set_redeclare_error.cy` 직접 실행) |

### 조용한 오답 (37)

좁은 뜻의 wrong-code(컴파일러 · VM이 의미와 다른 코드를 냄)는 19건이다. 표준 라이브러리의 틀린 결과가 11건(F-71 · F-142 · F-150 · F-151 ·
F-160 · F-186 · F-198 · F-215 · F-218 · F-246 · F-266)이고, 정의된 의미 자체가 함정이어서 의미를 바꿔 닫은 것이 설계 축의 7건이다. 행의
한 줄 증상으로 나눈 것이라 경계는 근사다.

| 번호 | 내용 | 축 | 닫은 릴리스 · 커밋 | 0.5.13 검증 |
| --- | --- | --- | --- | --- |
| F-01 | 제너레이터 지역이 `yield`를 넘어 보존되지 않음(10, 11, 11) | 구현 | 0.4.3 · `a2236c78` | 실행 확인(`f001_gen_locals.cy`: 10, 11, 12) |
| F-20 | cte가 복합 대입을 버림(런타임 15, const 5) | 구현 | 0.4.4 · `02f39e67` | 실행 확인(`f020_cte_op_assign.cy`: 런타임 15, `const` 15, 루프 합 45) |
| F-21 | 오버로드가 선언 순서로 첫 후보를 고름(잔여는 O-23) | 설계 | 0.4.4 · `cf4aa84a` | 실행 확인(`f021_overload.cy`: `float`을 먼저 선언해도 `show(n)`이 `int`. `f021b_ret_only.cy`: 반환만 다른 overload는 '`f` has already been declared with the same parameters. …' 컴파일 오류) |
| F-23 | 템플릿 캐시가 비-Type 인자에서 조기 return(`Buf[1,47]`이 `Buf[1,45]`) | 구현 | 0.4.4 · `1ec8d581` | 실행 확인(`src/test/types/template_const_params.cy`를 rs13으로 직접 실행, 종료 0. 지금 문법은 `type Buf[const A int, const N int]`) |
| F-24 | 65536바이트 이상 문자열 리터럴 길이 잘림 | 구현 | 0.4.4 · `10f8290b` | 실행 확인(`f024_long_str.cy`: 70000바이트 리터럴이 'String literal too long. A string literal can have at most 65535 bytes. …' 컴파일 오류) |
| F-71 | `int.parse('-5')` 오류, 빈 문자열이 0 | 구현 | 0.4.4 · `dfaab96a` | 실행 확인(`f071_int_parse.cy`: `-5` · `+7`은 값, 빈 문자열 · `-`만은 오류) |
| F-73 | `&&self` 메서드의 `Array` 필드 변경이 틀린 결과 · segfault | 구현 | 0.4.4 · `b8e9f759` | 실행 확인(`f073_exself_array.cy`: 앞에 `n int` 필드를 둔 struct에서 3, `{1, 2, 3}`. `src/test/types/method_mut_self_array_field.cy` 직접 실행도 종료 0) |
| F-76 | 64비트 초과 정수 리터럴이 조용히 wrap | 설계 | 0.4.4 · `aeded5b1` | 실행 확인(`f076_big_lit.cy`: 'Integer literal does not fit the target type.' 컴파일 오류. `f076b_big_lit_u.cy`: `r64` 목표는 `0xffffffffffffffff`, `u` 접미는 비트 패턴 -1) |
| F-82 | 좁은 정수 `/` `%` `>>`가 상위 비트를 읽음 | 구현 | 0.4.5 · `7af466ad` | 실행 확인(`f082_narrow_div.cy`: -4, -4, -3, 22, `0xfff`. `wrapping_add`로 넘친 `i8`의 `/` · `%`도 -28, -1) |
| F-84 | 좁은 정수 → float 변환이 넘친 상위 비트를 읽음 | 구현 | 0.4.5 · `ea8e2044` | 실행 확인(`f084_narrow_i2f.cy`: `float(i8 넘친 값)`이 -56.0, `float(byte(200) + byte(100))`이 44.0) |
| F-95 | 16진 리터럴을 float 목표가 10진으로 읽음, 위치 없는 오류(잔여는 O-9) | 구현 | 0.4.8 · `8d12090d` | 실행 확인(`f095_hex_float.cy`: 16.0, 5.0, 15.0, 255.0, 9223372036854776000.0. `f095b_range_noend.cy`: 위치 있는 'Expected range end. A range without an end is only allowed as a slice index.') |
| F-101 | r64 ↔ float 변환이 부호 있는 경로를 거침 | 구현 | 0.4.9 · `ec426a11` | 실행 확인(`f101_r64_float.cy`: `float(r64.ones)`가 18446744073709552000.0, `r64(1.0e19)`가 `0x8ac7230489e80000`) |
| F-113 | URL import의 해석된 uri가 쓰레기 | 구현 | 0.4.10 · `be7f11c1` | 실행 확인(`f113_url_import.cy`: 오류 문구에 uri가 그대로, 'Can not load `https://localhost:1/nonexistent_mod.cy`. error.ConnectionRefused'. 닫힌 로컬 포트로만 확인) |
| F-121 | 범위식이 포함 끝 · 방향을 잃음 | 구현 | 0.4.11 · `64ac86bc` | 실행 확인(`f121_range.cy`: `a[1..=2]`가 `{1, 2}`, `0..=3`이 `Range{start=0, end=4}`. `f121b_dec.cy` · `f121c_dec.cy`: 감소 범위는 컴파일 오류) |
| F-123 | `not`이 뒤 식 전체를 받음(`not a and b`) | 설계 | 0.4.11 · `b6c7f713` | 실행 확인(`f123_not.cy`: `not a and b`가 false, `not x or true`가 true) |
| F-132 | `'\0'`이 0x22 | 구현 | 0.4.11 · `bf5967db` | 실행 확인(`f132_nul.cy`: 길이 1, 바이트 0) |
| F-135 | `{1, 'a'}`가 `{1, 97}` | 설계 | 0.4.11 · `5de6c83a` | 실행 확인(`f135_mixed_list.cy` · `f135b_mixed_list.cy`: 'Expected type `int`, got `str`. A list literal without a type takes the type of its first element …' 컴파일 오류) |
| F-140 | choice payload 칸을 태그 없이 포인터로 패치(정수 값 변조) | 구현 | 0.4.11 · `04e9a60f` | 실행 확인(`src/test/functions/payload_borrow_stack_grow.cy`를 rs13으로 직접 실행, 종료 0. aarch64만) |
| F-142 | `int.parse`가 넘침을 검사하지 않음 | 구현 | 0.4.12 · `59da874e` | 실행 확인(`f142_parse_overflow.cy`: 20자리 수와 2^63이 `error.Overflow`, `int.min` · `int.max`는 값) |
| F-147 | 원소 256개 이상 리터럴의 뒤 원소가 틀림(u8 `nargs`) | 구현 | 0.4.12 · `7a0c9015` | 실행 확인(`f147_many_elems.cy`: 원소 300개 `[]int` · `Map[str, int]` 리터럴의 256 · 299번째가 맞음) |
| F-150 | `json`이 2^63 이상 `r64`를 음수로 | 구현 | 0.4.12 · `715ec6e7` | 실행 확인(`f150_json_r64.cy`: `json.encode(r64.ones)`가 18446744073709551615, `json.to(r64, …)` 왕복 true) |
| F-151 | 대문자 지수 JSON 오류 종류 | 구현 | 0.4.12 · `715ec6e7` | 실행 확인(`f151_json_exp.cy`: `1E-999…`와 `1e-999…` 모두 `error.Type`, `1E+999…`는 `error.Overflow`) |
| F-154 | 괄호 묶음이 뒤 연산자를 모두 가져감(`a - (b) / 2 + 1`) | 구현 | 0.4.12 · `ea14352a` | 실행 확인(`f154_paren.cy`: `a - (b) / 2 + 1`이 9, `-(2) + 5`가 3) |
| F-159 | wasm32 choice 칸 반쪽 패치가 다른 case 값을 변조 | 구현 | 0.4.13 · `5f73444a` | 회귀 시험 확인(`src/test/functions/packed_borrow_stack_grow.cy`. wasm32 전용 결함이라 aarch64에서 직접 돌린 것(종료 0)은 그 경로를 지나지 않는다. wasm32 실행은 하지 못함) |
| F-160 | AVX2 바이트 검색이 128바이트 블록 넷째 조각을 놓침 | 구현 | 0.4.14 · `4d47ac76` | 회귀 시험 확인(`src/test/core/str_index_char_blocks.cy`, aarch64 직접 실행도 종료 0) · 코드 판독(`src/string.zig:141` `indexOfCharSimdFixed4`가 inline asm 없이 `@Vector` 코드). AVX2 x86_64 실행은 하지 못함 |
| F-171 | 필드 기본값을 리터럴 청크에서 해석 | 구현 | 0.4.18 · `23df09eb` | 실행 확인(`f171_field_default.cy`: 같은 이름 지역 `K := 100`이 있어도 기본값 7, 템플릿 `v T = T(3)`이 3 · 3.0. 다른 모듈의 기본값은 돌리지 않음) |
| F-186 | 음수 Duration 곱 panic, `json.to(f32)` inf | 구현 | 0.4.18 · `b98cbf23` | 실행 확인(`f186_duration.cy`: `time.seconds(-1) * 1000000`이 `-277h46m40s`, `json.to(f32, 1e39)`가 `error.Overflow`) |
| F-197 | cte float × 정수 상수가 비트 재해석 | 구현 | 0.4.20 · `07294398` | 실행 확인(`f197_cte_float_int.cy`: `2.5 * k`와 `k * 2.5` 모두 7.5) |
| F-198 | `os.set_env`가 자식 프로세스에 전달되지 않음 | 구현 | 0.4.20 · `b04c282a` | 실행 확인(`f198_set_env.cy`: `os.set_env` 뒤 `os.exec({'sh', '-c', 'echo $F198_X'})`의 출력이 1) |
| F-215 | 공개 `closed` 조작으로 다른 핸들을 닫음 | 구현 | 0.4.22 · `9165b1aa` | 실행 확인(`f215_closed.cy`: `f.closed = true`가 'Can not access the private field `closed` in `File`. …' 컴파일 오류) |
| F-218 | `Scanner.next_line()`이 끝나지 않음 · 줄 자름 | 구현 | 0.4.23 · `30800fda` | 실행 확인(`f218_scanner.cy`: 16바이트 버퍼로 9000바이트 줄이 든 파일을 읽어 네 줄(3, 3, 9000, 4바이트)을 내고 끝남) |
| F-222 | `int(NaN)` · 범위 밖 float이 플랫폼마다 다름 | 설계 | 0.5.0 · `5e60661f` | 실행 확인(`f222_float_to_int.cy` · `f222b_nan.cy`: 'The float is NaN or out of the range of `int`.' panic. `f222c_const.cy`: `const`에서는 같은 문구의 컴파일 오류. aarch64만) |
| F-235 | 시프트 우선순위(`1 << n - 1`) | 설계 | 0.5.3 · `7a14a771` | 실행 확인(`f235_shift_prec.cy`: `1 << n - 1`(n = 4)이 8, `a << seed % 1000`이 6) |
| F-242 | `#var x i32` 타입 표기 무시, 다중 선언 미지원 | 구현 | 0.5.6 · `2a863006` | 실행 확인(`f242_ct_var.cy`: `#var y str = 1`이 'Expected type `str`. Found `int`.' `f242b_ct_multi.cy`: `#a, b := 1, a + 1`이 3, `#var x i32`의 타입이 `i32`) |
| F-246 | `parse_duration` 긴 소수 1 ns 오차 | 구현 | 0.5.6 · `20978241` | 실행 확인(`f246_parse_duration.cy`: `0.00000000000089h`가 `3ns`, `0.000000000099999m`이 `5ns`) |
| F-259 | `m[k].append(x)`가 임시 복사에 적용 | 설계 | 0.5.8 · `fff4f48f` | 실행 확인(`f259_map_place.cy`: `m['a'].append`가 맵에 남아 `{1, 2}`, `&&` 메서드와 `c['k'].n += 5` 뒤 7) |
| F-266 | NUL 바늘 SIMD 검색이 끝 너머를 맞힘 | 구현 | 0.5.9 · `145d5672` | 실행 확인(`f266_nul_needle.cy`: `contains('\x00')`가 false, `'abc'.index('\x00')`가 none, 실제 NUL은 위치 2) |

0.5.13 검증 칸: 37건 모두 0.5.13(rs13, macOS aarch64)에서 닫혀 있다. 35건은 실행 확인이고(예제는 `ex/10f/`, 시험 파일을 직접 돌린 것은 경로를 적음), wasm32 전용 F-159와 AVX2 전용 F-160은 이 기계에서 그 경로를 돌릴 수 없어 회귀 시험 확인(둘 다 `src/behavior_test.zig`에 등록, adade453의 behavior 시험 1,739개 통과(네 shard 합))과 코드 판독으로 적었다.

### 호스트 abort (51)

0.5.13(rs13, 표시한 것은 dbg13도)에서 다시 판정했다. 51건 모두 닫혀 있다: 실행 확인 49, 회귀 시험 확인 2(F-138 · F-264). 재현 파일은 `$EX/10f/`의 `fNNN_*.cy`이고, 세션 항목(F-04 · F-118 · F-120 · F-177)은 `cy.VM()`의 `persist_main` 세션을 스크립트에서 돌렸다. 시험 파일을 직접 돌린 것은 경로를 적었다. adade453의 behavior 시험은 1,739개, lib 시험은 214개가 모두 통과한다. F-138의 커밋은 옛 판의 `6a155275`(같은 시각의 이웃 커밋)를 실제 수정 커밋 `118f0c62`("Set fp_end on every host call path, put bind methods in vtables")로 바로잡았다.

| 번호 | 내용 | 축 | 닫은 릴리스 · 커밋 | 0.5.13 검증 |
| --- | --- | --- | --- | --- |
| F-03 | 제너레이터 안 panic의 unwind가 반환 슬롯 1개를 가정해 abort | 구현 | 0.4.3 · `c8d85d6f` | 실행 확인(`f003_gen_panic.cy`: 'panic: boom'과 `gen` · `Generator.next` · `main` 프레임, 종료 1. dbg13도 같음) |
| F-04 | 첫 eval 컴파일 실패 뒤 다음 eval이 SIGSEGV | 구현 | 0.4.4 · `f5f2d241` | 실행 확인(`f004_session.cy`: `cy.VM()` `persist_main` 세션에서 첫 eval이 구문 · 의미 오류로 실패한 뒤 다음 eval이 값 `3` · `10`, 실패한 `fn broken` 뒤에도 `6`. dbg13도 같음). lib 시험 'Evals after a failed first compile.' 통과 |
| F-07 | spawn 스레드의 `await`가 `@panic("TODO")` | 구현 | 0.4.4 · `56af553f` | 실행 확인(`f007_spawn_await.cy`: spawn 스레드 안의 `await`가 `42`, panic은 'Spawned thread panicked: boom'으로 전달, 종료 1) |
| F-08 | u8 폭 한계(지역 257개 등)가 컴파일러 panic | 구현 | 0.4.4 · `04096230` | 실행 확인(`f008_locals257.cy`: 'Too many local variables. A function can have at most 256 locals, including hidden temporaries.', `f008_fields300.cy`: 'Too many fields. A struct can have at most 255 fields.', 지역 200개는 정상) |
| F-09 | i16 점프 오프셋 초과가 런타임 크래시 | 구현 | 0.4.4 · `8560b025` | 실행 확인(`f009_loop9000.cy`: 루프 본문 12,000줄이 'Function body too large. A jump can span at most 32767 bytecode slots. …', `f009_if17000.cy`: if 본문 40,000줄이 같은 문구의 65535) |
| F-11 | 호스트 함수 값 호출의 `addr \| (1<<63)` UB로 segfault | 구현 | 0.4.4 · `dfaab96a` | 실행 확인(`f011_hostfn_value.cy`: `g := math.sqrt; g(16.0)`이 `4.0`) |
| F-12 | 제너레이터 밖 `yield`가 컴파일러 segfault | 구현 | 0.4.3 · `3aa5b400` | 실행 확인(`f012_yield_outside.cy`: '`yield` is only allowed in a `generator fn`.') |
| F-28 | `bool` · `EvalStr` · enum `const` 템플릿 매개변수 panic, 결과 타입 개명 | 구현 | 0.4.3 · `ab8163bc`, 0.4.4 · `bb5d1a05` | 실행 확인(`f028_const_params.cy`: `bool` · `EvalStr` · enum `const` 매개변수 인스턴스가 만들어지고 이름이 `Flag[true]` · `Tag['hi']` · `Paint[Color.red]`. 개명은 `src/test/meta/type_const.cy`를 직접 돌려 통과) |
| F-80 | 부분 move된 값의 하위 필드 읽기가 index out of bounds | 구현 | 0.4.4 · `96007fe5` | 실행 확인(`f080_partial_move_sub.cy`: `move t.b` 뒤 `t.a.name`이 `a`, 소멸자 두 번. dbg13도 같음) |
| F-81 | 중복 case · 필드 이름이 `Unsupported` panic | 구현 | 0.4.5 · `c02451d3` | 실행 확인(`f081_dup_enum.cy` · `f081_dup_field.cy` · `f081_dup_choice.cy`: '`red` has already been declared as a `enum_case`' 등 컴파일 오류). cunion은 회귀 시험 `types/cunion_dup_case_error.cy` |
| F-88 | 전역 초기화식이 초기화 안 된 전역을 읽어 프로세스 종료 | 설계 | 0.4.5 · `426a42a7` | 실행 확인(`f088_ginit_str.cy`: 'The initializer of `a` can reach `foo`, which accesses the global `b`. `b` is initialized after `a`.', `f088_ginit_self.cy`: '… which accesses `a` before it is initialized.') |
| F-89 | 잘못 쓴 선언 넷이 컴파일러 종료 | 구현 | 0.4.5 · `8da899db` | 실행 확인(`f089_1a` ~ `f089_4.cy` 일곱 개: 'Expected parameter name.' · 'Expected field name.' · 'Expected key value pair.' · 'Only a case of a choice can capture a payload.') |
| F-90 | `Array`에 `Slice`를 붙이면 stack overflow | 구현 | 0.4.5 · `ff5832f6` | 실행 확인(`f090_array_append_slice.cy`: `a.append(s)` · `a << s` · `a.append(s[..])` 뒤 `{2, 3, 2, 3, 2, 3}`) |
| F-91 | `#[cond]`로 빠진 선언이 컴파일러 종료 | 구현 | 0.4.5 · `ff5832f6` | 실행 확인(`f091_cond_fn.cy`: 'Undeclared variable `foo`.', `f091_cond_method.cy`: 'Can not find the symbol `foo` in `A`.'). 템플릿 인스턴스 쪽 (2) · (3)은 회귀 시험 `functions/cond_attr.cy` |
| F-92 | `for` 인덱스 캡처의 이름 아닌 식이 segfault | 구현 | 0.4.5 · `0242bc25` | 실행 확인(`f092_for_idx_a.cy` · `f092_for_idx_b.cy`: 'Expected a variable name for the index.') |
| F-94 | 타입 · 함수 심볼 오용 여덟 갈래가 컴파일러 종료 | 구현 | 0.4.5 · `2e941e63` | 실행 확인(`f094_1a` ~ `f094_8.cy` 열다섯 개가 모두 컴파일 오류이거나 정상 종료. `type.info(Shape)`는 이제 값을 낸다(F-103). `[]Shape{}` · `Map[Shape, int]{}`의 문구는 0.5.13의 'The trait `Shape` is not the type of a value. …'(N-132)) |
| F-103 | `type.info`가 먼저 평가되면 abort, 최상위 `#switch` | 구현 | 0.4.9 · `0afc3e31` | 실행 확인(`f103_1.cy`: 맨 위 `#a := type.info(int)`가 정상, `f103_2.cy` · `f103_2b.cy`: 'Only compile-time statements are allowed in this context.') |
| F-108 | 취소 패드의 `Scope.@deinit` 합류가 다시 멈춰 panic | 구현 | 0.4.9 · `06b0cd7b` | 실행 확인(`f108_cancel_join.cy`: future를 기다리는 자식을 둔 `scope` fiber가 취소돼도 panic 없이 `error.Late`. dbg13도 같음). `src/test/concurrency/scope_block.cy`도 직접 돌려 통과 |
| F-110 | `scope` 블록 조기 탈출 뒤 fiber 오류가 'Unwrapped error' panic | 구현 | 0.4.9 · `06b0cd7b` | 실행 확인(`f110_scope_exit.cy`: `return` · `break`로 나간 뒤 fiber의 오류가 `error.Inner` · `error.Loop`로 전파. dbg13도 같음) |
| F-112 | 컴파일 타임 호출의 문자열 인자가 abort | 구현 | 0.4.10 · `414cdf74` | 실행 확인(`f112.cy`: '`type.info` does not support the type `EvalStr`.', `f112_b.cy`: `#a := f('abc')`가 정상 종료) |
| F-115 | 함수 없는 trait의 `Node.end()`가 overflow | 구현 | 0.4.10 · `84058918` | 실행 확인(`f115.cy`: 함수 없는 trait 선언을 짚는 오류의 캐럿 줄이 panic 없이 찍힘). 언어 서버의 hover 경로는 돌리지 않음 |
| F-117 | 치다 만 소스가 컴파일러 종료(언어 서버 경로) | 구현 | 0.4.10 · `6f52fe32` | 실행 확인(`f117_1` ~ `f117_6.cy` 일곱 개: 'Expected type specifier.' · 'Expected an expression after `return`.' · 'Expected an attribute.' 등 오류이거나 정상 종료). lib 시험 'Source that stops in the middle is a compile error, not a crash.' 통과. 언어 서버 시험(`src/lsp/test.zig` 'Half-typed source never crashes the server.')은 있으나 `lsp-test`는 돌리지 않음 |
| F-118 | 해석 실패한 템플릿 메서드가 인스턴스에 남아 세션 abort | 구현 | 0.4.10 · `6f52fe32` | 실행 확인(`f118_session.cy`: 세션에서 `w.bad()`를 세 번 eval해도 같은 'Can not find the symbol `nope` in `int`.', 그 뒤 `w.v`가 `1`. dbg13도 같음) |
| F-120 | 세션의 실패한 컴파일이 남긴 캐시로 다음 컴파일 종료 | 구현 | 0.4.11 · `dcedfc48` | 실행 확인(`f120_session.cy`: `Map` · `sort`를 펼치다 실패한 컴파일 뒤 같은 템플릿을 쓰는 eval이 `9`, 없는 모듈 `use` 실패 뒤 `use math`가 `3.0`. dbg13도 같음). extern 모듈의 `redefinition` 갈래는 lib 시험 'A compile that fails leaves no state that the next compile trips on.' 통과 |
| F-131 | 잘못된 이스케이프가 맨 Zig 오류로 탈출 | 구현 | 0.4.11 · `bf5967db` | 실행 확인(`f131_a.cy` · `f131_b.cy`: 위치가 있는 'Invalid escape sequence `\\|`. …' · 'Invalid escape sequence `\xZZ`. …' 컴파일 오류). 세션 유지 쪽은 회귀 시험 확인(`src/lib_test/session.zig`, lib 시험 전체 통과) |
| F-138 | `#[bind]` 메서드 trait 구현이 vtable 채울 때 panic | 구현 | 0.4.11 · `118f0c62` | 회귀 시험 확인(`src/lib_test/api.zig` 'A host function called through a function value reads its parameters first.'의 `#[bind] fn (&Box) measure` trait 호출, lib 시험 214개 통과). 호스트 프로그램이 필요해 스크립트 재현은 만들지 않음 |
| F-149 | 줄바꿈 없는 파일 끝 타입 선언 안내가 index out of bounds | 구현 | 0.4.12 · `715ec6e7` | 실행 확인(`f149_a` ~ `f149_c.cy`, 줄바꿈 없는 파일: 'To declare a typed variable, write `var x int = 5` or `x := int(5)`.' 등) |
| F-166 | 다른 모듈 템플릿 본문의 전역 제자리 메서드가 index out of bounds | 구현 | 0.4.16 · `d196b605` | 실행 확인(`src/test/modules/import_template_take.cy`를 직접 돌려 통과, 종료 0) |
| F-172 | `switch` case 캡처를 내주는 식이 index out of bounds | 구현 | 0.4.18 · `581cdfe8` | 실행 확인(`f172.cy`: `case .one \|p\| => p`가 `3`. dbg13도 같음) |
| F-177 | 세션에서 본문 실패 함수를 값으로 쓰면 panic | 구현 | 0.4.18 · `2a13b2b1` | 실행 확인(`f177_session.cy`: 세션에서 `f := bad[bool]` 실패 뒤 `g := bad[bool]` · 호출 · 함수 안 사용이 모두 같은 컴파일 오류, `bad[int]`는 `7`. dbg13도 같음) |
| F-179 | `str.index_rune` surrogate panic, 2 · 3바이트 rune 누락 | 구현 | 0.4.18 · `3973f6ed` | 실행 확인(`f179.cy`: `'aé€b'`에서 `é`가 1, `€`가 3, surrogate `0xD800`은 `none`) |
| F-180 | toon `indent` 0 나누기 | 구현 | 0.4.18 · `cde51cef` | 실행 확인(`f180.cy`: `toon.decode(…, {indent=0}, …)`가 `error.Range`) |
| F-185 | `str.init_rune` 등 범위 밖 입력이 호스트 종료 | 구현 | 0.4.18 · `9f876bb2` | 실행 확인(`f185_a.cy` · `f185_b.cy`: 'panic: Invalid rune: 2097152' · 'Invalid rune: 55296', 종료 1). `seek_pos(-1)` · `Raw.fmt` 큰 width는 다시 돌리지 않음(기록 인용) |
| F-190 | 지원 안 하는 비트 크기 · `meta.eval` 등이 호스트 종료 | 구현 | 0.4.18 · `85588116` | 실행 확인(`f190_a` ~ `f190_c.cy`: 'Unsupported bit size `24` for `Int`. Expected 8, 16, 32 or 64.' · 'Unsupported bit size `16` for `Float`. …' · '`meta.eval` is not supported yet. …'). `bind_lib` 거부와 4 GB 문자열은 기록 인용 |
| F-199 | 세션에서 앞 타입에 뒤 입력이 메서드 선언하면 abort | 구현 | 0.4.20 · `618e58f5` | 실행 확인(`src/test/modules/cy_session_methods.cy`를 직접 돌려 통과, 종료 0) |
| F-203 | 세션의 extern 함수가 호스트 종료 | 구현 | 0.4.20 · `01ae9f1d` | 실행 확인(`src/test/ffi/session.cy`를 직접 돌려 통과, 종료 0. macOS FFI 빌드) |
| F-204 | 가변 인자 extern 호출이 C glue 컴파일 실패로 abort | 구현 | 0.4.20 · `99d9849b` | 실행 확인(`src/test/ffi/variadic.cy`를 직접 돌려 통과, 종료 0) |
| F-205 | 이름으로 부르는 템플릿의 `type.info` panic | 구현 | 0.4.20 · `cba72701` | 실행 확인(`f205.cy`: 필드 타입이 `N[int]`인 struct의 맨 위 `type.info`가 정상. `src/test/meta/type_info_in_decl.cy`도 통과) |
| F-206 | cte 정수 0 나누기 · overflow가 호스트 종료 | 구현 | 0.4.20 · `fae39ecb` | 실행 확인(`f206_a.cy`: 'Division by zero.', `f206_b.cy`: 'Integer overflow.' 컴파일 오류, `f206_c.cy`: `const z = 1 << 70`은 0(시프트 횟수가 폭 이상이면 0, O-22의 고침 뒤 의미)) |
| F-207 | `symbol` const의 cte 읽기 panic | 구현 | 0.4.20 · `fae39ecb` | 실행 확인(`f207.cy`: `const z = s == symbol.a`가 `true`) |
| F-219 | cte `-(int.min)` panic | 구현 | 0.5.0 · `b38209a3` | 실행 확인(`f219.cy`: `const z = -m`이 'Integer overflow.' 컴파일 오류) |
| F-220 | 런타임 `int.min / -1`이 C UB(x86 SIGFPE) | 설계 | 0.5.0 · `b38209a3` | 실행 확인(`f220_a.cy`: `int.min / -1`이 'panic: Integer overflow.', `f220_b.cy`: `int.min % -1`이 `0`. aarch64만. x86_64의 SIGFPE 부재는 다시 돌리지 않음) |
| F-223 | `fn float() -> float`가 incorrect alignment panic | 구현 | 0.5.1 · `4d6f26b3` | 실행 확인(`f223.cy`: `fn float() -> float`가 `1.5`, `f223_b.cy`: 'Can not derive type from `foo`. Found `func`.') |
| F-226 | borrow를 거친 멤버 `move`가 index out of bounds | 구현 | 0.5.3 · `c183d0d1` | 실행 확인(`f226_a.cy` · `f226_b.cy`: 'Cannot move a member from a borrow. Move it from the variable that owns the value.') |
| F-238 | tuple 필드 `use` 임베딩 panic | 구현 | 0.5.4 · `34007acc` | 실행 확인(`f238.cy`: `type W(b use B)` · `type Name(v use str)`의 임베딩 메서드가 `7` · `3`) |
| F-247 | 백틱 연산자 메서드 호출 panic | 구현 | 0.5.7 · `95bc3b0d` | 실행 확인(`f247.cy`: ``a.`<`(b)``가 `true`) |
| F-250 | `?.` 결과가 임시 옵션을 borrow하면 panic | 구현 | 0.5.7 · `62b1532a` | 실행 확인(`f250.cy`: 'The result of `?.` can not borrow from a temporary option. Keep the option in a local first (`o := f()`, then `o?.x`).') |
| F-262 | `'A\xffΣ'.lower()`가 Zig assert | 구현 | 0.5.8 · `375de22e` | 실행 확인(`f262.cy`: `'A\xffΣ'.lower()`가 중단 없이 4바이트 문자열) |
| F-264 | 빈 span의 null 포인터 캐스트 | 구현 | 0.5.9 · `0d67ab54` | 회귀 시험 확인(`src/test/core/empty_span_end.cy`). 스크립트의 `[]byte{}.span().len()`은 `0`(`f264.cy`)이지만 네이티브 함수에 넘기는 원래 경로는 따로 돌리지 않음 |
| F-267 | 맨 위 `#` 문의 `type.info` segfault | 구현 | 0.5.9 · `c277641e` | 실행 확인(`f267.cy`: 맨 위 `#info := type.info(Point).!struct`가 정상 종료) |
| F-270 | 해석 중 `TypeConst.type`(undefined) 읽기 | 구현 | 0.5.9 · `af54b747` | 실행 확인(`f270_a.cy` · `f270_b.cy`: 'The type `S` can not be used before its `const` body returns it.') |

### 잘못된 프로그램 수용(accepts-invalid) (5)

다섯 건 모두 0.5.13에서 컴파일 오류로 거부된다(실행 확인 5).

| 번호 | 내용 | 축 | 닫은 릴리스 · 커밋 | 0.5.13 검증 |
| --- | --- | --- | --- | --- |
| F-22 | trait 구현 검사가 매개변수 타입 · 개수를 보지 않음 | 구현 | 0.4.4 · `40bfa711` | 실행 확인(`f022_a` ~ `f022_c.cy`: 매개변수 타입 불일치 · 적음 · 많음이 모두 '`A` does not implement `fn scale(Scaler, float) -> float` from `Scaler`.') |
| F-30 | `-` 가시성이 fn · 필드 · 변수에 강제되지 않음 | 설계 | 0.4.4 · `2646638d` | 실행 확인(`f030_a` ~ `f030_c.cy`: 다른 모듈의 `-fn` · `-` 필드 · `-global`이 'Can not access the private symbol `hidden` in `priv`. …' · 'Can not access the private field `x` in `T`. …') |
| F-196 | 왼쪽 float 산술이 오른쪽 타입을 검사하지 않음 | 구현 | 0.4.20 · `07294398` | 실행 확인(`f196_a.cy`: 'Expected `float`, found `str`.', `f196_b.cy`: 'Expected `float`, found `bool`.', `f196_c.cy`: `g += f`가 'Expected type `f32`, got `float`.') |
| F-201 | `symbol` · `error`가 float 자리에서 수로 변환 | 구현 | 0.4.20 · `657d60fa` | 실행 확인(`f201_a.cy`: 'Expected `float`, found `symbol`.', `f201_b.cy`: 'Expected type `float`, got `symbol`.') |
| F-237 | 다른 모듈 tuple의 private 필드 위치 초기화 | 구현 | 0.5.4 · `07cb6a11` | 실행 확인(`f237.cy`: `p.Email{'x'}`가 'Can not access the private field `v` in `Email`. …') |

### 맞는 프로그램 거부(rejects-valid) (38)

0.5.13 검증 칸의 파일은 세션 scratchpad의 `ex/10f/`에 있다. 44건 모두 0.5.13 ReleaseSafe로 돌렸고 Debug 빌드로도 한 번 더 돌려 누수 · panic이 없음을 봤다. Debug에서 느린 것은 F-268의 `fib(25)` 하나다(ReleaseSafe 0.12초, Debug 약 30초, 결과는 같다). "회귀 시험 확인"의 시험은 `src/behavior_test.zig`에 등록돼 있고 adade453의 behavior 시험 전체(1,739개)가 통과한다.

| 번호 | 내용 | 축 | 닫은 릴리스 · 커밋 | 0.5.13 검증 |
| --- | --- | --- | --- | --- |
| F-27 | 관리 구조체 부분 move이 컴파일되지 않음 | 구현 | 0.4.4 · `19873949` | 실행 확인(`f027_partial_move.cy`: `move f.b` 뒤 `abc` · `123`) |
| F-72 | `Map.keys()`가 옛 문법으로 컴파일 실패 | 구현 | 0.4.4 · `dfaab96a` | 실행 확인(`f072_map_keys.cy`: `m.keys().len()`이 `2`) |
| F-83 | `Int.asr()`가 bc_gen TODO | 구현 | 0.4.5 · `c1485c82` | 실행 확인(`f083_asr.cy`: `(-8).asr(1)`이 `-4`, `i8(-8).asr(1)`이 `-4`, `(-1).asr(100)`이 `-1`) |
| F-85 | 좁은 정수 `**` 컴파일 실패 | 구현 | 0.4.5 · `ea8e2044` | 실행 확인(`f085_narrow_pow.cy`: `i8(2) ** i8(3)`이 `8`, `i16` · `i32`도 됨) |
| F-86 | float 목표의 `~` 컴파일 실패 | 구현 | 0.4.5 · `ea8e2044` | 실행 확인(`f086_float_bitnot.cy`: `float(~x)` · `var f float = ~x`가 `-6.0`, `?int` 목표 `-6`) |
| F-87 | `Map`이 `int` 외 정수 · bool 키를 받지 않음 | 구현 | 0.4.5 · `b63f36ee` | 실행 확인(`f087_map_keys_types.cy`: `i8` · `bool` · `byte` · `symbol` · `r32` · `i16` 키) |
| F-116 | private 필드가 있는 값의 `print`가 컴파일 오류 | 설계 | 0.4.10 · `6bb7ff8a` | 실행 확인(`f116_private_print.cy`: `print(v)` · `'%{v}'`가 `Vec2{x=1, secret=2}`) |
| F-119 | 관리 타입 `!T` 결과를 복사하지 못함 | 구현 | 0.4.11 · `dcedfc48` | 실행 확인(`f119_result_copy.cy`: `!str` 결과를 `y := x`로 복사해 `abc`. `print(g())`는 그 뒤의 결정으로 'Can not print `!str`. …' 컴파일 오류라 `print(g()!)`로 옮김). `Future[!str]`의 `await`는 lib 시험 `lib_test/await.zig` 'A host future of a result with a managed payload …'(lib 시험 214개 통과) |
| F-127 | 캡처 클로저를 `sort`에 넘길 수 없음(잔여는 O-8) | 설계 | 0.4.11 · `b6d7ca70` | 실행 확인(`f127_sort_closure.cy`: `^Map`을 캡처한 람다로 `keys.sort(…)`, 인자 없는 `sort()`, `'a' < 'b'`) |
| F-130 | 참조에 산술 연산자, `deny_raw_ptrs` 가드 | 구현 | 0.4.11 · `63e35e88` | 실행 확인(`f130_ref_arith.cy`: `n += 2`가 'Can not use `+` on `^int`. To change the value that `n` points to, write `n.* += ...`.' 안내 오류, `f130b_ref_arith_ok.cy`: `n.* += 2`는 `3`). `deny_raw_ptrs` 가드는 lib 시험 `lib_test/compile.zig`(deny 설정 아래 `'xay'.trim({'x', 'y'})`, 통과) |
| F-144 | `?T` · `!T` 반환의 단항 `-` | 구현 | 0.4.12 · `59da874e` | 실행 확인(`f144_unary_neg_ret.cy`: `!int` · `?int` · `?i8` 반환의 `return -x` · `return -5`) |
| F-145 | `!else` 블록의 NoCopy 결과 복사 | 구현 | 0.4.12 · `59da874e` | 실행 확인(`f145_else_nocopy.cy`: `f() !else …` · `!else \|e\|:`이 `!Map[str, int]` 결과를 옮김) |
| F-146 | `meta.access`의 `%T type` 인자 | 구현 | 0.4.12 · `59da874e` | 실행 확인(`f146_meta_access_type.cy`: `meta.access(T, meta.enum_name_eval(Tag))`, `%T type` 인자) |
| F-148 | private choice 복사 · 해제 오류 | 구현 | 0.4.12 · `7a0c9015` | 실행 확인(`f148_private_choice.cy`: 다른 모듈과 같은 모듈의 `-type … enum` 복사 · 해제, `3` · `2`) |
| F-155 | bool · enum 필드 구조체 `==`가 'Unsupported' | 구현 | 0.4.12 · `dce3a707` | 실행 확인(`f155_struct_eq.cy`: `bool` · enum · `error` · `byte` · `r64` 필드 구조체의 `==` · `!=`) |
| F-192 | `&T` 수신자 단항 연산자 | 구현 | 0.4.18 · `a8c26afa` | 실행 확인(`f192_unary_borrow_recv.cy`: ``fn (&Ix) `-`()``에 `-a`가 `-3`) |
| F-200 | REPL에서 `use os` 실패 | 구현 | 0.4.20 · `01ae9f1d` | 실행 확인(`f200_repl_use_os.cy`: `cy.REPL.new(cli.new_vm())`에 `use os` · `os.cwd()!` 입력, '`bool` true') |
| F-202 | `cl_vm_validate`가 eval이 받는 소스를 거절 | 구현 | 0.4.20 · `618e58f5` | 실행 확인(`f202_which_private.cy`: uri가 다른 eval 뒤 `vm.which('t.a')`가 `a int  at turn1.cy:2:6`, 다음 eval의 `t.a`가 `1`). `cl_vm_validate` 쪽은 lib 시험 `lib_test/session.zig`의 F-202 대목(`vm_validate(vm, "_ = v.secret")`, 통과) |
| F-211 | 모듈 수준 연산자 오른쪽 리터럴 | 구현 | 0.4.21 · `3ad0cd31` | 실행 확인(`f211_free_op_right_lit.cy`: `c * 2` · `2 * c` · `c * -2`) |
| F-212 | 오른쪽 타입 모듈의 연산자 함수를 찾지 않음 | 구현 | 0.4.21 · `3ad0cd31` | 실행 확인(`f212_free_op_import.cy`: 다른 모듈 `Vec2`의 `3.0 * a` · `2 * a` · `'abc' * a`) |
| F-213 | 런타임 템플릿 오버로드 거짓 모호 오류 | 구현 | 0.4.22 · `9165b1aa` | 실행 확인(`f213_template_overload.cy`: `pick(n)`이 `template`) |
| F-224 | `&&[]%T` infer 매개변수가 제네릭으로 인식 안 됨 | 구현 | 0.5.1 · `4d6f26b3` | 실행 확인(`f224_infer_ex_borrow.cy`: `fn push_twice(xs &&[]%T, v T)`에 `&&nums`, `{1, 5, 5}`) |
| F-229 | 모듈 연산자의 왼쪽 음수 리터럴 | 구현 | 0.5.3 · `f3b26613` | 실행 확인(`f229_neg_lit_left.cy`: `-2 * v`가 `-2.0`, `-2.5 * v`) |
| F-232 | NoCopy 원소 `sort` · `reverse` · `join` | 구현 | 0.5.3 · `73a63ef9` | 실행 확인(`f232_nocopy_sort.cy`: `NoCopy` 원소 `Array`의 `sort(less)` · `reverse()`). `join` · 인자 없는 `sort()`의 거부 문구는 회귀 시험 확인(`src/test/memory/array_nocopy_join_error.cy` · `array_nocopy_sort_default_error.cy`) |
| F-236 | NoCopy 타입 `<` 비교 | 구현 | 0.5.3 · `7a14a771` | 실행 확인(`f236_nocopy_less.cy`: `NoCopy` 타입의 `a < b`가 `true`) |
| F-240 | 전역 struct exclusive borrow 거부 | 설계 | 0.5.6 · `da7c37b0` | 실행 확인(`f240_global_ex_borrow.cy`: 전역 struct의 `G.inc()` · `bump(&&G)`, 전역 `int`의 `bumpi(&&k)`, `2 1`) |
| F-241 | 캡처 · 전역 `^T`의 `.*` 메서드 'Expected parent local' | 구현 | 0.5.6 · `583a19be` | 실행 확인(`f241_ref_target.cy`: 캡처 `acc.*.add(x)`, 전역 `G.*.add(2)`, `p &&int`의 `p.*`, 빌림으로 부른 값 receiver `p.val()`) |
| F-243 | `Map[Object, V]` 'Cannot cast a struct type' | 구현 | 0.5.6 · `f2b88651` | 실행 확인(`f243_map_object.cy`: `Map[Object, int]` 넣기 · 읽기) |
| F-244 | 한 줄 람다 본문이 인자 목록의 쉼표를 삼킴 | 구현 | 0.5.6 · `2db4ddcf` | 실행 확인(`f244_lambda_comma.cy`: `run(fn(): print(3), 2)`, 여러 줄 리터럴의 `f=fn(): g(), n=5,`, 인자 목록의 `o ?else: panic('x'), 2,`) |
| F-252 | `<` trait 선언만으로 resolve depth 오류(회귀) | 구현 | 0.5.7 · `7bb77fb9` | 실행 확인(`f252_trait_less.cy`: trait의 ``fn `<`(o &Dyn[Less]) -> bool`` 선언이 컴파일됨). 원래 꼴 `o &Self`는 0.5.10까지 컴파일됐고 0.5.13은 'The trait `Less` is not the type of a value. It can not be the target of a borrow. …'로 거부한다(`f252b_trait_less_self.cy`. N-101 · N-102의 의도된 변경이고 'Maximum resolve depth reached.'는 아님) |
| F-253 | `== {..}` 리터럴 오른쪽 대상 타입(회귀) | 구현 | 0.5.7 · `651735fe` | 실행 확인(`f253_eq_literal.cy`: `[]i32{1, 2} == {1, 2}`, `xs == {{x=1, y=2}}`, `m == {b=2, a=1}` 모두 `true`) |
| F-254 | `(f !int)`를 newtype `f!int`로 읽음(회귀) | 설계 | 0.5.7 · `2f22d21d` | 실행 확인(`f254_field_bang.cy`: `type P(f !int)`의 `p.f!`가 `5`) |
| F-255 | `b.0.0` 파싱 | 구현 | 0.5.7 · `9d6a6049` | 실행 확인(`f255_nested_newtype.cy`: `b.0.0`이 `4`) |
| F-256 | `with Ops` 연산자가 borrow를 못 거침 | 구현 | 0.5.7 · `cc01283b` | 실행 확인(`f256_ops_borrow.cy`: `ra < rb`, `ra + b`, `-ra`, `for xs \|&m\|: m < b`) |
| F-265 | `[N]T` 끝 빈 조각 panic | 구현 | 0.5.9 · `0d67ab54` | 실행 확인(`f265_empty_end.cy`: `[3]int`의 `v[3..3]` · `v[3..]` 길이 `0`) |
| F-268 | cte 호출 깊이를 템플릿 깊이 20과 공유 | 구현 | 0.5.9 · `c277641e` | 실행 확인(`f268_ct_depth.cy`: `const F = fib(25)`가 `75025`) |
| F-269 | cte 문자열 연결 · `type_const` 초기화 | 구현 | 0.5.9 · `c277641e` | 실행 확인(`f269_ct_str.cy`: cte의 `'field' + str(i)`와 `Renamed[Foo]{field0=1, field1='x'}`, `str(7) + 'th'`) |
| F-272 | type const 이름 조회 · 메서드 | 설계 | 0.5.9 · `728eb0a0` | 실행 확인(`f272_type_const.cy`: `Al.make().a`, `const C = Al.seven()`, `Box[Foo].seven()`). const 이름으로 선언한 메서드는 회귀 시험 확인(`src/test/meta/type_const_members.cy`) |

### 동시성 (2)

| 번호 | 내용 | 축 | 닫은 릴리스 · 커밋 | 0.5.13 검증 |
| --- | --- | --- | --- | --- |
| F-111 | `Fiber.wait_ready`가 남의 Future 완료로 깨어남 | 구현 | 0.4.9 · `03d24f4e` | 실행 확인(`f111_wait_ready.cy`: 루트 블록에 그룹 · 다른 Future를 기다리는 fiber · 완료 fiber, 멈추지 않고 `6`) |
| F-188 | spawn 결과를 부모 힙에 잠금 없이 복사, 버린 Future에 쓰기 | 구현 | 0.4.18 · `d6a93539` | 실행 확인(`f188_spawn_send_test.cy`: 회귀 시험 `src/test/concurrency/spawn_send.cy`를 그대로 돌려 통과, `f188b_drop_future.cy`: 버린 Future 200개 뒤 정상). 경쟁 자체는 관찰할 수 없어 결과만 봄 |

### 평가 순서 (4)

| 번호 | 내용 | 축 | 닫은 릴리스 · 커밋 | 0.5.13 검증 |
| --- | --- | --- | --- | --- |
| F-98 | 한 식의 임시 수신자 호출이 왼쪽→오른쪽이 아님 | 구현 | 0.4.8 · `18dde37c` | 실행 확인(`f098_temp_recv_order.cy`: `mk 1` · `get 1` · `mk 2` · `get 2`, `say 3` 뒤 `mk 4`) |
| F-176 | 맵 키 · 범위 시작 · callee가 뒤 피연산자보다 늦게 계산 | 구현 | 0.4.18 · `621cabf3` | 실행 확인(`f176_key_callee_order.cy`: 맵 키 → 값, 범위 시작 → 끝, 슬라이스 수신자 → 시작 → 끝, callee → 인자. 포인터 인덱스는 회귀 시험 확인 `src/test/functions/eval_order.cy`) |
| F-184 | 복합 대입이 좌변을 두 번 계산 | 구현 | 0.4.18 · `d8d53a75` | 실행 확인(`f184_opassign_once.cy`: `ia[say(1)] += say(2)` · `geta(ha)[say(1)] += 1` · `ms[key('a')] += 10`에서 좌변이 한 번) |
| F-191 | 복합 대입 좌변의 사용자 연산자 두 번 실행 | 구현 | 0.4.18 · `06782308` | 실행 확인(`f191_opassign_user_op.cy`: 인덱스 식의 사용자 `+` · `@index`가 한 번(`plus`, `index 0`)) |

### 누수 (12)

| 번호 | 내용 | 축 | 닫은 릴리스 · 커밋 | 0.5.13 검증 |
| --- | --- | --- | --- | --- |
| F-43 | `^T` 순환 수거 · 탐지 없음(끝에서 panic으로 정책 결정, Weak는 두지 않음) | 설계 | 0.5.9 · `0cea0d33` | 실행 확인(`f043_cycle.cy`: `end` 뒤 'panic: Reference cycle: 2 heap objects are still alive after the program ended: `Node` x2. …', 종료 1. Linux musl도 같음). 회귀 시험 `memory/ref_cycle_panic.cy` · `concurrency/ref_cycle_spawn_panic.cy`도 등록 · 통과 |
| F-97 | `yield` 식의 임시 값 누수 | 구현 | 0.4.8 · `8de18b05` | 실행 확인(`f097_yield_temp.cy`: `yield mk(i).?`를 끝까지 돈 것과 첫 `yield`에서 버린 것 모두 dbg13 종료 0, 남은 객체 없음. `concurrency/generator.cy`도 dbg13으로 직접 돌려 통과) |
| F-102 | `main() -> T`의 힙 결과가 해제되지 않음 | 구현 | 0.4.9 · `8e180b9e` | 실행 확인(`f102_main_result.cy`: `fn main() -> str`가 힙 문자열을 돌려줘도 dbg13 종료 0). lib 시험 'The VM owns what main returns and releases it.' 통과 |
| F-107 | 인라인된 다른 청크 코드의 호출 지점이 취소 패드를 잃음 | 구현 | 0.4.9 · `06b0cd7b` | 실행 확인(`src/test/concurrency/scope_block.cy`를 dbg13으로 직접 돌림: `check_group_cancel` · `check_join_cancel` 포함 통과, 종료 0) |
| F-114 | `cl_vm_compile` 반복마다 컴파일 타임 힙 증가 | 구현 | 0.4.10 · `6bb7ff8a` | 회귀 시험 확인(lib 시험 `src/lib_test/compile.zig` 'Compiling again and again with one VM does not grow its memory.', lib-test 214/214) |
| F-141 | `.?` · `!`로 꺼낸 임시 관리 값이 `==` · `for`에서 샘 | 구현 | 0.4.12 · `260f48e0` | 실행 확인(`f141_unwrap_temp.cy`: `g().? == 'x1'` · `!=` · `for f()! \|x\|:` 뒤 dbg13 종료 0. `core/unwrap_temp_release.cy`도 직접 돌려 통과) |
| F-153 | 타입 안 맞는 컴파일 타임 인자 값 누수 | 구현 | 0.4.12 · `f0300aa8` | 실행 확인(`f153_ct_arg.cy`: 'CompileError: Expected argument `type`, found `EvalStr`, when calling `fn size(type) -> int`.', dbg13 출력에 누수 줄 없음). 회귀 시험 `meta/type_size_str_arg_error.cy` |
| F-163 | 캡처 둘 이상 pinned closure 누수 | 구현 | 0.4.16 · `17bf7879` | 실행 확인(`src/test/memory/closure_borrow_scope.cy`를 dbg13으로 직접 돌림: borrow 둘을 잡은 클로저 포함 통과, 종료 0). 비슷한 다른 누수는 열린 N-83(함수 포인터 사본) |
| F-193 | spawn 보내기 규칙 불일치, `FutureSyncState` 누적 | 설계 | 0.4.18 · `761270ae` | 회귀 시험 확인(lib 시험 `src/lib_test/limits.zig` 'The sync states of spawned threads are freed when both sides are done.') |
| F-209 | Linux `os.resolve_path` fd 누수 | 구현 | 0.4.21 · `33842c2f` | 코드 판독(`src/std/os.cy:1901-1903` `resolve_path`의 Linux 갈래가 `File{fd=fd}`로 감쌈). macOS는 `f209_resolve.cy`(5,000회, `ulimit -n 256`)가 통과하지만 결함은 Linux 갈래였고, musl 빌드는 FFI가 꺼져 `lc.open`에서 panic하므로 Linux에서 돌리지 못함 |
| F-210 | panic · 중단된 eval의 파일 핸들이 닫히지 않음 | 구현 | 0.4.21 · `33842c2f` | 회귀 시험 확인(`src/cli.zig:774` 'A file that a panic sweeps is closed.'. 이번에 adade453에서 `zig build cli-test`를 돌려 20/20 통과) |
| F-248 | `type.of(...)`가 피연산자를 실행 | 구현 | 0.5.7 · `4a40209f` | 실행 확인(`f248_typeof.cy`: `type.of(if (c) side() else 'y')` · `type.of(side())` · `type.of(c and side() == 'x1')`가 `str` · `str` · `bool`만 찍고 `side`의 `ran`은 한 번도 안 찍힘, dbg13 종료 0) |

### 자원 제한 부재 (4)

| 번호 | 내용 | 축 | 닫은 릴리스 · 커밋 | 0.5.13 검증 |
| --- | --- | --- | --- | --- |
| F-40 | 스택 성장 상한 없음 | 설계 | 0.4.4 · `f03cf24c` | 실행 확인(`f040_recurse.cy`: 'panic: Stack overflow. The stack limit is 134217728 bytes.', 종료 1, 0.25 s, RSS 상한 1 GiB 안. Linux musl도 같음) |
| F-41 | C 호스트가 할당 상한을 걸 수 없음 | 설계 | 0.4.5 · `b7fdf554`, 0.4.23 · `7e095a84` | 회귀 시험 확인(lib 시험 `src/lib_test/limits.zig` 'cl_vm_set_memory_limit turns runaway allocation into a panic.' · '… covers spawned threads.' · 'cl_vm_init_mem runs a VM on the C memory functions of a host.', `alloc_fail.zig` 'An allocation that fails during an eval is an error, and the VM can be used again.'). CLI에는 한도 옵션이 없어 스크립트로는 못 돌림 |
| F-181 | regex 캡처 그룹 수에 비례한 GB 메모리 | 구현 | 0.4.18 · `48a12914` | 실행 확인(`f181_regex.cy`: 빈 그룹 `()` 4,000개짜리 패턴의 `regex.compile`이 `error.TooBig`, 300그룹 패턴은 컴파일 · 검색됨, 0.04 s). 회귀 시험 `modules/regex.cy` |
| F-208 | 본문 `pass`뿐인 `while:`을 interrupt · fuel이 못 멈춤 | 구현 | 0.4.21 · `10f68eaa` | 회귀 시험 확인(lib 시험 `src/lib_test/limits.zig` 'cl_vm_set_fuel stops runaway loops and recursion.'). CLI에는 fuel · interrupt 옵션이 없음 |

### 무한 루프(hang) (1)

| 번호 | 내용 | 축 | 닫은 릴리스 · 커밋 | 0.5.13 검증 |
| --- | --- | --- | --- | --- |
| F-70 | `[]T.index`가 자기 자신을 불러 무한 루프 | 구현 | 0.4.4 · `dfaab96a` | 실행 확인(`f070_index.cy`: `[]int{3, 1, 2}.index(1)`이 `1`, 0.01 s) |

### 성능 (3)

| 번호 | 내용 | 축 | 닫은 릴리스 · 커밋 | 0.5.13 검증 |
| --- | --- | --- | --- | --- |
| F-109 | `Scope.run`이 끝난 fiber를 매 라운드 다시 훑음(제곱) | 구현 | 0.4.9 · `06b0cd7b` | 실행 확인(`f109_scope.cy`: 끝난 fiber k개 + k번 `suspend`하는 fiber 하나. k = 10,000에 2 ms, 20,000에 5 ms로 선형. rs10도 같음) |
| F-245 | 다중 대입의 `appended`가 버퍼 재사용 안 함(O(n²)) | 구현 | 0.5.6 · `9fb6e8b0` | 실행 확인(`f245_multi.cy`: `xs, n = xs.appended(i), n + 1`이 3만 · 6만 · 12만 번에 4.8 · 3.3 · 6.6 ms로 제곱이 아님). 회귀 시험 `memory/slice_reuse_multi_assign.cy` |
| F-271 | 디버그 빌드 cte 호출 할당 51초 | 구현 | 0.5.9 · `af54b747` | 다시 열림(Debug 빌드만, 0.5.11부터). 실행 확인(`f271_cte.cy`: `const F = fib(25)`가 0.5.10 Debug 2.0 s, 0.5.13 Debug 29.6 s, f3dd45bc Debug 29.2 s. ReleaseSafe는 0.5.10 · 0.5.13 모두 0.13 s). `1e7303fb`(N-40)가 컴파일 타임 매개변수 · 지역마다 `CtParam` 칸을 할당하게 해(`src/sema_resolve.zig:385` `newSlot`) Debug 할당기의 스택 트레이스 기록 비용이 돌아왔다. `Chunk.inline_eval_pool` 재사용은 그대로 있다. N-146 |

### 플랫폼 · ABI (7)

| 번호 | 내용 | 축 | 닫은 릴리스 · 커밋 | 0.5.13 검증 |
| --- | --- | --- | --- | --- |
| F-99 | wasm32에서 `CLValue` 값 전달 ABI가 헤더와 다름 | 구현 | 0.4.8 · `8de18b05` | 코드 판독(`src/lib.zig:966` `cl_thread_retain(t, val: u64)`, `:1011` `cl_array_empty … u64`, `:1059` `cl_lift … u64`). wasm32 빌드는 돌리지 않음 |
| F-143 | wasm32 `str.is_utf8` 등 정수 캐스트 panic | 구현 | 0.4.12 · `260f48e0` | 코드 판독(`src/heap.zig:901` `PtrSpan.items`가 `@truncate(self.ptr)`, `src/builtins/string.zig`의 `initPtrSpan` · `isUtf8`이 `span.items`를 씀). wasm32는 돌리지 않음 |
| F-152 | wasm32 줄 읽기 캐스트 panic | 구현 | 0.4.12 · `715ec6e7` | 코드 판독(`src/std/io.zig:25` `indexOfNewLine(buf.items(u8))`가 같은 `PtrSpan.items`를 씀). wasm32는 돌리지 않음 |
| F-189 | wasm32-freestanding 빌드 실패(지원 철회) | 구현 | 0.4.19 · `aeb58b66` | 코드 판독(`build.zig` · `docs/build.md`에 freestanding 타깃 없음, `docs/decisions/project_drop_wasm_freestanding.md`). 빌드는 돌리지 않음 |
| F-217 | `os.stdin()` 등이 쓰레기 핸들 | 구현 | 0.4.23 · `30800fda` | 실행 확인(`f217_std.cy`, macOS: `os.stdout().write` · `os.stderr().write`가 그대로 쓰이고 종료 0). Windows의 `GetStdHandle` 갈래는 확인하지 못함 |
| F-258 | aarch64 Linux `O_DIRECTORY` 값 | 구현 | 0.5.9 · `f6ee09dc` | 코드 판독(`src/std/libc.cy:121-126`: `linux_arm`이면 `O_DIRECTORY` 0x4000, 아니면 0x10000). musl 빌드는 FFI가 꺼져 `os.open_dir`을 Linux에서 돌리지 못함 |
| F-263 | Linux `os.copy_file` 미구현 panic | 구현 | 0.5.9 · `f6ee09dc` | 코드 판독(`src/std/os.cy` `copy_file`의 `#else` 갈래가 읽고 쓰는 복사). macOS 갈래는 실행 확인(`f263_copy.cy`: `copy me`). Linux musl은 FFI가 꺼져 `lc.open`에서 panic하므로 돌리지 못함. 회귀 시험 `modules/os_files.cy`는 macOS에서 통과 |

### 상태 손상 (1)

| 번호 | 내용 | 축 | 닫은 릴리스 · 커밋 | 0.5.13 검증 |
| --- | --- | --- | --- | --- |
| F-05 | `cl_vm_validate`가 VM을 reset해 세션 변수를 지움 | 설계 | 0.4.4 · `707b03e1` | 회귀 시험 확인(lib 시험 `src/lib_test/session.zig` 'cl_vm_validate checks against the session without resetting it.') |

### 의미 정의 (3)

| 번호 | 내용 | 축 | 닫은 릴리스 · 커밋 | 0.5.13 검증 |
| --- | --- | --- | --- | --- |
| F-29 | 종료 시 전역 `@deinit`이 main 지역보다 먼저 | 설계 | 0.4.4 · `19873949` | 실행 확인(`f029_deinit_order.cy`: `end of main` → `deinit local b` → `deinit local a` → `deinit global`). 회귀 시험 `memory/program_deinit_order.cy`. 전역끼리의 순서는 0.5.13 뒤 선언 역순으로 바뀜(N-134) |
| F-96 | `main() -> !T`의 오류가 버려짐, `trim` 다중 구분자(trace 위치는 O-12) | 설계 | 0.4.8 · `a14e33c7` | 실행 확인(`f096_main_err.cy`: `fn main() -> !int`의 오류가 'panic: Unwrapped error `error.NotFound`.', 종료 1. `f096_trim.cy`: `'abc  \r'.trim_right({' ', '\r', '\t'})`가 `abc`, `'abc'.trim('')`이 끝남, 10만 개 `join`이 0.05 s). trace 위치는 O-12 |
| F-214 | 중단 요청에 안 멈추는 스레드에서 `os.cmd` 재실행 | 구현 | 0.4.22 · `9165b1aa` | 코드 판독(`src/std/os.zig:206` `cmdFailFor`, 호출 `:383` · `:397` · `:402`). 경로를 만드는 시험은 여전히 없음 |

### 진단 (16)

| 번호 | 내용 | 축 | 닫은 릴리스 · 커밋 | 0.5.13 검증 |
| --- | --- | --- | --- | --- |
| F-13 | 끝난 제너레이터 `next()`가 'unexpected 4' | 구현 | 0.4.3 · `a2236c78` | 실행 확인(`f013_gen_done.cy`: 끝난 뒤 첫 `next()`는 `none`, 그다음은 'panic: Generator is already done.', 종료 1) |
| F-31 | `meta.stack_trace()`가 바깥 프레임 둘을 지움(잔여는 O-7) | 구현 | 0.4.4 · `ca4ea5b8` | 실행 확인(`f031_stack_trace.cy`: `inner` · `outer` · `main` 세 프레임이 모두 찍힘). `dump_frame` 잔여는 O-7 |
| F-52 | 요약 오류에 ANSI 코드, 맨 표현식 값 반환 주석 틀림 | 구현 | 0.4.5 · `ea06b925` | 실행 확인(`f052_ansi.cy`: 파이프로 받은 오류 출력에 ESC 바이트 없음). lib 시험 'Compile error summaries have no escape codes unless the host asks.' · 'cl_vm_compile_error returns the location of a compile error.' 통과 |
| F-62 | 덤프의 피연산자 위치가 1바이트 명령 시절 기준 | 구현 | 0.4.4 · `ca4ea5b8` | 실행 확인(`f062_dump.cy`의 `cyber compile` 덤프: 뒤로 가는 `jump`가 `jmp @184`, `lnot` · `new` · `release` · `unwrap_addr`의 피연산자가 레지스터로 찍힘). 피연산자가 안 찍히는 명령은 S-11 |
| F-63 | 트레이스의 main 스택 크기가 0xAAAA(undefined 읽기) | 구현 | 0.4.3 · `07e66fad` | 실행 확인(trace13 `-v one.cy`: `vm: main stack size: 15`. 코드는 `src/vm.zig:916`) |
| F-75 | `print(slice)`가 타입 이름, 정수 값 float이 소수점 없이 출력 | 설계 | 0.4.19 · `cadd32f0` | 실행 확인(`f075_print.cy`: `print([]int{1, 2, 3})`이 `{1, 2, 3}`, `add(1.0, 2.0)`이 `3.0`, `1e21`이 `1000000000000000000000.0`, `dump(xs)`가 원소를 찍음) |
| F-122 | 리터럴 오류가 원인을 말하지 않음 | 구현 | 0.4.11 · `64ac86bc` | 실행 확인(`f122_a.cy`: 'Expected `=` between a key and a value. An initializer uses `key=value`, not `key: value`.', `f122_b.cy`: 'A list literal uses braces: `{a, b}` or `[]T{a, b}`.', `f122_c.cy`: 타입 없는 `{'a', 'b'}`가 `{'a', 'b'}`로 찍힘) |
| F-124 | `print(f())`가 `!T` 값 대신 타입 이름 | 설계 | 0.4.11 · `b6c7f713` | 실행 확인(`f124.cy`: 'CompileError: Can not print `!str`. Unwrap it with `!` first, or handle the error with `!else` or `try`.') |
| F-125 | Python 습관(`for x in xs`) 오류 문구 | 구현 | 0.4.11 · `78b23f89` | 실행 확인(`f125_a.cy`: 'Expected `:` or `\|x\|:`. A `for` loop is written `for xs \|x\|:` or `for 0..n \|i\|:`, not `for x in xs:`.', `f125_b.cy`: 'Expected the element type of `[n]T`. A list literal uses braces: …') |
| F-126 | 없는 메서드 오류가 대안을 말하지 않음 | 구현 | 0.4.11 · `d91b0d35` | 실행 확인(`f126.cy`: 'Can not find the symbol `find` in `str`. Did you mean `index`?') |
| F-129 | 고칠 방법을 말하지 않는 오류 문구 10개 | 구현 | 0.4.11 · `63e35e88` | 실행 확인(10개 가운데 셋: `f129_a.cy` 'Undeclared variable `x`. To declare a new variable, write `x := ...`.', `f129_b.cy` 'Write `else cond:`, not `else if cond:`.', `f129_c.cy` 'Field `length` does not exist in `[]int`. Did you mean the method `len()`?'). 나머지 일곱은 기록 인용 |
| F-134 | 세션에서 틀린 곳으로 이끄는 문구 넷 | 구현 | 0.4.11 · `bf5967db` | 실행 확인(넷 가운데 셋: `f134_a.cy` 'Field `len` does not exist in `[]int`. Did you mean the method `len()`?', `f134_b.cy` '`not` takes a `bool`. Found `?int`. For an option, compare with `none` …', `f134_c.cy` 'Can not find the symbol `to_upper` in `str`. Did you mean `upper`?'). `persist_main` 캡처 문구는 기록 인용 |
| F-178 | 언어 서버가 오류 모듈 진단을 빈 목록으로 덮음 | 구현 | 0.4.18 · `4b8d1e1b` | 코드 판독(`src/lsp/server.zig`의 `if (self.docs.contains(related)) continue;`, 시험 `src/lsp/test.zig:1812` 'Opening or closing a module with an error keeps its diagnostics.'). lsp-test는 이번에 돌리지 않음 |
| F-230 | `print(Map)`이 내부 구조를 찍음 | 구현 | 0.5.3 · `73a63ef9` | 실행 확인(`f230.cy`: `print(m)` · `'%{m}'`가 `{'a': 1}`, `Array`가 `{1, 2}`, `print(&bag)`가 `Bag{m={'k': 2}, a={3}}`) |
| F-231 | NoCopy `Array.pop` 힌트가 없는 메서드를 권함 | 구현 | 0.5.3 · `73a63ef9` | 실행 확인(`f231.cy`: 'Can not find the symbol `pop` in `Array[R]`. `pop` would copy the element out, and `R` can not be copied. Borrow an element with `&xs[i]` or `for xs \|&e\|:`, and remove it with `remove(i)`.') |
| F-234 | `str(Point)` 문구가 'Unsupported passStmt' | 구현 | 0.5.3 · `7a14a771` | 실행 확인(`f234.cy`: 'Can not convert `Point` to `str`. Interpolate it in a string for the text that `print` shows, or declare the type `with Display` and give it a `text()` method.') |

### API · 문서 불일치 (11)

| 번호 | 내용 | 축 | 닫은 릴리스 · 커밋 | 0.5.13 검증 |
| --- | --- | --- | --- | --- |
| F-32 | 문서의 `try` 블록이 sema에서 항상 거부 | 설계 | 0.4.4 · `e2998e91` | 실행 확인(`f032_try.cy`: `try:` … `else \|err\|:`가 `caught error.Negative`). 회귀 시험 `control_flow/try_block*.cy` |
| F-33 | `-cc` · `-tcc` 실패, `cyber fmt` TODO panic | 설계 | 0.4.6 · `d81cd187` | 실행 확인(`cyber fmt f033_fmt.cy`가 제자리 재서식하고 종료 0. `cyber -cc one.cy`는 'error: The C backend (-cc) was removed. Run without the option.', 종료 1) |
| F-42 | fuel off-by-one(문서로 확정, 잔여는 O-10) | 설계 | 0.4.4 · 문서 | 코드 판독(`src/include/cyber.h:588` 'Limits each following eval to `fuel` checkpoints …', `docs/decisions/project_vm_interrupt.md` 17행 "n+1번째 검사점에서 멈춘다"). 잔여는 O-10 |
| F-50 | print 콜백 첫 인자가 `CLThread*`가 아니라 VM | 구현 | 0.4.5 · `85a0f229` | 회귀 시험 확인(lib 시험 `src/lib_test/api.zig` 'print and eprint callbacks receive the running thread.') |
| F-51 | 헤더에만 있는 함수 · 죽은 매크로 | 구현 | 0.4.5 · `85a0f229` | 회귀 시험 확인(lib 시험 `src/lib_test/api.zig` 'Every function declared in cyber.h is exported.') |
| F-53 | CLI가 내장 소스 대신 디스크 `core.cy`를 읽음 | 구현 | 0.4.7 · `919667f7` | 실행 확인(이 장의 모든 실행이 저장소 밖 디렉터리에서 `src/` 없이 rs13 하나로 돈다. 트레이스의 core 위치도 파일 경로가 아니라 `core:6783:12` 꼴) |
| F-65 | `Sendable` · `Future.get` · `aio` 등 문서와 코드 불일치 | 설계 | 0.4.5 · `5deafb4c` | 실행 확인(일부: `f065_spawn.cy`가 `float` · `bool` · enum · `symbol` 인자를 `spawn`으로 보내 `3.0`, 결과 타입 `Future[float]`) · 코드 판독(`docs/build.md` 22행 `zig build trace-test`, `docs/docs.md`에 `Future.get` 없음). 나머지 문서 정정은 기록 인용 |
| F-77 | 매뉴얼 예제 여럿이 실제 문법과 다름 | 설계 | 0.4.5 · `fa37ffdb` | 실행 확인(`f077_enum.cy`: `int(Color.green)`이 `1`, `var f Func[FN] = \|a\| a + k`가 동작, `print([]int{1, 2, 3})`, 끝에서 빠져나가는 `!else \|err\|:` 블록). 끝에 닿는 `!else` 블록은 'An `!else` block must not reach its end. …' 오류로 안내함 |
| F-133 | `cl_thread_ret` 전 매개변수 읽기가 segfault | 구현 | 0.4.11 · `bf5967db` | 회귀 시험 확인(lib 시험 `src/lib_test/api.zig` 'A host function can read its parameters before it takes the return slot.') |
| F-137 | 함수 값 경로의 호스트 함수 매개변수 순서 문제 | 구현 | 0.4.11 · `6a155275` | 회귀 시험 확인(lib 시험 `src/lib_test/api.zig` 'A host function called through a function value reads its parameters first.') |
| F-195 | C 백엔드가 아무것도 컴파일하지 못함(삭제) | 설계 | 0.4.19 · `54ce4f2e` | 실행 확인(`cyber -cc one.cy`가 'error: The C backend (-cc) was removed. Run without the option.', `cyber help`에 `-cc` · `-tcc` · 'Experimental' 없음) |

### 테스트 체계 (2)

| 번호 | 내용 | 축 | 닫은 릴리스 · 커밋 | 0.5.13 검증 |
| --- | --- | --- | --- | --- |
| F-64 | behavior 테스트 수작업 목록에서 빠진 파일 · 죽은 테스트 | 구현 | 0.4.5 · `1f99ac64` | 실행 확인(목록 대조: `src/test`의 `.cy` 1,770개, `run.case` 1,738개, behavior 통과 1,739/1,739). 당시의 미등록 · 죽은 파일은 정리된 그대로다(`control_flow/unreachable_error.cy`만 주석 처리로 남음). 다만 같은 꼴이 새로 생겼다: 0.5.13에 등록되지 않은 시험 파일 셋(N-147) |
| F-139 | 오류 테스트 여덟 개가 등록되지 않음 | 구현 | 0.4.11 · `b450f535` | 실행 확인(같은 대조: 당시 여덟 개는 모두 등록돼 있음). 같은 꼴의 새 미등록 셋은 N-147 |

### 죽은 코드 (1)

| 번호 | 내용 | 축 | 닫은 릴리스 · 커밋 | 0.5.13 검증 |
| --- | --- | --- | --- | --- |
| F-61 | 죽은 코드 · 모듈(`fiber.zig`, `map.zig`, `jit/` 등) | 구현 | 0.4.4 · `7a7ee183` | 코드 판독(`src/fiber.zig` · `src/map.zig` · `src/llvm_gen.zig` · `src/jit/` 없음, `getOrPushConst` · `consts_ptr` 없음. `src/vm.h:451`의 `Fiber`는 0.4.7에 되살린 stackful fiber의 것이라 잔재가 아님) |

### 결함 아님 (1)

| 번호 | 내용 | 축 | 닫은 릴리스 · 커밋 | 0.5.13 검증 |
| --- | --- | --- | --- | --- |
| F-60 | `ptr_table`의 용도 오해(결함 아님, 문서 정정) | - | 해당 없음 | 해당 없음(0.5.13에서도 `ptr_table`은 스택 이동 보정용) |

### 닫힌 항목의 표본 재실행

닫힌 항목 몇 개를 0.5.13으로 다시 돌렸다(실행 확인. macOS aarch64의 rs13과 Linux aarch64 musl의 musl13에서 출력이 같다).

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

F-220(`int.min / -1`)은 'panic: Integer overflow.', F-40(끝없는 재귀)은 'panic: Stack overflow. The stack limit is 134217728 bytes.',
F-43(`^Node` 둘의 순환)은 'panic: Reference cycle: 2 heap objects are still alive after the program ended: `Node` x2. …'로 끝난다(모두
종료 1, 두 플랫폼 같음. 예제는 `f220.cy` · `f040_recurse.cy` · `f043_cycle.cy`).

이 절 위 표들(누수부터 결함 아님까지 62건)의 `0.5.13 검증` 칸을 방법으로 세면 실행 확인 40, 회귀 시험 확인 10, 코드 판독 11, 해당 없음 1(F-60)이다.
실행 확인은 0.5.13 ReleaseSafe(rs13)로 했고, 누수 항목은 Debug(dbg13)로도 돌렸다. 0.5.13에서 프로그램 끝에 남은 힙 객체는 빌드 모드와
무관하게 'Reference cycle: …' panic이 되므로(N-83의 재현이 그렇게 끝난다) 종료 0이 곧 남은 객체가 없다는 뜻이다. 회귀 시험 확인은
adade453에서 돌린 behavior 1,739/1,739 · lib-test 214/214 · cli-test 20/20 통과에 기댄다. 예제 파일은 scratchpad의 `ex/10f/`에 있다.
Linux에서만 나던 결함(F-209 · F-258 · F-263)은 다시 돌리지 못했다. musl 빌드는 FFI가 꺼져 `os`의 libc 호출이 panic하기 때문이다(S-2).

판정이 뒤집힌 것은 하나다. F-271(Debug 빌드의 cte 호출 비용)은 0.5.9에 닫혔지만 0.5.11의 `1e7303fb`가 같은 꼴의 할당을 다른 자리에 다시
들여 0.5.13 Debug 빌드에서 `const F = fib(25)`가 약 30초다(0.5.10 Debug는 2초). 배포 바이너리(ReleaseSafe)는 영향이 없다. F-64 · F-139가
고친 "등록되지 않아 돌지 않는 시험"도 그 항목들은 닫혀 있지만 같은 꼴이 새로 셋 생겼다(`functions/inline_arg_order.cy` ·
`functions/inline_ptr_args_stack_move.cy` · `memory/coalesce_ptr_stack_move.cy`. 직접 돌리면 통과한다).

### 닫힌 O 항목 (14)

0.5.10 판이 5절에 열린 항목으로 실었고 0.5.13에서 닫혀 있는 O 항목이다. 14개 모두 0.5.11에 처음 든 커밋으로 닫혔다. O-13만 코드 판독이고
나머지는 0.5.13 바이너리로 다시 돌렸다(O-14 · O-15는 adade453의 `libcyber.a`에 링크한 C 호스트로). 각 절은 원래 결함, 닫은 커밋과 결정
문서, 0.5.13의 동작, 남은 한계를 적는다. 예제는 세션 scratchpad의 `ex/10o/`에 있다.

#### O-1. spawn 스레드가 쓴 관리 타입 전역 (F-273)

닫힘. 0.5.11(`544fcbab`, 2026-12-11, `docs/decisions/project_spawn_globals.md`). 검증: 실행 확인(rs13 · dbg13) + 회귀 시험
확인(`src/test/concurrency/spawn_global_write_panic.cy` · `spawn_global_read_panic.cy` · `spawn_global_deinit_panic.cy` ·
`spawn_global_plain.cy`, 모두 `behavior_test.zig`에 등록).

원래 결함. 전역은 VM에 하나이고(`src/vm.zig:78` `globals`) 힙은 스레드마다 따로다. spawn 스레드가 관리 타입 전역에 새 값을 넣으면
그 값은 spawn 스레드의 힙에 있고, 스레드가 끝나 힙이 정리되면 전역은 해제된 메모리를 가리켰다. `spawn`은 인자 · 결과의
sendability만 보았다(core `@check_sendable`). 0.5.10에서 future를 await하면 0.5.9의 순환 검사가 틀린 진단('Reference cycle: 1 heap
object is still alive after the thread ended: …')으로 우연히 멈췄고, future를 버리면(`f273_no_await.cy`) 다음 `print(g)`가
'Segmentation fault at address 0xaaaaaaaaaaaaaaa6'으로 호스트를 끝냈다(macOS 134, Linux 139). 스크립트만으로 호스트 프로세스를
끝내는 경로였다.

고친 방식. 힙 값을 담은 전역(`Type.isManaged()`)은 main 스레드의 것으로 정했다. 그런 전역의 주소를 얻는 명령 `GLOBAL_ADDR`
(`src/vm.c:2029`)이 스레드 id가 0이 아니면 `zPanicGlobalOffMain`(`src/vm.zig:1586`)으로 panic한다. 컴파일 타임 거절(호출 그래프
분석)과 thread-local 전역은 버렸다(결정 문서 "버린 안").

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

future를 버리는 `f273_no_await.cy`는 0.5.13에서 `{}` 두 줄을 찍고 종료 0이다(rs13 · dbg13 같음). spawn 스레드는 대입 전에 panic하고,
await 없이 버린 future의 panic은 보고되지 않는다(`dropThreadResultQuiet`, `src/worker.zig:411`).

남은 한계(결정 문서 "남은 것", 일부 실행 확인). 검사는 접근할 때 나므로 스레드가 그 줄에 닿지 않으면 보고도 없다. `Ptr[T]`는 검사
밖이다. 힙 값을 담지 않은 전역(`global n int`)은 spawn 스레드가 그대로 읽고 쓴다(`spawn_global_int.cy`: spawn 스레드의 `n += 1`
뒤 main의 `print(n)`이 `1`. 메모리 안전은 지켜지지만 워드 하나의 경쟁은 언어가 막지 않는다). 버린 future의 panic이 조용한 것,
panic trace가 await 자리만 가리키는 것도 그대로다. 공유 가변 상태를 위한 동기화 타입은 계획으로만 있다.

#### O-2. spawn 스레드와 main이 같은 전역을 동시에 쓴다 (신규 N-2)

닫힘. 0.5.11(`544fcbab`, O-1과 같은 커밋 · 결정 문서). 검증: 실행 확인(rs13, 여섯 번 순차 실행 모두 같은 panic) + 회귀 시험
확인(`src/test/concurrency/spawn_global_read_panic.cy`).

원래 결함. O-1과 뿌리가 같고, 쓰기가 아니라 읽기만 해도 다른 스레드가 같은 전역 컨테이너를 키우면 data race였다.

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

0.5.10에서는 결과가 실행마다 달랐다(macOS 아홉 번 가운데 'Out of bounds index: N' 여덟 번, 'Segmentation fault at address 0x148' 뒤
abort 한 번. Linux에서는 가끔 정상 종료). 0.5.13에서는 여섯 번 모두 결정적으로 다음 panic이다(종료 1).

```text
panic: Spawned thread panicked: A spawned thread cannot use the global `names`: a global that holds heap values belongs to the main thread. Pass the value as an argument of `spawn`, and send the result back through the future.
```

읽기도 `GLOBAL_ADDR`을 거치므로 O-1의 검사 하나가 읽기 경쟁까지 막는다. F-273의 행이 적었던 첫째 후보(쓰기만 컴파일 오류로)가
막지 못하던 쪽이다.

비교(연구 과제로서는 그대로 남는다). Rust의 `static`은 `Sync`여야 하고 `static mut` 접근은 `unsafe`다. Swift 6의 strict
concurrency는 전역 가변 변수를 global actor에 격리하거나 `nonisolated(unsafe)`로 표시하게 한다. Go는 허용하고 race detector로 사후에
잡는다. Cyber가 고른 것은 "힙 값을 담은 전역은 main 스레드에 격리, 위반은 실행 시간 panic"이다. Swift의 actor 격리를 정적 검사
없이 동적 검사 하나로 줄인 꼴이고, 대가는 오류가 컴파일이 아니라 그 줄에 닿을 때 난다는 것과 스레드 사이의 공유 가변 상태를 표현할
수단(동기화 타입)이 아직 없다는 것이다.

#### O-3. 두 `^T` 핸들과 지역에 담은 borrow (신규 N-1)

닫힘. 0.5.11(`ed97994f`, 2026-12-09, `docs/decisions/project_alias_exclusivity.md` "지역에 담은 빌림"). 검증: 실행 확인(rs13 ·
dbg13, 아래 예제 일곱) + 회귀 시험 확인(`src/test/memory/alias_local_borrow.cy`, `alias_local_borrow_panic.cy` 등
`alias_local_*` 12개, `behavior_test.zig`에 등록).

원래 결함. 정적 borrow checking은 이름 단위라 `a`와 `b`가 같은 객체라는 것을 모르고, 0.5.8의 실행 시간 배타성 표시는 호출 · 반복이
진행 중인 동안만 걸렸다. 그래서 "버퍼 안을 가리키는 borrow를 지역에 담는다 + 쓰기는 다른 `^T` 지역(또는 그 별칭에 닿는 호출)으로
한다"가 use-after-free였다. 0.5.10에서 `probe_ref_alias.cy`는 종료 0으로 쓰레기 값을 찍었고, 원소가 `str`인 06장의
`17_alias_direct.cy`는 Zig 안전 검사 'integer does not fit in destination type'으로 호스트가 abort했다(134). raw pointer · spawn ·
FFI 없이 스크립트만으로 닿았다.

고친 방식. 지역에 담은 borrow의 표시를 그 지역의 마지막 사용까지 둔다(사용자 결정 2026-12-09의 1안. 정적 거절은 너무 많은 코드를
막아 버렸다). 문장이 borrow를 지역에 담으면 sema가 빌린 자리를 모아(`src/sema_alias.zig:1801` `endStmtHolds`) 문장 뒤에 숨은 표시
지역을 선언하고, 정적 계수가 그 borrow를 더 세지 않게 되는 문장에서 표시를 끝낸다(`:2205` `endFreeHolds`). 바깥 블록의 지역이
안쪽 블록에서 그런 borrow를 받으면 표시가 먼저 끝나므로 컴파일 오류다(`:2320` `checkHoldOutlives`). 호출 · 반복의 표시는
`:278` `markCallArgs`, `:1131` `markLoop`다.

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

`print(r.*)`를 반복 앞으로 옮기면(`probe_ref_alias_lastuse.cy`) 표시가 마지막 사용에서 끝나 `1`과 `103`을 찍고 종료 0이다. 06장의
예제와 변형도 다시 돌렸다(모두 rs13, 실행 확인).

| 예제 | 꼴 | 0.5.10 | 0.5.13 |
| --- | --- | --- | --- |
| `17_alias_direct.cy` | `h2 := h; r := &h.xs[0]; h2.xs = {'zz'}` | 호스트 abort(134) | panic 'Cannot change `h2.xs` while a local borrows `h.xs[0]`, …'(종료 1) |
| `17_alias_ref_hole.cy` | `h2`를 함수에 넘겨 그 안에서 `o.xs = {...}` | 같은 abort | panic 'Cannot change `o.xs` while a local borrows `h.xs[0]`, …'(종료 1) |
| `17_alias_local_hole.cy` | 전역 `g`를 지역 `h`로 받아 borrow하고, 전역을 바꾸는 함수를 호출 | 같은 abort | panic 'Cannot change `g.xs` while a local borrows `h.xs[0]`, …'(종료 1) |
| `17_alias_call_panic.cy` | borrow를 지역에 담지 않고 호출 인자로 넘김 | 호출 표시가 잡음 | 같음: 'Cannot change `o.xs` while a call or a loop up the stack borrows `h.xs[0]`, …' |
| `17_alias_same_name_err.cy` | 같은 이름으로 `h.xs = {...}` | 컴파일 오류 | 같음: 'Expected exclusive access. There is another active borrow to `h`.' |
| `probe_ref_alias_fn.cy` | 같은 일을 함수 경계로 옮김(`peek(&a.*[0], a)`) | 호출 표시가 잡음 | 같음: 'Cannot change `b.*` while a call or a loop up the stack borrows `a.*[0]`, …' |

06장의 세 변형 파일은 0.5.10 판의 표에 적힌 꼴대로 이번에 다시 쓴 것이라 원본과 글자까지 같지는 않다.

남은 한계. 이 항목이 가리킨 꼴(`^T` 뒤 자리의 borrow를 지역에 담기)은 닫혔지만, 같은 계통의 구멍은 그 뒤 6절의 N-행으로 이어졌다
(N-11 ~ N-20의 `scope` 호출이 돌려준 borrow, N-42 ~ N-58의 갈래 값 · span · 전역 자리, N-56 · N-61의 버퍼를 나눠 가진 `[]T`
사본). 0.5.13의 결정 문서가 구멍으로 남긴 것은 "버퍼를 나눠 가진 슬라이스" 절의 '남은 것'이다(호출이나 계산 키의 맵이 돌려준
슬라이스에 쓰기 `id(xs)[0] = v`, 안쪽 블록에서 바깥 지역에 담은 슬라이스 원소 borrow 등. 기록 인용, 이 절에서는 돌리지 않았다.
6절 N-56 행). 표시는 여전히 문장 단위로 끝난다.

비교. Swift의 SE-0176은 접근(access)마다 구간을 두고, class property · 전역 · escaping closure가 잡은 변수는 그 구간을 실행 시간에
기록한다(지역 · `inout` 매개변수 · struct property는 대개 정적으로 검사한다). Swift에서는 `inout` 접근을 지역에 담아 둘 수 없어 구간이
항상 호출이나 식 하나로 닫히므로, 기록의 lifetime이 접근의 실제 lifetime과 같다. Cyber는 borrow를 지역에 담을 수 있고 그 lifetime은
이름의 마지막 사용까지인데, 0.5.10의 기록은 선언 문장에서 끝났다. 0.5.11은 0.5.10 판이 적은 두 길 가운데 "sema가 아는 lifetime을
런타임 표와 잇는" 쪽을 골랐다. 대가는 표시를 끝내는 시점이 sema의 마지막 사용 판정(소스 텍스트 기준, 5절 S-5)에 달려 있다는 것이고,
그 판정의 오차가 이제 컴파일 오류가 아니라 실행 시간 panic의 유무를 좌우한다(N-51의 고침이 주석 · 문자열 속 이름을 건너뛰게 한 이유).

#### O-4. 조건식 안의 `scope` borrow 호출 (문서화된 안전 쪽 오탐)

닫힘. 0.5.11(`176ca913`, 2026-12-13, `docs/decisions/project_alias_exclusivity.md` "`scope` 호출을 거친 빌림의 남은 꼴과 조건
오탐"). 검증: 실행 확인(rs13 · dbg13, 비교 rs10) + 회귀 시험 확인(`src/test/memory/alias_scope_branch_cond.cy`).

```cyber
-- probe_alias_false_positive.cy
type G:
    xs Array[int]

fn first(scope xs &Array[int]) -> scope &int:
    return &xs[0]

g := ^G{xs={1, 2}}
if first(&g.xs).* == 1:
    g.xs = {9}
print(g.xs)
```

원래 결함. borrow를 돌려주는 호출의 표시가 그 문장 끝까지 가는데 `if` · `while`의 문장 끝은 본문 뒤라, 조건에서 끝난 borrow가
본문의 대입을 막았다. 0.5.10(rs10으로 다시 확인)은 'Cannot change `g.xs` while a call or a loop up the stack borrows it: …'로
panic했다(종료 1). 안전 쪽 오탐이었다.

0.5.13(종료 0):

```text
{9}
```

고친 방식. `semaCondExpr`(`src/sema_stmt.zig:1544`)가 조건 값을 숨은 `_cond` 지역에 담고, 조건이 만든 숨은 지역을 본문 전에 소멸 ·
borrow 해제한다. 부수 효과로 조건 임시 값의 `@deinit`이 본문 전에 돈다. unwrap 캡처 조건(`if e |v|`)은 그대로다(결정 문서).

O-3과 짝이던 항목이다. 하나는 표시가 너무 짧았고 하나는 너무 길었으며, 둘 다 "표시의 lifetime을 문장 경계로 근사한다"는 같은
선택에서 나왔다. 둘 다 문장보다 정밀한 경계(마지막 사용, 조건식의 끝)를 따로 넣어 닫았다. 같은 종류의 안전 쪽 오탐은 갈래 값 쪽에
남아 있다(결정 문서 "마감 판정": `ident(if (c) &h.xs[0] else first_of(&h))` 등은 고치지 않기로 함. 기록 인용).

#### O-13. `docs/history/embedding_cli.md`의 C API 수 (F-66)

닫힘. 0.5.11(`dfbb595d`, 2026-12-06, 문서 주석으로). 검증: 코드 판독.

역사 문서는 "C API 함수 수 101개"라고 적었고 0.5.10의 `src/include/cyber.h`와 맞지 않았다. `dfbb595d`가 그 줄(48행)에 "이 절은
0.4.2 시점의 기록이다. 0.5.10의 `src/include/cyber.h`에서 같은 정규식으로 센 고유 이름은 150개이고 주석 속 이름도 들어가므로,
수는 셈 방법과 함께 읽는다"를 덧붙였다. 역사 문서를 고치지 않고 시점을 밝히는 저장소의 관행대로 닫은 것이다. 0.5.13의 헤더에서
`cl_*(` 꼴의 고유 이름은 161개다(`rg -o '\bcl_[a-z0-9_]+\(' src/include/cyber.h | sort -u | wc -l`, 주석 속 이름 포함). 0.5.10 판의
"155개"는 `cl*(` 꼴로 센 값이고, 같은 방법으로 0.5.13은 166개다.

#### O-14. `meta.load`: deny 셋 밖의 컴파일 타임 파일 읽기 (신규, 08장 E7. 0.5.11에서 닫힘)

원래 결함(0.5.10). `meta.load(path)`는 컴파일 타임에 main 소스 uri의 디렉터리 기준으로 파일을 읽어 문자열 상수로 돌려주는데, 경로를
거르지 않아 절대 경로와 `..`가 그대로 통했고 `deny_raw_ptrs` · `deny_spawn` · `deny_ffi` 어느 것의 대상도 아니었다. 세 deny를 모두 켠
라이브러리 호스트가 `/tmp/turn.cy` 같은 경로꼴 uri로 eval하면 `meta.load('/etc/hosts')`가 읽혔다(`ex/08/lib_meta2`, 0.5.10 판의 실행 확인.
CLI는 rs10으로 다시 돌려 `true`를 확인했다). uri가 디렉터리 없는 `main`이면 'CompileError: Cannot determine root path.'였으므로 방어는 uri
모양에 기댄 우연이었다.

닫힘. `bffa976e`(2026-12-11, "Restrict meta.load to the main source directory and deny it with deny_ffi"), 처음 포함한 릴리스 0.5.11,
결정 `docs/decisions/project_meta_load_root.md`. 둘을 함께 했다. (1) main 소스 디렉터리 밖을 가리키는 경로는 컴파일 오류다
(`src/builtins/meta.zig:577` `load_`, 문구는 `:590` · `:614`). (2) `deny_ffi`가 스크립트 chunk의 `meta.load` 호출 자체를 막는다(`:583`).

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

(종료 1.) `meta.load('../10n/x.txt')`도 같은 오류이고(`meta_dotdot.cy`), 같은 디렉터리의 `inside.txt`는 읽힌다(`meta_inside.cy`, `true`).
호스트 쪽은 다음과 같다.

| 호스트 설정 | uri | 경로 | 결과 |
| --- | --- | --- | --- |
| deny 셋 켬 | `main` | `/etc/hosts` | 'CompileError: `meta.load` is not allowed. The host disabled C FFI for this script (`deny_ffi`), which also keeps it from reading files at compile time. Pass the file's contents to the script instead.' |
| deny 셋 켬 | `$EX/turn.cy` | `/etc/hosts` · `inside.txt` | 같은 오류(디렉터리 안의 파일도 막힌다) |
| deny 없음 | `$EX/turn.cy` | `/etc/hosts` · `../10o_linux/os_now.cy` | '`meta.load` reads files under the directory of the main source. `…` leaves it. …' |
| deny 없음 | `$EX/turn.cy` | `inside.txt` | `out: true`, `Success` |
| deny 없음 | `$EX/turn.cy` | `link_out.txt`(`/etc/hosts`로 가는 symlink) | 'leaves it' 오류. symlink로도 나가지 못한다 |

회귀 시험: behavior `meta/load_outside_error.cy`(등록됨, 1739개 통과), lib-test `src/lib_test/compile.zig:2481`의 `deny_ffi` 케이스(lib-test
214개 통과). 남은 한계: 막는 것은 `deny_ffi`이지 따로 이름 붙은 "컴파일 타임 I/O" 권한이 아니다. `deny_ffi`를 켜지 않은 호스트에서는 main
소스 디렉터리 안의 파일을 스크립트가 읽을 수 있고, 한 번에 읽는 크기의 상한은 여전히 1e9바이트다(`:624`). 매뉴얼("Allowing modules.")은 resolver에서
`meta`를 빼는 방법을 계속 권한다.

분류(0.5.10 판의 분석). 메모리 안전은 깨지지 않으므로 건전성 구멍이 아니라 권한 모델의 구멍이다. capability(Dennis · Van Horn, 1966)의 용어로는 스크립트가
호스트 프로세스의 ambient authority(파일 시스템 전체)를 컴파일 타임 내장 함수를 통해 쓰는 것이다. deny 목록은 위험한 구문을 하나씩 세는
방식이라 세지 않은 효과가 통과한다. 0.4.4가 F-06을 닫은 방식(`deny_raw_ptrs`)과 같은 틀이고, 같은 틀의 다음 빈칸이다. 비교: Rust의
`include_str!`은 경로를 제한하지 않지만 빌드가 신뢰 경계 안이라는 전제에 선다. Deno는 파일 읽기를 실행 시간 권한(`--allow-read`)으로 묶는다.
Cyber는 컴파일이 곧 신뢰하지 않는 스크립트의 실행 일부이므로 컴파일 타임 효과도 권한의 대상이어야 한다. 0.5.11은 그 두 길(`load`를 deny의 대상으로 넣기, main uri의 디렉터리 밖을 거절하기)을 모두 골랐다. 효과를 세는 방식이 아니라
목록에 한 칸을 더한 것이므로, 7절 N의 틀(구문 열거)은 그대로다.

#### O-15. 함수 값으로 부른 `#[bind]` 함수의 error set 무검사 (신규, 08장 E6. 0.5.11에서 닫힘)

원래 결함(0.5.10). `#[bind] fn check(name str) -> Err`처럼 닫힌 error set을 돌려주는 호스트 함수는 C 쪽에서 `cl_error`로 아무 이름이나
돌려줄 수 있다. 0.5.7의 `chk_err_set`은 피호출자를 정적으로 아는 직접 호출에만 붙어서(옛 `src/bc_gen.zig:1757`), 같은 함수를
`f := host.check`로 부르면 집합 밖 `error.Gone`이 `host.Err` 타입의 값으로 통과했고, 그 값이 `else` 없는 `switch`에 닿으면 Zig 안전 검사
'integer does not fit in destination type'으로 호스트 프로세스가 끝났다(종료 134. 0.5.10 판의 실행 확인, 이번에 0.5.10 라이브러리는 다시
빌드하지 않았다).

닫힘. `3217b991`(2026-12-11, "Check error sets of bind functions called through values and traits (O-15)"), 처음 포함한 릴리스 0.5.11,
결정 `docs/decisions/project_error_sets.md` "함수 값으로 부른 `#[bind]`". 함수 값 · 함수 union · trait를 거친 호출도 시그니처의 반환 집합으로
검사한다. 0.5.12의 MIR 경로에서는 `src/mir_bc.zig:2236`(직접 호출, `push_chk_err_set`)과 `:2242` · `:2247`(`call_ptr` · `call_union` ·
`call_trait` 뒤의 `push_chk_err_set_dyn_reg`, `src/bc_emit.zig:507` · `:518`)이 그 자리다.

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

둘 다 `CL_ERROR_PANIC`(3)이고 호스트 프로세스는 종료 0으로 끝난다. 직접 호출([0])은 전처럼 'Native function `host.check` returned
`error.Gone`, which is not in `host.Err`.', 집합 안의 이름을 함수 값으로 받으면([2]) `out: error.Denied`, 함수 타입 매개변수를 거쳐도([4],
`fn call(f fn(str) -> host.Err, s str)`) 같은 panic이다. 회귀 시험: lib-test `src/lib_test/api.zig:234` "A bind function that returns an error
set panics for an error outside the set."(`:342`의 함수 값 · trait 문구 포함, lib-test 214개 통과).

남은 한계(기록 인용, `docs/releases/0.5.11.md` 764행 절). 다른 타입 안의 집합(`?E`, 필드), 결과를 버리는 호출, 컴파일 타임 호출은 전처럼
검사하지 않는다. 반환이 닫힌 집합인 함수 값 호출마다 검사 명령 하나가 더해진다.

분류(0.5.10 판의 분석). 0.5.10의 [1]에서 `host.Err` 타입의 값이 `Err`의 case가 아닌 이름을 들고 있다. 타입이 약속한 불변식(닫힌 집합)이 깨진 것이고, [3]의 `else` 없는
`switch`는 그 불변식을 믿고 컴파일됐으므로 정의되지 않은 갈래로 떨어져 Zig 안전 검사에서 호스트가 abort한다. Rust에서 enum 자리에 유효하지
않은 discriminant를 넣는 것이 undefined behavior인 것과 같은 종류다. 다만 불변식을 깨는 쪽이 스크립트가 아니라 호스트(신뢰 경계 안쪽)라서,
O-3처럼 스크립트만으로 닿는 구멍은 아니다. 호스트의 실수 하나가 panic이 아니라 프로세스 종료가 된다는 방어 깊이의 문제다. 이론 쪽 이름은
higher-order cast다. 정적 · 동적 경계를 넘는 값의 검사(gradual typing의 cast, Siek · Taha 2006)는 1차 값이면 넘는 순간 한 번 하면 되지만,
함수는 넘는 순간에는 검사할 수 없고 부를 때마다 결과를 검사하는 wrapper로 감싸야 한다(Findler · Felleisen, "Contracts for Higher-Order
Functions", ICFP 2002). Cyber는 직접 호출 자리에만 검사를 두어, 함수가 값이 되어 경계를 넘는 경로를 놓쳤다. 0.5.11의 처방은 wrapper가 아니라 그 반대쪽이다. 함수 값을 감싸지 않고, 반환 타입이 닫힌 집합인 모든 간접 호출 자리에 검사를 붙였다
(피호출자가 스크립트 함수여도 검사가 돈다). 호출 자리 수에 비례하는 비용으로 값의 표현을 그대로 둔 선택이다.

#### O-16. 원소 수가 맞지 않는 `[N]T{...}`가 조용히 `[k]T`가 된다 (신규, 07장 8절. 0.5.11에서 닫힘)

원래 결함(0.5.10). 목표 타입이 vector인 초기화 리터럴에서 원소 수가 `N`과 다르면 오류 없이 타입을 원소 수에 맞춰 바꿨다. `a := [4]int{}`는
`[0]int`, `[4]int{1}`은 `[1]int`, `[2]int{1, 2, 3}`은 `[3]int`였고, 뒤의 `a[0] = 1`이 'Out of bounds index: 0' panic이었다(0.5.10 판의 실행
확인). accepts-invalid이자 조용한 오답이고 메모리 안전은 깨지지 않았다.

닫힘. `dfbb595d`(2026-12-06, "Reject a wrong vector literal count and clear the remaining dead code"), 처음 포함한 릴리스 0.5.11. Rust · Zig처럼
개수 불일치를 컴파일 오류로 했다(`src/sema_init.zig:398` ~ `:404`). 중첩 vector의 원소도 같다(`docs/releases/0.5.11.md` 103행).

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

(종료 1.) 넘치는 쪽도 '`[2]int` takes 2 elements, found 3. …'(`vec_over.cy`)이고, 문구가 안내하는 두 꼴은 동작한다: `[4]int(0)`은 `[4]int`,
`[_]int{1, 2, 3}`은 `[3]int`(`vec_ok.cy`). 회귀 시험: behavior `core/Vector_count_error.cy` · `Vector_count_empty_error.cy` ·
`Vector_count_nested_error.cy`(첫째의 등록을 확인, 1739개 통과). 남은 한계는 찾지 못했다.

#### O-17. 토큰 시작 위치 24비트의 조용한 넘침 (신규, 01장 6.10. 0.5.11에서 닫힘)

원래 결함(0.5.10). `Token`은 시작 위치를 24비트에 넣고 `Token.init`이 검사 없이 `start_pos << 8`을 했다. 16 MiB를 넘는 소스에서 오류 위치가
2^24로 나눈 나머지가 됐고(17 MiB 파일 끝의 구문 오류가 `13108:79`로 보고됨. rs10으로 다시 확인), 맞는 프로그램은 이름의 텍스트를 "잘린
시작 ~ 온전한 끝"으로 읽어 'Could not find the symbol …'로 거부됐다(0.5.10 판의 실행 확인).

닫힘. `7d9d07d5`(2026-12-11, "Reject sources over 16 MiB instead of wrapping token positions (O-17)"), 처음 포함한 릴리스 0.5.11, 결정
`docs/decisions/project_compiler_limits.md` 한계 표. tokenizer가 진입에서 길이를 본다(`src/tokenizer.zig:696`, `MaxSrcLen = (1 << 24) - 1`은
`:1210`).

0.5.13의 동작(실행 확인, rs13). 0.5.10 판과 같은 생성식(80바이트 주석 줄 222,823개 뒤에 두 줄)으로 만든 두 파일 모두 같은 오류다. 파일은
실험 뒤 지웠다.

```text
TokenError: The source is 17825856 bytes. A source can be at most 16 MiB (16777215 bytes). Split it into modules, or read large data at run time.

$EX/big17.cy:1:1:
-- xxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxx
^
```

(종료 1. `big17_rt.cy`는 17825869바이트로 같은 문구.) 한계 바로 아래(16 MiB − 약 200바이트)의 주석 파일 끝에 둔 `print(1)`은 `1`을 찍는다
(`big16ok.cy`). 회귀 시험: `src/tokenizer.zig:1300`의 단위 시험(문구 비교. 이 시험이 도는 스텝은 이번에 돌리지 않았다). 남은 한계: 한 소스
16 MiB라는 한계 자체는 남고 이제 문구로 보고된다. 큰 데이터는 실행 시간에 읽으라는 것이 처방이다.

#### O-18. 탭 · 공백 들여쓰기 오류의 문구가 반대다 (신규, 01장 6.3. 0.5.11에서 닫힘)

원래 결함(0.5.10). 공백 4칸으로 시작한 블록의 셋째 줄만 탭이면 'Expected tabs for indentation.', 탭으로 시작한 블록의 셋째 줄만 공백이면
'Expected spaces for indentation.'이 나왔다. `consumeNextLineIndent`가 기대값 `req_indent`가 아니라 방금 읽은 줄의 탭 비트로 문구를 골랐기
때문이다(rs10으로 다시 확인).

닫힘. `ac761782`(2026-12-11, "Name the block's indentation style in the mixed tabs error (O-18)"), 처음 포함한 릴리스 0.5.11. 기대값의 탭 비트로
문구를 고른다(`src/parser.zig:291` ~ `:295`). 같은 커밋이 리뷰가 찾은 최상위 탭 줄의 'Expected spaces'도 'Unexpected indentation.'으로 바꿨다.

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

(둘 다 종료 1.) 회귀 시험: behavior `syntax/next_line_spaces_error.cy` · `next_line_tabs_error.cy` · `root_tab_indent_error.cy`(셋 다 등록,
1739개 통과).

#### O-19. 결과 타입을 추론하는 블록 lambda의 재검사가 중첩 깊이에 지수 (신규, 03장 6.6. 0.5.11에서 닫힘)

원래 결함(0.5.10). 결과 타입을 추론하는 블록 lambda는 본문을 한 번 검사해 타입만 얻고 버린 뒤 정해진 시그니처로 다시 검사했다. 안쪽
lambda는 바깥의 각 검사마다 다시 두 번 검사되므로 깊이 d에서 본문 검사가 2^(d+1) − 2번이었다. `r := apply(1, |x0|):` 안에
`y1 := apply(x0 + 1, |x1|):`를 d단 겹친 파일(`ex/10o/gen_nest.py`가 만든다)의 전체 실행 시간은 다음과 같다.

| 깊이 d | 0.5.10(rs10, 이번에 다시 잼) | 0.5.13(rs13) |
| --- | --- | --- |
| 16 | 0.18 s | 0.01 s |
| 18 | 0.71 s | 0.01 s |
| 20 | 3.37 s | 0.01 s |
| 22 | 재지 않음(0.5.10 판은 11.75 s) | 0.01 s |
| 40 | 재지 않음 | 0.01 s |

(macOS aarch64에서 한 번씩 잰 값이고 기계를 같이 쓰는 중이라 대략이다. 출력은 모두 맞다: d + 1.)

닫힘. `f78d0834`(2026-12-11, "Reuse inferred result types of nested lambdas across re-checks (O-19)"), 처음 포함한 릴리스 0.5.11, 결정
`docs/decisions/project_compiler_limits.md`. lambda마다 문맥 id `Proc.lambda_ctx`를 둔다(`src/sema_local.zig:634` ~ `:670`). lambda 안의 lambda는
부모 문맥 · 노드 · 서명 · form을 intern한 id라 바깥의 검사마다 같고, 결과 타입 추론 lambda는 그 id로 결과 타입을 메모한다
(`Chunk.infer_ret_memo`). 메모가 있으면 추론 검사 없이 서명 검사 한 번이라 깊이 k의 본문 검사가 k + 1번, 전체는 d²에 비례한다. 회귀 시험:
lib-test "Nested lambdas that infer their result type compile in polynomial time."(`src/lib_test/compile.zig:289`, 블록 · 식 lambda 40겹,
lib-test 214개 통과), behavior `functions/lambda_infer_nested.cy`(등록됨).

계보(0.5.10 판의 분석). 타입 추론이 식의 모양에 지수인 것은 낯선 일이 아니다. ML의 let-polymorphism은 최악의 경우 DEXPTIME-complete이고
(Mairson, POPL 1990), Swift의 제약 풀이기는 지수 탐색을 예산으로 끊는다. Cyber의 원인은 탐색이 아니라 재검사의 곱이어서 메모로 다항이 됐다.
남은 한계: sema 자체는 여전히 `interrupt` · `fuel`을 보지 않는다(O-20의 남은 것). 오버로드 후보마다의 재분석이 곱으로 느는 다른 경로는 N-31에
있다.

#### O-20. cte에 평가 예산이 없다 (신규, 03장 6.7. 0.5.11에서 닫힘)

원래 결함(0.5.10). 컴파일 타임 평가에 상한이 없었다. `const N = spin(3000000)`(범위 `for`로 3백만 번 더하기)은 `3000000`을 찍고 종료
0이었고, 시간은 반복 수에 선형이며 얼마든지 늘릴 수 있었다. 런타임의 fuel · `cl_vm_interrupt` · 스택 · 메모리 한도 어느 것도 컴파일 타임
평가를 보지 않았다.

닫힘. `c1647e2e`(2026-12-11, "Limit compile-time evaluation steps and template instances (O-20)")와 뒤따른 `77cf64e0`("Bound compile-time work
that overload probes discard"), 처음 포함한 릴리스 0.5.11, 결정 `docs/decisions/project_compiler_limits.md`. 컴파일 하나가 컴파일 타임에 쓰는
반복 · 호출을 `Compiler.ct_eval_steps`로 세고 1000000에서 끊는다(`src/sema_resolve.zig:564` `countInlineEvalStep`). 오버로드 후보 매칭이 버린
분석의 단계는 되돌리되(`src/sema_func.zig:1196` · `:1492`), 되돌리지 않는 `ct_eval_work`를 4000000에서 끊어 겹친 오버로드 인자의 곱을 막는다.
템플릿 인스턴스는 컴파일 하나에 50000개로 따로 묶는다('Too many template instances. …', `:587`).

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

(종료 1, 0.19 s.) 회귀 시험: behavior `meta/ct_eval_steps_error.cy` · `meta/ct_eval_work_error.cy`(둘 다 등록, 1739개 통과).

남은 한계(기록 인용, 결정 문서와 `docs/releases/0.5.11.md` 907 · 952행 절). 세는 것은 반복과 호출이지 내장 함수 하나의 비용이나 값의
크기가 아니다(값 크기는 N-30). 호스트의 `cl_vm_interrupt`는 컴파일 중에 보지 않는다. 한도는 고정값이고 Zig의 `@setEvalBranchQuota` 같은 조절
수단은 없다. 이번에 큰 `repeat`를 시험하려 했으나 `'ab'.repeat(200000000)`은 'Inline eval: `str.repeat` can not run at compile time.'으로
거부돼 그 경로는 확인하지 못했다. 분류(0.5.10 판): 자원 제한 부재의 컴파일 타임 판이고, 두 번째 해석기(7절 D)를 따로 두어 VM의 자원 제한을
물려받지 못한 데서 나왔다. 처방도 그 계통대로 두 번째 한도를 따로 구현한 것이다.

#### O-21. struct의 좁은 필드가 든 워드의 나머지 바이트가 초기화되지 않는다 (신규, 02장 6.11. 0.5.11에서 닫힘)

원래 결함(0.5.10). `Mixed{a byte, b int, c byte}`에서 `c`가 든 셋째 워드의 나머지 7바이트가 앞서 그 자리를 쓴 값이었다. raw pointer로 워드를
통째로 읽으면 `p[2] && 0xff`는 3인데 `p[2] == 3`은 `false`였다(rs10으로 다시 확인). 관찰 경로가 raw pointer뿐이라 건전성 구멍은 아니고,
struct를 바이트로 통째로 다루는 경로(메모리 비교, 직렬화, FFI)의 비결정성과 정보 노출 가능성이 문제였다.

닫힘. `d7aaaa1c`(2026-12-12, "Zero the padding bytes of a value when it is made (O-21)"), 처음 포함한 릴리스 0.5.11. 값을 만들 때 필드가 덮지
않는 바이트를 첫 빈칸부터 마지막 빈칸까지 `memsetz` 한 번으로 0으로 채운다(지금은 `src/bc_emit.zig:1427` `push_zero_gaps`. 0.5.12에서
`bc_gen.zig`가 없어지며 옮겨졌다). struct · 옵션 · choice · result · `cunion` · 배열이 같다(기록 인용).

0.5.13의 동작(실행 확인, rs13).

```cyber
-- old_padding.cy (02장)
type Mixed:
    a byte
    b int
    c byte
fn main():
    m := Mixed{a=1, b=2, c=3}
    p := as[Ptr[int]] &m
    print(p[2] && 0xff)
    print(p[2] == 3)
```

```text
3
true
```

(종료 0.) 회귀 시험: behavior `types/struct_padding_zeroed.cy`(등록됨, 1739개 통과). 남은 한계: 값을 만드는 자리마다 `memsetz`가 하나 더
붙는 비용이 있다(재지 않았다). 좁은 정수 레지스터의 상위 비트를 정의하지 않는 7절 H의 선택은 그대로다.

#### O-22. `<<` · `>>`의 시프트 횟수 64 ~ 255가 C undefined behavior다 (신규, 05장 8절. 0.5.11에서 닫힘)

원래 결함(0.5.10). `LSL` · `LSR` 핸들러가 횟수를 `right & 0xff`로만 자르고 C의 `<<` · `>>`에 넘겼다. C11 6.5.7은 횟수가 피연산자 폭
이상이면 동작을 정의하지 않으므로 64 ~ 255의 결과는 컴파일러와 대상 명령의 우연이었다(aarch64 · x86_64 모두 횟수 mod 64가 관찰됐다:
`1 << 64`가 1). 언어가 의미를 정하지 않은 것이 결함이었다.

닫힘. `360a947d`(2026-12-11, "Shift out every bit when a shift amount reaches the width (O-22)"), 처음 포함한 릴리스 0.5.11. Go의 의미를 골랐다.
횟수가 폭 이상이면 `<<` · `>>`는 0이고 음수 횟수는 부호 없는 큰 수로 본다. 핸들러가 `right > 63 ? 0 : …`을 명시적으로 계산한다
(`src/vm.c:1750` ~ `:1759`). cte와 상수 접기도 같다(기록 인용). 매뉴얼도 "a shift of the width or more gives `0`"을 적는다(`docs/docs.md` 7213행).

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

(종료 0.) 마지막 줄은 컴파일 타임 평가(`const c64 = 1 << 64`)이고 런타임과 같은 0이다. 회귀 시험: behavior `core/int_shift_count.cy`(등록됨,
1739개 통과). x86_64는 이번에 돌리지 않았다. 계산이 명시적이라 아키텍처에 기대지 않지만 실행으로 확인한 것은 aarch64뿐이다.

## 10. 번호 없이 고친 0.5.10의 결함

0.5.10 판의 기록이다. 세 행 모두 0.5.13에서 다시 돌리지 않았다(기록 인용). 0.5.11부터는 번호 없이 고친 것도 6절 표에 N 번호로 오른다.

0.5.10 노트의 "고침" 절(기록 인용). 등록부에 번호가 없다.

| 내용 | 분류 | 계통 |
| --- | --- | --- |
| panic(또는 `cl_vm_abandon`) 뒤 `cl_vm_reset` 하고 `cl_vm_deinit`하면 panic 메시지를 두 번 해제(Debug allocator abort) | double free | E |
| 세션에서 코드 생성 도중 실패한 컴파일 뒤 다음 eval이 템플릿 함수를 다시 생성하며 'Func already completed'로 호스트 정지 | 호스트 abort | E |
| (0.5.10 뒤, 2026-12-07) `x := f() !else local`의 관리 지역 기본값을 복사하지 않아 끝에 'Double free.'(`?else`는 복사함) | double free | E |

## 11. 0.4.2 → 0.5.13: 이 표가 한 일

- 0.4.4는 이 표를 로드맵으로 썼다. 노트 첫 문단: "학습 가이드의 발견 이슈 표(`docs/study/10-findings-register.md`)에서 호스트 프로세스가
  죽는 경로, 컴파일은 되는데 답이 틀리는 경로, VM · 소유권 상태가 깨지는 경로를 모두 닫았고, 문서에만 있던 `-` 가시성과 `try` 블록을
  구현했다." 0.4.4 한 릴리스가 33건을 닫았다.
- 이후 등록부는 학습 기록에서 유지보수 기록으로 바뀌었다. F-79부터는 수정 커밋이 행을 직접 더했고, 저장소 규칙("버그 수정 · 언어 제약은
  릴리스 노트와 매뉴얼에 남긴다")이 노트 · 매뉴얼 · 등록부를 같이 갱신하게 했다.
- 고친 방식은 계통에 따라 갈렸다. 호스트 abort는 거의 모두 컴파일 오류나 panic으로 바꿨고(C, G), 건전성 구멍은 규칙을 더하는 깨지는
  변경(A: F-168 · F-169 · F-194)이나 실행 시간 검사(전역 · `^T` 별칭)로, 문서와 코드의 불일치는 코드를 문서에 맞추거나(F-30 가시성,
  F-32 `try`) 기능을 거둬들였다(F-195 C 백엔드 삭제, F-189 wasm32-freestanding 철회).
- 1.0 전에는 깨지는 변경을 허용하고 구멍은 경고 단계 없이 오류로 만든다는 정책이 이 방식들을 가능하게 했다(예: F-43의 선택지 비교에서
  "경고만"이 아니라 panic을 고른 근거, `docs/decisions/project_ref_cycles.md`).
- 0.5.10 판부터 옛 장문 표를 분류별 요약 표로 바꾸고, 결함을 설계 / 구현 축과 계통으로 다시 묶었다.
- 0.5.10 판이 연 O 항목은 다음 릴리스의 입력이 됐다. 0.5.11은 O-1 ~ O-4 · O-13 ~ O-22의 14개를 닫았고, 그 수정들의 리뷰가 6절의 N 사슬을
  시작했다(N-1 리뷰 → N-10, `[&const]T` 리뷰 → N-7 · N-8). 0.5.11 ~ 0.5.13에 N 116개가 닫혔다.
- 이 판(0.5.13)은 판정마다 방법을 적었다. 닫힌 F 242건 가운데 216건, N-1 ~ N-139 가운데 132건을 0.5.13 바이너리로 다시 돌렸다. 그 결과로
  등록부의 기록이 실제와 달랐던 곳(열린 목록에서 빠진 N-43, 고쳤다고 적힌 N-88 · N-96 · N-103, 0.5.13에 들지 않은 N-124 · N-133 · N-134의 수정,
  Debug에서 되돌아간 F-271)을 바로잡았다. 등록부는 고칠 때만 갱신하면 낡는다. 릴리스마다 열린 항목과 "부분" 항목을 다시 돌리는 일이 필요하다.

## 12. 열린 문제 · 연구 과제

1. 전역의 스레드 ownership(O-1 · O-2, 0.5.11에서 실행 시간 검사로 닫힘). 정적으로 풀려면, 곧 spawn이 닿는 전역을 sema가 알려면 호출 그래프 위의 effect 분석이 필요하다. 전역을 thread-local로
   바꾸는 것은 싸지만 의미를 바꾼다. Swift처럼 전역 변수를 global actor에 격리하거나 불변 · `Sendable`로 요구하는 안(SE-0412), Pony처럼
   전역 가변 상태를 두지 않는 안도 후보다. 0.5.11은 이 가운데 어느 것도 아닌 동적 검사를 골랐다(힙 값 전역에 닿는 spawn 스레드는 panic).
   힙 값이 아닌 전역은 여전히 검사 없이 공유된다.
2. 정적 lifetime과 동적 배타성의 통합(O-3 · O-4는 0.5.11에서 닫힘. 남은 것은 N-43 · N-56 · N-142와 오탐 N-138). 기록의 lifetime을 문장 경계가 아니라 sema가 계산한 마지막 사용 지점까지로 하면 두 방향의
   오차가 같이 줄어든다. 기록을 지우는 명령을 마지막 사용 뒤에 넣는 비용과, 분기 · 반복에서의 정확성이 쟁점이다. 0.5.11은 지역에 담은 borrow를 그 지역의 수명 동안 표에 남기는 쪽으로 O-3을 닫았다.
3. borrow checking의 IR 이전(계통 A). 같은 검사를 IR 위 CFG dataflow로 옮기면 검사 대상이 구문 수에서 IR 연산 수로 줄어든다. 컴파일 시간과,
   오류 위치를 표면 문법으로 되돌리는 진단 비용이 대가다. 결정 문서는 "쓸 곳이 생기면 다시 본다"로 미뤘다. 0.5.12에 MIR이 생겨 옮길 곳은
   마련됐지만, 0.5.13의 MIR은 코드 생성 · 인라인 · 칸 합치기만 맡고 borrow · move · 별칭 검사는 sema에 그대로다(11장 5.8). MIR 3단계(데이터 흐름,
   이동 · drop 정리)는 계획으로만 있다(`docs/specs/2026-12-14-mid-ir-plan.md` 4절).
4. cte와 VM의 의미 공유(계통 D). 차분 테스트(같은 함수를 `const`와 런타임에서 돌려 비교)는 싸게 어긋남을 찾는다. 등록부의 cte 조용한
   오답(F-20 · F-197 · F-242)은 그 테스트로 잡히는 꼴이다. 자원 제한(O-20)은 차분 테스트로 잡히지 않고 예산을 따로 넣어야 했다(0.5.11).
   84825676 뒤의 N-141(런타임은 맞고 cte는 'Unsupported')도 차분 테스트가 잡는 꼴이다.
5. 컴파일 단계의 자원 모델(O-19 · O-20, O-14의 1e9바이트 읽기. 셋 다 0.5.11에서 닫힘). 0.5.10까지 런타임에는 fuel · interrupt · 스택 · 메모리 한도가
   있었지만 컴파일에는 없었다. 0.5.11이 한도를 항목별로 넣었고(`project_compiler_limits.md`: cte 예산, parser 중첩, 소스 크기, 값 크기), 남은 것은
   N-127 · N-128의 한도와 컴파일 중 interrupt다.
   신뢰하지 않는 스크립트를 호스트가 컴파일하는 용도에서는 컴파일도 실행이다. 컴파일러 전체에 하나의 단계 예산을 두는가(sema 노드 수, cte
   단계 수를 같이 세는), 호스트의 벽시계 interrupt를 컴파일러가 듣게 하는가가 선택지다.
6. 권한을 열거에서 값으로(계통 N). deny flag는 구문을 세고, 세지 않은 효과는 통과한다(O-14가 그 예였다. 0.5.11이 경로 검사로 닫았지만 열거라는 구조는 그대로다). 파일 · 프로세스 · 컴파일 타임 I/O의 권한을
   전달되는 값으로 표현하고 그것이 시그니처에 드러나게 하는 것은 typed error set의 다음 과제로 적힌 R 채널과 같은 문제다(08장 8절 1번).
   FFI 경계의 검사를 호출 자리가 아니라 경계를 넘는 함수 값에 붙이는 것(O-15의 wrapper)도 같은 방향이다.
7. 수렴의 추정. 릴리스별 닫힌 수(4.3절)는 감소 곡선이 아니라 리뷰 · 탐침 라운드에 맞춘 군집이다. 소프트웨어 신뢰도 성장 모델(SRGM, 예:
   Goel–Okumoto의 NHPP 모델, 1979)은 시험 노력이 시간에 고르게 든다고 가정하는데, 여기서는 발견 노력이 라운드마다 크게 다르고 새 기능이
   계속 들어오므로 그대로 맞지 않는다. 계통별로 "마지막 발견 이후의 릴리스 수"를 보는 편이 실용적이다(B는 0.4.13 이후 0, A는 0.5.8의
   F-261과 O-3, 0.5.13의 N-142까지 계속. B도 0.5.12의 MIR에서 다시 나왔다). 0.5.10 판의 재작성이 같은 경로(소스 읽기와 재현)로 다시 열 건 남짓을
   찾았다는 것은, 닫힌 수의 감소가 결함의 고갈이 아니라 그 경로에 든 노력의 감소였다는 반례다. 0.5.11 ~ 0.5.13의 N 139개(16일 동안)는 같은
   결론을 더 세게 말한다. 큰 재작성(MIR, 빌림 마감)과 구현마다의 리뷰가 겹치면 발견 수는 릴리스 수가 아니라 리뷰 횟수를 따른다.
8. 어느 발견 경로가 가장 생산적이었나. 건수로는 리뷰와 학습 가이드가 비슷하지만, 설계 결함(규칙의 빈칸)은 탐침과 리뷰, 진단의 결함은
   모델이 쓴 코드에서 주로 나왔다. 경로마다 잡는 계통이 다르다는 것이 이 등록부의 관찰이다. 이번에 나온 N(권한)과 O(재분석 비용)는 차분
   리뷰가 잡기 어려운 꼴이다. 한 diff의 결함이 아니라 여러 릴리스에 걸친 구조의 성질이기 때문이다.

## 13. 이해도 확인 Q&A

Q1. 건전성 구멍 23건이 전부 "설계" 축인 것은 분류자의 편향 아닌가?
A. 편향이 아니라 정의다. 이 장은 `I-unsound`의 넓은 뜻(safe 코드가 undefined behavior에 닿는 모든 경로)을 원인으로 쪼개, 규칙이 없어서
뚫린 것만 건전성 구멍이라 불렀다. 그러니 "전부 설계"는 관찰이 아니다. 관찰은 둘이다. 메모리 안전을 깬 44건 가운데 25건이 규칙의 빈칸이었고
19건이 구현의 위반이었다는 비율, 그리고 앞의 것은 모두 새 거절 규칙(대개 깨지는 변경)으로 닫혔다는 것. 구현 축으로 분류한 메모리 결함
(메모리 손상 12, double free 7)은 규칙은 이미 있었고 bc_gen · core.cy가 그것을 놓친 경우다. 경계가 흐린 사례는 F-233(vector가 `no_copy`를
물려받지 않음)과 F-261(전역 맵 borrow를 지역에 담기)이다. 앞의 것은 "vector는 원소의 복사 가능성을 따른다"는 규칙이 없었으므로 설계로 두었고,
뒤의 것은 새 컴파일 오류로 닫혔으니 설계로 볼 수도 있다(계통은 A에 넣었다).

Q2. 계통 A를 MIR 같은 IR로 옮기면 O-3도 닫히는가?
A. 아니다(O-3은 0.5.11에서 IR 이전이 아니라 동적 기록의 수명을 늘려 닫혔다). O-3은 두 `^T` 핸들이 같은 객체라는 별칭 정보가 정적으로 없다는 문제다. Rust는 `Rc<RefCell<T>>`처럼 공유 가변을 타입으로
드러내고 동적 검사(`RefCell`의 borrow flag)를 값에 붙인다. flag는 `Ref` · `RefMut` guard가 사는 동안 서 있으므로 guard를 지역에 담아도
기록이 따라간다. Cyber는 `^T`가 공유와 가변을 둘 다 허용하므로 동적 기록이 필요하고, O-3은 그 기록이 borrow를 담은 지역의 lifetime을 따라가지
않는다는 문제다. IR 이전은 A의 규칙 커버리지를 해결하고, O-3은 12절 2번이 해결한다.

Q3. 스택을 옮기는 대신 fiber마다 고정 크기 스택을 쓰면 계통 B가 사라지는데 왜 그렇게 하지 않았나?
A. 고정 크기는 깊은 재귀(기본 상한 128 MiB, `src/thread.zig:387`)와 많은 fiber를 동시에 싸게 할 수 없다. 가상 메모리 예약 + guard page는
wasm32 대상에서 쓸 수 없다. 옮기는 스택은 두 요구를 같이 만족하지만, 모든 포인터 칸을 아는 정밀 stack map이라는 의무를 진다. 그 의무를
F-140 이후 태그 조건까지 포함해 채웠다.

Q4. F-20(cte 복합 대입)과 F-197(float × 정수 상수)은 같은 계통인데 왜 한 번에 잡히지 않았나?
A. 두 결함은 cte의 서로 다른 갈래(대입 vs 이항 연산)에 있고, 회귀 테스트는 각 증상만 고정했다. 계통 D의 근본 대책은 갈래별 수정이 아니라
런타임과의 차분 테스트다. 12절 4번.

Q5. O-1을 "spawn 스레드에서 관리 타입 전역 쓰기 금지"로 막으면 충분한가?
A. 아니다. O-2(spawn 스레드가 읽고 main이 쓰는 경쟁)가 남는다. 0.5.11이 고른 것도 쓰기 금지가 아니라 읽기 · 쓰기 모두의 실행 시간 검사였다. 금지는 "spawn이 닿는 함수의 전역 접근 전체"에 대해야 하고, 그러려면
간접 호출(함수 값, trait)까지 따라가는 보수적 분석이 필요하다.

Q6. 등록부의 커밋 열을 그대로 믿어도 되나?
A. 릴리스는 믿어도 된다(`git describe --contains`). 커밋은 행에 적힌 수정 커밋이 있으면 그것이고, 없으면 그 행을 처음 "수정"으로 적은
커밋이다. 여러 행을 한 번에 적은 커밋은 같은 릴리스의 다른 수정 커밋일 수 있다. 정확한 diff가 필요하면 `git log -S'<테스트 파일 이름>'`으로
회귀 테스트를 더한 커밋을 찾는다.

Q7. deny 셋을 모두 켠 호스트에서 지금 열려 있는 것은 무엇이고, 각각 왜 deny가 닿지 않는가?
A. 0.5.10에서는 넷이었고 넷 다 0.5.11에서 닫혔다. 0.5.13에서 deny 셋을 켜도 열려 있는 것은 5절 머리의 무게 순서 1 ~ 3과 N-143이다(모두 권한이 아니라
규칙 · 구현의 구멍이다). 0.5.10의 넷은 이랬다. O-14(`meta.load`)는 deny가 세는 구문(raw pointer 타입, `spawn`, extern 호출)에 컴파일 타임 I/O가 없어서다. O-3(`^T` 별칭)은
권한이 아니라 borrow 규칙의 구멍이라 deny와 무관하다. O-19 · O-20은 실행이 아니라 컴파일 단계의 비용이어서 fuel · interrupt도 닿지 않는다.
앞의 둘은 계통 N과 A, 뒤의 둘은 O와 D다. deny는 "스크립트가 호스트 밖으로 나가는 구문"을 막는 장치이고, 넷은 모두 그 정의 밖에서
호스트에 닿는다.

Q8. O-15의 abort는 누구의 결함인가. 호스트가 계약을 어겼는데 왜 언어 쪽 항목으로 올리나?
A. 계약을 어긴 것은 호스트다. 그러나 같은 위반이 직접 호출에서는 panic으로 격리되고 함수 값 호출에서는 프로세스 종료가 된다. 검사가 있는
경로와 없는 경로가 갈리는 것이 언어 쪽 결함이다. higher-order contract의 관점에서는 함수가 경계를 넘을 때 검사가 함수와 함께 넘어가야
한다(wrapper). Cyber는 검사를 호출 자리의 바이트코드로 두어 피호출자를 정적으로 아는 경우에만 붙인다. 닫힌 error set을 믿는 exhaustive
`switch`가 방어 갈래 없이 컴파일되는 것과 합쳐져 abort가 된다.

Q9. O-16 · O-17 · O-22는 메모리 안전을 깨지 않는데 왜 결함인가?
A. 셋 다 "언어가 약속한 의미와 구현이 내는 의미가 다르거나, 약속이 없다"는 종류다. O-16은 적은 타입 `[4]int`가 무시되고, O-17은 한계를
넘는 입력을 거절하지 않고 틀린 결과를 내며, O-22는 결과를 C의 정의되지 않은 동작에 맡긴다. 건전성 증명이 없는 구현에서 등록부가 증명의
대용품이라면(2절), 의미가 정의되지 않은 자리는 반례를 셀 수조차 없는 자리다.

## 14. 참고

- Xuejun Yang, Yang Chen, Eric Eide, John Regehr, "Finding and Understanding Bugs in C Compilers", PLDI 2011(crash와 wrong-code의 구분).
- Robin Milner, "A Theory of Type Polymorphism in Programming", JCSS 1978. Andrew K. Wright, Matthias Felleisen, "A Syntactic Approach to
  Type Soundness", Information and Computation 1994.
- Rust RFC 2094 "Non-lexical lifetimes"(2017). Rust 저장소의 이슈 라벨 `I-unsound`("A soundness hole (worst kind of bug)") ·
  `I-miscompile`("Correct Rust code lowers to incorrect machine code"). LLVM 저장소의 이슈 라벨 `rejects-valid` · `crash-on-valid` ·
  `miscompilation`.
- Swift Evolution SE-0176 "Enforce Exclusive Access to Memory"(Swift 4), SE-0412 "Strict concurrency for global variables"(Swift 5.10).
- Go 1.3 릴리스 노트(goroutine 스택을 segmented에서 contiguous로), Go 1.4 릴리스 노트(완전히 정밀한 GC).
- Jack B. Dennis, Earl C. Van Horn, "Programming Semantics for Multiprogrammed Computations", CACM 1966(capability).
- Jeremy G. Siek, Walid Taha, "Gradual Typing for Functional Languages", Scheme Workshop 2006. Robert Bruce Findler, Matthias Felleisen,
  "Contracts for Higher-Order Functions", ICFP 2002(함수 값이 경계를 넘을 때의 wrapper).
- Harry G. Mairson, "Deciding ML Typability is Complete for Deterministic Exponential Time", POPL 1990.
- A. L. Goel, K. Okumoto, "Time-Dependent Error-Detection Rate Model for Software Reliability and Other Performance Measures", IEEE
  Transactions on Reliability, 1979.
- 저장소: `docs/releases/0.4.3.md` ~ `0.5.13.md` · `unreleased.md`, `docs/history/handoff-archive-2026-11.md` · `2026-12.md`, `HANDOFF.md` "남은 작업".
- 결정 문서: `project_borrow_model.md`("남은 구멍 조사" R1 · R3 ~ R6), `project_alias_exclusivity.md`("남은 구멍"), `project_last_use.md`,
  `project_ref_cycles.md`, `project_compiler_limits.md`, `project_compile_alloc_failure.md`, `project_vm_interrupt.md`,
  `project_stack_ptr_patch.md`, `project_eval_order.md`, `project_spawn_globals.md`, `project_scope_spawn.md`, `project_meta_load_root.md`,
  `project_error_sets.md`, `project_overload_exact_match.md`. MIR 계획: `docs/specs/2026-12-14-mid-ir-plan.md`.
- 관련 장: [01 파이프라인 앞단](01-pipeline-front-end.md)(O-17 · O-18), [02 심볼과 타입](02-symbols-and-types.md)(O-21), [03 sema와 IR](03-sema-and-ir.md)
  (O-19 · O-20 · O-23), [05 VM 런타임](05-vm-runtime.md)(O-22), [06 메모리 · ownership](06-memory-ownership.md)(O-3), [07 코루틴 · 동시성](07-coroutines-concurrency.md)
  (O-1 · O-2 · O-16), [08 임베딩 · 내장 · 테스트](08-embedding-builtins-tests.md)(O-14 · O-15), [11 설계 원칙 검토](11-design-principles-review.md).
