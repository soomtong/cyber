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

# 10. 발견 등록부: 0.4.2 → 0.5.10의 결함 248건과 그 계통, 그리고 지금 열린 23개

## 1. 한줄 요약

`F-01` ~ `F-273`(번호 248개)을 0.5.10(c2e4dbd0) 기준으로 다시 판정했다. 242건은 닫혔고(결함이 아닌 F-60 하나 별도), 5건은 열려 있다.
닫힌 항목의 잔여 6건, 이 장이 새로 실행으로 확인한 건전성 구멍 2건, 이번 재작성에서 다른 장(01 ~ 08장)이 찾은 코드 결함 9건을 더해
열린 항목은 O-1 ~ O-23의 23개이고, 그보다 작은 코드 결함 12건과 문서 · 잔재는 표 둘로 묶었다. 닫힌 결함의 약 4분의 1(55건)은 규칙이
없거나 틀린 설계 결함이고, 그 가장 큰 덩어리(22건)가 "sema의 단일 전진 통과로 하는 borrow checking"에서 나왔다. 구현 결함의 큰 덩어리 둘은
"사용자가 닿는 컴파일러 assert"(21건)와 "스택을 옮기는 VM에서 스택을 가리키는 포인터"(10건)다. 지금 열린 것 가운데 호스트의 안전에 닿는 것은 넷이다:
deny 셋을 모두 켠 호스트에서 파일을 읽는 `meta.load`(O-14), 스크립트만으로 호스트를 abort시키는 `^T` 별칭 use-after-free(O-3), 집합 밖
오류 이름이 검사 없이 흘러 호스트를 abort시키는 `#[bind]` 함수 값 호출(O-15), spawn 스레드와 전역(O-1 · O-2).

이 요약은 0.5.10 기준이다. O-1 ~ O-3 · O-14 ~ O-23은 그 뒤 대부분 고쳤고(5절 표의 검증 칸), 그 뒤에 찾은 결함은 6절 표(N-1 ~
N-128)에 쌓인다. 2026-12-22 현재 열린 N 항목은 10개다(6절 머리의 현황).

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

- 기준: 저장소 c2e4dbd0("Release 0.5.10"). 소스 위치는 그 커밋 기준이다(HEAD 4c1687af는 기록 커밋 하나뿐이고 `src/`는 같다).
- 실행: c2e4dbd0에서 ReleaseSafe로 빌드한 두 바이너리(`--version`은 `Cyber 0.5.10-DEV build-0-local`).
  - macOS aarch64: `bin-mac/bin/cyber`
  - Linux aarch64(musl 정적): alpine 컨테이너에서 `docker run --rm -v <bin>:/c -v <예제>:/w -w /w alpine /c/cyber x.cy`
  - 예제 파일은 세션 scratchpad의 `ex/10/` 아래에 있다. 다른 장이 찾은 항목(O-14 ~ O-23, O-3의 06장 예제)은 그 장의 예제를
    `ex/10v/`로 옮겨 이 장에서 두 바이너리로 다시 돌렸다(호스트 프로그램 `ex/08/probe_fv` · `lib_meta2`는 그 자리에서). 아래 출력에서
    macOS의 예제 경로 접두(`/private/tmp/claude-501/s/457574095766/scratchpad/ex/10/` · `…/ex/10v/`)는 `$EX/`로 줄였다. Linux 출력의
    경로는 `/w/`다. 두 바이너리 모두 aarch64이므로, 마지막 단계에서 배포판 x86_64 glibc 바이너리(`cyber-linux-x64.tar.gz`, 0.5.10 build-286-c2e4dbd,
    docker `--platform linux/amd64` 에뮬레이션)로 `ex/10v/` 전체를 다시 돌렸다. 시간 값과 에뮬레이터가 덧붙인 abort 줄 말고는 출력이 같았다(O-22 포함).
- 검증 표기.
  - 실행 확인: 두 바이너리로 돌려 출력을 실었다.
  - 코드 판독: 실행하지 않고 c2e4dbd0의 소스를 읽어 확인했다.
  - 기록 인용: 릴리스 노트 · 결정 문서 · 옛 등록부의 서술을 옮겼고 다시 실행하지 않았다.
- 닫힌 항목의 커밋은 등록부 행에 적힌 수정 커밋이 있으면 그것을, 없으면 그 행을 처음 "수정"으로 적은 커밋을 썼다. 여러 행을 한 번에 적은
  기록 커밋은 실제 수정 커밋과 다를 수 있어, 0.4.18의 기록 커밋들(`91eb1664` · `306ee60b` · `c7a0ed23`)은 제목으로 수정 커밋을 찾아 바꿨다.
  릴리스는 `git describe --contains`로 그 커밋을 처음 포함한 태그다. 릴리스 판정은 믿어도 되지만, 커밋 해시는 같은 릴리스 범위 안의
  이웃 커밋일 수 있다.

### 결함 분류(jargon)

| 분류 | 뜻 |
| --- | --- |
| 건전성 구멍(soundness hole) | 타입 · borrow 규칙에 빈칸이 있어, 규칙을 모두 통과한 프로그램이 raw pointer 없이 정의되지 않은 동작에 닿는다. `I-unsound`의 부분집합이다. 그 라벨은 구현 버그로 뚫린 경우도 담지만 여기서는 규칙 쪽만 가리킨다 |
| use-after-free · dangling 등 메모리 손상 | 규칙은 맞는데 구현이 어겨서, 해제된 힙 · 옮겨진 스택을 읽거나 쓴다(temporal safety). 표에는 범위 밖 접근(spatial, F-93)과 type confusion(F-128)도 넣었다. 넓은 뜻에서는 이것도 unsoundness다 |
| double free | 같은 값의 소멸자 · 해제가 두 번 돈다(소멸자만 두 번 도는 double drop 포함) |
| data race | 두 스레드가 동기화 없이 같은 메모리에 접근하고 그중 하나 이상이 쓰기다. 닫힌 항목에는 없고 열린 O-2가 이것이다 |
| 조용한 오답 | 컴파일 · 실행이 성공하고 값만 틀린다. 좁은 뜻의 wrong-code(silent miscompilation: 컴파일러 · VM이 의미와 다른 코드를 냄)에, 표준 라이브러리의 틀린 결과와 정의된 의미 자체가 함정이던 경우를 더한 범주다(9절 표 머리에 내역) |
| 호스트 abort | 컴파일러 · VM이 panic · segfault로 호스트 프로세스를 끝낸다. Csmith의 crash를 런타임까지 넓힌 것. 메모리 손상의 결과로 abort하는 것은 원인 쪽 분류에 넣었다 |
| 잘못된 프로그램 수용(accepts-invalid) | 오류여야 할 프로그램이 통과하지만 메모리 안전은 깨지지 않는다 |
| 맞는 프로그램 거부(rejects-valid) | 매뉴얼상 맞는 프로그램이 컴파일 오류 |
| 보안(권한 우회) | 호스트가 건 권한 설정(`deny_*`, 모듈 허용 표) 밖의 효과를 스크립트가 낸다. 메모리 안전과는 다른 축이다. 열린 O-14 |
| 동시성 · 평가 순서 · 누수 · 자원 제한 · 성능 · 플랫폼 · 진단 · API · 문서 불일치 | 이름 그대로 |

축은 둘이다. "설계"는 규칙이 없거나 틀렸던 결함(고치려면 언어 · 표준 라이브러리의 계약을 바꿔야 함), "구현"은 규칙은 맞고 코드가 그
규칙을 지키지 못한 결함이다. "건전성 구멍"은 정의상 모두 설계 축이다. borrow checking 구멍은 [06장](06-memory-ownership.md)과
`docs/decisions/project_borrow_model.md`의 뿌리 R1 · R3 ~ R6(다섯 개. 결정 문서에 R2는 없다)과 대응시킨다.

## 4. 한눈에 보기

### 4.1 판정 결과

| 상태 | 건수 | 비고 |
| --- | --- | --- |
| 닫힘 | 242 | 2건은 정책 · 문서로 닫음(F-42 fuel 의미 확정, F-43 순환은 끝에서 panic) |
| 결함 아님 | 1 | F-60(`ptr_table` 용도 오해 정정) |
| 열림(F 번호) | 5 | F-54 · F-66 · F-78 · F-225 · F-273 |
| 닫힌 항목의 잔여 | 6 | F-21 · F-31 · F-42 · F-95 · F-96 · F-127 |
| 새로 실행 확인(이 장) | 2 | 6절의 N-1(두 `^T` 핸들의 별칭. 06장이 따로 찾은 `17_alias_direct`와 같은 구멍이라 O-3으로 합침), N-2(spawn 스레드와 전역의 data race) |
| 다른 장이 찾은 코드 결함 | 9 | O-14 ~ O-22. 01 · 02 · 03 · 05 · 07 · 08장. 이 장에서 다시 실행해 확인 |
| 작은 코드 결함 | 12 | 5절 끝의 S-1 ~ S-12 표 |

열린 항목은 5절에 O-1 ~ O-23으로 모았다(F 번호 5 + 잔여 6 + N 2 + 다른 장 9 + 문서화된 안전 쪽 오탐 O-4 하나. F-273의 확장 재현은
O-1에 넣었다).

### 4.2 닫힌 결함의 분류 · 축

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
하나를 더하는 결정(대개 깨지는 변경)으로 닫혔다. 나머지 19건은 규칙은 있었는데 bc_gen · VM · core.cy가 그것을 어긴 경우다.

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

F 번호는 등록부에 오른 것만 센다. 릴리스 노트의 "고침" 절에는 번호 없이 고친 결함이 더 있다(0.5.2의 15건, 0.5.10의 2건 등).

## 5. 열린 항목

지금(0.5.10) 재현되는 것만 적는다. 연구 과제로 나누면 다음과 같다.

| ID | 출처 | 분류 | 연구 과제 | 검증 |
| --- | --- | --- | --- | --- |
| O-1 | F-273(+확장) | 건전성 구멍(스레드 힙을 넘는 use-after-free, 호스트 abort) | 전역의 스레드 ownership | 실행 확인. 2026-12-11 고침(`project_spawn_globals.md`) |
| O-2 | 신규 N-2 | 건전성 구멍(data race) | 같음 | 실행 확인. 2026-12-11 고침(같음) |
| O-3 | 신규 N-1 = [06장](06-memory-ownership.md) 6.9(문서화된 구멍) | 건전성 구멍(use-after-free, 호스트 abort) | 지역에 담은 borrow의 동적 배타성 | 실행 확인 |
| O-4 | `project_alias_exclusivity.md` | 오탐(안전 쪽) | 같음 | 실행 확인 |
| O-5 | F-225 | 표현력(제네릭 추론) | trait 제약 아래의 infer 매개변수 | 실행 확인(일부) |
| O-6 | F-78 잔여 | 진단 | 오류 복구 · 위치 표현 | 실행 확인 |
| O-7 | F-31 잔여 | 진단(디버그 도구) | 인라인 · main 프레임의 메타데이터 | 실행 확인 |
| O-8 | F-127 잔여 | 표현력(클로저 캡처) | borrow 캡처의 암시적 도입 | 실행 확인 |
| O-9 | F-95 잔여 | 조용한 값 변환(문서화됨) | 목표 없는 리터럴의 타입 | 실행 확인 |
| O-10 | F-42 잔여 | 자원 제한 | 호스트 함수 안의 중단 | 코드 판독 · 기록 인용 |
| O-11 | F-54 | 성능 | 바이트코드 직렬화 | 실행 확인(시작 시간) · 코드 판독 |
| O-12 | F-96 잔여 | 진단 | `main` 오류의 trace 위치 | 실행 확인 |
| O-13 | F-66 | 문서 | 역사 문서의 수치 | 코드 판독 |
| O-14 | 신규, [08장](08-embedding-builtins-tests.md) E7 | 보안(권한 우회) | 컴파일 타임 효과의 권한 | 실행 확인. 2026-12-11 고침(`project_meta_load_root.md`) |
| O-15 | 신규, [08장](08-embedding-builtins-tests.md) E6 | 타입 불변식 위반(닫힌 error set) → 호스트 abort | FFI 경계의 동적 검사 범위 | 실행 확인. 2026-12-11 고침(`project_error_sets.md`) |
| O-16 | 신규, [07장](07-coroutines-concurrency.md) 8절 | 잘못된 프로그램 수용 · 조용한 오답 | 타입 표기와 리터럴 원소 수(0.5.10 뒤 고침) | 실행 확인 |
| O-17 | 신규, [01장](01-pipeline-front-end.md) 6.10 | 고정 폭 넘침(틀린 진단 위치 · 맞는 프로그램 거부) | 위치 표현 | 실행 확인. 2026-12-11 고침(`project_compiler_limits.md`) |
| O-18 | 신규, [01장](01-pipeline-front-end.md) 6.3 | 진단(문구가 반대) | - | 실행 확인. 2026-12-11 고침(기대값 `req_indent`를 봄) |
| O-19 | 신규, [03장](03-sema-and-ir.md) 6.6 | 성능 병리(컴파일 시간이 중첩 깊이에 지수) | 추론 lambda의 재검사 | 실행 확인. 2026-12-11 고침(`project_compiler_limits.md`) |
| O-20 | 신규, [03장](03-sema-and-ir.md) 6.7 | 자원 제한 부재(컴파일 타임) | cte의 평가 예산 | 실행 확인. 2026-12-11 고침(`project_compiler_limits.md`) |
| O-21 | 신규, [02장](02-symbols-and-types.md) 6.11. 2026-12-12 고침 | 미초기화 메모리 읽기(raw pointer 경유) | struct 표현의 결정성 | 실행 확인 |
| O-22 | 신규, [05장](05-vm-runtime.md) 8절. 2026-12-11 고침 | C undefined behavior(잠재 wrong-code) | 시프트 횟수의 의미 | 실행 확인(aarch64) · 코드 판독 |
| O-23 | F-21 잔여, [03장](03-sema-and-ir.md) 6.2 | 조용한 오답(문서화됨) | overload 모호성 검사의 범위 | 실행 확인. 2026-12-11 고침(`project_overload_exact_match.md`) |

무게 순서. 호스트의 안전에 닿는 것이 먼저다: O-14(deny 셋을 모두 켠 호스트에서 파일 읽기), O-3(스크립트만으로 호스트 abort), O-15(호스트
abort. 호스트 쪽 계약 위반이 전제), O-1 · O-2(spawn을 허용한 호스트에서 abort). 그다음이 조용히 틀리는 O-16 · O-17 · O-23, 컴파일 단계를
붙잡는 O-19 · O-20, 표현의 구멍 O-21 · O-22다. 호스트 설정으로 닫히는 것과 아닌 것도 갈린다. `deny_spawn`은 O-1 · O-2를 닫고,
`deny_raw_ptrs`는 O-21을 관찰하는 경로를 닫는다. O-3 · O-14 · O-19 · O-20은 deny 셋을 모두 켜도 열려 있다(O-14는 resolver에서 `meta`를
막아야 한다).

### O-1. spawn 스레드가 쓴 관리 타입 전역 (F-273)

2026-12-11 고침: 힙 값을 담은 전역은 main 스레드의 것이다. spawn 스레드가 쓰면 panic 'A spawned thread cannot use the global
`g`: ...'(`docs/decisions/project_spawn_globals.md`). 아래는 고치기 전의 기록이다.

원인(코드 판독): 전역은 VM에 하나다(`src/vm.zig:75` `globals`). 힙은 스레드마다 따로다(`src/thread.zig:438` `heap: cy.Heap`). spawn
스레드가 관리 타입 전역에 새 값을 넣으면 그 값은 spawn 스레드의 힙에 있고, 스레드가 끝나 힙이 정리되면 전역은 해제된 메모리를
가리킨다. `spawn`은 인자 · 결과의 sendability만 본다(core `@check_sendable`). 함수 본문이 전역을 쓰는지는 보지 않는다.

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

macOS · Linux 같음(경로만 다름), 종료 코드 1.

```text
panic: Spawned thread panicked: Reference cycle: 1 heap object is still alive after the thread ended: `RawBuffer` x1. A cycle of `^T` references keeps it alive, and its `@deinit` did not run. Point back to a parent with an index or a key instead of a `^T`.

core:6005:5 Future.@receive:
    @thread_result_done(self.inner.shared_state)
    ^
core:5990:9 Future.await:
        self.@receive()
        ^
$EX/f273_spawn_global.cy:8:7 main:
print(f.await())
      ^
```

0.5.9의 순환 탐지(F-43, `src/vm.zig:663` `checkCycles`, spawn 쪽은 `src/worker.zig:336` `dropThreadResult`)가 우연히 사용 전에 멈춰
주지만, 진단은 틀렸다. 순환이 아니라 스레드 힙을 벗어난 전역 값이다.

확장 재현(이번에 확인): future를 await하지 않고 버리면 검사가 보고 없이 sweep하고(결정 문서의 6번 규칙), 전역이 해제된 메모리를
가리킨 채 남는다.

```cyber
-- f273_no_await.cy
use time

global g []str = {}

fn writer() -> int:
    g = {'xxxxxxxxxxxxxxxxxxxxxxxx', 'yyyyyyyyyyyyyyyyyyyyyyyy'}
    return 1

fn start():
    f := spawn writer()

start()
time.sleep(time.millis(200))
print(g)
h := []str{'aaaaaaaaaaaaaaaaaaaaaaaaaaaaaa', 'bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb'}
print(g)
```

macOS(종료 134, SIGABRT):

```text
Segmentation fault at address 0xaaaaaaaaaaaaaaa6
Cannot print stack trace: stack tracing is disabled
thread 28170714 panic: integer does not fit in destination type
Cannot print stack trace: stack tracing is disabled
```

Linux(종료 139, SIGSEGV): 같은 네 줄(스레드 번호만 `thread 1`). `writer`의 대입을 `pass`로 바꾼 대조 실행(`f273_control.cy`)은 두
플랫폼 모두 `{}` 두 줄과 종료 0이다. 즉 스크립트만으로 호스트 프로세스를 끝낸다. 0xAAAA… 패턴은 Zig가 해제 · 미초기화 메모리에 채우는
값이다.

### O-2. spawn 스레드와 main이 같은 전역을 동시에 쓴다 (신규 N-2)

2026-12-11 고침: O-1과 같은 검사가 읽기도 막는다. 아래는 고치기 전의 기록이다.

O-1과 뿌리가 같다. 쓰기가 아니라 읽기만 해도, 다른 스레드가 같은 전역 컨테이너를 키우면 data race다. 등록부에 없던 꼴이다.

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

결과가 실행마다 다르다. macOS 아홉 번: `panic: Spawned thread panicked: Out of bounds index: N`(N = 0, 1, 2, 3, 4, 6, …)이 여덟 번,
`Segmentation fault at address 0x148` 뒤 abort(종료 134)가 한 번. Linux 일곱 번: `Out of bounds index: N` 다섯 번, `Segmentation fault at
address 0x40` 뒤 `Aborted` 한 번, 정상 종료(`39053`) 한 번. 순회 중인 버퍼가 다른 스레드의 `<<`로 재할당되기 때문이다. 같은 스레드
안이라면 sema가 'Expected exclusive access. There is another active borrow to `a`.'로 막는 꼴(`probe_iter_append.cy`)이 스레드를
건너면 검사 밖이다.

비교. Rust의 `static`은 `Sync`여야 하고 `static mut` 접근은 `unsafe`다. Swift 6의 strict concurrency는 전역 가변 변수를 global actor에
격리하거나 `nonisolated(unsafe)`로 표시하게 한다. Go는 허용하고 race detector로 사후에 잡는다. Cyber는 spawn의 경계에서 값의
sendability(`@send`)는 보지만 전역이라는 공유 경로는 보지 않는다. 후보는 F-273 행이 적은 둘이다. spawn 스레드에서 도달 가능한 함수의
관리 타입 전역 쓰기를 컴파일 오류로 하거나(호출 그래프 분석이 필요), 전역을 스레드마다 두는 것(thread-local 의미, 기존 코드의 의미가
바뀜). 읽기 경쟁(O-2)까지 막으려면 앞의 안도 쓰기만이 아니라 "spawn 스레드가 닿는 전역은 불변이거나 동기화 타입"이어야 한다.

### O-3. 두 `^T` 핸들과 지역에 담은 borrow (신규 N-1)

