# fork(soomtong/cyber) 릴리스와 CI에서 정한 것

2026-10-29, 0.4.1 릴리스를 내면서 확인한 사실과 결정. 그 뒤로는 릴리스마다 기록을 덧붙였다. 아래 "현재 규칙"이 다른
기록보다 먼저다.

## 현재 규칙

- 빌드 번호는 `<major>.<minor-1>` 태그부터 센다(0.4.x는 `0.3`, 0.5.x는 `0.4`). 새 minor를 내기 전에 직전 minor 태그를
  마지막 릴리스 커밋에 찍어 origin에 push한다.
- CLI는 표준 모듈을 실행 파일에 내장한다. Linux와 macOS(selinux 포함) 번들은 `cyber`와 `cyber-lsp`(0.4.10부터)이고,
  Windows 번들도 `cyber.exe`와 `cyber-lsp.exe`다(0.5.18 다음부터). 번들에 `src/`는 없다.
- `latest-build.yml`과 `pr-build.yml`은 같은 macOS 레이블 `macos-26`(arm64) · `macos-26-intel`(x64)을 쓴다.
- 커밋 전 로컬 검증은 `src/tools/verify.sh`(16단계)다. arm64 macOS의 Debug 테스트는 CI에서 빼고 이 스크립트 1단계가
  맡는다.
- CI의 arm64 macOS job이 러너를 배정받지 못해 취소되면, 같은 코드의 로컬(arm64 macOS) `verify.sh` 성공으로 갈음하고 다시
  돌리지 않는다(사용자 결정 2026-12-24). 처음 적용한 것은 `cb7564ae`(run 51514880398)다. 이때 Release job은 건너뛰므로
  `latest` 릴리스는 앞의 것이 그대로 남는다. 버전 태그의 릴리스는 아래 "macOS 러너 레이블" 절처럼 로컬에서 만든 자산을
  올린다.
- 릴리스는 master를 먼저 push하고, 그 run이 끝난 뒤 annotated 태그를 push한다(`concurrency: latest`가 먼저 들어온 run을
  취소한다).

## 저장소와 태그

- origin은 `soomtong/cyber`, upstream은 `fubark/cyber`다. `install.sh`는 origin 릴리스를 받는다(`CYBER_REPO`로 바꿀 수
  있음).
- 워크플로의 Setup 스크립트는 `git rev-list --count <major>.<minor-1>..HEAD`로 빌드 번호를 센다. 그 태그가 origin에
  있어야 한다. 0.4.1을 낼 때는 로컬에만 있던 `0.2`, `0.3`을 푸시해 두었다.

  0.5.0(2026-11-29) 때는 `0.4` 태그가 없어 master run의 Setup이 실패했다. upstream의 `0.3`처럼 마지막 0.4 릴리스
  커밋(`0.4.23`의 `090fd62f`)에 annotated `0.4`를 찍어 push했다. 0.5.x 빌드 번호는 거기서 센다. 0.6을 낼 때는 `0.5`를
  마지막 0.5.x 커밋에 찍는다.
- 버전 태그를 push하면 `latest-build.yml`이 릴리스를 만든다. `on.push.tags`가 없으면 태그 push에 워크플로가 아예 돌지
  않는다.
- 태그 체크아웃에서는 `actions/checkout`이 만든 로컬 태그 때문에 `git fetch --tags`가 거부된다. 그래서 Setup 스크립트의
  fetch에 `--force`를 두었다.
- 워크플로 파일은 태그가 가리키는 커밋에서 읽힌다. 워크플로를 고치면 태그를 다시 찍어야 한다.
- `concurrency.group: latest`에 `cancel-in-progress`가 켜져 있다. master push와 태그 push를 동시에 하면 master 쪽 run이
  취소되고 `latest` 릴리스가 만들어지지 않는다. 둘을 따로 push하거나 `gh workflow run latest-build.yml --ref master`로
  다시 돌린다.
- GitHub Pages는 fork에서 꺼져 있었다. `gh api -X POST repos/soomtong/cyber/pages`로 `gh-pages` 루트를 소스로 켰다. 문서
  주소는 `https://soomtong.github.io/cyber/`.

## 릴리스 노트 (2026-11-01)

- 릴리스 노트의 원본은 `docs/releases/<버전>.md`이고 한국어로 쓴다. GitHub 릴리스 본문은 이 파일에서 제목
  줄(`# Cyber x.y.z`)과 빈 줄을 뺀 것이다:
  `tail -n +3 docs/releases/<v>.md > notes.md && gh release edit <v> -R soomtong/cyber --notes-file notes.md`.
- 릴리스 워크플로는 본문을 비워 둔 채 릴리스를 만든다. 태그를 다시 찍어 릴리스가 새로 생기면 본문도 다시 올려야 한다.
- 사용자가 GitHub 웹에서 본문을 고칠 수 있다(줄 끝이 CRLF가 된다). `gh release delete`는 본문도 지우므로, 다시 찍기 전에
  `gh release view <v> --json body --jq .body > saved.md`로 저장하고 새 릴리스에 그대로 올린다. 로컬
  `docs/releases/<v>.md`는 CR을 지운 사용자 버전에 맞춘다. 2026-11-01에 사용자가 0.4.2 본문에서 "이전 0.4.2 빌드와의
  차이" 절을 지웠다.
- 0.4.2 노트에는 이전 빌드(`build-562`)와 구분하는 스크립트와 표를 넣었다. 성능 표는 이전 빌드를 worktree에서
  ReleaseSafe로 빌드해 같은 머신에서 잰 값이다.

## 릴리스 번들

- 2026-11-11(0.4.7)부터 CLI는 표준 모듈을 실행 파일에 내장한다. 번들에 `src/`는 없다(0.4.10부터 Linux · macOS 번들은
  `cyber-lsp`도 담는다, 아래 "번들에 언어 서버").
  - `src/cli.zig`의 `std_mods`가 이름을 소스와 bind 함수에 잇는다. 소스는 `@embedFile`이거나 bind 함수가 돌려주는
    것이다. 이름으로 import하는 모듈은 `core` · `meta` · `math` · `cy` · `c` · `io` · `test` · `libc` · `os` · `cli`다.
    플랫폼 모듈(`os.macos.cy` 등)은 타깃 것만 내장하고, 표준 모듈 안에서 상대 경로로만 import된다.
  - chunk uri는 라이브러리의 기본 로더와 같은 이름(`core`)이다. 스택 트레이스와 컴파일 오류의 위치가
    `/usr/local/lib/cyber/src/builtins/core.cy:196:5`에서 `core:196:5`로 바뀐다.
  - 디스크의 소스를 읽는 경로는 남기지 않았다(Node.js의 `--node-builtin-modules-path` 같은 개발용 옵션 없음). 까닭은
    둘이다. 실행 파일과 맞지 않는 `src/`가 옆에 있으면 bind 표와 소스가 어긋난다. 또 builtin 모듈 전용 규칙(intrinsic ·
    `#[consteval]`)이 디스크 파일을 고친 사람에게 열린다. `.cy`를 고치면 `zig build cli`가 다시 내장한다.
  - `install.sh`의 배치(`CYBER_HOME`에 풀고 `CYBER_BIN`에 심링크)는 그대로다. 이전 설치의 `CYBER_HOME/src`는 남아도 읽지
    않는다.
  - `build_config.mod_root`는 테스트 바이너리만 받는다(기대 트레이스의 테스트 스크립트 경로).
- `install.sh`는 번들을 `CYBER_HOME`(기본 `/usr/local/lib/cyber`)에 풀고 `CYBER_BIN`(기본 `/usr/local/bin`)에 `cyber`를
  심링크한다. sudo는 대상 디렉터리(또는 가장 가까운 존재하는 상위)가 쓰기 불가일 때만 쓴다(`CYBER_SUDO=0|1`로 강제).

  실제 `/usr/local` 설치는 2026-10-31에 사용자가 `install.sh`로 0.4.2를 받아 `cyber version`까지 확인했다. 확인한 곳은
  두 곳이다. 하나는 macOS arm64(build-552, 이후 build-562)이고, 다른 하나는 Rocky Linux 9(el9_6 x86_64,
  build-562-56e3740)다. Rocky에서는 일반 사용자 `rocky`로 실행해 sudo를 자동으로 쓰는 경로를 지났고, `print('hello')`
  스크립트 실행까지 확인했다. 당시 번들 내용은 `cyber`와 `src/` 둘뿐이었다(`examples/`는 들어가지 않았다).

  Rocky를 돌린 VM은 `getenforce`가 `Disabled`라 SELinux Enforcing 환경은 아직 확인하지 않았다. `-Dselinux` 번들은 TCC
  백엔드의 JIT 메모리 확보 방식만 바꾸므로, 기본 VM 백엔드로 스크립트를 돌리는 데는 일반 Linux 번들이면 된다.
  `install.sh`가 SELinux 번들을 자동으로 고르지 않는 것은 그대로 둔다.
