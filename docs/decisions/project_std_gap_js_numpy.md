# JavaScript · Node/Bun · numpy 대비 빠진 API (검토)

상태: 검토. 구현 전이다. 2026-12-07 사용자: "앞으로 할 일 중 javascript 와 nodejs(bunjs) 그리고 python numpy 의 기능을
지원하기 위해 어떤 api 가 필요할지 검토해줘."

각 항목은 착수할 때 새 표준 모듈 규칙대로 Rust · Zig · Nim · Python을 비교한다.

## 전제

- 이 fork는 JS 런타임이 아니다(`project_direction.md`: Python · Perl · Shell을 대신하는 스크립트 CLI, 바이트코드 VM
  하나). 그래서 "JS · Node · Bun 기능 지원"은 그 언어로 짜던 스크립트를 Cyber std로 옮길 수 있게 하는 API로 읽었다. npm
  호환과 JS 실행은 범위 밖이다. `Proxy` · `Symbol` · `WeakMap`처럼 GC와 동적 객체 모델에 기댄 것도 범위 밖이다.
- 기준은 2026-12-07 master(`27a90146`)의 `src/builtins/core.cy` · `src/std/*.cy`다.

## 이미 있는 것 (대응표)

| JS · Node · Bun | Cyber |
| --- | --- |
| `fs` 대부분 | `os`: `read_file` · `write_file` · `append_file` · `read_dir` · `Dir.walk` · `copy_file` · `rename` · `create_dir_all` · `remove_dir_all` · `make_temp_dir` · `file_info` · `set_file_mode` · `set_file_mtime` · `symlink` · `link_info` |
| `path` 일부 | `path.join` · `dir` · `base` · `ext` · `stem` · `normalize` · `is_absolute`, `os.resolve_path` |
| `process` | `os.args` · `get_env` · `set_env` · `exit` · `cwd` · `chdir` · `pid` · `is_terminal`, `meta.system()` |
| `child_process` · `Bun.spawn` | `os.exec` · `os.cmd`(`pipe` · `stdin` · 파일 리다이렉션 · 시간 제한 · 줄 단위 스트리밍 · detach · `kill`) |
| `readline` | `os.read_line` · `input` · `read_password` |
| `fetch` | `http.get` · `http.request`(리다이렉트, gzip · deflate 풀기, TLS) |
| `net` TCP | `net.connect` · `listen` · `resolve` |
| `worker_threads` | `spawn` · `Future.await` |
| `async` · `setTimeout` | fiber · `scope` · `time.after(d)` · `time.sleep` |
| `JSON` | `json.parse` · `stringify` · `encode` · `decode` |
| `RegExp` | `regex` |
| `Date` | `time`(시간대, 서식, 파싱) |
| `Math` | `math` |
| `crypto.getRandomValues` | `random.secure_bytes` · `token_hex` |
| `Map` · `Set` | `Map[K, V]` · `Set[T]` |
| `util.parseArgs` | `os.parse_args` |
| `node:test` · `assert` | `test` |
| 템플릿 리터럴 | `'%{x}'` |

## 빠진 것

### 1. JS 언어 표준 객체에서

