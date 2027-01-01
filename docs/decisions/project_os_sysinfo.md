# `os` 시스템 정보 (2027-01-01)

계획 `docs/specs/2026-12-31-std-node-bun-plan.md` 3.7.

## 비교

| | 켜진 시간 | 메모리 | 프로세스 RSS | 디스크 | 부하 | 사용자 |
| --- | --- | --- | --- | --- | --- | --- |
| Node | `os.uptime()` 초(실수) | `os.totalmem()` · `freemem()` | `process.memoryUsage().rss` | `fs.statfs` 블록 수 | `os.loadavg()`, Windows는 `[0,0,0]` | `os.userInfo()` 없으면 던짐 |
| Bun | Node와 같음 | 같음 | 같음 | 같음 | 같음 | 같음 |
| Python | `time.clock_gettime(CLOCK_BOOTTIME)` 등 | 표준에 없음(psutil `virtual_memory`) | `resource.getrusage`는 최대값뿐 | `shutil.disk_usage` 바이트 | `os.getloadavg()`, Windows는 없음 | `getpass.getuser()` 환경 변수 먼저 |
| Go | 없음 | 없음 | 없음 | `syscall.Statfs` | 없음 | `os/user.Current()` |
| Rust | 없음(`sysinfo` 크레이트) | 같음 | 같음 | 같음 | 같음 | 없음 |
| Zig · Nim | 없음 | 없음 | 없음 | 없음 | 없음 | 없음 |

## 정한 것

1. 모두 `os`에 둔다. 새 코드는 Zig 바인딩 둘(`_sys_info`, `_user_name`, `src/std/os_sysinfo.zig`)과 `os.cy` 130줄 남짓이라
   `use os`의 시작 비용에 보이지 않는다. 그래서 따로 `sys` 모듈을 두지 않았다.
2. 숫자는 바이트와 초인 `int`다. Node의 `fs.statfs`처럼 블록 수를 주면 곱하는 일을 스크립트가 한다. `uptime`은
   Duration이 아니라 초다. `os`가 `time`을 쓰지 않아서이고, 켜진 시간은 초보다 잘게 볼 일이 드물다.
3. `uptime` · `memory` · `process_memory` · `disk_usage`는 `Error!`이다. WASI는 `error.Unsupported`다. `load_avg`는
   `?LoadAvg`이고 Windows는 `none`이다. Node처럼 0을 주면 부하가 없는 것과 가릴 수 없다. `user`는 실패하지 않는다.
   이름을 모르면 `''`이고, Windows의 `uid` · `gid`는 `none`이다.
4. 체제마다 읽는 곳:
   - Linux: libc 없이 `/proc/meminfo`(`MemAvailable`, 없으면 `MemFree + Cached`), `/proc/self/statm`, `/proc/loadavg`,
     `CLOCK_BOOTTIME`, `statfs` 시스템 호출(`f_frsize` 단위, `df`와 같다).
   - macOS: `kern.boottime`, `hw.memsize`, `host_statistics64`(available은 psutil처럼 free + inactive 페이지),
     `task_info(MACH_TASK_BASIC_INFO)`, `statfs`(x86_64는 `statfs$INODE64`), `getloadavg`.
   - Windows: `GetTickCount64`, `GlobalMemoryStatusEx`, `K32GetProcessMemoryInfo`(working set),
     `GetDiskFreeSpaceExW`.
5. `memory`는 기계 전체의 것이다. 컨테이너의 cgroup 한도는 읽지 않고 문서에 적었다(Node `os.totalmem`과 같다).
   한도가 필요하면 나중에 `os.memory_limit` 같은 것을 따로 둔다.
6. `user`의 이름은 사용자 DB(`getpwuid_r`)를 먼저 보고, 없을 때만 `USER`, `LOGNAME`을 본다. 환경 변수를 먼저 보는
   Python `getpass`와 달리, `sudo -E`나 바뀐 환경에 속지 않게 하려는 것이다. Windows는 `USERNAME`이다.
7. 리뷰에서 고친 것:
   - Windows의 `GetDiskFreeSpaceExW`는 디렉터리만 받는다. 파일이면(`ERROR_DIRECTORY`) 부모 디렉터리로 다시 묻는다
     (CPython `shutil.disk_usage`와 같다).
     경로가 구분자로 끝나면(`file/`) 디렉터리를 가리키므로 다시 묻지 않고 POSIX처럼 `error.NotADirectory`다.
   - NUL이 든 경로는 잘리지 않고 `error.InvalidArgument`다.
   - 경로 중간이 파일이면 POSIX는 `error.NotADirectory`다. Windows는 이를 `ERROR_PATH_NOT_FOUND`로만 알려 주어
     `error.NotFound`다(같은 경로의 `read_file` · `read_dir`도 그렇다). 2027-01-01 Windows PC에서 확인했다.
   - `/proc`이 없는 Linux는 `NotFound`가 아니라 `error.Unsupported`다.
   - Linux `statfs` 구조체는 x86_64 · aarch64 · riscv64 · loongarch64의 것이라 그 밖의 아키텍처는 `Unsupported`다.
   - macOS 페이지 수에는 커널 페이지 크기(`host_page_size`)를 곱한다. Rosetta의 x86_64 프로세스도 16 KiB다.
