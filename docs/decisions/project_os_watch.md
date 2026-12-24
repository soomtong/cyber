# `os.watch`: 파일 바뀜 감시

상태: 구현(2026-12-08). API 빈틈 3순위의 둘째다(`project_std_gap_js_numpy.md`, 사용자: "ok continue"). 파일이 바뀌면
다시 빌드 · 시험 · 동기화하는 스크립트, 들어오는 파일을 처리하는 폴더 감시, 로그 감시에 쓴다.

## 비교

| | 꼴 | 재귀 | 종류 | 묶기 |
| --- | --- | --- | --- | --- |
| Node `fs.watch` | 이벤트 콜백(`'rename'` · `'change'`, 이름) | `{recursive}`(Linux는 20부터) | 둘뿐, 이름 바꿈과 생김 · 지움을 못 가름 | 없음, 같은 저장에 여러 번 |
| chokidar | 콜백(`add` · `change` · `unlink` · `addDir` · `unlinkDir`) | 기본 | 다섯 | `awaitWriteFinish` |
| Python watchdog | `Observer` + 처리기 클래스 | `recursive=True` | created · modified · deleted · moved(src, dest) | 없음 |
| Python watchfiles(Rust notify) | `for changes in watch(path):` 생성기, `set[(Change, path)]` | 기본 | added · modified · deleted | 50 ms 조용하면 내놓음, 최대 1600 ms |
| Go fsnotify | `Watcher.Events` 채널, `Op` 비트(Create · Write · Remove · Rename · Chmod) | 없음(디렉터리마다 `Add`) | 다섯, 넘침은 `ErrEventOverflow` | 없음 |
| Rust notify | 콜백 · 채널, `EventKind`(Create · Modify · Remove · Access) | `RecursiveMode` | 넷 + 세부 | `notify-debouncer-full` 따로 |
| Zig | std에 없음. 컴파일러 `--watch`(`compiler/Maker/Watch.zig`)가 inotify · FSEvents(dlopen) · `ReadDirectoryChangesW` | | | |
| Nim | std에 없음(옛 `fsmonitor` 삭제) | | | |

스크립트에서 가장 쓰기 좋은 꼴은 watchfiles다. 루프 하나로 바뀜 묶음을 받고, 편집기 저장 한 번(임시 파일 쓰기 → 이름
바꾸기)이 한 묶음이 된다. 콜백 · 채널 꼴은 `project_io_blocking_model.md` 규칙 1(동기 꼴 하나)과 맞지 않는다.

## 결정

1. `os.watch(path[, opts]) -> Error!Watcher`를 둔다. `Watcher`는 `NoCopy`이고, 사라지면 감시를 닫는다(`Trap`과 같음).
2. 기다림은 규칙 5를 따른다. 생성기 꼴(`for os.watch(p)! |changes|`)은 두지 않는다. 시간 제한과 끝내기를 섞을 수 없고,
   `while` 한 줄이 같다.
   - `wait() -> Error![]Change`: 하나 이상 올 때까지 기다린다.
   - `wait(timeout) -> Error!?[]Change`: 없으면 `none`이다.
   - `try_wait() -> Error!?[]Change`: 기다리지 않는다.
3. 바뀜은 `Change{kind ChangeKind, path str}`이고, `ChangeKind`는 `created` · `modified` · `removed` · `rescan`이다.
   - 이름 바꾸기는 옛 이름의 `removed`와 새 이름의 `created`다(watchfiles). 백엔드마다 짝 정보가 달라(inotify cookie,
     FSEvents는 짝 없음, Windows는 OLD · NEW) 고르게 줄 수 없다.
   - `rescan`은 운영체제가 바뀜을 잃었다는 뜻이다(inotify 큐 넘침, FSEvents `MustScanSubDirs`, Windows 버퍼 넘침).
     `path`를 다시 훑어야 한다. Go의 `ErrEventOverflow`를 오류 대신 바뀜 하나로 둔 것이라 감시는 계속된다.
4. `path`는 감시한 경로에 상대 경로를 이은 것이다(`os.walk` · `glob`과 같음). 감시 경로가 상대면 결과도 상대다. macOS가
   주는 실경로(`/private/var/...`)는 감시 경로 꼴로 되돌린다.
5. 바뀜은 묶어서 준다. 첫 바뀜 뒤 `debounce`(기본 50 ms) 동안 새 바뀜이 없으면 내놓고, 계속 바뀌어도 1초면
   내놓는다(watchfiles 50 · 1600 ms). 순서는 처음 바뀐 순이다. 임시 파일을 쓰고 이름을 바꿔 덮는 원자적 저장은 이름
   바꾸기라 `created`로 온다(리뷰가 확인). 같은 경로는 다음과 같이 하나로 합친다.
   - created → modified는 created
   - created → removed는 없앰
   - removed → created는 modified
   - modified → removed는 removed
6. 옵션은 `WatchOptions{recursive bool = true, debounce Duration = 50 ms}`다. 재귀가 기본인 것은 watchfiles와 chokidar를
   따랐다(다시 빌드하는 스크립트는 트리를 본다). 거르기(`.git`, `node_modules`)는 두지 않는다. 부르는 쪽이 `path`로
   거른다.
