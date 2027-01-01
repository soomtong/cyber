use c
use meta

--| Windows iphlpapi.dll (IP Helper) bindings, for the `net` module.

#c.include('<winsock2.h>')
#c.include('<iphlpapi.h>')

#if meta.is_vm_target():
    #c.bind_lib('iphlpapi.dll')

--| The room for a name, `IF_MAX_STRING_SIZE` and a zero.
const NameSize = 257

#[extern]
fn if_indextoname(index r32, name Ptr[byte]) -> Ptr[byte]

--| `IP_ADDR_STRING`: an IPv4 address as text in a list.
type IP_ADDR_STRING cstruct:
    next    Ptr[IP_ADDR_STRING]
    ip      [16]byte
    mask    [16]byte
    context r32

--| `FIXED_INFO`: the network settings of the computer, with its DNS servers.
type FIXED_INFO cstruct:
    host_name          [132]byte
    domain_name        [132]byte
    current_dns_server Ptr[IP_ADDR_STRING]
    dns_server_list    IP_ADDR_STRING
    node_type          r32
    scope_id           [260]byte
    enable_routing     r32
    enable_proxy       r32
    enable_dns         r32

#[extern]
fn GetNetworkParams(info Ptr[FIXED_INFO], size Ptr[r32]) -> r32
