use c
use meta

-- `fopen`, `fread`, `fwrite`, etc.
#c.include('<stdio.h>')

-- `open`, `fcntl`
#c.include('<fcntl.h>')

-- `access`, `rmdir`, `read`, `write`, `unlink`
#c.include('<unistd.h>')

-- `setenv`, `unsetenv`, `malloc`, `free`, `exit`
#c.include('<stdlib.h>')

-- `nanosleep`, `clock_gettime`
#c.include('<time.h>')

-- `socket`, `connect`, `bind`, `listen`, `accept`, `send`, `recv`, `setsockopt`, `getsockopt`, `getsockname`, `getpeername`
#c.include('<sys/socket.h>')

-- `getaddrinfo`, `freeaddrinfo`
#c.include('<netdb.h>')

-- `poll`
#c.include('<poll.h>')

-- `inet_ntop`
#c.include('<arpa/inet.h>')

-- `sysctlbyname`
#c.include('<sys/sysctl.h>')

#if meta.is_vm_target():
    #c.bind_lib(none)

type size_t = c.size_t
type ssize_t = c.ssize_t
type c_int = c.c_int
type FILE = void

#[cond=meta.system() == .macos]
use macos 'libc.macos.cy'

#[cond=meta.system() == .linux]
use linux 'libc.linux.cy'

type clockid_t = switch meta.system():
    case .macos => i32
    case .linux => r32
    else => void

type fd_t = switch meta.system():
    case .macos => i32
    case .linux => i32
    case .wasi => i32
    else => void

type pid_t = switch meta.system():
    case .macos => i32
    case .linux => i32
    else => void

type cpu_set_t = switch meta.system():
    case .linux => linux.cpu_set_t
    else => void

type mode_t = switch meta.system():
    case .macos => i16
    case .linux => r32
    case .wasi => r32
    else => void

--| Default mode when creating a directory.
const DefaultDirMode mode_t = switch meta.system():
    case .macos => 0o755
    case .linux => 0o755
    else => 0

--| Default mode when creating a file.
const DefaultFileMode mode_t = switch meta.system():
    case .macos => 0o666
    case .linux => 0o666
    else => 0

type O = switch meta.system():
    case .macos => i32
    case .linux => r32
    case .wasi => r32
    else => void

-- TODO: packed structs would improve ergonomics of many of these system config types.
const O_RDONLY O = switch meta.system():
    case .macos => 0x0000
    case .linux => 0x0000
    else => 0
const O_WRONLY O = switch meta.system():
    case .macos => 0x0001
    case .linux => 0x0001
    else => 0
const O_RDWR O = switch meta.system():
    case .macos => 0x0002
    case .linux => 0x0002
    else => 0
const O_NONBLOCK O = switch meta.system():
    case .macos => 0x0004
    case .linux => 0x0800
    else => 0
const O_CREAT O = switch meta.system():
    case .macos => 0x0200
    case .linux => 0x0040
    else => 0
const O_TRUNC O = switch meta.system():
    case .macos => 0x0400
    case .linux => 0x0200
    else => 0
const O_CLOEXEC O = switch meta.system():
    case .macos => 0x1000000
    case .linux => 0x80000
    else => 0
-- On Linux the value of `O_DIRECTORY` differs between x86 and arm (F-258).
const linux_arm = meta.cpu() == 'aarch64' or meta.cpu() == 'aarch64_be' or meta.cpu() == 'arm' or meta.cpu() == 'armeb' or
    meta.cpu() == 'thumb' or meta.cpu() == 'thumbeb'
const O_DIRECTORY O = switch meta.system():
    case .macos => 0x100000
    case .linux => if (linux_arm) 0x4000 else 0x10000
    else => 0
const O_APPEND O = switch meta.system():
    case .macos => 0x0008
    case .linux => 0x0400
    else => 0

type off_t = switch meta.system():
    case .macos => i64
    case .linux => i64
    else => i64

const PATH_MAX = switch meta.system():
    case .macos => 1024
    case .linux => 4096
    else => 0

type Stat = switch meta.system():
    case .macos => macos.Stat
    case .linux => linux.Stat
    else => void

type wasi_timespec cstruct:
    sec  i64
    nsec isize

type timespec = switch meta.system():
    case .macos => macos.timespec
    case .linux => linux.timespec
    case .wasi => wasi_timespec
    else => void

--| The `errno` of the calling thread. Read it right after the call that failed.
--| It is a function because an extern global `errno` was bound only once, to the `errno` of the thread that loaded the
--| module. A spawned thread then read the main thread's code (a `connect` on a worker failed with `EINVAL`).
fn errno() -> c_int:
    #if meta.system() == .macos:
        return macos.__error().*
    #else meta.system() == .linux:
        return linux.__errno_location().*
    #else:
        return 0