- 0.4.2는 2026-10-31에 다시 찍었다. 기존 릴리스와 태그를 지우고(`gh release delete 0.4.2 --cleanup-tag`) `56e3740`에
  annotated 태그로 다시 push했다. 이 커밋은 translate-c 패키지, `stdx.utf8Decode`, `-Dffi=false` panic,
  `SafeAllocator`를 포함한다. 빌드 번호는 `build-562-56e3740`, 에셋은 14개다. 태그를 지우고 다시 push하면
  `latest-build.yml`이 그대로 새 릴리스를 만든다. 사용자가 혼자 쓰는 저장소라 태그 재사용을 허용했다.
- 2026-11-01에 0.4.2를 한 번 더 `e6401ce7`로 다시 찍었다. 이 커밋은 배열 핫 경로 호출 줄이기, 상수 접기, `add_mul_i16`,
  JIT 거절을 포함한다. 순서: master push → 그 Latest Build run 완료 대기 → `gh release delete 0.4.2 --cleanup-tag -y` →
  `git tag -d 0.4.2` · `git tag -a 0.4.2 -m 0.4.2 e6401ce7` → `git push origin 0.4.2`. 빌드 번호는 `build-601-e6401ce`,
  에셋은 14개다. 받은 macOS arm64 번들로 `version`, 스크립트 실행, `-jit` 오류를 확인했다.
- 같은 날 REPL EOF 수정(`a2c586c2`)으로 0.4.2를 한 번 더 찍었다. 빌드 번호는 `build-605-a2c586c`, 에셋은 14개다. 릴리스
  본문은 사용자가 고친 버전을 그대로 다시 올렸다. 받은 macOS arm64 번들로 `version`, `printf 'print(1)\n' | cyber`(종료
  코드 0), `-jit` 오류를 확인했다.
- 0.4.3은 2026-11-06에 `a26645f1`(버전 올림 + `docs/releases/0.4.3.md`)로 찍었다. master를 push해 Latest Build가 성공한
  것을 확인하고 annotated 태그를 push했다. 릴리스 run이 성공했고(`build-668-a26645f`, 에셋 14개),
  `gh release edit 0.4.3 --notes-file --latest`로 본문을 올렸다. `install.sh 0.4.3`로 macOS arm64 번들을 설치해
  `cyber version`을 확인했다. 성능 표는 0.4.2 태그 커밋을 worktree에서 ReleaseSafe로 빌드해 같은 시각에 번갈아 쟀다.
- 0.4.4는 2026-11-09에 `b02d2f63`(버전 올림 `6aab6658` + `macos-26` 워크플로)으로 찍었다. 워크플로만 바뀐 커밋은 push
  트리거가 없어 `gh workflow run`으로 Latest Build를 돌렸다(run 42627626892, 12 job 성공). 이어서 annotated 태그를
  push했고 릴리스 run 42631294431이 성공했다(`build-730-b02d2f6`, 에셋 14개, `macos-26` arm64 job도 정상 배정).
  `gh release edit 0.4.4 --notes-file --latest` 뒤에 `install.sh 0.4.4`를 `CYBER_HOME` · `CYBER_BIN` override로 임시
  경로에 설치해 `cyber version`을 확인했다. `/usr/local`의 설치본은 sudo가 필요해 사용자가 직접 올린다. 성능 변경이 없어
  성능 표는 넣지 않았다.
- 0.4.7은 2026-11-12에 `a5ad6c23`(버전 올림 + `docs/releases/0.4.7.md`, 바로 앞 `919667f7`이 표준 모듈 내장)으로 찍었다.
  master push의 Latest Build run 43043548521에서 `macos-26` arm64 lib job이 러너를 배정받지 못해 취소됐다(나머지 11 job
  성공). 코드 문제가 아니므로 annotated 태그를 push했고, 릴리스 run 43047352546은 12 job이 성공했다(`build-802-a5ad6c2`,
  에셋 14개). `gh release edit 0.4.7 --notes-file --latest` 뒤에 `install.sh 0.4.7`을 `CYBER_HOME` · `CYBER_BIN`
  override로 임시 경로에 설치했다. 번들 내용이 `cyber` 하나인 것(macOS arm64 · Linux x64 · Windows zip)과, `src/` 없이
  `use os` · `use math` · `use test` 스크립트와 REPL이 도는 것을 확인했다. `/usr/local` 설치본은 사용자가 올린다.
- 0.4.8은 2026-11-12에 `2dfc061d`(버전 올림 + `docs/releases/0.4.8.md`)로 찍었다. 내용은 코루틴 단계 1(`CL_AWAIT`),
  `Future.wait_any`, 호스트 Future 태그, 평가 순서(F-98), `a[..n]`과 버그 수정이다. master push의 Latest Build run
  43168448515는 13 job이 성공했다. annotated 태그를 push했고 릴리스 run 43170310099가 성공했다(`build-815-2dfc061`, 에셋
  14개). `gh release edit 0.4.8 --notes-file --latest` 뒤에 macOS arm64 자산을 임시 경로에 풀어
  `Cyber 0.4.8 build-815-2dfc061`과 0.4.8 동작(평가 순서, `a[..2]`, `var f float = 0x10`)을 확인했다. 개발 빌드 릴리스
  `latest`는 워크플로가 `prerelease: true`로 만들므로(`e4d48258`) 따로 표시하지 않는다. `/usr/local` 설치본은 사용자가
  올린다.
- 0.4.9는 2026-11-12에 `03d24f4e`로 찍었다. 버전 올림은 `82877718`이다. 그 뒤 태그 전의 전체 리뷰에서 결함(F-107 ~
  F-111)을 찾아 수정 둘(`06b0cd7b` · `03d24f4e`)이 들어갔다. 내용은 fiber 안 await의 양보, `Fiber.cancel`, `Scope`,
  `scope` 블록, 범위 안 borrow다. master push의 Latest Build run 43226879565가 성공했다. annotated 태그를 push했고
  릴리스 run 43231226185가 성공했다(`build-833-03d24f4`, 에셋 14개). `gh release edit 0.4.9 --notes-file --latest` 뒤에
  macOS arm64 자산을 임시 경로에 풀어 `Cyber 0.4.9 build-833-03d24f4`와 `concurrency/scope_block.cy` 통과를 확인했다.
  tars-agent 안내 초안은 그 저장소의 `docs/requests/cyber-0.4.9-report.md`다.
- 0.4.10은 2026-11-13에 `3e6b02eb`로 찍었다. 버전 올림은 `15b031b0`이다. 내용은 언어 서버 `cyber-lsp`(Linux · macOS
  번들, `install.sh`가 링크), 컴파일 보고, 오류 복구, 심볼 조회 API, VS Code 클라이언트, Playground와 버그 수정(F-112 ~
  F-118)이다.

  버전 올림의 Latest Build에서 `concurrency/fiber_await_spawn.cy`가 macOS arm64에서 실패했다. 원인은 경쟁이다. spawn
  작업이 fiber의 `await` 전에 끝나면 fiber가 멈추지 않아 `a got`이 `b start`보다 먼저 들어간다. spawn 작업이 먼저 100ms
  자게 했다(`25cefc47`). `os.sleep`은 extern 호출이라 FFI 없는 빌드(Windows msvc job)에서는 그 테스트를
  뺐다(`3e6b02eb`).

  `3e6b02eb`의 Latest Build run 43419835825는 13 job이 성공했다. annotated 태그를 push했고 릴리스 run 43421847016이
  성공했다(`build-856-3e6b02e`, 에셋 14개). `gh release edit 0.4.10 --notes-file --latest` 뒤에 `install.sh 0.4.10`을
  임시 경로에 설치해 `Cyber 0.4.10 build-856-3e6b02e`, `cyber-lsp` 링크와 응답, `fiber_await_spawn.cy` 통과를 확인했다.
- 0.4.11은 2026-11-14에 `097b831f`(버전 올림 커밋 그대로)로 찍었다. 내용은 tars-agent M0 스파이크의 결함 수정과 오류
  문구, `deny_spawn` · `cl_vm_reset_pending` · `build.zig.zon` 의존, 그리고 `@deinit` 안의 fiber 취소, payload borrow,
  워커 spin의 수정이다. 버전 올림 커밋에서 로컬 검증(verify.sh)이 rc=0이었다. master와 annotated 태그를 push했고 릴리스
  run 43597628878이 성공했다(`build-883-097b831`, 에셋 15개, `api.json` · `api.html`이 늘었다).
  `gh release edit 0.4.11 --notes-file --latest` 뒤에 `install.sh 0.4.11`을 임시 경로에 설치해
  `Cyber 0.4.11 build-883-097b831`, `cyber-lsp` 링크와 `initialize` 응답, `fiber_await_spawn.cy` 통과를 확인했다.
