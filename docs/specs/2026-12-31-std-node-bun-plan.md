# std 보강 계획: Node · Bun에서 가져올 API

작성일 2026-12-31. 상태: 진행 중(8절 진행 기록). 사용자(2026-12-31): "계획 문서만 작성해 다른 세션에서 진행할게."
다른 세션이 이 문서만 보고 시작할 수 있게 쓴다.

근거는 `docs/decisions/project_std_gap_js_numpy.md`의 끝 두 절이다. "Node v26 API 목록 재검토"와 "Bun 레퍼런스
재검토"에서 이미 있는 것 · 범위 밖 · 빠진 것을 가렸다. 이 문서는 빠진 것을 단계와 작업으로 나눈다. 대상을 고른 이유는
그 두 절을 본다.

## 1. 목표와 범위

- 목표: Python · Perl · Shell(그리고 Node · Bun)로 짜던 스크립트를 Cyber std로 옮길 때 걸리는 빈칸을 메운다.
- 범위: 1단계(작은 것)와 2단계(중간)를 구현한다. 3단계(큰 결정)는 사용자 결정 뒤 설계 문서부터 쓴다. 이 계획으로
  착수하지 않는다.
- 범위 밖: JS 런타임 · 도구 체인, Image · WebView · QUIC 등. 결정 문서의 "범위 밖" 절과 같다.
- 아래의 API 꼴은 모두 초안이다. 착수할 때 2절의 비교를 거쳐 정하고, 바뀌면 이 문서와 결정 문서를 고친다.

## 2. 항목마다 따르는 규칙

착수 전에 `CLAUDE.md`의 작업 규칙과 `docs/dev-notes.md`의 "작업 방식" · "테스트 요령" 절을 읽는다.

1. 비교: 새 모듈이나 새 함수 묶음은 Rust · Zig · Nim · Python을 비교한다. 여기에 Node · Bun의 해당 API를 더한다.
   결과는 결정 문서 `docs/decisions/project_<주제>.md`의 표로 남기고, `docs/decisions/INDEX.md`에 한 줄을 더한다.
   함수 하나짜리(`os.which`, `random.uuid7`)는 기존 모듈의 결정 문서에 절을 더해도 된다.
2. 모듈 등록(새 모듈일 때). 기존 모듈(`toon` · `redis`)을 따라 다음을 모두 고친다.
   - Cyber만으로 짠 모듈: `src/cli.zig`의 모듈 표(`.src = @embedFile(...)`)
   - Zig 바인딩이 있는 모듈: `src/compiler.zig`의 `ModuleEntry` 표와 `src/cli.zig`의 `.bind_fn`, `src/std/<m>.zig`
   - `src/doc_cli.zig`의 std 모듈 목록(1518행 근처), `docs/std/<m>.md`, `docs/std/pages.zig`, `docs/std/README.md`
   - `src/lsp/rank_uses.zig`(자동 `use` 순위, 선택)
   - 시험 `src/test/modules/<m>.cy`를 `src/behavior_test.zig`에 등록한다. 등록하지 않으면 조용히 빠진다(N-147).
     spawn을 쓰는 시험은 스레드 묶음에 등록한다.
3. 시작 비용: `use os`는 많은 스크립트가 쓴다. `glob`은 `os`에 두면 시작이 0.9 ms 늘어 따로 뺐다. `os`에 함수를 더하면
   `use os` 스크립트의 시작 시간을 전후로 재고, 늘면 별도 모듈이나 지연 바인딩을 검토한다. `os`는 지금 `time`을 쓰지
   않는다. `time.Duration`을 돌려주려고 `use time`을 더하면 그 비용도 잰다.
4. 문서: 사용자에게 보이는 변경은 `docs/releases/unreleased.md`와 `docs/docs.md`(해당 절, `rg -n '^#' docs/docs.md`로
   찾는다)에 남긴다. 오류 · panic 문구는 '...'로 감싼다. API를 바꾸면 `zig-out/bin/cyber docs/gen-api-json.cy`로
   `docs/api.json`을 다시 만든다.
