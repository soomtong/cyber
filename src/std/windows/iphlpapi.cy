use c
use meta

--| Windows iphlpapi.dll (IP Helper) bindings, for the `net` and `dns` modules.

#c.include('<winsock2.h>')
#c.include('<iphlpapi.h>')

#if meta.is_vm_target():
    #c.bind_lib('iphlpapi.dll')

--| The room for a name, `IF_MAX_STRING_SIZE` and a zero.
const NameSize = 257

#[extern]
fn if_indextoname(index r32, name Ptr[byte]) -> Ptr[byte]

--| `SOCKET_ADDRESS`: a `sockaddr` and its length.
type SOCKET_ADDRESS cstruct:
    sockaddr Ptr[byte]
    length   i32

--| `IP_ADAPTER_DNS_SERVER_ADDRESS`: a DNS server of an adapter, in a list.
type IP_ADAPTER_DNS_SERVER_ADDRESS cstruct:
    length   r32
    reserved r32
    next     Ptr[IP_ADAPTER_DNS_SERVER_ADDRESS]
    address  SOCKET_ADDRESS

--| `IP_ADAPTER_ADDRESSES_LH` up to `Ipv6Metric` (224 of 448 bytes): an adapter in the list of
--| `GetAdaptersAddresses`. The list is in a buffer that the call fills, so the fields after these are not needed.
type IP_ADAPTER_ADDRESSES cstruct:
    length                    r32
    if_index                  r32
    next                      Ptr[IP_ADAPTER_ADDRESSES]
    adapter_name              Ptr[byte]
    first_unicast_address     Ptr[void]
    first_anycast_address     Ptr[void]
    first_multicast_address   Ptr[void]
    first_dns_server_address  Ptr[IP_ADAPTER_DNS_SERVER_ADDRESS]
    dns_suffix                Ptr[void]
    description               Ptr[void]
    friendly_name             Ptr[void]
    physical_address          [8]byte
    physical_address_length   r32
    flags                     r32
    mtu                       r32
    if_type                   r32
    oper_status               r32
    ipv6_if_index             r32
    zone_indices              [16]r32
    first_prefix              Ptr[void]
    transmit_link_speed       r64
    receive_link_speed        r64
    first_wins_server_address Ptr[void]
    first_gateway_address     Ptr[void]
    ipv4_metric               r32
    ipv6_metric               r32

const AF_UNSPEC                   = 0
const GAA_FLAG_SKIP_UNICAST       = 0x1
const GAA_FLAG_SKIP_ANYCAST       = 0x2
const GAA_FLAG_SKIP_MULTICAST     = 0x4
const GAA_FLAG_SKIP_FRIENDLY_NAME = 0x20
const GAA_FLAG_INCLUDE_GATEWAYS   = 0x80
--| Bits of `IP_ADAPTER_ADDRESSES.flags`: IPv4 and IPv6 are on for the adapter.
const IP_ADAPTER_IPV4_ENABLED     = 0x80
const IP_ADAPTER_IPV6_ENABLED     = 0x100
--| `IF_TYPE_SOFTWARE_LOOPBACK`.
const IF_TYPE_SOFTWARE_LOOPBACK = 24
--| `IfOperStatusUp`.
const IF_OPER_STATUS_UP           = 1

#[extern]
fn GetAdaptersAddresses(family r32, flags r32, reserved Ptr[void], addresses Ptr[IP_ADAPTER_ADDRESSES],
                        size Ptr[r32]) -> r32
