//! Private, Olm-encrypted Loom client discovery over `to-device` messages.
//!
//! Loom never writes room state, message tags or public device metadata to
//! advertise itself. Instead, when enabled by the user's "Loom client
//! discovery" setting, opening a joined encrypted Matrix direct chat sends a
//! single Olm-encrypted `dev.petalnet.loom.hello` to-device message to each
//! newly seen device of the other person. Non-Loom clients ignore unknown
//! to-device events silently; another Loom client replies directly to the
//! sender's device with its supported feature list, and only when the sender
//! is already its partner in a joined encrypted Matrix direct chat.

use std::collections::{BTreeSet, HashMap, HashSet};
use std::path::{Path, PathBuf};
use std::sync::{Arc, Mutex};

use matrix_sdk::Client;
use matrix_sdk::deserialized_responses::{EncryptionInfo, VerificationState};
use matrix_sdk::encryption::identities::Device;
use matrix_sdk::ruma::events::{AnyToDeviceEvent, AnyToDeviceEventContent};
use matrix_sdk::ruma::serde::Raw;
use matrix_sdk::ruma::{OwnedDeviceId, OwnedRoomId, OwnedUserId, UserId};
use matrix_sdk_base::crypto::CollectStrategy;
use serde::{Deserialize, Serialize};
use tracing::debug;
#[cfg(not(target_family = "wasm"))]
use tracing::warn;

use crate::{RoomSummary, Roster, Stale, direct_member, now_ms};

/// Custom Olm-encrypted to-device event type for Loom client negotiation.
pub const EVENT_TYPE: &str = "dev.petalnet.loom.hello";

/// Wire version of [`HelloPayload`].
pub const PROTOCOL_VERSION: u32 = 1;

/// Loom-only capabilities this build can negotiate with another Loom client.
/// Future Loom extensions add stable identifiers here and gate UI/wire
/// behaviour on the negotiated room feature set (#402, #434).
pub const SUPPORTED_FEATURES: &[&str] = &[];

/// Minimum interval between automatic replies to the same `(user, device)`.
const REPLY_COOLDOWN_MS: u64 = 60_000;

/// Who this account runs Loom client discovery with.
#[derive(Clone, Copy, Debug, Default, PartialEq, Eq)]
pub enum DiscoveryMode {
    /// Never send or answer Loom discovery messages, and hide Loom badges.
    Off,
    /// Only negotiate in encrypted direct chats with verified people.
    #[default]
    Verified,
    /// Automatically negotiate in joined encrypted Matrix direct chats.
    Direct,
}

impl DiscoveryMode {
    pub fn parse(raw: &str) -> Self {
        match raw {
            "off" => Self::Off,
            "direct" => Self::Direct,
            _ => Self::Verified,
        }
    }

    pub fn as_str(self) -> &'static str {
        match self {
            Self::Off => "off",
            Self::Verified => "verified",
            Self::Direct => "direct",
        }
    }
}

#[derive(Clone, Debug, Serialize, Deserialize, PartialEq, Eq)]
pub struct HelloPayload {
    pub v: u32,
    #[serde(default)]
    pub want_reply: bool,
    #[serde(default)]
    pub features: Vec<String>,
}

impl HelloPayload {
    pub fn outgoing(want_reply: bool) -> Self {
        Self {
            v: PROTOCOL_VERSION,
            want_reply,
            features: SUPPORTED_FEATURES.iter().map(|s| (*s).to_owned()).collect(),
        }
    }
}

/// Capabilities supported by both sides, sorted and deduplicated.
pub fn negotiate_features(peer: &[String], local: &[&str]) -> Vec<String> {
    let mut matched = BTreeSet::new();
    for f in peer {
        if local.contains(&f.as_str()) {
            matched.insert(f.clone());
        }
    }
    matched.into_iter().collect()
}

#[derive(Clone, Debug, Serialize, Deserialize, PartialEq, Eq)]
struct PeerDevice {
    version: u32,
    #[serde(default)]
    features: Vec<String>,
}

