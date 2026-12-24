# `os`: 파일 다루기 함수 보강 (2026-12-04)

상태: 구현됨(2026-12-04). 사용자 결정(2026-12-04, 모두 권장안). karan Files 범주의 예제 초안(복사기, 이름 일괄 바꾸기,
중복 찾기, CSV 정렬, 로그)이 드러낸 빈 곳을 채운다.

## 계기

예제 초안을 쓰다 걸린 것은 다음과 같다.

- 파일 이름을 바꿀 길이 없다(`os.rename` 없음). 이름 일괄 바꾸기나 정리기를 쓸 수 없다.
- `os.copy_file`이 Linux에서 panic했다(F-263).
- 디렉터리 하나를 나열하려면 `iter := dir.iterator()` 뒤에 `while iter.next(&dir)! |e|:`를 써야 한다. `dir`를 두 번 적고
  `for`로 못 돈다.
- 파일 끝에 덧붙이는 모드가 없다. `create_file(p, false)` 뒤 `seek_from_end(0)`은 여러 프로세스가 쓰면 서로 덮는다.
- 중간 디렉터리까지 만들기, 하위까지 지우기, 임시 디렉터리, 수정 시각 설정이 없다.

## 비교

| 할 일 | Rust `std::fs` | Go `os` | Python | Zig `std.fs` |
| --- | --- | --- | --- | --- |
| 이름 바꾸기 | `rename`(덮어씀) | `Rename`(덮어씀) | `os.rename`(Windows는 실패), `os.replace` | `Dir.rename` |
| 디렉터리 나열 | `read_dir`(반복자, 순서 없음) | `ReadDir`(이름순 slice) | `os.listdir` · `scandir`(순서 없음) | `Dir.iterate` |
| 덧붙이기 | `OpenOptions::append` | `O_APPEND` 플래그 | `open(p, 'a')` | `File.seekFromEnd` 또는 `.mode` |
| 중간까지 만들기 | `create_dir_all` | `MkdirAll` | `os.makedirs(exist_ok=True)` | `Dir.makePath` |
| 하위까지 지우기 | `remove_dir_all` | `RemoveAll` | `shutil.rmtree` | `Dir.deleteTree` |
| 임시 디렉터리 | `env::temp_dir` | `TempDir` · `MkdirTemp` | `tempfile.gettempdir` · `mkdtemp` | 없음(테스트용 `tmpDir`) |
| 수정 시각 | `File::set_modified` | `Chtimes` | `os.utime` | `File.updateTimes` |
| 파일 복사 | `copy`(권한도 복사) | 없음(`io.Copy`) | `shutil.copyfile`(내용) · `copy2`(시각도) | `Dir.copyFile` |

## 결정

1. `os.rename(src, dst) -> Error!void`: POSIX는 `rename`, Windows는 `MoveFileExW(MOVEFILE_REPLACE_EXISTING)`을 쓴다.
   대상 파일은 바꿔 넣는다(Rust · Go와 같다). 파일시스템을 건너면 `error.CrossesDevices`다. 복사 후 지우기로 바꾸지
   않는다(Go와 같다).
2. `os.copy_file`은 macOS(`fcopyfile`) · Windows(`CopyFileW`) 밖에서 64 KiB 버퍼로 읽고 쓴다.
   - 내용만 복사한다(Python `copyfile`과 같다). 권한 · 시각은 복사하지 않는다.
   - 대상은 자르지 않고 연다. 원본과 같은 파일인지 본 뒤에 `ftruncate`한다. 같은 파일인지는 inode와 변경 시각으로
     본다(`FileInfo`에 장치 번호가 없다). 같으면 `error.InvalidArgument`다(Python `SameFileError` 자리).
   - 원본이 디렉터리면 `error.IsADirectory`다.
   - Windows는 `CopyFileW`의 판정을 그대로 따른다.