| JS | 없는 것 | 제안 |
| --- | --- | --- |
| `Array.prototype.map` · `filter` · `reduce` · `some` · `every` · `flatMap` | 없음. 넣지 않기로 했다(`project_collection_expr.md`, 2026-11-25 사용자), `for` 루프로 쓴다 | 그대로 둔다. 아래 "map · filter" 절 |
| `at(-1)` · `slice` · `fill` · `Array.from({length})` | 음수 인덱스 없음(`last()`뿐) | `first()` · `get(i) -> ?T`는 후보 목록에 있음(`project_enum_from_name.md`) |
| `Set.union` · `intersection` · `difference` (ES2025) | 없음 | `Set`에 셋 |
| `String.normalize` · `localeCompare` | 유니코드 정규화 없음 | 뒤로(표 크기). 필요하면 NFC만 |
| `split` 한 번 · 접두 떼기 | 없음 | `split_once` · `strip_prefix`(후보 목록) |
| `Number.toFixed` · `toLocaleString` | 이미 있다: `n.fmt(.dec, {sep: ','})`, `x.fmt({places: 2, sep: ','})`(처음 초안이 놓침) | `Intl` 전체는 범위 밖 |
| `BigInt` | 없음 | 쓰임 드묾. 뒤로 |
| `Promise.all` · `race` · `allSettled` · `any` · `AbortSignal.timeout` | `Future` 조합 함수 없음, 시간 제한 `await` 없음 | `Future`에 `await_timeout(d) -> ?T`, 모듈 함수 `await_all` · `await_any`. fiber와 스레드 `Future` 둘 다 |
| `atob` · `btoa` · `Buffer.from(s, 'base64' | 'hex')` | base64 · hex 없음 | 새 모듈 `encoding`(또는 `base64` · `hex`): Zig `std.base64` 바인딩, 표준 · URL-safe · 패딩 없음 |
| `URL` · `URLSearchParams` · `encodeURIComponent` | 공개 URL 파서 없음(`http.zig` 안에만) | 새 모듈 `url`: `parse` · 필드 · `query` 맵 · `encode_component` · `join`(상대 URL) |
| `crypto.randomUUID` | 없음 | `random.uuid4()` 한 줄 |
| `TextEncoder` · `TextDecoder` | UTF-8은 있음, UTF-16은 Windows 내부만 | 공개 UTF-16 변환은 뒤로 |

### 2. Node · Bun 런타임에서

| Node · Bun | 없는 것 | 제안 · 무게 |
| --- | --- | --- |
| `crypto.createHash` · `createHmac` · `Bun.hash` · `Bun.CryptoHasher` | SHA-1/256/512 · MD5 · HMAC · BLAKE3 없음(`Wyhash`뿐) | 새 모듈 `hash` 또는 `crypto`: Zig `std.crypto` 바인딩이라 작다. 조각씩 갱신(`update`) · 파일 해시. 체크섬 · 서명 검증 스크립트에 자주 필요 |
| `Bun.password` · `scrypt` · `pbkdf2` | `hash.pbkdf2`(2026-12-31) | `argon2` · `scrypt`는 없음(Zig에 있음). 두 번째 단계 |
| `zlib` · `Bun.gzipSync` | 압축 풀기가 `http` 안에만, 압축 없음 | 새 모듈 `compress`: gzip · deflate · zstd 풀기(Zig std), 압축은 Zig std 범위 확인 후. `tar` · `zip` 읽기는 그 다음 |
| `http.createServer` · `Bun.serve` | HTTP 서버 없음 | `http.serve(addr, handler)`: 연결마다 `spawn`(이벤트 루프 없이). 요청 파서 · keep-alive · 시간 제한 · 크기 상한. 예제(site_checker 가짜 서버)가 이미 손으로 하고 있다. 무거움 |
| `fetch` 스트리밍 · `FormData` · 쿠키 · 프록시 | 본문을 한 번에만, multipart · 쿠키 · `HTTPS_PROXY` 없음 | 큰 파일 다운로드용 `Response`를 `io.Reader`로, `body_file`. 프록시 환경 변수는 사내 스크립트에서 자주 걸린다 |
| `dgram` · `net` Unix 소켓 · `tls.connect` | UDP, Unix domain socket, 공개 TLS 소켓 없음 | `net.udp_bind` · `send_to` · `recv_from`, `net.connect_unix`. TLS는 `http`의 것을 `net.Conn` 꼴로 |
| `dns.resolveMx` · `resolveTxt` · `reverse` | `getaddrinfo`만 | 뒤로(직접 DNS 질의 구현 필요) |
| `fs.watch` · `chokidar` | 없음 | `os.watch(path)` generator: Linux inotify · macOS kqueue/FSEvents · Windows `ReadDirectoryChangesW`. 중간 무게 |
| `fs.glob` (Node 22) · `Bun.Glob` | 없음 | 새 모듈 `glob`: `glob.glob(pattern)` · `glob.match(pattern, name)`(2026-12-07 구현. `os`에 두면 `use os` 시작이 0.9 ms 늘어 따로 뺐다) |
| `path.relative` · `resolve` · `parse` | 없음 | `path`에 `relative(from, to)` · `absolute` |
| `process.on('SIGINT')` · `SIGTERM` | 신호 처리기 없음 | `os.on_signal(.interrupt) -> Future` 또는 `os.signals()` generator. 정리 후 끝내는 CLI에 필요 |
| `os.hostname` · `homedir` · `totalmem` · `userInfo` · `process.memoryUsage` | `num_cpus`만 | `os.hostname` · `home_dir` · `user_name`. 작다 |
| `util.styleText` · `chalk` · `process.stdout.columns` | 색 · 터미널 너비 없음 | `term` 모듈 또는 `os`에: `style(text, .red)`(`NO_COLOR` · `is_terminal` 존중), `terminal_size()` |
| `Bun.$` 셸 템플릿 | `os.cmd`가 배열 인자 | 문자열 셸 파싱은 따옴표 함정이 많다. `os.cmd`로 충분한지 사용자 결정 |
| `bun:sqlite` · `node:sqlite` | 없음 | SQLite amalgamation을 C로 실어 바인딩(약 1.5 MB 증가, `-Dsqlite=false`). 데이터 스크립트에서 가치 큼. 빌드 크기 결정 필요 |
| CSV · YAML · TOML(Bun 내장 import) | CSV · YAML · TOML 없음(JSON · TOON만) | `csv`(RFC 4180, 따옴표 · 줄바꿈 칸, 헤더 → 레코드 `decode`)를 먼저. TOML은 설정 파일용으로 둘째. YAML은 크다 |
| `Buffer.readUInt32LE` · `DataView` | 바이너리 읽고 쓰기 없음 | `bytes` 헬퍼: `read_u32_le(buf, at)` · `write_*`, Python `struct`. 파일 형식 파싱 예제에 필요 |
| `semver` · `Bun.semver` | 없음 | 작다. 쓰임 보고 |
| `EventEmitter` · `stream.pipeline` | 없음 | 이벤트는 함수 목록이면 되고 모듈은 안 만든다. 스트림은 `io.Reader` · `Writer`에 `io.copy(r, w)` · 줄 단위 어댑터 |
| npm · 패키지 매니저 | URL import만 | 범위 밖인지 사용자 결정 |

