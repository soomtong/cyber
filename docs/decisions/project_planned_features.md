# 매뉴얼의 Planned 항목 정리

2026-11-24. C 백엔드를 지운 뒤(`project_direction.md`) `docs/docs.md`에 남은 옛 흔적과 `Planned Feature` 표시를
검토했다. 어느 계획을 남기고 어느 계획을 뺄지는 사용자가 항목마다 골랐다.

## 검토 방법

- `docs/docs.md`에서 `Planned`, `not available yet`, `is planned`, `not implemented`, `will be supported`를 모두 찾았다.
- 표시가 붙은 기능이 실제로 구현됐는지 파서 · sema · 테스트(`src/test`)에서 확인했다. 표시가 붙은 기능 중 이미 구현된
  것은 없었다. 남아 있던 흔적은 C 백엔드를 말하는 문장이었다(소개의 "Compilation ahead-of-time to C", `extern`의 "static
  or runtime binding").
- 각 항목은 fork의 용도와 정체성에 비추어 따졌다. 용도는 스크립트 CLI와 에이전트 루프 임베딩이고, 정체성은 세 번째 단계
  언어다(`docs/study/11-design-principles-review.md` 2절).

## 결정 (사용자, 2026-11-24)

남기는 계획(매뉴얼에 `Planned Feature`로 남는다):

| 항목 | 매뉴얼 절 | 이유 |
| --- | --- | --- |
| Optional chaining `a?.b?.c` | Optionals | JSON 같은 중첩 데이터를 다루는 스크립트에 필요하다. 이번 질문 목록에 넣지 않아 그대로 둔다. 2026-11-29 구현(0.5.3, `project_optional_chaining.md`), 매뉴얼의 Planned 표시를 지웠다 |
| Named parameters · arguments | Functions | 인자가 많은 호출의 가독성. `docs/study/09` 로드맵 5단계. 2026-12-31에 빼는 계획으로 옮겼다(아래 "이름 붙인 인자를 뺀 이유") |
| `error` set 타입 | Error handling | 0.5의 표준 오류 어휘(설계 원칙 1.7 A)와 이어진다. 2026-11-30 구현(`project_error_sets.md`), 매뉴얼의 Planned 표시를 지웠다 |
| 더 많은 `Sendable` 타입 | Concurrency | 2026-12-31에 트레이트 객체 `^Dyn[T]`(`project_dyn_send.md`)와 클로저 `Func`(`project_closure_send.md`)까지 열었다. 남은 것은 `OpaqueFunc`와 클로저를 진입으로 쓰는 `spawn`. 박스 `^T`(`project_box_send.md`), `[]T` · `Array` · `Heap` · `Map`, 관리 필드가 있는 레코드 · choice, `@send`를 선언한 타입은 보낸다(`core.cy`의 `@sendable`) |
| Destructure import | Modules | 꼴을 `use { cos, pi } from 'math'`로 바꿔서 남긴다(전의 꼴은 `use { cos, pi } 'math'`) |

빼는 계획(매뉴얼에서 지우거나, 대신 쓸 방법만 남긴다):

| 항목 | 대신 쓰는 것 |
| --- | --- |
| `fmt`의 이름 있는 자리표시자 | 문자열 보간 `'%{name}'` |
| Line-join 리터럴 | `'''` · `"""` · 백틱 세 개의 여러 줄 리터럴 |
| 가변 문자열 `Str` | `str` 연산과 slice |
| `?else` 블록의 `break 값` | 식 꼴 `opt ?else 'empty'` |
| `+..` 슬라이스 | `arr[2..4]` |
| No parameter calls · Shorthand calls(내용 없는 절) | 없음 |
| `defer` | `@deinit`(값의 lifetime에 묶인 정리)과 `scope` 블록 |
| 반환값 구조 분해 `{x, y} := f()` | struct를 돌려주고 필드로 읽는다. 여러 값 반환은 이미 그렇게 안내하는 파싱 오류다 |
| 타입 템플릿을 제네릭 타입으로(`fn size(c MyContainer)`) | infer 파라미터 `c MyContainer[%T]` |
| 내장 `clone(a)`와 `@clone` 재정의 | 타입마다의 `clone` 메서드(`Array.clone`) |
| Weak reference | 부모의 인덱스나 키를 들거나 부모를 인자로 넘긴다. 순환은 버그로 본다 |
| `@check_cycles` 수동 호출 | 스레드 끝의 순환 탐지(이 결정 때는 매뉴얼만 약속하고 구현이 없었다. 구현은 0.5.9에서 들어갔다, F-43 · `project_ref_cycles.md`) |
| 할당마다 고르는 allocator | 기본 allocator(`mimalloc`) |
| `error` payload | 실패의 내용을 담은 struct · choice를 돌려주거나 호출자가 넘긴 `Diag`를 채운다(`json.Diag` 등) |
| Future chain `then_spawn` | future를 await하고 이어 가는 fiber |
| 스레드 사이 공유 메모리 · 채널 | `spawn`의 인자와 결과로 주고받는다 |
| 타입이 다른 future를 기다리는 `await` | 한 타입의 `Future.wait_any` |
| 스레드 상태 조회 | `await`가 결과와 panic을 받는다 |
| 언어 차원의 SIMD 벡터 타입 | 없음(런타임은 안에서 SIMD를 쓴다) |
| Sandbox 모드(전역 · 수동 메모리를 막는 언어 모드) | 호스트의 임베딩 옵션: `deny_raw_ptrs`, `deny_ffi`, `deny_spawn`, 모듈 허용 목록, 메모리 · 스택 상한, fuel · interrupt |
| `os.open_lib` | `#c.bind_lib(path)` 런타임 바인딩 |
| 이름 붙인 인자 `f(name: value)`(2026-12-31) | 기본값 필드를 둔 옵션 struct를 받고, 호출은 타입 이름 없는 리터럴 `f(x, {name: value})`를 넘긴다. 옵션이 없는 꼴은 인자 수가 다른 오버로드 |

## 바꾼 것

- `docs/docs.md`: 위 표대로 절과 문장을 지우거나 고쳤다.
  - 소개의 백엔드 문장은 바이트코드 VM과 임베딩 제어를 말하도록 고쳤다.
  - `Incomplete` 표시 안내는 `Planned`만으로 고쳤다(`Incomplete` 표시는 문서에 없었다).
  - Weak references 절은 Back references 절로 바꾸고 순환을 피하는 방법만 남겼다.
  - Cloning 절은 `clone` 메서드로, `fn size(c MyContainer)` 예는 `MyContainer[%T]`로 바꿨다.
  - Planned concurrency features 절에는 남긴 계획 하나와, 계획하지 않는 것의 대안 목록을 두었다.
- `os.open_lib`: 선언(`src/std/os.cy`의 `type DynLib`과 `open_lib`)과 바인딩(`src/std/os.zig`의 `openLib`)을 지웠다.
  호출하면 'TODO' panic이 나던 함수다. `docs/api.json`에서도 뺐다.
- C 백엔드 흔적: `MEMORY.md`, `project_direction.md` 첫 줄, `project_coroutines.md`의 "AOT 미지원 · 남은 것",
  `docs/study`의 해당 줄에 C 백엔드를 지웠다는 사실을 덧붙였다. `docs/study`는 당시 커밋의 기록이라 본문은 고치지 않고
  덧붙이기만 했다. `docs/history`, `docs/specs`, `docs/releases`의 지난 기록은 그대로 둔다.

## 남긴 것 · 알아 둘 것

- `src/std/os_ffi.zig`는 어디에서도 import하지 않는 파일이다(`os.zig`의 import가 주석). `ffiBindLib`이 옛 `open_lib`의
  구현 후보였다. 지우는 것은 따로 정한다.
- `sema_expr.hook_names`에 `@clone`이 있지만 컴파일러가 부르는 곳은 없다. 스크립트가 `@clone`을 선언할 수 있게 하는
  이름일 뿐이라 이번에는 두었다.
- 남긴 계획 중 destructure import는 꼴이 바뀌었으므로 구현할 때 `from`을 문맥 키워드로 둘지 예약어로 둘지 정해야 한다.
  `json.from` 함수와 `regex.cy`의 지역 변수 `from`이 있어 예약어로 하면 둘을 고쳐야 한다. 컬렉션 식의 후보 꼴
  `[]int{x * 2 from xs |x| if x > limit}`도 같은 낱말을 쓴다(`docs/study/11-design-principles-review.md` 3.4 D,
  2026-11-24 사용자 결정. 넣을지는 아직 정하지 않았다). 그러면 destructure import와 컬렉션 식이 같은 문맥 키워드를 나눠
  쓰게 된다.
- destructure import의 중괄호는 안쪽을 띄운다(`use { cos, pi } from 'math'`, 2026-11-24 사용자 결정). 포매터의 "중괄호
  안쪽은 붙인다"는 규칙의 유일한 예외이고, 구현할 때 `cyber fmt`가 함께 따라야 한다(`project_fmt_brace_style.md` 결정
  절).

