# `sqlite` 모듈 (2027-01-01)

사용자 지시 "Sqlite 지원하자". 결정 두 가지를 사용자가 골랐다: amalgamation을 내장한다, API는 `postgres` · `mysql`과 같은
꼴로 맞춘다. DB 공통 트레이트는 세 모듈을 다 본 뒤 따로 정한다(`docs/specs/2026-12-31-std-node-bun-plan.md`의 3단계
항목).

## 비교

| | 붙이는 방식 | 자리표시 | 값의 타입 |
| --- | --- | --- | --- |
| Python `sqlite3` | 표준 라이브러리, CPython이 링크 | `?`, `:name` | 동적, 열 선언 무시 |
| Bun `bun:sqlite` | 런타임에 내장 | `?`, `$name`, `?1` | 동적 |
| Node 22 `node:sqlite` | 런타임에 내장 | `?`, `:name` | 동적 |
| Deno `@db/sqlite` | FFI, 받은 라이브러리 | `?`, `:name` | 동적 |
| Go `mattn/go-sqlite3` | cgo로 amalgamation, `modernc` 는 Go로 옮긴 것 | `?`, `$1` | `Scan`이 변환(문자 → 수 허용) |
| Rust `rusqlite` | `bundled` 기능으로 amalgamation, 아니면 시스템 | `?`, `?1`, `:name` | `FromSql`, 타입이 다르면 오류 |
| Zig `zig-sqlite` | amalgamation을 같이 빌드 | `?`, `$name` | 컴파일 시간 타입 검사 |
| Nim `db_sqlite` | 시스템 라이브러리 dynlib | `?` | 모두 문자열 |

## 결정

- 붙이는 방식: `lib/sqlite/sqlite3.c` · `sqlite3.h`(3.55.0, sqlite.org의 amalgamation, SHA3-256은 `lib/versions.txt`)를
  CLI와 시험 바이너리에 C로 넣는다(`build.zig`의 `link_cli_deps`). 바이너리가 약 1.4 MB(`__TEXT`) 커진다. 시스템
  라이브러리 FFI는 Windows에 없고 기계마다 버전이 다르며 `deny_ffi` 아래 예외가 필요해 고르지 않았다. 바인딩은 Zig
  (`src/std/sqlite.zig`)에서 C API를 `extern`으로 부른다. 모듈은 std로 표시(`C.mod_std`)해 행을 struct에 채운다.
- wasm 빌드는 SQLite를 빼고 `_open`이 0을 돌려 `open`이 `error.Server`('This build of Cyber has no SQLite.')다.
- 빌드 옵션: `SQLITE_THREADSAFE=2`(연결 하나는 한 스레드가 쓴다. 공유 상태의 잠금만 남긴다), `SQLITE_DQS=0`(큰따옴표
  문자열을 식별자로 받지 않음), `SQLITE_OMIT_LOAD_EXTENSION`(파일에서 확장을 읽지 않음: dlopen과 보안), FTS5 · R*Tree ·
  수학 함수, `SQLITE_USE_URI=1`. C 쪽 UBSan은 끈다(`-fno-sanitize=undefined`, Debug에서 SQLite가 일부러 쓰는 꼴에 걸림).
- 경계: Zig 함수는 문장 하나를 끝까지 돌리고 결과(바뀐 행 수, 마지막 rowid, autocommit, 열 이름, 칸)를 `[]byte` 하나로
  돌려준다. 인자도 바이트로 받는다(태그 + 값). 타입과 변환은 Cyber 쪽(`sqlite.cy`)에 둔다. statement 객체를 Cyber에
  드러내지 않아 수명 문제가 없다. 결과를 한꺼번에 모으므로 아주 큰 결과는 메모리에 다 올라간다(`postgres`도 같다).
- 자리표시: `?`는 다음 인자, `$1` · `?1`은 번호의 인자. `postgres`에 쓴 SQL이 그대로 돈다. SQLite에서 `$1`은 이름 있는
  자리표시라 나타난 순서로 번호가 붙으므로, 이름에서 번호를 읽어 묶는다(숫자만, `$0`은 오류). `:x` · `@x` · `$x`는
  `error.Server`. `?`와 번호 자리표시를 섞으면 오류다: SQLite는 `?`에 앞선 가장 큰 번호 + 1을 주므로 자리가 뜻하는 인자와
  다르다. `?3`만 있으면 1 · 2는 이름 없는 빈자리라 묶지 않고, 쓰이지 않은 인자가 오류가 된다. 인자가 남거나 모자라면
  `error.Server`(SQLite는 남는 인자를 조용히 둔다). 이 검사와 문장이 하나인지는 실행 전에 본다(뒤 문장도 미리 준비해 본다).
- 문장 수: 인자가 있는 `exec`와 모든 `query`는 문장 하나. `exec(sql)`은 스키마처럼 여러 문장을 돈다(`postgres`와 같음).
  암묵 트랜잭션은 없어 실패한 문장 앞의 것은 남는다.
- 바뀐 행 수: 문장마다 `sqlite3_changes64`(트리거 · cascade 제외, 다른 DB의 affected rows와 같음). 그 값은 마지막
  DML의 것이 남으므로 `total_changes64`가 그대로면 0으로 센다(`CREATE TABLE` 등).
- 변환: SQLite는 값마다 타입을 가진다. 열은 제 타입에서만 바뀐다: `int` ← 정수, `float` ← 수, `bool` ← 0 · 1, `str` ←
  텍스트, `[]byte` ← blob. 그 밖은 `error.Type`. Go처럼 문자를 수로 바꾸지 않는다: 열 선언과 다른 값이 들어간 것을 조용히
  넘기지 않는다(`rusqlite`와 같음). `sqlite.Value` · `Row`는 무엇이든 그대로.