### 3. 언어 · 런타임 공통 기반

- fiber와 소켓의 연동(이벤트 루프): 지금 `net` · `http`는 블로킹이라 fiber 안에서 스레드를 잡는다(HANDOFF 남은 한계).
  동시 연결이 많은 서버나 크롤러에는 연동이 필요하다. `spawn`으로 버티다가 서버를 만들 때 판단한다.
- 고차 함수의 람다 비용: `map(|x| x * 2)`가 루프만큼 빠른지(인라인되는지) 재야 한다.
- 시간 제한 `await`와 취소 토큰이 필요하다.

### 4. numpy

`project_std_ndarray_todo.md`가 측정, 기반, 빠진 언어 기능을 다룬다. 여기서는 그에 이어 필요한 API를 적는다.

| 묶음 | numpy | 첫 범위 제안 |
| --- | --- | --- |
| 타입 | `ndarray`, `dtype` | `Array2[T]` 또는 `NdArray[T]`, `T`는 `float`(f64) 먼저, `int` 다음 |
| 만들기 | `array` · `zeros` · `ones` · `full` · `arange` · `linspace` · `eye` · `random.rand` · `normal` | 모두. 난수는 `random` 모듈 생성기를 받는다 |
| 속성 | `shape` · `ndim` · `size` · `T` | 모두 |
| 인덱스 | `a[i, j]` · `a[1:3, :]` · `a[mask]` · `a[[0, 2]]` | 언어 변경(다중 인자 `@index` · `@slice`)이 먼저. 마스크 · fancy는 뒤로 |
| 원소별 | `+ - * / ** %`, 스칼라 broadcast, `np.sqrt` · `exp` · `log` · `abs` · `clip` · `where` | 연산자 + 모듈 함수. 커널은 Zig(SIMD) |
| broadcast | 일반 N차원 규칙 | 스칼라 · 행 · 열 벡터만 먼저 |
| 비교 | `a > 0` → bool 배열 | 연산자 반환 타입을 열지 `a.gt(0)` 메서드로 둘지 결정 |
| 축약 | `sum` · `mean` · `std` · `var` · `min` · `max` · `argmin` · `argmax` · `cumsum`, `axis=` | 모두, `{axis: 0}` 옵션 |
| 모양 | `reshape` · `transpose` · `concatenate` · `stack` · `split` · `flatten` | 모두(뷰 또는 복사, 메모리 배치 결정에 따라) |
| 정렬 · 집합 | `sort` · `argsort` · `unique` · `searchsorted` | `sort` · `argsort` 먼저 |
| 선형대수 | `@` · `dot` · `linalg.inv` · `solve` · `det` · `norm` | `matmul`(블록 커널) · `dot` · `solve`(LU). `@` 연산자는 토큰이 이미 다른 데 쓰여 메서드 `a.matmul(b)` 또는 `*`와 다른 연산자 결정 |
| 분해 | `eig` · `svd` · `qr` · `cholesky` | 뒤로 |
| 입출력 | `loadtxt` · `savetxt` · `genfromtxt` · `.npy` | CSV(위 `csv` 모듈과 공유) 먼저, `.npy`는 바이너리 헬퍼 뒤 |
| 출력 | `repr` 열 맞춤 · 생략(`...`) | `Display` |
| 통계 | `percentile` · `median` · `histogram` · `corrcoef` | `median` · `percentile` · `histogram`. CSV 통계 스크립트가 쓰는 쪽 |