5. 바깥 동기화: tars-agent 프롬프트 · 스펙 문서와 cyber.nvim에 반영한다. 새 문법은 없을 것이므로 tree-sitter는 대개
   손대지 않는다.
6. 리뷰: 구현 하나마다 Fable 서브에이전트 코드 리뷰를 받고 반영한다. 파싱 · 네트워크 입력을 받는 모듈(`json` 줄 단위,
   `xml`, `archive`, DNS, WebSocket)은 보안 관점 리뷰도 받는다(상한, 경로 탈출, 무한 루프).
7. 검증 · 커밋: src를 바꾼 커밋 전에 `task verify`(약 9분, 도는 동안 src를 고치지 않음). 항목 하나마다 커밋한다.
   push는 지시가 있을 때만 한다. 단계마다 origin/master를 받아 병합한다.
8. 예제: 각 묶음은 마찰을 드러낼 예제와 함께 간다(`examples/CLAUDE.md`). 마찰이 나면 우회하지 말고 std를 고친다.

## 3. 1단계: 작은 것

각각 하루 안쪽이다. 서로 독립이라 아무 순서로 해도 되지만, 6절의 파일 겹침을 보고 묶는다.

### 3.1 `.env` 읽기 (`os`)

- Node `process.loadEnvFile` · `util.parseEnv` · `--env-file`, Bun 자동 `.env`, Python `python-dotenv`.
- 초안:
  - `os.parse_env(text str) -> EnvError!Map[str, str]`
  - `os.load_env_file(path str) -> EnvError!void`, 옵션 꼴 `os.load_env_file(path, {override: true})`
- 비교에서 정할 것:
  - 이미 있는 환경 변수를 덮을지. Node `--env-file`과 python-dotenv의 기본값은 덮지 않는다. 그 기본값을 권한다.
  - 문법: `#` 주석, `export ` 접두, 작은따옴표(그대로) · 큰따옴표(`\n` 이스케이프, 여러 줄), 따옴표 없는 값 뒤 주석.
  - `${VAR}` 치환. Bun은 하고 Node는 하지 않는다. 첫판은 하지 않기를 권한다.
  - 오류 문구에 줄 번호를 넣는다(`json.Diag` 꼴을 따를지).
- CLI가 `.env`를 저절로 읽게 할지(Bun 방식)는 사용자 결정이다(7절). 결정 전에는 명시 호출만 둔다.

### 3.2 `os.which`

- Bun `Bun.which`, Python `shutil.which`, Rust `which` crate, Go `exec.LookPath`.
- 초안: `os.which(name str) -> ?str`
- 메모:
  - 구분자가 든 이름은 그 경로가 실행 가능할 때만 돌려준다.
  - Windows는 `PATHEXT`를 붙여 찾고, 현재 디렉터리를 먼저 보지 않는다(Go 1.19의 보안 변경과 같다).
  - `os.cmd`가 PATH를 어디서 찾는지(Zig spawn인지 직접인지) 먼저 확인하고, 같은 규칙이 되게 한다.

### 3.3 `json` 줄 단위 · 주석 옵션

- Bun `JSONL` · `JSONC`, Python `json` + 줄 루프, Rust `serde_json::Deserializer::into_iter`.
- 초안:
  - `json.parse_lines(src str) -> Error![]json.Value`, 빈 줄은 건너뛴다.
  - `json.decode_lines(T type, src str)`: 행을 레코드로 읽는다. `decode`의 꼴을 따른다.
  - 큰 파일용 반복자: `io.Reader`에서 한 줄씩 읽는 generator(`os.stdin_lines`의 꼴).
  - 주석 · 끝 쉼표: `json.parse(src, {comments: true, trailing_commas: true})`. 지금 `parse`는 `diag` 오버로드뿐이니 옵션
    struct 오버로드를 더한다.
- 메모: 실패한 줄의 번호를 `Diag`에 담는다. 줄 길이 상한을 둘지 정한다. JSON5는 하지 않는다.