## 이름 붙인 인자를 뺀 이유 (사용자, 2026-12-31)

Swift · Objective-C · Win32 API처럼 인자가 길게 늘어지는 API에는 이름 붙인 인자가 쓸모 있지만, 스크립트 CLI의 함수는
그렇지 않다고 보았다(사용자 말: "우리가 쓰는 스크립트 정도는 괜찮지 않을까").

- kwargs의 쓸모(이름으로 부르기, 순서 무관, 생략하면 기본값)는 옵션 struct 관용구가 이미 준다. std 열 몇 모듈의 `opts`
  함수 약 50개와 예제가 모두 이 꼴이다(`http.get(url, {timeout: ...})`, `n.fmt(.dec, {sep: ','})`). tars-agent spec 03의
  "생략할 수 있는 인자"도 같은 꼴이다(필수 인자 + 마지막 옵션 구조체).
- 남는 것은 필수 인자의 라벨(`dist(x0: 10, ...)`)뿐인데, 가독성 문제이고 할 수 없는 일이 아니다. 같은 타입의 인자를
  바꿔 넣는 실수는 newtype(`project_branded_types.md`)으로 막는다.
- 넣는 비용은 버그가 많은 자리에 떨어진다: 오버로드 선택(N-244, N-272, N-274, N-275, N-282), 평가 순서(이름으로
  순서를 바꿔도 적은 순서대로 평가, N-80 · N-223), 이름이 없는 함수 값 타입 `fn(int, int)`, 인자 수로 오버로드를 고르는
  `spawn` · `fiber`, cte, LSP · 포매터 · tree-sitter.