## map · filter (2026-12-07 사용자: "같은 모양으로 포팅할 필요는 없어 map, filter 같은 케이스 대응이 꼭 필요해?")

꼭 필요하지 않다. 처음 초안은 이것을 1순위에 넣었는데, `project_collection_expr.md`의 기각 결정을 놓친 것이었다. 예제로
다시 쟀다.

- `examples/*.cy` 67개에서 `var xs []T = {}` 뒤에 `for`로 모으는 곳이 77곳이다.
  - 본문이 `xs += f(x)` 한 줄인 순수 map 꼴이 24곳이다.
  - `if` 하나로 거르는 filter 꼴이 4곳이다.
  - 나머지 49곳은 고차 함수로 옮기면 오히려 길어진다. `!else continue` · `?else continue`, `!`로 오류 올리기, 앞 원소
    고치기(`join_neighbors`), 여러 결과, 조기 `return`이 섞여 있기 때문이다.
- 람다 안의 `!` · `continue` · `return`은 바깥 함수에 닿지 않는다. 스크립트의 변환은 대개 실패할 수 있는 파싱이라, map은
  쉬운 4할만 줄이고 나머지는 루프로 남는다. 한 일을 두 방법으로 쓰게 된다.
- 비용에서 얻는 것이 없다. 루프와 같거나 람다 호출만큼 느리다. 문법 · 포매터 · LSP 부담은 없지만, core의 공개 API와
  제네릭 오류 문구가 는다.
- 남길 만한 것은 이름만 있는 작은 질의다. 이미 있는 `contains` · `index` · `min_by_key` · `max_by_key` · `sort_by_key`
  옆에 `count(pred)`(후보 목록, `project_enum_from_name.md`)를 두는 정도다. 이것도 예제에서 다시 걸릴 때 본다.

JS · Python 코드를 옮길 때 `xs.map(f)`는 세 줄 루프가 된다. 그것을 마찰로 보지 않는다.

## 우선순위 제안

1. 작고 자주 쓰는 것(한 모듈 또는 core 메서드, 각 하루 안팎): `Set` 집합 연산, `split_once` · `strip_prefix`,
   `encoding`(base64 · hex), `hash`(SHA-2 · HMAC · MD5), `url`, `path.relative` · `glob`, `random.uuid4`, `os.hostname`
   · `home_dir`, 터미널 색 · 너비.
   - 2026-12-07에 모두 구현했다. 모듈 이름은 사용자가 정했다(`encoding` · `hash` · `term`). 숫자 그룹 포매터는 이미
     있었다.
2. 스크립트 범위를 넓히는 것: `csv`, `compress`(gzip 풀기 · 묶기), `Future` 조합과 시간 제한 `await`, 신호 처리기,
   `bytes`(바이너리 읽기 · 쓰기), `net` UDP · Unix 소켓, HTTP 응답 스트리밍 · 프록시.
   - 2026-12-07에 프록시를 빼고 모두 구현했다. 바이너리 모듈은 `binary`, 신호는 `os.trap`, 스트리밍은 `http.download`가
     되었다(결정 `project_http_download.md`). 프록시는 3순위로 옮겼다.
   - 2026-12-08에 프록시를 구현했다(`project_http_proxy.md`). `os.watch`도 구현했다(`project_os_watch.md`).
