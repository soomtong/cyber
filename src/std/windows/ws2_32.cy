use c
use meta
use windows 'windows.cy'

--| Windows ws2_32.dll (Winsock) bindings, for the `net` module.

#c.include('<winsock2.h>')
#c.include('<ws2tcpip.h>')

#if meta.is_vm_target():
    #c.bind_lib('ws2_32.dll')

type DWORD = windows.DWORD
type SOCKET = r64

const INVALID_SOCKET = SOCKET(0xffffffffffffffff)
const SOCKET_ERROR = i32(-1)

const AF_UNIX = i32(1)
const AF_INET = i32(2)
const AF_INET6 = i32(23)
const AF_UNSPEC = i32(0)
const SOCK_STREAM = i32(1)
const SOCK_DGRAM = i32(2)
const IPPROTO_TCP = i32(6)
const IPPROTO_UDP = i32(17)
const AI_PASSIVE = i32(1)
const SOL_SOCKET = i32(0xffff)
const SO_ERROR = i32(0x1007)
const SO_BROADCAST = i32(0x20)
const IPPROTO_IPV6 = i32(41)
const IPV6_V6ONLY = i32(27)
const SO_REUSEADDR = i32(4)
const IPPROTO_IP = i32(0)
const IP_PKTINFO = i32(19)
const IP_MULTICAST_IF = i32(9)
const IP_MULTICAST_TTL = i32(10)
const IP_MULTICAST_LOOP = i32(11)
const IPV6_PKTINFO = i32(19)
const IPV6_MULTICAST_IF = i32(9)
const IPV6_MULTICAST_HOPS = i32(10)
const IPV6_MULTICAST_LOOP = i32(11)
const MCAST_JOIN_GROUP = i32(41)
const MCAST_LEAVE_GROUP = i32(42)
const SOMAXCONN = i32(0x7fffffff)
const MSG_TRUNC = DWORD(0x100)
-- `_WSAIORW(IOC_WS2, 6)`.
const SIO_GET_EXTENSION_FUNCTION_POINTER = DWORD(0xc8000006)
const SO_RCVTIMEO = i32(0x1006)
const SO_SNDTIMEO = i32(0x1005)
-- `_IOW('f', 126, u_long)`, a negative `long`.
const FIONBIO = i32(-2147195266)
const POLLWRNORM = i16(0x10)
const POLLRDNORM = i16(0x100)
const WSA_FLAG_OVERLAPPED = DWORD(0x01)
const WSA_FLAG_NO_HANDLE_INHERIT = DWORD(0x80)
-- `FROM_PROTOCOL_INFO` of `WSASocketW`: the address family, type and protocol come from the protocol info.
const FROM_PROTOCOL_INFO = i32(-1)
-- The size of `WSAPROTOCOL_INFOW`.
const PROTOCOL_INFO_SIZE = 628
-- The size of `WSADATA` on 64-bit Windows, rounded up.
const WSADATA_SIZE = 512

type ADDRINFOA cstruct:
    flags     i32
    family    i32
    socktype  i32
    protocol  i32
    addrlen   c.size_t
    canonname Ptr[byte]
    addr      Ptr[void]
    next      Ptr[ADDRINFOA]

type WSAPOLLFD cstruct:
    fd      SOCKET
    events  i16
    revents i16
    _pad    i32

type WSABUF cstruct:
    len r32
    buf Ptr[void]

type WSAMSG cstruct:
    name         Ptr[void]
    namelen      i32
    buffers      Ptr[WSABUF]
    buffer_count DWORD
    control      WSABUF
    flags        DWORD

-- `WSARecvMsg` is in no library. `WSAIoctl` gives its address for a socket.
type RecvMsgFn = #[extern] fn(s SOCKET, msg Ptr[WSAMSG], received Ptr[DWORD], overlapped Ptr[void], completion Ptr[void]) -> i32

#[extern]
fn WSAIoctl(s SOCKET, code DWORD, input Ptr[void], input_len DWORD, output Ptr[void], output_len DWORD, returned Ptr[DWORD], overlapped Ptr[void], completion Ptr[void]) -> i32

#[extern]
fn WSAStartup(version r16, data Ptr[void]) -> i32

#[extern]
fn WSAGetLastError() -> i32

#[extern]
fn WSASocketW(af i32, kind i32, protocol i32, info Ptr[void], g r32, flags DWORD) -> SOCKET

#[extern]
fn WSADuplicateSocketW(s SOCKET, process_id DWORD, info Ptr[void]) -> i32

#[extern]
fn WSAPoll(fds Ptr[WSAPOLLFD], n r32, timeout i32) -> i32

#[extern]
fn connect(s SOCKET, addr Ptr[void], len i32) -> i32

#[extern]
fn bind(s SOCKET, addr Ptr[void], len i32) -> i32

#[extern]
fn listen(s SOCKET, backlog i32) -> i32

#[extern]
fn accept(s SOCKET, addr Ptr[void], len Ptr[i32]) -> SOCKET

#[extern]
fn shutdown(s SOCKET, how i32) -> i32

#[extern]
fn send(s SOCKET, buf Ptr[void], len i32, flags i32) -> i32

#[extern]
fn recv(s SOCKET, buf Ptr[void], len i32, flags i32) -> i32

#[extern]
fn sendto(s SOCKET, buf Ptr[void], len i32, flags i32, addr Ptr[void], addrlen i32) -> i32

#[extern]
fn recvfrom(s SOCKET, buf Ptr[void], len i32, flags i32, addr Ptr[void], addrlen Ptr[i32]) -> i32

#[extern]
fn closesocket(s SOCKET) -> i32

#[extern]
fn ioctlsocket(s SOCKET, cmd i32, arg Ptr[r32]) -> i32

#[extern]
fn setsockopt(s SOCKET, level i32, name i32, val Ptr[void], len i32) -> i32

#[extern]
fn getsockopt(s SOCKET, level i32, name i32, val Ptr[void], len Ptr[i32]) -> i32

#[extern]
fn getsockname(s SOCKET, addr Ptr[void], len Ptr[i32]) -> i32

#[extern]
fn getpeername(s SOCKET, addr Ptr[void], len Ptr[i32]) -> i32

#[extern]
fn getaddrinfo(node Ptr[byte], service Ptr[byte], hints Ptr[ADDRINFOA], res Ptr[Ptr[ADDRINFOA]]) -> i32

#[extern]
fn freeaddrinfo(res Ptr[ADDRINFOA]) -> void

#[extern]
fn inet_ntop(family i32, addr Ptr[void], buf Ptr[byte], size c.size_t) -> Ptr[byte]
