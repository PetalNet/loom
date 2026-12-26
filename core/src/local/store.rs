//! What a network on this device has told Loom, kept by Loom.
//!
//! No server has these chats, so this is the only copy that can be read
//! again: the SDK's own caches are filled from here. Everything but the
//! hashed IDs, the order and what is still to be done is encrypted, with a
//! key the app keeps in the system's keystore.

use std::path::Path;

use anyhow::{Context, Result};
use base64::{Engine as _, engine::general_purpose::URL_SAFE_NO_PAD};
use chacha20poly1305::{
    KeyInit, XChaCha20Poly1305, XNonce,
    aead::{Aead, Payload},
};
use rand::RngCore as _;
use rusqlite::{Connection, OptionalExtension as _, params};
use serde::{Serialize, de::DeserializeOwned};
use sha2::{Digest as _, Sha256};

pub(super) struct Store {
    db: Connection,
    cipher: XChaCha20Poly1305,
}

/// What is there was not encrypted with this key.
#[derive(Debug)]
pub(super) struct WrongKey;

impl std::fmt::Display for WrongKey {
    fn fmt(&self, f: &mut std::fmt::Formatter<'_>) -> std::fmt::Result {
        f.write_str("not encrypted with this key")
    }
}

impl std::error::Error for WrongKey {}

/// An event and its place in the order Loom learnt of them.
pub(super) struct Kept {
    pub seq: i64,
    pub event: serde_json::Value,
}

/// Something of the account's that is to reach the network.
pub(super) struct Out<T> {
    pub n: i64,
    /// The engine was given it. What became of it is not known until it says.
    pub handed: bool,
    pub job: T,
}

/// The hash of `parts`, which no two lists of parts share.
pub(super) fn digest(parts: &[&str]) -> [u8; 32] {
    let mut hash = Sha256::new();
    for part in parts {
        hash.update((part.len() as u64).to_be_bytes());
        hash.update(part);
    }
    hash.finalize().into()
}

pub(super) fn short(parts: &[&str]) -> String {
    URL_SAFE_NO_PAD.encode(digest(parts))
}

impl Store {
    const VERSION: i64 = 1;

    pub fn open(path: &Path, key: &[u8; 32]) -> Result<Self> {
        let db = Connection::open(path).context("opening the store")?;
        // What is deleted is overwritten, not only unlinked.
        db.execute_batch(
            "PRAGMA journal_mode = WAL;
             PRAGMA synchronous = FULL;
             PRAGMA secure_delete = ON;
             CREATE TABLE IF NOT EXISTS meta(name TEXT PRIMARY KEY, data BLOB NOT NULL);
             CREATE TABLE IF NOT EXISTS rooms(id TEXT PRIMARY KEY, told INTEGER NOT NULL, data BLOB NOT NULL);
             CREATE TABLE IF NOT EXISTS events(
                 seq INTEGER PRIMARY KEY AUTOINCREMENT,
                 room TEXT NOT NULL, id TEXT NOT NULL UNIQUE,
                 told INTEGER NOT NULL, data BLOB NOT NULL);
             CREATE INDEX IF NOT EXISTS events_by_room ON events(room, seq);
             CREATE INDEX IF NOT EXISTS events_untold ON events(room, seq) WHERE told = 0;
             CREATE TABLE IF NOT EXISTS messages(
                 id TEXT PRIMARY KEY, room TEXT NOT NULL,
                 event TEXT NOT NULL UNIQUE, data BLOB NOT NULL);
             CREATE TABLE IF NOT EXISTS files(id TEXT PRIMARY KEY, room TEXT NOT NULL, data BLOB NOT NULL);
             CREATE TABLE IF NOT EXISTS outbox(
                 n INTEGER PRIMARY KEY AUTOINCREMENT,
                 room TEXT NOT NULL, handed INTEGER NOT NULL, data BLOB NOT NULL);",
        )?;
        let store = Self {
            db,
            cipher: XChaCha20Poly1305::new(key.into()),
        };
        match store.meta::<i64>("version")? {
            None => store.set_meta("version", &Self::VERSION)?,
            Some(Self::VERSION) => {}
            Some(other) => anyhow::bail!("the store is of version {other}"),
        }
        Ok(store)
    }

