# 코딩 에이전트용 Cyber 스킬 (2026-12-23)

상태: [진행] 2026-12-23 사용자 결정: 방향 C', 스킬 이름 `cyber-lang`, 확인 명령 `cyber check`. 1~7단계가 끝났고 다음은
8단계(평가)다. 결정 5 · 6이 남았다. 범위는 작성만으로 정했다(결정 3).

## 계기

anomalyco(opencode 개발사)가 낸 Blood 언어는 저장소에 `skills/blood/`라는 에이전트 스킬을 둔다. 에이전트가 `.blood`
파일을 만나면 스킬 설명(frontmatter)을 보고 스스로 읽기 시작한다. 본문은 짧은 치트시트이고, 깊은 내용은 `references/`로
나눈다. Cyber에는 `cyber doc --for-agents`가 있지만 에이전트가 이 명령을 미리 알아야 한다. 계획의 목표는 둘이다.

1. 에이전트가 `.cy` 파일이나 "Cyber로 스크립트 작성" 요청을 만나면 안내 없이 Cyber 안내를 찾게 한다(자동 진입).
2. 지금 손으로 확인하는 안내의 오류 문구 · 메서드 목록이 컴파일러와 어긋나면 테스트가 실패하게 한다(drift 방지).

effect를 내장한 언어(Blood · Telos)의 설계는 따로 `project_effect_native_notes.md`에 적었다.

## Blood 스킬의 구성 (dev 브랜치, v0.0.19 기준 조사)

| 파일 | 크기 | 내용 |
| --- | --- | --- |
| `SKILL.md` | 18KB | frontmatter(발동 조건: `.blood` 파일, `package.blood`, 진단 해독 요청 등), inner loop(`blood test`), finish gate(`blood check` + `blood lint`), "Write this / Not" 표 약 30행, 생성된 std 시그니처 블록, 이미 있는 패키지 목록, CLI 동사 표, 설치, "다음에 읽을 곳" 표 |
| `references/language.md` | 42KB | 언어 매뉴얼. Prefer / Avoid 표 약 50행 |
| `references/traps.md` | 26KB | 진단 → 고치는 법 표, 런타임 trap, 숨은 clone 비용 표 |
| `references/errors.md` | 13KB | 생성물. 컴파일러 오류 코드 enum에서 `Code / Raised when / Fix` 표를 만든다 |
| `examples/*.blood` | 16개 | 테스트가 딸린 완결 프로그램(hello, io, cli, concurrency, kqueue_server ...) |
| `check-examples` | 스크립트 | 예제를 새 store에 복사해 `check` · `test`를 돌린다. 예제가 하나라도 빠지거나 테스트가 0개면 실패 |
| `gen-errors` · `gen-std-sig` | 스크립트 | 오류 표와 std 시그니처 색인 생성. 코드와 표가 어긋나면 실패 |

배울 점:

- 발동 조건을 description에 구체적으로 적는다(파일 확장자, 설정 파일 이름, 진단 해독).
- 본문은 "이렇게 쓴다 / 이렇게 쓰지 않는다" 표가 중심이다. 학습 데이터에서 온 다른 언어의 습관(Blood는 Rust)을 행마다
  막는다.
- 손으로 쓴 부분과 생성한 부분을 `<!-- BEGIN GENERATED -->` 표시로 나누고, 생성 부분은 스크립트가 어긋남을 잡는다.
- inner loop(빠른 확인)와 finish gate(끝낼 때 확인)를 나눠 적는다.
- 저장소 루트 `AGENTS.md`가 스킬로 안내하고, README는 "이 저장소에서 Blood를 설치하고 스킬을 읽어라"는 한 줄 프롬프트를
  준다. 에이전트 디렉터리에 스킬을 설치하는 명령은 없다.
- 스킬은 컴파일러 스냅숏 하나(v0.0.19)에 묶여 있다. 1.0 전이라 하위 호환을 약속하지 않는다.

맞지 않는 점도 있다. Blood는 스킬을 저장소에서 읽게 한다. Cyber는 `project_cli_doc.md`에서 "안내는 실행 파일에 넣어
`cyber version`과 어긋나지 않게 한다"고 정했다. 스킬도 이 원칙을 따라야 한다.

