# `redis` 모듈 (RESP2 · RESP3 클라이언트)

2026-12-31. 백엔드 서버 용도(`project_backend_server.md`) "진행 순서" 2단계의 Redis 클라이언트다. 사용자 지시는 "Redis
지원, RESP3도". 구현 `src/std/redis.cy`(`net` 위의 Cyber 코드, `src/cli.zig`의 `.src` 모듈), 시험
`modules/redis_client.cy`(스크립트대로 답하는 가짜 서버, 스레드 묶음). 실제 서버(redis-server 8)로도 두 프로토콜을 확인했다.

## 비교

소스와 공식 문서로 확인했다(2026-12-31, redis-py 8.2.1, redis-rs 1.8.6, okredis master, Nim redis 0.5.0, go-redis
v9.24.1, node-redis 6.4.0, Bun 1.5.0).

| | 기본 RESP | HELLO 실패 | 없는 키 | 서버 오류 | pipeline 안의 오류 | 재연결 | timeout 기본 |
| --- | --- | --- | --- | --- | --- | --- | --- |
| redis-py | 3 | RESP2로 | `None` | 예외, 접두사별 하위 클래스 | 다 읽은 뒤 첫 오류(옵션으로 값) | 10회 | 5초 |
| redis-rs | 2 | - | `None` | `ErrorKind`, 아는 코드만 | 첫 오류(`ignore_errors`로 값) | `ConnectionManager`만 | sync 없음 |
| okredis | 3 전용 | 연결 실패 | `?T` | 코드만 또는 메시지까지 | 명령별 | 없음 | 없음 |
| go-redis | 3 | RESP2로 | `redis.Nil` 오류 | 문자열, 판별 함수 | 명령별 `Err()` | 3회 | 5초 |
| node-redis 6 | 3 | - | `null` | `ErrorReply` | `MultiErrorReply` | backoff | 5초 |
| Bun | 3 전용 | 연결 거부 | `null` | 서버 문구 | 자동 pipeline | 20회 | 연결 10초 |
| Cyber | 3 | RESP2로 | `?str` | 접두사별 `error.X` + `last_error()` | `Value.error` | 없음(`reconnect()`) | 없음 |

## 결정

- 프로토콜: `HELLO 3 [AUTH user pw] [SETNAME name]`으로 시작하고, 비밀번호 · 권한 오류(`NOAUTH` · `WRONGPASS` ·
  `NOPERM`)가 아닌 오류면 RESP2로 내려가 `AUTH` · `CLIENT SETNAME`을 따로 보낸다. 그 뒤 `SELECT`. redis-py · go-redis ·
  ioredis와 같다. Redis 5의 'ERR unknown command'와 6+의 'NOPROTO'만 보지 않는 것은 프록시 · 호환 서버의 문구가 달라서다
  (리뷰). `{protocol: 2}`는 `HELLO`를 보내지 않는다.
- 판독기는 RESP3 형식을 모두 읽는다. attribute(`|`)는 건너뛰고, verbatim(`=`)은 형식(`txt:`)을 떼어 `bulk`로, blob
  error(`!`)는 `error`로 둔다. 스트리밍 형식(`$?`)은 Redis가 보내지 않아 `error.BadReply`다. `Value`는 `null` · `simple` ·
  `error` · `int` · `bulk` · `array` · `double` · `bool` · `big` · `map` · `set` · `push`다. `as_map`과 `as_float`가 두
  프로토콜의 꼴(RESP2의 평평한 배열 · 문자열 점수)을 함께 읽어, 타입이 있는 함수는 프로토콜을 가리지 않는다.
- 값은 `[]byte`(`bulk`)로 두고, `str`을 주는 함수는 UTF-8을 검사해 아니면 `error.Unicode`다. `get_bytes` ·
  `set(key, []byte)` · `call([][]byte)`가 이진 값을 다룬다.
- 서버 오류: `call` · `pipeline` · `transaction`은 `Value.error`로 주고 연결이 실패할 때만 실패한다. 타입이 있는 함수는
  첫 낱말로 `WrongType` · `Auth` · `NoPermission` · `NoScript` · `ReadOnly` · `Busy` · `Reply`로 바꾸고 문구를
  `last_error()`에 둔다. Cyber의 error에는 payload가 없어서다. `ReadOnly` · `Busy`는 `os.Error`의 같은 이름과 한 값이
  된다. 소켓에서는 EROFS · EBUSY가 나지 않아 그대로 두었다(리뷰가 지적, 해 낮음).
