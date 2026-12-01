use serde::{Deserialize, Serialize};
use std::io;

#[derive(Clone, Debug, Default, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "camelCase", deny_unknown_fields)]
pub(super) struct GuardState {
    pub revision: u64,
    pub session_id: Option<String>,
    pub armed: bool,
    pub tun_luid: Option<u64>,
}

#[derive(Debug, Serialize)]
#[serde(rename_all = "camelCase")]
pub(super) struct GuardStatus {
    pub armed: bool,
    pub interface_ready: bool,
    pub revision: u64,
    pub session_id: Option<String>,
}

#[derive(Debug, Deserialize)]
#[serde(rename_all = "camelCase", deny_unknown_fields)]
pub(super) struct GuardParams {
    pub session_id: Option<String>,
    pub expected_revision: u64,
}

#[derive(Clone, Copy, Debug)]
pub(super) enum Command {
    Arm,
    Refresh,
    Disarm,
}

#[derive(Debug)]
pub(super) struct GuardError {
    pub code: &'static str,
    pub message: String,
}

impl GuardError {
    fn new(code: &'static str, message: impl Into<String>) -> Self {
        Self {
            code,
            message: message.into(),
        }
    }
}

impl From<io::Error> for GuardError {
    fn from(error: io::Error) -> Self {
        Self::new("guardUnavailable", error.to_string())
    }
}

pub(super) trait GuardBackend: Send {
    fn read(&mut self) -> io::Result<GuardState>;
    fn replace(&mut self, state: &GuardState) -> io::Result<()>;
    fn tunnel_luid(&self) -> io::Result<Option<u64>>;
}

pub(super) struct GuardService {
    backend: Box<dyn GuardBackend>,
}

impl GuardService {
    pub fn new(backend: Box<dyn GuardBackend>) -> Self {
        Self { backend }
    }

    pub fn recover(&mut self) -> Result<(), GuardError> {
        let mut state = self.backend.read()?;
        if state.armed && state.tun_luid.take().is_some() {
            state.revision = next_revision(state.revision)?;
            self.backend.replace(&state)?;
        }
        Ok(())
    }

    pub fn status(&mut self, active_session: Option<&str>) -> Result<GuardStatus, GuardError> {
        let state = self.backend.read()?;
        let interface_ready = state.armed
            && state.session_id.as_deref() == active_session
            && state.tun_luid.is_some()
            && self.backend.tunnel_luid()? == state.tun_luid;
        Ok(status(state, interface_ready))
    }

    pub fn execute(
        &mut self,
        command: Command,
        params: GuardParams,
        active_session: Option<&str>,
    ) -> Result<GuardStatus, GuardError> {
        let current = self.backend.read()?;
        if params.expected_revision != current.revision {
            return Err(GuardError::new(
                "guardRevisionMismatch",
                "Network guard revision changed",
            ));
        }
        if params
            .session_id
            .as_deref()
            .is_some_and(|id| !valid_session(id))
        {
            return Err(GuardError::new("invalidRequest", "Invalid Core session ID"));
        }
        let mut next = current.clone();
        next.revision = next_revision(current.revision)?;
        match command {
            Command::Arm | Command::Refresh => {
                if params.session_id.is_none() || params.session_id.as_deref() != active_session {
                    return Err(GuardError::new(
                        "guardSessionMismatch",
                        "Network guard needs the active Helper Core lease",
                    ));
                }
                if matches!(command, Command::Refresh)
                    && (!current.armed || current.session_id != params.session_id)
                {
                    return Err(GuardError::new(
                        "guardSessionMismatch",
                        "Network guard belongs to another run",
                    ));
                }
                next.armed = true;
                next.session_id = params.session_id;
                next.tun_luid = if matches!(command, Command::Refresh) {
                    self.backend.tunnel_luid()?
                } else {
                    None
                };
            }
            Command::Disarm => {
                if current.session_id != params.session_id {
                    return Err(GuardError::new(
                        "guardSessionMismatch",
                        "Network guard belongs to another run",
                    ));
                }
                next.armed = false;
                next.session_id = None;
                next.tun_luid = None;
            }
        }
        self.backend.replace(&next)?;
        let ready = next.armed && next.tun_luid.is_some();
        Ok(status(next, ready))
    }

