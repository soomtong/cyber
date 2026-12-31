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
- 연결 하나가 `Client` 하나다. 연결이 끊기거나 읽을 수 없는 바이트가 오거나 응답이 늦으면 client를 닫고, 그 뒤 명령은
  `error.Closed`다. 자동 재연결과 재전송은 하지 않는다. 재전송은 멱등이 아닌 명령을 두 번 돌릴 수 있고, 재연결은 `WATCH`
  와 구독을 조용히 잃어 `WATCH` 없이 트랜잭션을 돌리게 된다. `reconnect()`를 부르게 하고, 자동 처리는 풀(다음 단계)에서
  정한다.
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

## 범위 밖 · 다음

- 연결 풀과 자동 재연결: `http_server.serve`의 fiber들이 한 client를 함께 쓸 수 없으므로 백엔드에는 풀이 필요하다.
  `project_backend_server.md`의 "풀이 `^T` 순환을 만들지 않게 인덱스로" 원칙을 따른다.
- client를 다른 스레드로 보내는 `@send`(`serve_parallel`의 핸들러), 명령별 timeout(`BLPOP`), TLS, Cluster(`MOVED` ·
  `ASK`), Sentinel, `SSUBSCRIBE`, client-side caching(`CLIENT TRACKING`의 `invalidate` push를 읽는 API).
- 정렬 집합 · 스트림 등 타입이 있는 함수는 쓸 일이 생기면 더한다. 지금은 `call`과 `Value`로 된다.
