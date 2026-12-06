# 0.5.10 이후 변경 (미릴리스)

0.5.10(2026-12-06) 뒤 master에 들어간 변경을 커밋 순으로 모은다. 다음 릴리스 노트와 `docs/docs.md` 매뉴얼 갱신의 원본이다.
사용자에게 보이는 동작이 바뀌는 커밋은 여기에 바로 적고, 언어 규칙이면 `docs/docs.md`에도 같이 적는다.
전체 발견 이슈 표는 `docs/study/10-findings-register.md`, 컴파일러 한계의 결정은 `docs/decisions/project_compiler_limits.md`.

## extern 바인딩의 시작 비용

`#[extern]` 함수가 있는 프로그램은 시작할 때마다 TinyCC로 C 접착 코드를 컴파일했다(`use os` 하나로 약 1 ms, libc 함수 약 50개).

- 표준 모듈(`os` · `math` 등)의 extern 함수는 프로그램이 처음 부를 때 묶는다(본문을 닿을 때 검사하는 `Chunk.lazy_bodies`와
  같은 표시). 세션(`persist_main`)의 뒤 eval이 처음 부르는 것은 그 eval이 묶는다.
- 인자가 정수 · `bool` · 포인터 · `float`이고(6개까지, `float`이 끼면 3개까지) 그런 값이나 아무것도 돌려주지 않는 서명은
  Cyber에 들어 있는 트램펄린으로 부른다(`src/builtins/ffi_tramp.zig`). 그 밖의 서명(구조체 값, `f32`, 가변 인자, C가 부르는
  본문 있는 extern, extern 함수 포인터)만 TinyCC로 컴파일한다. 표준 모듈이 쓰는 서명은 모두 트램펄린이라 보통의 스크립트는
  TinyCC를 띄우지 않는다.
- 스크립트가 선언한 extern 함수는 전처럼 시작할 때 모두 묶는다(없는 심볼은 실행 전 실패).
- `use os` + `print(1)`: 9.6 ms · 11.1 MiB → 8.6 ms · 9.9 MiB(M1 Max, ReleaseSafe).

## 매뉴얼 · 에이전트 안내의 불일치 고침

`docs/study` 0.5.10 재작성에서 찾은, 문서가 실제 동작과 다른 곳을 고쳤다. 동작은 바뀌지 않았다.

- `docs/agent-guide.md`(`cyber doc --for-agents`): "Integer overflow wraps around."를 0.5.0부터의 동작('Integer overflow.' panic,
  `checked_*` · `wrapping_*`)으로, "A closure can only capture variables of type `^T` or `&T`."를 0.5.0부터의 값 복사 캡처로 고쳤다.
  예약어 줄에 `spawn` · `sink` · `const` · `begin` · `as` · `enum` · `trait`를 더했다.
- `docs/docs.md`:
  - `.?`의 panic 문구를 실제 'Expected active choice tag `1`, found `0`.'로 고쳤다(전에는 'Option is empty.'로 적힘).
  - 컴파일 타임 평가에서 부호 있는 정수의 넘침은 감기지 않고 'Integer overflow.' 컴파일 오류다. raw 정수만 감긴다.
  - "Generic types": `Any`는 함수 매개변수 타입이 될 수 없다('Expected type `Any`. Found `int`.'). `%T`를 쓴다. trait는 된다.
  - "Keywords": 예약어를 tokenizer와 맞춰 35개로 고쳤다(`begin` · `as` · `const` · `spawn` · `enum` · `trait` · `cstruct` ·
    `cunion` · `fnsym` · `scope` · `sink`가 빠지거나 문맥 키워드로 잘못 적혀 있었다). `struct` · `void` · `self` · `Self` ·
    `error`는 이름으로 쓸 수 있다.
  - "Changing a borrowed place through another name": 지역에 담은 borrow는 그 문장 뒤로 검사되지 않아, `^T`의 다른 이름으로
    바꾸면 해제된 메모리를 읽는다(틀린 값이나 프로세스 abort)는 것을 적었다. 결함은 `docs/study/10-findings-register.md` O-3.
  - 함수 값 · trait로 부른 `#[bind]` 함수가 닫힌 집합 밖 이름을 돌려주면 `else` 없는 `switch`에서 프로세스가 abort한다는 것을
    적었다(O-15).
  - "Allowing modules": 스크립트의 암묵적 `core`도 resolver에 `curUri` `main`으로 온다. 허용 표에 `core`가 없으면 모든 eval이
    실패한다.
  - "Denying raw pointers"의 표준 모듈 목록에 `retry`를 더했다(`is_std_module_uri`와 같게). `deny_ffi`의 목록은 `is_builtin`
    표시를 따르므로 `retry`가 없는 것이 맞다.