7. 파일 하나도 감시한다. 부모 디렉터리를 재귀 없이 보고 그 이름만 남긴다.
8. 백엔드:
   - Linux: inotify를 쓴다. 재귀는 디렉터리마다 watch를 건다. 새 디렉터리가 생기면 watch를 더하고 그 안을 훑어
     `created`를 낸다. watch 전에 생긴 파일을 놓치지 않기 위해서다. `max_user_watches`를 넘으면 `error.NoSpace`다.
   - macOS: FSEvents를 dlopen한다(`CoreServices`, 링크 의존 없음, Zig 컴파일러와 같음). kqueue는 파일마다 fd가 필요해
     기본 `ulimit -n` 256에 막힌다. 콜백은 전용 dispatch queue에서 돌고, 큐에 넣은 뒤 pipe에 1바이트를 써 깨운다. 종류는
     플래그와 `lstat`으로 정한다(없으면 removed, `ItemCreated`면 created, 그 밖은 modified).
   - Windows: `ReadDirectoryChangesW`를 쓴다(overlapped, `bWatchSubtree`).
   - wasm · 그 밖: `error.Unsupported`.
9. 기다림은 맥락에 따라 다르다(규칙 3 · 4). 스레드는 100 ms씩 끊어 interrupt를 본다. fiber는 fd(inotify fd, macOS
   pipe)를 `@fd_wait`와 `@timer_add` 두 future의 `@await_any`로 기다리고 그 fiber만 멈춘다. Windows의 fiber는 20 ms마다
   본다(`Trap.wait`과 같음).
10. 이름은 `os.watch`다. 시작 비용 때문에 Zig 쪽은 `os_watch.zig`에 두고, `os.cy`에는 선언과 묶기 코드만 둔다.

## 리뷰 반영 (Fable)

- 대소문자만 다른 경로로 파일을 감시하면 아무것도 오지 않았다. 이제 macOS와 Windows는 이름을 대소문자 없이 비교한다.
- 파일 감시에서는 디렉터리 자체의 `removed`를 남겨 파일의 `removed`로 낸다. macOS와 Windows는 부모가 지워지면 그것만
  준다.
- Windows에서 셋을 고쳤다.
  - 디렉터리가 사라진 뒤 `read`가 기다리지 않아 `wait`가 CPU를 다 썼다(`Sleep`으로 고침).
  - 읽기 실패를 모두 삭제로 보았다. 이제 다시 걸 수 있으면 `rescan`이다.
  - `parse`가 96 KB 스택 버퍼를 썼다. 이제 바로 `out`에 쓴다.
- Linux에서도 셋을 고쳤다.
  - 루트가 옮겨지면 watch를 모두 내린다. 전에는 옛 경로로 보고했다.
  - 실행 중 watch 한도에 닿으면 오류 대신 `rescan`을 준다.
  - `d_type` 없는 파일 시스템의 `.unknown` 항목도 디렉터리로 시도한다(`DONT_FOLLOW`).
- macOS에서는 ctime 필터를 시작 뒤 2초(monotonic)로 한정했다. 한 이벤트에 `ItemRemoved`와 `ItemCreated`가 함께 든 처음
  보는 경로는 `modified`다(교체된 파일).
- 기록 구분자를 `\n`에서 0 바이트로 바꿨다. 이름의 줄바꿈이 거짓 `rescan`을 만들었다.
- 문서에 세 가지를 적었다. 원자적 저장은 `created`로 온다(이름 바꾸기). 플랫폼마다 차이가 있다. 루트가 사라진 뒤
  `wait()`는 끝나지 않는다.
- 테스트는 기다림마다 5초 제한을 둔다(놓치면 무한 대기 대신 실패). 묶음은 300 ms로 하고, 파일 삭제와 부모 삭제를 본다.

## 비용

`use os` + `print(1)`이 8.7 → 8.9 ms가 됐다(+0.2 ms, +1.9%, M1 Max ReleaseSafe, hyperfine 40회). `glob`(+0.9 ms)처럼
모듈을 따로 뺄 만큼은 아니라고 보고 `os`에 둔다. 본문은 닿을 때만 검사되므로 늘어난 것은 선언 몫이다.

## 남은 것 · 한계

- 네트워크 파일 시스템(NFS · SMB)과 Docker 볼륨은 바뀜이 오지 않을 수 있다(모든 백엔드 공통). 폴링 백엔드는 두지 않는다.
- macOS FSEvents의 플래그는 한 경로에 한동안 쌓인다(`ItemCreated`가 뒤 이벤트에도 남음). 그래서 종류를 플래그만으로
  정하지 않는다.
  - 이 감시가 본 경로는 `modified`다.
  - 처음 보는 경로는 `ItemCreated`이고 birthtime이 감시 시작 뒤일 때만 `created`다.
  - 사라진 경로는 언제나 `removed`다. 그래서 만들고 곧 지운 파일이 `removed`로 올 수 있다(Linux · Windows는 묶음에서
    사라짐).
  - FSEvents는 스트림을 만들기 직전의 바뀜도 보내므로, ctime이 감시 시작보다 앞선 경로는 건너뛴다.
- Windows PC(2026-12-08)에서 `os_watch.cy`가 세 번 통과했다. 처음에는 재귀 없는 감시에서 `sub/deep.txt`를 쓰면
  `modified sub`가 왔다. `LAST_WRITE`는 안의 경로가 생기고 없어지는 디렉터리도 알리기 때문이다. 그래서 Linux와 macOS처럼
  디렉터리의 `modified`는 버린다(`GetFileAttributesW`로 디렉터리인지 본다). 대가로 Windows는 디렉터리 자체의 속성 바뀜을
  알리지 않는다.
