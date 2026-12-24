# effect를 언어에 내장한 언어들 메모: Blood, Telos (2026-12-23)

상태: [미착수] 조사만 했다. effect 시스템 R 채널 설계(HANDOFF의 "B안: 암시적 context 파라미터")를 쓸 때 입력으로 쓴다.
같은 시기에 나온 두 언어가 effect를 서로 다른 쪽에서 들였다. Blood의 effect는 의존성 주입(서비스와 layer)이고, Telos의
effect는 재개할 수 있는 algebraic effect와 scoped handler다. 처음에는 Blood만 적은 `project_effect_blood_notes.md`였고,
Telos를 더하며 이름을 바꿨다.

## 한눈에

| | Blood (anomalyco) | Telos (just-be-dev) |
| --- | --- | --- |
| 성격 | 시스템 언어. Rust를 대신하는 쪽, 컴파일러 + 네이티브 | 임베딩 스크립트 언어. 호스트(Rust · JS · WASM)가 효과를 답한다 |
| 시그니처 | `fn f(x: T) -> U needs { S } fails { E }` | `fn f() -> Int requires Die { ... }` |
| 선언 | `service Greeter default Greeter.Plain { fn greet(name: str) -> str; }` | `effect Die = \| Roll -> Int` (화살표 뒤가 호출자에게 돌아가는 답) |
| 사용 | 서비스 연산을 바로 부름: `std.sys.Clock.now()` | 연산을 함수처럼 부름: `Die.Roll` |
| 구현 · 처리 | `layer Greeter.Plain: Greeter { ... }`, 뿌리에서 `provide { L } { ... }` | `impl fixed_die(value: Int) for Die { Roll => value }`, `expr given fixed_die(6)` |
| 재개 | 문서에서 보지 못함. 서비스 호출은 값을 돌려주는 보통 호출 | one-shot(affine) continuation. `Op => v`(한 번 재개), `Op, k => ...`(k를 직접), `Op, _ => ...`(버림 = 중단) |
| 추론 | 선언된 함수는 `needs`를 적는다. 테스트는 `fails`를 추론 | `requires`를 빼면 추론이 기본. 적으면 검사되는 상한이자 공개 계약 |
| 오류 | `fails`는 `needs`와 따로. `fail X`, `?`, `??`, `try`/`catch` | effect와 따로. `Result<T, E>`와 오류 union(`NotFound \| Offline`), 후위 `!`(Result) · `?`(Option) |
| IO | 호스트 IO가 서비스(`std.sys.Fs`, `Stdio`, `Net`, `Clock`, `Env`) | 내장 IO 없음. 호스트가 준 effect(`File`, `Console.Print`)만 |
| 테스트 | `std.sys.MemFs`, `Clock.Fixed`로 layer 바꿔 끼우기 | `given`으로 handler 바꿔 끼우기(`std/test`, `std/property`) |
| 동시성 | async 없음. `scope` · `all` · `race` · `fork`, 실행기도 서비스(`Tasks.Deterministic`) | `Task.scope` · `Task.Fork` · `Join` · actor, 결정적 스케줄러(일부 구현, 잠정) |
| 상태 | (조사 범위 밖) | `mut` 지역 변수는 선언한 frame에 갇힘. 오래 사는 상태는 상태 있는 `impl`을 단 effect |
| 성숙도 | v0.0.19 스냅숏, 1.0 전 하위 호환 없음 | working draft 0.1, 구문 불안정, 컴파일러 재작성 중 |

## Blood

출처는 `docs/guide/effects.md`와 `skills/blood/references/language.md`의 "Services" 절(dev 브랜치, v0.0.19, 2026-12-23
조회).

- `needs`에는 서비스나 묶음(bundle)만 온다. layer · 값 · 일반 함수는 올 수 없다. 묶음은 `pub bundle Quiet = { ... }`로
  선언한다.
- `provide` 블록 하나가 의존 순서를 정렬하고 상태 있는 layer는 역순으로 정리한다. 감싸는
  layer(`layer S.Wrap: S needs { S }`)를 겹칠 수 있다. `provide { std.sys.Host }`는 뿌리 전용 묶음이고, `main`은
  `provide` 없이 기본 layer를 받을 수 있다.
- 처리하지 않은 실패는 진단(`unhandled_failure`)이다.
- 취소에는 `CancelToken`을 쓴다. `defer` · `errdefer`는 구조적 탈출에서 돌고 trap에서는 건너뛴다.
- 이번에 읽은 문서에서는 handler의 재개를 보지 못했다. 서비스 · layer · `provide`는 의존성 주입에 가까운 형태다.

## Telos

출처는 https://telos.just-be.dev/ 와 GitHub `just-be-dev/telos`의 `README.md`, `docs/embedding.md`,
`docs/implementation.md`, `docs/answer-contracts.md`, `spec/05a-effect-declarations.md`,
`spec/07-continuations.md`(2026-12-23 조회). 언어 투어 페이지는 JavaScript로 그려져 읽지 못했다. spec의 generic
row(05b), handler(06), 오류(08), 동시성(09), 테스트(11) 장은 읽지 않았다.

- 스스로를 "작고 타입 있는 함수형 임베딩 스크립트 언어, first class effect"로 소개한다. 결정적 실행이 기본이다.
  라이선스는 MIT다.
