use super::guard::{policy, GuardBackend, GuardState, Layer, Rule};
use serde::{Deserialize, Serialize};
use std::ffi::c_void;
use std::io;
use std::mem::zeroed;
use std::os::windows::ffi::OsStrExt;
use std::path::{Path, PathBuf};
use std::ptr::{null, null_mut};
use windows_sys::core::GUID;
use windows_sys::Win32::Foundation::{
    LocalFree, FWP_E_FILTER_NOT_FOUND, FWP_E_PROVIDER_NOT_FOUND, FWP_E_SUBLAYER_NOT_FOUND, HANDLE,
};
use windows_sys::Win32::NetworkManagement::IpHelper::{
    ConvertInterfaceAliasToLuid, GetIfEntry2, MIB_IF_ROW2,
};
use windows_sys::Win32::NetworkManagement::Ndis::NET_LUID_LH;
use windows_sys::Win32::NetworkManagement::WindowsFilteringPlatform::*;
use windows_sys::Win32::Security::Authorization::{
    ConvertStringSecurityDescriptorToSecurityDescriptorW, SDDL_REVISION_1,
};
use windows_sys::Win32::Security::GetSecurityDescriptorLength;
use windows_sys::Win32::System::Rpc::RPC_C_AUTHN_WINNT;

const PROVIDER: GUID = GUID::from_u128(0x98036c7a_ab36_47fd_8cb0_136815492800);
const SUBLAYER: GUID = GUID::from_u128(0x98036c7a_ab36_47fd_8cb0_136815492801);
const FILTER_BASE: u128 = 0x98036c7a_ab36_47fd_8cb0_136815492900;
const FILTER_SLOTS: u128 = 64;
const INTERFACE_ALIAS: &str = "KitsuraConnect";
const IF_TYPE_PROP_VIRTUAL: u32 = 53;
const IF_OPER_STATUS_UP: i32 = 1;
const FWPM_CONDITION_ICMP_TYPE: GUID = FWPM_CONDITION_IP_LOCAL_PORT;
const FWPM_CONDITION_ICMP_CODE: GUID = FWPM_CONDITION_IP_REMOTE_PORT;

#[derive(Serialize, Deserialize)]
#[serde(rename_all = "camelCase", deny_unknown_fields)]
struct Metadata {
    version: u8,
    owner_sid: String,
    state: GuardState,
}

struct Engine(HANDLE);

impl Engine {
    fn open() -> io::Result<Self> {
        // SAFETY: WFP copies the session data; this handle owns only its RPC session.
        unsafe {
            let session = FWPM_SESSION0 {
                txnWaitTimeoutInMSec: 5000,
                ..zeroed()
            };
            let mut handle = 0;
            check(
                FwpmEngineOpen0(null(), RPC_C_AUTHN_WINNT, null(), &session, &mut handle),
                "open filtering engine",
            )?;
            Ok(Self(handle))
        }
    }

    fn transaction(&self, action: impl FnOnce() -> io::Result<()>) -> io::Result<()> {
        // SAFETY: the live engine is serialized by the guard service mutex.
        unsafe {
            check(FwpmTransactionBegin0(self.0, 0), "begin guard transaction")?;
            match action()
                .and_then(|_| check(FwpmTransactionCommit0(self.0), "commit guard transaction"))
            {
                Ok(()) => Ok(()),
                Err(error) => {
                    FwpmTransactionAbort0(self.0);
                    Err(error)
                }
            }
        }
    }

    unsafe fn remove_owned(&self) -> io::Result<()> {
        for index in 0..FILTER_SLOTS {
            let key = GUID::from_u128(FILTER_BASE + index);
            check_absent(
                FwpmFilterDeleteByKey0(self.0, &key),
                FWP_E_FILTER_NOT_FOUND,
                "remove guard filter",
            )?;
        }
        check_absent(
            FwpmSubLayerDeleteByKey0(self.0, &SUBLAYER),
            FWP_E_SUBLAYER_NOT_FOUND,
            "remove guard sublayer",
        )?;
        check_absent(
            FwpmProviderDeleteByKey0(self.0, &PROVIDER),
            FWP_E_PROVIDER_NOT_FOUND,
            "remove guard provider",
        )
    }
}

impl Drop for Engine {
    fn drop(&mut self) {
        // SAFETY: static policy survives closing this RPC handle, including on crashes.
        unsafe {
            FwpmEngineClose0(self.0);
        }
    }
}

pub(super) struct WindowsGuardBackend {
    engine: Engine,
    owner_sid: String,
    core_path: PathBuf,
}

