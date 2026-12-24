//! Whether a room's stored members are the ones the server has (#414).
//!
//! The SDK marks a room's members synced when an answer to `/members` is
//! stored. Such an answer can be older than member events a sync stored
//! while it was on its way, and it overwrites them. Anything may have asked:
//! sending a message does. So the mark alone does not say who is in a room.
//! Here the server's list is compared with the stored one, and that holds
//! only until a sync touches the room's members, or the SDK stores another
//! whole list, again.

use std::{
    collections::{BTreeSet, HashMap},
    sync::Mutex,
    time::Duration,
};

use anyhow::{Result, bail};
use matrix_sdk::{
    Room, RoomMemberships,
    config::RequestConfig,
    ruma::{OwnedRoomId, OwnedUserId, RoomId},
};
use matrix_sdk_base::{
    RoomMembersUpdate,
    sync::{RoomUpdates, State},
};
use matrix_sdk_common::sleep::sleep;
use tokio::sync::{
    broadcast::{Receiver, error::TryRecvError},
    watch,
};

use crate::SdkResult as _;

/// How often one check compares before it gives up until something changes.
const TRIES: usize = 3;

/// How long after a check that failed it is made once more.
const AGAIN: Duration = if cfg!(test) {
    Duration::from_millis(300)
} else {
    Duration::from_secs(30)
};

#[derive(Default)]
struct Count {
    /// Goes up each time the room's stored members are touched.
    moved: u64,
    /// `moved` when the stored members were last seen to be the server's.
    checked: Option<u64>,
    /// `moved` when the server was last seen to have people in the room
    /// whose events cannot be read, and who they are. Asking again before
    /// the members change would say the same.
    unreadable: Option<(u64, Vec<String>)>,
    checking: bool,
    /// A failed check is waiting to be made once more.
    waiting: bool,
    /// Somebody reports the SDK's own reloads of this room ([`Members::watch`]).
    watched: bool,
    /// What the SDK did to the stored members since they were checked.
    reloads: Option<Receiver<RoomMembersUpdate>>,
}

/// Whether the SDK stored a whole member list since this was last asked.
/// Updates that were missed may have been one.
fn reloaded(updates: &mut Receiver<RoomMembersUpdate>) -> bool {
    loop {
        match updates.try_recv() {
            Ok(RoomMembersUpdate::Partial(_)) => {}
            Err(TryRecvError::Empty) => return false,
            Ok(RoomMembersUpdate::FullReload) | Err(_) => return true,
        }
    }
}

pub(crate) struct Members {
    rooms: Mutex<HashMap<OwnedRoomId, Count>>,
    changes: watch::Sender<u64>,
}

impl Default for Members {
    fn default() -> Self {
        Self {
            rooms: Default::default(),
            changes: watch::channel(0).0,
        }
    }
}

impl Members {
    /// Changes each time an answer of [`Members::checked`] may have.
    pub fn subscribe(&self) -> watch::Receiver<u64> {
        self.changes.subscribe()
    }

    fn changed(&self) {
        self.changes.send_modify(|n| *n = n.wrapping_add(1));
    }

    /// A sync's rooms are stored: a member event, or a gap that may hide
    /// one, ends what was known of a room's members.
    pub fn synced(&self, updates: &RoomUpdates) {
        let mut any = false;
        for (id, room) in &updates.joined {
            let member = |kind: Option<String>| kind.as_deref() == Some("m.room.member");
            let (State::Before(state) | State::After(state)) = &room.state;
            let touched = room.timeline.limited
                || state
                    .iter()
                    .any(|e| member(e.get_field("type").ok().flatten()))
                || room
                    .timeline
                    .events
                    .iter()
                    .any(|e| member(e.raw().get_field("type").ok().flatten()));
            if touched {
                self.rooms
                    .lock()
                    .unwrap()
                    .entry(id.clone())
                    .or_default()
                    .moved += 1;
                any = true;
            }
        }
        if any {
            self.changed();
        }
    }

    /// A sync ended without saying what it stored: nothing is known.
    pub fn lost(&self) {
        for count in self.rooms.lock().unwrap().values_mut() {
            count.moved += 1;
        }
        self.changed();
    }