### 3.4 `semver` 모듈

- Bun `semver.order` · `satisfies`, Rust `semver`, Python `packaging.version`, Nim `semver`.
- 초안(Cyber만으로):
  - `semver.parse(s) -> Error!Version`, `Version{major, minor, patch, pre, build}`
  - 비교 연산(`<` 등)을 열지, `semver.order(a, b)`로 둘지 정한다.
  - `semver.satisfies(v, range str) -> Error!bool`
- 정할 것: 범위 문법을 npm(`^1.2` · `~1.2` · `1.x` · `>=1 <2` · `||` · `1 - 2`)으로 할지 Cargo로 할지. npm을 권한다(Bun과
  같고, 가장 흔하다). 프리릴리스 비교 규칙은 SemVer 2.0 11절을 따른다.

### 3.5 `term` 확장: 표 · 줄바꿈 · 자르기 · 커서 · 진행 표시줄

- Node `console.table` · `readline.cursorTo` · `clearLine`, Bun `wrapAnsi` · `sliceAnsi`, Python `textwrap` · `rich`.
- 초안:
  - `term.table(rows [][]str) -> str`, 옵션 `{header: true, align: ...}`. 열 너비는 `display_width`로 잰다. 출력은 문자열로
    돌려줘 시험하기 쉽게 한다.
  - `term.wrap(text str, width int) -> str`: 표시 너비 기준, ANSI를 유지하고 줄을 넘는 색을 다음 줄에서 다시 연다.
  - `term.slice(text str, start int, end int) -> str`: 열 기준으로 자르고 ANSI를 유지한다.
  - 커서 · 지우기: `term.clear_line()` · `term.move_up(n)` 같은 escape 문자열 함수. 터미널이 아니면 빈 문자열을 돌려줄지
    정한다(`color_enabled`와 같은 규칙).
  - 진행 표시줄: 작은 `Progress` 타입(`update(n)` · `finish()`). stderr로 그리고, 터미널이 아니면 그리지 않는다.
- 메모: `term`은 `use os`를 한다. 넓은 문자 · 결합 문자는 `term_width.zig`를 따른다.

### 3.6 `time.every`

- Node `setInterval`, Go `time.Ticker`, Rust `tokio::time::interval`, Python은 루프.
- 초안: `time.every(d Duration)` generator. 틱마다 몇 번째인지 내준다.
- 정할 것: 밀린 틱을 버릴지(Go) 몰아서 낼지. 버리기를 권한다. fiber 안에서는 그 fiber만 잔다(`time.sleep`이 fiber를
  아는지 `project_schedule.md`를 먼저 본다).

### 3.7 시스템 정보 (`os`)

- Node `os.uptime` · `loadavg` · `totalmem` · `freemem` · `userInfo` · `process.memoryUsage` · `fs.statfs`, Python `os` ·
  `shutil.disk_usage` · `resource`, Rust `sysinfo`.
- 초안:
  - `os.uptime() -> int`(초)
  - `os.load_avg() -> ?LoadAvg`(Windows는 `none`)
  - `os.memory() -> Error!Memory{total, available}`
  - `os.process_memory() -> Error!int`(RSS 바이트)
  - `os.disk_usage(path) -> Error!DiskUsage{total, free, available}`
  - `os.user() -> Error!User{name, uid?, gid?}`
- 메모: Linux(`/proc` · `sysinfo` · `statvfs`), macOS(`sysctl` · `host_statistics64` · `statfs`), Windows
  (`GlobalMemoryStatusEx` · `GetDiskFreeSpaceExW` · `GetTickCount64`) 셋을 시험한다. Windows PC 시험은 사용자에게 켜
  달라고 먼저 요청한다. 2절 3번의 시작 비용을 잰다. 크면 `sys` 같은 별도 모듈을 검토한다.
- 예제 후보: 디스크 여유 · 메모리 경고 cron 스크립트.

### 3.8 MIME 표 · `escape_html`