3. 큰 것(각각 설계 문서부터): `http.serve`, `os.watch`, `sqlite`, numpy 배열 모듈(0.6 후보, 언어 변경 포함), fiber와
   소켓의 이벤트 루프, TOML · YAML.

예제 주도 규칙대로, 각 묶음은 마찰을 드러낼 예제와 함께 간다. 예제 후보는 다음과 같다.

- 파일 체크섬 검증기(`hash`)
- 로그 감시(`os.watch` · 신호)
- CSV 요약 통계(`csv` · 배열)
- 작은 정적 파일 서버(`http.serve`)
- 링크 단축 DB(`sqlite` · `url`)

## 정할 것 (사용자)

- 순서: 위 1 → 2 → 3으로 갈지, numpy를 0.6에 먼저 넣을지.
- `sqlite`를 C amalgamation으로 실을지(바이너리 크기 · 빌드 시간, 끌 수 있게).
- `http.serve`를 이벤트 루프 없이 스레드로 먼저 낼지, 이벤트 루프를 먼저 설계할지.
- 모듈 이름: `encoding`인지 `base64` · `hex`인지, `hash`인지 `crypto`인지, 터미널 색을 `term` 모듈로 둘지 `os`에 둘지.
- `Bun.$` 같은 문자열 셸 명령을 둘지(지금은 배열 인자 `os.cmd`만 있다).
- 패키지 매니저 · 레지스트리는 범위 밖으로 둘지.
- numpy 쪽은 `project_std_ndarray_todo.md`의 "정할 것"(용도, 차원, 외부 BLAS, 모듈 이름)에 더해 두 가지를 정한다. 비교
  연산자가 배열을 돌려줄 수 있게 할지와 행렬곱의 표기다.

## Node v26 API 목록 재검토 (2026-12-31)

2026-12-31 사용자: "https://nodejs.org/docs/latest/api/ 여기는 nodejs std 모듈이라고 할 수 있는 내장 api 목록이야. 우리 std
에 가져올만한 게 있는지 검토해." Node v26.15.1 색인 68개 항목을 2026-12-31 master(`f4aed5e5`)의 std와 대조했다. 위 표에서
이미 다룬 것은 되풀이하지 않는다.

### 이미 있는 것 (12-07 이후 늘어난 것 포함)

`fs` · `path` · `process` · `child_process` · `os`(일부) · `net` · `dgram`(`net.udp_bind`) · `tls` · `http` · `https`
(클라이언트, 서버 `http_server`) · `url` · `querystring`(`url.parse_query`) · `zlib`(`compress`) · `crypto`(`hash`의 해시 ·
HMAC · pbkdf2 · `equal`) · `buffer`(`binary` · `encoding`) · `readline`(줄 입력) · `tty`(`term`) · `timers`(`time.after` ·
`sleep`) · `worker_threads`(`spawn`) · `vm`(`cli.new_vm`) · `repl` · `FFI`(`#c.bind_lib`) · `util.parseArgs` ·
`util.styleText` · `util.inspect`(`dump`) · 신호(`os.trap`) · `fs.watch` · `fs.glob` · `crypto.randomUUID`(`random.uuid4`).
DB는 Node에 `sqlite`만 있는데 Cyber는 `postgres` · `mysql` · `redis`가 있다.

### 범위 밖

Async hooks · AsyncLocalStorage, Cluster, Domain, Events(위 표의 결정), HTTP/2, Inspector · Debugger · Trace events ·
Diagnostics Channel · Report · V8, 모듈 체계(CommonJS · ESM · `node:module` · Packages · TypeScript), Punycode(폐기됨),
WASI, Web Streams · Iterable Streams(`io.Reader` · `Writer`로 충분), C++ addons · Node-API · embedder, Web Crypto(아래
`crypto` 확장과 겹침), Intl 전체, String decoder.

### 빠진 것

