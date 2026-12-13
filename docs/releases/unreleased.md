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

## `split_once` · `strip_prefix`, `Set`의 집합 연산

JS · Node · numpy 대비 검토(`docs/decisions/project_std_gap_js_numpy.md`)의 1순위.

- `str.split_once(sep) -> ?StrSplit`(`before` · `after`, Rust `split_once`, Go `strings.Cut`), `split_once_last(sep)`(Rust
  `rsplit_once`). 빈 `sep`은 맨 앞(`split_once_last`는 맨 뒤)에서 자른다.
- `str.strip_prefix(p) -> ?str` · `strip_suffix(p) -> ?str`(Rust): 한 번 떼거나, 없으면 `none`.
- `Set`: `union` · `intersection` · `difference` · `symmetric_difference`(새 집합), `is_subset` · `is_superset` · `is_disjoint`.
  인자는 `&Set[T]`(`a.union(&b)`).
- core에 새 타입 이름 `StrSplit`이 생겼다. 같은 이름의 사용자 타입은 그 모듈에서 core 것을 가린다.

## 새 모듈 `encoding`: base64 · hex

- `encoding.base64_encode(s | bytes, {url, pad})` · `base64_decode(text, {url}) -> encoding.Error![]byte`,
  `hex_encode(s | bytes, {upper})` · `hex_decode(text) -> encoding.Error![]byte`. RFC 4648 표준 · URL-safe 알파벳.
- 디코딩은 패딩을 있든 없든 받고 ASCII 공백(줄바꿈 포함)을 건너뛴다(PEM · MIME · `xxd -p`). 오류는 `InvalidCharacter` ·
  `InvalidLength` · `InvalidPadding`. 마지막 글자의 남는 비트는 검사하지 않는다(Go · Python · JavaScript와 같음).
- 커널은 Zig(`src/std/encoding.zig`), Python `base64`와 대조(무작위 300건, 리뷰의 15만 7천 건)가 같다.

## 새 모듈 `hash`: SHA-2 · SHA-3 · BLAKE3 · MD5 · SHA-1, HMAC

- `hash.sha256(data)` · `sha512` · `blake3` · `sha1` · `md5` · `hash.digest(alg, data)` → `hash.Digest`(`bytes`, `hex()`,
  `print`은 hex). `hash.Algorithm`: `md5` `sha1` `sha224` `sha256` `sha384` `sha512` `sha3_256` `sha3_512` `blake3`.
- `hash.Hasher(alg)`: `update`(str · bytes) 후 `finish`, `finish` 뒤에도 이어 갱신. `hash.file(alg, path) -> os.Error!Digest`는
  64 KiB 블록으로 읽는다.
- `hash.hmac(alg, key, msg)`(RFC 2104, `.blake3`는 panic), 상수 시간 비교 `digest.matches(hex)` · `hash.equal(&a, &b)`.
- `Hasher`는 `NoCopy`(복사하면 상태를 공유하게 되므로 `=`는 이동), `h.clone()`으로 같은 지점에서 갈라진다. 바이트끼리
  상수 시간 비교 `hash.equal(a [&]byte, b [&]byte)`(base64 서명용).
- 커널은 Zig `std.crypto`(`src/std/hash.zig`). Python `hashlib` · `hmac`와 대조(무작위 120건, 리뷰의 8개 알고리즘 × 72개
  크기)가 같다.

## 새 모듈 `url`

- `url.parse(text) -> url.Error!Url`(RFC 3986): `scheme`(소문자) · `user` · `password` · `host`(IPv6는 괄호 없이) · `port` ·
  `path` · `query` · `fragment`. 퍼센트 인코딩은 그대로 두고, 없는 부분은 `none`이라 `text()`가 같은 글을 돌려준다. 상대
  참조(`/a`, `../b`, `#f`)도 읽는다. 오류 `InvalidCharacter` · `InvalidScheme` · `InvalidPort` · `InvalidEscape`.
- `u.join(ref)`: RFC 3986 5.2 해석(5.4절 예 전부 테스트), `port_or_default()`, `params() -> Query`.
- `url.Query`(`get` · `get_all` · `has` · `add` · `set` · `remove` · `text()`, HTML 폼 인코딩), `parse_query`,
  `encode_component` · `decode_component`.
- 괄호 없는 host의 `:`(`h:80:90`, `::1`), `[]`, IPvFuture는 `InvalidCharacter`. host 없이 `//`로 시작하는 path는
  `text()`가 앞에 `/.`를, 첫 segment에 `:`가 있으면 `./`를 붙인다(다시 읽어 host나 scheme이 되지 않게, WHATWG ·
  RFC 3986 4.2). 상대 base의 `join`은 상대 경로를 준다(`a/b` + `../c` → `c`, Python `urljoin`).
- Cyber로만 썼다(`src/std/url.cy`).

## 새 모듈 `glob`, `path.relative`, `os.hostname` · `home_dir`, `random.uuid4`

- `glob.glob(pattern) -> []str`: 정렬된 경로(Python `glob.glob(recursive=True)` · Node `fs.glob` · Bun `Glob`). 끝 `**`는
  아래의 파일까지, 끝 `/`는 디렉터리만(`/`를 붙여). `**`는 숨은 디렉터리와 디렉터리 링크로 들어가지 않는다(bash · Node).
  읽지 못한 디렉터리는 건너뛰고 오류를 내지 않는다. 깨진 링크도 이름으로 찾는다.