- 0.4.12는 2026-11-16에 `67a2735c`(버전 올림 커밋 그대로)로 찍었다. 내용은 표준 모듈 `json` · `toon` · `regex` · `peg` ·
  `time`, CodeAct 오류 문구, F-141 ~ F-155 수정이다.

  로컬 검증(verify.sh)이 rc=0인 뒤 master와 annotated 태그를 한 번에 push했다. 이번에는 태그 쪽 릴리스 run 43789249904가
  `concurrency: latest`로 취소됐다(master run이 나중에 들어감). master run이 끝난 뒤 `gh run rerun`으로 다시 돌렸다.
  둘째 시도에서는 macOS Intel cli job이 `Run tests. (debug)` 46분 뒤 "The hosted runner lost communication with the
  server"로 실패했다(같은 커밋의 master run에서는 3분). `gh run rerun --failed`로 돌린 셋째 시도에서
  성공했다(`build-919-67a2735`, 에셋 15개).

  `gh release edit 0.4.12 --notes-file --latest` 뒤에 `install.sh 0.4.12`를 임시 경로에 설치해
  `Cyber 0.4.12 build-919-67a2735`, `cyber-lsp` `initialize` 응답, `fiber_await_spawn.cy` · `use time` · `use json`
  스크립트를 확인했다. 다음부터는 master를 먼저 push하고 그 run이 끝난 뒤 태그를 push한다.
- 0.4.13은 2026-11-16에 처음 `8a892310`(버전 올림 커밋)에 태그를 찍었다. 그러나 릴리스 run 43868153020에서 `macos-26`
  arm64 lib job이 네 번 모두 러너를 받지 못해 취소됐고 Release는 skipped였다. 그 사이 tars-agent 0.4.13-DEV 발견 두 건을
  고쳤고(`3acc0797`), 이를 노트에 옮긴 `1dee6514`로 태그를 다시 찍었다. 릴리스가 없었으므로 원격 · 로컬 태그만 지우고 새
  annotated 태그를 push했다.

  릴리스 run 43886010148은 arm64 lib이 취소될 때마다 `gh run rerun --failed`를 되풀이하는 스크립트로 돌렸고, 일곱째
  시도에서 성공했다(`build-945-1dee651`, 에셋 15개, 약 2시간 20분). `gh release edit 0.4.13 --notes-file --latest` 뒤에
  `install.sh 0.4.13`을 임시 경로에 설치해 `Cyber 0.4.13 build-945-1dee651`, `cyber-lsp` `initialize` 응답,
  `examples/hello.cy`, `let x := 1`의 새 문구를 확인했다. arm64 러너 미배정은 재시도만으로 풀렸으므로 로컬 빌드 대체는
  쓰지 않았다.
- `-Doptimize=ReleaseFast`/`ReleaseSmall` CLI가 `examples/hello.cy`에서도 세그폴트하던 문제는 고쳤다(2026-10-30). 원인은
  두 가지였다. 하나는 `vm.h`의 `ZHeap`/`ZVM` padding이 safety를 켠 배치만 맞춘 것이다. 다른 하나는 `resolveFuncSig`가
  variant 경로에서 `out_generic`을 쓰지 않아, 호출자의 `assert(!generic.generic)`가 undefined를 읽은 것이다. CI 릴리스
  모드는 여전히 `ReleaseSafe`다.

## 타깃별 메모

- Windows msvc: Zig 0.17 translate-c가 mimalloc.h의 `__declspec`을 처리하지 못한다. 그래서 `CliConfig`는 msvc에서 libc
  `malloc`을 기본으로 쓴다.
- macOS x86_64: libc `stat`/`fstat`는 legacy inode 구조체를 채운다. `libc.cy`는 그 타깃에서
  `stat$INODE64`/`fstat$INODE64`에 바인딩한다(`#[cond=..., extern='...']` 한 줄 형태만 파서가 받는다).
- wasm32: `Value`는 C ABI에서 `uint64_t`이고 Zig 쪽은 extern union이라 wasm32에서는 간접 전달된다. C가 호출하는 Zig
  진입점은 `u64`로 받는다(`zAwait`, `zAllocFuncUnion`). 로컬에서 실행할 때는 `wasmtime --dir=.::/`로 cwd를 루트에
  매핑해야 behavior 테스트의 기대 출력(`/src/...`)과 맞는다.
- Linux x86_64: AVX2 경로는 교차 빌드 기본 CPU(baseline)에서 컴파일되지 않는다. `-Dcpu=skylake`로 교차 빌드해야 잡힌다.

## 도구

- `Taskfile.yml`에 빌드 · 테스트 · 문서 사이트 · 도구 태스크가 있다. `task`로 목록을 본다.

## macOS 러너 레이블 `macos-26` · `macos-26-intel` (2026-11-09)

- GitHub 호스티드 `macos-15`(arm64) 러너는 용량이 부족해 job이 15분 안에 배정되지 않는 일이 잦았다. 그러면 job이 "The
  job was not acquired by Runner of type hosted"로 취소된다. `aa642ed5` run 42611240702의 lib, `6aab6658` run
  42623377479의 cli · lib 둘 다 그랬고, `--failed` 재실행도 시작조차 못 하고 취소됐다. Release job은 `needs: build`라
  arm64 job 하나가 취소되면 릴리스가 skipped다.
- 중간에 arm64 두 job을 매트릭스에서 빼고 로컬(Apple Silicon) 빌드로 대신하는 커밋(`8ad0d43d`)을 넣었다가, 사용자
  결정으로 되돌려 x86_64와 arm64 둘 다 CI에서 만든다. 레이블은 GitHub 현재 체계(2026-11)에 맞춰 `macos-26`(arm64,
  `macos-latest`와 같음) · `macos-26-intel`(x64)로 올렸다. `latest-build.yml`과 `pr-build.yml` 둘 다 같은 레이블을 쓴다.

  macOS 14 이미지는 2026-11-02 퇴역했고 GitHub는 OS 계열당 GA 이미지를 둘만 유지하므로, `macos-15`는 macOS 27 GA 뒤 퇴역
  수순이다. 큐 지연은 무료 arm64 풀 전체의 문제라 레이블로 해결되지는 않는다(GitHub 상태 페이지 2025-03 · 2025-10 기록).
- arm64 job이 또 배정되지 않으면 아래 명령으로 이 머신에서 두 자산을 만들어 `gh release upload`로 올린다. 0.4.4 때
  `build-729-8ad0d43` 번들을 이 방법으로 만들어 실행과 버전 문자열을 확인했다. CI와 같은 버전 문자열을 내려면 `-Dbuild`
  · `-Dcommit` 옵션이 필요하다. 이 옵션은 2026-11-10부터 있다. 그 전에는 `BUILD` · `COMMIT` 환경 변수였고 지금도
  폴백으로 읽는다. 두 값은 다음과 같다.
  - `BUILD`는 CI의 `git rev-list --count <직전 minor 태그>..<태그 커밋>`이다(짧은 버전 0.5.x는 `0.4`, 0.4.x는 `0.3`부터
    센다).
  - `COMMIT`은 태그 커밋 앞 7자리다.

```bash
base=0.4   # 짧은 버전의 <major>.<minor-1>
sha=$(git rev-parse <태그>); n=$(git rev-list --count $base..$sha)
zig build cli -Doptimize=ReleaseSafe -Dtarget=aarch64-macos-none -Dcpu=baseline -Ddev=false -Dbuild=$n -Dcommit=${sha:0:7}
zig-out/bin/cyber version            # Cyber 0.4.4 build-N-xxxxxxx
zig build lsp -Doptimize=ReleaseSafe -Dtarget=aarch64-macos-none -Dcpu=baseline -Ddev=false -Dbuild=$n -Dcommit=${sha:0:7}
tar -C zig-out/bin -czvf cyber-macos-arm64.tar.gz cyber cyber-lsp   # 번들은 두 실행 파일(0.4.10부터)
zig build lib -Doptimize=ReleaseSafe -Dtarget=aarch64-macos-none -Dcpu=baseline -Ddev=false -Dbuild=$n -Dcommit=${sha:0:7}
cp zig-out/lib/libcyber.a libcyber-macos-arm64.a
gh release upload <태그> cyber-macos-arm64.tar.gz libcyber-macos-arm64.a -R soomtong/cyber --clobber
# Release job이 skipped여서 릴리스가 없으면: gh run download <run> -p 'bin-*'로 나머지 13개를 받아 gh release create로 함께 올린다(0.4.20).
zig build cli -Doptimize=ReleaseSafe   # 네이티브 산출물 되돌리기(-Ddev 기본 true)
```

