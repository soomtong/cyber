# `os`: 파일 다루기 함수 보강 (2026-12-04)

상태: 진행 중. 사용자 결정(2026-12-04, 모두 권장안). karan Files 범주 예제 초안(복사기, 이름 일괄 바꾸기, 중복 찾기,
CSV 정렬, 로그)이 드러낸 빈 곳.

## 계기

예제 초안을 쓰다 걸린 것:

- 파일 이름을 바꿀 길이 없다(`os.rename` 없음). 이름 일괄 바꾸기 · 정리기가 쓸 수 없다.
- `os.copy_file`이 Linux에서 panic했다(F-263).
- 디렉터리 하나를 나열하려면 `iter := dir.iterator()` 뒤 `while iter.next(&dir)! |e|:`. `dir`를 두 번 적고 `for`로 못 돈다.
- 파일 끝에 덧붙이는 모드가 없다. `create_file(p, false)` 뒤 `seek_from_end(0)`은 여러 프로세스가 쓰면 서로 덮는다.
- 중간 디렉터리까지 만들기 · 하위까지 지우기 · 임시 디렉터리 · 수정 시각 설정이 없다.

## 비교

| 할 일 | Rust `std::fs` | Go `os` | Python | Zig `std.fs` |
| --- | --- | --- | --- | --- |
| 이름 바꾸기 | `rename`(덮어씀) | `Rename`(덮어씀) | `os.rename`(Windows는 실패), `os.replace` | `Dir.rename` |
| 디렉터리 나열 | `read_dir`(반복자, 순서 없음) | `ReadDir`(이름순 슬라이스) | `os.listdir` · `scandir`(순서 없음) | `Dir.iterate` |
| 덧붙이기 | `OpenOptions::append` | `O_APPEND` 플래그 | `open(p, 'a')` | `File.seekFromEnd` 또는 `.mode` |
| 중간까지 만들기 | `create_dir_all` | `MkdirAll` | `os.makedirs(exist_ok=True)` | `Dir.makePath` |
| 하위까지 지우기 | `remove_dir_all` | `RemoveAll` | `shutil.rmtree` | `Dir.deleteTree` |
| 임시 디렉터리 | `env::temp_dir` | `TempDir` · `MkdirTemp` | `tempfile.gettempdir` · `mkdtemp` | 없음(테스트용 `tmpDir`) |
| 수정 시각 | `File::set_modified` | `Chtimes` | `os.utime` | `File.updateTimes` |
| 파일 복사 | `copy`(권한도 복사) | 없음(`io.Copy`) | `shutil.copyfile`(내용) · `copy2`(시각도) | `Dir.copyFile` |

## 결정

1. `os.rename(src, dst) -> Error!void`. POSIX `rename`, Windows `MoveFileExW(MOVEFILE_REPLACE_EXISTING)`. 대상 파일은
   바꿔 넣는다(Rust · Go와 같다). 파일시스템을 건너면 `error.CrossesDevices`. 복사 후 지우기로 바꾸지 않는다(Go와 같다).
2. `os.copy_file`은 macOS(`fcopyfile`) · Windows(`CopyFileW`) 밖에서 64 KiB 버퍼로 읽고 쓴다. 내용만 복사한다(Python
   `copyfile`과 같다). 권한 · 시각은 복사하지 않는다. 대상은 자르지 않고 연 뒤 원본과 같은 파일인지(inode와 변경 시각,
   `FileInfo`에 장치 번호가 없다) 보고 `ftruncate`한다. 같으면 `error.InvalidArgument`(Python `SameFileError` 자리). 원본이
   디렉터리면 `error.IsADirectory`. Windows는 `CopyFileW`의 판정 그대로.
3. F-258을 같이 고쳤다: Linux의 `O_DIRECTORY`를 `meta.cpu()`로 가른다(aarch64 · arm · thumb 계열 0x4000, 그 밖 0x10000).
   컴파일 타임 `str`에는 `starts_with`가 없어(Linux 실행에서 드러남) 이름을 하나씩 비교한다. arm64 Linux
   컨테이너에서 `modules/os.cy`(walk 포함)가 통과한다.

4. `os.read_dir(path) -> Error![]DirEntry`, 이름(바이트)순, `.` · `..` 없음(Go `ReadDir`). 디렉터리를 다 읽은 뒤 돌려주므로
   `for`로 돈다. `dir.iterator()`는 큰 디렉터리를 하나씩 읽는 길로 그대로 둔다. 정렬은 대소문자 · 정규화를 보지 않는다(Go와
   같다). 사용자 결정 "os.read_dir 추가". `kind`는 디렉터리가 알려 주는 값이라 Linux의 일부 파일시스템에서는 `.unknown`이다
   (문서에 적음).
   - 리뷰(Fable)가 찾은 Windows 결함을 같이 고쳤다: `open_dir`이 디렉터리 속성을 보지 않았고, `FindFirstFileW` ·
     `CreateFileW` 실패를 `none`과 비교했다(실패 값은 -1).
   - 남은 한계: Windows의 `DirIterator`에 `@deinit`이 없어 반복 도중 오류로 빠져나가면 Find 핸들이 남는다. 반복자를 복사하는
     자리(`Walker`의 프레임)가 있어 Windows에서 돌려 보지 않고 소멸자를 더하지 않았다.

5. `OpenMode.append`: 없으면 만들고 쓰기마다 끝에 붙인다(POSIX `O_WRONLY | O_APPEND | O_CREAT`, Windows
   `FILE_APPEND_DATA` + `OPEN_ALWAYS`). 다른 모드는 전처럼 파일이 있어야 한다. `os.append_file(path, text)` ·
   `os.append_file_bytes(path, bytes)`는 `read_file` · `write_file`의 텍스트/바이트 이름 짝(`project_os_file_text_bytes.md`)을
   따른다. 사용자 결정 "둘 다". `OpenMode`에 갈래를 더하는 것은 그 위의 빠짐없는 `switch`를 깨지만 1.0 전이라 허용.
   `O_APPEND`의 원자성은 `write` 호출 하나 단위라 문서도 그만큼만 약속한다(`write_all`은 긴 줄을 여러 번에 쓸 수 있다, 리뷰).
   Windows는 디렉터리를 파일로 열면 `PermissionDenied`라 `IsADirectory` 단언은 Windows 밖에서만.

남은 결정(사용자 답, 구현 순서대로 채운다):

- `os.create_dir_all`, `os.remove_dir_all`, `os.temp_dir` · `os.make_temp_dir`, `os.set_file_mtime`.

## 확인

- macOS: `src/test/modules/os_files.cy`(전용 디렉터리 `src/test/assets/os_files_tmp`, `.gitignore`).
- Linux: `zig build cli -Dtarget=<x86_64|aarch64>-linux-gnu -Dcpu=baseline -Doptimize=ReleaseSafe -p <dir>` 뒤
  `docker run --rm --platform linux/<amd64|arm64> ... debian:trixie-slim`에서 `modules/os.cy` · 탐침(`project_fork_release_ci.md`).
- Windows는 로컬에서 돌릴 수단이 없다(CI master run).
