# 긴 함수의 컴파일 비용과 table_convert 시작 시간 (검토)

작성일 2027-01-02. 상태: [검토]. 측정과 원인까지만 적었고 구현하지 않았다. 다른 세션이 `examples/table_convert.cy`
벤치가 느리다고 알려 와서 Windows PC에서 잰 결과다. 사용자 결정(2027-01-02): 검토 문서만 남긴다.

## 측정 방법

- Windows 11, AMD Ryzen 3 3300X, `zig build cli -Doptimize=ReleaseSafe`(mimalloc), HEAD `5869dcb0`. 비교 시점은
  `project_precompiled_bytecode.md`가 잰 `019930c1`(2026-12-27)이다.
- 벽시계 시간: Node `spawnSync`로 15 ~ 21회 실행한 중앙값. Git Bash의 `time` 반복은 프로세스 생성에만 약 30 ms를 더해서
  쓰지 않았다.
- 단계 시간: 임시 작업 트리에서 `compileInner`의 단계 사이와 `mir_bc.genFuncBlock`(낮추기 · 최적화 · 생성)에 타이머를
  넣었다(`CY_PHASES`). 저장소 코드는 바꾸지 않았다.
- MIR 문장 종류: Debug 빌드의 `CYBER_MIR_DUMP=<함수 이름>`.

## table_convert (`cyber check`, 약 96 ms)

| 단계 | 시간 |
| --- | --- |
| 프로세스 시작(`cyber version`) | 11 ms |
| 앞단(토큰 · 파싱 · 심볼 해석) | 11 ms |
| 의미 분석(`performChunkSema` + `semaReachedFuncs`) | 34 ms |
| 코드 생성(낮추기 8 · 최적화 20 · 바이트코드 20) | 49 ms |

- `check`도 코드를 모두 만든다(`FrameTooLarge` 같은 오류를 내려고). 실행도 시간이 같다. 첫 호출 때 만드는
  `project_lazy_codegen.md`는 하지 않기로 했다.
- 코드 생성은 모듈별로 `toon` 17 ms, `table_convert.cy` 14 ms, `json` 9 ms, `csv` 3 ms, `os` 2.4 ms다. MIR 문장은
  모두 약 3.2만 개다. 큰 함수는 `read_table`(1,081문장, 3.0 ms), `json.Parser.object`, `toon.columns`, `json.string`,
  `csv.read_rows`다. 문장당 비용(평균 1.5 µs)은 함수 크기와 거의 상관이 없다.
- Mac(M1 Max)에서 잰 예전 컴파일 34.6 ms와의 차이는 주로 하드웨어다. 문장당 비용이 약 2배이고, 예제 전반(`word_count`,
  `fmt`)이 같은 비율로 느리다. Windows만의 문제는 찾지 못했다. Windows에만 있는 `os.windows.cy`는 2 ms 정도다.

## 회귀: 의미 분석 +55% (2026-12-27 → 2027-01-02)

같은 PC에서 비교 시점을 빌드해 같은 타이머로 쟀다(9회 중앙값).

| | 12-27 `019930c1` | 지금 |
| --- | --- | --- |
| 전체(`check`) | 85.7 ms | 96.3 ms |
| 앞단 | 13.2 ms | 10.9 ms |
| `performChunkSema` | 17.6 ms | 27.5 ms |
| `semaReachedFuncs` | 4.4 ms | 6.3 ms |
| 코드 생성 | 46.2 ms | 48.0 ms |

- 중간 시점 전체: 12-29 `c2ec949d` 88.0 ms, 12-31 `11f7a2f9` 88.4 ms, 01-01 `a46eacb4` 93.3 ms. 한 커밋에서 튄 것이
  아니라 조금씩 늘었다.