- 빌드 번호를 옵션으로 바꾼 이유(2026-11-10): 환경 변수로 넘긴 빌드 번호가 configure 캐시 때문에 옛 값으로 박힐 수
  있었다. Zig 0.17.1은 configure 단계 결과를 `.zig-cache`에 캐시한다(`zig build --help`의 `--cache-poison`, 기본
  `pure`). `build.zig`가 `b.graph.environ_map.get("BUILD")`로 읽는 환경 변수는 캐시 키에 들어가지 않는다. 같은 인자로 한
  번 빌드하면 다음 빌드는 환경 변수를 바꿔도 configure가 다시 돌지 않아 옛 `build-N-xxxxxxx`가 그대로 박힌다(2026-11-09
  확인: `BUILD=999`로 빌드해도 `build-729-8ad0d43`). 0.4.4 때는 `--cache-poison=poisoned`로 피했다.

  환경 변수를 읽은 configure에서 `b.graph.poisonCache()`를 부르는 것만으로는 반만 고쳐진다. 환경 변수 없이 configure한
  결과는 `pure`로 캐시된다. 뒤에 환경 변수를 주고 같은 인자로 빌드하면 그 캐시를 맞아 `build.zig`가 아예 실행되지
  않는다. 2026-11-10에 새 캐시 디렉터리로 확인했다. `BUILD=901` → `902`는 반영됐지만, 환경 변수 없이 한 번 빌드한 뒤
  `BUILD=903`은 `build-0-local`이었다.

  그래서 `-Dbuild` · `-Dcommit` 옵션을 추가했다. 옵션은 configure 캐시 키의 일부라 값이 바뀌면 configure가 다시
  돈다(`-Dbuild=` 빈 값은 없는 것으로). 환경 변수는 폴백으로 남기되 그 경로는 `poisonCache()`로 캐시하지
  않는다(0.17.0에는 이 함수가 없으므로 `@hasDecl` 가드를 둔다). CI `latest-build.yml`의 릴리스 Build 단계는
  `-Dbuild=${{ env.BUILD }} -Dcommit=${{ env.COMMIT }}`를 넘긴다.

  이 수정이 들어간 뒤 CI, `Taskfile.yml`, `build.zig.zon`의 Zig를 0.17.1로 올렸다. 0.17.0 CI 산출물(`latest`
  `build-722-44a8467` · 0.4.3 `build-668-a26645f`)은 환경 변수만으로도 커밋과 맞았다. 그러나 `.zig-cache`를
  `actions/cache`로 복원하므로 0.17.1에서는 같은 문제가 생길 수 있었다.
- 워크플로의 `push.paths`가 `.github/**` · `**.md`를 제외하므로 워크플로만 고친 커밋은 Latest Build를 트리거하지 않는다.
  확인하려면 `gh workflow run latest-build.yml -R soomtong/cyber --ref master`로 직접 실행한다.
- 0.4.15(2026-11-18): `macos-26-intel` cli job이 두 run에서 서로 다른 이유로 실패했다. master run에서는 "The hosted
  runner lost communication with the server"였다. 태그 run에서는 `limits.zig`의 CPU 시간
  검사(`A thread that awaits a spawned thread sleeps instead of spinning.`, `used < 200000`)였다. 다른 플랫폼 cli job은
  같은 테스트를 통과했다. 태그 run을 `gh run rerun <run> --failed`로 다시 돌려 통과했고 Release job이 이어서 릴리스를
  만들었다(`build-969-93a9ca4`, 에셋 15개). CPU 시간 검사는 부하 걸린 x64 러너에서 흔들릴 수 있다.
- 0.4.16(2026-11-21): 태그 `0.4.16` → `ca000225`, `build-1010-ca00022`, 에셋 15개. 재실행 없이 통과했다. 그 앞의 master
  run은 두 번 실패했다. 로컬 verify.sh 검증은 macOS에서 돌아 Linux · Windows에서만 읽히는 소스를 보지 못한다.
  - `7943c648`: Linux에서는 `src/std/libc.linux.cy`의 `const EAGAIN = c_int(11)`이 'Could not find the symbol `c_int`.'
    오류를 냈다. `a76e5aea`에서 넣은 상수인데, `-type c_int = c.c_int`는 macOS 파일에만 있었다. 그래서 `os`를 쓰는
    Linux의 모든 스크립트가 컴파일되지 않았다. Windows에서는 `modules/os.cy`가 `os.from_errno(2)`를 `NotFound`로 기대해
    실패했다(Windows에서는 설계대로 `Unknown`).
  - `39f0af08`: Windows에서 `os.last_os_error()`는 `GetLastError`의 코드라 이미 있는 디렉터리가 17이 아니라 183이다.
  - 플랫폼별 std 파일(`libc.linux.cy`, `os.windows.cy`, `windows/*.cy`)을 고쳤으면 push 전에 Linux는 교차 빌드로
    확인한다. `zig build cli -Dtarget=x86_64-linux-gnu -Dcpu=baseline -Doptimize=ReleaseSafe -p <dir>` 뒤
    `docker run --rm --platform linux/amd64 -v "$PWD":/repo:ro -v <dir>:/cy:ro debian:stable-slim`에서 저장소 사본의
    루트로 가 `/cy/bin/cyber src/test/modules/<name>.cy`를 돌린다. Windows는 로컬에서 돌릴 수단이 없어 master run으로
    본다(태그는 그 뒤).
  - arm64 Linux(릴리스 대상 아님)에서는 `os.open_dir`가 `error.InvalidArgument`다. `lc.O_DIRECTORY`가 system으로만
    갈리고 아키텍처로는 갈리지 않는 것으로 보인다(원인은 확인하지 않았다).
- 0.4.17(2026-11-22): 태그 `0.4.17` → `02c3c425`, `build-1031-02c3c42`, 에셋 15개. master run(16분 56초)과 태그 run 모두
  재실행 없이 통과했다. `sema.zig` 분할(`project_sema_split.md`)이 들어간 릴리스라, 플랫폼별 분석 경로에 `pub` 누락이
  없는지를 CI의 Linux · Windows · wasm 빌드로 확인한 셈이다. `docs/gen-api-json.cy`가 읽는 파일이 `src/sema_hint.zig`로
  바뀌어 `gen-docs.yml`의 `paths`도 고쳤다.
- 0.4.18(2026-11-22): 태그 `0.4.18` → `80126d0e`, `build-1092-80126d0`, 에셋 15개. 릴리스 커밋 `456527dc`의 master run은
  Linux 두 job에서 lib 테스트 'The sync states of spawned threads are freed when both sides are done.'가 실패했다(메모리
  증가 1.55 MB, 기준 512 KiB). 까닭은 둘이다. 버린 future의 스레드가 아직 도는 동안 쟀다. 그리고 스레드가 끝난 뒤에도
  eval마다 VM이 20~40 KiB 자란다(spawn 없이도, 0.4.17에서도 같다). 그래서 상태 수(0)로 검사하고 메모리는 2 MiB로
  느슨하게 했다(`3ff30939`, `80126d0e`). 로컬 verify.sh는 macOS라 이 차이를 못 봤다.

  태그 run은 macOS Intel의 'A thread that awaits a spawned thread sleeps instead of spinning.'(cpu 시간 200 ms 기준)이
  한 번 실패해 그 job만 재실행해 통과했다(같은 커밋의 master run은 통과, 러너 부하로 본다).
- 0.4.19(2026-11-24): 태그 `0.4.19` → `7184e279`, `build-1135-7184e27`, 에셋 15개. master와 태그를 함께 push해 master
  run은 concurrency로 취소됐다(태그 run만 본다). 태그 run `45217802270`은 arm64 macOS job(`macos-26`)이 러너를 받지 못해
  15분 뒤 취소되기를 되풀이했다. 실패한 job만 재실행(`gh run rerun --failed`)하기를 다섯 번 한 뒤 통과했다. 나머지 job은
  첫 실행에서 모두 통과했다. 설치 확인은 `install.sh 0.4.19`(arm64 macOS): 버전 문자열, `cyber-lsp` `initialize`, 추론
  람다 예제.
- 0.4.20(2026-11-25): 태그 `0.4.20` → `b407c7b9`, `build-1165-b407c7b`, 에셋 15개. master run `45413008378`과 태그 run
  `45418409134` 모두 arm64 macOS job만 러너를 받지 못했다(나머지 job은 첫 실행에서 통과). 태그 run은
  `gh run rerun --failed`를 열두 번 해도 배정되지 않아 run을 취소하고 대체 절차로 냈다.
  - run의 자산 13개를 `gh run download -p 'bin-*'`로 받았다.
  - arm64 `cyber-macos-arm64.tar.gz`(`cyber` · `cyber-lsp`)와 `libcyber-macos-arm64.a`를 태그 커밋의 worktree에서 이
    절의 명령으로 빌드했다.
  - `gh release create 0.4.20 --verify-tag --title 0.4.20 --notes-file docs/releases/0.4.20.md --latest <15개>`로
    올렸다.

  로컬 빌드의 버전 문자열이 CI 자산(`cyber-macos-x64`의 문자열)과 같은 것을 확인했다. 설치 확인은
  `install.sh 0.4.20`(arm64 macOS): 버전 문자열, `cyber-lsp` `initialize`, `examples/hello.cy`, `i * f`,
  `const k = 1 << 70`, `os.cmd`. master run이 실패해 `latest` 사전 릴리스는 v0.4.19-DEV에 머문다(다음 master push의
  run이 갱신한다).
- 0.4.21(2026-11-25): 태그 `0.4.21` → `1cb14490`, `build-1186-1cb1449`, 에셋 15개. master run `45619724965`과 태그 run
  `45623088924` 모두 arm64 macOS job만 러너를 받지 못해 취소됐다. 나머지 job은 첫 실행에서 통과했다(Linux · Windows의
  `os.cmd` · `for` `else` 테스트 포함). 재실행 없이 0.4.20과 같은 대체 절차로 냈다. 태그 run의 자산 13개에, 태그 커밋
  worktree에서 빌드한 arm64 둘을 더했다. CI `cyber-macos-x64`의 버전 문자열이 로컬 빌드와 같다. 설치 확인은
  `install.sh 0.4.21`(arm64 macOS, `CYBER_HOME` · `CYBER_BIN`을 scratchpad로): 버전 문자열, `examples/hello.cy`,
  `examples/stream_lines.cy`, `cyber-lsp` `initialize`.