impl WindowsGuardBackend {
    pub fn new(owner_sid: String, core_path: PathBuf) -> io::Result<Self> {
        Ok(Self {
            engine: Engine::open()?,
            owner_sid,
            core_path,
        })
    }
}

impl GuardBackend for WindowsGuardBackend {
    fn read(&mut self) -> io::Result<GuardState> {
        // SAFETY: provider bytes are copied before the WFP allocation is freed.
        unsafe {
            let mut provider = null_mut();
            let result = FwpmProviderGetByKey0(self.engine.0, &PROVIDER, &mut provider);
            if result == FWP_E_PROVIDER_NOT_FOUND as u32 {
                return Ok(GuardState::default());
            }
            check(result, "read guard provider")?;
            let data = &(*provider).providerData;
            let decoded = if data.size > 0 && data.size <= 4096 && !data.data.is_null() {
                serde_json::from_slice::<Metadata>(std::slice::from_raw_parts(
                    data.data,
                    data.size as usize,
                ))
                .map_err(io::Error::other)
            } else {
                Err(io::Error::other("Invalid network guard metadata"))
            };
            FwpmFreeMemory0(&mut provider as *mut _ as *mut *mut c_void);
            let metadata = decoded?;
            if metadata.version != 1 || metadata.owner_sid != self.owner_sid {
                return Err(io::Error::new(
                    io::ErrorKind::PermissionDenied,
                    "Network guard owner or schema does not match",
                ));
            }
            let state = metadata.state;
            if state.armed != state.session_id.is_some() || !state.armed && state.tun_luid.is_some()
            {
                return Err(io::Error::other("Invalid network guard state"));
            }
            Ok(state)
        }
    }

    fn replace(&mut self, state: &GuardState) -> io::Result<()> {
        let metadata = Metadata {
            version: 1,
            owner_sid: self.owner_sid.clone(),
            state: state.clone(),
        };
        let mut data = serde_json::to_vec(&metadata).map_err(io::Error::other)?;
        let rules = policy(state);
        if rules.len() as u128 > FILTER_SLOTS {
            return Err(io::Error::other("Network guard filter capacity exceeded"));
        }
        let identity = if state.armed {
            Some(CoreIdentity::new(&self.core_path)?)
        } else {
            None
        };
        self.engine.transaction(|| {
            // SAFETY: WFP copies all buffers during Add calls, before these locals are dropped.
            unsafe {
                self.engine.remove_owned()?;
                let mut name = wide("Kitsura Connect network guard");
                let mut provider = FWPM_PROVIDER0 {
                    providerKey: PROVIDER,
                    displayData: FWPM_DISPLAY_DATA0 {
                        name: name.as_mut_ptr(),
                        description: null_mut(),
                    },
                    providerData: FWP_BYTE_BLOB {
                        size: data.len() as u32,
                        data: data.as_mut_ptr(),
                    },
                    ..zeroed()
                };
                check(
                    FwpmProviderAdd0(self.engine.0, &provider, null_mut()),
                    "add guard provider",
                )?;
                let sublayer = FWPM_SUBLAYER0 {
                    subLayerKey: SUBLAYER,
                    displayData: provider.displayData,
                    providerKey: &mut provider.providerKey,
                    weight: u16::MAX,
                    ..zeroed()
                };
                check(
                    FwpmSubLayerAdd0(self.engine.0, &sublayer, null_mut()),
                    "add guard sublayer",
                )?;
                for (index, (layer, rule)) in rules.iter().enumerate() {
                    add_rule(
                        self.engine.0,
                        index as u128,
                        *layer,
                        *rule,
                        identity.as_ref().unwrap(),
                    )?;
                }
                Ok(())
            }
        })
    }

    fn tunnel_luid(&self) -> io::Result<Option<u64>> {
        // SAFETY: IP Helper fills stack-owned structs for the fixed, privileged adapter alias.
        unsafe {
            let alias = wide(INTERFACE_ALIAS);
            let mut luid: NET_LUID_LH = zeroed();
            let result = ConvertInterfaceAliasToLuid(alias.as_ptr(), &mut luid);
            if result != 0 {
                return Ok(None);
            }
            let mut row = MIB_IF_ROW2 {
                InterfaceLuid: luid,
                ..zeroed()
            };
            check(GetIfEntry2(&mut row), "inspect guard tunnel")?;
            if row.Type != IF_TYPE_PROP_VIRTUAL || row.OperStatus != IF_OPER_STATUS_UP {
                return Ok(None);
            }
            Ok(Some(luid.Value))
        }
    }
}

