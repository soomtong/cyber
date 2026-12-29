use lc 'libc'
use c
use meta

#if meta.is_vm_target():
    #c.bind_lib(none)

const CLOCK_REALTIME lc.clockid_t = 0
const CLOCK_MONOTONIC lc.clockid_t = 1
const CLOCK_BOOTTIME lc.clockid_t = 7

type dev_t = r64
type uid_t = r32
type gid_t = r32

type Stat cstruct:
    dev   dev_t
    __dev_padding r32
    __ino_truncated r32
    mode  r32
    nlink r32
    uid   uid_t
    gid   gid_t
    rdev  dev_t
    __rdev_padding r32
    size  lc.off_t
    blksize i32
    blocks  i64
    atim   timespec
    mtim   timespec
    ctim   timespec
    ino   r64

-type ssize_t = c.ssize_t
-type c_int = c.c_int

type timespec cstruct:
    sec  ssize_t
    nsec ssize_t

type statx_t cstruct:
    mask r32
    blksize r32
    attributes r64
    nlink r32
    uid uid_t
    gid gid_t
    mode r16
    __pad1 r16
    ino r64
    size r64
    blocks r64
    attributes_mask r64
    atime statx_timestamp
    btime statx_timestamp
    ctime statx_timestamp
    mtime statx_timestamp
    rdev_major r32
    rdev_minor r32
    dev_major r32
    dev_minor r32
    __pad2 [14]r64

type statx_timestamp cstruct:
    sec i64
    nsec r32
    __pad1 r32
	
-- `rename` that fails with `EEXIST` when `newpath` is there (glibc 2.28, `<stdio.h>`).
#[extern]
fn renameat2(olddirfd c.c_int, oldpath Ptr[byte], newdirfd c.c_int, newpath Ptr[byte], flags c.c_uint) -> c.c_int

const RENAME_NOREPLACE = c.c_uint(0x1)

#[extern]
fn statx(dirfd c.c_int, path Ptr[byte], flags c.c_int, mask c.c_uint, statxbuf Ptr[statx_t]) -> c.c_int

const STATX_TYPE c.c_uint = 0x0001
const STATX_MODE c.c_uint = 0x0002
const STATX_ATIME c.c_uint = 0x0020
const STATX_MTIME c.c_uint = 0x0040
const STATX_CTIME c.c_uint = 0x0080
-- Asks for every field of `stat`. A file system such as NFS or FUSE does not refresh a field that was not asked for.
const STATX_BASIC_STATS c.c_uint = 0x07ff

const AT_FDCWD lc.fd_t = -100
const AT_EMPTY_PATH lc.fd_t = 0x1000
const AT_SYMLINK_NOFOLLOW lc.fd_t = 0x100

const IFMT   = r16(0o170000)
const IFIFO  = r16(0o010000)
const IFCHR  = r16(0o020000)
const IFDIR  = r16(0o040000)
const IFBLK  = r16(0o060000)
const IFREG  = r16(0o100000)
const IFLNK  = r16(0o120000)
const IFSOCK = r16(0o140000)

const CPU_SETSIZE = 128
type cpu_set_t = [CPU_SETSIZE / 8]c.size_t

#[extern]
fn getdents64(fd lc.fd_t, dirp Ptr[void], count c.size_t) -> c.ssize_t

type dirent64 cstruct:
    ino     r64
    off     r64
    reclen  r16
    type    byte
    name    byte

const DT_UNKNOWN = byte(0)
const DT_FIFO    = byte(1)
const DT_CHR     = byte(2)
const DT_DIR     = byte(4)
const DT_BLK     = byte(6)
const DT_REG     = byte(8)
const DT_LNK     = byte(10)
const DT_SOCK    = byte(12)

#[extern]
fn sched_getaffinity(pid lc.pid_t, cpusetsize c.size_t, mask Ptr[cpu_set_t]) -> c.c_int

-- errno numbers that differ from Linux to macOS (`lc.EPERM` and the others up to 34 are in `libc.cy`).
const EAGAIN = c_int(11)
const ENAMETOOLONG = c_int(36)
const ENOSYS = c_int(38)
const ENOTEMPTY = c_int(39)
const ENOTSUP = c_int(95)
const ETIMEDOUT = c_int(110)
const ECONNREFUSED = c_int(111)
const EINPROGRESS = c_int(115)
const EADDRINUSE = c_int(98)
const EADDRNOTAVAIL = c_int(99)
const ENETUNREACH = c_int(101)
const ECONNABORTED = c_int(103)
const ECONNRESET = c_int(104)
const ENOTCONN = c_int(107)
const EHOSTUNREACH = c_int(113)

-- Sockets (`<sys/socket.h>`, `<netdb.h>`).
const AF_INET6 = c_int(10)
const SOL_SOCKET = c_int(1)
const SO_REUSEADDR = c_int(2)
const SO_BROADCAST = c_int(6)
const IPPROTO_IPV6 = c_int(41)
const IPV6_V6ONLY = c_int(26)
const IPPROTO_IP = c_int(0)
const IP_PKTINFO = c_int(8)
const IP_MULTICAST_IF = c_int(32)
const IP_MULTICAST_TTL = c_int(33)
const IP_MULTICAST_LOOP = c_int(34)
const IP_MULTICAST_ALL = c_int(49)
const IPV6_PKTINFO = c_int(50)
const IPV6_RECVPKTINFO = c_int(49)
const IPV6_MULTICAST_IF = c_int(17)
const IPV6_MULTICAST_HOPS = c_int(18)
const IPV6_MULTICAST_LOOP = c_int(19)
const IPV6_MULTICAST_ALL = c_int(29)
const MCAST_JOIN_GROUP = c_int(42)
const MCAST_LEAVE_GROUP = c_int(45)
const MSG_TRUNC = c_int(0x20)
-- The bytes before the data of a `cmsghdr`, the alignment of the next one, and where the group starts in a `group_req`.
const CMSG_HEAD = 16
const CMSG_ALIGN = 8
const GROUP_REQ_ADDR = 8

type msghdr cstruct:
    name       Ptr[void]
    namelen    r32
    iov        Ptr[void]
    iovlen     r64
    control    Ptr[void]
    controllen r64
    flags      c_int
const SO_SNDBUF = c_int(7)
const ENOTSOCK = c_int(88)
const EMSGSIZE = c_int(90)
const SO_ERROR = c_int(4)
const SO_RCVTIMEO = c_int(20)
const SO_SNDTIMEO = c_int(21)
-- A flag of `send`: a write to a closed connection fails with `EPIPE` in place of the signal.
const MSG_NOSIGNAL = c_int(0x4000)
-- A flag of `recv` and `send`: they fail with `EAGAIN` instead of waiting.
const MSG_DONTWAIT = c_int(0x40)
const F_DUPFD_CLOEXEC = c_int(1030)
-- glibc's codes (`<netdb.h>`), negative.
const EAI_AGAIN = c_int(-3)
const EAI_NODATA = c_int(-5)
const EAI_NONAME = c_int(-2)

type addrinfo cstruct:
    flags     c_int
    family    c_int
    socktype  c_int
    protocol  c_int
    addrlen   r32
    addr      Ptr[void]
    canonname Ptr[byte]
    next      Ptr[addrinfo]

type timeval cstruct:
    sec  i64
    usec i64

-- The `errno` of the calling thread (`errno` in `<errno.h>` is `(*__errno_location())`).
#[extern]
fn __errno_location() -> Ptr[c.c_int]