    /// `place` is what the row is, so that no row can stand in for another.
    fn seal(&self, place: &str, value: &impl Serialize) -> Result<Vec<u8>> {
        let mut nonce = [0; 24];
        rand::rngs::OsRng.fill_bytes(&mut nonce);
        let plain = zeroize::Zeroizing::new(serde_json::to_vec(value)?);
        let sealed = self
            .cipher
            .encrypt(
                &XNonce::from(nonce),
                Payload {
                    msg: &plain,
                    aad: place.as_bytes(),
                },
            )
            .map_err(|_| anyhow::anyhow!("could not encrypt"))?;
        Ok([nonce.as_slice(), &sealed].concat())
    }

    fn open_sealed<T: DeserializeOwned>(&self, place: &str, data: &[u8]) -> Result<T> {
        let (nonce, sealed) = data.split_at_checked(24).context("a cut-off row")?;
        let nonce: [u8; 24] = nonce.try_into()?;
        let plain = self
            .cipher
            .decrypt(
                &XNonce::from(nonce),
                Payload {
                    msg: sealed,
                    aad: place.as_bytes(),
                },
            )
            .map_err(|_| WrongKey)?;
        Ok(serde_json::from_slice(&zeroize::Zeroizing::new(plain))?)
    }

    /// Runs `work` whole or not at all.
    pub fn whole<T>(&self, work: impl FnOnce() -> Result<T>) -> Result<T> {
        self.db.execute_batch("BEGIN IMMEDIATE")?;
        let done = work().and_then(|value| {
            self.db.execute_batch("COMMIT")?;
            Ok(value)
        });
        if done.is_err() {
            let _ = self.db.execute_batch("ROLLBACK");
        }
        done
    }

    pub fn meta<T: DeserializeOwned>(&self, name: &str) -> Result<Option<T>> {
        let row: Option<Vec<u8>> = self
            .db
            .prepare_cached("SELECT data FROM meta WHERE name = ?")?
            .query_row([name], |r| r.get(0))
            .optional()?;
        row.map(|d| self.open_sealed(&format!("meta:{name}"), &d))
            .transpose()
    }

    pub fn set_meta(&self, name: &str, value: &impl Serialize) -> Result<()> {
        let data = self.seal(&format!("meta:{name}"), value)?;
        self.db
            .prepare_cached("INSERT OR REPLACE INTO meta VALUES(?, ?)")?
            .execute(params![name, data])?;
        Ok(())
    }

    pub fn room<T: DeserializeOwned>(&self, id: &str) -> Result<Option<T>> {
        let row: Option<Vec<u8>> = self
            .db
            .prepare_cached("SELECT data FROM rooms WHERE id = ?")?
            .query_row([id], |r| r.get(0))
            .optional()?;
        row.map(|d| self.open_sealed(&format!("room:{id}"), &d))
            .transpose()
    }

    /// Keeps the room, which the SDK then has to be told of.
    pub fn set_room(&self, id: &str, value: &impl Serialize) -> Result<()> {
        let data = self.seal(&format!("room:{id}"), value)?;
        self.db
            .prepare_cached("INSERT OR REPLACE INTO rooms VALUES(?, 0, ?)")?
            .execute(params![id, data])?;
        Ok(())
    }

    pub fn room_ids(&self) -> Result<Vec<String>> {
        let mut rows = self.db.prepare_cached("SELECT id FROM rooms ORDER BY id")?;
        Ok(rows
            .query_map([], |r| r.get(0))?
            .collect::<rusqlite::Result<_>>()?)
    }

