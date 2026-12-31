# SQL 클라이언트 계획: PostgreSQL, MySQL

작성일 2026-12-31. 상태: 9절 1 · 2 · 3 · 5 · 6 결정(2026-12-31, 사용자). 0단계(`hash.pbkdf2`)와 1단계(`postgres` 연결 · 질의, `docs/decisions/project_postgres.md`)가 끝났다(2026-12-31). URL은 `url.parse`로 충분해 고치지 않았다. 2단계(트랜잭션 · 풀 · 취소)도 끝났다(2026-12-31).

## 1. 목표와 앞선 결정

백엔드 서버 용도(`docs/decisions/project_backend_server.md`)의 "진행 순서" 2번 저장소 단계다. 리버스 프록시 뒤 API
백엔드가 프로세스 여럿으로 돌며 영속 데이터를 DB에 둔다. 그래서 SQLite보다 서버형 DB가 먼저이고, 이 계획은
PostgreSQL과 MySQL을 함께 다룬다.

- 같은 단계의 Redis 클라이언트는 다른 기기에서 진행한다(2026-12-31). 이 계획은 Redis를 다루지 않는다. 연결 풀과 URL
  파싱의 꼴은 Redis 쪽과 맞추고, 먼저 합쳐진 쪽을 따른다(6절).
- 핸들러는 동기 함수다. 질의도 동기 호출로 쓰고, fiber 안에서는 그 fiber만 기다린다(`net.Conn`이 이미 그렇다).
- 바이트코드 VM 하나, core와 VM에 DB 전용 비용을 얹지 않는다. 모듈은 `std`에 둔다.

## 2. 구현 방식: wire 프로토콜을 Cyber로

| 안 | 장점 | 단점 |
| --- | --- | --- |
| A. wire 프로토콜을 `net` 위 Cyber 코드로(암호만 Zig) | 외부 라이브러리 없음, `-Dffi=false`와 정적 바이너리 유지, fiber 대기가 `net`을 그대로 탄다, Windows도 같은 코드 | 코덱 · 인증 · 타입 변환을 직접 쓴다 |
| B. FFI로 libpq · libmysqlclient | 기능이 완전하고 TLS · 인증이 공짜 | 설치 의존, 블로킹 C 호출이 fiber와 맞지 않는다(`blocking_begin`으로 작업자를 잡음), 배포가 Homebrew · 패키지에 묶인다 |
| C. Zig로 코덱까지 | 빠르다 | Cyber 값 변환을 Zig에서 다 해야 하고 고치기 어렵다 |

A를 권한다. 결정 문서가 이미 "PostgreSQL wire 프로토콜(`net` 위 Cyber 코드로 가능)"이라 적었고, Go의 `pgx` ·
`go-sql-driver/mysql`, Python의 `PyMySQL` · `asyncpg`(코덱은 Cython), Zig의 `pg.zig` · `myzql`이 모두 이 길이다.
측정 뒤 코덱의 뜨거운 곳(행 해석)만 Zig `#[bind]`로 옮길 수 있다.

## 3. 다른 언어 비교

| | 연결 · 풀 | 질의 · 인자 | 행 읽기 | 트랜잭션 |
| --- | --- | --- | --- | --- |
| Go `database/sql` + pgx · mysql | `sql.Open`이 풀(`*sql.DB`), `SetMaxOpenConns` | `db.Query(sql, args...)`, 자리는 드라이버별(`$1` / `?`) | `rows.Next()` + `rows.Scan(&a, &b)`, `QueryRow` | `db.BeginTx`, `tx.Commit` / `Rollback` |
| Rust `sqlx` | `PgPool::connect(url)` | `query("..$1").bind(x)`, 매크로로 컴파일 시간 검사 | `query_as::<_, User>` → struct, `row.get("name")` | `pool.begin()`, drop 때 rollback |
| Rust `tokio-postgres` | `connect(cfg)` + 따로 도는 connection | `client.query(sql, &[&x])` | `row.get::<_, i32>(0)` | `client.transaction()` |
| Python DB-API(psycopg 3, PyMySQL) | `connect(dsn)`, 풀은 따로(`psycopg_pool`) | `cur.execute(sql, params)`, `%s` | `fetchone` · `fetchall`, 튜플 또는 `row_factory` | `with conn.transaction()` |
| Python `asyncpg` | `create_pool` | `conn.fetch(sql, *args)`, `$1` | `Record`(이름 · 위치) | `async with conn.transaction()` |
| Zig `pg.zig` | `Pool.init` | `conn.query(sql, .{x})` | `row.get(i32, 0)`, `row.to(T)` | `conn.begin()` |
| Nim `db_connector` | `open(...)` | `db.getAllRows(sql"..", args)` | 모두 `seq[string]` | `exec(sql"BEGIN")` |
| Node `pg` · `mysql2` · Bun `sql` | `new Pool(cfg)` | `pool.query(text, values)`, Bun은 태그 템플릿 | `{rows, rowCount}`, 객체 | `client.query('BEGIN')`, Bun은 `sql.begin(fn)` |