- 많이 는 구간은 마지막 둘이다. 그 사이 빌림 검사(`sema_alias.zig`) N-3xx 수정이 105개 커밋 들어왔고 약 4천 줄이 늘었다.
- Mac의 표본 프로파일로 본 같은 회귀와 싼 고침 둘(`sema_alias.prepareBranchTag`의 원문 훑기,
  `sema_call.destructMayRunScript` 캐시)은 `docs/specs/2026-12-25-perf-next-plan.md` 3단계 끝의 "재 본 것"에 있다
  (Mac에서 +11.5%, 사용자가 빌림 작업이 정리된 뒤로 미룸). 여기 수치는 그 결과를 Windows에서 다시 확인한 것이다.

## 긴 함수는 컴파일이 제곱 이상으로 늘어난다

같은 양의 코드를 작은 함수 여럿으로 나누면 선형이고, 최상위 코드는 900줄에서도 시간이 그대로다. 함수 하나가 길어지면
아래처럼 된다.

`fn main` 안에 `name := "item-%{n + i}"` · `parts := name.split("-")` · `total += parts.len()`를 되풀이한 스크립트의
실행 시간:

| 줄 | 시간 | `main`의 MIR 문장 |
| --- | --- | --- |
| 60 | 104 ms | |
| 120 | 179 ms | 17,132 |
| 180 | 301 ms | |
| 240 | 607 ms | 68,432 |

리스트를 만들고 도는 여섯 줄 묶음을 되풀이한 함수에서는 묶음이 50개면 코드 생성 31 ms, 100개면 285 ms, 200개(약
1,200줄)면 3.2초다.

### 원인

1. 취소 패드(`project_coroutines.md` "취소 구현"). `semaCancelPad`는 호출마다 그 지점에 살아 있는 지역 변수를 모두
   해제하는 정리 블록을 붙인다. 연속된 지점의 살아 있는 변수가 같을 때만 블록을 공유한다(`Proc.cancel_pad_sig`).
   새 지역 변수가 생길 때마다 서명이 바뀌므로, 정리 코드가 "호출 수 × 살아 있는 관리 값 수"로 는다. 묶음 50개
   함수에서 `@destruct` 호출 5,004개 가운데 4,904개가 패드 안에 있다. `storage_live` · `storage_dead`도 같이 는다.
   메인 블록에는 패드를 만들지 않아서 최상위 코드는 괜찮다.
2. 바이트코드 단계가 다시 블록 수 × 지역 변수 수로 돈다. 위 `fn main`을 120줄에서 240줄로 늘리면(문장 4배) 레지스터 배정
   (`assignRegs`, 블록마다 지역 변수 비트 집합의 고정점)이 24 ms에서 229 ms로, 명령 생성이 16 ms에서 152 ms로
   는다. 의미 분석도 14 ms에서 44 ms로 는다.

table_convert에서는 패드 안의 해제가 MIR의 약 6%라(`read_table` 4,097줄 중 250개) 주된 비용이 아니다. 스크립트를
긴 `fn main` 하나로 쓰는 흔한 모양에서 드러난다.

### 고치는 방향 (구현하지 않음)

- 패드를 사슬로 잇는다. Rust MIR의 drop tree처럼, 한 지점의 패드는 앞 지점 뒤에 새로 생긴 관리 값만 해제하고 앞 지점의
  패드로 넘어간다. 정리 코드가 선형이 되고, 해제 순서(나중에 생긴 것 먼저)는 그대로다.
- 지켜야 할 것: 패드 안의 소멸자 호출에는 패드가 없다는 규칙, 인라인 사슬(`push_cancel_site`가 적는 지점의 패드 +
  바깥 인라인 호출의 패드), 패드를 곁가지 코드로 두는 `mir.layout`, 패드 지점의 포인터 레이아웃
  (`push_site_ptr_layout`). 이동된 값이나 조건부로 살아 있는 값(`storage_dead` 뒤)은 사슬의 꼬리에서도 해제하면 안 된다.
- 패드가 줄면 블록 수도 줄어 2번의 레지스터 배정과 명령 생성이 같이 준다. 그래도 남으면 그 단계의 비트 집합 고정점을
  따로 본다.
- 시험: 위 두 합성 스크립트의 시간이 선형인지, fiber 취소 테스트(`src/test/concurrency/`), 해제 순서, 누수 검사.