    fn moved(&self, room: &RoomId) -> u64 {
        self.rooms.lock().unwrap().get(room).map_or(0, |c| c.moved)
    }

    /// The stored members are the server's, and nothing has touched them
    /// since: no sync, and no whole list the SDK stored, which can be an
    /// older one. Without the SDK's own mark an answer may be on its way
    /// that overwrites them.
    pub fn checked(&self, room: &Room) -> bool {
        self.since(room, |count| count.checked == Some(count.moved))
            .unwrap_or(false)
    }

    /// The people the server has in the room whose events cannot be read, as
    /// a check found that still holds. The room is not [`Members::checked`]
    /// with any, and there is nothing to ask again. Empty when there are
    /// none, or none are known.
    pub fn unreadable(&self, room: &Room) -> Vec<String> {
        self.since(room, |count| match &count.unreadable {
            Some((moved, people)) if *moved == count.moved => people.clone(),
            _ => Vec::new(),
        })
        .unwrap_or_default()
    }

    /// Reads what a check found, once whatever touched the stored members
    /// since is counted.
    fn since<T>(&self, room: &Room, read: impl FnOnce(&Count) -> T) -> Option<T> {
        let mut rooms = self.rooms.lock().unwrap();
        let count = rooms.get_mut(room.room_id())?;
        if count.reloads.as_mut().is_some_and(reloaded) {
            count.reloads = None;
            count.moved += 1;
        }
        room.are_members_synced().then(|| read(count))
    }

    /// [`Members::check`], and once more after a while when it fails: the
    /// lock would otherwise wait for something unrelated to happen. After
    /// that it is made again when something touches the room or its chat is
    /// opened. Then reports each whole list the SDK stores for the room, so
    /// whoever asked is to run this apart.
    pub async fn settle(&self, room: &Room, most: usize) {
        if !self.tried(room, most).await && self.flag(room, |c| &mut c.waiting) {
            sleep(AGAIN).await;
            if !self.checked(room) && self.unreadable(room).is_empty() {
                self.tried(room, most).await;
            }
            self.unflag(room, |c| &mut c.waiting);
        }
        if self.flag(room, |c| &mut c.watched) {
            self.watch(room).await;
        }
    }

    async fn tried(&self, room: &Room, most: usize) -> bool {
        self.check(room, most).await.unwrap_or_else(|e| {
            tracing::warn!("members of a room: {e}");
            false
        })
    }

    /// Sets a flag of the room's, and whether it was not set before.
    fn flag(&self, room: &Room, of: fn(&mut Count) -> &mut bool) -> bool {
        let mut rooms = self.rooms.lock().unwrap();
        !std::mem::replace(
            of(rooms.entry(room.room_id().to_owned()).or_default()),
            true,
        )
    }

    fn unflag(&self, room: &Room, of: fn(&mut Count) -> &mut bool) {
        if let Some(count) = self.rooms.lock().unwrap().get_mut(room.room_id()) {
            *of(count) = false;
        }
    }

    /// Says so each time the SDK has stored a whole member list for `room`.
    async fn watch(&self, room: &Room) {
        use tokio::sync::broadcast::error::RecvError;
        let mut updates = room.room_member_updates_sender.subscribe();
        loop {
            match updates.recv().await {
                Ok(RoomMembersUpdate::Partial(_)) => {}
                Ok(RoomMembersUpdate::FullReload) | Err(RecvError::Lagged(_)) => self.changed(),
                Err(RecvError::Closed) => return,
            }
        }
    }