    /// The rooms with news the SDK has not been told of.
    pub fn untold_rooms(&self) -> Result<Vec<String>> {
        let mut rows = self.db.prepare_cached(
            "SELECT id FROM rooms WHERE told = 0
             UNION SELECT room FROM events WHERE told = 0 ORDER BY 1",
        )?;
        Ok(rows
            .query_map([], |r| r.get(0))?
            .collect::<rusqlite::Result<_>>()?)
    }

    /// The SDK has lost `room`, so all of it is news again.
    pub fn forget_told(&self, room: &str) -> Result<()> {
        self.db
            .execute("UPDATE rooms SET told = 0 WHERE id = ?", [room])?;
        self.db
            .execute("UPDATE events SET told = 0 WHERE room = ?", [room])?;
        Ok(())
    }

    /// The SDK has everything of `room` up to `seq`, and the room itself if
    /// that is still `as_of`.
    pub fn told(&self, room: &str, seq: i64) -> Result<()> {
        self.db
            .prepare_cached("UPDATE events SET told = 1 WHERE room = ? AND seq <= ? AND told = 0")?
            .execute(params![room, seq])?;
        Ok(())
    }

    pub fn room_told(&self, room: &str) -> Result<()> {
        self.db
            .prepare_cached("UPDATE rooms SET told = 1 WHERE id = ?")?
            .execute([room])?;
        Ok(())
    }

    /// Drops the chat and everything in it.
    pub fn remove_room(&self, room: &str) -> Result<()> {
        for table in ["events", "messages", "files", "outbox"] {
            self.db
                .execute(&format!("DELETE FROM {table} WHERE room = ?"), [room])?;
        }
        self.db.execute("DELETE FROM rooms WHERE id = ?", [room])?;
        Ok(())
    }

    /// Puts the room's events in the order they happened, after some from
    /// long ago were added, and has the SDK told of all of them again.
    pub fn reorder(&self, room: &str) -> Result<()> {
        let mut events = self.page(room, 0, false, usize::try_from(i64::MAX)?)?;
        let places: Vec<i64> = events.iter().map(|e| e.seq).collect();
        events.sort_by_key(|e| e.event["origin_server_ts"].as_u64());
        // Out of the way first: no two may share a place, even for a moment.
        self.db.execute(
            "UPDATE events SET seq = -seq, told = 0 WHERE room = ?",
            [room],
        )?;
        let mut place = self
            .db
            .prepare_cached("UPDATE events SET seq = ? WHERE seq = ?")?;
        for (event, to) in events.iter().zip(places) {
            place.execute([to, -event.seq])?;
        }
        Ok(())
    }

    fn kept(&self, seq: i64, id: &str, data: &[u8]) -> Result<Kept> {
        Ok(Kept {
            seq,
            event: self.open_sealed(&format!("event:{id}"), data)?,
        })
    }

    /// Keeps an event. False if there is one with its ID.
    pub fn add_event(&self, room: &str, event: &serde_json::Value) -> Result<bool> {
        let id = event["event_id"]
            .as_str()
            .context("an event without an ID")?;
        let data = self.seal(&format!("event:{id}"), event)?;
        let added = self
            .db
            .prepare_cached(
                "INSERT OR IGNORE INTO events(room, id, told, data) VALUES(?, ?, 0, ?)",
            )?
            .execute(params![room, id, data])?;
        Ok(added == 1)
    }

    /// Writes over what an event says, such as once it is unsent.
    pub fn replace_event(&self, event: &serde_json::Value) -> Result<()> {
        let id = event["event_id"]
            .as_str()
            .context("an event without an ID")?;
        let data = self.seal(&format!("event:{id}"), event)?;
        self.db
            .prepare_cached("UPDATE events SET data = ? WHERE id = ?")?
            .execute(params![data, id])?;
        Ok(())
    }

