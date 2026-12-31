# tls: 바이트로 도는 TLS 클라이언트 세션

상태: 구현(2026-12-31). SQL 클라이언트 계획(`docs/specs/2026-12-31-sql-clients-plan.md`) 3단계의 스파이크가 되어 넣었다.

## 문제

PostgreSQL은 평문으로 시작해 `SSLRequest`에 `S`를 받은 뒤 같은 소켓에서 TLS로 바뀐다. MySQL도 같다. 관리형 DB(RDS,
Supabase 등)는 TLS가 사실상 필수다. `net.Conn`의 읽기는 Cyber 쪽 논블로킹 소켓과 fiber 대기라, Zig 쪽에서 소켓을 막고
기다리면 그 스레드의 fiber가 모두 선다. `http`의 HTTPS는 요청 하나를 작업 스레드(`Io.Threaded`)에 통째로 넘기는데, 오래
붙어 있는 DB 연결에는 맞지 않는다.

## 결정

- Zig `std.crypto.tls.Client`를 소켓 없이 바이트로 돌린다. 프로그램이 세션이 준 바이트를 보내고 온 바이트를 넣는다. 소켓
  대기는 그대로 `net.Conn`의 fiber 대기다. 모듈 `tls`(`src/std/tls.cy` · `tls.zig`)는 소켓을 모르고, `postgres`가
  `net.Conn`과 엮는다. 그래서 라이브러리 쪽 표준 모듈 표(`compiler.zig`)와 CLI 표 둘 다에 있다(`cl_mod_bind_tls`).
- 레코드: 클라이언트는 입력을 `In` 리더로 읽고, 준 바이트가 끝나면 `stream`이 `error.ReadFailed`를 낸다.
  `readIndirect`는 레코드 머리를 `peek`하고 레코드 전체가 버퍼에 있을 때만 `take`하므로, 덜 온 레코드에서 실패해도
  아무것도 소비하지 않는다. 바이트가 더 오면 그대로 이어진다. 소비 여부는 `starved` 표시로 가린다.
- 핸드셰이크: `Client.init`은 한 번에 끝나는 함수라 중간에 멈출 수 없다. 그래서 시도마다 지금까지 받은 바이트 전체로
  처음부터 다시 돌린다(같은 엔트로피 · 같은 시각). 바이트가 끝나는 곳까지는 같은 계산이라 출력도 앞부분이 같고, 새로
  생긴 뒷부분만 보낸다. 앞부분이 줄면 `TlsHandshakeNotRepeatable`. TLS 1.3은 한 왕복이라 실제로 두 번 시도에 끝났다(Debug
  약 20 ms). 키 교환과 인증서 검증이 시도마다 다시 돌지만 핸드셰이크는 연결마다 한 번이다.
- 검증: `.full`(체인 + 호스트, 기본), `.ca`(체인만), `.none`. 루트는 PEM 텍스트(`roots`)를 받거나, 없으면 시스템 루트를
  처음 쓸 때 한 번 읽는다(`Bundle.rescan`, 전역 잠금). macOS 키체인으로 example.com의 체인이 검증됐다.
- 오류: 인증서 문제는 `error.Certificate`, 서버 alert는 `error.Alert`, 그 밖은 `error.Protocol`. Zig 오류 이름은
  `last_error()`에 남긴다. wasm은 `error.Unsupported`.
- 다른 언어: Go `crypto/tls`와 Rust `rustls`는 둘 다 소켓 없는 상태 기계를 둔다(rustls `ClientConnection`의
  `read_tls` · `write_tls`, Go는 `net.Conn` 래퍼). Python `ssl.MemoryBIO`도 같은 꼴이다. 여기서는 rustls · MemoryBIO 꼴을
  택했다. 소켓 래퍼(`tls.Conn`)는 모듈이 둘 이상 쓰게 되면 더한다.

## postgres

- `Config.ssl`(`SslMode`: `disable` · `prefer` · `require` · `verify_ca` · `verify_full`)과 `ssl_root_cert`(PEM 파일),
  URL의 `sslmode` · `sslrootcert`. 기본은 libpq처럼 `prefer`. `allow`는 `prefer`로 읽는다(TLS를 먼저 쓰는 쪽이 덜 안전하지
  않다). `sslrootcert=system`은 시스템 루트. Unix 소켓은 TLS를 쓰지 않는다(libpq와 같다).
- `SSLRequest`의 답 뒤에 바이트가 더 있으면 `error.Protocol`이다. TLS 앞에 온 바이트는 누구나 끼울 수 있다
  (CVE-2021-23222).
- `CancelRequest`는 평문으로 보낸다. 서버가 받고, 키만 담긴다.
- 실제 PG 18(시험 인스턴스, SCRAM): TLS 1.3(ECDSA 인증서)과 TLS 1.2(RSA 인증서)로 로그인 · 질의 · 200 KB 결과, 루트 없음
  · 다른 호스트 이름은 `error.Certificate`, TLS 없는 서버에 `require`는 `error.Unsupported`, `prefer`는 평문으로 붙었다.

## 보안 리뷰로 고친 것 (2026-12-31)

- Windows에서 직접 준 루트로 검증이 실패하면 Zig가 OS 신뢰(`Certificate.Chain`)로 넘어가고, 세션의 루트 묶음을 시스템
  것으로 바꾼다(`tryDownloadRootCert`). 고정한 CA가 아무것도 고정하지 못하므로 Windows에서 직접 준 루트는
  `error.Unsupported`다. 다른 OS에는 그 경로가 없다(`Chain`이 `void`).
- 빈 `roots`가 시스템 루트로 넘어가던 것: 루트를 줬는지를 따로 넘겨, 인증서가 없으면 `error.Unsupported`다.
- `decrypt`가 소비한 앞부분을 `src`가 비었을 때만 지워, 레코드가 늘 반쯤 걸쳐 오면 끝없이 자랐다. 이제 부를 때마다 앞으로
  당긴다(`in`의 버퍼는 따로 복사한 것이라 안전하다).
- postgres: libpq처럼 `require`에 `sslrootcert`가 있으면 체인을 검사하고(`.ca`), `sslrootcert=system`은 `verify-full`이며
  검사하지 않는 모드와 함께면 `error.InvalidUrl`이다.

## 한계

- Zig TLS 1.2는 ECDHE-RSA만 있어 ECDSA 인증서 서버와 1.2로는 붙지 않는다(1.3은 된다).
- 클라이언트 인증서, 세션 재개, ALPN이 없다. PG 17의 직접 TLS(`sslnegotiation=direct`)는 ALPN `postgresql`이 필요해 못 한다.
- 채널 바인딩(`SCRAM-SHA-256-PLUS`)은 하지 않는다. 서버 인증서 해시가 필요하다.

## 다음 후보

- `redis`의 `rediss://`(다른 PC에서 만든 모듈). 같은 세션을 `Wire`의 읽기 · 쓰기에 끼우면 된다.
- MySQL(계획 4단계)의 SSL 패킷 뒤 TLS, caching_sha2 전체 인증.
