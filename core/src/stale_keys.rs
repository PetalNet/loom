//! Noticing a crypto store that has fallen behind the server (#333).
//!
//! A device whose local store was rolled back (a restored backup, a copied
//! browser profile, a write the browser dropped) makes one-time keys under
//! IDs the server already holds with other contents. The server refuses
//! each upload with "One time key … already exists", and the SDK tries the
//! same upload again around every /sync, forever. Nothing on the device can
//! repair it: the keys the server hands out no longer match this store.
//!
//! The SDK reports the refusal only in its log, so [`KeyConflicts`] reads
//! it there. The sync loop counts the refusals and stops once they repeat;
//! see `LoomClient::observe_sync`.

use std::{
    cell::RefCell,
    future::Future,
    sync::{
        Arc,
        atomic::{AtomicU64, Ordering},
    },
};

use tracing::{Event, Level, Subscriber, field::Field};
use tracing_subscriber::{Layer, layer::Context};

thread_local! {
    /// The count of the sync being polled on this thread, if any.
    static COUNT: RefCell<Option<Arc<AtomicU64>>> = const { RefCell::new(None) };
}

/// The sync state once uploads keep being refused. The loop has ended; only
/// signing in again, as a new device with a new store, starts another.
pub const STATE: &str = "stale-keys";

/// How many syncs in a row must each see a refusal. One alone could be
/// another tab's write, which reloading the store under its lock repairs.
pub(crate) const STRIKES: u32 = 3;

/// Runs `sync`, adding to `count` each refusal [`KeyConflicts`] sees it
/// log. The SDK logs a failed request from the task that sent it, so each
/// account's sync counts only its own.
pub(crate) async fn counting<T>(count: &Arc<AtomicU64>, sync: impl Future<Output = T>) -> T {
    let mut sync = std::pin::pin!(sync);
    std::future::poll_fn(|cx| {
        let outer = COUNT.replace(Some(count.clone()));
        let polled = sync.as_mut().poll(cx);
        COUNT.set(outer);
        polled
    })
    .await
}

/// Whether a failed request's text is the server refusing a one-time key
/// whose ID it already holds. Synapse words it "One time key
/// signed_curve25519:… already exists. Old key: …".
fn is_conflict(error: &str) -> bool {
    let error = error.to_ascii_lowercase();
    error.contains("one time key") && error.contains("already exists")
}

/// Counts the one-time key uploads the server refuses. Install it in the
/// app's `tracing` registry; without it a stale store is never noticed.
/// It keeps nothing of the events it reads, whose text holds key material.
pub struct KeyConflicts;

impl<S: Subscriber> Layer<S> for KeyConflicts {
    fn on_event(&self, event: &Event<'_>, _: Context<'_, S>) {
        let meta = event.metadata();
        if *meta.level() != Level::ERROR || meta.target() != "matrix_sdk::http_client" {
            return;
        }
        struct Message(bool);
        impl tracing::field::Visit for Message {
            fn record_debug(&mut self, field: &Field, value: &dyn std::fmt::Debug) {
                if field.name() == "message" {
                    self.0 |= is_conflict(&format!("{value:?}"));
                }
            }
        }
        let mut message = Message(false);
        event.record(&mut message);
        if message.0 {
            COUNT.with_borrow(|count| {
                if let Some(count) = count {
                    count.fetch_add(1, Ordering::Relaxed);
                }
            });
        }
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn only_a_refused_one_time_key_is_a_conflict() {
        // Made-up key material, in the shape the SDK logs it.
        assert!(is_conflict(
            "Error while sending request: Api(Server(MatrixError(ClientApi { status_code: 400, \
             body: Standard(StandardErrorBody { kind: Unknown, message: \"One time key \
             signed_curve25519:AAAAAAAAAA0 already exists. Old key: {\\\"key\\\":\\\"made-up\\\"}; \
             new key: {'key': 'made-up-too'}\" }) })))"
        ));
        assert!(!is_conflict(
            "Error while sending request: Api(Server(MatrixError(ClientApi { status_code: 400, \
             body: Standard(StandardErrorBody { kind: Unknown, message: \"temporary\" }) })))"
        ));
        assert!(!is_conflict("Room alias already exists"));
    }

    #[tokio::test]
    async fn the_layer_counts_only_the_http_clients_refusals_in_a_counted_sync() {
        use tracing_subscriber::prelude::*;
        let _guard =
            tracing::subscriber::set_default(tracing_subscriber::registry().with(KeyConflicts));
        let refuse = || {
            tracing::error!(
                target: "matrix_sdk::http_client",
                "Error while sending request: {:?}",
                "One time key signed_curve25519:AAAAAAAAAA0 already exists. Old key: made-up"
            );
        };
        let count = Arc::new(AtomicU64::new(0));
        counting(&count, async {
            tracing::error!("One time key signed_curve25519:AAAAAAAAAA0 already exists");
            tracing::error!(target: "matrix_sdk::http_client", "Error while sending request: timed out");
            tracing::warn!(target: "matrix_sdk::http_client", "One time key x already exists");
        })
        .await;
        assert_eq!(count.load(Ordering::Relaxed), 0);
        // Another account's request, outside this sync.
        refuse();
        assert_eq!(count.load(Ordering::Relaxed), 0);
        counting(&count, async { refuse() }).await;
        assert_eq!(count.load(Ordering::Relaxed), 1);
    }
}
