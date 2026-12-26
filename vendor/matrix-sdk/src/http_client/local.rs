//! Loom: rooms of a network that runs on this device.
//!
//! Their server name ends in [`SUFFIX`], which no real server can have. A
//! request that names one is answered by the app, and is refused while the app
//! has nothing to answer it with. It is never sent to the homeserver.

use std::{
    fmt,
    sync::{Arc, OnceLock},
};

use bytes::Bytes;
use matrix_sdk_common::{BoxFuture, SendOutsideWasm, SyncOutsideWasm};
use ruma::{OwnedMxcUri, RoomId, TransactionId};

/// How the server name of every such room, person and file ends.
pub const SUFFIX: &str = ".loom.localhost";

/// Whether the room is on this device.
pub fn is_local(room: &RoomId) -> bool {
    server_of(room).is_some_and(|server| server.ends_with(SUFFIX))
}

/// The server a room's ID names. Not `RoomId::server_name()`, which has none
/// for a name it finds invalid.
fn server_of(room: &RoomId) -> Option<&str> {
    room.as_str().split_once(':').map(|(_, server)| server)
}

/// A new address for a file sent to `room`, if that is on this device. Its
/// server is the room's, so uploading to it goes no further either.
pub(crate) fn new_file(room: &RoomId) -> Option<OwnedMxcUri> {
    let server = server_of(room).filter(|_| is_local(room))?;
    Some(format!("mxc://{server}/{}", TransactionId::new()).into())
}

/// Answers the requests about the rooms on this device.
pub trait LocalRoomHandler: SendOutsideWasm + SyncOutsideWasm {
    /// `path` is the request's path, split and with each part decoded.
    fn handle(
        &self,
        request: http::Request<Bytes>,
        path: Vec<String>,
    ) -> BoxFuture<'static, http::Response<Bytes>>;
}

#[derive(Clone, Default)]
pub(crate) struct LocalRooms(Arc<OnceLock<Arc<dyn LocalRoomHandler>>>);

impl fmt::Debug for LocalRooms {
    fn fmt(&self, f: &mut fmt::Formatter<'_>) -> fmt::Result {
        f.debug_struct("LocalRooms").field("set", &self.0.get().is_some()).finish()
    }
}

/// The parts of the path, if one of them is of a room on this device.
fn local_path(request: &http::Request<Bytes>) -> Option<Vec<String>> {
    let parts: Vec<_> = request
        .uri()
        .path()
        .split('/')
        .map(|part| percent_encoding::percent_decode_str(part).decode_utf8_lossy().into_owned())
        .collect();
    parts.iter().any(|part| part.to_ascii_lowercase().ends_with(SUFFIX)).then_some(parts)
}

impl LocalRooms {
    /// False if there is one already.
    pub(crate) fn set(&self, handler: Arc<dyn LocalRoomHandler>) -> bool {
        self.0.set(handler).is_ok()
    }

    /// The answer to a request about a room on this device, or None for one
    /// that is the homeserver's to answer.
    pub(crate) async fn answer(
        &self,
        request: &http::Request<Bytes>,
    ) -> Option<http::Response<Bytes>> {
        let path = local_path(request)?;
        Some(match self.0.get() {
            Some(handler) => handler.handle(request.clone(), path).await,
            None => http::Response::builder()
                .status(403)
                .body(Bytes::from_static(
                    br#"{"errcode":"M_FORBIDDEN","error":"This chat is on this device only"}"#,
                ))
                .expect("a valid response"),
        })
    }
}