- Node `util.MIMEType`, Bun `escapeHTML`, Python `mimetypes` · `html.escape`, Go `mime.TypeByExtension`.
- 초안:
  - `http_server.content_type(path str) -> str`: 모르는 확장자는 `application/octet-stream`. 표는 흔한 것 수십 개만.
  - `encoding.escape_html(s str) -> str`: `& < > " '` 다섯.
- 정할 것: MIME 표를 `http_server`에 둘지 `path` · 새 모듈에 둘지. 정적 파일 서빙(`project_backend_server.md` 7)과 함께
  정한다.

### 3.9 `random.uuid5` · `uuid7`

- Bun `randomUUIDv5` · `v7`, Python `uuid`, Rust `uuid`.
- 초안: `random.uuid7() -> str`, `random.uuid5(namespace str, name str) -> str`. 이름공간 상수(DNS · URL)도 둔다.
- 메모: v7은 RFC 9562의 밀리초 타임스탬프와 같은 밀리초 안의 단조 증가(방법 1 또는 3)를 쓴다. v5의 SHA-1은
  `random.zig`에서 Zig `std.crypto`로 계산한다(`random`이 `hash`를 `use`하지 않게).

### 3.10 쿠키 · CSRF (`http_server`)

- Bun `Cookie` · `CookieMap` · `CSRF`, Go `net/http.Cookie`, Python `http.cookies`.
- 먼저 고칠 것: `http_server.Response.headers`가 `Map[str, str]`이라 같은 이름의 헤더를 여러 번 보낼 수 없다.
  `Set-Cookie`는 쿠키마다 한 줄이어야 한다(값을 쉼표로 이으면 안 된다, RFC 6265 3절). 헤더 표현을 바꾸거나 쿠키 칸을
  따로 둔다. 깨지는 변경이 될 수 있다(1.0 전이라 허용).
- 초안: `Request.cookie(name) -> ?str`, `Response.set_cookie(Cookie{name, value, path, domain, max_age, secure,
  http_only, same_site})`. CSRF는 `hash.hmac` 위의 서명 토큰(`csrf_token(secret)` · `csrf_verify`).
- 백엔드 트랙(`project_backend_server.md`)과 겹치므로 그쪽 진행과 맞춘다.

## 4. 2단계: 중간

각각 결정 문서부터 쓴다. 표시한 항목은 7절 결정 전에는 착수하지 않는다.

### 4.1 테스트 러너 + `diff` + `bench`

- Node `node:test` · `assert.deepStrictEqual`, Bun `bun:test`(`expect` · mock · snapshot) · `deepEquals` · `diff`,
  Node v26 Benchmark runner, Python `unittest` · `pytest` · `difflib`, Rust `cargo test` · `criterion`, Zig `test`.
- 지금: `test`는 단언(`assert` · `eq` · `eq_near` ...)만 있고 첫 실패에서 멈춘다. 명령행 러너가 없다.
- 범위:
  1. `diff` 모듈: Myers diff, 줄 · 원소 단위, unified 형식 만들기 · 파싱 · 적용(Bun `diff`, Python `difflib`).
  2. 러너: 이름 붙인 케이스, 실패를 모아 보고, 종료 코드, 이름 필터, skip · only. 구조값 `eq` 실패에 `dump_str` 두 값의
     diff를 보인다.
  3. `bench`: 반복 · 워밍업 · 중앙값 · 분산. 러너와 같은 틀에 둔다.
  4. snapshot · mock은 뒤로 미룬다.
- 정할 것(사용자, 7절): `cyber test` 서브커맨드인지 `test` 모듈 함수(`test.run`)인지.
- 메모: 기존 behavior 시험 틀(`behavior_test.zig`)과는 별개다. 사용자 스크립트용이다.

### 4.2 `archive` 모듈 (std 내장, 2027-01-02 결정)

