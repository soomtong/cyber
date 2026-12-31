# `mysql` 모듈: wire 프로토콜 클라이언트

2026-12-31. 계획은 `docs/specs/2026-12-31-sql-clients-plan.md`(4단계), 언어 비교는 그 문서 3절. `postgres`
(`project_postgres.md`)와 같은 꼴로 두고, 다른 점만 적는다.

## 정한 것

- libmysqlclient 없이 protocol 41을 `mysql.cy`에 Cyber로 쓴다. `mysql.zig`는 `postgres.zig`처럼 모듈을 표준 모듈로
  표시만 한다(행을 struct에 채우는 `@ptr_init`).
- API는 `postgres`와 같다: `connect(url | cfg [, &&why])`, `exec`, `query(T, ...)`, `query_one`, `Param`, `Row`,
  `last_error() -> ?ServerError`, `close`. 자리표시는 `?`. 더한 것은 `last_insert_id()`, `in_transaction()`(서버 상태
  플래그), `ping()`(`COM_PING`), `server_version()`, `connection_id()`. `ServerError`는 MySQL 오류 번호 `number`와
  SQLSTATE `code`, `message`이고 `text()`는 `mysql` 클라이언트처럼 `ERROR 1062 (23000): ...`다.
- 인자가 있는 문장은 prepared statement로 보낸다(PREPARE → EXECUTE → CLOSE, 캐시 없음). 인자 타입은 `.int`는
  LONGLONG, `.float`는 DOUBLE, `.str`는 STRING, `.bytes`는 BLOB, `.bool`은 TINY, `.null`은 NULL 비트맵이다. 인자가 없으면
  `COM_QUERY`라 여러 문장을 받는다(`CLIENT_MULTI_STATEMENTS`, `postgres`의 simple query와 같은 선택). 인자 수가 자리표시
  수와 다르면 문장을 닫고 `error.InvalidArgument`다.
- 바이너리 행은 MySQL이 텍스트 프로토콜로 주는 글자로 바꾼다. 그래서 `Row`와 `str` 읽기가 두 경로에서 같다. 정수(부호
  없는 `BIGINT`는 10진 변환을 직접), `DATE` · `DATETIME` · `TIMESTAMP`(열의 소수 자리 수만큼), `TIME`(음수, 838시간),
  `YEAR`(4자리), `DOUBLE`(가장 짧은 자릿수), `FLOAT`(유효 숫자 6자리, MySQL이 그렇게 보임). 지수 표기는 지수가 15 이상이거나
  -15 미만일 때다(`1e15`, `1.5e-20`, `0.000001`). 실제 서버에서 텍스트 행과 바이너리 행을 21개 타입 · 24개 float 값으로
  비교해 같았다. `bool`은 `0` · `1`을 읽는다.
- 인증: `caching_sha2_password` 빠른 경로(SHA-256 XOR 뒤섞기), 전체 인증은 TLS나 Unix 소켓 위에서만 평문 비밀번호를
  보낸다. 평문 TCP에서 서버가 전체 인증을 요구하면 `error.Auth`와 이유 문구다. RSA 공개 키 교환은 하지 않는다(Zig std에
  RSA 암호화가 없고, 검증 없는 연결에서는 중간자가 자기 키를 줄 수 있어 얻는 것이 적다). `mysql_native_password`(MariaDB,
  MySQL 8의 옛 사용자)와 auth switch(새 nonce)를 받는다. `mysql_clear_password`도 TLS나 소켓 위에서만이다. 그 밖의
  플러그인은 `error.Auth`. 로그인 오류 1044 · 1045 · 1251 · 1524 · 1698은 `error.Auth`, 그 밖은 `error.Server`.
- 비밀번호 평문(전체 인증, `mysql_clear_password`)은 Unix 소켓이나 인증서를 확인한 TLS에서만 보낸다. 검증하지 않는
  TLS(`PREFERRED`, `ssl_ca` 없는 `REQUIRED`)에서는 중간자가 전체 인증을 요구해 비밀번호를 읽을 수 있어서다(자동 보안
  리뷰가 짚음). `mysql` 클라이언트는 보내지만, 구멍은 기본으로 막고 `Config.allow_unverified_password`
  (`allow-unverified-password=true`)로만 연다. 대가: 기본 설정에서는 서버 재시작 뒤 캐시가 빌 때까지 로그인이
  `error.Auth`다(문구가 `VERIFY_IDENTITY` · `ssl-ca` · 소켓 · 이 옵션을 알려 준다).