struct CoreIdentity {
    app_id: *mut FWP_BYTE_BLOB,
    descriptor: *mut c_void,
    descriptor_blob: FWP_BYTE_BLOB,
}

impl CoreIdentity {
    fn new(path: &Path) -> io::Result<Self> {
        // SAFETY: API-owned allocations are freed by Drop; the descriptor only matches SYSTEM.
        unsafe {
            let path: Vec<u16> = path.as_os_str().encode_wide().chain(Some(0)).collect();
            let mut result = Self {
                app_id: null_mut(),
                descriptor: null_mut(),
                descriptor_blob: zeroed(),
            };
            check(
                FwpmGetAppIdFromFileName0(path.as_ptr(), &mut result.app_id),
                "identify verified Core",
            )?;
            let sddl = wide("O:SYG:SYD:(A;;CC;;;SY)");
            if ConvertStringSecurityDescriptorToSecurityDescriptorW(
                sddl.as_ptr(),
                SDDL_REVISION_1,
                &mut result.descriptor,
                null_mut(),
            ) == 0
            {
                return Err(io::Error::last_os_error());
            }
            result.descriptor_blob = FWP_BYTE_BLOB {
                size: GetSecurityDescriptorLength(result.descriptor),
                data: result.descriptor as *mut u8,
            };
            Ok(result)
        }
    }
}

impl Drop for CoreIdentity {
    fn drop(&mut self) {
        // SAFETY: these are the allocations returned by WFP and security descriptor conversion.
        unsafe {
            if !self.app_id.is_null() {
                FwpmFreeMemory0(&mut self.app_id as *mut _ as *mut *mut c_void);
            }
            if !self.descriptor.is_null() {
                LocalFree(self.descriptor);
            }
        }
    }
}