| Node | 지금 | 제안 | 무게 |
| --- | --- | --- | --- |
| `process.loadEnvFile` · `util.parseEnv` · `--env-file` | 없음 | `os.load_env_file(path)` · `os.parse_env(text) -> Map`. python-dotenv 자리 | 작음 |
| `console.table` · `console.time` | 없음 | `term.table(rows)`(`display_width`로 열 맞춤). 데이터 스크립트 출력 | 작음 |
| `readline.cursorTo` · `clearLine` · `tty.getColorDepth` | 없음 | `term`에 커서 이동 · 줄 지우기 · 진행 표시줄. raw 키 입력은 12월에 뺀 결정(`project_std_stdin.md` 11)을 다시 물을지 | 작음 |
| `setInterval` | 없음 | `time.every(d)` generator(Go `Ticker`) | 작음 |
| `os.uptime` · `loadavg` · `totalmem` · `freemem` · `userInfo` · `process.memoryUsage` · `fs.statfs` | `num_cpus` · `hostname` · `home_dir`뿐 | 시스템 정보 함수 묶음. 디스크 여유 경고 같은 cron 스크립트용. 플랫폼 셋 | 작음 ~ 중간 |
| `util.MIMEType`, 확장자 → MIME | 없음 | 정적 파일 서빙(`project_backend_server.md` 7)에 필요한 표 | 작음 |
| UUID v7 | `uuid4`만 | `random.uuid7()`. DB 키용 | 아주 작음 |
| `node:test`(`describe` · `it` · `skip` · `only` · 필터 · 결과 보고) · `assert.deepStrictEqual`의 차이 출력 · 스냅숏 | `test`는 단언만, 첫 실패에서 멈춤 | `cyber test` 또는 `test.run`: 이름 붙인 케이스, 실패 모아 보고, 종료 코드, 필터. 구조값 비교 실패에 diff | 중간 |
| `util.diff` | 없음 | `diff` 모듈(Myers, unified 출력, Python `difflib`). 위 테스트 출력과 설정 비교 스크립트가 같이 쓴다 | 중간 |
| Benchmark runner (v26) · `perf_hooks` | 없음 | 테스트 러너와 같은 틀에 `bench`. 반복 · 워밍업 · 통계 | 중간 |
| `crypto` 나머지 | 해시 · HMAC · pbkdf2 | Zig std에 다 있다: AEAD(AES-GCM · ChaCha20-Poly1305), Ed25519 · ECDSA 서명 · 검증, `scrypt` · `argon2` · `bcrypt`, `hkdf`. 비밀 파일 암호화 · JWT · 패스워드 해시 | 중간 |
| `dns.resolveMx` · `resolveTxt` · `resolveSrv` · `reverse` | `getaddrinfo`만 | UDP가 생겼으니 `coap`처럼 Cyber 코드로 DNS 질의 가능 | 중간 |
| 전역 `WebSocket` 클라이언트 | 없음 | `http` 위 클라이언트. 봇 · 실시간 피드. 서버 쪽은 `project_backend_server.md` 7 | 중간 |
| `zlib` brotli · zstd 압축 | zstd · xz는 풀기만, brotli 없음 | Zig std에 zstd 압축 · brotli가 없어 C 라이브러리가 필요. 쓰임을 보고 | 중간(빌드) |
| `node:sqlite` | 없음 | 12-07의 미정 항목 그대로. 서버 DB는 생겼으니 남은 이유는 단일 파일 DB(로그 적재 · 캐시 · 데이터 정리). C amalgamation 약 1.5 MB | 큼 |
| Single executable applications · Virtual File System(v26) | 없음 | 스크립트 + VM 실행 파일 하나, 안의 자산을 읽는 VFS. `project_general_purpose.md` 배포 줄의 빈 곳과 같다 | 큼 |
| Permissions(`--permission` · `--allow-fs-read` · `--allow-net` · `--allow-child-process`) | 임베딩 옵션(`deny_ffi` 등)만, CLI 플래그 없음 | CLI 권한 플래그. URL import 스크립트를 돌릴 때. `project_agent_skill.md`의 같은 후보 | 중간 ~ 큼 |

### 우선순위 제안