- `ssl-ca`만 주면 `VERIFY_CA`다(`mysql` 클라이언트의 `--ssl-ca`와 같음). URL에서 `PREFERRED` · `DISABLED`와 함께 주면
  `error.InvalidUrl`, `Config`에서 `prefer`와 함께면 `verify_ca`로 올린다.
- TLS: 서버가 `CLIENT_SSL`을 알리면 SSLRequest 패킷(능력 플래그만 있는 HandshakeResponse 앞부분) 뒤 `tls` 세션으로
  바꾼다. `ssl-mode`는 `mysql` 클라이언트의 다섯 값(`DISABLED` · `PREFERRED` · `REQUIRED` · `VERIFY_CA` ·
  `VERIFY_IDENTITY`)이고 기본은 `PREFERRED`다. `REQUIRED`에 `ssl_ca`가 있으면 체인을 확인한다(`postgres`와 같음).
  `PREFERRED`는 핸드셰이크가 실패하면 평문으로 다시 붙는다. MySQL은 클라이언트 인증서를 선택적으로 요청해서
  `zig_tls/Client.zig`에 CertificateRequest 받기를 더했다(`project_tls.md`).
- URL: `mysql://user:password@host:port/db`, 질의는 `socket` · `ssl-mode` · `ssl-ca` · `connect-timeout`(`mysql`
  클라이언트 옵션 이름). 모르는 키는 `error.InvalidUrl`. `localhost`는 TCP다(`mysql` 클라이언트는 소켓으로 바꾸지만,
  URL이 뜻하는 대로 둔다).
- `LOAD DATA LOCAL INFILE`: `CLIENT_LOCAL_FILES`를 알리지 않는다. 그래도 서버가 파일을 요청하면 빈 패킷으로 끝내고
  서버의 오류를 돌려준다(악의적 서버가 클라이언트 파일을 읽는 공격을 막음).
- 패킷은 16 MiB - 1 단위로 나누고 잇는다. 순번이 어긋난 패킷, 길이가 맞지 않는 행 · 열 정의 · OK는 `error.Protocol`이고
  뒤의 호출은 `error.Closed`다. 문자셋은 `utf8mb4_general_ci`(45).

- Fable 리뷰(2026-12-31): 비밀번호를 보내도 되는 검증은 `VERIFY_IDENTITY`, 또는 자기 루트(`ssl_ca`)가 있는 `VERIFY_CA` ·
  `REQUIRED`다. 시스템 루트의 `VERIFY_CA`는 아무 공개 인증서나 받으므로 세지 않는다. 바이너리 행의 고정 소수 자리
  `DOUBLE(10,3)` · `FLOAT(7,2)` · `PI()`는 그 자리 수로(`fmt({places})`), `ZEROFILL`은 열 너비로 채우고, `-0`의 부호를
  지킨다. greeting의 기본 플러그인이 지원 밖(`sha256_password`, `client_ed25519`, 검증 전 `mysql_clear_password`)이면
  caching_sha2로 답하고 서버의 auth switch를 기다린다(libmysqlclient와 같음). 8바이트 lenenc 2^63 이상은 음수 `int`로
  받는다(`BIGINT UNSIGNED` 자동 증가 id). OK · EOF에 상태가 없으면 상태를 0으로 둔다(옛 MORE_RESULTS로 기다리지 않게).
  255바이트 넘는 비-lenenc 인증 응답은 panic 대신 `error.Auth`. 남긴 것: 서버가 정하는 메모리(논리 패킷 1 GiB, 결과
  전체 버퍼)의 상한 옵션, `CLIENT_MULTI_STATEMENTS` 기본 켬(`postgres` simple query와 같은 선택, 문서에 적음).
  리뷰어가 가짜 서버 퍼저로 6000 세션을 돌려 panic · 멈춤이 없었다.

## 확인

- behavior 시험 `src/test/modules/mysql.cy`: 가짜 서버로 URL, caching_sha2 빠른 경로의 뒤섞기 값, 전체 인증 거부,
  native auth switch, 로그인 오류, TLS 없는 서버에 `REQUIRED`, 빈 비밀번호, 텍스트 · prepared 질의(인자 인코딩, 바이너리
  행, NULL 비트맵, CLOSE), 서버 오류 뒤 계속, prepare 오류, 인자 수 불일치, NULL 타입 오류, LOCAL INFILE, 순번 오류.