#[cfg(not(target_family = "wasm"))]
#[derive(Default, Serialize, Deserialize)]
struct PersistedState {
    peers: HashMap<String, HashMap<String, PeerDevice>>,
    probed: HashMap<String, Vec<String>>,
    #[serde(default)]
    verified: Vec<String>,
}

#[derive(Default)]
struct State {
    mode: DiscoveryMode,
    peers: HashMap<OwnedUserId, HashMap<OwnedDeviceId, PeerDevice>>,
    probed: HashMap<OwnedUserId, HashSet<OwnedDeviceId>>,
    verified_peers: HashSet<OwnedUserId>,
    replied_at: HashMap<(OwnedUserId, OwnedDeviceId), u64>,
}

/// Per-session state for Loom client discovery. Stored locally only (never
/// written to Matrix account data or room state).
pub(crate) struct Discovery {
    state: Mutex<State>,
    #[cfg(not(target_family = "wasm"))]
    store_path: Option<PathBuf>,
    #[cfg(target_family = "wasm")]
    _store_path: Option<PathBuf>,
}

impl Discovery {
    pub(crate) fn new(data_dir: &Path) -> Self {
        #[cfg(not(target_family = "wasm"))]
        let store_path =
            (!data_dir.as_os_str().is_empty()).then(|| data_dir.join("loom-discovery.json"));
        #[cfg(target_family = "wasm")]
        let store_path: Option<PathBuf> = {
            let _ = data_dir;
            None
        };

        let mut initial = State::default();
        #[cfg(not(target_family = "wasm"))]
        if let Some(ref path) = store_path {
            load_persisted(path, &mut initial);
        }

        Self {
            state: Mutex::new(initial),
            #[cfg(not(target_family = "wasm"))]
            store_path,
            #[cfg(target_family = "wasm")]
            _store_path: store_path,
        }
    }

    pub(crate) fn mode(&self) -> DiscoveryMode {
        self.state.lock().unwrap().mode
    }

    /// Updates the discovery mode. Returns true if the mode changed.
    pub(crate) fn set_mode(&self, mode: DiscoveryMode) -> bool {
        let mut s = self.state.lock().unwrap();
        if s.mode == mode {
            return false;
        }
        s.mode = mode;
        true
    }

    /// Applies known Loom discovery status onto a summarized Matrix DM row.
    pub(crate) fn apply(&self, row: &mut RoomSummary) {
        row.loom_peer = false;
        row.loom_features.clear();
        if row.network != "matrix"
            || row.local_bridge
            || row.is_bridge_bot
            || !row.encrypted
            || !row.is_direct
        {
            return;
        }
        let Some(ref member) = row.direct_member else {
            return;
        };
        let Ok(peer_id) = <&UserId>::try_from(member.as_str()) else {
            return;
        };
        let s = self.state.lock().unwrap();
        match s.mode {
            DiscoveryMode::Off => return,
            DiscoveryMode::Verified if !s.verified_peers.contains(peer_id) => return,
            DiscoveryMode::Verified | DiscoveryMode::Direct => {}
        }
        let Some(devices) = s.peers.get(peer_id) else {
            return;
        };
        if devices.is_empty() {
            return;
        }
        row.loom_peer = true;
        let all_peer_features: Vec<String> = devices
            .values()
            .flat_map(|d| d.features.iter().cloned())
            .collect();
        row.loom_features = negotiate_features(&all_peer_features, SUPPORTED_FEATURES);
    }

    /// Registers the Olm to-device listener on `client`.
    pub(crate) fn attach(
        self: &Arc<Self>,
        client: &Client,
        changes: tokio::sync::broadcast::Sender<Stale>,
    ) {
        let this = Arc::clone(self);
        client.add_event_handler(
            move |raw: Raw<AnyToDeviceEvent>, info: Option<EncryptionInfo>, c: Client| {
                let this = Arc::clone(&this);
                let changes = changes.clone();
                async move {
                    this.on_to_device(&c, raw, info, &changes).await;
                }
            },
        );
    }

