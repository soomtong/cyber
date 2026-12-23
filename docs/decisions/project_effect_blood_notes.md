# Blood의 effect(서비스) 설계 메모 (2026-12-23)

상태: [미착수] 조사만 함. effect 시스템 R 채널 설계(HANDOFF의 "B안: 암시적 context 파라미터")를 쓸 때 입력으로 쓴다.

## Blood의 설계

Blood(anomalyco)는 effect를 "서비스"라고 부른다. 출처는 `docs/guide/effects.md`와 `skills/blood/references/language.md`의
"Services" 절(dev 브랜치, v0.0.19, 2026-12-23 조회).

- 시그니처: `fn f(x: T) -> U needs { S } fails { E }`. `needs`는 서비스나 묶음(bundle)이고 layer · 값 · 일반 함수는 올 수 없다.
  `fails`는 오류 타입이다. 테스트는 `fails`를 추론한다.
- 서비스 선언: `pub service Greeter default Greeter.Plain { fn greet(name: str) -> str; }`. 구현은
  `pub layer Greeter.Plain: Greeter { ... }`, 묶음은 `pub bundle Quiet = { ... }`.
- 사용: 본문에서 서비스 연산을 바로 부른다(`std.sys.Clock.now()`). 함수는 쓰는 서비스를 `needs`에 적어야 한다.
- 제공: 뿌리(`main`, 테스트)에서 `provide { L } { ... }`. 블록 하나가 의존 순서를 정렬하고 상태 있는 layer는 역순으로 정리한다.
  감싸는 layer(`layer S.Wrap: S needs { S }`)를 겹칠 수 있다. `provide { std.sys.Host }`는 뿌리 전용 묶음이고, `main`은
  `provide` 없이 기본 layer를 받을 수 있다.
- 오류: `fails`는 `needs`와 따로다. `fail X`로 내고 `?`로 전파, `??`로 기본값, `try { } catch { E => ... }`로 처리한다.
  처리하지 않은 실패는 진단(`unhandled_failure`)이다.
- IO: 호스트 IO가 서비스다(`std.sys.Fs`, `Stdio`, `Net`, `Clock`, `Env`). 테스트는 `std.sys.MemFs`, `Clock.Fixed`로 바꿔 끼운다.
- async 키워드가 없다. 동시성은 구조적(`scope`, `all`, `race`, `race_ok`, `fork`)이고 작업 실행기도 서비스(`std.tasks.Tasks`,
  `PoolTasks`, `Tasks.Deterministic`)다. 취소는 `CancelToken`. `defer` · `errdefer`는 구조적 탈출에서 돌고 trap에서는 건너뛴다.

## Cyber와 닿는 곳

- E 채널: Cyber의 error set(`project_error_sets.md`)이 `fails`에 해당하고 구현됐다. Blood는 `fails`를 `->` 뒤에 따로 적고,
  Cyber는 반환 타입 앞의 `E!T`로 적는다.
- R 채널: 지금 Cyber는 서비스 trait + `Env` struct를 직접 넘기는 관용구(A안)다. Blood와의 차이는 "넘기는 코드를 컴파일러가 대신
  쓰고 시그니처에 적게 하는 것"이다. B안을 설계할 때 `needs` 표기, 뿌리에서만 `provide`, 서비스의 기본 layer가 구체적 선례다.
  `project_error_sets.md`가 R 채널로 미룬 질문(합집합, 추론, 다형성, 시그니처에 싣기) 중 Blood는 "선언된 함수는 적는다, 테스트만
  추론"으로 답했다. Cyber의 error set 결정 4(선언된 함수는 추론하지 않음)와 같은 방향이다.
- 임베딩: tars-agent의 능력 함수와 모듈 허용 목록(`project_embedding_module_allowlist.md`)은 "호스트가 layer를 provide한다"로 읽을 수
  있다. 호스트가 `Fs`를 주지 않으면 `needs { Fs }` 함수는 컴파일 단계에서 막힌다. 지금은 `use` 단계에서 모듈째 막는다.
- 테스트: `MemFs` · `Clock.Fixed` 같은 바꿔 끼우기는 스크립트 CLI 테스트에 바로 쓸모가 있다. Cyber 스크립트는 지금 `os` · `time`을
  직접 부른다.
- 동시성: Cyber도 async 키워드 없이 `scope |s|:`와 fiber로 기다림을 다룬다(`agent-guide.md`의 Modules 절). 실행기를 서비스로
  바꿔 끼우는 것(`Tasks.Deterministic`)은 Cyber에 없다. 결정적 테스트에 쓸 만하다.

## 다음

R 채널 설계 문서를 쓸 때 Koka · OCaml 5 effect handler · effect.ts(`Effect<A, E, R>`)와 함께 비교표에 넣는다. 이번에 읽은 문서에서는
handler의 재개(resume)를 보지 못했다. 서비스 · layer · `provide`는 의존성 주입에 가까운 형태다. 재개가 정말 없는지 확인되면
"재개 가능한 effect를 들이지 않는 쪽"의 선례로 볼 만하다.