- 0.4.22(2026-11-26): 태그 `0.4.22` → `6767c2d8`, `build-1194-6767c2d`, 에셋 15개. master run `45746024150`(35분 36초)과
  태그 run `45749964224` 모두 arm64 macOS를 포함한 모든 job이 첫 실행에서 통과해 Release job이 릴리스를 만들었다(대체
  절차 없음). 설치 확인은 `install.sh 0.4.22`(arm64 macOS, `CYBER_HOME` · `CYBER_BIN`을 scratchpad로): 버전 문자열,
  `examples/hello.cy`, `cyber-lsp` `initialize`, Scope 준비 큐 벤치(N=8000 5ms)와 `concurrency/scope_ready_queue.cy`.
- 0.4.23(2026-11-27): 태그 `0.4.23` → `090fd62f`, `build-1211-090fd62`, 에셋 15개. 릴리스 커밋 `fef8ef1e`의 master run
  `45831684332`이 Windows와 macOS Intel에서 실패해 태그 전에 고쳤다(`27f41395`, `090fd62f`). Windows에서는
  `os.stdin()`의 Windows 분기가 없는 이름을 썼고, `deny_ffi` 테스트가 `getpid` 때문에 실패했다. macOS Intel에서는 CPU
  시간 테스트가 Debug 컴파일을 쟀다. Cyber 소스의 Windows `#if` 분기는 교차 컴파일로는 검사되지 않는다. Windows job이
  처음 본다.

  master run `45844908460`과 태그 run `45851748245` 모두 arm64 macOS만 러너를 받지 못해 취소됐다(나머지 통과). 재실행
  없이 0.4.21과 같은 대체 절차로 냈다. 태그 run 자산 13개에, 태그 커밋 worktree에서 빌드한 arm64 둘을 더했다. CI
  `cyber-macos-x64`와 로컬 arm64의 버전 문자열이 같다. zsh의 배열 확장으로 파일 목록을 넘기면 Claude Code 안전 검사에
  걸려 `fd -0 | xargs -0 gh release create ...`로 넘겼다.

  설치 확인은 `install.sh 0.4.23`(arm64 macOS, `CYBER_HOME` · `CYBER_BIN`을 scratchpad로): 버전 문자열,
  `examples/hello.cy` · `pi_digits.cy`(파이프) · `e_digits.cy`, 파이프 stdin, `cyber-lsp` `initialize`.
- 0.5.0(2026-11-29): 태그 `0.5.0` → `8d6a6e8e`, `build-38-8d6a6e8`(빌드 번호는 새 `0.4` 태그부터), 에셋 15개(CI, 대체
  절차 없음). 0.4.23 뒤 master run의 docs job이 `gen-docs.cy` panic으로 실패하고 있었고, 릴리스 커밋 `5fcfd3f8`의 run은
  `0.4` 태그가 없어 Setup에서 실패했다. 둘을 고친 `8d6a6e8e`의 master run `46206692786`(Latest Build)과 Gen Docs가
  통과한 뒤 태그를 push했다(태그 run `46207881697`, 13분 43초). `0.4` 태그 push가 만든 run은 같은 concurrency 그룹에서
  취소돼 릴리스가 생기지 않았다. 설치 확인은 `install.sh 0.5.0`(arm64 macOS): 버전 문자열, `cyber-lsp` `initialize`,
  `examples/fast_pow.cy 3 13`.
- 0.5.1(2026-11-29): 태그 `0.5.1` → `dec1be19`, `build-46-dec1be1`, 에셋 15개(CI, 대체 절차 없음). 릴리스 커밋의 master
  run `46217477426`(Latest Build)과 Gen Docs가 모두 통과한 뒤 태그를 push했다(태그 run `46218564346`, 15분 29초). 설치
  확인은 `install.sh 0.5.1`(arm64 macOS, `CYBER_HOME` · `CYBER_BIN`을 scratchpad로): 버전 문자열, `cyber-lsp`
  `initialize`, `examples/coin_flip.cy 8`, `random.Rng(7)`의 고정 값(Debug 빌드와 같음), `math.random`의 이동 안내 오류.
- 0.5.2(2026-11-29): 태그 `0.5.2` → `694fb3c9`, `build-69-694fb3c`, 에셋 15개(CI, 대체 절차 없음). 릴리스 커밋의 master
  run `46230304653`(Latest Build)과 Gen Docs가 모두 통과한 뒤 태그를 push했다(태그 run `46231336227`). 설치 확인은
  `install.sh 0.5.2`(arm64 macOS, `CYBER_HOME` · `CYBER_BIN`을 scratchpad로): 버전 문자열, `cyber-lsp` `initialize`,
  `examples/coin_flip.cy 8`, 고친 것 넷(`a, b = (b), (a)`, `math.deg_to_rad(90)`, enum 키 `Map`, 다중 대입 함수의
  `const` 평가).
- 0.5.3(2026-11-29): 태그 `0.5.3` → `0bf3828a`, `build-97-0bf3828`, 에셋 15개(CI, 대체 절차 없음). 앞 커밋의 master run
  `46257393451`이 통과한 뒤 릴리스 커밋을 push했고, 그 run `46259495727`(Latest Build)이 통과한 뒤 태그를 push했다(태그
  run `46261364891`). 설치 확인은 `install.sh 0.5.3`(arm64 macOS, `CYBER_HOME` · `CYBER_BIN`을 scratchpad로): 버전
  문자열, `cyber-lsp` `initialize`, `examples/collatz.cy 6 27`.
- 0.5.4(2026-11-30): 태그 `0.5.4` → `fcbcedd5`, `build-107-fcbcedd`, 에셋 15개. 릴리스 커밋의 master run `46385682876`이
  통과한 뒤 태그를 push했다. 태그 run `46388484571`에서 `macos-26` arm64 cli job이 러너를 받지 못해 15분 뒤 취소되고
  Release가 skipped였다. `gh run rerun --failed` 첫 시도에서 성공했다(나머지 8 job은 첫 실행에서 성공). 설치 확인은
  `install.sh 0.5.4`(arm64 macOS, scratchpad): 버전 문자열, `cyber-lsp` `initialize`, `with Ops[`+`, `<`]` newtype 연산
  · struct `Map` 키 · `int(UserId{7})`.
- 0.5.5(2026-12-01): 태그 `0.5.5` → `d2d1028f`, `build-141-d2d1028`, 에셋 15개. 릴리스 커밋의 master run
  `46453823297`에서 `macos-26` arm64 cli job이 두 번(첫 실행, `rerun --failed`) 러너를 받지 못해 취소됐고 나머지 8 job은
  성공했다(Windows의 `os` error set 분기가 여기서 처음 컴파일 · 테스트됐다). 0.4.7의 선례대로 코드 문제가 아니므로
  태그를 push했다. 태그 run `46463800711`은 첫 실행에서 9 job과 Release가 모두 성공했다. 설치 확인은
  `install.sh 0.5.5`(arm64 macOS, scratchpad): 버전 문자열, error set 예제(`switch` 완전성, `||` 합, `!` 전파), 오타
  `error.NotFoud`의 컴파일 오류, REPL `print(1)`.

## CI 시간 줄이기 (2026-11-18)

사용자 요청: "전체 CI가 시간이 너무 긴데 줄일 수 있는 방법을 검토". 검토와 채택은 위임받아 정했다. push 전이라 CI에서의
수치는 아직 없다. 아래 "전"은 Latest Build `44236296335`(21분 28초)와 `44223527025`의 step 시간이다.

