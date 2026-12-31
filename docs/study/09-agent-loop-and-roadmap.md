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

> 기준: 0.5.13(커밋 `adade453`, "Release 0.5.13", 2026-12-22). 소스 위치와 줄 번호는 모두 이 커밋에서 다시 확인했다. 옛
> 판의 기준은
> 0.5.10(`c2e4dbd0`)이었다.
> 근거: `docs/decisions/project_direction.md`(용도 · 설계 원칙 6), `project_embedding_agent_loop.md`,
> `project_tars_agent_runtime_review.md`,
> `project_embedding_module_allowlist.md`, `project_memory_limit.md`, `project_compile_error_report.md`,
> `project_cli_doc.md`,
> `project_planned_features.md`, `project_startup_compile_cost.md`, `project_mid_ir.md`, `project_scope_spawn.md`,
> `docs/agent-guide.md`,
> `docs/releases/0.4.8.md` · `0.4.11.md` ~ `0.4.18.md` · `0.4.21.md` · `0.4.23.md` · `0.5.10.md` ~ `0.5.13.md`,
> `HANDOFF.md`(2026-12-22).
> 실제 사용처는 tars-agent 저장소(`/Users/dp/Repository/tars-agent`, 커밋 `1a8af61`, cyber 0.5.13 기준)의 ADR 0001 ·
> 0004 · 0006 · 0011 ·
> 0016 · 0022 · 0026, `docs/spec/02-agent-loop.md` · `08-cyber-implementation.md` · `13-evaluation.md`,
> `docs/spikes/2026-11-14-m0-spikes-review.md`, `docs/references/2026-11-15-code-mode-and-cyber-design.md`. 그 저장소는
> 읽기만 했다.
> 선행: [05 VM 런타임](05-vm-runtime.md)(체크포인트), [07 코루틴과 동시성](07-coroutines-concurrency.md)(fiber · `scope`
> · `Future`),
> [08 임베딩](08-embedding-builtins-tests.md)(C API · capability 계보 · 진단 전통).
> 표시: "실행 확인"은 이 판에서 adade453의 macOS aarch64 빌드(ReleaseSafe CLI와 `libcyber.a`, 필요하면 Debug CLI)로 다시
> 돌린 것,
> "코드 판독"은 소스만 읽은 것, "문서 근거"는 저장소 문서나 tars-agent 문서의 기록을 옮긴 것이다. Linux는 이 판에서 다시
> 돌리지
> 않았다. Linux 값이 남은 곳은 "0.5.10 판의 기록"이라고 밝혔다. tars-agent의 측정값(모델별 컴파일 오류 수 등)은 다시
> 재지 않았다.

## 한줄 요약

Cyber는 CodeAct 루프, 곧 모델이 도구 호출 목록 대신 코드를 쓰는 루프의 실행 언어로 쓰인다. 이 용도가 언어와 런타임에 세
가지를 요구했다.

- 실행 전에 부작용 없이 거절하는 정적 검사와 "고치는 법을 말하는" 진단. 독자가 모델이므로 오류 문구가 루프 프로토콜의
  일부가 된다.
- 같은 주소 공간 안에서 쓸 수 있는 capability 제한과 자원 한도(`deny_*`, 모듈 허용 표, fuel · interrupt · stack ·
  memory).
- 승인처럼 사람을 기다리는 호스트 대기를 실행 한도와 분리하는 탈출 경로(`CL_AWAIT`/`cl_vm_resume`).

0.5.13에서 이 셋은 모두 동작하고 실행으로 확인된다. 남은 것은 격리 강도(프로세스 격리가 아니다), 세션 메모리의 선형
증가, 모델의 학습 비용을 재는 지표다. 남은 이 세 가지가 이 장의 연구 과제다.

---

## 1. 이 장이 다루는 설계 문제

### 1.1 행동 공간: JSON 도구 호출인가, 코드인가

코딩 에이전트의 바깥 구조는 루프다. 컨텍스트를 조립해 모델을 호출하고, 모델이 낸 행동을 하네스가 실행하고, 그 결과를
컨텍스트에 덧붙인다. 설계가 갈라지는 지점은 모델이 내는 행동을 무엇으로 표현하느냐다.

| 관점 | JSON 도구 호출 | 코드(CodeAct) |
|---|---|---|
| 한 스텝의 표현력 | 도구 호출의 나열. 결과에 따른 분기 · 반복은 다음 스텝(모델 왕복) | 반복 · 분기 · 변수 · 함수 합성이 한 스텝 안에 든다 |
| 중간 값 | 매번 모델 컨텍스트를 거친다(토큰) | 실행 환경의 변수에 남는다. 걸러서 일부만 컨텍스트로 |
| 실패 처리 | 모델이 다음 스텝에 본다 | 스크립트 안에서 값으로 처리(Cyber는 `!T`) |
| 권한 경계 | 도구 하나가 단위 | 임의 코드 실행. 언어 · 런타임의 제한과 도구 게이트가 경계 |
| 실행 전 검사 | JSON Schema 검증 | 파서 · 타입 검사(정적 언어면) |
| 시스템 프롬프트 | 도구 스키마 | 스키마 + 언어 안내(모델이 모르는 언어면 크다) |
| 필요한 런타임 | 없음 | 작고, 빨리 뜨고, 끊을 수 있고, 다시 쓸 수 있는 인터프리터 |

시스템 프롬프트 행의 비용은 tars-agent의 측정이 숫자로 보여 준다(문서 근거, `docs/spikes/2026-11-14-m0-spikes-review.md`
5절). 시스템 프롬프트는 direct 모드에서 331바이트이고, CodeAct 모드에서는 Cyber 안내를 포함해 20,897 ~
21,606바이트다(회차마다 안내가 바뀜). 첫 요청 입력은 6,500토큰 안팎이다. 이 가운데 제공자의 prompt cache가 덮는 몫은
회차에 따라 DeepSeek에서 95 ~ 97%, OpenRouter의 Qwen에서 45 ~ 48%였다. 즉 CodeAct의 고정비는 캐시 정책에 크게 의존한다.

#### 예제로 보기: 한 스텝에 드는 일

접근 로그를 읽어 경로별로 모으고, 전체 결과는 파일로 쓰고, 요점만 출력하는 스크립트다. JSON 도구 호출이라면 세 번
왕복해야 한다. `read_file`을 부르고, 모델이 로그 전체를 읽어 세고, `write_file`을 부른다.

```cy
-- x09_log_report.cy
use json
use os
use path

type Route:
    path     str
    hits     int
    errors   int
    worst_ms int

type Report:
    routes  []Route
    skipped []int

fn parse_line(line str) -> !Route:
    parts := line.split(' ')
    if parts.len() != 4:
        return error.BadLine
    code := int.parse(parts[2])!
    ms := int.parse(parts[3])!
    return Route{path: parts[1], hits: 1, errors: if (code >= 500) 1 else 0, worst_ms: ms}

fn summarize(text str) -> Report:
    by_path := Map[str, Route]{}
    skipped := []int{}
    for text.lines() |i, line|:
        r := parse_line(line) !else |err|:
            skipped.append(i + 1)
            continue
        old := by_path.get(r.path) ?else Route{path: r.path, hits: 0, errors: 0, worst_ms: 0}
        by_path[r.path] = Route{
            path: r.path,
            hits: old.hits + 1,
            errors: old.errors + r.errors,
            worst_ms: max(old.worst_ms, r.worst_ms),
        }
    routes := by_path.values()
    routes.sort(|a, b| a.errors > b.errors or (a.errors == b.errors and a.path < b.path))
    return Report{routes: routes, skipped: skipped}

-- 1. Make the input. A real script starts at step 2.
dir := os.make_temp_dir('x09-')!
log := path.join(dir, 'access.log')
os.write_file(log, 'GET /items 200 12\nGET /items 503 900\nGET /login 200 30\n-- rotated --\nGET /items 200 15\nPOST /login 5x0 31\n')!

-- 2. Read, summarize, write the whole result to a file and print only what the caller needs.
report := summarize(os.read_file(log)!)
out := path.join(dir, 'report.json')
os.write_file(out, json.stringify(json.from(report), 2))!
for report.routes |r|:
    if r.errors > 0:
        print('%{r.path}: %{r.errors} of %{r.hits} failed, worst %{r.worst_ms} ms')
print('skipped lines %{report.skipped}, %{os.read_file(out)!.len()} bytes in %{path.base(out)}')
os.remove_dir_all(dir)!
```

```
/items: 1 of 3 failed, worst 900 ms
skipped lines {4, 6}, 242 bytes in report.json
exit=0
```

위 표의 행이 코드의 어디에 해당하는지 짚으면 이렇다.

1. 중간 값. `by_path`와 `report`는 VM 안에만 있다. 모델의 컨텍스트로 돌아가는 것은 두 줄이고, 242바이트짜리
   `report.json`은 다음 스텝이 필요할 때 다시 읽는다. 로그가 100 MB여도 돌아가는 양은 같다.
2. 실패 처리. `parse_line`의 `!Route`는 열 수가 틀린 줄(4행)과 숫자가 아닌 코드(6행의 `5x0`)를 같은 길로 돌려준다.
   `continue`로 끝나는 `!else |err|:` 블록이 줄 번호를 모으고 다음 줄로 간다. 직접 도구 호출이라면 이 판단은 다음
   스텝에서 모델이 해야 한다.
3. 분기. 오류가 있는 경로만 찍는 `if`가 스크립트 안에 있다. "무엇을 컨텍스트에 올릴지"가 코드가 된다.

`errors=if (code >= 500) 1 else 0`은 Python이라면 삼항을, `by_path.get(...) ?else ...`는 `dict.get(k, d)`를 쓸 자리다.
둘 다 모델이 자주 틀리는 자리다(3.6.3절, 5.3절). 파일을 실제로 읽고 쓰는 `os`는 CLI의 모듈이다. tars-agent의 세션이라면
`os.read_file`이 능력 `fs.read`로 바뀌고 나머지는 그대로다(3.3절).

### 1.2 LLM이 쓰는 코드의 실행 언어: 사람용 설계 기준과 갈라지는 곳

사람이 쓰는 스크립트 언어는 표현력, 학습 곡선, 생태계를 기준으로 설계한다. 모델이 쓰는 코드의 실행 언어는 이 기준과 네
군데서 갈라진다.

1. 사전 지식의 비대칭. 모델은 Python · JS를 압도적으로 많이 보았고 Cyber는 거의 보지 못했다. 그래서 언어의 차이는 그대로
   "Python 습관에서 오는 컴파일 오류"가 된다. 사람이라면 문서를 읽고 한 번에 고칠 습관을 모델은 과제마다
   되풀이한다(5.3절의 `!str` 출력 오류).
2. 진단의 독자. 오류 문구가 다음 행동의 입력이다. 사람용 진단은 "무엇이 틀렸나"로 충분할 때가 많지만, 모델은 문구에 고칠
   꼴이 없으면 엉뚱한 곳을 고친다. tars-agent 5.4절에 그런 사례가 있다. `for 0..n |_|:` 오류가 다음 줄을 가리키자 모델이
   파일 끝을 의심했다. 이렇게 진단 문구가 루프 프로토콜의 일부가 된다.
3. 표기의 값. 사람에게 타입 표기와 ownership 표기는 문서이자 검사이지만, 모델에게는 토큰과 실수 지점이다. Cyber의 설계
   원칙 6(`project_direction.md` "0.5부터의 설계 원칙")이 이 비용을 명시한다: "표기가 늘어 토큰과 실수 지점이 느는
   설계는 그만큼의 검사 이득이 있어야 한다. 조용히 틀리는 코드(오류 이름 오타, 섞인 id)를 컴파일 오류로 바꾸는 것이
   우선이다."
4. 신뢰 경계. 사람의 스크립트는 작성자를 신뢰하지만, 모델이 쓴 코드는 프롬프트 인젝션의 출구다. 그래서 실행 언어는
   신뢰하지 않는 코드(untrusted code)의 실행기여야 한다. 동시에 세션 상태를 지키려면 같은 VM을 턴마다 다시 써야 한다.

#### 예제로 보기: 오류가 나지 않는 차이

사전 지식의 비대칭에서 비싼 쪽은 컴파일 오류가 아니다. 두 언어가 같은 표기에 다른 값을 주는 자리다. 오류가 없으니
모델에게 돌아갈 문구도 없다.

```cy
-- x09_silent.cy
print(int('5x0'))
print(int.parse('5x0') !else -1)
z := 'Z'
print(int(z))
print(int('Z'))
print('%{-7 / 2} %{-7 % 2}')
s := 'héllo'
print('%{s.len()} %{s.count()} %{s[1..3]}')
xs := []int{3, 1, 2}
ys := xs
ys.sort()
print(xs)
```

```
0
-1
0
90
-3 -1
6 5 é
{1, 2, 3}
exit=0
```

```python
# x09_silent.py
try:
    print(int('5x0'))
except ValueError as e:
    print(e)
print(ord('Z'))
print(-7 // 2, -7 % 2)
s = 'héllo'
print(len(s), len(s.encode()), s[1:3])
xs = [3, 1, 2]
ys = xs
ys.sort()
print(xs)
```

```
invalid literal for int() with base 10: '5x0'
90
-4 1
5 6 él
[1, 2, 3]
exit=0
```

| 식 | Cyber | Python | 이유 |
|---|---|---|---|
| `int('5x0')` | 0 | `ValueError` | `@init`의 문자열 분기가 `Self.parse(x) !else 0`이다(`src/builtins/core.cy:741`). 검사가 필요하면 `int.parse`를 쓴다 |
| `int(z)`와 `int('Z')` | 0과 90 | 둘 다 `ValueError` | 변수는 문자열로 parse하고, 한 글자 리터럴은 정수 자리에서 code point가 된다 |
| `-7 / 2`, `-7 % 2` | -3, -1 | `//`는 -4, `%`는 1 | 0 쪽으로 자른다(C · Rust와 같다). Python은 floor다 |
| `s.len()`, `s[1..3]` | 바이트 6, `é` | 문자 5, `él` | 인덱스와 길이가 바이트다. 문자 수는 `count()` |
| `ys := xs` 뒤 `ys.sort()` | `xs`도 바뀐다 | 같다 | `[]T`는 버퍼를 공유한다. 여기서는 Python의 기대가 맞는다 |

설계 원칙 6은 "조용히 틀리는 코드를 컴파일 오류로 바꾸는 것이 우선"이라고 한다. 이 기준으로 보면 첫 두 행이 남은 후보다.
5.3절의 표에 든 실수들은 오류 문구가 한 스텝 안에 고쳐 주지만, 이 표의 실수는 틀린 결과가 다음 스텝의 입력이 된다.
`agent-guide.md`가 이 항목들을 문장으로 적어 두는 것은 진단이 닿지 못하는 자리라서다.

### 1.3 다른 시스템들은 어떻게 풀었나

| 시스템 | 실행 위치 · 격리 | 자원 한도 · 중단 | 상태 유지 | 모델 친화성 | 비고 |
|---|---|---|---|---|---|
| Lua / Luau(Roblox) | 같은 프로세스, VM 단위. Luau는 `io` · `package`를 통째로 빼고 `os` · `debug`를 몇 함수로 줄이며, 내장 라이브러리 표와 전역 표를 readonly로 둔다(임베딩 API로는 `VM/include/lualib.h`의 `luaL_sandbox` · `luaL_sandboxthread`). 폭주 스크립트는 VM 수준 interrupt로 밖에서 끊는다(`lua_Callbacks.interrupt`, loop back edge · call/ret · GC의 safepoint에서 불린다). sandbox 문서는 "스택 전체가 C++ 구현이라 sandboxing은 형식적으로 증명되지 않았다"고 적고, 신뢰하는 코드와 신뢰하지 않는 코드를 다른 VM에 올리라고 권한다 | interrupt handler(모든 코드가 "언젠가" 부른다는 보장). 종료 보장은 없다고 SECURITY.md가 적는다 | 호스트가 쥔 `lua_State` | 동적 타입, 모델 친숙도 중간 | 바이트코드 검증기가 없어 `loadstring`은 바이트코드를 받지 않고, 임베더에게 바이트코드 서명 · 암호화를 권한다 |
| Starlark(Bazel) | 언어 의미로 hermetic: 파일 시스템 · 네트워크 · 시계에 닿을 수 없다. 결정적 평가(같은 코드는 같은 결과, dict 순회는 삽입 순서) | 언어 명세가 유한 실행을 정한다. `while` 문이 문법에 없고(예약어일 뿐), 재귀는 동적 오류다. 시간 상한은 아니다(유한하지만 긴 `for` 중첩은 쓸 수 있다). 구현은 이 검사를 끌 수 있고, starlark-go는 `-recursion` flag로 재귀와 `while`을 연다 | 모듈 실행 뒤 최상위 값 freeze | Python 문법 부분집합, 친숙도 높음 | 결정성과 hermeticity가 언어 보장이다. 대신 일반 목적성을 버린다 |
| Deno / V8 isolate | isolate: 힙 분리, 힙 한도. Deno는 `--allow-read` 같은 권한 flag로 ambient authority를 막는다. Cloudflare Code Mode는 모델이 쓴 TypeScript를 Worker Loader API로 띄운 isolate에서 돌리고, 일반 네트워크를 닫은 채 binding으로만 MCP 서버에 닿게 한다 | `TerminateExecution`, 힙 한도 | isolate가 사는 동안 | JS/TS, 친숙도 최상 | isolate 하나는 프로세스 · 컨테이너보다 가볍지만, 임베딩하는 쪽은 V8 전체(JIT, GC, 바이너리 크기)를 안아야 한다 |
| Node `vm` | 같은 isolate 안의 다른 context. Node 문서가 보안 장치가 아니라고 적는다 | timeout 옵션 | context 객체 | JS | Claude Code Code Mode의 런타임이라는 전언은 tars-agent 참고 문서가 "확인하지 않음"으로 적었다 |
| QuickJS(pi의 codemode) | 내장 인터프리터, 별도 힙 | 실행 한도 | 런타임 객체 | JS | tars-agent `docs/references/2026-11-15-code-mode-and-cyber-design.md`가 코드로 확인 |
| Pyodide | CPython을 Emscripten으로 wasm에 빌드한다. 인터프리터는 wasm 선형 메모리 안에서 돌지만 `js` 모듈로 호스트 JS 전역에 닿으므로, 권한 경계는 바깥(브라우저 탭 · Worker, Deno 권한)이 맡는다 | 호스트(JS) 쪽 | 인터프리터가 사는 동안 | Python, 친숙도 최상 | 시작 비용 · 크기가 크다(수치는 이 장에서 재지 않음) |
| smolagents(Hugging Face) | `CodeAgent`가 Python을 쓴다. `LocalPythonExecutor`는 AST를 연산 단위로 해석하는 자체 인터프리터이고 import는 허용 목록에 든 것만 된다. 문서는 "어떤 로컬 Python sandbox도 완전히 안전할 수 없다"고 적고 E2B · Docker 같은 원격 실행을 권한다 | 기본 연산 수 한도 | 실행기 상태 | Python | 코드 행동을 기본으로 삼은 오픈 소스 라이브러리(2024-12-31 발표) |
| wasm 샌드박스(Wasmtime 등) | 선형 메모리로 메모리 안전, capability는 import로 | fuel, epoch interruption | 인스턴스 | 언어 무관 | 08장 비교 참조 |
| Cyber(tars-agent) | 같은 프로세스 · 같은 주소 공간. 언어의 정적 검사 + 컴파일 옵션(`deny_raw_ptrs` · `deny_ffi` · `deny_spawn`) + 호스트 resolver의 모듈 허용 표 + 호스트 capability | fuel(체크포인트 수), `cl_vm_interrupt`, 스택 · 메모리 한도, 컴파일 타임 평가 예산(0.5.11). 모두 panic처럼 되감고 VM 재사용 | `persist_main` 세션 | 정적 타입 · 값 ownership, 친숙도 거의 없음 | 세션당 프로세스 하나(tars-agent ADR 0004)로 프로세스 격리를 덧댄다 |

이 표에서 Cyber의 자리를 한 문장으로 말하면 이렇다. Starlark처럼 언어가 표면을 정하되 일반 목적성을 버리지 않고, Lua처럼
같은 프로세스에 붙되 정적 타입으로 실행 전 거절을 늘린 쪽이다. 대가는 격리 강도다. 08장의 원칙대로 이 장도 deny 옵션
묶음을 "sandbox"라고 부르지 않는다. 프로세스 격리도, 선형 메모리 격리도 아니기 때문이다. 아래에서 "샌드박스 경계"는
tars-agent 문서가 쓰는 뜻, 곧 스크립트가 닿을 수 있는 표면의 층이라는 뜻으로만 쓴다.

---

## 2. 이론적 배경과 계보

