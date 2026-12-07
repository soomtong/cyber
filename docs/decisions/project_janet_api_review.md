# Janet API에서 참고할 모듈 · 기능 (검토)

상태: 검토. 2026-12-07 사용자: "Janet lang api 에서 참조할만한 모듈이나 언어 기능이 있는지 검토". 검토 뒤 사용자:
"검토 표시로 둡시다. 아직 구현할 필요는 없겠어요." 구현 전. 각 항목은 착수할 때 새 표준 모듈 규칙대로 Rust · Zig · Nim ·
Python을 비교한다.

## 범위와 자료

- 기준은 Janet 1.43.0 API 색인(https://janet-lang.org/api/index.html)과 모듈 페이지 os · ev · file · string · peg.
  array · buffer · table · net · filewatch와 언어 기능(dyn · marshal · defer 등)은 색인의 이름과 기존 지식으로 판단했다.
- Cyber 쪽은 2026-12-07 master(`1c1b1506`)의 `src/std/*.cy` · `src/builtins/core.cy`와 결정 문서.
- 사용자가 Cyber 전에 쓰던 언어라 비교 기준이 된다. PEG는 이미 Janet을 기준으로 비교했다(`project_std_peg.md`).

## 이미 대응되는 것

| Janet | Cyber |
| --- | --- |
| `peg/*` | `std/peg`. 함수 캡처 `cmt`는 의도적으로 뺐다(`project_std_peg.md` 5) |
| `os/execute` · `os/spawn` 일부 | `os.cmd`: `pipe` · `stdout_file` · `stderr_to_stdout` · `timeout_ms` · `run`(실패를 오류로, Janet `x` 플래그) |
| `ev/with-deadline` · `ev/deadline` | `scope`의 `s.timeout` · `s.cancel_after`, `time.await_timeout` |
| `ev/gather` · `ev/go-gather` | `Future.await_all`, `scope` + `s.start` |
| `os/sigaction` · `os/proc-kill` · `os/getpid` | `os.trap` · `os.send_signal` · `Process.kill` · `os.pid` |
| `os/cryptorand` | `random.secure_bytes` |
| `os/which` · `os/realpath` · `os/touch` · `os/chmod` | `os.resolve_exe_path` · `os.resolve_path` · `os.set_file_mtime` · `os.set_file_mode` |
| `os/isatty` · `os/cpu-count` | `File.is_terminal` · `os.num_cpus` |
| `os/date` · `os/strftime` · `os/mktime` | `std/time` |
| `buffer/push-uint32` 류 | `std/binary` |
| `ffi/*` | `#c.bind_lib` |
| `string/trim` 문자 집합 | `str.trim(delims)` |

## 참고 후보 (추천 순)

1. 실행 중인 프로세스와의 양방향 파이프 (`os/spawn`의 `:in :pipe` · `:err :pipe`).
   지금 `Process`는 `read_line` · `lines` · `read_all` · `wait` · `wait_code` · `pid` · `kill`뿐이다. stdin은 시작 전에
   문자열 · 파일로만 주고, 실행 중 쓰기(`write` · `close_stdin`)와 stderr 따로 읽기가 없다. 대화형 도구(REPL · LSP 서버 ·
   `ssh`) 구동과 tars-agent의 도구 실행에 필요하다. Janet은 "파이프를 비우지 않으면 교착"을 `ev`로 푼다. Cyber는 fiber
   대기 지점과 묶는 설계가 먼저다.
2. `os/posix-exec`: 현재 프로세스를 다른 프로그램으로 바꾼다. 셸의 `exec "$@"` 이디엄(래퍼 스크립트). POSIX는 비용이 작다.
   Windows는 실행 · 대기 · 종료 코드 전달로 흉내 내거나 오류.
3. `file/temp`: 임시 파일. 지금은 `os.make_temp_dir`뿐이다. `mktemp` · Python `tempfile` 대체로 이름 있는 임시 파일
   (`make_temp_file`)을 둔다. 닫으면 지우는 꼴은 `@deinit`과 맞는다.
4. `filewatch/*`: 파일 변경 감시(바뀌면 다시 빌드 · 동기화). 플랫폼별 구현(inotify · kqueue/FSEvents ·
   ReadDirectoryChangesW)이라 비용이 크다.
5. `with-dyns [:out buf]`: 출력 가로채기. 동적 바인딩 전체는 과하다. `print`를 버퍼로 돌리는 좁은 기능만 테스트 · 임베딩
   용도로 본다. 비슷한 기존 기능이 있는지는 확인하지 않았다.
6. 작은 보조: `os/clock :cputime`(CPU 시간), `os/umask`, `os/perm-string`(`ls -l` 꼴 권한), `file/lines`(일반 파일 줄
   반복자. 지금은 `os.stdin_lines` · `Process.lines`. `io.Scanner`로 되는지 확인 필요).
7. `net/server` · `net/accept-loop`: listen · accept · spawn 보일러플레이트 축소. 우선순위 낮음.
8. `string/format`의 `%m` · `%q`: 깊이 제한 pretty print. `project_print_string.md`와 대조가 필요하다.

1 · 2가 "Shell · Python 대체"(`project_direction.md`)에 가장 직접 닿고 지금 비어 있다.

## 가져오지 않는 것

- `ev/chan` · `ev/select` · `ev/lock` · `ev/thread-chan`: `project_planned_features.md`에서 스레드 사이 공유 메모리 · 채널을 뺐다.
- `defer` · `with`: 같은 문서에서 뺐다. `@deinit`과 `scope` 블록.
- `table/weak` 류: weak reference를 뺐다.
- `marshal` · `make-image`: 정적 타입 VM에 맞지 않는다. 직렬화는 `json` · `toon`.
- PEG 함수 캡처(`cmt`, 함수 `replace`): `project_std_peg.md` 5에서 뺐다.
- table 프로토타입, `parser`, `debug/*`: 언어 모델이 다르다.
- `bundle/*`(jpm): 모듈이 아니라 배포 방식의 결정이라 이 검토의 범위 밖.