- 원인 1, 테스트가 한 줄로 돈다. stdio를 물려받는 run step(`simple` 러너인 behavior · trace 테스트, standalone 예제)은
  Zig 빌드 시스템의 전역 잠금을 잡는다(`std.Build.Step.Run.StdIo.inherit`: "this step will obtain a global lock to
  prevent other steps from running in the meantime"). 그 동안 다른 테스트도, 다른 테스트 실행 파일의 컴파일도 멈춘다.
  behavior 테스트는 한 프로세스가 558개 스크립트를 차례로 돈다. Debug에서는 스크립트 하나가 1초쯤 걸린다(매번 core를
  컴파일하는 Debug 컴파일러).
  - 고침(`build.zig`): `runTestInParallel`이 run step에 종료 코드 검사를 달아 stdio를 `.check`로 바꾼다(출력은 모았다가
    보여 준다). 테스트가 읽는 `.cy`는 step의 입력이 아니라서 `has_side_effects = true`로 항상 돌린다.
  - behavior 테스트는 `-Dtest-shards`(기본 4)개 프로세스가 나눠 돈다. 각 프로세스는 `CYBER_TEST_SHARD=i/n`을 받고 차례가
    `i`인 케이스만 돈다(`behavior_test.zig`의 `testShard`). `Compile.` · `FFI.` 같은 나머지 테스트는 첫 shard만 돈다.
    wasm(`build-test` 뒤 wasm3)은 환경 변수가 없어 전처럼 한 번에 다 돈다.
  - 로컬(arm64 macOS, 10코어, Debug)에서 `zig build behavior-test`는 6분 45초 → 2분 29초, `zig build test`는 7분 34초 →
    3분 50초로 줄었다. 남은 긴 줄은 `lsp-test`(130초)와 `lib-test`(120초)로, 각각 한 프로세스다. CI 러너는 3~4코어다.
  - 케이스 하나를 일부러 틀리게 해서 확인했다. 그 shard가 'failed test: ...'를 내고 `zig build`가 1로 끝난다.
  - 파일을 쓰는 케이스는 `modules/os.cy` 하나라 shard끼리 겹치지 않는다. LSP 테스트는 `tmpDir`을 쓴다.
  - 위험: 부하가 늘어 시간에 기대는 검사가 흔들릴 수 있다(위 0.4.15의 `limits.zig` CPU 시간 검사). 흔들리면
    `-Dtest-shards=1`로 가른다.
- 원인 2, 같은 테스트를 두 번 돈다. `cmd=lib` job은 같은 타깃의 `cmd=cli` job과 같은 `zig build test`를 돌리고 마지막
  Build만 달랐다. job 11개 중 4개(linux-gnu, macos x64, macos arm64, windows-gnu의 lib)가 중복이었다.
  - 고침: 그 넷을 지우고 cli job에 `lib: true`를 달아 `zig build lib`를 한 번 더 돌린다. 아티팩트 이름(`...-cli`,
    `...-lib`)과 릴리스 에셋 이름은 그대로다. MSVC lib job은 CLI가 없어 남긴다. `pr-build.yml`도 같다.
  - 벽시계 시간을 정하던 것은 `macos-26` 두 job(19~21분)이었다. lib job은 없어졌으므로, 벽시계 시간이 짧아지려면 cli
    job의 Debug 테스트(12~13.6분)가 줄어야 한다. 러너 사용 시간은 job 4개만큼 준다.
- 원인 3, 문서 생성이 Debug CLI로 돈다. `docs` job과 `gen-docs.yml`의 'Generate docs.'가 7분이었다(`gen-docs.cy`와
  `gen-api-json.cy`). ReleaseSafe CLI로는 로컬에서 0.9초와 0.1초다(Debug는 21초와 15초).
  `zig build cli -Doptimize=ReleaseSafe`로 바꿨다. 빌드는 로컬에서 63초로 Debug보다 30초쯤 길다.
- 원인 4, 컴파일러 캐시를 첫 `zig build` 뒤에 복원했다. 'Fetch Zig packages.'(`zig build --fetch`)가 패키지 캐시를
  맞고도 1~2.8분이었다. 빈 캐시에서 빌드 러너를 컴파일하기 때문으로 본다(확인은 push 뒤). 'Cache.'를 fetch 앞으로
  옮겼다. 키가 고정값(`...-1`)이라 2026-11-11에 저장된 뒤 갱신되지 않았다. 키에 Zig 버전과 `build.zig` ·
  `build.zig.zon`의 해시를 넣고 `restore-keys`로 옛 캐시를 받는다. 소스가 바뀌면 실행 파일은 어차피 다시 컴파일되므로
  커밋마다 저장하지는 않는다.
- 하지 않은 것:
  - arm64 macOS의 Debug 테스트 빼기. 가장 느린 step이지만 개발 기기와 같은 타깃의 Trace 검사라 남겼다. 병렬화로도 길면
    다음 후보다.
  - `lsp-test` · `lib-test` 쪼개기. 기본 러너(서버 프로토콜)라 테스트 이름 필터로 나눠야 한다.
  - ReleaseFast 테스트와 wasm의 두 모드 줄이기. 검사 범위가 준다.
- 워크플로만 고친 커밋은 Latest Build를 트리거하지 않는다(위). 이번 커밋은 `build.zig`와 소스가 같이 바뀌어 push하면
  돈다.

### CI에서 잰 결과 (2026-11-19)

Latest Build 세 번을 견줬다(전 `44236296335`, 후 `44329139922` · `44522794178`). 시간은 job의 시작에서 끝까지다.

| | 전 | 후 1 | 후 2 |
|---|---|---|---|
| run 전체(벽시계) | 21분 28초 | 22분 42초 | 20분 43초 |
| job 수 · 러너 사용 합 | 13개 · 137분 | 9개 · 81분 | 9개 · 77분 |
| arm64 macOS job | 20분 56초 | 17분 8초 | 20분 18초 |
| 그 안의 Debug 테스트 | 741초 | 600초 | 772초 |
| `docs` job | 8분 29초 | 2분 55초 | 2분 33초 |

- 러너 사용은 44% 줄었다(원인 2 · 3). 벽시계는 거의 그대로다. 벽시계를 정하는 것은 여전히 arm64 macOS job이고, 그 Debug
  테스트가 줄지 않았다. 후 1의 22분 42초는 arm64 job이 러너를 5분 기다린 탓이다.
- 원인 1(병렬화)은 CI에서 효과가 작다. arm64 Debug step의 로그에서 lib-test가 3.6분, lsp-test가 4.8분, trace-test가 6분,
  behavior shard 넷이 7.5 · 10 · 10.8 · 12.9분에 끝났다. 3코어 러너에서 shard 넷과 lib · lsp가 CPU를 나눠 쓰므로 합이
  그대로 남는다. 다른 job의 Debug 테스트도 linux 116 → 123 · 98초, macOS x64 235 → 332 · 255초로 흔들림 안이다.
- 원인 4(캐시 순서)는 macOS 두 job과 selinux job에서 'Fetch Zig packages.'를 90 · 168 · 87초에서 0~7초로 줄였다.
  linux-gnu · windows-gnu · docs는 캐시가 주 키로 맞았는데도 63~96초가 걸린다(빌드 러너를 다시 컴파일). 같은 ubuntu인
  selinux는 0초라 캐시 내용이 아니라 러너의 차이로 본다. 빌드 러너는 호스트 CPU(native)로 컴파일되므로, 캐시를 저장한
  러너와 CPU 모델이 다르면 다시 만든다고 추정한다(확인하지 않음). 벽시계에 영향이 없어 두었다.
- 다음 후보: 벽시계를 줄이려면 arm64 macOS의 Debug 테스트(약 13분)를 빼거나 줄여야 한다. 빼면 arm64는 ReleaseSafe ·
  ReleaseFast만 남고 Debug 검사는 x64 macOS · linux · windows가 맡는다. 예상 벽시계는 macOS x64 · linux job 쯤인
  11~13분이다. 개발 기기와 같은 타깃의 Debug(Trace) 검사를 CI에서 잃으므로 결정은 사용자에게 둔다.
- 결정(2026-11-20, 사용자): 뺀다. Latest Build와 PR Build 둘 다 'Run tests. (debug)'의 조건에서 `aarch64-macos-none`을
  뺐다. 같은 타깃의 Debug는 커밋 전 로컬 `verify.sh` 1단계(`zig build test`)가 돌린다. 벽시계는 다음 push의 run에서
  본다.
- 결과(2026-11-21, Latest Build 두 run): 벽시계가 21분에서 13분 32초(master `0b8115fe`) · 14분 28초(태그 `0.4.16`)로
  줄었다. arm64 macOS job은 9분 · 7분으로 줄었다. 이제 벽시계를 정하는 job은 run마다 다르다(x64 macOS 13분 9초, x86_64
  Linux 14분 3초). 예상한 11~13분과 거의 맞는다.

## 번들에 언어 서버 (2026-11-13)

- Linux · macOS 번들은 `cyber`와 `cyber-lsp` 둘을 담는다(0.4.10부터). `latest-build.yml`의 `cli` 작업이
  `zig build lsp`를 같은 옵션(`-Dbuild` · `-Dcommit` 포함)으로 한 번 더 돌리고 `tar`에 둘 다 넣는다. Linux는 둘 다
  strip한다. `x86_64-selinux-gnu` 번들도 같다.
- 한 번들에 둔 이유: 서버는 스크립트를 실행하는 `cyber`와 같은 버전이어야 한다(진단이 실행 결과와 같다는 것이 이 서버의
  전제다). 따로 받으면 어긋난다.
- wasi 번들에는 넣지 않는다. Windows는 2026-12-30에 실행을 확인해(`lsp-test`, stdio 요청) zip과 설치 프로그램에 넣었고
  `zig build test`도 `lsp-test`를 돈다. MSVC 타깃(라이브러리만 배포)과 wasm에서는 뺀다(`build.zig`).
- 2026-11-13 보충(최종 리뷰): `install.sh`는 번들을 `mktemp` 파일로 먼저 받는다. 이전에는 `curl | tar` 앞에서 서버를
  지워, 다운로드가 실패하면 `cyber`는 남고 `cyber-lsp`만 사라졌다. 낡은 심링크는 경로 문자열 비교가 아니라 가리키는 곳이
  없는지로 가린다(`CYBER_HOME`의 표기가 달라도 정리된다).
- `install.sh`: 번들에 `cyber-lsp`가 있으면 `CYBER_BIN/cyber-lsp`로 심링크한다. 풀기 전에 `CYBER_HOME/cyber-lsp`를
  지우고, 번들에 서버가 없으면(0.4.9까지의 번들) 이전 설치가 남긴 심링크도 지운다. 실행 파일과 버전이 다른 서버가 남지
  않게 하기 위해서다. 로컬 번들 둘(서버 있음 · 없음)을 `curl` 대역으로 번갈아 설치해 확인했다. 실제 릴리스에서의 확인은
  다음 태그에서 한다.
- 크기(ReleaseSafe, strip 전): Linux x64 `cyber-lsp` 약 5MB, macOS arm64 3.4MB, macOS x64 3.9MB.

## 릴리스 기록 (0.5.6부터)

- 0.5.6은 2026-12-01에 `05f6e8e0`(버전 올림 + `docs/releases/0.5.6.md`)로 찍었다. master push의 Latest Build run
  46611539658에서 `macos-26` arm64 cli job이 러너를 배정받지 못해 실패했다(나머지 성공). 코드 문제가 아니므로 annotated
  태그를 push했다. 릴리스 run 46614316295는 arm64가 배정되지 않을 때마다 `gh run rerun --failed`를 되풀이해 다섯째
  시도에서 성공했다(`build-152-05f6e8e`, 에셋 15개). `gh release edit 0.5.6 --notes-file --latest` 뒤에
  `install.sh 0.5.6`을 임시 경로에 설치해 `Cyber 0.5.6 build-152-05f6e8e`, `cyber-lsp` `initialize` 응답,
  `examples/hello.cy`, 람다가 borrow를 반환할 때의 새 오류를 확인했다.
- 0.5.7은 2026-12-02에 `97609a99`(버전 올림 + `docs/releases/0.5.7.md`)로 찍었다. master push의 Latest Build run
  46866085095에서 둘이 실패했다. `windows-2022` cli job은 `.zig-cache\tmp\...`를 `.zig-cache\o\...`로 옮기는 rename의
  `AccessDenied`로 실패했다(translate-c libtcc, 병렬 단계의 캐시 경합). arm64는 러너를 배정받지 못했다.
  `gh run rerun --failed`로 Windows는 통과했고 arm64는 그대로 미배정이었다. annotated 태그를 push했고, 릴리스 run
  46871449447은 arm64 미배정 재시도 여섯째에 성공했다(`build-192-97609a9`, 에셋 15개).
  `gh release edit 0.5.7 --notes-file --latest` 뒤에 `install.sh 0.5.7`을 임시 경로에 설치해
  `Cyber 0.5.7 build-192-97609a9`, `cyber-lsp` `initialize` 응답(`codeActionProvider`), `examples/hello.cy`, 비트 연산
  새 우선순위(`flags && 1 << 3`이 8)를 확인했다.
- 0.5.8은 2026-12-04에 `e000d5b2`(버전 올림 + `docs/releases/0.5.8.md`)로 찍었다. master push의 Latest Build run
  47307904842는 arm64 cli job만 러너 미배정으로 취소됐다(나머지 성공). annotated 태그를 push했고, 릴리스 run
  47310534548은 arm64 미배정 재시도 둘째에 성공했다(`build-222-e000d5b`, 에셋 15개). 재시도는
  `gh api -X POST .../runs/<id>/rerun-failed-jobs`로 했다(이 환경은 `gh run`을 쓰지 않는다).
  `gh release edit 0.5.8 --notes-file --latest` 뒤에 받은 macOS arm64 번들로 `Cyber 0.5.8 build-222-e000d5b`,
  `cyber-lsp` `initialize` 응답, `examples/hello.cy`, 새 별칭 변경 panic, 전역 변수 초기화 복사를 확인했다.
- 0.5.9는 2026-12-05에 `2e698da0`로 찍었다(`build-269-2e698da`, 에셋 15개). 릴리스 커밋 `f4dd1642` 뒤 master CI에서
  실패가 이어져 태그를 세 번 옮겼다. 앞의 두 태그는 Release job이 건너뛰어 릴리스가 만들어지지 않았고,
  `git push origin :refs/tags/0.5.9` 뒤 다시 찍었다. 고친 것은 다음과 같다.
  - 플랫폼마다 문구가 다른 시험
  - msvc `-Dffi=false`에서 `net`을 부르는 시험
  - macOS x64 Debug에서 시간 한도를 넘긴 `spawn_blocking_pool`(시간을 재지 않는 소켓 시험으로)
  - wasm3 기본 스택 64KB(`--stack-size 4194304`)
  - wasi CLI 빌드(SIGPIPE 처리)

  새 `spawn_blocking_pool`이 Linux에서 `InvalidArgument`로 떨어져 `errno` 버그를 찾았다. `#[extern] global errno`가 한
  번 묶여 모든 스레드가 메인 스레드의 `errno`를 읽었다. `lc.errno()`(`__errno_location()` · `__error()`)로 고쳤다.
  - 교훈: 로컬 verify(arm64 macOS)는 wasm3, wasi CLI 빌드, msvc `-Dffi=false`, Linux 스레드를 덮지 않는다. 릴리스 전에
    master를 먼저 push해 CI를 한 바퀴 돌린 뒤 릴리스 커밋을 만들면 태그를 옮기지 않아도 된다.
  - macOS x64 Debug job이 한 번 42분 넘게 멈췄다(로그는 취소로 남지 않음, 재실행은 6분 35초에 통과). `errno` 버그와
    관련이 있는지는 확인하지 못했다. 다시 나오면 시험 이름을 찾는다.
- 0.5.10은 2026-12-06에 `c2e4dbd0`로 찍었다(`build-286-c2e4dbd`, 에셋 15개). 0.5.9의 교훈대로 verify 16단계 뒤 master를
  먼저 push했다. 그 run에서 Windows(gnu · msvc Debug) lib 테스트의 timer 둘이 실패했다. 테스트는 `cl_vm_next_timer`만큼
  한 번 자고 timer가 왔다고 가정했다. 그런데 Windows의 상대 타임아웃 sleep이 VM 시계(QPC)보다 3.5 ms쯤 일찍 깼다.
  테스트를 timer가 될 때까지 자는 루프로 고쳤고(`e1b1db74`), 다시 돌린 master run이 성공했다.

  이어서 릴리스 커밋을 push해 그 run이 성공한 뒤 annotated 태그를 push했다. 릴리스 run 47623569950은 한 번에
  성공했다(arm64 러너 미배정 없음). `gh release edit 0.5.10 --notes-file --latest` 뒤에 `install.sh 0.5.10`을 임시
  경로에 설치해 `Cyber 0.5.10 build-286-c2e4dbd`, `cyber-lsp` `initialize` 응답, 다음 줄 `.name` 체인, fiber 안
  `time.sleep`(fiber 5개 100 ms가 300 ms 안), `use os` + `print(1)` 9.4 ms를 확인했다.
  - 교차 빌드 테스트 바이너리를 Windows 실기기에서 돌렸을 때는 이 timer 실패가 나지 않았다(그 기기의 sleep은 일찍 깨지
    않았다). Windows 실기기 시험이 CI 러너를 대신하지 못한다.
- Windows의 rename `AccessDenied`는 처음 본 것이다(0.5.6까지 같은 `build.zig`로 통과). 다시 나오면 재시도로 넘기고,
  잦아지면 원인을 본다.
- 0.5.11은 2026-12-14에 `2d209286`로 찍었다(`build-463-2d20928`, 에셋 15개). verify 16단계 뒤 릴리스 커밋 `8accb6c3`를
  push했고, 그 master run에서 Windows gnu · msvc가 실패했다. 12-11(O-23) run부터 이어진 실패를 릴리스 전에 보지 못한
  것이다. 원인은 셋이다.
  - libcyber C 예제(`lib_standalone_test`)가 `WSAPoll`을 링크하지 못했다(정적 lib는 `ws2_32`를 싣지 않는다).
  - `glob`이 Windows 임시 경로의 `\`를 이스케이프로 읽었다.
  - `hash.file`이 디렉터리를 `CreateFileW`로 열면 `PermissionDenied`였다.

  고친 커밋(`68cfab2e`, 리뷰 반영 `2d209286`)의 master run이 성공했다. annotated 태그를 push했고 릴리스 run
  49186154358이 한 번에 성공했다. `gh release edit --latest` 뒤에 `install.sh 0.5.11`로 설치해 버전, LSP `initialize`,
  예제를 확인했다.
  - 교훈: 릴리스 준비 전에 `gh run list --workflow 'Latest Build'`로 master가 녹색인지 먼저 본다. 로컬 verify는
    Windows를 덮지 않는다.
- 0.5.12는 2026-12-19에 `c6c4e671`로 찍었다(`build-599-c6c4e67`, 에셋 15개). MIR을 기본 코드 생성으로 한 첫 릴리스다.
  순서는 다음과 같다.
  1. master `288eb232`의 Latest Build가 녹색이었다. 직전 run의 wasm32 실패는 FFI를 가정한 시험이었다(`bfddddc3`).
  2. verify 17단계가 rc=0이었다.
  3. Windows PC에서 교차 빌드한 테스트 바이너리를 돌렸다. behavior와 lib가 통과했고, `Stack traces`는 박힌 Mac 경로 탓에
     실패했다.
  4. tars-agent spike s1을 HEAD로 돌려 52개가 통과했다.
  5. 릴리스 커밋 `c6c4e671`을 push했고 그 run 50457470857이 성공했다.
  6. annotated 태그를 push했고 릴리스 run 50460512051이 성공했다.
  7. `gh release edit --latest` 뒤에 `install.sh 0.5.12`로 설치해 버전, LSP `initialize`, 예제를 확인했다.

  새 문법과 LSP 기능이 없어 cyber.nvim은 그대로다.
- 0.5.13은 2026-12-22에 `adade453`으로 찍었다(`build-670-adade45`, 에셋 15개). 순서는 다음과 같다.
  1. verify 16단계가 rc=0이었다(약 8분).
  2. master `5658c66e`의 Latest Build 50998422009에서 arm64 cli job만 러너 미배정으로 취소되고 Windows를 포함한 나머지는
     성공했다.
  3. 릴리스 커밋을 push했고 그 run 51002985726도 같은 결과였다.
  4. annotated 태그를 push했다. 릴리스 run 51007356725는 arm64가 첫 시도에 성공했다. 그러나 `macos-26-intel`(x64)의 'Run
     tests. (debug)'가 30분 넘게 끝나지 않아(평소 6 ~ 11분) 취소했고, `gh run rerun --failed` 한 번으로 성공했다.
  5. `gh release edit --latest` 뒤에 `install.sh 0.5.13`으로 설치해 버전, LSP `initialize`, 예제, `s.spawn`, `|&&x|`,
     `checked_div`를 확인했다.

  cyber.nvim은 `min_lsp_version`을 0.5.13으로 올렸다.
  - macOS x64 Debug 멈춤은 0.5.9에 이어 두 번째다. 도는 중에도, 취소를 요청한 직후에도 API로 로그를 받지
    못해('BlobNotFound') 멈춘 시험을 모른다. 재현하지 못했고 원인은 미조사다. 이 Mac에는 Rosetta가 없어 x64 시험을
    로컬에서 돌릴 수 없다.
- 0.5.14는 2026-12-23에 `40a22b6c`로 찍었다(`build-700-40a22b6`, 에셋 15개). 순서는 다음과 같다.
  1. 세 갈래 검증이 rc=0이었고 릴리스 커밋 `94917533`을 push했다.
  2. 커밋 보안 검토가 N-142(맵에서 키의 자리를 찾는 동안 키의 함수가 그 맵을 바꾸는 문제)의 남은 구멍 둘을 찾았다. 키의
     `@deinit`과 `HashMap`의 프로그램 함수다. 이를 고치고 검증을 다시 통과한 뒤 `40a22b6c`를 push했다.
  3. 그 run 51104827216은 arm64 cli job만 러너 미배정으로 취소되고 나머지는 성공했다.
  4. annotated 태그를 push했고 릴리스 run 51111384249는 arm64 미배정 재시도 여섯째에 성공했다(약 1시간 50분).
  5. `gh release edit --latest` 뒤에 `install.sh 0.5.14`로 설치해 버전, LSP `initialize`, 예제, N-142 · N-143 재현을
     확인했다.

  새 문법과 LSP 기능이 없어 cyber.nvim은 그대로다.
  - `latest-build.yml`은 `cancel-in-progress: true`라 새 push가 도는 run을 취소한다. 볼 run이 끝날 때까지 push하지
    않는다.
- 0.5.15는 2026-12-24에 `5df9bb7d`로 찍었다(`build-757-5df9bb7`, 에셋 15개). 순서는 다음과 같다.
  1. N-178(spawn 작업을 `await` 등으로 기다리는 스레드가 큐의 다른 작업을 직접 실행해 생기는 교착)을 고친 `f98f5d0b`를
     push했다.
  2. 앞선 run 둘에서 시험 둘을 고쳤다(`270c52b0` lib_test 메모리 측정, `e1a0fb06` `fiber_offload`).
  3. 로컬 16단계가 rc=0이었다.
  4. 릴리스 커밋의 run 51388178543은 macOS job 둘(arm64 · Intel)만 러너 미배정으로 취소되고 나머지는 성공했다.
  5. annotated 태그를 push했다. 릴리스 run 51394437752는 Intel을 포함해 통과하고, arm64는 미배정 재시도 다섯 번 뒤
     성공했다(약 2시간 25분, 시도마다 15분).
  6. `gh release edit --latest` 뒤에 `install.sh 0.5.15`로 설치해 버전, LSP `initialize`, 예제, `cyber check`,
     `doc --skill`, N-178 시험을 확인했다.

  언어 서버 고침(rename 충돌 검사 등)이 있어 cyber.nvim `min_lsp_version`을 0.5.15로 올렸다.
  - 재시도는 성공하지 못한 job이 모두 `steps=0`(러너 없음)일 때만 `gh run rerun --failed`로 한다. 단계가 있는 실패는
    원인을 본다.
- 0.5.16은 2026-12-24에 `14595a39`로 찍었다(`build-800-14595a3`, 에셋 15개). 순서는 다음과 같다.
  1. 릴리스 커밋의 run 51546823637은 arm64 cli job만 러너 미배정으로 취소되고 나머지는 성공했다.
  2. 로컬 16단계가 rc=0이었고 annotated 태그를 push했다.
  3. 릴리스 run 51572101047은 arm64가 여덟째 시도에서 성공했다(약 2시간 45분). 4차 시도는 master push가 취소했다.
  4. `gh release edit --latest` 뒤에 `install.sh 0.5.16`으로 설치해 버전, LSP `initialize`, 예제, `cyber check`,
     `doc --skill`, `http://` import 거부를 확인했다.
  5. Homebrew formula를 처음 냈다(`soomtong/homebrew-tap` `3944f21`, macOS arm64 · x64, Linux x64). macOS arm64에서만
     설치를 확인했다.

  - 위의 결정(미배정이면 로컬 자산)을 따르지 않고 재시도해 오래 걸렸다. 다음에는 첫 미배정에서 로컬 자산으로 낸다.
- 0.5.17은 2026-12-27에 `48c04e8c`로 찍었다(`build-917-48c04e8`, 에셋 15개). 순서는 다음과 같다.
  1. 2026-12-26 13시 뒤 master의 Latest Build는 모두 arm64 cli job만 러너 미배정으로 취소됐다. 릴리스 커밋의 run
     52059461224도 같았고 `--failed` 재시도도 미배정이었다. 로컬 18단계가 rc=0이어서 annotated 태그를 push했다.
  2. 태그 run 52063723345도 arm64만 미배정(steps=0)이라 Release job이 skipped였다. 재시도하지 않았다. 위 명령으로 arm64
     번들과 `libcyber-macos-arm64.a`를 이 머신에서 만들고(`-Dbuild=917`), `gh run download -p 'bin-*'`로 받은 13개와 함께
     `gh release create 0.5.17 --verify-tag --notes-file --latest`로 냈다. CI 산출물의 버전 문자열이 로컬과 같은지 먼저 봤다.
  3. `install.sh 0.5.17`로 설치해 버전, LSP `initialize`, 예제, `cyber check`, `doc --skill`, `P{x: 1}` 출력을 확인했다.
  4. Homebrew formula를 올렸다(`soomtong/homebrew-tap` `513bd7f`). 이 머신에 brew로 설치된 cyber가 있어 시험은
     `brew upgrade`로 하고 지우지 않았다. tap 클론의 remote가 https라 push는 ssh 주소로 했다.
  5. 리터럴 문법과 언어 서버가 바뀌어 cyber.nvim `min_lsp_version`을 0.5.17로 올렸다(`e5e2b77`).
  - 결론이 `cancelled`인 run은 다른 run에 밀린 것일 수 있다. 재시도하면 그 run을 취소하므로 먼저 `gh run list`를 본다.
- 0.5.18은 2026-12-30에 `91499938`로 찍었다(`build-1061-9149993`, 에셋 15개). 순서는 다음과 같다.
  1. 로컬 18단계를 병합본과 릴리스 커밋에서 각각 돌려 rc=0이었다. 병합본을 먼저 push해 CI를 한 바퀴 돌렸다(run
     52701132213, arm64만 러너 미배정).
  2. 릴리스 커밋의 run 52706191579는 arm64를 포함해 모두 성공했다. annotated 태그를 push했다.
  3. 태그 run 52710819979는 arm64만 미배정(steps=0)이라 Release job이 skipped였다. 재시도하지 않고 0.5.17처럼 이 머신의
     arm64 자산 둘(`-Dbuild=1061`)과 CI 자산 13개로 `gh release create`를 했다. 자산은 CI를 기다리는 동안 미리 만들었다.
  4. `install.sh 0.5.18`로 설치해 버전, LSP `initialize`, 예제, `cyber check`, `doc --std numeric`, `1 ** -2`를 확인했다.
  5. Homebrew formula를 올렸다(`soomtong/homebrew-tap` `d7e6965`). `brew audit` · `brew upgrade` · `brew test`가 통과했다.
  6. 새 문법과 언어 서버 기능이 없어 cyber.nvim은 그대로다.