unsafe fn add_rule(
    engine: HANDLE,
    index: u128,
    layer: Layer,
    rule: Rule,
    identity: &CoreIdentity,
) -> io::Result<()> {
    let mut conditions = Vec::new();
    let mut luid = if let Rule::Tunnel(value) = rule {
        value
    } else {
        0
    };
    let mut network = v6_network(matches!(
        rule,
        Rule::DhcpV6 { multicast: true }
            | Rule::NeighborDiscovery {
                multicast: true,
                ..
            }
    ));
    let weight = match rule {
        Rule::Core => {
            conditions.push(condition(
                FWPM_CONDITION_ALE_APP_ID,
                FWP_BYTE_BLOB_TYPE,
                FWP_CONDITION_VALUE0_0 {
                    byteBlob: identity.app_id,
                },
            ));
            conditions.push(condition(
                FWPM_CONDITION_ALE_USER_ID,
                FWP_SECURITY_DESCRIPTOR_TYPE,
                FWP_CONDITION_VALUE0_0 {
                    sd: &identity.descriptor_blob as *const _ as *mut _,
                },
            ));
            15
        }
        Rule::Loopback => {
            let mut flags = condition(
                FWPM_CONDITION_FLAGS,
                FWP_UINT32,
                FWP_CONDITION_VALUE0_0 {
                    uint32: FWP_CONDITION_FLAG_IS_LOOPBACK,
                },
            );
            flags.matchType = FWP_MATCH_FLAGS_ALL_SET;
            conditions.push(flags);
            14
        }
        Rule::Tunnel(_) => {
            conditions.push(condition(
                FWPM_CONDITION_IP_LOCAL_INTERFACE,
                FWP_UINT64,
                FWP_CONDITION_VALUE0_0 { uint64: &mut luid },
            ));
            13
        }
        Rule::DhcpV4 | Rule::DhcpV6 { .. } => {
            let v4 = matches!(rule, Rule::DhcpV4);
            conditions.push(condition(
                FWPM_CONDITION_IP_PROTOCOL,
                FWP_UINT8,
                FWP_CONDITION_VALUE0_0 { uint8: 17 },
            ));
            conditions.push(condition(
                FWPM_CONDITION_IP_LOCAL_PORT,
                FWP_UINT16,
                FWP_CONDITION_VALUE0_0 {
                    uint16: if v4 { 68 } else { 546 },
                },
            ));
            conditions.push(condition(
                FWPM_CONDITION_IP_REMOTE_PORT,
                FWP_UINT16,
                FWP_CONDITION_VALUE0_0 {
                    uint16: if v4 { 67 } else { 547 },
                },
            ));
            if matches!(rule, Rule::DhcpV6 { .. }) {
                conditions.push(condition(
                    FWPM_CONDITION_IP_REMOTE_ADDRESS,
                    FWP_V6_ADDR_MASK,
                    FWP_CONDITION_VALUE0_0 {
                        v6AddrMask: &mut network,
                    },
                ));
            }
            12
        }
        Rule::NeighborDiscovery { kind, multicast } => {
            if multicast {
                network.prefixLength = 16;
                network.addr[1] = 2;
            }
            conditions.push(condition(
                FWPM_CONDITION_IP_PROTOCOL,
                FWP_UINT8,
                FWP_CONDITION_VALUE0_0 { uint8: 58 },
            ));
            conditions.push(condition(
                FWPM_CONDITION_ICMP_TYPE,
                FWP_UINT16,
                FWP_CONDITION_VALUE0_0 { uint16: kind },
            ));
            conditions.push(condition(
                FWPM_CONDITION_ICMP_CODE,
                FWP_UINT16,
                FWP_CONDITION_VALUE0_0 { uint16: 0 },
            ));
            conditions.push(condition(
                FWPM_CONDITION_IP_REMOTE_ADDRESS,
                FWP_V6_ADDR_MASK,
                FWP_CONDITION_VALUE0_0 {
                    v6AddrMask: &mut network,
                },
            ));
            12
        }
        Rule::Block => 0,
    };
    let mut provider = PROVIDER;
    let mut name = wide(&format!("Kitsura guard {layer:?} {rule:?}"));
    let filter = FWPM_FILTER0 {
        filterKey: GUID::from_u128(FILTER_BASE + index),
        displayData: FWPM_DISPLAY_DATA0 {
            name: name.as_mut_ptr(),
            description: null_mut(),
        },
        providerKey: &mut provider,
        layerKey: match layer {
            Layer::ConnectV4 => FWPM_LAYER_ALE_AUTH_CONNECT_V4,
            Layer::ConnectV6 => FWPM_LAYER_ALE_AUTH_CONNECT_V6,
            Layer::AcceptV4 => FWPM_LAYER_ALE_AUTH_RECV_ACCEPT_V4,
            Layer::AcceptV6 => FWPM_LAYER_ALE_AUTH_RECV_ACCEPT_V6,
        },
        subLayerKey: SUBLAYER,
        weight: FWP_VALUE0 {
            r#type: FWP_UINT8,
            Anonymous: FWP_VALUE0_0 { uint8: weight },
        },
        numFilterConditions: conditions.len() as u32,
        filterCondition: conditions.as_mut_ptr(),
        action: FWPM_ACTION0 {
            r#type: if rule == Rule::Block {
                FWP_ACTION_BLOCK
            } else {
                FWP_ACTION_PERMIT
            },
            ..zeroed()
        },
        ..zeroed()
    };
    check(
        FwpmFilterAdd0(engine, &filter, null_mut(), null_mut()),
        "add guard filter",
    )
}

fn condition(
    field: GUID,
    kind: FWP_DATA_TYPE,
    value: FWP_CONDITION_VALUE0_0,
) -> FWPM_FILTER_CONDITION0 {
    FWPM_FILTER_CONDITION0 {
        fieldKey: field,
        matchType: FWP_MATCH_EQUAL,
        conditionValue: FWP_CONDITION_VALUE0 {
            r#type: kind,
            Anonymous: value,
        },
    }
}

fn v6_network(multicast: bool) -> FWP_V6_ADDR_AND_MASK {
    let mut network = FWP_V6_ADDR_AND_MASK {
        addr: [0; 16],
        prefixLength: if multicast { 8 } else { 10 },
    };
    network.addr[0] = if multicast { 0xff } else { 0xfe };
    if !multicast {
        network.addr[1] = 0x80;
    }
    network
}

pub(super) fn remove_policy_on_uninstall() -> io::Result<()> {
    let engine = Engine::open()?;
    // SAFETY: only this product's fixed provider, sublayer and filter keys are removed.
    engine.transaction(|| unsafe { engine.remove_owned() })
}

fn check(result: u32, operation: &str) -> io::Result<()> {
    if result == 0 {
        Ok(())
    } else {
        Err(io::Error::other(format!(
            "{operation} failed (0x{result:08x})"
        )))
    }
}

fn check_absent(result: u32, absent: i32, operation: &str) -> io::Result<()> {
    if result == absent as u32 {
        Ok(())
    } else {
        check(result, operation)
    }
}

fn wide(value: &str) -> Vec<u16> {
    value.encode_utf16().chain(Some(0)).collect()
}