1. 작은 것: `.env`, `term.table` · 커서 · 진행 표시줄, `time.every`, 시스템 정보, MIME 표, `uuid7`.
2. 중간: 테스트 러너 + `diff`(+ `bench`), `crypto` 확장, DNS 질의, WebSocket 클라이언트.
3. 큰 결정: `sqlite`, 단일 실행 파일 + VFS, CLI 권한 플래그.

### 정할 것 (사용자)

- 위 순서로 갈지, 백엔드 다음 후보(PostgreSQL 다음 일, 회로 차단기 예)와 어느 것을 먼저 할지.
- `hash`를 넓힐지, 암호 · 서명을 `crypto` 모듈로 따로 둘지.
- 테스트 러너를 CLI 서브커맨드(`cyber test`)로 둘지 `test` 모듈 함수로 둘지.
- raw 키 입력을 다시 넣을지, `sqlite`를 실을지, 단일 실행 파일을 언제 설계할지.

## Bun 레퍼런스 재검토 (2026-12-31)

2026-12-31 사용자: "https://bun.com/reference 여기는 bun 레퍼런스야. 마찬가지로 std 모듈이지. 이곳도 참고해. 알다시피
bun 은 better nodejs 지향이라 더 쓸만한게 있을지도 몰라." Bun v1.5.0 레퍼런스의 `bun` 모듈(함수 49 · 클래스 28 · 변수 22
· 이름공간 26)과 `bun:*` 모듈을 보았다. `node:*` 항목은 위 Node 절과 같으므로 Node에 없고 Bun에만 있는 것만 적는다.

### 이미 있는 것

`Bun.serve`(`http_server`) · `file` · `write`(`os`) · `spawn`(`os.cmd`) · `Glob`(`glob`) · `hash` · `CryptoHasher` ·
`sha`(`hash`) · `TOML`(`toml`) · `SQL`의 PostgreSQL · MySQL(`postgres` · `mysql`) · `redis` · `stringWidth`
(`term.display_width`) · `stripANSI`(`term.strip`) · `inspect`(`dump`) · `sleep` · `nanoseconds`(`time`) · `gzipSync` ·
`deflateSync`(`compress`) · `zstdDecompress`(`compress.unpack`) · `listen` · `connect` · `udpSocket`(`net`) · `Worker`
(`spawn`) · `argv` · `env` · `stdin`(`os`).

### 범위 밖

JS 도구(`Transpiler` · `build` · `plugin` · `bun:bundle` · `bun:jsc` · `ModuleGraph` · `resolve` · `FileSystemRouter` ·
`Security`), `Image`(코덱이 크다), `WebView`, `node:quic`, `peek` · `gc` · `generateHeapSnapshot` · `ArrayBufferSink` 같은
JS 런타임 보조.

### 빠진 것 (Bun에만 있는 것)

