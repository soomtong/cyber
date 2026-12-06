---
aliases: [에이전트 루프, 로드맵, CodeAct 임베딩]
tags:
  - study
  - cyber
  - agent-loop
  - codeact
  - embedding
  - sandbox
  - diagnostics
  - roadmap
---

# 09. 에이전트 루프의 실행 언어: CodeAct 임베딩 설계와 로드맵

> 기준: 0.5.10(커밋 `c2e4dbd0`). 소스 위치와 줄 번호는 모두 이 커밋에서 다시 확인했다.
> 근거: `docs/decisions/project_direction.md`(용도 · 설계 원칙 6), `project_embedding_agent_loop.md`, `project_tars_agent_runtime_review.md`,
> `project_embedding_module_allowlist.md`, `project_memory_limit.md`, `project_compile_error_report.md`, `project_cli_doc.md`,
> `project_planned_features.md`, `project_startup_compile_cost.md`, `docs/agent-guide.md`, `docs/releases/0.4.8.md` · `0.4.11.md` ~ `0.4.18.md` ·
> `0.4.21.md` · `0.4.23.md` · `0.5.10.md`, `HANDOFF.md`(2026-12-06). 실제 사용처는 tars-agent 저장소(`/Users/dp/Repository/tars-agent`,
> 커밋 `ed12654`)의 ADR 0001 · 0004 · 0006 · 0011 · 0016 · 0022 · 0026, `docs/spec/02-agent-loop.md` · `08-cyber-implementation.md` · `13-evaluation.md`,
> `docs/spikes/2026-11-14-m0-spikes-review.md`, `docs/references/2026-11-15-code-mode-and-cyber-design.md`. 그 저장소는 읽기만 했다.
> 선행: [05 VM 런타임](05-vm-runtime.md)(체크포인트), [07 코루틴과 동시성](07-coroutines-concurrency.md)(fiber · `scope` · `Future`),
> [08 임베딩](08-embedding-builtins-tests.md)(C API · capability 계보 · 진단 전통).
> 표시: "실행 확인"은 이 장을 쓰며 c2e4dbd0의 macOS · Linux 빌드로 돌린 것, "코드 판독"은 소스만 읽은 것, "문서 근거"는 저장소 문서나
> tars-agent 문서의 기록을 옮긴 것이다. tars-agent의 측정값(모델별 컴파일 오류 수 등)은 다시 재지 않았다.

## 한줄 요약

Cyber는 모델이 도구 호출 목록 대신 코드를 쓰는 CodeAct 루프의 실행 언어로 쓰이며, 그 용도가 언어와 런타임에 세 가지를 요구했다:
실행 전에 부작용 없이 거절하는 정적 검사와 "고치는 법을 말하는" 진단(독자가 모델이므로 오류 문구가 루프 프로토콜의 일부가 된다),
같은 주소 공간 안에서 쓸 수 있는 capability 제한과 자원 한도(`deny_*`, 모듈 허용 표, fuel · interrupt · stack · memory), 그리고 승인처럼
사람을 기다리는 호스트 대기를 실행 한도와 분리하는 탈출 경로(`CL_AWAIT`/`cl_vm_resume`)다. 0.5.10에서 이 셋은 모두 동작하고 실행으로
확인된다. 남은 것은 격리 강도(프로세스 격리가 아니다), 세션 메모리의 선형 증가, 모델의 학습 비용을 재는 지표이고, 이것이 이 장의
연구 과제다.

---

## 1. 이 장이 다루는 설계 문제

### 1.1 행동 공간: JSON 도구 호출인가, 코드인가

코딩 에이전트의 바깥 구조는 "컨텍스트 조립 → 모델 호출 → 하네스가 행동 실행 → 결과를 컨텍스트에 덧붙임"의 루프다. 갈라지는 지점은
모델이 내는 행동의 표현이다.

| 관점 | JSON 도구 호출 | 코드(CodeAct) |
|---|---|---|
| 한 스텝의 표현력 | 도구 호출의 나열. 결과에 따른 분기 · 반복은 다음 스텝(모델 왕복) | 반복 · 분기 · 변수 · 함수 합성이 한 스텝 안에 든다 |
| 중간 값 | 매번 모델 컨텍스트를 거친다(토큰) | 실행 환경의 변수에 남는다. 걸러서 일부만 컨텍스트로 |
| 실패 처리 | 모델이 다음 스텝에 본다 | 스크립트 안에서 값으로 처리(Cyber는 `!T`) |
| 권한 경계 | 도구 하나가 단위 | 임의 코드 실행. 언어 · 런타임의 제한과 도구 게이트가 경계 |
| 실행 전 검사 | JSON Schema 검증 | 파서 · 타입 검사(정적 언어면) |
| 시스템 프롬프트 | 도구 스키마 | 스키마 + 언어 안내(모델이 모르는 언어면 크다) |
| 필요한 런타임 | 없음 | 작고, 빨리 뜨고, 끊을 수 있고, 다시 쓸 수 있는 인터프리터 |

tars-agent의 측정(문서 근거, `docs/spikes/2026-11-14-m0-spikes-review.md` 5절)이 마지막 행의 비용을 숫자로 준다: 시스템 프롬프트가
direct 모드 331바이트, CodeAct 모드는 Cyber 안내를 포함해 20,897 ~ 21,606바이트(회차마다 안내가 바뀜)이고, 첫 요청 입력이 6,500토큰
안팎이다. 제공자의 prompt cache가 덮는 몫은 회차에 따라 DeepSeek 95 ~ 97%, OpenRouter의 Qwen 45 ~ 48%였다. 즉 CodeAct의 고정비는 캐시 정책에
크게 의존한다.

### 1.2 LLM이 쓰는 코드의 실행 언어: 사람용 설계 기준과 갈라지는 곳

사람이 쓰는 스크립트 언어의 설계 기준(표현력, 학습 곡선, 생태계)과 모델이 쓰는 코드의 실행 언어 기준은 네 군데서 갈라진다.

1. 사전 지식의 비대칭. 모델은 Python · JS를 압도적으로 많이 보았고 Cyber는 거의 보지 못했다. 언어 차이는 그대로 "Python 습관에서
   오는 컴파일 오류"가 된다. 사람이라면 문서를 읽고 한 번에 고칠 습관을, 모델은 과제마다 되풀이한다(5.3절의 `!str` 출력 오류).
2. 진단의 독자. 오류 문구가 다음 행동의 입력이다. 사람용 진단은 "무엇이 틀렸나"로 충분할 때가 많지만, 모델은 문구에 고칠 꼴이
   없으면 엉뚱한 곳을 고친다(tars-agent 5.4절의 `for 0..n |_|:` 오류가 다음 줄을 가리켜 모델이 파일 끝을 의심한 사례). 진단 문구가
   루프 프로토콜의 일부가 된다.
3. 표기의 값. 사람에게 타입 표기 · ownership 표기는 문서이자 검사이지만, 모델에게는 토큰과 실수 지점이다. Cyber의 설계 원칙 6
   (`project_direction.md` "0.5부터의 설계 원칙")이 이 비용을 명시한다: "표기가 늘어 토큰과 실수 지점이 느는 설계는 그만큼의 검사
   이득이 있어야 한다. 조용히 틀리는 코드(오류 이름 오타, 섞인 id)를 컴파일 오류로 바꾸는 것이 우선이다."
4. 신뢰 경계. 사람의 스크립트는 작성자를 신뢰하지만, 모델이 쓴 코드는 프롬프트 인젝션의 출구다. 실행 언어는 untrusted code 실행기여야
   하고, 동시에 같은 VM을 턴마다 다시 써야 한다(세션 상태).

### 1.3 다른 시스템들은 어떻게 풀었나

| 시스템 | 실행 위치 · 격리 | 자원 한도 · 중단 | 상태 유지 | 모델 친화성 | 비고 |
|---|---|---|---|---|---|
| Lua / Luau(Roblox) | 같은 프로세스, VM 단위. Luau는 `io` · `package`를 통째로 빼고 `os` · `debug`를 몇 함수로 줄이며, 내장 라이브러리 표와 전역 표를 readonly로 두고(임베딩 API로는 `VM/include/lualib.h`의 `luaL_sandbox` · `luaL_sandboxthread`), VM 수준 interrupt(`lua_Callbacks.interrupt`, loop back edge · call/ret · GC의 safepoint에서 불린다)로 폭주 스크립트를 밖에서 끊는다. sandbox 문서는 "스택 전체가 C++ 구현이라 sandboxing은 형식적으로 증명되지 않았다"고 적고, 신뢰하는 코드와 신뢰하지 않는 코드를 다른 VM에 올리라고 권한다 | interrupt handler(모든 코드가 "언젠가" 부른다는 보장). 종료 보장은 없다고 SECURITY.md가 적는다 | 호스트가 쥔 `lua_State` | 동적 타입, 모델 친숙도 중간 | 바이트코드 검증기가 없어 `loadstring`은 바이트코드를 받지 않고, 임베더에게 바이트코드 서명 · 암호화를 권한다 |
| Starlark(Bazel) | 언어 의미로 hermetic: 파일 시스템 · 네트워크 · 시계에 닿을 수 없다. 결정적 평가(같은 코드는 같은 결과, dict 순회는 삽입 순서) | 언어 명세가 유한 실행을 정한다: `while` 문이 문법에 없고(예약어일 뿐), 재귀는 동적 오류다. 시간 상한은 아니다(유한하지만 긴 `for` 중첩은 쓸 수 있다). 구현은 이 검사를 끌 수 있고 starlark-go는 `-recursion` flag로 재귀와 `while`을 연다 | 모듈 실행 뒤 최상위 값 freeze | Python 문법 부분집합, 친숙도 높음 | 결정성 · hermeticity가 언어 보장이고 일반 목적성을 버린다 |
| Deno / V8 isolate | isolate: 힙 분리, 힙 한도. Deno는 `--allow-read` 같은 권한 flag로 ambient authority를 막는다. Cloudflare Code Mode는 모델이 쓴 TypeScript를 Worker Loader API로 띄운 isolate에서 돌리고, 일반 네트워크를 닫은 채 binding으로만 MCP 서버에 닿게 한다 | `TerminateExecution`, 힙 한도 | isolate 수명 | JS/TS, 친숙도 최상 | isolate 하나는 프로세스 · 컨테이너보다 가볍지만, 임베딩하는 쪽은 V8 전체(JIT, GC, 바이너리 크기)를 안아야 한다 |
| Node `vm` | 같은 isolate 안의 다른 context. Node 문서가 보안 장치가 아니라고 적는다 | timeout 옵션 | context 객체 | JS | Claude Code Code Mode의 런타임이라는 전언은 tars-agent 참고 문서가 "확인하지 않음"으로 적었다 |
| QuickJS(pi의 codemode) | 내장 인터프리터, 별도 힙 | 실행 한도 | 런타임 객체 | JS | tars-agent `docs/references/2026-11-15-code-mode-and-cyber-design.md`가 코드로 확인 |
| Pyodide | CPython을 Emscripten으로 wasm에 빌드. 인터프리터는 wasm 선형 메모리 안에서 돌지만 `js` 모듈로 호스트 JS 전역에 닿으므로, 권한 경계는 바깥(브라우저 탭 · Worker, Deno 권한)이 맡는다 | 호스트(JS) 쪽 | 인터프리터 수명 | Python, 친숙도 최상 | 시작 비용 · 크기가 크다(수치는 이 장에서 재지 않음) |
| smolagents(Hugging Face) | `CodeAgent`가 Python을 쓴다. `LocalPythonExecutor`는 AST를 연산 단위로 해석하는 자체 인터프리터이고 import는 허용 목록에 든 것만 된다. 문서는 "어떤 로컬 Python sandbox도 완전히 안전할 수 없다"고 적고 E2B · Docker 같은 원격 실행을 권한다 | 기본 연산 수 한도 | 실행기 상태 | Python | 코드 행동을 기본으로 삼은 오픈 소스 라이브러리(2024-12-31 발표) |
| wasm 샌드박스(Wasmtime 등) | 선형 메모리로 메모리 안전, capability는 import로 | fuel, epoch interruption | 인스턴스 | 언어 무관 | 08장 비교 참조 |
| Cyber(tars-agent) | 같은 프로세스 · 같은 주소 공간. 언어의 정적 검사 + 컴파일 옵션(`deny_raw_ptrs` · `deny_ffi` · `deny_spawn`) + 호스트 resolver의 모듈 허용 표 + 호스트 capability | fuel(체크포인트 수), `cl_vm_interrupt`, 스택 · 메모리 한도. 모두 panic처럼 되감고 VM 재사용 | `persist_main` 세션 | 정적 타입 · 값 ownership, 친숙도 거의 없음 | 세션당 프로세스 하나(tars-agent ADR 0004)로 프로세스 격리를 덧댄다 |

이 표에서 Cyber의 자리를 한 문장으로 말하면, "Starlark처럼 언어가 표면을 정하되 일반 목적성을 버리지 않고, Lua처럼 같은 프로세스에
붙되 정적 타입으로 실행 전 거절을 늘린" 쪽이다. 대가는 격리 강도다. 08장의 원칙대로 이 장도 deny 옵션 묶음을 "sandbox"라고 부르지
않는다. 프로세스 격리도, 선형 메모리 격리도 아니다. 아래에서는 "샌드박스 경계"를 tars-agent 문서가 쓰는 뜻(스크립트가 닿을 수 있는
표면의 층)으로만 쓴다.