    /// Makes the stored members the server's, asking for them when they are
    /// not, and remembers it for [`Members::checked`]. More than `most`
    /// people are fetched when they are missing and not compared. One check
    /// of a room runs at a time. False when it could not be settled. People
    /// whose events cannot be read settle it too: the members are then not
    /// checked, and [`Members::unreadable`] has them.
    pub async fn check(&self, room: &Room, most: usize) -> Result<bool> {
        struct Done<'a>(&'a Members, &'a RoomId);
        impl Drop for Done<'_> {
            fn drop(&mut self) {
                if let Some(count) = self.0.rooms.lock().unwrap().get_mut(self.1) {
                    count.checking = false;
                }
            }
        }
        let id = room.room_id();
        {
            let mut rooms = self.rooms.lock().unwrap();
            let count = rooms.entry(id.to_owned()).or_default();
            if std::mem::replace(&mut count.checking, true) {
                // That one says when it is done, and is tried again.
                return Ok(true);
            }
        }
        let _done = Done(self, id);
        for _ in 0..TRIES {
            room.sync_members().await.sdk()?;
            if !room.are_members_synced() {
                // Its members are not this account's to see, or a gap came.
                continue;
            }
            let mut reloads = room.room_member_updates_sender.subscribe();
            let moved = self.moved(id);
            if stored(room).await?.len() > most {
                return Ok(true);
            }
            // Asked here and not through the SDK, which hands out an answer
            // that is already on its way to whoever asks meanwhile.
            let Present {
                mut people,
                unreadable,
            } = on_server(room).await?;
            let mut held = stored(room).await?;
            // The store may have one of those from an earlier event.
            for of in [&mut people, &mut held] {
                of.retain(|(user, _)| !unreadable.iter().any(|id| id == user.as_str()));
            }
            let same = people == held;
            {
                let mut rooms = self.rooms.lock().unwrap();
                let count = rooms.entry(id.to_owned()).or_default();
                if count.moved != moved || !room.are_members_synced() || reloaded(&mut reloads) {
                    continue;
                }
                if same {
                    if unreadable.is_empty() {
                        count.checked = Some(moved);
                    } else {
                        count.unreadable = Some((moved, unreadable));
                    }
                    count.reloads = Some(reloads);
                }
            }
            if same {
                self.changed();
                return Ok(true);
            }
            room.mark_members_missing();
        }
        Ok(false)
    }
}

/// Everyone the store has as joined (true) or invited (false).
async fn stored(room: &Room) -> Result<BTreeSet<(OwnedUserId, bool)>> {
    let client = room.client();
    let store = client.state_store();
    let mut people = BTreeSet::new();
    for (memberships, joined) in [
        (RoomMemberships::JOIN, true),
        (RoomMemberships::INVITE, false),
    ] {
        let users = store
            .get_user_ids(room.room_id(), memberships)
            .await
            .sdk()?;
        people.extend(users.into_iter().map(|user| (user, joined)));
    }
    Ok(people)
}

/// Everyone the server says is in a room.
pub(crate) struct Present {
    /// Who is joined (true) or invited (false), by events the SDK can read.
    pub people: BTreeSet<(OwnedUserId, bool)>,
    /// The state keys of the joined and invited whose events it cannot.
    pub unreadable: Vec<String>,
}

/// Who is in the room as the server answers now. Who an event is about, and
/// whether they are in, is read from the event itself: someone whose event
/// the SDK cannot read otherwise, such as one with a name that is no text,
/// is there all the same. An event that does not say even that is an error:
/// nobody knows who it stands for.
pub(crate) async fn on_server(room: &Room) -> Result<Present> {
    use matrix_sdk::ruma::{
        api::client::membership::get_member_events::v3::Request,
        events::room::member::MembershipState,
    };
    let mut request = Request::new(room.room_id().to_owned());
    // A room can have had many more people than it has.
    request.not_membership = Some(MembershipState::Leave);
    let answer = room
        .client()
        .send(request)
        .with_request_config(
            // As the SDK's own request for them: some servers take longer
            // than its usual time.
            RequestConfig::new()
                .timeout(Duration::from_secs(60))
                .retry_limit(3),
        )
        .await
        .sdk()?;
    let mut present = Present {
        people: BTreeSet::new(),
        unreadable: Vec::new(),
    };
    for event in &answer.chunk {
        let raw: serde_json::Value = serde_json::from_str(event.json().get())?;
        let (Some(user), Some(membership)) = (
            raw["state_key"].as_str(),
            raw["content"]["membership"].as_str(),
        ) else {
            bail!("a member event does not say who is in the room");
        };
        let joined = match membership {
            "join" => true,
            "invite" => false,
            _ => continue,
        };
        match event.deserialize() {
            Ok(member) => {
                present
                    .people
                    .insert((member.state_key().to_owned(), joined));
            }
            // An ID is never longer than this.
            Err(_) => present.unreadable.push(user.chars().take(255).collect()),
        }
    }
    present.unreadable.sort();
    Ok(present)
}
