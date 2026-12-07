# net: 소켓을 기다리는 스레드를 멈출 수 있게

2026-12-07. 사용자 결정: "막히는 호출을 끊을 수 있게"(CLI만 종료하는 안, 신호로 깨우는 안과 비교).

## 문제

`accept` · `recv` 같은 시스템 호출에 막힌 spawn 스레드가 있으면, main이 끝나도 panic해도 프로세스가 끝나지 않았다(panic 문구도
나오지 않음). `VM.stopSpawnedThreads`는 interrupt 플래그를 세우고 `worker_pool.wait_idle()`로 기다리는데, 플래그는 명령 사이의
체크포인트에서만 보인다. docs.md "Threads that are still running ... when the program ends are stopped."와 어긋났다. 재현은
`spawn twait(l)`(안에서 `l.accept()`) 뒤 `print('end')`.

## 비교

- Go: 네트워크 대기는 런타임 netpoller의 goroutine 주차라 프로세스 종료가 그냥 끝낸다.
- Rust · C: 프로세스가 끝나면 OS가 모든 스레드를 없앤다. 라이브러리로 임베딩할 때 같은 문제가 남는다.
- Python: daemon 스레드는 종료 때 버려지고, 아닌 스레드는 join을 기다린다(같은 멈춤).
- Zig `Io.Threaded`: 취소할 때 신호를 보내 막힌 시스템 호출을 EINTR로 깨운다.

## 결정

- `net`의 대기는 모두 `poll`(Windows `WSAPoll`)을 최대 100 ms씩 끊어 돈다(`wait_until` · `win_wait_until`, `wait_part_ms`). 대기
  루프의 체크포인트가 interrupt를 보고 스레드를 멈춘다. 새 API는 없다(`net`은 `@` 내장을 못 부르지만 루프 체크포인트로 충분).
- POSIX: `recv` · `send` · `recvfrom` · `sendto`는 `MSG_DONTWAIT`로 먼저 하고 `EAGAIN`이면 기다린다(데이터가 있으면 시스템
  호출 하나). 리스너는 non-blocking이라 `accept`가 `EAGAIN`이면 기다린다. 두 스레드가 한 리스너에서 깨어도 놓친 쪽이 다시
  끊어 기다린다. macOS는 받은 소켓에 non-blocking이 따라와 풀어 준다.
- 시간 제한은 `SO_RCVTIMEO`가 아니라 기한(`deadline`)으로 센다. `Conn` · `UdpSocket`이 `timeout` 필드를 가진다(`@send`가 복사).
  `setsockopt`도 전처럼 걸어 둔다(Windows의 `send`).
- Windows: `recv` · `send` · `recvfrom` · `sendto` 앞에 `WSAPoll`로 끊어 기다리고, 호출 자체는 blocking이다. 리스너는
  `FIONBIO`, 받은 소켓은 다시 blocking. `WSADuplicateSocket`으로 만든 소켓(`Listener.@send`)은 모드를 잇지 않아 다시 건다(빠뜨리면
  보낸 리스너의 `accept`가 막힌다, Windows 시험이 잡음).
- 끊지 않는 것: `getaddrinfo`(`resolve`, `connect`의 이름 찾기), Unix 소켓 `connect`(Linux 큐가 찰 때만 기다림), 사용자 FFI.
- 대가: 기다리는 스레드가 100 ms마다 깬다. 멈추기까지 최대 약 100 ms.

## 곁에 풀린 것

- Windows `AF_UNIX`에서 `spawn`으로 넘긴 리스너가 받은 연결을 `@deinit`으로 닫으면 상대 `read_all`이 EOF를 못 받고 멈추던 것
  (`project_net_unix_udp.md` 끝): 같은 재현이 HEAD 11/60 → 0/60. 실행 시간에 100 ms 넘게 튀는 경우가 없어 "늦은 poll이 잡아 줌"은
  아니다. blocking `recv`에 바로 들어가지 않고 `WSAPoll` 뒤에 부르는 것이 Windows `AF_UNIX`의 놓친 깨움을 피하는 것으로 보이나
  기제는 확인하지 못했다.

## 시험

`src/test/modules/net_stop_blocked.cy`(accept · read · recv_from에 막힌 스레드를 두고 main이 끝남, 옛 코드는 멈춤). macOS,
Linux(docker aarch64), Windows PC에서 `net` · `net_unix_udp` · `net_stop_blocked` · `http` 통과.