    pub fn core_lost(&mut self, session_id: &str) -> Result<(), GuardError> {
        let mut state = self.backend.read()?;
        if state.armed
            && state.session_id.as_deref() == Some(session_id)
            && state.tun_luid.take().is_some()
        {
            state.revision = next_revision(state.revision)?;
            self.backend.replace(&state)?;
        }
        Ok(())
    }
}

fn status(state: GuardState, interface_ready: bool) -> GuardStatus {
    GuardStatus {
        armed: state.armed,
        interface_ready,
        revision: state.revision,
        session_id: state.session_id,
    }
}

fn next_revision(revision: u64) -> Result<u64, GuardError> {
    revision
        .checked_add(1)
        .ok_or_else(|| GuardError::new("guardUnavailable", "Network guard revision exhausted"))
}

fn valid_session(value: &str) -> bool {
    value.len() == 32
        && value
            .bytes()
            .all(|byte| byte.is_ascii_digit() || (b'a'..=b'f').contains(&byte))
}

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub(super) enum Rule {
    Core,
    Loopback,
    Tunnel(u64),
    DhcpV4,
    DhcpV6 { multicast: bool },
    NeighborDiscovery { kind: u16, multicast: bool },
    Block,
}

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub(super) enum Layer {
    ConnectV4,
    ConnectV6,
    AcceptV4,
    AcceptV6,
}

pub(super) fn policy(state: &GuardState) -> Vec<(Layer, Rule)> {
    if !state.armed {
        return Vec::new();
    }
    let mut rules = Vec::new();
    for layer in [
        Layer::ConnectV4,
        Layer::ConnectV6,
        Layer::AcceptV4,
        Layer::AcceptV6,
    ] {
        rules.extend([(layer, Rule::Core), (layer, Rule::Loopback)]);
        if let Some(luid) = state.tun_luid {
            rules.push((layer, Rule::Tunnel(luid)));
        }
        match layer {
            Layer::ConnectV4 | Layer::AcceptV4 => rules.push((layer, Rule::DhcpV4)),
            Layer::ConnectV6 | Layer::AcceptV6 => {
                rules.push((layer, Rule::DhcpV6 { multicast: false }));
                if matches!(layer, Layer::ConnectV6) {
                    rules.push((layer, Rule::DhcpV6 { multicast: true }));
                }
                for kind in if matches!(layer, Layer::ConnectV6) {
                    &[133, 135, 136][..]
                } else {
                    &[134, 135, 136, 137][..]
                } {
                    if *kind != 133 {
                        rules.push((
                            layer,
                            Rule::NeighborDiscovery {
                                kind: *kind,
                                multicast: false,
                            },
                        ));
                    }
                    if matches!(layer, Layer::ConnectV6) {
                        rules.push((
                            layer,
                            Rule::NeighborDiscovery {
                                kind: *kind,
                                multicast: true,
                            },
                        ));
                    }
                }
            }
        }
        rules.push((layer, Rule::Block));
    }
    rules
}

#[cfg(test)]
mod tests {
    use super::*;
    use std::sync::{Arc, Mutex};

    const FIRST: &str = "0123456789abcdef0123456789abcdef";
    const SECOND: &str = "fedcba9876543210fedcba9876543210";

    #[derive(Default)]
    struct Store {
        state: GuardState,
        luid: Option<u64>,
        fail_write: bool,
    }

    struct Memory(Arc<Mutex<Store>>);

    impl GuardBackend for Memory {
        fn read(&mut self) -> io::Result<GuardState> {
            Ok(self.0.lock().unwrap().state.clone())
        }
        fn replace(&mut self, state: &GuardState) -> io::Result<()> {
            let mut store = self.0.lock().unwrap();
            if store.fail_write {
                return Err(io::Error::other("transaction rejected"));
            }
            store.state = state.clone();
            Ok(())
        }
        fn tunnel_luid(&self) -> io::Result<Option<u64>> {
            Ok(self.0.lock().unwrap().luid)
        }
    }