    /// Takes an event back that turned out not to have happened.
    pub fn remove_event(&self, room: &str, id: &str) -> Result<()> {
        self.db
            .prepare_cached("DELETE FROM events WHERE room = ? AND id = ?")?
            .execute([room, id])?;
        Ok(())
    }

    pub fn event(&self, room: &str, id: &str) -> Result<Option<Kept>> {
        let row: Option<(i64, Vec<u8>)> = self
            .db
            .prepare_cached("SELECT seq, data FROM events WHERE room = ? AND id = ?")?
            .query_row([room, id], |r| Ok((r.get(0)?, r.get(1)?)))
            .optional()?;
        row.map(|(seq, d)| self.kept(seq, id, &d)).transpose()
    }

    /// Up to `limit` events of the room on one side of `seq`, nearest first.
    pub fn page(&self, room: &str, seq: i64, back: bool, limit: usize) -> Result<Vec<Kept>> {
        let (side, order) = if back { ("<", "DESC") } else { (">", "ASC") };
        self.events(
            &format!(
                "SELECT seq, id, data FROM events WHERE room = ? AND seq {side} ?
                 ORDER BY seq {order} LIMIT ?"
            ),
            params![room, seq, i64::try_from(limit)?],
        )
    }

    /// The newest `limit` events the SDK has not been told of, oldest first,
    /// and whether it lacks some before them.
    pub fn untold(&self, room: &str, limit: usize) -> Result<(Vec<Kept>, bool)> {
        let mut events = self.events(
            "SELECT seq, id, data FROM events WHERE room = ? AND told = 0
             ORDER BY seq DESC LIMIT ?",
            params![room, i64::try_from(limit)? + 1],
        )?;
        let more = events.len() > limit;
        events.truncate(limit);
        events.reverse();
        Ok((events, more))
    }

    fn events(&self, sql: &str, params: impl rusqlite::Params) -> Result<Vec<Kept>> {
        let mut rows = self.db.prepare_cached(sql)?;
        let rows = rows.query_map(params, |r| {
            Ok((
                r.get::<_, i64>(0)?,
                r.get::<_, String>(1)?,
                r.get::<_, Vec<u8>>(2)?,
            ))
        })?;
        rows.map(|row| {
            let (seq, id, data) = row?;
            self.kept(seq, &id, &data)
        })
        .collect()
    }

    /// What is known of a message, by its hashed ID on the network.
    pub fn message<T: DeserializeOwned>(&self, id: &str) -> Result<Option<T>> {
        let row: Option<Vec<u8>> = self
            .db
            .prepare_cached("SELECT data FROM messages WHERE id = ?")?
            .query_row([id], |r| r.get(0))
            .optional()?;
        row.map(|d| self.open_sealed(&format!("message:{id}"), &d))
            .transpose()
    }

    pub fn message_of_event<T: DeserializeOwned>(
        &self,
        room: &str,
        event: &str,
    ) -> Result<Option<(String, T)>> {
        let row: Option<(String, Vec<u8>)> = self
            .db
            .prepare_cached("SELECT id, data FROM messages WHERE room = ? AND event = ?")?
            .query_row([room, event], |r| Ok((r.get(0)?, r.get(1)?)))
            .optional()?;
        row.map(|(id, d)| Ok((id.clone(), self.open_sealed(&format!("message:{id}"), &d)?)))
            .transpose()
    }

    pub fn set_message(
        &self,
        id: &str,
        room: &str,
        event: &str,
        value: &impl Serialize,
    ) -> Result<()> {
        let data = self.seal(&format!("message:{id}"), value)?;
        self.db
            .prepare_cached("INSERT OR REPLACE INTO messages VALUES(?, ?, ?, ?)")?
            .execute(params![id, room, event, data])?;
        Ok(())
    }