- 연결 하나가 `Client` 하나다. 연결이 끊기거나 읽을 수 없는 바이트가 오거나 응답이 늦으면 그 명령이 실패한다. 처음에는
  그 뒤를 `error.Closed`로 두었으나, HTTP 서버와 함께 쓰는 전제라 자동 재연결을 넣었다(아래 "풀과 재연결").
- `Options.timeout`은 연결과 응답 하나 전체에 걸리는 마감 시각이다(읽기마다가 아님). 한 바이트씩 흘리는 서버가 응답을
  끝없이 끌지 못하게 한다(보안 리뷰). 쓰기에도 같은 값을 건다. 기본은 `net`과 같이 제한 없음이다. 다른 클라이언트의 5초
  기본은 `BLPOP` 같은 명령을 끊어서 넣지 않았다.
- bulk 길이는 512 MiB(`MaxBulk`, Redis `proto-max-bulk-len` 기본값)까지, 중첩은 64단(`MaxDepth`)까지다. 길이가 크면
  `n + 2`가 넘쳐 panic하던 것을 막는다(보안 리뷰). 집합의 원소 수는 미리 할당하지 않아 제한이 없다.
- 읽은 바이트는 client의 버퍼에 쌓고, 응답이 시작하는 자리(`pos`)를 기억한다. 응답 도중의 시간 초과는 `pos`를 되돌려
  버퍼를 지키므로 `next_message(timeout)`이 끝나도 연결을 쓸 수 있다. 버퍼는 응답 경계에서만 비우거나 당긴다. `bulk`는
  버퍼를 공유하는 slice다(작은 값 하나가 그때의 버퍼를 붙잡는다).
- 채널: `subscribe` · `psubscribe` · `unsubscribe` · `punsubscribe`는 이름마다 확인을 읽고, 그 사이에 온 메시지는 큐에
  넣는다. RESP3에서 구독 확인은 push라서 `call`로 보내면 응답을 영원히 기다린다. 그래서 `call` · `pipeline`은 채널 명령을
  `error.InvalidArgument`로 거절한다. 같은 이유로 `MONITOR` · `SYNC` · `PSYNC` · `CLIENT REPLY`(응답이 명령마다 오지
  않음)와 `HELLO` · `RESET`(client가 아는 프로토콜 · 구독 상태를 바꿈)도 거절한다(리뷰). RESP2에서 구독한 client는 다른
  명령에 `error.Subscribed`다(서버가 메시지를 응답 자리에 보낼 수 있다). RESP3에서는 구독 중에도 명령을 쓴다.
- push 큐는 `MaxPushes`(10000)까지, 넘치면 오래된 것부터 버린다. Redis가 느린 구독자를 끊는 것과 같은 꼴이다. 메시지가
  아닌 push(`invalidate` 등)는 `next_message`가 버린다. push만 올 자리에 다른 값이 오면 어긋난 응답이므로 닫는다.
- `transaction`: `MULTI`를 먼저 혼자 보내 `+OK`를 본 뒤 명령과 `EXEC`를 함께 보낸다. 함께 보내면 `MULTI`가 실패할 때(ACL
  `-multi`) 명령이 트랜잭션 밖에서 돈다(리뷰가 실측). 왕복이 하나 는다. `EXEC`의 답을 먼저 본다: 배열이면 성공, null이면
  `error.Aborted`, 오류(`EXECABORT`)면 큐에서 거절된 첫 오류의 문구로 실패한다. 명령 안의 `MULTI` · `EXEC` · `DISCARD` ·
  `WATCH`는 보내기 전에 거절한다.
- 시간: `ttl` · `expire`는 밀리초(`PX` · `PEXPIRE` · `PTTL`)로 보낸다. 1 ms 아래는 올린다(0으로 내리면 키가 바로
  지워진다). 양수가 아니면 `error.InvalidArgument`다.
- URL: `redis://[user:pw@]host[:port][/db]`, `unix:///path?db=&user=&password=`. 비밀번호 없는 user는 `AUTH`가 둘을
  함께 받으므로 `error.InvalidUrl`이다. `rediss://`는 TLS 소켓이 없어 `error.Unsupported`다.
- `keys(pattern)`은 `SCAN ... COUNT 1000`을 커서 끝까지 돌리고 겹친 키를 뺀다. `KEYS`는 서버를 막아서 쓰지 않는다.

## 풀과 재연결 (2026-12-31)

사용자: "HTTP 서버와 함께 쓰이는 전제라 연결 풀과 자동 재연결이 있어야 한다."