배울 점:

- 풀이 기본 진입점이다(Go, sqlx, Node). 한 연결만 쓰는 스크립트를 위해 `connect`도 둔다.
- 인자는 늘 서버 쪽 바인딩(PG extended protocol, MySQL `COM_STMT_PREPARE` · `EXECUTE`)으로 보낸다. 클라이언트 쪽
  이스케이프(PyMySQL, Nim)는 하지 않는다. SQL 주입을 구조로 막는다.
- 행을 struct로 받는 것(sqlx `query_as`, `pg.zig` `row.to`)이 Cyber의 `json.decode(T, ...)` 꼴과 맞는다. 컴파일 시간
  리플렉션으로 필드 이름과 열 이름을 맞춘다.
- 트랜잭션은 블록 꼴(Bun `sql.begin(fn)`, psycopg `with`)이 rollback을 잊지 않게 한다. Cyber에서는 `@deinit`이
  rollback하는 `Tx` 값으로 둔다(sqlx의 drop 꼴).
- 자리 표시자는 DB 고유 문법을 그대로 쓴다(PG `$1`, MySQL `?`). 고쳐 쓰지 않는다(Go와 같음). 두 DB를 하나의 질의
  문자열로 쓰는 것은 목표가 아니다.

## 4. API 초안

두 모듈 `postgres`와 `mysql`을 같은 꼴로 둔다. 공통 trait(`sql.Conn` 같은 것)는 두 모듈이 선 뒤 쓸 일이 보이면 정한다
(9절 3번).

```cy
use pg 'postgres'

db := pg.pool('postgres://app@localhost/app', {max = 8})!
db.exec('INSERT INTO users(name, age) VALUES ($1, $2)', {'ann', 31})!

type User:
    id   int
    name str
    age  ?int

for db.query(User, 'SELECT id, name, age FROM users WHERE age > $1', {20})! |u|:
    print('{u.id} {u.name}')

u := db.query_one(User, 'SELECT ... WHERE id = $1', {7})!     -- 행이 없으면 error.NoRows
n := db.query_value(int, 'SELECT count(*) FROM users', {})!

tx := db.begin()!
tx.exec(...)!
tx.commit()!                                                   -- commit 없이 scope를 나가면 rollback
```

- 인자 목록은 `[]pg.Param` 같은 합 타입 값 목록이다(`int` · `float` · `str` · `bool` · `[]byte` · `none` · `time.Time`).
  리터럴 `{'ann', 31}`이 변환되게 한다. 꼴은 `json.Value` · `cbor`의 경험을 따른다.
- 행 타입 `T`는 struct(열 이름 = 필드 이름, `?T` 필드는 NULL 허용), 기본 타입(열 하나), 또는 동적인 `pg.Row`다. 없는
  열 · 남는 열 · NULL을 non-optional 필드에 넣기는 오류다.
- 오류는 닫힌 error set(`error.NoRows`, `error.Server`, `error.Auth`, `error.Closed`, `os.Error` 합류)으로 두고, 서버
  오류의 자세한 값(SQLSTATE, 메시지, 위치)은 `db.last_error()`처럼 따로 읽는다. 설계는 1단계에서 `project_error_sets.md`에
  맞춘다.
- 결과 집합은 처음에는 다 읽어 slice로 돌려준다. 큰 결과의 스트리밍(PG portal fetch, MySQL 행 단위 읽기)은
  generator 꼴로 나중에 한다.

## 5. 프로토콜과 인증

### PostgreSQL (protocol 3.0, 3.2는 나중)