    fn setup() -> (GuardService, Arc<Mutex<Store>>) {
        let store = Arc::new(Mutex::new(Store::default()));
        (GuardService::new(Box::new(Memory(store.clone()))), store)
    }

    fn params(session: Option<&str>, revision: u64) -> GuardParams {
        GuardParams {
            session_id: session.map(str::to_owned),
            expected_revision: revision,
        }
    }

    #[test]
    fn arm_blocks_before_tun_is_ready_and_refresh_requires_the_live_lease() {
        let (mut guard, store) = setup();
        store.lock().unwrap().luid = Some(42);
        let armed = guard
            .execute(Command::Arm, params(Some(FIRST), 0), Some(FIRST))
            .unwrap();
        assert!(armed.armed);
        assert!(!armed.interface_ready);
        assert_eq!(
            guard
                .execute(Command::Refresh, params(Some(FIRST), 1), None)
                .unwrap_err()
                .code,
            "guardSessionMismatch"
        );
        let ready = guard
            .execute(Command::Refresh, params(Some(FIRST), 1), Some(FIRST))
            .unwrap();
        assert!(ready.interface_ready);
        assert_eq!(store.lock().unwrap().state.tun_luid, Some(42));
    }

    #[test]
    fn a_dead_core_and_a_restarted_helper_never_disarm_the_guard() {
        let (mut guard, store) = setup();
        store.lock().unwrap().luid = Some(42);
        guard
            .execute(Command::Arm, params(Some(FIRST), 0), Some(FIRST))
            .unwrap();
        guard
            .execute(Command::Refresh, params(Some(FIRST), 1), Some(FIRST))
            .unwrap();
        assert!(!guard.status(None).unwrap().interface_ready);
        drop(guard);
        let mut recovered = GuardService::new(Box::new(Memory(store.clone())));
        recovered.recover().unwrap();
        let state = recovered.status(None).unwrap();
        assert!(state.armed);
        assert!(!state.interface_ready);
        assert_eq!(state.session_id.as_deref(), Some(FIRST));
        assert_eq!(state.revision, 3);
        let stopped = recovered
            .execute(Command::Disarm, params(Some(FIRST), 3), None)
            .unwrap();
        assert!(!stopped.armed);
        assert_eq!(stopped.revision, 4);
        assert_eq!(stopped.session_id, None);
    }

    #[test]
    fn crash_cleanup_removes_tunnel_permission_but_retains_the_block_policy() {
        let (mut guard, store) = setup();
        store.lock().unwrap().luid = Some(42);
        guard
            .execute(Command::Arm, params(Some(FIRST), 0), Some(FIRST))
            .unwrap();
        guard
            .execute(Command::Refresh, params(Some(FIRST), 1), Some(FIRST))
            .unwrap();
        guard.core_lost(SECOND).unwrap();
        assert!(guard.status(Some(FIRST)).unwrap().interface_ready);
        guard.core_lost(FIRST).unwrap();
        let state = store.lock().unwrap().state.clone();
        assert!(state.armed);
        assert_eq!(state.tun_luid, None);
        assert!(!policy(&state).is_empty());
    }

    #[test]
    fn explicit_disconnect_cancels_an_arm_that_arrives_late() {
        let (mut guard, _) = setup();
        guard
            .execute(Command::Disarm, params(None, 0), None)
            .unwrap();
        assert_eq!(
            guard
                .execute(Command::Arm, params(Some(FIRST), 0), Some(FIRST))
                .unwrap_err()
                .code,
            "guardRevisionMismatch"
        );
        assert!(!guard.status(None).unwrap().armed);
    }

