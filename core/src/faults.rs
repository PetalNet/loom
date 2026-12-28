//! Where the core went wrong, for opt-in error reports (#96).
//!
//! A [`Fault`] says which line of code warned, failed or panicked, and
//! nothing else. A log line's text and fields hold message content, Matrix
//! and room IDs, names and key material, and no pattern can tell a name
//! from a word, so none of the text is read. The place in the source is
//! compiled in, the same for everyone, and enough to find the line.
//!
//! Nothing is kept or passed on until the app calls [`listen`], which it
//! does only once the person has turned reports on.

use std::{
    cell::Cell,
    collections::HashSet,
    sync::{Mutex, OnceLock, RwLock},
};

use tracing::{Event, Level, Subscriber, callsite::Identifier};
use tracing_subscriber::{Layer, layer::Context};

/// One place in the code that warned, failed or panicked.
#[derive(Clone, Debug, PartialEq, Eq)]
pub struct Fault {
    /// "warning", "error" or "fatal" (a panic).
    pub level: &'static str,
    /// The module that logged it, such as `matrix_sdk::http_client`. Empty
    /// for a panic.
    pub target: String,
    /// The source file, cut down by [`short_path`].
    pub file: String,
    pub line: u32,
}

type Listener = Box<dyn Fn(Fault) -> bool + Send + Sync>;

/// One per Dart isolate that asked, oldest first. Android runs background
/// isolates beside the app's in one process, and they come and go.
fn listeners() -> &'static RwLock<Vec<Listener>> {
    static LISTENERS: OnceLock<RwLock<Vec<Listener>>> = OnceLock::new();
    LISTENERS.get_or_init(Default::default)
}

/// A flood of the same warning is one fault: each place reports once a run.
fn told() -> &'static Mutex<HashSet<Identifier>> {
    static TOLD: OnceLock<Mutex<HashSet<Identifier>>> = OnceLock::new();
    TOLD.get_or_init(Default::default)
}

thread_local! {
    /// Set while a fault is being handed over, so a listener that logs
    /// can't report itself in a loop.
    static TELLING: Cell<bool> = const { Cell::new(false) };
}

/// Hands every later fault to `tell`, or to an earlier listener once `tell`
/// answers false: that it can no longer take one.
pub fn listen(tell: impl Fn(Fault) -> bool + Send + Sync + 'static) {
    if let Ok(mut l) = listeners().write() {
        l.push(Box::new(tell));
    }
}

/// Stops handing faults over, as when reports are turned off again.
pub fn stop() {
    if let Ok(mut l) = listeners().write() {
        l.clear();
    }
}

fn tell(fault: impl FnOnce() -> Fault) {
    if TELLING.replace(true) {
        return;
    }
    // A panic while the lock is held must not panic again in the hook.
    if let Ok(listeners) = listeners().try_read()
        && !listeners.is_empty()
    {
        let fault = fault();
        // The newest that still takes it.
        let _ = listeners.iter().rev().any(|take| take(fault.clone()));
    }
    TELLING.set(false);
}

/// A source path without the machine it was built on: a dependency's is
/// its crate folder and the path inside (`matrix-sdk-0.20.0/src/x.rs`),
/// anything else absolute keeps its last three parts. A build machine's
/// home folder names whoever built the app.
pub fn short_path(file: &str) -> String {
    let file = file.replace('\\', "/");
    let short = if let Some((_, rest)) = file.split_once("/registry/src/") {
        // Past the index folder (`index.crates.io-…/`).
        rest.split_once('/')
            .map_or(rest, |(_, path)| path)
            .to_owned()
    } else if file.starts_with('/') || file.contains(":/") {
        let parts: Vec<_> = file.split('/').collect();
        parts[parts.len().saturating_sub(3)..].join("/")
    } else {
        file
    };
    short
        .chars()
        .filter(|c| c.is_ascii_alphanumeric() || "_-./".contains(*c))
        .take(160)
        .collect()
}

/// Reports each place that logs at WARN or ERROR, once a run. Install it
/// in the app's `tracing` registry beside the console layer, behind the
/// same filters. It reads no field of the event.
pub struct Faults;

impl<S: Subscriber> Layer<S> for Faults {
    fn on_event(&self, event: &Event<'_>, _: Context<'_, S>) {
        let meta = event.metadata();
        let level = match *meta.level() {
            Level::ERROR => "error",
            Level::WARN => "warning",
            _ => return,
        };
        // A place is used up only once a listener was there to hear it, so
        // turning reports on later still hears a warning that began earlier.
        if !listeners().try_read().is_ok_and(|l| !l.is_empty()) {
            return;
        }
        let new = told()
            .lock()
            .is_ok_and(|mut told| told.insert(meta.callsite()));
        if !new {
            return;
        }
        tell(|| Fault {
            level,
            target: meta.target().to_owned(),
            file: short_path(meta.file().unwrap_or_default()),
            line: meta.line().unwrap_or_default(),
        });
    }
}