## Cyber의 현재 자산

| 자산 | 내용 | 확인 방식 |
| --- | --- | --- |
| `docs/agent-guide.md` (30KB, 424줄) | 머리말(호스트 우선 규칙), 실행 · 확인, 원칙, Python과 같은 것 · 다른 것, 있는 메서드, 정렬, 없는 기능, 모듈, 오류 · Option, borrow, 예제, "고칠 길을 말하지 않는 오류" | 예제(`~~~cy`)는 `cli-test`의 `doc: every example of the guide for agents runs.`가 실행(`src/doc_cli.zig` 575행 근처). 오류 문구와 메서드 목록은 손으로 확인 |
| `cyber doc <id>` · `--list` | `docs/docs.md`(577KB)를 절 단위로 출력 | id는 실행 때 heading에서 생성 |
| `cyber doc --api [module]` | `docs/api.json`(커밋되는 생성물, `"version": "source"`)에서 시그니처 출력 | 생성물 |
| `examples/` (`.cy` 74개) | 예제 프로그램 | `task test`의 example 케이스 |
| `install.sh` | 릴리스를 `/usr/local`에 sudo로 설치 | 릴리스 절차 |

내용 면에서는 Blood의 `SKILL.md` + `traps.md`에 해당하는 것이 이미 `agent-guide.md`에 있다. 빠진 것은 다음이다.

- 자동 진입: frontmatter가 없어 하네스가 스킬로 인식하지 못한다.
- 점진적 공개: `--for-agents`는 30KB를 한 번에 낸다. 짧은 머리와 주제별 참조로 나눌 길이 없다.
- 확인 단계: finish gate로 쓸 "컴파일만 하는" 명령이 없다. `cyber compile`은 파일을 쓰지 않지만 성공하면 모든 chunk의
  바이트코드를 출력한다(`src/main.zig` 129행 · 199~229행). 에이전트에게는 출력이 너무 많다.
- 오류 문구와 메서드 목록을 자동으로 검사하지 않는다.
- 과제형 예제: 이 fork의 목표(Python · Perl · Shell 대체)에 맞는 "파일 훑기 · JSON 가공 · 프로세스 실행 · CLI 인자" 같은
  레시피가 안내 안의 짧은 예제와 `examples/`에 흩어져 있다.
- 설치 경로: 에이전트 디렉터리에 스킬을 놓는 방법이 없다.

## 방향

네 안을 비교했다.

| 안 | 방식 | 장점 | 단점 |
| --- | --- | --- | --- |
| A. 얇은 라우터 | `skills/cyber-lang/SKILL.md`에 frontmatter와 "먼저 `cyber doc --for-agents`를 실행하라"만 둔다 | 작업이 가장 적다. 내용은 항상 설치된 `cyber`와 맞다 | 점진적 공개가 없다(30KB를 한 번에). drift 검사가 늘지 않는다 |
| B. Blood 방식 | 저장소에 내용 전체를 손으로 쓴다 | 저장소만으로 읽힌다 | `agent-guide.md`와 겹친다. 설치된 버전과 어긋난다 |
| C. 내보내기 + 사본 전체 커밋 | 원본은 `docs/`에 두고 실행 파일에 넣는다. `cyber doc --skill <dir>`이 스킬 트리를 쓴다. 저장소에 출력 전체를 커밋하고 테스트가 비교한다 | 원본이 하나다. 저장소만으로도 전부 읽힌다 | 30KB 넘는 사본이 이 저장소에서 컴파일러 작업을 하는 에이전트의 `rg` 결과를 두 배로 만든다. 안내를 고칠 때마다 재생성 단계가 붙는다 |
| C'. 내보내기 + SKILL.md만 커밋 | C와 같이 내보내되, 저장소에는 `SKILL.md`(버전 없음)만 둔다. references는 `--skill` 출력에만 있다 | 원본이 하나고 사본이 작다. GitHub에서 읽는 에이전트도 SKILL.md에서 "설치하고 `cyber doc --skill`"로 이어진다 | 저장소만 읽고 설치하지 않는 에이전트는 references를 못 본다 |

