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

## Fable 리뷰로 고친 것과 사본 (2026-12-31)

- 깨진 인증서가 프로세스를 죽였다. Zig 0.17.1 `Certificate.der.Element.parse`가 경계를 검사하지 않아, 78바이트짜리 가짜
  `ServerHello` + `Certificate`(본문 `30 82`)가 ReleaseSafe에서도 panic이었다. 파싱이 검증보다 먼저라 `verify_full`도 막지
  못하고, 기본 `prefer`라 TLS 없는 서버로 가는 연결도 경로상의 공격자가 `S`로 답하면 닿았다. TLS 1.3은 인증서가 암호화
  레코드 안이라 바깥에서 미리 걸러 낼 수 없다.
  - 결정: `tls/Client.zig`, `Certificate.zig`, `Certificate/Bundle.zig` · `Bundle/macos.zig` · `Chain.zig`를
    `src/std/zig_tls/`로 복사했다(MIT, `LICENSE` 동봉). `der.Element.parse`가 모든 읽기와 원소 끝을 버퍼 길이와 견주고,
    `parseBitString`은 빈 비트열을 거절한다. 파서의 슬라이스는 모두 `parse`에서 나오므로 그 아래(SAN, OID, 시각)도 버퍼 안에
    머문다. 바꾼 곳은 `Cyber:` 주석으로 표시한다. Zig를 올릴 때 이 사본을 새 원본과 비교하고, 원본이 고쳐지면 사본을 지운다.
  - `http`의 HTTPS는 아직 Zig 원본을 쓰므로 같은 문제가 남는다(다음 후보).
- SNI: Zig는 `host = .no_verification`이면 server_name 확장도 뺀다. libpq는 모든 모드에서 보내므로(`sslsni=1`)
  `Options.server_name`을 더해 검증과 떼었고, IP 주소에는 보내지 않는다(RFC 6066). 트랜스크립트 해시도 보낸 이름으로 한다.
- 끝난 뒤 `handshake`를 다시 부르면 순번 0의 새 Client로 바뀌어 같은 키 · 논스로 다시 암호화했다. 이제 끝난 세션의
  `handshake`는 보낼 것 없이 `done`이고, 오류가 난 세션은 아무것도 받지 않는다(`TlsSessionFailed`).
- 핸드셰이크 입력 상한 256 KiB: 시도마다 전부 다시 읽으므로, 끝내지 않는 서버는 비용이 제곱으로 늘었다.
- alert 종류(`TlsAlert(handshake_failure)`), close_notify(`Session.close`), 시스템 루트 로드 실패 시 다음 세션이 다시 시도,
  만료 · 미지원 인증서만 있는 PEM은 `error.Unsupported`, `new`의 OOM 누수.
- postgres: `close`가 Terminate를 평문으로 써서 서버가 `wrong version number`를 남겼다. 이제 TLS로 보내고 close_notify를
  더한다. `prefer`는 핸드셰이크가 실패하면 libpq처럼 평문으로 다시 붙는다(`TimedOut` 제외). 중간자가 `N`으로 답해도 같은
  결과이므로 `prefer`가 지키던 것을 약하게 하지 않는다.
- 확인: 시험용 PG(TLS 1.2 · 1.3, RSA 인증서)에서 모든 sslmode와 IP · 이름, `verify-full`의 이름 불일치. TLS 1.2 + ECDSA 서버에
  `prefer`는 평문, `require`는 `error.Alert`. 경계 검사를 빼면 새 시험이 panic하는 것도 확인했다.
- 두 번째 리뷰와 자동 보안 리뷰로 더 고친 것:
  - 서버가 보낸 발급자가 CA인지 보지 않았다(원본). leaf 인증서로 다른 이름의 인증서를 서명해도 통과했다(실행 확인).
    `parse`가 basicConstraints(cA, pathLenConstraint)와 keyUsage(keyCertSign)를 읽고, 클라이언트는 서버가 보낸 발급자마다
    CA이고 keyCertSign이 꺼져 있지 않고 아래 CA 수가 pathLen 이하일 것을 요구한다. 신뢰 루트 자체는 묶음에 있으므로 보지
    않는다. 녹음한 TLS 1.2 flight(평문 Certificate)로 소켓 없이 시험한다.
  - 서버가 정한 RSA 서명 길이가 modulus와 다르면 버퍼 밖 복사(원본), PSS의 `assert(emLen == em.len)`(원본), 이름 없는 alert의
    `@tagName`(이번 변경)이 panic이었다. 모두 오류로 바꿨다. 255바이트 넘는 이름은 hello에 넣지 않는다.
  - 핸드셰이크 뒤의 alert는 `client.alert`에서 읽는다. 실패한 세션을 다시 부르면 첫 원인을 `last_error`에 둔다. `close` 뒤는
    `TlsSessionClosed`.
  - 레코드가 하나 이상 다 왔을 때만 핸드셰이크를 다시 해 본다(시도마다 키를 새로 만들므로). 머리가 TLS가 아니면 바로 해 본다.
  - `prefer` 재접속은 남은 `connect_timeout`만 쓰고, 실패하면 TLS 실패 원인도 `why`에 남긴다.
- 남긴 것: `cancel`은 평문이다(취소 키가 보인다). Zig의 KeyUpdate 처리(받으면 자기 것을 보내지 않음)와, 번들 조회가 주체
  이름만 보고 basicConstraints를 보지 않는 것은 원본 그대로다.

## 한계

- Zig TLS 1.2는 ECDHE-RSA만 있어 ECDSA 인증서 서버와 1.2로는 붙지 않는다(1.3은 된다).
- 클라이언트 인증서, 세션 재개, ALPN이 없다. PG 17의 직접 TLS(`sslnegotiation=direct`)는 ALPN `postgresql`이 필요해 못 한다.
- 채널 바인딩(`SCRAM-SHA-256-PLUS`)은 하지 않는다. 서버 인증서 해시가 필요하다.

## 다음 후보

- `http`의 HTTPS를 `zig_tls` 사본으로 옮겨 깨진 인증서 panic을 막는다.
- `redis`의 `rediss://`(다른 PC에서 만든 모듈). 같은 세션을 `Wire`의 읽기 · 쓰기에 끼우면 된다.
- MySQL(계획 4단계)의 SSL 패킷 뒤 TLS, caching_sha2 전체 인증.