    /// Handles an incoming to-device event. Strictly requires Olm encryption
    /// and a joined encrypted Matrix DM with the sender so strangers cannot
    /// probe whether this account uses Loom.
    async fn on_to_device(
        &self,
        client: &Client,
        raw: Raw<AnyToDeviceEvent>,
        info: Option<EncryptionInfo>,
        changes: &tokio::sync::broadcast::Sender<Stale>,
    ) {
        // Reject unencrypted to-device events: only genuine Olm traffic is accepted.
        let Some(info) = info else {
            return;
        };
        let Ok(Some(ev_type)) = raw.get_field::<String>("type") else {
            return;
        };
        if ev_type != EVENT_TYPE {
            return;
        }
        let mode = self.mode();
        if mode == DiscoveryMode::Off {
            return;
        }
        if client.user_id() == Some(&*info.sender) {
            return;
        }
        let Some(sender_device) = info.sender_device.clone() else {
            return;
        };
        let Ok(Some(payload)) = raw.get_field::<HelloPayload>("content") else {
            return;
        };
        if payload.v < 1 {
            return;
        }

        // Anti-fingerprinting: only engage with someone who is our direct_member
        // in at least one joined, encrypted Matrix DM.
        let dm_rooms = encrypted_direct_rooms_with(client, &info.sender).await;
        if dm_rooms.is_empty() {
            return;
        }

        let verified = matches!(info.verification_state, VerificationState::Verified)
            || is_user_verified(client, &info.sender).await;
        if mode == DiscoveryMode::Verified && !verified {
            return;
        }

        let should_reply = {
            let mut s = self.state.lock().unwrap();
            if verified {
                s.verified_peers.insert(info.sender.clone());
            } else {
                s.verified_peers.remove(&info.sender);
            }
            s.peers.entry(info.sender.clone()).or_default().insert(
                sender_device.clone(),
                PeerDevice {
                    version: payload.v,
                    features: payload.features,
                },
            );
            s.probed
                .entry(info.sender.clone())
                .or_default()
                .insert(sender_device.clone());
            let allow_reply = if payload.want_reply {
                let now = now_ms();
                let key = (info.sender.clone(), sender_device.clone());
                let recent = s
                    .replied_at
                    .get(&key)
                    .is_some_and(|t| now.saturating_sub(*t) < REPLY_COOLDOWN_MS);
                if !recent {
                    s.replied_at.insert(key, now);
                    true
                } else {
                    false
                }
            } else {
                false
            };
            self.persist_locked(&s);
            allow_reply
        };

        let _ = changes.send(Stale {
            rooms: dm_rooms.into_iter().collect(),
            ..Default::default()
        });

        if should_reply
            && let Err(e) = send_hello_to_device(client, &info.sender, &sender_device, false).await
        {
            debug!("loom discovery reply to {}: {e}", info.sender);
        }
    }