C'를 권한다. README 프롬프트가 어차피 "설치하라"고 하므로 설치 뒤에는 `cyber doc --skill`로 버전에 맞는 트리를 얻는다.
커밋 사본은 `api.json`처럼 버전 대신 `source`를 적어 버전을 올릴 때 diff가 생기지 않게 한다.

### 원본과 출력

원본(손으로 쓰는 것)은 셋이고, 실행 파일에 넣는다.

- `docs/agent-guide.md` (있는 것): 본문의 유일한 원본. 새 `##` 절 하나를 더하고 있는 절 하나를 고쳐 쓴다.
  - "Write this, not that": 20~30행 표. 다음 습관을 막는다.
    - Python 습관: `def`, `elif`, `f""`, 선언 없는 `x = 1`, `len(xs)`, `try/except`.
    - 옛 Cyber 문법: `my`, `dyn`, `func`, `throw`, `'$(x)'`.
    - Rust · Zig 습관: `let mut`, `match`, 함수 끝의 `?` 전파. `.?` 언랩은 유효한 문법이라 행 문구를 정확히 쓴다.
  - "Running and checking code"를 inner loop와 finish gate로 나눠 고쳐 쓴다.
  - 그래서 `--for-agents` 사용자(tars-agent)도 새 내용을 받는다.
- `docs/agent-skill.md` (새 파일, 2KB 안팎): frontmatter, 버전 줄, "다음에 읽을 곳" 표만 둔다. 본문 내용은 넣지 않는다.
- `docs/agent-recipes.md` (새 파일): 과제형 레시피 6~10개를 `~~~cy` 블록으로 쓴다. 파일 하나라서 anonymous import 하나와
  `build.zig.zon`의 `.paths` 한 줄이면 되고, 기존 예제 실행기를 그대로 쓴다. `.cy` 파일 여러 개로 두면 파일마다 import가
  든다.

`cyber doc --skill <dir>`의 출력:

```
<dir>/cyber-lang/
  SKILL.md               agent-skill.md + agent-guide의 머리말 · Principles · Running and checking · Write this, not that
  .cyber-skill           cyber가 만든 트리라는 표시(버전 한 줄)
  references/
    python.md            Same as / Differences from Python, Missing features
    methods.md           Methods that exist, Sorting
    modules.md           Modules
    ownership.md         Errors and Option, Values, references, borrows
    errors.md            Errors whose message does not say the fix (+ 런타임 panic)
    examples.md          Examples
    recipes.md           agent-recipes.md
    topics.md            cyber doc --list 출력(절 id 색인)
```

- 나누는 경계는 `agent-guide.md`의 `##` heading이다. 절을 파일에 나누는 분배 표는 `doc_cli.zig`에 하나 둔다. 분배 표에
  없는 새 `##`가 생기면 테스트가 실패한다.
- 머리말(`#` 아래 첫 절들)은 SKILL.md로 간다. 머리말 7행의 호스트 우선 규칙("호스트 지시가 다르면 호스트를 따르라")을
  반드시 싣는다.
- 상호 참조를 파일 경계와 상관없게 고친다. 지금은 "matches the version in the first line"(5행), "The ids are listed at
  the end of this guide"(13행), `"Methods that exist"`처럼 절 이름을 가리키는 문장(23 · 91 · 413행)이 있다. 내보낼 때 절
  이름을 파일 링크로 바꿀 수도 있지만, 원문을 "`cyber doc --list`", "the methods reference" 같은 표현으로 고치는 쪽이
  단순하다.
- SKILL.md 본문은 500줄 이하로 하고, 참조는 한 단계 깊이만 둔다(Agent Skills 권고).
- `<dir>` 없이 부르면 stdout에 SKILL.md만 낸다. `--for-agents` 출력은 지금처럼 `agent-guide.md` 전체 + 절 id 목록이다.
- 버전: 사용자 디렉터리로 내보낼 때는 `cyber version` 값을 넣는다. 저장소 사본(`skills/cyber-lang/SKILL.md`)은
  `source`로 둔다.