- Bun `Archive`, Python `tarfile` · `zipfile` · `shutil.make_archive`, Rust `tar` · `zip`, Go `archive/tar` · `zip`.
- 초안: `archive.extract(path, dest)` · `archive.create(dest, files, {format: .tar_gz})` · 항목 반복자.
- 메모:
  - Zig std에 tar 읽기 · 쓰기(`std/tar.zig`, `tar/Writer.zig`)와 zip 풀기(`std/zip.zig`)가 있다. zip 쓰기는 `compress`의
    deflate 위에 짠다. gz · zstd · xz 풀기는 `compress`와 공유한다.
  - 풀 때 경로 탈출(`../`, 절대 경로, 링크로 바깥 가리키기)을 막는다. 압축 폭탄 대비 크기 상한을 둔다.
- 예제 후보: 백업 · 배포 묶음 스크립트.

### 4.3 `cron`

- Bun `cron`(프로세스 안 예약 + OS 등록 + `parse`), Python `croniter`, Rust `cron`, Go `robfig/cron`.
- 범위: 먼저 cron 식 파싱(5필드, `@daily` 같은 별칭)과 `next(after)` 계산(시간대는 `time.Zone`). 다음으로 프로세스 안
  예약(`time` · `retry`와 같은 fiber 대기)을 둔다. OS 등록(crontab · launchd · 작업 스케줄러)은 셋째다.
- 메모: DST 경계(없는 시각 · 두 번 오는 시각)의 규칙을 Vixie cron과 맞추고 시험한다.

### 4.4 `crypto` 확장

- Node `crypto`, Bun `password`, Python `cryptography` · `hashlib.scrypt`, Rust RustCrypto, Go `crypto/*`.
- 범위: AEAD(AES-256-GCM · ChaCha20-Poly1305), Ed25519 · ECDSA P-256 서명 · 검증, `scrypt` · `argon2id` · `bcrypt`
  (PHC 문자열), `hkdf`. 모두 Zig 0.17.1 std에 있어 바인딩만 한다.
- 정할 것(사용자, 7절): `hash`를 넓힐지 `crypto` 모듈을 새로 둘지.
- 메모: nonce를 사용자에게 맡기지 않는 API(무작위 nonce를 앞에 붙이는 `seal` · `open`)를 기본으로 둔다. 비밀 비교는
  `hash.equal`(상수 시간)을 쓴다.

### 4.5 DNS 질의

- Node `dns.resolve*` · `reverse`, Bun `dns`, Python `dnspython`, Go `net.LookupMX` 등.
- 범위: MX · TXT · SRV · CNAME · NS · PTR(역조회). 서버는 `/etc/resolv.conf`에서 읽고 Windows는 시스템 API로 얻는다. 지정도
  받는다. UDP 응답이 잘리면 TCP로 다시 묻는다.
- 메모: `net.udp_bind` 위 Cyber 코드로 짠다(`coap`의 꼴). 응답 이름 압축 포인터의 순환과 길이 상한을 막는다.

### 4.6 WebSocket 클라이언트

- Node 전역 `WebSocket`, Bun `WebSocket`, Python `websockets`, Go `nhooyr/websocket`.
- 범위: `ws://` · `wss://` 연결(`tls` 위), 텍스트 · 바이너리 메시지, ping/pong, close. 서버 쪽은 백엔드 트랙에서 다룬다.
- 메모: 프레임 크기 상한, 마스킹(클라이언트는 필수), 조각난 메시지 재조립, fiber 대기.

### 4.7 PTY (std 내장, 2027-01-02 결정)

- Bun `Terminal`, Python `pty` · `pexpect`, Perl `Expect`, Rust `portable-pty`.
- 범위: 의사 터미널로 프로그램 띄우기, 읽기 · 쓰기, 창 크기, `expect(pattern)`(`regex`) 보조.
- 메모: POSIX `posix_openpt` · `forkpty`, Windows ConPTY. `os.cmd`와 프로세스 정리 규칙을 맞춘다.
- 결정: PTY로 띄우기 · 읽기 · 쓰기 · `resize` · 종료 코드는 `os`(`os.cmd`)에 내장한다. spawn 내부(`setsid`,
  `TIOCSCTTY`, ConPTY 속성)와 떼기 어렵고 의존성이 작다. `expect` 같은 대화 자동화 · VT 화면 에뮬레이션 · 녹화는
  나중에 공식 패키지로.