---

## 2. 이론적 배경과 계보

ReAct(Yao · Zhao · Yu · Du · Shafran · Narasimhan · Cao, "ReAct: Synergizing Reasoning and Acting in Language Models", arXiv:2210.03629, 2022-10, ICLR 2023)는
원래 LLM이 추론 흔적(thought)과 행동(action)을 번갈아 내고, 환경의 관찰(observation)을 다시 받는 루프를 가리켰다. 그 뒤의 도구 사용
에이전트는 이 루프의 action을 JSON 함수 호출로 정형화했다. 코딩 에이전트의 바깥 루프는 이 계보다.

CodeAct(Xingyao Wang · Yangyi Chen · Lifan Yuan · Yizhe Zhang · Yunzhu Li · Hao Peng · Heng Ji, "Executable Code Actions Elicit Better LLM
Agents", ICML 2024, PMLR 235:50208–50232, arXiv:2402.01030)는 행동 공간 자체를 실행 가능한 Python 코드로 통일하자는 제안이다(초록:
"use executable Python code to consolidate LLM agents' actions into a unified action space"). 행동이
코드이면 제어 흐름과 데이터 흐름(변수, 반복, 합성)이 한 행동 안에 들고, 실행 결과와 오류가 다음 관찰이 된다. 논문은 여러 모델에서
JSON · 텍스트 행동보다 높은 성공률을 보고했다(수치는 이 장이 인용하지 않는다. 스토리 맵의 "기억으로 인용하지 않는다" 원칙). 산업
쪽의 같은 방향은 Anthropic engineering 블로그 "Code execution with MCP: Building more efficient agents"(2025-11-04)와 Cloudflare 블로그
"Code Mode: the better way to use MCP"(Kenton Varda · Sunil Pai, 2025-09-26)다. 둘 다 MCP 서버의 도구를 모델에게 도구 목록이 아니라 코드
API로 보인다. 강조점은 다르다. Cloudflare 글은 MCP 도구를 TypeScript API로 바꿔 모델이 그 API에 대고 코드를 쓰게 하면 직접 도구 호출보다
잘 한다는 주장이고, 코드는 V8 isolate에서 돈다. Anthropic 글은 도구 정의를 미리 전부 컨텍스트에 싣고 중간 결과를 매번 모델로 되돌리는
비용을 문제로 삼아, 서버를 파일 트리의 TypeScript 모듈로 보이고 필요한 정의만 읽게 하며 중간 결과를 실행 환경에 남긴다(제목 · 날짜 ·
요지는 웹으로 확인했다. 본문 수치는 옮기지 않는다). 그보다 앞서 Hugging Face의 smolagents(2024-12-31 발표)가 코드 행동을 기본으로 삼은
라이브러리로 나왔다.