3. Linux의 `O_DIRECTORY` 값도 같이 고쳤다(F-258). `meta.cpu()`로 가른다(aarch64 · arm · thumb 계열 0x4000, 그 밖
   0x10000). 컴파일 타임 `str`에는 `starts_with`가 없어(Linux 실행에서 드러남) 이름을 하나씩 비교한다. arm64 Linux
   컨테이너에서 `modules/os.cy`(walk 포함)가 통과한다.

4. `os.read_dir(path) -> Error![]DirEntry`: 이름(바이트)순으로 돌려주고 `.` · `..`은 없다(Go `ReadDir`). 사용자 결정
   "os.read_dir 추가".
   - 디렉터리를 다 읽은 뒤 돌려주므로 `for`로 돈다. `dir.iterator()`는 큰 디렉터리를 하나씩 읽는 길로 그대로 둔다.
   - 정렬은 대소문자 · 정규화를 보지 않는다(Go와 같다).
   - `kind`는 디렉터리가 알려 주는 값이라 Linux의 일부 파일시스템에서는 `.unknown`이다(문서에 적음).
   - 리뷰(Fable)가 찾은 Windows 결함을 같이 고쳤다. `open_dir`이 디렉터리 속성을 보지 않았다. `FindFirstFileW` ·
     `CreateFileW` 실패를 `none`과 비교했다(실패 값은 -1).
   - 남은 한계: Windows의 `DirIterator`에 `@deinit`이 없어 반복 도중 오류로 빠져나가면 Find 핸들이 남는다. 반복자를
     복사하는 자리(`Walker`의 프레임)가 있어, Windows에서 돌려 보지 않고 소멸자를 더하지 않았다.

5. `OpenMode.append`: 파일이 없으면 만들고 쓰기마다 끝에 붙인다(POSIX `O_WRONLY | O_APPEND | O_CREAT`, Windows
   `FILE_APPEND_DATA` + `OPEN_ALWAYS`). 다른 모드는 전처럼 파일이 있어야 한다.
   - `os.append_file(path, text)` · `os.append_file_bytes(path, bytes)`도 두었다. 이름은 `read_file` · `write_file`의
     텍스트/바이트 짝(`project_os_file_text_bytes.md`)을 따른다. 사용자 결정 "둘 다".
   - `OpenMode`에 case를 더하면 그 위의 빠짐없는 `switch`가 깨지지만 1.0 전이라 허용한다.
   - `O_APPEND`의 원자성은 `write` 호출 하나 단위라 문서도 그만큼만 약속한다. `write_all`은 긴 줄을 여러 번에 쓸 수
     있다(리뷰).
   - Windows는 디렉터리를 파일로 열면 `PermissionDenied`라 `IsADirectory` 단언은 Windows 밖에서만 한다.