ReAct는 원래 LLM이 추론 흔적(thought)과 행동(action)을 번갈아 내고, 환경의 관찰(observation)을 다시 받는 루프를
가리켰다(Yao · Zhao · Yu · Du · Shafran · Narasimhan · Cao, "ReAct: Synergizing Reasoning and Acting in Language
Models", arXiv:2210.03629, 2022-10, ICLR 2023). 그 뒤의 도구 사용 에이전트는 이 루프의 action을 JSON 함수 호출로
정형화했다. 코딩 에이전트의 바깥 루프는 이 계보에 속한다.

CodeAct는 행동 공간 자체를 실행 가능한 Python 코드로 통일하자는 제안이다(Xingyao Wang · Yangyi Chen · Lifan Yuan · Yizhe
Zhang · Yunzhu Li · Hao Peng · Heng Ji, "Executable Code Actions Elicit Better LLM Agents", ICML 2024, PMLR
235:50208–50232, arXiv:2402.01030). 초록은 "use executable Python code to consolidate LLM agents' actions into a unified
action space"라고 적는다. 행동이 코드이면 제어 흐름과 데이터 흐름(변수, 반복, 합성)이 한 행동 안에 들고, 실행 결과와
오류가 다음 관찰이 된다. 논문은 여러 모델에서 JSON · 텍스트 행동보다 높은 성공률을 보고했다. 수치는 스토리 맵의
"기억으로 인용하지 않는다" 원칙에 따라 이 장이 인용하지 않는다.

산업 쪽에서는 Anthropic engineering 블로그의 "Code execution with MCP: Building more efficient agents"(2025-11-04)와
Cloudflare 블로그의 "Code Mode: the better way to use MCP"(Kenton Varda · Sunil Pai, 2025-09-26)가 같은 방향이다. 둘 다
MCP 서버의 도구를 모델에게 도구 목록이 아니라 코드 API로 보인다. 강조점은 다르다.

- Cloudflare 글은 MCP 도구를 TypeScript API로 바꿔 모델이 그 API에 대고 코드를 쓰게 하면 직접 도구 호출보다 잘 한다고
  주장한다. 코드는 V8 isolate에서 돈다.
- Anthropic 글은 도구 정의를 미리 전부 컨텍스트에 싣고 중간 결과를 매번 모델로 되돌리는 비용을 문제로 삼는다. 그래서
  서버를 파일 트리의 TypeScript 모듈로 보이고, 필요한 정의만 읽게 하며, 중간 결과를 실행 환경에 남긴다.

두 글의 제목, 날짜, 요지는 웹으로 확인했다. 본문 수치는 옮기지 않는다. 그보다 앞서 Hugging Face의 smolagents(2024-12-31
발표)가 코드 행동을 기본으로 삼은 라이브러리로 나왔다.

Cyber는 이 계보에서 "행동 = 코드"를 받아들이고 언어를 Python에서 정적 타입 언어로 바꾼 쪽에 선다(tars-agent ADR 0001:
"에이전트는 CodeAct 방식이고 실행 언어는 Cyber다"). CodeAct 논문은 모델의 사전 지식을 최대로 쓰려고 Python을 골랐다.
Cyber는 사전 지식을 포기하는 대신 두 가지를 얻는다. 하나는 실행 전 거절이다. 타입 오류는 부작용 전에 난다. 다른 하나는
언어 표면의 통제다. 없는 기능은 쓸 수 없다.

이 트레이드오프가 정말 남는 장사인지는 tars-agent의 평가가 판정하기로 되어 있다. ADR 0006은 과제 20개를 3회씩 돌려, 첫
시도 validate 통과율이 70% 이상이고 성공률이 direct 대비 5%p 이내인지를 본다. 이 평가는 아직 돌지 않았다(tars-agent
`docs/TODO.md` "E 평가와 판정").

capability(Dennis & Van Horn 1966, object-capability는 Miller 2006)와 ambient authority의 계보는 08장에서 밝혔다. 진단
전통(Elm의 "Compiler Errors for Humans", Rust RFC 1644)도 그 장에 있다. 이 장은 그 둘을 에이전트 루프에 적용한다.

진단을 "다음 행동의 입력"으로 보는 관점의 학술 선례는 확인하지 못했다. 오류 문구가 모델의 수정 루프에 들어가 프로토콜이
된다는 관점이다. CodeAct 논문이 실행 오류를 관찰로 돌려주는 자기 디버깅을 다루기는 한다. 그러나 컴파일러의 진단 문구를
모델 독자용으로 설계한다는 언어 설계 쪽 선례는 찾지 못했다.

호스트 대기의 계보는 07장의 one-shot continuation과 stackful coroutine(분류는 de Moura & Ierusalimschy 2009)이다.
stackful coroutine을 C로 임베딩하면 C 스택과 충돌한다. Lua는 yield를 `longjmp`로 구현하므로 yield 지점과 resume 사이에
낀 C 프레임이 사라진다. 그래서 API 호출을 가로지르는 yield는 오류다. Lua 5.2는 이것을 우회하려고 `lua_yieldk` ·
`lua_callk` · `lua_pcallk`에 continuation 함수 `k`를 받는다. C 쪽 나머지를 호스트가 손으로 CPS 변환하게 한 것이다(Lua
5.2 Reference Manual 4.7절 "Handling Yields in C"). Cyber의 `CL_AWAIT`는 continuation 함수 없이 같은 충돌을 피한다.
"루트 맥락에서만, 호스트 프레임이 스택에 없을 때만 VM을 떠난다"는 제약을 두기 때문이다(3.5절).

이 장이 씌우지 않는 틀도 있다. Cyber의 deny 옵션은 object-capability가 아니다. 권한이 값으로 전달되지 않고 VM 설정
flag와 호스트 resolver의 표로 주어지기 때문이다. capability라는 말은 tars-agent가 호스트 함수 묶음(`fs`, `proc`)을
부르는 이름("능력")으로만 쓴다.

---

## 3. Cyber의 메커니즘

### 3.1 전체 구조: tars-agent의 한 스텝

tars-agent `docs/spec/02-agent-loop.md` "한 스텝의 절차"와 ADR 0011을 Cyber API로 옮기면 다음과 같다(문서 근거. 이 장의
C 호스트로 같은 경로를 실행 확인).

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
        |                       (0.5.10: cl_vm_next_timer 시각까지는 resume.
        |                        0.5.11: 스스로 완료할 것이 없으면 cl_vm_wait로 기다린 뒤 resume)
        +-- CL_SUCCESS          출력(printer 콜백), 마지막 맨 표현식 값(res, res_t)
        +-- CL_ERROR_PANIC      최상위 지역 초기화, 함수 · use 유지
        +-- CL_ERROR_INTERRUPT  fuel · 벽시계 · 사용자 인터럽트 · abandon. 위와 같음
        v
 결과 조립 + 이번 스크립트가 부른 능력 목록(ok/error/denied/cancelled) -> tool_result
```

세 가지 설계 판단이 이 그림에 들어 있다.

- 검증과 실행을 나눈다. `cl_vm_validate`는 같은 VM의 세션 위에서 컴파일만 하고 그 소스의 선언을 다음 eval로 넘기지
  않는다(`project_vm_validate.md`, F-05 수정 0.4.4). 컴파일 오류는 부작용 전에 난다. 그래서 모델의 첫 시도가 실패해도
  파일을 반쯤 쓴 뒤의 예외가 되지 않는다. tars-agent의 판정 지표가 "첫 시도 validate 통과율"인 이유다.
- 실패는 모두 결과다. 루프는 스크립트 때문에 죽지 않는다. 실패 종류(compile error, panic, interrupted, denied,
  capability error, crashed)는 VM 상태 규칙과 함께 표로 정해져 있다(spec 02 "실패는 모두 결과").
- 승인은 VM 밖에서 한다. 능력은 미완료 `Future`를 즉시 돌려주고, 승인 · 거부 · 취소는 루프가 결정한다(3.5절).

### 3.2 세션 상태: `persist_main`

에이전트 세션은 REPL과 같은 문제를 푼다. 턴 N에서 만든 값과 함수가 턴 N+1에서 보여야 한다. Python REPL과 Jupyter는 모듈
전역 dict 하나로 이 문제를 풀고, 그 대가로 "정의 순서와 실행 순서가 어긋난 노트북"이라는 숨은 상태를 얻는다. 정적 타입
VM인 Cyber에는 전역 dict가 없으므로 다른 길을 썼다(코드 판독, `project_embedding_agent_loop.md` "persist_main 지역 변수
이월").

- 최상위 지역 변수는 main 스레드 스택의 시작을 기준으로 한 레지스터 오프셋과 크기로 추적한다. 스택이 커지면 재할당되므로
  절대 주소는 쓰지 못한다.
- eval이 끝나면 `copyMainLocalSaves`(`src/vm.zig:621`)가 값을 VM 소유 버퍼로 복사한다. 다음 컴파일은 저장본마다 `Ptr[T]`
  상수를 역참조하는 지역 변수 선언을 만든다. 이 옮김은 비트 단위 move이고 `@copy`는 없다. 이월된 심볼은 decl 없는 use
  alias이고, 같은 이름을 다시 선언하면 새 선언이 이긴다.
- borrow 타입(`&T`, `[&]T`, borrow 필드가 있는 struct)의 최상위 지역 변수는 이월할 수 없다. 값이 새 슬롯으로 옮겨지면
  borrow가 옛 슬롯을 가리키기 때문이다. 그래서 선언 자체가 컴파일 오류다: 'A top level variable of the REPL cannot keep
  a borrow for later inputs: `c` has the borrow type ... Declare it inside a block, or use an owned
  type.'(`src/sema_local.zig:420`). 즉 세션 모드에서는 lifetime이 "이번 eval"로 잘린다. Rust의 borrow checker라면
  region이 함수 경계를 넘지 못하는 것과 같은 효과다. Cyber는 이 효과를 "최상위 borrow 선언 금지"라는 문법 수준 규칙으로
  얻는다.
- panic · interrupt · abandon이면 unwind가 main 프레임을 해제하고 `freeHeapPages`(`src/thread.zig:312`)가 힙을 비운다.
  그래서 `dropMainLocalSaves`(`src/vm.zig:642`)는 기록만 지운다. 함수 · 타입 · `use`는 남는다.
- 실패한 컴파일의 선언은 넘어가지 않는다. 실패한 컴파일이 반쯤 펼친 템플릿 인스턴스도 다음 입력을 실패시키지
  않는다(`compiler.dropFailedExpansions`, N-131, 0.5.13. 실행 확인 5.1.2절 t18, 회귀 시험
  `src/test/modules/cy_session_failed_template.cy`).
- 최상위 지역 변수가 아니라 `global`로 선언한 힙 값(`str`, `[]T`, `Map`, `^T`)은 0.5.13 세션에서 쓸 수 없다. eval이 끝날
  때마다 전역 변수를 소멸하므로 다음 eval이 해제된 값을 읽는다. 세션에서 선언한 전역 변수도, 불러온 모듈의 전역 변수도
  같다. 이 장의 재현에서는 둘째 eval에서 호스트가 segfault로 죽는다(5.1.4절, 등록부 N-134의 세션 쪽. 0.5.10도 같다).
  숫자 전역 변수는 0.5.13에서도 문제없다.
- 이 결함은 0.5.13 뒤 `79662d1f`가 고쳐, 힙 값 전역 변수가 세션 끝까지 살게 됐다. 그 뒤 남은 한계가 N-135다. 불러온
  모듈의 힙 값 전역 변수는 panic이 힙을 비운 뒤 `cl_vm_reset` 전까지 쓸 수 없다(안전한 panic).

이 규칙이 루프 설계를 정한다. 오래 남아야 하는 값을 최상위 지역 변수에 두면 panic 하나로 사라진다. 그래서 tars-agent는
그런 값을 memo 능력에 두라고 하고, 결과 끝에 "top-level variables were reset"을 붙인다(spec 02). 세션
재개(`--continue`)는 VM 상태를 복원하지 않는다. 과거 코드를 다시 실행하면 부작용도 다시 일어나기 때문이다(ADR 0008). 옛
09장은 "성공한 턴의 소스를 새 워커에 재생(event sourcing)"하자고 제안했지만, 이 이유로 채택되지 않았다.

세션의 비용 하나는 이 장에서 다시 쟀다(실행 확인, 5.1.3절). 같은 VM에서 eval할 때마다 `cl_vm_memory_used`가 약 11.2
KiB씩 선형으로 는다(0.5.10 판에서는 10.6 ~ 10.9 KiB. 등록부 S-7, 0.5.13에서도 열림). eval마다 만든 main 청크(구조체, AST
· IR 노드, 함수 심볼, 디버그 표)가 VM이 사는 동안 남기 때문이다. 앞 eval의 바이트코드 · IR · 타입 표는 뒤 eval의 값과
stack trace가 쓸 수 있다. 그래서 어떤 청크를 놓아도 되는지 알려면 도달성 분석이 필요한데, 그 분석은
없다(`project_memory_limit.md` "eval마다 남는 메모리"). 현재 답은 "오래 도는 세션은 VM을 주기적으로 새로 만든다"이다.

#### 예제로 보기: 세션의 이월과 borrow

C 호스트 없이 `cy.VM`으로 같은 세션을 만들어 이월 규칙의 경계를 본다. 턴마다 결과 코드와 문구의 첫 줄을 찍는다.

```cy
-- x09_session.cy
use cy

vm := cy.VM()
fn turn(vm &cy.VM, src str):
    config := cy.EvalConfig{persist_main: true}
    res := vm.eval('main', src, config)
    head := switch res.code:
        case 0 => 'ok'
        case 2 => vm.compile_error_summary().lines()[0]
        else => vm.panic_summary().lines()[0]
    print('   [%{res.code}] %{head}')

turn(&vm, "xs := []int{3, 1, 2}\nfn top(xs []int) -> int:\n    ys := []int{} + xs\n    ys.sort()\n    return ys.last()")
turn(&vm, "first := &xs[0]")
turn(&vm, "if true:\n    first := &xs[0]\n    first.* = 9")
turn(&vm, "print(xs)\nprint(top(xs))")
turn(&vm, "n := xs.len()\nprint(xs[n])")
turn(&vm, "print(xs)")
turn(&vm, "xs := []int{5, 6}\nprint(top(xs))")
```

```
   [0] ok
   [2] CompileError: A top level variable of the REPL cannot keep a borrow for later inputs: `first` has the borrow type `&int`. Declare it inside a block, or use an owned type.
   [0] ok
{9, 1, 2}
9
   [0] ok
   [3] panic: The index 3 is out of bounds.
   [2] CompileError: Undeclared variable `xs`.
6
   [0] ok
exit=0
```

`first := &xs[0]`은 최상위에서는 오류이고, 같은 문장을 `if true:` 블록 안에 두면 통과한다. 검사 조건이 그대로 "borrow
타입이고, `persist_main`이고, 함수 밖이고, 가장 바깥 블록"이다(`src/sema_local.zig:414`). 블록 안의 지역 변수는 턴이
끝나기 전에 사라지므로 이월할 것이 없다. 블록 안에서 `first.*`로 쓴 9는 owner인 `xs`에 남아 다음 턴에 `{9, 1, 2}`로
보인다.

다섯째 턴의 `n := xs.len()`은 실행됐지만 panic 뒤에는 `n`도 `xs`도 없다. 여섯째 턴의 문구는 `xs`가 사라진 까닭을 말하지
않는다. 컴파일러가 아는 것은 "그런 이름이 없다"뿐이고, 앞 턴의 panic이 원인이라는 사실은 호스트만 안다. 그 빈칸을
메우려고 tars-agent는 결과 끝에 "top-level variables were reset"을 붙인다. 마지막 턴에서 `xs`를 다시 만들면 첫 턴의 함수
`top`은 선언 없이 그대로 쓰인다.

### 3.3 샌드박스 경계: 표면의 층

스크립트가 바깥에 닿는 길을 층으로 나누면 다음과 같다. 위쪽 행이 바깥이고 아래로 갈수록 안쪽이다.

| 층 | 수단 | 막는 것 | 위치 · 도입 |
|---|---|---|---|
| 빌드 | `-Dffi=false`(libcyber 기본) | TinyCC 링크 자체, extern 호출은 panic 'Calling an extern function requires FFI, which this build disables (-Dffi=false).'(실행 확인) | `build.zig:173-178`의 `lib` 단계 |
| 모듈 표 | 기본 로더가 아는 표준 모듈은 스물넷이다. 0.5.10의 열다섯(`core` `meta` `math` `cy` `c` `io` `test` `time` `json` `peg` `regex` `toon` `path` `random` `retry`)에 0.5.11의 아홉(`encoding` `hash` `url` `term` `glob` `csv` `binary` `compress` `toml`)이 더해졌다. `os` · `libc` · `cli` · `net` · `http`는 CLI 전용이다(`src/cli.zig:75-79`) | 파일 · 프로세스 · 환경 · 네트워크. 0.5.11의 `hash` · `glob` · `term`은 안에서 `use os`를 하므로 `os`가 없는 라이브러리에서는 'Failed to load the module `os`.'로 실패한다(실행 확인, `host/modprobe.c`) | `src/compiler.zig:2500-2525` `mods` |
| 호스트 resolver | `curUri == "main"`인 `use`만 허용 표와 맞춘다. 표준 모듈 안의 `use`는 기본 resolver로 보낸다 | 스크립트의 `use c` · `use meta` · `use cy`(`math`는 허용) | `cl_vm_set_resolver`(`src/include/cyber.h:411`), 0.4.14, `project_embedding_module_allowlist.md` |
| 컴파일 옵션 | `CLEvalConfig.deny_raw_ptrs` · `deny_spawn` · `deny_ffi` | raw pointer 타입의 식, `spawn`과 `s.spawn`, `#[extern]` · `use c` · 중첩 `cy.VM` · `meta.load`(0.5.11) | `cyber.h:285-308`. sema: `src/sema_expr.zig:945` · `974-998`(raw ptr), `src/sema_func.zig:995`(spawn), `src/sema_resolve.zig:259` · `775` · `998-1014`, `src/sema_type.zig:1522`(FFI). 0.4.4 · 0.4.11 · 0.4.23 |
| builtin 전용 | intrinsic(`@memcpy`, `@bitCast` 등)과 `#[unsafe]` 등은 builtin 모듈만 | 런타임 내부 | `markBuiltinModule`(`src/builtins/core.zig:302`) |
| 자원 한도 | fuel, interrupt, 스택, 메모리 | 폭주 · 고갈 | 3.4절 |
| 호스트 능력 | `#[bind]` 함수 + 게이트(승인 · 규칙 · Landlock) | 세계에 닿는 일 전부 | tars-agent ADR 0006 · 0007 · 0026 |

설계에서 중요한 관찰이 셋 있다.

첫째, 허용 표는 로더가 아니라 resolver로 만든다. 로더는 모듈이 처음 올라올 때 이름만 받고 한 번 불린다. 그래서 `core`가
먼저 올린 `meta`나 `math`가 쓰는 `c`를 스크립트의 `use`와 구별하지 못한다. resolver는 `use`마다 가져오는 쪽(`curUri`)을
받는다. 컴파일러가 스스로 찾는 내장 모듈(`@initBindLib`의 `c`)은 resolver를 부르지 않게
고쳤고(`Chunk.get_builtin_chunk`), 그래서 "스크립트의 `use c`"만 정확히 걸러진다(0.4.14, tars-agent 요청). 이것은 import
그래프의 간선에 출처를 붙이는 설계이고, 권한은 가져오는 모듈 단위로 걸린다. Deno의 권한은 프로세스 전체에 걸리는 flag다.
경로 · 호스트별 allow-list는 있어도 어느 모듈이 요청했는지는 가르지 않는다.

둘째, `deny_*`는 deny-list다. `deny_raw_ptrs`는 "식의 결과 타입이 raw pointer면 컴파일 오류"라는 타입 수준 규칙이라
경로를 하나씩 막는 것보다 넓다(`as[Ptr[int]] 8`도, `c.to_strz`도 같은 규칙에 걸린다). 하지만 새 std 모듈이 생길 때마다
권한 표면이 넓어지는 문제는 남는다. 0.5.9에서 생긴 `net` · `http`는 CLI 전용이라 라이브러리 기본 로더에는 없다. 0.5.10의
`retry`와 0.5.11의 아홉 모듈은 기본 로더에 실리므로, 허용 표를 쓰는 호스트가 열지 말지 정해야 한다(0.5.10 · 0.5.11 노트
"임베딩").

이 가운데 `hash`(`hash.file`) · `glob`은 파일 시스템에, `term`은 환경 변수에 닿는 모듈이다. 그런데 셋 다 `os`를
가져오므로, `os`를 싣지 않은 라이브러리 기본 로더에서는 `use` 자체가 'Failed to load the module `os`.'로 실패한다(실행
확인, 등록부 N-145). 표면은 여전히 닫혀 있지만, 그 닫힘은 명시된 정책이 아니라 "`os`가 표에 없다"는 의존 관계에서
나온다. 호스트가 `os`를 자기 구현으로 공급하는 순간(3.3절 끝의 방향 D) 세 모듈이 함께 열린다. tars-agent는 허용 목록이라
영향이 없고, 새 모듈 가운데 어느 것을 열지는 그쪽 `docs/TODO.md` 58행에서 결정을 기다린다. 표면이 넓어지는 것은 모듈
표의 기본값(닫힘)과 호스트의 허용 표가 막고 있다.

셋째, 남은 위험은 문서에 적혀 있다(`project_embedding_module_allowlist.md` "남은 위험").

- `cy.eval`은 새 VM을 만들어 호스트의 로더 · resolver · deny 설정을 물려받지 않는다(`deny_ffi`를 켜면 `cy.VM` 생성이
  panic).
- `meta.load(path)`는 컴파일 시점에 파일을 읽는다. 0.5.10에서는 deny 셋을 모두 켜도 `/etc/hosts`를 읽었다(등록부 O-14).
  0.5.11부터 메인 소스 폴더 밖은 컴파일 오류이며, `deny_ffi`가 호출 자체를 막는다(`project_meta_load_root.md`).

`cy`와 `meta`를 허용 표에서 빼는 것이 여전히 가장 단순한 답이다. 그리고 같은 주소 공간이므로, 컴파일러나 VM에 남은
메모리 안전 버그 하나가 호스트를 죽이거나 호스트 메모리를 읽는 길이 된다. tars-agent는 이 위험을 세션당 프로세스
하나(ADR 0004, "격리가 공짜다")와 `crash/` 보관 · 비율 측정으로 덮는다(spec 08 "위험과 대응").

tars-agent의 결정 하나가 이 층 구조의 철학을 잘 보여 준다. ADR 0026은 "CodeAct는 배치의 힘을 주려는 것인데 `os`도 열어
주는 편이 낫지 않은가"라는 질문을 다룬다. 답은 "배치의 힘(루프, 조건, 계산, 표준 모듈)은 모두 주고, 세계에 닿는 일(파일,
프로세스, 네트워크, 환경)은 능력으로만 한다"였다. `os.exit` · `chdir` · `set_env`는 하네스 프로세스 자신을 바꾸고,
`os.exec`에는 능력의 시간 상한 · 출력 상한 · 취소가 없기 때문이다. 다만 모델은 Cyber 안내에서 `os.read_file`을 배운다.
그래서 방향 D(`os`의 함수를 호스트 콜백으로 받는 임베딩 옵션)가 열린 요청으로 남아 있다.

### 3.4 자원 한도: 체크포인트에서 보는 둘, 커지는 지점에서 보는 둘

fuel과 interrupt는 같은 체크포인트에서 검사한다(코드 판독, `src/vm.c:391-398`. 매크로 본문은 `393-398`).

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

역방향 점프와 호출이 체크포인트이므로, 무한히 도는 프로그램은 반드시 이 둘 중 하나를 지난다. Feeley 1993이 비용을 분석한
interrupt polling 배치 가운데, balanced polling처럼 검사를 솎지 않는 가장 단순한 배치다(05장 3.4절).

fuel은 Wasmtime의 fuel이나 Erlang의 reduction과 같은 계열의 "결정적 실행량" 한도다. interrupt는 다른 스레드의 타이머가
벽시계 한도를 거는 수단이다. `cl_vm_interrupt`가 하는 일은 원자적 store 하나와 대기 중인 worker pool
깨우기다(`src/lib.zig:465`). 두 한도 모두 panic과 같은 unwind로 끝나고 VM은 다시 쓸 수 있다.

스택과 메모리는 커지는 지점에서 검사한다. 컴파일 타임 평가에는 따로 예산이 있다.

- 스택: `cl_vm_set_stack_limit`(기본 128 MiB, `cyber.h:595`). 넘으면 'Stack overflow. The stack limit is N bytes.'로
  panic한다(F-40, 0.4.4).
- 메모리: `cl_vm_set_memory_limit`(`cyber.h:607`). 한도는 VM이 allocator로 쥔 전체 바이트에 걸리고, 여기에는 컴파일러와
  로드된 모듈 약 2 MiB도 든다. 거절은 스크립트가 힙이나 스택을 키우는 자리에서만 한다. 컴파일러와 호스트 함수의 할당은
  세기만 하고 거절하지 않는다(F-41, 0.4.5). 그래서 스크립트에 N 바이트를 주려면 `cl_vm_memory_used(vm) + N`으로 건다.
  3.2절의 세션 증가와 합치면, 한도를 세션 시작에 한 번만 걸었을 때 턴이 쌓일수록 스크립트 몫이 eval당 약 11 KiB씩 준다.
  턴마다 다시 거는 것이 맞는 사용법이다(이 장의 추론, tars-agent 문서는 거는 시점을 적지 않았다).
- 컴파일 타임 평가: 0.5.10까지 cte에는 예산이 없었다. `const N = spin(...)` 하나가 validate를 얼마든지 붙들었고 fuel ·
  interrupt가 닿지 않았다(등록부 O-20). 0.5.11부터 컴파일 타임 평가는 100만 단계 · 256 MiB에서 컴파일 오류로
  끝난다(0.5.11 노트 "호환성", `project_compiler_limits.md`). validate 단계의 시간 상한이 비로소 생긴 것이다. 03장이
  다룬다.

옛 09장은 "호스트 함수 안에서 막힌 호출은 interrupt로 끊지 못한다"를 가장 큰 간극으로 꼽았다. 이 문제는 두 길로 풀렸다.

- 승인처럼 사람을 기다리는 대기는 VM 밖으로 옮겼다(3.5절).
- 프로세스 대기 같은 긴 호스트 작업은 협조적으로 끊는다. 호스트 함수가 `cl_thread_interrupted(t)`(`cyber.h:976`,
  0.4.21)를 때때로 보고 일찍 돌아오면, VM이 다음 체크포인트에서 멈추고 그 반환값은 버려진다.
  `cl_thread_interrupted(t)`는 다른 스레드에서 불러도 된다.

실행 중인 프로세스처럼, sweep될 값이 대리하는 호스트 자원도 있다. 이런 자원은 `cl_vm_add_cleanup`(`cyber.h:985`,
0.4.21)으로 panic · interrupt 때 정리된다. 0.5.13의 `cl_thread_add_cleanup(t, fn, ctx)`(`cyber.h:988`)는 값이 스레드
`t`의 것일 때 쓰고, `t`가 spawn 스레드면 그 스레드의 panic에서도 돈다.

등록부 O-10("호스트 함수 안에서 막힌 호출의 중단")은 이 협조 방식 밖의 잔여로 남아 있다. 협조하지 않는 호스트 함수를
밖에서 끊을 수단이 없다(코드 판독).

### 3.5 호스트 대기: `CL_AWAIT`로 도구 호출을 비동기로 잇기

문제는 이렇다. 스크립트가 `fs.write(path, text)`를 부르면 호스트는 사용자 승인을 받아야 하는데, 승인은 몇 초에서 몇 분이
걸린다. 그동안 네 가지가 지켜져야 한다.

1. 스크립트의 실행 상태가 보존되어야 한다.
2. fuel과 벽시계가 흐르지 않아야 한다.
3. 승인 UI는 VM 호출 스택 한가운데가 아니라 루프의 바닥에서 그려져야 한다.
4. 사용자가 취소하면 스크립트를 깨끗이 버릴 수 있어야 한다.

옛 09장(0.4.2)은 다섯 길을 비교했다.

1. 동기 호스트 함수
2. VM 루프 탈출점(`RES_AWAIT` + 재개 API)
3. stackful fiber
4. generator를 요청 스트림으로 쓰기
5. Future만으로 하기

당시 `RES_AWAIT → error.Await → CL_AWAIT` 반환 경로는 upstream에서 물려받아 연결돼 있었다(`CL_AWAIT` 열거값은 2024-05
upstream 커밋 `16cfe032`부터 헤더에 있다). 그러나 그것을 만들어 내는 곳과 재개 API가 없었다. 0.4.8(2026-11-12)이 둘째
길을 구현했다. 코루틴 스펙(`docs/specs/2026-11-03-generator-and-fiber-coexistence.md`)의 "단계 1"이다.

핵심은 `await`가 VM을 떠나도 되는 조건이다(코드 판독, `src/vm.zig:1284-1302`).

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

그리고 `zAwait`(`src/vm.zig:1356`)의 마지막 분기(탈출은 `1412-1416`)는 이 스레드 안의 무엇도 future를 완료할 수 없을
때만 탈출한다.

```zig
            // Nothing in this thread can complete the future while it waits. Only the host can, so the eval
            // leaves the VM with `CL_AWAIT` and `cl_vm_resume` runs this `AWAIT` inst again.
            if (!canSuspendEval(t)) return vmc.RES_PANIC;
            t.c.vm.compiler.await_future = future;
            return vmc.RES_AWAIT;
```

이 메커니즘의 성질은 다음과 같다.

- one-shot continuation이고 그 표현은 "VM 스택 자체"다. Cyber의 VM 스택은 C 스택과 분리돼 있다(05장). 그래서 main
  스레드가 호스트 프레임 없이 `AWAIT` 명령에 있을 때 `execBytecode`에서 돌아와도 잃는 것이 없다. pc는 `AWAIT` 명령을
  다시 가리키고, `cl_vm_resume`은 그 명령을 다시 실행한다(완료됐으면 통과, 아니면 다시 `CL_AWAIT`). Lua 5.2의
  `lua_yieldk`처럼 C 쪽 continuation 함수를 요구하지 않는 대신, 호스트 프레임이 끼면 아예 탈출하지
  않는다(`host_depth != 0`이면 panic).
- 함수 색이 없다. 모델이 보는 API는 동기다. tars-agent는 호스트 모듈 소스에
  `#[bind] fn read_async(path str) -> Future[!str]`와 `fn read(path str) -> !str: return read_async(path).await()`를
  함께 넣는다(ADR 0011). 래퍼가 `await`를 감추므로 프롬프트 안내가 바뀌지 않고, 호출 깊이나 generator 본문에도 제약이
  없다. C# · JS · Rust의 stackless async가 `async`를 호출 사슬 전체에 전염시키는 것과 대조된다(07장 function coloring).
- 실행 한도와 분리된다. fuel은 다시 채워지지 않고 eval 전체를 센다. 멈춘 동안 들어온 interrupt 요청은 `cl_vm_resume`이
  지운다(`cyber.h:567-573`). 그래서 승인 대기 중에 벽시계 타이머가 울려도 스크립트는 끊기지 않는다. 멈춘 eval을 끊는
  길은 `cl_vm_abandon` 하나다. 결과는 interrupt와 같다(최상위 지역 변수 소실, 선언 유지).
- 요청은 포인터가 아니라 태그로 식별한다. `cl_future_new(t, future_t, tag)`에 준 태그(호스트의 요청 번호, 1부터)를
  `cl_future_tag`로 읽는다. 스크립트가 await하지 않고 버린 future는 바로 해제되고, 그 주소가 다음 `cl_future_new`에
  재사용될 수 있기 때문이다. 태그 0은 호스트가 만들지 않은 future(스크립트의 `FutureResolver`, spawn)다.
- fiber와 합성된다. fiber 안의 await는 그 fiber만 멈춘다. eval은 루트 맥락이 기다릴 때(루트의 await, `Future.wait_any`,
  `Fiber.wait_ready()`, `scope` 블록의 합류) 탈출한다. 그때 `cl_vm_pending_futures`가 기다리는 future 전부를 준다. 이
  장의 실험 t4에서는 두 fiber가 동시에 요청을 걸어 `pending=2`가 나온다. tars-agent는 그중 요청 번호가 가장 작은 하나만
  묻는다(ADR 0016).
- 0.5.10의 timer와 합성된다. fiber 안의 `time.sleep`과 `time.after`, `Scope.timeout`의 시한은 VM이 스스로 완료하는 timer
  future라 `cl_vm_pending_futures`에 없다. 기다리는 것에 따라 동작이 다르다.
  - timer만 기다리는 eval은 탈출하지 않고 VM 안에서 잔다(100 ms마다 interrupt를 본다).
  - 호스트 future와 timer를 함께 기다리면 탈출한다. 이때 호스트는 완료한 것이 없어도 `cl_vm_next_timer(vm)`의 시각까지는
    resume해야 한다. 이 함수는 다음 timer까지의 나노초를 주고, timer가 없으면 -1을 준다(`cyber.h:558`,
    `src/lib.zig:453`). 실험 t16이 `next_timer=29995667`(약 30 ms)을 보인다.
  - 이 계약 때문에 "태그 0이면 abandon"이라는 규칙도 "태그 0이고 `cl_vm_next_timer`가 -1이면 abandon"으로
    바뀌었다(0.5.10 노트. 실험 t16b가 이 abandon의 경우다).
- 0.5.11의 fiber 대기와 합성된다. fiber 안의 `net` 소켓 호출, `http` 요청, `os.cmd(...).run()`은 그 fiber만 멈추고 VM이
  스스로 완료한다(소켓은 `poll`, 나머지는 워커 풀). 이런 대기만 남은 eval도 `CL_AWAIT`로 나오는데, 호스트가 완료할
  future는 없다.
  - 그때 자는 대신 `cl_vm_wait(vm, ns)`(`cyber.h:565`, `src/lib.zig:461`)를 부르면 소켓이 준비되거나 spawn 스레드가
    끝나는 즉시 돌아온다. 소켓을 기다리는 fiber가 있으면 `cl_vm_next_timer`는 100 ms 이하다(`src/fiber_wait.zig:80`
    `max_timer_sleep_ns`).
  - `net` · `http` · `os`는 CLI 전용 모듈이라 라이브러리 호스트의 세션에는 닿지 않는다. 그래도 tars-agent spec 08은
    "우리 태그가 하나도 없으면 `cl_vm_next_timer`를 보고 `cl_vm_wait` 뒤 resume"으로 이 계약을 이미 따른다(문서 근거).

tars-agent ADR 0011의 "버린 대안" 표는 이 설계 공간을 잘 요약한다.

| 대안 | 버린 이유 |
|---|---|
| 능력 안에서 동기 블록(세션당 OS 스레드) | 승인 UI가 VM 호출 스택 한가운데서 돈다(제어 방향). 막힌 호스트 호출은 interrupt로 못 끊어 능력마다 취소 플래그가 필요하다. 벽시계가 사람의 시간을 센다 |
| fiber로 해결 | 'Cannot suspend across a host call.'(`src/vm.c:1618`). 루트 맥락의 `suspend`는 no-op |
| 거부 후 재시도(`error.NeedsApproval`) | 승인마다 모델 왕복과 토큰. 모델이 다시 쓰는 코드가 처음과 같다는 보장이 없다 |
| 스크립트 단위 사전 승인 | 인자가 런타임에 정해져 정밀하지 않다 |

마지막 두 행이 CodeAct 특유의 고려다. JSON 도구 호출이라면 "거부 후 재시도"가 자연스럽다. 코드 행동에서는 같은
스크립트의 앞부분 부작용이 이미 일어났을 수 있고, 모델이 다시 쓸 코드가 같다는 보장이 없다. 그래서 승인은 "호출마다,
실제 인자로" 해야 하고, 그러려면 실행 중간에 멈출 수 있어야 했다. tars-agent 참고 문서의 기록에 따르면, Claude Code의
Code Mode 문서는 auto mode 분류기가 "실행 중에 계산된 값은 보지 못한다"고 적는다. 같은 문제를 반대쪽에서 본 것이다.

#### 예제로 보기: 승인을 VM 밖에서 받는 호스트

`user.ask(cmd)`가 사람의 답을 기다리는 능력이라고 하자. 스크립트의 반복문 한가운데서 eval을 세 번 떠났다 돌아온다. 그
사이에 호스트가 할 수 있는 일과 없는 일을 본다. 만드는 명령은 08장 4.2절과 같다.

```c
// x09_host_approve.c
#include <stdio.h>
#include <string.h>
#include <stdint.h>
#include <stdbool.h>
#include "cyber.h"

static char asked[8][64];
static uint64_t num_asked = 0;

// Records the request and returns a pending future at once. The tag is the number of the request, from 1.
static CLRet ask_async(CLThread* t) {
    CLValue* ret = cl_thread_ret(t, sizeof(CLValue));
    CLstr what = cl_thread_str(t);
    CLBytes b = cl_str_bytes(what);
    CLType* future_t = cl_find_type(cl_thread_vm(t), CL_BYTES("Future[!str]"));
    snprintf(asked[num_asked % 8], sizeof asked[0], "%.*s", (int)b.len, b.ptr);
    *ret = (CLValue)(uintptr_t)cl_future_new(t, future_t, ++num_asked);
    return CL_RET_OK;
}

static bool loader(CLVM* vm, CLSym* mod, CLBytes uri, CLLoaderResult* out) {
    if (uri.len != 4 || memcmp(uri.ptr, "user", 4) != 0) return cl_default_loader(vm, mod, uri, out);
    cl_mod_add_func(mod, CL_BYTES("ask_async"), CL_BIND_FUNC(ask_async));
    out->src = CL_BYTES(
        "#[bind] fn ask_async(what str) -> Future[!str]\n"
        "fn ask(what str) -> !str:\n"
        "    return ask_async(what).await()\n");
    out->manage_src = false;
    return true;
}

static void printer(CLThread* t, CLBytes s) {
    (void)t;
    fwrite(s.ptr, 1, s.len, stdout);
}

// Answers the one request that the eval waits for. The VM is not on the C stack here.
static void answer(CLVM* vm) {
    CLFuture* f = cl_vm_pending_future(vm);
    const char* what = asked[(cl_future_tag(f) - 1) % 8];
    CLEvalResult res;
    CLResultCode other = cl_vm_eval(vm, CL_BYTES("print(1)\n"), &res);
    printf("  host: request #%llu '%s' (another eval now gives %d)\n",
        (unsigned long long)cl_future_tag(f), what, other);
    if (strstr(what, "rm") != NULL) {
        cl_future_complete_error(vm, f, cl_error(vm, CL_BYTES("Denied")));
    } else {
        CLstr s = cl_str_init(cl_vm_main_thread(vm), CL_BYTES("yes"));
        cl_future_complete(vm, f, &s);     // the future owns `s` now
    }
    cl_vm_interrupt(vm);                   // a wall clock timer that fires too late: the resume clears it
}

static void run(CLVM* vm, char* src) {
    CLEvalResult res;
    int waits = 0;
    CLResultCode code = cl_vm_eval(vm, CL_BYTES(src), &res);
    for (; code == CL_AWAIT; waits++) {
        answer(vm);
        code = cl_vm_resume(vm, &res);
    }
    CLBytes name = clResultName(code);
    printf("-- %.*s after %d wait(s)\n", (int)name.len, name.ptr, waits);
    if (code == CL_ERROR_INTERRUPT) {
        CLBytes s = cl_thread_panic_summary(cl_vm_main_thread(vm));
        printf("%.*s", (int)s.len, s.ptr);
        cl_vm_freeb(vm, s);
    }
}

int main(void) {
    CLVM* vm = cl_vm_init();
    if (vm == NULL) return 1;
    cl_vm_set_printer(vm, printer);
    cl_vm_set_loader(vm, loader);

    run(vm,
        "use user\n"
        "done := 0\n"
        "for {'ls', 'rm -r x', 'cat a'} |cmd|:\n"
        "    try:\n"
        "        a := user.ask(cmd)!\n"
        "        done += 1\n"
        "        print('script: %{cmd} -> %{a}')\n"
        "    else |err|:\n"
        "        print('script: %{cmd} -> %{err}, going on')\n"
        "print('script: %{done} of 3')\n");

    cl_vm_set_fuel(vm, 1000);
    run(vm,
        "use user\n"
        "for 1..100 |i|:\n"
        "    for 0..450:\n"
        "        pass\n"
        "    _ = user.ask('step %{i}')!\n");
    printf("live objects: %zu\n", cl_thread_count_objects(cl_vm_main_thread(vm)));
    cl_vm_deinit(vm);
    return 0;
}
```

```
  host: request #1 'ls' (another eval now gives 6)
script: ls -> yes
  host: request #2 'rm -r x' (another eval now gives 6)
script: rm -r x -> error.Denied, going on
  host: request #3 'cat a' (another eval now gives 6)
script: cat a -> yes
script: 2 of 3
-- Success after 3 wait(s)
  host: request #4 'step 1' (another eval now gives 6)
  host: request #5 'step 2' (another eval now gives 6)
-- InterruptError after 2 wait(s)
panic: Out of fuel.

eval:3:5 main:
    for 0..450:
    ^
live objects: 0
exit=0
```

첫 스크립트의 한 바퀴를 단계로 쪼개면 다음과 같다.

| 단계 | 실행 중인 쪽 | 상태 |
|---|---|---|
| `user.ask(cmd)` | VM | 래퍼 `ask`가 `CALL_HOST`로 `ask_async`를 부른다. C는 기다리지 않고 태그 붙은 future를 돌려준다. 이때 C 프레임은 이미 끝났다 |
| `.await()` | VM | 완료되지 않았고 스레드 안의 누구도 완료할 수 없다. `zAwait`가 `RES_AWAIT`를 돌려주고 `execBytecode`가 끝난다 |
| `answer(vm)` | 호스트 | VM 스택에는 main과 `ask`의 프레임, `done`, 리스트 반복 상태가 그대로 있다. C 스택에는 VM이 없다 |
| `cl_future_complete` | 호스트 | 문자열의 ownership이 future로 간다 |
| `cl_vm_resume` | VM | 같은 `AWAIT` 명령을 다시 실행하고, 이번에는 완료됐으므로 통과한다 |

- 멈춘 동안 같은 VM에 다른 eval을 걸면 6(`CL_ERROR_SUSPENDED`)이다. VM 스택이 하나이고 그 위에 멈춘 프로그램이 있기
  때문이다. 기다리는 동안 다른 스크립트를 돌리려면 VM을 하나 더 만든다.
- 거부된 `rm -r x`는 `error.Denied`가 되어 스크립트의 `else |err|:`로 갔고 반복은 이어졌다. 앞서 끝난 `ls`의
  결과(`done == 1`)가 살아 있다. "거부 후 재시도"였다면 모델이 스크립트를 다시 쓰고 `ls`부터 다시 돌렸을 것이다.
- `cl_vm_interrupt`를 멈춘 동안 불러도 resume이 지운다(`resumeEval`, `src/vm.zig:773`). 승인 대기 중에 울린 벽시계
  타이머가 스크립트를 죽이지 않는 까닭이다. 정말 끊으려면 `cl_vm_abandon`이다.
- 둘째 스크립트는 fuel 1,000에 한 바퀴 450 남짓을 쓴다. 두 번 묻고 셋째 바퀴에서 멈춘 것은 resume이 fuel을 다시 채우지
  않는다는 뜻이다. 다시 채워 준다면 `ask`를 끼운 무한 루프가 한도를 피해 간다.

Python으로 같은 호스트를 만든다면 길은 둘이다. 능력을 `async def`로 두고 모델에게 `await`를 쓰게 하거나, 스크립트를
스레드에서 돌리고 그 스레드를 막는다. 앞의 것은 모델이 `await`를 빠뜨리는 실수를 새로 만든다. 뒤의 것은 이 절의 표에서
버린 첫 대안이다.

### 3.6 모델이 쓰는 코드를 위한 진단 설계

#### 3.6.1 문구 정책

설계 원칙 5(`project_direction.md`)는 이렇게 정한다: "오류 문구는 고칠 길을 말한다. 무엇이 틀렸는지, 어느 이름 ·
타입인지, 어떻게 고치는지를 한 문장에 담는다." 이 원칙의 대부분은 tars-agent의 스파이크가 만든 요청에서 나왔다. 릴리스
노트에서 tars-agent 요청으로 고친 묶음은 다음과 같다(문서 근거).

| 릴리스 | 출처 | 내용 |
|---|---|---|
| 0.4.11 | M0 스파이크 · 요청서 | 처음 쓰는 이름에 `=`, `else if`, `elif`, `#` 주석, 풀지 않은 `!T`의 메서드 호출, `?else` 우선순위, 참조의 산술, 없는 필드에 메서드 제안, `to_upper` 등 다른 언어 이름, 보간 안 보간, `|...|` 안의 값, 튜플 반환, 세션 최상위 캡처 |
| 0.4.12 | 0.4.11 CodeAct 회차 | `for p |s| in ...`, `q: byte = 0`, `none`과 비교, 옵션 아닌 값의 `?else`, 연산자 타입 불일치를 연산자로 설명 |
| 0.4.13 · 0.4.14 | 0.4.12 스파이크 | 길이를 바꾸는 `Slice` 메서드 결과(크래시 원인), `use c` 없는 `#[extern]`의 크래시, resolver 허용 표, 패키지의 모듈 API(`cyber doc --api`) |
| 0.4.16 | 0.4.15 비교 회차 | `!T`가 아닌 함수 안의 `!`, `.!`, `^[]T`의 제자리 메서드 |
| 0.4.17 | 0.4.16 CodeAct 회차 | Python slice `s[:200]`, `for 0..n |_|:` 위치, 블록 안 `xs.pop()`, `path.basename` |
| 0.4.18 | 세션 요청 | 실패한 특수화 뒤 세션 세그폴트, `[]T` 원소의 복사 가능성, borrow한 값의 `for` |

이 정책은 Elm · Rust 진단 전통의 연장이지만 독자가 다르다. 사람용 진단은 원인 설명이 중심이고 고칠 꼴은 보조다. 모델용
진단은 고칠 꼴이 중심이어야 한다. 모델은 문구를 거의 그대로 따르기 때문이다.

tars-agent 5.1절의 분류가 이것을 보여 준다. 0.4.12 회차의 컴파일 오류 51건 중 가장 흔한 것은 'Can not print `!str`.
Unwrap it with `!` first ...'(20건)였다. 이 문구는 고칠 꼴을 말하므로 모두 한 스텝에 고쳐졌다. 고칠 꼴이 없는 삼항
`c ? a : b`('Expected `else`.')나 `sort()`의 `OpaqueFunc` 노출 문구는 따로 요청 후보로 남았다.

#### 3.6.2 구현: 별칭 표, 대소문자 변환, 편집 거리

멤버 제안은 네 단계다(코드 판독, `src/sema_hint.zig:12` `member_aliases`, `:64` `suggestMember`, `:296` `closestSym`,
`:373` `editDistance`).

1. 결과 · 옵션 풀기: `!T`나 `?T`에 `T`의 멤버를 부르면 이름 제안 대신 "`!`로 먼저 풀라"를 말한다.
2. 이름마다 따로 쓴 안내: 문자열의 `join`은 리스트의 메서드라고 말하고, `pop`이 없는 리스트에는 `last()`와
   `remove(i)`를, 맵의 `items`에는 `for m |e|:`를 권한다.
3. 다른 언어 이름의 명시적 별칭 표: `startsWith` · `startswith` · `hasPrefix` → `starts_with`, `find` · `indexOf` →
   `index`, `strip` → `trim`, `basename` → `base`, `push` · `add` → `append` 등이다. Python · JS · Go · Swift의 이름이
   섞여 있다. "모델의 사전 지식을 오류 문구로 번역한다"는 장치다.
4. `to_upper`처럼 앞에 붙은 `to_`를 떼어 보고, camelCase를 snake_case로 바꿔 보고, 그다음 편집 거리로 가장 가까운 멤버를
   찾는다.

제안은 구조화된 데이터로도 나간다. 0.4.16이 `CLReport`에 `has_fix` · `fix_pos` · `fix_end_pos` · `fix_text`를 더했고,
0.5.7이 `fix_title`을 더했다(`cyber.h:729-738`). LSP quick fix와 같은 정보다. 호스트는 모델에게 문구 대신 "이 바이트
범위를 이 글자로 바꿔라"를 줄 수 있고, 하네스가 자동으로 적용할 수도 있다(아직 그렇게 쓰는 호스트는 없다).
`cl_vm_set_error_recovery`(0.4.10)를 켜면 본문마다 오류를 모아 `cl_vm_compile_report`로 준다. 이 장의 실험 t17이 세
오류와 그중 하나의 `fix[34..44]='starts_with'`를 보인다.

0.5.13은 같은 방식의 힌트를 하나 더했다. 클로저가 `fn(...)` · `Func` 자리에 맞지 않을 때, 캡처한 지역 변수의 이름과 쓸
타입을 오류에 붙인다(`sema_hint.funcValueHint`, `src/sema_hint.zig:453`. 호출 · 템플릿 인자 · 대입 · 반환 · 필드 · 원소
· `as`에 적용, `HANDOFF.md`). 함수 값에는 세 층(`fn` ⊂ `Func` ⊂ `OpaqueFunc`)이 있다. 모델은 Python · JS에서 온 "함수는
그냥 값"이라는 기대 때문에 이 자리를 가장 쉽게 틀린다. 그래서 타입 이름을 바꾸는 대신 문구로 대응했다(3.7절 끝의 "언어를
바꿀 것인가 문구로 가르칠 것인가").

#### 예제로 보기: 구조화된 진단으로 되먹임 고리 줄이기

`CLReport`의 두 성질을 호스트 하나로 써 본다. 하나는 오류를 한 번에 여럿 받는 것이고, 다른 하나는 `fix`를 기계가
적용하는 것이다. 호스트는 validate하고, 이름을 바꾸는 fix만 적용해 다시 validate하며, 남은 오류를 모델에게 돌려줄 꼴로
찍는다.

```c
// x09_host_feedback.c
#include <stdio.h>
#include <string.h>
#include <stdbool.h>
#include "cyber.h"

static void printer(CLThread* t, CLBytes s) {
    (void)t;
    fwrite(s.ptr, 1, s.len, stdout);
}

// Applies the fixes that write a name over a range, from the last one to the first so that the offsets stay valid.
// A fix with a title is an edit of another kind ("Add the missing cases" writes `panic('TODO')` bodies).
static int apply_fixes(CLVM* vm, char* src, size_t cap) {
    int applied = 0;
    uint32_t below = UINT32_MAX;
    for (;;) {
        CLReport best = {0}, r;
        bool found = false;
        for (size_t i = 0; cl_vm_compile_report(vm, i, &r); i++) {
            if (r.has_fix && r.fix_title.len == 0 && r.fix_end_pos <= below && (!found || r.fix_pos > best.fix_pos)) {
                best = r;
                found = true;
            }
        }
        if (!found) return applied;
        size_t len = strlen(src), cut = best.fix_end_pos - best.fix_pos;
        if (len - cut + best.fix_text.len + 1 > cap) return applied;
        memmove(src + best.fix_pos + best.fix_text.len, src + best.fix_end_pos, len - best.fix_end_pos + 1);
        memcpy(src + best.fix_pos, best.fix_text.ptr, best.fix_text.len);
        below = best.fix_pos;
        applied++;
    }
}

// One turn of the loop: check, apply what is mechanical, and report the rest for the model.
static bool check(CLVM* vm, char* src, size_t cap) {
    for (int pass = 1; pass <= 4; pass++) {
        if (cl_vm_validate(vm, CL_BYTES(src)) == CL_SUCCESS) {
            printf("pass %d: ok\n", pass);
            return true;
        }
        size_t n = cl_vm_compile_report_count(vm);
        printf("pass %d: %zu error(s)\n", pass, n);
        CLReport r;
        for (size_t i = 0; cl_vm_compile_report(vm, i, &r); i++) {
            printf("  %u:%u %.*s", r.line + 1, r.col + 1, (int)r.msg.len, r.msg.ptr);
            if (r.has_fix) printf(" [fix: %.*s]", (int)r.fix_text.len, r.fix_text.ptr);
            printf("\n");
        }
        if (apply_fixes(vm, src, cap) == 0) return false;
    }
    return false;
}

static void turn(CLVM* vm, CLEvalConfig cfg, const char* draft) {
    char src[1024];
    snprintf(src, sizeof src, "%s", draft);
    CLEvalResult res;
    if (check(vm, src, sizeof src)) cl_vm_evalx(vm, CL_BYTES("main"), CL_BYTES(src), cfg, &res);
}

int main(void) {
    CLVM* vm = cl_vm_init();
    if (vm == NULL) return 1;
    cl_vm_set_printer(vm, printer);
    CLEvalConfig cfg = clDefaultEvalConfig();
    cfg.persist_main = true;
    CLEvalResult res;
    cl_vm_evalx(vm, CL_BYTES("main"), CL_BYTES("use path\n"), cfg, &res);

    const char* wrong_names =
        "p := '/srv/app/Main.TXT'\n"
        "name := path.basename(p)\n"
        "if name.endswith('.TXT'):\n"
        "    print(name.toLower())\n";
    const char* wrong_types =
        "xs := []int{3, 1, 2}\n"
        "if xs.len():\n"
        "    print(xs.lenght())\n"
        "print(totl)\n";

    printf("== first error only\n");
    turn(vm, cfg, wrong_types);
    cl_vm_set_error_recovery(vm, true);
    printf("== error recovery\n");
    turn(vm, cfg, wrong_types);
    printf("== error recovery, wrong names\n");
    turn(vm, cfg, wrong_names);
    cl_vm_deinit(vm);
    return 0;
}
```

```
== first error only
pass 1: 1 error(s)
  2:4 Expected type `bool`, found `int`.
== error recovery
pass 1: 2 error(s)
  2:4 Expected type `bool`, found `int`.
  4:7 Undeclared variable `totl`.
== error recovery, wrong names
pass 1: 1 error(s)
  2:14 Cannot find the symbol `basename` in `path`. Did you mean `base`? [fix: base]
pass 2: 1 error(s)
  3:9 Cannot find the symbol `endswith` in `str`. Did you mean `ends_with`? [fix: ends_with]
pass 3: 1 error(s)
  4:16 Cannot find the symbol `toLower` in `str`. Did you mean `lower`? [fix: lower]
pass 4: ok
main.txt
exit=0
```

첫 두 묶음은 같은 초안이다. 오류 복구를 끄면 하나, 켜면 둘이 한 왕복에 온다. 그런데 초안의 실수는 셋이다.
`xs.lenght()`가 빠졌다. `if xs.len():`의 조건이 실패하자 그 `if` 문 전체가 "실패한 문장"으로 빠졌고, 안쪽 본문은 다시
검사되지 않았기 때문이다(`semaStmt1`의 `recover_skip`, `src/sema_stmt.zig:282`). 문장 단위 재검사는 구현이 작은 대신,
복합문의 머리에서 난 오류가 본문의 오류를 가린다.

셋째 묶음은 pass마다 하나씩 나온다. `name := path.basename(p)`가 실패하면 `name`이 없다. 컴파일러는 뒤의
`name.endswith`를 '선언되지 않은 변수'로 잘못 보고하는 대신 블록을 거기서 끝낸다(`:39`의 `declaresLocal`). 이렇게 연쇄
오류를 피하는 대가로 왕복 수가 는다. 그 왕복을 여기서는 호스트가 대신 돌았다. 세 이름 모두 모델을 다시 부르지 않고
고쳐졌고 넷째 validate 뒤에 실행됐다.

기계로 적용할 fix와 아닌 것은 `fix_title`이 가른다. 비어 있으면 범위에 이름이나 타입을 덮어쓰는 것이고, 'Add the missing
cases'처럼 제목이 있으면 다른 편집이다. 뒤쪽의 본문은 `panic('TODO')`다(`missingCasesFix`, `src/sema_switch.zig:827`).
그래서 호스트가 자동으로 적용하면 컴파일 오류가 실행 중 panic으로 바뀔 뿐이다. 이름의 fix도 편집 거리의 추측이다. 고친
소스를 모델에게 함께 보여 주지 않으면 모델이 기억하는 코드와 실제로 돈 코드가 갈라진다.

#### 3.6.3 빈 곳

실행으로 확인한 빈 곳이 둘 있다(5.3절, 0.5.13에서도 그대로다. 등록부 S-10의 일부).

- 지역 변수 이름의 오타에는 제안이 없다. `total := 1` 뒤 `print(totl)`은 'Undeclared variable `totl`.'뿐이다.
  멤버(`startsWith`)와 모듈 심볼(`path.basename`)에는 'Did you mean ...?'이 붙는다. 지역 변수에 편집 거리 제안을 하려면
  범위(scope) 안의 이름 집합을 훑어야 하므로, 비용과 오탐을 따로 판단해야 한다.
- 삼항 `n > 2 ? 1 : 0`은 여전히 'Expected `else`.'다(0.4.12 회차에서 이미 "말하지 않는다"로 분류된 것).
  `if (cond) a else b`를 알려 줄 수 있는 자리다.

### 3.7 정적 타입이 LLM 생성 코드에 주는 이점과 비용

이점은 "조용히 틀리는 코드"를 실행 전에 막는 것이다. 이 장에서 셋을 실행으로 확인했다.

- 오류 이름 오타: `if err == error.NotFoud:`는 '`error.NotFoud` is not in the error set `FsError`, so the comparison is
  always false. Did you mean `error.NotFound`? Its names are `NotFound` and `PermissionDenied`.'로 거절된다(0.5.5의
  typed error set, 메시지 생성은 `src/sema_err.zig:62-71`). 동적 언어라면 이 비교는 늘 false인 채로 돈다. 모델이 쓴
  스크립트는 오류 이름으로 분기하므로(`project_error_sets.md` "tars-agent에서는 ... 곧 품질 문제다"), 이 검사는 설계
  원칙 6의 대표 사례다.