### 덮어쓰기 규칙

- 임시 디렉터리에 다 쓴 뒤 `<dir>/cyber-lang`과 바꾼다. 그래서 옛 버전의 참조 파일이 남지 않는다.
- `<dir>/cyber-lang`이 이미 있으면 `.cyber-skill` 표시 파일이 있을 때만 바꾼다. 없으면 '... exists and was not made by
  cyber' 같은 오류로 거부한다. 남의 디렉터리를 지우지 않으려는 것이다.
- `<dir>` 자체가 없으면 만들지 않고 오류로 끝낸다. 경로 오타로 엉뚱한 곳에 쓰지 않게 한다.

### SKILL.md 머리 초안

```markdown
---
name: cyber-lang
description: Write, run, check and fix Cyber (.cy) scripts with the `cyber` CLI. Use when a task touches .cy files, asks for a Cyber script, replaces a Python, Perl or shell script with Cyber, or needs a Cyber compile error or panic explained.
---
```

- name은 디렉터리 이름과 같고 소문자 · 숫자 · 하이픈 64자 이하로 둔다. description은 한 줄 1024자 이하로 둔다(여러 줄
  plain scalar는 느슨한 파서에서 깨질 수 있다).
- 이름은 설치 경로이기도 해서 나중에 바꾸면 설치본이 갈라진다. 처음에 정한다("결정할 것" 2).

본문 순서는 다음과 같다.