/// Reports where a panic happened, then runs the hook that was there
/// before. The panic's message is not read: it holds whatever value the
/// code was looking at.
pub fn report_panics() {
    let earlier = std::panic::take_hook();
    std::panic::set_hook(Box::new(move |info| {
        if let Some(at) = info.location() {
            tell(|| Fault {
                level: "fatal",
                target: String::new(),
                file: short_path(at.file()),
                line: at.line(),
            });
        }
        earlier(info);
    }));
}

#[cfg(test)]
mod tests {
    use std::sync::{Arc, Mutex};

    use tracing_subscriber::prelude::*;

    use super::*;

    /// The listener is one per process, so these tests take turns.
    static TURN: Mutex<()> = Mutex::new(());

    fn heard() -> Arc<Mutex<Vec<Fault>>> {
        let heard = Arc::new(Mutex::new(Vec::new()));
        let into = heard.clone();
        listen(move |f| {
            into.lock().unwrap().push(f);
            true
        });
        heard
    }

    #[test]
    fn a_fault_is_the_place_in_the_code_and_none_of_the_text() {
        let _turn = TURN.lock().unwrap_or_else(|e| e.into_inner());
        let heard = heard();
        let _guard = tracing::subscriber::set_default(tracing_subscriber::registry().with(Faults));
        // Made-up people, rooms and secrets, in the shapes the SDK logs.
        let line = line!() + 1;
        tracing::error!(
            target: "matrix_sdk::http_client",
            room_id = "!kitchen:example.org",
            sender = "@pat.quill:example.org",
            "Could not send \"see you at 7, Rowan\" to Pat Quill: token syt_made_up_token, \
             key curve25519:MADEUPKEY, https://example.org/_matrix/media/v3/download/x/y"
        );
        tracing::warn!("Slow sync for @pat.quill:example.org");
        tracing::info!("not a fault");
        stop();
        tracing::error!("after reports were turned off");
        let heard = heard.lock().unwrap();
        assert_eq!(heard.len(), 2, "{heard:?}");
        assert_eq!(
            heard[0],
            Fault {
                level: "error",
                target: "matrix_sdk::http_client".into(),
                file: short_path(file!()),
                line,
            }
        );
        assert_eq!(heard[1].level, "warning");
        let all = format!("{heard:?}");
        for private in [
            "kitchen",
            "example.org",
            "pat",
            "Pat",
            "Quill",
            "Rowan",
            "see you",
            "syt_",
            "MADEUPKEY",
            "curve25519",
            "https:",
            "_matrix",
            "@",
            "!",
        ] {
            assert!(!all.contains(private), "{private} in {all}");
        }
    }

    #[test]
    fn a_repeated_warning_is_told_once_and_only_while_listening() {
        let _turn = TURN.lock().unwrap_or_else(|e| e.into_inner());
        stop();
        let _guard = tracing::subscriber::set_default(tracing_subscriber::registry().with(Faults));
        let warn = || tracing::warn!("the same place each time");
        // Before reports are on: not told, and not used up either.
        warn();
        let heard = heard();
        for _ in 0..5 {
            warn();
        }
        tracing::warn!("another place");
        stop();
        assert_eq!(heard.lock().unwrap().len(), 2);
    }

    #[test]
    fn a_panic_tells_where_and_not_what() {
        let _turn = TURN.lock().unwrap_or_else(|e| e.into_inner());
        let heard = heard();
        let earlier = std::panic::take_hook();
        // Quiet stand-in for the default hook, which prints the message.
        std::panic::set_hook(Box::new(|_| {}));
        report_panics();
        let line = line!() + 1;
        let _ = std::panic::catch_unwind(|| panic!("no room named {}", "Pat Quill's kitchen"));
        std::panic::set_hook(earlier);
        stop();
        let heard = heard.lock().unwrap();
        assert_eq!(
            *heard,
            [Fault {
                level: "fatal",
                target: String::new(),
                file: short_path(file!()),
                line,
            }]
        );
    }

    #[test]
    fn a_listener_that_has_gone_leaves_its_faults_to_the_one_before() {
        let _turn = TURN.lock().unwrap_or_else(|e| e.into_inner());
        stop();
        let _guard = tracing::subscriber::set_default(tracing_subscriber::registry().with(Faults));
        let app = heard();
        // A background isolate that has since closed.
        listen(|_| false);
        tracing::warn!("after the isolate went");
        stop();
        assert_eq!(app.lock().unwrap().len(), 1);
    }

    #[test]
    fn paths_lose_the_machine_they_were_built_on() {
        assert_eq!(
            short_path(
                "/Users/sam.builder/.cargo/registry/src/index.crates.io-1949cf8c6b5b557f/\
                 matrix-sdk-0.20.0/src/http_client/mod.rs"
            ),
            "matrix-sdk-0.20.0/src/http_client/mod.rs"
        );
        assert_eq!(
            short_path("/home/sam.builder/loom/core/src/lib.rs"),
            "core/src/lib.rs"
        );
        assert_eq!(
            short_path("C:\\Users\\sam builder\\loom\\core\\src\\lib.rs"),
            "core/src/lib.rs"
        );
        assert_eq!(short_path("core/src/lib.rs"), "core/src/lib.rs");
        assert_eq!(short_path("core/src/a b@c.rs"), "core/src/abc.rs");
    }
}