### 4.8 `xml` (std 내장, 2027-01-02 결정)

- Bun `XML`, Python `xml.etree.ElementTree`, Rust `quick-xml`, Go `encoding/xml`.
- 범위: XML 1.0 파싱(DTD · 외부 엔티티는 거부, XXE · 엔티티 폭탄 방지) · 직렬화, 요소 트리, 간단한 경로 찾기.

### 4.9 S3 클라이언트 (공식 패키지로 미룸: 패키지 시스템 논의 뒤, 2027-01-02 결정)

- Bun `S3Client`, Python `boto3`, Rust `aws-sdk-s3` · `rust-s3`.
- 범위: SigV4 서명(`hash.hmac` · `sha256`), get · put · list · delete · head · presign, 멀티파트는 둘째. S3 호환(MinIO ·
  R2)을 엔드포인트 옵션으로 받는다. `http` 위 Cyber 코드로 짠다.

### 4.10 로그 (`log` 모듈, std, 2027-01-02 결정)

- Python `logging`, Go `log/slog`, Rust `log` · `tracing`, Zig `std.log`, Nim `std/logging`, Node `console` · pino.
- 범위: 단계(debug · info · warn · error), 키-값 필드, 사람이 읽는 줄과 JSON Lines 두 형식, 기본은 stderr. 단계는 환경
  변수나 코드로 정한다. 핸들러 계층 · 회전 파일은 첫 단계 밖.

### 4.11 파일 잠금 (`os`, std, 2027-01-02 결정)

- `flock(1)`, Python `fcntl.flock`, Rust `fs4` · std `File::lock`(1.89), Go `syscall.Flock`, Windows `LockFileEx`.
- 범위: 배타 · 공유 잠금, 기다리지 않는 시도, 시간 한도, 값이 사라지면 풀림. cron 작업이 겹쳐 돌지 않게 하는 쓰임이 첫째.

### 4.12 HTTP multipart/form-data (`http` · `http_server`, std, 2027-01-02 결정)

- RFC 7578, Python `email` · `requests` `files=`, Go `mime/multipart`, Bun `FormData`.
- 범위: 클라이언트 쪽 보내기(글 필드 · 파일), 서버 쪽 받기(크기 · 개수 한도, 큰 파일은 임시 파일로), 파일 이름 안전 처리.

### 4.13 YAML (std, 2027-01-02 결정)

- Python PyYAML · ruamel, Rust `serde_yaml`(보관) · `saphyr`, Go `yaml.v3`, Bun `YAML`, Nim `NimYAML`.
- 범위: YAML 1.2 core schema, 블록 · 흐름 형식, 여러 문서, 앵커 · 별칭(확장 한도로 폭탄 막기), 태그는 기본만. `json`처럼
  `decode(T, src)`. 임의 객체 생성은 없다.

### 4.14 큰 정수 · decimal (std, 2027-01-02 결정)

- Python `int` · `decimal`, Rust `num-bigint` · `rust_decimal`, Go `math/big`, Zig `std.math.big.int`, JS `BigInt`.
- 범위: 임의 정밀도 정수(사칙 · 나머지 · 거듭제곱 · 비트 · 진법 변환), 10진 고정 소수점(자릿수와 반올림 규칙). 커널은
  Zig `std.math.big`을 먼저 본다.

### 4.15 줄 편집기 (`term`, std, 2027-01-02 결정)

- GNU readline, Python `readline` · `prompt_toolkit`, Rust `rustyline` · `reedline`, Go `liner`, Node `readline`.
- 범위: 한 줄 편집(커서 이동 · 지우기 · 단어 단위 · Home · End), 기록(위 · 아래, 파일 저장), 완성 콜백, 넓은 글자 폭.
  `term.raw` 위에 Cyber로 짠다. stdin이 터미널이 아니면 `os.read_line`과 같다.

