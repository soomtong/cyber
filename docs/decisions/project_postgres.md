# `postgres` 모듈: wire 프로토콜 클라이언트

2026-12-31. 계획은 `docs/specs/2026-12-31-sql-clients-plan.md`(1단계), 언어 비교는 그 문서 3절. 사용자 결정은 그 문서 9절
끝에 있다.

## 정한 것

- libpq 없이 protocol 3.0을 `postgres.cy`에 Cyber로 쓴다. 암호는 `hash`(`pbkdf2`는 이번에 더함)와
  `random.secure_bytes`를 쓴다. 소켓은 `net.Conn`이라 fiber 안에서는 그 fiber만 기다린다.
- `postgres.zig`는 함수 없이 모듈을 표준 모듈로 표시만 한다(`C.mod_std`). 행을 struct에 필드별로 채우는
  `@ptr_init` · `meta.access`가 표준 모듈에서만 되기 때문이다(`json.to`와 같은 꼴).
- 인자가 있는 문장은 extended protocol(Parse · Bind · Describe · Execute · Sync를 한 번에)로 보낸다. 이름 없는 문장이라
  캐시가 없다. 인자와 결과는 모두 text 형식이고, 인자의 타입은 서버가 정한다(OID 0). 인자 없는 `exec(sql)`은 simple
  query라 여러 문장을 받는다.
- 인자는 합 타입 `Param`의 목록(`{.str('ann'), .int(31)}`)이다. `{'ann', 31}`은 지금 언어로 안 된다. 목록 리터럴의
  원소를 대상 타입의 `@init`으로 바꾸는 암시 변환이 없어서다. 쓰다 보면 마찰이 클 수 있어 다음 후보로 둔다(아래).
- `query(T, ...)`의 `T`는 struct(열 이름 = 필드 이름, 남는 열은 무시, 없는 열은 `error.Type`), 한 열 타입(`int`,
  `float`, `bool`, `str`, `[]byte`와 그 옵션), `Row`다. NULL은 옵션에만 들어간다. `str`과 `[]byte`는 타입 정보로는
  struct라서 struct 분기보다 먼저 한 열 타입으로 고른다.
- 오류는 닫힌 `PgError`와 `os.Error`의 합이다. 서버 오류의 자세한 값은 `last_error() -> ?ServerError`로 읽는다.
  `error.Type`도 같은 곳에 문구를 둔다(`code`가 빈 값). 연결이 깨지면(`error.Protocol`, 소켓 오류) 뒤의 호출은 모두
  `error.Closed`다. 서버 오류 뒤에는 `ReadyForQuery`까지 읽으므로 연결을 계속 쓴다.
- `connect`가 실패하면 연결 값이 없어 `last_error()`를 부를 수 없다. `connect(url, &&why ServerError)` 오버로드로 이유를
  돌려준다(`json.to`의 `&&Diag`와 같은 꼴). 로그인 오류는 SQLSTATE `28xxx`면 `error.Auth`, 그 밖(`3D000` 등)은
  `error.Server`다.
- 인증: 평문(3), MD5(5), SCRAM-SHA-256(10 · 11 · 12). SCRAM의 사용자 이름은 빈 값(`n=`)으로 보낸다. PostgreSQL은 startup의
  이름을 쓴다. 서버 서명을 확인하지 못하면 `error.Auth`다. SASLprep은 하지 않는다(ASCII 밖 비밀번호는 UTF-8 그대로,
  실제 서버에서 `pässword`로 확인함).
- URL은 `url.parse`로 읽는다. `postgres` · `postgresql` 스킴, 질의의 `host`(`/`로 시작하면 Unix 소켓 디렉터리) · `port`
  · `user` · `password` · `dbname` · `application_name` · `connect_timeout` · `sslmode`를 받는다. TLS가 없어서
  `sslmode`는 `disable` · `allow` · `prefer`만 받는다. 모르는 매개변수는 `error.InvalidUrl`이다(오타를 조용히 넘기지
  않음). 사용자가 없으면 `PGUSER`, 그다음 `USER`.

