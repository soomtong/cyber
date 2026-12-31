# 벡터 `[N]T` · `[..N]T`를 spawn으로 보내기 (2026-12-31)

상태: 구현됨(2026-12-31). 관련 결정 `project_spawn_result_ownership.md`(`@sendable` 규칙), `project_box_send.md`(박스
전송과 memo), `project_send_verify.md`(사용자 `@send` 검사).

## 배경

`spawn`의 인자와 결과는 `@send`로 받는 스레드의 힙에 복사된다. 벡터는 참조가 없을 때만 바이트로 보낼 수 있었고,
`[3]str` · `[2]^Node` · `[..4]Found`처럼 참조를 담은 벡터는 'Expected sendable' 컴파일 오류였다. docs.md는 이것을
Planned로 두고 슬라이스나 `Array`로 바꾸라고 안내했다. 고정 크기 표(글자별 개수, 좌표 묶음)를 스레드로 넘길 때만
타입을 바꿔야 하는 마찰이다.

## 다른 언어

| 언어 | 규칙 |
| --- | --- |
| Rust | `[T; N]`은 `T: Send`이면 `Send`. 이동이라 복사 비용 없음 |
| Zig | 배열은 값. 스레드에 넘길 때 바이트 복사 |
| Nim | `array[N, T]`는 값. `isolate`/채널 전송 때 원소별 deep copy |
| Python | 프로세스 간에는 pickle로 원소별 복사 |

Cyber는 격리 힙이라 Nim처럼 원소별 복사가 맞다. 벡터는 원소를 제자리에 담으므로 버퍼 공유 문제가 없다.

## 결정

1. `@send_visit`: 참조를 담은 `.vector`와 `.partial_vector`는 원소 타입이 결정한다. 원소가 보낼 수 있으면 벡터도
   보낼 수 있다. 참조가 없는 벡터는 전처럼 바이트로 보낸다.
2. `@send`: 원소마다 `@send`를 불러 새 벡터의 자리에 채운다. 부분 벡터는 길이까지만 보내고, `@copy`처럼 원소를 채울
   때마다 길이를 늘린다. 레코드 · choice와 같이 `@check_sendable(T)`을 다시 부른다. 사용자 `@send`가 `dst.send`로
   벡터를 보낼 때는 `spawn`의 검사를 거치지 않기 때문이다.
3. 박스 공유, 사용자 `@send` 검사(N-301, N-303)는 원소의 `@send`가 그대로 맡는다. `@send_verify`는 벡터를 이미
   원소별로 훑고 있었다.
4. 오류 문구 'Expected sendable: ...'의 보낼 수 있는 목록에 vectors를 더한다.

## 구현에서 나온 것

- `[0]str`을 인자로 넘기면 `@thread_entry`의 `@copy`가 크기 0인 벡터를 `@bitCast`해 코드 생성기가 'Internal error:
  the code generator does not cover `bitcast` of `Vector`'로 멈췄다. MIR은 크기 0인 값을 다루지 않는다
  (`mir_lower.isValue`). `@copy`의 벡터 갈래에서 길이 0이면 `undef`를 돌려준다. 전송 전에는 원소에 참조가 있는 크기
  0 벡터를 제네릭 `@call`로 복사할 길이 없어 드러나지 않았다.

## 비용

원소 수만큼 `@send`를 부른다. `Array`와 같은 차수이고, 버퍼 할당이 없다.
