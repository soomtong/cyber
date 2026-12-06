# 0.5.10 이후 변경 (미릴리스)

0.5.10(2026-12-06) 뒤 master에 들어간 변경을 커밋 순으로 모은다. 다음 릴리스 노트와 `docs/docs.md` 매뉴얼 갱신의 원본이다.
사용자에게 보이는 동작이 바뀌는 커밋은 여기에 바로 적고, 언어 규칙이면 `docs/docs.md`에도 같이 적는다.
전체 발견 이슈 표는 `docs/study/10-findings-register.md`, 컴파일러 한계의 결정은 `docs/decisions/project_compiler_limits.md`.

## extern 바인딩의 시작 비용

`#[extern]` 함수가 있는 프로그램은 시작할 때마다 TinyCC로 C 접착 코드를 컴파일했다(`use os` 하나로 약 1 ms, libc 함수 약 50개).

- 표준 모듈(`os` · `math` 등)의 extern 함수는 프로그램이 처음 부를 때 묶는다(본문을 닿을 때 검사하는 `Chunk.lazy_bodies`와
  같은 표시). 세션(`persist_main`)의 뒤 eval이 처음 부르는 것은 그 eval이 묶는다.
- 인자가 정수 · `bool` · 포인터 · `float`이고(8개까지, `float`이 끼면 3개까지) 그런 값이나 아무것도 돌려주지 않는 서명은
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

## `[N]T{...}`의 원소 수 검사, 남은 문서 · 죽은 코드 정리

`docs/study/10-findings-register.md`의 "문서 · 잔재" 표에 남은 항목을 처리했다.

- 언어(깨지는 변경): `[N]T{...}`와 `var a [N]T = {...}`의 원소 수가 `N`과 다르면 컴파일 오류다: '`[4]int` takes 4 elements, found 1.
  Write `[N]T(v)` for `N` copies of `v`, or `[_]T{...}` to count the elements.' 전에는 타입이 조용히 원소 수로 바뀌어
  `[4]int{}`가 `[0]int`, `[2]int{1, 2, 3}`이 `[3]int`였다(O-16). 벡터의 원소도 같다: `var m [2][2]int = {{1, 2}, {3}}`은 전에
  컴파일되어 `m[1][1]`이 쓰레기 값을 읽었다. 타입이 힌트로만 주어진 자리(`{7} ** 3`의 `{7}`)는 원소 수로 정하고, 이제 `?`와 `!`를
  거쳐서도 그렇다: `var x ?[3]int = {0} ** 3`(전에는 'Can not find the symbol `**` for `?[3]int`')과 `![3]int` 함수의
  `return {5} ** 3`이 된다. 저장소 예제 · tars-agent 스크립트에는 걸리는 곳이 없었다. Fable 리뷰가 중첩 원소와 `?` · `!` 힌트를
  찾았다. CL_JIT · CL_LLVM을 앞에서 거르면서 죽은 `backend` 분기(`sema_resolve.zig`, `vm.zig`)도 지웠다.
- C API: `CL_LLVM` 백엔드도 `CL_JIT`처럼 'The LLVM backend is not supported. Use the bytecode VM (default).' 컴파일 오류다(전에는
  `error.TODO`). `cyber.h`의 `CLBackend`에 `CL_VM`만 구현됐다고 적었다. 주석 처리된 `cl_run_ready_tasks` 선언을 지웠다.
- 문서: `docs/docs.md` Vectors 절에 원소 수 규칙, `retry`의 `policy.delay(0)` panic. `docs/releases/0.5.7.md`의 "0.5.2에서
  시프트만"을 0.5.3으로. decisions의 `project_planned_features.md`(optional chaining 구현, 순환 탐지는 0.5.9부터),
  `project_error_sets.md`(Zig의 추론된 error set은 함수 포인터 · 재귀에서 컴파일 오류이지 `anyerror`로 물러나지 않는다),
  `project_embedding_module_allowlist.md`(`meta.load`는 0.5.10에서 불리고 deny 셋을 우회한다, O-14), `project_embedding_agent_loop.md` ·
  `project_tars_agent_runtime_review.md`(기본 로더 모듈에 `retry`), `docs/history/embedding_cli.md`(C API 수는 0.4.2 시점).
  tars-agent `docs/spec/08-cyber-implementation.md`: 표준 모듈 열다섯, `persist_main` 세션에서 메모리 상한을 턴마다 다시 거는 이유(S-7).
- 죽은 코드: `vm.h`의 NaN-boxing 매크로 전부와 쓰이지 않는 매크로, `value.zig`의 없는 `isFloat`를 부르던 함수 셋 · `getTag` ·
  "NaN tagging" 주석, `runtime.zig`의 `prepThrowError`, `vm.c`의 `SAVE_STATE` · `RESTORE_STATE`, parser의 `deps` 표와
  `Block.vars`, `BinaryExprOp.cast`(`cy.cy`의 같은 case도), `TokenType.mod_k`, sema가 만들지 않는 IR 코드 여섯(`ret_expr` ·
  `dumpBytecode` · `verbose` · `closure` · `vector` · `partial_vector`)과 그 처리, 읽는 곳 없는 `Inst` 임시 목적지 힌트 비트,
  `ct_inline.zig`의 주석 처리된 블록. 낡은 주석: `bc_gen.zig`의 "u8 register window"(`Reg`는 u16), `ir.zig`의 선형 배열 · C 백엔드
  설명, `examples/libcyber/bind_module.c`의 없는 `inject_module.c`. 'Unreachable statement.' 검사는 주석 대신 "도달하지 않는 문장을
  허용한다"는 설명을 남겼다.