- 보안 리뷰(2026-12-31, 자동 리뷰가 찾음): SCRAM을 시작한 서버가 SASLFinal 없이 `AuthenticationOk`를 보내면 `error.Auth`다
  (libpq와 같음). `AuthenticationOk` 전의 `ReadyForQuery`는 `error.Protocol`이다. SCRAM 반복 횟수는 `MaxScramRounds`
  (1000000)까지만 한다. 사용자 · DB · 앱 이름 · 비밀번호 · 문장에 0 바이트가 있으면 보내기 전에 `error.InvalidArgument`다.
  `connect_timeout`은 읽기마다가 아니라 로그인 전체의 기한이다. 서버 메시지의 본문 길이를 읽기 전에 확인한다.

- Fable 리뷰(2026-12-31): SCRAM을 시작한 뒤의 평문 · MD5 요청은 `error.Auth`다. 행의 열 수가 RowDescription과 다르면
  `error.Protocol`이다. 같은 이름의 열이 둘이면 그 필드에서 `error.Type`이다(JOIN의 `id`). 로그인 뒤의 ParameterStatus로
  `parameter()`를 갱신한다. `COPY ... FROM STDIN`은 CopyFail을 보내 서버 오류로 끝내고 연결을 살린다. `COPY ... TO STDOUT`의
  데이터는 버린다. 인자는 u16 한도 65535개까지다. URL의 host를 percent 디코드하고(`%2Ftmp`), 빈 `host=` · `port=`는 기본값,
  여러 host(`h1,h2`)와 범위 밖 port는 `error.InvalidUrl`이다. `PGUSER` · `USER` 대체는 `connect`로 옮겼다.
  scope를 벗어난 `Conn`은 Terminate를 보내지 않는다. 취소된 fiber의 소멸자에서 소켓에 쓰면 기다릴 수 있어서다.

## 확인

- behavior 시험 `src/test/modules/postgres.cy`: loopback의 가짜 서버(같은 스레드의 fiber)가 클라이언트가 보낸 메시지를
  확인하고 답한다. startup, simple · extended 질의와 인자의 text, 행 변환, 서버 오류 뒤 계속 쓰기, `error.Type`,
  SCRAM(증명 확인과 틀린 서버 서명), 로그인 중 서버 오류의 `why`, 비밀번호 없음, 끊긴 연결.
- 실제 서버(Homebrew PostgreSQL 18.6): trust(Unix 소켓 · TCP), scratchpad에 `initdb --auth=scram-sha-256`으로 띄운
  인스턴스에서 SCRAM · MD5 · 평문 로그인과 틀린 비밀번호, 인자 · NULL · `bytea` · 유니코드 · 오류 위치. CI에는 실제
  서버 시험이 없다.

## 2단계: 트랜잭션 · 풀 · 취소 (2026-12-31)

- 트랜잭션은 함수를 넘기는 꼴이다(`transaction(f &OpaqueFunc[fn(&&Conn) -> !%R]) -> !R`). `Tx` 값(`&&Conn`을 담고
  `@deinit`에서 rollback 표시)도 동작했지만, 풀에서 빌린 연결로 `Tx`를 만들면 빌림이 `^Conn` 뒤의 필드를 가리켜 돌려줄
  수 없었다('Cannot return a borrow of a place behind ...'). 두 경로를 한 꼴로 두려고 Go pgx의 `BeginFunc`, Bun의
  `sql.begin(fn)` 꼴을 택했다. `fn(...)` 매개변수는 클로저를 받지 못해 `&OpaqueFunc`로 받는다.
- 안쪽 `transaction`은 `SAVEPOINT cyber_N`이다. `f`가 성공해도 상태가 `E`(실패한 문장)면 `COMMIT` 대신 rollback하고
  `error.Server` · `25P02`다. `COMMIT`이 조용히 `ROLLBACK`이 되는 PostgreSQL 동작을 숨기지 않는다. rollback 자체가 실패하면
  `f`의 오류를 돌려준다.