    /// Lazily probes newly seen devices of the other person in a joined
    /// encrypted Matrix DM. Prunes logged-out Loom devices so badges never go
    /// stale.
    pub(crate) async fn probe_room(
        &self,
        client: &Client,
        room_id: &matrix_sdk::ruma::RoomId,
        changes: &tokio::sync::broadcast::Sender<Stale>,
    ) {
        let mode = self.mode();
        if mode == DiscoveryMode::Off {
            return;
        }
        if matrix_sdk::local_rooms::is_local(room_id) {
            return;
        }
        let Some(room) = client.get_room(room_id) else {
            return;
        };
        if room.state() != matrix_sdk::RoomState::Joined
            || !room.encryption_state().is_encrypted()
            || !is_plain_matrix_room(&room).await
        {
            return;
        }
        let roster = Roster::default();
        let Some(member) = direct_member(&room, &roster).await else {
            return;
        };
        let Ok(peer_id) = OwnedUserId::try_from(member.as_str()) else {
            return;
        };
        if client.user_id() == Some(&*peer_id) {
            return;
        }

        let verified = is_user_verified(client, &peer_id).await;
        {
            let mut s = self.state.lock().unwrap();
            let changed = if verified {
                s.verified_peers.insert(peer_id.clone())
            } else {
                s.verified_peers.remove(&peer_id)
            };
            if changed {
                self.persist_locked(&s);
                let _ = changes.send(Stale {
                    rooms: HashSet::from([room_id.to_owned()]),
                    ..Default::default()
                });
            }
        }
        if mode == DiscoveryMode::Verified && !verified {
            return;
        }

        let Ok(user_devices) = client.encryption().get_user_devices(&peer_id).await else {
            return;
        };
        let live_devices: Vec<Device> = user_devices.devices().collect();
        let live_ids: HashSet<OwnedDeviceId> = live_devices
            .iter()
            .map(|d| d.device_id().to_owned())
            .collect();

        let (to_probe, pruned) = {
            let mut s = self.state.lock().unwrap();
            let mut pruned = false;
            if let Some(known) = s.peers.get_mut(&peer_id) {
                let before = known.len();
                known.retain(|id, _| live_ids.contains(id));
                if known.len() != before {
                    pruned = true;
                }
                if known.is_empty() {
                    s.peers.remove(&peer_id);
                }
            }
            if let Some(probed) = s.probed.get_mut(&peer_id) {
                probed.retain(|id| live_ids.contains(id));
            }
            let State { peers, probed, .. } = &mut *s;
            let probed_set = probed.entry(peer_id.clone()).or_default();
            let known_set = peers.get(&peer_id);
            let mut fresh = Vec::new();
            for dev in live_devices {
                let id = dev.device_id().to_owned();
                let already_known = known_set.is_some_and(|k| k.contains_key(&id));
                if !already_known && probed_set.insert(id) {
                    fresh.push(dev);
                }
            }
            if pruned || !fresh.is_empty() {
                self.persist_locked(&s);
            }
            (fresh, pruned)
        };

        if pruned {
            let _ = changes.send(Stale {
                rooms: HashSet::from([room_id.to_owned()]),
                ..Default::default()
            });
        }

        if to_probe.is_empty() {
            return;
        }

        match send_hello_to_devices(client, &to_probe, true).await {
            Ok(failures) if !failures.is_empty() => {
                let mut s = self.state.lock().unwrap();
                if let Some(probed) = s.probed.get_mut(&peer_id) {
                    for (_, dev_id) in failures {
                        probed.remove(&dev_id);
                    }
                    self.persist_locked(&s);
                }
            }
            Ok(_) => {}
            Err(e) => {
                debug!("loom discovery probe for {peer_id}: {e}");
                let mut s = self.state.lock().unwrap();
                if let Some(probed) = s.probed.get_mut(&peer_id) {
                    for dev in &to_probe {
                        probed.remove(dev.device_id());
                    }
                    self.persist_locked(&s);
                }
            }
        }
    }

    fn persist_locked(&self, s: &State) {
        #[cfg(not(target_family = "wasm"))]
        if let Some(ref path) = self.store_path {
            let persisted = PersistedState {
                peers: s
                    .peers
                    .iter()
                    .map(|(u, ds)| {
                        (
                            u.to_string(),
                            ds.iter().map(|(d, p)| (d.to_string(), p.clone())).collect(),
                        )
                    })
                    .collect(),
                probed: s
                    .probed
                    .iter()
                    .map(|(u, ds)| (u.to_string(), ds.iter().map(ToString::to_string).collect()))
                    .collect(),
                verified: s.verified_peers.iter().map(ToString::to_string).collect(),
            };
            if let Ok(json) = serde_json::to_vec(&persisted)
                && let Err(e) = std::fs::write(path, json)
            {
                warn!("loom discovery persist: {e}");
            }
        }
        #[cfg(target_family = "wasm")]
        let _ = s;
    }
}