- id 혼동: newtype `UserId`/`OrderId`를 섞으면 'Expected argument `UserId`, found `OrderId`, ...'가 나온다(0.5.4).
  런타임 비용은 없다(값 타입).
- 풀지 않은 결과: `print(read('a.txt'))`는 'Cannot print `!str`. Unwrap it with `!` first, ...'로 거절된다. Python이라면
  예외 객체가 아니라 값이 출력되거나 나중에 터진다.

비용은 측정된 것이 있다(문서 근거, tars-agent 5절 ~ 5.5절, 과제 셋 · 회차 다섯까지의 작은 표본).

| 모델 | CodeAct 과제당 컴파일 오류(0.4.12 → 0.4.15 → 0.4.16 → 0.4.18) | 통과 |
|---|---|---|
| DeepSeek-V4.1-Flash 사고 없음 | 0.33 → 0.78 → 0.22 → 0.33 | 9개 중 8 ~ 9 |
| DeepSeek-V4.1-Flash effort high | 0.33 → 0.00 → 0.67 → 0.33 | 9개 중 8 ~ 9 |
| qwen3.8-flash | 2.80 → 2.20 → 2.27 → 3.00 | 15개 중 14 ~ 15 |
| qwen3.8-max | 1.00 → 0.33 → 1.00 → 0.33 | 3개 중 3 |