### 패키지로 둘 것 (2027-01-02 결정)

SMTP(메일 보내기), 문자열 템플릿(Jinja · mustache 꼴), INI 파싱, HTTP 클라이언트의 쿠키 저장. 패키지 시스템 논의 뒤.

## 5. 3단계: 큰 결정 (착수하지 않음)

각각 사용자 결정 뒤 `docs/specs/`에 설계 문서부터 쓴다.

| 항목 | 근거 | 먼저 정할 것 |
| --- | --- | --- |
| `Bun.$` 꼴 셸 명령 | 셸 대체가 목표. 12-07부터 미정 | 넣을지, 문법(문자열 보간 · 템플릿 함수), 보간 값을 늘 한 인자로 넘기는 규칙 |
| 단일 실행 파일 + VFS | Node SEA · Bun `--compile` · `embeddedFiles`, `project_general_purpose.md` 배포 줄 | 바이트코드 묶기인지 소스 묶기인지(`project_precompiled_bytecode.md`), 자산 읽기 API |
| `sqlite` + DB 공통 트레이트 | `bun:sqlite` · `node:sqlite` · `Bun.SQL` | amalgamation을 실을지(약 1.5 MB, 끌 수 있게), `postgres` · `mysql`과 공유할 트레이트 |
| CLI 권한 플래그 | Node `--permission`, Deno | 기본 허용인지 기본 거부인지, 임베딩 옵션과의 관계 |
| `secrets` | Bun `secrets` | Linux libsecret(D-Bus) 의존을 받을지 |
| `markdown` | Bun `markdown` | 공식 패키지로(패키지 시스템 논의 뒤, 2027-01-02 결정), CommonMark 범위 |

## 6. 순서와 병렬화

- 권하는 순서: 3.2 → 3.1 → 3.9 → 3.3 → 3.4 → 3.5 → 3.6 → 3.8 → 3.7 → 3.10 → 4.1 → 4.4 → 4.3 → 4.5 → 4.6 → 4.7. 작고
  확실한 것부터 하고, 결정 대기 항목(4.2 · 4.8 · 4.9)은 결정이 나오는 대로 끼운다.
- 파일 겹침으로 나눈 묶음. 묶음끼리는 다른 세션에서 함께 할 수 있다.
  - A(`os`): 3.1 · 3.2 · 3.7
  - B(`term` · `time`): 3.5 · 3.6
  - C(`json` · `random` · `encoding` · 새 `semver`): 3.3 · 3.4 · 3.8의 `escape_html` · 3.9
  - D(`http_server`): 3.8의 MIME · 3.10. 백엔드 트랙과 겹치니 그쪽과 맞춘다.
- 모든 묶음이 `docs/docs.md` · `docs/releases/unreleased.md` · `docs/api.json` · `src/doc_cli.zig` 목록을 고친다. 작게
  커밋하고, 병합한 뒤 `api.json`을 다시 만들어 충돌을 푼다.

## 7. 사용자 결정 대기

1. 순서: 이 계획을 백엔드 트랙(PostgreSQL 다음 일 등)보다 먼저 할지.
2. CLI가 `.env`를 저절로 읽을지(3.1). 권하는 답은 아니다(명시 호출만).
3. 암호 · 서명을 `hash`에 넣을지 `crypto` 모듈로 뺄지(4.4). 답: 새 `crypto` 모듈, `hash`는 그대로(2027-01-01 사용자).
4. 테스트 러너를 `cyber test` 서브커맨드로 둘지 `test` 모듈 함수로 둘지(4.1). 답: 본체는 `test.run`, 입구는 얇은 `cyber test`(2027-01-01 사용자).
5. `archive` · `xml` · `markdown` · S3를 std에 둘지 공식 패키지(URL import)로 뺄지(4.2 · 4.8 · 4.9 · 5절). 답:
   `archive` · `xml`은 std에 내장, `markdown` · S3는 나중에 공식 패키지로. 그 전에 패키지 시스템을 논의한다(2027-01-02
   사용자).