- 구현 언어는 Rust다. 적재 때 컴파일되는 함수는 레지스터 바이트코드로, 나머지는 기준 트리 인터프리터로 돈다. WASM 모듈은
  아무것도 import하지 않는다(WASI 없음).
- 적재 때 프로그램 전체를 타입 검사하고, 닫힌 진입점에서 제공되지 않은 요구가 남으면 각 능력까지의 호출 경로와 함께
  거부한다. 호스트는 실행 전에 필요한 effect 목록을 받아 거절할 수 있다.
- 이름 있는 요구(`requires db: Database`)와 row 변수(`..R`)가 spec에 있지만, 구현 현황 문서는 검사기가 row 다형성을 다
  하지는 않는다고 적는다. spec의 row 설계는 설계로만 본다.
- handler는 상태를 가질 수 있다(`impl` 안의 `mut`). 여러 handler는 중괄호 목록으로, 별칭은 `given x as name`.
- 호스트 API는 `load`, `Program::call`, `Program::start`가 `Execution`을 돌려주는 꼴이다. 호스트는 `step(budget)` ·
  one-shot 토큰으로 `resume` · `cancel`을 한다. 예산이 다하면 `Paused`가 된다. 기록과 재실행은 `telos-journal`로 한다.
- 도구: `telos run`, `telos check [--types]`, `telos compile`(검사된 `.telosc` 산출물), Telos로 쓴 포매터, 브라우저
  REPL. 예제에 에이전트 하네스(도구 목록 파생, 범위 있는 승인, 재실행)가 있다. 에이전트용 스킬은 보지 못했다.
- 적합성 시험이 저장소의 `blood/` 디렉터리 구현을 대상으로 돈다는 언급이 있다. Blood 언어와 같은 이름이라 관계는
  확인하지 않았다.

## Cyber와 닿는 곳

- E 채널: Cyber의 error set(`project_error_sets.md`)이 Blood의 `fails`, Telos의 오류 union에 해당하고 구현됐다. 세 언어
  모두 오류를 effect와 따로 둔다. Cyber는 반환 타입 앞의 `E!T`, Blood는 `->` 뒤의 `fails`, Telos는 `Result<T, E>`다.
- R 채널: 지금 Cyber는 서비스 trait과 `Env` struct를 직접 넘기는 관용구(A안)를 쓴다. 두 선례는 B안의 양 끝이다.
  - Blood형: 넘기는 코드를 컴파일러가 대신 쓰고 시그니처에 적게 한다. 재개가 없어 VM에는 암시적 인자 하나로 내려갈 수
    있다. `needs` 표기, 뿌리에서만 `provide`, 서비스의 기본 layer가 구체적 선례다.
  - Telos형: one-shot continuation으로 handler가 재개 · 중단을 고른다. Cyber에는 fiber · generator가
    있어(`project_coroutines.md`) one-shot 재개의 재료는 있다. 다만 borrow · move 검사와 continuation이 어떻게
    맞물리는지가 새 질문이다.
- 추론: `project_error_sets.md`는 합집합, 추론, 다형성, 시그니처에 싣기라는 질문을 R 채널로 미뤘다. 여기에 Blood는
  "선언된 함수는 적는다", Telos는 "추론이 기본, 적으면 상한"으로 답했다. Cyber의 error set 결정 4(선언된 함수는 추론하지
  않음)는 Blood 쪽이다. Telos의 "적은 것은 상한"은 공개 API에만 적게 하는 중간안으로 볼 만하다.
- 임베딩: Telos는 실행 전에 필요한 effect 목록을 호스트에 준다. 이것은 tars-agent의 능력 함수 · 모듈 허용 목록
  (`project_embedding_module_allowlist.md`)과 같은 문제를 푼다. 지금 Cyber는 `use` 단계에서 모듈째 막는다. effect 목록이
  생기면 호스트가 함수 단위로 거절하고 이유(호출 경로)를 보여 줄 수 있다. 결정적 실행 · 예산 · `Paused`도 에이전트
  루프에 맞는 성질이다.
- `cyber check`의 제한 모드(`project_agent_skill.md` "결정할 것" 6)와도 닿는다. 능력을 effect로 표시하면 "컴파일 타임
  코드가 쓰는 능력"을 검사 단계에서 막는 근거가 된다.
- 테스트: 두 언어 모두 IO를 바꿔 끼우는 것을 effect의 첫 쓸모로 든다. Cyber 스크립트는 지금 `os` · `time`을 직접 부른다.
- 동시성: Cyber도 async 키워드 없이 `scope |s|:`와 fiber로 기다리는 일을 다룬다. 실행기를 바꿔 끼우는 결정적
  스케줄러(Blood `Tasks.Deterministic`, Telos 기본)는 Cyber에 없다.

## 다음

R 채널 설계 문서를 쓸 때 이 두 언어와 Koka · OCaml 5 effect handler · effect.ts(`Effect<A, E, R>`)를 한 비교표에 넣는다.
먼저 정할 것은 재개를 들일지다. 들이지 않으면 Blood형(암시적 인자), 들이면 Telos형(one-shot continuation)이고, 둘은 VM
비용이 크게 다르다.