오류는 거의 모두 그 과제 안에서 고쳐졌고, CodeAct 실패는 대부분 과제 해석 실패였다. 작은 모델은 과제당 2 ~ 3건의 컴파일
오류, 곧 스텝 2 ~ 3개와 그만큼의 입력 토큰을 쓴다. 회차 사이의 흔들림이 커서, 문구 개선(0.4.16 ~ 0.4.17)이 이 숫자를
움직였다고 말할 수 없다(tars-agent 문서 스스로 그렇게 적는다).

가장 흔한 오류는 네 회차 내내 `!str`을 풀지 않은 출력(12 ~ 20건)과 `for x in xs:`(3 ~ 9건)였다. 둘 다 문구는 완벽하지만
되풀이된다. 문구의 문제가 아니기 때문이다. 모델은 "모델의 Python 사전 지식과 언어의 차이"를 과제 안에서 배우지만 과제
밖으로 가져가지 못한다.

이 데이터가 언어 설계에 주는 시사점은 둘이다. 하나는 "언어를 모델의 기대에 맞추는 쪽이 안내로 가르치는 것보다
싸다"(tars-agent spec 08의 "조건부: 문자열, Array, Map 보강")는 판단이 실제로 이뤄졌다는 것이다. 0.4.11의 인자 없는
`trim()`, 0.4.15의 제자리 `append`, 0.5.9의 `Set[T]`가 그 예다. `append`는 Python의 list와 같은 꼴이 됐고, 0.4.12의
`xs = xs.append(v)`는 이제 고칠 꼴을 말하는 오류다.

다른 하나는 반대 방향의 판단도 있다는 것이다. `for x in xs:`는 언어를 바꾸지 않고 문구로만 대응했다. `for xs |x|:`가
캡처 문법과 통일돼 있어 바꿀 이유가 약하기 때문이다. 어느 쪽을 고를지의 기준은 아직 명시돼 있지 않다(8절 연구 과제).

#### 예제로 보기: 부작용 앞에서 멈추는 검사

3.1절의 "컴파일 오류는 부작용 전에 난다"를 Python과 나란히 놓는다. 둘째 호출이 틀린 타입을 넘긴다.

```cy
-- x09_before_run.cy
fn save(name str, n int):
    print('saved %{name} = %{n}')

save('retries', 3)
save('timeout', '30s')
```

```
CompileError: Expected argument `int`, found `str`, when calling `fn save(str, int) -> void`.

x09_before_run.cy:6:17:
save('timeout', '30s')
                ^~~~~
exit=1
```

```python
# x09_before_run.py
def save(name, n):
    print(f"saved {name} = {n + 0}")

save("retries", 3)
save("timeout", "30s")
```

```
saved retries = 3
Traceback (most recent call last):
  File "x09_before_run.py", line 6, in <module>
    save("timeout", "30s")
    ~~~~^^^^^^^^^^^^^^^^^^
  File "x09_before_run.py", line 3, in save
    print(f"saved {name} = {n + 0}")
                            ~~^~~
TypeError: can only concatenate str (not "int") to str
exit=1
```

Python은 첫 저장을 마친 뒤 둘째에서 멈춘다. 모델이 고쳐서 다시 돌리면 `retries`는 두 번 저장된다. `print` 자리에 파일
쓰기나 요금 청구가 있다고 보면 이 차이가 validate 단계의 가치다. 대신 Cyber는 `n`의 타입을 선언에 적게 하고, 보장도 타입
오류까지다. 둘째 호출의 실수가 값(`-1`)이었다면 두 언어가 똑같이 첫 저장 뒤에야 안다.

#### 예제로 보기: 빠뜨린 오류 이름

오류 이름의 오타는 위에서 보았다. 같은 error set이 잡는 다른 실수는 다루지 않은 이름이다.

```cy
-- x09_errors1.cy
type FsError error:
    case NotFound
    case Denied
    case Busy

fn next_step(err FsError) -> str:
    switch err:
        case .NotFound: return 'create it'
        case .Denied: return 'ask the user'

print(next_step(error.Busy))
```

```
CompileError: The `switch` on the error set `FsError` does not handle `error.Busy`. Add a `case` for each, or an `else`.

x09_errors1.cy:8:5:
    switch err:
    ^~~~~~~~~~~
exit=1
```

```cy
-- x09_errors2.cy
type FsError error:
    case NotFound
    case Denied
    case Busy

fn read(name str) -> FsError!str:
    if name == 'a':
        return 'text of a'
    if name == 'b':
        return error.Busy
    return error.NotFound

fn next_step(err FsError) -> str:
    switch err:
        case .NotFound: return 'create it'
        case .Denied: return 'ask the user'
        case .Busy: return 'try again'

for {'a', 'b', 'c'} |name|:
    try:
        print('%{name}: %{read(name)!}')
    else |err|:
        print('%{name}: %{err}, %{next_step(err)}')
```

```
a: text of a
b: error.Busy, try again
c: error.NotFound, create it
exit=0
```

`switch`가 `else` 없이 통과하려면 `FsError`의 이름을 모두 다뤄야 한다(`src/sema_switch.zig:785`). 나중에 집합에 이름이
하나 늘면 이 `switch`들이 모두 컴파일 오류가 되어 고칠 자리의 목록이 된다. `else:`를 두면 그 신호가 꺼지므로, 모든
이름에 같은 일을 하는 자리에서만 쓴다. Python의 `except`는 빠진 예외를 위로 흘려보내고, Go의 `errors.Is` 사슬은 빠진
값을 조용히 지나친다.

고친 판에서 `try:` 블록 안의 `read(name)!`는 실패를 `else |err|:`로 보내고, `err`의 타입은 `error`가 아니라 `FsError`다.
그래서 `next_step(err)`에 변환 없이 넘어간다.

#### 예제로 보기: 숫자가 아닌 칸의 합계

한 줄 도구들이 하던 일을 옮길 때 가장 자주 바뀌는 것이 숫자가 아닌 칸의 처리다. 둘째 줄의 `n/a`를 각 언어가 어떻게
다루는지 본다.

```sh
# x09_sum.sh
data='/items 12
/login n/a
/items 30'
printf '%s\n' "$data" | awk '{ t += $2 } END { print "awk", t }'
printf '%s\n' "$data" | perl -ane '$t += $F[1]; END { print "perl $t\n" }'
printf '%s\n' "$data" | perl -wane '$t += $F[1]; END { print "perl -w $t\n" }'
```

```
awk 42
perl 42
Argument "n/a" isn't numeric in addition (+) at -e line 1, <> line 2.
perl -w 42
exit=0
```

```cy
-- x09_sum2.cy
data := '/items 12\n/login n/a\n/items 30'
total := 0
for data.lines() |line|:
    total += int.parse(line.split(' ')[1])
print(total)
```

```
CompileError: Expected `int`, found `ParseIntError!int`.

x09_sum2.cy:5:14:
    total += int.parse(line.split(' ')[1])
             ^~~~~~~~~~~~~~~~~~~~~~~~~~~~~
exit=1
```

```cy
-- x09_sum3.cy
data := '/items 12\n/login n/a\n/items 30'
total := 0
bad := []int{}
for data.lines() |i, line|:
    total += int.parse(line.split(' ')[1]) !else |err|:
        bad.append(i + 1)
        continue
print('%{total}, not a number on lines %{bad}')
```

```
42, not a number on lines {2}
exit=0
```

| 도구 | `n/a`의 처리 | 결과를 받는 쪽이 아는 것 |
|---|---|---|
| awk, perl | 0으로 센다 | 아무것도 |
| `perl -w` | 0으로 세고 stderr에 경고 | stderr를 읽는 사람만. 종료 코드는 0 |
| Python `sum(int(...) for ...)` | `ValueError`로 끝난다 | 첫 나쁜 줄. 앞의 합은 잃는다 |
| Cyber `int(s)` | 0으로 센다 | 아무것도(1.2절의 표) |
| Cyber `int.parse(s)` | 처리하지 않으면 컴파일 오류 | 스크립트가 정한 대로 |

`int.parse`의 이점은 묻는 시점에 있다. 나쁜 줄을 만나기 전에, 좋은 입력만 있어도 "실패하면 어떻게 할지"를 묻는다. 다만
`x09_sum2.cy`의 문구 'Expected `int`, found `ParseIntError!int`.'는 고칠 꼴을 말하지 않는다. 같은 실수를 `print`에서
하면 "Unwrap it with `!` first"가 붙지만(5.3절 `m04`), 산술의 피연산자 자리에는 그 힌트가 없다(`t = t + int.parse(..)`도
같다). 3.6.3절의 빈 곳에 더할 항목이다.

### 3.8 시작 비용과 크기

에이전트 루프에서 시작 비용은 두 가지다. 하나는 세션 VM을 만들고 첫 eval을 하는 비용으로, 세션당 한 번 든다. 다른 하나는
턴마다 드는 validate + eval 비용이다.

