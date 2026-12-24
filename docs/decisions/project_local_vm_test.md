# 로컬 VM 시험: VMPal로 다른 OS의 CI 단계를 돌린다 (2026-12-22)

상태: 구현(`src/tools/vm-test.sh`, `task vm:*`). VMPal이 있는 메인 PC에서만 쓴다. 원격 CI를 대신하지 않는다.

## 배경

원격 CI(GitHub Actions)는 싸지 않다. 또 Windows처럼 로컬에 없는 OS의 실패는 push한 뒤 Latest Build를 기다려야
보였다(HANDOFF의 Windows Debug 실패가 그 예). 작업은 두 PC에서 하지만 메인 작업은 한 PC에서 한다. 그 PC(arm64 macOS,
10코어, 16 GB)에만 VMPal(https://vmpal.com/docs/command-line)을 설치했다. 다른 PC는 VMPal 없이 지금처럼 `task verify`와
원격 CI를 쓴다.

## 결정

- OS마다 골든 VM 하나를 둔다. 골든 VM은 Zig와 빌드 캐시(`~/cyber/.zig-cache`, 전역 캐시)를 데워 둔 채 꺼져 있는
  원본이다. 시험할 때마다 골든 VM을 복제하고(즉시, 디스크를 쓸 때까지 공유), 작업 트리를 tar로 넣고, 단계를 하나씩 돌린
  뒤 복제본을 지운다. 골든 VM은 바뀌지 않는다. 캐시가 낡으면 `refresh`로 다시 데운다.
- 단계는 CI와 같은 명령이다: `debug` · `safe` · `fast`(`zig build test` 세 모드), `build`(ReleaseSafe CLI · 라이브러리).
  `-Dtarget=<target> -Dcpu=baseline`도 CI처럼 붙인다. 로그는 `zig-out/vm/<os>/<stage>.log`에 남고, 단계마다
  `<stage> rc=N`을 찍는다.
- 보내는 트리는 `git ls-files -co --exclude-standard`(추적 + 무시되지 않은 새 파일)이고, 커밋하지 않은 수정도 시험한다.
  `COPYFILE_DISABLE=1 tar --no-xattrs --no-mac-metadata`로 만든다. 이 설정을 빼면 `._` 파일이 디렉터리 항목 수를
  바꾸고(dev-notes 교차 시험), GNU tar가 `LIBARCHIVE.xattr.com.apple.provenance` 경고를 파일마다 찍는다.
- 시험은 VM 안에서 빌드하고, 교차 빌드한 시험 바이너리를 보내지 않는다. 시험 바이너리에 저장소의 절대 경로가 박혀
  있어서(`build.zig`의 `abs_root_path`, 기대 trace의 경로) 다른 경로에서는 맞지 않는다.
- 다른 PC나 VMPal이 없는 곳에서는 `vmpal not found`를 알리고 종료 코드 2로 끝난다. verify.sh와 CI 워크플로는 건드리지
  않는다.

## OS별

| 키 | 시스템 | Zig | target | 기본 단계 |
| --- | --- | --- | --- | --- |
| `ubuntu` | Ubuntu 26.04.1 Server(터미널 전용), arm64 | aarch64 | `aarch64-linux-gnu` | debug safe fast build |
| `fedora` | Fedora 44(터미널 전용), arm64 | aarch64 | `aarch64-linux-gnu -Dselinux` | debug safe build |
| `windows` | Windows 11 ARM64 | x86_64(에뮬레이터) | `x86_64-windows-gnu` | debug safe build |

- Linux 게스트는 arm64인데 저장소의 `src/test/ffi/test_lib.so`는 x86-64다. 그대로 두면 `Cannot dlopen`으로 FFI
  시험(`cli.test.A stop in a C callback ...`, `behavior_test.test.FFI.`)이 깨진다. 그래서 VM의 사본 위에
  `zig cc -target aarch64-linux-gnu -shared`로 다시 만든다. 저장소의 파일은 그대로 둔다.
- Fedora는 SELinux가 enforcing이라 `-Dselinux` 없이는 tcc가 'mprotect failed: did you mean to configure
  --with-selinux?'로 abort한다(`os.cmd` 인터럽트 시험, behavior 네 조각 등 7단계가 실패했다). CI의 `x86_64-selinux-gnu`
  job과 같은 플래그를 붙이면 통과한다. Fedora는 이 job의 로컬 짝이다.
- Windows on arm64에서는 x86-64 Zig를 Windows의 x64 에뮬레이터로 돌린다. 그러면 Zig가 호스트를 x86-64로 보고 시험
  바이너리를 native로 돌린다. arm64 Zig로 `-Dtarget=x86_64-windows-gnu`를 주면 `std.zig.system.getExternalExecutor`가
  foreign Windows 바이너리를 돌릴 방법이 없다고 본다(Linux · FreeBSD만 qemu, macOS만 Rosetta). CI의 windows-2022와 같은
  target을 시험한다.
- Windows에서 `vmpal exec --cwd`는 절대 경로만 받는다('cwd must be an absolute Windows path', 종료 코드 125). 명령은 홈
  폴더에서 시작하므로 `cmd.exe /d /s /c "cd /d cyber && ..."`로 들어간다.
- Windows 골든 VM에는 PortableGit(Git for Windows의 7-Zip 자동 압축 해제 파일, 설치 마법사 없음)을 `~\git`에 풀고, 단계
  명령의 PATH 앞에 `~\git\bin`을 둔다. `concurrency/scope_spawn_cancel_cmd.cy`가 `os.cmd`로 `sh`를 돌리기 때문이다. CI의
  windows-2022에는 Git for Windows가 있어 `sh`도 있다. `sh`가 없으면 이 시험 하나가 `error.NotFound`로 실패한다(debug
  260/261). `refresh`도 Git이 없으면 깐다.
- Zig는 ziglang.org에서 받고 sha256을 `download/index.json`의 값(스크립트에 적음)과 맞춘다. Zig 버전을 올리면 함께
  고친다. PortableGit은 GitHub 릴리스 자산의 digest와 맞춘다.

## 로컬로 옮기지 않는 것 (원격 CI에 남김)

- x86-64 Linux(`x86_64-linux-gnu`, selinux): 호스트에 Rosetta가 없다. VMPal의 Linux Rosetta도 호스트의 Rosetta가 있어야
  한다. 설치(`softwareupdate --install-rosetta`)는 라이선스 동의가 필요해 사용자가 정할 일이다. x64 Ubuntu
  시스템(`download:ubuntuIntel`)은 전체 에뮬레이션이라 느리다.
- Intel macOS(`x86_64-macos-none`): 같은 이유로 호스트에서 `-frosetta`를 쓸 수 없다. arm64 macOS는 호스트의
  `task verify`가 맡는다.
- MSVC 라이브러리(`x86_64-windows-msvc`): Visual Studio Build Tools와 그 라이선스 동의가 필요하다.
- wasm32-wasi: 호스트의 `task verify`(8 ~ 12단계, wasmtime)가 이미 돌린다.
- Windows Defender 예외(빌드 속도)는 VM의 보안 설정이라 넣지 않았다. 필요하면 사용자가 골든 VM에서 정한다.

## 측정 (2026-12-22 ~ 23, 이 PC)

- Ubuntu: 골든 VM 만들기(다운로드 · 설치 · 갱신)에 약 20분, `setup`(Zig · 캐시 데우기)에 6분 41초가 걸렸다. 복제본에서
  네 단계는 5분 31초 걸렸다(debug 133초, safe 83초, fast 90초, build 16초). 전부 통과했다.
- Fedora: 만들기에 약 15분, 복제본에서 세 단계에 약 4분이 걸렸다(debug 147초, safe 80초, build 15초). `-Dselinux`로 전부
  통과했다.
- Windows 11 ARM64 이미지는 Microsoft 서버에서 78 ~ 260 KB/s로 받았다(회선은 460 Mbps). `vmpal cancel` 뒤 다시
  `start`하면 받은 만큼 이어 받는다. 4.53 GB를 받고 설치하는 데 모두 약 9시간이 걸렸다(2026-12-22 16시 ~ 12-23 1시
  무렵).
- Windows(2026-12-23): `setup`(Zig · PortableGit · 캐시 데우기)에 약 10분이 걸렸다. 복제본에서 세 단계는 7분 30초
  걸렸다(debug 220초, safe 167초, build 34초). 전부 통과했다. x64 에뮬레이션이라 Linux보다 1.5 ~ 2배 느리다.

## 주의

- VMPal 메모리는 호스트 16 GB를 나눠 쓴다. 한 번에 한 OS씩 돌린다(Windows 8 GB, Linux 6 GB). `VM_CPUS` · `VM_MEMORY`는
  복제본만 바꾼다.
- 복제본은 골든 VM이 꺼져 있어야 만들 수 있다. `shell`이나 `refresh` 뒤에는 `stop`을 한다.
- 중단(Ctrl-C)하면 trap이 복제본을 지운다. 남은 복제본은 `vmpal list`에서 `<vm>-run-...`을 찾아
  `vmpal delete <vm> --force --permanently`로 지운다.
- CI의 Windows 러너는 `core.autocrlf=true`로 checkout해서 `.gitattributes`에 `eol=lf`가 없는 파일(`.json` · `.yml` 등)이
  CRLF가 된다. VM에 보내는 tar는 작업 트리 그대로(LF)다. 줄 끝에 민감한 시험은 로컬 VM과 CI의 결과가 다를 수 있다.
- 복제본 하나가 지워지지 않고 남은 적이 있다. 삭제 출력을 버리고 있어 원인은 못 봤다. 정리는 복제본이 없어질 때까지 세
  번 시도하고, 그래도 남으면 지울 명령을 알린다.