-- The numbers up to 34 are the same on Linux and macOS. The others are in `libc.linux.cy` and `libc.macos.cy`.
const EPERM  = c_int(1)
const ENOENT = c_int(2)
const EINTR  = c_int(4)
const EBADF  = c_int(9)
const ENOMEM = c_int(12)
const EACCES = c_int(13)
const EFAULT = c_int(14)
const EBUSY  = c_int(16)
const EEXIST = c_int(17)
const EXDEV  = c_int(18)
const ENODEV = c_int(19)
const ENOTDIR = c_int(20)
const EISDIR = c_int(21)
const EINVAL = c_int(22)
const ENFILE = c_int(23)
const EMFILE = c_int(24)
const ENOSPC = c_int(28)
const EROFS  = c_int(30)
const EPIPE  = c_int(32)

-- For the `*at` functions: the current directory.
const AT_FDCWD fd_t = switch meta.system():
    case .macos => -2
    case .linux => -100
    -- wasi-libc `__header_fcntl.h`.
    case .wasi => -2
    else => 0

-- A `nsec` of `utimensat` that keeps the time as it is.
const UTIME_OMIT = switch meta.system():
    case .macos => -2
    case .linux => 0x3ffffffe
    -- wasi-libc `__header_sys_stat.h`.
    case .wasi => -2
    else => 0

-- Sockets: the numbers that Linux and macOS share. The others are in `libc.linux.cy` and `libc.macos.cy`.
type socklen_t = r32
const AF_UNSPEC = c_int(0)
const AF_UNIX = c_int(1)
const AF_INET = c_int(2)
const SOCK_STREAM = c_int(1)
const SOCK_DGRAM = c_int(2)
const AI_PASSIVE = c_int(1)
const F_GETFL = c_int(3)
const F_SETFL = c_int(4)
const F_SETFD = c_int(2)
const FD_CLOEXEC = c_int(1)
const POLLIN = i16(0x1)
const POLLOUT = i16(0x4)

type addrinfo = switch meta.system():
    case .macos => macos.addrinfo
    case .linux => linux.addrinfo
    else => void

type timeval = switch meta.system():
    case .macos => macos.timeval
    case .linux => linux.timeval
    else => void

type pollfd cstruct:
    fd      c_int
    events  i16
    revents i16

type nfds_t = switch meta.system():
    case .macos => r32
    case .linux => r64
    else => r64

#[extern]
fn socket(domain c_int, kind c_int, protocol c_int) -> c_int

#[extern]
fn connect(fd c_int, addr Ptr[void], len socklen_t) -> c_int

#[extern]
fn bind(fd c_int, addr Ptr[void], len socklen_t) -> c_int

#[extern]
fn listen(fd c_int, backlog c_int) -> c_int

#[extern]
fn accept(fd c_int, addr Ptr[void], len Ptr[socklen_t]) -> c_int

#[extern]
fn shutdown(fd c_int, how c_int) -> c_int

#[extern]
fn send(fd c_int, buf Ptr[void], len size_t, flags c_int) -> ssize_t

#[extern]
fn recv(fd c_int, buf Ptr[void], len size_t, flags c_int) -> ssize_t

#[extern]
fn sendto(fd c_int, buf Ptr[void], len size_t, flags c_int, addr Ptr[void], addrlen socklen_t) -> ssize_t

#[extern]
fn recvfrom(fd c_int, buf Ptr[void], len size_t, flags c_int, addr Ptr[void], addrlen Ptr[socklen_t]) -> ssize_t

type iovec cstruct:
    base Ptr[void]
    len  size_t

-- `msg` is the `msghdr` of `libc.linux.cy` or `libc.macos.cy`.
#[extern]
fn recvmsg(fd c_int, msg Ptr[void], flags c_int) -> ssize_t

#[extern]
fn setsockopt(fd c_int, level c_int, name c_int, val Ptr[void], len socklen_t) -> c_int

#[extern]
fn getsockopt(fd c_int, level c_int, name c_int, val Ptr[void], len Ptr[socklen_t]) -> c_int

#[extern]
fn getsockname(fd c_int, addr Ptr[void], len Ptr[socklen_t]) -> c_int

#[extern]
fn getpeername(fd c_int, addr Ptr[void], len Ptr[socklen_t]) -> c_int

#[extern]
fn getaddrinfo(node Ptr[byte], service Ptr[byte], hints Ptr[addrinfo], res Ptr[Ptr[addrinfo]]) -> c_int

#[extern]
fn freeaddrinfo(res Ptr[addrinfo]) -> void

#[extern]
fn poll(fds Ptr[pollfd], n nfds_t, timeout c_int) -> c_int

#[extern]
fn inet_ntop(af c_int, src Ptr[void], dst Ptr[byte], size socklen_t) -> Ptr[byte]

