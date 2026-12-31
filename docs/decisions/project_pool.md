# `pool` 모듈: 세 클라이언트 풀의 공통 관리 (2026-12-31)

## 배경

`redis`(먼저), `postgres`, `mysql`의 풀은 같은 코드를 세 벌 가졌다: 연결 수 세기, 유휴 연결 목록과 `idle_timeout`,
기다리는 fiber의 대기열(`Waiters` · `Turn` · `promised`), 만드는 중인 연결을 세는 `Slot`, `get`의 대기 루프, `close`,
`stats`, 스레드로 보낼 때 빈 풀. 다른 것은 연결 만들기, 반납 때 깨끗한지 검사, 닫기뿐이다. `project_mysql.md` 5단계에서
"세 모듈의 꼴을 본 뒤 정한다"고 미뤘고, 사용자 지시("Start the shared pool module next")로 뺐다.

## 비교

| | 꼴 | 모듈이 주는 것 |
| --- | --- | --- |
| Rust `deadpool` · `bb8` · `r2d2` | `Pool<M: Manager>`, `Manager::create` · `recycle`(`is_valid` · `has_broken`) | 빌린 값이 Drop에서 돌아감 |
| Go `database/sql` | 드라이버 밖의 내부 풀(공개 아님), `driver.Validator` · `SessionResetter` | `SetMaxOpenConns` · `SetConnMaxLifetime` · `SetConnMaxIdleTime` |
| Go `jackc/puddle`(pgx) | `Pool[T]`, constructor · destructor 함수, `Acquire` → `Resource`(`Release` · `Destroy`) | 대기열, 수명은 호출자 |
| Node `generic-pool` | factory `create` · `destroy` · `validate` | 대기열 우선순위, 유휴 제거 |
| Python | 표준 없음. SQLAlchemy `QueuePool`, asyncpg `Pool`(드라이버 안) | — |
| Zig · Nim | 표준 없음 | — |

공통점: 풀은 연결이 무엇인지 모르고, 만들기 · 버리기 · 검사를 바깥에서 받는다. 수명(`max_lifetime`)과 유휴 시간은 풀이
안다.

## 결정

- 공개 std 모듈 `pool`. Cyber에는 std 안에서만 보이는 모듈이 없어 공통 코드는 공개 모듈이 된다. 대상은 "연결을 빌려주는
  모듈"이라고 문서에 적는다(puddle과 같은 자리). 사용자 코드가 자기 연결(SMTP 등)에 써도 된다.
- 제네릭 `Core[T]`(T는 `^Wire` 같은 연결 핸들)와 자유 함수 `get` · `give_back` · `forget` · `close` · `stats` ·
  `too_old`, 그리고 `Slot[T]`. 연결 닫기는 템플릿이 부르는 메서드 `drop_connection()` 하나로 받는다(함수 값을 저장하지
  않으므로 `@send`와 클로저 캡처 문제가 없다). 만들기는 함수 값으로 받지 않고 `get`이 `none`을 돌려주면 호출자가
  만든다: 모듈마다 실패 까닭(`ServerError` · `why`)을 다루는 꼴이 달라서다.
- 깨끗한지는 호출자가 판단해 `give_back(core, conn, born, clean)`에 넘긴다. 닫힌 풀 · 가득 참 · 수명 초과는 풀이 본다.
- `close`는 유휴 연결을 돌려주고 닫기는 호출자가 한다: PG는 Terminate를 보내는 정중한 닫기를 쓴다.
- `pool.Error`는 `Closed` · `Exhausted`. 각 모듈의 오류 집합이 같은 이름을 가져 `!`로 그대로 넘어간다.
- `postgres` · `mysql`의 `PoolOptions` · `PoolStats`는 별칭(`= pools.Options`)으로 이름을 지켰다. `redis.PoolOptions`는
  `client` 필드가 있어 제 타입으로 두고, 이번에 `max_lifetime`을 더했다(Wire에 `born`).
- 모듈 안에서는 `use pools 'pool'`로 부른다: 세 모듈 모두 `fn pool(...)`을 가진다.
- `#[runs_script]`를 쓰려고 `src/std/pool.zig`로 표준 모듈 표시를 했다.

## Fable 리뷰

- 보낸 `Core`가 비지 않았다(문서와 다름): `Waiters`에만 `@send`가 있었다. `Core`에 `@send`(같은 옵션의 빈 것)를 두고
  시험을 더했다. 세 std 모듈은 보낼 때 새 `Core`를 만들어 영향이 없었다. 자동 보안 리뷰도 같은 것을 짚었다.
- redis 재연결 때 `born`을 새로 잡는다. `Stats.waiting`(기다리는 fiber 수)을 더했다. `forget`은 `Slot`만 쓰므로 감췄다.
- 고치지 않음: `get`이 `none`을 돌려주면 바로 `Slot`을 만들어야 하는 약속을 타입으로 강제하는 안(선택 타입
  `idle(T)` · `make(Slot[T])`). 세 모듈은 지키고 있고, 지금은 문서로 둔다. `size` 검사와 두 번 반납은 문서에 적었다.

## 확인

- 기존 시험이 그대로 돈다: `postgres_tx.cy`(공유 · 반납 · `Exhausted` · 스레드로 보내기 · 수명 · 취소된 fiber),
  `mysql_tx.cy`, `redis_client.cy`.
- `src/test/modules/pool.cy`: 가짜 연결로 재사용 순서, 불결한 연결 버리기, 실패한 만들기, fiber 밖 `Exhausted`,
  수명 · 유휴 초과, 먼저 온 순서, 기다리다 `Exhausted`, 닫을 때 기다리던 fiber의 `Closed`, `close`가 돌려주는 유휴 연결.
- 세 모듈에서 472줄이 빠지고 86줄이 들었다(`pool.cy`는 약 230줄).