`docs/decisions/project_alias_exclusivity.md` "남은 구멍"이 적은 것("지역에 담은 빌림과 `scope` 함수가 돌려준 빌림은 그 문장 동안만
적힌다")을 실행으로 확인했다. 정적 borrow checking은 이름 단위라 `a`와 `b`가 같은 객체라는 것을 모르고, 실행 시간 배타성 표시
(`src/sema_alias.zig:132` `markCallArgs`, `:253` `markLoop`)는 호출 · 반복이 진행 중인 동안만 걸린다.

```cyber
-- probe_ref_alias.cy
a := ^Array[int]{1, 2, 3}
b := a
r := &a.*[0]
for 0..100 |i|:
    b.* << i
print(r.*)
```

macOS · Linux 모두 종료 0이고 `1` 대신 주소처럼 보이는 값을 찍는다(실행마다 다르다. macOS `6491416665280` · `4305001487552`, Linux
`4431954681024` · `2448338296000`). 해제된 버퍼 읽기다. 같은 일을 함수 경계로 옮기면 동적 표시가 잡는다.

```cyber
-- probe_ref_alias_fn.cy
fn grow(b ^Array[int]):
    for 0..100 |i|:
        b.* << i

fn peek(r &int, b ^Array[int]) -> int:
    grow(b)
    return r.*

a := ^Array[int]{1, 2, 3}
print(peek(&a.*[0], a))
```

```text
panic: Cannot change `b.*` while a call or a loop up the stack borrows `a.*[0]`, which shares its memory: the borrow would point to freed memory. Change it after that call or loop ends.
```

(두 플랫폼 같음, 종료 1.)

같은 구멍의 더 무거운 꼴이 [06장](06-memory-ownership.md) 6.9의 `17_alias_direct.cy`다. 원소가 관리 타입(`str`)이면 해제된 버퍼에서 읽은
워드가 문자열 머리로 쓰여, 쓰레기 값 출력이 아니라 호스트 abort가 된다.

```cyber
-- 17_alias_direct.cy (06장)
type H:
    xs []str

h := ^H{xs={'a'.repeat(30)}}
h2 := h
r := &h.xs[0]
h2.xs = {'zz'}
print(r.len())
```

```text
thread 28477133 panic: integer does not fit in destination type
Cannot print stack trace: stack tracing is disabled
```

macOS 종료 134(SIGABRT). Linux는 스레드 번호(`thread 6`)와 셸의 `Aborted` 줄만 다르고 이번 실행에서는 종료 134였다(두 플랫폼 각 다섯 번
이상, 모두 같음). 이 panic은 Cyber의 panic이 아니라 ReleaseSafe 바이너리에 남은 Zig 안전 검사(`@intCast`)다. 해제된 메모리에서 읽은 값을
좁히다 걸린 것으로 보이며 어느 `@intCast`인지는 확인하지 못했다. 변형 넷도 다시 돌렸다(두 플랫폼 같음).

| 예제(06장) | 꼴 | 결과 |
| --- | --- | --- |
| `17_alias_ref_hole.cy` | `h2`를 함수에 넘겨 그 안에서 `o.xs = {...}` | 같은 abort(134) |
| `17_alias_local_hole.cy` | 전역 `g`를 지역 `h`로 받아 borrow하고, 전역을 바꾸는 함수를 호출 | 같은 abort(134) |
| `17_alias_call_panic.cy` | borrow를 지역에 담지 않고 호출 인자로 넘김 | 런타임 표가 잡음: 'Cannot change `h.xs` while a call or a loop up the stack borrows `h.xs[0]`, …'(종료 1) |
| `17_alias_same_name_err.cy` | 같은 이름으로 `h.xs = {...}` | 컴파일 오류 'Expected exclusive access. There is another active borrow to `h`.' |

즉 구멍의 조건은 정확히 "버퍼 안을 가리키는 borrow를 지역에 담는다 + 쓰기는 다른 `^T` 지역(또는 그 별칭에 닿는 호출)으로 한다"이다. 정적
계수는 객체가 아니라 지역 단위라 `h2`의 계수가 0이고, 런타임 표는 `r`의 선언 문장이 끝나면 비어 있다. 전역(`r := &G[0]`)이면 F-261의
컴파일 오류가 막는다. 증상은 예제에 따라 갈린다. 원소가 관리 타입이면 abort(06장 `17_alias_direct.cy`, 배포판 x86_64 바이너리 포함)이고,
원소가 `int`인 `probe_ref_alias.cy`는 종료 0으로 쓰레기 값을 찍는다([06장](06-memory-ownership.md) 8.1). 스크립트만으로(raw pointer · spawn · FFI 없이) 호스트 프로세스를 끝내므로 임베딩에서는 O-14 다음으로 무겁다.

비교. Swift의 SE-0176은 접근(access)마다 구간을 두고, class property · 전역 · escaping closure가 잡은 변수는 그 구간을 실행 시간에
기록한다(지역 · `inout` 매개변수 · struct property는 대개 정적으로 검사한다). Swift에서는 `inout` 접근을 지역에 담아 둘 수 없어 구간이 항상
호출이나 식 하나로 닫히므로, 기록의 lifetime이 접근의 실제 lifetime과 같다. Cyber는 borrow를 지역에 담을 수 있고 그 lifetime은 이름의 마지막 사용까지인데,
기록은 선언 문장에서 끝난다. 접근의 lifetime과 기록의 lifetime이 어긋나는 자리가 이 구멍이다. 결정 문서가 적은 대로 블록 끝까지 기록하면 borrow
checker의 마지막 사용 규칙과 어긋나 오탐이 생기고, 마지막 사용에서 지우려면 sema가 아는 lifetime을 런타임 표와 이어야 한다. [06장](06-memory-ownership.md) 8.1은 둘째 길로
정적 거절(뿌리가 `^T` 경로이고 버퍼 안을 가리키는 borrow를 지역에 담는 것을 막기, F-261이 전역에 고른 길)도 적었다.

### O-4. 조건식 안의 `scope` borrow 호출 (문서화된 안전 쪽 오탐)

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

```text
panic: Cannot change `g.xs` while a call or a loop up the stack borrows it: the borrow would point to freed memory. Change it after that call or loop ends.

$EX/probe_alias_false_positive.cy:9:5 main:
    g.xs = {9}
    ^
```

(두 플랫폼 같음, 종료 1.) borrow를 돌려주는 호출의 표시가 그 문장(`if`) 끝까지 가서 본문의 대입이 막힌다. O-3과 짝이다. 하나는 너무
짧고 하나는 너무 길다. 둘 다 "표시의 lifetime을 문장 경계로 근사한다"는 같은 선택에서 나온다.

### O-5. `AsSpan[%T]` 추론 (F-225)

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

(두 플랫폼 같음.) infer 매개변수는 구조적 템플릿 일치(`Slice[%T]`에 `Slice[int]`)만 하고, trait 같은 "이 인터페이스를 만족하는 타입"
으로부터 `T`를 끌어내지 않는다. Rust라면 `impl AsRef<[T]>`의 associated 위치에서, Haskell이라면 type class의 instance resolution이
푸는 문제다.

F-225의 다른 절반("infer 자리만 다른 오버로드 둘이 'already been declared with the same function signature'")은 재현하지 못했다.
`fn f(xs &&[]%T)`와 `fn f(xs &&Array[%T])`, 같은 꼴의 `&` · 값 매개변수 · 메서드 · 다른 모듈(`f225_infer_overload.cy`,
`f225_value.cy`, `f225_method.cy`, `f225_module.cy`) 모두 0.5.10에서 컴파일되고 맞는 오버로드를 부른다. 0.5.1(dec1be19)을 따로 빌드해
돌려도 오버로드 선언은 통과했다. 원래 재현 소스가 남아 있지 않아 어느 꼴이었는지, 언제 닫혔는지 확정하지 못했다. `random.choice` ·
`shuffle`은 여전히 `[]T`만 받는다(`src/std/random.cy:88` · `:94`).

### O-6. 토크나이저 · 진단의 잔여 (F-78)

`struct`는 이름으로 쓸 수 있는데 `scope`는 아니다. 문구도 내부 토큰 이름(`scope_k`)을 드러낸다.

```text
-- f78_struct_name.cy: struct := 1 / print(struct)
1

-- f78_scope_name.cy: scope := 1 / print(scope)
ParseError: Unknown token: scope_k

$EX/f78_scope_name.cy:1:1:
scope := 1
^
```

열 번호는 바이트 기준이다. `s := '한글한글' + 1`에서 `+`는 13번째 글자인데 위치가 `1:23`이고 캐럿이 그만큼 오른쪽에 찍힌다.

```text
CompileError: Can not apply `+` to `str` and `int`. To join them, write `'한글한글%{1}'`.

$EX/f78_column.cy:1:23:
s := '한글한글' + 1
                      ^
```

CLI는 첫 오류에서 멈춘다(`x := undefined_a` · `y := undefined_b`에서 첫 줄만 보고). 언어 서버는 0.4.10부터 본문마다 첫 오류를 내는
오류 복구를 쓰고(`cl_vm_set_error_recovery`) 위치를 UTF-16으로 준다. CLI 경로에만 남은 한계다. 세 출력 모두 두 플랫폼 같음.

### O-7. `meta.dump_frame()`의 main · 인라인 프레임 (F-31 잔여)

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
  locals: %4=3794881416460, %5=3794880831488, %6=3794880831504, %7=11562461410679940143,
frame: info=12297829382473034410, ret_pc=bytecode.Inst@2a, ret_fp=value.Value@10400
  locals: %4=3794880831488, %5=3794880831488, %6=3794880831504, %7=11562461410679940143,
```

(macOS. Linux는 locals의 주소 값만 다르다.) `info=12297829382473034410`은 0xAAAAAAAAAAAAAAAA, 즉 초기화되지 않은 프레임 정보다. `f`는
인라인되어 main의 프레임을 찍고, main은 `chk_stk`가 없어 읽을 메타데이터가 없다. 인라인되지 않게 재귀를 넣은 `f31_dump_frame_fn.cy`
에서는 `locals: %5=7, %6=8, …`로 매개변수와 지역이 맞게 나온다. 디버그 도구라 영향은 낮지만, 인라인(`docs/decisions/project_bc_inline.md`)
이 디버그 정보와 어긋나는 사례다.

### O-8. NoCopy 지역의 클로저 캡처 (F-127 잔여)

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

(두 플랫폼 같음.) 캡처는 복사이고, borrow 캡처는 사용자가 `b := &counts`로 명시해야 한다(F-127의 "안 B"). 등록부가 "안 A"라 부른
일반 지역 캡처(Rust 클로저처럼 사용 방식으로 캡처 모드를 추론)는 없다. 문구가 우회를 정확히 알려 주므로 진단이 아니라 표현력의 과제다.

### O-9. 목표 없는 `float(0xFFFFFFFFFFFFFFFF)` (F-95 잔여)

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

(두 플랫폼 같음.) 리터럴은 목표가 없으면 `int`로 정해진 뒤 float으로 바뀐다. `r64`를 거치면 부호 없는 값(F-101)이다. 매뉴얼에 적힌
동작이지만, 같은 64비트 패턴이 경로에 따라 다른 값이 되는 조용한 변환이다.

### O-10. 호스트 함수 안에서 막힌 호출의 중단 (F-42 잔여)

`cl_vm_interrupt`와 fuel은 VM의 검사점(반복 · 호출)에서만 본다. 호스트 함수 안(긴 I/O 등)에서 막히면 끊지 못하고 호스트 함수가 직접
확인해야 한다(`docs/decisions/project_vm_interrupt.md` 81행). `os.exec` · `os.cmd`는 0.4.21(F-209 · F-210, `33842c2f`)에서 중단을 보게
고쳤고, 0.5.10은 timer만 기다리는 eval이 VM 안에서 자며 100 ms마다 `cl_vm_interrupt`를 본다(0.5.10 노트). 일반 호스트 함수는 여전히
협조적 중단이다. CLI에는 fuel 옵션이 없어 실행으로 재현하지 않았다.

### O-11. 바이트코드 직렬화 없음 (F-54)

호스트 함수 호출은 함수 주소를 명령의 48비트 즉시값으로 넣는다(`src/bc_gen.zig:4004`
`c.buf.setOpArgU48(start + 2, @intCast(@intFromPtr(func.data.hostFunc.ptr)))`). 그래서 컴파일 결과를 파일로 캐시할 수 없고 VM마다
core를 다시 컴파일한다. 다만 extern 함수 호출(`:1705`, `:4008`, `:4012`)은 이미 `rt_relocations`에 적어 실행 전에 채우므로, 재배치
기반은 일부 있다(코드 판독). 0.5.10은 대신 core와 표준 모듈의 함수 본문을 쓰일
때만 컴파일한다(`cl_mod_lazy_bodies`, 노트의 `use os` + `print(1)` 17.8 ms → 9.8 ms). 지금 바이너리로 잰 시작 시간:

| 측정 | macOS(hyperfine 30회) | Linux(컨테이너, 50회 평균) |
| --- | --- | --- |
| `print(1)` | 7.3 ms ± 0.2 | 약 4.0 ms |
| `use os` + `print(1)` | 9.7 ms ± 0.3 | 약 5.6 ms |

Linux 값은 alpine의 `time`으로 50회 전체를 잰 것(0.20 s · 0.28 s)을 나눈 값이라 정밀도가 낮다. 직렬화를 하려면 호스트 함수
호출도 extern처럼 재배치 목록에 적고 로드 때 채워야 한다(ELF 동적 링크의 재배치와 같은 간접화).

### O-12. `main`이 돌려준 오류의 trace 위치 (F-96 잔여)

```cyber
-- f96_main_result.cy
fn main() -> !int:
    return error.Boom
```

```text
panic: Unwrapped error `error.Boom`.

core:412:5 panic_unwrap_error:
    panic('Unwrapped error `%{err}`.')
    ^
$EX/f96_main_result.cy:1:1 main:
fn main() -> !int:
^
```

(두 플랫폼 같음, 종료 1.) F-96이 고친 것은 오류를 버리지 않고 panic하는 것이었다. trace는 오류를 만든 `return` 줄이 아니라 `main`의
선언 줄을 가리킨다. `fn main() -> error`도 같다(옛 행의 "그대로"는 지금은 panic한다). 오류 값이 생성 위치를 들고 다니지 않는
설계(Zig의 error return trace와 대비)의 결과이고, HANDOFF의 결정 대기 목록에 "`main` 오류 trace"로 올라 있다.

### O-13. `docs/history/embedding_cli.md`의 C API 수 (F-66)

역사 문서는 "C API 함수 수 101개"(48행)라고 적는다. 지금 `src/include/cyber.h`에서 `cl*(` 꼴로 선언된 이름은 155개다(코드 판독, 정규식
집계). 역사 문서는 그 시점의 기록이라 고치지 않는 것이 저장소의 관행이므로, 결함이라기보다 "읽을 때 시점을 확인할 것"이다.

### O-14. `meta.load`: deny 셋 밖의 컴파일 타임 파일 읽기 (신규, 08장 E7)

2026-12-11 고침: 메인 소스 폴더 밖은 컴파일 오류, `deny_ffi`가 호출을 막는다(`docs/decisions/project_meta_load_root.md`).
아래는 고치기 전의 기록이다.

원인(코드 판독). `meta.load(path)`는 컴파일 타임에 main 소스 uri의 디렉터리를 열고 그 기준으로 파일을 읽어 문자열 상수로 돌려준다
(`src/builtins/meta.zig:577` `load_`). 경로를 거르지 않아 절대 경로와 `..`가 그대로 통하고(`src/builtins/meta.cy:95`의 'TODO: This should
restrict loading files above the project root.'), 한 번에 1e9바이트까지 읽는다(`:588`). 이 호출은 `deny_raw_ptrs` · `deny_spawn` ·
`deny_ffi` 어느 것의 대상도 아니다. 셋은 각각 raw pointer 타입, `spawn`, extern 호출이라는 구문을 막을 뿐이고 "컴파일 타임 I/O"라는 효과를
모른다.

```cyber
-- meta_load.cy (08장)
use meta
const s = meta.load('/etc/hosts')
print(s.len() > 0)
```

CLI는 두 플랫폼 모두 `true`(종료 0)다. `meta.load('../10/run.sh')`처럼 위로 올라가는 상대 경로도 두 플랫폼에서 `true`였다
(`meta_dotdot.cy`). 요점은 라이브러리 호스트다. 08장의 `lib_meta.c`는 세 deny를 모두 켜고 같은 소스를 eval한다.

```c
cfg.deny_raw_ptrs = cfg.deny_spawn = cfg.deny_ffi = true;
cl_vm_evalx(vm, CL_BYTES("/tmp/turn.cy"), CL_BYTES(
    "use meta\nconst s = meta.load('/etc/hosts')\nprint(s.len() > 0)\n"
    "print(s.starts_with('#') or s.starts_with('127'))\n"), cfg, &r);
```

```text
  out: true
  out: true
Success
```

(`ex/08/lib_meta2`, macOS · Linux 같음, 다시 실행해 확인.) uri를 디렉터리 없는 `main`으로 주면 'CompileError: Cannot determine root path.'로
실패한다(`lib_meta`, 두 플랫폼 같음). 즉 지금의 방어는 uri 모양에 기댄 우연이다. `docs/decisions/project_embedding_module_allowlist.md`의
"어떤 꼴로도 부를 수 없었다"는 기록은 낡았다.

분류. 메모리 안전은 깨지지 않으므로 건전성 구멍이 아니라 권한 모델의 구멍이다. capability(Dennis · Van Horn, 1966)의 용어로는 스크립트가
호스트 프로세스의 ambient authority(파일 시스템 전체)를 컴파일 타임 내장 함수를 통해 쓰는 것이다. deny 목록은 위험한 구문을 하나씩 세는
방식이라 세지 않은 효과가 통과한다. 0.4.4가 F-06을 닫은 방식(`deny_raw_ptrs`)과 같은 틀이고, 같은 틀의 다음 빈칸이다. 비교: Rust의
`include_str!`은 경로를 제한하지 않지만 빌드가 신뢰 경계 안이라는 전제에 선다. Deno는 파일 읽기를 실행 시간 권한(`--allow-read`)으로 묶는다.
Cyber는 컴파일이 곧 신뢰하지 않는 스크립트의 실행 일부이므로 컴파일 타임 효과도 권한의 대상이어야 한다. 당장의 방어는 호스트 resolver에서
`meta`를 막는 것이고(`docs/docs.md` "Allowing modules."), 고치는 길은 `load`를 deny의 대상으로 넣거나 main uri의 디렉터리 밖을 거절하는
것이다.

### O-15. 함수 값으로 부른 `#[bind]` 함수의 error set 무검사 (신규, 08장 E6)

2026-12-11 고침: 함수 값 · trait 호출도 반환 타입의 집합으로 검사한다(`docs/decisions/project_error_sets.md` "함수 값으로 부른
`#[bind]`"). 아래는 고치기 전의 기록이다.

원인(코드 판독). `#[bind] fn check(name str) -> Err`처럼 닫힌 error set을 돌려주는 호스트 함수는 C 쪽에서 `cl_error`로 아무 이름이나 만들어
돌려줄 수 있다. 그래서 bc_gen은 호출 뒤에 `chk_err_set`을 붙여 집합 밖 이름을 panic으로 바꾼다(`src/bc_gen.zig:1757`
`if (expr.func.type == .hostFunc and inst.ret.type != .discard)`). 조건이 피호출자를 정적으로 아는 직접 호출뿐이라 함수 값 · trait를 거친
호출에는 검사가 붙지 않는다. `docs/docs.md`("`#[bind]` hooks.")는 "A call through a function value or a trait is not checked, so the host must
give only names of the set."라고 적어 호스트의 의무로 돌렸다.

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
  out: error.Gone
[1] Success
rc=0
thread 28478226 panic: integer does not fit in destination type
Cannot print stack trace: stack tracing is disabled
rc=134
```

(`ex/08/probe_fv 1`, `probe_fv 3`. macOS. Linux는 스레드 번호와 셸의 `Aborted` 줄만 다르고 rc는 같다. 다시 실행해 확인.) 직접 호출이면
'Native function `host.check` returned `error.Gone`, which is not in `host.Err`.' panic이고 호스트는 산다(08장).

분류. [1]에서 `host.Err` 타입의 값이 `Err`의 case가 아닌 이름을 들고 있다. 타입이 약속한 불변식(닫힌 집합)이 깨진 것이고, [3]의 `else` 없는
`switch`는 그 불변식을 믿고 컴파일됐으므로 정의되지 않은 갈래로 떨어져 Zig 안전 검사에서 호스트가 abort한다. Rust에서 enum 자리에 유효하지
않은 discriminant를 넣는 것이 undefined behavior인 것과 같은 종류다. 다만 불변식을 깨는 쪽이 스크립트가 아니라 호스트(신뢰 경계 안쪽)라서,
O-3처럼 스크립트만으로 닿는 구멍은 아니다. 호스트의 실수 하나가 panic이 아니라 프로세스 종료가 된다는 방어 깊이의 문제다. 이론 쪽 이름은
higher-order cast다. 정적 · 동적 경계를 넘는 값의 검사(gradual typing의 cast, Siek · Taha 2006)는 1차 값이면 넘는 순간 한 번 하면 되지만,
함수는 넘는 순간에는 검사할 수 없고 부를 때마다 결과를 검사하는 wrapper로 감싸야 한다(Findler · Felleisen, "Contracts for Higher-Order
Functions", ICFP 2002). Cyber는 직접 호출 자리에만 검사를 두어, 함수가 값이 되어 경계를 넘는 경로를 놓쳤다. 08장 Q4의 (b) 안(host 함수를
값으로 만들 때 검사 thunk로 감싸기)이 그 wrapper다.

### O-16. 원소 수가 맞지 않는 `[N]T{...}`가 조용히 `[k]T`가 된다 (신규, 07장 8절)

0.5.10 뒤 고침: 이제 '`[4]int` takes 4 elements, found 1. ...' 컴파일 오류다(`docs/releases/unreleased.md`). 아래는 0.5.10의 기록이다.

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
[0]int
0
[1]int
[3]int
panic: Out of bounds index: 0

core:201:5 panic_oob:
    panic('Out of bounds index: %{x}')
    ^
core:5687:9 Vector.@index_addr:
        panic_oob(idx)
        ^
$EX/vec_short.cy:10:1 main:
a[0] = 1
^
```

(두 플랫폼 같음, 종료 1.) 원인(코드 판독, 07장은 원인을 확인하지 않았다): 목표 타입이 vector인 초기화 리터럴에서 원소 수가 `N`과 다르면
오류를 내지 않고 타입을 원소 수에 맞춰 바꾼다(`src/sema_init.zig:354` ~ `:359`
`if (vec_t.n != init_lit.args.len) { vec_t = getVectorType(c, vec_t.elem_t, init_lit.args.len) }`). 모자랄 때만이 아니라 넘칠 때도 같다
(`[2]int{1, 2, 3}`이 `[3]int`).

분류. 적은 타입 표기가 조용히 무시되므로 accepts-invalid이고, `a.len()`이 4가 아니라 0이라는 점에서 조용한 오답이다. 메모리 안전은 깨지지
않는다. 인덱스 검사가 실제 길이로 돌고, 선언된 타입이 있는 자리에서는 바뀐 타입이 걸린다(`fn sum(v [4]int)`에 `[4]int{1, 2}`를 넘기면
'Expected argument `[4]int`, found `[2]int`, when calling `fn sum([4]int) -> int`.', `vec_short2.cy`, 두 플랫폼 같음). 구멍은 `:=`처럼 타입을
리터럴에서 받는 자리에 한정된다. 다른 언어는 둘 중 하나를 고른다. C와 Go는 모자란 원소를 0으로 채우고(C는 초과를 오류로), Rust
(`let a: [i32; 4] = [1];`)와 Zig(`[4]i32{1}`)는 개수 불일치를 컴파일 오류로 한다. 원소 수 추론은 Cyber에 이미 `[_]T`가 따로 있으므로
(`docs/docs.md` Vectors 절) `[N]T{...}`의 불일치는 오류가 자연스럽다.

### O-17. 토큰 시작 위치 24비트의 조용한 넘침 (신규, 01장 6.10)

2026-12-11 고침: 16777215바이트를 넘는 소스는 tokenizer가 바로 오류로 보고한다(`docs/decisions/project_compiler_limits.md` 한계 표).
아래는 고치기 전의 기록이다.

원인(코드 판독). `Token`은 8바이트이고 머리 32비트에 토큰 종류 8비트와 시작 위치 24비트를 넣는다. `Token.init`이 `start_pos << 8`을 검사
없이 하므로(`src/tokenizer.zig:185`) 2^24(16 MiB) 이상의 시작 위치는 2^24로 나눈 나머지가 된다. 끝 위치는 32비트라 그대로다.
`cyber fmt`만 이 한계를 안다(`src/format.zig:56` `if (src.len >= (1 << 24))` → 'Source is too large.').

재현. 80바이트 주석 줄 222,823개(약 17 MiB) 뒤에 두 줄을 붙인 파일 둘을 만들어 돌렸다(각 18 MiB라 실험 뒤 지웠다).

```bash
python3 -c "
line='-- ' + 'x'*76 + '\n'
n=(17*1024*1024)//len(line)+1
open('big17.cy','w').write(line*n + 'print(1)\nx := )\n')
open('big17_rt.cy','w').write(line*n + 'var z ?int = none\nprint(z.?)\n')"
```

`big17.cy`(끝에 구문 오류): 오류 위치가 틀린다. 실제 오류는 222,825번째 줄이다.

```text
ParseError: Expected right expression for assignment statement.

$EX/big17.cy:13108:79:
-- xxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxx
                                                                              ^
```

`big17_rt.cy`(끝의 두 줄은 맞는 프로그램): 01장이 "실행하지 않았다"고 남긴 경로를 이번에 돌렸다. 진단 위치만 틀리는 것이 아니라 컴파일이
실패한다. 이름의 텍스트를 "잘린 시작 ~ 온전한 끝"으로 읽어 16 MiB짜리 이름을 찾기 때문이다.

```text
CompileError: Could not find the symbol `xxxxxxxx
-- xxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxx
(… 주석 줄 약 21만 개 …)
var z ?int`.

$EX/big17_rt.cy:13108:72:
```

(두 플랫폼 같음, 둘 다 종료 1. 뒤 파일의 오류 메시지는 약 16 MiB다.) 분류: 16 MiB를 넘는 맞는 프로그램의 거부(rejects-valid)와 틀린 진단
위치. 잘린 시작에서 읽은 텍스트가 16 MiB 이상이라 다른 짧은 이름과 우연히 맞을 수 없으므로 조용한 오답으로 번지는 경로는 찾지 못했다. 7절
계통 G(고정 폭 인코딩)의 남은 한 칸이다. G의 닫힌 항목은 모두 한계를 컴파일 오류로 보고하게 고쳤고, 여기도 같은 처방(컴파일러 진입에서
`src.len >= 1 << 24`를 거절)이 가장 싸다. 사람이 쓴 소스로는 닿지 않지만 생성된 소스 · 큰 데이터 리터럴에서는 닿는다.

### O-18. 탭 · 공백 들여쓰기 오류의 문구가 반대다 (신규, 01장 6.3)

```text
-- e02b_tabs.cy: 블록은 공백 4칸으로 시작하고 셋째 줄만 탭
ParseError: Expected tabs for indentation.

$EX/e02b_tabs.cy:3:2:
	return x
 ^

-- e02c_tabs_rev.cy: 블록은 탭으로 시작하고 셋째 줄만 공백
ParseError: Expected spaces for indentation.

$EX/e02c_tabs_rev.cy:3:5:
    return x
    ^
```

(두 플랫폼 같음, 종료 1.) 원인(코드 판독): `consumeNextLineIndent`가 기대값 `req_indent`가 아니라 방금 읽은 줄의 값 `res`의 탭 비트를 보고
문구를 고른다(`src/parser.zig:302` `if (res & 0x80000000 == 0x80000000)` → 'Expected tabs for indentation.'). 같은 문구를 내는 다른 자리
(`:527`)는 기대값 쪽(`fromIndent`)을 봐서 맞다. 진단 결함이지만, 문구가 고칠 방향을 거꾸로 말하므로 진단을 읽고 고치는 모델 사용자(설계 원칙
6)에게는 틀린 수정을 유도한다.

(2026-12-11 고침: `consumeNextLineIndent`가 `req_indent`의 탭 비트로 문구를 고른다. behavior `syntax/next_line_spaces_error` ·
`next_line_tabs_error` · `root_tab_indent_error`. Fable 리뷰가 찾은 최상위 탭 줄의 'Expected spaces'도 'Unexpected indentation.'으로.)

### O-19. 결과 타입을 추론하는 블록 lambda의 재검사가 중첩 깊이에 지수 (신규, 03장 6.6)

원인(03장 4.2의 코드 판독을 인용). 결과 타입을 추론하는 블록 lambda는 본문을 한 번 검사해 타입만 얻고 버린 뒤, 정해진 시그니처로 다시
검사한다. 안쪽 lambda는 바깥의 각 검사마다 다시 두 번 검사되므로 깊이 d에서 본문 검사가 2^(d+1) − 2번이다. 예제는
`r := apply(1, |x0|):` 안에 `y1 := apply(x0 + 1, |x1|):`를 d단 겹친 것이다(`nest16.cy`는 03장의 것, 18 · 20 · 22는 같은 생성식으로 만들었다).

| 깊이 d | macOS 전체 실행 시간 | Linux(컨테이너) |
| --- | --- | --- |
| 10 | 0.016 s | 0.00 s |
| 16 | 0.19 s | 0.19 s |
| 18 | 0.68 s | 0.73 s |
| 20 | 2.84 s | 3.01 s |
| 22 | 11.75 s | 재지 않음 |

(`time`으로 한 번씩 잰 값. 출력은 모두 맞다: d + 1.) 두 단마다 네 배, 즉 2^d에 비례한다. 분류: 성능 병리. 소스 크기에는 선형이고 중첩 깊이에
지수인 컴파일 시간이다. 22단 · 48줄짜리 스크립트가 컴파일러를 12초 붙잡으므로, 모델이 쓴 스크립트를 호스트가 컴파일하는 용도에서는 자원
제한의 문제이기도 하다(`src/sema*.zig` · `src/compiler.zig` · `src/cte.zig`에 `interrupt` · `fuel`을 보는 코드가 없다. `rg`로 확인, 코드 판독).
계보: 타입 추론이 식의 모양에 지수인 것은 낯선 일이 아니다. ML의 let-polymorphism은 최악의 경우 DEXPTIME-complete이고(Mairson, POPL 1990),
Swift의 제약 풀이기는 지수 탐색을 예산으로 끊어 "reasonable time" 안에 검사하지 못했다는 오류를 낸다. Cyber의 원인은 탐색이 아니라 재검사의 곱이어서, 첫 검사가
얻은 결과 타입을 안쪽 lambda마다 메모하면 선형이 된다(03장 8절 5번).

(2026-12-11 고침: lambda마다 문맥 id `Proc.lambda_ctx`를 둔다. lambda 안의 lambda는 부모 문맥 · 노드 · 서명 · form을
intern한 id라 바깥의 검사마다 같고, 결과 타입 추론 lambda는 그 id로 결과 타입을 메모한다(`Chunk.infer_ret_memo`). 메모가 있으면 추론
검사 없이 서명 검사 한 번. 깊이 k의 본문 검사가 k + 1번이 되어 전체는 d²에 비례한다. 바깥 lambda가 검사마다 안쪽 `Func`를 새로 만들어
func 포인터로 키를 잡으면 피보나치로만 준다. Fable 리뷰 반영: 람다 안에서 초기화한 템플릿 타입 필드 기본값(다른 resolve 문맥은 새 문맥),
`#for` 안의 lambda(resolve 문맥의 ct 지역 수가 부모 lambda 때와 다르면 새 문맥, 그래서 키에 ct 세대가 필요 없고 `#if` 뒤 lambda도 맞음). 곁에 `#for` 반복마다 `ct_block_gen`을 올린다(O-23 메모가 반복을 구별). lib-test `Nested lambdas that infer their result type compile in
polynomial time.`(블록 · 식 lambda 40겹), behavior `functions/lambda_infer_nested`.)

### O-20. cte에 평가 예산이 없다 (신규, 03장 6.7)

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

`3000000`을 찍고 종료 0이다. 전체 실행 시간은 macOS 0.38 s, Linux 0.32 s(한 번씩 잰 값)이고 거의 전부가 컴파일 타임 평가다. 반복 수에
선형이고 상한이 없다. 03장 4.8의 판독대로 cte에는 `while`이 없고('Inline eval: Unsupported whileCondStmt.') 재귀는 깊이 100에서 막히므로, 끝나지 않는 평가는 "큰 상한의 범위 `for`"와
"넓은 재귀 트리"로 좁혀지지만 그 둘은 열려 있다. 런타임에는 fuel · `cl_vm_interrupt` · 스택 · 메모리 한도가 있는데 컴파일 타임 평가는 그
어느 것도 보지 않는다(O-19와 같은 `rg` 확인). 분류: 자원 제한 부재. 닫힌 F-40 · F-41 · F-208과 같은 범주의 컴파일 타임 판이다. 비교: Zig는
backward branch 수를 세어 기본 1000에서 끊고 `@setEvalBranchQuota`로 올리게 하며, clang은 constexpr 평가 단계 수에 상한을 둔다
(`-fconstexpr-steps`). 두 번째 해석기(7절 D)를 따로 두었기 때문에 VM의 자원 제한을 물려받지 못한 것이다.

(2026-12-11 고침: 컴파일 하나가 컴파일 타임에 쓰는 반복 · 호출을 `Compiler.ct_eval_steps`로 세고 1000000에서
'Compile-time evaluation takes too many steps. ...' 컴파일 오류(`sema_resolve.countInlineEvalStep`). 위 예는 `for` 머리를
가리킨다. 테스트 · 예제의 최대는 2181단계. 곁에 cte `for` 안의 `return`이 남은 반복을 끝까지 돌던 것을 고쳤다. 남김: 내장 함수
하나의 비용(큰 `repeat`)과 값의 크기(N-30)는 세지 않고, 호스트의 `cl_vm_interrupt`는 컴파일 중에 보지 않는다. behavior `meta/ct_eval_steps_error`.
Fable 리뷰 반영: 오버로드 후보 매칭 · 모호성 프로브가 버린 분석의 단계는 되돌린다(`foo(spin(int, 600000))`이 두 번 세어 오류였다). 보안 리뷰 반영: 되돌리기만 하면 겹친 오버로드 인자가 (후보 수)^(깊이) × 한도를 써서, 되돌리지 않는 `Compiler.ct_eval_work`를 4000000에서 끊고 프로브가 한도 오류를 삼키지 않게 했다(behavior `meta/ct_eval_work_error`). 분석 횟수 자체의 지수는 N-31.
한도에 닿으면 오류 복구를 멈춘다(`Compiler.ct_limit_reached`, 뒤 선언마다 같은 오류가 이어지던 것). 컴파일 밖 진입점
`cl_find_type` · `cl_expand_type_template`도 셈을 새로 시작한다. 템플릿 인스턴스는 단계를 쓰지 않고 겹마다 두 배가 되므로
(`f[N - 1, P * 2]() + f[N - 1, P * 2 + 1]()`, Debug 13겹 27초) 컴파일 하나에 50000개로 따로 묶는다('Too many template
instances. ...', 테스트 · 예제의 최대는 2298개, 위 예 30겹은 Debug 54초에 끊김).)

### O-21. struct의 좁은 필드가 든 워드의 나머지 바이트가 초기화되지 않는다 (신규, 02장 6.11)

고침(2026-12-12): 값을 만들 때(`gen_init_to`) 필드가 덮지 않는 바이트를 첫 빈칸부터 마지막 빈칸까지 `memsetz` 한 번으로 0으로 채운다
(`src/bc_gen.zig` `push_zero_gaps`). struct · 옵션 · choice · result · `cunion` · 배열이 같다. 아래 재현은 이제 `3` / `true`. behavior
`types/struct_padding_zeroed`.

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
false
```

(두 플랫폼 같음, 종료 0.) `c`가 든 셋째 워드의 하위 바이트는 3인데 워드 전체는 3이 아니다. 나머지 7바이트가 앞서 그 자리를 쓴 값이다.
분류: 미초기화 메모리 읽기이지만 관찰 경로가 raw pointer뿐이라 건전성 구멍은 아니다. 02장의 판독대로 `==`와 hash는 필드 단위라 영향이
없다. 남는 것은 struct를 바이트로 통째로 다루는 경로(메모리 비교, 직렬화, FFI로 C에 넘기기)의 비결정성과, 그 경로로 이전 값이 새는
정보 노출 가능성이다. Rust도 padding은 초기화되지 않은 바이트이고 그것을 정수로 읽는 것이 undefined behavior다. 차이는 Rust가 그 읽기를
`unsafe` 뒤에 두고 Cyber는 `deny_raw_ptrs`를 켜지 않은 호스트에서 보통 코드로 쓸 수 있다는 점이다. 좁은 정수의 상위 비트를 정의하지 않는
7절 H(레지스터)와 같은 선택이 힙 · 스택의 struct 칸에도 있다는 뜻이다.

### O-22. `<<` · `>>`의 시프트 횟수 64 ~ 255가 C undefined behavior다 (신규, 05장 8절)

원인(코드 판독). `LSL` · `LSR`은 횟수를 `right & 0xff`로만 자르고 C의 `<<` · `>>`에 그대로 넘긴다(`src/vm.c:1741`, `:1746`). C11 6.5.7은
횟수가 피연산자 폭 이상이면 동작을 정의하지 않는다. 그래서 64 ~ 255의 결과는 컴파일러와 대상 명령의 우연이다.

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
1 << 64 = 1, -1 >> 64 = -1
1 << 65 = 2, -1 >> 65 = 9223372036854775807
1 << 127 = -9223372036854775808, -1 >> 127 = 1
1 << 128 = 1, -1 >> 128 = -1
1 << 255 = -9223372036854775808, -1 >> 255 = 1
1 << 256 = 1, -1 >> 256 = -1
1 << 257 = 2, -1 >> 257 = 9223372036854775807
1
```

(두 플랫폼 같음, 종료 0. 둘 다 aarch64다.) 지금 보이는 것은 횟수 mod 64, 즉 aarch64의 `lsl` · `lsr` 변수 시프트 명령의 동작이다. 컴파일
타임 평가(`1 << 64`)도 여기서는 같은 값(1)을 냈다. 배포판 x86_64 glibc 바이너리(에뮬레이션)도 표의 모든 행에서 같은 값을 냈다. x86_64의 `shl` · `shr`도 64비트 피연산자의 횟수를 6비트로
자르기 때문이다. 분류: 지금 틀린 값이 관찰된 것은 아니므로 wrong-code가 아니라 그 잠재 원인이다. 언어가 의미를 정하지 않았고
(mod 64인지, 0인지, panic인지) 구현이 C의 정의되지 않은 동작에 기대므로, 컴파일러가 그 가정을 이용해 핸들러를 바꾸면 조용히 달라진다. 닫힌
F-11이 정확히 그 경로였다. 0.5.0이 나눗셈(F-220)과 float → int(F-222)에서 닫은 종류의 구멍이 시프트에 남은 것이다(7절 M). 선택지는 Java
(`long` 시프트는 횟수의 하위 6비트만 쓴다고 명세), Go(횟수에 상한이 없고 폭 이상이면 비트가 모두 밀려난 값), Rust(debug에서 panic, `wrapping_shl`은 mask), Zig(횟수의 타입을
`u6`으로 좁힘) 가운데 하나를 의미로 정하고 핸들러가 그것을 명시적으로 계산하는 것이다.

(2026-12-11 고침: Go의 의미를 골랐다. 횟수가 폭 이상이면 `<<` · `>>`는 0, `asr`은 이미 부호였다. 음수 횟수는 부호 없는 큰
수로 본다. `LSL` · `LSR` 핸들러가 `right > 63`을 명시적으로 계산하고, `<<`도 `>>`처럼 좁은 피연산자를 zero-extend한다
(`gen_width_binop`): 좁은 레지스터의 위쪽 비트는 정의되지 않아, 전에는 `& 0xff`가 가렸지만 `> 63` 비교에는 섞인다. cte(`evalIntOp`)와 상수 접기(`fold_const_int`)도 같다.
behavior `core/int_shift_count`.)

### O-23. 인자가 호출식이면 overload가 선언 순서를 따른다 (F-21 잔여, 03장 6.2)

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

`overload_hole.cy`는 `option`, `overload_hole2.cy`는 `result`를 찍는다(두 플랫폼 같음, 종료 0). F-21은 정확 일치 단계를 선언 순서와
무관하게 만들어 닫혔고(0.4.4), 0.4.21이 "둘이 맞고 어느 쪽도 더 구체적이지 않으면 컴파일 오류"를 더했다. 그 모호성 검사는 후보를 probe로
맞춰 보는데, 인자가 호출식 · lambda · 블록이면 후보마다 다시 분석해야 하고 부작용(인스턴스화, 문장 끌어올림)이 생길 수 있어 건너뛴다
(03장 4.4, `isProbeSafeArg`). 그런 호출에서는 변환 일치 단계의 선언 순서가 그대로 의미가 된다. `docs/decisions/project_overload_exact_match.md`
57행이 "남는 구멍"으로 적은 것이다. 분류: 문서화된 조용한 오답. 선언 순서가 의미를 정하지 않는다는 원칙의 예외이고, 리터럴 인자라면 오류가
될 프로그램이 인자를 함수 호출로 바꾸면 통과한다. C++는 인자 식의 타입만으로(식을 다시 분석하지 않고) 후보의 순위를 매기므로 이 구멍이
없다. Cyber는 기대 타입이 인자 분석에 들어가는 bidirectional 검사라서 후보마다 인자를 다시 분석해야 하고, 그 재분석이 부작용을 갖는 것이
뿌리다(7절 O).

2026-12-11 고침: 호출식 인자는 대상 타입 없이 한 번 분석해 그 결과 타입으로 후보마다 변환만 맞춰 본다(C++처럼 인자 타입으로 판정,
`sema_func.checkAmbiguousCallArgs`). 두 파일 모두 'The call is ambiguous ...' 컴파일 오류다. 대상 타입에서 타입을 얻는 호출(`.circle(2.0)`)과
람다 · 블록 · 그 밖의 식은 여전히 건너뛴다. 부모 호출이 후보마다 인자를 다시 분석할 때 안쪽 호출의 검사가 매번 다시 돌면 중첩 깊이에
지수로 늘어(깊이 16에서 1.1초 → 20초) 한 오버로드 매칭 동안 같은 함수 본문 · 같은 ct 블록의 같은 호출은 한 번만 검사한다(`Chunk.ambiguity_checked`).

### 작은 코드 결함 (S-1 ~ S-12)

다른 장이 찾은 것 가운데 위 항목보다 가벼운 코드 결함이다. "기록 인용"은 그 장의 확인을 옮긴 것이고 이 장에서 다시 돌리지 않았다.

| 가칭 | 내용 | 분류 | 발견 장 | 검증 |
| --- | --- | --- | --- | --- |
| S-1 | `-DCGOTO=0`(switch dispatch) 경로가 컴파일되지 않는다. `NEXT()`의 `goto beginSwitch` 뒤 `;` 누락(`src/vm.c:669`)으로 `src/vm.c:690:9: error: expected ';' after goto statement`. computed goto가 없는 컴파일러로는 빌드할 수 없다 | 플랫폼(잠재) | [05장](05-vm-runtime.md) D-4 | 실행 확인(`zig cc -fsyntax-only -DCGOTO=0 -Isrc src/vm.c`) |
| S-2 | musl처럼 FFI가 꺼진 빌드에서 `os.now()`가 panic 'Calling an extern function requires FFI, which this build disables (-Dffi=false).'(Linux에서 `clock_gettime`을 extern으로 부름, `src/std/os.cy:1052`). 배포 gnu 빌드는 무관 | 플랫폼(기능 공백) | [05장](05-vm-runtime.md) D-3 | 실행 확인(`os_now.cy`: macOS `true`, Linux musl panic · 종료 1) |
| S-3 | 세그폴트 처리기가 'Segmentation fault at address …'를 찍은 뒤 2차 panic 'integer does not fit in destination type'으로 끝난다(종료가 SIGSEGV가 아니라 SIGABRT 134로 보이는 이유) | 진단 | [09장](09-agent-loop-and-roadmap.md) 8.7 | 실행 확인(O-1 `f273_no_await.cy`의 셋째 줄이 이것) |
| S-4 | `Type.cast`의 kind 검사가 `cy.Trace` 빌드에만 있다(`src/types.zig:490`). ReleaseSafe에서는 타입 검사기의 논리 오류가 그대로 메모리 해석 오류가 된다(F-22 · F-196이 이 경로) | 방어 깊이 | [02장](02-symbols-and-types.md) 8절 | 코드 판독 |
| S-5 | borrow의 마지막 사용을 소스 텍스트로 판정해, 주석 · 문자열 속 이름이 borrow를 늘린다. 문구('Expected exclusive access. There is another active borrow to `a`.')는 borrow를 살려 둔 줄을 짚지 않는다. 안전 쪽 오탐 | 맞는 프로그램 거부 · 진단 | [06장](06-memory-ownership.md) 6.2 | 실행 확인(`03_nll_comment.cy`, 두 플랫폼 같음) |
| S-6 | deny 면제 판정이 둘이다. `deny_raw_ptrs`는 uri 이름(`is_std_module_uri`), `deny_spawn` · `deny_ffi`는 `markBuiltinModule`이 켠 `is_builtin`. `retry`는 앞에만 든다. 지금 `retry.cy`에 `spawn` · extern이 없어 드러나지 않는다 | 권한 모델(잠재) | [08장](08-embedding-builtins-tests.md) 4.5 | 기록 인용(08장의 코드 판독) |
| S-7 | `persist_main` 세션에서 한 줄 eval마다 `cl_vm_memory_used`가 약 10.7 KiB씩 는다(1,000회에 +10,895 KiB). 메모리 한도를 턴마다 `used + N`으로 다시 걸지 않으면 긴 세션이 한도에 닿는다 | 자원(세션 누적, 7절 E) | [09장](09-agent-loop-and-roadmap.md) 5.1.3 | 기록 인용(09장의 실행 확인) |
| S-8 | 모듈 resolver에 main의 암묵적 `core`도 `curUri = main`으로 들어온다(`src/compiler.zig:946`). 허용 표를 쓰는 호스트가 알아야 하는데 매뉴얼에 없다 | API 불일치 | [08장](08-embedding-builtins-tests.md) | 기록 인용 |
| S-9 | 추론 lambda의 첫 검사가 남긴 `reached` 표시가 되돌려지지 않는다(과대 근사, `src/sema_func.zig:1279`의 롤백 TODO). `checkAmbiguousCall`은 후보를 8개까지만 센다 | 근사 | [03장](03-sema-and-ir.md) | 기록 인용 |
| S-10 | 진단 묶음. 'Function body too large.' · 'String literal too long…'이 위치를 두 번 찍는다(둘째는 라벨 없는 `1:1`). resolver 거부 · 없는 모듈 오류에 위치가 없다(`src/sema_resolve.zig:258`이 `resolveModuleUriFrom`에 넘기는 `node.spec`이 `use os` 꼴에서는 null이다. 08장의 코드 판독). 지역 이름 오타에 'Did you mean'이 없다. 삼항 `?:`에 'Expected `else`.'만 나온다. 문장과 같은 깊이의 `.name` 줄에 'Can not infer symbol from `.to_upper`.'만 나오고 체인 규칙 안내가 없다. `print(type.of(x))` 오류가 `type.name`을 안내하지 않는다 | 진단 | 01 · 03 · 04 · 08 · 09장 | 기록 인용 |
| S-11 | 바이트코드 덤프 `write_inst`(`src/bytecode.zig:235`)에 case가 없는 명령 21개(`fn_vm`, `const_32`, `imod`, `f2i` 등)의 피연산자와 `idiv`의 bits가 찍히지 않는다 | 진단(디버그 도구) | [04장](04-bytecode-gen.md) | 기록 인용 |
| S-12 | 코드 생성의 상수 배 비효율: 인라인 뒤의 mov 사슬, 다중 대입의 임시, `x - k` 즉치 명령 없음, `@destruct[str]`의 `add_i16 +0`, print 보간의 `copy_str` 두 번 | 성능(상수 배) | [04장](04-bytecode-gen.md) | 기록 인용 |

### 문서 · 잔재

코드의 동작은 맞고 문서 · 주석 · 죽은 코드가 어긋난 것이다. 모두 발견한 장의 확인을 옮겼다(기록 인용). "(0.5.10 뒤 고침)"으로 표시한 행은 이 판을 쓴 뒤 `docs/agent-guide.md` · `docs/docs.md`에서 고쳤다(`docs/releases/unreleased.md` "매뉴얼 · 에이전트 안내의 불일치 고침").

| 대상 | 어긋난 점 | 발견 장 |
| --- | --- | --- |
| `docs/agent-guide.md:83` | (0.5.10 뒤 고침) "Integer overflow wraps around." 0.5.0부터 panic이다 | 00 |
| `docs/agent-guide.md:195` | (0.5.10 뒤 고침) "A closure can only capture variables of type ^T or &T." 0.5.0부터 값 복사 캡처다 | 00 |
| `docs/docs.md:1355` | (0.5.10 뒤 고침) `.?`의 panic 문구를 'Option is empty.'로 적음. 실제는 'Expected active choice tag `1`, found `0`.' | 00 |
| `docs/docs.md` "Generic types" | (0.5.10 뒤 고침) `Any`를 generic 함수 매개변수에 쓴다고 하나 `fn show(x Any)` 호출은 'Expected type `Any`. Found `int`.' | 02 |
| `docs/docs.md:6357` | (0.5.10 뒤 고침) 컴파일 타임 정수가 "wraps at its width". 실제는 'Integer overflow.' 컴파일 오류 | 05 |
| `docs/docs.md` 키워드 목록 | (0.5.10 뒤 고침) `spawn` · `as` · `begin` · `const` · `fnsym`이 없다 | 01 |
| `docs/docs.md` Vectors 절 | (0.5.10 뒤 고침) `[N]T{...}`의 원소 수 불일치(O-16)를 말하지 않는다 | 07 |
| `docs/docs.md` "Denying raw pointers." | (0.5.10 뒤 고침) 표준 모듈 목록에 `retry`가 빠졌다 | 08 |
| `docs/docs.md` "Allowing modules." | (0.5.10 뒤 고침) main의 암묵적 `core`가 resolver에 들어온다는 것(S-8)이 없다 | 08 |
| `docs/docs.md` `retry` 예제 | (0.5.10 뒤 고침) `Policy.delay(0)`이 'Expected a retry of 1 or more' panic이라는 주의가 없다 | 07 |
| `docs/releases/0.5.7.md` "비트 연산 우선순위" | (0.5.10 뒤 고침) "0.5.2에서 시프트만 내리며". 실제는 0.5.3 | 11 |
| `docs/decisions/project_planned_features.md` | (0.5.10 뒤 고침) optional chaining이 Planned로 남음(0.5.3 구현). "스레드 끝의 순환 탐지"를 있는 것으로 서술(0.5.9의 F-43까지 껍데기였다) | 11 |
| `docs/decisions/project_error_sets.md` 44 · 122행 | (0.5.10 뒤 고침) Zig inferred error set이 재귀 · 함수 포인터에서 "anyerror로 물러난다"는 서술이 부정확하다 | 02 |
| `docs/decisions/project_embedding_module_allowlist.md` | (0.5.10 뒤 고침) `meta.load`를 "부를 수 없었다"는 기록이 낡았다(O-14) | 08 |
| `project_embedding_agent_loop.md` · `project_tars_agent_runtime_review.md` · tars-agent spec 08 | (0.5.10 뒤 고침) 기본 로더 모듈 14개. 0.5.10은 `retry`를 더해 15개(`src/compiler.zig:2434`) | 09 |
| tars-agent 문서 | (0.5.10 뒤 고침) 메모리 한도를 턴마다 `used + N`으로 다시 걸라는 안내가 없다(S-7) | 09 |
| `docs/history/embedding_cli.md` | (0.5.10 뒤 고침) C API 함수 수(O-13) | 10 |
| 소스: NaN-boxing 잔재 | (0.5.10 뒤 고침) `vm.h`의 매크로, `value.zig:40` 주석, 정의되지 않은 `isFloat`를 부르는 함수들, `runtime.zig:263`의 `c.c.curFiber`, `SAVE_STATE` | 05 |
| 소스: 죽은 코드 | (0.5.10 뒤 고침) parser의 deps 해시(`parser.zig:4507`), `BinaryExprOp.cast`, `BackendLLVM`의 `error.TODO`(`compiler.zig:1116`), `TokenType.mod_k`, sema가 만들지 않는 IR 코드 6개(`ret_expr` · `dumpBytecode` · `verbose` · `closure` · `vector` · `partial_vector`. F-61의 "죽은 코드 정리" 기록 뒤에 남은 것), 읽는 곳 없는 `Inst.temp_dst` 힌트 비트, 미구현 `CL_JIT` · `CL_LLVM`, 주석 처리된 `cl_run_ready_tasks`와 'Unreachable statement.' 검사(`sema_stmt.zig:359`) | 01 · 03 · 04 · 08 |
| 소스: 낡은 주석 | (0.5.10 뒤 고침) `bc_gen.zig:1847` "u8 indexed" · `:1717` "u8 register window"(`Reg`는 u16), `ir.zig` 8 ~ 25 · 810행(선형 배열, C 백엔드), `examples/libcyber/bind_module.c:7`의 없는 `inject_module.c` | 03 · 04 · 08 |

## 6. 새로 재현한 결함

이번 재판정에서 등록부에 없던 동작을 실행으로 확인한 것이다. 앞의 셋은 이 장이, 나머지는 다른 장이 찾았고 이 장에서 두 바이너리로 다시
돌렸다. 모두 저장소를 고치지 않았고 F 번호도 붙이지 않았다(번호는 등록부 관리자가 붙인다).

그 뒤 이 표는 살아 있는 등록부가 됐다. N-3부터는 작업 · 리뷰 중에 찾은 것을 날짜와 출처를 붙여 더하고, 고치면 내용 칸 앞의
괄호에 날짜와 방법을 적는다. F 번호는 더 붙이지 않는다.

현황(2026-12-22, `dbebf924` Debug 빌드로 열린 항목의 재현을 다시 돌림). N-1 ~ N-139 가운데 열린 것은 13개다
(같은 날 N-101 · N-102 · N-103, 그 리뷰가 찾은 N-129 ~ N-132, 이어서 N-57 · N-79 · N-64 · N-73을 닫고 N-133 · N-134를 등록, 그 둘도 닫고 리뷰가 찾은 N-135 ~ N-138을 등록).

- 메모리 안전: N-126(사용자 `@send`가 만든 자원의 소유, 설계)
- 평가 순서 · 조용한 오답: N-80(`str` 전역 `+`), N-81(`void` 인자), N-136(빌림을 돌려주는 인자가 받는 쪽을 바꿈), N-137(취소된 제자리 메서드의 값 유실)
- 한계 · 오탐: N-135(모듈 전역이 panic · 다음 eval 뒤 못 씀), N-138(사용자 `@index_addr` 자리의 제자리 호출), N-139(멈춤 중 호스트 중단 요청 유실)
- cancel 경로 누수: N-65 · N-69 · N-71 · N-81(취소 쪽), 그 밖의 누수 N-83(pinned 클로저의 함수 포인터 사본) · N-125(시작 안 된 `Thread`)
- 부분만 닫힌 것: N-56(버퍼를 나눈 `[]T` 사본, 남은 구멍은 행에), N-127 · N-128(컴파일러 한도, 남은 것은 행에)

이번 재실행에서 등록부가 열림으로 적었던 넷이 이미 닫혀 있었다: N-76(2026-12-16 N-87과 함께), N-78 · N-84(2026-12-20),
N-70(재현 안 됨, 고친 커밋 미확인). 재현 파일은 `docs/study/repro/`(N-78은 저장소 루트에서 돌린다).

| 가칭 | 내용 | 분류 | 뿌리 | macOS | Linux |
| --- | --- | --- | --- | --- | --- |
| N-1(O-3) | (2026-12-09 고침: 지역에 담은 빌림의 표시, `project_alias_exclusivity.md` "지역에 담은 빌림") `a := ^Array…; b := a; r := &a.*[0]` 뒤 `b.* <<` 반복, `r.*`가 해제된 버퍼를 읽음 | 건전성 구멍 · use-after-free | 런타임 exclusivity 기록이 문장 단위 | 쓰레기 값, 종료 0 | 쓰레기 값, 종료 0 |
| 06장 `17_alias_direct`(O-3) | 같은 구멍, 원소가 `str` | 같음 → 호스트 abort | 같음 | Zig 안전 검사 panic, 134 | 같음, 134 |
| N-2(O-2) | (2026-12-11 고침: `global_addr`, `project_spawn_globals.md`) spawn 스레드의 전역 순회와 main의 `<<`가 경쟁 | 건전성 구멍 · data race | 전역은 VM에 하나, sema가 spawn 경로의 전역 접근을 보지 않음 | OOB panic 또는 segfault(134) | OOB panic, segfault · `Aborted`, 가끔 정상 |
| F-273 확장(O-1) | (2026-12-11 고침: 같음) 관리 전역에 쓴 spawn 스레드의 future를 버리면 전역이 dangling, 다음 `print(g)`가 segfault | 건전성 구멍 · use-after-free | 스레드 힙 sweep | segfault 뒤 abort(134) | segfault(139) |
| O-14 | deny 셋을 켠 호스트에서 `meta.load('/etc/hosts')` | 보안(권한 우회) | deny가 구문 열거 | 읽힘, `Success` | 같음 |
| N-3(2026-12-07, `binary` 리뷰) | (2026-12-08 고침: `[&const]T`, `project_const_span.md`) `s := 'hello'; w(s.span())`에서 `fn w(d [&]byte): d[0] = 'J'`이 리터럴을 바꾼다(다음 `print('hello')`가 `Jello`, Map 키도 깨짐) | 건전성 구멍 · 불변 위반 | `str.span()`이 쓰기 가능한 `[&]byte`를 준다 | 실행 확인 | 미확인 |
| N-4(2026-12-07, `net` 대기 리뷰) | (2026-12-08 고침: `http_client.zig` `connectHost`) spawn 스레드 셋이 로컬 서버에 `http.get` 3000회씩 하면 가끔 'programmer bug caused syscall error: ISCONN'으로 abort | 외부(Zig std) | `Io/Threaded.zig` `posixConnect`가 `EINTR` 뒤 `connect`를 다시 불러 `EISCONN`을 `errnoBug`로 본다. `EINTR`의 출처는 미확인(감시 태스크 cancel을 없앤 뒤에도 남) | 3 ~ 4번 중 1번, 134 | 미확인 |
| N-5(2026-12-08, `#[runs_script]` 리뷰) | (2026-12-08 고침: `sema_call.instanceRunsScript`) 전역 `G []K`의 `G[0].sort()`에서 `K`의 `<`가 `G = {}`를 하면 segfault(Debug는 'Retaining untracked heap object'). `G[0].contains(...)`는 오답 | 건전성 구멍 · use-after-free | 템플릿 타입 인스턴스의 메서드(`List[T]` · `io.Scanner[T]`)를 스크립트를 돌리지 않는 호출로 본다(`sema_alias.callMayRunScript`). 타입 인자의 메서드를 부를 수 있다. 막으면 모든 `List[T]` 메서드에 기록이 붙는다 | 실행 확인 | 미확인 |
| N-6(2026-12-08, 같은 리뷰) | (2026-12-08 고침: `sema_alias.scopeReceiver`) `take(G.span())`에서 callee가 `G = {}`를 하면 use-after-free | 건전성 구멍 | `.span()` 결과의 빌림이 기록되지 않는다 | 실행 확인 | 미확인 |
| N-7(2026-12-08, `[&const]T` 리뷰) | (2026-12-08 고침: `_vec`을 먼저 선언하고 나중에 값을 넣음) span 리터럴을 지역에 담을 때 원소에 임시가 있으면(`y := [&]str{'a' + str(1)}`) 'Expected next IR local to be 1, got 2.' 컴파일 오류 | 컴파일러 결함(거절) | `semaInitLitTarget`이 `_vec`을 예약한 뒤 원소의 숨은 지역이 끼어듦 | 실행 확인 | 미확인 |
| N-8(같은 리뷰) | (2026-12-08 고침: 리터럴의 `_vec`을 임시 부모로 기록해 지역에 담으면 컴파일 오류) `H{c={11, 22, 33}}`(`c [&]int` 필드)의 리터럴 벡터가 문장 끝에 죽어 `h.c[0]`이 다른 값 | 건전성 구멍 · 댕글링 | 필드 초기화의 span 리터럴은 수명 연장이 없음 | 실행 확인 | 미확인 |
| N-9(2026-12-08, 매뉴얼 Spans 절 작성) | (2026-12-10 고침: `to_print_string`에 `Span` · `ConstSpan` 갈래, `str(s)`는 `str([]T)`처럼 오류로 둠) `print(nums.span())` · `print(s[1..])`가 원소(`{1, 2, 3}`)가 아니라 내부 필드 `[&]int{base=1, length=3}`를 찍는다. `base`는 첫 원소 값이라 주소처럼도 보이지 않는다. `[&const]T`도 같다(`print('ab'.span())`가 `[&const]byte{base=a, length=2}`). 보간 `'%{s}'`도 같고, `str(s)`는 'Can not convert `[&]int` to `str`.' 컴파일 오류 | 사용성 · 출력 불일치 | `Span` · `ConstSpan`에 `[]T` · `Array`처럼 원소를 찍는 `text`가 없어 기본 구조체 출력으로 떨어진다. 고칠 때 `str(s)`도 함께 본다 | 실행 확인 | 미확인 |
| N-10(2026-12-09, N-1 리뷰) | (2026-12-09 고침: `sema_expr.derefToOneRef`, 멤버 접근이 참조가 한 겹 남을 때까지 푼다) `hr := &h`(`h ^H`) 뒤 `r := &hr.xs[0]`이 컴파일러 panic 'attempt to use null value'(`bc_gen.zig` `genAddressOfField`) | 컴파일러 결함 | 필드 찾기는 모든 참조를 벗기지만(`getBaseType`) IR의 rec는 `&^H` 그대로라 `bc_gen`이 한 겹만 벗긴다. 읽기 · 대입 · `fn f(hr &^H)`도 같고, 메서드는 컴파일 오류 | 실행 확인(N-1 전 CLI도 같음) | 미확인 |
| N-11(2026-12-09, N-10 리뷰) | (2026-12-09 고침: `sema_alias.scopeReceiver`가 `^T` 인자를 `h.*`로) `fn (scope &H) first() -> scope &int` 뒤 `r := h.first()`(`h ^H`, 수신자를 스스로 빌림), `h2.xs = {9}`(같은 객체), `r.*`가 쓰레기 값을 읽고 종료 0. `hr.first()`(`hr &^H`)도 같다 | 건전성 구멍 · use-after-free | `scope` 메서드의 암묵 빌림 수신자가 N-1 실행 시간 표시를 받지 않는다. `h.*.first()`는 panic한다 | 실행 확인 | 미확인 |
| N-12(같은 리뷰) | (2026-12-09 고침: 호출자가 `&^T` 인자의 대상 `h.*`도 표시, `scope` 함수는 그보다 깊은 `^` 너머를 돌려주면 컴파일 오류 `sema_alias.checkReturnHops`) `fn pick2(scope hr &^H) -> scope &int: return &hr.xs[0]` 뒤 `q := pick2(&h); h2.xs = {3}; q.*`가 쓰레기 값 | 건전성 구멍 · use-after-free | 호출자 쪽 자리 `&h`가 포인터를 지나지 않아 anchor가 없다(포인터 뒤 자리는 callee 안에서만 보임) | 실행 확인 | 미확인 |
| N-13(같은 리뷰) | (2026-12-09 고침: `genAddressOf2`의 `unwrap_nz` 갈래, 옵션 자리 주소 뒤 none 검사. `anchorOf`도 `.?`를 지나 옵션 자리를 표시) `nx := &n.next.?`(`next ?^N`)가 'TODO: unwrap_nz' 컴파일 오류 | 컴파일러 결함(거절) | `bc_gen.genAddressOf2`에 `unwrap_nz` 갈래 없음 | 실행 확인 | 미확인 |
| N-17(2026-12-09, N-13 작업) | (2026-12-09 고침: `scopeReceiver` · `markCallArgs` · `collectPlaces`가 `bitcast` 안의 `^`를 본다) `^M` 값을 `&M` 매개변수에 넘기면(`usem(m)`, `r := first(m)`) 암묵 변환(`bitcast`) 때문에 호출 동안 · 지역이 담은 동안 표시가 없어, 다른 이름으로 바꾼 뒤 해제된 `str`을 읽었다. 명시 `usem(&m.*)`은 panic했다 | 건전성 구멍 · use-after-free | 표시 코드가 인자 타입이 포인터인지만 보고 변환 IR을 몰랐다 | 실행 확인 | 같음(기존) |
| N-18(2026-12-09, N-13 리뷰) | (2026-12-10 고침: `sema_alias.wrappedPlaces`가 값 인자 안 `&p` · `^` 변환 · `scope` 호출을 호출 동안 표시, 앞선 호출 뒤 `^`를 읽어야 하면 · 갈래 식 값 인자는 컴파일 오류) 빌림을 감싼 값을 값 매개변수로 넘기면(`usew(W{p=&m.*})`, `n ?&M`에 `usem(&m.*)`) 호출 동안 표시가 없어, 호출 안에서 전역으로 바꾼 뒤 해제된 `str`을 읽는다(재현 `scratchpad/review13/f2.cy` · `f2b.cy` · `f3.cy`) | 건전성 구멍 · use-after-free | `sema_alias.markCallArgs`의 값 매개변수 갈래가 `scopeReceiver`만 보고 구조체 · 옵션 안 빌림(`collectPlaces`)을 보지 않는다 | 실행 확인 | 같음(기존) |
| N-19(2026-12-10, N-18 리뷰) | (2026-12-10 고침: `sema_alias.tempFieldSlot`이 리터럴 필드 값을 표시, `^`→`&` 변환이 호출 결과를 문장 동안 숨은 지역에 담음, `clearWrapped`. `seq3`은 N-16 규칙대로라 오탐 아님, 결정 문서 끝 절) N-18 뒤 남은 꼴. 임시 값의 필드를 빌림 인자로(`usem(W{p=&m.*}.p)`, `n &M`): 표시가 없어 해제된 `str`을 읽는다(재현 `scratchpad/n18/rev/fieldtemp.cy`). 호출이 돌려준 `^M`을 `&M`으로 변환(`rdm(getg())`, `var r &M = getg()`, `W{p=getg()}`)하면 'Reference cycle: 3 heap objects are still alive' 누수(`leak2` · `leak5` · `leak6`). 오탐: `r := pick(W{p=&m.*})`(`scope w W`)가 '... a later call or change of this statement ...'(`pickkeep`), `usex(X{p=&&m.*}, rd(W{p=&m.*}))`가 뒤 인자 오류(`seq3`), 최상위 꼴은 통과 | 건전성 구멍 · 누수 · 오탐 | 빌림 갈래는 `address_of` · 포인터 · `scope` 호출만 본다. 변환 `bitcast`가 호출 결과 `^`의 소유를 놓친다. `noteCallOfCreated`는 최상위 `address_of` · 호출 · 지역 인자만 `later`를 지운다 | 실행 확인 | 같음(기존) |
| N-20(2026-12-10, N-19 리뷰) | (2026-12-10 고침: `sema_alias.tempSlot` · `lentTempSlot`이 인덱스 · 옵션 풀기 · 수신자 · 빌림 필드 너머 자리를 따라 리터럴의 빌림을 표시, `scopeValueBase`, 갈래 값 필드는 `rootLocal` + `checkBranchArg` 오류, `scope` 매개변수 인자는 마지막 홉 참조도 표시(`markArg`, 결과를 담지 않아도 panic하는 보수적 규칙). 결정 문서 끝 절) 리터럴 너머 빌림의 남은 꼴, 표시 없음(해제된 `str` 읽기, 'integer does not fit' abort): `usem(O{o=&m.*}.o.?)`(옵션 필드 `.?`), `W{p=&m.*}.wfirst()`(리터럴이 `&W` 수신자), `uses(&W{p=&m.*}.p.xs)` · `&W{..}.p.xs[0]`(리터럴 빌림 필드를 지나는 `&p`), `usem([1]W{W{p=&m.*}}[0].p)`(벡터 리터럴 인덱스), `usem((if (c) W{..} else W{..}).p)`(갈래 값의 필드, `checkBranchArg`가 `.field` 안을 안 봄), `uss(VS{..}.sp[..])`. 또 `scope` 호출 중 참조를 바꾸면 돌려준 빌림이 댕글링(`r := idswap(&h.m.*)`에서 callee가 `GH.m = ...`, `r := pickswap(W{p=&h.m.*})`): 호출 동안 `_ref`가 옛 대상을 문장 끝까지만 잡고 `keptPlaces`가 새 대상을 표시 | 건전성 구멍 | `tempFieldSlot`은 `.field` 인자만, `anchorOf`는 빌림 너머에서 멈춤 | 실행 확인(재현 `scratchpad/review/c5` · `c8` · `c13` ~ `c16` · `g11` · `f1` · `d11`) | 같음(기존) |
| N-21(2026-12-11, O-17 리뷰) | (2026-12-11 고침: sema 중첩 256단 · 파서 1000단 컴파일 오류, 블록 깊이 u14, 실행 파일 메인 스택 64 MiB. `project_compiler_limits.md`) `x := 1 + 1 + ... + 3`(`+` 300개 이상, 한 줄)이 출력 없이 segfault(종료 139). 200 · 250개는 정상. 변경 전 빌드도 같음 | 호스트 crash(컴파일러) | sema의 식 재귀가 네이티브 스택을 넘김(Debug 프레임이 큼). 체인 뒤 파스 오류는 정상 보고, 호출하지 않는 함수 안 체인도 139, `const` 초기값 경로는 통과. 괄호 400겹도 sema에서, 3000겹은 parser에서도 넘침 | Debug 실행 확인(재현 `scratchpad/n2/review5/p*`) | 미확인 |
| N-22(2026-12-11, N-21 리뷰) | (2026-12-11 고침: cte의 `.ref`가 자식을 한 번 평가하고 그 값으로 `Ref`를 펼친다. Debug `^` 16개 17 s → 1.1 s(빈 스크립트와 같음), 200개 1.4 s(빈 스크립트보다 0.3 s). `[]`는 겹마다 약 35 ms로 선형이고 별칭으로 따로 만든 100개도 같아 중첩 병리가 아니라 `Slice` 인스턴스 비용) `fn f(a ^^^...int)`의 컴파일 시간이 `^` 개수에 지수(Debug 14개 5 s · 16개 17 s · 18개 63 s, ReleaseSafe 24개 3.7 s, 30개 60 s 넘음). `[]` 990겹 타입도 Debug 40 s 넘음. `cyber fmt`는 즉시 끝나 sema 쪽 | 성능 병리(컴파일 시간) | `cte.evalExprNoCheck`의 `.ref` 갈래가 `^` 뒤를 `eval`로 검사한 뒤 `expand_template_ast`에 AST를 넘겨 다시 평가해 겹마다 두 배(투기적 재분석 계통 O) | Debug · ReleaseSafe 실행 확인(재현 `scratchpad/n21/review/pt18.cy`) | 미확인 |
| N-23(2026-12-11, N-22 리뷰) | (2026-12-11 고침: `cte.evalTypeOperand`가 `^T` · `!T` · `E!T`의 피연산자에도 `builtinTypeOverFunc`를 적용. `!float` · `error!float`도 같은 결함이었다) `fn float()`가 있는 모듈에서 `?float` · `[]float` · `&float`는 내장 타입으로 풀리지만 `^float`만 'Expected child type. Cannot lift values during const evaluation.' | 컴파일러 결함(거절) | cte `.ref`가 자식을 `eval`(initInfer)로 평가해 `builtinTypeOverFunc` 보정을 받지 못한다(다른 접두는 `resolveTemplateArgs` 경로) | 실행 확인(재현 `scratchpad/n22/review/s2.cy`) | 미확인 |
| N-24(2026-12-11, N-22 리뷰) | (2026-12-11 고침: 값 타입 65535바이트 `sema_type.checkValueSize`, 함수 프레임 65535슬롯 `bc_emit.reserve_reg_at` 컴파일 오류. 같은 계통으로 `[9000]int`의 `^` 승격 `gen_lift`, `[70000]int` 지역, 큰 지역 여럿의 'integer overflow'도 panic이었다. 리뷰가 찾은 조용한 오답: 32768바이트 이상 오프셋 필드의 주소가 `add_i16` 부호 확장으로 레코드 앞을 가리켰다(`const_64` + `add`로 고침). bc_gen 오류의 파일 첫 줄 trace 제거, 임시 값은 현재 식 위치. `project_compiler_limits.md`) `fn f(a [2][2]...int)` 16겹(값 512 KiB)이 `bc_emit.reserve_reg`(`bc_gen.zig:2954`)의 'integer does not fit in destination type'로 호스트 panic. 12겹은 정상 | 호스트 crash(컴파일러) | 값 하나의 레지스터 슬롯 수에 한계 검사가 없다(`project_compiler_limits.md` 표에 없음) | Debug 실행 확인(재현 `scratchpad/n22/review/arr.cy`) | 미확인 |
| N-25(2026-12-11, N-23 리뷰) | (2026-12-11 고침: `deriveCtExprType2`가 해석된 함수 심볼을 `funcsym` 타입으로 바꾸던 갈래를 지워 언제나 'Can not derive type from `foo`. Found `func`.', `builtinTypeOverFunc`가 괄호를 지난다. panic은 괄호와 무관하게 `fn g(x foo)`로도 났다) `fn float()`가 있는 모듈에서 `fn g(x (float))`(괄호로 감싼 매개변수 타입)가 컴파일러 panic 'TODO: .func_sym size'(`genChunkInner`). `^(float)` · `?(float)` · `[](float)` · `!(float)`는 함수로 풀려 컴파일 오류 | 호스트 crash(컴파일러) · 거절 | `builtinTypeOverFunc`가 `.ident`만 보고 괄호 식을 지나지 않으며, 맨 괄호 타입은 함수 심볼을 타입으로 받아 bc_gen까지 간다 | 실행 확인(재현 `scratchpad/n23/review/`) | 미확인 |
| N-26(같은 리뷰) | (2026-12-11 고침: 원인은 `sema_expr.symbol2`가 문구 자리에 'AmbiguousSymbol'을 넣은 것. 오버로드된 이름 값은 대상 함수 타입에 맞는 오버로드 하나를 고르고(`overloadForTarget`), 아니면 이름 · 개수 · 대안을 적은 오류) `fn float()`를 오버로드한 모듈의 값 자리 `w := !float`이 문구 없이 'CompileError: AmbiguousSymbol' | 진단(문구 없음) | sema 경로가 `AmbiguousSymbol`을 보고하지 않고 그대로 올림 | 실행 확인 | 미확인 |
| N-27(2026-12-11, N-25 리뷰) | (2026-12-11 고침: `fnsym`은 타입 자리 · 식 어디서나 `parseFuncSymType`. 곁에 함수 매개변수 · 반환 타입의 `fnsym`(별칭 포함)이 'TODO: .func_sym size' panic이던 것을 `sema_type.evalTypeInferMode`의 오류로, 문서 예제의 빠진 `struct:` · 널 포인터도 고침. Fable 리뷰 반영: 람다 매개변수 · 반환, 벡터 원소 · 결과 · case payload의 크기 없는 타입 `sema_type.requireSize`. 남김: 함수 타입 안 `fn(Fn1) -> int`은 통과, `!Fn1` 오류 위치가 core 안, 함수 템플릿 `fn k[T Any, const F fnsym(T) -> T]`의 앞선 매개변수를 못 찾음) `docs/docs.md`의 예 `type IntMap[K Any, const HASH fnsym(K)->int]`가 'ParseError: Expected type specifier.'(0.5.10도 같음). 별칭 `type Fn1 = fnsym(int) -> int`를 거치면 동작 | 파서 결함 · 문서 불일치 | const 템플릿 매개변수 타입 자리에서 인라인 `fnsym(...)`을 파싱하지 않음 | 실행 확인(재현 `scratchpad/n25/review/c1.cy`) | 같음 |
| N-28(2026-12-11, N-26 리뷰) | (2026-12-13 고침: `cte.evalExpr2`가 함수 타입 대상(`fnsym` 포함)이면 `sema_expr.overloadForTarget`으로 고름) `const FN fnsym(int) -> int` 템플릿 매개변수에 오버로드된 이름을 주면(`Foo[twice]`) 'Unsupported conversion to compile-time value: func'. 단일 함수 `Foo[one]`은 동작 | 진단 · 기능 결손 | 템플릿 인자는 `prefer_ct_sym` 경로라 오버로드 묶음을 그대로 cte에 넘긴다. 매개변수 서명으로 고르는 `overloadForTarget` 규칙이 없다 | 실행 확인(재현 `scratchpad/n23/x1.cy`) | 같음 |
| N-29(같은 리뷰) | (2026-12-13 고침: 함수 이름의 `&` · `&&`는 모두 'Cannot borrow the function `one`. A function is already a value: `f := one`.'. 인자로 넘긴 `&one`의 `sema_alias.tempSlot` panic도 없어짐) 함수 이름을 빌리면 오버로드 여부에 따라 문구가 다르고 안내가 없다: `&twice`(오버로드)는 'Expected value expression. Found a compile-time symbol.', `&one`은 'Cannot borrow a temporary value.'. `f := one`으로 쓰라는 안내가 기대 | 진단 | `&`의 피연산자 경로가 함수 심볼을 따로 다루지 않는다 | 실행 확인(재현 `scratchpad/n23/x2.cy` · `x3.cy`) | 같음 |
| N-30(2026-12-11, O-20 리뷰) | (2026-12-11 고침: 컴파일러 힙의 allocator를 `Compiler.eval_account`로 감싸 `Heap.reserve`가 컴파일 하나에 늘어난 살아 있는 바이트 256 MiB · 할당 누계 4 GiB에서 끊고, 가장 안쪽 cte 식이 'Compile-time evaluation uses too much memory. ...' · 'Compile-time evaluation allocates too much memory. ...' 컴파일 오류로 바꾼다(`cte.reportEvalMemory`). 결정 `project_compiler_limits.md`. behavior `meta/ct_eval_memory_error` · `meta/ct_eval_alloc_error`) 컴파일 타임 평가의 메모리에 상한이 없다: `s = s + s`를 31번 되풀이하는 `const S = dbl(31)`이 RSS 7.4 GB를 쓰고 `heap.zig:916`의 `@intCast` panic 'integer does not fit in destination type'로 호스트 abort(`cte.zig` `init_astr` 경유). `dbl(34)`는 36초 | 자원 제한 부재 · 호스트 crash(컴파일러) | O-20의 단계 한도는 반복 · 호출 수만 세고 값의 크기는 보지 않는다. VM은 메모리 한도가 있지만 cte 값은 그 밖이다 | Debug 실행 확인(재현 `scratchpad/review/a2.cy`) | 미확인 |
| N-31(2026-12-11, O-20 보안 리뷰 · Fable 리뷰) | (2026-12-12 남은 두 꼴 고침: 템플릿 후보가 섞인 집합도 기억, lambda는 노드 · 서명 사슬로 식별(`bodyId`), 맞은 단계도 기억. 템플릿 꼴 30겹 1.4초, lambda 꼴 12겹 1.9초. 남김: 후보마다 다른 매개변수 타입을 받는 추론 lambda의 겹침, 7겹 8.6초) (2026-12-11 고침: 안쪽 호출이 고른 오버로드를 가장 바깥 매칭 동안 `Chunk.overload_picked`에 기억하고 그 하나만 다시 맞춘다. 14겹 12초 → 0.6초. 결정 `project_overload_exact_match.md`. 남김: 템플릿 후보가 섞인 집합(14겹 8초), 오버로드 호출의 lambda 인자 안 중첩(6겹 15.7초)) 겹친 오버로드 호출의 분석이 깊이에 지수다: 후보 셋인 `foo`의 `print(foo(foo(...foo(1)...)))`가 Debug에서 10겹 1.6초, 13겹 5초, 14겹 12초(겹마다 약 2.4배). ct 평가가 없어도 그렇다 | 자원 제한 부재 · 컴파일러 정지(DoS) | 모호성 프로브(`checkAmbiguousCallArgs`)가 인자를 미리 분석하고, 본 매칭(`tryRtOverload`)이 후보마다 인자를 다시 분석한다. 안쪽 호출도 같은 일을 하므로 겹마다 곱해진다. ct 단계는 `ct_eval_work`(4000000)가 묶지만 분석 횟수는 묶이지 않는다 | Debug 실행 확인 | 미확인 |
| N-32(2026-12-11, N-31 작업) | (2026-12-11 고침: 정확 단계에서 문자열 리터럴은 정수 · raw 매개변수에 정확 일치가 아니고(`literal_fits_exact`, 정수 리터럴의 거울), 변환 단계 · 모호성 프로브에서 리터럴을 rune으로 받을 후보(`?T` · `!T` 안 포함, `takesRuneLiteral`)를 뒤로 미룬다. `interchangeableSigs`가 `int` 대 `?str`도 면제. 곁에 `regex.Captures['y']` panic 고침. 남김: 괄호 리터럴, 컴파일 타임 호출, 템플릿 후보가 섞인 집합) 한 글자 문자열 리터럴 인자에서 `int` · `str` 오버로드가 선언 순서로 갈린다: `fn foo(a int)`를 먼저 선언하면 `foo('a')`가 `int` 판(rune 97), `str`을 먼저 선언하면 `str` 판. 매뉴얼("Function overloading")은 '한 글자 리터럴은 먼저 문자열'이라 `v['n']`이 `str` 키를 고른다고 적었다 | 매뉴얼 불일치 · 선언 순서 의존 | 정확 단계가 리터럴을 rune으로도 정확히 맞는다고 보는 듯하다. 모호성 검사는 이 쌍을 `interchangeableSigs`로 면제하므로 오류도 없다 | Debug 실행 확인(변경 전 바이너리도 같음) | 미확인 |
| N-33(2026-12-12, N-30 작업) | (2026-12-12 고침: `cte.evalCallExpr`의 메서드 호출이 `.ct_var` 수신자를 빌려 넘긴다(인자는 callee로 복사되고 `&self`는 지역을 바꾼다). 매개변수는 대입될 때 변수로 올리고(`funcParamSlot`) 메서드 수신자일 때 슬롯을 빌린다. `str` · `&str` 수신자는 `EvalStr`에 있는 메서드(`len` · `@index`)를 그쪽으로 부르고(`strRecvForCt`, `s[1]`도), 컴파일 타임 본문이 없는 함수는 'Inline eval: `str.upper` can not run at compile time.'. Fable 리뷰 반영: 대입 우변이 캡처를 선언해 `ct_params`가 재해시되면 슬롯 포인터가 해제된 메모리를 가리키던 것(지역에도 있던 결함)도 고침. 남김: 대입 타입 오류의 우변 누수(N-35와 같은 경로), `str` 매개변수의 `==`는 'Unsupported str.', 필드 대입 'Unsupported accessExpr.', `str`의 다른 메서드(`upper` 등)는 컴파일 타임에 못 부른다, `s.len(1)` 오류 문구에 `EvalStr`가 보인다, `type` · `fnsym` 매개변수는 `ct_var` 경로 여럿이 'TODO ct_var'라 변수로 올리지 않는다) 컴파일 타임 함수의 지역 `str`에 메서드를 부르면 'Unsupported ct_var': `t := ''`, `t = s + s` 뒤 `return t.len()`이 `const N = churn(3)`에서 컴파일 오류. 변경 전 바이너리도 같다 | 기능 결손(거절) | cte의 메서드 호출 경로가 지역 변수(`ct_var`) 수신자를 다루지 않는 듯하다. 미분석 | 실행 확인(재현 `scratchpad/n30/d1.cy`) | 미확인 |
| N-34(2026-12-12, O-21 리뷰) | (2026-12-12 고침: cte가 choice case 호출을 직접 만들고(`cte.callSymCt`, `heap.newChoice`), `copyValueTo` · `ct_inline.value`에 choice 갈래, `isConstExpandable` · `isConstEligible`이 choice · option을 받는다. `cunion` 상수와 변수 너머 호출은 컴파일 오류. 남김: ct 비교 `A == Shape.mid(7)`은 'Unsupported Shape.', `.mid(8)` 점 추론 미지원, 타입보다 앞선 상수의 선언 순서) choice 값의 `const`가 컴파일러 panic: `const CM = Shape.mid(7)`은 'access of union field 'ct_value' while field 'value' is active'(`src/cte.zig:802`), choice 필드를 가진 struct `const CO = Outer{tag=1, s=Shape.none}`은 'Unsupported: Shape .choice'. 변경 전 바이너리도 같다 | 컴파일러 결함(panic · 거절) | cte의 choice 값 표현이 struct · option 경로를 따르지 않는 듯하다. 미분석 | 실행 확인(재현 `scratchpad/o21/n34.cy`) | 미확인 |
| N-35(2026-12-12, N-34 작업) | (2026-12-12 고침: `cte.evalFitTarget`의 옵션 갈래가 자식 타입으로 재귀 fit한 값을 `newSome`으로 감싼다. `evalExpr2`의 타입 오류 경로 · trait 오류 경로가 `res_val`을 해제하고, `.ct_var` 결과의 복사본도 해제한다. Fable 리뷰가 찾은 오버로드 회귀(`?str` 판이 `str` 판을 가로챔)는 컴파일 타임 호출의 정확 단계(`ct_exact_arg`: 인자를 옵션으로 감싸지 않음, 문자열 리터럴은 rune 아님)와 런타임 정확 단계의 '옵션 아닌 const를 `?T`에' 거절로 막았다. 재리뷰 반영: 정확 단계 표시가 고른 후보의 본문 평가로 새던 것, 컴파일 타임 일반 단계의 rune 라운드, 후보를 순서대로 resolve(뒤 후보 서명이 그 상수를 쓸 때의 순환), 맞지 않은 후보의 step 되돌림. 남김: `??str` · `?str` 둘 다 감쌀 때는 선언 순서, `const A ?float = 3`은 여전히 'Expected type `?float`. Found `int`.') 컴파일 타임 값에서 문자열 리터럴이 `?str` 자리에 맞지 않는다: `type P: s ?str` 뒤 `const X = P{s='o'}`(choice payload `Shape.opt('o')`도)가 'Expected type `?str`. Found `EvalStr`.' 컴파일 오류이고, 그 오류 경로에서 리터럴 1바이트가 샌다(`leaked`). 변경 전 바이너리도 같다 | 기능 결손(거절) · 누수 | `cte.evalCheck`가 `EvalStr`을 옵션으로 감싸는 변환(`evalFitTarget`)을 거치지 않는 듯하다. 미분석 | 실행 확인(재현 `scratchpad/n34/d.cy`) | 미확인 |
| N-36(2026-12-12, N-33 리뷰) | (2026-12-12 고침: `scope` 수신자 메서드(오버로드 중 하나라도)를 부른 임시 수신자는 호출 뒤 바로 해제하지 않고 `Compiler.ct_temps`에 두었다가 그 문장이 끝날 때(`cte.evalStmts`), 문장 밖이면 컴파일이 끝날 때 해제한다. 필드 · 메서드 · 인자 · `.*` · 반복문 안에서 런타임과 같다. Fable 리뷰 반영: `scope` 연산자 메서드의 왼쪽(`(mk(5) + 1).x`)과 `scope` `@index`의 수신자(`W{p=mk(5)}[0].x`)도 같은 결함이었다. behavior `meta/ct_scope_temp_recv`) 컴파일 타임에 임시 수신자의 메서드가 돌려준 빌림이 해제된 값을 가리킨다: `fn (scope &P) me() -> scope &P` 뒤 `P{x=5, s='abc'}.me().x`가 컴파일 타임에 0, 런타임에 5다. 변경 전 바이너리도 같다 | 컴파일 타임 · 런타임 결과 불일치(해제 후 사용) | `cte.evalCallExpr`의 `.value` 수신자는 호출 뒤 `defer deinitExpr`로 해제되는데, 결과 빌림이 그 임시를 가리킨다. 미분석 | 실행 확인(재현 `scratchpad/n33/review/e1.cy`) | 미확인 |
| N-37(2026-12-12, N-33 리뷰) | (2026-12-12 고침: `sema_func.matchPreArgCt`의 수신자 갈래가 맞지 않으면 `out_match = false` 뒤 함수 끝으로 흘러 `true`와 정의되지 않은 값을 돌려줬다. 이제 바로 돌아가고, `&&T` 매개변수는 `&T`처럼 box 포인터를 받는다. `heap_value`의 복사 · 해제와 cte 필드 접근이 `.ex_borrow`를 `.borrow`처럼 다룬다. Fable 리뷰 반영: 필드 · 원소 수신자는 그 자리를 빌린다(`evalRecvPlace`, 복사본을 바꿔 ct 1 · 런타임 9이던 것), `const` 초기식의 상수 수신자에 `&&` 메서드는 런타임 문구로 오류(`checkExBorrowConstRecv`), `&&T → &T` · `&T → T` 수신자 강등. 재리뷰 반영: place 여부를 인덱스 평가 없이 먼저 판정(`placeType`, `a[c.inc()].x.fmt()`가 `inc`를 두 번 부르던 것), 모듈 한정 상수(`m.K.bump()`)와 괄호 수신자 문구, `copyValueTo`의 borrow 필드 panic. 남김: 필드 대입 `self.x = n`('Unsupported accessExpr.'), 박스가 아닌 값(enum)의 `&` 수신자, 최상위 `const`의 ct 오버로드는 모호성 검사가 없다(`fn (P) dup()` · `fn (&&P) dup()`에서 먼저 선언된 쪽)) `&&self` 메서드를 컴파일 타임에 부르면 컴파일러 panic: `fn (&&P) reset()`의 `P{...}.reset()`(지역 수신자도)이 `heap_value.zig:220`에서 'Unsupported: ExBorrow .ex_borrow'. managed 필드가 있는 타입은 `&P`로 `self.* =`를 못 쓰므로 그런 지역을 메서드로 바꾸는 길이 모두 막힌다. 변경 전 바이너리도 같다 | 컴파일러 결함(panic) | 컴파일 타임 값 복사가 `ExBorrow` 타입을 다루지 않는다. 미분석 | 실행 확인(재현 `scratchpad/n33/review/c1.cy` · `b1.cy`) | 미확인 |
| N-38(2026-12-12, N-37 리뷰) | (2026-12-12 고침: 왼쪽 피연산자 · 리터럴 원소 · 범위 시작의 자리 읽기를 뒤 피연산자에 그 자리를 바꿀 수 있는 호출이 있을 때 숨은 지역 `_seq`로 먼저 읽는다(`sema_move.seqSettle` · `seqMayChange`). 지역 `n + inc(&n)`, 다른 지역이 쥔 빌림, 빌림 뒤 `p.*` · `self.x`, `[]int{n, inc(&n)}`, `for` 범위 시작, `with Ops` newtype도 같은 결함이었다. 남김: 복합 대입 좌변의 지역 키 `xs[i] += inc(&i)`. `project_eval_order.md`) 런타임의 이항 식이 왼쪽 필드 읽기를 오른쪽 `&&self` 호출 뒤에 한다: `k.x + k.bump()`(`bump`가 `x`를 1 올림)가 런타임 8, 컴파일 타임 7이다. `a := k.x` 뒤 `a + k.bump()`는 런타임도 7 | 평가 순서 불일치 | 왼쪽 필드 접근이 값으로 읽히지 않고 자리(place)로 남아 오른쪽 호출 뒤에 읽히는 듯하다. 미분석 | 실행 확인(재현 `scratchpad/n37/review2/b1.cy`) | 미확인 |
| N-39(2026-12-12, N-38 작업) | (2026-12-12 고침, 사용자 결정 "배타성 오류": 바깥 호출의 수신자 · 앞 인자가 빌린 자리를 뒤 인자 안에서 `&&`로 빌리면 컴파일 오류(`sema_borrow.checkOuterHeld`, `self`를 거친 빌림 포함). 읽기만 하는 안쪽 호출, 다른 필드, `&&self` 수신자, 인덱스 대입 · 원소 수신자는 허용. Fable 리뷰 반영. `project_eval_order.md`) 메서드 수신자는 인자가 빌림으로 바꾼 값을 본다: `v.add(mutv(&v))`(`&self` 수신자)가 8, `st + put(&&st)`(`str`의 `` `+` ``는 `&self` 연산자 메서드)가 `'zzb'`다. 수신자의 공유 빌림이 대기하는 동안 같은 지역의 `&&` 빌림을 인자로 넘기는 것도 오류가 아니다 | 별칭 배타성 · 평가 순서 | 수신자는 `address_of`로 넘어가 호출 시점에 읽힌다. 값 피연산자처럼 미리 읽을지(연산자 메서드만이라도), 배타성 오류로 막을지 정할 것 | 실행 확인 | 미확인 |
| N-40(2026-12-12, N-36 작업) | (2026-12-12 고침: cte의 `&` · `&&`가 대상이 빌림 타입이거나 피연산자가 지역 · 매개변수 · 리터럴 · 자리면 빌림 값(`evalBorrowValue`), 임시 값은 `Compiler.ct_temps`의 따로 할당한 칸에 문장 끝까지. span 리터럴은 임시 벡터를 빌리고(`initSpanLit`), span 인덱싱은 cte가 직접(`ctSpanElemPtr`). 상수의 `&&K`는 런타임 문구로 오류) 컴파일 타임 함수 본문에서 `&` 붙인 임시 구조체를 인자로 주면 'Expected type `Any`. Found `P`.'다: `fn id(scope p &P) -> scope &P` 뒤 `const B = g1()`의 `return id(&P{x=3, s='abc'}).x`. 런타임은 3. 임시 리스트 리터럴 인자(`first({4, 5})`)는 'Unsupported compile-time expression: `init_lit`' | 진단 · 기능 결손 | cte의 `&` 피연산자가 임시 값을 빌리지 못한다. 미분석 | 실행 확인(변경 전 바이너리도 같음) | 미확인 |
| N-41(2026-12-12, N-40 보안 리뷰) | (2026-12-13 고침: cte의 `.deref` 읽기 · 대입, `@index_addr` 결과, `Ptr[RawBuffer]` 인덱싱이 `ctRefBytes`를 거친다. `Ptr`은 컴파일 타임 host 함수(`EvalBuffer.@index_addr`)가 만든 것만 읽고 나머지는 'Cannot dereference `Ptr[int]` at compile time.', null도 오류. `&T` · `&&T` 메서드의 `Ptr` 수신자(`sema_func.matchPreArgCt`)도 같은 오류. 컴파일 타임 본문이 `deny_raw_ptrs` 검사를 건너뛰던 것도 `cte.evalExpr2`가 검사. 곁에 `Ptr + 음수`의 `@intCast` panic) 컴파일 타임 평가가 정수로 만든 `Ptr[T]`를 역참조하면 컴파일러가 segfault한다: `p := as[Ptr[int]] 4096` 뒤 `return p.*`를 `const A = peek()`로 부르면 'Segmentation fault at address 0x1000'. 런타임은 그 프로그램의 메모리지만 컴파일 타임은 컴파일러(임베딩 호스트) 메모리다 | 메모리 안전 · 컴파일러 정지 | cte의 `.deref`가 포인터 값을 그대로 읽는다. 컴파일러가 만든 할당인지 확인하지 않는다 | 실행 확인(N-40 전 바이너리도 같음, 재현 `scratchpad/n40/s5.cy`) | 미확인 |
| N-42(2026-12-13, N-16 리뷰) | (2026-12-13 고침: 빌림 검사기 전파에 깊은 비트 `Local.borrow_deep` · `BorrowOwner.deep`, `sema_alias.valueDeep`. 재현 18개 모두 컴파일 오류, 재대입 오탐도 닫힘. `alias_deep_locals` · `AliasHold.deep` 걷어냄. `project_alias_exclusivity.md` 끝 절) `scope` 함수가 다른 `^` 너머 빌림을 지역 흐름을 거쳐 돌려준다(재현 `/private/tmp/claude-501/s/537490130627/scratchpad/review/`). 갈래 값(`return if (c) x else &hr.xs[0]`, `switch` 식 캡처), `o ?else &hr.xs[0]` · `o !else ...` 기본값, 빌림의 빌림(`pp := &r; return pp.*`, `bb := &b; return bb.p`), 변환 옵션(`o := ?&str(x); return o.?`), 다중 대입 복사(`y, k := r, 1`), 벡터 리터럴 원소(`[2]&str{&hr.next.?.xs[0], ...}[0]`). 오탐(안전 쪽): 재대입한 지역(`y = &hr.xs[0]`)도 깊은 표시가 남는다 | 건전성 구멍 · use-after-free | `deepRef`가 꼴별 대조라 지역 흐름을 다 따라가지 못한다. 후보: 빌림 검사기의 loan · owner 전파에 "다른 `^`를 지남" 비트를 얹는다 | 'Retaining untracked heap object', 134 | 같음 |
| N-43(2026-12-13, N-16 리뷰) | (2026-12-13 일부 고침: 숨은 `_temp`가 담은 `scope` 호출을 `Chunk.alias_temp_src`로 되짚고, `?T(...)` 변환 · 옵션 리터럴 안을 본다. 리뷰 재현 `scratchpad/review43/`. 2026-12-13 세션 1 고침: 갈래 값 안의 `&hh.items()[0]`, `&hh.fst().*` · `&hh.efst().name`, `hh.elems()[0].tags.span()`, 값 타입 전역 `&G.items()[0]` · `?&str(G.fst())`, 전역 리스트를 빌린 갈래 값 · 구조체 리터럴을 지역에 담기, `if` · `while` 조건 오탐. `project_alias_exclusivity.md` 끝 절. 남음: trait span `for`, N-47 · N-48) 호출 결과 span의 원소 빌림을 지역에 담음(`r := &hh.items()[0]`, `hh ^H3`, trait 객체 `&d.items()[0]`도), trait 메서드가 돌려준 span의 `for`(`for d.items() \|x\|`, 루프 표시 없음), 변환 옵션에 담은 trait 결과(`o := ?&str(d.fst())`) | 건전성 구멍 · use-after-free | 원소 주소가 숨은 지역을 거쳐 `collectPlaces`가 호출을 보지 못한다. trait 호출은 대상 크기를 모름 | 같음 | 미확인 |
| N-44(2026-12-13, N-16 작업) | (2026-12-13 고침: `lastNamingStmt`가 함수 · 타입 선언 문장을 건너뜀) 뒤에 선언한 최상위 함수 본문에 같은 이름 지역이 있으면(`fn later(): r := 5`) main 지역 `r`이 담은 빌림의 표시가 그 함수까지 이어져, 마지막 사용 뒤 `h2.xs = {7}`가 panic 'Cannot change `h2.xs` while a local borrows `h`, ...' | 맞는 프로그램 거부(실행 시간) | main 지역의 마지막 사용을 이름으로 찾으며 최상위 함수 본문까지 본다(추정) | panic, 1 | 미확인 |
| N-45(2026-12-13, N-43 리뷰) | (2026-12-13 고침: `Span.@index_addr`의 `Ptr[T]` 결과에 span 수신자의 `parent_local`을 잇는다. `sp := xs.span(); r := &sp[0]`도 같은 구멍이었다) 호출 결과 span의 원소 빌림이 컴파일 타임 빌림 검사도 지난다(`^T` 없음): `xs := {...}; r := &xs.span()[0]; xs = {'zz'}; print(r.*)`, `r := &h.items()[0]; h.xs = {...}`(`h` 값 지역), `&h.elems()[0].name`. `r := h.items()` · `?&str(h.fst())`는 'Expected exclusive access'로 거절된다 | 건전성 구멍 · use-after-free | `@index_addr`에 `&span`을 넘기려 호출 결과를 식 수명의 `_temp`에 담아(`sema_move.semaEnsureAddressable`), 원소 빌림이 원래 주인이 아니라 곧 사라지는 `_temp`에 걸린다. `_temp`에 `bindBorrowLocal`을 거는 것만으로는 안 닫힘(시도). 실제 원인은 `Span.@index_addr`가 주인 없는 `Ptr[T]`를 돌려주는 것 | 'Retaining untracked heap object', 134 | 미확인 |
| N-46(2026-12-13, N-42 리뷰) | (2026-12-13 고침: `sema_borrow.checkLoopOwners`. 루프 앞 지역이 루프 안에서 전에 없던 주인 · 필드의 빌림을 받고, 루프가 그 지역을 또 부르거나 새 주인을 대입 밖에서 부르면(루프가 빌린 iterable은 예외) 컴파일 오류. 일반 함수의 use-after-free(`q = t; t = &s2[0]` 뒤 `s2 = {...}`)도 같은 구멍이었다. `project_borrow_model.md` 끝 절) `scope` 함수의 루프 back-edge로 프레임 지역 빌림을 돌려준다: 루프 앞에 선언한 `q` · `t`에서 `for 0..2 |i|: q = t; t = &s` 뒤 `return q`(`s`는 함수 지역). 단일 패스가 다음 반복의 `q = t`를 보지 못해 owner 검사('Expected to return a borrow from the same scope as `hr`.')를 지나간다(재현 `scratchpad/review_n42/y_frame_loop.cy`) | 건전성 구멍 · use-after-free | owner · loan 전파가 루프 back-edge를 한 번만 본다. N-42의 깊은 비트는 루프 안에서 바깥 지역이 처음 깊어지면 오류로 막았다(`checkLoopDeep`). owner도 같은 꼴(루프 앞 지역이 루프 안에서 더 짧은 owner를 받음)을 막거나 고정점까지 전파 | 'Retaining untracked heap object', 134 | 같음 |
| N-47(2026-12-13, N-43 세션 1 리뷰) | (2026-12-13 세션 2 고침: unwrap 캡처는 `semaCaptureUnwrap`, 호출 인자는 `markCallArgs`의 `borrowsIntoGlobalBufferByLocal`이 컴파일 오류. 덤으로 `take(G.get_or_put(k, v))`. 남은 꼴은 N-50) 전역 리스트 · 맵 안을 빌린 값이 지역 바인딩 검사(`checkBindBorrow`)를 거치지 않는 자리: `if ?&str(&G.xs[0]) \|v\|: G.xs = {}; print(v.*)`(unwrap 캡처, 갈래 값으로 감싼 꼴도), `take(if (c) &G.xs[0] else &G.xs[1])`에서 callee가 `G.xs = {}`(갈래가 아닌 `take(&G.xs[0])`은 실행 시간 panic으로 잡힌다). 재현 `scratchpad/review_s1/g18.cy` · `g19.cy` · `x23.cy` | 건전성 구멍 · use-after-free | 전역 버퍼 규칙이 지역 선언 · 대입(`checkBindBorrow`)에만 걸린다. 호출 인자 표시는 갈래 값 안의 전역 자리를 보지 않는다 | 'Retaining untracked heap object', 134 | 같음 |
| N-48(2026-12-13, N-43 세션 1 리뷰) | (2026-12-13 세션 2 고침: 원소는 `keptPlaces`가 앵커 없는 자리를 버린 뒤 갈래 항목으로 되돌아감, 순회는 `markLoopBranches`. 남은 꼴은 N-49) 갈래 값이 `scope` 호출의 span일 때 그 원소 빌림 · 순회: `r := &(if (c) hh.items() else hh.items())[0]` 뒤 `h2.xs = {...}`, `for (if (c) hh.items() else hh.items()) \|it\|: h2.xs = {}`(전역 `G.items()`도). 재현 `scratchpad/review_s1/s12.cy` · `h05.cy` · `g29.cy` | 건전성 구멍 · use-after-free | 원소 빌림 · 루프 표시가 갈래 결과 숨은 지역 너머의 `scope` 호출을 보지 않는다(`tempCallUnder`는 `alias_temp_src`만) | 'Retaining untracked heap object', 134 | 같음 |
| N-49(2026-12-13, N-47 · N-48 세션 2 리뷰) | (2026-12-13 세션 2 고침: `readsBranchResult`, `globalOfPlace`, `for` 머리의 `globalBufferRoot`. 남은 꼴: 구조체 리터럴 갈래의 필드 `f15`) 루프 iterable이 갈래 결과 지역 자체가 아닌 꼴(`for (if (c) hh.items() else ...)[0..] \|it\|`, `.span()`, `.?`, `Wp{s=if ...}.s`, `(if (c) hh.elems() else ...)[0].tags`)과, 전역 리스트 · 맵의 원소를 거친 iterable(`for M['a'].span() \|it\|: M = {}`, `for L[0].tags.span()`, `for M.get_or_put(k, {}) \|it\|`, 갈래판도). 재현 `scratchpad/review_s2/e03` ~ `f15`, `e14`, `i01` ~ `i09` | 건전성 구멍 · use-after-free | `markLoopBranches`는 iterable이 `.local`일 때만, `fieldsOfGlobal`은 필드 경로만 본다. `for` 머리에 전역 버퍼 규칙이 없다 | 'Retaining untracked heap object', 134 | 같음 |
| N-50(2026-12-13, N-47 · N-48 세션 2 리뷰) | (2026-12-13 세션 2 고침: `_temp` 사본 되짚기, `Chunk.global_place_res`. 남은 꼴: 옵션 갈래의 `.?` 원소 인자 `k09`) 갈래 값이 전역 자리 자체(`&G.xs`)나 전역 `scope` 호출의 span이고 그 뒤에 원소 · 경로가 붙는 꼴: `r := &(if (c) G.items() else G.items())[0]` 뒤 `G.xs = {}`(`&G.xs` · `G.xs.span()` · `?else` · `M['a'].span()` 갈래, `W{p=&(if ...)[0]}`도), unwrap 캡처 `if ?&str(&(if ...)[0]) \|v\|`, 인자 `take(&(if (c) &G.xs else &G.xs)[0])`. 재현 `review_s2/h17`, `j01` ~ `j08`, `i12`, `k02` ~ `k09` | 건전성 구멍 · use-after-free | 갈래 결과의 사본 `_temp`를 `borrowsIntoGlobalBuffer`가 원래 선언까지 되짚지 않고, 전역 자리를 빌린 갈래 결과는 `global_take_res`에 오르지 않는다 | 'Retaining untracked heap object', 134 | 같음 |
| N-51(2026-12-13, N-47 · N-48 세션 2 리뷰) | (2026-12-13 세션 2 고침: `keptAnchor`가 메모리를 관리하는 전역 자리도 앵커로) 전역의 빌림을 지역에 담은 뒤 그 안 버퍼를 빌림: `gg := &G; take(&gg.xs[0])`(callee가 `G.xs = {}`), `gg := &G; r := &gg.xs[0]; G.xs = {}; print(r.*)`. 재현 `review_s2/d01` · `d02` · `c11` | 건전성 구멍 · use-after-free | 지역 `gg`의 주인이 전역이라 빌림 검사기도 실행 시간 표시도 보지 않는다 | 'Retaining untracked heap object', 134 | 같음 |
| N-52(2026-12-13, N-49 ~ N-51 재리뷰) | (2026-12-13 세션 3 고침: `@set_index` 경로도 `checkWrite`로 컨테이너 표시를 본다) 표시된 전역 리스트의 원소를 통째로 대입: `r := &G.es[0].tags[0]`류 표시가 있거나 호출 · `for ... \|&t\|`가 `G.es[0]`을 빌린 동안 `G.es[0] = E{...}`. `G.es[0].tags = {}`와 `G.es.remove(0)`은 panic. 재현 `scratchpad/review_s3/k01` · `k03` · `j15` | 건전성 구멍 · use-after-free | 리스트 원소 통째 대입에 쓰기 쪽 표시 검사가 없다 | 'Retaining untracked heap object', 134 | 같음 |
| N-53(2026-12-13, N-49 ~ N-51 재리뷰) | (2026-12-13 세션 3 고침: 전역 자리 빌림을 `Chunk.alias_global_created`에 따로 적어 `keptPlaces` · `markLoopBranches`가 줍고, `readsBranchResult`가 `global_place_res`를, `borrowsGlobalPlace`가 안쪽 갈래 지역을, `borrowsIntoGlobalBuffer2`가 `.unwrap_addr`를 따라간다. 주인 없는 빌림의 `&&` 매개변수 쓰기는 `keepLocalBorrow`, 표시를 가진 지역의 lambda 캡처는 컴파일 오류. 리뷰 반영: 갈래 값만 적어 조건 · 인자의 `&G` 오탐을 없애고, 리터럴 안 갈래(`readsGoneLocal`), callee의 `out.p = &G` 컴파일 오류. 남은 오탐: 다시 묶은 지역의 캡처 거부) 전역 자리를 빌린 값의 남은 흐름: 갈래 값을 지역에 묶음(`gg := if (c) &G else &G`, `o ?else &G`), 다중 선언(`gg, n := &G, 1`), 갈래가 빌린 전역 자리의 빌림 순회(`for (if (c) &G.xs else &G.xs) \|&x\|`), 중첩 갈래(`(if (c) (if (d) &G else &G) else &loc).xs[0]` 인자), 옵션 갈래 `.?`(`take(&(if (c) ?&H(&G) else none).?.xs[0])`, N-50 `k09`와 같은 뿌리), 클로저가 캡처한 `gg`, out 매개변수(`setp(&&w, &G)` 뒤 `w.p`). 재현 `review_s3/a16` · `b01` ~ `b11` · `d02` · `n01` ~ `n10` · `g01` ~ `g05` | 건전성 구멍 · use-after-free | `keptAnchor` · `global_place_res`가 지역 바인딩의 갈래 · `_multi`, 호출 없는 경로(`through_call` 거짓), 클로저 · out 매개변수를 보지 않는다 | 'Retaining untracked heap object', 134 | 같음 |
| N-54(2026-12-13, N-52 리뷰) | (2026-12-13 세션 3 고침, 남은 꼴: 호출 결과 참조를 수신자로 한 `getRef()[0] = E{...}`(`review_s6/r/d02`): `anchorOf`가 참조 수신자의 대상을 새 `deref`로 앵커 삼고, `findAnchor`는 참조를 돌려 표시 쪽이 `refTarget`으로 감싼다. `@set_index` 쓰기도 대상으로 `checkWrite`) 참조가 가리키는 리스트의 원소: `p ^[]E`(지역 · 전역 `GP` · 필드 `n.es`, `^Array[E]`)에서 `tk(&p[0].tags[0], p)` 뒤 callee가 `p[0] = E{...}` 또는 `p[0].tags = {}`. `p.*[0]`으로 쓰면 panic으로 잡힌다. 재현 `/private/tmp/claude-501/review_s4/c01` · `c02` · `c04` ~ `c06` · `c13` · `c14` | 건전성 구멍 · use-after-free | `anchorOf` · `findAnchor`의 원소 갈래가 `@index_addr`의 첫 인자로 `address_of`만 받는다. 자동 역참조한 참조(`p`)는 앵커가 없다 | 'Retaining untracked heap object', 134 | 같음 |
| N-55(2026-12-13, N-52 리뷰) | (2026-12-13 세션 3 고침: `placeThroughShared`가 호출 결과 span의 원소를 `.span`으로 봐 컴파일 오류. `G.es[0..][0] = ...`는 슬라이스 사본이라 N-56) span · 부분 슬라이스를 거친 원소 통째 대입: `tk(&G.es[0].tags[0])` 뒤 `G.es.span()[0] = E{...}`, `G.es[0..][0] = ...`, `G.elems()[0] = ...`, `p.es.span()[0] = ...`(`p ^H`), 같은 꼴을 `for G.es[0].tags \|&t\|` 안에서. 필드 대입(`G.es.span()[0].tags = {}`)은 컴파일 오류. 재현 `review_s4/a05` · `a06` · `a11` · `b03` · `b04` | 건전성 구멍 · use-after-free | `Span.@index_addr` 결과의 `deref(call)` 첫 인자가 `address_of`가 아니라 앵커가 없다. span 원소 통째 대입에는 관리 값 교체 검사가 없다 | 'Retaining untracked heap object', 134 | 같음 |
| N-56(2026-12-13, N-52 리뷰) | (2026-12-22 대부분 고침: N-61의 실행 시간 표시가 사본 · 인자 · 구조체 · 전역을 거친 쓰기를 주소로 잡음. 남은 것은 상수 · 지역이 아닌 인덱스나 문자열 리터럴이 아닌 맵 키 아래 슬라이스(`&xs[f()][0][0]`, `&m[key][0][0]`은 바깥만 표시), 호출이나 그런 키의 맵이 돌려준 슬라이스에 쓰기(`id(xs)[0] = v`, `m[key][0] = v`), 안쪽 블록에서 바깥 지역에 담은 빌림, `scope` 함수가 인자 아래에서 돌려준 빌림, `&` 인자를 callee가 다른 사본으로 바꾸는 것) 버퍼를 나눠 가진 `[]T` 사본으로 원소 대입(전역 없이도): `tk(&xs[0].tags[0], xs)`에서 callee가 `es[0] = E{...}`, `ys := xs; r := &xs[0].tags[0]; ys[0] = E{...}; print(r.*)`, `es := G.es; es[0].tags = {}`. 재현 `review_s4/b01` · `b02` · `b05` · `b07` · `a13` | 건전성 구멍 · use-after-free(설계) | `[]T` 사본이 버퍼를 공유하는데(`project_slice_append_aliasing.md` 결정 4) 빌림 검사기와 실행 시간 표시가 이름 단위다 | 'Retaining untracked heap object', 134 | 같음 |
| N-57(2026-12-13, 세션 3 리뷰) | (2026-12-22 고침: 루프 표시보다 오래 사는 지역에 담으면 컴파일 오류, `sema_alias.noteLoopCapture`, `project_alias_exclusivity.md` 끝 절. 시험 `memory/alias_loop_capture_error` 등 다섯) 참조 뒤 리스트를 빌림 순회하며 원소 빌림을 루프 앞 지역에 담고, 루프 뒤 다른 참조로 리스트를 바꿈: `p := ^[]str{...}; q := p; var prev ?&str = none; for p.* \|&x\|: prev = x` 뒤 `q.* = {}; print(prev.?.*)`. 전역(`for G.xs \|&x\|: prev = x`)은 '`prev` can not outlive `_iterable`'로 막힌다. 재현 `/private/tmp/claude-501/review_s6/r/p04b` | 건전성 구멍 · use-after-free | 루프 표시는 루프와 함께 끝나고, `prev = x`는 루프 지역 `x`를 읽어 `keepLocalBorrow`가 표시할 자리를 찾지 못한다 | 'Retaining untracked heap object', 134 | 같음 |
| N-58(2026-12-13, 세션 3 리뷰) | (2026-12-13 고침: `borrowOwner`가 주인 지역 없이 빌림을 받은 다중 대입의 숨은 지역(`sema_assign.isOwnerlessMultiTemp`)을 주인으로 치지 않는다. `g`는 `g = &G`처럼 주인 없이 묶이고 전역 표시가 panic으로 잡는다. 루프 안 `g, n = &G, i`의 '`g` can not outlive `_multi`' 오탐도 단일 대입과 같은 오류가 된다. 리뷰 반영: 숨은 지역을 선언처럼 `checkBindBorrow`로 보고(`r, n := &G.xs[0], 1`의 use-after-free는 고치기 전부터 있던 구멍), 필드 쓰기 검사는 `PlaceSubst.orig`로 원래 값을 본다(`out.p, n = &G, 1`). 곁에 단일 필드 대입 `w.p = &G.xs[0]`의 기존 use-after-free도 `addFieldBorrowLoan`에서 컴파일 오류로. 2차 리뷰 반영: `borrowsIntoGlobalBuffer2`가 첫 번째가 아닌 `scope` 인자를 따라가고(`pick2(1, &G.xs[0])`, 기존 구멍), 다중 선언이 임시값 빌림을 거부한다(`r, n := &mkh().xs[0], 1`). `&W` 수신자의 `w.set(&G.xs[0])` 거부는 `&W` 메서드도 빌림 필드를 쓸 수 있어 유지) 빌림 지역을 다중 대입으로 전역 빌림에 다시 묶으면 컴파일러가 멈춤: `var g &H = &K; var n int = 0; g, n = &G, 1; take(&g.xs[0])`. 재현 `review_s6/r/m05b` | 컴파일러 결함(panic) | 다중 대입이 `g`의 `parent_local`을 옛 주인에 남겨 `otherBorrows` · `unbindBorrowLocal`의 빌림 수 빼기가 넘친다 | Zig 'integer overflow' panic, 134 | 같음 |
| N-59(2026-12-14, 0.5.11 리뷰) | (닫힘 2026-12-21: 정리에 등록한 스레드를 기록하고 spawn 스레드의 panic이 제 것을 부른다(`cl_thread_add_cleanup`, `VM.runThreadCleanups`). 스레드 해제와 결과 drop 직전은 남은 것을 VM 소유로 넘긴다(`disownThreadCleanups`, 결과 `@deinit`의 panic이 받는 쪽 fd를 닫던 꼴은 세 번째 리뷰 `rev59c_cases/r3.cy`). 두 번의 Fable 리뷰로 '해제 때도 부르기'와 '`@send` 중 등록은 `dst`의 것'을 버림, `@send`가 만든 자원의 소유는 N-126. 시험 `concurrency/spawn_panic_cleanup.cy`, lib `cl_thread_add_cleanup runs ...`) spawn 스레드가 `os.trap({.user2})` 뒤 panic하고 그 future를 await하지 않으면 Trap이 프로그램 끝까지 남는다. 그 뒤 SIGUSR2가 프로세스를 끝내지 않고, `.interrupt`였다면 Ctrl-C가 듣지 않는다. 재현 `review_conc/s1.cy` | 자원 누수 · 신호 동작 | cleanup(`trapCleanup`)이 main 스레드 panic 때만 돈다(`thread.zig` 80행) | 'still alive' | 같음(추정) |
| N-60(2026-12-14, 0.5.11 리뷰) | (닫힘 2026-12-21: `trapWait`가 폴링마다 `trap_lock` 아래에서 id로 다시 찾는다. 같은 꼴의 `Process`(`procLookup`의 raw `*CmdProc`)는 N-124로 남김) (코드 읽기) `trapWait`가 `trap_lock`을 푼 뒤 `state`를 20 ms마다 읽는데, main panic의 `trapCleanup`이 그 state를 해제한다. 종료 직전의 짧은 창 | use-after-free(종료 경로) | 폴링이 id로 다시 찾지 않는다(`os.zig` 1611행) | 재현 없음 | 같음 |
| N-61(2026-12-14, 0.5.11 리뷰) | (2026-12-22 고침: 관리형 원소 슬라이스의 원소 빌림을 담은 지역 · `for |&x|` · `|&&x|`가 슬라이스가 보는 원소를 실행 시간 표에 적고, 원소 쓰기와 `&&` 원소 호출이 검사, `project_alias_exclusivity.md` 끝 절. 처음의 정적 묶음 500a6faf는 리뷰가 구멍 여섯을 찾아 되돌림. 세 번째 확인 ac63d6e1: 순회 대상이 계산 인덱스 아래(`for rows[k - 1] \|&r\|`)면 루프가 바깥 슬라이스도 표시하지 않아 Debug segfault였다. 이제 대상을 표시할 수 없어도 바깥은 표시한다. 시험 `memory/slice_share_loop_index_panic.cy`) 범위 슬라이스가 버퍼를 공유해 직선 코드에서도 `t := &xs[0][0]; v := xs[0..1]; v[0] = {...}; print(t.*)`가 통과하고 해제된 메모리를 읽는다. 루프 검사(N-46)는 범위 슬라이스를 주인 이름으로 세어 막는다. 재현 `fixrev_cases/b_slice_line.cy` | use-after-free | `[]T` 사본 · 슬라이스의 버퍼 공유(N-56) | 'Retaining untracked heap object', 134 | 같음(추정) |
| N-62(2026-12-14, MIR 1단계 리뷰) | (닫힘 2026-12-19 `acfa7f09`, M4b B4: 몸체 없는 마지막 case와 `else` 앞 몸체 없는 case는 sema 오류 'A case without a body needs a `case` after it to fall through to.', 시험 `control_flow/switch_fallthrough_else_error.cy`) `fallthrough` 갈래 바로 뒤가 `else`인 `switch`: `case 0` 다음 줄 `else: ...`에서 Debug 컴파일러가 'access of union field 'jumpToEndPc' while field 'pc' is active'로 panic한다(`bc_gen.gen_switch_stmt`가 남은 일치 점프를 본문 끝 점프로 읽음). Release는 일치가 `switch` 끝으로 갈 것으로 보임(미확인). MIR은 이 꼴을 트리 경로에 남긴다 | crash-on-valid(Debug) | `listDataStack` 항목 종류 혼동 | panic | 같음 |
| N-63(2026-12-14, MIR 1단계 리뷰) | (닫힘 2026-12-21: 범위 조건을 다른 갈래 조건처럼 `pushStmtBlock` 안에서 낮추고 `finishCaseCond`로 `_cond`에 담음. 0.5.12의 문구는 'the code generator does not cover `declare_local`'. 시험 `control_flow/switch_range_after_locals.cy`, Fable 리뷰 결함 없음) 지역을 선언하는 갈래 본문 뒤에 범위 갈래가 오는 `switch`: `case 0: t := 100 ...` 뒤 `case 2..3:`가 'Expected next IR local to be 5, got 4.' 컴파일 오류(Debug). 범위 조건(`semaLogicAnd2`)이 숨은 지역을 갈래 블록 밖 순서로 선언하는 것으로 보임. | rejects-valid | 범위 갈래 조건의 지역 선언 위치 | 컴파일 오류 | 같음 |
| N-64(2026-12-14, MIR 1단계 세 번째 조각 리뷰) | (2026-12-22 닫음: 규칙을 '대입의 자리는 우변 뒤에 찾는다'로 정했고(N-79), 재현은 새 포인터에 쓴다. 이전 기록: 2026-12-20 트리 경로 삭제로 경로 사이 차이는 사라짐. MIR은 인라인 여부와 관계없이 옛 포인터에 쓴다. 남은 것은 평가 순서 규칙에 받는 쪽 포인터를 읽는 시점이 없다는 것) 받는 쪽 포인터를 읽는 시점이 인라인에 따라 다르다. `fn f2(h &&Holder, b Ptr[Box]): h.p.n = seth(h, b)`(`seth`가 `h.p = b`)는 트리 경로 인라인 빌드에서 새 포인터에 쓰고, `-Dno-inline`과 MIR은 옛 포인터에 쓴다. 매개변수 포인터를 거친 필드 포인터가 인라인 몸체에서 다르게 읽히는 것으로 보임. 평가 순서 규칙(`project_eval_order.md`)에 받는 쪽 포인터를 언제 읽는지가 없다. 2026-12-15: 트리 경로도 받는 쪽 포인터가 부작용 없는 place(지역에서 필드 · `p.*`로 닿는 곳)이면 오른쪽 값 뒤에 읽는다(`bc_gen.isPlacePath`). 전에는 메모리에 있는 포인터(wasm32의 4바이트 포인터 필드)를 먼저 읽어 `functions/call_struct_places.cy`가 wasm에서만 실패했다 | 조용한 오답(드묾) | 인라인 몸체의 받는 쪽 place 평가 시점 | 새 포인터에 씀 | 옛 포인터에 씀 |
| N-65(2026-12-14, MIR 1단계 네 번째 조각 리뷰) | (열림, 2026-12-22 HEAD 재실행: `StrBuffer` 1개 누수) 반환값을 쓴 뒤 지역의 스크립트 `@deinit`이 `suspend`하고 그 fiber를 cancel하면 반환 칸의 값이 샌다. `fn f1(a str) -> str: r := ^Res{id=1}; return a + '...긴 문자열'`(`Res.@deinit`이 `suspend`) | 누수 | `release` 지점의 cancel pad가 이미 쓰인 반환 칸을 정리하지 않는 것으로 보임(`sema_local.semaReleaseLocal`, `sema_call.semaCancelPad`) | `StrBuffer` 1개 누수 | 같음 |
| N-66(같은 리뷰) | (닫힘, N-68과 같이 고침) `&&S`로 호출자 지역을 덮어쓰는 `p.* = v`에서 옛 값의 `@deinit`이 `suspend`하고 fiber를 cancel하면 'Double free'(134). `S{name str, r ^Res}`, `set(&&a, S{...})`. 지역에 바로 `a = S{...}`로 쓰면 재현되지 않음 | double free | 호출자 pad가 반쯤 소멸된 `a`를 다시 소멸시키는 것으로 보임 | 134 | 같음 |
| N-67(같은 리뷰) | (닫힘 2026-12-20: 트리 경로를 지움(M5)) `^Res{id=work()}`의 필드 호출 안에서 cancel하면 box가 샌다. MIR 경로는 필드를 먼저 계산하고 `new`를 해서 새지 않는다 | 누수 | `bc_gen.gen_lift`가 `push_new`를 `gen_init_to`보다 먼저 해서 초기화 전 box가 pad가 모르는 레지스터에 남음 | `Res` 1개 누수 | 같음 |
| N-68(2026-12-15, MIR 벡터 조각 리뷰) | (닫힘) 관리 타입 자리 대입에서 자리 식이 두 번 평가됐다. `v[next(c)] = ^Res{id=5}`가 `next`를 두 번 불러 `v[0]`을 해제하고 `v[1]`에 써서 'panic: Double free.'(fiber 없이). `v[next(c)].r = ...`, `[3]?str` 원소, `pick(c).* = ...`도 같음 | double free | `sema_assign`이 자리 포인터 IR을 옛 값 읽기(`_temp`)와 `set_deref`에 둘 다 넣음. 고침: `replaceManaged`가 포인터를 숨은 `_place`에 한 번 담고 새 값을 쓴 뒤 옛 값을 소멸(`memory/assign_managed_place_once.cy`) | 134 | 같음 |
| N-69(같은 리뷰) | (열림, 2026-12-22 HEAD 재실행: `Res` 2개 누수) 원소 읽기 인자가 뒤 인자보다 늦게 평가된다: `two(q[one(1)], nr(1), nr(2))`가 'nr 1', 'nr 2', 'one 1' 순. `one` 안에서 cancel하면 앞서 만든 `nr` 결과 둘이 샌다 | 평가 순서 · 누수 | 인덱스 호출이 뒤로 밀린 자리의 cancel pad가 앞 인자를 모름(추정). 재현 `docs/study/repro/n69_index_arg_order.cy` | `Res` 2개 누수 | 같음 |
| N-70(같은 리뷰) | (재현 안 됨 2026-12-22: HEAD Debug 빌드의 누수 검사에서 b1 · b2 · b3 모두 새지 않는다. 고친 커밋은 찾지 않았다) `?else`로 만든 인자 뒤의 인자에서 cancel하면 그 복사본이 샌다: `id3(-42, (l0 ?else 'abc'), ev(81))`에서 `ev` 중단 뒤 cancel | 누수 | 미추적. 인자가 그냥 `str` 지역이면 새지 않음. 재현 `repro/n70_else_arg_cancel.cy` | `StrBuffer` 1개 누수 | 같음 |
| N-71(2026-12-15, N-68 수정 리뷰) | (열림, 2026-12-22 HEAD 재실행: `Res` · `StrBuffer` 'Reference cycle') 자리 호출이 `suspend`한 뒤 cancel되면 우변 값 `_res`가 샌다: `v[idx()] = mk(3)`, `v[idx()].r = ^Res{id=3}` | 누수 | 자리 IR(호출)은 우변 분석 전에 만들어져 `sema_call.semaCancelPad`가 그 뒤 선언된 `_res`를 모름. 재현 `repro/n71_place_call_cancel.cy` | 'Reference cycle' `Res` 1개 | 같음 |
| N-72(같은 리뷰) | (닫힘, N-66 부류) 전역 대입(`GS = mk(2)`, `GH = none`, `semaAssignToGlobal`)과 부분 이동된 멤버 되살리기(`h.in = T2{...}`, `sema_call_partial_destruct_member` 뒤 `set_field`)는 아직 "옛 값 소멸 → 쓰기" 순서라, 옛 `@deinit`이 suspend 후 cancel되면 이중 해제 | double free | 두 갈래가 `replaceManaged`를 쓰지 않음. 고침: 옛 값을 `_temp`에 꺼내고 새 값을 쓴 뒤 소멸. 되살리기는 멤버를 먼저 살아 있다고 표시하고(그래야 pad가 새 값을 소멸) 옛 상태 사본으로 부분 소멸, `_temp`는 `cancel_pad_skip`(`memory/assign_managed_place_once.cy`). 재현 `repro/n72_global_assign_cancel.cy` · `n72_revive_cancel.cy` | 134 | 같음 |
| N-73(같은 리뷰) | (2026-12-22 고침: `sema_assign.stabilizeOpAssignLeft`가 `.?` 아래의 인덱스도 한 번만 계산. 시험 `memory/store_place_after_right.cy`) `.?`를 지나는 복합 대입이 인덱스 호출을 두 번 돈다: `iv[n(c)].o.?.name += 'y'`가 원소 0을 읽어 원소 1에 쓴다(비관리 타입은 반대). `v[n(c)].name += 'x'`는 정상 | wrong-code | 미추적. | 틀린 값 | 같음 |
| N-74(같은 리뷰) | (닫힘) `^[]T` 원소 대입이 새 값을 바로 소멸한다: `q := ^[]Pair{mkp(1)}; q[0] = mkp(9)`가 'drop 1' 직후 'drop 9', 함수 끝에서 'Double free'(사용자 `@deinit`이 있을 때 드러남). `[]Pair` · `^[]^Res`는 정상 | double free | 참조 수신자의 `@set_index` 호출은 `sema_alias.endCallMarks`가 수신자 표시와 함께 이미 내보냈는데 `semaAssignToIndexStmt`가 `_res`로 또 내보냄. 관리 값이 아니어도 사용자 `@set_index`가 두 번 돌았다. 고침: 내보낸 호출(void `ct_value`)은 다시 내보내지 않음. 리뷰가 찾은 `@set` 훅(`g.*.x = v`, `b ^Foo`의 `b.x = 5`)도 같음(`memory/set_index_ref_receiver_once.cy`) | 134 | 같음 |
| N-75(2026-12-15, N-72 · N-74 수정 리뷰) | (닫힘) 부분 이동과 다시 대입 사이에 호출이 있으면 cancel pad가 낡은 것을 재사용했다: `h := ...; nop(); eat(move h.in.a)`의 `eat` 안에서 cancel하면 'Double free'(134), `x := move h.in.a; nop(); h.in = T2{...}`의 옛 `@deinit` 안에서 cancel하면 새 멤버가 샘 | double free · 누수 | `sema_call.semaCancelPad`의 서명이 지역의 (인덱스, 타입, id)만 해시하고 부분 이동 상태(`var_active_struct_fields`)를 보지 않음. 고침: 그 상태를 서명에 넣음(`memory/assign_managed_place_once.cy`의 `w6` · `w7`) | 134 · `Res` 1개 누수 | 같음 |
| N-76(2026-12-15, MIR 함수 값 조각 리뷰) | (닫힘 2026-12-16: N-87의 `sema_call.holdCallee`가 인자가 빌린 값 지역 callee의 사본을 쥔다(d1f507ea). 등록부 갱신은 2026-12-22. 재현은 이제 `6`) 함수 union 지역을 부르는 호출에서 인자가 그 지역을 바꾸면 segfault: `var f Func[...] = adder(1); return f(swap_u(&&f, x))`(`swap_u`가 `f.* = adder(1000)`). 트리 · MIR 두 경로 같음. 함수 포인터는 계수가 없어 정상 | use-after-free | `sema_call.semaCallUnion`의 `semaManage`가 지역 callee를 retain 없이 빌린 채 둔다. callee 값을 칸에 복사한 뒤 인자가 원본을 release. 고칠 곳은 sema(callee를 retain하거나 별칭 오류로 거부). 재현 `repro/n76_callee_union_replaced.cy` | 'Segmentation fault' | 같음 |
| N-77(2026-12-15, MIR extern 조각 리뷰) | (닫힘 2026-12-20: 호스트 호출 뒤 `stack` · fp를 오프셋으로 다시 읽음(`vm.c` `CALL_HOST`, `thread.zig` 호스트 갈래 셋), C 연결 코드가 결과 칸을 호출 뒤에 구함(`cgen.genWriteRet`), `callFunc2` 프레임(`ret_flag`)의 호출자는 호스트 프레임(`FrameInfo.prev_context`). Fable 리뷰로 trampoline(`ffi_tramp.callSlot`)의 같은 결함과 콜백 진입 `CHK_STK`의 'Stack overflow.' 귀속(`stack_panic`)도. 시험 `ffi/ffi.cy` 끝. 남은 제약: C가 콜백을 가로질러 쥔 VM 지역 포인터) extern 콜백 안에서 VM 스택이 자라면 죽는다: `test_callback(1, 100000, grow_cb)`(`grow_cb`가 깊이 재귀). 'incorrect alignment' · 'integer does not fit in destination type' · segfault(빌드마다 다름). 트리 · MIR 두 경로 같음 | 메모리 손상 | 스택이 옮겨진 뒤 바깥 VM 루프 · 호스트 호출 갈래가 옛 fp를, C 연결 코드가 미리 구한 결과 칸을 씀. 프레임 걷기는 `callFunc2` 프레임의 반환 pc(C 스택 위 `end`)로 함수 메타데이터를 찾음. 재현 `repro/n77_extern_callback_stack_grow.cy` | panic · 'Segmentation fault' | 같음 |
| N-78(같은 리뷰) | (닫힘 2026-12-20: 622de9d4가 본문 있는 extern 함수의 직접 호출을 Cyber 몸체로 바로 부른다. 저장소 루트에서 재현이 `4`) 본문이 있는 `#[extern]` 함수를 Cyber에서 바로 부르면 메시지 없이 'error: EvalError'로 끝난다: `print(add_callback(3, 1))`. 함수 포인터로 부르거나 C 쪽 콜백으로는 정상 | 진단 없는 실패 | 원인 미조사. 재현 `repro/n78_extern_with_body_direct_call.cy` | 'error: EvalError' | 같음 |
| N-79(2026-12-15, MIR 전역 조각 리뷰) | (2026-12-22 고침: 대입은 키, 우변, 자리 순서. 전역만이 아니라 옵션 · 원소 · 지역 리스트(`xs[0].v = grow(&&xs)`)와 builtin 호출의 수신자(`R.s + f()`)도 같은 구멍이었다. `sema_assign.StorePlace` · `sema_alias.holdArgPlace`, `project_eval_order.md` "모든 대입으로 넓힘", 시험 `memory/store_place_after_right.cy`) `^T` 전역의 필드에 쓰는 우변이 그 전역을 바꾸면 해제된 객체에 쓴다: `R.v = newq()`(`newq`가 `R = ^N{v=200}`) 뒤 `R.v`는 200. 트리 · MIR 두 경로 같음. 전역에 대한 빌림 검사가 없는 것이 뿌리(`&S` 빌림이 살아 있는 동안 전역에 써도 받는다) | use-after-free | 받는 쪽 포인터를 우변 전에 읽고 retain하지 않는다. 고칠 곳은 sema(전역을 거친 자리의 포인터를 붙잡거나 우변 뒤에 읽기). | 해제된 객체에 씀 | 같음 |
| N-80(같은 리뷰) | (열림, 2026-12-22 HEAD 재실행: 'zzza3') `str` 전역 `+`의 왼쪽이 오른쪽 호출 뒤에 읽힌다: `Name = Name + cat(Name, rename())`(`rename`이 `Name = 'zzz'`)가 'zzza3'. `int` 전역은 왼쪽을 먼저 읽는다. 트리 · MIR 두 경로 같음 | 평가 순서(조용한 오답) | `str` `+`의 왼쪽이 주소(`&Name`)로 넘어가는 것으로 보임. 재현 `repro/n80_str_global_plus_order.cy` | 'aa3' | 'zzza3' |
| N-81(2026-12-15, MIR `void` 조각 리뷰) | (열림, 2026-12-22 HEAD 재실행: 'bac', 취소 쪽 `StrBuffer` 누수) `void` 호출 인자가 뒤 인자보다 늦게 실행된다: `take(note('a'), noteS('b'), noteI('c', 1))`의 기록이 'bac'. 같은 까닭으로 `void` 인자 안에서 suspend한 fiber를 취소하면 이미 만든 뒤 인자가 새어 'Reference cycle ... `StrBuffer` x1'. 트리 · MIR 두 경로 같음 | 평가 순서(조용한 오답) · 누수 | `sema_move.seqPushEntry`가 `void` · `never` 피연산자를 pending에 넣지 않아, `seqFlush`가 managed 임시만 `_seq` 지역으로 끌어올린다. 재현 `repro/n81_void_arg_order.cy`, `repro/n81_void_arg_cancel_leak.cy` | 'abc' | 'bac' |
| N-82(같은 리뷰) | (2026-12-16 고침: `bc_emit.prepareSym`이 크기 0 전역에도 8바이트를 잡음. 시험 `vars/global_empty.cy`) `void` 전역(`global GV void = tick()`)이 컴파일러 panic 'integer does not fit in destination type'. 트리 · MIR 두 경로 같음 | 컴파일러 결함(crash) | 크기 0 전역의 `value.ptr`가 `bc_emit.finishAll`의 `.global` 재배치 `u48`에 들어가지 않는다. 재현 `repro/n82_void_global.cy` | 실행 | 134 |
| N-83(2026-12-16, MIR 람다 조각 리뷰) | (열림, 2026-12-22 HEAD 재실행: `funcptr_t` 누수) pinned 클로저(빌림이나 다른 클로저를 캡처)가 함수 포인터 지역의 사본도 가지면 그 `^fn` 상자가 샌다: 'Reference cycle: 1 heap object ... `funcptr_t` x1'. pinned가 아닌 클로저는 새지 않는다. 트리 · MIR 두 경로 같음 | 누수 | pinned 클로저의 소유 사본은 `heap.release`로 풀리는데(`builtins/core.zig` 1597행 근처), 일반 소멸자(`heap_value.zig`의 `.func_ptr => {}`)가 상자를 해제하지 않는 것으로 보임. 재현 `repro/n83_pinned_funcptr_copy_leak.cy` | 11 | 11 뒤 panic |
| N-84(같은 리뷰) | (닫힘 2026-12-20: N-119의 `sema_borrow.holdRefTarget`, 재현은 이제 `2` · `2`) 람다 안에서 캡처한 `^T`의 필드를 `&&`로 빌리면(`swp(&&s.a)`) 'Expected parent local.'. 람다 밖의 같은 식은 된다. 두 경로 같음(sema) | 컴파일러 결함(거부) | 캡처한 값에 부모 지역이 없는데 `&&` 빌림 기록이 부모 지역을 찾는다. 재현 `repro/n84_captured_field_ex_borrow.cy` | 3 · 3 | CompileError |
| N-85(같은 리뷰) | (닫힘 2026-12-19) 캡처한 `^T` 변수 자체의 주소(`rdpp(&n)`)는 'TODO: captured', 그 변수에 대입(`n = ^5`)은 'error.Unsupported'. 내부 문구라 사용자가 무엇을 바꿔야 할지 모른다. 두 경로 같음 | 미구현 · 오류 문구 | `setCaptured`는 `bc_gen.gen_set_captured`의 `Cstr.toCaptured`를 `selectReg`가 받지 않는다. 대입을 막을지(사본 캡처처럼 컴파일 오류) 지원할지 정해야 한다. MIR은 이 람다를 트리 경로로 넘긴다. 고침: 값 캡처처럼 막는다. 람다는 참조 · 빌림의 사본을 가지므로 대입(`sema_assign.checkConstPart`)과 써 넣은 `&n` · 모든 `&&n` · `*n`(`sema_move.checkSharedCaptureBorrow`)이 sema 오류, `setCaptured` IR · `Cstr.captured` 삭제. 자리가 필요한 읽기(`switch n:`, `&OpaqueFunc` 인자에 넘긴 잡은 `Func`)는 사본 임시 지역으로 읽는다(`semaEnsureAddressable`). 리뷰가 찾은 회귀(필드 기본값 람다가 같은 이름 전역에 대입하면 오류)는 `parentLocalToCapture`로 `lookupIdent2`와 맞춰 고침(`isCopyCapture`의 같은 기존 결함도). 시험 `functions/closure_ref_assign_error` · `closure_borrow_assign_error` · `closure_ref_borrow_error` · `closure_ref_shared_change` · `closure_default_global_assign` | 사용자 문구의 오류 또는 실행 | 내부 문구 |
| N-86(2026-12-16, MIR trait 조각 중) | (2026-12-16 고침: `bc_emit.mark_stack_ptr_bytes` · `may_hold_stack_ptr`가 `borrow_trait`의 두 번째 레지스터를 표시, MIR 호출 지점은 `setSiteLayout`의 `trait_obj`) 스택 값을 빌린 trait 객체(`var s &Dyn[Shape] = &sq`)를 쥔 채 스택이 옮겨지면 수신자가 해제된 스택을 가리킨다: 'Integer overflow' 또는 'write after free'. 트리 · MIR 두 경로 같음 | 메모리 안전(UAF) | 프레임 포인터 배치가 `&T`(`is_stack_ptr`)만 보고 trait 객체 `{vtable, 수신자}`의 수신자를 표시하지 않았다. 시험 `functions/trait_borrow_stack_grow.cy` | 실행 | 'write after free' |
| N-87(2026-12-16, MIR trait 조각 리뷰) | (2026-12-16 고침: `sema_call.holdCallee`가 `^Dyn[T]` 수신자와 함수 값(`Func`) callee의 사본을 쥠. `^T` · `&&T` · 전역을 거치는 자리는 인자 전에, 값 지역은 인자가 그 지역을 빌렸을 때만, 공유 빌림 뒤(`less.*`)는 쥐지 않음. 같은 구멍이던 `h.f(rf(h))`(함수 값 필드를 인자가 바꿈, segfault)도 고침. Fable 리뷰로 더 고침: `^T` 필드를 지역 루트로 잘못 분류해 별칭 · 전역으로 바꾸면 남던 것(`calleeRoot`가 `.field`의 rec 타입을 봄), 인자 전 `&&` 빌림(`localMayChange`가 `active_borrows`도 봄), 인자 0개 호출과 연산자 경로(`semaCallFuncSymRec2`)의 바뀔 수 있는 자리. 시험 `functions/call_callee_replaced_by_arg.cy`) trait 호출의 인자가 수신자를 쥔 자리를 바꾸면 해제된 객체로 메서드가 돈다: `h.s.grow(replace(h))`(`replace`가 `h.s = mk(50)`으로 옛 `^Dyn[Shape]`의 마지막 참조를 놓음)가 'sq1 grows' 대신 ' grows'. `^H` · `&&H` 둘 다. 트리 · MIR 두 경로 같음. trait가 아닌 `^Square` 필드 수신자는 안전 | 메모리 안전(UAF) | trait 객체를 인자보다 먼저 임시로 복사하지만 참조를 잡지 않는다(`bc_gen.gen_call_trait`, MIR은 `lowerArgs`의 임시). | 실행 | 조용한 오답 |
| N-88(2026-12-16, MIR cunion 조각 리뷰) | (2026-12-16 고침: `sema_access`의 cunion case가 받는 쪽이 자리일 때만 `addressable`, 구조체 `semaField`와 같음. 같이 임시 값의 필드 · case 대입을 'Cannot assign to a field of a temporary value. ...'로 거절, `+=`가 쓰기를 조용히 버리던 것 포함. Fable 리뷰로 더 고침: 한 단계 깊은 `mk().i.a += 3`(`isHeldOperand`가 값 안 `.field` 사슬을 따라감), 임시 값 안 배열의 원소 대입 `mku().v[1] = 5`('Cannot assign to an element of a temporary value. ...', N-88 고침 뒤 TODO 대신 조용히 통과하던 것). 남음: 값 배열 결과의 원소 필드 `two()[0].a = 3`은 여전히 조용히 통과(`@index_addr` 호출 결과의 deref라 자리로 보임). 시험 `types/cunion_call_case.cy`, `types/assign_temp_*_field_error.cy`) 호출 결과의 `cunion` case를 인덱싱하면(`mku().v[1]`, `print(mkw(-1).h)`) 트리 경로만 'CompileError: TODO'. 같은 꼴의 struct(`mk().v[1]`)는 된다. `-Dmir`로 내려간 함수는 옳은 값(`2`) | 컴파일러 결함(내부 문구) | `bc_gen.genAddressOf2`의 `.call` 갈래가 호출 결과를 임시에 받고 주소를 내지 않는다. cunion case 접근에서만 호출 결과가 그 길로 간다(sema 쪽 원인 미확인). | 컴파일 | 'TODO' |
| N-89(2026-12-16, MIR cunion 조각 리뷰) | (2026-12-16 고침: `mark_stack_ptr_bytes` · `may_hold_stack_ptr`의 `c_union` 갈래가 모든 case의 포인터 자리를 조건 없이 표시. 보정은 값이 옮겨진 범위 안일 때만이라 정수 case도 그 범위의 값만 바뀜. 시험 `types/cunion_stack_grow.cy`) `cunion` case에 스택 주소를 담은 채(`R.p(&x)`, `Ptr[int]` case) 스택이 옮겨지면 낡은 스택을 읽는다: 42 대신 0x5555…. 같은 포인터를 cstruct 필드나 지역에 두면 옳다. 트리 · MIR 두 경로 같음 | 메모리 안전(UAF) | `bc_emit.mark_stack_ptr_bytes` · `may_hold_stack_ptr`에 `c_union` 갈래가 없다(MIR `setSiteLayout`도 같은 함수). 활성 case를 모르므로 보수적 표시는 정수 case를 잘못 옮길 수 있다. 스택 주소 저장을 sema에서 거절하는 편이 단순. | 거절 또는 실행 | 조용한 오답 |
| N-90(2026-12-16, MIR never 대입 리뷰) | (2026-12-16 고침: `sema_expr`의 `if_expr`가 결과 지역을 `!else`처럼 `.dead`로 두고 읽을 때만 살림) `if` 식의 결과 임시가 갈래를 도는 동안 살아 있어, 갈래의 조기 반환(`x := if (c) mk(6) else bad()!`)이나 갈래 안 cancel이 쓰지 않은 결과를 해제했다: 'attempt to use null value' · 'double free'. 트리 · MIR 두 경로 같음 | 메모리 안전 | 시험 `memory/if_expr_result_early_return.cy` | 실행 | crash |
| N-91(2026-12-16, MIR never 대입 리뷰) | (2026-12-16 고침: `sema_expr.takeHiddenResult`가 갈래 결과의 읽기를 이동으로 표시해 `sema_move.seqPush`가 대기 피연산자로 잡음, `sema_alias`의 `_res`와 같음. Fable 리뷰로 더 고침: 이동 표시를 관리 타입만 하고, 잡을 때 `_seq`를 새로 두지 않고 그 숨은 지역을 다시 살림(`sema_move.seqHold`). 한 식의 갈래 결과가 120개 남짓에서 지역 한도에 걸리던 회귀. 시험 `memory/branch_results_many.cy`) 구조체 리터럴 필드의 `!else` 결과가 뒤 필드의 `suspend`에서 cancel되면 샌다: `W{b=rget(3) !else panic('x'), n=susp()}`가 'Reference cycle: ... `Res` x1'. `b=bget(1)` 직접 호출은 정상, `!else bget(9)`도 샌다. 트리 · MIR 두 경로 같음 | 메모리 누수 | 갈래 결과 지역(`_temp`)을 읽은 뒤 `.dead`로 두면서 읽기를 이동으로 표시하지 않아, 대기 피연산자가 약한 항목(`weak`)이 되어 hold · cancel pad에서 빠졌다. `?else` · `if` 식 · `or` 등 같은 꼴 9곳. 시험 `concurrency/fiber_cancel_init_branch_result.cy` | 실행 | 누수 panic |
| N-92(2026-12-16, N-91 고치는 중) | (2026-12-16 고침: `bc_gen.gen_lift`가 상자를 필드 계산 뒤 만듦, `gen_init_to`의 `new_box`) `^T{...}`의 필드 호출에서 fiber가 cancel되면 먼저 만든 상자가 샜다(`^Res{id=susp()}`). 트리 경로만, MIR은 피연산자를 먼저 계산해 정상 | 메모리 누수 | 상자 레지스터는 cancel pad가 모른다. 시험 `concurrency/fiber_cancel_init_branch_result.cy` | 실행 | 누수 panic |
| N-93(2026-12-16, MIR 열다섯 번째 조각 리뷰) | (2026-12-16 고침: `cte.evalSignedLiteral`의 `EvalInt`가 음수 리터럴을 `i64`로 읽고, `sema_switch.semaCaseCond`가 범위 끝값이 제어 타입에 맞는지 봄(`rangeBoundFits`). `r64`는 끝값을 `r64`로 평가하고 부호 없이 비교(리뷰가 찾은 회귀: 음수 리터럴 파싱을 고치자 `r64`의 `case -5..5`가 조용히 통과). 시험 `control_flow/switch_range_negative.cy` · `switch_range_bound_fit_error.cy`) 범위 case가 음수로 시작하면(`case -5..5`) 'Integer literal does not fit the target type.'로 컴파일되지 않았다. 좁은 정수 `switch`의 범위 끝값이 타입을 넘으면(`i8`의 `case 6..1000`) 비교 때 왼쪽 폭으로 잘려 `6..-24`로 맞았다. 트리 · MIR 두 경로 같음 | 컴파일러 결함 · 조용한 오동작 | 음수 리터럴은 `u64`로 파싱해 넘침. 범위 끝값은 `EvalInt`로 평가하고 타입 검사 없이 `bc_gen.genCompare`가 폭을 자름 | 컴파일 · 실행 | 오류 · 잘못된 갈래 |
| N-94(2026-12-17, MIR 제너레이터 조각 리뷰) | (2026-12-17 고침: `bc_emit.callRetSlotType`가 반환 타입이 `^Generator[...]`면 `?T` 크기까지 반환 칸을 잡음. 트리 `gen_call` · `gen_call_ptr` · `gen_call_union` · `gen_call_trait`과 MIR `genCall`이 씀. 시험 `concurrency/generator_values.cy`) 제너레이터 함수를 함수 값으로 부르면 프레임이 호출자의 지역을 덮었다: 'Retaining untracked heap object' abort, 'Generator is already running.'. `?T`가 1 레지스터인 제너레이터는 정상. 트리 · MIR 두 경로 같음 | 메모리 안전 | 제너레이터 몸체의 `chk_stk`는 반환 칸을 max(포인터, `?T`)로 잡는데(`emit.pushFuncBlockCommon`), 직접 호출만 그만큼 예약하고 간접 호출은 `sig.ret`(1 레지스터)만 예약했다 | 실행 | crash |
| N-95(2026-12-17, MIR `[..N]T` 조각) | (2026-12-17 고침: `bc_emit.mark_stack_ptr_bytes` · `may_hold_stack_ptr`가 `partial_vector`의 원소(8부터)를 표시. 시험 `types/partial_vector_stack_grow.cy`) 지역의 borrow를 담은 `[..N]&T`가 깊은 호출로 스택이 옮겨진 뒤 옛 스택을 읽었다: 42 대신 `6148914691236517205`, 'Integer overflow'. 트리 · MIR 두 경로 같음 | 메모리 안전 | 스택 이동 때 고칠 자리를 표시하는 두 함수가 `[N]T`만 보고 `[..N]T`를 건너뛰었다 | 실행 | 해제된 스택 읽기 |
| N-96(2026-12-17, MIR 인라인 조각 리뷰) | (닫힘 2026-12-20: 트리 경로를 지움(M5). MIR 경로는 옳음) 인라인된 몸체 안에서 멈춘 fiber를 cancel할 때 그 몸체의 pad 안(`@deinit`)에서 panic하면 트레이스가 `12:1 outer:` 한 줄로 뭉개진다: 위치는 callee의 것인데 이름은 바깥 함수, 중간 인라인 프레임이 없음. 재현 `/private/tmp/claude-501/s/157271946215/scratchpad/review_inline/probes/d1.cy` | 진단 | `bc_gen.gen_cancel_pads`가 pad를 몸체 뒤에서 `inline_ctx` 없이 생성해 pad 코드가 `inline_sites` 구간 밖에 놓이고 디버그 심볼의 프레임이 `cur_proc.id`가 된다. MIR은 pad 문장에도 inline site를 달아 펼친다 | 실행 | 잘못된 트레이스 |
| N-97(2026-12-17, MIR 호출 칸 배치 리뷰) | (2026-12-17 고침: `emit.pushFuncBlockCommon`이 반환 칸을 `callRetSlotType`으로 잡음. 시험 `concurrency/generator_returned_by_func.cy`) 제너레이터를 돌려주는 일반 함수(`fn make() -> ^Generator[...]`)를 부르면 호출자가 결과를 엉뚱한 레지스터에서 읽었다: 'Retaining untracked heap object' abort(Debug), 'Segmentation fault'(ReleaseSafe). 스택에 남은 값 덕에 우연히 통과하기도 함. 트리 · MIR 두 경로 같음 | 메모리 안전 | N-94 고침 뒤 호출자는 반환 타입이 `^Generator`면 반환 칸을 `?T` 크기로 잡는데, callee는 `func.info.generator`일 때만 넓혀 `base - 1`에 썼고 호출자는 `base - 2`에서 읽었다 | 실행 | crash |
| N-98(2026-12-17, MIR 호출 칸 배치 리뷰) | (닫힘 2026-12-20: 트리 경로를 지움(M5). MIR은 주소가 잡힌 목적지를 반환 칸에 두지 않음, 시험 `functions/call_dest_address.cy`는 이제 모든 빌드) `s = f(&s)`에서 `f`가 결과를 만든 뒤 도는 코드(지역의 `@deinit`)가 포인터로 `s`를 바꾸면 그 쓰기가 결과에 섞인다: `S{a=8, b=9}` 대신 `100 9`. 재현 `/private/tmp/claude-501/s/170231659952/scratchpad/review_frame/t/a7.cy` | 조용한 오동작 | `emit.beginCall`이 목적지 지역이 프레임 맨 위면 그 레지스터를 반환 칸으로 쓴다(`vm.c` `CHK_STK`의 'a = foo(&a)' 주석). 지역의 주소가 잡혔는지 보지 않는다 | 실행 | 잘못된 값 |
| N-99(2026-12-18, MIR wasm32 덮기) | (2026-12-18 고침: `bc_emit.pushCmp`의 포인터 · 함수 포인터 · enum 갈래가 8바이트 미만이면 양쪽을 `zext`, `bc_emit.push_is_zero`가 8바이트 미만 값을 넓혀 검사, VM `UnwrapNZ` · `ReleaseOpt`가 `uintptr_t`로 봄, `@unsafeCast(int, p)`가 모든 포인터를 `zext`. 드러낸 시험 `memory/move_scope.cy`(wasm MIR)) wasm32에서 4바이트 포인터의 `==` · `!=` · none 검사 · `.?`가 레지스터 위 절반까지 비교했다. 호스트 함수가 돌려준 포인터(`@scope_first`)의 위 절반에 앞선 값이 남아 `child != none`이 참이 되어, `scope`를 떠날 때 없는 fiber를 취소하다 'cast causes pointer to be null'(Debug)이나 'Reference cycle: ... `ScopeState` x1'(ReleaseSafe). 트리 · MIR 두 경로 같음(MIR이 프레임을 다르게 놓아 드러남) | 조용한 오동작 · crash | 4바이트 값은 레지스터 아래 절반만 쓰는 규칙(dev-notes 구현 함정 wasm32)인데 `cmp` · `is_zero` · `UnwrapNZ`는 64비트 전체를 본다. `R32`의 비교만 `zext`했다 | 실행 | 잘못된 분기 · crash |
| N-100(2026-12-19, MIR M4 롤백 리뷰) | (닫힘 2026-12-20: `growStackPrecise`가 base 없는 fiber 뿌리 프레임의 base를 ret 칸 위로 셈) 큰 구조체(`[8000]int` 필드)를 인자로 받는 fiber 진입 함수를 `resume`하면 VM이 'attempt to use null value'로 죽는다(`thread.zig` `growStackPrecise`의 `frame.base.?`). 트리 · MIR · `-Dno-inline` 모두 같다. 재현: `fn fib_body(a Big): suspend; ...`, `fiber fib_body(mk(3))`의 첫 `resume` | crash | 시작 전 fiber의 스택을 키울 때 프레임의 `base`가 없다고 봄(원인 미조사) | 실행 | crash |
| N-101(2026-12-19, MIR M4b 감사) | (닫힘, 2026-12-22: 선언 자리에서 '... has no size. It can not be the type of a parameter. ...', `sema_type.requireValueType`. trait 반환 타입과 `&&Shape`의 같은 panic도 닫음) `Dyn[T]`를 값으로 쓰는 파라미터 · 반환 · 지역 · 전역 타입이 sema를 지나 컴파일러가 'TODO: Dyn'(`sema_local.zig`) 또는 'TODO: .dyn_trait size'(`types.zig`)로 panic한다. 재현 `fn f(s Dyn[Shape]) -> int`. 트리 · MIR 두 경로 같음(코드 생성 전) | 컴파일러 결함 | 시그니처 검사가 크기를 요구하지 않는다(`requireSize`) | 컴파일 | crash |
| N-102(2026-12-19, MIR M4b 감사) | (닫힘, 2026-12-22: 선언 자리에서 '`Any` is not the type of a value. ...', `Any`는 `has_size`도 거짓이라 필드 · 옵션 · 벡터에서도 오류) `fn f(x Any) -> int`를 `f(3)`로 부르면 컴파일러가 'Expected .generic_trait, found .generic.'(`sema_func.zig`)로 panic한다. 트리 · MIR 두 경로 같음 | 컴파일러 결함 | | 컴파일 | crash |
| N-103(2026-12-19, MIR M4b 감사) | (닫힘, 2026-12-22: `sema_expr.checkNeverOperand`가 연산자의 피연산자를 검사, 변환 · `cunion` `==`의 문구는 `core.cy`, `if` 식의 `never` 가지와 `switch` 식의 첫 `never` 갈래는 다른 가지의 타입을 따름. 남은 것: `panic().?` · `panic()!`와 `g() !else 5`(`g`가 `!never`)의 문구. `switch` 대상이 `never`인 것은 이미 컴파일되고 실행 때 panic. 시험 `functions/never_operand_errors.cy` · `control_flow/if_expr_never.cy`) `never` 값이 맞지 않는 자리의 오류 문구가 내부 것이다: `float(panic())`은 'unsupported', `i32(panic())`은 'Unsupported: never', `s == panic()`(`str`)은 '`@eq` 인자' 오류, `panic() == 1`은 'Expected type `never`, got `int`.'. 구조체 안 `cunion` 필드의 `==`는 'Unsupported: U'(B5의 '`U` has no `==` operator.'와 다름). `switch`의 대상이 `never`면 트리 · MIR 모두 코드 생성에서 실패 | 진단 | | 컴파일 | 나쁜 문구 |
| N-104(2026-12-20, M5 리뷰) | (닫힘 2026-12-20: 직접 호출은 `call`로 VM 몸체를 부름(`bc_emit.pushCall`), 트리 때부터) 몸체가 있는 `#[extern]` 함수를 Cyber에서 직접 부르면 깨진다: `fn main(): print(add(1, 2))`는 메시지 없는 'error: EvalError', 다른 꼴은 'integer does not fit in destination type'(`thread.zig` `getStackOffset`, 트리는 'NoDebugSym' panic), 몸체에 루프가 있으면 멈춤. C에서 콜백으로 부르는 것은 옳다(`ffi/ffi.cy`는 콜백만 시험). 재현 `/private/tmp/claude-501/s/808907766064/scratchpad/review_m5/t/z1.cy` · `x3.cy` · `x4.cy`(`review_m5/src`에서 실행) | 오동작 | 미조사. 직접 호출이 `call_host`(`rt_relocations`의 `.func`)로 C 트램펄린을 거쳐 VM에 다시 들어가는 길 의심 | 실행 | 오류 · 멈춤 |
| N-105(같은 리뷰) | (닫힘 2026-12-20: `cgen.genExternToVmFunc`가 void 반환을 다룸, 트리 때부터) 반환이 `void`인 `#[extern]` 함수에 몸체가 있으면 TinyCC에 넘기는 C가 깨진다: '<string>:106: error: ';' expected (got "vbody")' 뒤 'Failed to compile c source.' panic. 재현 `review_m5/t/ext1.cy`의 `noret` | 오동작 | 트램펄린 C 생성이 void 반환을 다루지 않음(미조사) | 컴파일 | panic |
| N-106(2026-12-20, N-104 리뷰) | (닫힘 2026-12-20: `core.call`이 extern 함수 포인터 타입의 `extern_is_called`를 세움) `#[extern]` 함수(몸체 유무 무관)를 `spawn` · `fiber` 진입점으로 쓰면 C 디스패치가 묶이지 않아 'integer does not fit in destination type'(`c.zig` `performRtRelocations`) | crash | `@fiber_entry` · `@thread_entry`의 `@call`이 `semaCallPtr`를 거치지 않음 | 실행 | crash |
| N-107(같은 날, N-106을 고치다 찾음) | (닫힘 2026-12-20: `exec_auto`가 `cur_thread`를 되돌림) `spawn f().await()` 뒤 메인 스레드의 C 콜백(몸체 있는 extern)이 대부분 실행에서 C 연결 코드 안 segfault. `await`가 spawn 스레드를 기다리는 OS 스레드에서 직접 돌리면 `vmc.cur_thread`가 spawn 스레드로 남아 `host_ensure_thread`가 그 상태를 썼다 | crash(경쟁) | `exec_auto`가 `cur_thread`를 설정만 함 | 실행 | crash |
| N-108(같은 날) | (닫힘 2026-12-20: 걷기는 N-77 수정으로 바름. `host_call_func`가 panic을 두 번 처리하던 것(fiber를 떠난 뒤 trace를 다시 기록)을 빼고 보고 뒤 종료 코드 1로 끝냄(`callFunc3(.., false)`로 실행해 한 번만 처리). 콜백 안의 중단(`error.Interrupted`)은 콜백이 resume한 fiber를 떠나(`exitFibersTo`) C에 0을 돌려주고, 바깥 VM은 `CALL_HOST`가 돌아오자마자 멈춤(시험 `cli.zig` 'A stop in a C callback ...'). 함수 포인터 dispatch의 trace 이름(`debug.compactToStackFrame`). panic 시험은 프로세스가 끝나 behavior 밖, 손 시험) C 콜백(몸체 있는 extern을 C가 부름) 안의 panic이 trace를 기록하다 'integer does not fit in destination type' · 'integer overflow'(`thread.zig` `allocContextTrace`의 `getStackOffset`)로 죽는다. 콜백 안의 `suspend`('Cannot suspend across a host call.')도 같다. C가 아니라 Cyber가 몸체 있는 extern을 함수 값으로 불러도(`fp := f; fp(x)`, 값으로 넘긴 `spawn` · `fiber` · `s.start` 진입점) 같은 C 진입점을 거쳐 같고, 깊은 재귀는 N-77로 죽는다(2026-12-20 Fable 리뷰). 재현 `fn bad(a, b int) -> int: panic('x')`를 `test_callback(1, 2, bad)`로 | crash | 호스트 프레임(`callFunc2`)을 가로지르는 되감기. `host_call_func`는 원래 panic을 치명 오류로 끝냄(ffi.cy 주석의 TODO) | 실행 | crash |
| N-109(2026-12-20, 예제 `parser_monad.cy` 작성 중) | (닫힘 2026-12-20: 상자는 안 값의 타입 id로 표시하는데 `Func`는 함수 객체 자신의 표시라 겹쳤다. 이제 `Func`와 그것을 가리키는 참조(`^Func` · `^^Func` ...)의 상자는 제 참조 타입으로 표시하고(`types.boxMarkedByRef`, `mir_bc` lift) `@deinitObject[^Func]`가 안의 값을 푼다. `@destruct`의 `.ref` 갈래와 지역 해제(`sema_local.boxMark`)가 같은 규칙을 따른다. 지역 · 필드 · 리스트 · `Map` · 옵션 · 캡처 모두 같았다. 리뷰에서 `^^Func`가 `^Func`와 표시가 겹치는 회귀를 찾아 사슬 전체로 넓힘. Fable 리뷰가 `Object.downcast(^Func)`이 표시가 달라 늘 panic하는 회귀를 찾아 `downcast`도 표시 타입과 비교) `^`로 올린 `Func` 값이 풀리지 않는다: `var p F = \|x\| x > 1; g := ^p; print(g.*(3))`가 `true`를 찍고 끝에서 'Reference cycle: 1 heap object is still alive after the program ended: `Func` x1.'. 캡처도 다른 참조도 없어 순환이 아니다. 같은 값을 구조체에 담아 올리면(`^Box{f = p}`) 풀린다. 0.5.12 릴리스 바이너리(`build-599-c6c4e67`)에서 확인, 경로별 확인은 안 함 | 누수 | N-83과 같은 자리로 보임(`heap_value.zig`의 함수 값 소멸자). 원인 미조사. 재현 `repro/n109_lifted_func_leak.cy` | `true` | `true` 뒤 panic |
| N-110(같은 작성 중) | (닫힘 2026-12-20: 직접 캡처를 고침. `OpaqueFunc`가 아닌 `Func` 캡처는 `^T`처럼 retain해 pinned가 아님(`sema_local` 람다 분류). 예제의 우회를 걷어냄) `Func` 파라미터를 직접 캡처한 람다가 `OpaqueFunc`가 되어 돌려줄 수 없다: `fn wrap(pred F) -> F: return \|i\| !pred(i)`가 'Expected type `Func[fn(int) -> bool]`, got `OpaqueFunc[fn(int) -> bool]`.'. 같은 값을 구조체 필드에 담아 캡처하면(`b := Box{f = pred}`) `Func`로 남아 돈다. `project_closure_copy_capture.md` 5항(복사만 캡처한 람다는 `Func[F]`)과 어긋나고, 두 꼴의 결과가 다르다. 예제 `parser_monad.cy`가 구조체 `Fn[A, B]`로 우회한다 | 의미 정의 · 일관성 | 다른 클로저 값을 캡처하면 pinned로 보는 규칙(N-83 재현 주석)이 구조체 안의 클로저에는 적용되지 않는다. 어느 쪽이 맞는지 결정 필요: 직접 캡처도 복사(`Func`)로 하거나, 구조체 안의 클로저도 pinned로 하거나. 재현 `repro/n110_func_capture_opaque.cy` | 컴파일 · `false false` | CompileError |
| N-111(2026-12-20, N-109 · N-110 Fable 리뷰) | (닫힘 2026-12-20: `semaGeneratorPrologue`가 `isObjectLike()` 파라미터를 붙잡음, 시험 `concurrency/generator_func_param.cy`) `Func` 파라미터를 받는 `generator fn`이 함수 객체를 두 번 푼다: `generator fn g(f F) -> int: yield f(1)`을 `g(inc)`로 돌리면 Debug에서 `2` · `done` 뒤 'double free: ... freed: (Func) ... core `@freeObject(obj, 24)`'. 람다를 바로 넘기면(`g(\|x\| x + 1)`) 'Segmentation fault at address 0x0'(0.5.12도 같음). `^F` · `[]int` 파라미터는 괜찮다. 수정 전 `a7f00158`에서도 같다. 재현 `repro/n111_generator_func_param_double_free.cy` | 메모리 오류 | 보통 호출 규약은 객체 같은 파라미터(`^T` · `Func`)를 빌려주고 제너레이터는 끝에서 그것을 푸는데(`semaDestructLocal`), 프롤로그가 `isRefPointer()`만 retain했다 | `2` `done` | double free · segfault |
| N-112(2026-12-20, N-104~N-107 Fable 리뷰) | (닫힘 2026-12-20: CAS가 실패하면 상태를 다시 읽음, `sync.zig` `RWLock` · `SeqLock`) 여러 스레드가 extern 함수 포인터를 얻다(`zGetExternFunc`의 `RWLock.read_lock`) 가끔 영영 멈춤. 실패한 `cmpxchgWeak`를 옛 상태로만 되풀이해 다른 reader가 오가면 맞을 일이 없었다. `write_lock`도 같음 | 멈춤(경쟁) | | 실행 | 멈춤 |
| N-113(같은 리뷰) | (닫힘 2026-12-20: 컴파일 오류로 막음, `sema_call.entrySig`) 몸체 있는 `#[extern]` 함수를 `spawn` · `fiber` 진입점으로 쓰면 N-106 뒤로 C 디스패치 → `host_call_func` 안에서 몸체가 돌아, 100단 재귀는 segfault, `suspend`는 'NoDebugSym', panic은 'integer overflow'(N-77 · N-108 경로). VM 몸체로 돌리려면 함수 포인터 값이 C 진입점이라 손이 커 막았다. 이름으로 쓴 진입점만 막힌다: 함수 값(`fp := f; spawn fp(x)`)과 `s.start(f, {..})`는 sema가 몸체 유무를 모르고, 함수 값으로 부르는 평범한 호출(`fp(x)`)도 같은 C 진입점을 거치므로 N-77 · N-108에 남는다(Fable 리뷰) | crash | | 실행 | crash |
| N-114(같은 리뷰) | (닫힘 2026-12-20: `core.start_thread`가 옮기기 전에 스택을 키움) `spawn`의 인자 · 결과가 새 스레드 스택(511칸)보다 크면 `@memcpy`가 끝을 넘겨 써 'resize of invalid memory' · segfault · 'cast causes pointer to be null'. N-100의 spawn 판 | 메모리 오류 | | 실행 | crash |
| N-115(같은 리뷰) | (닫힘 2026-12-20: `declareType` 뒤에 다시 찾음) `cgen.genFuncForwardDecl`이 잡아 둔 심볼 표 포인터에 `declareType`이 표를 키운 뒤 씀: `?int`를 돌려주는 extern 몸체에서 끝에 'write after free' | 메모리 오류 | | 실행 | write after free |
| N-116(같은 리뷰) | (닫힘 2026-12-20: `.result` 선언이 `error` 타입도 선언) `!int`를 돌려주는 extern 몸체가 컴파일러 panic 'Missing csym: error'(`cgen.declareType`의 `.result`) | 컴파일러 결함 | | 컴파일 | panic |
| N-117(2026-12-20, M5 Fable 리뷰) | (닫힘 2026-12-20: 호출 결과의 스칼라 필드는 작은 임시값으로 복사하고 결과를 그 자리에서 끝냄, `mir_lower.lowerOperand`. 직접 필드 읽기만 덮는다: `mko(i).?.x` · `mkr(i)!.x` · 관리 타입 · `mk(i).get()` · `mk(i).pad[i]`는 여전히 'too large'이고 0.5.12도 같다) M5 회귀: 한 문장의 큰 호출 결과 필드 읽기 여럿(`mk(0).x + ... + mk(8).x`, `[8000]int`)이 문장 끝까지 임시값을 잡아 'too large'. 트리 경로는 컴파일했다 | 회귀 | | `36` | CompileError |
| N-118(같은 리뷰) | (닫힘 2026-12-20: `mir_lower.lowerStmt`가 `breakpoint`를 냄) IR `breakpoint` 문(`@breakpoint()`)을 MIR이 내리지 않아 쓰면 'Internal error'. 스크립트는 `checkIntrinsicUse`가 막아 닿지 않았다 | 컴파일러 결함(잠재) | | | |
| N-119(2026-12-20, N-85 Fable 리뷰) | (닫힘 2026-12-20: `sema_borrow.holdRefTarget`이 참조로 바로 읽는 필드도 숨은 지역으로) 람다가 잡은 `p ^P`의 `&&p.x`가 'Expected parent local.'. `&&p.*.x`는 됐다. 전역 `^P`의 `&&G.x`도 같았다. N-85 전부터 | 컴파일러 결함(거절) | | `202` | CompileError |
| N-120(2026-12-20, `s.spawn` 시험 중) | (닫힘 2026-12-21: `undef`로 선언한 관리 타입 지역은 첫 대입 전까지 죽은 상태(`sema.Local.undef_init`, 이동된 지역과 같은 길). 첫 대입은 해제하지 않고, 값 없이 읽거나 바깥 블록에서 대입하면 컴파일 오류, `*x`는 값이 생긴 것으로 본다. 시험 `memory/undef_local*.cy`, `concurrency/spawn_undef_future.cy`) `var fut Future[T] = undef` 뒤 `fut = spawn f()`처럼 관리 값을 대입하면 대입이 정의되지 않은 옛 값을 해제한다. Debug에서 `heap.checkDoubleFree`의 'attempt to use null value'. `s.spawn` 전부터(HEAD에서 재현). 재현: `fn plain() -> int:` 안의 `var fut Future[Map[str, int]] = undef` · `fut = spawn build(3)` | 컴파일러 결함 | | | panic |
| N-121(2026-12-21, `s.spawn` verify 중) | (닫힘 2026-12-21: 바인딩 `@new_buffer_undef`가 할당과 함께 길이를 쓴다. 원인은 `RawBuffer.@init` · `new_slice_buffer` · `@init_astr_undef` 등이 `@new_object_undef` 호출과 길이 대입을 따로 해서, 호스트 호출 직후의 정지(vm.c)가 길이 없는 버퍼를 sweep에 남긴 것. 회귀 시험 lib 'A stop right after a buffer is allocated frees the buffer with its length.') lib 시험 'cl_vm_interrupt stops a peg match without a failed match.'가 가끔(ReleaseSafe 30번에 2번) Bus error로 죽고, 시그널 처리기가 다시 fault를 내면 멈춘다. Debug 스택: `handleStop` → `handleInterrupt` → `thread.panic` → `freeHeapPages` → `destroyObject` → `Heap.freeBigObject` → `Allocator.free`에서 fault. interrupt가 peg 매칭 중 닿을 때 이미 풀린 큰 객체를 다시 푸는 것으로 보인다. `s.spawn` 전부터(HEAD worktree에서 재현) | 런타임 결함(경쟁) | | | Bus error · 멈춤 |
| N-122(2026-12-21, 예제 `tree_size.cy` 리뷰) | (닫힘 2026-12-21: 조상 취소 체인 `FutureSyncState.parent`, 먼저 취소된 future의 `await`는 취소를 기다림, `project_scope_spawn.md` 끝 절, 시험 `concurrency/scope_spawn_cancel_deep.cy`) 깊게 중첩된 `s.spawn`(스레드 안의 scope가 다시 `s.spawn`)에서 바깥 scope의 deadline · 취소가 아래 단계에 늦게 닿는다. 취소 요청은 직계 자식 스레드의 상태(`FutureSyncState.cancel`)에만 쓰이고, 손자는 제 부모가 자기 scope의 `run`에서 그 요청을 보고 다시 취소할 때 받는다. 부모가 큐 작업을 돕거나 계산 중이면 그동안 아래가 계속 돈다. 재현: `review_tree/syn.cy`(depth 12 fan 2, `timeout(50ms)`가 전체 스캔과 같은 1.66s). 고칠 길: 자식 상태에 조상 상태를 이어 `cancelRequested()`가 조상 체인을 보게 한다 | 런타임 한계 | | | 지연 |
| N-123(같은 작성 중) | (닫힘 2026-12-21: `for xs \|&&x\|`를 파서가 색인 반복으로 풀고 본문 처음에 `x := &&xs[i]`, 끝에 `_ = x`를 둔다(`ForRangeStmt.ex_iterable`, sema `checkExIterable`). 리스트 · 벡터의 복사 캡처 필드 대입은 컴파일 오류(`Local.elem_copy`). 시험 `control_flow/for_iter_ex_borrow.cy` 외 여덟) `for xs \|d\|: d.path = ...`가 복사본의 필드만 바꾸고 아무 오류 없이 지나간다(원소는 그대로). 원소를 고치며 도는 캡처(`\|&&d\|`)는 없어 'Expected a variable name in `\|x\|`.' 파싱 오류다. 예제는 `for 0..xs.len() \|i\|: xs[i].path = ...`로 썼다 | 언어 마찰 | | | 조용한 오동작 |
| N-124(2026-12-21, N-59 리뷰) | (닫힘 2026-12-22: main panic · 중단은 `handleInterrupt`가 spawn 스레드를 멈춘 뒤 정리하므로 안전했다. 실제 구멍은 프로그램 끝의 순환 panic으로, `VM.checkCycles`가 스레드를 멈추지 않고 힙을 쓸고 `runCleanups`를 불렀다. 이제 먼저 `stopSpawnedThreads`를 부른다. future를 버렸을 때와 순환 안의 객체가 쥐고 있을 때 모두 크래시했다. `os_watch`도 같은 길로 닫힘(코드 근거, 수정 전 크래시는 재현 못 함). 시험 `concurrency/ref_cycle_live_thread.cy`) (처음 적은 추정) `Process`의 메서드(`procOp`)가 `procLookup`으로 받은 raw `*CmdProc`를 표 잠금 밖에서 쓰며 막힐 수 있다(`read_line` · `wait`). 그 사이 다른 스레드의 정리(main panic의 `runCleanups`)가 `procCleanup`으로 해제하면 use-after-free. N-60의 `Process` 판. `os_watch`의 `lookup`도 같은 꼴인지 볼 것 | use-after-free(종료 경로) | 사용 중 표시 없이 해제 | abort(134) | 미확인 |
| N-125(2026-12-21, N-59 재리뷰) | (열림, 기존) `@new_thread` 뒤 인자의 `@send`가 panic하거나 스레드 시작이 실패하면 그 `Thread`가 해제되지 않는다(Debug 'leaked ... thread.zig'). 재현 `rev59b_cases/f2.cy` · `f3.cy` | 누수 | 시작 전 실패 경로에 `deinit`이 없음 | leaked | 같음 |
| N-126(2026-12-21, N-59 리뷰) | (열림, 설계) 사용자 `@send(dst)`가 만든 자원(다시 연 `File`, `os.trap`)은 보내는 스레드의 정리로 잡힌다. 보내는 spawn 스레드가 그 뒤 panic하면 받는 쪽이 쥔 fd가 닫히고(번호 재사용으로 다른 파일에 쓰일 수 있음), 받는 스레드의 panic은 그것을 정리하지 않는다. main이 보낸 것도 같다. 재현 `rev59_cases/b4.cy`의 부모를 panic하게 바꾼 꼴 | 자원 소유 | 정리의 owner를 옮기는 길이 없음. `File` · `Trap`에 owner를 `dst`로 옮기는 `@send`를 두는 것이 근본. 그 대가로 결과 drop 전 disown이 결과가 쥔 자원을 결과 `@deinit`의 panic에서 정리하지 않는 것(`rev59d_cases/d1af.cy`)도 이것이 풀리면 되돌릴 수 있다 | 다른 파일에 쓰기 | 같음 |
| N-127(2026-12-14, 0.5.11 리뷰 후보) | (닫힘 2026-12-22: 원소가 값 크기 한도보다 크면 `sema_init.LargeLit`이 힙의 `[]T`에 넣는다(`Slice.@lit_new`). 단순 원소는 `min(32, 65535 / 크기)`개씩 조각 벡터에 모아 `@lit_push_span`으로 옮기고, 호출이 든 원소는 하나씩 `@lit_push`로 넣으며 그 식의 숨은 지역을 바로 끝낸다(f5d93cc8 · e5934ece · f42e17fa, `project_compiler_limits.md` "큰 리터럴". 시험 `types/literal_large*.cy`. Fable 리뷰 두 차례가 조각 벡터의 옛 원소 누수, `@lit_push` 인자의 참조 누수, 2047바이트 넘는 원소의 조각 한도, 식별자 원소 10만 개 0.8초 · 1.5 GB를 찾아 고침) 리스트 · 맵 리터럴의 원소가 먼저 프레임 벡터 `[N]T`라 65535바이트(정수 8191개)를 넘으면 컴파일 오류였다. 남은 것: 한도 아래에서 원소마다 호출이 있으면 약 250개부터 'Too many local variables', 원소마다 호출 · 분기가 있으면 MIR 배정(`mir_bc.assignRegs`)이 원소 수의 제곱(5만 개 1.1초 · 2.8 GB, 문장으로 써도 같음), 복사할 수 없는 원소와 지역에 담는 span 리터럴은 한도를 그대로 둠 | 맞는 프로그램 거부(자원 한도) | 리터럴이 언제나 프레임 벡터를 거침 | 컴파일 오류 | 같음 |
| N-128(2026-12-14, 0.5.11 리뷰 후보) | (닫힘 2026-12-22: sema `semaArithLeft`가 왼쪽 가지를 모아 안쪽부터 반복으로 분석하고(a15b7059), `mir_lower.lowerChainLeft`가 64단 넘는 체인을 반복으로 낮춘다(3cadbd43). 한도는 파서(약 990항). lib-test `A chain of 900 arithmetic operators compiles on a 4 MiB stack.`, `project_compiler_limits.md` "산술 체인". Fable 리뷰 두 차례가 256항 미만 출력 동등성과 29가지 형태의 낮추기 동등성을 확인) `a + b + c ...`가 sema의 왼쪽 재귀로 257항부터 중첩 한도 오류였다. sema만 풀면 MIR 낮추기 재귀가 Debug 16 MiB worker(`cy.eval`)에서 800항부터 크래시였다(리뷰가 찾음). 남은 것: `const X = Y + Y + ...` 초기값은 cte가 재귀해 Debug 4 MiB에서 250항, 16 MiB에서 990항이 넘친다(전부터), `str` `+` · 연산자 메서드 체인은 단마다 숨은 지역이라 약 250항에서 지역 한도(N-127 남은 것과 같은 뿌리), `and` · `or`는 단마다 중첩 한 단 | 맞는 프로그램 거부(자원 한도) · 호스트 crash(잠재) | 왼쪽 결합 트리를 재귀로 도는 sema · MIR · cte | 컴파일 오류 | 같음 |
| N-129(2026-12-22, N-101 리뷰) | (닫힘, 2026-12-22: `sema_type.requireFuncTypeArg`가 `Generator` · `Func` · `OpaqueFunc`의 인자를 검사) 함수 타입이 아닌 인자의 `Generator[int]`를 파라미터로 쓰면 컴파일러가 'Expected .func_ptr, found .int.'(`mir_lower.zig` `generatorNextType`)로 panic한다. 재현 `fn f(x Generator[int])`. `Func[int]`는 문구 없이 'error: EvalError'만 낸다 | 컴파일러 결함 | 템플릿 인자가 함수 타입인지 검사하지 않는다 | 컴파일 | crash |
| N-130(2026-12-22, N-101 리뷰) | (닫힘, 2026-12-22: `reportDeclParent`가 이유별 문구. 묶이지 않은 템플릿 파라미터의 자리표시자를 `Any`에서 `dependent`로 바꿔 사용자가 쓴 `Any`와 구분) `fn (&Dyn[Shape]) foo()`처럼 `Dyn`을 수신자로 선언하면 'CompileError: TODO'(`sema_resolve.zig` `ensureDeclNamePath`). `Set[Any]` · `Map[str, Any]`의 'Error: FoundDependentType'도 내부 문구가 새는 같은 부류 | 컴파일러 진단 |  | 컴파일 | 문구 |
| N-131(2026-12-22, N-130 리뷰) | (닫힘, 2026-12-22: 이월한 타입이 풀리지 않으면 그 사이 새로 펼친 것 중 풀리지 않는 심볼 · 함수를 `Chunk.dropped_syms` · `dropped_funcs`로 옮김, `compiler.dropFailedExpansions`. 리뷰가 찾은 변형(다른 오류로 먼저 멈춰 `Set[Any]`가 예약만 된 뒤 그 메서드 `text`가 남음)도 고침. 이월 단계 뒤 `compile_seq`를 올려 같은 실패가 연달아 와도 제 오류를 냄. 원인은 추측대로 확인. 뒤쪽 `Map[str, Any]`는 세션 차이가 아니라 파일 모드도 같아 N-132로 옮김. 시험 `modules/cy_session_failed_template.cy`) 세션(`persist_main`)에서 `fn f(x Set[Any])`가 실패한 뒤 유효한 다음 입력(`a + 1`) 하나가 'The template could not be expanded with these arguments because of an earlier error.'로 실패한다. 그다음은 정상(N-130 전에는 세션 끝까지 'FoundDependentType'). 실패한 컴파일이 남긴 `Map[Any, bool]`을 `resolveCarriedTypes`가 다시 풀다 오류를 올리는 것으로 보인다(추측). 또 세션에서는 `fn f(x Map[str, Any]) -> int`가 오류 없이 통과한다(파일 모드는 오류) | 컴파일러 결함(세션) | 실패한 인스턴스의 이월 | 컴파일 | 유효한 입력 거부 |
| N-132(2026-12-22, N-131 확인 중) | (닫힘, 2026-12-22: `sema_type.requireHeldTypes`가 core 구조체 템플릿의 타입 인자를, `requirePointee`가 `^T` · `&T` · `Ptr[T]`의 대상을 검사. trait 선언 안의 `&Self`도 거부(`Self`가 trait 자신이라 구현할 수 없던 선언). 확인 중에 `[]Shape{Sq{w=1}}`의 컴파일러 panic('TODO: .generic_trait size')도 찾아 함께 닫음. 시험 `types/unsized_type_args.cy`) 크기 없는 타입을 넣은 템플릿 인스턴스가 선언만 있으면 통과한다: `fn f(x Map[str, Any]) -> int`, `fn f(x []Any)`, `type T: m Map[str, Any]`. 값을 만들 때(`Map[str, Any]{}`, `f({})`)에야 'The type `Any` has no size. It can not be the type of a field.'가 난다. 파일 · 세션 모두 같다. `Set[Any]` · `?Any`는 선언에서 오류 | 컴파일러 진단 | 템플릿 인자의 크기를 선언에서 검사하지 않는 것으로 보인다(코드 미확인) | 컴파일 | 늦은 오류 |
| N-133(2026-12-22, N-79 리뷰) | (2026-12-22 고침: 자리를 인자 뒤에 찾음, `sema_move.finishGlobalTake`, 시험 `memory/global_take_after_args.cy`) 우변이 참조를 바꾸면 `Map` 쓰기와 `<<`의 값이 옛 객체로 가서 사라진다: `R.m['a'] = swap()`, `R.xs << swap()`(`swap`이 `^T` 전역 `R`을 바꿈), `^Map`을 거친 `R.mm[k].*[k2] = swap()`도 같다. 필드 · 리스트 원소 대입은 새 객체에 쓴다. 메모리는 안전 | 조용한 오답(드묾) | `&&` 수신자를 꺼내 두는 `sema_move.takeGlobal`이 인자 전에 자리를 정한다(`checkWrite`가 참조를 잡음) | 새 객체에 씀 | 옛 객체에 씀 |
| N-134(2026-12-22, 0.5.13 준비) | (2026-12-22 고침: 선언 역순으로 소멸하고, 소멸한 전역을 쓰면 panic(`vm.zCheckGlobal`). REPL이 입력마다 전역을 소멸해 다음 입력이 'Double free'로 죽던 것도 같은 뿌리로 고침, `project_program_deinit_order.md` 끝 절, 시험 `memory/global_deinit_order` 등) 프로그램 끝에서 전역을 선언 순서로 소멸하므로, 뒤 전역의 `@deinit`이 앞 전역에 쓰면(`global DONE []int = {}`, `global G D = ...`, `@deinit`에서 `DONE << 1`) 이미 소멸한 리스트에 넣는다. 0.5.12 뒤 HEAD(`b9348c11`)도 같음. 순서를 바꿔 선언하면 정상 | 메모리 안전(종료 때만) | `emit_chunk_deinit_func`가 전역을 선언 순서로 소멸 | 정상 | 'Reference cycle: ... `RawBuffer` x1', 또는 'Double free.' |
| N-135(2026-12-22, N-134 리뷰) | (열림) 불러온 모듈의 힙 값 전역은 세션의 panic 뒤, 또는 세션이 아닌 VM의 다음 eval에서 `cl_vm_reset` 전까지 쓸 수 없다. `use`를 다시 해도 초기화하지 않는다. 안전한 panic이고, 전에는 use-after-free | 한계 | `rt_inited`가 스윕 뒤에도 남음(`global_init.runsInit`) | panic | 같음(추정) |
| N-136(2026-12-22, N-133 리뷰) | (열림) 제자리 호출의 인자가 빌림을 돌려주는 호출이고 그 안에서 받는 쪽 참조를 바꾸면 값이 옛 객체로 간다: `R.xs.append(viewx(&loc))`(`viewx`가 `R = mk()` 뒤 `b.span()`). `L[0].xs.append(vf(&loc))`에서 `vf`가 `L` 앞에 넣으면 돌려놓는 자리가 새 원소라 그 원소의 리스트를 덮어쓴다. 전부터 있음. 메모리 오류는 보지 못함 | 조용한 오답(드묾) | 빌림은 `_seq`에 담을 수 없어 인자가 `finishGlobalTake` 뒤에 돈다 | 옛 객체에 씀 | 같음(추정) |
| N-137(2026-12-22, N-133 리뷰) | (열림) 전역의 필드 `R.b`에 부른 `&&self` 메서드가 suspend한 채 fiber가 취소되면 `R.b`가 빈 값으로 남는다. 전부터 있음 | 값 유실(취소 때만) | 취소 경로가 `sema_move.restoreGlobal`의 되돌리기를 하지 않음 | 빈 값 | 같음(추정) |
| N-138(2026-12-22, N-133 리뷰) | (열림) 사용자 `@index_addr`가 돌려준 자리의 제자리 호출이 늘 panic이다: 전역 `v`의 `v[0].arr << 4`가 'Cannot change `v[0].arr` while a call or a loop up the stack borrows `v`'. 전부터 있음 | 멀쩡한 코드 거부 | `@index_addr`의 수신자 표시가 문장 끝까지 남음(추정) | panic | 같음(추정) |
| N-139(2026-12-22, N-124 리뷰) | (열림, 코드 읽기) `VM.stopSpawnedThreads`가 스레드를 멈추는 동안 호스트가 `cl_vm_interrupt`를 부르면 그 요청이 지워진다. eval이 panic으로 끝나는 중이라 영향은 작다 | 중단 요청 유실(드묾) | 플래그를 2로 바꾼 뒤 값을 보지 않고 0으로 되돌린다. 2일 때만 되돌리면 된다 | 재현 없음 | 같음(추정) |
| N-14(같은 리뷰) | (2026-12-10 고침: `semaAccessFieldName`이 `cunion`을 가리키는 참조를 한 번 풀고, `semaAssignToAccessStmt`가 case 대입을 offset 0 `set_field`로) `ur := &u; ur.a`(`u` cunion)가 'Type `U` does not have a field named `a`.' | 컴파일러 결함(거절) | `semaAccessFieldName`의 `c_union` 갈래가 값 타입일 때만 탄다 | 실행 확인 | 미확인 |
| N-15(같은 리뷰) | (2026-12-10 고침: 메서드 찾기는 `derefToOneRef`의 바탕 타입을 보고, 대입은 임베딩 멤버로 `semaField` 후 되풀이. 두 겹 임베딩은 남김) 임베딩 멤버가 `^H` · `&H` 너머에서 읽기만 된다. `h.ea()`는 'Can not find the symbol `ea` in `^H`.', `h.a = 8`은 'Field `a` does not exist in `^H`.' | 컴파일러 결함(거절) | 메서드 · 대입 경로의 `has_embeddings`가 참조 타입을 보지 않는다 | 실행 확인 | 미확인 |
| N-16(2026-12-09, N-11 · N-12 리뷰) | (2026-12-13 남은 꼴 고침: callee 지역 필드 · 옵션 · `for` 캡처(`deepRef` · `alias_deep_locals`), trait 객체 결과는 지역 · 인자 보관 시 컴파일 오류, `!else \|e\|:` 블록 결과 인자. 오탐 둘은 남음, `project_alias_exclusivity.md` 끝 절) `scope` 함수가 돌려준 빌림의 남은 꼴(재현 `/private/tmp/claude-501/s/789359087698/scratchpad/review2/`). callee 검사 우회: 지역 구조체 필드 `b := B{p=&hr.next.?.xs[0]}; return b.p`(i2 · i15), 옵션 지역 `o := hr.next.?.opt(); return o.?`(i11), `if o \|v\|` · `for ... \|&x\|` 바인딩(i12 · i17), `?else` · `if` 식 안의 `scope` 호출(i19 · a4). 호출자 표시 누락: `&^H` 값 인자 `p := &h; first_of(p)` · 매개변수 `hr`(b1 · c2), 중첩 `first_of(href(&w))`(c9), 원소 `first_of(&hs[0])` · `&m['a']`(c4 · c5, 조용히 target을 버림), trait 객체 `d.fst()`(g4), `if` 식 갈래(c12 · d3), `if (opt_of(&h)) \|r\|`(c14). 일부 고침(2026-12-09, 호출자 쪽): `&^H` 값 인자 · 원소 · `if` 식 · 캡처는 표시, 중첩 호출은 컴파일 오류, 곁에 callee i19 · a4 · i12. 남음: trait g4, callee i2 · i15 · i11 · i17, 상수 아닌 인덱스 `first_of(&hs[i+1])`는 오류(재현 `scratchpad/review3/`). 또 고침(2026-12-09): 같은 문장 뒤쪽 호출 `r, k := first_of(&h), grow(h2)`, 뒤쪽 인자 `take(first_of(&h), grow(h2))` · 갈래 값 · 구조체 인자, 바깥 `?&T` · 구조체 지역 `out = r` · 갈래 값 `out = if (c) r else r`, 곁에 갈래 사이 `later` 오탐. 남음: `!else \|e\|:` 블록 결과 인자, `ident(if (c) &h.xs[0] else first_of(&h))` 오탐(기존) | 건전성 구멍 · use-after-free | callee `deepRef`가 지역은 `AliasHold.deep`만 보고 필드 · unwrap · 바인딩을 따라가지 않는다. 호출자 `scopeReceiver`는 `&p`와 `^T` 값만 안다 | 해제된 `str` 읽기, Debug는 'integer does not fit' 134 | 같음(기존) |
| O-15 | `#[bind]` 함수 값 호출의 집합 밖 오류 이름이 `else` 없는 `switch`에 닿음 | 타입 불변식 위반 → 호스트 abort | `chk_err_set`이 직접 호출에만 | Zig 안전 검사 panic, 134 | 같음, 134 |
| O-16 | `[4]int{}`가 `[0]int`, `[2]int{1, 2, 3}`이 `[3]int` | accepts-invalid · 조용한 오답 | `sema_init.zig:354`가 타입을 원소 수로 바꿈 | 타입 이름 출력 뒤 OOB panic, 1 | 같음 |
| O-17 | 17 MiB 소스의 오류 위치가 mod 2^24, 맞는 프로그램은 16 MiB 이름을 못 찾아 실패 | 고정 폭 넘침 | `Token.init`의 무검사 시프트 | 13108:79, 13108:72, 종료 1 | 같음 |
| O-18 | 탭 · 공백 오류 문구가 반대 | 진단 | `parser.zig:302`가 기대값 대신 읽은 값을 봄 | 'Expected tabs …' / 'Expected spaces …' | 같음 |
| O-19 | 블록 lambda 20단이 2.8 s, 22단이 11.8 s | 성능 병리 | 재검사의 곱 2^(d+1) − 2 | 표(O-19) | 20단 3.0 s |
| O-20 | `const N = spin(3000000)` | 자원 제한 부재 | cte에 예산 없음 | 0.38 s, 종료 0 | 0.32 s, 종료 0 |
| O-21 | `Mixed{byte, int, byte}`의 셋째 워드 | 미초기화 읽기 | 좁은 필드의 나머지 바이트 미초기화 | `3` / `false` | 같음(2026-12-12 고침) |
| O-22 | `1 << 64`가 1 | C undefined behavior | `right & 0xff` | mod 64(aarch64) | 같음(aarch64, 배포판 x86_64도 같음) |
| O-23 | `h(get())`이 선언 순서로 `option` / `result` | 조용한 오답 | probe를 건너뛰는 인자 | 재현 | 같음 |

재현되지 않은 것은 없다. 다만 셋은 범위가 원래 보고와 다르다. O-17은 01장의 "오류 위치가 틀린다"보다 넓어서 맞는 프로그램이 컴파일되지
않는다. O-16은 07장의 "원소가 모자랄 때"보다 넓어서 넘칠 때도 타입이 바뀐다. O-3의 Linux 종료 코드는 06장 기록(139)과 달리 이번 실행에서는
134였다(Zig panic 뒤 abort. 해제된 메모리의 내용에 따라 segfault가 먼저 나면 139가 된다).

N-1은 결정 문서가 "남은 구멍"으로 이미 적은 것이라 엄밀히는 "알려진 구멍의 첫 실행 재현"이다. N-2는 F-273과 뿌리가 같지만 F-273은
쓰기와 스레드 종료 뒤의 dangling을, N-2는 두 스레드가 살아 있는 동안의 경쟁을 말한다. F-273의 행이 적은 첫째 후보(spawn 스레드의
관리 타입 전역 쓰기를 컴파일 오류로)는 N-2를 막지 못한다. 읽는 쪽이 spawn 스레드이기 때문이다.

플랫폼 차이는 동작이 아니라 관찰에만 있다. 해제 · 미초기화 메모리를 읽은 값(주소), abort의 종료 코드(segfault 처리기를 거친 경로에서
macOS는 2차 panic 뒤 SIGABRT 134, Linux musl 정적 빌드는 139. S-3), 경쟁 결과의 분포. 기능 차이는 S-2(`os.now()`) 하나다. 또 컨테이너 안에서는 stdout이 터미널이 아니어서 블록
버퍼링되므로, 프로그램 끝의 panic(stderr)이 앞의 `print` 출력보다 먼저 보인다(`closed_f43.cy`: macOS는 `end` 뒤 panic, Linux는 panic 뒤
`end`).

## 7. 결함 계통 분석

닫힌 242건과 열린 항목을 증상이 아니라 "어느 설계 선택이 그 결함을 가능하게 했는가"로 묶는다. 한 결함이 두 계통에 걸치면 더 가까운
쪽 하나에만 넣었다(F-11은 G가 아니라 M, F-158은 I가 아니라 B, F-166 · F-172는 A가 아니라 C). 건수는 표에 적은 닫힌 F 번호의 수이고, 열린
항목은 따로 적었다. 묶음의 근거가 되는 코드 위치는 각 소절에 있다(c2e4dbd0 기준, 코드 판독).

| 계통 | 설계 선택 | 닫힌 항목 | 건수 | 열린 항목 |
| --- | --- | --- | --- | --- |
| A. 단일 전진 통과 borrow checking의 규칙 누락 | borrow · move를 sema가 AST → IR 한 번의 전진 통과로 검사, CFG 위 dataflow 없음 | F-14 · F-25 · F-100 · F-105 · F-162 · F-164 · F-165 · F-167 ~ F-170 · F-173 · F-174 · F-182 · F-183 · F-194 · F-216 · F-221 · F-227 · F-228 · F-239 · F-257(건전성 구멍 22), F-260 · F-261 | 24 | O-3 · O-4, S-5 |
| B. 스택 이동 뒤 내부 포인터 | 스레드 스택을 연속 배열로 키우며 옮기고, `&T`는 그 안의 raw 주소 | F-01 · F-02 · F-10 · F-104 · F-136 · F-140 · F-156 ~ F-159 | 10 | 없음 |
| C. 사용자가 닿는 컴파일러 assert | 파서가 sema보다 넓게 받고, sema · bc_gen의 불변식 위반을 `panic`으로 처리 | F-12 · F-81 · F-89 · F-91 · F-92 · F-94 · F-103 · F-115 · F-117 · F-131 · F-149 · F-166 · F-172 · F-205 · F-223 · F-226 · F-238 · F-247 · F-250 · F-267 · F-270 | 21 | S-4 |
| D. 두 번째 해석기(cte) | 컴파일 타임 평가를 AST 해석기로 따로 구현 | F-20 · F-28 · F-112 · F-153 · F-197 · F-206 · F-207 · F-219 · F-242 · F-268 ~ F-272 | 14 | O-20 |
| E. 실패 원자성 없는 세션 컴파일 | `persist_main` 세션이 컴파일러 상태를 이어 쓰고, 실패한 컴파일을 되감지 않음 | F-04 · F-05 · F-114 · F-118 · F-120 · F-177 · F-199 · F-202 · F-203, 0.5.10의 'Func already completed' | 9 + 1 | S-7 |
| F. 라이브러리로 쓴 복사 · 소멸 의미 | `@copy` · `@destruct`를 core.cy 템플릿이 `type.info` 종류로 갈라 구현 | F-26 · F-74 · F-79 · F-102 · F-148 · F-155 · F-161 · F-175 · F-233 · F-249 | 10 | 없음 |
| G. 고정 폭 인코딩 | IR · 바이트코드 · 토큰 필드를 u8 · i16 · u16 · 24비트로 압축 | F-08 · F-09 · F-24 · F-147 · F-190 | 5 | O-17 |
| H. 좁은 값의 64비트 칸 | `i8` · `i32` · `byte` 등을 64비트 칸에 두고 나머지 비트를 정의하지 않음 | F-82 · F-84 · F-85 · F-86 · F-87 | 5 | O-21 |
| I. fiber 취소 패드 | 취소를 호출 지점마다의 cancel pad로 unwind | F-106 · F-107 · F-108 · F-110 | 4 | 없음 |
| J. 전역과 스레드 | 전역은 VM에 하나, 힙은 스레드마다, spawn은 인자만 검사 | F-188 · F-193 | 2 | O-1(F-273) · O-2 |
| K. 임시 끌어올림과 평가 순서 | sema가 임시를 앞 문장으로 끌어올림 | F-98 · F-176 · F-184 · F-191 | 4 | 없음 |
| L. 표면 문법의 우선순위 · 모호성 | Python에서 온 키워드 연산자와 C 계열 기호 연산자의 혼합, 괄호 없는 호출 · 타입 표기 | F-123 · F-154 · F-235 · F-244 · F-254 | 5 | 없음 |
| M. C로 쓴 VM의 undefined behavior · 플랫폼 상수 | `vm.c`의 정수 연산을 C 의미에 맡김, 아키텍처별 상수 | F-11 · F-99 · F-143 · F-152 · F-160 · F-220 · F-222 · F-258 · F-263 | 9 | O-22, S-1 · S-2 |
| N. 구문 자리에 둔 신뢰 경계 검사 | 권한은 위험한 구문의 열거(`deny_*`)로, FFI 결과 검사는 직접 호출 자리에만 | F-06 · F-130 | 2 | O-14 · O-15, S-6 |
| O. 단일 통과 안의 투기적 재분석 | 타입을 모르는 본문 · 인자를 한 번 분석해 보고 버린 뒤 다시 분석 | F-213 | 1 | O-19 · O-23, S-9 |

나머지(진단 문구, API · 문서 불일치, 기능 결손)는 계통이라 부를 만한 공통 원인이 없다. O-16(vector 리터럴)과 O-18(탭 문구)은 한 자리의
실수이고 계통에 넣지 않았다.

### 7.1 A. 단일 전진 통과 borrow checking

메커니즘. borrow 상태는 sema가 지역마다 공유 · 배타 계수로 들고 다닌다(`src/sema_borrow.zig:513` `bindBorrowLocal`, `:603`
`unbindBorrowLocal`). 지역에 담는 borrow는 `checkBindBorrow`(`:885`)가, 필드 · 원소에 넣는 borrow의 lifetime은 `checkFieldBorrowOutlives`(`:1135`)가,
shared borrow(`&T`)를 거친 쓰기는 `placeThroughShared`(`:773`) · `readThroughShared`(`:746`)가 본다. lifetime의 끝은 이름의 마지막 사용이다. 결정 문서는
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
근사해서, 지역에 담은 borrow에는 너무 짧고(O-3, use-after-free와 호스트 abort) 조건식의 borrow에는 너무 길다(O-4, 오탐). 정적 검사가 lifetime을
소스 텍스트로 근사하는 쪽의 오차는 안전 쪽으로만 난다(S-5, 주석 속 이름이 borrow를 늘림). 정적 lifetime과 동적 기록을 한 lifetime 모델로 잇는 것이
남은 연구 과제다.

### 7.2 B. 스택 이동 뒤 내부 포인터

메커니즘. 스레드 스택은 `Value` 배열이고 넘치면 새 배열로 옮긴다(`src/thread.zig:1368` `growStackAuto`, `:1449` `growStackPrecise`).
`&T`는 그 배열 안의 raw 주소다. 옮길 때 고칠 포인터를 찾으려고 bc_gen이 호출 지점마다 포인터 칸의 배치를 남긴다
(`src/bc_gen.zig:4179` `push_site_ptr_layout`, `:3036` `mark_stack_ptr_regs`). 이 stack map에 빠진 칸이 하나라도 있으면 옮긴 뒤 옛 스택을
읽는다.

결함이 생기는 꼴. 포인터가 놓일 수 있는 새 표현이 생길 때마다 stack map을 넓혀야 했다: main 프레임과 간접 호출(F-10), `&&T` 지역 · struct
안 포인터(F-104), pinned closure의 캡처(F-136), choice payload(F-140 · F-157), wasm32의 반쪽 레지스터(F-156 · F-159), 취소된 fiber의
프레임(F-158), 제너레이터 프레임(F-01 · F-02). F-140과 F-159는 특히 교훈적이다. choice의 같은 칸이 case에 따라 포인터이기도 정수이기도
해서, 태그를 보지 않고 고치면 정수 값을 바꿔 버린다. 그래서 칸마다 태그 조건을 함께 기록한다(0.4.11).

비교. Go는 1.3에서 segmented stack을 버리고 contiguous stack으로 바꿨고, 스택을 복사할 때 컴파일러가 낸 정밀한 pointer bitmap으로 포인터를
고친다. 같은 설계이고 같은 의무(모든 포인터 칸을 아는 것)를 진다. Go에는 태그 없는 union이 없어 F-140 꼴의 모호성이 생기지 않는다.
대안은 고정 크기 스택 + guard page(Rust 네이티브 스레드), 프레임을 힙에 두는 stackless coroutine, borrow를 (base, offset)으로 표현하는 것이다.
Cyber는 깊은 재귀와 많은 fiber를 같이 싸게 하려고 옮기는 스택을 골랐고, 그 대가가 이 계통이다. 0.4.13 이후 새 항목이 없으므로 지금
표현 집합에 대해서는 수렴한 것으로 보인다.

### 7.3 C. 사용자가 닿는 컴파일러 assert

파서가 받은 모양을 sema가 다 다루지 않거나(F-89 · F-92: 매개변수 · 캡처 자리의 이름 아닌 식), 선언 해석 중의 반쯤 만든 상태를 읽거나(F-205 ·
F-267 · F-270), 내부 불변식을 `std.debug.panic` · `unreachable`로 처리한(F-81 · F-94 · F-172 · F-226) 경로다. 임베딩 런타임에서는 컴파일러
panic이 호스트 abort다. rustc는 같은 상황을 ICE(internal compiler error)로 보고하고 컴파일을 끝내지만 별도 프로세스라 호스트를 죽이지 않는다.
Cyber는 같은 주소 공간이라 모든 AST 모양에 오류 경로가 있는 total한 sema가 필요하다. 0.4.4 ~ 0.4.5에서 이 계통을 몰아서 컴파일 오류로
바꿨고, 언어 서버(키 입력마다 치다 만 소스를 받음, F-117)가 이 경로의 퍼저 역할을 했다.

### 7.4 D. 두 번째 해석기

컴파일 타임 평가(cte)는 함수 본문의 AST 문장을 직접 해석한다(`src/cte.zig:30` `evalFunc`, `:60` `evalFuncBody`). 런타임은 같은 함수를
IR → 바이트코드 → VM으로 돈다. 두 구현이 같은 의미를 따로 구현하므로 어긋남이 조용한 오답이 된다: 복합 대입을 버림(F-20, 런타임 15, const
5), float × 정수 상수의 비트 재해석(F-197), 0 나누기 · overflow가 Zig panic으로 호스트를 끝냄(F-206 · F-219), `#var` 타입 무시(F-242), 템플릿
깊이 제한을 호출 깊이에 씀(F-268). 비교: Rust의 CTFE는 codegen과 같은 MIR을 Miri 계열 해석기로 돌려 의미를 공유한다. Clang의 constexpr
평가기(`ExprConstant.cpp`)는 Cyber처럼 AST 해석기이고 런타임 의미와 따로 유지된다. Zig의 comptime은 Sema가 ZIR을 해석하며 같은 분석기가
런타임 코드도 만든다. Cyber의 대안은 cte를 VM 위에서 바이트코드로 돌리는 것인데, 선언 해석 중(타입이 아직 다 정해지지 않은 때)에 코드
생성을 해야 한다는 순환이 걸린다. 의미만이 아니라 자원 제한도 두 번 구현해야 한다는 것이 O-20이다. VM의 fuel · interrupt · 스택 한도는
cte에 닿지 않는다.

### 7.5 E. 실패 원자성 없는 세션 컴파일

`persist_main` 세션은 앞 eval의 컴파일러 상태(심볼, 템플릿 인스턴스, 컴파일 타임 힙) 위에 다음 eval을 컴파일한다. 실패한 컴파일은 반쯤
만든 상태를 남긴다. 고친 방식은 대부분 되감기가 아니라 "다음 컴파일이 이어서 완성" 또는 "처음부터 reset"이었다(`src/compiler.zig:206`
`first_compile_failed`, `:219` `last_compile_failed`, F-119 · F-120의 "Complete what a failed compile left in caches"). 0.5.10의 고침(코드
생성 도중 실패한 컴파일 뒤 'Func already completed')도 같은 계통이다. 비교: Roslyn은 불변 `Compilation` 스냅샷에서 새 컴파일을 만들고,
rust-analyzer는 salsa의 revision 기반 질의 DB로 실패를 격리한다. `project_compile_alloc_failure.md` "남은 것"이 "컴파일을 세션의 사본 위에서
하는 쪽"을 후보로 적었다.

### 7.6 F. 라이브러리로 쓴 복사 · 소멸 의미

값의 복사 · 소멸은 컴파일러가 만든 glue가 아니라 core.cy의 템플릿이 `type.info`의 종류로 갈라 구현한다. 종류 하나를 빠뜨리면 그 종류는
비트 복사가 된다: `^Dyn` 복사가 retain을 빠뜨림(F-74), NoCopy 원소의 vector가 `no_copy`를 물려받지 않음(F-233), 지역 `^T`를 `^Dyn`으로
감쌀 때 `semaOwn` 없음(F-249), 필드 기본값의 전역 공유(F-175), `p.* = r`(F-161). Rust의 drop glue와 `Clone` derive, C++의 special member
function, Swift의 value witness table은 컴파일러가 모든 타입 종류에 대해 빠짐없이 만든다. 라이브러리 방식은 확장 가능하지만
`#switch`의 완전성(exhaustiveness) 검사가 없어 빠진 갈래가 조용히 기본 동작으로 떨어진다.

### 7.7 G · H. 표현 폭

G는 IR · 바이트코드를 작게 하려고 고른 필드 폭(지역 id u8, 점프 i16, 문자열 길이 16비트, `Init.nargs` u8)이 넘칠 때의 무검사 캐스트다.
닫힌 다섯은 모두 한계를 컴파일 오류로 보고하는 것으로 닫았다(`src/chunk.zig:654` `checkJump`, `src/sema_local.zig:280` 'Too many local
variables.', `docs/decisions/project_compiler_limits.md`의 한계 표). Lua가 레지스터 · 지역 수 한계를 컴파일 오류로 내는 것과 같은 선택이다.
같은 꼴이 토큰에 하나 남아 있다. 시작 위치 24비트(`src/tokenizer.zig:185`)는 formatter만 검사한다(O-17).
H는 좁은 정수를 64비트 칸에 두고 상위 비트를 쓰레기로 두는 표현에서 나왔다. F-82 · F-84는 상위 비트를 보는 연산(`/` `%` `>>`, float 변환)이
확장 없이 돈 조용한 오답이고, F-85 ~ F-87은 같은 표현에서 좁은 타입의 갈래(`**`, `~`, `Map` 키)를 아예 구현하지 않은 rejects-valid다. 고친
방식은 "쓰는 자리에서 확장"이다(`src/bc_gen.zig:2641` `gen_width_binop`, `:1419` `gen_i2f`). LLVM의 정수 type legalization(promote)이 같은
방식이고, RV64의 W 명령은 반대로 정의 자리에서 부호 확장해 정규형을 유지한다. 쓰는 자리 확장은 정의가 싸고 사용 자리를 모두 알아야 한다.
같은 선택이 struct의 칸에도 있어서, 좁은 필드가 든 워드의 나머지 바이트는 초기화되지 않았다(O-21, 2026-12-12 고침: 값을 만들 때 빈칸을 0으로). 레지스터에서는 모든 사용 자리가
컴파일러 안에 있지만, 메모리의 struct는 raw pointer · FFI라는 컴파일러 밖의 사용 자리를 갖는다.

### 7.8 I · J · K. fiber, 스레드, 평가 순서

I는 취소를 호출 지점마다의 cancel pad로 unwind하는 설계에서, 인라인이 패드를 잃거나(F-107) 패드 안의 `@deinit`이 다시 멈추는(F-106 · F-108)
경로다. 패드 안에서 스택이 옮겨지는 F-158은 B에 넣었다. C++ 예외의 landing pad와 같은 구조이고, Kotlin coroutine처럼 취소를 예외로 표현하지
않아 생긴 특수 경로들이다. J는 5절 O-1 · O-2다. F-188(spawn 결과를 부모 힙에 잠금 없이 복사)과 F-193(sync state 누적)은 값의 이동 경계에서
닫았지만, 전역이라는 두 번째 공유 경로는 열려 있다. K는 sema가 임시를 앞 문장으로 끌어올리며 왼쪽 → 오른쪽 순서를 바꾼 것이다
(`project_eval_order.md`가 왼쪽 → 오른쪽으로 정함). C는 피연산자 · 인자의 평가 순서를 정하지 않고, C++은 C++17이 일부 연산자의 순서를
정한 뒤에도 함수 인자 사이의 순서는 정하지 않았다. Java · C#은 정했다. Cyber는 정했으므로 끌어올림이 순서를 보존해야 한다는 의무가 생겼다.

### 7.9 M · N · O. 열린 항목이 드러낸 계통

M은 `vm.c`가 정수 연산의 의미를 C에 맡긴 자리다. C의 undefined behavior(0으로 나누기, `INT64_MIN / -1`, 폭 이상의 시프트, 범위 밖 float →
int)는 대상 명령의 동작이 우연히 같으면 드러나지 않다가 다른 아키텍처나 최적화에서 갈린다. 0.5.0이 나눗셈과 float 변환을 정의된 panic으로
바꿨고(F-220 · F-222), 시프트 횟수가 남았다(O-22, `src/vm.c:1741`, 2026-12-11 고침: 폭 이상이면 0으로 정의). Java · Go · WebAssembly처럼 언어 명세가 모든 정수 연산의 결과를 정하고
구현이 그것을 명시적으로 계산하는 쪽이 이 계통을 닫는 길이다.

N은 이번 재작성에서 이름이 붙은 계통이다. 신뢰 경계의 검사를 "경계를 넘는 모든 값"이 아니라 "경계를 넘는 것으로 알려진 구문"에 두었다.
권한은 `deny_raw_ptrs` · `deny_spawn` · `deny_ffi`가 각각 타입 · 키워드 · extern 호출이라는 구문을 막는 열거이고(F-06을 닫은 방식), 열거에
없는 효과인 컴파일 타임 파일 읽기는 통과한다(O-14, `src/builtins/meta.zig:577`). FFI 결과의 error set 검사는 직접 호출 자리에만 붙어, 함수가
값이 되어 넘어가는 경로를 놓친다(O-15, `src/bc_gen.zig:1757`). 면제 판정도 uri 이름과 `is_builtin` 둘로 갈려 있다(S-6). A와 같은 병이다.
검사의 단위가 구문이면 구문이 늘 때마다 빈칸이 생긴다. 대안의 계보는 capability다. 권한을 금지 목록이 아니라 전달되는 값으로 표현하면
(object-capability 모델. 08장 8절 1번이 `project_error_sets.md`의 R 채널과 이은 것) 받지 않은 권한은 구문과 무관하게 쓸 수 없다.

O는 03장 4.2가 "통과는 하나지만 국소적으로 투기한다"고 부른 패턴의 비용이다. 결과 타입을 추론하는 lambda는 본문을 검사해 보고 버린 뒤
다시 검사하고, overload는 후보마다 인자를 다시 분석하며, 모호성 검사는 probe로 후보를 맞춰 본다. 재분석이 중첩되면 곱으로 늘고(O-19),
재분석에 부작용이 있으면 건너뛰어야 해서 검사에 빈칸이 생기며(O-23, 닫힌 F-213은 반대로 템플릿 후보의 probe가 낸 거짓 모호 오류였다),
버린 분석의 흔적이 남는다(S-9). 대안은 분석을 부작용 없는 질의로 만들어 메모하는 것(rustc의 query 시스템이 가는 방향)인데, AST → IR을
한 통과로 만들며 문장을 끌어올리는 Cyber sema의 구조와 부딪친다.

### 7.10 설계자에게 주는 패턴

- 검사의 단위가 표면 문법이면 문법이 늘 때마다 구멍이 는다(A, C, L, N). 검사 단위를 작은 중간 표현이나 경계를 넘는 값 자체로 내리면
  구멍이 문법 수에서 IR 연산 수로 줄어든다.
- 표현을 아끼는 선택(옮기는 스택, 좁은 칸, 압축 필드, 라이브러리 복사 의미)은 모두 "모든 사용 자리를 안다"는 증명 의무를 남긴다(B, F, G,
  H). 의무를 기계적으로 만드는 장치(stack map 생성기, 완전성 검사, 한계 검사)가 생긴 뒤에야 계통이 수렴했다.
- 같은 의미를 두 번 구현하면 어긋난다(D). 의미만이 아니라 자원 제한도 두 번 구현해야 한다(O-20). 세션처럼 상태를 이어 쓰면 실패의
  원자성이 따로 필요하다(E).
- 의미를 구현 언어에 맡긴 자리는 그 언어의 undefined behavior를 물려받는다(M). 지금 값이 맞아 보여도 정의가 없으면 결함이다.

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
| 0.5.10(이번 재작성) | 학습 가이드 00 ~ 11장을 0.5.10 기준으로 다시 쓰며 한 소스 읽기와 재현 | O-14 ~ O-23, S-1 ~ S-12. 0.4.3 ~ 0.4.5와 같은 경로가 다시 열 건 남짓을 냈다 |

0.4.18(`docs/releases/0.4.18.md` 5행: 두 번의 `/code-review high`), 0.5.2(같은 문서 5행: `0.4..0.5.1` 전체 리뷰에서 15건), 0.5.6(0.5.2
리뷰에서 미룬 여덟 가지 F-239 ~ F-246), 0.5.7(149행: `/code-review xhigh`)이 보여 주듯, 0.4.18 이후에는 코드 리뷰가 발견의 주된 원천이 됐다.
리뷰는 특정 차분(diff) 범위를 읽으므로 "직전 기능이 만든 구멍"을 찾는 데 강하고, 탐침(0.4.16)은 "규칙의 빈칸"을 찾는 데 강했다. 건전성
구멍 23건 중 다수가 탐침과 리뷰에서 나왔고, 학습 가이드 단계의 발견은 crash와 wrong-code가 대부분이었다.

## 9. 닫힌 항목

분류별로 나눴다. "축"은 3절의 설계 / 구현이다. 행의 한 줄은 증상이고, 고친 방식과 테스트는 커밋과 `docs/releases/<릴리스>.md`에 있다.
옛 판(0.4.2 기준 장문 표)의 상세 서술은 git 기록(`git show 4c1687af:docs/study/10-findings-register.md`)에 남아 있다.

### 건전성 구멍 (23)

| 번호 | 내용 | 축 | 닫은 릴리스 · 커밋 |
| --- | --- | --- | --- |
| F-06 | `as[Ptr[int]] 8` 역참조로 스크립트가 프로세스를 죽임(호스트 옵션 `deny_raw_ptrs`로 닫음) | 설계 | 0.4.4 · `534a0a9d` |
| F-14 | borrow 매개변수를 받는 제너레이터의 use-after-return, `?&T`가 borrow로 취급되지 않음 | 설계 | 0.4.4 · `a7418c29` |
| F-25 | borrow 계수가 죽은 코드(과잉 거부와 과소 거부 동시) | 설계 | 0.4.4 · `77d3e881` |
| F-100 | 타입 경로 fiber 진입점이 borrow 매개변수 검사를 건너뜀 | 설계 | 0.4.9 · `83236a55` |
| F-105 | `Scope.start`가 borrow 인자를 검사 없이 받음 | 설계 | 0.4.9 · `ade55268` |
| F-162 | `&T` 캡처 클로저 · borrow 필드 struct가 블록 밖으로 탈출 | 설계 | 0.4.16 · `17bf7879` |
| F-164 | exclusive borrow 지역을 거친 borrow의 dangling | 설계 | 0.4.16 · `d196b605` |
| F-165 | borrow 담은 값이 option · if 식 · 필드 대입으로 lifetime 탈출 | 설계 | 0.4.16 · `d196b605` |
| F-167 | 이미 만든 `&&T`의 사용 자리 · 대입에 borrow checking 없음 | 설계 | 0.4.16 · `5f5a130a` |
| F-168 | exclusive borrow 담은 값 · 버퍼 속 borrow · 다주인 컨테이너(R1 · R3 · R4 · R5) | 설계 | 0.4.16 · `c864481d` |
| F-169 | `&T`를 거친 관리형 값 변경(R6) | 설계 | 0.4.16 · `12056a81` |
| F-170 | 여러 갈래 borrow 식이 주인을 잃음 | 설계 | 0.4.18 · `4afd6761` |
| F-173 | `scope` 함수가 갈래로 지역 borrow 반환 | 설계 | 0.4.18 · `4da2b11b` |
| F-174 | 갈래 borrow를 필드에 넣으면 첫 주인만 대여 | 설계 | 0.4.18 · `f4cca264` |
| F-182 | 템플릿 함수 호출의 인자 간 배타 충돌 미검사 | 설계 | 0.4.18 · `378d9213` |
| F-183 | `[N]&T`가 borrow 컨테이너가 아님 | 설계 | 0.4.18 · `26f2c7d8` |
| F-194 | borrow 컨테이너 구멍 일곱 | 설계 | 0.4.18 · `5061296c` |
| F-216 | 늦게 자리를 받은 컨테이너의 borrow가 마지막 사용 뒤 끝남 | 설계 | 0.4.23 · `394458a6` |
| F-221 | span `[&]T`를 거친 관리형 원소 쓰기 | 설계 | 0.5.0 · `516c4091` |
| F-227 | borrow payload choice가 `scope` 없이 반환 | 설계 | 0.5.3 · `c183d0d1` |
| F-228 | 제너레이터 변수 borrow가 `yield`를 건넘 | 설계 | 0.5.3 · `c183d0d1` |
| F-239 | 람다 · 함수 타입의 borrow 반환 미검사 | 설계 | 0.5.6 · `4dd9d718` |
| F-257 | `r := n?.name_ref()` 뒤 `n = none`이 통과 | 설계 | 0.5.7 · `f96d3c2d` |

### use-after-free · dangling 등 메모리 손상 (12)

| 번호 | 내용 | 축 | 닫은 릴리스 · 커밋 |
| --- | --- | --- | --- |
| F-02 | `yield`를 넘는 관리 타입 지역이 segfault | 구현 | 0.4.3 · `a2236c78` |
| F-10 | 스택 재할당 때 main 프레임 · 간접 호출 지점의 포인터 미패치 | 구현 | 0.4.4 · `c94f1569` |
| F-74 | `^Dyn[Trait]` 복사가 impl을 retain하지 않음 | 구현 | 0.4.4 · `e2a7515d` |
| F-93 | 컨테이너 범위 검사 누락으로 segfault · 조용한 메모리 손상(out-of-bounds, spatial) | 구현 | 0.4.5 · `0242bc25` |
| F-104 | 스택 이동 때 `&&T` 지역 · struct 안 포인터 미패치 | 구현 | 0.4.9 · `5f050c55`, 0.4.11(payload 칸) |
| F-128 | `^[]T` 복합 대입이 타입 검사 없이 메모리 손상(type confusion) | 구현 | 0.4.11 · `f62dbfe2` |
| F-136 | pinned closure 캡처가 스택 이동 뒤 옛 스택을 읽음 | 구현 | 0.4.11 · `a80b07ee` |
| F-156 | wasm32 스택 이동 때 4바이트 포인터 둘 든 칸 손상 | 구현 | 0.4.13 · `54b19355` |
| F-157 | choice 뒤 case의 벡터 payload 첫 원소만 패치 | 구현 | 0.4.13 · `6358b87b` |
| F-158 | 취소 패드의 `@deinit`이 스택을 옮긴 뒤 옛 스택 borrow | 구현 | 0.4.13 · `b506aa6f` |
| F-260 | 자리 주소를 인자보다 먼저 계산(맵 재해시) | 구현 | 0.5.8 · `375de22e` |
| F-261 | 전역 맵 borrow를 지역에 담기 | 구현 | 0.5.8 · `375de22e` |

### double free (9)

| 번호 | 내용 | 축 | 닫은 릴리스 · 커밋 |
| --- | --- | --- | --- |
| F-26 | `Array.append`가 복사해 `@deinit` 3회, NoCopy 원소 불가 | 구현 | 0.4.4 · `3979bb13`, 0.4.5 · `e46d0e39` |
| F-79 | 부분 move 뒤 멤버 재대입이 이중 파괴 · 누수 | 설계 | 0.4.4 · `96007fe5` |
| F-106 | `@deinit` 안에서 멈춘 fiber 취소가 `@deinit`을 한 번 더 부름 | 구현 | 0.4.9 · `46a0a4d1`, 0.4.11 · `a8bfc87f` |
| F-161 | `p.* = r`이 관리 값을 복사하지 않고 넣음 | 구현 | 0.4.15 · `e323ebaf` |
| F-175 | 필드 기본값이 global을 복사 없이 공유 | 구현 | 0.4.18 · `668ff8ea` |
| F-187 | `cyber-lsp` 쓰기 실패 시 응답 이중 해제, wasm32 overflow | 구현 | 0.4.18 · `3825c1e1` |
| F-233 | NoCopy 원소 vector가 비트 복사 | 설계 | 0.5.3 · `7a14a771` |
| F-249 | 지역 `^T`를 `^Dyn`으로 넣으면 이중 해제 | 구현 | 0.5.7 · `871b82dc` |
| F-251 | 중복 error set 선언 뒤 정리 segfault | 구현 | 0.5.7 · `62b1532a` |

### 조용한 오답 (37)

좁은 뜻의 wrong-code(컴파일러 · VM이 의미와 다른 코드를 냄)는 19건이다. 표준 라이브러리의 틀린 결과가 11건(F-71 · F-142 · F-150 · F-151 ·
F-160 · F-186 · F-198 · F-215 · F-218 · F-246 · F-266)이고, 정의된 의미 자체가 함정이어서 의미를 바꿔 닫은 것이 설계 축의 7건이다. 행의
한 줄 증상으로 나눈 것이라 경계는 근사다.

| 번호 | 내용 | 축 | 닫은 릴리스 · 커밋 |
| --- | --- | --- | --- |
| F-01 | 제너레이터 지역이 `yield`를 넘어 보존되지 않음(10, 11, 11) | 구현 | 0.4.3 · `a2236c78` |
| F-20 | cte가 복합 대입을 버림(런타임 15, const 5) | 구현 | 0.4.4 · `02f39e67` |
| F-21 | 오버로드가 선언 순서로 첫 후보를 고름(잔여는 O-23) | 설계 | 0.4.4 · `cf4aa84a` |
| F-23 | 템플릿 캐시가 비-Type 인자에서 조기 return(`Buf[1,47]`이 `Buf[1,45]`) | 구현 | 0.4.4 · `1ec8d581` |
| F-24 | 65536바이트 이상 문자열 리터럴 길이 잘림 | 구현 | 0.4.4 · `10f8290b` |
| F-71 | `int.parse('-5')` 오류, 빈 문자열이 0 | 구현 | 0.4.4 · `dfaab96a` |
| F-73 | `&&self` 메서드의 `Array` 필드 변경이 틀린 결과 · segfault | 구현 | 0.4.4 · `b8e9f759` |
| F-76 | 64비트 초과 정수 리터럴이 조용히 wrap | 설계 | 0.4.4 · `aeded5b1` |
| F-82 | 좁은 정수 `/` `%` `>>`가 상위 비트를 읽음 | 구현 | 0.4.5 · `7af466ad` |
| F-84 | 좁은 정수 → float 변환이 넘친 상위 비트를 읽음 | 구현 | 0.4.5 · `ea8e2044` |
| F-95 | 16진 리터럴을 float 목표가 10진으로 읽음, 위치 없는 오류(잔여는 O-9) | 구현 | 0.4.8 · `8d12090d` |
| F-101 | r64 ↔ float 변환이 부호 있는 경로를 거침 | 구현 | 0.4.9 · `ec426a11` |
| F-113 | URL import의 해석된 uri가 쓰레기 | 구현 | 0.4.10 · `be7f11c1` |
| F-121 | 범위식이 포함 끝 · 방향을 잃음 | 구현 | 0.4.11 · `64ac86bc` |
| F-123 | `not`이 뒤 식 전체를 받음(`not a and b`) | 설계 | 0.4.11 · `b6c7f713` |
| F-132 | `'\0'`이 0x22 | 구현 | 0.4.11 · `bf5967db` |
| F-135 | `{1, 'a'}`가 `{1, 97}` | 설계 | 0.4.11 · `5de6c83a` |
| F-140 | choice payload 칸을 태그 없이 포인터로 패치(정수 값 변조) | 구현 | 0.4.11 · `04e9a60f` |
| F-142 | `int.parse`가 넘침을 검사하지 않음 | 구현 | 0.4.12 · `59da874e` |
| F-147 | 원소 256개 이상 리터럴의 뒤 원소가 틀림(u8 `nargs`) | 구현 | 0.4.12 · `7a0c9015` |
| F-150 | `json`이 2^63 이상 `r64`를 음수로 | 구현 | 0.4.12 · `715ec6e7` |
| F-151 | 대문자 지수 JSON 오류 종류 | 구현 | 0.4.12 · `715ec6e7` |
| F-154 | 괄호 묶음이 뒤 연산자를 모두 가져감(`a - (b) / 2 + 1`) | 구현 | 0.4.12 · `ea14352a` |
| F-159 | wasm32 choice 칸 반쪽 패치가 다른 case 값을 변조 | 구현 | 0.4.13 · `5f73444a` |
| F-160 | AVX2 바이트 검색이 128바이트 블록 넷째 조각을 놓침 | 구현 | 0.4.14 · `4d47ac76` |
| F-171 | 필드 기본값을 리터럴 청크에서 해석 | 구현 | 0.4.18 · `23df09eb` |
| F-186 | 음수 Duration 곱 panic, `json.to(f32)` inf | 구현 | 0.4.18 · `b98cbf23` |
| F-197 | cte float × 정수 상수가 비트 재해석 | 구현 | 0.4.20 · `07294398` |
| F-198 | `os.set_env`가 자식 프로세스에 전달되지 않음 | 구현 | 0.4.20 · `b04c282a` |
| F-215 | 공개 `closed` 조작으로 다른 핸들을 닫음 | 구현 | 0.4.22 · `9165b1aa` |
| F-218 | `Scanner.next_line()`이 끝나지 않음 · 줄 자름 | 구현 | 0.4.23 · `30800fda` |
| F-222 | `int(NaN)` · 범위 밖 float이 플랫폼마다 다름 | 설계 | 0.5.0 · `5e60661f` |
| F-235 | 시프트 우선순위(`1 << n - 1`) | 설계 | 0.5.3 · `7a14a771` |
| F-242 | `#var x i32` 타입 표기 무시, 다중 선언 미지원 | 구현 | 0.5.6 · `2a863006` |
| F-246 | `parse_duration` 긴 소수 1 ns 오차 | 구현 | 0.5.6 · `20978241` |
| F-259 | `m[k].append(x)`가 임시 복사에 적용 | 설계 | 0.5.8 · `fff4f48f` |
| F-266 | NUL 바늘 SIMD 검색이 끝 너머를 맞힘 | 구현 | 0.5.9 · `145d5672` |

### 호스트 abort (51)

| 번호 | 내용 | 축 | 닫은 릴리스 · 커밋 |
| --- | --- | --- | --- |
| F-03 | 제너레이터 안 panic의 unwind가 반환 슬롯 1개를 가정해 abort | 구현 | 0.4.3 · `c8d85d6f` |
| F-04 | 첫 eval 컴파일 실패 뒤 다음 eval이 SIGSEGV | 구현 | 0.4.4 · `f5f2d241` |
| F-07 | spawn 스레드의 `await`가 `@panic("TODO")` | 구현 | 0.4.4 · `56af553f` |
| F-08 | u8 폭 한계(지역 257개 등)가 컴파일러 panic | 구현 | 0.4.4 · `04096230` |
| F-09 | i16 점프 오프셋 초과가 런타임 크래시 | 구현 | 0.4.4 · `8560b025` |
| F-11 | 호스트 함수 값 호출의 `addr \| (1<<63)` UB로 segfault | 구현 | 0.4.4 · `dfaab96a` |
| F-12 | 제너레이터 밖 `yield`가 컴파일러 segfault | 구현 | 0.4.3 · `3aa5b400` |
| F-28 | `bool` · `EvalStr` · enum `const` 템플릿 매개변수 panic, 결과 타입 개명 | 구현 | 0.4.3 · `ab8163bc`, 0.4.4 · `bb5d1a05` |
| F-80 | 부분 move된 값의 하위 필드 읽기가 index out of bounds | 구현 | 0.4.4 · `96007fe5` |
| F-81 | 중복 case · 필드 이름이 `Unsupported` panic | 구현 | 0.4.5 · `c02451d3` |
| F-88 | 전역 초기화식이 초기화 안 된 전역을 읽어 프로세스 종료 | 설계 | 0.4.5 · `426a42a7` |
| F-89 | 잘못 쓴 선언 넷이 컴파일러 종료 | 구현 | 0.4.5 · `8da899db` |
| F-90 | `Array`에 `Slice`를 붙이면 stack overflow | 구현 | 0.4.5 · `ff5832f6` |
| F-91 | `#[cond]`로 빠진 선언이 컴파일러 종료 | 구현 | 0.4.5 · `ff5832f6` |
| F-92 | `for` 인덱스 캡처의 이름 아닌 식이 segfault | 구현 | 0.4.5 · `0242bc25` |
| F-94 | 타입 · 함수 심볼 오용 여덟 갈래가 컴파일러 종료 | 구현 | 0.4.5 · `2e941e63` |
| F-103 | `type.info`가 먼저 평가되면 abort, 최상위 `#switch` | 구현 | 0.4.9 · `0afc3e31` |
| F-108 | 취소 패드의 `Scope.@deinit` 합류가 다시 멈춰 panic | 구현 | 0.4.9 · `06b0cd7b` |
| F-110 | `scope` 블록 조기 탈출 뒤 fiber 오류가 'Unwrapped error' panic | 구현 | 0.4.9 · `06b0cd7b` |
| F-112 | 컴파일 타임 호출의 문자열 인자가 abort | 구현 | 0.4.10 · `414cdf74` |
| F-115 | 함수 없는 trait의 `Node.end()`가 overflow | 구현 | 0.4.10 · `84058918` |
| F-117 | 치다 만 소스가 컴파일러 종료(언어 서버 경로) | 구현 | 0.4.10 · `6f52fe32` |
| F-118 | 해석 실패한 템플릿 메서드가 인스턴스에 남아 세션 abort | 구현 | 0.4.10 · `6f52fe32` |
| F-120 | 세션의 실패한 컴파일이 남긴 캐시로 다음 컴파일 종료 | 구현 | 0.4.11 · `dcedfc48` |
| F-131 | 잘못된 이스케이프가 맨 Zig 오류로 탈출 | 구현 | 0.4.11 · `bf5967db` |
| F-138 | `#[bind]` 메서드 trait 구현이 vtable 채울 때 panic | 구현 | 0.4.11 · `6a155275` |
| F-149 | 줄바꿈 없는 파일 끝 타입 선언 안내가 index out of bounds | 구현 | 0.4.12 · `715ec6e7` |
| F-166 | 다른 모듈 템플릿 본문의 전역 제자리 메서드가 index out of bounds | 구현 | 0.4.16 · `d196b605` |
| F-172 | `switch` case 캡처를 내주는 식이 index out of bounds | 구현 | 0.4.18 · `581cdfe8` |
| F-177 | 세션에서 본문 실패 함수를 값으로 쓰면 panic | 구현 | 0.4.18 · `2a13b2b1` |
| F-179 | `str.index_rune` surrogate panic, 2 · 3바이트 rune 누락 | 구현 | 0.4.18 · `3973f6ed` |
| F-180 | toon `indent` 0 나누기 | 구현 | 0.4.18 · `cde51cef` |
| F-185 | `str.init_rune` 등 범위 밖 입력이 호스트 종료 | 구현 | 0.4.18 · `9f876bb2` |
| F-190 | 지원 안 하는 비트 크기 · `meta.eval` 등이 호스트 종료 | 구현 | 0.4.18 · `85588116` |
| F-199 | 세션에서 앞 타입에 뒤 입력이 메서드 선언하면 abort | 구현 | 0.4.20 · `618e58f5` |
| F-203 | 세션의 extern 함수가 호스트 종료 | 구현 | 0.4.20 · `01ae9f1d` |
| F-204 | 가변 인자 extern 호출이 C glue 컴파일 실패로 abort | 구현 | 0.4.20 · `99d9849b` |
| F-205 | 이름으로 부르는 템플릿의 `type.info` panic | 구현 | 0.4.20 · `cba72701` |
| F-206 | cte 정수 0 나누기 · overflow가 호스트 종료 | 구현 | 0.4.20 · `fae39ecb` |
| F-207 | `symbol` const의 cte 읽기 panic | 구현 | 0.4.20 · `fae39ecb` |
| F-219 | cte `-(int.min)` panic | 구현 | 0.5.0 · `b38209a3` |
| F-220 | 런타임 `int.min / -1`이 C UB(x86 SIGFPE) | 설계 | 0.5.0 · `b38209a3` |
| F-223 | `fn float() -> float`가 incorrect alignment panic | 구현 | 0.5.1 · `4d6f26b3` |
| F-226 | borrow를 거친 멤버 `move`가 index out of bounds | 구현 | 0.5.3 · `c183d0d1` |
| F-238 | tuple 필드 `use` 임베딩 panic | 구현 | 0.5.4 · `34007acc` |
| F-247 | 백틱 연산자 메서드 호출 panic | 구현 | 0.5.7 · `95bc3b0d` |
| F-250 | `?.` 결과가 임시 옵션을 borrow하면 panic | 구현 | 0.5.7 · `62b1532a` |
| F-262 | `'A\xffΣ'.lower()`가 Zig assert | 구현 | 0.5.8 · `375de22e` |
| F-264 | 빈 span의 null 포인터 캐스트 | 구현 | 0.5.9 · `0d67ab54` |
| F-267 | 맨 위 `#` 문의 `type.info` segfault | 구현 | 0.5.9 · `c277641e` |
| F-270 | 해석 중 `TypeConst.type`(undefined) 읽기 | 구현 | 0.5.9 · `af54b747` |

### 잘못된 프로그램 수용(accepts-invalid) (5)

| 번호 | 내용 | 축 | 닫은 릴리스 · 커밋 |
| --- | --- | --- | --- |
| F-22 | trait 구현 검사가 매개변수 타입 · 개수를 보지 않음 | 구현 | 0.4.4 · `40bfa711` |
| F-30 | `-` 가시성이 fn · 필드 · 변수에 강제되지 않음 | 설계 | 0.4.4 · `2646638d` |
| F-196 | 왼쪽 float 산술이 오른쪽 타입을 검사하지 않음 | 구현 | 0.4.20 · `07294398` |
| F-201 | `symbol` · `error`가 float 자리에서 수로 변환 | 구현 | 0.4.20 · `657d60fa` |
| F-237 | 다른 모듈 tuple의 private 필드 위치 초기화 | 구현 | 0.5.4 · `07cb6a11` |

### 맞는 프로그램 거부(rejects-valid) (38)

| 번호 | 내용 | 축 | 닫은 릴리스 · 커밋 |
| --- | --- | --- | --- |
| F-27 | 관리 구조체 부분 move이 컴파일되지 않음 | 구현 | 0.4.4 · `19873949` |
| F-72 | `Map.keys()`가 옛 문법으로 컴파일 실패 | 구현 | 0.4.4 · `dfaab96a` |
| F-83 | `Int.asr()`가 bc_gen TODO | 구현 | 0.4.5 · `c1485c82` |
| F-85 | 좁은 정수 `**` 컴파일 실패 | 구현 | 0.4.5 · `ea8e2044` |
| F-86 | float 목표의 `~` 컴파일 실패 | 구현 | 0.4.5 · `ea8e2044` |
| F-87 | `Map`이 `int` 외 정수 · bool 키를 받지 않음 | 구현 | 0.4.5 · `b63f36ee` |
| F-116 | private 필드가 있는 값의 `print`가 컴파일 오류 | 설계 | 0.4.10 · `6bb7ff8a` |
| F-119 | 관리 타입 `!T` 결과를 복사하지 못함 | 구현 | 0.4.11 · `dcedfc48` |
| F-127 | 캡처 클로저를 `sort`에 넘길 수 없음(잔여는 O-8) | 설계 | 0.4.11 · `b6d7ca70` |
| F-130 | 참조에 산술 연산자, `deny_raw_ptrs` 가드 | 구현 | 0.4.11 · `63e35e88` |
| F-144 | `?T` · `!T` 반환의 단항 `-` | 구현 | 0.4.12 · `59da874e` |
| F-145 | `!else` 블록의 NoCopy 결과 복사 | 구현 | 0.4.12 · `59da874e` |
| F-146 | `meta.access`의 `%T type` 인자 | 구현 | 0.4.12 · `59da874e` |
| F-148 | private choice 복사 · 해제 오류 | 구현 | 0.4.12 · `7a0c9015` |
| F-155 | bool · enum 필드 구조체 `==`가 'Unsupported' | 구현 | 0.4.12 · `dce3a707` |
| F-192 | `&T` 수신자 단항 연산자 | 구현 | 0.4.18 · `a8c26afa` |
| F-200 | REPL에서 `use os` 실패 | 구현 | 0.4.20 · `01ae9f1d` |
| F-202 | `cl_vm_validate`가 eval이 받는 소스를 거절 | 구현 | 0.4.20 · `618e58f5` |
| F-211 | 모듈 수준 연산자 오른쪽 리터럴 | 구현 | 0.4.21 · `3ad0cd31` |
| F-212 | 오른쪽 타입 모듈의 연산자 함수를 찾지 않음 | 구현 | 0.4.21 · `3ad0cd31` |
| F-213 | 런타임 템플릿 오버로드 거짓 모호 오류 | 구현 | 0.4.22 · `9165b1aa` |
| F-224 | `&&[]%T` infer 매개변수가 제네릭으로 인식 안 됨 | 구현 | 0.5.1 · `4d6f26b3` |
| F-229 | 모듈 연산자의 왼쪽 음수 리터럴 | 구현 | 0.5.3 · `f3b26613` |
| F-232 | NoCopy 원소 `sort` · `reverse` · `join` | 구현 | 0.5.3 · `73a63ef9` |
| F-236 | NoCopy 타입 `<` 비교 | 구현 | 0.5.3 · `7a14a771` |
| F-240 | 전역 struct exclusive borrow 거부 | 설계 | 0.5.6 · `da7c37b0` |
| F-241 | 캡처 · 전역 `^T`의 `.*` 메서드 'Expected parent local' | 구현 | 0.5.6 · `583a19be` |
| F-243 | `Map[Object, V]` 'Cannot cast a struct type' | 구현 | 0.5.6 · `f2b88651` |
| F-244 | 한 줄 람다 본문이 인자 목록의 쉼표를 삼킴 | 구현 | 0.5.6 · `2db4ddcf` |
| F-252 | `<` trait 선언만으로 resolve depth 오류(회귀) | 구현 | 0.5.7 · `7bb77fb9` |
| F-253 | `== {..}` 리터럴 오른쪽 대상 타입(회귀) | 구현 | 0.5.7 · `651735fe` |
| F-254 | `(f !int)`를 newtype `f!int`로 읽음(회귀) | 설계 | 0.5.7 · `2f22d21d` |
| F-255 | `b.0.0` 파싱 | 구현 | 0.5.7 · `9d6a6049` |
| F-256 | `with Ops` 연산자가 borrow를 못 거침 | 구현 | 0.5.7 · `cc01283b` |
| F-265 | `[N]T` 끝 빈 조각 panic | 구현 | 0.5.9 · `0d67ab54` |
| F-268 | cte 호출 깊이를 템플릿 깊이 20과 공유 | 구현 | 0.5.9 · `c277641e` |
| F-269 | cte 문자열 연결 · `type_const` 초기화 | 구현 | 0.5.9 · `c277641e` |
| F-272 | type const 이름 조회 · 메서드 | 설계 | 0.5.9 · `728eb0a0` |

### 동시성 (2)

| 번호 | 내용 | 축 | 닫은 릴리스 · 커밋 |
| --- | --- | --- | --- |
| F-111 | `Fiber.wait_ready`가 남의 Future 완료로 깨어남 | 구현 | 0.4.9 · `03d24f4e` |
| F-188 | spawn 결과를 부모 힙에 잠금 없이 복사, 버린 Future에 쓰기 | 구현 | 0.4.18 · `d6a93539` |

### 평가 순서 (4)

| 번호 | 내용 | 축 | 닫은 릴리스 · 커밋 |
| --- | --- | --- | --- |
| F-98 | 한 식의 임시 수신자 호출이 왼쪽→오른쪽이 아님 | 구현 | 0.4.8 · `18dde37c` |
| F-176 | 맵 키 · 범위 시작 · callee가 뒤 피연산자보다 늦게 계산 | 구현 | 0.4.18 · `621cabf3` |
| F-184 | 복합 대입이 좌변을 두 번 계산 | 구현 | 0.4.18 · `d8d53a75` |
| F-191 | 복합 대입 좌변의 사용자 연산자 두 번 실행 | 구현 | 0.4.18 · `06782308` |

### 누수 (12)

| 번호 | 내용 | 축 | 닫은 릴리스 · 커밋 |
| --- | --- | --- | --- |
| F-43 | `^T` 순환 수거 · 탐지 없음(끝에서 panic으로 정책 결정, Weak는 두지 않음) | 설계 | 0.5.9 · `0cea0d33` |
| F-97 | `yield` 식의 임시 값 누수 | 구현 | 0.4.8 · `8de18b05` |
| F-102 | `main() -> T`의 힙 결과가 해제되지 않음 | 구현 | 0.4.9 · `8e180b9e` |
| F-107 | 인라인된 다른 청크 코드의 호출 지점이 취소 패드를 잃음 | 구현 | 0.4.9 · `06b0cd7b` |
| F-114 | `cl_vm_compile` 반복마다 컴파일 타임 힙 증가 | 구현 | 0.4.10 · `6bb7ff8a` |
| F-141 | `.?` · `!`로 꺼낸 임시 관리 값이 `==` · `for`에서 샘 | 구현 | 0.4.12 · `260f48e0` |
| F-153 | 타입 안 맞는 컴파일 타임 인자 값 누수 | 구현 | 0.4.12 · `f0300aa8` |
| F-163 | 캡처 둘 이상 pinned closure 누수 | 구현 | 0.4.16 · `17bf7879` |
| F-193 | spawn 보내기 규칙 불일치, `FutureSyncState` 누적 | 설계 | 0.4.18 · `761270ae` |
| F-209 | Linux `os.resolve_path` fd 누수 | 구현 | 0.4.21 · `33842c2f` |
| F-210 | panic · 중단된 eval의 파일 핸들이 닫히지 않음 | 구현 | 0.4.21 · `33842c2f` |
| F-248 | `type.of(...)`가 피연산자를 실행 | 구현 | 0.5.7 · `4a40209f` |

### 자원 제한 부재 (4)

| 번호 | 내용 | 축 | 닫은 릴리스 · 커밋 |
| --- | --- | --- | --- |
| F-40 | 스택 성장 상한 없음 | 설계 | 0.4.4 · `f03cf24c` |
| F-41 | C 호스트가 할당 상한을 걸 수 없음 | 설계 | 0.4.5 · `b7fdf554`, 0.4.23 · `7e095a84` |
| F-181 | regex 캡처 그룹 수에 비례한 GB 메모리 | 구현 | 0.4.18 · `48a12914` |
| F-208 | 본문 `pass`뿐인 `while:`을 interrupt · fuel이 못 멈춤 | 구현 | 0.4.21 · `10f68eaa` |

### 무한 루프(hang) (1)

| 번호 | 내용 | 축 | 닫은 릴리스 · 커밋 |
| --- | --- | --- | --- |
| F-70 | `[]T.index`가 자기 자신을 불러 무한 루프 | 구현 | 0.4.4 · `dfaab96a` |

### 성능 (3)

| 번호 | 내용 | 축 | 닫은 릴리스 · 커밋 |
| --- | --- | --- | --- |
| F-109 | `Scope.run`이 끝난 fiber를 매 라운드 다시 훑음(제곱) | 구현 | 0.4.9 · `06b0cd7b` |
| F-245 | 다중 대입의 `appended`가 버퍼 재사용 안 함(O(n²)) | 구현 | 0.5.6 · `9fb6e8b0` |
| F-271 | 디버그 빌드 cte 호출 할당 51초 | 구현 | 0.5.9 · `af54b747` |

### 플랫폼 · ABI (7)

| 번호 | 내용 | 축 | 닫은 릴리스 · 커밋 |
| --- | --- | --- | --- |
| F-99 | wasm32에서 `CLValue` 값 전달 ABI가 헤더와 다름 | 구현 | 0.4.8 · `8de18b05` |
| F-143 | wasm32 `str.is_utf8` 등 정수 캐스트 panic | 구현 | 0.4.12 · `260f48e0` |
| F-152 | wasm32 줄 읽기 캐스트 panic | 구현 | 0.4.12 · `715ec6e7` |
| F-189 | wasm32-freestanding 빌드 실패(지원 철회) | 구현 | 0.4.19 · `aeb58b66` |
| F-217 | `os.stdin()` 등이 쓰레기 핸들 | 구현 | 0.4.23 · `30800fda` |
| F-258 | aarch64 Linux `O_DIRECTORY` 값 | 구현 | 0.5.9 · `f6ee09dc` |
| F-263 | Linux `os.copy_file` 미구현 panic | 구현 | 0.5.9 · `f6ee09dc` |

### 상태 손상 (1)

| 번호 | 내용 | 축 | 닫은 릴리스 · 커밋 |
| --- | --- | --- | --- |
| F-05 | `cl_vm_validate`가 VM을 reset해 세션 변수를 지움 | 설계 | 0.4.4 · `707b03e1` |

### 의미 정의 (3)

| 번호 | 내용 | 축 | 닫은 릴리스 · 커밋 |
| --- | --- | --- | --- |
| F-29 | 종료 시 전역 `@deinit`이 main 지역보다 먼저 | 설계 | 0.4.4 · `19873949` |
| F-96 | `main() -> !T`의 오류가 버려짐, `trim` 다중 구분자(trace 위치는 O-12) | 설계 | 0.4.8 · `a14e33c7` |
| F-214 | 중단 요청에 안 멈추는 스레드에서 `os.cmd` 재실행 | 구현 | 0.4.22 · `9165b1aa` |

### 진단 (16)

| 번호 | 내용 | 축 | 닫은 릴리스 · 커밋 |
| --- | --- | --- | --- |
| F-13 | 끝난 제너레이터 `next()`가 'unexpected 4' | 구현 | 0.4.3 · `a2236c78` |
| F-31 | `meta.stack_trace()`가 바깥 프레임 둘을 지움(잔여는 O-7) | 구현 | 0.4.4 · `ca4ea5b8` |
| F-52 | 요약 오류에 ANSI 코드, 맨 표현식 값 반환 주석 틀림 | 구현 | 0.4.5 · `ea06b925` |
| F-62 | 덤프의 피연산자 위치가 1바이트 명령 시절 기준 | 구현 | 0.4.4 · `ca4ea5b8` |
| F-63 | 트레이스의 main 스택 크기가 0xAAAA(undefined 읽기) | 구현 | 0.4.3 · `07e66fad` |
| F-75 | `print(slice)`가 타입 이름, 정수 값 float이 소수점 없이 출력 | 설계 | 0.4.19 · `cadd32f0` |
| F-122 | 리터럴 오류가 원인을 말하지 않음 | 구현 | 0.4.11 · `64ac86bc` |
| F-124 | `print(f())`가 `!T` 값 대신 타입 이름 | 설계 | 0.4.11 · `b6c7f713` |
| F-125 | Python 습관(`for x in xs`) 오류 문구 | 구현 | 0.4.11 · `78b23f89` |
| F-126 | 없는 메서드 오류가 대안을 말하지 않음 | 구현 | 0.4.11 · `d91b0d35` |
| F-129 | 고칠 방법을 말하지 않는 오류 문구 10개 | 구현 | 0.4.11 · `63e35e88` |
| F-134 | 세션에서 틀린 곳으로 이끄는 문구 넷 | 구현 | 0.4.11 · `bf5967db` |
| F-178 | 언어 서버가 오류 모듈 진단을 빈 목록으로 덮음 | 구현 | 0.4.18 · `4b8d1e1b` |
| F-230 | `print(Map)`이 내부 구조를 찍음 | 구현 | 0.5.3 · `73a63ef9` |
| F-231 | NoCopy `Array.pop` 힌트가 없는 메서드를 권함 | 구현 | 0.5.3 · `73a63ef9` |
| F-234 | `str(Point)` 문구가 'Unsupported passStmt' | 구현 | 0.5.3 · `7a14a771` |

### API · 문서 불일치 (11)

| 번호 | 내용 | 축 | 닫은 릴리스 · 커밋 |
| --- | --- | --- | --- |
| F-32 | 문서의 `try` 블록이 sema에서 항상 거부 | 설계 | 0.4.4 · `e2998e91` |
| F-33 | `-cc` · `-tcc` 실패, `cyber fmt` TODO panic | 설계 | 0.4.6 · `d81cd187` |
| F-42 | fuel off-by-one(문서로 확정, 잔여는 O-10) | 설계 | 0.4.4 · 문서 |
| F-50 | print 콜백 첫 인자가 `CLThread*`가 아니라 VM | 구현 | 0.4.5 · `85a0f229` |
| F-51 | 헤더에만 있는 함수 · 죽은 매크로 | 구현 | 0.4.5 · `85a0f229` |
| F-53 | CLI가 내장 소스 대신 디스크 `core.cy`를 읽음 | 구현 | 0.4.7 · `919667f7` |
| F-65 | `Sendable` · `Future.get` · `aio` 등 문서와 코드 불일치 | 설계 | 0.4.5 · `5deafb4c` |
| F-77 | 매뉴얼 예제 여럿이 실제 문법과 다름 | 설계 | 0.4.5 · `fa37ffdb` |
| F-133 | `cl_thread_ret` 전 매개변수 읽기가 segfault | 구현 | 0.4.11 · `bf5967db` |
| F-137 | 함수 값 경로의 호스트 함수 매개변수 순서 문제 | 구현 | 0.4.11 · `6a155275` |
| F-195 | C 백엔드가 아무것도 컴파일하지 못함(삭제) | 설계 | 0.4.19 · `54ce4f2e` |

### 테스트 체계 (2)

| 번호 | 내용 | 축 | 닫은 릴리스 · 커밋 |
| --- | --- | --- | --- |
| F-64 | behavior 테스트 수작업 목록에서 빠진 파일 · 죽은 테스트 | 구현 | 0.4.5 · `1f99ac64` |
| F-139 | 오류 테스트 여덟 개가 등록되지 않음 | 구현 | 0.4.11 · `b450f535` |

### 죽은 코드 (1)

| 번호 | 내용 | 축 | 닫은 릴리스 · 커밋 |
| --- | --- | --- | --- |
| F-61 | 죽은 코드 · 모듈(`fiber.zig`, `map.zig`, `jit/` 등) | 구현 | 0.4.4 · `7a7ee183` |

### 결함 아님 (1)

| 번호 | 내용 | 축 | 닫은 릴리스 · 커밋 |
| --- | --- | --- | --- |
| F-60 | `ptr_table`의 용도 오해(결함 아님, 문서 정정) | - | 해당 없음 |

### 닫힌 항목의 표본 재실행

닫힌 항목 몇 개를 0.5.10으로 다시 돌렸다(실행 확인, 두 플랫폼 같음).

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
종료 1).

## 10. 번호 없이 고친 0.5.10의 결함

0.5.10 노트의 "고침" 절(기록 인용). 등록부에 번호가 없다.

| 내용 | 분류 | 계통 |
| --- | --- | --- |
| panic(또는 `cl_vm_abandon`) 뒤 `cl_vm_reset` 하고 `cl_vm_deinit`하면 panic 메시지를 두 번 해제(Debug allocator abort) | double free | E |
| 세션에서 코드 생성 도중 실패한 컴파일 뒤 다음 eval이 템플릿 함수를 다시 생성하며 'Func already completed'로 호스트 정지 | 호스트 abort | E |
| (0.5.10 뒤, 2026-12-07) `x := f() !else local`의 관리 지역 기본값을 복사하지 않아 끝에 'Double free.'(`?else`는 복사함) | double free | E |

## 11. 0.4.2 → 0.5.10: 이 표가 한 일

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
- 이 판(0.5.10)부터 옛 장문 표를 분류별 요약 표로 바꾸고, 결함을 설계 / 구현 축과 계통으로 다시 묶었다.

## 12. 열린 문제 · 연구 과제

1. 전역의 스레드 ownership(O-1 · O-2). spawn이 닿는 전역을 sema가 알려면 호출 그래프 위의 effect 분석이 필요하다. 전역을 thread-local로
   바꾸는 것은 싸지만 의미를 바꾼다. Swift처럼 전역 변수를 global actor에 격리하거나 불변 · `Sendable`로 요구하는 안(SE-0412), Pony처럼
   전역 가변 상태를 두지 않는 안도 후보다.
2. 정적 lifetime과 동적 배타성의 통합(O-3 · O-4). 기록의 lifetime을 문장 경계가 아니라 sema가 계산한 마지막 사용 지점까지로 하면 두 방향의
   오차가 같이 줄어든다. 기록을 지우는 명령을 마지막 사용 뒤에 넣는 비용과, 분기 · 반복에서의 정확성이 쟁점이다. 그 전에 O-3만 정적으로
   거절하는 좁은 처방(06장 8.1의 (b))이 있다.
3. borrow checking의 IR 이전(계통 A). 같은 검사를 IR 위 CFG dataflow로 옮기면 검사 대상이 구문 수에서 IR 연산 수로 줄어든다. 컴파일 시간과,
   오류 위치를 표면 문법으로 되돌리는 진단 비용이 대가다. 결정 문서는 "쓸 곳이 생기면 다시 본다"로 미뤘다.
4. cte와 VM의 의미 공유(계통 D). 차분 테스트(같은 함수를 `const`와 런타임에서 돌려 비교)는 싸게 어긋남을 찾는다. 등록부의 cte 조용한
   오답(F-20 · F-197 · F-242)은 그 테스트로 잡히는 꼴이다. 자원 제한(O-20)은 차분 테스트로 잡히지 않고 예산을 따로 넣어야 한다.
5. 컴파일 단계의 자원 모델(O-19 · O-20, O-14의 1e9바이트 읽기). 런타임에는 fuel · interrupt · 스택 · 메모리 한도가 있지만 컴파일에는 없다.
   신뢰하지 않는 스크립트를 호스트가 컴파일하는 용도에서는 컴파일도 실행이다. 컴파일러 전체에 하나의 단계 예산을 두는가(sema 노드 수, cte
   단계 수를 같이 세는), 호스트의 벽시계 interrupt를 컴파일러가 듣게 하는가가 선택지다.
6. 권한을 열거에서 값으로(계통 N). deny flag는 구문을 세고, 세지 않은 효과는 통과한다(O-14). 파일 · 프로세스 · 컴파일 타임 I/O의 권한을
   전달되는 값으로 표현하고 그것이 시그니처에 드러나게 하는 것은 typed error set의 다음 과제로 적힌 R 채널과 같은 문제다(08장 8절 1번).
   FFI 경계의 검사를 호출 자리가 아니라 경계를 넘는 함수 값에 붙이는 것(O-15의 wrapper)도 같은 방향이다.
7. 수렴의 추정. 릴리스별 닫힌 수(4.3절)는 감소 곡선이 아니라 리뷰 · 탐침 라운드에 맞춘 군집이다. 소프트웨어 신뢰도 성장 모델(SRGM, 예:
   Goel–Okumoto의 NHPP 모델, 1979)은 시험 노력이 시간에 고르게 든다고 가정하는데, 여기서는 발견 노력이 라운드마다 크게 다르고 새 기능이
   계속 들어오므로 그대로 맞지 않는다. 계통별로 "마지막 발견 이후의 릴리스 수"를 보는 편이 실용적이다(B는 0.4.13 이후 0, A는 0.5.8의
   F-261과 이번 O-3까지 계속). 이번 재작성이 같은 경로(소스 읽기와 재현)로 다시 열 건 남짓을 찾았다는 것은, 닫힌 수의 감소가 결함의
   고갈이 아니라 그 경로에 든 노력의 감소였다는 반례다.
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
A. 아니다. O-3은 두 `^T` 핸들이 같은 객체라는 별칭 정보가 정적으로 없다는 문제다. Rust는 `Rc<RefCell<T>>`처럼 공유 가변을 타입으로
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
A. 아니다. O-2(spawn 스레드가 읽고 main이 쓰는 경쟁)가 남는다. 금지는 "spawn이 닿는 함수의 전역 접근 전체"에 대해야 하고, 그러려면
간접 호출(함수 값, trait)까지 따라가는 보수적 분석이 필요하다.

Q6. 등록부의 커밋 열을 그대로 믿어도 되나?
A. 릴리스는 믿어도 된다(`git describe --contains`). 커밋은 행에 적힌 수정 커밋이 있으면 그것이고, 없으면 그 행을 처음 "수정"으로 적은
커밋이다. 여러 행을 한 번에 적은 커밋은 같은 릴리스의 다른 수정 커밋일 수 있다. 정확한 diff가 필요하면 `git log -S'<테스트 파일 이름>'`으로
회귀 테스트를 더한 커밋을 찾는다.

Q7. deny 셋을 모두 켠 호스트에서 지금 열려 있는 것은 무엇이고, 각각 왜 deny가 닿지 않는가?
A. 넷이다. O-14(`meta.load`)는 deny가 세는 구문(raw pointer 타입, `spawn`, extern 호출)에 컴파일 타임 I/O가 없어서다. O-3(`^T` 별칭)은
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
- 저장소: `docs/releases/0.4.3.md` ~ `0.5.10.md`, `docs/history/handoff-archive-2026-11.md` · `2026-12.md`, `HANDOFF.md` "남은 작업".
- 결정 문서: `project_borrow_model.md`("남은 구멍 조사" R1 · R3 ~ R6), `project_alias_exclusivity.md`("남은 구멍"), `project_last_use.md`,
  `project_ref_cycles.md`, `project_compiler_limits.md`, `project_compile_alloc_failure.md`, `project_vm_interrupt.md`,
  `project_stack_ptr_patch.md`, `project_eval_order.md`.
- 관련 장: [01 파이프라인 앞단](01-pipeline-front-end.md)(O-17 · O-18), [02 심볼과 타입](02-symbols-and-types.md)(O-21), [03 sema와 IR](03-sema-and-ir.md)
  (O-19 · O-20 · O-23), [05 VM 런타임](05-vm-runtime.md)(O-22), [06 메모리 · ownership](06-memory-ownership.md)(O-3), [07 코루틴 · 동시성](07-coroutines-concurrency.md)
  (O-1 · O-2 · O-16), [08 임베딩 · 내장 · 테스트](08-embedding-builtins-tests.md)(O-14 · O-15), [11 설계 원칙 검토](11-design-principles-review.md).