#[cfg(not(target_family = "wasm"))]
fn load_persisted(path: &Path, into: &mut State) {
    let Ok(bytes) = std::fs::read(path) else {
        return;
    };
    let Ok(persisted) = serde_json::from_slice::<PersistedState>(&bytes) else {
        return;
    };
    for (u, ds) in persisted.peers {
        let Ok(uid) = OwnedUserId::try_from(u.as_str()) else {
            continue;
        };
        let map: HashMap<OwnedDeviceId, PeerDevice> = ds
            .into_iter()
            .map(|(d, p)| (OwnedDeviceId::from(d), p))
            .collect();
        if !map.is_empty() {
            into.peers.insert(uid, map);
        }
    }
    for (u, ds) in persisted.probed {
        let Ok(uid) = OwnedUserId::try_from(u.as_str()) else {
            continue;
        };
        let set: HashSet<OwnedDeviceId> = ds.into_iter().map(OwnedDeviceId::from).collect();
        if !set.is_empty() {
            into.probed.insert(uid, set);
        }
    }
    for u in persisted.verified {
        if let Ok(uid) = OwnedUserId::try_from(u.as_str()) {
            into.verified_peers.insert(uid);
        }
    }
}

async fn is_user_verified(client: &Client, user_id: &UserId) -> bool {
    client
        .encryption()
        .get_user_identity(user_id)
        .await
        .ok()
        .flatten()
        .is_some_and(|id| id.is_verified())
}

async fn is_plain_matrix_room(room: &matrix_sdk::Room) -> bool {
    crate::raw_state(room, "m.bridge").await.is_empty()
        && crate::raw_state(room, "uk.half-shot.bridge")
            .await
            .is_empty()
}

async fn encrypted_direct_rooms_with(client: &Client, peer: &UserId) -> Vec<OwnedRoomId> {
    let mut matched = Vec::new();
    for room in client.joined_rooms() {
        if matrix_sdk::local_rooms::is_local(room.room_id())
            || !room.encryption_state().is_encrypted()
            || !is_plain_matrix_room(&room).await
        {
            continue;
        }
        let roster = Roster::default();
        if direct_member(&room, &roster).await.as_deref() == Some(peer.as_str()) {
            matched.push(room.room_id().to_owned());
        }
    }
    matched
}

async fn send_hello_to_device(
    client: &Client,
    user_id: &UserId,
    device_id: &matrix_sdk::ruma::DeviceId,
    want_reply: bool,
) -> matrix_sdk::Result<()> {
    let Some(device) = client.encryption().get_device(user_id, device_id).await? else {
        return Ok(());
    };
    let _ = send_hello_to_devices(client, &[device], want_reply).await?;
    Ok(())
}

async fn send_hello_to_devices(
    client: &Client,
    devices: &[Device],
    want_reply: bool,
) -> matrix_sdk::Result<Vec<(OwnedUserId, OwnedDeviceId)>> {
    let payload = HelloPayload::outgoing(want_reply);
    let raw = Raw::<AnyToDeviceEventContent>::from_json(
        serde_json::value::to_raw_value(&payload).expect("HelloPayload serializes"),
    );
    let refs: Vec<&Device> = devices.iter().collect();
    client
        .encryption()
        .encrypt_and_send_raw_to_device(refs, EVENT_TYPE, raw, CollectStrategy::AllDevices)
        .await
}

#[cfg(test)]
mod tests {
    use super::*;