- 버전 줄("이 스킬은 Cyber {{version}}에 맞다. `cyber version`이 다르면 `cyber doc --skill`로 다시 만들거나
  `cyber doc`을 믿어라")
- 머리말 · 호스트 우선 규칙
- inner loop · finish gate
- 원칙
- Write this, not that
- 다음에 읽을 곳 표(주제 → 참조 파일, `cyber doc <id>`, `cyber doc --api <module>`)

## 확인 명령

finish gate에는 "실행하지 않고 컴파일만" 하는 명령이 필요하다. `cyber check path...`를 이 계획의 선행 작업으로 둔다.

- 동작: 각 파일을 컴파일한다. 오류가 없으면 아무것도 출력하지 않고 종료 코드 0, 오류면 지금의 컴파일 오류 출력과 종료
  코드 1이다.
- `cyber compile`에 `-q`를 붙이는 안도 있다. 그러나 `compile`은 바이트코드 덤프 도구로 남기고, 이름으로 목적을 드러내는
  쪽을 권한다.
- 확장자 없는 스크립트 `check`는 `cyber ./check`로 실행해야 한다(`fmt` · `compile` · `doc`과 같은 제약).

## drift 방지

| 검사 | 방법 | 실패 조건 |
| --- | --- | --- |
| 예제 · 레시피 | 지금 예제 실행기를 `agent-recipes.md`까지 넓힌다 | 컴파일 오류 · panic |
| 오류 문구 | 오류 사례는 behavior 케이스 `src/test/agent_guide/*.cy`로 둔다(관례대로 `--cytest: error`, `--CompileError: 문구`). `cli-test`는 안내에 '...'로 인용된 문구마다 기대 오류의 첫 줄이 그 문구로 시작하는 케이스가 있는지 본다 | 케이스가 없거나 문구가 다름 |
| Write this, not that | Not 열의 행마다 위와 같은 오류 케이스, Write 열은 `~~~cy` 예제 | 위와 같음 |
| 메서드 목록 | 나열된 호출마다 작은 snippet을 만들어 예제 실행기로 컴파일해 본다 | 컴파일 오류 |
| 모듈 목록 | `modules.md`에 나온 모듈 이름을 `api.json`의 모듈과 대조 | 없는 모듈 · 빠진 모듈 |
| 절 분배 표 | `agent-guide.md`의 모든 `##`가 분배 표에 있는지 | 빠진 절 |
| 커밋된 SKILL.md | 내보내기를 순수 함수로 만들고 `cli-test` 안에서 그 결과와 `skills/cyber-lang/SKILL.md`를 비교 | 내용 차이 |

세부:

- 오류 예제를 안내 본문에 넣으면 `--for-agents` 토큰이 늘어난다. 그래서 behavior 케이스로 뺐다. 기존 실행기는 정확히
  `~~~cy` 줄만 인식하므로 새 펜스는 만들지 않는다.
- 문구 대조는 앞부분 일치다. 안내의 문구에는 자리표시 `...`('Expected the end of the line or file, found ...')와 뒤의
  수식어("in a function declaration", "(also `sum`, ...)")가 섞여 있다. 따옴표 안의 `...` 앞까지만 비교한다.
- 런타임 panic('The index -1 is out of bounds.', `MissingKey`)은 실행 경로가 달라 `--cytest: panic` 케이스로 따로 둔다.
- 메서드 대조는 `api.json`과 정규식으로 하지 않는다. 컴파일해 보는 쪽이 정확하다. 까닭은 셋이다.
  - 변수 관례(`s` · `xs` · `m`)를 타입 이름으로 옮기는 표가 필요하다.
  - "Python name to Cyber name"의 왼쪽은 Python 이름이다.
  - `int`는 `api.json`에 타입 항목이 없다.
- 모듈 한 줄 요약은 `api.json`에 모듈 설명이 없어 생성할 수 없다. 손 목록을 두고 이름만 대조한다.
- 커밋 사본 비교를 `cli-test` 안에서 하면 실행 파일을 먼저 빌드할 필요가 없고 `task verify`(9분)보다 일찍 잡힌다.
- `cli-test`는 wasm32-wasi에서도 돈다(`src/tools/verify.sh` 32~37행). 외부 명령, 시그널, `scope` 레시피는 wasm에서
  건너뛴다. HTTP 레시피는 네트워크 때문에 테스트가 흔들리므로 컴파일만 한다.

## 설치 경로

- 저장소 루트에 `AGENTS.md`를 두지 않는다. 많은 하네스가 루트 `AGENTS.md`를 이 저장소의 작업 지침으로 읽는다. 지금은
  `CLAUDE.md`가 컴파일러 작업 지침이다. `docs/agents.md` → `agent-guide.md` 개명 때 겪은 혼동(`project_cli_doc.md`)을
  되풀이하지 않는다.
- README에 "에이전트로 시작하기" 절과 한 줄 프롬프트를 둔다: "Install Cyber from https://github.com/soomtong/cyber and
  read skills/cyber-lang/SKILL.md."
- 사용자 디렉터리에 설치할 때는 사용자가 경로를 준다: `cyber doc --skill ~/.claude/skills` 또는 프로젝트의
  `.claude/skills` 등. 하네스마다 경로가 다르므로 `cyber`가 경로를 추측하지 않는다.
- `install.sh`는 스킬을 설치하지 않고 끝에 `cyber doc --skill <dir>`을 안내만 한다. `install.sh`는 sudo로 `/usr/local`에
  쓰고 `curl | bash`처럼 비대화식으로 도는 일이 많다. 그래서 사용자 홈에 쓰는 단계를 물어볼 수 없다.

## 임베딩 호스트(tars-agent)

- 호스트에는 `cyber` CLI가 없을 수 있다. 안내 머리말의 "호스트 지시가 다르면 호스트를 따르라"는 규칙이 SKILL.md에도
  그대로 있다. 그러므로 호스트는 `cyber doc` · `cyber fmt` 대신 자기 도구를 쓰라고 지시하면 된다.
- 호스트가 새 내용(Write this, not that, 확인 단계)을 받는 길은 지금처럼 `agent-guide.md`(또는 `--for-agents`)다. 새
  절이 이 파일에 들어가므로 tars-agent의 `docs/spec/08-cyber-implementation.md`는 바꿀 것이 없다. 확인 단계 중 CLI
  전용인 것은 호스트용 문구를 따로 쓰지 않고 머리말 규칙에 맡긴다.
- 호스트가 스킬 트리를 원하면 C API로 내보내기 함수를 열지는 나중에 본다.

tars-agent에 알릴 것(2026-12-23, 이 브랜치 전체. 알리는 일은 tars-agent 저장소에서 한다):

- 호스트 우선 규칙은 그대로다. `agent-guide.md`에서 바뀐 것은 다음과 같다.
  - "Write this, not that" 절이 생겼다.
  - "Running and checking code"를 쓰는 동안과 끝내기 전으로 나눴다.
  - "Differences from Python"에서 겹치던 줄을 덜어 냈다.
  - 메서드 목록에 `s.split()`을, "Modules"에 `random` · `retry` · `http` · `cli` 항목을 더했다.
  - 낡은 `g.append(g.len())` 문장을 고치고, `cyber -e`가 없다는 줄을 넣었다.
- 새 CLI: `cyber check path...`(컴파일만), `cyber doc --skill [dir]`. `cyber -e` · `cyber -c`는 2로 끝나는 오류다.
  `check`가 하위 명령이 되어 확장자 없는 스크립트 `check`는 `cyber ./check`로 부른다.
- 안내의 "Before you finish"는 `cyber check` · `cyber fmt --check`를 시킨다. `cyber`가 없는 호스트는 머리말의 호스트
  우선 규칙에 기대거나 프롬프트에서 자기 검사 도구를 지시한다.
- 오류 문구가 바뀐 곳은 다음과 같다. 전에는 대부분 'Expected end of line or file. Got ...'이나 'Expected colon.'이었다.
  오류 문구를 맞춰 보는 시험이 있으면 확인한다.
  - `def` · `func` · `function` · `class` · `import` · `from` · `raise` · `throw` · `match` · 옛 `my` · `dyn`로 시작하는
    문장
  - `for i, x in enumerate(xs):`
  - 반환 타입 앞 `->` 누락
  - `!else |e| 값`
- 레시피(`docs/agent-recipes.md`)는 스킬에만 있고 `--for-agents`에는 없다.

## 같이 바꿀 곳

- `build.zig`: `agent_skill_md` · `agent_recipes_md` anonymous import. `build.zig.zon` `.paths`에 두 파일.
- `docs/releases/unreleased.md`: `cyber check`, `cyber doc --skill`.
- `docs/docs.md`: CLI 절에 `check`와 `doc --skill`.
- `docs/dev-notes.md`: "안내를 고치면 `skills/cyber-lang/SKILL.md`를 다시 만든다" 한 줄(테스트가 잡지만 방법을 적는다).
- `project_cli_doc.md`의 낡은 수치(`docs.md` 313KB, 안내 23KB) 정정.
- cyber.nvim: 문법 변경이 없으니 해당 없음. 문법 파일의 `check` 명령 연동이 있다면 그때 본다.

## 단계

1. `cyber check`: 선행 작업이다. finish gate가 여기에 달려 있다.
2. 안내 고쳐 쓰기: `agent-guide.md`에 "Write this, not that" 절을 넣고, 확인 단계와 상호 참조를 정리한다. 오류 behavior
   케이스 `src/test/agent_guide/`와 문구 대조 검사를 만든다. 이 단계만으로 `--for-agents` 사용자가 득을 본다. 2026-12-23
   끝.
   - 표 대신 목록으로 썼다. 표 칸 안의 `|`가 `for xs |x|:`를 깨기 때문이다.
   - 문구를 모으다 고칠 길을 말하지 않는 오류가 여럿 나와 파서에 힌트를 더했다. `def` · `func` · `function` · `class` ·
     `import` · `from` · `raise` · `throw` · `match`로 시작하는 문장과, 옛 Cyber의 `my` · `dyn` 선언이다. `my` ·
     `dyn`에는 전에 `var my x = 1`로 쓰라는 틀린 힌트가 나왔다.
   - 케이스는 안내용 28개(`src/test/agent_guide/`)와 파서 힌트용 12개(`src/test/syntax/foreign_*`,
     `for_enumerate_error.cy`)다.
   - 새 절은 "Differences from Python"과 15개 남짓 겹친다. 4단계에서 SKILL.md와 `references/python.md`로 나눌 때
     Differences 쪽을 새 절에 없는 항목만 남기게 줄인다.
3. 스파이크: `docs/agent-skill.md`를 쓰고 손으로 SKILL.md를 만들어 Claude Code · opencode에서 자동 진입을 시험한다.
   description 문구를 여기서 정한다. 2026-12-23 끝. Claude Code · opencode · omp에서 12회
   돌렸다(`docs/study/agent-skill-eval.md`). 스킬을 둔 6회 모두 스스로 진입했고, 세 하네스 모두
   `.claude/skills/<name>/SKILL.md`를 찾는다. description은 초안대로 둔다. 에이전트가 걸린 곳에서 `cyber -e` 오류, 반환
   타입 앞 `->` 누락 힌트, `fn main()`을 부르지 말라는 안내 한 줄을 더했다.
4. 내보내기: `cyber doc --skill [dir]`, 분배 표, 덮어쓰기 규칙, 버전 치환, 커밋 사본 비교 테스트.
   `skills/cyber-lang/SKILL.md`를 커밋한다. 2026-12-23 끝. 분배 표는 `src/doc_cli.zig`의 `skill_sections` ·
   `skill_refs`다. 버전 줄은 `docs/agent-skill.md`에서 `{{release}}`(내보낸 트리) · `{{source}}`(저장소 사본) 접두사로
   고른다. 저장소 사본은 `cyber doc --skill --source`로 만든다. `recipes.md`는 5단계에서 더한다. "Differences from
   Python"은 새 절과 겹치는 줄을 덜고 남은 정보만 두었다.
5. 레시피: `docs/agent-recipes.md`. 2026-12-23 끝.
   - 11개를 썼다(단어 세기, stdin 줄 읽기 선언만, 이름 바꾸기, 트리 훑기, 옵션과 종료 코드, 다른 프로그램, JSON, CSV,
     로그 정규식, HTTP 선언만, `spawn`).
   - 리뷰가 셋을 잡았다. 문서의 `error.ExitError`(실제 값은 `error.ExitStatus`), 이름 바꾸기가 같은 이름으로 덮어쓰던
     것, 검사 실패 때 남는 임시 디렉터리다.
   - 쓰다가 `!else |e| 값`의 'Expected colon.'에 고칠 길을 더했다. 안내의 메서드 목록에 `s.split()`(공백으로 나누기)이
     빠진 것도 찾아 더했다.
   - 예제 실행기를 `runExamples`로 묶어 안내와 레시피에 함께 쓴다.
   - `--for-agents` 출력에는 레시피를 넣지 않았다(토큰). 호스트가 원하면 나중에 본다.
   - 원래 계획: 후보는 파일 훑기와 이름 바꾸기, JSON · CSV 가공, 외부 명령 파이프, CLI 인자와 종료 코드, HTTP
     내려받기(컴파일만), 병렬 작업(`scope`), 로그 집계다. `examples/`에서 골라 다듬고 `use test` 검사를 붙인다.
6. 메서드 snippet 검사와 모듈 이름 대조. 2026-12-23 끝.
   - 메서드: "Methods that exist"의 span 중 변수(`s` · `xs` · `m` · `path` 등)로 시작하는 호출을 C API `vm_compile`로
     컴파일만 한다. 값을 내는 호출은 `probe := call`로, 아무것도 내지 않는 호출은 문장으로 해 본다.
     `_ = xs.appended(x)`는 새 목록을 버린다는 오류라서 변수에 받는다. `xs`는 int 목록과 str 목록으로 해 본다. ` is ` ·
     ` are ` 앞의 span은 바꿀 대상이라 뺀다.
   - 모듈: api.json의 모듈이 모두 "Modules"에 나오는지, 목록 머리의 이름이 `use name`으로 컴파일되는지 본다. 첫 실행에서
     `random` · `retry`가 안내에 없음을 잡았다.
   - 리뷰 반영(메서드): `a` is `b`, `c` is `d` 줄에서 `b`를 빠뜨리던 규칙을 고쳤다. "is a compile error"라는 span은
     거꾸로 컴파일이 실패하는지 확인한다(낡은 `g.append(g.len())` 문장을 잡음).
   - 리뷰 반영(모듈): 모듈은 목록 머리 이름과 대조한다(`http` · `cli` 항목 추가). Windows에서 `use libc`는 건너뛴다.
7. 문서와 알림: README 절, unreleased, docs.md, dev-notes, tars-agent 알림. 2026-12-23 끝. README에 "With a coding
   agent" 절을 넣었다. `install.sh`는 설치한 `cyber`에 `--skill`이 있을 때만 끝에 한 줄로 안내한다. `project_cli_doc.md`
   수치를 갱신했다. tars-agent에 알릴 것은 "임베딩 호스트" 절 끝에 모았다.
8. 평가(아래).

각 단계는 구현 하나로 보고 서브에이전트 리뷰를 받는다.

## 평가

스킬 문구는 결과를 보고 다듬는다. 실행 방법:

- 과제 8개: Python 스크립트 옮기기 4개(CSV 집계, 디렉터리 훑기, JSON 변환, 외부 명령 파이프), 처음부터 쓰기 2개(CLI 인자
  도구, HTTP 내려받기), 오류 고치기 2개(컴파일 오류가 있는 `.cy`). 과제마다 판정용 `check.cy` 또는 기대 출력 파일을
  둔다.
- 하네스: `claude -p`(비대화식) 하나로 시작한다. 모델은 가장 싼 것(Haiku)과 기본 모델 둘이다. 학습 데이터에 Cyber가
  적을수록 차이가 크게 보인다.
- 조건: 스킬 없음(`cyber`만 PATH에 있음) / `--for-agents`만 알려 줌 / 스킬 설치(임시 프로젝트의 `.claude/skills`).
- 지표: 첫 실행 성공, 끝까지 성공, `cyber` 실행 횟수, 토큰. 과제 × 조건 × 모델마다 3회 잰다.
- 기록: `docs/study/agent-skill-eval.md`. 비용은 회당 기본 모델 기준으로 어림해 적는다.
- 도구는 Cyber 스크립트로 쓴다(`os.cmd`로 하네스를 돌리고 판정). 예제에서 마찰이 나면 std를 고친다는 규칙에도 맞는다.

## 결정할 것

1. 방향: C'(내보내기 + SKILL.md만 커밋). 2026-12-23 결정.
2. 스킬 이름: `cyber-lang`. 2026-12-23 결정. 보안 쪽 "cyber" 스킬과 겹치지 않는다.
3. 스킬 범위: Cyber 스크립트 작성만. 2026-12-23 결정. Blood처럼 컴파일러 작업을 넣지 않는다. 컴파일러 작업은 이 저장소의
   `CLAUDE.md`가 맡는다.
4. 확인 명령: `cyber check`. 2026-12-23 결정.
5. 평가의 비용 한도: 과제 8 × 조건 3 × 모델 2 × 3회 = 144회. 줄일지 정한다.
6. `cyber check`의 제한 모드(2026-12-23 보안 리뷰 지적): 지금 `check`는 실행과 같은 권한으로 컴파일 타임 코드를
   돌린다(`meta.load`로 파일 읽기, `https://` import 내려받기). 문서에는 "믿지 않는 코드는 실행하듯 검사하라"고 적었다.
   정할 것은 에이전트가 남의 코드를 검사하는 용도일 때 제한을 둘지다. 캐시에 없는 URL import와 `meta.load`를 기본으로
   막고 `--allow-net` · `--allow-load` 같은 옵션을 두는 안이다. `cyber compile` · 실행과 같은 컴파일 설정
   경로(`CompileConfig`)에 플래그를 더하는 일이다. 2026-12-24: 내려받기가 캐시 디렉터리 밖에 파일을 쓰던 결함은
   고쳤다(등록부 N-201). `check`가 내려받는다는 점은 그대로다.

## 출처

- Blood 저장소 `anomalyco/blood` dev 브랜치: `skills/blood/SKILL.md`, `references/*.md`, `check-examples`, `gen-errors`,
  `gen-std-sig`, 루트 `AGENTS.md` · `README.md` (2026-12-23 조회).
- `docs/decisions/project_cli_doc.md`, `src/doc_cli.zig`, `src/main.zig`, `build.zig`, `build.zig.zon`,
  `src/tools/verify.sh`, `install.sh`.