| 항목 | 0.5.13(macOS aarch64, 실행 확인) | 0.5.10 판의 기록 |
|---|---|---|
| `cl_vm_init` | 0.01 ~ 0.37 ms(프로세스의 첫 호출이 가장 길다) | 0.04 ~ 0.28 ms(macOS), 0.10 ~ 1.25 ms(Linux docker) |
| 첫 validate + eval(core 로드 · 컴파일 포함) | 4.1 ~ 6.1 ms(`x := 1`, `host/time_first.c`). `use time`과 호스트 모듈 `fs`를 여는 머리말은 7.1 ~ 9.2 ms | 3.6 ~ 4.3 ms(macOS), 3.8 ~ 5.7 ms(Linux) |
| 같은 세션의 validate + eval 한 쌍 | 약 43 ~ 51 µs(200회 8.5 ~ 10.2 ms) | 약 28 µs(macOS), 약 41 µs(Linux) |
| CLI `print(1)` 전체 | 8.8 ms ± 0.6, 최대 RSS 9.6 MiB. 같은 자리에서 잰 0.5.10 바이너리는 7.5 ms ± 0.8 | 7.3 ms ± 0.3, 8.5 MiB |
| CLI `use os` + `print(1)` | 11.2 ms ± 0.5(0.5.10 바이너리 10.4 ms ± 0.6) | |
| `libcyber.a` ReleaseSafe | 4.57 MB(4,567,808바이트), 내보낸 `cl_` 함수 161개(`nm -g`) | 3.67 MB(macOS), 3.74 MB(Linux musl), `cl_` 심볼 149개 |
| VM 하나가 쥔 메모리(첫 eval 뒤) | 2,157 ~ 2,167 KiB(`x := 1`), 머리말(`use fs` · `use time` · 함수 하나) 뒤 3,086 ~ 3,129 KiB | 2,161 KiB(macOS), 2,043 KiB(Linux) |

측정한 기계는 다른 작업과 같이 쓰는 중이었다(load average 20 ~ 100). 그래서 절대값은 보지 않고, 자릿수와 같은 자리에서
잰 두 바이너리의 차이만 본다. Linux는 이 판에서 다시 재지 않았다.

이 표의 첫 eval 비용을 좌우하는 것은 0.5.10의 lazy function bodies(`98a76dea`)다. core와 표준 모듈의 함수 본문을
프로그램이 닿을 때만 검사하고 생성한다. 그 결과 `use os` + `print(1)`이 컴파일하던 함수가 696개에서 168개로 줄었고, CLI
시간이 17.8 ms에서 9.8 ms가 됐다(0.5.10 노트, `project_startup_compile_cost.md`). 임베딩 호스트는
`cl_mod_lazy_bodies(mod)`(`cyber.h:1095`)로 자기 능력 모듈에도 같은 방식을 쓸 수 있다.

대가는 의미론 쪽에 있다. 닿지 않는 std 본문의 컴파일 오류는 보고되지 않는다. Zig의 lazy analysis와 같은 대가다. Cyber는
오류 복구 모드와 테스트 "Every body of the standard modules compiles."(`src/cli.zig:745`)로 std 쪽 회귀를 막는다. 사용자
스크립트는 여전히 전부 검사하므로, 모델에게 "쓰지 않은 함수의 오류"를 숨기지 않는다.

0.5.11 ~ 0.5.13은 이 비용을 두 방향으로 움직였다(문서 근거, 릴리스 노트).

- 줄인 쪽(0.5.11): 표준 모듈의 `#[extern]` 함수를 처음 부를 때 묶고, 흔한 서명은 TinyCC 대신 내장
  트램펄린(`src/builtins/ffi_tramp.zig`)으로 부른다. `use os` + `print(1)`이 9.6 ms에서 8.6 ms가 됐다.
- 늘린 쪽(0.5.12부터): 바이트코드를 중간 IR(MIR)을 거쳐 만든다. 핫 루프는 빨라졌지만(벤치 for −9%, heap −10%) 컴파일이
  느려져서 `use os` + `print(1)`의 시작이 약 +9%(0.8 ms)다.

위 표에서 0.5.13은 0.5.10보다 한 쌍당 15 ~ 23 µs, CLI 시작이 약 1 ms 느리다. 늘린 쪽의 방향과 맞는 결과다. 에이전트
루프는 턴마다 짧은 스크립트를 컴파일해 한 번 실행하므로 "컴파일은 길게, 실행은 짧게"의 반대쪽 부하다. 그래서 MIR의
이득(실행)보다 비용(컴파일)을 먼저 본다. 다만 한 턴의 40 ~ 50 µs는 모델 왕복(초 단위)에 견주면 여전히 보이지 않는
크기다.

---

## 4. 소스 읽기 지도

| 순서 | 위치(adade453) | 볼 것 |
|---|---|---|
| 1 | `examples/libcyber/host_await.c` | 미완료 future, 태그, 승인 · 거부 · 취소의 최소 호스트 |
| 2 | `src/include/cyber.h:285-308` | `CLEvalConfig`: `persist_main`, `deny_raw_ptrs`, `deny_spawn`, `deny_ffi` |
| 3 | `src/include/cyber.h:468-578` | `CL_AWAIT` 계약: `cl_future_new` · `complete` · `pending_futures` · `next_timer` · `wait` · `resume` · `abandon` |
| 4 | `src/include/cyber.h:580-610`, `:972-988` | interrupt · fuel · 스택 · 메모리 한도, `cl_thread_interrupted`, `cl_vm_add_cleanup` · `cl_thread_add_cleanup` |
| 5 | `src/include/cyber.h:612-765` | `cl_vm_validate`, `CLCompileError`, `CLReport`의 fix, 오류 복구 |
| 6 | `src/vm.c:391-398` | `CHECKPOINT` |
| 7 | `src/vm.zig:1284-1420` | `evalCanLeave`, `canSuspendEval`, `zAwait`(spawn 분기 · timer 분기 · 탈출) |
| 8 | `src/lib.zig:326-511`, `:553` | `cl_vm_eval*` · `resume` · `abandon` · `next_timer` · `wait` · `interrupt` · 한도 · `validate`의 export |
| 9 | `src/vm.zig:621-651` | `copyMainLocalSaves`, `dropMainLocalSaves`(세션 이월) |
| 10 | `src/sema_local.zig:280-284`, `:420` | 지역 변수 256개 한도, 세션의 borrow 지역 변수 금지 |
| 11 | `src/sema_expr.zig:945` · `974-998`, `src/sema_func.zig:995`, `src/sema_resolve.zig:259` · `775` · `998-1014`, `src/sema_type.zig:1522` | deny 옵션의 sema 검사 |
| 12 | `src/compiler.zig:2500-2530` | 라이브러리 기본 로더의 모듈 표, `is_std_module_uri` |
| 13 | `src/sema_hint.zig:12-135`, `:296`, `:373`, `:453` | 별칭 표, `suggestMember`, `closestSym`, `editDistance`, `funcValueHint` |
| 14 | `src/parser.zig:2760`, `:3470`, `:3688` | `for x in xs`, `elif`, `#` 주석의 파서 진단 |
| 15 | `src/lib_test/session.zig:951` | resolver 허용 표 테스트(동작 명세) |
| 16 | `src/test/modules/cy_session_failed_template.cy`, `src/compiler.zig:2797` `dropFailedExpansions` | 세션에서 실패한 템플릿 확장의 뒤처리(N-131) |
| 17 | tars-agent `docs/spec/02-agent-loop.md`, `08-cyber-implementation.md`, ADR 0011 · 0016 · 0026 | 이 API를 실제로 쓰는 쪽의 계약 |

---

## 5. 실험

예제는 이 판에서 다시 만들었다(0.5.10 판의 scratchpad는 남아 있지 않았다). 파일은 세션 scratchpad의 `ex/09/` 아래에
있고, 아래에서는 그 경로를 `$EX/`로 줄인다.

- `cli/`: 스크립트 31개(`r1` ~ `r6` 7개, `m01` ~ `m20`, 탐침 `o12` · `s10_*` · `cte_budget`)
- C 호스트: `host/agent_host.c`, `session_growth.c`, `time_first.c`, `n134_session.c`, `n135_host.c`, `modprobe.c`

CLI는 adade453의 ReleaseSafe 빌드(macOS aarch64, `--version`은 'Cyber 0.5.13-DEV build-0-local')로 돌렸다. C 호스트는
같은 커밋에서 `zig build lib -Doptimize=ReleaseSafe`로 만든 `libcyber.a`에 `zig cc`로 링크해 돌렸다. 0.5.13 뒤의 동작은
f3dd45bc에서 같은 방법으로 만든 `libcyber.a`와 CLI로 비교했다. Linux(alpine, 정적 musl)에서는 `r5_rawptr.cy` 하나만 다시
돌렸고, C 호스트는 다시 돌리지 않았다.

### 5.1 세션 호스트: validate → eval → `CL_AWAIT`

#### 5.1.1 호스트의 모양

`agent_host.c`는 tars-agent의 한 스텝을 줄인 것이다.

- 능력 `fs.read`는 미완료 `Future[!str]`을 돌려준다.
- resolver는 `core` `math` `json` `regex` `time` `fs`만 스크립트에 허용한다.
- 설정은 `persist_main` · `deny_raw_ptrs` · `deny_spawn` · `deny_ffi`를 모두 켠다.
- 머리말 eval 뒤에 fuel 1,000,000, 스택 1 MiB, 메모리 `used + 8 MiB`를 건다.

턴 하나의 핵심부는 다음과 같다.

```c
CLResultCode v = cl_vm_validate(vm, CL_BYTES(src));
if (v != CL_SUCCESS) { /* CLCompileError 또는 CLReport 목록을 결과로 */ return v; }
CLResultCode code = cl_vm_evalx(vm, CL_BYTES("main"), CL_BYTES(src), cfg, &res);
while (code == CL_AWAIT) {
    CLFuture* list[MAX_REQ];
    size_t n = cl_vm_pending_futures(vm, list, MAX_REQ);
    int64_t nt = cl_vm_next_timer(vm);
    // 요청 번호(태그)가 가장 작은 호스트 future 하나만 묻는다(tars-agent ADR 0016의 방식). 태그 0은 호스트의 것이 아니다.
    CLFuture* f = /* list에서 cl_future_tag가 0이 아니고 가장 작은 것 */;
    if (f == NULL) {
        if (nt >= 0) { cl_vm_wait(vm, nt); code = cl_vm_resume(vm, &res); continue; }   // timer가 깨울 수 있다
        cl_vm_abandon(vm); code = CL_ERROR_INTERRUPT; break;                            // 아무도 완료하지 못한다
    }
    uint64_t tag = cl_future_tag(f);
    int d = policy(req_path[tag - 1]);
    if (d < 0) { cl_vm_abandon(vm); code = CL_ERROR_INTERRUPT; break; }      // 취소
    if (d == 0) cl_future_complete_error(vm, f, cl_error(vm, CL_BYTES("Denied")));
    else { CLstr s = cl_str_init(cl_vm_main_thread(vm), CL_BYTES(buf)); cl_future_complete(vm, f, &s); }
    code = cl_vm_resume(vm, &res);
}
```

0.5.10 판의 실험 호스트는 "태그 0이면 바로 abandon"으로 timer 규칙을 단순화했다. 이 판의 호스트는 0.5.10 · 0.5.11 계약을
그대로 따른다. `cl_vm_next_timer`가 -1일 때만 abandon하고, 아니면 `cl_vm_wait`로 그 시각까지 기다렸다 resume한다. 승인을
사람에게 묻는 실제 호스트는 호스트 future가 있는 동안에도 `cl_vm_next_timer`의 시각에 resume해 자는 fiber를 깨워야 한다.
이 실험은 승인이 즉시 나서 그 분기가 드러나지 않는다.

#### 5.1.2 출력(macOS, 실행 확인)

```
[t0 preamble]
  eval: CL_SUCCESS
memory_used after preamble: 3086 KiB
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
  summary: panic: The evaluation was abandoned while it awaited a future.
[t6 after abandon: locals reset, functions kept]
  out: 2
  eval: CL_SUCCESS
[t6b]
  validate: CL_ERROR_COMPILE
  compile_error kind=2 line=1 col=7 len=5 msg='Undeclared variable `total`.'
[t7 module outside the allow table]
  validate: CL_ERROR_COMPILE
  compile_error kind=2 has_loc=0 line=1 col=1 len=0 msg='Failed to resolve the module `os`.'
[t8 deny_raw_ptrs]
  validate: CL_ERROR_COMPILE
  compile_error kind=2 line=1 col=6 len=14 msg='Raw pointer type `Ptr[int]` is not allowed. The host disabled raw pointers for this script (`deny_raw_ptrs`).'
[t9 deny_spawn]
  validate: CL_ERROR_COMPILE
  compile_error kind=2 line=3 col=6 len=9 msg='`spawn` is not allowed. The host disabled threads for this script (`deny_spawn`). Use `fiber` or a `scope` block for concurrent work.'
[t10 deny_ffi]
  validate: CL_ERROR_COMPILE
  compile_error kind=2 line=1 col=3 len=1 msg='`#[extern]` is not allowed. The host disabled C FFI for this script (`deny_ffi`).'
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
  elapsed ~205 ms
[t16 timer and host future together]
  CL_AWAIT pending=1 next_timer=29995667
  approve #1 /tmp/z
  out: contents of /tmp/z
  out: woke
  eval: CL_SUCCESS
[t16b a script future without a timer]
  CL_AWAIT pending=1 next_timer=-1
  no host future and no timer -> cl_vm_abandon
  eval: CL_ERROR_INTERRUPT
  summary: panic: The evaluation was abandoned while it awaited a future.
[t17 error recovery and fixes]
  validate: CL_ERROR_COMPILE, reports=3
  #0 5:7 'Undeclared variable `s`.'
  #1 2:14 'Cannot find the symbol `startsWith` in `str`. Did you mean `starts_with`?' fix[34..44]='starts_with'
  #2 4:12 'Undeclared variable `totl`.'
[t18 a template that fails to expand, then valid input (N-131)]
  validate: CL_ERROR_COMPILE
  compile_error kind=2 line=1 col=8 len=8 msg='`Any` is not the type of a value. It cannot be held by `Set[Any]`. It only constrains a template parameter, such as `[T Any]`.'
[t18b]
  out: 2
  eval: CL_SUCCESS
[t14 still alive]
  out: 42
  eval: CL_SUCCESS
memory_used at end: 8511 KiB
live objects after reset: 0
```

`compile_error` 줄의 `has_loc=0`은 `CLCompileError.has_loc`이 false인 경우만 찍었다.

0.5.10 판의 출력과 달라진 곳은 넷이다. 그때 두 버전이 낸 출력끼리 견준 것이고, 오류 문구는 같았다. 위 블록의 문구는
0.5.13 뒤에 다시 쓴 새 문구로 바꿔 적은 것이다.

1. 머리말 뒤 메모리가 3,086 KiB다. 이 판의 머리말이 `use fs` · `use time`과 함수 하나를 담기 때문이다. `x := 1`만 한
   VM은 2,157 ~ 2,167 KiB로 0.5.10 판의 2,161 KiB와 같다(5.1.3절).
2. t9와 t10의 `len`이 9와 1이다(0.5.10 판은 10과 12). 보고 범위가 `spawn w()` 전체에서 호출식으로, `#[extern]` 속성
   전체에서 속성 머리로 바뀌었다.
3. t16b와 t18을 더했다.
4. 끝의 살아 있는 객체 수는 `cl_vm_reset` 뒤에 센다.

관찰:

- t1 → t6b: 세션의 지역 변수(`total`)는 t1에서 이월되고 t5의 abandon 뒤에는 사라진다('Undeclared variable `total`.').
  함수 `bump`은 남는다. `cl_vm_reset_pending`은 false다(reset이 아니다).
- t3: 거부는 예외가 아니라 값이다. 스크립트의 `try` · `else |err|`가 `error.Denied`를 받아 처리하고 eval은
  `CL_SUCCESS`다(spec 02의 denied 행).
- t4: `scope` 블록의 두 fiber가 동시에 요청을 걸어 `pending=2`가 된다. 하나를 완료하고 resume하면 남은 것 때문에 다시
  `CL_AWAIT`가 된다.
