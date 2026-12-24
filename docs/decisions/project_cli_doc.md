# `cyber doc` 매뉴얼과 에이전트 안내 (2026-11-16)

## 배경

tars-agent는 Cyber 안내(`prompt/cyber-subset*.md`)를 자기 저장소에 두고 기준 버전을 손으로 고정했다. 다른 프로젝트가
같은 안내를 쓰면 사본마다 버전이 어긋난다. 그래서 그 안내를 Cyber 쪽이 버전과 함께 내보내려는 것이 이 기능이다.
tars-agent의 현재 쪽은 `docs/spec/08-cyber-implementation.md`가 `docs/agent-guide.md`와 `cyber doc --api <module>`을
가리킨다.

## 결정

- 명령 이름은 `cyber doc`이다. `spec`은 형식 명세로 읽히지만 내용은 사용 매뉴얼이다.
- `docs/docs.md`와 `docs/agent-guide.md`를 `@embedFile`로 실행 파일에 넣는다. 두 파일은 `src` 밖이라 `build.zig`가
  anonymous import로 넘긴다. 실행 파일이 약 230KB 커진다. 대신 문서와 `cyber version`이 항상 맞고 오프라인에서 된다.
- 통째로 출력하지 않는다. `docs.md`는 2026-11-29 기준 313KB(2026-12-23 581KB)라 에이전트 컨텍스트를 낭비한다.
  `--for-agents`는 안내와 장 · 절 id 목록만 낸다. 안내 `agent-guide.md`는 23KB이고 출력은 약 25KB다(2026-12-23 35KB,
  출력 약 37KB). 나머지는 `cyber doc <id>`로 절 단위로 찾는다.
- 절 id는 `docs/gen-docs.cy`의 anchor 규칙을 그대로 쓴다(공백은 `-`, `./$[]#` 제거, 소문자, 중복은 `-1`). 사이트 링크와
  같은 id다. id 목록은 실행 때 `docs.md`의 heading에서 만들므로 손으로 고칠 목록이 없다.
- 손으로 쓰는 부분은 `docs/agent-guide.md` 하나다. tars-agent의 안내에서 호스트 전용 내용(능력 함수, 실리지 않는 모듈,
  세션 검증 절차)을 뺐다. 예제는 `cli-test`의 `doc: every example of the guide for agents runs.`가 모두 실행한다. 오류
  문구 목록과 메서드 목록은 2026-11-16 master에서 하나씩 확인했다(자동 검사는 예제만).

## 모듈 API

- 처음에는 모듈 API를 넣지 않았다. `api.json`이 `cyber`로 생성하는 파일이라 CLI에 넣으려면 부트스트랩이 필요했기
  때문이다. 0.4.14에서 `docs/api.json`을 저장소에 커밋하고(`docs/gen-api-json.cy`로 생성), 공백을 뺀 사본을
  `@embedFile`로 넣어 `cyber doc --api [module]`을 열었다(`build.zig`의 `api_json`, `src/doc_cli.zig`). 아래 분리
  검토에서 먼저 검토하기로 한 방식이다.
- `doc`이 명령이 되어 확장자 없는 스크립트 `doc`은 `cyber ./doc`으로 실행한다(`fmt`, `compile`과 같은 제약).

## 별도 실행 파일(`cyber-doc`)로 나누지 않는다 (2026-11-16 검토)

- `cyber-lsp`가 따로 있는 까닭은 둘이다. 편집기가 stdio JSON-RPC 서버로 오래 띄우는 프로세스이고,
  진입점(`lsp_main.zig`)과 의존이 다르다. `cyber doc`은 한 번 출력하고 끝나는 하위 명령으로 `fmt`와 같은 성격이라 그
  이유에 해당하지 않는다.
- 나누면 이 기능의 목적이 약해진다. 한 파일이면 문서와 `cyber version`이 어긋날 수 없다. 나누면 `cyber`만 복사하거나 옛
  번들 · 다른 PATH를 쓸 때 어긋난다. 에이전트는 `cyber help`에서 `doc`을 찾지만 별도 이름은 미리 알아야 하고, 다른
  프로젝트의 안내도 설치를 가정해야 한다. 릴리스 CI의 타깃별 빌드, 번들, `install.sh`의 링크 처리도 하나씩 늘어난다.
- 얻는 것은 크기(약 230KB)뿐이다. 네이티브에서는 무시할 만하다. playground의 `cyber.wasm`에서 문제가 되면 빌드
  옵션(`-Ddoc=false`)으로 wasm에서만 뺀다.
- 분리할 실질적 이유는 모듈 API 내장 하나였다. 따로 나누어 `cyber` 뒤에 빌드하면 생성한 `api.json`을 넣을 수 있다. 검토
  결과 `api.json`을 커밋해 내장하는 쪽을 택했고, 그래서 분리할 이유는 남지 않았다.

## 보완 (2026-11-16, 코드 리뷰)

- 안내 파일 이름을 `docs/agents.md`에서 `docs/agent-guide.md`로 바꿨다. 대소문자를 구분하지 않는 파일 시스템(macOS ·
  Windows)에서는 `docs/agents.md`가 `docs/AGENTS.md`와 같은 파일이다. 그래서 에이전트 하네스가 "Cyber 스크립트 작성자용"
  안내 21KB를 `docs/` 디렉터리의 작업 지침으로 읽었다. `build.zig`의 import 이름(`agents_md`)과 `--for-agents` 출력은
  그대로다.
- 인자는 끝까지 읽고 검사한 뒤 동작을 고른다(`parseArgs`). 전에는 `--for-agents` · `--list` · `--help`를 만나면 바로
  끝내 뒤의 틀린 인자를 지나쳤다(`cyber doc --for-agents --bogus`가 종료 코드 0, `cyber doc optionals --list`는 토픽을
  버림). 이제 옵션과 토픽, 옵션 둘을 함께 쓰면 종료 코드 2다. `--help`는 다른 오류보다 먼저다(모르는 옵션은 예외).
- 정규화하면 빈 문자열이 되는 토픽(`""` · `.` · `` ` ``)은 모든 id에 부분 일치해 276줄을 냈다. 이제 일치 없음(종료 코드
  1)이다.

2026-12-23: 같은 안내를 에이전트 스킬로 쓰는 `cyber doc --skill <dir>`이 생겼다. `SKILL.md`에는 머리말, 확인 단계, 원칙,
Write this, not that만 싣고 나머지 절은 `references/`로 나눈다. 30KB 넘는 안내를 한 번에 읽지 않게 하려는
것이다(`project_agent_skill.md`).