6. 3단계 항목: `Bun.$`, 단일 실행 파일, `sqlite` + DB 트레이트, 권한 플래그, `secrets`.
7. 12월에 뺀 raw 키 입력(`project_std_stdin.md` 11)을 3.5와 함께 다시 넣을지. 답: 넣는다(2027-01-02 사용자),
   `project_term_keys.md`.
8. 논의 밖에서 찾은 빈칸(2027-01-02). 답: 로그 · 파일 잠금 · multipart · YAML · 큰 정수 · 줄 편집기는 std(4.10–4.15),
   SMTP · 템플릿 · INI · 쿠키 저장은 패키지(2027-01-02 사용자). 순서는 4.10 → 4.11 → 4.12 → 4.15 → 4.13 → 4.14.

## 8. 진행 기록

- [x] 3.1 `.env`(2027-01-01, `project_dotenv.md`. 자동 읽기는 하지 않음)
- [x] 3.2 `os.which`(2027-01-01, `project_os_cmd.md` 끝 절. `os.cmd`도 현재 `PATH`로 찾게 고침. Windows PC 확인 남음)
- [x] 3.3 `json` 줄 단위 · 주석(2027-01-01, `project_std_json_toon.md` 끝 절. 반복자 대신 `io.Scanner` + `parse`)
- [x] 3.4 `semver`(2027-01-01, `project_std_semver.md`)
- [x] 3.5 `term`(2027-01-01, `project_term_layout.md`) 확장
- [x] 3.6 `time.every`(2027-01-01, `project_time_every.md`)
- [x] 3.7 시스템 정보(2027-01-01, `project_os_sysinfo.md`)
- [x] 3.8 MIME(2027-01-01, `project_mime_escape_html.md`) · `escape_html`
- [x] 3.9 `uuid5` · `uuid7`(2027-01-01, `project_std_random.md` 끝 절)
- [x] 3.10 쿠키 · CSRF(2027-01-01, `project_http_cookie_csrf.md`)
- [x] 4.1 테스트 러너 + `diff` + `bench`(2027-01-01, `project_std_diff.md` · `project_test_runner.md`)
- [x] 4.2 `archive`(2027-01-02, 새 모듈, `project_std_archive.md`. tar · tar.gz · zip 쓰기, tar.zst · tar.xz 읽기)
- [x] 4.3 `cron`(2027-01-01, 파싱 · `next` · `wait`, `project_std_cron.md`. OS 등록은 셋째 단계로 남김, 2027-01-02 사용자: 나중에)
- [x] 4.4 `crypto` 확장(2027-01-01, 새 모듈, `project_std_crypto.md`. 비밀번호로 키 만들기는 남김)
- [x] 4.5 DNS 질의(2027-01-01, 새 모듈 `dns`, `project_std_dns.md`. Windows 서버 목록은 Windows PC에서 확인 남음)
- [x] 4.6 WebSocket 클라이언트
- [x] 4.7 PTY(2027-01-02, std 내장, `project_os_pty.md`. `os.Cmd.start_pty`, Windows ConPTY는 Windows PC에서 확인. `expect`는 나중에 패키지)
- [x] 4.8 `xml`(2027-01-02, 새 모듈, `project_std_xml.md`. 순수 Cyber, 트리 · 이벤트 · 경로 · 직렬화, DTD 거절)
- [ ] 4.9 S3(공식 패키지로 미룸, 패키지 시스템 논의 뒤)
- [x] 4.10 로그(2027-01-02, 새 모듈 `log`, `project_std_log.md`. slog 꼴 짝 0–6, text · JSON Lines, stderr · stdout · 파일)
- [ ] 4.11 파일 잠금(`os`)
- [ ] 4.12 multipart/form-data(`http` · `http_server`)
- [ ] 4.13 YAML
- [ ] 4.14 큰 정수 · decimal
- [ ] 4.15 줄 편집기(`term`)