- 시작: `StartupMessage` → 인증 → `ParameterStatus` · `BackendKeyData` → `ReadyForQuery`.
- 인증: `trust`, cleartext, MD5(옛 서버), SCRAM-SHA-256(PG 14부터 기본). SCRAM에는 PBKDF2-HMAC-SHA256이 필요하다.
  `hash`에 `hmac`은 있고 PBKDF2는 없다. Cyber 루프로 4096번 돌리면 느리므로 `hash.pbkdf2`를 Zig `std.crypto.pwhash`로
  더한다(쓸모가 넓은 std 추가). SCRAM-SHA-256-PLUS(채널 바인딩)는 TLS 뒤에 한다.
- 질의: extended protocol(`Parse` · `Bind` · `Describe` · `Execute` · `Sync`)을 한 번에 보내고, 이름 없는 문장을 쓴다.
  인자 없는 `exec`는 simple query로 보낸다(여러 문장 허용).
- 형식: 결과는 text 형식으로 받아 OID별로 변환한다(1단계). 바이너리 형식은 측정 뒤.
- 취소: `CancelRequest`(새 연결로 키를 보냄)를 fiber 취소와 시간 제한에 잇는다.
- 로컬 확인: 이 기기의 Homebrew PostgreSQL 18.6, `password_encryption = scram-sha-256`, `ssl = off`.

### MySQL (protocol 41, MySQL 8 · 9, MariaDB)

- 시작: `HandshakeV10` → `HandshakeResponse41` → 인증 교환 → `OK`.
- 인증: `caching_sha2_password`(8.0부터 기본). MySQL 9.0은 `mysql_native_password`를 지웠다. caching_sha2의 빠른 경로는
  SHA-256 XOR 뒤섞기로 끝나지만, 서버 캐시에 없을 때의 전체 인증은 다음 중 하나가 필요하다.
  - 안전한 전송(TLS 또는 Unix 소켓) 위에서 평문 비밀번호
  - 서버 RSA 공개 키로 OAEP 암호화. Zig std에는 RSA 암호화가 없어 `std.crypto.ff`로 직접 써야 한다.
  그래서 MySQL은 Unix 소켓 또는 TLS가 있어야 실제로 쓸 수 있다. 1단계는 Unix 소켓과 빠른 경로로 시작하고, 네트워크
  너머는 TLS(7절 3단계)와 함께 연다. RSA 경로는 9절 5번에서 정한다.
- 질의: `COM_STMT_PREPARE` · `COM_STMT_EXECUTE`(바이너리 행), 인자 없는 것은 `COM_QUERY`(텍스트 행). 문장 캐시는
  연결마다 둔다.
- 로컬 확인: Homebrew MySQL 9.7.4가 설치돼 있으나 2026-12-31 현재 `brew services`가 started로 보이는데 접속이 되지
  않는다(마지막 로그 2026-10-23). 시험 전에 사용자에게 다시 띄워도 될지 묻는다.

## 6. 연결 풀

- 프로세스당 풀, 결정 문서대로 `^T` 순환을 만들지 않게 인덱스 기반 슬롯으로 둔다.
- `serve`(한 스레드 fiber): 풀은 그 스레드의 값이고, 빈 연결이 없으면 fiber가 기다린다. `serve_parallel`(요청마다
  스레드): 스레드 사이 공유 메모리가 없으므로 풀을 나눠 쓸 수 없다. 이 모델에서는 요청마다 연결하거나, 연결 스레드에
  요청을 보내는 꼴이 필요하다. 1단계는 `serve`의 풀만 하고 `serve_parallel`은 문서로 길을 적는다(9절 4번).
- 상태 확인(`SELECT 1` 대신 PG는 `Sync`, MySQL은 `COM_PING`), 최대 수명, 유휴 정리, 깨진 연결 버리기.
- Redis 클라이언트도 같은 풀이 필요하다. 먼저 합쳐진 쪽의 꼴을 다른 쪽이 따르고, 둘이 서면 공통 `pool` 모듈로 뺄지
  본다.

## 7. 단계