바꾼 것:

- 오류 문구: `f(3, b: 1)`(sema와 cte)과 Python 꼴 `f(3, b=1)`(파서)이 같은 문구 'Cyber has no named arguments. Pass
  `b` by position. A function with optional settings takes a struct with default field values, and the call passes
  `{b: ...}`.'를 낸다(`Parser.named_arg_msg`, `sema_call.reportNamedArg`). 전에는 'A call cannot have named
  arguments.', cte는 N-296의 'This compile-time expression is not supported: `namedArg`.', 파서는 'Expected `)`.'였다.
  `spawn f(a: 1)` · `fiber f(a: 1)`도 파서가 같은 문구를 낸다(전에는 'A `spawn` call cannot have named arguments.').
  쉼표 뒤의 `=`(`f(a,=1)`)는 이름으로 보지 않고 'Expected `)`.'로 둔다.
- 알아 둘 것: 타입을 부르는 꼴(`P(x: 1)`)도 같은 문구다. 파서는 callee가 타입인지 모르고, struct는 `P{x: 1}`로 만든다.
- 파서는 `f(name: value)`를 계속 받는다(`namedArg` 노드). 위 문구를 내려면 필요하고, 포매터도 이 노드를 안다.
- 매뉴얼 "Named parameters" 절은 옵션 struct 관용구를 보여 주는 절로 바꾸고, "Function calls" 절의 Planned 예를 지웠다.
- 다시 볼 때: std에 필수 인자가 넷 넘게 같은 타입으로 이어지는 API가 생기면.