- 오류 이름은 `postgres` · `mysql`과 같게 `error.Server`(SQLite가 거부), `last_error() -> ?ServerError`. 서버가 없지만
  같은 꼴이 세 모듈을 바꿔 쓰기 쉽게 한다. `ServerError`는 확장 결과 코드(`code`), `message`, 구문 오류의 `offset`.
  `error.Busy`를 따로 둔다: 잠금은 다시 해 볼 수 있는 유일한 흔한 오류다(5와 그 확장 코드). 6(`SQLITE_LOCKED`)은 같은
  연결 안의 충돌이라 기다려도 풀리지 않아 `error.Server`.
- 기본값: `busy_timeout` 5초(SQLite 기본은 0이라 두 연결이 바로 `SQLITE_BUSY`), `foreign_keys` 켬(SQLite 기본은 끔,
  Python도 끔. 꺼 두면 `REFERENCES`가 조용히 무시된다).
- 트랜잭션: `BEGIN IMMEDIATE` / `SAVEPOINT`. deferred `BEGIN`은 읽다가 쓰기로 올릴 때 busy handler를 거치지 않고 바로
  `SQLITE_BUSY`라 `busy_timeout`이 소용없다(rusqlite 기본은 deferred, 여기서는 쓰기용 트랜잭션이 흔해 IMMEDIATE). 읽기 전용
  연결은 `BEGIN`. MySQL처럼 실패한 문장이 트랜잭션을 끝내지 않는다. SQLite가 스스로 롤백했거나(autocommit으로 돌아옴)
  함수가 끝냈으면 `error.Server`. `COMMIT`이 실패하면(지연 외래 키, 잠금) SQLite는 트랜잭션을 연 채로 두므로 롤백한다.
  취소된 fiber가 남긴 트랜잭션은 다음 `transaction`이 먼저 롤백한다. autocommit 여부는 결과 바이트에 함께 온다(오류 때도).
- 블로킹: 호출은 스레드에서 끝까지 돈다. 로컬 파일이라 대개 짧고, 잠금 대기는 `busy_timeout`만큼 스레드를 막는다. fiber로
  넘기려면 작업 스레드가 필요해 지금은 하지 않는다(문서에 적음). 한 프로세스만 쓰므로 여러 프로세스 백엔드는 `postgres`.
- 풀: `pool` 모듈의 `Core[^Wire]` 위에 `postgres`와 같은 꼴. 보낸 풀은 빈 새 풀. 트랜잭션 안이거나 취소된 fiber가 남긴
  연결은 닫는다. `':memory:'` · `''` · `mode=memory`는 연결마다 다른 DB라 거부한다(`SQLITE_OMIT_SHARED_CACHE`로
  `cache=shared`도 없음).
- 경로에 NUL이 있으면 C에서 잘려 다른 파일이 열리므로 `error.InvalidArgument`.
- 빌드: `link_cli_deps`를 거치는 산출물(cyber, lsp, behavior_test, trace_test)마다 amalgamation을 컴파일한다. libcyber는
  `cli.zig`를 쓰지 않아 영향이 없다.
- 정리: `Conn`이 `@deinit` 없이 쓸려 가면(panic) `thread_add_cleanup`의 정리가 `sqlite3_close_v2`를 부른다.

## WAL과 Litestream (2027-01-02)

- `Options.wal`(기본 끔): 열 때 `PRAGMA journal_mode = WAL`과 `PRAGMA synchronous = NORMAL`. WAL이면 읽기가 쓰기를
  기다리지 않고, NORMAL은 WAL에서 안전한(전원이 나가면 마지막 커밋 몇 개를 잃을 수 있지만 DB는 깨지지 않는) 흔한 짝이다
  (Rails 7.1 기본, better-sqlite3 · Bun 문서의 권장). 답이 `wal`이 아니면(`:memory:`, 임시 DB, `immutable=1` · `nolock=1` URI) `error.Server`로
  알린다. 요청한 WAL이 조용히 무시되지 않게 한다. `synchronous`는 연결 설정이라 옵션 없이 연 연결은 WAL + FULL이다.
- rollback → WAL 전환은 DB를 혼자 가져야 하는데, 다른 연결이 쓰는 중이면 SQLite가 busy handler를 거치지 않고 바로
  `SQLITE_BUSY`다. 그래서 `busy_timeout`까지 10 ms씩 다시 해 본다(서버의 워커들이 새 파일을 동시에 여는 경우).
- 기본을 켜지 않는 까닭: WAL은 `-wal` · `-shm` 파일을 곁에 두고, 네트워크 파일 시스템에서는 쓸 수 없고, 한 번 켜면 DB
  파일에 남는다. 스크립트가 파일 하나를 만들고 마는 흔한 경우에는 기본 journal이 맞다. Python · rusqlite · Bun도 기본은
  그대로다.
- 읽기 전용 연결은 `journal_mode`를 바꿀 수 없으므로 `wal`을 건너뛴다(이미 WAL인 파일은 그대로 읽는다).
- Litestream은 바깥 프로세스라 모듈이 할 일은 WAL과 `busy_timeout`(기본 5초: Litestream이 체크포인트에 잠금을 잠깐
  잡는다)뿐이다. 앱이 `wal_checkpoint(TRUNCATE)`를 부르지 않는다. 운영 예(`litestream replicate -exec`, 시작 전
  `restore -if-replica-exists`)는 매뉴얼 SQLite 절에 둔다.

## 남은 것

- 큰 결과를 한 줄씩 읽는 커서, prepared statement 캐시, 사용자 함수(`create_function`), 백업 API, `sqlite3_interrupt`로
  긴 문장 멈추기.
- DB 공통 트레이트(세 모듈).

확인: `src/test/modules/sqlite.cy`.