## `http.Response`의 최종 URL과 리다이렉트, `spawn`으로 `Map` · 응답 주고받기

예제 `examples/site_checker.cy`(사이트 목록을 `spawn`으로 한꺼번에 점검)가 리다이렉트가 어디로 갔는지 보여 줄 수 없었고,
`spawn http.get(url)`이 컴파일되지 않았다.

- `Response.url`: 응답을 준 URL(리다이렉트를 따라간 끝, 없으면 요청 URL). Python `requests`의 `r.url`, reqwest
  `Response::url`, Go `resp.Request.URL`과 같다. 경로가 없으면 `/`가 붙는다(`http://h` → `http://h/`).
- `Response.redirects []http.Redirect`: 지나온 3xx마다 응답한 `url`, `status`, 이끈 곳 `location`(Python `r.history`에
  해당). `redirects=0`이나 본문이 있는 요청은 비어 있다.
- 이 URL들은 `user:password@`를 빼고, `Location`에 서버가 넣은 0x80 이상 바이트를 percent-encode한다(제어 문자가 없다).
  쿼리의 토큰 등 나머지는 그대로다.
- 깨지는 변경: 제어 문자(탭 제외)가 든 reason은 `error.BadResponse`다(터미널 escape 주입을 막으려고).
- `spawn`의 진입 함수가 겹쳐 실린 이름이면 인자 수로 고른다(`spawn http.get(url)`). 전에는 메시지 없는
  'AmbiguousSymbol'이었다. 인자 수가 같은 겹쳐 싣기는 '`spawn show(..)` can not choose between the overloads of `show` that
  take 1 argument. ...' 오류다(`fiber`도 같다).
- `Map[K, V]`를 `spawn`으로 보낸다(`K` · `V`가 보낼 수 있을 때, 키와 값을 받는 스레드 힙에 복사). `NoCopy`라 인자는 이동한다.
  `NoCopy`를 스스로 선언하지 않고 필드 때문에 `NoCopy`인 레코드(`Map` 필드를 가진 `http.Response` 등)도 필드별로 보낸다.
  전에는 'Cannot copy `http.Error!Response`, type member implements `NoCopy`.'(core 안 위치)였다.
- `Future.await()`가 `NoCopy` 결과를 꺼내 옮긴다. 같은 future를 다시 `await`하면 'The result of this future was taken by an
  earlier `await`.' panic. 복사되는 결과는 전처럼 매번 돌려준다.

## IP 주소(`net.IpAddr` · `net.Prefix`), `os.cache_dir`, `switch` 식 갈래의 `=> continue`

예제 `examples/ip_country.cy`(RIR 다섯 곳의 delegated 통계로 IP의 등록 국가 찾기)가 드러낸 빈 곳.

- `net.parse_ip(text) -> os.Error!IpAddr`: IPv4 · IPv6(`::ffff:1.2.3.4` 포함). 앞자리 0(`01.2.3.4`) · zone(`%eth0`)은
  `InvalidArgument`(Go `netip`과 같음). `text()`(RFC 5952 짧은 꼴), `<` · `<=` · `>` · `>=` · `==`(IPv4가 모든 IPv6보다 앞),
  `is_ipv4()` · `family()`, `add(n) -> ?IpAddr`(Python `ip + n`, 끝을 넘으면 `none`), `prefix(bits) -> os.Error!Prefix`.
- `net.parse_prefix('10.0.0.0/8') -> os.Error!Prefix`: 접두 뒤 비트는 지운다. `first()` · `last()` · `contains(ip)` · `bits()` ·
  `text()`.
- `os.cache_dir() -> ?str`: Go `os.UserCacheDir`와 같은 자리(macOS `~/Library/Caches`, Windows `LocalAppData`, 그 밖
  `XDG_CACHE_HOME`(절대 경로만) 또는 `~/.cache`).
- `switch` 식의 갈래가 값 대신 떠날 수 있다: `case 0 => continue`, `=> break`, `=> return x`, 또는 `return` · `break` ·
  `continue`로 끝나는 블록. 끝에 닿는 블록 갈래는 'A case of a `switch` expression gives a value, `case {cond} => {expr}`, or
  leaves with `return`, `break`, `continue` or a call that does not return, such as `panic`.' 오류(전의 'Assign switch statement requires a return case: ...'를 대신한다).
  모든 갈래가 떠나면 'A `switch` expression needs a case that gives a value, `case {cond} => {expr}`.'(전의 'Expected to
  infer target type.'). tree-sitter 문법도 받는다. 컴파일 타임 평가(`const`)에서는 아직 안 된다.
- 고친 것: 값 갈래 안의 점프(`case 3 => get(x) ?else continue`)가 결과 타입이 `str`처럼 메모리를 가지면 앞선 반복에서 옮겨 간
  값을 다시 해제했다(double free, 0.5.10은 segfault). `switch` 문에서 첫 갈래가 블록(`case 0:` · `case 0 => continue`)이고
  뒤 갈래가 `=> expr`이면 컴파일러가 panic했다.
- `IpAddr.add(n)`는 `int` 끝 가까운 `n`에서도 `none`을 준다.