- 실제 서버(MySQL 9.7.4, scratchpad의 `mysqld --initialize-insecure`): TLS 1.3 `PREFERRED`, `DISABLED` 빠른 경로,
  `FLUSH PRIVILEGES` 뒤 평문 TCP 거부 · TLS 전체 인증 · Unix 소켓 전체 인증, 틀린 비밀번호, `REQUIRE SSL` 사용자, 빈
  비밀번호, 없는 DB(1044), `VERIFY_CA`(자동 생성 `ca.pem`), `VERIFY_IDENTITY` 불일치. CI에는 실제 서버 시험이 없다.

## 5단계: 트랜잭션 · 풀 · 취소 (2026-12-31)

- `transaction(f)`는 `postgres`와 같은 꼴(`&OpaqueFunc`, `TxGuard`, savepoint `cyber_<depth>`)이다. 다른 점: MySQL은
  실패한 문장이 트랜잭션을 중단시키지 않으므로 PG의 `25P02` 검사가 없다. 대신 서버 상태 플래그
  `SERVER_STATUS_IN_TRANS`로 `f` 뒤에 트랜잭션이 살아 있는지 본다. deadlock(1213, 서버가 전체를 롤백), 암묵 커밋
  문장(DDL), `f` 안의 `COMMIT`은 모두 이 플래그를 끈다. 이때 `COMMIT`을 보내지 않고 `error.Server`(번호 0)다. 이미
  사라진 savepoint로 롤백하지 않는다. savepoint 롤백은 `ROLLBACK TO` 뒤 `RELEASE`를 따로 보낸다(인자 없는 문장도
  여러 문장으로 묶지 않음).
- 풀은 `postgres`의 풀 코드를 그대로 쓰고(같은 스레드 fiber, `Turn` · `Slot`, `@send`는 빈 풀), 깨끗함 검사만
  `status && SERVER_STATUS_IN_TRANS == 0`이다. 두 모듈이 같은 코드를 가진다. 공통 `pool` 모듈로 뺄지는 Redis까지 세
  모듈의 꼴을 본 뒤 정한다.
- 취소: MySQL에는 PG의 취소 키가 없다. `cancel(key)`는 같은 `Config`로 새로 로그인해 `KILL QUERY <id>`를 보낸다(JDBC
  `Statement.cancel`, libmysqlclient `mysql_kill`과 같은 길). 그래서 `CancelKey`는 비밀번호를 담는다(문서에 적음).
  1094(그 연결이 없음)는 오류가 아니다. `SLEEP`은 죽으면 1을 돌려준다(서버 동작).
- 확인: `src/test/modules/mysql_tx.cy`(커밋, 실패 롤백, savepoint 롤백, DDL로 끝난 트랜잭션, `exec`로 연 트랜잭션 안의
  savepoint, 취소 두 번과 1094, 풀 공유 · 트랜잭션 중 반납 · 깨진 연결 · `Exhausted` · fiber 밖, 취소된 fiber의
  트랜잭션). 실제 서버에서 커밋 · 롤백 · savepoint · DDL, `SLEEP(5)`를 300 ms에 취소, 크기 2 풀을 fiber 4개가 나눠 씀.

- Fable 리뷰(5단계): 풀은 autocommit이 로그인 때와 다른 연결도 닫는다(`SET autocommit=0` 뒤 IN_TRANS가 아직 꺼져 있어
  깨끗해 보였고, 다음 사람의 쓰기가 반납 때 롤백됐다). ERR 패킷에는 상태가 없으므로 1213 · 1206 · 1614(트랜잭션 전체
  롤백)면 클라이언트가 IN_TRANS를 끈다. 그래서 `f`가 deadlock을 삼켜도 `COMMIT` 대신 `error.Server`다. `prefer`가 평문으로
  다시 붙은 연결의 `CancelKey`는 줄어든 남은 시간이 아니라 원래 `connect_timeout`을 쓴다. `cancel(key)`는 10초,
  `cancel(key, t)`는 연결 · 로그인 · `KILL QUERY`를 합쳐 `t`다. `CancelKey`는 `CancelKey(id)`로, `Config`는 비밀번호를
  `***`로 출력한다(기본 포매터가 private 필드도 찍었다). `COM_RESET_CONNECTION`은 하지 않는다(반납 소멸자에서 소켓에 쓰지
  않는 `postgres`와 같은 선택). 문서에 남는 세션 상태를 적었다.

## 다음

- 큰 결과의 스트리밍, 문장 캐시, `caching_sha2`의 RSA 경로, MariaDB의 `client_ed25519`.