- `glob.match(pattern, name)`: `*` `?` `[a-z]` `[!x]` `{a,b}` `**` `\`. 와일드카드는 이름 앞 `.`에 맞지 않는다(`ls` · bash).
  쉼표 없는 `{a}`와 닫히지 않은 `[` · `{`는 글자 그대로. 이어진 `**`는 하나로 접고, 매칭은 메모로 다항 시간.
  `glob.expand_braces`, `glob.match_name`(한 이름). 한 이름 매칭은 앞 `.` 규칙을 빼면 Python `fnmatch`와 무작위 3000건
  대조가 같다.
- `os`에 두지 않은 이유: `os`가 패턴 코드를 실으면 `use os`만 하는 스크립트의 시작이 ReleaseSafe에서 8.0 → 8.9 ms.
- `path.relative(base, target) -> ?str`(Go `filepath.Rel`, 문자열만 읽음).
- `os.hostname()`, `os.home_dir() -> ?str`(Go `os.UserHomeDir`).
- `random.uuid4()`: RFC 9562 버전 4, 안전한 난수.

## 새 모듈 `term`: 터미널 색 · 크기

- 안쪽 조각이 끈 속성은 바깥 스타일이 다시 켠다(`blue('a ' + red('b') + ' c')`의 `c`는 파랑, chalk 방식).
- `strip`은 CSI · OSC · DCS 문자열과 짧은 시퀀스(`ESC ( B`, `ESC 7`)를 지우고, 끊긴 CSI는 끊은 바이트를 남긴다.

- `term.style(text, {fg, bg, bold, dim, italic, underline})`, `style(text, s, .stderr)`, 줄임 `red` · `green` · `yellow` ·
  `blue` · `gray` · `bold` · `dim`. 스트림이 색을 보여 주는 터미널일 때만 escape를 쓴다: `NO_COLOR` → 끔, `FORCE_COLOR` → 켬,
  `TERM=dumb` → 끔, 그다음 터미널인지(Windows는 콘솔 VT를 켠다). 각 속성은 따로 끈다(`39` · `22` ...).
- `term.paint`(항상 escape), `term.strip`(CSI · OSC 제거), `term.color_enabled(stream)`.
- `term.size() -> ?Size{columns, rows}`(`COLUMNS` · `LINES` 먼저, 그다음 ioctl · 콘솔 API), `term.width()`(없으면 80).

## 고친 것: 파일의 마지막 문서 주석

`cyber doc --api`와 `docs/api.json`이 파일의 마지막 `--|` 주석이 붙은 선언의 설명을 버렸다(`cy.ParseResult.stmt_docs`).
`cli.repl_read_line`, `test.eq_near`, `random.token_hex` 등이 설명을 되찾았다.

## 고친 것: `os.unset_env` 뒤의 `os.cmd`

시작 때부터 있던 변수를 `os.unset_env`로 지운 뒤 처음 `os.cmd` · `os.exec`를 부르면 'attempt to use null value'로
abort했다(`os.unset_env('HOME')!` 다음 `os.cmd({'echo', 'hi'}).read()!`). Zig `Io.Threaded`가 시작 때 길이로 environ을
늦게 훑는데, `unsetenv`가 원래 배열을 제자리에서 당긴 뒤였다. Io를 만들 때 바로 훑는다(`src/stdx/stdx.zig`).

## 새 모듈 `toml`

API 빈틈 3순위의 셋째(결정 `docs/decisions/project_std_toml.md`). TOML 1.1.0(인라인 테이블 여러 줄 · 끝 쉼표, `\x` ·
`\e`, 초 생략)을 읽고 쓴다.

- `json`과 같은 꼴: `toml.parse(text) -> Table`, `toml.decode(T, text)`, `toml.to(T, v)`, `toml.from(x)`, `toml.encode(x)`,
  `toml.stringify(t)`. `toml.Value`는 TOML 타입마다 case가 있다(날짜시각 넷 포함).
- 날짜시각: 오프셋 있는 값은 `time.DateTime`(또는 `toml.OffsetDateTime`), 지역 날짜는 `time.Date`, 지역 날짜시각과 시각은
  `toml.LocalDateTime` · `toml.LocalTime`(`time`에 없다).
- `decode`는 struct 필드가 받지 않은 키를 `diag.unknown`(`$.servers[1].prot`)에 모은다(Go `Undecoded`).
- 쓰기는 값만 쓴다. 읽은 문서의 주석 · 서식은 남지 않는다. `stringify`는 손으로 만든 문서에 같은 키가 둘이거나
  시각 · 오프셋이 범위 밖이면 `error.Type`.
- 맨 앞 BOM은 건너뛴다. 연도 0000과 윤초 `:60`은 `time`이 담지 못해 `Syntax`.
- 순수 Cyber(`src/std/toml.cy`). `toml-test`의 1.1 사례 720개(valid 218 · invalid 502)를 모두 통과한다
  (`src/test/assets/toml-test`, `modules/toml_suite.cy`). `use toml`은 `time`까지 실어 시작에 약 3 ms가 더 든다.
  225 KB 문서를 ReleaseSafe로 95 ms에 읽는다.

## 새 모듈 `csv`

- `csv.parse(text) -> csv.Error![][]str`(RFC 4180, 따옴표 칸의 `,` · 줄바꿈 · `""`, `\n` · `\r\n` · `\r`, 빈 줄 건너뜀, BOM
  제거, 따옴표로 시작하지 않은 칸의 `"`는 글자), `csv.format(rows)`, 한 줄 `csv.format_row(fields)`.
- `csv.decode(T, text) -> []T`: 헤더 이름으로 구조체 필드를 채운다(`str` · `bool` · 정수 · 실수 · enum · 그 옵션). 빈 칸은
  옵션이면 `none`, 기본값이 있으면 기본값. `csv.encode(records)`는 헤더와 함께 쓴다(`json.decode` · `json.from`과 같은 모양).
- `csv.Options`: `sep` · `quote` · `comment` · `trim` · `crlf`. 오류 `Syntax` · `FieldCount` · `MissingField` · `Type`,
  `csv.Diag`(줄 · 열 이름 · 이유).
- Cyber로만 썼다(`src/std/csv.cy`). Python `csv`와 무작위 3000건 대조(읽기, 왕복, 쓴 글자까지)가 같다. 9 MB · 20만 줄에서
  ReleaseSafe `parse` 0.27초, `decode` 0.8초, `encode` 0.8초(Python `csv.reader` 0.12초).
- `trim`은 구분자인 탭 · 공백을 먹지 않는다. `r64`는 2^64 - 1까지 읽는다. `sep` · `quote` · `comment`가 ASCII가 아니거나
  같거나 줄바꿈이면 panic. 같은 이름의 헤더가 둘이면 앞 열.

## 고친 것: 빌림을 거친 `xs.* += x`

`&&[]T` 매개변수의 `xs.* += x`가 append가 아니라 `xs.* = xs.* + x`로 슬라이스 전체를 복사했다(10만 번에 2.5초, 이제
`append`와 같은 26 ms). `op=` 메서드를 찾는 자리에 `.*`를 더했다(`src/sema_call.zig`). `str`의 `s += t`는 여전히 새 문자열을
만든다: 많은 조각은 `[]str`에 모아 `join('')` 한다(docs.md 슬라이스 절).

## 새 모듈 `binary`

- `binary.read(T, data, at, endian)`, `binary.write(data, at, value, endian)`, `binary.append(&&buf, value, endian)`: `byte` ·
  `r16` · `r32` · `r64` · `i8` · `i16` · `i32` · `int` · `f32` · `float`, `.little` · `.big`(한 바이트 타입은 생략, 여러 바이트
  타입에 빠지면 컴파일 오류). 범위 밖은 panic('4 bytes at 1 do not fit in 3 bytes.').
- `binary.Reader(data)`: `read(T, endian)` · `take(n)` · `skip(n)` · `pos` · `remaining()`, 끝나면 `error.EndOfData`(움직이지 않음).
- 이름은 사용자 결정(`bytes`는 지역 변수 이름과 자주 겹친다). Go `encoding/binary`, Python `struct`, Node `Buffer`, Zig
  `std.mem.readInt`. Cyber로만 썼다(`src/std/binary.cy`).
- `Reader.take_until(b)`(NUL 종료 문자열, 줄) · `rest()`. `pos`가 데이터 밖이면 모든 읽기가 `EndOfData`. Reader와 `take`의
  결과는 데이터의 바이트를 공유한다. `symbol`은 컴파일 오류.

## 새 모듈 `compress`

- `compress.gzip(data)` · `gunzip(data)`, `compress.pack(format, data[, level])`(gzip · zlib · deflate, 레벨 1 ~ 9),
  `compress.unpack(format, data[, limit])`(그 셋과 zstd · xz), 첫 바이트로 형식을 찾는 `compress.unpack(data)` · `detect`.
- 이어 붙인 gzip 멤버는 이어서 푼다(`gunzip`처럼). 풀기는 1 GiB(`DefaultLimit`)에서 `error.TooBig`(압축 폭탄),
  형식이 아니거나 잘리거나 깨지면 `error.Corrupt`. zstd · xz 쓰기는 panic.
- 커널은 Zig `std.compress`(`src/std/compress.zig`). 출력은 시스템 `gunzip`으로 풀리고, 압축률은 zlib과 비슷하다.
- gzip CRC32 · zlib Adler32를 검사하고(Zig std는 비교하지 않음), xz는 한도 안의 메모리로 풀며 잘린 스트림을
  `Corrupt`로 본다. 이어 붙인 xz 스트림, 8 MiB를 넘는 zstd 창(128 MiB까지), gzip 뒤 0 패딩을 읽는다.
- zstd · xz의 내용 체크섬은 아직 검사하지 않는다. `.lzma`와 BCJ 필터는 `Corrupt`. 음수 한도는 panic.

## 고친 것: `f() !else local`의 double free

`x := f() !else data`처럼 기본값이 관리 값(`[]T` · `str` 등)을 담은 지역이면 복사하지 않아 끝에 'Double free.'로
멈췄다. `?else`처럼 복사한다(`src/sema_expr.zig`의 `unwrap_res_or`).

## 신호 처리: `os.trap`

- `os.trap({.interrupt, .terminate}) -> Trap`: 살아 있는 동안 그 신호가 프로세스를 끝내지 않고 적힌다. `trap.try_wait()`
  (기다리지 않음) · `wait()` · `wait(timeout)`(신호에 깨는 잠)으로 받는다. `Trap`이 사라지면 앞의 동작으로 돌아간다.
  `Trap`이 여럿이면 저마다 받는다. Go `signal.Notify`, 셸 `trap`.
- `os.Signal`: `interrupt` · `terminate` · `hangup` · `quit` · `user1` · `user2` · `window_change`.
- `os.pid()`, `os.send_signal(pid, signal)`(`error.NotFound` · `PermissionDenied`, Windows는 `terminate`만).

## `time.await_timeout`, `Future.await_all`

- `time.await_timeout(fut, d) -> TimeoutError!T`: `d` 안에 끝나면 결과, 아니면 `error.TimedOut`(core의 `TimeoutError`,
  tokio `timeout`, Python `asyncio.wait_for`). spawn 스레드는 시간이 지나도 돌고(프로그램이 끝나면 멈춤) Future는 다시
  `await`할 수 있다. fiber 안에서는 fiber만 기다린다. `!T` 함수의 Future면 `!!`로 둘을 푼다.
- `Future.await_all(futs) -> []T`: 목록 순서의 결과(JS `Promise.all`). `NoCopy` 결과는 컴파일 오류.
- 고침: 타이머가 든 `Future.wait_any`(`time.after`)가 큐에 남은 spawn 태스크를 직접 돌려 시간이 지나도 깨지 않던 것.

## `net`: Unix 도메인 소켓과 UDP

- `net.connect_unix(path) -> Conn`, `net.listen_unix(path) -> Listener`(TCP와 같은 타입). 경로가 있으면
  `error.AddressInUse`, 닫아도 파일은 남는다(`os.remove_file`). 경로가 길면 `error.NameTooLong`.
- `net.udp_bind(host, port) -> UdpSocket`: `send_to(data, host, port)`, `recv_from(buf) -> Datagram`(`size` · `host` ·
  `port`), `set_timeout`, `port`, `close`. `buf`보다 긴 데이터그램은 잘린다.
- Unix 소켓 리스너의 `port()`는 0(전에는 없던 경우).

## `http.download`

- `http.download(url, path[, opts]) -> Error!Response`: 2xx 본문을 메모리에 담지 않고 파일로 쓴다(`res.size`). 다른
  상태와 204는 파일을 건드리지 않고, 본문은 `res.body`에 담는다. `path` 옆의 고유 이름 `.cyber-*.part`에 쓰고 끝나면
  이름을 바꿔, 실패하면 `path`가 그대로이고 같은 `path`로 동시에 받아도 섞이지 않는다. `path`가 디렉터리면
  `error.IsADirectory`, 장치 · 파이프 · symlink면 `error.InvalidArgument`(요청 전에). 200 MB 다운로드의 최대 RSS는
  14 MB(ReleaseSafe), `get`은 본문 크기만큼.
- `Response.size` 필드가 늘었다. `request`에서는 `body`의 바이트 수다.
- 시간 제한과 응답 완료가 겹칠 때, 이미 끝난 응답을 버리고 `error.TimedOut`을 돌려주던 것을 끝난 응답을 돌려주게 고쳤다.

## 결과를 돌려주는 future의 시간 제한을 한 겹으로

- 깨지는 변경: `time.await_timeout(fut Future[%E!%T], d) -> (TimeoutError || E)!T`. 결과를 돌려주는 함수의 future는
  시간 초과와 그 오류가 한 결과로 나와 `!` 하나로 푼다. 전에는 `TimeoutError!(E!T)`라 `!!`였고, 이제 `!!`는 컴파일
  오류다. 열린 `!T`면 `!T`.
- 템플릿 매개변수가 `error`로 묶인 합집합(`TimeoutError || E`, `E = error`)은 `error`다. 직접 쓴 `E || error`는 그대로
  컴파일 오류.
- 깨지는 변경: 템플릿 오버로드 여럿이 인자에 맞으면 선언 순서가 아니라 더 좁은 꼴이 이긴다(`?%T`가 `%T`보다,
  `Future[%E!%T]`가 `Future[%T]`보다, `fn(T) -> ?%U`가 `fn(T) -> %U`보다). 컴파일 타임 호출도 같다. 전에는 먼저 선언된
  쪽이 골라졌다. 좁은 꼴은 infer 매개변수를 다시 infer하는 꼴로 쓴 것만이다(`float`이나 `?T`는 아님).

## Windows에서 고친 `net`

- Windows 시험 PC에서 처음 돌려 찾은 것: `net`의 Windows 이름 찾기 분기가 컴파일되지 않았다(`rc =` 선언 누락, 교차
  빌드로는 잡히지 않음). 그래서 Windows에서 `net` · `http`가 전부 쓸 수 없었다.
- `connect_unix`: Windows는 없는 경로도 `ConnectionRefused`로 돌려줘, 파일이 없으면 `error.NotFound`로 맞췄다.
- `UdpSocket.send_to`: 너무 큰 데이터그램이 Windows에서 `error.Unknown`이던 것을 `error.InvalidArgument`로.
- `udp_bind('::', ...)`: Windows는 IPv6 소켓이 기본으로 IPv6 전용이라 IPv4 주소로 보내지 못했다(`Unreachable`).
  모든 플랫폼에서 `IPV6_V6ONLY`를 꺼 `'::'` 소켓이 IPv4도 주고받는다(Linux `bindv6only` 설정과 상관없이).

## 고친 것: 압축 블록이 든 zstd 응답 본문

`Content-Length`나 chunked로 온 `Content-Encoding: zstd` 응답에서 FSE 표를 실은 압축 블록이 64바이트보다 길면
`http.get` · `request` · `download`가 `error.BadResponse`였다(547바이트 텍스트를 `zstd`로 압축한 223바이트 본문도). zstd는
입력 버퍼에서 표를 2048바이트까지 한 번에 엿보는데, 본문 reader의 버퍼가 Zig `std.http`의 `fetch`처럼 64바이트였다.
2048바이트로 늘렸다(`src/std/http.zig`). raw · RLE 블록과 기본 표를 쓰는 짧은 본문은 전에도 풀렸다.

## 고친 것: 소켓을 기다리는 스레드가 프로그램 끝을 막던 것

- `spawn` 스레드가 `accept` · `read` · `write` · `recv_from` · `send_to` · `connect`나 `http` 요청에서 기다리는 동안 main이
  끝나거나 panic하면 프로세스가 끝나지 않았다(panic 문구도 나오지 않음). 이제 그런 스레드는 약 100 ms 안에 멈춘다. 호스트의
  `cl_vm_interrupt`도 같다. `net`의 소켓은 모두 non-blocking이고 대기를 100 ms씩 끊어 돌며 루프가 멈춤을 본다(`poll` ·
  `WSAPoll`). `http`는 시간 제한이 없어도 요청을 작업 스레드에서 돌리고 100 ms마다 멈춤을 본다. 이름 찾기(`resolve` 등)와
  사용자 FFI 호출은 끊지 않는다.
- 깨지는 변경: `Conn` · `UdpSocket`의 `set_timeout`은 그 핸들에만 걸린다. 전에는 `spawn`으로 옮긴 연결의 한쪽에서 바꾸면
  `SO_RCVTIMEO`라 다른 쪽도 바뀌었다. 1000년 넘는 시간은 시간 제한 없음이다(전에는 `read`가 'The duration is out of range.' panic).
- Windows `AF_UNIX`에서 `spawn`으로 넘긴 리스너가 받은 연결을 닫을 때 상대가 EOF를 못 받고 멈추던 것(60번 중 11번)도 사라졌다.
- 결정 `docs/decisions/project_net_stop_waits.md`.

## 기다리는 API의 이름과 `Duration`의 자리

동기 꼴 함수 하나에 동시성은 부르는 쪽이 고른다는 규칙을 적었다(`docs/decisions/project_io_blocking_model.md`). 이름은
기다리는 것이 맨 동사, 기다리지 않는 것이 `try_`, 시간 제한은 `Duration`이다. 깨지는 변경:

- `os.Trap.caught()`는 `try_wait()`, `Trap.wait_ms(ms)`는 `Trap.wait(timeout)`(`time.Duration`, 밀리초로 올림, 0 이하는
  기다리지 않음)이 됐다.
- `os.Cmd.timeout_ms(ms)`는 `Cmd.timeout(d)`(`time.Duration`, 밀리초로 올림)가 됐다. 0 이하는 전처럼 실행할 때
  `error.InvalidArgument`.
- `Duration`이 core의 타입이 됐다. `time.Duration`은 그 별칭이라 쓰는 쪽은 그대로다. `time`을 싣지 않은 모듈도 `Duration`을
  받는다. 만드는 함수(`time.seconds` 등)와 `time.parse_duration`은 `time`에 남는다.
- `Scope.timeout(20)`처럼 `Duration`이 아닌 값을 주면 오류가 부르는 줄을 가리킨다: 'Expected argument `Duration`, found
  `int`, when calling `fn timeout(&&Scope, Duration) -> void`.'(전에는 core 안을 가리키는 'Expected a `time.Duration`, found
  `int`.').

## fiber 안의 소켓은 fiber만 기다린다

- fiber 안에서 `net`의 `accept` · `read` · `write` · `connect` · `recv_from` · `send_to`를 부르면 그 fiber만 멈추고 같은
  스레드의 다른 fiber가 돈다. 전에는 스레드 전체가 멈춰, 같은 스레드의 클라이언트 fiber를 기다리는 서버 fiber는 영영
  돌아오지 않았다. 스레드는 fiber들의 소켓을 `poll`로 함께 기다린다(docs.md "Sockets in a fiber").
- `set_timeout`의 시간 제한, scope의 취소 · 시한이 소켓을 기다리는 fiber에도 걸린다. 다른 fiber가 소켓을 닫으면 기다리던
  호출이 오류로 돌아온다.
- C API: `cl_vm_wait(vm, ns)`. 스스로 완료할 future가 없는 호스트가 `CL_AWAIT` 뒤 자는 대신 부르면 소켓이 준비되거나
  spawn이 끝날 때 바로 돌아온다. 소켓을 기다리는 fiber가 있으면 `cl_vm_next_timer`는 100 ms 이하다.
- Windows의 정적 `libcyber`가 `ws2_32`를 링크한다(`WSAPoll`).

## fiber 안의 다른 대기도 fiber만 기다린다

- fiber 안에서 부른 `http` 요청, `os.cmd(...).run()` · `read()` · `run_status()`, `net`의 이름 찾기(`getaddrinfo`)는
  워커 풀의 스레드에서 돌고 그 fiber만 결과를 기다린다. 다른 fiber는 그동안 돈다. fiber가 취소돼도 요청과 명령은 끝나거나
  시간 제한이 지날 때까지 돈다. 취소된 fiber의 `@deinit` 안에서는 스레드로 끝까지 기다린다(정리가 잘리지 않는다).
  이 경로 때문에 `os.cmd(...).run()` · `http.get` · `net.connect`를 쓰는 스크립트의 시작이 약 0.6 ms 늘었다.
- macOS · Linux에서 fiber 안의 stdin 읽기(`os.read_line`, `os.input`, `os.read_stdin`, stdin `File`)는 입력이 올 때까지
  fiber만 기다린다. 기다리는 동안 stdin에서 가져가는 것이 없어 취소된 fiber가 입력을 잃지 않는다.
- fiber 안의 `Trap.wait()` · `wait(timeout)`은 20 ms마다 신호를 보며 다른 fiber를 돌린다.
- 그대로 스레드를 막는 것: 실행 중인 `os.Process`의 메서드, 파일 읽기 · 쓰기, `os.read_password`, Windows의 stdin, C 함수.
- C API: `cl_mod_std(mod)`. 모듈을 표준 라이브러리로 표시해 core 내부 함수(`@in_fiber`, `@await_fd`)를 부르게 한다.
  CLI의 `os`가 쓴다.

## fiber를 멈추는 내장 호출의 빌림 기록

내장 함수 호출은 프로그램 코드를 돌리지 않는다고 보아 빌림 인자를 기록하지 않았다. 그런데 fiber를 멈추는 호출
(`Future.await`, `time.sleep`, `Scope.join`, fiber 안의 `os` 명령 · stdin · `Trap.wait`) 동안에는 같은 스레드의 다른 fiber가
돈다. 그 fiber가 빌린 자리를 바꾸면 깨어난 호출이 해제된 메모리를 읽었다(전역 리스트의 `G[0].await()` 도중 `G = {}`에서
segfault). fiber를 이어 돌리는 `Fiber.resume` · `Fiber.cancel`도 같았다(fiber 본문이 바꾼 전역을 빌린 채 이어 씀).

- 그런 호출은 이제 빌림 인자를 기록한다. 위 경우는 'Cannot change `G` while a call or a loop up the stack borrows `G[0]`,
  which shares its memory: ...' panic이 된다.
- `Scope`의 메서드(`start` · `join` · `abort` · `timeout` · `cancel_after`)는 `&&Scope` 대신 `&Scope`를 받는다. 상태는
  힙에 있어 공유 빌림으로 충분하다. 그래서 `join`이 도는 동안 fiber가 같은 `^Scope`에 `start`할 수 있고, 그 scope를
  `s.* = Scope.new()`로 바꾸면 panic이다(전에는 해제된 메모리를 읽었다). `^Scope`에서 `.*` 없이 `sc.start(...)`도 된다.
- `join` 안의 fiber가 취소되면 scope가 'The scope is already running its fibers.'로 남던 것을 고쳤다. 다음 `join`이 남은
  fiber를 돌린다.
- 표준 모듈의 함수는 `#[runs_script]`로 표시한다. 표시 없이 fiber를 멈추거나 이어 돌리는 본문은 컴파일 오류다. 스크립트에는
  쓸 수 없다('`#[runs_script]` is only for the functions of the standard modules.').
- 남은 구멍이던 템플릿 타입 인스턴스의 메서드와 `.span()` 결과의 빌림은 아래 "빌림 기록의 두 빈틈"에서 막았다.

## `http`의 프록시

`http`가 HTTP 프록시를 거친다(API 빈틈 3순위의 첫째, 결정 `docs/decisions/project_http_proxy.md`).

- 기본은 환경 변수다: `https` URL은 `https_proxy`(또는 `HTTPS_PROXY`), `http` URL은 `http_proxy`, 둘 다 없으면
  `all_proxy`(또는 `ALL_PROXY`). curl처럼 대문자 `HTTP_PROXY`는 읽지 않는다(CGI가 요청의 `Proxy` 헤더를 거기에 둔다). Windows는
  환경 변수 이름에 대소문자가 없어 `HTTP_PROXY`가 곧 `http_proxy`다.
  `no_proxy`(또는 `NO_PROXY`)는 쉼표로 나눈 `*` · 도메인(그 아래 이름 포함) · IPv4 주소와 블록(`10.0.0.0/8`) · `:port`.
  `localhost`와 loopback 주소는 환경의 프록시로 가지 않는다(Go와 같음).
- `http.Options.proxy`: `'http://user:pw@host:port'` 또는 `'host:port'`로 그 요청의 프록시를 정한다(`localhost`도 거침).
  `''`는 프록시 없이. `https://` · `socks5://` 프록시는 `error.Unsupported`, 읽을 수 없는 값은 `error.InvalidArgument`.
- `http` 요청은 프록시에 그대로, `https` 요청은 `CONNECT` 터널 안에서 서버와 TLS를 맺는다. 터널을 거절하면 새 오류
  `http.HttpError.ProxyFailed`. 리다이렉트는 hop마다 프록시를 다시 고른다. 프록시의 사용자 · 암호는 percent-encoding을 푼
  값으로 `Proxy-Authorization: Basic`에 넣는다.
- 고친 것(프록시 없이도): 시간 제한으로 본문을 보내다 끊긴 요청의 연결이 풀로 돌아가, 같은 호스트로 가는 다음 요청이 그
  연결에 앞 요청의 바이트 뒤로 쓰였다(`BadResponse` 또는 `TimedOut`). 프록시를 거치면 다른 호스트로 가는 요청까지 그랬다.
  이제 `http`의 연결은 요청마다 닫는다.
- Zig 0.17.1의 `std.http.Client`는 터널 안에서 TLS를 서버가 아니라 프록시와 맺고, `CONNECT`에 인증을 보내지 않으며, 프록시가
  클라이언트 전체에 하나다. 그래서 `src/std/http_client.zig`로 복사해 고쳤다(바뀐 곳은 `Cyber:` 주석).

## 파일 바뀜 감시: `os.watch`

`os.watch(path[, {recursive, debounce}]) -> Watcher`(API 빈틈 3순위의 둘째, 결정 `docs/decisions/project_os_watch.md`).

- `w.wait() -> []os.Change`(하나 이상 올 때까지), `w.wait(timeout) -> ?[]Change`, `w.try_wait()`. `Change`는 `kind`
  (`created` · `modified` · `removed` · `rescan`)와 `path`(감시한 경로에 이은 꼴). Python `watchfiles`처럼 50 ms 조용하면(최대
  1초) 한 묶음으로 내놓고 같은 경로를 합친다(만들고 쓴 파일은 `created`, 지우고 다시 만든 파일은 `modified`).
- 기본은 재귀. 파일 하나도 감시한다. fiber 안에서는 그 fiber만 기다린다(Windows는 20 ms마다 본다).
- Linux inotify(새 디렉터리는 watch를 더하고 그 안을 `created`로), macOS FSEvents(dlopen, 감시 전 바뀜과 남은 `ItemCreated`
  플래그를 ctime · birthtime으로 거른다), Windows `ReadDirectoryChangesW`(안의 경로 때문에 오는 디렉터리의 `modified`는
  버린다). wasm은 `error.Unsupported`. 세 운영체제 모두 시험했다.

## 빌림 기록의 두 빈틈과 `http` 연결 abort (findings N-4 · N-5 · N-6)

- `take(G.span())`, 그리고 리스트를 `[&]T` 매개변수에 빌려주는 `take(G)`에서 `take`가 `G = {}`를 하면 span이 해제된
  메모리를 읽었다. 이제 `scope` 메서드가 돌려준 값을 인자로 넘기면 그 receiver(`G`)를 호출 동안 기록해 'Cannot change `G`
  while a call or a loop up the stack borrows `G.span()`, ...' panic이 된다.
- 내장 제네릭 타입의 메서드는 프로그램 코드를 돌리지 않는 호출로 보았다. 그런데 `[][]K`의 `G[0].sort()`는 사용자 타입
  `K`의 `<`를 부르고, 그 `<`가 `G = {}`를 하면 정렬 중인 리스트가 해제됐다(segfault). 이제 타입 인자에 내장 템플릿이 부를 수 있는
  훅(연산자, `@deinit` 같은 `@` 함수, `text`, `hash`, 필드 안까지)을 가진 프로그램의 타입이나 함수 값 · trait가 있으면 그 메서드
  호출도 기록한다. `[]int` · `Map[str, int]`처럼 내장 타입뿐이거나 훅 없는 타입이면 전처럼 기록하지 않는다. receiver의 빌림을 돌려주는 메서드
  (`G[0]`의 `@index_addr`, `M[k]`, `.span()`)는 접근이라 기록하지 않는다(기록하면 `G[0].name = v`가 자기 기록에 막힌다).
- 남은 것: `M[k]`가 부르는 키의 `hash` · `==`가 `M`을 바꾸는 경우, 구조체 · option · `if` 식에 감싼 span, `&G.span()[0]`,
  `for G.span() |x|`.
- 여러 스레드가 `http` 요청을 수천 번 하면 가끔 'programmer bug caused syscall error: ISCONN'으로 프로세스가 abort했다(Debug
  빌드. ReleaseSafe는 `error.Unexpected`). Zig `HostName.connect`가 주소마다 태스크를 띄우고 끝나면 취소하는데, 늦게 닿은
  취소 신호가 같은 스레드의 다음 `connect`를 `EINTR`로 끊고 Zig가 `connect`를 다시 불러 `EISCONN`이 됐다. POSIX에서는 이제
  주소를 차례로 non-blocking으로 연결하고, 끊기거나 진행 중이면 쓰기 가능을 기다려 `SO_ERROR`를 읽는다(`src/std/http_client.zig`
  `connectHost`, 프록시 `CONNECT` 터널도). 주소를 다 찾은 뒤 차례로 시도하고, 마지막이 아닌 주소는 2초 안에 연결되지 않으면
  다음으로 넘어간다(답 없는 IPv6가 IPv4를 막지 않게). 요청의 timeout은 100 ms 안에 연결 대기를 끊는다. Windows는 전과 같다.

## 읽기 전용 span `[&const]T` (findings N-3)

`str.span()`이 쓰기 가능한 `[&]byte`를 돌려줘 `fn w(d [&]byte): d[0] = 'J'`가 문자열 리터럴을 바꿨다(다음 `print('hello')`가
`Jello`). 결정 `docs/decisions/project_const_span.md`.

- 새 타입 `[&const]T`(`ConstSpan[T]`): 읽기만 하는 span. 인덱싱(원소 복사) · 슬라이스 · `for` · `len` · `==` · `contains` ·
  `index` · `join` · `max` · `min` · `starts_with` · `ends_with` · `to_slice`. 원소 쓰기는 'Can not write an element of
  `[&const]int`, a read only span. Take `[&]T` to write the elements.'
- `[&const]T` 매개변수는 `[]T` · `Array[T]` · `[N]T` · `[&]T` · 리터럴을 받는다. 반대(`[&const]T`를 `[&]T`에)는 컴파일 오류.
- `str.span()`은 `[&const]byte`를 돌려준다. 깨지는 변경: 이것을 `[&]byte` 매개변수에 넘기던 코드는 'Expected argument
  `[&]byte`, found `[&const]byte`, ...'.
- 바이트를 읽기만 하는 표준 함수는 `[&const]byte`를 받는다: `str(bytes)` · `str.from_utf8` · `str.is_utf8`, `xs += ys` ·
  `append` · `appended`, `Wyhash`, `io.Writer.write` · `File.write`, `net` `send_to` · `Conn.write`, `encoding` ·
  `hash` · `compress` · `binary.read`, `test.eq_span`. 사용자 `io.Writer` 구현은 `write(bytes [&const]byte)`로 바꾼다.

## span 리터럴의 두 결함 (findings N-7 · N-8)

`[&const]T` 리뷰가 찾은 기존 결함.

- 지역에 담은 span 리터럴의 원소에 숨은 임시가 있으면(`y := [&]str{'a' + str(1)}`) 'Expected next IR local to be 1, got 2.'
  컴파일 오류였다. 이제 된다(N-7).
- 필드의 span 리터럴(`H{c={11, 22, 33}}`, `c [&]int`)과 `scope` span을 돌려주는 함수에 넘긴 리터럴(`id({1, 2})`)은 문장이
  끝나면 원소가 사라지는데 지역에 담을 수 있어, 그 지역이 해제된 메모리를 읽었다. 이제 'Cannot assign to local `h` with a value
  that has a shorter lifetime.' 컴파일 오류다(N-8, 깨지는 변경). 리터럴을 먼저 지역(`c := [&]int{...}`)에 담거나 슬라이스를 쓴다.
  필드 읽기(`h := H{c={11, 22}}.c`)도 같다. `_ = H{c={1, 2}}`는 된다.
- Fable 리뷰가 찾은 같은 갈래의 구멍(깨지는 변경):
  - `if` 식의 갈래와 `?else` · `!else` 기본값이 그 갈래의 임시를 빌리면(`total(if (c) {1, 2} else {3})`,
    `if (c) [2]int{1, 2}[..] else ...`) 'The value of a branch can not borrow from a temporary value of the branch. Keep the
    value in a local before the expression.' 전에는 해제된 원소를 읽거나 지역에 담을 때 컴파일러가 panic했다.
  - 지역에 담는 span 리터럴의 원소가 임시를 빌리면(`[&][&]int{{11, 22}}`) 'An element of a `[&]T` literal kept in a local can
    not borrow from a temporary value. Keep the value in a local first.'
  - 안쪽 블록에서 바깥 지역에 span 리터럴을 대입하면(루프 안 `h = {11, 22}`) 'Cannot assign a `[&]T` literal to `h` in an
    inner block: ...'. 원소가 블록과 함께 끝나기 때문이다.
  - `var o ?[&]int = {11, 22}`는 이제 `[&]int`처럼 벡터를 블록 끝까지 살린다(전에는 문장 끝에 해제).
  - 지역에 담는 span 리터럴의 원소는 이제 순서대로 평가된다(문장을 더하는 원소 `mk(i)!`가 앞 원소보다 먼저 돌던 것).

## 지역에 담은 빌림의 실행 시간 검사 (findings N-1)

`^T` 뒤 자리의 빌림을 지역에 담으면(`r := &a.*[0]`) 실행 시간 검사가 그 문장 동안만 걸려, 같은 객체를 가리키는 다른
참조로 바꾸면(`b := a` 뒤 `b.* << i`) `r`이 해제된 메모리를 읽었다.

- 이제 지역에 담은 빌림(선언, 지역 · 필드 대입, 구조체 리터럴, `scope` 함수가 돌려준 빌림, `r, k := ...`)은 그 자리를 빌린
  모든 지역의 마지막 사용까지(빌림 검사와 같은 끝) 또는 블록 끝까지 표시된다. 그동안 다른 이름으로 바꾸면 'Cannot change
  `b.*` while a local borrows `a.*[0]`, which shares its memory: the borrow would point to freed memory. Change it after
  the last use of that local.'로 panic한다. 배타 빌림이 겹칠 때의 문구도 'while a local borrows ...'다.
- 깨지는 변경(컴파일 오류):
  - 바깥 블록의 지역이 안쪽 블록에서 그런 빌림을 받으면(`if c: r = &a.*[1]`) '`r` would keep a borrow of a place behind a
    reference past this block, which checks the place only while the block runs. Declare a new local in this block for
    the borrow, or keep a reference (`^T`) instead of a borrow.' `^Node` 목록을 걷는 커서는 `var cur ^Node = n`,
    `cur = cur.next.?`로 쓴다(`cur = &cur.next.?.*`는 이 오류).
  - 경로의 마지막 참조 앞에 인덱스나 호출이 있으면(`r := &hs[0].xs[0]`, `hs []^H`) '`hs[0].xs[0]` borrows a place behind a
    reference that is read with a call or an index, and a local keeps the borrow. Keep the reference in a local first
    (`n := ...`), then borrow through it.'
  - 같은 문장의 뒤쪽 호출 · 대입이 그 자리를 바꿀 수 있으면(`r, k := &h.xs[0], grow(h2)`, `r, h2.xs = &h.xs[0], {}`,
    `W{p=&h.xs[0], k=grow(h2)}`)
    '`h.xs[0]` borrows a place behind a reference, and a later call or change of this statement could change the place
    before the local that keeps the borrow is checked. Take the borrow in a statement of its own, or after that call.' 표시는 문장 뒤에 시작한다.
    빌림을 인자로 받는 호출(`first(&h.xs)`)은 그동안 표시하므로 된다.
  - `if` · `while` 머리가 그런 빌림을 지역에 담으면(`if set(&&w, &a.*[0]):`) '`a.*[0]` borrows a place behind a
    reference, and the head of this statement keeps the borrow in a local. Take the borrow in a statement before it.'
- 고친 정적 구멍: 바깥 블록의 빌림 지역을 안쪽 블록에서 다시 대입하면(`if c: r = &x`) 옛 주인의 빌림이 풀려, 블록을
  건너뛴 경우의 `r`이 가리키는 `xs`를 `xs << 3`으로 옮길 수 있었다. 이제 옛 주인을 지역이 끝날 때까지 센다('Expected
  exclusive access. There is another active borrow to `xs`.', 깨지는 변경).
- 고친 정적 구멍: 옵션 `?^T` 필드의 언랩을 거친 빌림(`g := &h.next.?.xs[0]`)이 주인 `h`를 잃어 `h.next = none` 뒤 `g.*`가
  해제된 메모리를 읽었다. 이제 'Expected exclusive access. There is another active borrow to `h`.'

## 참조의 참조를 거친 멤버 접근 (findings N-10)

`&^H`(`^H`의 빌림)나 빌림의 빌림처럼 참조가 두 겹 이상인 값의 필드 접근은 컴파일러 panic 'attempt to use null value'였다
(`hr := &h; print(hr.n)`, `hr.n = 1`, `r := &hr.xs[0]`, `fn f(hr &^H)`의 `hr.n`). 메서드 호출 `hr.get()`은 'Can not find the
symbol `get` in `&^H`.' 컴파일 오류였다.

- 이제 멤버 접근 · 필드 대입 · 메서드 호출은 참조가 한 겹 남을 때까지 `.*`를 스스로 넣는다. `hr.n`은 `hr.*.n`과 같다.
  빌림 검사 · 지역에 담은 빌림의 실행 시간 검사도 `hr.*.n`과 같다.
- 인덱스(`xs[0]`) · `.?` · `.!`는 전처럼 한 겹만 푼다(`lr &^[]int`이면 `lr.*[0]`). 두 겹이면 컴파일 오류다.
- 함수 값 필드 호출이 수신자를 두 번 평가하던 것(`mk().*.f(1)`에서 `mk()`가 두 번 불림)을 고쳤다.
- `&&` 메서드를 `^T`로 부를 때의 안내가 스스로 푼 `.*`도 센다(`c &&^H`의 `c.set(3)`이면 'write `c.*.*.set(...)`.').

## 값 인자에 감싼 빌림의 호출 동안 검사 (findings N-18)

- 고침(건전성): 빌림을 감싼 값을 값 매개변수로 넘긴 호출이 표시되지 않아, 호출 안에서 다른 이름(전역)으로 그 자리를
  바꾸면 해제된 메모리를 읽던 것. 구조체 리터럴(`usew(W{p=&m.*})`, `p &M`), 그 안의 `^` 변환(`usew(W{p=m})`), 옵션
  매개변수(`n ?&M`에 `usem(&m.*)`). 이제 `usem(&m.*)` for `n &M`처럼 'Cannot change `G.xs` while a call or a loop up the
  stack borrows `m.*`, ...' panic. 호출이 돌려준 `^`의 변환(`W{p=getg()}`)도 같다.
- 깨지는 변경(컴파일 오류): 값 안에서 앞선 호출 뒤에 `^` 너머 자리를 빌리면(`two(W2{k=swap(), p=&h.m.*})`) '`h.m.*`
  borrows a place behind a reference inside a value argument, after a call in that value that could change the
  reference. Keep the reference in a local first (`n := ...`), then borrow through it.'.
- 깨지는 변경(컴파일 오류): 갈래가 `^` 너머 자리를 빌린 `if` · `switch` 식 · `?else` 값을 실행 코드를 부를 수 있는
  호출에 바로 넘기면(`usew(if (c) W{p=&m.*} else W{p=m})`, `usem(if (c) &m.* else &m.*)`) 'An argument borrows `m.*`
  behind a reference through the value of an `if` or `switch` expression, `?else` or `!else`, which this call can not check while
  it runs. Keep the value in a local first (`w := ...`), then pass it.'.

## 임시 값 필드 인자와 호출 결과 `^` 변환 (findings N-19)

- 고침(건전성): 구조체 리터럴에서 읽은 빌림 필드를 인자로 넘긴 호출(`usem(W{p=&m.*}.p)`, `n &M`)이 표시되지 않아, 호출
  안에서 전역으로 그 자리를 바꾸면 해제된 `str`을 읽던 것. 메모리를 가진 리터럴(`V{w=W{p=&m.*}, s='x'}.w`)도 같다. 이제
  'Cannot change `G.xs` while a call or a loop up the stack borrows `m.*`, ...' panic.
- 고침(누수): 호출이 돌려준 `^M`을 `&M`으로 넘기면(`rdm(getg())`, `rd(W{p=getg()})`) 그 `^`를 놓아 프로그램 끝에
  'Reference cycle: 3 heap objects are still alive ...' panic이던 것. 이제 문장이 끝날 때 놓는다(`&getg().*`와 같다).
- 깨지는 변경(컴파일 오류): 그 변환을 지역에 담으면(`var r &M = mk()`, `w := W{p=mk()}`, `scope` 함수 `id(mk())`) 'Cannot
  assign to local `r` with a value that has a shorter lifetime.'. 갈래 값이면(`rdm(if (c) m else getg())`) 'The value of a
  branch can not borrow from a temporary value of the branch. Keep the value in a local before the expression.'. 전에는
  누수였다.
- 고침: 구조체 리터럴의 빌림 필드를 지나 읽은 값(`W{p=&m.*}.p.xs.len()`, `xs := W{p=&m.*}.p.xs`)을 숨은 지역에 retain 없이
  복사해 문장 끝에 놓아, 원본이 해제되던 것('Retaining untracked heap object' abort, 호출 결과 변환이면 'Double free.')과
  'Unexpected value with managed type is not addressable.' 컴파일 오류. 빌림 너머 필드는 주소가 있는 자리로 본다.
- 깨지는 변경(컴파일 오류): 필드를 읽는 리터럴 안에서 지역이 아닌 `^` 너머 자리를 빌린 필드를 넘기면
  (`rdm(W{p=&h.m.*}.p)`, `readw(V{w=W{p=&h.m.*}, s='x'}.w)`, `rdm(W{p=&G.*}.p)`) '`h.m.*` borrows a place behind a reference inside a value whose field is passed,
  and the call can not check it while it runs. Keep the reference in a local first (`n := ...`), then borrow through
  it.'.
- 고침(오탐): `scope` 함수에 빌림을 든 구조체 리터럴을 넘긴 결과를 지역에 담으면(`r := pick(W{p=&m.*})`) '... a later
  call or change of this statement ...' 컴파일 오류이던 것.

## 리터럴 너머 빌림의 남은 꼴과 `scope` 호출 중 참조 교체 (findings N-20)

- 고침(건전성): 구조체 · 배열 리터럴 안의 빌림을 다른 길로 넘긴 호출이 표시되지 않아, 호출 안에서 전역으로 그 자리를
  바꾸면 해제된 `str`을 읽던 것('integer does not fit' abort). 옵션 필드의 `.?`(`usem(O{o=&m.*}.o.?)`), 리터럴이
  `&W` 수신자(`W{p=&m.*}.wfirst()`), 리터럴의 빌림 필드를 지나는 `&p`(`uses(&W{p=&m.*}.p.xs)`, `&W{..}.p.xs[0]`), 배열
  리터럴 인덱스(`usem([1]W{W{p=&m.*}}[0].p)`, 상수가 아닌 인덱스면 모든 원소를 표시), `scope` 메서드가 리터럴 필드에서
  돌려준 span(`uss(VS0{sp=m.xs.span()}.sp[..])`), 변환으로 만든 옵션 풀기(`usem((?&M(&m.*)).?)`). 이제 'Cannot change `G.xs` while a call or a loop up the stack borrows
  `m.*`, ...' panic.
- 고침(건전성): `scope` 함수가 돌려줄 빌림의 참조를 호출 안에서 바꾸면(`r := idswap(&h.m.*)`에서 callee가 `GH.m = ...`,
  `r := pickswap(W{p=&h.m.*})`, `r := idb(&G.*)`에서 `G = ...`) 돌려준 빌림이 문장 끝에 해제된 옛 대상을 가리키던 것.
  이제 `scope` 매개변수의 인자는 호출 동안 가는 길의 참조(`h.m`, `G`, `&GH.m.*`이면 `GH`와 `GH.m`)도 표시해 'Cannot
  change `GH.m` while a call or a loop up the stack borrows `h.m`, ...' panic. 함수 값으로 불러도(`f := idswap`) 같다.
- 깨지는 변경(panic): 위 표시는 결과를 지역에 담지 않아도(`idswap(&h.m.*).xs.len()`) panic이고, 그 참조를 든 객체를
  callee가 배타로 빌려도(`&&C` 수신자 `GC.*.touch()`) 'Cannot borrow `GC.*` exclusively while a call or a loop up the
  stack borrows `c.m`, ...' panic이다(전에는 통과).
- 깨지는 변경(컴파일 오류): 갈래 값의 필드를 넘기면(`usem((if (c) W{p=&m.*} else W{p=&m.*}).p)`,
  `uses(&(if (c) W{..} else W{..}).p.xs)`) 갈래 값을 바로 넘길 때처럼 'An argument borrows `m.*` behind a reference
  through the value of an `if` or `switch` expression or `?else`, ...'. 지역이 아닌 `^` 너머 자리를 빌린 옵션 필드를
  풀어 넘기거나(`usem(O{o=&h.m.*}.o.?)`) 메모리를 가진 리터럴의 span 필드를 잘라 넘기면(`uss(VS{sp=h.m.xs.span(),
  s='x'}.sp[..])`), 지역이 아닌 `^` 너머 자리를 빌린 리터럴을 수신자로 쓰거나 그 안으로 `&`를 잡으면
  (`W{p=&h.m.*}.first()`, `rds(&W{p=&G.*}.p.xs)`, 캡처한 참조 `W{p=&m.*}`도) '... inside a value whose field is passed,
  and the call can not check it while it runs. ...'. 갈래 값을 수신자로 쓰면(`(if (c) W{..} else W{..}).first()`)
  위 갈래 오류다.
- 고침(오탐): 리터럴의 일부를 넘긴 호출을 복합 대입에 쓰면(`t += rdm(W3{p=&m.*, q=&m.*}.p)`, `t += rdm([2]W{..}[k].p)`)
  '... a later call or change of this statement ...' 컴파일 오류이던 것.

## 깊이 중첩된 식 · 문장 (findings N-21)

컴파일러는 식의 피연산자 · 인자 · 본문마다 재귀로 내려가서, 깊이 중첩되거나 길게 이어진 식이 네이티브 스택을 넘겨 호스트
프로세스가 출력 없이 segfault(종료 139)했다. `+` 300개를 한 줄에 이은 식, 괄호 400겹, 호출 200겹이 닿았다(Debug 기준, ReleaseSafe는
그 약 세 배). `if` 문을 130겹 넘게 겹치면 블록 깊이 `u8`의 `@intCast` panic으로 abort했다.

- 깨지는 변경(오류): sema가 식과 문장의 중첩을 세어 256단을 넘으면 'The code nests too deeply. Expressions and statements can
  nest at most 256 levels. Move inner parts into local variables or functions.' 컴파일 오류다. 왼쪽으로 이어진 체인(`a + b + c`,
  `s.trim().lower()`)은 연산자 · 고리마다 한 단이다. 빌드 모드와 상관없이 같은 수다.
- 파서는 따로 1000단에서 멈춘다('The code nests too deeply. The parser can nest at most 1000 levels of terms and statements. ...',
  ParseError). sema를 거치지 않는 `cyber fmt` · `cy.parse`와 AST를 재귀로 걷는 `Node.pos` 같은 곳을 지킨다. 파서의 단은 문법
  규칙 단위라 사람이 세는 겹과 다르다: 괄호는 한 겹에 2단, 호출 `f(...)`은 3단, 구조체 리터럴은 약 4단이다. 그래서 호출 334겹,
  구조체 리터럴 250겹 근처부터는 sema 문구 대신 파서 문구가 나온다. 함수 타입 반환(`fn() -> fn() -> ...`) · `use a.b.c` 경로도 센다.
- 컴파일 타임 평가(`const X = ...`)와 타입 자리의 식은 sema의 256단을 거치지 않고 파서 한계만 받는다.
- sema의 블록 깊이를 8비트에서 14비트로 넓혔다(`if` 문 130겹 abort 고침).
- CLI · `cyber-lsp` · 테스트 실행 파일의 메인 스레드 스택을 16 MiB에서 64 MiB로 늘렸다(wasm 제외). Debug 빌드에서 호출 한 단이 약
  85 KiB라 256단을 담으려면 필요하다. ReleaseSafe는 256단이 약 6.4 MiB다. C API로 임베딩하면 컴파일하는 스레드에 그만큼의 스택이
  있어야 한다(macOS 보조 스레드의 기본 512 KiB로는 모자랄 수 있다).

## 겹친 추론 lambda의 컴파일 시간 (findings O-19)

결과 타입을 추론하는 lambda(`apply(x, |a|): ...`, `|a| expr`)를 d겹 중첩하면 컴파일 시간이 2^d에 비례했다(20겹 약 3초, 22겹 약
12초). 그런 lambda는 본문을 타입 없이 한 번 검사하고 정한 서명으로 다시 검사하는데, 안쪽 lambda는 바깥의 검사마다 또 두 번
검사됐다. 이제 안쪽 lambda가 추론한 결과 타입을 바깥의 다음 검사에서 다시 쓴다: 각 lambda 본문은 깊이만큼만 다시 검사된다.
ReleaseSafe에서 20겹 · 40겹 모두 0.01초다. 동작 · 결과 타입은 같다.



블록 둘째 줄부터 들여쓰기 방식이 바뀌면 오류 문구가 반대 방향을 말했다. 공백으로 시작한 블록에 탭 줄이 오면 'Expected tabs for
indentation.'이었다. 이제 블록이 쓰는 방식을 말한다: 공백 블록이면 'Expected spaces for indentation.', 탭 블록이면 'Expected tabs for
indentation.'. 첫 자식 줄의 문구는 전부터 맞았다. 최상위 줄 앞의 탭은 'Expected spaces for indentation.' 대신 공백처럼
'Unexpected indentation.'이다.

## 호출식 인자의 오버로드 모호성 (findings O-23)

두 오버로드가 모두 받는 호출이 오류인지 보는 검사(0.4.21)는 인자가 이름 · 리터럴 · 멤버 접근일 때만 돌았다. 인자가 호출식이면
(`h(get())`) 건너뛰어, `fn h(x ?int)`와 `fn h(x !int)` 가운데 먼저 선언한 쪽이 조용히 골라졌다(선언 순서만 바꾸면 결과가 바뀜).

- 깨지는 변경(오류): 이제 호출식 인자는 대상 타입 없이 한 번 분석한 타입으로 같은 검사를 받는다. `h(get())`은 'The call is
  ambiguous: both `fn h(?int) -> str` and `fn h(!int) -> str` match, and neither is more specific. Write `h(?int(get()))` or
  `h(as[!int] get())`.' 컴파일 오류다. 정확히 맞는 오버로드(`fn h(x int)`)가 있거나 먼저 선언한 것이 더 구체적이면 전처럼 된다.
- 고침: 모호 오류의 제안이 결과 타입을 `!int(x)`로 적어 그대로 쓰면 `not int(x)`로 읽혔다. 결과 타입은 `as[!int] x`로 적는다.
- 대상 타입에서 타입을 얻는 호출(`.circle(2.0)`), 람다 · 블록 · 그 밖의 식 인자는 여전히 검사하지 않는다.
- 한 오버로드 호출을 고르는 동안 같은 안쪽 호출은 한 번만 검사한다. 부모 호출이 후보마다 인자를 다시 분석해도 중첩 깊이에
  지수로 늘지 않는다. `#for` 반복마다는 다시 검사한다.

## 오버로드된 함수를 값으로 쓰기 (findings N-26)

오버로드가 여럿인 함수 이름을 값으로 쓰면(`g := twice`, `apply(twice, 'ab')`) 위치 설명 없이 'CompileError: AmbiguousSymbol'만
나왔고, 함수 타입을 적어도(`var f fn(int) -> int = twice`) 같은 오류였다.

- 이제 대상이 함수 타입(변수 · 매개변수 · 필드 · 반환의 선언 타입, `fn(...)` · `Func[...]` · `&OpaqueFunc[...]`와 그 옵션)이면
  서명이 맞는 오버로드 하나를 고른다. `xs.sort(less)`도 된다.
- 대상이 없으면 '`twice` names 2 overloaded functions and can not be used as a value without a function type. ...', 맞는 것이
  하나가 아니면 '... and not exactly one of them has the signature `fn(str) -> int`.' 컴파일 오류다. 문구는
  쓴 경로(`S.m`, `m.foo`)를 그대로 보인다.

## `fnsym` 타입을 그 자리에 적기 (findings N-27)

`fnsym(K) -> int`는 `type Fn1 = fnsym(...)` 별칭 안에서만 파싱되어, 매뉴얼의 예 `type IntMap[K Any, const HASH fnsym(K)->int]`가
'ParseError: Expected type specifier.'였다. 이제 타입이 오는 어느 자리에나 적는다. 매뉴얼의 예도 돌아가게 고쳤다.

- 깨지는 변경(오류): 함수 매개변수 · 반환 타입이 `fnsym`이면(별칭 `fn g(f Fn1)` 포함) 컴파일러가 'TODO: .func_sym size' panic으로
  호스트를 abort했다. 이제 'The type `funcsym(int) -> int` is a compile-time function symbol and can not be passed at run time. ...'
  컴파일 오류다. `const` 템플릿 매개변수나 함수 타입 `fn(int) -> int`를 쓴다.
  람다의 매개변수 · 반환 타입도 같다.
- 같은 panic이던 벡터 원소(`[3]Fn1`) · 결과 payload(`!Fn1`) · enum · cunion case payload도 'The type `X` has no size. It can not
  be the element of a vector.' 꼴의 컴파일 오류다. trait 타입도 같은 검사를 받는다.
- 식 자리의 `fnsym(...)`은 다른 타입 식처럼 'Compile-time type cannot be used here. ...'다.

## 타입 자리의 함수 이름 (findings N-25)

타입 자리에 함수 이름을 쓰면(`fn g(x foo)`, `var y foo = ...`) 함수 서명이 이미 해석됐을 때 그 함수 심볼의 타입이 되어, 매개변수 ·
지역의 크기를 정하는 코드 생성에서 컴파일러가 'TODO: .func_sym size' panic으로 호스트를 abort했다. 이제 언제나 'Can not derive
type from `foo`. Found `func`.' 컴파일 오류다(전에는 함수가 아직 해석 중일 때만 이 오류였다).

- 깨지는 변경: 템플릿의 `const` 매개변수 타입에 함수 이름을 쓰던 꼴(`type W[const F foo]`, 문서에 없던 용법)도 오류다. 서명을
  `type Fn1 = fnsym(int) -> int`처럼 별칭으로 적고 `type W[const F Fn1]`로 쓴다.
- 괄호로 감싼 타입(`(float)`, `^(float)`)도 괄호 없는 꼴과 같다. `fn float()`가 있는 모듈에서 `(float)`이 함수를 집던 것을 고쳤다.

## 내장 타입 이름의 함수와 `^T` · `!T` (findings N-23)

`fn float()`처럼 내장 타입 이름의 함수가 있는 모듈에서도 타입 자리의 `float`은 내장 타입이다(`?float` · `[]float` · `&float`).
그런데 `^float` · `!float` · `error!float`만 함수를 집어 'Expected child type. Cannot lift values during const evaluation.' ·
'Can not find the symbol `!` in ...' 컴파일 오류였다. 이제 셋도 내장 타입을 가리킨다.

## 큰 값 타입과 함수 프레임 (findings N-24)

바이트코드는 레지스터 번호와 값의 바이트 크기 · 필드 오프셋을 16비트로 담는다. 그런데 검사가 없어서 64 KiB를 넘는 값 타입(`[9000]int`,
큰 배열 필드를 가진 구조체, `[2]`를 16겹 겹친 타입)이나 합쳐서 512 KiB를 넘는 지역은 컴파일러가 'integer does not fit in destination
type' · 'integer overflow' panic으로 호스트 프로세스를 abort했다.

- 깨지는 변경(오류): 값 타입(구조체 · 벡터 `[N]T` · 옵션 · 결과 · choice · cunion)은 65535바이트까지다. 넘으면 'The type `X` is too
  large: N bytes. A value can be at most 65535 bytes. Keep large data in a slice (`[]T`).' 컴파일 오류다. `[8191]int` ·
  `[65535]byte`가 가장 큰 벡터다. 65535바이트 이하였던 타입은 전에도 동작했으므로, 전에 통과하던 프로그램은 그대로다.
- 한 함수의 매개변수 · 지역 · 임시는 합쳐 65535슬롯(8바이트, 약 512 KiB)까지다. 넘으면 'The function's locals and temporaries are
  too large. ...' 컴파일 오류다.
- 큰 데이터는 힙에 사는 슬라이스(`[]T`)에 둔다.
- 한계 가까운 원소 타입은 감싸는 타입이 머리를 더해 먼저 걸린다: `[][8191]int`를 `for`로 돌면 `?[8191]int`가 65536바이트라 오류다.
- 고친 것(조용한 오답): 레코드 앞에서 32768바이트 이상 떨어진 필드의 주소(`&p.c`, `&s.b[i]`, `^S`나 `&S` 너머의 원소 쓰기)가
  레코드 앞쪽의 엉뚱한 곳을 가리켜 틀린 값을 읽거나 다른 메모리에 썼다. 주소 계산 명령 `add_i16`이 오프셋을 부호 있는 16비트로
  읽었기 때문이다. 이제 그런 오프셋은 64비트 상수로 더한다.
- 코드 생성 단계의 컴파일 오류(이 두 오류, 점프 거리 · 문자열 리터럴 길이 등)에 파일 첫 문장을 가리키는 의미 없는 위치가 덧붙던
  것을 없앴다. 프레임 오류의 임시 값은 그것을 만든 식의 위치로 보고한다.

## 겹친 포인터 타입의 컴파일 시간 (findings N-22)

타입 자리의 `^T`를 컴파일 타임에 풀 때 `^` 뒤 타입을 두 번 평가해서, `^`를 겹칠 때마다 컴파일 시간이 두 배가 됐다
(`fn f(a ^^^...int)`에서 `^` 16개가 Debug 17초, 30개는 ReleaseSafe로도 1분 넘게 끝나지 않았다). 이제 한 번만 평가해 겹 수에
선형이다(Debug `^` 200개가 빈 스크립트보다 약 0.3초 더 걸린다). 동작은 바뀌지 않았다.

## 긴 소스 줄의 오류 표시

오류 · panic trace는 소스 줄을 통째로 찍어서, 생성된 코드나 큰 데이터 리터럴 한 줄이면 메시지가 그 줄 길이만큼(최대 16 MiB)
커졌다.

- 246바이트를 넘는 줄은 오류 위치 주변 약 240바이트만 보이고, 잘린 쪽에 `...`을 붙인다(잘못된 UTF-8 줄도). caret(`^~~`)은
  보이는 줄에 맞추고 밑줄은 보이는 끝에서 멈춘다. 위치 `줄:열`은 그대로 원래 줄의 바이트 열이다.
- 고침: caret 앞의 공백을 바이트가 아니라 글자 수로 센다. 앞에 한글 같은 멀티바이트 글자가 있으면 caret이 오른쪽으로 밀렸다.

## 16 MiB를 넘는 소스 (findings O-17)

토큰의 시작 위치는 24비트라, 16 MiB를 넘는 소스는 시작 위치가 감겼다. 오류 위치가 엉뚱한 줄을 가리켰고, 맞는 프로그램도 이름을
잘린 텍스트로 읽어 'Could not find the symbol ...'(16 MiB짜리 이름)로 거부됐다.

- 깨지는 변경(오류): 16777215바이트를 넘는 소스는 'The source is N bytes. A source can be at most 16 MiB (16777215 bytes). Split it
  into modules, or read large data at run time.'다. 생성된 소스 · 큰 데이터 리터럴이 닿는다. 모듈로 나누거나 실행 중에 읽는다.

## 함수 값으로 부른 `#[bind]`의 error set 검사 (findings O-15)

닫힌 error set을 돌려주는 `#[bind]` 함수를 함수 값으로 부르면(`f := host.check; f('gone')`) 호스트가 준 집합 밖 이름을 검사하지
않았다. 그 값을 `else` 없는 `switch`에 넣으면 호스트 프로세스가 abort했다.

- 고침(panic): 함수 값 · 함수 union · trait를 거친 호출도 시그니처의 반환 집합으로 검사한다. 집합 밖 이름은 'A native function
  called through a function value or a trait returned `error.Foo`, which is not in `mod.Error`.' panic이다.
- 반환이 닫힌 집합인 함수 값 호출에 검사 명령 하나가 더해진다(`E!T`의 성공은 tag 비교, `-> E`는 집합 찾기). 다른 타입 안의 집합
  (`?E`, 필드) · 결과를 버리는 호출 · 컴파일 타임 호출은 전처럼 검사하지 않는다.

## `meta.load`의 읽기 범위 (findings O-14)

`meta.load('/etc/hosts')`처럼 컴파일 타임에 아무 파일이나 읽었고, `deny_raw_ptrs` · `deny_spawn` · `deny_ffi`를 모두 켠 호스트에서도
통했다.

- 깨지는 변경(컴파일 오류): 경로는 메인 소스 폴더 아래여야 한다. 절대 경로, 위로 나가는 `..`, 밖을 가리키는 심볼릭 링크는
  '`meta.load` reads files under the directory of the main source. `/etc/hosts` leaves it. Copy the file next to the script, or
  pass its contents to the script.'.
- 깨지는 변경(컴파일 오류): `deny_ffi`를 켠 호스트에서 '`meta.load` is not allowed. The host disabled C FFI for this script
  (`deny_ffi`), ...'.
- 고침: 읽을 수 없는 파일은 Zig 오류 trace 대신 컴파일 오류다('`meta.load` can not read `x`: FileNotFound.', 디렉터리는 '...
  `sub`: IsDir.'). 절대 경로가 아닌 uri(라이브러리 호스트의 `scripts/turn.cy`)는 Debug · ReleaseSafe에서 호스트를 멈추던
  단언 대신 'Cannot determine root path.'다.
- 경로의 기준은 가져온 모듈 안에서도 메인 소스 폴더다.

## spawn 스레드와 관리 타입 전역 (findings N-2 · F-273)

spawn 스레드가 힙 값을 담은 전역을 쓰면 프로세스가 죽었다. main과 같은 전역 `Array`를 동시에 쓰면 'Out of bounds index' panic이나
segfault(종료 134)가 났고, 스레드가 전역에 넣은 값은 스레드 힙과 함께 해제돼 엉뚱한 'Reference cycle' panic이나 abort가 났다.

- 깨지는 변경(panic): spawn 스레드가 힙 값을 담은 전역(`str`, `[]T`, `Array[T]`, `Map[K, V]`, `^T`, 그런 필드가 있는 구조체)을
  읽거나 쓰면 'A spawned thread cannot use the global `names`: a global that holds heap values belongs to the main thread. Pass
  the value as an argument of `spawn`, and send the result back through the future.'. 실행 시간 검사라 스레드가 다른 호출을
  거쳐 닿는 함수도 같다. 값은 `spawn`의 인자로 보내고 결과는 `Future`로 돌려받는다.
- 힙 값이 없는 전역(`int` · `float` · `bool`, 숫자 구조체)은 전처럼 함께 쓴다. 잠금은 없다.
- 결과의 소멸자도 spawn 스레드에서 돈다. `@deinit`가 그런 전역을 쓰면 `await`가 'Spawned thread panicked: The result's destructor
  panicked: ...'로 panic한다. 전에는 소멸자 panic을 조용히 버렸다. await 없이 버린 future는 전처럼 메시지 없이 버린다.
- `Ptr[T]`는 검사 밖이다. 전역의 raw 포인터를 인자로 넘기거나 `Ptr[T]` 전역을 쓰면 main의 메모리에 그대로 닿는다.
- main 스레드의 전역 접근은 바뀌지 않는다. 관리 타입 전역의 주소를 얻는 명령만 `const_64`에서 `global_addr`로 바뀌었다(스레드
  id 비교 하나).

## span 출력 (findings N-9)

- 고침: `print(nums.span())` · `print(s[1..])` · `'%{s}'`가 원소가 아니라 내부 필드(`[&]int{base=1, length=3}`)를 찍던 것.
  이제 `[]T`처럼 `{1, 2, 3}`이다. `[&const]T`도 같고(`'ab'.span()`은 `{a, b}`), 복사할 수 없는 원소(`[&]Array[int]`)는
  빌려 읽는다. `dump` · `dump_str`도 span을 `[&]int{` 아래 한 줄에 원소 하나씩 찍는다. `str(s)`는 `str(nums)`처럼 전과 같이
  컴파일 오류다.

## 참조 너머의 `cunion` case와 임베딩 멤버 (findings N-14 · N-15)

- 고침: `cunion` case를 참조 너머에서 읽으면(`ur := &u; ur.a`, `u ^U`의 `u.a`) 'Type `U` does not have a field named
  `a`.' 컴파일 오류이던 것. case 대입(`u.a = 9`, `ur.a += 1`, 전역 `G.a = 1`)은 값에서도 같은 오류였다. 이제 대입은 C처럼
  payload를 union의 앞자리에 쓴다(다른 case의 남은 바이트는 그대로).
- 고침: 임베딩 멤버(`b use Base`)의 메서드를 참조 너머에서 부르면(`h ^H`의 `h.ea()`) 'Can not find the symbol `ea` in
  `^H`.'이던 것, 임베딩 멤버의 필드에 대입하면(`h.a = 8`) 값에서도 'Field `a` does not exist in `H`.'이던 것. 대입은
  `h.b.a = 8`과 같은 규칙을 따른다(메모리를 가진 필드를 `&H` 너머에서 바꾸면 'Cannot replace a managed value through a
  shared borrow. ...').
- 고침: 구조체 case 안의 필드 대입(`u.p.y = 9`)이 컴파일러 panic('Expected .field, found .case.')이던 것.
- 깨지는 변경(컴파일 오류): `cunion` case의 payload가 빌림 타입이면(`case r &int`) 'A `cunion` type cannot contain the
  borrow type `&int`. Use `Ptr[T]`.'. case 생성자 · 대입이 빌림을 검사하지 않아 빌림이 가리키는 지역보다 오래 살 수 있었다.
- 고침: 구조체가 아닌 타입을 임베딩하면(`b use U`) 'Error: FormatError'이던 문구를 'Embedded field must be a struct type,
  got c_union'으로.
- 고침: 두 겹 임베딩(`Mid`가 `b use Base`이고 `H`가 `m use Mid`)의 안쪽 멤버를 `h.a` · `h.twice()`로 찾지 못하던 것
  ('Field `a` does not exist in `H`.'). 읽기 · 대입 · 메서드 호출 모두 되고, 가까운 임베딩 멤버가 먼저다.
- 깨지는 변경(컴파일 오류): 같은 깊이의 두 임베딩 필드가 같은 이름을 가지면(`a use A`와 `b use B`에 모두 `x`) 전에는 먼저
  선언된 필드가 골라졌다. 이제 Go처럼 '`x` is ambiguous: the embedded fields `a` and `b` both have it. Access it through
  one of them.'이다. 깊이가 다르면 얕은 쪽이 필드 순서와 상관없이 골라진다.
- 고침: 임베딩 멤버의 이름 힌트와 LSP 완성. `h.twise()`는 이제 'Did you mean `twice`?', `h.twice`는 'Did you mean the
  method `twice()`?'이고, `h.` 완성 목록에 임베딩된 타입(두 겹 포함)의 멤버가 나온다. 정의로 이동도 임베딩 필드를 가리킨다.
- 고침: 이름 힌트가 다른 모듈의 private 멤버를 제안하던 것(`h.helpr()`에 'Did you mean `helper`?'). 자기 타입에서는
  오타 자리에 'Can not access the private field `secret` in `Base`.'가 나기도 했다. 이제 보이는 이름만 제안한다.
- 고침: 필드 대입의 오타(`p.gama = 3`)에 힌트가 없던 것. 이제 읽기처럼 'Did you mean `gamma`?'를 붙이고 LSP 빠른 수정도 준다.
  메서드에 대입하면(`p.total = 3`) 'Type `P` does not have a field named `total`. `total` is a method.'이고, 전처럼
  `p.total() = 3`으로 바꾸는 빠른 수정은 주지 않는다. 참조 너머 대입의 오류는 `&P`가 아니라 `P`를 적고, `math.pii = 3`의
  오류는 `3`이 아니라 `pii`를 가리킨다.
- 고침: 템플릿 인스턴스(`[]int`, `Box[int]`)의 LSP 완성에 메서드가 빠지고 필드만 나오던 것. 메서드는 템플릿의 모듈에서
  가져오고(임베딩된 인스턴스도) 시그니처(`fn (&&Slice[]) append(val T) (+2 overloads)`)를 보인다. 남은 한계: 이 인스턴스에서
  `#[cond]`가 거짓인 메서드(복사할 수 없는 원소의 `pop`)도 나오고, 값 뒤에 타입 함수(`fn T :: make`)도 나오며,
  `Box[int].` 뒤는 비어 있다.

## 참조 옵션의 payload 빌림 (findings N-13 · N-17)

- `nx := &n.next.?`(`next ?^N`)가 'TODO: unwrap_nz' 컴파일 오류이던 것을 고쳤다. 옵션 필드 자리를 가리키고, `none`이면
  `n.next.?`처럼 'Expected active choice tag `1`, found `0`.' panic. 다른 이름으로 그 필드를 바꾸면(`h2.next = none`)
  `nx`가 살아 있는 동안 panic한다. 전역 옵션(`r := &G.?` 뒤 `G = none`)과 함수 옵션(`&m.cb.?`)도 같다.
- 고침(건전성): `^M` 값을 `&M` 매개변수에 넘긴 호출(`usem(m)`), 그 `scope` 결과(`r := first(m)`), `&M` 지역 · 필드에
  담은 변환(`var r &M = m`)이 표시되지 않아
  해제된 메모리를 읽던 것. 이제 명시 `usem(&m.*)`처럼 'Cannot change ... while a call or a loop up the stack borrows
  `m`, ...' panic.

## `scope` 호출이 돌려준 빌림의 남은 꼴 (findings N-16, 호출자 쪽)

N-11 · N-12 뒤에도 다음 꼴은 표시가 빠져 해제된 메모리를 읽었다(Debug 'integer does not fit', Release 쓰레기 값).

- `^` 빌림을 빌림으로 넘김: `p := &h; r := first(p)`, 매개변수 `hr &^H`로 `first(hr)`. 이제 `h.*`를 표시한다.
- 원소인 `^`: `take(first(&hs[0]), h2)`, `&m['a']`. 호출 동안 그 대상을 표시한다(인덱스는 지역이나 상수).
- `if` 식 · `?else` 갈래의 `scope` 호출: `r := if (c) first(&h) else h.*.first()`.
- `if (e) |r|:` · `while (e) |r|:` 캡처: `if (opt_of(&h)) |r|:`, `if (?&str(&h.xs[0])) |r|:`. 본문 시작부터 끝까지 표시한다
  (빌림 검사가 캡처를 세는 범위와 같다).
- 깨지는 변경(컴파일 오류): 지역이 원소 `^`를 거친 `scope` 결과를 담으면 `r := first(&hs[0])`는 '`hs[0]` borrows a place
  behind a reference that is read with a call or an index, and a local keeps the borrow. ...'. `n := hs[0]` 뒤 `first(&n)`.
- 깨지는 변경(컴파일 오류): 호출이 돌려준 `^`를 거친 `scope` 결과를 지역에 담거나 실행 코드를 부를 수 있는 호출에 넘기면
  `first(href(&w))`는 'A `scope` call borrows the target of the reference `href(&w)`, which is read with a call, and the
  borrow it returns is kept past the call. Keep the reference in a local first (`n := ...`), then pass it.'.
- 깨지는 변경(컴파일 오류): `scope` 함수가 갈래 안 `scope` 호출로 다른 `^` 너머 자리를 돌려주면(`return
  hr.next.?.opt() ?else &hr.xs[0]`) N-12의 'Can not return a borrow of a place behind `hr.next.?`. ...'.
- 원소의 인덱스는 지역이나 상수만: `take(first(&hs[i + 1]), h2)`도 위 오류다. `n := hs[i + 1]`로 먼저 담는다.
- 남은 꼴: trait 객체 수신자(`d.fst()`, `d ^Dyn[Fst]`), callee 쪽 지역 구조체 필드 · 옵션 지역 · `for` 바인딩을 거친 반환
  (findings N-16). 아래 "`scope` 빌림의 마지막 꼴"에서 막았다.
- 깨지는 변경(컴파일 오류): 같은 문장의 뒤쪽 호출 · 대입이 `scope` 호출이 빌린 자리를 바꿀 수 있으면(`r, k := first(&h),
  grow(h2)`) `&h.xs[0]`과 같은 '`h` borrows a place behind a reference, and a later call or change of this statement
  could change the place ...'.
- 깨지는 변경(컴파일 오류): `scope` 호출 결과를 인자로 받는 호출의 뒤쪽 인자가 그 자리를 바꿀 수 있으면
  (`take(first(&h), grow(h2))`) 'An argument borrows `h` behind a reference, and a later argument of this call could change the place
  before this call gets the borrow. Compute that argument in a statement before this one.'. `if` · `switch` 식 · `?else`
  값, 구조체 인자 안의 빌림도 같다(`take(if (c) &h.xs[0] else first(&h), grow(h2))`, `takep(P{p=&h.xs[0], k=1},
  grow(h2))`). 뒤쪽 인자가 실행 코드를 부를 수 있는 호출이면 자리를 바꾸지 않아도 오류다(`cmp(first(&h),
  first(&h2))`): 앞 결과를 지역에 먼저 담는다.
- 깨지는 변경(컴파일 오류): 안쪽 블록의 빌림을 바깥 블록의 `?&T` 지역이나 구조체 지역에 담으면(`out = r`, `w = W{p=r}`,
  `out = if (c) r else r`)
  `&T` 지역처럼 '`out` would keep a borrow of a place behind a reference past this block, ...'. 전에는 표시가 블록과 함께
  끝나 해제된 메모리를 읽었다.
- 고침: `if` · `switch` 식 · `?else` · `!else`의 한 갈래 호출이 다른 갈래의 빌림을 "뒤쪽 호출"로 세어 `r := if (c)
  &h.xs[0] else first(&h)`가 컴파일 오류이던 것. 갈래는 하나만 돈다.

## `scope` 함수가 돌려준 빌림의 검사 (findings N-11 · N-12)

`scope` 함수 · 메서드가 돌려준 빌림을 지역에 담은 채 다른 `^` 이름으로 값을 바꾸면, 오류 없이 해제된 메모리를 읽었다(종료 0,
쓰레기 값).

- `r := h.first()`(`h ^H`, `fn (scope &H) first() -> scope &int`): 수신자로 빌려준 `h.*`를 이제 `h.*.first()`처럼 표시한다.
  `h2.xs = {9}`는 panic 'Cannot change `h2.xs` while a local borrows `h`, ...'.
- `r := first(&h)`(`fn first(scope hr &^H) -> scope &int: return &hr.xs[0]`): 호출자가 `h`와 함께 그 대상 `h.*`도 표시한다.
- 깨지는 변경(컴파일 오류): `scope` 함수가 돌려주는 빌림은 `^` 하나만 지날 수 있다. `scope` 매개변수 자체(`scope h ^H`)나
  그것이 가리키는 `^`(`scope hr &^H`의 `hr.*`)다. 그 밖의 `^` 너머 자리(`scope w &W`의 `&w.h.xs[0]`, `&hr.next.?.xs[0]`,
  `self.h`를 거친 메서드 결과, 그런 빌림을 담은 지역)는 'Can not return a borrow of a place behind `w.h`. A `scope` function
  returns borrows of places in `w` or behind the reference that `w` is or points to: the caller checks only those. Return
  the reference (`^T`) instead.'. 호출자가 그 자리를 알 수 없어 검사할 수 없다. `^H`를 돌려주고 호출자에서 빌린다.
- 그런 빌림을 담은 지역은 다시 대입해도 돌려줄 수 없다(`r := &hr.next.?.xs[0]` 뒤 `r = &hr.xs[0]; return r`도 오류).
- `scope` 호출이 돌려준 빌림을 다른 호출의 빌림 인자로 넘기면(`take(first(&h), h)`) 그 호출 동안 `h.*`도 검사한다.
- 깨지는 변경(panic): `Future.wait_any(box.span())`(`box ^[]Future[int]`)으로 fiber가 멈춘 사이 `box.* = ...`는 이제 panic
  'Cannot change `box.*` while a call or a loop up the stack borrows `box.span()`, ...'. 명시 `box.*.span()`은 전부터 같았다.

## 컴파일 타임 평가의 단계 한도 (findings O-20)

컴파일 타임 평가(`const` 초기값, `#{...}`, `#for`, 컴파일 타임 함수 호출)에 상한이 없어, 큰 끝값의 `for`나 넓은 재귀
(`const N = spin(3000000)`, `fib(40)`)가 컴파일러를 끝없이 붙잡았다. VM의 fuel · interrupt를 보지 않는 따로 된 해석기라서다.

- 깨지는 변경(컴파일 오류): 컴파일 하나가 컴파일 타임에 반복 · 호출을 합쳐 1000000단계까지 쓸 수 있다. 넘으면 'Compile-time
  evaluation takes too many steps. A compile can take at most 1000000 loop iterations and calls at compile time. Move the
  work to run time.'. 테스트 · 예제는 컴파일 하나에 많아야 2200단계를 쓴다. `const F = fib(30)`(호출 269만 번)도 이제 오류다. 오버로드 후보를 맞춰 보느라 버린 분석의 단계는 세지 않는다.
- 깨지는 변경(컴파일 오류): 버린 분석까지 합친 작업량은 컴파일 하나에 4000000단계까지. 넘으면 'Compile-time evaluation
  takes too many steps. Matching overloaded calls analyzes their arguments again for each candidate, and a compile can take
  at most 4000000 steps counting those. Move the work to run time, or call it outside the overloaded calls.'. 버린 단계를
  돌려주기만 하면, 오버로드 호출 안에 겹겹이 든 인자는 겹마다 후보 수만큼 다시 분석되어 (후보 수)^(깊이) × 1000000단계를
  쓸 수 있었다(후보 셋 다섯 겹이면 끝나지 않음). 모호성 검사 프로브도 한도 오류를 후보 불일치로 삼키지 않는다. 오버로드
  인자 안에서는 겹마다 인자를 (시도한 후보 수 + 1)번쯤 분석하므로 그만큼 적은 단계에서 오류다(후보 넷 · 정확히 맞는 후보
  없음이면 한 겹 `foo(spin(500000))`). 무거운 계산은 `const`에 먼저 담는다. 겹친 오버로드 호출의 분석 자체(ct 평가 없이)가
  겹 수에 지수인 것은 남았다(findings N-31).
- 깨지는 변경(컴파일 오류): 템플릿 인스턴스(타입 · 함수)는 컴파일 하나에 50000개까지. 넘으면 'Too many template instances.
  A compile can create at most 50000 instances of templates. Expand fewer distinct arguments, or move the work to run
  time.'. 겹마다 인자 둘로 자신을 펼치는 템플릿이 겹 수에 지수 시간이었다. 테스트 · 예제의 최대는 2298개.
- 한도에 닿으면 오류 복구(LSP)가 멈춘다. 뒤 선언마다 같은 오류가 이어지지 않는다.
- 고침: 컴파일 타임 `for` 안의 `return`이 남은 반복을 건너뛰기만 하고 끝까지 돌았다(`for 0..1000000000000`에서 첫 반복에
  돌려줘도 끝나지 않음). 이제 루프를 끝낸다.

## 시프트 횟수가 폭 이상일 때의 값 (findings O-22)

`<<` · `>>`는 횟수를 8비트로만 자르고 C의 시프트에 넘겼다. C는 횟수 64 이상을 정의하지 않아, 64 ~ 255의 결과가 컴파일러와
대상 명령의 우연이었다(aarch64 · x86_64 모두 지금은 횟수 mod 64: `1 << 64`가 `1`, `1 << 65`가 `2`).

- 깨지는 변경(값): 횟수가 타입의 폭 이상이면 비트가 모두 밀려나 `<<` · `>>`는 `0`이다(Go와 같음). `asr`은 전처럼 부호
  (`-1` 또는 `0`). 음수 횟수는 큰 횟수로 보아 `1 << -1`도 `0`이다(전에는 `1 << 255`와 같았다).
- 좁은 타입(`r16`, `i32` ...)의 횟수는 그 폭으로 읽는다: `i32`의 `-1`은 큰 횟수라 `0`이다.
- 컴파일 타임 평가(`const C = 1 << 64`, 전에는 `1`)와 상수 접기도 같은 값을 준다.

## 겹친 오버로드 호출의 컴파일 시간 (findings N-31)

오버로드된 함수 호출을 인자로 겹치면(`foo(foo(foo(...)))`) 컴파일 시간이 겹 수에 지수였다. 부모가 후보마다 인자를 다시 분석할
때 안쪽 호출이 자기 후보를 처음부터 다 맞춰 봤기 때문이다(후보 셋 14겹 Debug 12초, 겹마다 약 2.4배).

- 고침: 안쪽 호출은 같은 매칭 안에서 앞서 고른 오버로드 하나만 다시 맞춘다. 14겹 0.6초, 40겹도 같은 수준. 고르는 결과는 같다.
  남은 것: 템플릿 오버로드(`fn foo(a []%T)`)가 섞인 집합과, 오버로드 호출의 lambda 인자 안에 든 호출은 여전히 겹 수에 지수다.
- 곁에 고침: 템플릿 타입 필드의 기본값 안 오버로드 호출의 모호성 검사가, 같은 호출의 인자로 쓴 다른 인스턴스에서 건너뛰어질 수
  있었다. 이제 `sum(Box[?int]{}.v, Box[int]{}.v)`도 `Box[int]`의 모호한 기본값 `h(T(3))`을 'The call is ambiguous: ...'로 알린다(깨지는 변경).

## 컴파일 타임 평가의 메모리 한도 (findings N-30)

단계 한도(O-20)는 값의 크기를 보지 않아, `s = s + s`를 31번 되풀이하는 `const S = dbl(31)`이 메모리 7.4 GB를 쓰고 컴파일러
panic으로 프로세스를 abort했다.

- 깨지는 변경(컴파일 오류): 컴파일 하나의 컴파일 타임 평가는 동시에 256 MiB까지 쥐고, 다시 푼 것을 합쳐 4 GiB까지 할당할 수
  있다. 넘으면 그 할당을 한 가장 안쪽 식에서 'Compile-time evaluation uses too much memory. A compile can hold at most 256 MiB of compile-time values at once. Move the work to run time.' 또는 'Compile-time evaluation allocates too much memory. A compile can allocate at most 4096 MiB at compile time, counting the values freed again. Move the work to run time.'. 문자열 리터럴은 어차피 64 KiB까지라, 정상
  프로그램은 닿지 않는다(한 글자씩 붙여 64 KiB를 만들어도 약 2 GiB).
- 한도 오류로 끝난 평가가 남긴 값은 VM을 내리거나 리셋할 때 쓸어 낸다(누수 없음). 한도 오류는 다음 eval의 VM 리셋을 부르지 않는다.

## 한 글자 리터럴과 `int` · `str` 오버로드 (findings N-32)

`fn f(a int)`를 `fn f(a str)`보다 먼저 선언하면 `f('a')`가 rune(97)으로 `int` 판을 불렀다. 매뉴얼은 '한 글자 리터럴은 먼저
문자열'이라 적었고, 모호성 검사도 이 쌍을 면제해 오류가 없었다.

- 깨지는 변경(고르는 오버로드): 문자열 리터럴(여러 줄 리터럴 포함)은 정확 단계에서 정수 · raw 매개변수(`int`, `byte` ...)에
  맞지 않고, 변환 단계에서도 리터럴을 rune으로 받을 후보(`?T` · `!T` 안 포함)는 다른 후보 뒤에 시도한다. 선언 순서와 상관없이
  `str` · `?str` · `!str` 판이 먼저이고, 문자열 판이 없을 때만 rune으로 넘긴다(`only_rune('a')`는 전처럼 97).
  `fn f(a int)` · `fn f(a ?str)`의 `f('a')`는 모호성 오류도 아니다. `?str` · `!str` 판이 둘 다 있으면 `f('a')`는 모호성
  오류다(전에는 `int` 판). 맞는 후보가 없을 때 알리는 후보는 전과 같다(같은 인자까지 간 것 중 먼저 선언한 것).
- 바뀐 값: `bool('1')`은 `bool(str)`이라 `false`(전에는 rune 49로 `true`). `k(a int, b int)` · `k(a str, b float)`의 `k('a', 1)`은
  `str` 판.
- 고침: `regex.Captures`의 한 글자 이름 그룹 `c['y']`가 rune 121을 번호로 읽어 'Group 121 does not exist. ...' panic이었다.
  이제 이름으로 찾는다. `peg.Capture.@index`도 같은 꼴.
- 남은 것: 괄호로 감싼 리터럴(`f(('a'))`), 컴파일 타임 호출(`const x = f('a')`), 템플릿 후보(`fn f(a %T)`) · 컴파일 타임 전용 후보가 섞인
  집합은 선언 순서대로다(템플릿은 리터럴을 `str`로 받으므로, 미루면 `byte('/')`가 `Raw[] :: @init(x %T)`로 갔다).

## 값의 패딩 바이트를 0으로 (findings O-21)

struct의 필드가 덮지 않는 바이트(좁은 필드 뒤의 패딩, `?byte` 같은 옵션 payload의 나머지, 작은 case가 든 `enum` choice의
나머지)가 초기화되지 않아, raw pointer로 값을 워드 단위로 읽거나 C에 넘기면 앞서 그 자리를 쓴 값이 보였다
(`Mixed{a byte, b int, c byte}`의 셋째 워드가 `3`이 아님).

- 이제 struct · 옵션 · choice · result · `cunion` · 배열 값을 만들 때 필드가 덮지 않는 바이트를 0으로 채운다(첫 빈칸부터
  마지막 빈칸까지 한 번). 스택 · 힙(`^T{...}`) · 상수 모두 같다. 필드만 읽는 코드의 동작은 바뀌지 않는다.
- `cunion` case 대입(`u.i = 7`)은 전처럼 나머지 바이트를 그대로 둔다(C와 같음). 0으로 채우는 것은 값을 만들 때다.

## choice 값의 상수 (findings N-34)

`const A = Shape.mid(7)`처럼 payload가 있는 choice case를 상수로 두면 컴파일러가 panic했다('access of union field ...'). choice를
필드로 가진 struct 상수(`const O = Outer{s=Shape.none}`)도 'Unsupported: Shape .choice' panic이었다.

- 이제 choice 값은 상수가 된다: payload가 있는 case, struct 필드 · 배열 원소 · 다른 choice의 payload로 든 choice, choice를
  돌려주는 컴파일 타임 함수 호출(`const J = mk(5)`). 상수처럼 쓰일 때마다 새 값이다.
- 타입을 적은 상수도 힙 값이 없는 choice · 옵션을 받는다: 전에는 `const S Small = Small.mid(1)` · `const N ?int = 3`이
  'Expected const eligible type, found ...' 오류였다.
- `cunion` 값의 상수(`const U = Un.i(7)`)는 같은 panic 대신 'A `cunion` value can not be made at compile time.' 컴파일 오류다.
- 컴파일 타임 호출의 결과가 컴파일 타임 값이 아니면 panic 대신 'Expected compile-time value.' 컴파일 오류다.

## 컴파일 타임 지역의 메서드 호출

- 컴파일 타임 함수의 지역 · 매개변수에 메서드를 부르면 'Unsupported ct_var' 컴파일 오류였다: `t := ''`, `t = s + s` 뒤
  `return t.len()`을 `const N = churn(3)`이 부르면 실패했다(N-33). 이제 다른 값처럼 부른다. `&self` 메서드(`p.reset()`)는 지역을
  바꾼다.
- 컴파일 타임 함수의 매개변수도 런타임처럼 변수다: `x = x + 3`, `a[1] = n`이 된다(전에는 'Unsupported ct_value'). 매개변수에
  부른 `&self` 메서드는 매개변수를 바꾼다(전에는 복사본을 바꿔 `const`와 런타임 결과가 달랐다).
- 컴파일 타임 대입의 우변이 캡처를 선언하면(`x = switch c: case .a |v| => v + x`) 지역이 여럿일 때 대입이 사라지고 해제된 메모리에
  썼다('panic: write after free', ReleaseSafe에서는 틀린 상수). 우변을 먼저 평가한 뒤 변수를 다시 찾는다.
- `str` 매개변수에도 문자열 리터럴의 메서드(`len()`, 인덱스)가 있다: `fn plen(s str) -> int: return s.len()`을 `const B = plen('hello')`가
  부를 수 있다. 전에는 'Inline eval: Unsupported function: `hostFunc`'. 그래서 Cyber로 쓴 `str` 메서드(`'abc'.last()`)도 된다.
- 컴파일 타임 본문이 없는 함수의 오류가 그 이름을 댄다: `s.upper()`와 `'ab'.upper()`는 'Inline eval: `str.upper` can not run at
  compile time.'(전에는 'Unsupported function: `hostFunc`'와 'Can not find the symbol `upper` for `EvalStr`.').

## 컴파일 타임 값의 `?str`

- 문자열 리터럴이 컴파일 타임 값의 `?str` 자리에 맞지 않았다: `const Z ?str = 'z'`, `?str` 필드(`P{s='a'}`), choice case의
  `?str`(`Shape.opt('o')`), `?str`을 돌려주는 컴파일 타임 함수가 'Expected type `?str`. Found `EvalStr`.'였다(N-35). 옵션은 자식
  타입에 맞는 값을 받는다.
- 컴파일 타임 평가의 타입 오류('Expected type ...')가 그 값을 해제하지 않아 누수가 났다(`x = 'abc'`의 `int` 지역 등).
- 컴파일 타임 호출의 오버로드 선택이 런타임과 같다. 옵션으로 감싸야 하는 인자는 정확 일치가 아니다: `fn k(a ?int)`를 먼저
  선언하면 `const B = k(3)`이 `?int` 판(런타임은 `int` 판)이었고, 이번 고침 그대로라면 `f('x')`도 `?str` 판으로 갔을 것이다. 문자열
  리터럴은 컴파일 타임에도 rune보다 문자열이 먼저다(`fn m(a ?str)` · `fn m(a int)`의 `const C = m('x')`가 `int` 판이었다).
- 상수는 그 리터럴이 가는 오버로드로 간다: `const T str = 'x'`의 `f(T)`가 `fn f(a ?str)` · `fn f(a str)` 사이에서 모호 오류였는데
  이제 `str` 판이다. 둘 다 옵션인 `fn f(a ??str)` · `fn f(a ?str)`의 `const`는 아직 선언 순서가 정한다.
- 컴파일 타임 호출도 런타임처럼 정확 일치 후보를 먼저 찾는다. 그래서 템플릿 후보가 먼저 선언된 `fn f(a %T)` · `fn f(a int)`의
  `const A = f(3)`이 `%T` 판에서 런타임과 같은 `int` 판으로 바뀌었다. 정확 단계에서 맞지 않은 후보의 분석은 step 한도에 세지 않는다.

## 컴파일 타임의 `&&self` 메서드

- `&&self` 메서드(`fn (&&P) set(n int): self.* = P{...}`)를 컴파일 타임에 부르면 컴파일러 panic이었다('Unsupported: ExBorrow
  .ex_borrow' 또는 'incorrect alignment', N-37). 이제 지역 · 매개변수 · 임시 값을 런타임처럼 바꾼다. 컴파일 타임 호출의 수신자가
  맞지 않을 때 정의되지 않은 값을 맞은 것으로 넘기던 결함이 원인이었다.
- 컴파일 타임 메서드 호출의 수신자가 지역 · 매개변수의 필드나 원소면(`o.p.set(9)`, `a[0].set(9)`, `&&self` 안의 `self.p.set(n)`)
  그 자리를 빌린다. 전에는 복사본을 바꿔 `const`가 런타임과 다른 값이 될 수 있었다.
- `&&self` 안에서 `&self` 메서드나 값 수신자 메서드를 부를 수 있다(`self.getx()`, `self.own()`).
- `const` 초기식에서 상수(또는 그 일부)에 `&&self` 메서드를 부르면 런타임처럼 'Cannot exclusively borrow the constant `K`. ...'
  오류다. 전에는 복사본이 바뀐 값이 조용히 나왔다.
- 컴파일 타임 함수 본문의 `_ = f()`(값 버리기)가 컴파일러 panic('Expected .ident, found .void_lit.')이었다. 이제 평가하고 버린다.

## 왼쪽 피연산자인 변수 · 필드의 평가 순서 (findings N-38)

- 이항식의 왼쪽이 지역 · 필드 · 빌림 뒤의 자리(`p.*`, `&self` 안의 `self.x`)일 때, 오른쪽 호출이 빌림으로 그 자리를 바꾸면
  바뀐 값을 읽었다: `n + inc(&n)`이 8, `k.x + k.bump()`가 8이었고 컴파일 타임은 7이었다. 이제 왼쪽에서 오른쪽으로 읽어 7이다.
  리스트 · 구조체 · 벡터 리터럴의 원소(`[]int{n, inc(&n)}`가 `{8, 0}`이었다), 범위와 `for` 범위의 시작, `with Ops` newtype의
  연산자도 같다.
- 남은 것: 복합 대입 좌변의 지역 인덱스(`xs[i] += inc(&i)`)는 바뀐 `i`의 자리에 쓴다.
- 뒤 피연산자에 호출이 있고 그 호출이 자리를 바꿀 수 있을 때(같은 지역을 빌리거나, 다른 지역이 그 지역의 빌림을 쥐었거나,
  자리가 기대는 빌림 지역을 다시 쓰거나)만 미리 읽는다. 그 밖의 식은 바이트코드가 그대로다. managed 값은 복사해 둔다.
- 메서드 수신자는 빌림이라 메서드가 실행될 때 읽는다: `s.concat(put(&&s))`와 `` fn (&A) `+` `` 연산자 메서드의 왼쪽은
  인자가 바꾼 값을 본다(findings N-39).

## 컴파일 타임 임시 값의 `scope` 메서드 (findings N-36)

- 컴파일 타임 평가에서 임시 값에 `scope` 메서드를 부르면(`fn (scope &P) me() -> scope &P`의 `P{x=5, s='abc'}.me().x`) 돌려받은
  빌림이 이미 해제된 값을 가리켜 0 같은 틀린 값이 나왔다(런타임은 5). 이제 런타임처럼 임시 값이 그 문장 끝까지 살아 있다.
  필드 읽기, 다른 메서드 호출, 인자로 넘기기, `.*` 복사, 반복문 안에서 모두 런타임과 같다. `scope` 연산자 메서드의 왼쪽
  피연산자(`(mk(5) + 1).x`)와 `scope` `@index`의 수신자(`W{p=mk(5)}[0].x`)도 같다.

## 바깥 호출이 빌린 자리를 안쪽 호출이 바꾸기 (findings N-39)

- 깨지는 변경: 바깥 호출의 수신자나 앞 인자가 빌린 자리를 뒤 인자 안의 호출이 `&&`로 빌리면(`&&self` 메서드 포함) 컴파일 오류다:
  'Cannot borrow `v` exclusively while the receiver `v` is still borrowed in this expression: it would see the change. Assign the
  inner call to a local first.' 전에는 바깥 호출이 바뀐 값을 읽었다: `v.add(reset(&&v))`가 8, `st + put(&&st)`가 `'zzb'`.
  `sum(&v, v.bump())`, 메서드 안의 `self.v.add(self.zap())`, `==`의 왼쪽, 리터럴의 빌림 필드도 같다.
- 안쪽 호출이 읽기만 하면(`v.add(read(&v))`) 그대로 되고, 다른 필드(`plus(&v.n, set(&&v.m))`)도 된다. 필드는 첫 단계만 가른다
  (`q.p.a`와 `q.p.b`는 같은 자리로 본다).
- 값을 바꾸는 수신자(`&&self`: `xs.append(xs.pop().?)`, `xs += xs.pop().?`), 인덱스 대입의 수신자(`xs[0] = grow(&&xs)`), 리스트 ·
  맵 원소인 수신자(`m['a'].append(rm(&&m))`)는 인자 뒤에 자리를 쓰거나 찾으므로 전처럼 바뀐 것을 본다.
- 인자로 넘긴 클로저 안의 호출도 안쪽 호출로 본다(`v.later(fn() -> int => v.bump(0))`는 오류).
- 저장소 · tars-agent · cyber.nvim의 `.cy` 1594개 중 새로 걸린 곳은 없었다.


## 컴파일 타임 빌림 인자와 span 리터럴 (findings N-40)

- 컴파일 타임 평가에서 `&` · `&&` 인자가 타입 식으로만 읽혀 `id(&P{x=3, s='abc'}).x`가 'Expected type `Any`. Found `P`.'였고,
  `[&]int` 매개변수에 span 리터럴(`first({4, 5})`)을 주면 'Unsupported compile-time expression: `init_lit`'였다. 이제 런타임과
  같다: 지역 · 매개변수(`read(&n)`, `bump(&&p)`)와 그 필드 · 원소(`bump(&&o.p)`)를 빌리고, 임시 값과 span 리터럴의 원소는 그 문장
  끝까지 산다. 지역에 담은 span 리터럴(`var xs [&]int = {1, 2}`)은 블록 끝까지 산다. 지역의 빌림(`r := &p`)은 뒤에 `p`에 대입한
  값을 본다. 글자 리터럴을 담은 지역(`s := 'abc'`)은 빌리면 `str`이 된다. `[&]T` · `[&const]T`의 인덱싱도 되고, 범위 밖 인덱스는
  컴파일 오류다. 필드로 만든 span(`{base=&n, length=100}`)의 인덱싱은 컴파일러 메모리를 넘어 읽을 수 있어 컴파일 오류다('A span
  can be indexed at compile time only when it views the elements of a span literal.'). span 원소 대입은 아직 안 된다.
- 상수의 `&&K`는 런타임처럼 'Cannot exclusively borrow the constant `K`. ...' 컴파일 오류다.

## 겹친 오버로드 호출의 남은 지수 (findings N-31)

- 템플릿 후보(`fn foo(a []%T)`)가 섞인 오버로드를 겹쳐 부르거나, 오버로드 호출의 lambda 인자 안에서 오버로드 호출을 겹치면
  컴파일 시간이 깊이에 지수였다(Debug 14겹 11초, lambda 6겹 10초). 이제 30겹도 1초 남짓이다. 고르는 오버로드는 그대로다.
- 오버로드 호출의 lambda 인자 안 `switch`에서 `#for`로 전개한 case의 오버로드 호출이 첫 case가 고른 오버로드를 다른 case에서도
  썼다(capture가 `?int`인 case와 `int`인 case가 모두 `pk(?int)`). 이제 case마다 고른다.

## 컴파일 타임 `Ptr` 역참조 (findings N-41)

- 컴파일 타임 평가가 정수로 만든 `Ptr[T]`를 역참조하면(`p := as[Ptr[int]] 4096` 뒤 `p.*`, `(p + 1).*`, `p.* = 3`, `none`인 `Ptr`)
  컴파일러가 segfault했다. 컴파일 타임 메모리는 컴파일러(임베딩 호스트)의 것이라 `deny_raw_ptrs`가 아니어도 막는다. 이제 컴파일
  오류다: 'Cannot dereference `Ptr[int]` at compile time.' 컴파일 타임 builtin이 돌려준 `Ptr`(`type.info`의 필드 목록 등
  `EvalBuffer` 원소)은 전처럼 읽는다. `&T` · `&&T` 메서드의 수신자로 준 `Ptr[S]`(`p.set()`)와 `Ptr[RawBuffer[T]]`의 인덱싱도 같은
  오류다. 호스트가 `deny_raw_ptrs`를 켜도 컴파일 타임 함수 본문은 그 검사를 건너뛰었다(위 segfault가 그 호스트에서도 났다). 이제
  컴파일 타임 평가도 'Raw pointer type `Ptr[int]` is not allowed. ...'로 거른다. 컴파일 타임 `p + n`의 음수 `n`은 컴파일러 panic 대신 런타임처럼 주소를 뺀다. 런타임 `Ptr`은 그대로다.

## 오버로드된 함수 이름의 템플릿 인자와 빌림 (findings N-28 · N-29)

- `fnsym` `const` 템플릿 매개변수에 오버로드된 이름을 주면(`Foo[twice]`) 'Unsupported conversion to compile-time value: func'였다.
  이제 함수 값처럼 서명이 맞는 오버로드 하나를 고른다. 맞는 것이 하나가 아니면 '`twice` names 2 overloaded functions, and not
  exactly one of them has the signature `fn(float) -> float`.'
- 함수 이름을 빌리면 오버로드 여부에 따라 'Expected value expression. Found a compile-time symbol.'(`&twice`)이나 'Cannot borrow
  a temporary value.'(`a := &one`)였고, 인자로 넘긴 `&one`은 컴파일러가 panic했다. 이제 모두 컴파일 오류다(깨지는 변경): 'Cannot
  borrow the function `one`. A function is already a value: `f := one`.' `&&one`도 같은 꼴이다. 함수 타입 매개변수에는 이름을
  그대로 준다.

## `scope` 빌림의 마지막 꼴 (findings N-16)

다음 꼴은 검사가 빠져 다른 `^` 이름으로 바꾼 뒤 해제된 메모리를 읽었다(Debug 'integer does not fit', 134).

- 깨지는 변경(컴파일 오류): `scope` 함수가 다른 `^` 너머 빌림을 지역을 거쳐 돌려주는 꼴. 구조체 지역의 필드(`b :=
  B{p=&hr.next.?.xs[0]}` 뒤 `return b.p`), 옵션 지역(`o := hr.next.?.opt()` 뒤 `return o.?`), 그런 자리를 도는 `for`의
  캡처와 그 복사(`for hr.next.?.xs |&x|: return x`)는 'Can not return a borrow of a place behind `b`. ...'.
- 깨지는 변경(컴파일 오류): trait 객체 메서드가 돌려준 빌림(`r := d.fst()`, `d ^Dyn[Fst]`)을 지역에 담거나 대상을 바꿀 수
  있는 호출에 넘기면 'A method of the trait object `d` returns a borrow, which a local or a call that can change the
  object can not keep: the object behind the reference can not be checked while the borrow lives. Read the value in the
  same expression (`print(d.fst().*)`), or call the method on the concrete type.'. `&d.fst().*`를 담는 것도 같다. 대상의
  타입 · 크기를 정적으로 몰라 표시할 수 없다. 같은 식 안에서 값을 읽는 것(`print(d.fst().*)`)은 되고, 결과가 수신자가 아닌
  `scope` 인자를 빌리는 메서드(`d.sel(&s)`)는 그 인자를 표시한다.
- 고침: 한 줄 `!else |e|:` 블록 값을 받는 호출의 뒤쪽 인자(`take(first_res(&h) !else |e|: return, grow(h2))`)가 빌린 자리를
  바꾸던 것. `?else:` 블록처럼 '... a later argument of this call could change the place ...' 컴파일 오류다. 갈래 값 인자
  문구에 `!else`를 더했다('... through the value of an `if` or `switch` expression, `?else` or `!else`, ...').
- 남은 구멍(findings N-42 · N-43): 아래 꼴은 여전히 해제된 메모리를 읽는다(이번 변경 전부터).
  `scope` 함수가 지역 흐름(갈래 값, `?else` · `!else` 기본값, 빌림의 빌림, `?&T(x)` 변환, 다중 대입, 벡터 원소)을 거쳐 다른
  `^` 너머 빌림을 돌려주는 꼴, 호출 결과 span의 원소 빌림을 담는 꼴(`r := &h.items()[0]`), trait 메서드가 준 span의 `for`.

## 뒤에 선언한 함수의 같은 이름 지역 (findings N-44)

- 고침: 블록 뒤쪽에 선언한 함수 · 타입 본문에 같은 이름 지역이 있으면(`fn later(): r := 5`) 앞의 지역 `r`이 담은 빌림이
  블록 끝까지 이어져, 마지막 사용 뒤 `h2.xs = {'b'}`가 'Cannot change `h2.xs` while a local borrows `h.xs[0]`, ...'
  panic을 냈다. 최상위의 함수 · 타입 · trait · 템플릿 · `const` · `global` · `use` 선언은 main 블록의 지역을 읽지 못하므로
  마지막 사용을 찾을 때 건너뛴다. 문장 뒤 주석이나 문자열에 같은 이름이 있으면 여전히 사용으로 센다(안전 쪽, 아래 N-51 재리뷰 항목에서 고침).

## 호출 결과 span의 원소와 옵션 변환 (findings N-43 일부)

- 고침: `scope` 호출이 돌려준 span의 원소 빌림을 지역에 담는 꼴(`r := &hh.items()[0]`, `hh ^H`)과 `scope` 호출 결과를
  옵션으로 바꿔 담는 꼴(`o := ?&str(hh.fst())`, `?&str(&hh.items()[0])`, `?W(W{p=hh.fst()})`)이 아무것도 표시하지 않아,
  다른 이름으로 바꾸면 해제된 메모리를 읽었다. 이제 호출이 빌린 `hh`를 표시해 'Cannot change `h2.xs` while a local
  borrows `hh`, ...' panic이 난다.
- 깨지는 변경(컴파일 오류): trait 객체 메서드가 준 span의 원소(`r := &d.items()[0]`)와 옵션 변환(`o := ?&str(d.fst())`)을
  지역에 담으면 다른 trait 결과처럼 'A method of the trait object `d` returns a borrow, ...'. 같은 식 안에서 읽는 것은 된다.
- 깨지는 변경(컴파일 오류): 원소 인덱스나 같은 문장의 다른 식에 호출이 있으면(`r := &hh.items()[hh.items().len() - 1]`,
  `a, b := &hh.items()[0], &hh.items()[1]`) 다른 `scope` 결과처럼 '... a later call or change of this statement could
  change the place ...'. 인덱스를 앞 문장에서 구한다.
- 남은 구멍(findings N-43 · N-45): trait span의 `for`, 갈래 값 안의 원소 빌림(`if (c) &hh.items()[0] else ...`),
  `&hh.fst().*`, 값 지역 · 값 전역의 `&xs.span()[0]`은 여전히 해제된 메모리를 읽는다(이번 변경 전부터).

## span 원소 빌림의 주인 (findings N-45)

- 깨지는 변경(컴파일 오류): span의 원소 빌림(`r := &sp[0]`, `sp := xs.span()`)이 span이 빌린 주인을 빌린다. 전에는 주인이
  없어 `r := &xs.span()[0]` · `r := &h.items()[0]`(`items() -> scope [&]str`) 뒤 `xs = {'zz'}`가 통과하고 `r.*`가 해제된
  메모리를 읽었다. 이제 'Expected exclusive access. There is another active borrow to `xs`.'. span 지역의 마지막 사용 뒤에도
  원소 빌림이 살아 있으면 주인을 바꿀 수 없다. 원소 빌림의 마지막 사용 뒤에는 바꿀 수 있다.

## `scope` 함수가 지역 흐름으로 돌려주는 다른 `^` 너머 빌림 (findings N-42)

- 깨지는 변경(컴파일 오류): `scope` 함수가 다른 `^` 너머 빌림(`&hr.next.?.xs[0]`)을 지역 흐름을 거쳐 돌려주면 이제 'Can not
  return a borrow of a place behind `y`. ...'이다. 전에는 통과하고 호출자가 다른 이름으로 바꾼 뒤 해제된 메모리를 읽었다
  ('Retaining untracked heap object', 134). 닫힌 꼴: 갈래 값(`y := if (c) q else &hr.xs[0]`, `return if (c) q else ...`,
  `switch` 식의 캡처), `?else` · `!else`의 왼쪽(`o ?else &hr.xs[0]`, `o !else |e|: panic(...)`), 빌림의 빌림(`pp := &q;
  return pp.*`, `bb := &b; return bb.p`), 옵션 변환(`o := ?&str(q); return o.?`), 다중 대입(`y, k := q, 1`), 벡터 원소
  (`[2]&str{&hr.next.?.xs[0], ...}[0]`), `while o |y|`의 캡처.
- 깨지는 변경(컴파일 오류): 루프 앞에 선언한 지역이 루프 안에서 처음 그런 빌림을 받으면(`for hr.next.?.xs |&x|: q = p; p =
  x`) '`p` would keep a borrow of a place behind a reference other than the `scope` parameter into the next iteration of
  this loop, which a `scope` function can not follow. Declare `p` in the loop, or keep a reference (`^T`) instead.'. 다음
  반복의 앞 문장(`q = p`)이 그 빌림을 옮겨 돌려줄 수 있었다. 갈래 안의 재대입(`if c: y = p`)은 합류 뒤에도 그 빌림을 담은
  것으로 본다.
- 고침(오탐): 그런 빌림을 담았던 지역에 `scope` 매개변수 너머 빌림을 다시 대입하면(`q = &hr.xs[0]; return q`, 루프 캡처의
  복사 `y := x; y = &hr.xs[0]`) 돌려줄 수 있다. 전에는 같은 컴파일 오류였다. 같은 블록의 재대입만 해당한다.
- 루프 back-edge로 함수 지역의 빌림을 돌려주는 꼴(`for 0..2 |i|: q = t; t = &s` 뒤 `return q`)은 아래 N-46 절에서
  닫았다.

## 루프 back-edge로 넘어가는 다른 주인의 빌림 (findings N-46)

- 깨지는 변경(컴파일 오류): 루프 앞에 선언한 지역이 루프 안에서 다른 주인의 빌림을 받고(`t = &s2[0]`, 필드 `h.b = &s2[0]`)
  루프가 그 지역을 또 부르면 '`t` gets a borrow of `s2` in this loop that it did not hold when the loop began, and the loop
  uses `t` again: the next iteration would use that borrow before the checker sees it. Declare `t` in the loop, or keep an
  index or a reference (`^T`) instead.'이다. 검사기는 루프 본문을 루프 시작 때의 빌림으로 한 번만 지나서, 다음 반복의 앞
  문장(`q = t`)이 새 빌림을 옮기는 것을 보지 못했다. 전에는 루프 뒤 `s2 = {...}`가 통과해 `q`가 해제된 메모리를 읽었고,
  `scope` 함수는 루프를 거쳐 함수 지역의 빌림을 돌려줬다('Retaining untracked heap object', 134).
- 깨지는 변경(컴파일 오류): 루프가 새 주인을 대입 밖에서 부르면(`if i == 1: s2 = {...}` 뒤 `if i == 0: t = &s2[0]`)
  '`t` gets a borrow of `s2` in this loop that it did not hold when the loop began, and the loop names `s2` elsewhere: the
  next iteration could change `s2` before the checker sees the borrow. ...'이다. 다음 반복의 앞 문장이 주인을 바꿀 수 있다.
  루프가 빌린 목록(`for ys |&y|`)은 바뀔 수 없어 예외다. 같은 주인의 다른 필드(`&p.a[0]` 뒤 `&p.b[0]`)도 새 빌림이다.
  주석 · 문자열의 글자 부분 · 리터럴 필드 이름(`P{hit=1}`)의 이름은 세지 않는다.
- 같은 주인의 빌림(`for xs |&x|: if ...: best = x`), 루프 안에서 그 지역을 한 번만 부르는 대입(루프 뒤에서 읽기)은 그대로다.
  대입 뒤 바로 `break`하는 꼴(`found = y; print(found.?.*); break`)도 아직 거부된다(아래 완화 항목에서 `break`가 대입 바로
  다음 줄이면 받는다).
  처음에 빌림이 없던 지역(`var prev ?&str = none`)도 새 주인을 받는 것으로 본다: `for xs |&x|: ...prev...; prev = x`는
  거부된다. 앞 원소는 인덱스로 읽는다(`for 1..xs.len() |i|`). 아래 완화 항목에서 `for` 루프의 이 꼴은 받는다.

## `scope` 호출을 거친 빌림의 남은 꼴과 조건 오탐 (findings N-43)

- 고침: 갈래 값 안의 `scope` 호출 span 원소(`r := if (c) &hh.items()[0] else ...`, `x ?else &hh.items()[0]`, `switch` 식
  갈래), `scope` 호출 결과를 거친 자리(`r := &hh.fst().*`, `r := &hh.efst().name`), span 원소에서 다시 부른 `scope`
  호출(`s := hh.elems()[0].tags.span()`)을 지역에 담으면 아무것도 표시하지 않아, 다른 이름으로 바꾸면 해제된 메모리를
  읽었다. 이제 호출이 빌린 `hh`를 표시해 'Cannot change `h2.xs` while a local borrows `hh`, ...' panic이 난다.
- 깨지는 변경(컴파일 오류): 값 타입 전역의 `scope` 메서드 결과를 거친 빌림(`r := &G.items()[0]`, `o := ?&str(G.fst())`)과
  전역 리스트 · 맵 안을 빌린 갈래 값(`r := if (c) &G.xs[0] else &d`, `r := o ?else &G.xs[0]`, 감싼 `?&str(if ...)`)과
  그런 빌림을 담은 구조체 리터럴(`w := W{p=G.fst()}`)을 지역에 담으면
  '`&G.xs[0]` borrows into a list or a map that a global holds, ...'. 같은 문장 안에서 쓰는 것은 된다.
- 오탐 고침: `if` · `while` 조건의 `scope` 호출(`while hh.items().len() < 4: h2.xs = ...`)이 문장 끝, 즉 본문 끝까지 표시를
  남겨 본문의 변경이 'Cannot change `h2.xs` while a call or a loop up the stack borrows `hh`, ...' panic을 냈다. 조건의
  임시 값은 이제 조건이 끝날 때 정리된다(그 소멸자도 본문 전에 돈다).

## 전역 리스트를 빌린 캡처 · 인자와 갈래 값 span (findings N-47 · N-48)

- 깨지는 변경(컴파일 오류): 전역 리스트 · 맵 안을 빌린 옵션의 unwrap 캡처(`if ?&str(&G.xs[0]) |v|:`, 갈래 값으로 감싼 꼴도)는
  블록 내내 빌림이 살아 본문이 전역을 바꾸면 해제된 메모리를 읽었다. 이제 '`?&str(&G.xs[0])` borrows into a list or a map
  that a global holds, ...'. 전역 값의 `scope` 메서드가 준 빌림의 캡처(`if S.find(k) |it|:`, `fn (scope &St) find(n str) ->
  scope ?&It`)도 같다. 사본을 주는 `if G.m.get(k) |v|:`는 그대로 되고, 캡처 대신 문장 안에서 쓰면(`show(S.find(k).?)`) 실행
  시간 표시로 검사한다.
- 깨지는 변경(컴파일 오류): 전역 리스트 · 맵 안을 갈래 값이나 전역을 잡은 호출 결과로 빌려 프로그램 함수에 넘기는 인자
  (`take(if (c) &G.xs[0] else &G.xs[1])`, `take(G.get_or_put(k, v))`)는 callee가 전역을 바꾸면 해제된 메모리를 읽었다. 이제
  '... borrows into a list or a map that a global holds through the value of an `if` or `switch` expression, `?else` or a
  call such as `G.get_or_put(k, v)`, ...'. 자리를 바로 넘기면(`take(&G.xs[0])`) 전처럼 실행 시간 표시로 검사한다.
  `show(if (c) &G.items()[0] else ...)`도 이 규칙에 걸린다.
- 고침: 갈래 값이 준 `scope` 호출 span의 원소를 지역에 담거나(`r := &(if (c) hh.items() else hh.items())[0]`) 그 span을
  순회하면(`for (if (c) hh.items() else ...) |it|:`, `?else`, 전역 `G.items()`도) 아무것도 표시하지 않았다. 이제 갈래가 빌린
  `hh` · `G`를 표시해 'Cannot change `h2.xs` while a call or a loop up the stack borrows `hh`, ...' panic이 난다.
- 고침(세션 2 리뷰, findings N-49): 갈래 값을 거친 iterable(`for (if (c) hh.items() else ...)[0..] |it|:`, `.span()`, `.?`,
  `(if ...)[0].tags`)과 전역 리스트 · 맵 원소의 span(`for M['a'].span() |it|: M = {}`, `for L[0].tags.span()`)을 순회하면
  아무것도 표시하지 않았다. 이제 갈래가 빌린 자리나 뿌리 전역을 루프 동안 표시해 'Cannot change `M` while a call or a loop up
  the stack borrows ...' panic이 난다. 전역을 잡은 호출 결과의 순회(`for M.get_or_put(k, {}) |it|:`)와 전역 원소 자리를 빌린
  갈래 iterable(`for (if (c) &M['a'] else ...) |it|:`)은 컴파일 오류.
- 깨지는 변경(컴파일 오류, findings N-50): 갈래 값이 전역 자리 자체(`&G.xs`)나 전역 `scope` 호출의 span일 때 그 원소를
  지역에 담거나(`r := &(if (c) G.items() else G.items())[0]`) 프로그램 함수에 넘기면(`take(&(if (c) &G.xs else &G.ys)[0])`)
  해제된 메모리를 읽었다. 이제 전역 버퍼 규칙에 걸린다.
- 고침(findings N-51): 전역을 빌린 지역을 거친 빌림(`gg := &G; take(&gg.xs[0])`에서 callee가 `G.xs = {}`, `r := &gg.xs[0]`
  뒤 `G.xs = {}`)이 해제된 메모리를 읽었다. 이제 메모리를 관리하는 전역 자리를 빌린 지역(`gg := &G`, `xs := &G.xs`)은 살아
  있는 동안 그 자리를 표시해 'Cannot change `G.xs` while a local borrows `G`, ...' panic이 난다. 마지막 사용 뒤의 대입은 된다.
- 고침: 마지막 사용 판정이 주석과 문자열 글자 속 이름(`-- g is done`, `'g'`)을 사용으로 세지 않는다. 전에는 그런 줄까지 지역의
  빌림이 이어져 맞는 코드가 'Cannot change ... while a local borrows ...' 오류나 panic을 냈다.
- 고침(findings N-52): 전역 리스트 원소를 통째로 대입(`G.es[0] = E{...}`)할 때 그 원소 안을 빌린 호출 · 루프 · 지역
  (`tk(&G.es[0].tags[0])`, `for G.es[0].tags |&t|`)을 보지 않아 해제된 메모리를 읽었다. 이제 원소 필드 대입처럼
  'Cannot change `G.es[0]` while a call or a loop up the stack borrows ...' panic이 난다.
- 고침(findings N-53): 전역 자리를 빌린 값이 지역 · 루프로 흐르는 남은 길이 해제된 메모리를 읽었다. 갈래 값을 지역에 묶음
  (`gg := if (c) &G else &G`, `o ?else &G`), 다중 선언(`gg, n := &G, 1`), `&&` 매개변수로 쓰기(`setp(&&w, &G)`)는 이제 지역이
  살아 있는 동안 전역을 표시하고, 갈래 값의 순회(`for (if (c) &G.xs else &G.xs) |&x|`)는 루프 동안 표시한다. 안쪽 갈래와 옵션
  갈래의 `.?`를 거친 인자(`take(&(if (c) ?&H(&G) else none).?.xs[0])`)는 컴파일 오류다.
- 깨지는 변경: 전역이나 참조 뒤 자리를 빌린 지역(`gg := &G`, `xs := &h.xs`)을 lambda가 캡처하면 컴파일 오류 'A lambda can not
  capture `gg`, which borrows a place that a global or a reference holds: ...'. 표시가 지역의 마지막 사용에서 끝나 lambda가
  그 뒤에 돌면 해제된 메모리를 읽었다. lambda 안에서 빌린다.
- 깨지는 변경(N-52의 결과): 전역 리스트를 순회하는 동안 그 원소를 통째로 바꾸면(`for G.xs |i, x|: G.xs[i] = x + '!'`) panic이다.
  리스트 안의 표시는 리스트 전체를 덮는다. 지역 리스트의 같은 꼴은 전부터 컴파일 오류였다. 새 값을 모아 루프 뒤에 대입한다.
- 고침(findings N-54): 참조가 가리키는 리스트의 원소(`p[0]` of `p ^[]E`, 전역 `GP ^[]E`, 필드 `n.es ^[]E`, `^Array[E]`)를 빌린
  호출 · 루프 · 지역이 있는 동안 `p[0] = E{...}`나 `p[0].tags = {}`로 바꾸면 해제된 메모리를 읽었다. 이제 `p.*[0]`처럼 참조의
  대상을 표시해 'Cannot change `p[0]` while ... borrows `p[0].tags[0]`, ...' panic이 난다.
- 고침(findings N-55): 호출이 돌려준 span의 원소를 통째로 바꾸기(`G.es.span()[0] = E{...}`, `h.elems()[0] = v`)가 span
  매개변수처럼 컴파일 오류 'Cannot replace a managed value through a span `[&]T`, ...'다. 전에는 그 원소 안을 빌린 쪽이 해제된
  메모리를 읽었다.
- 완화: 앞 원소 기억(`var prev ?&str = none; for xs |&x|: ...prev...; prev = x`)이 이제 컴파일된다. `for` 루프가 목록을 끝까지
  빌리므로 다음 반복으로 넘어가는 빌림이 안전하다. 루프가 빌림을 담을 수 있는 다른 루프 앞 지역을 부르면(`keep = prev`) 전처럼
  '`keep` gets a borrow of `prev` in this loop ...' 오류다.
- 고침(N-53 리뷰): 조건이나 인자로만 쓴 전역 빌림(`x := if (cnt(&G) > 0) &d else &d2`, `x, m := &d, (&G).xs.len()`)이 지역을
  전역 표시로 묶어 뒤의 `G.xs = ...`가 panic하던 오탐을 고쳤다. 다른 자리와 함께 갈래 값을 담은 리터럴(`W2{a=&K, b=if (c) &G
  else &G}`)은 이제 갈래가 빌린 자리도 표시한다.
- 깨지는 변경: 함수가 빌림 매개변수를 거쳐 전역 빌림을 호출자에게 남기면(`out.p = &G` of `out &&WH`) 컴파일 오류 '`out` would
  keep a borrow of a global that manages memory for the caller, which can not check it. ...'. 호출자가 표시할 `&G`가 없어 해제된
  메모리를 읽었다. 빌림을 인자로 받는다(`set(&&w, &G)`).
- 완화: 루프 앞 지역이 루프 안에서 새 빌림을 받은 바로 다음 줄이 `break`면(`hit = &xs[i]` 뒤 `break`) 그 루프의 back-edge
  오류('... gets a borrow of ... in this loop ...')가 나지 않는다. 바깥 루프는 전처럼 본다.
- 고침(세션 3 리뷰): 앞 원소 기억 완화가 한 대입의 두 번째 주인(`prev = if (c) x else &d[0]`)을 놓쳐 해제된 메모리를 읽던 것,
  참조 목록의 빌림 순회(`for p.* |&x|`)에도 완화가 적용되던 것, `o := &&out.*; o.p = &G`가 통과하던 것을 막았다. N-54 고침이
  `^T` 필드 슬롯의 빌림(`r := &a.n.r`)을 대상 목록으로 옮겨 생긴 use-after-free도 고쳤다.
- 고침(N-58): 빌림 지역을 다중 대입으로 전역 빌림에 다시 묶으면(`g, n = &G, 1`) 다음 빌림에서 컴파일러가 'integer overflow'로
  멈췄다. 이제 `g = &G`와 같게 묶여 전역 표시가 해제를 panic으로 잡는다. 루프 안에서 같은 꼴이 내던 오류('`g` can not outlive
  `_multi`')도 단일 대입과 같은 문구가 된다.
- 고침: 다중 대입 · 다중 선언이 전역 리스트 안을 빌린 값(`r, n := &G.xs[0], 1`)을 받으면 검사 없이 통과해 해제된 메모리를
  읽었다. 이제 `r := &G.xs[0]`과 같은 컴파일 오류다. `out.p, n = &G, 1`(빌림 매개변수 `out`)도 `out.p = &G`와 같은 오류다.
- 고침: 필드에 전역 리스트 안의 빌림을 대입하면(`w.p = &G.xs[0]`) 통과해 `G.xs = {}` 뒤 해제된 메모리를 읽었다. 이제 리터럴
  `W{p=&G.xs[0]}`과 같은 컴파일 오류다.
- 고침: `scope` 매개변수가 첫 번째가 아닌 함수(`fn pick2(n int, scope a &str) -> scope &str`)의 결과가 전역 리스트 안을
  빌리면 검사 없이 통과했다. 이제 `r := pick2(1, &G.xs[0])`도 첫 번째 꼴과 같은 컴파일 오류다. `&W` 메서드에 전역 리스트 안의
  빌림을 `scope` 인자로 넘기는 것(`w.set(&G.xs[0])`)도 그 메서드가 필드에 담을 수 있어 컴파일 오류다.
- 고침: 다중 선언이 임시값의 빌림을 받던 것(`r, n := &mk().xs[0], 1`)을 `r := &mk().xs[0]`처럼 'Cannot assign to local `r`
  with a value that has a shorter lifetime.'으로 막는다.

## 원소 읽기 `first` · `get` · `count`, enum 값의 `name()`, `parse_args`의 `--`

- 새로 생김: `xs.first()`(빈 목록이면 `last()`처럼 panic), `xs.get(i) -> ?T`(범위 밖이면 `none`), `xs.count(pred)`(조건이
  참인 원소 수). `Slice` · `Array` · `[&]T` · `[&const]T`에 있고, span 둘에는 `last()`도 생겼다.
- 새로 생김: 모든 enum 값의 `e.name()`이 선언한 case 이름을 준다(`Fruit.kiwi.name()`은 `'kiwi'`, `str(e)`는 그대로
  `'Fruit.kiwi'`). enum이 직접 선언한 `name`이 먼저다.
- 깨지는 변경: `os.parse_args`가 `opts`에 없는 `-x`를 만나면 'Unknown option `-x`. Options: ...'를 stderr에 찍고 종료 코드 2로
  끝난다. 전에는 조용히 `rest`에 넣었다. `--` 뒤의 인자는 옵션으로 읽지 않고 모두 `rest`로 간다. `-` 하나와 음수(`-5`)는
  인자다. 모르는 옵션을 넘겨받던 스크립트는 `opts`에 이름을 더하거나 `--` 뒤에 둔다.
- 새로 생김: `os.parse_args(opts, cmd_args)`가 주어진 인자 목록을 읽는다(시험 · 하위 명령).
- `src/tools/cbindgen.cy`: clang 인자는 `-clang=-I...`로 준다(전에는 `-clang -I...`).
- `parse_args`의 수 판정은 `float.parse`로(`-1e3`은 인자, `-9z`는 모르는 옵션), 문구의 인자는 `escape()`로 찍는다.
  `--min=3`처럼 GNU 꼴로 쓴 아는 옵션에는 'Write `-min` with one hyphen.'을 준다.
- 고침: 백틱 case에 바로 메서드를 부르면(``E.`return`.name()``) 위치 없는 'Error: Unexpected'였다.

## 0.5.11 전 리뷰가 찾은 것

- 고침: `no_proxy`에 호스트 없는 `:port` 항목(`no_proxy=':80'`)이 있고 포트가 요청과 같으면 'index out of bounds' panic으로
  프로세스가 끝났다. 이제 그 항목은 건너뛴다(curl과 같음).
- 고침: `compress.unpack(.zstd, []byte{})`가 빈 결과로 성공했다. 이제 다른 형식처럼 `error.Corrupt`다(`zstd -d`와 같음).
- 고침: fiber 안의 `net.connect`가 연결을 기다리는 사이 취소되면(`Scope.timeout` · `cancel_after`) 그 소켓이 닫히지 않고
  남았다. 이제 기다리는 동안 소켓을 소멸자가 닫는 값에 담는다. 연결 뒤 `getsockopt`가 실패하면 성공으로 치던 것도 오류로 돌려준다.
- 고침(N-46 오탐): 루프 앞 지역이 루프 안에서 새 빌림을 받을 때, 0.5.10이 받던 세 꼴을 거부했다. `&self` · `scope`
  매개변수가 주인인 prev · best 루프(`for self.items |&it|: ...; last = it`), 바깥 `for`의 캡처를 쓰는 중첩 루프
  (`for p.items |&it|: for it.tags |&t|: best = t`), 주인을 읽기만 하는 인덱스 루프(`for 0..xs.len() |i|: if
  xs[i].len() > 3: best = &xs[i]`). 이제 루프가 빌린 주인 자신과 그 루프 안 지역은 세지 않고, 끝이 `.len()`까지인 원소 ·
  필드 읽기는 주인을 이름한 것으로 치지 않는다. 읽기는 허용 목록이다: 슬라이스 · `str`의 인덱스와 필드, 마지막의 `str` ·
  슬라이스 `.len()`, 그 뒤가 닫는 괄호 · `,` · `:` · 줄 끝 · 수의 연산자 · `str`과 `bool`의 비교. 쓰기(`xs[0] += '!'`) ·
  메서드 호출 · `&&self`일 수 있는 연산자(`xs[0] << v`) · 범위 슬라이스 · `*` 포인터 · 사용자 타입의 `.len()`은 전처럼 오류다.
- 고침(성능): N-18 고침 뒤로 raw 포인터(`*x`, `Ptr[T]`) 인자에도 실행 시간 빌림 표시(`@borrow_push`)가 붙어, 그것을 넘기는
  core 템플릿(`@destruct`, `@copy`, `HashMap`, 정렬)이 모두 느려졌다(레코드를 만들고 집계 · 정렬하는 벤치가 0.5.10의 약
  3.7배). raw 포인터는 빌림 규칙 밖이라 이제 표시하지 않는다.
- 고침: 원소 합이 65535바이트를 넘는 리스트 · 맵 리터럴이 core의 `#[bind]` 위치로 'The type `[3000]str` is too large'를
  알렸다. 이제 리터럴 위치에서 'The literal has N elements. A literal can hold at most M elements of `T` ...'로 알린다.
  정확히 65536바이트(`int` 8192개)는 0.5.10에서 됐지만 이제 오류다(깨지는 변경). 조각으로 나눠 낮추는 것은 다음 할 일.
- 고침: 갈래가 256개 이상인 `switch`, 조건이 256개 이상인 `case`, case가 256개 이상인 enum(`print(e)`만으로도)이
  'integer does not fit in destination type'으로 컴파일러를 죽였다(0.5.10부터). 이제 동작한다. choice는 case 256개까지이고
  넘으면 컴파일 오류다.
- 고침(std 리뷰 minor):
  - `url.parse('http://[zz]/')`이 성공했다. 이제 대괄호 안이 IPv6 주소(`:`이 든)가 아니면 `error.InvalidCharacter`다.
  - `glob.expand_braces('{{a,b}')`가 그대로였다. 닫히지 않은 `{`는 글자로 두고, 그 뒤의 묶음은 전개한다(bash와 같음).
  - `csv.decode`가 `float` · `f32` 열의 너무 큰 유한 수(`1e999`, `f32`의 `1e39`)를 `inf`로 읽었다. 이제 `error.Type`이다.
    `inf`라고 쓴 값은 그대로다. `csv.format`은 BOM으로 시작하는 첫 필드를 인용해 다시 읽어도 BOM이 남는다.
  - macOS의 `os.cache_dir()`가 상대 경로 `HOME`을 받았다. 이제 `home_dir()`처럼 `none`이다.
  - `os.parse_args`가 `-inf` · `-nan` · `-0x1p3` · `-1_0`을 수로 보고 `rest`에 넣었다. 이제 `-` 뒤가 숫자나 `.`인 십진
    수만 인자이고, 나머지는 모르는 옵션(종료 코드 2)이다.
  - `term.paint`가 안의 `\e[2m`을 `22`(굵게 끄기)로 잘못 보고 굵게를 다시 켰다.
- 고침(0.5.10부터): 빌림 검사의 이름 세기가 보간 안 문자열의 `}`(`'%{f('}')}'`)를 보간 끝으로 읽어 같은 줄 뒤쪽 코드를
  지웠다. 그 줄에 둔 빌림 사용이 안 보여 N-46 검사를 지나 use-after-free가 났고, 마지막 사용 판정은 'Internal error'를
  냈다. 이제 보간 안 문자열도 문자열로 건너뛴다.
- 고침(리뷰 반영): `csv.format_row(..., {trim=true})`가 BOM으로 시작하는 첫 필드를 인용하지 않았다. `url.parse('http://[:]/')`가
  host `:`로 통과했다(이제 대괄호 안에 `:`이 둘 이상이어야 한다).