| 단계 | 하는 일 | 앞선 단계 |
| --- | --- | --- |
| 0. 기반 | `hash.pbkdf2`, 비교 문서 `project_sql_clients_compare.md`, URL(`postgres://` · `mysql://`) 파싱을 `url`로 | 없음 |
| 1. `postgres` 연결 · 질의 | 시작, trust · cleartext · MD5 · SCRAM, extended protocol, text 형식 변환, 행 → struct, 오류 값 | 0 |
| 2. `postgres` 트랜잭션 · 풀 · 취소 | `Tx`, 풀, 시간 제한과 `CancelRequest`, `LISTEN`/`NOTIFY`는 범위 밖 | 1 |
| 3. TLS 업그레이드 (끝, `project_tls.md`) | `net.Conn`을 연결 중에 TLS로 바꾸기(PG `SSLRequest`, MySQL SSL 패킷). Zig `std.crypto.tls.Client`를 fiber 대기와 잇는 스파이크가 먼저다 | 없음 |
| 4. `mysql` 연결 · 질의 | 핸드셰이크, caching_sha2 빠른 경로 + Unix 소켓 · TLS 위 전체 인증, prepared statement, 바이너리 행 | 0, (3) |
| 5. `mysql` 트랜잭션 · 풀 | 2단계와 같은 꼴, `KILL QUERY`로 취소 | 4 |
| 6. 예제 | `examples/`에 JSON API 서버(`http_server.serve` + `postgres`), nginx 뒤 구성 문서. 끝: `examples/tasks_api.cy`, 매뉴얼 "HTTP server" | 2 |

3단계의 위험: `std.crypto.tls.Client`는 `Io.Reader` · `Io.Writer`를 받는다. 지금 `Conn`의 읽기는 Cyber 쪽의 논블로킹
소켓과 `fiber_wait`로 기다린다. Zig 쪽에서 막고 기다리면 fiber 서버 전체가 선다. 버퍼를 주고받는 방식(암호문을 넣고 평문을
꺼냄)으로 감쌀 수 있는지 먼저 확인한다. 안 되면 TLS 없이 내부망 · Unix 소켓 · 프록시(pgbouncer, ProxySQL의 TLS)로 범위를
좁힌다.

검증:

- 코덱은 behavior 시험에서 서버 없이 바이트열로 시험한다(잘린 입력, 큰 길이, 알 수 없는 메시지).
- 실제 서버 시험은 따로 둔다(환경 변수 `CYBER_TEST_PG_URL` · `CYBER_TEST_MYSQL_URL`이 있을 때만). CI에는 서비스
  컨테이너로 PG · MySQL을 띄우는 job을 나중에 더한다.
- 다른 클라이언트(`psql`, `mysql`)와 결과를 비교한다. 타입 변환은 NULL, 경계값, 유니코드, `numeric` · `decimal`,
  `timestamptz`, `bytea` · `BLOB`을 넣는다.

## 8. 범위 밖(첫 판)

COPY, `LISTEN`/`NOTIFY`, 파이프라이닝, 바이너리 형식 전체, 복제 프로토콜, MySQL `LOAD DATA LOCAL`(보안상 끔),
ORM · 질의 빌더, 마이그레이션 도구, 컴파일 시간 SQL 검사(sqlx 매크로 꼴).

## 9. 결정할 것

1. 순서: PostgreSQL 먼저(1 → 2), 그다음 MySQL(4 → 5)인지, 둘을 번갈아 할지. 권하는 것은 PG 먼저다.
2. 구현 방식 A(wire 프로토콜을 Cyber로)로 할지.
3. 모듈 이름과 공통 인터페이스: `postgres` · `mysql` 두 모듈인지(권함), `sql` 공통 trait을 처음부터 둘지.
4. `serve_parallel`의 DB 연결: 요청마다 연결로 두고 문서화할지, 1단계에 다른 꼴이 필요한지.
5. MySQL 전체 인증: TLS · Unix 소켓만 지원할지(권함), RSA-OAEP를 직접 구현할지.
6. TLS(3단계)를 이 계획 안에서 할지, 내부망 전제로 미룰지. 관리형 DB(RDS, Supabase 등)는 TLS가 사실상 필수다.

결정 (2026-12-31, 사용자):

- [x] 1. PostgreSQL 먼저(1 → 2), 그다음 MySQL(4 → 5).
- [x] 2 · 3. 방식 A, `postgres` · `mysql` 두 모듈. 공통 trait은 두 모듈이 선 뒤에 본다.
- [x] 5 · 6. TLS는 스파이크를 먼저 하고 되면 이 계획에 넣는다(PG 1 · 2단계 뒤). MySQL 전체 인증은 TLS · Unix 소켓으로
  하고 RSA-OAEP는 하지 않는다.
- [x] 로컬 MySQL은 4단계에 들어갈 때 `brew services restart mysql@9.7`로 다시 띄워도 된다.
- [x] 4. `serve_parallel`의 DB 연결: 스레드마다 연결하거나 풀을 만든다(2단계, `project_postgres.md`).
