# Windows의 긴 경로 (2027-01-01)

상태: 구현됨. 사용자 결정(2027-01-01): "go with the \\?\ prefix plus the manifest".

## 문제

Windows PC 점검에서 `os.create_dir_all`이 330자 경로에 'error.NotFound'를 냈다. `os`의 파일 함수는 `kernel32`의
`CreateDirectoryW` · `CreateFileW` 같은 Win32 함수를 부르고, 이들은 `\\?\` 접두어가 없으면 경로를 260자
(`MAX_PATH`, `CreateDirectoryW`는 248자)에서 끊는다. 이 PC는 레지스트리 `LongPathsEnabled`가 1이지만, 프로그램이
매니페스트로 `longPathAware`를 밝히지 않으면 그 설정도 먹지 않는다. `node_modules`나 빌드 산출물처럼 깊은 트리를
도는 스크립트가 부딪히고, 'NotFound'라서 원인을 알기 어렵다.

## 비교

| | 방법 | 레지스트리 설정 없이 |
| --- | --- | --- |
| Go | `os` 안에서 `fixLongPath`: 248자 이상 절대 경로에 `\\?\` | 된다 |
| Rust | `std::sys::path::maybe_verbatim`: 짧은 절대 경로 말고는 `GetFullPathNameW` 뒤 248자 이상이면 `\\?\` | 된다 |
| Node | `node.exe` 매니페스트의 `longPathAware`, libuv가 일부 접두어 | 설정이 켜져야 한다 |
| Python | `python.exe` 매니페스트의 `longPathAware` | 설정이 켜져야 한다 |

## 결정

둘 다 한다.

1. `os.windows.cy`의 `pathToUtf16Le(path)`: Win32 함수에 넘기는 경로를 만든다. Rust처럼 248자 미만의 절대 경로
   (`C:\...` · `\\server\...`, `/`도)와 이미 접두어가 있는 경로(`\\?\` · `\??\` · `\\.\`)는 그대로 둔다. 나머지는
   `GetFullPathNameW`로 절대 경로로 만들고(`/` → `\`, `.` · `..` 처리, 상대 경로는 현재 디렉터리에 붙임), 그 길이가
   248 이상일 때만 `\\?\`(공유 폴더는 `\\?\UNC\`)를 붙인다. 짧은 상대 경로도 현재 디렉터리가 길면 절대 경로가
   260을 넘으므로 길이는 절대 경로로 잰다. `GetFullPathNameW`가 실패하면(빈 경로 등) 원래 경로를 넘겨 Win32 함수가
   전과 같은 오류를 내게 한다.
2. Zig로 쓴 `os.disk_usage`(`os_sysinfo.zig`)와 `os.watch`(`os_watch.zig`)는 같은 규칙의 `src/std/win_path.zig`
   `prefixedW`를 쓴다. `os.watch`는 감시 디렉터리 아래 이름을 붙여 보므로(`isDir`) 디렉터리가 짧아도 늘 접두어를
   붙인다. `\\?\` 경로는 겹친 구분자를 줄이지 않으므로 루트(`C:\`) 뒤에는 구분자를 더하지 않는다.
3. `cyber.exe` · `cyber-lsp.exe`에 `src/cyber.manifest`(`longPathAware`만)를 넣는다(`build.zig`의
   `setWin32Manifest`, Zig의 `win32_manifest`). 접두어를 받지 않는 `SetCurrentDirectoryW`(`os.chdir`)는 사용자가 Windows의 긴
   경로 설정을 켰을 때만 260자를 넘는다. `os.cmd(...).dir(path)`는 설정과 매니페스트가 있어도 260자 아래여야 한다.
   `CreateProcessW`가 그보다 긴 작업 디렉터리에서 프로그램을 시작하지 않는다(매니페스트가 있는 `cyber.exe`를
   자식으로 불러도 'error.NotFound').

접두어를 붙이지 않는 곳:

- `os.resolve_path`: 결과가 사용자에게 보이는 경로라 `\\?\`가 붙으면 안 된다. `GetFullPathNameW`는 긴 입력도 받는다.
- `os.cwd` · `os.chdir`, 환경 변수 이름 · 값.
- `os.symlink`의 대상: 링크에 그대로 적히므로 상대 대상이 상대로 남아야 한다. 링크 경로에는 붙인다.

## 확인 (2027-01-01, Windows 11 PC)

- 매니페스트 있는 빌드와 일부러 뺀 빌드 모두에서 330자 경로의 `create_dir_all` · `write_file` · `read_file` ·
  `append_file` · `file_info` · `copy_file` · `rename` · `rename_new` · `set_file_mtime` · `access_file` · `read_dir` ·
  `create_dir` · `remove_dir` · `remove_file` · `disk_usage` · `remove_dir_all`, `os.watch`가 된다. 절대 경로(`\` · `/`),
  상대 경로, 짧은 상대 경로 + 긴 현재 디렉터리, UNC(`\\localhost\C$\...`) 모두. 고치기 전 빌드는 'NotFound'.
- `os.chdir`는 매니페스트 있는 빌드(이 PC는 설정이 켜져 있음)에서 287자 디렉터리로 바뀌고, 뺀 빌드는
  'error.NameTooLong'이다.
- 빈 경로, 없는 경로, `nul`, `C:`, `build.zig/`의 오류는 그대로다. 달라진 것 하나: 255자를 넘는 이름 하나는 전에
  'error.NotFound'(경로가 길어서)였고 이제 'error.InvalidArgument'다(`\\?\` 경로에서 Windows가
  `ERROR_INVALID_NAME`을 준다). POSIX는 'error.NameTooLong'이다.
- 테스트: `src/test/modules/os_long_path.cy`(모든 체제).