Cyber는 이 계보에서 "행동 = 코드"를 받아들이고 언어를 Python에서 정적 타입 언어로 바꾼 쪽에 선다(tars-agent ADR 0001: "에이전트는
CodeAct 방식이고 실행 언어는 Cyber다"). CodeAct 논문의 Python 선택은 모델의 사전 지식을 최대로 쓰는 것이었고, Cyber의 선택은 사전
지식을 포기하는 대신 실행 전 거절(타입 오류는 부작용 전에 난다)과 언어 표면의 통제(없는 기능은 쓸 수 없다)를 얻는 것이다. 이
트레이드오프가 정말 남는 장사인지는 tars-agent의 평가(ADR 0006: 과제 20개 × 3회, 첫 시도 validate 통과율 70% 이상과 direct 대비 성공률
5%p 이내)가 판정하기로 되어 있고, 아직 돌지 않았다(tars-agent `docs/TODO.md` "E 평가와 판정").

capability(Dennis & Van Horn 1966, object-capability는 Miller 2006)와 ambient authority의 계보, 그리고 진단 전통(Elm의 "Compiler Errors for
Humans", Rust RFC 1644)은 08장에서 밝혔다. 이 장은 그 둘을 에이전트 루프에 적용한다. 진단을 "다음 행동의 입력"으로 보는 관점(오류
문구가 모델의 수정 루프에 들어가 프로토콜이 된다)의 학술 선례는 확인하지 못했다. CodeAct 논문이 실행 오류를 관찰로 돌려주는 자기
디버깅을 다루지만, 컴파일러 진단 문구를 모델 독자용으로 설계한다는 언어 설계 쪽 선례는 찾지 못했다.

호스트 대기의 계보는 07장의 one-shot continuation과 stackful coroutine(분류는 de Moura & Ierusalimschy 2009)이다. stackful coroutine을
C로 임베딩하면 C 스택과 충돌한다. Lua는 yield를 `longjmp`로 구현하므로 yield 지점과 resume 사이에 낀 C 프레임이 사라지고, 그래서 API 호출을
가로지르는 yield는 오류다. Lua 5.2가 `lua_yieldk` · `lua_callk` · `lua_pcallk`에 continuation 함수 `k`를 받아 C 쪽 나머지를 호스트가 손으로
CPS 변환하게 한 것이 그 우회다(Lua 5.2 Reference Manual 4.7절 "Handling Yields in C"). Cyber의 `CL_AWAIT`는 같은 충돌을 continuation 함수 없이
"루트 맥락에서만, 호스트 프레임이 스택에 없을 때만 VM을 떠난다"는 제약으로 피한다(3.5절).

씌우지 않는 틀: Cyber의 deny 옵션은 object-capability가 아니다. 권한이 값으로 전달되지 않고 VM 설정 flag와 호스트 resolver의 표로
주어진다. capability라는 말은 tars-agent가 호스트 함수 묶음(`fs`, `proc`)을 부르는 이름("능력")으로만 쓴다.

---

## 3. Cyber의 메커니즘

### 3.1 전체 구조: tars-agent의 한 스텝

tars-agent `docs/spec/02-agent-loop.md` "한 스텝의 절차"와 ADR 0011을 Cyber API로 옮기면 다음과 같다(문서 근거, 이 장의 C 호스트로 같은
경로를 실행 확인).

```
 모델 응답(tool_call run {code})
        |
        v
 cl_vm_validate(vm, code)          -- 세션 위에서 컴파일만. 부작용 없음. 실패면 CLCompileError를 is_error 결과로
        |  CL_SUCCESS
        v
 cl_vm_set_fuel / 벽시계 타이머 시작 / 스택 · 메모리 한도
 cl_vm_evalx(vm, "main", code, {persist_main, deny_raw_ptrs, deny_spawn, deny_ffi})
        |
        +-- CL_AWAIT ---------> 타이머 정지. cl_vm_pending_futures -> 태그로 요청 식별
        |                       승인/거부/질문(UI는 루프의 바닥에서)
        |                       cl_future_complete | cl_future_complete_error("Denied")
        |                       cl_vm_resume  (취소면 cl_vm_abandon)
        |                       (0.5.10: cl_vm_next_timer 시각까지는 resume)
        +-- CL_SUCCESS          출력(printer 콜백), 마지막 맨 표현식 값(res, res_t)
        +-- CL_ERROR_PANIC      최상위 지역 초기화, 함수 · use 유지
        +-- CL_ERROR_INTERRUPT  fuel · 벽시계 · 사용자 인터럽트 · abandon. 위와 같음
        v
 결과 조립 + 이번 스크립트가 부른 능력 목록(ok/error/denied/cancelled) -> tool_result
```

세 가지 설계 판단이 이 그림에 들어 있다.

- 검증과 실행을 나눈다. `cl_vm_validate`는 같은 VM의 세션 위에서 컴파일만 하고 그 소스의 선언을 다음 eval로 넘기지 않는다
  (`project_vm_validate.md`, F-05 수정 0.4.4). 컴파일 오류는 부작용 전에 나므로, 모델의 첫 시도 실패가 파일 쓰기 반쯤 뒤의 예외가
  되지 않는다. tars-agent의 판정 지표가 "첫 시도 validate 통과율"인 이유다.
- 실패는 모두 결과다. 루프는 스크립트 때문에 죽지 않는다. 실패 종류(compile error, panic, interrupted, denied, capability error, crashed)가
  VM 상태 규칙과 함께 표로 정해져 있다(spec 02 "실패는 모두 결과").
- 승인은 VM 밖에서 한다. 능력은 미완료 `Future`를 즉시 돌려주고, 승인 · 거부 · 취소는 루프가 결정한다(3.5절).

### 3.2 세션 상태: `persist_main`

에이전트 세션은 REPL과 같은 문제를 푼다: 턴 N에서 만든 값과 함수가 턴 N+1에서 보여야 한다. Python REPL과 Jupyter는 모듈 전역
dict 하나로 이 문제를 풀고, 그 대가로 "정의 순서와 실행 순서가 어긋난 노트북"이라는 숨은 상태를 얻는다. 정적 타입 VM인 Cyber는
전역 dict가 없으므로 다른 길을 썼다(코드 판독, `project_embedding_agent_loop.md` "persist_main 지역 변수 이월").

- 최상위 지역은 main 스레드 스택 시작 기준 레지스터 오프셋과 크기로 추적한다(스택이 커지면 재할당되므로 절대 주소는 못 쓴다).
- eval이 끝나면 `copyMainLocalSaves`(`src/vm.zig:575`)가 값을 VM 소유 버퍼로 복사한다. 다음 컴파일은 저장본마다 `Ptr[T]` 상수를
  역참조하는 지역 선언을 만든다(비트 단위 move, `@copy` 없음). 이월된 심볼은 decl 없는 use alias이고, 같은 이름을 다시 선언하면
  새 선언이 이긴다.
- borrow 타입(`&T`, `[&]T`, borrow 필드를 가진 struct) 최상위 지역은 이월할 수 없다. 값이 새 슬롯으로 옮겨지면 borrow가 옛 슬롯을 가리키기
  때문이다. 선언 자체가 컴파일 오류다: 'Cannot persist local `c` of borrow type ... across evals.'(`src/sema_local.zig:411`). 즉 세션
  모드에서는 lifetime이 "이번 eval"로 잘린다. Rust의 borrow checker라면 region이 함수 경계를 넘지 못하는 것과 같은 효과를, Cyber는
  "최상위 borrow 선언 금지"라는 문법 수준 규칙으로 얻는다.
- panic · interrupt · abandon이면 unwind가 main 프레임을 해제하고 `freeHeapPages`가 힙을 비우므로 `dropMainLocalSaves`(`src/vm.zig:596`)가
  기록만 지운다. 함수 · 타입 · `use`는 남는다. 실패한 컴파일의 선언은 넘어가지 않는다.

이 규칙이 루프 설계를 정한다. 오래 남아야 하는 값을 최상위 지역에 두면 panic 하나로 사라지므로, tars-agent는 그런 값을 memo 능력에
두라고 하고, 결과 끝에 "top-level variables were reset"을 붙인다(spec 02). 세션 재개(`--continue`)는 VM 상태를 복원하지 않는다. 과거 코드를
다시 실행하면 부작용도 다시 일어나기 때문이다(ADR 0008). 옛 09장이 제안한 "성공한 턴의 소스를 새 워커에 재생(event sourcing)"은
이 이유로 채택되지 않았다.

세션의 비용 하나는 이 장에서 다시 쟀다(실행 확인, 5.1.3절): 같은 VM에서 eval할 때마다 `cl_vm_memory_used`가 약 10.6 ~ 10.9 KiB씩
선형으로 는다. 원인은 eval마다 만든 main 청크(구조체, AST · IR 노드, 함수 심볼, 디버그 표)가 VM 수명 동안 남기 때문이다. 앞 eval의
바이트코드 · IR · 타입 표를 뒤 eval의 값과 stack trace가 쓸 수 있어서, 어떤 청크를 놓아도 되는지 알려면 도달성 분석이 필요하고 그
분석은 없다(`project_memory_limit.md` "eval마다 남는 메모리"). 현재 답은 "오래 도는 세션은 VM을 주기적으로 새로 만든다"이다.

### 3.3 샌드박스 경계: 표면의 층

스크립트가 바깥에 닿는 길을 층으로 나누면 다음과 같다. 위에서 아래로, 바깥에서 안으로.

| 층 | 수단 | 막는 것 | 위치 · 도입 |
|---|---|---|---|
| 빌드 | `-Dffi=false`(libcyber 기본) | TinyCC 링크 자체, extern 호출은 panic | `build.zig`의 `lib` 단계 |
| 모듈 표 | 기본 로더가 아는 표준 모듈 열다섯(`core` `meta` `math` `cy` `c` `io` `test` `time` `json` `peg` `regex` `toon` `path` `random` `retry`). `os` · `libc` · `cli` · `net` · `http`는 CLI 전용 | 파일 · 프로세스 · 환경 · 네트워크 | `src/compiler.zig:2419` `mods` |
| 호스트 resolver | `curUri == "main"`인 `use`만 허용 표와 맞춘다. 표준 모듈 안의 `use`는 기본 resolver로 | 스크립트의 `use c` · `use meta` · `use cy`(`math`는 허용) | `cl_vm_set_resolver`(`src/include/cyber.h:409`), 0.4.14, `project_embedding_module_allowlist.md` |
| 컴파일 옵션 | `CLEvalConfig.deny_raw_ptrs` · `deny_spawn` · `deny_ffi` | raw pointer 타입의 식, `spawn`, `#[extern]` · `use c` · 중첩 `cy.VM` | `cyber.h:283-306`. sema: `src/sema_expr.zig:831`(raw ptr), `src/sema_func.zig:971`(spawn), `src/sema_resolve.zig:262` · `714` · `946`(FFI). 0.4.4 · 0.4.11 · 0.4.23 |
| builtin 전용 | intrinsic(`@memcpy`, `@bitCast` 등)과 `#[unsafe]` 등은 builtin 모듈만 | 런타임 내부 | `markBuiltinModule` |
| 자원 한도 | fuel, interrupt, 스택, 메모리 | 폭주 · 고갈 | 3.4절 |
| 호스트 능력 | `#[bind]` 함수 + 게이트(승인 · 규칙 · Landlock) | 세계에 닿는 일 전부 | tars-agent ADR 0006 · 0007 · 0026 |

설계상 중요한 관찰 셋.

첫째, 허용 표는 로더가 아니라 resolver로 만든다. 로더는 모듈이 처음 올라올 때 이름만 받고 한 번 불리므로, `core`가 먼저 올린
`meta`나 `math`가 쓰는 `c`를 스크립트의 `use`와 구별하지 못한다. resolver는 `use`마다 가져오는 쪽(`curUri`)을 받는다. 컴파일러가 스스로
찾는 내장 모듈(`@initBindLib`의 `c`)은 resolver를 부르지 않게 고쳐서(`Chunk.get_builtin_chunk`) "스크립트의 `use c`"만 정확히 걸러진다
(0.4.14, tars-agent 요청). 이것은 import 그래프의 간선에 출처를 붙이는 설계이고, Deno의 권한이 프로세스 전체에 걸리는 flag(경로 · 호스트별
allow-list는 있어도 어느 모듈이 요청했는지는 가르지 않는다)인 것과 달리 가져오는 모듈 단위다.

둘째, `deny_*`는 deny-list다. `deny_raw_ptrs`는 "식의 결과 타입이 raw pointer면 컴파일 오류"라는 타입 수준 규칙이라 경로를 하나씩 막는
것보다 넓다(`as[Ptr[int]] 8`도, `c.to_strz`도 같은 규칙에 걸린다). 하지만 새 std 모듈이 생길 때마다 권한 표면이 넓어지는 문제는 남는다.
0.5.9에서 `net` · `http`가 생겼지만 CLI 전용이라 라이브러리 기본 로더에는 없고, 0.5.10의 `retry`는 기본 로더에 실려 허용 표를 쓰는
호스트가 열지 정해야 한다(0.5.10 노트 "임베딩"). 표면이 넓어지는 방향을 모듈 표의 기본값(닫힘)이 막고 있다.

셋째, 남은 위험은 문서에 적혀 있다(`project_embedding_module_allowlist.md` "남은 위험"). `cy.eval`은 새 VM을 만들어 호스트의 로더 ·
resolver · deny 설정을 물려받지 않는다(`deny_ffi`를 켜면 `cy.VM` 생성이 panic). `meta.load(path)`는 컴파일 시점에 파일을 읽는다. 둘 다
허용 표에서 빼는 것이 지금의 답이다. 그리고 같은 주소 공간이므로, 컴파일러나 VM에 남은 메모리 안전 버그 하나가 호스트를 죽이거나
호스트 메모리를 읽는 길이 된다. tars-agent는 이를 세션당 프로세스 하나(ADR 0004, "격리가 공짜다")와 `crash/` 보관 · 비율 측정으로
덮는다(spec 08 "위험과 대응").

tars-agent의 결정 하나가 이 층 구조의 철학을 잘 보여 준다. ADR 0026은 "CodeAct는 배치의 힘을 주려는 것인데 `os`도 열어 주는 편이
낫지 않은가"라는 질문에 "배치의 힘(루프, 조건, 계산, 표준 모듈)은 모두 주고, 세계에 닿는 일(파일, 프로세스, 네트워크, 환경)은 능력으로만
한다"고 답했다. `os.exit` · `chdir` · `set_env`는 하네스 프로세스 자신을 바꾸고, `os.exec`에는 능력의 시간 상한 · 출력 상한 · 취소가
없기 때문이다. 모델은 Cyber 안내에서 `os.read_file`을 배우므로, 방향 D(`os`의 함수를 호스트 콜백으로 받는 임베딩 옵션)가 열린 요청이다.

### 3.4 자원 한도: 체크포인트 하나에 모인 네 가지

fuel과 interrupt는 같은 체크포인트에서 검사한다(코드 판독, `src/vm.c:391-398`).

```c
// Stops the eval when the host asked for it (`cl_vm_interrupt`) or the fuel ran out.
// Placed at loop back edges and calls, which every long-running program passes through.
#define CHECKPOINT() \
    do { \
        if (UNLIKELY(*(volatile u8*)t->c.interrupt || --t->c.fuel < 0)) { \
            RETURN(RES_INTERRUPT); \
        } \
    } while (false)
```

역방향 점프와 호출이 체크포인트이므로, 무한히 도는 프로그램은 반드시 이 둘 중 하나를 지난다(05장 3.4절: Feeley 1993이 비용을 분석한
interrupt polling 배치 가운데 balanced polling처럼 검사를 솎지 않는 가장 단순한 것). fuel은 Wasmtime의 fuel · Erlang의 reduction과 같은 계열의 "결정적 실행량" 한도이고, interrupt는 벽시계 한도를 다른
스레드의 타이머가 거는 수단이다(`cl_vm_interrupt`는 원자적 store 하나와 대기 중인 worker pool 깨우기, `src/lib.zig:457`). 두 한도 모두
panic과 같은 unwind로 끝나고 VM은 다시 쓸 수 있다.

스택과 메모리는 성장 지점에서 검사한다.

- 스택: `cl_vm_set_stack_limit`(기본 128 MiB, `cyber.h:583`). 넘으면 'Stack overflow. The stack limit is N bytes.' panic(F-40, 0.4.4).
- 메모리: `cl_vm_set_memory_limit`(`cyber.h:595`). 한도는 VM이 allocator로 쥔 전체 바이트(컴파일러와 로드된 모듈 약 2 MiB 포함)이고,
  거절은 스크립트가 힙이나 스택을 키우는 자리에서만 한다. 컴파일러와 호스트 함수의 할당은 세기만 하고 거절하지 않는다(F-41, 0.4.5).
  그래서 스크립트에 N 바이트를 주려면 `cl_vm_memory_used(vm) + N`으로 건다. 3.2절의 세션 증가와 합치면, 한도를 세션 시작에 한 번만
  걸면 턴이 쌓일수록 스크립트 몫이 eval당 약 11 KiB씩 준다. 턴마다 다시 거는 것이 맞는 사용법이다(이 장의 추론, tars-agent 문서는
  거는 시점을 적지 않았다).

옛 09장이 가장 큰 간극으로 꼽은 "호스트 함수 안에서 막힌 호출은 interrupt로 끊지 못한다"는 두 갈래로 풀렸다. 승인처럼 사람을
기다리는 대기는 VM 밖으로 옮겼고(3.5절), 프로세스 대기 같은 긴 호스트 작업은 협조적으로 끊는다: `cl_thread_interrupted(t)`(`cyber.h:967`,
0.4.21)를 호스트 함수가 때때로 보고 일찍 돌아오면, VM이 다음 체크포인트에서 멈추고 그 반환값은 버려진다. 다른 스레드에서 불러도
된다. 스윕될 값이 대리하는 호스트 자원(실행 중인 프로세스 등)은 `cl_vm_add_cleanup`(`cyber.h:976`, 0.4.21)으로 panic · interrupt 때
정리된다.

### 3.5 호스트 대기: `CL_AWAIT`로 도구 호출을 비동기로 잇기

문제는 이렇다. 스크립트가 `fs.write(path, text)`를 부르면 호스트는 사용자 승인을 받아야 하는데, 승인은 몇 초에서 몇 분이 걸린다.
그동안 (1) 스크립트의 실행 상태는 보존되어야 하고, (2) fuel과 벽시계는 흐르지 않아야 하며, (3) 승인 UI는 VM 호출 스택 한가운데가
아니라 루프의 바닥에서 그려져야 하고, (4) 사용자가 취소하면 스크립트를 깨끗이 버릴 수 있어야 한다.

옛 09장(0.4.2)은 다섯 길을 비교했다: 동기 호스트 함수, VM 루프 탈출점(`RES_AWAIT` + 재개 API), stackful fiber, 제너레이터를 요청
스트림으로, Future만으로. 당시 `RES_AWAIT → error.Await → CL_AWAIT` 반환 경로는 upstream에서 물려받아 연결돼 있었지만(`CL_AWAIT` 열거값은
2024-05 upstream 커밋 `16cfe032`부터 헤더에 있다) 그것을 만들어 내는 곳과 재개 API가 없었다. 0.4.8(2026-11-12)이 둘째 길을 구현했다.
코루틴 스펙(`docs/specs/2026-11-03-generator-and-fiber-coexistence.md`)의 "단계 1"이다.

핵심은 `await`가 VM을 떠나도 되는 조건이다(코드 판독, `src/vm.zig:1235-1252`).

```zig
/// Whether a wait of `t` can leave the VM with `CL_AWAIT`, without the panic of `canSuspendEval`.
pub fn evalCanLeave(t: *const cy.Thread) bool {
    return t == t.c.vm.main_thread and t.c.host_depth == 0;
}

pub fn canSuspendEval(t: *cy.Thread) bool {
    if (t != t.c.vm.main_thread) {
        _ = t.ret_panic("Cannot wait in a spawned thread for a future that the host or another context completes.");
        return false;
    }
    if (t.c.host_depth != 0) {
        // A host function called back into the VM. Its C frame can not be suspended.
        _ = t.ret_panic("Cannot await across a host call.");
        return false;
    }
    return true;
}
```

그리고 `zAwait`의 마지막 갈래(`src/vm.zig:1290`부터, 탈출은 `1341-1345`)는 이 스레드 안의 무엇도 future를 완료할 수 없을 때만 탈출한다.

```zig
            // Nothing in this thread can complete the future while it waits. Only the host can, so the eval
            // leaves the VM with `CL_AWAIT` and `cl_vm_resume` runs this `AWAIT` inst again.
            if (!canSuspendEval(t)) return vmc.RES_PANIC;
            t.c.vm.compiler.await_future = future;
            return vmc.RES_AWAIT;
```

메커니즘의 성질을 정리한다.

- one-shot continuation이고 그 표현은 "VM 스택 자체"다. Cyber의 VM 스택은 C 스택과 분리돼 있으므로(05장), main 스레드가 호스트
  프레임 없이 `AWAIT` 명령에 있을 때 `execBytecode`에서 돌아와도 잃는 것이 없다. pc는 `AWAIT` 명령을 다시 가리키고, `cl_vm_resume`은
  그 명령을 다시 실행한다(완료됐으면 통과, 아니면 다시 `CL_AWAIT`). Lua 5.2의 `lua_yieldk`처럼 C 쪽 continuation 함수를 요구하지 않는 대신,
  호스트 프레임이 끼면 아예 탈출하지 않는다(`host_depth != 0`이면 panic).
- 함수 색이 없다. 모델이 보는 API는 동기다. tars-agent는 호스트 모듈 소스에 `#[bind] fn read_async(path str) -> Future[!str]`와
  `fn read(path str) -> !str: return read_async(path).await()`를 함께 넣는다(ADR 0011). 래퍼가 `await`를 감추므로 프롬프트 안내가 바뀌지
  않고, 호출 깊이 · 제너레이터 본문에도 제약이 없다. C# · JS · Rust의 stackless async가 `async`를 호출 사슬 전체에 전염시키는 것과 대조된다
  (07장 function coloring).
- 실행 한도와 분리된다. fuel은 다시 채워지지 않고 eval 전체를 센다. 멈춘 동안 들어온 interrupt 요청은 `cl_vm_resume`이 지운다
  (`cyber.h:558-564`). 그래서 승인 대기 중에 벽시계 타이머가 울려도 스크립트를 끊지 않고, 멈춘 eval을 끊는 길은 `cl_vm_abandon` 하나다.
  결과는 interrupt와 같다(최상위 지역 소실, 선언 유지).
- 요청 식별은 포인터가 아니라 태그다. `cl_future_new(t, future_t, tag)`의 태그(호스트의 요청 번호, 1부터)를 `cl_future_tag`로 읽는다.
  스크립트가 await하지 않고 버린 future는 바로 해제되어 그 주소가 다음 `cl_future_new`에 재사용될 수 있기 때문이다. 태그 0은 호스트가
  만들지 않은 future(스크립트의 `FutureResolver`, spawn)다.
- fiber와 합성된다. fiber 안의 await는 그 fiber만 멈추고, eval은 루트 맥락이 기다릴 때(루트의 await, `Future.wait_any`, `Fiber.wait_ready()`,
  `scope` 블록의 합류) 탈출한다. 그때 `cl_vm_pending_futures`가 기다리는 future 전부를 준다(이 장의 실험 t4: 두 fiber가 동시에 요청을
  걸어 `pending=2`). tars-agent는 그중 요청 번호가 가장 작은 하나만 묻는다(ADR 0016).
- 0.5.10의 timer와 합성된다. fiber 안의 `time.sleep`과 `time.after`, `Scope.timeout`의 시한은 VM이 스스로 완료하는 timer future라
  `cl_vm_pending_futures`에 없다. timer만 기다리는 eval은 탈출하지 않고 VM 안에서 잔다(100 ms마다 interrupt를 본다). 호스트 future와 timer를
  함께 기다리면 탈출하고, 호스트는 `cl_vm_next_timer(vm)`(다음 timer까지 나노초, 없으면 -1, `cyber.h:556`, `src/lib.zig:449`)의 시각까지는
  완료한 것이 없어도 resume해야 한다. 실험 t16이 `next_timer=29994958`(약 30 ms)을 보인다. 이 계약 때문에 "태그 0이면 abandon"이라는
  규칙도 "태그 0이고 `cl_vm_next_timer`가 -1이면 abandon"으로 바뀌었다(0.5.10 노트).

tars-agent ADR 0011의 "버린 대안" 표는 이 설계 공간을 잘 요약한다.

| 대안 | 버린 이유 |
|---|---|
| 능력 안에서 동기 블록(세션당 OS 스레드) | 승인 UI가 VM 호출 스택 한가운데서 돈다(제어 방향). 막힌 호스트 호출은 interrupt로 못 끊어 능력마다 취소 플래그가 필요. 벽시계가 사람의 시간을 센다 |
| fiber로 해결 | 'Cannot suspend across a host call.' 루트 맥락의 `suspend`는 no-op |
| 거부 후 재시도(`error.NeedsApproval`) | 승인마다 모델 왕복과 토큰. 모델이 다시 쓰는 코드가 처음과 같다는 보장이 없다 |
| 스크립트 단위 사전 승인 | 인자가 런타임에 정해져 정밀하지 않다 |

마지막 두 행이 CodeAct 특유의 고려다. JSON 도구 호출이라면 "거부 후 재시도"가 자연스럽지만, 코드 행동에서는 같은 스크립트의 앞부분
부작용이 이미 일어났을 수 있고 모델이 다시 쓸 코드가 같다는 보장이 없다. 그래서 승인은 "호출마다, 실제 인자로" 해야 하고, 그러려면
실행 중간에 멈출 수 있어야 했다. Claude Code의 Code Mode 문서가 auto mode 분류기에 대해 "실행 중에 계산된 값은 보지 못한다"고 적는다는
tars-agent 참고 문서의 기록은 같은 문제를 반대쪽에서 본 것이다.

### 3.6 모델이 쓰는 코드를 위한 진단 설계

#### 3.6.1 문구 정책

설계 원칙 5(`project_direction.md`): "오류 문구는 고칠 길을 말한다. 무엇이 틀렸는지, 어느 이름 · 타입인지, 어떻게 고치는지를 한 문장에
담는다." 이 원칙의 대부분은 tars-agent의 스파이크가 만든 요청에서 나왔다. 릴리스 노트에서 tars-agent 요청으로 고친 묶음은 다음과 같다
(문서 근거).

| 릴리스 | 출처 | 내용 |
|---|---|---|
| 0.4.11 | M0 스파이크 · 요청서 | 처음 쓰는 이름에 `=`, `else if`, `elif`, `#` 주석, 풀지 않은 `!T`의 메서드 호출, `?else` 우선순위, 참조의 산술, 없는 필드에 메서드 제안, `to_upper` 등 다른 언어 이름, 보간 안 보간, `|...|` 안의 값, 튜플 반환, 세션 최상위 캡처 |
| 0.4.12 | 0.4.11 CodeAct 회차 | `for p |s| in ...`, `q: byte = 0`, `none`과 비교, 옵션 아닌 값의 `?else`, 연산자 타입 불일치를 연산자로 설명 |
| 0.4.13 · 0.4.14 | 0.4.12 스파이크 | 길이를 바꾸는 `Slice` 메서드 결과(크래시 원인), `use c` 없는 `#[extern]`의 크래시, resolver 허용 표, 패키지의 모듈 API(`cyber doc --api`) |
| 0.4.16 | 0.4.15 비교 회차 | `!T`가 아닌 함수 안의 `!`, `.!`, `^[]T`의 제자리 메서드 |
| 0.4.17 | 0.4.16 CodeAct 회차 | Python 슬라이스 `s[:200]`, `for 0..n |_|:` 위치, 블록 안 `xs.pop()`, `path.basename` |
| 0.4.18 | 세션 요청 | 실패한 특수화 뒤 세션 세그폴트, `[]T` 원소의 복사 가능성, borrow한 값의 `for` |

이 정책은 Elm · Rust 진단 전통의 연장이지만 독자가 다르다. 사람용 진단은 원인 설명이 중심이고 고칠 꼴은 보조다. 모델용으로는 고칠 꼴이
중심이어야 한다. 모델은 문구를 거의 그대로 따르기 때문이다. tars-agent 5.1절의 분류가 이것을 보여 준다: 0.4.12 회차의 컴파일 오류 51건 중
가장 흔한 'Can not print `!str`. Unwrap it with `!` first ...'(20건)는 문구가 고칠 꼴을 말해 모두 한 스텝에 고쳐졌고, 고칠 꼴이 없는
삼항 `c ? a : b`('Expected `else`.')나 `sort()`의 `OpaqueFunc` 노출 문구는 따로 요청 후보로 남았다.

#### 3.6.2 구현: 별칭 표, 대소문자 변환, 편집 거리

멤버 제안은 세 단계다(코드 판독, `src/sema_hint.zig:12` `member_aliases`, `:64` `suggestMember`, `:286` `closestSym`, `:346` `editDistance`).

1. 결과 · 옵션 풀기: `!T`나 `?T`에 `T`의 멤버를 부르면 이름 제안 대신 "`!`로 먼저 풀라"를 말한다.
2. 다른 언어 이름의 명시적 별칭 표: `startsWith` · `startswith` · `hasPrefix` → `starts_with`, `find` · `indexOf` → `index`, `strip` → `trim`,
   `basename` → `base`, `push` · `add` → `append` 등. Python · JS · Go · Swift의 이름이 섞여 있다. 이것은 "모델의 사전 지식을 오류 문구로
   번역한다"는 장치다.
3. camelCase → snake_case, 그다음 편집 거리로 가장 가까운 멤버.

제안은 구조화된 데이터로도 나간다. 0.4.16의 `CLReport`에 `has_fix` · `fix_pos` · `fix_end_pos` · `fix_text` · `fix_title`이 있다
(`cyber.h:722` 부근). LSP quick fix와 같은 정보이고, 호스트가 모델에게 문구 대신 "이 바이트 범위를 이 글자로 바꿔라"를 줄 수도 있고,
하네스가 자동으로 적용할 수도 있다(아직 그렇게 쓰는 호스트는 없다). `cl_vm_set_error_recovery`(0.4.10)를 켜면 본문마다 오류를 모아
`cl_vm_compile_report`로 준다. 이 장의 실험 t17이 세 오류와 그중 하나의 `fix[34..44]='starts_with'`를 보인다.

#### 3.6.3 빈 곳

실행으로 확인한 빈 곳 둘(5.3절):

- 지역 변수 이름의 오타에는 제안이 없다. `total := 1` 뒤 `print(totl)`은 'Undeclared variable `totl`.'뿐이다. 멤버(`startsWith`)와
  모듈 심볼(`path.basename`)에는 'Did you mean ...?'이 붙는다. 지역의 편집 거리 제안은 범위(scope) 안 이름 집합을 훑어야 하므로 비용 ·
  오탐의 판단이 따로 필요하다.
- 삼항 `n > 2 ? 1 : 0`은 여전히 'Expected `else`.'다(0.4.12 회차에서 이미 "말하지 않는다"로 분류된 것). `if (cond) a else b`를 알려 줄 수
  있는 자리다.

### 3.7 정적 타입이 LLM 생성 코드에 주는 이점과 비용

이점은 "조용히 틀리는 코드"를 실행 전에 막는 것이다. 이 장에서 실행 확인한 셋:

- 오류 이름 오타: `if err == error.NotFoud:`는 '`error.NotFoud` is not in the error set `FsError`, so the comparison is always false. Did you
  mean `error.NotFound`? Its names are `NotFound` and `PermissionDenied`.'(0.5.5의 typed error set, 메시지 생성은 `src/sema_err.zig:71`).
  동적 언어라면 이 비교는 늘 false인 채로 돈다. 모델이 쓴 스크립트는 오류 이름으로 분기하므로(`project_error_sets.md` "tars-agent에서는
  ... 곧 품질 문제다"), 이 검사는 설계 원칙 6의 대표 사례다.
- id 혼동: newtype `UserId`/`OrderId`를 섞으면 'Expected argument `UserId`, found `OrderId`, ...'(0.5.4). 런타임 비용은 없다(값 타입).
- 풀지 않은 결과: `print(read('a.txt'))`는 'Can not print `!str`. Unwrap it with `!` first, ...'. Python이라면 예외 객체가 아니라 값이
  출력되거나 나중에 터진다.

비용은 측정된 것이 있다(문서 근거, tars-agent 5절 ~ 5.5절, 과제 셋 · 회차 다섯까지의 작은 표본).

| 모델 | CodeAct 과제당 컴파일 오류(0.4.12 → 0.4.15 → 0.4.16 → 0.4.18) | 통과 |
|---|---|---|
| DeepSeek-V4.1-Flash 사고 없음 | 0.33 → 0.78 → 0.22 → 0.33 | 9개 중 8 ~ 9 |
| DeepSeek-V4.1-Flash effort high | 0.33 → 0.00 → 0.67 → 0.33 | 9개 중 8 ~ 9 |
| qwen3.8-flash | 2.80 → 2.20 → 2.27 → 3.00 | 15개 중 14 ~ 15 |
| qwen3.8-max | 1.00 → 0.33 → 1.00 → 0.33 | 3개 중 3 |

읽는 법: 오류는 거의 모두 그 과제 안에서 고쳐졌고 CodeAct 실패는 대부분 과제 해석 실패였다. 작은 모델은 과제당 2 ~ 3건의 컴파일 오류,
곧 스텝 2 ~ 3개와 그만큼의 입력 토큰을 쓴다. 회차 사이의 흔들림이 커서, 문구 개선(0.4.16 ~ 0.4.17)이 이 숫자를 움직였다고 말할 수 없다
(tars-agent 문서 스스로 그렇게 적는다). 가장 흔한 오류는 네 회차 내내 `!str`을 풀지 않은 출력(12 ~ 20건)과 `for x in xs:`(3 ~ 9건)였다.
둘 다 문구는 완벽하지만 되풀이된다. 이것은 문구의 문제가 아니라 "모델의 Python 사전 지식과 언어의 차이"를 모델이 과제 안에서 배우고
과제 밖으로 가져가지 못하는 문제다.

이 데이터가 언어 설계에 주는 시사점은 둘이다. 하나는 "언어를 모델의 기대에 맞추는 쪽이 안내로 가르치는 것보다 싸다"(tars-agent spec 08의
"조건부: 문자열, Array, Map 보강")는 판단이 실제로 이뤄졌다는 것이다: 0.4.11의 인자 없는 `trim()`, 0.4.15의 제자리 `append`(Python의
list와 같은 꼴, 0.4.12의 `xs = xs.append(v)`는 이제 고칠 꼴을 말하는 오류), 0.5.9의 `Set[T]`. 다른 하나는 반대 방향의 판단도 있다는 것이다:
`for x in xs:`는 언어를 바꾸지 않고 문구로만 대응했다(`for xs |x|:`가 캡처 문법과 통일돼 있어 바꿀 이유가 약하다). 어느 쪽을 고를지의
기준은 아직 명시돼 있지 않다(8절 연구 과제).

### 3.8 시작 비용과 크기

에이전트 루프에서 시작 비용은 두 가지다: 세션 VM을 만들고 첫 eval을 하는 비용(세션당 한 번), 턴마다의 validate + eval 비용.

| 항목 | 값 | 근거 |
|---|---|---|
| `cl_vm_init` | 0.04 ~ 0.28 ms(macOS), 0.10 ~ 1.25 ms(Linux docker) | 실행 확인, 5.1.2절 |
| 첫 validate + eval(core 로드 · 컴파일 포함) | 3.6 ~ 4.3 ms(macOS), 3.8 ~ 5.7 ms(Linux) | 실행 확인 |
| 같은 세션의 validate + eval 한 쌍 | 약 28 µs(macOS), 약 41 µs(Linux) | 실행 확인, 200회 평균 |
| CLI `print(1)` 전체 | 7.3 ms ± 0.3, 8.5 MiB(macOS, 부하 높은 상태) | 실행 확인, hyperfine |
| `libcyber.a` ReleaseSafe | 3.67 MB(macOS), 3.74 MB(Linux musl), `cl_` 심볼 149개 | 실행 확인 |
| VM 하나가 쥔 메모리(첫 eval 뒤) | 2,161 KiB(macOS), 2,043 KiB(Linux) | 실행 확인, `cl_vm_memory_used` |

0.5.10의 lazy function bodies(`98a76dea`)가 이 표의 첫 eval 비용을 좌우한다. core와 표준 모듈의 함수 본문을 프로그램이 닿을 때만
검사 · 생성하므로 `use os` + `print(1)`이 컴파일하던 함수가 696개에서 168개로 줄었고 CLI 시간이 17.8 ms에서 9.8 ms가 됐다(0.5.10 노트,
`project_startup_compile_cost.md`). 임베딩 호스트는 `cl_mod_lazy_bodies(mod)`(`cyber.h:1083`)로 자기 능력 모듈에도 같은 방식을 쓸 수 있다.
대가는 의미론적이다: 닿지 않는 std 본문의 컴파일 오류는 보고되지 않는다. Zig의 lazy analysis와 같은 대가이고, Cyber는 오류 복구 모드와
테스트 "Every body of the standard modules compiles."로 std 쪽 회귀를 막는다. 사용자 스크립트는 여전히 전부 검사한다(모델에게 "쓰지 않은
함수의 오류"를 숨기지 않는다).

---

## 4. 소스 읽기 지도

| 순서 | 위치(c2e4dbd0) | 볼 것 |
|---|---|---|
| 1 | `examples/libcyber/host_await.c` | 미완료 future, 태그, 승인 · 거부 · 취소의 최소 호스트 |
| 2 | `src/include/cyber.h:283-306` | `CLEvalConfig`: `persist_main`, `deny_raw_ptrs`, `deny_spawn`, `deny_ffi` |
| 3 | `src/include/cyber.h:470-569` | `CL_AWAIT` 계약: `cl_future_new` · `complete` · `pending_futures` · `next_timer` · `resume` · `abandon` |
| 4 | `src/include/cyber.h:571-598`, `:963-976` | interrupt · fuel · 스택 · 메모리 한도, `cl_thread_interrupted`, `cl_vm_add_cleanup` |
| 5 | `src/include/cyber.h:610-760` | `cl_vm_validate`, `CLCompileError`, `CLReport`의 fix, 오류 복구 |
| 6 | `src/vm.c:391-398` | `CHECKPOINT` |
| 7 | `src/vm.zig:1235-1350` | `evalCanLeave`, `canSuspendEval`, `zAwait`(spawn 갈래 · timer 갈래 · 탈출) |
| 8 | `src/lib.zig:322-470`, `:545` | `cl_vm_eval*` · `resume` · `abandon` · `next_timer` · `interrupt` · `validate`의 export |
| 9 | `src/vm.zig:575-610` | `copyMainLocalSaves`, `dropMainLocalSaves`(세션 이월) |
| 10 | `src/sema_local.zig:280`, `:411` | 지역 256개 한도, 세션의 borrow 지역 금지 |
| 11 | `src/sema_expr.zig:831-884`, `src/sema_func.zig:971`, `src/sema_resolve.zig:262` · `714` · `946` | deny 옵션의 sema 검사 |
| 12 | `src/compiler.zig:2419-2435` | 라이브러리 기본 로더의 모듈 표 |
| 13 | `src/sema_hint.zig:12-135`, `:286`, `:346` | 별칭 표, `suggestMember`, `closestSym`, `editDistance` |
| 14 | `src/parser.zig:2759`, `:3346`, `:3564` | `for x in xs`, `elif`, `#` 주석의 파서 진단 |
| 15 | `src/lib_test/session.zig:951` | resolver 허용 표 테스트(동작 명세) |
| 16 | tars-agent `docs/spec/02-agent-loop.md`, `08-cyber-implementation.md`, ADR 0011 · 0016 · 0026 | 이 API를 실제로 쓰는 쪽의 계약 |

---

## 5. 실험

예제는 `/private/tmp/claude-501/s/457574095766/scratchpad/ex/09/` 아래에 있다(`cli/` 스크립트 28개, `host/agent_host.c` ·
`host/session_growth.c`, 실행기 `run_cli.sh`). CLI는 BRIEF의 두 바이너리(c2e4dbd0 ReleaseSafe, macOS aarch64 · Linux aarch64 musl)로,
C 호스트는 같은 커밋에서 `zig build lib -Doptimize=ReleaseSafe`(macOS)와 `-Dtarget=aarch64-linux-musl -Dcpu=baseline`(Linux)로 만든
`libcyber.a`에 `zig cc`로 링크해 macOS와 `alpine` 컨테이너에서 돌렸다.

### 5.1 세션 호스트: validate → eval → `CL_AWAIT`

#### 5.1.1 호스트의 모양

`agent_host.c`는 tars-agent의 한 스텝을 줄인 것이다. 능력 `fs.read`는 미완료 `Future[!str]`을 돌려주고, resolver는
`core` `math` `json` `regex` `time` `fs`만 스크립트에 허용하며, 설정은 `persist_main` · `deny_raw_ptrs` · `deny_spawn` · `deny_ffi`를
모두 켠다. 머리말 eval 뒤에 fuel 1,000,000, 스택 1 MiB, 메모리 `used + 8 MiB`를 건다. 턴 하나의 핵심부:

```c
CLResultCode v = cl_vm_validate(vm, CL_BYTES(src));
if (v != CL_SUCCESS) { /* CLCompileError를 결과로 */ return; }
CLResultCode code = cl_vm_evalx(vm, CL_BYTES("main"), CL_BYTES(src), cfg, &res);
while (code == CL_AWAIT) {
    CLFuture* list[MAX_REQ];
    size_t n = cl_vm_pending_futures(vm, list, MAX_REQ);
    // 요청 번호가 가장 작은 것 하나만 묻는다(tars-agent ADR 0016의 방식).
    CLFuture* f = /* list에서 cl_future_tag가 가장 작은 것 */;
    uint64_t tag = cl_future_tag(f);
    if (tag == 0 || tag > (uint64_t)num_req) { cl_vm_abandon(vm); code = CL_ERROR_INTERRUPT; break; }
    int d = policy(req_path[tag - 1]);
    if (d < 0) { cl_vm_abandon(vm); code = CL_ERROR_INTERRUPT; break; }      // 취소
    if (d == 0) cl_future_complete_error(vm, f, cl_error(vm, CL_BYTES("Denied")));
    else { CLstr s = cl_str_init(cl_vm_main_thread(vm), CL_BYTES(buf)); cl_future_complete(vm, f, &s); }
    code = cl_vm_resume(vm, &res);
}
```

이 실험 호스트는 0.5.10의 timer 규칙을 단순화했다: 태그 0이면 바로 abandon한다. 0.5.10 계약대로라면 `cl_vm_next_timer`가 -1일 때만
abandon하고, 아니면 그 시각까지 기다렸다 resume해야 한다. t16에서는 timer future가 목록에 없으므로 이 단순화가 드러나지 않는다.

#### 5.1.2 출력(macOS, 실행 확인)

```
[t0 preamble]
  eval: CL_SUCCESS
memory_used after preamble: 2161 KiB
[t1 session state]
  out: 42
  eval: CL_SUCCESS
[t2 typo caught by validate]
  validate: CL_ERROR_COMPILE
  compile_error kind=2 line=1 col=7 len=4 msg='Undeclared variable `totl`.'
[t3 capability, approved and denied]
  CL_AWAIT pending=1 next_timer=-1
  approve #1 /tmp/a.txt
  out: contents of /tmp/a.txt
  CL_AWAIT pending=1 next_timer=-1
  deny #2 /etc/shadow
  out: /etc/shadow: error.Denied
  eval: CL_SUCCESS
[t4 two fibers wait at once]
  CL_AWAIT pending=2 next_timer=-1
  approve #1 /tmp/x
  out: contents of /tmp/x
  CL_AWAIT pending=1 next_timer=-1
  approve #2 /tmp/y
  out: contents of /tmp/y
  eval: CL_SUCCESS
[t5 cancel while suspended]
  CL_AWAIT pending=1 next_timer=-1
  cancel #1 /cancel/me -> cl_vm_abandon
  eval: CL_ERROR_INTERRUPT
  summary: panic: Abandoned while awaiting a future.
[t6 after abandon: locals reset, functions kept]
  out: 2
  eval: CL_SUCCESS
[t6b]
  validate: CL_ERROR_COMPILE
  compile_error kind=2 line=1 col=7 len=5 msg='Undeclared variable `total`.'
[t7 module outside the allow table]
  validate: CL_ERROR_COMPILE
  compile_error kind=2 line=1 col=1 len=0 msg='Failed to resolve module `os`.'
[t8 deny_raw_ptrs]
  validate: CL_ERROR_COMPILE
  compile_error kind=2 line=1 col=6 len=14 msg='Raw pointer type `Ptr[int]` is not allowed. The host disabled raw pointers for this script (`deny_raw_ptrs`).'
[t9 deny_spawn]
  validate: CL_ERROR_COMPILE
  compile_error kind=2 line=3 col=6 len=10 msg='`spawn` is not allowed. The host disabled threads for this script (`deny_spawn`). Use `fiber` or a `scope` block for concurrent work.'
[t10 deny_ffi]
  validate: CL_ERROR_COMPILE
  compile_error kind=2 line=1 col=3 len=12 msg='`#[extern]` is not allowed. The host disabled C FFI for this script (`deny_ffi`).'
[t11 fuel]
  eval: CL_ERROR_INTERRUPT
  summary: panic: Out of fuel.
[t12 stack limit]
  eval: CL_ERROR_PANIC
  summary: panic: Stack overflow. The stack limit is 1048576 bytes.
[t13 memory limit]
  eval: CL_ERROR_PANIC
  summary: panic: OutOfMemory
[t15 wall clock (fuel off, interrupt after 200 ms)]
  eval: CL_ERROR_INTERRUPT
  summary: panic: Interrupted.
  elapsed ~210 ms
[t16 timer and host future together]
  CL_AWAIT pending=1 next_timer=29996334
  approve #1 /tmp/z
  out: contents of /tmp/z
  out: woke
  eval: CL_SUCCESS
[t17 error recovery and fixes]
  validate: CL_ERROR_COMPILE, reports=3
  #0 5:7 'Undeclared variable `s`.'
  #1 2:14 'Can not find the symbol `startsWith` in `str`. Did you mean `starts_with`?' fix[34..44]='starts_with'
  #2 4:12 'Undeclared variable `totl`.'
[t14 still alive]
  out: 42
  eval: CL_SUCCESS
memory_used at end: 8285 KiB, live objects before deinit: 0
```

Linux(alpine, 정적 musl)와의 차이는 숫자 넷뿐이다: 머리말 뒤 메모리 2,043 KiB(macOS 2,161), t15 경과 202 ~ 210 ms, t16 `next_timer`
29,995,750 ns 안팎, 끝 메모리 8,081 KiB(macOS 8,285). 출력 줄과 결과 코드는 같다. 끝 메모리가 머리말 뒤보다 6 MiB 큰 것은 시간 측정용으로
넣은 200회 eval(5.1.3절)의 청크 누적 때문이다.

관찰:

- t1 → t6b: 세션 지역(`total`)은 t1에서 이월되고, t5의 abandon 뒤에는 사라지며('Undeclared variable `total`.'), 함수 `bump`은 남는다.
  `cl_vm_reset_pending`은 false(reset이 아니다).
- t3: 거부는 예외가 아니라 값이다. 스크립트의 `!else |err|`가 `error.Denied`를 받아 처리하고 eval은 `CL_SUCCESS`다(spec 02의 denied 행).
- t4: `scope` 블록의 두 fiber가 동시에 요청을 걸어 `pending=2`. 하나를 완료하고 resume하면 남은 것으로 다시 `CL_AWAIT`.
- t7 ~ t10: 네 층(resolver, `deny_raw_ptrs`, `deny_spawn`, `deny_ffi`)이 모두 validate에서, 곧 실행 전에 거절한다. 문구가 원인 flag의 이름을
  말하므로 모델은 다시 시도하지 않을 근거를 얻는다(`agent-guide.md`의 "Modules" 절이 "다시 시도하지 말라"를 말한다).
- t11 ~ t15: 네 한도 모두 VM을 살려 둔다(t14). 끝에 살아 있는 객체 0.
- t16: timer는 `pending`에 들어가지 않고 `next_timer`로만 보인다.

#### 5.1.3 시간과 세션 증가(실행 확인)

같은 호스트의 시간 측정(각 3회, 표는 범위):

```
macOS: timing: cl_vm_init 0.04 ms, first validate+eval 3.60 ms
       timing: 200 x (validate + eval) 5.52 ms
Linux: timing: cl_vm_init 0.10 ms, first validate+eval 3.98 ms
       timing: 200 x (validate + eval) 8.24 ms
```

`session_growth.c`는 `persist_main` 세션에서 한 줄 eval을 1,000번 하며 `cl_vm_memory_used` 증가를 잰다.

```
'y := total + 1' x10: memory_used +105 KiB
'y := total + 1' x100: memory_used +1092 KiB
'y := total + 1' x1000: memory_used +10895 KiB
'total += 1' x10: memory_used +106 KiB
'total += 1' x100: memory_used +1071 KiB
'total += 1' x1000: memory_used +10912 KiB
```

Linux는 같은 모양이다(x1000에서 10,895 KiB · 10,790 KiB). eval당 약 10.6 ~ 10.9 KiB이고, `project_memory_limit.md`가 0.4.x에서 잰
9.6 KB(`x := 1`)보다 조금 크다. 에이전트 세션 한 번이 수백 턴이면 수 MiB이고, 3.4절대로 메모리 한도의 스크립트 몫을 갉아먹는다.

### 5.2 옛 "규칙 5"류 실험의 재실행

옛 09장 2.5절의 "안전 부분집합" 규칙 13개 중 다수는 런타임 결함 때문에 생긴 임시 규칙이었다. 당시 재현 스크립트를 0.5.10에서 다시
돌렸다(CLI, 실행 확인). 출력의 경로 접두사는 줄였다.

| 스크립트 | 0.4.2(옛 장의 기록) | 0.5.10 macOS · Linux | 고친 릴리스 |
|---|---|---|---|
| `r1_loc256.cy` 지역 256개 | `0` | `0`(rc=0) | |
| `r1_loc257.cy` 지역 257개 | 'integer does not fit in destination type' 컴파일러 panic(F-08) | 'CompileError: Too many local variables. A function can have at most 256 locals, including hidden temporaries.' rc=1 | 0.4.4 `04096230` |
| `r2_lit70000.cy` 70,000바이트 리터럴 | `4464`(조용한 오답, F-24) | 'CompileError: String literal too long. A string literal can have at most 65535 bytes. Split it and join the parts at runtime.' rc=1 | 0.4.4 `10f8290b` |
| `r3_cte.cy` `const`의 `+=` | `15`, `5`(조용한 오답, F-20) | `15`, `15` | 0.4.4 `02f39e67` |
| `r4_overload.cy` `show(float)` 뒤 `show(int)` | `float`(F-21) | `int` | 0.4.4 `cf4aa84a` |
| `r5_rawptr.cy` `as[Ptr[int]] 8` 역참조(CLI, deny 없음) | 'Segmentation fault at address 0x8' | 같다. 아래 | 임베딩은 0.4.4 `deny_raw_ptrs`(5.1 t8) |
| `r6_bigbody.cy` 12,000줄 `while` 본문 | 런타임 크래시(F-09) | 'CompileError: Function body too large. A jump can span at most 32767 bytecode slots. Move part of the body into another function.' rc=1 | 0.4.4 |

`r5_rawptr.cy`의 0.5.10 출력(macOS, rc=134):

```
Segmentation fault at address 0x8
Cannot print stack trace: stack tracing is disabled
thread 28192268 panic: integer does not fit in destination type
Cannot print stack trace: stack tracing is disabled
```

Linux도 rc=134이고 스레드 번호가 다르며 셸이 `Aborted`를 덧붙인다. CLI에는 `deny_raw_ptrs`를 켤 길이 없으므로 이것은 의도된 동작이다
(CLI는 신뢰하는 스크립트를 돌린다). 다만 세그폴트 처리기 뒤에 두 번째 panic('integer does not fit in destination type')이 이어지는 것은
처리기 자체의 결함으로 보인다(8절).

`r6_bigbody.cy`와 `r2_lit70000.cy`의 진단은 위치를 두 번 찍는다. 두 번째는 라벨 없이 `1:1`(main 블록 전체)을 가리킨다. 의미 있는
문맥인지 확인하지 못했다.

결론: 옛 규칙 3 ~ 8과 11 ~ 13("언젠가 런타임이 고치면 풀릴 임시 규칙")은 모두 풀렸다. 한계는 사라진 것이 아니라 "조용한 오답이나
호스트 crash"에서 "고치는 법을 말하는 컴파일 오류"로 바뀌었다. 이것이 0.4.x의 전형적인 수정 방식이다(설계 원칙 7: 구멍은 경고 단계 없이
바로 오류).

| 옛 규칙 | 0.5.10 상태 |
|---|---|
| 1 `print`는 함수, 버리는 값은 `_ =` | 유지(언어 규칙) |
| 2 값 타입 위주, `move` · `&` · `^T` 피하기 | 유지(`agent-guide.md` Principles, tars-agent 부분집합). 0.4.17의 last-use move로 `move`를 적을 일이 줄었다 |
| 3 제너레이터 금지(F-01 ~ F-03) | 해제 가능. F-01 · F-02 · F-03 0.4.3 수정 |
| 4 `spawn` · `await` 금지 | 임베딩은 `deny_spawn`으로 강제(0.4.11). `await`는 능력 래퍼가 감춘다 |
| 5 지역 256 · 리터럴 65535 · 긴 본문 | 컴파일 오류로 바뀜(위 표) |
| 6 오버로드 금지(F-21) | 해제(0.4.4) |
| 7 `const`의 복합 대입(F-20) | 해제(0.4.4) |
| 8 `as[Ptr[T]]` · `use c` · `use os` | `deny_raw_ptrs` · `deny_ffi` · resolver · 기본 로더로 강제 |
| 9 Option은 `if x |v|:`로 | 유지(권고) |
| 10 도구 실패는 값으로 | 유지, 언어 차원에서 `!T`와 `cl_future_complete_error`로 구현됨 |
| 11 trait 시그니처 직접 확인(F-22) | 해제(0.4.4) |
| 12 std 결함 회피 | 해제(F-70 · F-71 · F-72 · F-74는 0.4.4, F-73은 0.4.3 커밋 `db9f636d`에서 재현되지 않음) |
| 13 int64 범위 리터럴(F-76) | 넘는 리터럴은 컴파일 오류(0.4.4 `aeded5b1`) |

### 5.3 모델의 흔한 실수와 진단(실행 확인)

tars-agent 회차에서 되풀이된 실수와 이 장이 더한 몇 가지를 CLI로 돌렸다. 첫 줄만 싣는다. macOS와 Linux 출력은 경로 접두사를 빼면
같다(파일 20개).

| 파일 | 모델이 쓴 꼴 | 0.5.10 진단 첫 줄 | 고칠 꼴을 말하는가 |
|---|---|---|---|
| `m01` | `for x in xs:` | 'ParseError: Expected `:` or `|x|:`. A `for` loop is written `for xs |x|:` or `for 0..n |i|:`, not `for x in xs:`.' | 예 |
| `m02` | `elif n == 3:` | 'ParseError: `elif` is not a keyword. Write `else cond:`, not `elif cond:`.' | 예 |
| `m03` | `# count lines` | 'ParseError: A comment starts with `--`, not `#`.' | 예 |
| `m04` | `print(read('a.txt'))`, `read`는 `!str` | 'CompileError: Can not print `!str`. Unwrap it with `!` first, or handle the error with `!else` or `try`.' | 예 |
| `m05` | `s.length` | 'CompileError: Field `length` does not exist in `str`. Did you mean the method `len()`?' | 예 |
| `m06` | `s.startsWith('he')` | 'CompileError: Can not find the symbol `startsWith` in `str`. Did you mean `starts_with`?' | 예 |
| `m07` | 루프 안 `total = i`(선언 없음) | 'CompileError: Undeclared variable `total`. To declare a new variable, write `total := ...`.' | 예 |
| `m08` | `s[:3]` | 'ParseError: A slice is written `s[..3]`, `s[2..]` or `s[1..3]`, not `s[:3]`.' | 예 |
| `m09` | `n > 2 ? 1 : 0` | 'ParseError: Expected `else`.' | 아니오 |
| `m10` | `xs = xs.append(1)` | 'CompileError: `append` changes `xs` in place and returns nothing. Write `xs.append(1)` as a statement.' | 예 |
| `m11` | `err == error.NotFoud` | '... is not in the error set `FsError`, so the comparison is always false. Did you mean `error.NotFound`? Its names are `NotFound` and `PermissionDenied`.' | 예 |
| `m12` | `find(OrderId{42})` | 'CompileError: Expected argument `UserId`, found `OrderId`, when calling `fn find(UserId) -> str`.' | 타입은 말한다 |
| `m13` | `_ = xs.remove(0)` | 'CompileError: `remove` changes `xs` in place and returns nothing. Write `xs.remove(0)` as a statement, or `xs.removed(0)` for a new list that leaves `xs` as it was.' | 예(0.4.12에서는 VM 세그폴트였다) |
| `m14` | `let x = 1` | 'ParseError: Cyber has no `let`. Declare with `x := 1`, or `var x int = 1` for a type.' | 예 |
| `m15` | `xs := [1, 2, 3]` | 'ParseError: A list literal uses braces: `{a, b}` or `[]T{a, b}`.' | 예 |
| `m16` | `q: int = 0` | 'ParseError: To declare a typed variable, write `var q int = 0` or `q := int(0)`.' | 예 |
| `m17` | `int` 함수 안의 `int.parse('12')!` | 'CompileError: Expected a `!T` or `error` return type for `!`. The function `f` returns `int`, so `!` can not pass the error on. Declare it `-> !int`, or handle the error here with `!else` or `try`.' | 예 |
| `m18` | `fn pair() -> (int, int):` | 'ParseError: A return type can not list several types. Declare a tuple type and return that: `type Pair(a int, b int)`, `fn f() -> Pair:`, `return {1, 2}`.' | 예 |
| `m19` | `total := 1` 뒤 `print(totl)` | 'CompileError: Undeclared variable `totl`.' | 아니오(제안 없음) |
| `m20` | `path.basename(...)` | 'CompileError: Can not find the symbol `basename` in `path`. Did you mean `base`?' | 예 |

20개 중 18개가 고칠 꼴을 말한다. 말하지 않는 둘(삼항, 지역 이름 오타)은 3.6.3절의 빈 곳이다. 진단의 구문 구조도 일관된다: 첫 문장은
무엇이 틀렸는지, 둘째 문장은 Cyber의 꼴, 그리고 흔히 "not <다른 언어의 꼴>"로 끝난다. 마지막 부분은 사람에게는 군더더기지만 모델에게는
"네가 쓴 것이 다른 언어의 관용구"라는 신호다.

### 5.4 측정 요약

| 측정 | macOS | Linux | 차이의 원인 |
|---|---|---|---|
| CLI 예제 28개 | 출력 · 종료 코드 같음 | 같음 | `r5`의 스레드 번호, 셸의 `Aborted` 줄 |
| C 호스트 17턴 | 출력 같음 | 같음 | 메모리 KiB, 타이머 ns, 경과 ms |
| 세션 증가 x1000 | +10,895 / +10,912 KiB | +10,895 / +10,790 KiB | 할당자 크기 클래스로 추정(확인 안 함) |

hyperfine 측정은 다른 에이전트가 돌던 부하(load average 약 10) 아래서 했으므로 절대값보다 자릿수만 본다.

---

## 6. 0.4.2 → 0.5.10: 무엇이 왜 바뀌었나

| 릴리스 | 바뀐 것 | 왜(근거) |
|---|---|---|
| 0.4.3 ~ 0.4.4 | 제너레이터 프레임 보존(F-01 ~ F-03), 컴파일러 한계를 사용자 오류로(F-08 · F-09 · F-24), cte 복합 대입(F-20), 오버로드(F-21), trait 검사(F-22), `deny_raw_ptrs`(F-06), 스택 한도(F-40), 비-main await(F-07), 첫 eval 실패(F-04), `cl_vm_validate`가 세션 유지(F-05) | 호스트를 죽이는 길과 조용한 오답을 닫는다. 옛 09장 로드맵 1 · 2단계 |
| 0.4.5 | 메모리 한도 · C용 메모리 함수(F-41), 할당 실패의 정의된 동작, 오류 요약의 색 제거 · 구조화된 위치(F-52) | 요약은 데이터다(`project_compile_error_report.md`). LLM 프롬프트에 이스케이프 코드가 섞였다 |
| 0.4.8 | `CL_AWAIT` · `cl_vm_resume` · 호스트 Future C API | 승인 대기를 VM 밖으로(tars-agent ADR 0011). 옛 09장의 "길 2" |
| 0.4.9 | `scope |s|:` structured concurrency | 여러 능력 호출의 합류 · 취소(07장) |
| 0.4.10 | 오류 복구(`cl_vm_set_error_recovery`) | 오류를 모아 받기. tars-agent는 평가로 켤지 정함 |
| 0.4.11 | 흔한 실수 문구 묶음, `deny_spawn`, `cl_vm_reset_pending`, `build.zig.zon` 의존 | tars-agent M0 스파이크 |
| 0.4.12 ~ 0.4.14 | 표준 모듈 `json` · `toon` · `regex` · `peg` · `time`, `cyber doc --for-agents`(0.4.13), resolver 허용 표, 패키지의 `api.json` | 모델이 쓸 순수 계산 모듈. 안내의 정본을 Cyber가 버전과 함께 내보낸다(`project_cli_doc.md`, tars-agent ADR 0022) |
| 0.4.15 | 길이를 바꾸는 `Slice` 메서드가 제자리 | 모델의 Python list 기대에 맞춘다 |
| 0.4.16 ~ 0.4.18 | `CLReport`의 fix, 문구 셋 · 넷, last-use move, 세션 세그폴트 | CodeAct 비교 회차의 요청 |
| 0.4.21 | `cl_thread_interrupted`, `cl_vm_add_cleanup` | 막히는 호스트 함수의 협조적 취소, 스윕되는 값의 호스트 자원 정리 |
| 0.4.23 | `deny_ffi` | 표준 모듈이 아닌 chunk의 `#[extern]` · `use c` · 중첩 `cy.VM`(`project_deny_ffi.md`) |
| 0.5.4 · 0.5.5 | newtype, typed error set | 설계 원칙 6: 조용히 틀리는 코드를 컴파일 오류로 |
| 0.5.10 | lazy function bodies, `cl_mod_lazy_bodies`, timer와 `cl_vm_next_timer`, `Scope.timeout`, `retry` 모듈 | 시작 비용을 0.4.3 수준으로. 능력 호출 묶음에 시한을 거는 꼴 |

옛 09장의 판단 셋을 다시 본다.

- "프로세스 격리가 사실상 필수"(옛 2.4절): 그 근거였던 호스트 crash 경로(F-03 · F-04 · F-06 · F-07 · F-08 · F-09 · F-40)는 모두 닫혔다.
  그러나 증명된 안전은 아니다. 0.4.12의 `_ = out.remove(...)`는 컴파일을 통과하고 VM을 죽였고(tars-agent 5절), 0.4.16 · 0.4.17에서는
  실패한 특수화 뒤 `cl_vm_validate`가 세그폴트였다(0.4.18 수정). 둘 다 이 장의 "닫힌 목록" 밖에서 나왔다. tars-agent는 세션당 프로세스
  하나로 같은 효과를 얻고, 죽는 비율을 재서 실행 분리를 정하기로 했다(spec 01 열린 것 1). 지금의 판단은 "필수"가 아니라 "세션 단위
  프로세스 경계를 두고, 그 안에서는 VM 재사용"이다.
- "길 1(동기 호스트 함수)로 시작하고 모자란 증거가 쌓이면 길 2"(옛 2.3절): 반대로 갔다. 길 2를 먼저 구현했고 tars-agent는 길 1을 버렸다.
  이유는 증거가 아니라 제어 방향이었다(3.5절 표).
- "안전 부분집합 규칙"(옛 2.5절): 임시 규칙은 사라졌고, 항구적 규칙은 Cyber 쪽 `docs/agent-guide.md`(23,643바이트, `cyber doc --for-agents`로
  실행 파일에서 나옴)가 맡는다. 안내의 예제는 cli-test가 모두 실행한다.

---

## 7. 로드맵(0.5.10 기준의 현재 계획)

옛 09장의 단계별 흡수 로드맵(0 ~ 7단계)은 0.4.x 동안 대부분 끝났다. 지금의 계획은 세 출처에 흩어져 있다: 매뉴얼의 Planned 표시
(`project_planned_features.md`), `HANDOFF.md`의 남은 작업, tars-agent `docs/TODO.md`의 cyber 쪽 줄기(C). 에이전트 루프에 닿는 것만
모은다.

### 7.1 언어(남기는 Planned)

| 항목 | 상태 | 에이전트 루프와의 관계 |
|---|---|---|
| Optional chaining `a?.b?.c` | Planned | JSON 같은 중첩 데이터. 모델이 Python의 `.get()` 사슬 대신 쓸 꼴 |
| Named parameters · arguments | Planned | 인자가 많은 능력 호출의 가독성. tars-agent spec 03의 "생략할 수 있는 인자의 모양"과 이어진다 |
| 더 많은 `Sendable` 타입 | 일부 구현(0.5.9: 슬라이스 · 레코드) | 세션은 `deny_spawn`이라 직접 관계는 약하다 |
| Destructure import `use { cos, pi } from 'math'` | Planned | `from` 문맥 키워드 결정이 남음 |
| effect R 채널(context) | 설계 문서 없음 | 8.4절. "이 스크립트가 쓸 수 있는 능력"을 타입에 싣는 방향 |

빼기로 한 것 가운데 이 장과 관계있는 것: "Sandbox 모드(전역 · 수동 메모리를 막는 언어 모드)"는 언어 모드가 아니라 호스트 임베딩 옵션
(`deny_*`, 허용 표, 한도)으로 대신하기로 했다(사용자 결정 2026-11-24). `error` payload도 뺐다: 실패의 내용은 struct · choice를 돌려주거나
`Diag`를 채운다. 능력이 실패 내용을 모델에게 주려면 오류 이름 외의 채널(결과 struct, 출력)이 필요하다는 뜻이다.

### 7.2 런타임 · 임베딩

| 항목 | 출처 | 메모 |
|---|---|---|
| `os`를 호스트 콜백으로(방향 D) | tars-agent ADR 0026, TODO C3 | 모델은 익숙한 `os.*`를 쓰고 호출은 게이트를 지난다. `exit` · `chdir`처럼 호스트가 받으면 안 되는 함수의 분리가 설계 과제 |
| 능력 결과를 닫힌 error set으로 | tars-agent TODO, `HANDOFF.md` | 바인딩 `Future[E!T]`와 래퍼를 같은 집합으로. 이름은 `os.Error` 어휘에 맞춤. `cl_future_complete_error`는 집합 밖 이름이면 false(0.5.7) |
| `retry` 모듈을 세션 허용 표에 열지 | tars-agent TODO 61행 | 대기가 `time.sleep`이라 fiber 밖에서는 세션 VM 스레드를 막는다. 스텝 시간 제한과 맞는지 |
| 세션 청크 회수 | `project_memory_limit.md` | eval당 약 11 KiB(5.1.3절). 도달성 분석이 필요 |
| 시작 비용 남은 후보 | `project_startup_compile_cost.md`, `HANDOFF.md` | `initBindLib`의 TinyCC(실행마다 약 1.1 ms), core · std 파싱 캐시, `semaCancelPad` · `ct_inline.evalStmts` |
| 바이트코드 캐시 | F-54(열림, 낮음) | 호스트 함수 주소가 바이트코드에 박혀 직렬화가 어렵다. lazy bodies 다음 단계 후보 |

### 7.3 진단

| 항목 | 출처 | 메모 |
|---|---|---|
| 삼항 · 지역 이름 오타 | 이 장의 5.3절 | 고칠 꼴이 없는 둘 |
| 'Expected exclusive access. There is another active borrow to `self`.' | tars-agent TODO 39행 | 고치는 법을 말하지 않는다. 다음 회차에 나오면 요청 |
| 오류 모아 받기 · 힌트를 모델에게 넘길지 | tars-agent spec 02 열린 것 1 | 켠 회차와 끈 회차를 같은 과제로 비교해 정하기로 함 |

### 7.4 평가

tars-agent의 평가(과제 20개 × 3회, CodeAct 대 direct)가 이 로드맵 전체의 판정자다. 평가가 돌기 전까지 3.7절의 숫자는 과제 셋의 감이다.

---

## 8. 열린 문제 · 건전성 구멍 · 연구 과제

### 8.1 격리 강도

같은 주소 공간의 언어 수준 제한은, 컴파일러 · VM · 표준 모듈의 메모리 안전 버그 하나에 전체가 기댄다. 0.4.x의 수정 이력(5.2절)이 보여 주듯
"닫힌 목록"은 계속 길어졌고, 그 목록 밖에서 새 경로가 나왔다. Luau 문서가 같은 한계를 인정하고("형식적으로 증명되지 않았다") 신뢰하지 않는 코드를 다른 VM에
올리라고 하는 것과 같은 자리다. 연구 질문: (a) 세션당 프로세스 경계 위에, 스크립트가 만들 수 있는 값의 범위를 좁혀 VM 버그의 도달 가능성을 줄이는 방법
(예: `deny_*`처럼 타입 수준 금지를 더 넓히기)이 측정 가능한 이득인가. (b) 생성적 테스트(무작위 프로그램 + ASan 빌드 VM)로 "모델이 쓸 법한
코드" 분포에서 crash를 찾을 수 있는가. 08장의 테스트 불변식(refcount 합 0) 다음 단계와 같은 질문이다.

### 8.2 deny-list의 완전성과 capability

`deny_*`는 deny-list이고 허용 표는 호스트가 따로 유지한다. 새 std 모듈마다(0.5.10의 `retry`) 호스트가 결정을 해야 한다. object-capability식
설계라면 스크립트는 받은 값(능력 객체)으로만 세계에 닿고, 모듈 표는 필요 없다. Cyber의 R 채널(effect의 context) 구상과 합치면, "이
스크립트가 쓸 수 있는 능력"을 함수 시그니처의 요구로 적고 호스트가 Layer로 공급하는 설계가 가능하다(`project_error_sets.md` "계기",
`HANDOFF.md`의 R 채널 항목). 지금은 서비스 trait + `Env` struct 관용구(A안)다. 연구 질문: 암시적 context 파라미터(B안)가 error set의
합 · 다형성 규칙을 다시 쓰는 방향일 때, 모델이 쓰는 코드의 표기 비용(설계 원칙 6)은 얼마인가.

### 8.3 세션의 숨은 상태와 메모리

`persist_main`은 Jupyter의 "실행 순서가 어긋난 숨은 상태" 문제를 정적 타입 VM에서 다시 만든다. 다른 점은 panic이 지역을 모두 지운다는
것이다(상태가 사라지는 쪽으로 실패한다). 연구 질문: (a) 이월된 지역의 타입이 바뀌는 재선언(새 선언이 이긴다)이 앞 eval의 함수가 쥔
값과 어떻게 상호작용하는가. 앞 청크의 함수가 옛 타입의 전역을 읽는 경우가 있는가(이 장에서 확인하지 않음). (b) 청크 회수: 어떤 청크가
도달 가능한지(남은 값의 타입 · 함수 포인터 · stack trace의 디버그 표)를 정하는 분석은 GC의 root 계산과 같은 구조다. 세션 eval마다 11 KiB는
수백 턴에서 무시할 수 있지만 장기 세션 데몬(tars-agent의 agentd)에서는 아니다.

### 8.4 모델의 학습 비용을 무엇으로 재는가

tars-agent의 지표는 첫 시도 validate 통과율, 과제당 컴파일 오류, 스텝 수, 입력 토큰이다. 3.7절의 표가 보여 주듯 회차의 흔들림이 문구
개선의 효과보다 크다. 연구 질문: (a) 언어 변경(예: 제자리 `append`)과 문구 변경(예: `for x in xs` 안내)의 효과를 가르는 실험 설계는 무엇인가.
같은 과제를 고정 시드 · temperature 0으로 여러 번 돌려도 제공자 쪽 비결정성이 남는다. (b) "언어를 모델의 기대에 맞춘다"와 "문구로 가르친다"
사이의 기준. 후보: 실수의 빈도 × 수정 왕복 비용 대 언어 변경의 의미론적 비용(일관성, 기존 코드 깨짐). 지금은 사례마다 판단한다.

### 8.5 정적 타입의 순이익

정적 검사는 조용히 틀리는 코드를 막지만(3.7절), 작은 모델은 과제당 2 ~ 3번 검사에 걸린다. 모든 오류가 그 과제 안에서 고쳐졌다는 관찰은
"검사가 모델을 막지 않고 늦출 뿐"임을 시사하지만, 검사가 막은 조용한 오답(동적 언어라면 통과했을 버그)의 수는 재지 않았다. 연구 질문:
direct 모드와 Python CodeAct를 대조군으로 두고, Cyber CodeAct의 "컴파일 오류로 잡힌 결함 중 동적 언어였다면 틀린 결과로 끝났을 것"의
비율을 잴 수 있는가.

### 8.6 재현성

같은 스크립트의 fuel 소비와 출력이 버전 사이에 안정적이어야 하는가. `random`의 같은 시드 수열은 매뉴얼의 약속이고(알고리즘을 바꾸면
릴리스 노트 호환성 절에 적는다), lazy bodies는 컴파일 결과를 바꾸지 않지만 fuel 소비는 바이트코드 모양에 묶여 있다. 세션 재생(옛 장의
event sourcing)을 버린 지금은 약한 요구이지만, 평가의 재현성에는 닿는다. `time` 모듈은 능력을 거치지 않고 시계를 읽으므로(tars-agent
ADR 0024) 세션 기록만으로는 재현되지 않는다. Starlark가 언어 의미로 보장하는 것을 Cyber는 호스트 정책으로 일부만 얻는다.

### 8.7 이 장에서 찾은 결함 후보

- CLI에서 raw pointer 역참조의 세그폴트 처리 뒤 'panic: integer does not fit in destination type'이 이어진다(macOS · Linux 모두, rc=134).
  처리기 안의 2차 panic으로 보인다. 원인은 확인하지 않았다.
- 코드 생성 단계 오류('Function body too large.', 'String literal too long.')가 라벨 없는 두 번째 위치(`1:1`, main 블록)를 찍는다.
- 문서 불일치: `project_embedding_agent_loop.md`와 `project_tars_agent_runtime_review.md`는 라이브러리 기본 로더의 모듈을 열넷으로 적었지만
  0.5.10은 `retry`를 더해 열다섯이다(`src/compiler.zig:2434`). tars-agent spec 08도 열넷(0.5.8 기준)이다.

---

## 9. 이해도 확인 Q&A

### Q1. CodeAct에서 "거부 후 재시도"(능력이 `error.NeedsApproval`을 돌려주고 모델이 다시 부르게 하기)는 JSON 도구 호출에서는 자연스러운데, 왜 Cyber 설계에서는 버려졌나?

A: JSON 도구 호출은 행동 하나가 도구 호출 하나라 거부된 행동은 부작용이 없다. 코드 행동은 한 스크립트 안에 여러 능력 호출이 있고, 거부
지점 앞의 호출은 이미 부작용을 냈을 수 있다. 다시 쓴 스크립트가 처음과 같다는 보장도 없어 앞부분이 두 번 실행될 수 있다. 승인마다 모델
왕복이 들고 토큰도 든다. 그래서 승인은 호출 지점에서, 실제 인자로, 실행을 멈춘 채 받아야 하고, 그것이 `CL_AWAIT`다(ADR 0011).

### Q2. `CL_AWAIT`가 fiber로는 안 되는 일을 해내는 이유를 스택 구조로 설명하라. 왜 `host_depth != 0`이면 panic인가?

A: Cyber의 VM 스택은 C 스택과 분리돼 있어서, main 스레드가 바이트코드만 실행 중일 때 `execBytecode`에서 반환해도 실행 상태(pc, fp, 슬롯)는
VM 스택에 그대로 남는다. `cl_vm_resume`은 같은 `AWAIT` 명령을 다시 실행할 뿐이다. 그런데 호스트 함수가 VM을 다시 불렀다면(호스트 →
스크립트 → 호스트 중첩) 그 사이에 C 프레임이 끼어 있고, C 프레임은 저장할 수단이 없다. Lua 5.2는 이 문제를 `lua_yieldk`의 continuation 함수로
C 쪽에 떠넘기지만, Cyber는 탈출 자체를 금지하고 'Cannot await across a host call.'로 끝낸다. fiber의 'Cannot suspend across a host call.'도
같은 이유다. tars-agent가 능력을 "미완료 future를 즉시 돌려주는 호스트 함수 + 스크립트 래퍼의 await"로 짜는 것은, 대기 지점에 호스트
프레임이 없게 만드는 구성이다.

### Q3. 메모리 한도를 `cl_vm_memory_used(vm) + N`으로 세션 시작에 한 번 걸면 무슨 일이 생기나?

A: 한도는 VM 전체 바이트(컴파일러 · 로드된 모듈 포함)이고, 세션 eval마다 main 청크가 약 11 KiB씩 남는다(5.1.3절). 따라서 턴이 쌓일수록
스크립트가 쓸 수 있는 몫이 준다. 1,000턴이면 약 10.6 MiB라 `N = 8 MiB`면 결국 첫 할당에서 OutOfMemory다. 턴마다 다시 계산해 걸거나,
일정 턴마다 VM을 새로 만든다. 컴파일러와 호스트 함수의 할당은 거절되지 않고 세기만 하므로, 한도 아래로 이미 내려간 상태에서도 컴파일은
되고 첫 스크립트 할당에서 panic이 난다(`cyber.h:586-594`).

### Q4. `deny_raw_ptrs`를 "경로 막기"가 아니라 "타입 수준 금지"로 설계한 것의 이점과 한계는?

A: 이점: "식의 결과 타입이 `Ptr[T]` · `PtrSpan[T]`이면 컴파일 오류"라는 규칙 하나가 `as[Ptr[int]] 8`, `c.to_strz`, 포인터를 돌려주는 어떤
함수든 함께 막는다. 새 API가 생겨도 그 결과 타입이 raw pointer면 자동으로 걸린다. 표준 모듈 chunk는 예외라 core는 내부에서 계속 쓴다.
한계: 타입 시스템을 거치지 않는 길(표준 모듈 안의 버그, 컴파일 시점에 파일을 읽는 `meta.load`, 새 VM을 만드는 `cy.eval`)은 이 규칙
밖이다. 그래서 허용 표와 `deny_ffi`가 함께 필요하다.

### Q5. 진단 문구가 "루프 프로토콜의 일부"라는 말의 구체적 뜻은? 그것이 사람용 진단 설계와 어디서 다른가?

A: 컴파일 오류 요약은 그대로 tool_result로 모델에게 가고, 모델의 다음 코드는 그 문구를 따른다. 그래서 (a) 요약에 터미널 이스케이프 코드가
없어야 하고(0.4.5에서 기본값을 바꿈), (b) 고칠 꼴이 문구 안에 있어야 하며(0.4.11 ~ 0.4.17), (c) 위치가 정확해야 한다(0.4.17의
`for 0..n |_|:` 위치 수정: 모델이 엉뚱한 줄을 의심했다). 사람용 진단은 원인과 문맥 설명이 중심이고 "not `for x in xs:`" 같은 다른 언어
꼴의 언급은 군더더기지만, 모델에게는 사전 지식에서 온 실수라는 신호다. 같은 정보가 `CLReport.has_fix`로 구조화돼 있어서 하네스가
문구 대신 편집을 직접 줄 수도 있다.

### Q6. lazy function bodies는 모델이 쓴 코드의 검사를 약하게 만드는가?

A: 아니다. 지연은 core와 표준 모듈(그리고 `cl_mod_lazy_bodies`를 부른 호스트 모듈)의 함수 본문에만 적용되고, 사용자 스크립트와 사용자
모듈은 전부 검사한다. 대가는 닿지 않는 std 본문의 오류가 보고되지 않는다는 것이고, 이것은 Cyber 쪽 테스트가 오류 복구 모드로 모든 표준
모듈 본문을 컴파일해 막는다. 모델 입장에서는 시작 비용만 줄었다.

### Q7. 옛 09장은 "프로세스 격리가 사실상 필수"라고 결론 냈다. 0.5.10에서 그 결론은 어떻게 바뀌었고, 왜 여전히 프로세스 경계를 두나?

A: 근거였던 crash 경로는 모두 닫혔고 컴파일 오류나 panic(VM 재사용 가능)으로 바뀌었다. 그러나 그 뒤에도 닫힌 목록 밖에서 새 crash가 나왔다
(0.4.12의 버린 `remove` 결과, 0.4.16 ~ 0.4.17의 validate 세그폴트). 같은 주소 공간의 언어 수준 제한은 증명이 아니라 탐침으로 좁혀 온 것이라
"VM 안의 버그 = 호스트 crash"는 여전히 가능하다. tars-agent는 세션 하나에 프로세스 하나를 두어(ADR 0004) 다른 세션과 하네스를 지키되,
세션 안에서는 VM을 재사용해 시작 비용과 세션 상태를 얻는다. 판단은 "필수"에서 "세션 단위 경계 + 측정"으로 바뀌었다.

### Q8. Starlark는 결정성과 hermeticity를 언어 의미로 보장한다. Cyber가 같은 길을 가지 않은 이유와 그 대가는?

A: Cyber의 용도는 둘이다: Python · Perl · Shell 대용의 범용 스크립트 CLI, 그리고 에이전트 실행 언어. 범용성을 위해 파일 · 프로세스 ·
네트워크 · 시계 · 스레드가 언어 표준 라이브러리에 있고, hermeticity는 임베딩 호스트가 모듈 표와 deny 옵션으로 "빼서" 얻는다. 대가는
(a) 보장이 언어가 아니라 호스트 설정에 있어 호스트가 틀리면 새고, (b) 새 std 모듈마다 호스트가 결정해야 하며, (c) `time` 같은 모듈은
허용하는 순간 결정성을 잃는다(tars-agent ADR 0024가 받아들였다). Starlark는 재귀 금지와 `while` 없는 문법이라는 표현력 손실로 유한 실행을,
시계 · 파일 · 네트워크가 없는 표면으로 결정성을 얻었고, Cyber는 fuel과 interrupt로 종료만 런타임에서 강제한다.

### Q9. 정적 타입이 CodeAct에서 순이익인지를 판정하려면 무엇을 재야 하나?

A: tars-agent ADR 0006의 판정(첫 시도 validate 통과율, direct 대비 과제 성공률)은 "Cyber CodeAct가 쓸 만한가"를 재지만 "정적 타입이 이득인가"를
직접 재지는 않는다. 그러려면 같은 능력 표를 Python(또는 JS) CodeAct로도 노출하는 세 번째 모드가 필요하고, 컴파일 오류로 잡힌 결함 가운데
동적 언어였다면 틀린 결과로 끝났을 것의 비율, 그리고 컴파일 오류가 쓴 스텝 · 토큰을 함께 재야 한다. 작은 모델(과제당 오류 2 ~ 3건)과 큰
모델(0 ~ 1건)에서 답이 다를 가능성이 크다.

---

## 10. 참고

논문 · 글(웹으로 서지 확인)

- S. Yao, J. Zhao, D. Yu, N. Du, I. Shafran, K. Narasimhan, Y. Cao, "ReAct: Synergizing Reasoning and Acting in Language Models", ICLR 2023.
  arXiv:2210.03629(v1 2022-10-06). https://arxiv.org/abs/2210.03629
- X. Wang, Y. Chen, L. Yuan, Y. Zhang, Y. Li, H. Peng, H. Ji, "Executable Code Actions Elicit Better LLM Agents", ICML 2024, PMLR 235:50208–50232.
  arXiv:2402.01030. https://proceedings.mlr.press/v235/wang24h.html
- Anthropic, "Code execution with MCP: Building more efficient agents", Engineering at Anthropic, 2025-11-04.
  https://www.anthropic.com/engineering/code-execution-with-mcp
- K. Varda, S. Pai, "Code Mode: the better way to use MCP", Cloudflare blog, 2025-09-26. https://blog.cloudflare.com/code-mode/
- Luau, "Sandboxing". https://luau.org/sandbox (형식적 증명 없음, 신뢰 · 비신뢰 코드의 VM 분리 권고, readonly 표, interrupt, 바이트코드 서명);
  `VM/include/lualib.h`(`luaL_sandbox`), `VM/include/lua.h`(`interrupt` callback);
  luau-lang/luau `SECURITY.md`("Luau does not provide termination guarantees").
- bazelbuild/starlark README(설계 원칙: deterministic evaluation, hermetic execution)와 `spec.md`("Execution is finite. The language does not allow
  recursion or unbounded loops."). https://github.com/bazelbuild/starlark ; google/starlark-go `doc/spec.md`(`-recursion` flag).
- A. Roucher, merve, T. Wolf, "Introducing smolagents, a simple library to build agents", Hugging Face blog, 2024-12-31.
  https://huggingface.co/blog/smolagents ; smolagents 문서 "Secure code execution"
  (https://huggingface.co/docs/smolagents/tutorials/secure_code_execution).
- Lua 5.2 Reference Manual, 4.7절 "Handling Yields in C"(`lua_yieldk` · `lua_callk` · `lua_pcallk`). https://www.lua.org/manual/5.2/manual.html
  (5.1 매뉴얼에는 `lua_yieldk`가 없다.)
- Node.js `node:vm` 문서("The node:vm module is not a security mechanism. Do not use it to run untrusted code."). https://nodejs.org/api/vm.html
- M. Feeley, "Polling efficiently on stock hardware", FPCA 1993(05장 safepoint 항목).
- A. L. de Moura, R. Ierusalimschy, "Revisiting Coroutines", ACM TOPLAS 31(2), 2009(07장).
- Deno 권한 flag, V8 isolate(`TerminateExecution`, 힙 한도), Pyodide(`js` 모듈)는 각 프로젝트 공식 문서 기준의 일반 서술이고 이 장에서 원문을
  따로 확인하지 않았다. Feeley 1993의 서지와 요지도 05장의 서술을 따랐다.

저장소(cyberscript, c2e4dbd0)

- `docs/decisions/project_direction.md`(용도, 0.5부터의 설계 원칙 5 · 6 · 7), `project_embedding_agent_loop.md`, `project_tars_agent_runtime_review.md`,
  `project_embedding_module_allowlist.md`, `project_deny_raw_ptrs.md`, `project_deny_ffi.md`, `project_vm_interrupt.md`, `project_stack_limit.md`,
  `project_memory_limit.md`, `project_vm_validate.md`, `project_compile_error_report.md`, `project_cli_doc.md`, `project_error_sets.md`,
  `project_branded_types.md`, `project_planned_features.md`, `project_startup_compile_cost.md`, `project_coroutines.md`
- `docs/specs/2026-11-03-generator-and-fiber-coexistence.md`(로드맵 단계 1 = `CL_AWAIT`)
- `docs/releases/0.4.4.md` · `0.4.5.md` · `0.4.8.md` · `0.4.11.md` ~ `0.4.18.md` · `0.4.21.md` · `0.4.23.md` · `0.5.10.md`
- `docs/agent-guide.md`, `HANDOFF.md`, `docs/study/10-findings-register.md`(F-01 ~ F-09, F-20 ~ F-24, F-40 ~ F-42, F-54)
- `src/include/cyber.h`, `src/lib.zig`, `src/vm.zig`, `src/vm.c`, `src/sema_hint.zig`, `src/sema_local.zig`, `src/sema_expr.zig`, `src/sema_func.zig`,
  `src/sema_resolve.zig`, `src/compiler.zig`, `src/lib_test/session.zig`, `examples/libcyber/host_await.c`

tars-agent(`ed12654`, 읽기만)

- `docs/decisions/0001-implementation-language.md`, `0004-process-model.md`, `0006-capability-table-and-codeact-gate.md`, `0011-approval-wait-outside-vm.md`,
  `0016-concurrent-approvals-and-fibers-in-v1.md`, `0022-guide-from-cyber-agent-guide.md`, `0024-allow-time-module.md`, `0026-world-through-capabilities.md`
- `docs/spec/02-agent-loop.md`, `08-cyber-implementation.md`, `13-evaluation.md`
- `docs/spikes/2026-11-14-m0-spikes-review.md`(5절 ~ 5.5절의 비교 회차), `docs/references/2026-11-15-code-mode-and-cyber-design.md`, `docs/TODO.md`

관련 장: [05 VM 런타임](05-vm-runtime.md), [07 코루틴과 동시성](07-coroutines-concurrency.md), [08 임베딩](08-embedding-builtins-tests.md),
[10 발견 표](10-findings-register.md), [11 설계 원칙 검토](11-design-principles-review.md).