- t7 ~ t10: 네 층(resolver, `deny_raw_ptrs`, `deny_spawn`, `deny_ffi`)이 모두 validate에서, 곧 실행 전에 거절한다.
  문구가 원인 flag의 이름을 말하므로 모델은 다시 시도하지 않을 근거를 얻는다(`agent-guide.md`의 "Modules" 절이 "다시
  시도하지 말라"를 말한다). t7의 resolver 거부에는 위치가 없다(`has_loc=0`. 등록부 S-10의 한 항목, 0.5.13에서도 그대로).
- t11 ~ t15: 네 한도 모두 VM을 살려 둔다(t14). `cl_vm_reset` 뒤 살아 있는 객체는 0이다.
- t16: timer는 `pending`에 들어가지 않고 `next_timer`로만 보인다. 이 값은 자는 fiber와 능력을 기다리는 fiber가 함께 있을
  때의 것이다. 루트가 직접 `fs.read`를 await하면 그 순간 도는 fiber가 없어 `next_timer`는 -1이다. `cyber.h:550-558`의
  설명과 같고, 이 판의 첫 시도에서 그렇게 나왔다.
- t16b: 스크립트가 만든 `FutureResolver`의 future를 아무도 완료하지 않는 경우다. 태그 0뿐이고 timer도 없으므로 호스트가
  abandon한다.
- t18: 실패한 선언(`Set[Any]`) 뒤의 유효한 입력이 그대로 돈다(N-131이 닫힘). `Set[Any]`는 0.5.13에서 선언 자리의
  오류다(N-132).

#### 5.1.3 시간과 세션 증가(실행 확인)

같은 호스트의 시간 측정(3회)과 `time_first.c`(새 VM 다섯 개의 첫 validate + eval)의 결과다.

```
agent_host:  timing: cl_vm_init 0.05 ~ 0.35 ms, first eval 7.11 ~ 9.20 ms      (머리말: use fs, use time, 함수 하나)
             timing: 200 x (validate + eval) 8.51 ~ 10.17 ms
time_first:  cl_vm_init 0.37 ms, first validate+eval 6.11 ms, memory_used 2167 KiB
             cl_vm_init 0.02 ms, first validate+eval 4.27 ms, memory_used 2167 KiB
             cl_vm_init 0.01 ms, first validate+eval 4.13 ms, memory_used 2167 KiB
             cl_vm_init 0.01 ms, first validate+eval 4.11 ms, memory_used 2167 KiB
             cl_vm_init 0.01 ms, first validate+eval 4.09 ms, memory_used 2167 KiB
```

0.5.10 판의 기록은 macOS에서 `cl_vm_init` 0.04 ms, 첫 validate + eval 3.60 ms, 200쌍 5.52 ms였다(Linux 0.10 ms · 3.98 ms
· 8.24 ms). 기계의 부하가 달라 직접 견줄 수는 없다. 다만 한 쌍의 비용이 28 µs에서 43 ~ 51 µs로 는 방향은 MIR을 거치는
컴파일(3.8절)과 맞는다.

`session_growth.c`는 `persist_main` 세션에서 한 줄 eval을 1,000번 하며 `cl_vm_memory_used`의 증가를 잰다.

```
memory_used after the first eval: 2157 KiB
'y := total + 1' x10: memory_used +118 KiB
'y := total + 1' x100: memory_used +1125 KiB
'y := total + 1' x1000: memory_used +11220 KiB
memory_used after the first eval: 2157 KiB
'total += 1' x10: memory_used +118 KiB
'total += 1' x100: memory_used +1121 KiB
'total += 1' x1000: memory_used +11179 KiB
```

eval당 약 11.2 KiB다. 0.5.10 판은 10.6 ~ 10.9 KiB(x1000에서 +10,895 · +10,912 KiB)였고, `project_memory_limit.md`가
0.4.x에서 잰 값은 9.6 KB(`x := 1`)였다. 릴리스마다 조금씩 는다. 에이전트 세션 한 번이 수백 턴이면 수 MiB이고, 3.4절대로
메모리 한도에서 스크립트의 몫을 갉아먹는다(등록부 S-7, 열림).

#### 5.1.4 세션의 힙 값 전역(실행 확인, N-134 · N-135)

이 판에서 새로 돌린 실험이다. `n134_session.c`는 deny 없이 `persist_main`만 켠 세션에서 전역 변수를 선언하고 다음
eval에서 쓴다.

```
> global names []str = {'alpha-' + str(1), 'beta-' + str(2)}
  code=0
> print(names[0])
```

0.5.13의 `libcyber.a`에서는 둘째 eval에서 호스트 프로세스가 SIGSEGV로 끝난다(종료 139, 출력은 위가 전부). CLI REPL에
같은 두 줄을 넣으면 'Segmentation fault at address 0xaaaaaaaaaaaaaaa6' 뒤 종료 134다(0.5.10 바이너리도 같다). eval이
끝날 때 전역 변수를 소멸하고, 다음 eval이 해제된 리스트를 읽기 때문이다. f3dd45bc(0.5.13 뒤)의 라이브러리에서는 같은
프로그램이 끝까지 돈다.

```
> print(names[0])
  out: alpha-1
  code=0
> names << 'gamma-' + str(3)
  code=0
> print(names)
  out: {'alpha-1', 'beta-2', 'gamma-3'}
  code=0
```

`n135_host.c`는 호스트 모듈 `cap`의 전역 변수 `global names []str = {...}`을 함수 `cap.first()`로 읽는다. 0.5.13에서는
`use cap` 다음 eval의 `print(cap.first())`에서 같은 segfault가 난다. f3dd45bc에서는 읽히고, 세션의 panic 뒤에는 다음처럼
된다.

```
> panic('boom')
  code=3
  summary: panic: boom
> print(cap.first())
  code=3
  summary: panic: Cannot use the global `names`: an earlier panic freed its value. Declare it again, together with the functions that use it.
> use cap
print(cap.first())
  code=3
  summary: panic: Cannot use the global `names`: an earlier panic freed its value. Declare it again, together with the functions that use it.
```

세션이 아닌 VM(`persist_main` 없음)도 같은 자리가 열려 있다. 불러온 모듈의 힙 값 전역 변수는 그 모듈을 올린 eval이
끝나면 소멸한다. 같은 VM의 둘째 eval이 `use`로 다시 닿으면 0.5.13에서 SIGSEGV다. 이것은 등록부 N-135의 0.5.13 쪽
판정이고 재현은 `docs/study/repro/n135_module_global_next_eval_host.c`다. 이 장에서는 다시 돌리지 않고 등록부의 실행
확인을 옮긴다.

판정은 다음과 같다.

- N-134(전역 변수의 소멸 순서와 세션의 전역 변수): 0.5.13에서 열려 있고 0.5.13 뒤 `79662d1f`가 닫았다. 등록부 행은
  증상을 "REPL의 다음 입력이 'Double free'"로 적었는데, 원소가 힙 값인 리스트에서는 panic이 아니라 호스트 segfault다.
- N-135(불러온 모듈의 힙 값 전역 변수는 panic 뒤 `cl_vm_reset` 전까지 쓰지 못한다): N-134의 수정이 남긴 한계라서
  f3dd45bc에서 재현된다. 0.5.13에서는 같은 자리가 더 나쁜 꼴(해제된 메모리 읽기)이다. 문구가 권하는 "Declare it again"은
  호스트 모듈의 전역 변수에는 통하지 않는다. `use`를 다시 해도 초기화하지 않기 때문이다.

에이전트 루프에 주는 뜻은 둘이다.

첫째, 0.5.13 세션에서 `global`에 힙 값을 두는 스크립트는 deny 셋과 무관하게 호스트를 죽일 수 있다. 모델이 "턴 사이에
남길 값"을 최상위 지역 변수 대신 `global`로 쓰면 이 문제에 닿는다. 최상위 지역 변수의 이월(3.2절)에는 이 문제가 없다.
숫자 전역 변수와 리터럴 그대로인 `str` 전역 변수도 0.5.13 REPL에서 문제없이 이어진다(실행 확인).

둘째, 능력 모듈의 소스에 힙 값 전역 변수(캐시 표 등)를 두면 안 된다. tars-agent 저장소에서는 `global`을 쓰는 호스트 모듈
소스를 찾지 못했다(`rg`로 확인, 스파이크의 `fs_src` · `proc_src`는 바인딩과 래퍼뿐이다).

#### 5.1.5 unwind 중의 panic이 VM을 못 쓰게 만든다(실행 확인, N-143)

3.1절의 "실패는 모두 결과"와 3.4절의 "panic 뒤 VM 재사용"은 unwind가 끝까지 간다는 전제에 선다. 이 판의 재검증에서 07장
쪽이 찾은 N-143이 그 전제를 깬다. 아래는 멈춘 fiber를 cancel할 때 그 fiber가 쥔 값의 `@deinit`이 panic하는 프로그램을
내장 VM(`cy.VM`)으로 돌린 것이다(`docs/study/repro/n143_cancel_deinit_panic_host.cy`, 0.5.13 ReleaseSafe CLI).

```
code=4 summary=[panic: deinit

]
thread 75473586 panic: Panic during unwinding. TODO: Abort.
Cannot print stack trace: stack tracing is disabled
```

종료 코드는 134다. 첫 eval의 결과 코드는 `CL_ERROR_PANIC`(3)이 아닌 4(`CL_ERROR_UNKNOWN`, `cyber.h:42-52`)로 나온다.
같은 VM의 다음 eval이 panic하면('panic('second')') 'Panic during unwinding. TODO: Abort.'로 호스트 프로세스가 abort하고,
셋째 eval에는 닿지 못한다. deny 셋으로는 막히지 않는다. `fiber` · `@deinit` · `panic`은 모두 세션 스크립트가 쓸 수 있기
때문이다.

이 결함은 0.5.13 뒤 `c27c6a50`이 고쳤다(0.5.14). 이제 panic의 문구와 trace가 나오고 VM을 이어 쓸 수 있다.

0.5.13을 쓰는 에이전트 호스트의 방어는 "`CL_ERROR_UNKNOWN`을 받으면 그 VM을 다시 쓰지 않고 새로 만든다"이다.
tars-agent의 세션당 프로세스 하나(ADR 0004)는 이런 경로의 피해를 세션 하나로 묶는다.

### 5.2 옛 "규칙 5"류 실험의 재실행

옛 09장 2.5절의 "안전 부분집합" 규칙 13개 중 다수는 런타임 결함 때문에 생긴 임시 규칙이었다. 당시 재현 스크립트를 같은
모양으로 다시 만들어 0.5.13에서 돌렸다(CLI, macOS, 실행 확인). 출력의 경로 접두사는 줄였다. `r2`와 `r6`의 문구는 0.5.13
뒤에 다시 쓴 새 문구로 바꿔 적었다.

| 스크립트 | 0.4.2(옛 장의 기록) | 0.5.13 macOS | 고친 릴리스 |
|---|---|---|---|
| `r1_loc256.cy` 지역 256개 | `0` | `0`(rc=0) | |
| `r1_loc257.cy` 지역 257개 | 'integer does not fit in destination type' 컴파일러 panic(F-08) | 'CompileError: Too many local variables. A function can have at most 256 locals, including hidden temporaries.' rc=1 | 0.4.4 `04096230` |
| `r2_lit70000.cy` 70,000바이트 리터럴 | `4464`(조용한 오답, F-24) | 'CompileError: The string literal is too long. A string literal can have at most 65535 bytes. Split it and join the parts at run time.' rc=1 | 0.4.4 `10f8290b` |
| `r3_cte.cy` `const`의 `+=` | `15`, `5`(조용한 오답, F-20) | `15`, `15` | 0.4.4 `02f39e67` |
| `r4_overload.cy` `show(float)` 뒤 `show(int)` | `float`(F-21) | `int` | 0.4.4 `cf4aa84a` |
| `r5_rawptr.cy` `as[Ptr[int]] 8` 역참조(CLI, deny 없음) | 'Segmentation fault at address 0x8' | 같다(rc=134). 아래 | 임베딩은 0.4.4 `deny_raw_ptrs`(5.1 t8) |
| `r6_bigbody.cy` 12,000줄 `while` 본문 | 런타임 크래시(F-09) | 'CompileError: The function body is too large. A jump can span at most 32767 bytecode slots. Move part of the body into another function.' rc=1 | 0.4.4 |

`r5_rawptr.cy`의 0.5.13 출력(macOS, rc=134):

```
Segmentation fault at address 0x8
Cannot print stack trace: stack tracing is disabled
thread 74616482 panic: integer does not fit in destination type
Cannot print stack trace: stack tracing is disabled
```

Linux(alpine, 정적 musl, 0.5.13)에서는 같은 네 줄에 스레드 번호가 `thread 1`이고 종료 코드가 139다. 이 판에서 다시 돌린
결과다. 0.5.10 판은 이 자리에 134라고 적었는데, 이번 실행과 맞는 것은 등록부 S-3의 "musl 정적 빌드는 139"다.

CLI에는 `deny_raw_ptrs`를 켤 길이 없으므로 이 segfault는 의도된 동작이다(CLI는 신뢰하는 스크립트를 돌린다). 다만
세그폴트 처리기 뒤에 두 번째 panic('integer does not fit in destination type')이 이어지는 것은 처리기 자체의 결함으로
보이고, 0.5.13에서도 그대로다(8.7절, 등록부 S-3).

0.5.10에서 `r6_bigbody.cy`의 진단은 위치를 두 번 찍었다. 둘째는 라벨 없이 `1:1`, 곧 main 블록 전체였다. 0.5.13은 `while`
줄(`3:1`) 하나만 찍는다. 같은 파일을 0.5.10 바이너리로 돌리면 둘째 위치가 다시 나온다. 등록부 S-10의 이 항목은 닫혔다.
`r2_lit70000.cy`도 위치가 하나다. 리스트, 맵, `Set` 리터럴의 65535바이트 한도는 0.5.13에서 없어졌지만(N-127, 큰 리터럴은
힙 `[]T`로) 문자열 리터럴 하나의 한도는 그대로다.

결론: 옛 규칙 3 ~ 8과 11 ~ 13("언젠가 런타임이 고치면 풀릴 임시 규칙") 가운데 스크립트가 스스로 지켜야 하는 것은 남지
않았다. 규칙 4와 8은 풀린 것이 아니라 호스트의 `deny_*`와 resolver가 강제한다. 나머지에서 한계는 사라진 것이 아니라
"조용한 오답이나 호스트 crash"에서 "고치는 법을 말하는 컴파일 오류"로 바뀌었다. 이것이 0.4.x의 전형적인 수정
방식이다(설계 원칙 7: 구멍은 경고 단계 없이 바로 오류).

| 옛 규칙 | 0.5.13 상태 |
|---|---|
| 1 `print`는 함수, 버리는 값은 `_ =` | 유지(언어 규칙) |
| 2 값 타입 위주, `move` · `&` · `^T` 피하기 | 유지(`agent-guide.md` Principles, tars-agent 부분집합). 0.4.17의 last-use move로 `move`를 적을 일이 줄었다 |
| 3 제너레이터 금지(F-01 ~ F-03) | 해제 가능. F-01 · F-02 · F-03 0.4.3 수정 |
| 4 `spawn` · `await` 금지 | 임베딩은 `deny_spawn`으로 강제(0.4.11, 0.5.13의 `s.spawn`도 같은 검사에 걸린다). `await`는 능력 래퍼가 감춘다 |
| 5 지역 256 · 리터럴 65535 · 긴 본문 | 컴파일 오류로 바뀜(위 표). 0.5.11이 식 · 문장 중첩 256단, 소스 16 MiB 같은 나머지 컴파일러 한계도 오류로 바꿨다 |
| 6 오버로드 금지(F-21) | 해제(0.4.4) |
| 7 `const`의 복합 대입(F-20) | 해제(0.4.4) |
| 8 `as[Ptr[T]]` · `use c` · `use os` | `deny_raw_ptrs` · `deny_ffi` · resolver · 기본 로더로 강제 |
| 9 Option은 `if x |v|:`로 | 유지(권고) |
| 10 도구 실패는 값으로 | 유지, 언어 차원에서 `!T`와 `cl_future_complete_error`로 구현됨 |
| 11 trait 시그니처 직접 확인(F-22) | 해제(0.4.4) |
| 12 std 결함 회피 | 해제(F-70 · F-71 · F-72 · F-74는 0.4.4, F-73은 0.4.3 커밋 `db9f636d`에서 재현되지 않음) |
| 13 int64 범위 리터럴(F-76) | 넘는 리터럴은 컴파일 오류(0.4.4 `aeded5b1`) |

### 5.3 모델의 흔한 실수와 진단(실행 확인)

tars-agent 회차에서 되풀이된 실수와 이 장이 더한 몇 가지를 0.5.13 CLI로 다시 돌렸다(macOS, 파일 20개). 표에는 진단의 첫
줄만 싣는다. 그때 0.5.13이 낸 첫 줄은 스무 개 모두 0.5.10의 출력과 글자까지 같았다. 표의 문구는 그 뒤에 다시 쓴 새
문구로 바꿔 적었고, 그래서 `m04` · `m06` · `m14` · `m17` · `m18` · `m20`은 그때의 출력과 다르다. `m11`은 error set
선언(`type FsError error:`와 `case` 줄)을, `m12`는 newtype(`type UserId(int)`)을 쓴다.

| 파일 | 모델이 쓴 꼴 | 진단 첫 줄(새 문구) | 고칠 꼴을 말하는가 |
|---|---|---|---|
| `m01` | `for x in xs:` | 'ParseError: Expected `:` or `|x|:`. A `for` loop is written `for xs |x|:` or `for 0..n |i|:`, not `for x in xs:`.' | 예 |
| `m02` | `elif n == 3:` | 'ParseError: `elif` is not a keyword. Write `else cond:`, not `elif cond:`.' | 예 |
| `m03` | `# count lines` | 'ParseError: A comment starts with `--`, not `#`.' | 예 |
| `m04` | `print(read('a.txt'))`, `read`는 `!str` | 'CompileError: Cannot print `!str`. Unwrap it with `!` first, or handle the error with `!else` or `try`.' | 예 |
| `m05` | `s.length` | 'CompileError: Field `length` does not exist in `str`. Did you mean the method `len()`?' | 예 |
| `m06` | `s.startsWith('he')` | 'CompileError: Cannot find the symbol `startsWith` in `str`. Did you mean `starts_with`?' | 예 |
| `m07` | 루프 안 `total = i`(선언 없음) | 'CompileError: Undeclared variable `total`. To declare a new variable, write `total := ...`.' | 예 |
| `m08` | `s[:3]` | 'ParseError: A slice is written `s[..3]`, `s[2..]` or `s[1..3]`, not `s[:3]`.' | 예 |
| `m09` | `n > 2 ? 1 : 0` | 'ParseError: Expected `else`.' | 아니오 |
| `m10` | `xs = xs.append(1)` | 'CompileError: `append` changes `xs` in place and returns nothing. Write `xs.append(1)` as a statement.' | 예 |
| `m11` | `err == error.NotFoud` | '... is not in the error set `FsError`, so the comparison is always false. Did you mean `error.NotFound`? Its names are `NotFound` and `PermissionDenied`.' | 예 |
| `m12` | `find(OrderId{42})` | 'CompileError: Expected argument `UserId`, found `OrderId`, when calling `fn find(UserId) -> str`.' | 타입은 말한다 |
| `m13` | `_ = xs.remove(0)` | 'CompileError: `remove` changes `xs` in place and returns nothing. Write `xs.remove(0)` as a statement, or `xs.removed(0)` for a new list that leaves `xs` as it was.' | 예(0.4.12에서는 VM 세그폴트였다) |
| `m14` | `let x = 1` | 'ParseError: Cyber has no `let`. Declare a variable with `x := 1`, or `var x int = 1` for a type.' | 예 |
| `m15` | `xs := [1, 2, 3]` | 'ParseError: A list literal uses braces: `{a, b}` or `[]T{a, b}`.' | 예 |
| `m16` | `q: int = 0` | 'ParseError: To declare a typed variable, write `var q int = 0` or `q := int(0)`.' | 예 |
| `m17` | `int` 함수 안의 `int.parse('12')!` | 'CompileError: Expected a `!T` or `error` return type for `!`. The function `f` returns `int`, so `!` cannot pass the error on. Declare it `-> !int`, or handle the error here with `!else` or `try`.' | 예 |
| `m18` | `fn pair() -> (int, int):` | 'ParseError: A return type cannot list several types. Declare a tuple type and return that: `type Pair(a int, b int)`, `fn f() -> Pair:`, `return {1, 2}`.' | 예 |
| `m19` | `total := 1` 뒤 `print(totl)` | 'CompileError: Undeclared variable `totl`.' | 아니오(제안 없음) |
| `m20` | `path.basename(...)` | 'CompileError: Cannot find the symbol `basename` in `path`. Did you mean `base`?' | 예 |

20개 중 18개가 고칠 꼴을 말한다. 말하지 않는 둘(삼항, 지역 변수 이름의 오타)은 3.6.3절의 빈 곳이다. 진단의 구문 구조도
일관된다. 첫 문장은 무엇이 틀렸는지 말하고, 둘째 문장은 Cyber의 꼴을 말하며, 흔히 "not <다른 언어의 꼴>"로 끝난다.
마지막 부분은 사람에게는 군더더기지만 모델에게는 "네가 쓴 것이 다른 언어의 관용구"라는 신호다.

#### 예제로 보기: 초안 넷에서 답까지

위 표는 실수를 하나씩 떼어 보였다. 실제로는 한 스크립트에 여러 실수가 겹치고 고침이 다음 실수를 드러낸다. "가장 많이
나온 단어 둘"을 Python 습관으로 쓴 초안에서 시작해 진단을 따라가 본다.

```cy
-- x09_draft1.cy
text := 'the cat and the hat and the bat'
counts := Map[str, int]{}
for w in text.split(' '):
    if w not in counts:
        counts[w] = 0
    counts[w] += 1
```

```
ParseError: Expected `:` or `|x|:`. A `for` loop is written `for xs |x|:` or `for 0..n |i|:`, not `for x in xs:`.

x09_draft1.cy:4:7:
for w in text.split(' '):
      ^
exit=1
```

문구대로 `for`를 고치고, 다음 줄의 `not in`은 `counts.get`으로 바꾼다. 파서는 첫 오류에서 멈췄으므로 `not in`에 대한
말은 없었다.

```cy
-- x09_draft2.cy
text := 'the cat and the hat and the bat'
counts := Map[str, int]{}
for text.split(' ') |w|:
    counts[w] = counts.get(w) + 1
```

```
CompileError: Cannot find the symbol `+` for `?int`. Unwrap it with `.?` first, or give a default with `?else`.

x09_draft2.cy:5:17:
    counts[w] = counts.get(w) + 1
                ^~~~~~~~~~~~~~~~~
exit=1
```

`get`의 결과는 `?int`다. 문구가 준 두 길 가운데 `?else`를 골라 그대로 끼워 넣는다.

```cy
-- x09_draft3.cy
text := 'the cat and the hat and the bat'
counts := Map[str, int]{}
for text.split(' ') |w|:
    counts[w] = counts.get(w) ?else 0 + 1
print(counts)
```

```
{'hat': 1, 'bat': 1, 'and': 1, 'cat': 1, 'the': 1}
exit=0
```

컴파일도 되고 종료 코드도 0인데 답이 틀렸다. `the`는 3이어야 한다. `?else`는 오른쪽 식 전체를 기본값으로 삼으므로
`counts.get(w) ?else (0 + 1)`로 묶인다. 키가 없으면 1이 되고, 있으면 옛 값 그대로다. 두 분기의 타입이 모두 `int`라
검사할 것이 없다. Python에서 `d.get(w, 0) + 1`을 옮기면 자연스럽게 나오는 꼴이고, 이 네 초안 가운데 유일하게 출력을
읽어야만 알 수 있는 실수다. 진단을 충실히 따른 결과라는 점도 눈여겨볼 만하다. 컴파일러는 이 오류가 `+`의 왼쪽에서 났음을
알므로 "`(x ?else 0) + 1`처럼 괄호로 묶는다"까지 말할 여지가 있었다. 0.5.15가 제안을 '... or give a default in
parentheses: `(x ?else y)`.'로 바꿨다. 둘째 초안의 출력에 보인 제안은 그 전의 것이다.

```cy
-- x09_draft4.cy
text := 'the cat and the hat and the bat'
counts := Map[str, int]{}
for text.split(' ') |w|:
    counts[w] = (counts.get(w) ?else 0) + 1
names := counts.keys()
names.sort(|a, b| counts[a] > counts[b])
print(names[..2])
```

```
CompileError: A lambda captures a copy of a local, but `counts` of the type `Map[str, int]` cannot be copied (`NoCopy`). Declare it with `^T`, or borrow it before the lambda (`b := &counts`) and use `b` in the lambda.

x09_draft4.cy:7:19:
names.sort(|a, b| counts[a] > counts[b])
                  ^~~~~~
exit=1
```

괄호를 넣고 정렬을 더하면 이번에는 lambda의 캡처에서 걸린다. `Map`은 `NoCopy`라 복사해서 캡처할 수 없다. 문구는 lambda
앞에서 먼저 빌려 두는 방법까지 적는다. Python의 클로저는 바깥 변수를 참조로 잡으므로 이 구분이 없다.

```cy
-- x09_final.cy
text := 'the cat and the hat and the bat'
counts := Map[str, int]{}
for text.split(' ') |w|:
    counts.get_or_put(w, 0).* += 1
c := &counts
names := counts.keys()
names.sort(|a, b| c[a] > c[b] or (c[a] == c[b] and a < b))
for names[..2] |n|:
    print('%{counts[n]} %{n}')
```

```
3 the
2 and
exit=0
```

두 가지를 더 고쳤다. 첫째, `get_or_put(w, 0).* += 1`은 이미 있는 키를 한 번만 찾고(`get` 뒤 대입은 두 번) `?else`의
우선순위 문제도 없앤다. 둘째, 비교 함수의 둘째 조건은 동점(`and`가 2이고 나머지는 1)의 순서를 정한다. `keys()`는 해시
순서라, 이 조건이 없으면 동점의 순서는 해시가 정한 채로 남는다. 같은 입력의 출력이 턴마다 같아야 하는 스크립트에서는 이
조건을 빼지 않는다(8.6절).

| 초안 | 막은 단계 | 문구가 고칠 꼴을 말했나 |
|---|---|---|
| 1 `for w in ...` | parser | 예 |
| 2 `?int + 1` | sema | 예. 그러나 그대로 따르면 초안 3이 된다(0.5.15가 제안을 고침) |
| 3 `?else 0 + 1` | 없음 | 해당 없음 |
| 4 `Map` 캡처 | sema | 예 |

#### 예제로 보기: 셸 파이프라인을 옮길 때

셸에서 옮겨 오는 스크립트는 문자열 분해와 종료 코드에서 뜻이 바뀐다. 먼저 셸 쪽이다.

```sh
# x09_pipe.sh
dir=$(mktemp -d); cd "$dir"
printf 'x\ny\n' > a.txt; printf 'x\ny\n' > 'b c.txt'
for f in $(ls); do wc -l $f; done 2>&1
false | sort; echo "code $?"
```

```
2 a.txt
wc: b: No such file or directory
wc: c.txt: No such file or directory
code 0
exit=0
```

이름에 공백이 든 `b c.txt`가 두 인자로 갈라졌고, `false | sort`의 실패는 마지막 단계의 종료 코드 0에 가려졌다. 고치는
법은 알려져 있다(`"$f"`, bash의 `set -o pipefail`). 문제는 둘 다 기본값이 아니라는 것이다.

```cy
-- x09_pipe.cy
use os
use path

dir := os.make_temp_dir('x09-')!
for {'a.txt', 'b c.txt', '$(id).txt'} |name|:
    os.write_file(path.join(dir, name), 'x\ny\n')!

-- Each argument is one string, so a space or `$(...)` in a name has no meaning.
for os.read_dir(dir)! |e|:
    n := os.cmd({'wc', '-l', e.name}).dir(dir).read()!
    print(n.trim())

-- `sort | uniq -c | sort -rn` without a shell.
words := 'b\na\nb\nc\nb\na\n'
top := os.cmd({'sort'}).stdin(words).pipe(os.cmd({'uniq', '-c'})).pipe(os.cmd({'sort', '-rn'})).read()!
print(top.lines()[0].trim())

-- A failed exit is an error value, also in the middle of a pipe. `run_status` gives the code instead.
try:
    print(os.cmd({'false'}).pipe(os.cmd({'sort'})).read()!)
else |err|:
    print(err)
print(os.cmd({'false'}).run_status()!.code)
os.remove_dir_all(dir)!
```

```
2 $(id).txt
2 a.txt
2 b c.txt
3 b
error.ExitStatus
1
exit=0
```

`os.cmd`는 인자 목록을 받고 셸을 띄우지 않는다. 그래서 공백이나 `$(id)`가 든 이름이 그대로 인자 하나이고, 모델이 만든
문자열이 명령으로 해석되는 길이 없다. 파이프의 어느 단계든 0이 아닌 코드로 끝나면 `read()`가 `error.ExitStatus`를
돌려준다. `pipefail`이 기본값인 셈이고, 결과가 `!str`이라 무시할 수도 없다. 0이 아닌 코드가 정상인 명령(`grep`,
`diff`)에는 `run_status()`를 쓴다.

대가는 길이다. `sort | uniq -c | sort -rn`이 `.pipe(os.cmd({...}))` 두 번이 된다. 짧은 파이프라면 `os.cmd`로 옮기기보다
앞 예제처럼 `Map`으로 세는 편이 프로세스 셋을 아끼고 오류 자리도 하나로 줄인다.

### 5.4 측정 요약

| 측정 | 0.5.13(macOS) | 0.5.10 판의 기록(macOS) | 달라진 것 |
|---|---|---|---|
| CLI 예제 `r1` ~ `r6`, `m01` ~ `m20` | 27개 모두 진단 첫 줄 · 종료 코드가 0.5.10 판과 같음 | 같음 | `r2` · `r6`의 둘째 위치가 없어짐, `r5`의 스레드 번호 |
| C 호스트 | 22턴. 0.5.10 판의 17턴은 출력 줄과 결과 코드가 같음 | 17턴 | 머리말 뒤 메모리(머리말이 다름), t9 · t10의 `len`, 타이머 ns, 경과 ms |
| 세션 증가 x1000 | +11,220 / +11,179 KiB | +10,895 / +10,912 KiB | eval당 약 0.3 KiB 늘었다 |
| 세션 전역(5.1.4절) | 호스트 segfault | 돌리지 않았다. 0.5.10 CLI REPL은 이번에 돌려 같은 segfault를 봤다 | 0.5.13 뒤 고침 |

첫 행의 비교는 그때 두 버전이 실제로 낸 출력끼리 한 것이다. 5.2절과 5.3절의 표에 적은 문구는 그 뒤에 새 문구로 바꾼
것이라 두 버전의 출력과 다를 수 있다. 둘째 행도 그때의 출력 줄끼리 견준 것이다.

Linux는 `r5_rawptr.cy`만 다시 돌렸다(종료 139). 0.5.10 판은 CLI 예제 28개와 C 호스트가 Linux(alpine, musl)에서 같은
출력이었다고 적었다. 이 판에서는 그것을 다시 확인하지 않았다. hyperfine과 호스트 시간 측정은 다른 작업이 돌던 부하(load
average 20 ~ 100) 아래서 했으므로 절대값보다 자릿수만 본다.

---

## 6. 0.4.2 → 0.5.13: 무엇이 왜 바뀌었나

| 릴리스 | 바뀐 것 | 왜(근거) |
|---|---|---|
| 0.4.3 ~ 0.4.4 | generator 프레임 보존(F-01 ~ F-03), 컴파일러 한계를 사용자 오류로(F-08 · F-09 · F-24), cte 복합 대입(F-20), 오버로드(F-21), trait 검사(F-22), `deny_raw_ptrs`(F-06), 스택 한도(F-40), main이 아닌 스레드의 await(F-07), 첫 eval 실패(F-04), `cl_vm_validate`가 세션 유지(F-05) | 호스트를 죽이는 길과 조용한 오답을 닫는다. 옛 09장 로드맵 1 · 2단계 |
| 0.4.5 | 메모리 한도 · C용 메모리 함수(F-41), 할당 실패의 정의된 동작, 오류 요약의 색 제거 · 구조화된 위치(F-52) | 요약은 데이터다(`project_compile_error_report.md`). LLM 프롬프트에 이스케이프 코드가 섞였다 |
| 0.4.8 | `CL_AWAIT` · `cl_vm_resume` · 호스트 Future C API | 승인 대기를 VM 밖으로(tars-agent ADR 0011). 옛 09장의 "길 2" |
| 0.4.9 | `scope |s|:` structured concurrency | 여러 능력 호출의 합류 · 취소(07장) |
| 0.4.10 | 오류 복구(`cl_vm_set_error_recovery`) | 오류를 모아 받는다. tars-agent는 켤지를 평가로 정한다 |
| 0.4.11 | 흔한 실수 문구 묶음, `deny_spawn`, `cl_vm_reset_pending`, `build.zig.zon` 의존 | tars-agent M0 스파이크 |
| 0.4.12 ~ 0.4.14 | 표준 모듈 `json` · `toon` · `regex` · `peg` · `time`, `cyber doc --for-agents`(0.4.13), resolver 허용 표, 패키지의 `api.json` | 모델이 쓸 순수 계산 모듈. 안내의 정본을 Cyber가 버전과 함께 내보낸다(`project_cli_doc.md`, tars-agent ADR 0022) |
| 0.4.15 | 길이를 바꾸는 `Slice` 메서드가 제자리 | 모델의 Python list 기대에 맞춘다 |
| 0.4.16 ~ 0.4.18 | `CLReport`의 fix, 문구 셋 · 넷, last-use move, 세션 세그폴트 | CodeAct 비교 회차의 요청 |
| 0.4.21 | `cl_thread_interrupted`, `cl_vm_add_cleanup` | 막히는 호스트 함수의 협조적 취소, 스윕되는 값의 호스트 자원 정리 |
| 0.4.23 | `deny_ffi` | 표준 모듈이 아닌 chunk의 `#[extern]` · `use c` · 중첩 `cy.VM`(`project_deny_ffi.md`) |
| 0.5.4 · 0.5.5 | newtype, typed error set | 설계 원칙 6: 조용히 틀리는 코드를 컴파일 오류로 |
| 0.5.10 | lazy function bodies, `cl_mod_lazy_bodies`, timer와 `cl_vm_next_timer`, `Scope.timeout`, `retry` 모듈 | 시작 비용을 0.4.3 수준으로. 능력 호출 묶음에 시한을 거는 꼴 |
| 0.5.11 | 기본 로더의 새 표준 모듈 아홉(`encoding` `hash` `url` `glob` `term` `toml` `csv` `binary` `compress`), `cl_vm_wait` · `cl_mod_std`, fiber 안의 소켓 · `http` · 명령 대기가 fiber만 멈춤, 컴파일러 한계와 컴파일 타임 평가 예산을 넘으면 오류(O-17 · O-19 · O-20), `meta.load`의 범위 제한과 `deny_ffi`(O-14), 함수 값으로 부른 `#[bind]`의 error set 검사(O-15), spawn 스레드가 힙 값 전역 변수에 닿으면 panic(O-1 · O-2), extern 바인딩의 지연과 트램펄린 | 0.5.10 판의 이 자료(10장)가 찾은 호스트 안전 항목을 닫는다. 모듈 허용 표를 쓰는 호스트는 새 이름을 표에 더해야 한다. validate가 끝나는 시간에 상한이 생겼다 |
| 0.5.12 | 바이트코드를 MIR(중간 IR)을 거쳐 생성 | 핫 루프 속도. `cyber.h`는 그대로이고 컴파일이 조금 느려졌다(3.8절). 04장 |
| 0.5.13 | `s.spawn`(scope 스레드), `cl_thread_add_cleanup`, 세션에서 실패한 템플릿 확장의 뒤처리(N-131), `Dyn[T]` · `Any` · trait을 값 자리에 쓰면 선언에서 오류(N-101 · N-102 · N-132), 클로저 타입 오류의 힌트, borrow 검사의 남은 구멍을 닫음, 트리 코드 생성 경로 삭제(`-Dmir` 없음) | 세션이 한 번의 실패한 입력 뒤에도 이어진다. 컴파일러 panic이던 선언을 문구 있는 오류로(설계 원칙 5 · 7) |
| 0.5.13 뒤(`79662d1f` · `f3dd45bc`, 0.5.14에 실림) | 세션의 힙 값 전역 변수가 세션 끝까지 삶, 전역 변수의 역순 소멸(N-134), 순환 panic 전에 spawn 스레드를 멈춤(N-124) | 5.1.4절. 0.5.13에서는 열려 있다 |

옛 09장의 판단 셋을 다시 본다.

- "프로세스 격리가 사실상 필수"(옛 2.4절): 그 근거였던 호스트 crash 경로(F-03 · F-04 · F-06 · F-07 · F-08 · F-09 ·
  F-40)는 모두 닫혔다. 그러나 증명된 안전은 아니다. 0.4.12의 `_ = out.remove(...)`는 컴파일을 통과하고 VM을
  죽였다(tars-agent 5절). 0.4.16과 0.4.17에서는 실패한 특수화 뒤 `cl_vm_validate`가 세그폴트였다(0.4.18 수정). 둘 다 이
  장의 "닫힌 목록" 밖에서 나왔다. tars-agent는 세션당 프로세스 하나로 같은 효과를 얻고, 죽는 비율을 재서 실행 분리를
  정하기로 했다(spec 01 열린 것 1). 지금의 판단은 "필수"가 아니라 "세션 단위 프로세스 경계를 두고, 그 안에서는 VM
  재사용"이다.
- "길 1(동기 호스트 함수)로 시작하고 모자란 증거가 쌓이면 길 2"(옛 2.3절): 반대로 갔다. 길 2를 먼저 구현했고
  tars-agent는 길 1을 버렸다. 이유는 증거가 아니라 제어 방향이었다(3.5절 표).
- "안전 부분집합 규칙"(옛 2.5절): 임시 규칙은 사라졌고, 항구적 규칙은 Cyber 쪽 `docs/agent-guide.md`가 맡는다. 안내의
  예제는 cli-test가 모두 실행한다. 안내의 크기는 0.5.10 판에서 23,643바이트였고 0.5.13에서
  30,226바이트다(`cyber doc --for-agents`의 출력은 31,816바이트). 석 릴리스 사이에 약 28% 는 것은 1.1절의 "CodeAct의
  고정비"가 언어의 표면과 함께 자란다는 뜻이다. tars-agent는 안내에 무엇을 더할지를 크기 목표와 함께 정하기로
  했다(`docs/TODO.md` 59행).

---

## 7. 로드맵(0.5.13 기준의 현재 계획)

옛 09장의 단계별 흡수 로드맵(0 ~ 7단계)은 0.4.x 동안 대부분 끝났다. 지금의 계획은 세 출처에 흩어져 있다.

- 매뉴얼의 Planned 표시(`project_planned_features.md`)
- `HANDOFF.md`(2026-12-22)의 다음 할 일과 사용자 결정 대기
- tars-agent `docs/TODO.md`의 cyber 쪽 줄기(C)

이 가운데 에이전트 루프에 닿는 것만 모은다.

### 7.0 0.5.10 판의 로드맵에서 이뤄진 것

| 0.5.10 판의 항목 | 0.5.13 상태 |
|---|---|
| 시작 비용 후보 `initBindLib`의 TinyCC(실행마다 약 1.1 ms) | 0.5.11에서 끝남. 표준 모듈의 extern은 처음 부를 때 묶고 흔한 서명은 내장 트램펄린으로 부른다 |
| 진단: 'The function body is too large.' 류의 둘째 위치 | 0.5.13에서 위치가 하나(5.2절, 실행 확인) |
| 10장의 호스트 안전 항목(`meta.load`, 함수 값 `#[bind]`의 error set, spawn과 전역, cte 예산) | 0.5.11에서 닫힘(6절) |
| 코드 생성의 상수 배 비효율(04장) | 0.5.12의 MIR이 레지스터를 lifetime에 따라 배정하고 복사를 합친다. 트리 경로는 0.5.13에서 삭제 |
| 스레드를 구조화하는 수단 | 0.5.13의 `s.spawn`. 세션은 `deny_spawn`이라 직접 쓰지는 않는다 |
| Networking 예제 범주 | 끝남(`HANDOFF.md`). 다음 범주(Text 또는 Data)는 사용자 결정 대기 |

### 7.1 언어(남기는 Planned)

| 항목 | 상태(0.5.13) | 에이전트 루프와의 관계 |
|---|---|---|
| Optional chaining `a?.b?.c` | 구현됨(0.5.3, `project_optional_chaining.md`. `a?.b` 실행 확인). 0.5.10 판이 Planned로 적은 것은 틀렸다 | JSON 같은 중첩 데이터. 모델이 Python의 `.get()` 사슬 대신 쓸 꼴 |
| Named parameters · arguments | 2026-12-31에 계획에서 뺐다(옵션 struct 관용구, `project_planned_features.md`) | 인자가 많은 능력 호출의 가독성. tars-agent spec 03의 "생략할 수 있는 인자의 모양"과 이어진다 |
| 더 많은 `Sendable` 타입 | 거의 구현(0.5.9: slice · 레코드, 0.5.11: `Map`, 미릴리스: `Array` · `Heap` · `^T` · `^Dyn[T]` · 클로저). 참조를 담은 `[N]T`가 Planned | 세션은 `deny_spawn`이라 직접 관계는 약하다 |
| Destructure import `use { cos, pi } from 'math'` | Planned | `from` 문맥 키워드 결정이 남음 |
| effect R 채널(context) | 설계 문서 없음. 지금은 서비스 trait + `Env` struct 관용구(A안), `HANDOFF.md` 사용자 결정 대기 | 8.2절. "이 스크립트가 쓸 수 있는 능력"을 타입에 싣는 방향 |
| numpy 같은 배열 모듈 | 언어 준비만 끝남(2026-12-21). 용도 · 차원 · 이름은 0.6 이후로 미룸 | 데이터 과제의 계산 표면 |

빼기로 한 것 가운데 둘이 이 장과 관계있다. "Sandbox 모드(전역 · 수동 메모리를 막는 언어 모드)"는 언어 모드가 아니라
호스트 임베딩 옵션(`deny_*`, 허용 표, 한도)으로 대신하기로 했다(사용자 결정 2026-11-24). `error` payload도 뺐다. 실패의
내용은 struct나 choice를 돌려주거나 `Diag`를 채워서 전한다. 그래서 능력이 실패 내용을 모델에게 주려면 오류 이름 외의
채널(결과 struct, 출력)이 필요하다.

### 7.2 런타임 · 임베딩

| 항목 | 출처 | 메모 |
|---|---|---|
| `os`를 호스트 콜백으로(방향 D) | tars-agent ADR 0026, TODO C3 | 모델은 익숙한 `os.*`를 쓰고 호출은 게이트를 지난다. `exit` · `chdir`처럼 호스트가 받으면 안 되는 함수를 떼어 내는 것이 설계 과제. 0.5.11부터는 `hash` · `glob` · `term`이 `os`에 기대므로 `os`를 공급하면 이 셋이 함께 열린다(3.3절) |
| 능력 결과를 닫힌 error set으로 | tars-agent TODO 63행, `HANDOFF.md` 사용자 결정 대기 | 바인딩 `Future[E!T]`와 래퍼를 같은 집합으로. 이름은 `os.Error` 어휘에 맞춤. `cl_future_complete_error`는 집합 밖 이름이면 false(0.5.7), 함수 값으로 불러도 검사한다(0.5.11) |
| 새 표준 모듈을 세션 허용 표에 열지 | tars-agent TODO 58행 | 순수 계산이라 후보인 것: `csv` · `toml` · `encoding` · `url` · `binary` · `compress`. `retry`는 대기가 `time.sleep`이라 fiber 밖에서는 세션 VM 스레드를 막는다 |
| 세션의 힙 값 전역 | N-134(0.5.13 뒤 고침), N-135(열림) | 5.1.4절. 0.5.13 기준 호스트는 스크립트의 `global`을 안내에서 막거나 다음 릴리스를 기다린다. 그 뒤에도 panic 뒤의 모듈 전역 변수는 `cl_vm_reset`까지 못 쓴다 |
| 세션 청크 회수 | `project_memory_limit.md`, S-7 | eval당 약 11 KiB(5.1.3절). 도달성 분석이 필요 |
| 백엔드 서버(세 번째 용도) | `project_backend_server.md`, `HANDOFF.md` 사용자 결정 대기 | 시작 시점, `http` 서버 모듈 위치, netpoller 시기. 에이전트 루프와는 `cl_vm_wait` · fiber 대기의 호스트 계약을 나눠 쓴다 |
| `s.spawn`의 남은 한계 | `project_scope_spawn.md` N-122 절 | 대기 없이 `resume`만 도는 수동 fiber 안의 scope는 취소 뒤에도 블록 뒤 코드가 돈다. `deny_spawn` 세션에는 닿지 않는다 |
| 시작 비용 남은 후보 | `project_startup_compile_cost.md`, `HANDOFF.md` | core · std 파싱 캐시, `semaCancelPad` · `ct_inline.evalStmts`. MIR 2단계 잔여의 컴파일 시간(`setSiteLayout` · `Type.size` · 합치기) |
| 바이트코드 캐시 | F-54(열림, 낮음) | 호스트 함수 주소가 바이트코드에 박혀 직렬화가 어렵다. lazy bodies 다음 단계 후보 |
| CI macOS x64 Debug 시험의 간헐적 멈춤 | `HANDOFF.md` | 0.5.9 · 0.5.13 릴리스 run에서 30분 넘게. 멈춘 시험 이름을 모른다. 릴리스 판정의 신뢰도에 닿는다 |

### 7.3 진단

| 항목 | 출처 | 메모 |
|---|---|---|
| 삼항 · 지역 이름 오타 | 이 장의 5.3절 | 고칠 꼴이 없는 둘. 0.5.13에서도 그대로 |
| 'This needs exclusive access to `self`, but another borrow of it is alive.' | tars-agent TODO 39행 | 고치는 법을 말하지 않는다. 다음 회차에 나오면 요청 |
| `main`이 돌려준 오류의 trace 위치 | 등록부 O-12, `HANDOFF.md` 사용자 결정 대기 | `fn main() -> !void` 안의 `!`가 실패하면 trace가 그 줄이 아니라 `main` 선언 줄(`5:1`)을 가리킨다(실행 확인, 8.7절) |
| 오류 모아 받기 · 힌트를 모델에게 넘길지 | tars-agent spec 02 열린 것 1 | 켠 회차와 끈 회차를 같은 과제로 비교해 정하기로 함 |

### 7.4 평가

tars-agent의 평가(과제 20개 × 3회, CodeAct 대 direct)가 이 로드맵 전체의 판정자다. 평가가 돌기 전까지 3.7절의 숫자는
과제 셋에서 얻은 감이다. CodeAct 비교의 최신 회차는 여전히 0.4.18이고, 0.5.13으로 다시 돌릴지는 제공자 비용 때문에 결정
대기다(tars-agent TODO 60행). 그래서 0.5.x의 언어 변경(error set, newtype, borrow 검사 확대, `|&&x|`)이 모델의 오류 수를
어느 쪽으로 움직였는지는 아직 재지 못했다.

---

## 8. 열린 문제 · 건전성 구멍 · 연구 과제

### 8.1 격리 강도

같은 주소 공간의 언어 수준 제한은 전체가 컴파일러, VM, 표준 모듈의 메모리 안전 버그 하나에 달려 있다. 0.4.x의 수정
이력(5.2절)이 보여 주듯 "닫힌 목록"은 계속 길어졌고, 그 목록 밖에서 새 경로가 나왔다. Luau 문서도 같은 한계를
인정하고("형식적으로 증명되지 않았다") 신뢰하지 않는 코드를 다른 VM에 올리라고 한다.

연구 질문은 둘이다. (a) 세션당 프로세스 경계 위에, 스크립트가 만들 수 있는 값의 범위를 좁혀 VM 버그의 도달 가능성을
줄이는 방법(예: `deny_*`처럼 타입 수준 금지를 더 넓히기)이 측정 가능한 이득인가. (b) 생성적 테스트(무작위 프로그램 +
ASan 빌드 VM)로 "모델이 쓸 법한 코드" 분포에서 crash를 찾을 수 있는가. 08장의 테스트 불변식(refcount 합 0) 다음 단계와
같은 질문이다.

### 8.2 deny-list의 완전성과 capability

`deny_*`는 deny-list이고 허용 표는 호스트가 따로 유지한다. 그래서 새 std 모듈마다(0.5.10의 `retry`, 0.5.11의 아홉)
호스트가 결정을 해야 한다. 새 효과가 생기면 기존 flag 가운데 하나에 얹는 식이라 flag의 이름과 막는 것의 대응도
느슨해진다(10장의 계통 N). `deny_ffi`가 0.5.11에서 `meta.load`까지 맡게 된 것이 그 예다.

object-capability식 설계라면 스크립트는 받은 값(능력 객체)으로만 세계에 닿고, 모듈 표는 필요 없다. Cyber의 R
채널(effect의 context) 구상과 합치면, "이 스크립트가 쓸 수 있는 능력"을 함수 시그니처의 요구로 적고 호스트가 Layer로
공급하는 설계가 가능하다(`project_error_sets.md` "계기", `HANDOFF.md`의 R 채널 항목). 지금은 서비스 trait + `Env` struct
관용구(A안)다. 연구 질문: 암시적 context 파라미터(B안)가 error set의 합과 다형성 규칙을 재사용하는 방향일 때, 모델이
쓰는 코드의 표기 비용(설계 원칙 6)은 얼마인가.

### 8.3 세션의 숨은 상태와 메모리

`persist_main`은 Jupyter의 "실행 순서가 어긋난 숨은 상태" 문제를 정적 타입 VM에서 다시 만든다. 다른 점은 panic이 지역
변수를 모두 지운다는 것이다(상태가 사라지는 쪽으로 실패한다). 연구 질문은 셋이다.

- (a) 재선언. 이월된 지역 변수의 타입이 바뀌는 재선언(새 선언이 이긴다)이 앞 eval의 함수가 쥔 값과 어떻게
  상호작용하는가. 앞 청크의 함수가 옛 타입의 전역 변수를 읽는 경우가 있는가(이 장에서 확인하지 않음).
- (b) 청크 회수. 어떤 청크가 도달 가능한지(남은 값의 타입 · 함수 포인터 · stack trace의 디버그 표)를 정하는 분석은 GC의
  root 계산과 같은 구조다. 세션 eval마다 11 KiB는 수백 턴에서 무시할 수 있지만 장기 세션 데몬(tars-agent의 agentd)에서는
  아니다.
- (c) 세션의 전역 변수. 0.5.13에서 힙 값 `global`은 둘째 eval에서 해제된 메모리를 읽는다(5.1.4절, N-134). 고친 뒤에도
  panic이 힙을 비우면 모듈의 전역 변수는 초기화 표시(`rt_inited`)만 남은 채 값이 없다(N-135). "panic은 힙을 통째로
  비운다"는 싼 복구 방식과 "전역은 eval을 넘어 산다"가 부딪히는 자리다. 최상위 지역 변수는 이월 기록을 지우는 것으로
  풀었지만, 전역 변수에는 "다시 초기화"라는 답이 아직 없다.

### 8.4 모델의 학습 비용을 무엇으로 재는가

tars-agent의 지표는 첫 시도 validate 통과율, 과제당 컴파일 오류, 스텝 수, 입력 토큰이다. 3.7절의 표가 보여 주듯 회차의
흔들림이 문구 개선의 효과보다 크다. 연구 질문은 둘이다.

- (a) 언어 변경(예: 제자리 `append`)과 문구 변경(예: `for x in xs` 안내)의 효과를 가르는 실험 설계는 무엇인가. 같은
  과제를 고정 시드 · temperature 0으로 여러 번 돌려도 제공자 쪽 비결정성이 남는다.
- (b) "언어를 모델의 기대에 맞춘다"와 "문구로 가르친다" 사이에서 고르는 기준은 무엇인가. 후보는 실수의 빈도 × 수정 왕복
  비용을 언어 변경의 의미론적 비용(일관성, 기존 코드 깨짐)과 견주는 것이다. 지금은 사례마다 판단한다.

### 8.5 정적 타입의 순이익

정적 검사는 조용히 틀리는 코드를 막지만(3.7절), 작은 모델은 과제당 2 ~ 3번 검사에 걸린다. 모든 오류가 그 과제 안에서
고쳐졌다는 관찰은 "검사가 모델을 막지 않고 늦출 뿐"임을 시사한다. 그러나 검사가 막은 조용한 오답(동적 언어라면 통과했을
버그)의 수는 재지 않았다. 연구 질문: direct 모드와 Python CodeAct를 대조군으로 두고, Cyber CodeAct의 "컴파일 오류로 잡힌
결함 중 동적 언어였다면 틀린 결과로 끝났을 것"의 비율을 잴 수 있는가.

### 8.6 재현성

같은 스크립트의 fuel 소비와 출력이 버전 사이에 안정적이어야 하는가. 출력 쪽에서 `random`의 같은 시드 수열은 매뉴얼의
약속이다(알고리즘을 바꾸면 릴리스 노트 호환성 절에 적는다). fuel 소비는 바이트코드 모양에 묶여 있다. lazy bodies는
컴파일 결과를 바꾸지 않지만 0.5.12의 MIR은 그 모양을 바꿨다. fuel이 세는 것은 역방향 점프와 호출이므로, 인라인
정책(`src/inline_policy.zig`)이 달라지면 같은 스크립트의 fuel 소비가 달라질 수 있다. 이것은 코드 판독에서 온 추론이고,
0.5.10과 0.5.13의 소비량을 견줘 재지는 않았다.

세션 재생(옛 장의 event sourcing)을 버린 지금은 약한 요구이지만, 평가의 재현성에는 닿는다. `time` 모듈은 능력을 거치지
않고 시계를 읽으므로(tars-agent ADR 0024) 세션 기록만으로는 재현되지 않는다. Starlark가 언어 의미로 보장하는 것을
Cyber는 호스트 정책으로 일부만 얻는다.

### 8.7 이 장에서 찾은 결함 후보와 0.5.13 판정

| 항목 | 0.5.13 | 확인 |
|---|---|---|
| CLI에서 raw pointer 역참조의 세그폴트 처리 뒤 'panic: integer does not fit in destination type'이 이어진다. 처리기 안의 2차 panic으로 보인다(등록부 S-3) | 열림. macOS rc=134, Linux musl rc=139 | 실행 확인(5.2절). 원인은 확인하지 않았다 |
| 코드 생성 단계 오류('The function body is too large.')가 라벨 없는 둘째 위치(`1:1`)를 찍는다(S-10의 한 항목) | 닫힘. 위치가 하나다. 고친 커밋은 찾지 않았다 | 실행 확인(0.5.10 바이너리는 둘째 위치가 나옴) |
| 지역 이름 오타에 제안 없음, 삼항에 'Expected `else`.'만(S-10) | 열림 | 실행 확인(`m19` · `m09`) |
| resolver 거부 · 없는 모듈 오류에 위치가 없다(S-10) | 열림. `CLCompileError.has_loc`이 false(t7), CLI의 `use nosuch`는 'The path `...` does not exist.' 뒤 `in <파일>`뿐 | 실행 확인 |
| 문장과 같은 깊이의 `.name` 줄에 'Cannot resolve `.upper` here. The expected type is unknown, or it has no such member.'만 나온다. `print(type.of(x))`는 'A compile-time value of the type `type` cannot be expanded here.'(S-10) | 열림 | 실행 확인(`s10_chain.cy` · `s10_typeof.cy`) |
| `main`이 돌려준 오류의 trace가 `main` 선언 줄을 가리킨다(O-12). `fn main() -> !void` 안의 `load('')!`가 실패하면 `5:1 main`, 같은 식을 최상위에 쓰면 `4:6` | 열림 | 실행 확인(`o12.cy` · `o12b.cy`) |
| `persist_main` 세션이 eval마다 약 11.2 KiB씩 는다(S-7) | 열림(0.5.10 판 10.6 ~ 10.9 KiB) | 실행 확인(5.1.3절) |
| 세션의 힙 값 전역이 둘째 eval에서 해제된 메모리를 읽는다(N-134의 세션 쪽) | 열림, 0.5.13 뒤 고침(`79662d1f`). 등록부 행의 증상 'Double free'는 리스트 원소가 힙 값이면 호스트 segfault다 | 실행 확인(5.1.4절, f3dd45bc 라이브러리와 비교) |
| 불러온 모듈의 힙 값 전역(N-135) | 0.5.13에서는 해제된 메모리 읽기(세션은 둘째 eval, 세션 아닌 VM도 둘째 eval). f3dd45bc에서는 panic 뒤 'Cannot use the global `names`: an earlier panic freed its value. ...' | 실행 확인(5.1.4절) |
| 멈춤 중 호스트의 중단 요청 유실(N-139) | 열림. `VM.stopSpawnedThreads`(`src/vm.zig:611-618`)가 interrupt 플래그를 2로 바꿨다가 값을 보지 않고 0으로 되돌린다. 그 사이의 `cl_vm_interrupt`가 지워진다 | 코드 판독. 경쟁이라 재현을 만들지 못했다 |
| 세션에서 실패한 템플릿 확장이 다음 입력을 실패시킴(N-131) | 닫힘 | 실행 확인(t18), 회귀 시험 확인(`src/test/modules/cy_session_failed_template.cy`, `behavior_test.zig:1101`에 등록) |
| unwind 중의 panic(N-143) | 열림, 0.5.13 뒤 고침(`c27c6a50`) | 실행 확인(5.1.5절) |
| 라이브러리 기본 로더의 `hash` · `glob` · `term`이 `use os`에서 실패(N-145) | 열림 | 실행 확인(`host/modprobe.c`) |

문서 불일치. 0.5.10 판은 `project_embedding_agent_loop.md`와 `project_tars_agent_runtime_review.md`가 기본 로더의 모듈을
열넷으로 적었다고 했다. adade453의 두 문서에서는 그 수를 `rg`로 찾지 못했다(고쳐졌거나 표현이 바뀌었다). 실제 수는
스물넷이고(`src/compiler.zig:2500-2525`) tars-agent spec 08도 스물넷으로 맞춰져 있다.

---

## 9. 이해도 확인 Q&A

### Q1. CodeAct에서 "거부 후 재시도"(능력이 `error.NeedsApproval`을 돌려주고 모델이 다시 부르게 하기)는 JSON 도구 호출에서는 자연스러운데, 왜 Cyber 설계에서는 버려졌나?

A: JSON 도구 호출은 행동 하나가 도구 호출 하나라 거부된 행동은 부작용이 없다. 코드 행동은 한 스크립트 안에 여러 능력
호출이 있고, 거부 지점 앞의 호출은 이미 부작용을 냈을 수 있다. 다시 쓴 스크립트가 처음과 같다는 보장도 없어 앞부분이 두
번 실행될 수 있다. 승인마다 모델 왕복과 토큰도 든다. 그래서 승인은 호출 지점에서, 실제 인자로, 실행을 멈춘 채 받아야
하고, 그것이 `CL_AWAIT`다(ADR 0011).

### Q2. `CL_AWAIT`가 fiber로는 안 되는 일을 해내는 이유를 스택 구조로 설명하라. 왜 `host_depth != 0`이면 panic인가?

A: Cyber의 VM 스택은 C 스택과 분리돼 있다. 그래서 main 스레드가 바이트코드만 실행 중일 때는 `execBytecode`에서 반환해도
실행 상태(pc, fp, 슬롯)가 VM 스택에 그대로 남는다. `cl_vm_resume`은 같은 `AWAIT` 명령을 다시 실행할 뿐이다.

그런데 호스트 함수가 VM을 다시 불렀다면(호스트 → 스크립트 → 호스트 중첩) 그 사이에 C 프레임이 끼어 있고, C 프레임은
저장할 수단이 없다. Lua 5.2는 이 문제를 `lua_yieldk`의 continuation 함수로 C 쪽에 떠넘기지만, Cyber는 탈출 자체를
금지하고 'Cannot await across a host call.'로 끝낸다. fiber의 'Cannot suspend across a host call.'도 같은 이유다.
tars-agent는 능력을 "미완료 future를 즉시 돌려주는 호스트 함수 + 스크립트 래퍼의 await"로 짠다. 대기 지점에 호스트
프레임이 없게 만드는 구성이다.

### Q3. 메모리 한도를 `cl_vm_memory_used(vm) + N`으로 세션 시작에 한 번 걸면 무슨 일이 생기나?

A: 턴이 쌓일수록 스크립트가 쓸 수 있는 몫이 준다. 한도는 VM 전체 바이트(컴파일러 · 로드된 모듈 포함)인데, 세션 eval마다
main 청크가 약 11 KiB씩 남기 때문이다(5.1.3절). 1,000턴이면 약 11 MiB라 `N = 8 MiB`면 결국 첫 할당에서 OutOfMemory다.
그래서 한도를 턴마다 다시 계산해 걸거나, 일정 턴마다 VM을 새로 만든다. 컴파일러와 호스트 함수의 할당은 거절되지 않고
세기만 한다. 그래서 VM이 이미 쥔 양보다 한도가 낮은 상태에서도 컴파일은 되고, 스크립트의 첫 할당에서 panic이
난다(`cyber.h:597-607`).

### Q4. `deny_raw_ptrs`를 "경로 막기"가 아니라 "타입 수준 금지"로 설계한 것의 이점과 한계는?

A: 이점은 규칙 하나로 여러 경로를 막는 것이다. "식의 결과 타입이 `Ptr[T]` · `PtrSpan[T]`이면 컴파일 오류"라는 규칙이
`as[Ptr[int]] 8`, `c.to_strz`, 포인터를 돌려주는 어떤 함수든 함께 막는다. 새 API가 생겨도 그 결과 타입이 raw pointer면
자동으로 걸린다. 표준 모듈 chunk는 예외라 core는 내부에서 계속 쓴다.

한계는 타입 시스템을 거치지 않는 길이 이 규칙 밖이라는 것이다. 표준 모듈 안의 버그, 컴파일 시점에 파일을 읽는
`meta.load`, 새 VM을 만드는 `cy.eval`이 그렇다. 그래서 허용 표와 `deny_ffi`가 함께 필요하다(0.5.11부터 `deny_ffi`가
`meta.load`도 막는다). 0.5.11은 구멍 하나를 더 닫았다. `const A = peek()`처럼 컴파일 타임에 평가되는 본문이 이 검사를
건너뛰던 것이다(tars-agent `docs/TODO.md`의 기록, 문서 근거).

### Q5. 진단 문구가 "루프 프로토콜의 일부"라는 말의 구체적 뜻은? 그것이 사람용 진단 설계와 어디서 다른가?

A: 컴파일 오류 요약은 그대로 tool_result로 모델에게 가고, 모델의 다음 코드는 그 문구를 따른다. 그래서 요구가 셋 생긴다.

- (a) 요약에 터미널 이스케이프 코드가 없어야 한다(0.4.5에서 기본값을 바꿈).
- (b) 고칠 꼴이 문구 안에 있어야 한다(0.4.11 ~ 0.4.17).
- (c) 위치가 정확해야 한다(0.4.17의 `for 0..n |_|:` 위치 수정: 모델이 엉뚱한 줄을 의심했다).

사람용 진단은 원인과 문맥 설명이 중심이다. "not `for x in xs:`" 같은 다른 언어 꼴의 언급은 사람에게는 군더더기지만,
모델에게는 사전 지식에서 온 실수라는 신호다. 같은 정보가 `CLReport.has_fix`로 구조화돼 있어서 하네스가 문구 대신 편집을
직접 줄 수도 있다.

### Q6. lazy function bodies는 모델이 쓴 코드의 검사를 약하게 만드는가?

A: 아니다. 지연은 core와 표준 모듈(그리고 `cl_mod_lazy_bodies`를 부른 호스트 모듈)의 함수 본문에만 적용되고, 사용자
스크립트와 사용자 모듈은 전부 검사한다. 대가는 닿지 않는 std 본문의 오류가 보고되지 않는다는 것이다. 이것은 Cyber 쪽
테스트가 오류 복구 모드로 모든 표준 모듈 본문을 컴파일해 막는다. 모델 입장에서는 시작 비용만 줄었다.

### Q7. 옛 09장은 "프로세스 격리가 사실상 필수"라고 결론 냈다. 0.5.13에서 그 결론은 어떻게 바뀌었고, 왜 여전히 프로세스 경계를 두나?

A: 판단은 "필수"에서 "세션 단위 경계 + 측정"으로 바뀌었다. 옛 결론의 근거였던 crash 경로는 모두 닫혔고 컴파일 오류나
panic(VM 재사용 가능)으로 바뀌었다. 그러나 그 뒤에도 닫힌 목록 밖에서 새 crash가 나왔다.

- 0.4.12의 버린 `remove` 결과
- 0.4.16 ~ 0.4.17의 validate 세그폴트
- 이 판이 0.5.13에서 다시 확인한 세션의 힙 값 전역 변수 segfault와 unwind 중 panic의 abort(5.1.4 · 5.1.5절)

같은 주소 공간의 언어 수준 제한은 증명이 아니라 탐침으로 좁혀 온 것이라 "VM 안의 버그 = 호스트 crash"는 여전히 가능하다.
tars-agent는 세션 하나에 프로세스 하나를 두어(ADR 0004) 다른 세션과 하네스를 지키되, 세션 안에서는 VM을 재사용해 시작
비용과 세션 상태를 얻는다.

### Q8. Starlark는 결정성과 hermeticity를 언어 의미로 보장한다. Cyber가 같은 길을 가지 않은 이유와 그 대가는?

A: Cyber의 용도는 둘이다. 하나는 Python · Perl · Shell 대용의 범용 스크립트 CLI이고, 다른 하나는 에이전트 실행 언어다.
범용성을 위해 파일, 프로세스, 네트워크, 시계, 스레드가 언어 표준 라이브러리에 있고, hermeticity는 임베딩 호스트가 모듈
표와 deny 옵션으로 "빼서" 얻는다. 대가는 셋이다.

- (a) 보장이 언어가 아니라 호스트 설정에 있어 호스트가 틀리면 샌다.
- (b) 새 std 모듈마다 호스트가 결정해야 한다.
- (c) `time` 같은 모듈은 허용하는 순간 결정성을 잃는다(tars-agent ADR 0024가 받아들였다).

Starlark는 재귀 금지와 `while` 없는 문법이라는 표현력 손실로 유한 실행을 얻고, 시계 · 파일 · 네트워크가 없는 표면으로
결정성을 얻었다. Cyber는 fuel과 interrupt로 종료만 런타임에서 강제한다.

### Q9. 정적 타입이 CodeAct에서 순이익인지를 판정하려면 무엇을 재야 하나?

A: tars-agent ADR 0006의 판정(첫 시도 validate 통과율, direct 대비 과제 성공률)은 "Cyber CodeAct가 쓸 만한가"를 재지만
"정적 타입이 이득인가"를 직접 재지는 않는다. 그러려면 같은 능력 표를 Python(또는 JS) CodeAct로도 노출하는 세 번째 모드가
필요하다. 그 위에서 두 가지를 함께 재야 한다. 하나는 컴파일 오류로 잡힌 결함 가운데 동적 언어였다면 틀린 결과로 끝났을
것의 비율이고, 다른 하나는 컴파일 오류가 쓴 스텝과 토큰이다. 작은 모델(과제당 오류 2 ~ 3건)과 큰 모델(0 ~ 1건)에서 답이
다를 가능성이 크다.

---

## 10. 참고

논문 · 글(웹으로 서지 확인)

- S. Yao, J. Zhao, D. Yu, N. Du, I. Shafran, K. Narasimhan, Y. Cao, "ReAct: Synergizing Reasoning and Acting in Language
  Models", ICLR 2023. arXiv:2210.03629(v1 2022-10-06). https://arxiv.org/abs/2210.03629
- X. Wang, Y. Chen, L. Yuan, Y. Zhang, Y. Li, H. Peng, H. Ji, "Executable Code Actions Elicit Better LLM Agents", ICML
  2024, PMLR 235:50208–50232. arXiv:2402.01030. https://proceedings.mlr.press/v235/wang24h.html
- Anthropic, "Code execution with MCP: Building more efficient agents", Engineering at Anthropic, 2025-11-04.
  https://www.anthropic.com/engineering/code-execution-with-mcp
- K. Varda, S. Pai, "Code Mode: the better way to use MCP", Cloudflare blog, 2025-09-26.
  https://blog.cloudflare.com/code-mode/
- Luau, "Sandboxing". https://luau.org/sandbox (형식적 증명 없음, 신뢰 · 비신뢰 코드의 VM 분리 권고, readonly 표,
  interrupt, 바이트코드 서명); `VM/include/lualib.h`(`luaL_sandbox`), `VM/include/lua.h`(`interrupt` callback);
  luau-lang/luau `SECURITY.md`("Luau does not provide termination guarantees").