    pub fn file<T: DeserializeOwned>(&self, id: &str) -> Result<Option<T>> {
        let row: Option<Vec<u8>> = self
            .db
            .prepare_cached("SELECT data FROM files WHERE id = ?")?
            .query_row([id], |r| r.get(0))
            .optional()?;
        row.map(|d| self.open_sealed(&format!("file:{id}"), &d))
            .transpose()
    }

    pub fn set_file(&self, id: &str, room: &str, value: &impl Serialize) -> Result<()> {
        let data = self.seal(&format!("file:{id}"), value)?;
        self.db
            .prepare_cached("INSERT OR REPLACE INTO files VALUES(?, ?, ?)")?
            .execute(params![id, room, data])?;
        Ok(())
    }

    /// The files in the store at `path`, which needs no key: an erase has to
    /// find them when it is tried again, or when the key is lost.
    pub fn file_ids(path: &Path) -> Result<Vec<String>> {
        if !path.exists() {
            return Ok(Vec::new());
        }
        let db = Connection::open(path).context("opening the store")?;
        let tables = "SELECT count(*) FROM sqlite_master WHERE name = 'files'";
        if db.query_row(tables, [], |r| r.get::<_, i64>(0))? == 0 {
            return Ok(Vec::new());
        }
        let mut rows = db.prepare("SELECT id FROM files")?;
        Ok(rows
            .query_map([], |r| r.get(0))?
            .collect::<rusqlite::Result<_>>()?)
    }

    /// Deletes the store at `path`, and what SQLite keeps beside it.
    pub fn delete(path: &Path) -> Result<()> {
        for end in ["-wal", "-shm", ""] {
            let file = std::path::PathBuf::from(format!("{}{end}", path.display()));
            match std::fs::remove_file(&file) {
                Err(e) if e.kind() != std::io::ErrorKind::NotFound => {
                    return Err(e).context("erasing the store");
                }
                _ => {}
            }
        }
        Ok(())
    }

    pub fn add_out(&self, room: &str, job: &impl Serialize) -> Result<()> {
        // Sealed under the room: the number is not known until it is in.
        let data = self.seal(&format!("out:{room}"), job)?;
        self.db.execute(
            "INSERT INTO outbox(room, handed, data) VALUES(?, 0, ?)",
            params![room, data],
        )?;
        Ok(())
    }

    /// Changes what is waiting to go out.
    pub fn set_out(&self, n: i64, room: &str, job: &impl Serialize) -> Result<()> {
        let data = self.seal(&format!("out:{room}"), job)?;
        self.db
            .execute("UPDATE outbox SET data = ? WHERE n = ?", params![data, n])?;
        Ok(())
    }

    /// What is to go out, in the order it was asked for.
    pub fn outbox<T: DeserializeOwned>(&self) -> Result<Vec<Out<T>>> {
        let mut rows = self
            .db
            .prepare_cached("SELECT n, room, handed, data FROM outbox ORDER BY n")?;
        let rows = rows.query_map([], |r| {
            Ok((
                r.get::<_, i64>(0)?,
                r.get::<_, String>(1)?,
                r.get::<_, bool>(2)?,
                r.get::<_, Vec<u8>>(3)?,
            ))
        })?;
        let mut out = Vec::new();
        for row in rows {
            let (n, room, handed, data) = row?;
            match self.open_sealed(&format!("out:{room}"), &data) {
                Ok(job) => out.push(Out { n, handed, job }),
                // It can never be sent, and holds up nothing else.
                Err(e) => tracing::warn!("a damaged message to send: {e:#}"),
            }
        }
        Ok(out)
    }

    pub fn set_handed(&self, n: i64, handed: bool) -> Result<()> {
        self.db.execute(
            "UPDATE outbox SET handed = ? WHERE n = ?",
            params![handed, n],
        )?;
        Ok(())
    }

    pub fn remove_out(&self, n: i64) -> Result<()> {
        self.db.execute("DELETE FROM outbox WHERE n = ?", [n])?;
        Ok(())
    }
}