    #[test]
    fn only_a_current_core_can_take_over_an_orphaned_guard() {
        let (mut guard, _) = setup();
        guard
            .execute(Command::Arm, params(Some(FIRST), 0), Some(FIRST))
            .unwrap();
        assert_eq!(
            guard
                .execute(Command::Arm, params(Some(SECOND), 1), Some(FIRST))
                .unwrap_err()
                .code,
            "guardSessionMismatch"
        );
        guard
            .execute(Command::Arm, params(Some(SECOND), 1), Some(SECOND))
            .unwrap();
        assert_eq!(
            guard
                .execute(Command::Disarm, params(Some(FIRST), 2), None)
                .unwrap_err()
                .code,
            "guardSessionMismatch"
        );
        assert!(guard.status(None).unwrap().armed);
    }

    #[test]
    fn failed_transactions_retain_the_previous_policy_and_revision() {
        let (mut guard, store) = setup();
        guard
            .execute(Command::Arm, params(Some(FIRST), 0), Some(FIRST))
            .unwrap();
        store.lock().unwrap().fail_write = true;
        assert_eq!(
            guard
                .execute(Command::Disarm, params(Some(FIRST), 1), None)
                .unwrap_err()
                .code,
            "guardUnavailable"
        );
        let status = guard.status(None).unwrap();
        assert!(status.armed);
        assert_eq!(status.revision, 1);
    }

    #[test]
    fn losing_the_adapter_never_reports_interface_ready() {
        let (mut guard, store) = setup();
        store.lock().unwrap().luid = Some(42);
        guard
            .execute(Command::Arm, params(Some(FIRST), 0), Some(FIRST))
            .unwrap();
        guard
            .execute(Command::Refresh, params(Some(FIRST), 1), Some(FIRST))
            .unwrap();
        store.lock().unwrap().luid = Some(43);
        assert!(!guard.status(Some(FIRST)).unwrap().interface_ready);
    }

    #[test]
    fn every_ip_family_and_ale_direction_has_a_default_block() {
        let state = GuardState {
            armed: true,
            session_id: Some(FIRST.to_owned()),
            ..GuardState::default()
        };
        let rules = policy(&state);
        for layer in [
            Layer::ConnectV4,
            Layer::ConnectV6,
            Layer::AcceptV4,
            Layer::AcceptV6,
        ] {
            let selected: Vec<_> = rules
                .iter()
                .filter(|(candidate, _)| *candidate == layer)
                .map(|(_, rule)| *rule)
                .collect();
            assert_eq!(selected.last(), Some(&Rule::Block));
            assert!(selected.contains(&Rule::Core));
            assert!(selected.contains(&Rule::Loopback));
            assert!(!selected.iter().any(|rule| matches!(rule, Rule::Tunnel(_))));
        }
        assert!(rules.len() < 64);
        assert!(policy(&GuardState::default()).is_empty());
    }

    #[test]
    fn guard_requests_reject_unknown_fields_and_invalid_lease_identifiers() {
        assert!(serde_json::from_str::<GuardParams>(
            r#"{"sessionId":null,"expectedRevision":0,"allowDns":true}"#
        )
        .is_err());
        assert!(!valid_session("ABCDEF0123456789abcdef0123456789"));
        let (mut guard, _) = setup();
        assert_eq!(
            guard
                .execute(
                    Command::Arm,
                    params(Some("not-a-session"), 0),
                    Some("not-a-session")
                )
                .unwrap_err()
                .code,
            "invalidRequest"
        );
    }

    #[test]
    fn status_json_matches_the_version_nine_contract() {
        let (mut guard, _) = setup();
        assert_eq!(
            serde_json::to_value(guard.status(None).unwrap()).unwrap(),
            serde_json::json!({
                "armed": false, "interfaceReady": false, "revision": 0, "sessionId": null
            })
        );
        guard
            .execute(Command::Arm, params(Some(FIRST), 0), Some(FIRST))
            .unwrap();
        assert_eq!(
            serde_json::to_value(guard.status(Some(FIRST)).unwrap()).unwrap(),
            serde_json::json!({
                "armed": true, "interfaceReady": false, "revision": 1, "sessionId": FIRST
            })
        );
    }
}