    fn matrix_dm_row(peer: &str) -> RoomSummary {
        RoomSummary {
            id: "!dm:loom.test".into(),
            name: "Wren".into(),
            last_sender: None,
            last_message: None,
            last_ts: None,
            preview_settled: true,
            last_read: false,
            order: Some(0),
            unread: 0,
            encrypted: true,
            network: "matrix".into(),
            bridge_name: None,
            bridge_icon: None,
            bridge_account: None,
            login_network: None,
            bridge_host: None,
            dm_identifiers: vec![],
            dm_user: Some(peer.into()),
            direct_member: Some(peer.into()),
            lone_member: Some(peer.into()),
            member_count: Some(2),
            is_direct: true,
            marked_unread: false,
            invite: false,
            asked: false,
            inviter: None,
            is_space: false,
            is_channel: false,
            server: None,
            is_bridge_bot: false,
            favourite: false,
            pin_order: None,
            low_priority: false,
            muted: false,
            avatar: None,
            faces: vec![],
            local_bridge: false,
            read_only: false,
            archived: false,
            reactions: true,
            formatting: true,
            replies: true,
            edits: true,
            deletes: true,
            locations: true,
            threads: true,
            polls: true,
            poll_ends: true,
            hidden_polls: true,
            poll_max_answers: 20,
            poll_answer_length: 200,
            poll_repeats: true,
            loom_peer: false,
            loom_features: vec![],
        }
    }

    #[test]
    fn mode_parsing_defaults_to_verified() {
        assert_eq!(DiscoveryMode::parse("off"), DiscoveryMode::Off);
        assert_eq!(DiscoveryMode::parse("verified"), DiscoveryMode::Verified);
        assert_eq!(DiscoveryMode::parse("direct"), DiscoveryMode::Direct);
        assert_eq!(DiscoveryMode::parse("anything"), DiscoveryMode::Verified);
    }

    #[test]
    fn feature_negotiation_intersects_and_sorts() {
        let peer = vec![
            "live_typing.v1".to_owned(),
            "unknown.v9".to_owned(),
            "effects.v1".to_owned(),
            "effects.v1".to_owned(),
        ];
        let local = ["effects.v1", "live_typing.v1", "extra.v1"];
        assert_eq!(
            negotiate_features(&peer, &local),
            vec!["effects.v1".to_owned(), "live_typing.v1".to_owned()]
        );
    }

    #[test]
    fn apply_respects_mode_encryption_and_verification() {
        let dir = std::env::temp_dir().join(format!("loom-disc-{}", now_ms()));
        std::fs::create_dir_all(&dir).unwrap();
        let disc = Discovery::new(&dir);
        let peer = OwnedUserId::try_from("@wren:loom.test").unwrap();
        let dev = OwnedDeviceId::from("LOOMDEV1");

        {
            let mut s = disc.state.lock().unwrap();
            s.peers.entry(peer.clone()).or_default().insert(
                dev.clone(),
                PeerDevice {
                    version: 1,
                    features: vec![],
                },
            );
        }

        // Default is Verified: unverified peer stays plain Matrix.
        let mut row = matrix_dm_row("@wren:loom.test");
        disc.apply(&mut row);
        assert!(!row.loom_peer);

        // Switching to Direct reveals the discovered Loom peer.
        assert!(disc.set_mode(DiscoveryMode::Direct));
        disc.apply(&mut row);
        assert!(row.loom_peer);

        // Unencrypted rooms never show as Loom-negotiated.
        row.encrypted = false;
        disc.apply(&mut row);
        assert!(!row.loom_peer);
        row.encrypted = true;

        // Bridged rooms never show as Loom-negotiated.
        row.network = "whatsapp".into();
        disc.apply(&mut row);
        assert!(!row.loom_peer);
        row.network = "matrix".into();

        // Off hides Loom status immediately.
        assert!(disc.set_mode(DiscoveryMode::Off));
        disc.apply(&mut row);
        assert!(!row.loom_peer);

        // Verified shows once the peer is verified.
        assert!(disc.set_mode(DiscoveryMode::Verified));
        disc.state.lock().unwrap().verified_peers.insert(peer);
        disc.apply(&mut row);
        assert!(row.loom_peer);

        // Persisted state round-trips through a fresh Discovery instance.
        {
            let s = disc.state.lock().unwrap();
            disc.persist_locked(&s);
        }
        let reloaded = Discovery::new(&dir);
        let mut row2 = matrix_dm_row("@wren:loom.test");
        reloaded.apply(&mut row2);
        assert!(row2.loom_peer);

        let _ = std::fs::remove_dir_all(&dir);
    }
}