- bazelbuild/starlark README(설계 원칙: deterministic evaluation, hermetic execution)와 `spec.md`("Execution is finite.
  The language does not allow recursion or unbounded loops."). https://github.com/bazelbuild/starlark ;
  google/starlark-go `doc/spec.md`(`-recursion` flag).
- A. Roucher, merve, T. Wolf, "Introducing smolagents, a simple library to build agents", Hugging Face blog, 2024-12-31.
  https://huggingface.co/blog/smolagents ; smolagents 문서 "Secure code execution"
  (https://huggingface.co/docs/smolagents/tutorials/secure_code_execution).
- Lua 5.2 Reference Manual, 4.7절 "Handling Yields in C"(`lua_yieldk` · `lua_callk` · `lua_pcallk`).
  https://www.lua.org/manual/5.2/manual.html (5.1 매뉴얼에는 `lua_yieldk`가 없다.)
- Node.js `node:vm` 문서("The node:vm module is not a security mechanism. Do not use it to run untrusted code.").
  https://nodejs.org/api/vm.html
- M. Feeley, "Polling efficiently on stock hardware", FPCA 1993(05장 safepoint 항목).
- A. L. de Moura, R. Ierusalimschy, "Revisiting Coroutines", ACM TOPLAS 31(2), 2009(07장).
- Deno 권한 flag, V8 isolate(`TerminateExecution`, 힙 한도), Pyodide(`js` 모듈)는 각 프로젝트 공식 문서 기준의 일반
  서술이고 이 장에서 원문을 따로 확인하지 않았다. Feeley 1993의 서지와 요지도 05장의 서술을 따랐다.

저장소(cyberscript, adade453)

- `docs/decisions/project_direction.md`(용도, 0.5부터의 설계 원칙 5 · 6 · 7), `project_embedding_agent_loop.md`,
  `project_tars_agent_runtime_review.md`, `project_embedding_module_allowlist.md`, `project_deny_raw_ptrs.md`,
  `project_deny_ffi.md`, `project_vm_interrupt.md`, `project_stack_limit.md`, `project_memory_limit.md`,
  `project_vm_validate.md`, `project_compile_error_report.md`, `project_cli_doc.md`, `project_error_sets.md`,
  `project_branded_types.md`, `project_planned_features.md`, `project_startup_compile_cost.md`, `project_coroutines.md`,
  `project_meta_load_root.md`, `project_compiler_limits.md`, `project_mid_ir.md`, `project_scope_spawn.md`,
  `project_program_deinit_order.md`, `project_optional_chaining.md`, `project_backend_server.md`
- `docs/specs/2026-11-03-generator-and-fiber-coexistence.md`(로드맵 단계 1 = `CL_AWAIT`)
- `docs/releases/0.4.4.md` · `0.4.5.md` · `0.4.8.md` · `0.4.11.md` ~ `0.4.18.md` · `0.4.21.md` · `0.4.23.md` ·
  `0.5.10.md` ~ `0.5.13.md`, `0.5.14.md`(0.5.13 뒤의 N-124 · N-133 · N-134)
- `docs/agent-guide.md`, `HANDOFF.md`, `docs/study/10-findings-register.md`(F-01 ~ F-09, F-20 ~ F-24, F-40 ~ F-42, F-54,
  O-10 · O-12 · O-14 · O-15 · O-20, S-3 · S-7 · S-10, N-131 · N-134 · N-135 · N-139 · N-143 · N-145),
  `docs/study/repro/`
- `src/include/cyber.h`, `src/lib.zig`, `src/vm.zig`, `src/vm.c`, `src/sema_hint.zig`, `src/sema_local.zig`,
  `src/sema_expr.zig`, `src/sema_func.zig`, `src/sema_resolve.zig`, `src/sema_type.zig`, `src/sema_err.zig`,
  `src/compiler.zig`, `src/fiber_wait.zig`, `src/thread.zig`, `src/cli.zig`, `src/lib_test/session.zig`,
  `src/test/modules/cy_session_failed_template.cy`, `examples/libcyber/host_await.c`

tars-agent(`1a8af61`, 읽기만)

- `docs/decisions/0001-implementation-language.md`, `0004-process-model.md`,
  `0006-capability-table-and-codeact-gate.md`, `0011-approval-wait-outside-vm.md`,
  `0016-concurrent-approvals-and-fibers-in-v1.md`, `0022-guide-from-cyber-agent-guide.md`, `0024-allow-time-module.md`,
  `0026-world-through-capabilities.md`
- `docs/spec/02-agent-loop.md`, `08-cyber-implementation.md`, `13-evaluation.md`
- `docs/spikes/2026-11-14-m0-spikes-review.md`(5절 ~ 5.5절의 비교 회차),
  `docs/references/2026-11-15-code-mode-and-cyber-design.md`, `docs/TODO.md`

관련 장: [05 VM 런타임](05-vm-runtime.md), [07 코루틴과 동시성](07-coroutines-concurrency.md), [08
임베딩](08-embedding-builtins-tests.md), [10 발견 표](10-findings-register.md), [11 설계 원칙
검토](11-design-principles-review.md).