- 풀은 `Pool{-st ^PoolState}`다. 복사가 같은 풀이라 fiber · 핸들러에 값으로 넘긴다. 연결은 `^Conn`으로 두고, 빌릴 때
  목록에서 꺼내 돌려줄 때 넣는다. 꺼낸 동안 다른 fiber와 겹치지 않는다. 연결은 필요할 때만 연다(Go `sql.Open`, node `pg`).
- 빈 연결을 기다리는 데 쓸 fiber 이벤트가 언어에 없어 2 ms마다 다시 본다(`time.sleep`). 이벤트가 생기면 바꾼다.
  `time.sleep`을 부르므로 풀 메서드에 `#[runs_script]`가 붙는다.
- 돌려줄 때: 깨진 연결은 닫고 `open`을 줄인다. 트랜잭션 중이면 `ROLLBACK`을 보내고, 실패하면 닫는다. 꺼낼 때
  `idle_timeout` · `max_lifetime`이 지난 연결은 닫는다. 풀 메서드의 오류 값은 `pool.last_error()`로 읽는다(로그인 실패 포함).
- 풀은 한 스레드의 것이다(`^PoolState`는 스레드 사이에서 나눌 수 없다). 계획 9절 4번(`serve_parallel`)은 스레드마다
  연결하거나 풀을 만드는 것으로 정하고 문서화했다.
- 취소: `Config.statement_timeout`은 startup 매개변수로 서버의 `statement_timeout`을 정한다(서버가 `57014`로 취소).
  `read_timeout`은 로그인 뒤의 소켓 시간 제한이고, 넘으면 연결을 버린다. `cancel_key()`는 보낼 수 있는 값이고
  `pg.cancel(key)`는 새 연결로 `CancelRequest`를 보낸다(libpq `PQgetCancel` 꼴). fiber 취소와 잇는 자동 취소는 하지 않았다.
- `begin`은 예약어라 메서드 이름으로 쓸 수 없다.
- Fable 리뷰(2026-12-31)로 고친 것. fiber 취소는 오류가 아니라 멈춘 자리에서 끝나고 지역 값만 소멸하므로 `!else` 정리가
  돌지 않는다. 그래서 정리는 `@deinit` 가드로 한다.
  - 풀: 빌린 연결은 `Lease`(`@deinit`에서 `open`을 줄임), 여는 중인 연결은 `Opening`이 센다. 전에는 취소 한 번에 `open`이
    남아 풀이 고갈됐다.
  - 트랜잭션: `TxGuard`가 `^TxState`에 `abandoned`를 적고, 다음 호출은 연결을 버린다(`error.Closed`). 전에는 깊이가 남아
    다음 `transaction`이 `BEGIN` 대신 savepoint를 보내고, 성공을 돌려주면서 커밋하지 않았다.
  - 문장(1단계부터 있던 것): 보낸 뒤 `ReadyForQuery`까지 `busy`를 세운다. 남아 있으면 다음 호출에서 연결을 버린다.
    전에는 앞 문장의 남은 응답을 다음 질의의 답으로 읽었다(`SELECT 43`이 42를 돌려줌). 연결을 버리는 쪽을 택한 것은,
    남은 응답을 읽어 넘기면 취소된 문장이 서버에서 끝날 때까지 기다려야 하기 때문이다.
  - 대기 순서: 기다리는 호출에 번호를 주고 맨 앞만 연결을 가져간다(`Waiting`, 취소되면 `@deinit`에서 줄에서 빠짐).
    전에는 쉬지 않고 문장을 돌리는 fiber 하나가 2 ms마다 깨는 다른 fiber를 굶겼다.
  - `f`가 스스로 `COMMIT` · `ROLLBACK`하면 `25000`이다. 수동 `BEGIN` 안의 `transaction`은 savepoint다. `statement_timeout`은
    1 ms 미만이면 1 ms, 0이면 끔, 범위 밖은 `error.InvalidArgument`다. `pool.last_error()`는 실패만 남긴다. 소켓 연결 실패도
    `why`에 채운다. `cancel(key, timeout)`을 더했다.