| Bun | 지금 | 제안 | 무게 |
| --- | --- | --- | --- |
| `Bun.which` | 없음(`os.cmd`가 안에서만 `PATH`를 찾음) | `os.which(name) -> ?str`. 셸의 `command -v` | 아주 작음 |
| `Bun.JSONL` | 없음 | `json.parse_lines` · 줄 단위 반복자. 로그 · 데이터 덤프 | 작음 |
| `Bun.JSONC` · `JSON5` | 없음 | `json.parse`에 주석 · 끝 쉼표 옵션(JSONC). JSON5는 뒤로 | 작음 |
| `Bun.semver` | 없음(12-07 "쓰임 보고") | `semver.parse` · `order` · `satisfies`. 릴리스 · 설치 스크립트 | 작음 |
| `Bun.wrapAnsi` · `sliceAnsi` | 없음 | `term.wrap(text, width)` · `term.slice`(표시 너비 기준, ANSI 유지). CLI 도움말 · 표 | 작음 |
| `Bun.color` | `term.Color` 이름 색만 | hex · rgb → 256색 · truecolor | 작음, 가치 낮음 |
| `Bun.escapeHTML` | 없음 | `encoding.escape_html`. HTML 보고서 · 서버 응답 | 아주 작음 |
| `Bun.randomUUIDv5` · `v7` | `uuid4`만 | `random.uuid5(ns, name)` · `uuid7()` | 아주 작음 |
| `Bun.Cookie` · `CookieMap` · `CSRF` | `http_server`가 `Cookie` 헤더를 잇기만 | 쿠키 파싱 · `Set-Cookie` 만들기, CSRF 토큰(`hash.hmac` 위). 백엔드 보조 | 작음 |
| `Bun.deepEquals` · `deepMatch` · `bun:test`(`expect` · mock · snapshot) | 단언만 | Node 절의 테스트 러너와 같은 항목 | 중간 |
| `Bun.diff`(만들기 · 파싱 · 적용) | 없음 | Node 절의 `diff`에 patch 적용까지 | 중간 |
| `Bun.Archive`(tar · tar.gz · zip 만들기 · 풀기) | 없음 | `archive` 모듈. Zig std에 tar 읽기 · 쓰기와 zip 풀기가 있고, zip 쓰기는 `compress`의 deflate 위에 짠다. 백업 · 배포 스크립트 | 중간 |
| `Bun.cron` | 없음(`retry` · `time.after`) | cron 식 파싱과 다음 시각 계산, 프로세스 안 예약. OS 등록(crontab · launchd · 작업 스케줄러)은 둘째 | 작음 ~ 중간 |
| `Bun.Terminal`(PTY) | 없음 | 대화형 프로그램을 몰기(Perl `Expect` · Python `pexpect` 자리). `posix_openpt` · Windows ConPTY | 중간 |
| `Bun.secrets` | 없음 | OS 자격 증명 저장소(Keychain · libsecret · Credential Manager)에 토큰 보관. Linux는 D-Bus라 무겁다 | 중간 ~ 큼 |
| `Bun.markdown` | 없음 | Markdown → HTML · ANSI. 보고서 · CLI 도움말. CommonMark 전체는 크다 | 중간 |
| `Bun.XML` | 없음 | `xml.parse` · `stringify`(XML 1.0, DTD 없음). plist · pom.xml · RSS. Python은 std에 있다 | 중간 |
| `Bun.S3Client` · `s3` | 없음 | SigV4 서명(`hash` 위) + `http`. 백업 스크립트에서 `aws` CLI 자리 | 중간 |
| `Bun.mmap` | 없음 | 큰 파일을 복사 없이. 쓰임 보고 | 작음, 뒤로 |
| `Bun.$` | 없음(12-07 미정) | Bun의 대표 기능. 셸 대체가 목표라 다시 물을 만하다. 따옴표 함정은 보간 값을 늘 한 인자로 넘겨 피한다(Bun의 방식) | 큼 |
| `bun build --compile` · `embeddedFiles` · `isStandaloneExecutable` | 없음 | Node 절의 단일 실행 파일 + VFS와 같다 | 큼 |
| `bun:sqlite` · `Bun.SQL`(PostgreSQL · MySQL · SQLite를 한 클라이언트로) | 모듈이 따로 | `sqlite`(Node 절)와 함께, 세 DB가 공유하는 트레이트를 둘지 | 큼 |

### 우선순위 제안 (Node 절과 합친 것)

1. 작은 것: `.env`, `os.which`, `json` 줄 단위 · 주석 옵션, `semver`, `term.table` · `wrap` · `slice` · 커서 · 진행
   표시줄, `time.every`, 시스템 정보, MIME 표 · `escape_html`, `uuid5` · `uuid7`, 쿠키 · CSRF.
2. 중간: 테스트 러너 + `diff`(+ `bench`), `archive`, `cron`, `crypto` 확장, DNS 질의, WebSocket 클라이언트, PTY, `xml`,
   S3.
3. 큰 결정: `Bun.$` 꼴 셸 명령, 단일 실행 파일 + VFS, `sqlite`(+ DB 공통 트레이트), CLI 권한 플래그, `secrets`,
   `markdown`.

### 정할 것 (사용자, Node 절에 더해)

- `Bun.$` 꼴 셸 명령을 넣을지(12-07부터 미정).
- `archive` · `xml` · `markdown` · S3를 std에 둘지, 공식 패키지(URL import)로 뺄지.
- DB 세 모듈이 공유하는 질의 트레이트를 둘지.

## 작업 계획 (2026-12-31)

위 두 절의 빠진 것을 단계와 작업으로 나눈 계획은 `docs/specs/2026-12-31-std-node-bun-plan.md`에 있다. 구현은 다른
세션이 한다.