- 연결의 상태(소켓, 버퍼, 프로토콜, 구독, `WATCH` · `MULTI` · 더러움 표시, 마지막 사용 시각)를 `^Wire`로 떼었다.
  `Client`는 `^Wire`와 대상 · 옵션 · 빌려 준 풀(`home ?^PoolCore`)을 쥔다. 순환은 없다: 풀 → wire, client → 풀 · wire.
- `redis.pool(url, opts)`는 복사할 수 있는 핸들 `Pool{core ^PoolCore}`다. 핸들러 클로저가 `NoCopy`를 잡을 수 없어서
  `Future`처럼 박스를 쥔 핸들로 했다. `pool.get()`이 `Client`를 빌려 주고, client의 `@deinit`이 wire를 돌려준다.
  빌린 client가 `connect`의 것과 같은 타입이라 명령 API를 따로 두지 않는다(go-redis · redis-py와 달리 빌림이 스코프에
  묶인다). 만들 때 한 번 연결해 주소 · 비밀번호의 잘못을 바로 드러낸다.
- 돌려받는 조건: 닫히거나 끊기지 않았고, 읽다 만 바이트 · 큐에 든 push · 구독이 없고, `call`로 연 `WATCH` · `MULTI`가
  끝났고, 연결의 상태를 바꾸는 명령(`SELECT`, `AUTH`, `READONLY` · `READWRITE`, `CLIENT SETNAME` · `SETINFO` ·
  `NO-EVICT` · `NO-TOUCH`)을 보내지 않았다(`transaction` 안의 명령도 센다). 보낸 명령의 응답을 다 읽었다(`busy`. 응답을
  기다리던 fiber가 취소되면 그 응답이 다음 차용자에게 간다). 아니면 닫는다. 다른 요청이 다른 DB나 사용자로 명령을
  보내는 일을 막는다. `transaction`이 쓰는 `MULTI` · `EXEC`는 끝나므로 깨끗하다.
- 빌려 줄 연결은 가장 최근에 돌아온 것부터(LIFO). 살아 있을 가능성이 크고, 남는 연결은 `idle_timeout`(5분)으로 늙어
  닫힌다. 다 빌려 주면 fiber 안에서는 `wait`(5초)까지 기다리고 `error.Exhausted`다. fiber 밖에서는 돌려줄 코드가 돌 수
  없어 바로 실패한다. 연결하는 동안의 자리는 `@deinit`이 있는 값(`Slot`)으로 취소 때 돌려놓는다.
- 기다림 (2026-12-31 바꿈): 처음에는 1 ms씩 자며 번호표를 보는 폴링이었다. `FutureResolver`를 보낼 수 없어 `PoolCore`에
  둘 수 없다고 보았기 때문이다. 대기자 목록 타입 `Waiters`에 빈 `Waiters{}`를 돌려주는 `@send`를 주면 `PoolCore`가 보낼 수
  있는 타입이 되고, 빈 리스트 리터럴은 버퍼가 없어 `@send` 검사(`project_send_verify.md`)에도 걸리지 않는다. 그래서
  대기자마다 `FutureResolver`를 줄에 넣고, 연결이 돌아오거나 자리가 나면(`Client.@deinit`, `Slot.@deinit`, `close`) 맨
  앞부터 깨운다. 깨운 fiber 몫으로 연결 하나를 남겨 두고(`promised`), 새로 온 `get`은 남은 것만 가져간다. 그래서 줄의
  순서가 지켜진다. 깨운 fiber가 시간을 넘기거나 취소되면 guard(`Turn`)의 `@deinit`이 그 몫을 다음 fiber에게 넘긴다.
  깨웠는데 연결이 없으면(일어나지 않아야 하나) 줄 맨 앞에 다시 선다. 같은 fiber가 연결을 다 쥔 채 하나 더 청하면 자기를
  기다린다.
- 명령별 시간 제한 (2026-12-31): `BLPOP` · `XREAD BLOCK`처럼 서버에서 기다리는 명령은 `Options.timeout`보다 길게 기다려야
  한다. go-redis는 차단 명령에 읽기 시간을 늘려 주고(`readTimeout = timeout + 10s`), redis-py는 소켓 시간을 그보다 길게
  두라고만 하고, redis-rs는 연결의 읽기 시간을 바꾼다. 여기서는 `call(args, timeout)`으로 명령 하나에 응답 시간을 주고,
  타입이 있는 `blpop` · `brpop(keys, wait)`은 `Options.timeout + wait`를 쓴다. 시간을 연결의 상태로 두지 않고 응답을 읽는
  함수의 인자로 넘기므로, 실패나 취소 뒤에 되돌릴 것이 없다. `wait`는 소수 셋째 자리까지의 초로 보낸다. Redis 6 전은 정수
  초만 받는다.
