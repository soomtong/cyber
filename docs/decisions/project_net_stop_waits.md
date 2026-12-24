# net: 소켓을 기다리는 스레드를 멈출 수 있게

2026-12-07. 사용자 결정: "막히는 호출을 끊을 수 있게". CLI만 종료하는 안, 신호로 깨우는 안과 비교해 정했다.

## 문제

`accept`나 `recv` 같은 시스템 호출에 막힌 spawn 스레드가 있으면, main이 끝나도 panic해도 프로세스가 끝나지 않았다. panic
문구도 나오지 않았다. `VM.stopSpawnedThreads`는 interrupt 플래그를 세우고 `worker_pool.wait_idle()`로 기다리는데,
플래그는 명령 사이의 체크포인트에서만 보이기 때문이다. 이 동작은 docs.md "Threads that are still running ... when the
program ends are stopped."와 어긋났다. 재현은 `spawn twait(l)`(안에서 `l.accept()`) 뒤 `print('end')`다.

## 비교

- Go: 네트워크 대기는 런타임 netpoller가 goroutine을 주차해 둔 것이라, 프로세스 종료가 그냥 끝낸다.
- Rust · C: 프로세스가 끝나면 OS가 모든 스레드를 없앤다. 라이브러리로 임베딩할 때는 같은 문제가 남는다.
- Python: daemon 스레드는 종료 때 버려진다. 아닌 스레드는 종료 때 join을 기다리므로 똑같이 멈춘다.
- Zig `Io.Threaded`: 취소할 때 신호를 보내 막힌 시스템 호출을 EINTR로 깨운다.

## 결정

- `net`의 대기는 모두 `poll`(Windows `WSAPoll`)을 최대 100 ms씩 끊어 돈다(`wait_until` · `win_wait_until`,
  `wait_part_ms`). 대기 루프의 체크포인트가 interrupt를 보고 스레드를 멈춘다. 새 API는 없다. `net`은 `@` 내장을 못
  부르지만 루프 체크포인트로 충분하다.
- 모든 소켓(연결 · 리스너 · 받은 소켓 · UDP)이 non-blocking이다(`nonblocking`). 호출은 먼저 해 보고 `EAGAIN` ·
  `WSAEWOULDBLOCK`이면 끊어 기다린다. 데이터가 있으면 시스템 호출 하나로 끝난다. 두 스레드가 한 리스너에서 깨어도 놓친
  쪽이 다시 끊어 기다린다. Linux는 받은 소켓에 모드를 물려주지 않아 다시 건다.

  POSIX는 `MSG_DONTWAIT`도 준다. 처음에는 POSIX 소켓을 blocking으로 두고 `MSG_DONTWAIT`에만 기댔다. 그런데 둘째 리뷰가
  macOS `send`의 문제를 찾았다. blocking 소켓이면 그 플래그가 있어도 큰 버퍼의 자리를 기다려서, `set_timeout`도 듣지
  않고 스레드를 멈출 수도 없다.
- 시간 제한은 `SO_RCVTIMEO`가 아니라 기한(`deadline`)으로 센다. `Conn`과 `UdpSocket`이 `timeout` 필드를 가진다(`@send`가
  복사). `setsockopt`는 더 걸지 않으므로(`check_timeout`은 검사만) 시간은 핸들마다 따로다. 1000년 넘는 시간은 기한이
  없는 것으로 본다(`Duration` 넘침 panic 방지).
- Windows에서는 복제(`WSADuplicateSocket`)한 소켓에도 `FIONBIO`를 다시 건다. 복제는 모드를 잇지 않아 `sock_dup`이 다시
  건다. 이를 빠뜨리면 보낸 리스너의 `accept`가 막힌다(Windows 시험이 잡음). 처음에는 `WSAPoll` 뒤에 blocking 호출을
  했으나 리뷰가 두 문제를 짚었다. 큰 `write`에서 blocking `send`는 다 보낼 때까지 돌아오지 않고, 두 핸들이 같은 소켓을
  읽으면 경합이 난다.
- `http`는 시간 제한이 없으면 요청을 VM 스레드에서 그대로 돌려 끊을 수 없었다. 이제 요청은 늘 `Threaded` 태스크에서
  돈다. VM 스레드는 요청이 세우는 `Io.Event`를 100 ms씩 기다리며 기한과 `cl_thread_interrupted`를 본다(`watched`). 둘 중
  하나면 요청을 cancel한다.

  멈춤이면 `_fetch`가 18을 돌려주고, `http.cy`의 `fetch_raw` 루프가 다시 부르며 체크포인트에서 멈춘다(`os.cmd`의
  `CmdFail.interrupted`와 같은 꼴). 플래그가 그사이 지워졌으면(임베딩 호스트의 resume) 18 대신 `Unknown`이라 요청을 다시
  보내지 않는다.

  처음에는 시간 제한용 경주(`Io.Select`)에 감시 태스크를 붙였다. 그런데 요청마다 감시 태스크를 cancel하는 것이 Zig std의
  `connect` 버그를 더 자주 드러냈다. `EINTR` 뒤의 `EISCONN`을 프로그래머 버그로 보고 abort하는 버그다(N-4). 이제 저절로
  끝나는 요청은 아무것도 cancel하지 않는다. N-4는 감시 없는 기준선에서도 나는 기존 버그다.
- 다음은 끊지 않는다.
  - `getaddrinfo`(`resolve`, `connect` · `listen` · `udp_bind` · `send_to`의 이름 찾기)
  - Unix 소켓 `connect`(Linux 큐가 찰 때만 기다림)
  - 사용자 FFI
  - `Threaded`에 태스크를 못 띄웠을 때의 `http`
- 대가가 있다. 기다리는 스레드가 100 ms마다 깬다. 멈추기까지 최대 약 100 ms가 걸린다.
- 남은 것이 있다. 멈춘 스레드는 `@deinit` 없이 힙을 버려 소켓을 닫지 않는다. CLI에서는 프로세스 끝이 닫는다. 임베딩
  호스트가 `cl_vm_interrupt` 뒤 같은 VM으로 다시 돌리면 fd가 새고, 리스너 포트가 묶여 `AddressInUse`가 날 수 있다.
  `os`의 파일처럼 cleanup을 등록하면 풀린다.

## 곁에 풀린 것

- Windows `AF_UNIX`에서 `spawn`으로 넘긴 리스너가 받은 연결을 `@deinit`으로 닫으면, 상대 `read_all`이 EOF를 못 받고 멈출
  때가 있었다(`project_net_unix_udp.md` 끝). 같은 재현이 HEAD 11/60에서 0/60이 됐다. 실행 시간이 100 ms 넘게 튀는 경우가
  없어 "늦은 poll이 잡아 줌"은 아니다. blocking `recv`에 바로 들어가지 않고 `WSAPoll` 뒤에 부르는 것이 Windows
  `AF_UNIX`의 놓친 깨움을 피하는 것으로 보이나, 기제는 확인하지 못했다.

## 시험

`src/test/modules/net_stop_blocked.cy`는 accept, read, recv_from, 큰 write, `http.get`에 막힌 스레드를 두고 main이
끝나는 시험이다. 옛 `net`도 옛 `http`도 여기서 멈춘다. macOS, Linux(docker aarch64), Windows PC에서 `net` ·
`net_unix_udp` · `net_stop_blocked` · `http`가 통과했다.