- 두 번째 리뷰로 고친 것: `release`가 `ROLLBACK`에서 취소되면 `open`이 샜다. `Lease.done`을 ROLLBACK 뒤에 세운다. `close`와
  만료 경로도 소켓 쓰기 전에 센다. 줄 맨 앞이 새 연결을 여는 동안에는 줄에서 빠져, 뒤 호출이 돌아온 연결을 가져간다. 반납이
  연결의 `last`를 가져가 지워서 옛 오류가 다시 적히지 않는다.
- 남긴 것: 경합 때 차례마다 최대 2 ms를 쉰다(2 fibers · max 1에서 문장당 약 1.8 ms). 반납이 대기자를 깨우려면 fiber를 깨우는
  수단이 필요해, 그것이 생길 때 바꾼다. 문서에 적었다.

## 풀을 `redis` 관례로 맞춤 (2026-12-31)

다른 PC에서 만든 `redis`가 먼저 들어왔다(`project_redis.md`). 풀과 URL은 먼저 들어온 쪽을 따르기로 했으므로 바꿨다.

- `pool.get()`이 `Conn`을 빌려 주고 `Conn.@deinit`이 돌려받는다. 위의 `with(f)`와 풀의 `exec` · `query` · `query_one` ·
  `transaction`은 지웠다. 빌린 연결이 `connect`의 것과 같은 타입이라 API가 하나다. 그러려고 연결의 상태를 `-type Wire`로
  떼어 `Conn{-w ^Wire, -home ?^PoolState}`가 쥔다(`redis`의 `Client` · `Wire`와 같은 꼴). `Conn`의 공개 메서드는 `Wire`로
  넘긴다.
- 기다림은 `redis`처럼 `FutureResolver` 줄(`Waiters`, `Turn`, `Slot`, `promised`)로 깨운다. 2 ms 폴링과 `Lease` ·
  `Opening` · `Waiting`은 지웠다. 실제 PG 18, Debug, fiber마다 `SELECT 1` 300회: 2 fibers · size 1이 1.10초에서 0.45초,
  4 · 2가 1.59초에서 0.85초. 8 · 4는 1.7초로 그대로다(연결 4개에서도 4 · 4가 1 · 1의 네 배라, fiber I/O 쪽 비용이다).
- 돌려받을 때 `ROLLBACK`을 보내지 않고 닫는다. `@deinit`은 취소되는 fiber에서도 돌므로 소켓에 쓰거나 기다리지 않는다.
  닫으면 서버가 트랜잭션을 끝낸다. 위의 "두 번째 리뷰" 문제(반납 중 ROLLBACK에서 취소)는 이것으로 없어졌다.
- 옵션 이름 `size` · `wait` · `idle_timeout`(5분)과 `error.Exhausted`, `stats()`, 만들 때 한 번 연결, fiber 밖에서는 바로
  실패, 다른 스레드로 보낸 풀은 빈 풀(`Pool.@send`)도 `redis`와 같다. `max_lifetime`과 `last_error()`(연결 실패의
  `ServerError`)는 postgres에만 있다. 계획 9절 4번(`serve_parallel`)은 이 `@send`로 풀렸다.
- 표준 모듈 본문이 `get`을 부르므로 `pool` · `get`에 `#[runs_script]`가 붙는다(`postgres`는 `C.mod_std` 바인드가 있어
  검사를 받는다).

## 3단계: TLS (2026-12-31)

`project_tls.md`. `sslmode` · `sslrootcert`, 기본 `prefer`. 리뷰(14943228)로 `max_lifetime`을 빌려 줄 때도 보고, 풀이
연결의 세션 상태(`SET`, temp, advisory lock)를 되돌리지 않는 것과 서버가 끊은 idle 연결의 첫 문장이 실패하는 것을 문서에
적었다.

## 다음 후보

- 목록 리터럴의 암시 변환(`{'ann', 31}` → `[]Param`): 언어 기능이라 따로 결정한다.
- 큰 결과의 스트리밍, 바이너리 형식, `timestamptz` · `numeric` · `json`의 타입 변환(지금은 `str`으로 읽음).