- 다른 스레드로 보낸 풀은 같은 옵션의 빈 풀이다(`Pool.@send`가 새 `^PoolCore`를 `dst.send`로 보냄). 연결을 두 스레드가
  함께 쓸 수 없고, Cyber에는 스레드 사이 공유 메모리가 없다. `serve_parallel`의 요청 스레드마다 연결하고 스레드가 끝나면
  닫는다. 재사용이 필요하면 `serve`를 쓴다. `Client`는 `NoCopy` + `@deinit`에 `@send`가 없어 보낼 수 없다(컴파일 오류,
  클로저가 잡으면 `serve_parallel`이 시작할 때 panic).
- 자동 재연결(`Options.reconnect`, 기본 켬): 실패한 명령은 다시 보내지 않는다(멱등이 아닐 수 있음. redis-py · go-redis는
  재시도하지만 "적어도 한 번"이 된다). 다음 명령이 다시 연결해 `HELLO` · `AUTH` · `SELECT`와 구독을 되살린다. 다시
  연결하다 실패해도 구독 목록은 남겨 다음 시도에서 되살린다.
- `WATCH`나 `call`의 `MULTI`가 남았거나, 연결 상태를 바꾸는 명령(위 목록)을 보낸 뒤 끊기면 자동으로 다시 연결하지 않고
  `reconnect()`까지 `error.Closed`다. 처음에는 `WATCH`만 표시해 다음 `transaction`을 `error.Aborted`로 막았으나, 리뷰에서
  `call`로 한 `MULTI` · `EXEC`가 표시를 지나치고, `SELECT 7` 뒤 재연결이 DB 0에 쓰고, `MULTI` 뒤 재연결이 큐에 넣을 명령을
  바로 실행하는 것이 드러났다. 새 연결이 조용히 잃는 상태가 있으면 사용자가 알고 다시 열게 한다. `transaction`이 쓰는
  `MULTI`는 실패하면 함께 끝난 것으로 보고, `MULTI` 자체가 실패하면 표시를 되돌린다. 표시는 보내기 전에 서므로,
  `WATCH` · `SELECT`를 보내다 끊겨도 `reconnect()`가 필요하다(보수적인 쪽).
- 다시 연결하다 실패하거나 그 fiber가 취소되면 구독 목록을 되살려 다음 시도에 쓴다(`Resubscribe`의 `@deinit`). 끊긴
  상태의 `unsubscribe`는 서버에 보내지 않고 목록에서만 지운다. 서버가 거절하게 된 구독(ACL)에서 빠져나올 길이다.
- `QUIT`(풀로 돌아가 다음 차용자가 닫힌 연결을 받음)과 `CLIENT TRACKING` · `CACHING`(무효화 push를 읽는 API가 없고, 쉬는
  연결에 온 push를 probe가 끊김으로 봄)은 거절한다.
- 서버가 쉬는 연결을 닫는 경우(`timeout` 설정, 재시작)에 첫 명령이 실패하지 않게, 1초 넘게 쓰지 않은 연결은 명령 전에
  `net.Conn.try_read`로 본다. `none`이면 열려 있고, 0 · 바이트 · 오류면 닫고 다시 연결한다. 시스템 호출 하나이고 왕복이
  없다(redis-py의 `health_check_interval`은 `PING` 왕복). 구독 중이거나 버퍼에 읽을 것이 있으면 보지 않는다. 그
  사이에 서버가 닫으면 그 명령은 실패한다.
- `net.Conn.try_read`는 이 일로 더했다(Tokio `try_read`, `MSG_DONTWAIT`의 `recv`). 시간 제한 0은 `set_timeout`이 받지
  않고, 1 ns는 스레드에서 poll이 1 ms를 기다린다.

## 범위 밖 · 다음

- TLS, Cluster(`MOVED` · `ASK`), Sentinel, `SSUBSCRIBE`, client-side caching(`CLIENT TRACKING`의
  `invalidate` push를 읽는 API). 재시도를 원하는 명령에 쓰는 `retry` 모듈과의 조합 예.
- 정렬 집합 · 스트림 등 타입이 있는 함수는 쓸 일이 생기면 더한다. 지금은 `call`과 `Value`로 된다.