6. `os.create_dir_all(path)`: Rust `create_dir_all`처럼 위에서부터 만들지 않는다. `path`를 먼저 만들어 보고 `NotFound`일
   때만 부모로 올라간다.
   - 이미 있는 디렉터리(링크가 가리키는 디렉터리 포함)는 성공이고, 파일은 `error.AlreadyExists`다. 부모를 만드는 사이
     다른 프로세스가 만든 것도 성공이다.
   - 부모는 `/`(Windows는 `\`도)로 자르고 드라이브(`C:`)에서 멈춘다(`path` 모듈은 `/`만 본다).
7. `os.remove_dir_all(path)`: 링크를 따라가지 않는다(Rust와 같다). 경로가 링크면 링크만 지우고, 파일이면
   `error.NotADirectory`다(Go `RemoveAll`은 무엇이든 지우지만 Rust를 따랐다).
   - `read_dir`로 다 읽은 뒤 지운다. 읽는 도중 지우면 항목을 건너뛰는 시스템이 있다.
   - `kind`가 `.unknown`이면 `lstat`(Linux `statx` + `AT_SYMLINK_NOFOLLOW`, Windows 속성)로 본다.
   - 도중에 다른 프로세스가 지운 항목(`NotFound`)은 넘어가고, 다른 오류에서는 멈춘다.
   - Windows의 디렉터리 링크 · junction은 `RemoveDirectoryW`로 지운다.
   - 리뷰(Fable)가 찾아 고친 것:
     - `lnk/`처럼 끝에 구분자가 붙은 링크는 `lstat`이 링크 너머의 디렉터리를 보아 대상 트리를 지웠다(macOS 재현). 이제
       끝 구분자를 떼고 판정한다.
     - 루트(`/`, `C:\`)와 드라이브(`C:`)는 `error.InvalidArgument`로 거부한다. `C:`는 그 드라이브의 현재 디렉터리인데
       자식 경로가 `C:\name`이 된다. Rust · Go는 루트도 지우지만 안전한 쪽을 골랐다.
     - `.` · `..`으로 끝나는 경로도 거부한다. 안을 다 지운 뒤 마지막 `rmdir`이 거절해 반쯤 지운 채 실패했다.
     - UNC 공유 루트(`\\server\share`)는 루트로 보지 않는다(재확인 리뷰가 남긴 비일관성).
     - `create_dir_all`은 `NotFound` 밖의 오류에서도 디렉터리가 있으면 성공이다(Windows 드라이브 루트의
       `ACCESS_DENIED`).
   - 한계:
     - Rust는 `openat` · `unlinkat`으로 경로 바꿔치기 경쟁을 막지만, 여기서는 막지 않고 경로로 하나씩 지운다.
     - Windows에서 읽기 전용 파일(`.git/objects` 등)은 `PermissionDenied`로 멈춘다(속성을 풀지 않는다). 링크가 아닌
       reparse point(OneDrive placeholder 등)도 `.sym_link`로 보아 지우지 못한다(밖을 지우지는 않는다).
     - Windows는 실행으로 확인하지 못했다.

8. `os.temp_dir() -> str`: Rust `env::temp_dir`처럼 확인 없이 경로만 준다. POSIX는 `TMPDIR`(비었으면 `/tmp`), Windows는
   `TMP` · `TEMP` · `USERPROFILE` · `SystemRoot`(`GetTempPathW`의 순서)를 본다. 끝 구분자는 뗀다(macOS의 `TMPDIR`은
   `/`로 끝난다).
9. `os.make_temp_dir(prefix) -> Error!str`: POSIX는 `mkdtemp`를 쓴다(모드 0700, 이름 경쟁 없음). Windows는 시각에서 낸
   16진 꼬리로 `CreateDirectoryW`를 100번까지 시도한다(Go `MkdirTemp`와 같은 꼴). 부모 디렉터리 인자는 두지
   않았다(필요하면 `create_dir`). `prefix`에 구분자가 있으면 `error.InvalidArgument`다.
10. `os.set_file_mtime(path, sec, nsec)`: 인자는 `FileInfo`의 `mtime_sec` · `mtime_nsec`와 같은 정수 꼴이다. `os`는
    `time`을 쓰지 않으므로 `time.unix`로 잇는다.
    - 접근 시각은 `UTIME_OMIT`로 둔다. 링크는 따라간다.
    - Windows는 `FILE_WRITE_ATTRIBUTES` + `FILE_FLAG_BACKUP_SEMANTICS`(디렉터리도)로 열어 `SetFileTime`을 부르고, 100 ns
      단위로 버린다.
    - `nsec`가 0..10^9 밖이면 `error.InvalidArgument`다.
    - 리뷰(Fable) 반영: `prefix`의 NUL은 템플릿을 잘라 `XXXXXX` 없는 이름을 만들었다. 이제 거부한다. Windows는 1601년
      이전과 63비트를 넘는 시각을 거부한다. Windows의 임시 디렉터리 권한은 부모를 따르므로 문서의 설명을 POSIX로
      한정했다.

## 확인

- macOS: `src/test/modules/os_files.cy`(전용 디렉터리 `src/test/assets/os_files_tmp`, `.gitignore`).
- Linux: `zig build cli -Dtarget=<x86_64|aarch64>-linux-gnu -Dcpu=baseline -Doptimize=ReleaseSafe -p <dir>`로 빌드한 뒤
  `docker run --rm --platform linux/<amd64|arm64> ... debian:trixie-slim`에서 `modules/os.cy`와 탐침을
  돌렸다(`project_fork_release_ci.md`).
- Windows는 로컬에서 돌릴 수단이 없다(CI master run).
11. `os.rename_new(src, dst)`: 덮어쓰지 않는 이름 바꾸기다(사용자 결정 2026-12-04, "os.rename_new"). 다른 안은
    `rename`에 `replace bool` 인자를 두는 것과, Python처럼 `rename`을 덮지 않게 하고 `replace`를 따로 두는 것이었다.
    - `bulk_rename` 리뷰가 `rename`으로 파일을 잃는 경로를 재현했다. 대소문자 · 정규화만 다른 두 대상(APFS가 같은
      이름으로 본다), 임시 이름과 같은 대상, 끊어진 링크인 대상이다. 바이트 비교 · `file_exists`로는 못 막는다.
    - macOS는 `renamex_np(RENAME_EXCL)`을 쓴다. 받지 않는 볼륨은 `ENOTSUP` → `error.Unsupported`다.
    - Linux는 `renameat2(RENAME_NOREPLACE)`를 쓴다(glibc 2.28). 받지 않는 파일시스템에서는 커널이 `EINVAL`을 주어
      `error.InvalidArgument`다.
    - Windows는 `MoveFileExW(0)`을 쓴다.
    - 두 경로가 같은 파일이면 macOS는 바꾸고(대소문자만 바꾸기가 된다) Linux는 `error.AlreadyExists`다(둘 다 실행으로
      확인, 리뷰).
    - Rust · Go · Python std에는 없다(Rust `renameat2`는 nix crate).
12. `FileInfo.device`(2026-12-04, `dup_finder` 리뷰): inode는 한 장치 안에서만 유일하다. 그래서 두 볼륨의 같은 inode
    번호를 하드 링크로 오인해 중복을 놓쳤다(HFS+ 이미지 둘로 재현). Rust `MetadataExt::dev` · Go `Stat_t.Dev` · Python
    `st_dev`처럼 `device`를 더했다.
    - macOS는 `st_dev`다. Linux는 statx의 major · minor를 glibc `makedev`로 합친 값이다(`stat`의 `st_dev`, Rust
      `dev()`와 같은 수). Windows는 볼륨 일련번호다.
    - Linux statx는 이제 `STATX_BASIC_STATS`를 요청한다(NFS · FUSE는 요청하지 않은 필드를 갱신하지 않는다, 리뷰).
    - Windows `file_info(path)`는 이제 접근 권한 0과 `FILE_FLAG_BACKUP_SEMANTICS`로 열어 `GetFileInformationByHandle`의
      파일 번호를 `inode`에 채운다. `stat`처럼 링크를 따라가고, 끊어진 링크는 `NotFound`다. 전의
      `GetFileAttributesExW`는 링크를 따라가지 않았다. 있지만 열지 못하는 파일(접근 거부 · 공유 위반)만 전처럼 속성으로
      답하고 `inode` · `device`는 0이다.
    - ReFS의 128비트 ID는 64비트 index로 줄어든다(Go · Rust와 같은 수준).
    - `copy_file`의 같은 파일 검사는 ctime 대신 `(device, inode)`를 쓴다.

13. 링크와 권한(사용자 결정 2026-12-04, Files 마찰): `os.link_info` · `read_link` · `symlink(target, path)` ·
    `set_file_mode(path, mode)`를 두었다. Rust `symlink_metadata` · `read_link` · `os::unix::fs::symlink` ·
    `set_permissions`, Go `Lstat` · `Readlink` · `Symlink` · `Chmod`, Python `lstat` · `readlink` · `symlink` ·
    `chmod`를 보고 정했다.
    - 이름은 Go · Python 쪽(`symlink`)과 `set_file_mtime`(`set_file_*`)에 맞췄다. 인자 순서는 `ln -s`와 셋 모두와 같은
      (대상, 링크)다.
    - `set_file_mode`에 0o7777 밖의 값을 주면 `InvalidArgument`다.
    - Windows의 `symlink`는 Go처럼 대상이 디렉터리면 `SYMBOLIC_LINK_FLAG_DIRECTORY`를 준다(상대 대상은 링크의
      디렉터리에서 본다). 언제나 `ALLOW_UNPRIVILEGED_CREATE`를 주고, 대상의 `/`는 `\`로 바꾼다.
    - Windows의 `read_link`는 `FSCTL_GET_REPARSE_POINT`의 PrintName을 준다. 없으면 SubstituteName에서 `\??\`를 뗀 것을
      준다. junction도 읽는다. 링크가 아닌 경로는 POSIX `EINVAL`처럼 `InvalidArgument`다.
    - Windows의 `set_file_mode`는 Go처럼 읽기 전용 속성만 다룬다. `FileInfo.mode`도 Go의 `0o444` · `0o666`이다.
    - 사용자 Windows PC(x64, Git Bash)에서 `os_files` 테스트(링크 포함)와 junction 탐침으로 확인했다. 그 시험이 Windows
      `copy_file`에 같은 파일 검사가 없던 것(`PermissionDenied`)과 `os.windows.cy`의 컴파일 오류를 잡았다.
    - 리뷰(Windows 실측)에서 고친 것:
      - `set_file_mode`가 링크 자체의 속성을 바꾸었다. 핸들(`SetFileInformationByHandle`)로 대상의 속성을 바꾸게 했다.
      - 디렉터리 위의 `symlink`가 `PermissionDenied`였다. `AlreadyExists`로 고쳤다.
      - `\??\UNC\`를 `\\`로 바꾼다. 빈 대상은 `InvalidArgument`다.
      - 읽기 전용으로 만든 파일을 Windows가 지우지 못했다. 이제 Go처럼 `remove_file` · `remove_dir`이
        `ERROR_ACCESS_DENIED`에서 읽기 전용을 풀고 다시 시도한다(실패하면 속성을 되돌린다).
    - 남은 것: 대상 `C:x`(드라이브의 현재 디렉터리)는 `read_link`가 절대 경로로 돌려준다. `link_info`는 tag를 보지 않아,
      링크 · junction 밖의 reparse point(OneDrive 자리 표시자 등)도 `.sym_link`로 본다.

## 예제가 드러낸 다음 후보 (결정 대기)

Files 예제(`copy_tree` 등)와 그 리뷰에서 나온 마찰이다. 고치지 않고 모아 사용자에게 묻는다. 사용자 결정(2026-12-04):
`!else` void 블록, `link_info` · `symlink` · `chmod`, `Walker.skip` · `Set[T]`, `Wyhash.update` 속도를 고친다(넷 모두).
그다음 예제 범주는 Networking이다.

- (고침 2026-12-04: 문장인 `!else` 블록은 `try`로 바꿔 분석해 끝에 닿아도 된다, `sema_stmt.semaElseBlockStmt`) `void`
  호출의 `x() !else |err|: ...` 블록이 끝에 닿으면 컴파일 오류('An `!else` block must not reach its end.')다. 값을 낼
  것이 없는 호출인데도 `try:` / `else |err|:`로 바꿔야 한다. `os.cy`(`create_dir_all`, `remove_tree`)와
  `copy_tree.cy`에서 세 번 걸렸다.
- (고침 2026-12-04, `Walker.skip`) `Walker`에 하위 트리를 건너뛰는 `skip()`(walkdir `skip_current_dir`, Go `SkipDir`)이
  없어 접두 검사로 우회한다.
- (고침 2026-12-04, core `Set[T]`) `Set[T]`이 없어 `Map[str, bool]`을 쓴다.
- (고침 2026-12-04, 결정 13) 권한 바꾸기(`chmod`)와 링크 읽기 · 만들기(`read_link`, `symlink`)가 없어 권한과 링크를
  옮기지 못한다. `lstat` 꼴의 공개 함수(`link_info`)도 없다(`os.cy` 안에는 private `link_kind`). 그래서 `copy_tree`는
  대상 쪽 링크를 알아보지 못하고 `copy_file`이 링크 너머에 쓸 수 있다(리뷰). `dup_finder`도 d_type이 없는
  파일시스템(`.unknown`)에서 파일을 가리키는 링크를 파일로 센다.
- 사람이 읽는 바이트 크기(`1.5 KiB`) 포매터가 없다.
- (2026-12-13 `e.name()`) `'%{e.kind}'`가 `FileKind.sym_link`처럼 타입 이름을 붙인다(enum 값의 `name()`은 Classes 리뷰
  후보와 같다).
- (2026-12-13 고침, `project_seq_access_args.md`: `--`, 모르는 옵션은 종료 코드 2) `os.parse_args`가 `--`를 모르고,
  모르는 `-x`는 조용히 `rest`로 간다. `rest[0]`이 스크립트 경로다. `dup_finder -min=3`처럼 위치 인자 없이 옵션만 주면
  예제가 옵션을 무시하고 데모로 간다(옵션이 주어졌는지 묻기 어렵다).
- `main`이 돌려준 오류의 trace가 `!` 자리가 아니라 `fn main`을 가리키고 파일 경로도 없다.
- (고침 2026-12-04, 블록 라운드를 Zig로 `Wyhash.rounds`) `Wyhash.update`가 Debug 빌드에서 약 9 MB/s라(바이트 비교는 약
  40 MB/s, `dup_finder` 리뷰) 큰 파일을 해시하는 예제에 느리다. ReleaseSafe(Linux arm64)에서도 20 MiB에 0.5초(약 40
  MB/s)가 걸려 빌드 탓만은 아니다. core의 `update`(48바이트 블록 루프)를 `Wyhash.hash`처럼 Zig 바인딩으로 옮길 후보였다.
  옮긴 뒤 ReleaseFast에서 10 MiB가 252 ms → 3 ms가 되었다.
- `FileInfo`에 `device`가 없었다. 고쳤다(결정 12).
- wasi(wasm32)에서 `os`의 파일 함수가 맞지 않는다(리뷰 2026-12-04, 헤더 · 소스만 읽음, 기존 문제). wasi를 `os`의 지원
  대상으로 삼을지 정해야 한다. `set_file_mtime`의 wasm32 컴파일 오류만 `a902b2b8`에서 고쳤다.
  - `libc.cy`의 `O_*`가 wasi에서 0이다(실제는 `O_RDONLY=0x04000000` 등).
  - errno 번호 체계가 달라 `from_errno`가 틀린 이름을 준다(ENOENT=44).
  - `Stat`이 `void`라 `file_info` · `copy_file`이 컴파일되지 않는다.
  - wasi-libc에 `mkdtemp` 구현이 없다.
  - 미지원 OS의 `AT_FDCWD` · `UTIME_OMIT` · `DefaultDirMode`가 `else => 0`으로 조용히 틀린 값을 낸다(컴파일 오류가
    낫다).
- `Result`에 `is_ok()` · `is_error()`가 없다(Rust `is_ok` · `is_err`). 그래서 실패를 값으로 들고 다니다 묻는 코드가
  `!else` 문장과 플래그 변수로 우회한다(Windows 링크 탐침).