#[extern]
fn if_nametoindex(name Ptr[byte]) -> r32

#[extern]
fn if_indextoname(index r32, name Ptr[byte]) -> Ptr[byte]

const SEEK_SET = c_int(0)
const SEEK_CUR = c_int(1)
const SEEK_END = c_int(2)

#[extern]
fn access(pathname Ptr[byte], mode c_int) -> c_int

#[extern]
fn chdir(path Ptr[byte]) -> c_int 

#[extern]
fn clock_gettime(clockid clockid_t, tp Ptr[timespec]) -> c_int

#[extern]
fn close(fd fd_t) -> c_int

#[extern]
fn exit(status c_int) -> never

#[extern]
fn fclose(stream Ptr[FILE]) -> c_int

#[extern]
fn fcntl(fd fd_t, op c_int, arg c.variadic) -> c_int

#[extern]
fn feof(stream Ptr[FILE]) -> c_int

#[extern]
fn ferror(stream Ptr[FILE]) -> c_int

#[extern]
fn fopen(path Ptr[byte], mode Ptr[byte]) -> Ptr[FILE]

#[extern]
fn fread(ptr Ptr[void], size size_t, n size_t, stream Ptr[FILE]) -> size_t

#[extern]
fn free(ptr Ptr[void]) -> void

#[cond=meta.system() != .macos or meta.cpu() != 'x86_64', extern]
fn fstat(fd fd_t, statbuf Ptr[void]) -> c_int

-- x86_64 macOS keeps the legacy inode layout behind `fstat`/`stat`.
-- `Stat` describes the 64-bit layout, which the `$INODE64` symbols fill.
#[cond=meta.system() == .macos and meta.cpu() == 'x86_64', extern='fstat$INODE64']
fn fstat(fd fd_t, statbuf Ptr[void]) -> c_int

#[extern]
fn fwrite(ptr Ptr[void], size size_t, n size_t, stream Ptr[FILE]) -> size_t

#[extern]
fn ftruncate(fd fd_t, length off_t) -> c_int

#[extern]
fn getcwd(buf Ptr[byte], size size_t) -> Ptr[byte]

#[extern]
fn getenv(name Ptr[byte]) -> Ptr[byte]

#[extern]
fn lseek(fd fd_t, offset off_t, whence c_int) -> off_t

#[extern]
fn malloc(size size_t) -> Ptr[void]

#[extern]
fn mkdir(pathname Ptr[byte], mode mode_t) -> c_int

#[extern]
fn mkdtemp(template Ptr[byte]) -> Ptr[byte]

#[extern]
fn nanosleep(duration Ptr[timespec], rem Ptr[timespec]) -> c_int

#[extern]
fn open(pathname Ptr[byte], flags O, mode c.variadic) -> c_int

#[extern]
fn openat(dirfd fd_t, pathname Ptr[byte], flags O, mode c.variadic) -> c_int

#[extern]
fn printf(format Ptr[byte], args c.variadic) -> c_int

#[extern]
fn read(fd fd_t, buf Ptr[void], count size_t) -> ssize_t

#[extern]
fn readlink(path Ptr[byte], buf Ptr[byte], bufsiz size_t) -> ssize_t

#[extern]
fn symlink(target Ptr[byte], linkpath Ptr[byte]) -> c_int

#[extern]
fn chmod(pathname Ptr[byte], mode mode_t) -> c_int

#[extern]
fn rename(oldpath Ptr[byte], newpath Ptr[byte]) -> c_int

#[extern]
fn rmdir(pathname Ptr[byte]) -> c_int

#[extern]
fn setenv(name Ptr[byte], value Ptr[byte], overwrite c_int) -> c_int

#[cond=meta.system() != .macos or meta.cpu() != 'x86_64', extern]
fn lstat(pathname Ptr[byte], statbuf Ptr[Stat]) -> c_int

#[cond=meta.system() == .macos and meta.cpu() == 'x86_64', extern='lstat$INODE64']
fn lstat(pathname Ptr[byte], statbuf Ptr[Stat]) -> c_int

#[cond=meta.system() != .macos or meta.cpu() != 'x86_64', extern]
fn stat(pathname Ptr[byte], statbuf Ptr[Stat]) -> c_int

#[cond=meta.system() == .macos and meta.cpu() == 'x86_64', extern='stat$INODE64']
fn stat(pathname Ptr[byte], statbuf Ptr[Stat]) -> c_int

#[extern]
fn unlink(pathname Ptr[byte]) -> c_int

#[extern]
fn unsetenv(name Ptr[byte]) -> c_int

#[extern]
fn utimensat(dirfd fd_t, pathname Ptr[byte], times Ptr[timespec], flags c_int) -> c_int

#[extern]
fn write(fd fd_t, buf Ptr[void], count size_t) -> ssize_t
