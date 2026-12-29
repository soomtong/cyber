use c
use os
use lc 'libc'
use meta

-- `_NSGetExecutablePath`
#c.include('<mach-o/dyld.h>')

#c.include('<dirent.h>')

-- `fcopyfile`
#c.include('<copyfile.h>')

#if meta.is_vm_target():
    #c.bind_lib(none)

const COPYFILE_ACL   = copyfile_flags_t(1<<0)
const COPYFILE_STAT  = copyfile_flags_t(1<<1)
const COPYFILE_XATTR = copyfile_flags_t(1<<2)
const COPYFILE_DATA  = copyfile_flags_t(1<<3)

const DT_UNKNOWN = byte(0)
const DT_FIFO    = byte(1)
const DT_CHR     = byte(2)
const DT_DIR     = byte(4)
const DT_BLK     = byte(6)
const DT_REG     = byte(8)
const DT_LNK     = byte(10)
const DT_SOCK    = byte(12)
const DT_WHT     = byte(14)

const IFMT   = r16(0o170000)
const IFIFO  = r16(0o010000)
const IFCHR  = r16(0o020000)
const IFDIR  = r16(0o040000)
const IFBLK  = r16(0o060000)
const IFREG  = r16(0o100000)
const IFLNK  = r16(0o120000)
const IFSOCK = r16(0o140000)

#[extern]
fn fcopyfile(from lc.fd_t, dst lc.fd_t, state copyfile_state_t, flags copyfile_flags_t) -> c_int

#[extern]
fn __getdirentries64(fd lc.fd_t, buf Ptr[byte], nbytes c.size_t, basep Ptr[lc.off_t]) -> ssize_t

-- `rename` that fails with `EEXIST` when `to` is there (`<stdio.h>`).
#[extern]
fn renamex_np(from Ptr[byte], to Ptr[byte], flags c.c_uint) -> c_int

const RENAME_EXCL = c.c_uint(0x4)

#[extern]
fn _NSGetExecutablePath(buf Ptr[byte], size Ptr[i32]) -> c_int

-type c_int = c.c_int

type copyfile_flags_t = i32
type copyfile_state_t = Ptr[void]

type dirent cstruct:
    ino     i64
    seekoff i64
    reclen  r16
    namlen  r16
    kind    byte
    name    [1024]byte

type gid_t = i32

type ino_t = i64

-type ssize_t = c.ssize_t

type Stat cstruct:
    dev   i32
    -- `mode_t` is an unsigned 16-bit integer (N-269).
    mode  r16
    nlink r16
    ino   ino_t
    uid   uid_t
    gid   gid_t
    rdev  i32
    atimespec     timespec
    mtimespec     timespec
    ctimespec     timespec
    birthtimespec timespec
    size    lc.off_t
    blocks  i64
    blksize i32
    flags   i32
    gen     i32
    lspare  i32
    qspare  [2]i64

type timespec cstruct:
    sec  ssize_t
    nsec ssize_t

type uid_t = i32

const CLOCK_REALTIME lc.clockid_t = 0
const CLOCK_MONOTONIC lc.clockid_t = 6
const CLOCK_MONOTONIC_RAW lc.clockid_t = 4
const CLOCK_MONOTONIC_RAW_APPROX lc.clockid_t = 5
const CLOCK_UPTIME_RAW lc.clockid_t = 8
const CLOCK_UPTIME_RAW_APPROX lc.clockid_t = 9
const CLOCK_PROCESS_CPUTIME_ID lc.clockid_t = 12
const CLOCK_THREAD_CPUTIME_ID lc.clockid_t = 16

const F_GETPATH = c_int(50)

#[extern]
fn sysctlbyname(name Ptr[byte], oldp Ptr[void], oldlenp Ptr[c.size_t], newp Ptr[void], newlen c.size_t) -> c.c_int

-- errno numbers that differ from Linux to macOS (`lc.EPERM` and the others up to 34 are in `libc.cy`).
const EAGAIN = c_int(35)
const ENAMETOOLONG = c_int(63)
const ENOSYS = c_int(78)
const ENOTEMPTY = c_int(66)
const ENOTSUP = c_int(45)
const ETIMEDOUT = c_int(60)
const ECONNREFUSED = c_int(61)
const EINPROGRESS = c_int(36)
const EADDRINUSE = c_int(48)
const EADDRNOTAVAIL = c_int(49)
const ENETUNREACH = c_int(51)
const ECONNABORTED = c_int(53)
const ECONNRESET = c_int(54)
const ENOTCONN = c_int(57)
const EHOSTUNREACH = c_int(65)

-- Sockets (`<sys/socket.h>`, `<netdb.h>`).
const AF_INET6 = c_int(30)
const SOL_SOCKET = c_int(0xffff)
const SO_REUSEADDR = c_int(0x4)
const SO_BROADCAST = c_int(0x20)
const IPPROTO_IPV6 = c_int(41)
const IPV6_V6ONLY = c_int(27)
const SO_REUSEPORT = c_int(0x200)
const IPPROTO_IP = c_int(0)
const IP_PKTINFO = c_int(26)
const IP_MULTICAST_IF = c_int(9)
const IP_MULTICAST_TTL = c_int(10)
const IP_MULTICAST_LOOP = c_int(11)
const IPV6_PKTINFO = c_int(46)
const IPV6_RECVPKTINFO = c_int(61)
const IPV6_MULTICAST_IF = c_int(9)
const IPV6_MULTICAST_HOPS = c_int(10)
const IPV6_MULTICAST_LOOP = c_int(11)
const IP_ADD_MEMBERSHIP = c_int(12)
const IP_DROP_MEMBERSHIP = c_int(13)
const IPV6_JOIN_GROUP = c_int(12)
const IPV6_LEAVE_GROUP = c_int(13)
const MCAST_JOIN_GROUP = c_int(80)
const MCAST_LEAVE_GROUP = c_int(81)
const MSG_TRUNC = c_int(0x10)
-- The bytes before the data of a `cmsghdr`, the alignment of the next one, and where the group starts in a `group_req`,
-- which is packed to 4 bytes here.
const CMSG_HEAD = 12
const CMSG_ALIGN = 4
const GROUP_REQ_ADDR = 4

type msghdr cstruct:
    name       Ptr[void]
    namelen    r32
    iov        Ptr[void]
    iovlen     c_int
    control    Ptr[void]
    controllen r32
    flags      c_int
const SO_SNDBUF = c_int(0x1001)
const ENOTSOCK = c_int(38)
const EMSGSIZE = c_int(40)
const SO_ERROR = c_int(0x1007)
const SO_RCVTIMEO = c_int(0x1006)
const SO_SNDTIMEO = c_int(0x1005)
-- A write to a closed connection fails with `EPIPE` in place of the signal.
const SO_NOSIGPIPE = c_int(0x1022)
-- A flag of `recv` and `send`: they fail with `EAGAIN` instead of waiting.
const MSG_DONTWAIT = c_int(0x80)
const F_DUPFD_CLOEXEC = c_int(67)
const EAI_AGAIN = c_int(2)
const EAI_NODATA = c_int(7)
const EAI_NONAME = c_int(8)

type addrinfo cstruct:
    flags     c_int
    family    c_int
    socktype  c_int
    protocol  c_int
    addrlen   r32
    canonname Ptr[byte]
    addr      Ptr[void]
    next      Ptr[addrinfo]

type timeval cstruct:
    sec  i64
    usec i32
    _pad i32

-- The `errno` of the calling thread (`errno` in `<errno.h>` is `(*__error())`).
#[extern]
fn __error() -> Ptr[c.c_int]
