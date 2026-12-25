//! Which of the app's windows somebody can see (#251).
//!
//! Android can have several windows of Loom, each with a Flutter engine of
//! its own, on the one client of the process. The account is online while
//! at least one of them is on screen and Ghost Mode is off. So each window
//! speaks for itself only, and here they are put together.
//!
//! A window can also go without a word: Android may destroy its engine
//! before "not on screen" got here, while background delivery keeps the
//! process. So a window counts only as long as its Dart side still listens.
use crate::{LoomClient, SyncPresence};
use matrix_sdk_common::{SendOutsideWasm, SyncOutsideWasm, sleep::sleep};
use std::{collections::BTreeMap, time::Duration};
use tokio::sync::watch;

/// How often a window that says it is on screen is checked to be there.
const CHECK: Duration = Duration::from_secs(5);

#[derive(Default)]
struct State {
    last: u32,
    /// The open windows, and whether each is on screen.
    open: BTreeMap<u32, bool>,
    ghost: bool,
    /// How often Ghost Mode has been said to be on.
    ghosts: u32,
}

#[derive(Clone)]
pub(crate) struct Windows {
    state: watch::Sender<State>,
    presence: SyncPresence,
}

impl Windows {
    pub(crate) fn new(presence: SyncPresence) -> Self {
        Self {
            state: watch::channel(State::default()).0,
            presence,
        }
    }

    /// Changes what is known, and with it the presence, one at a time.
    fn change<T>(&self, change: impl FnOnce(&mut State) -> T) -> T {
        let mut out = None;
        self.state.send_modify(|state| {
            out = Some(change(state));
            let seen = state.open.values().any(|on_screen| *on_screen);
            self.presence.set(seen && !state.ghost);
        });
        out.expect("it ran")
    }
}

impl LoomClient {
    /// Counts a window from now until `alive` returns false, and gives it
    /// its number, which [`Self::say_presence`] takes. It is not on screen
    /// until it says so.
    pub fn open_window(
        &self,
        alive: impl Fn(u32) -> bool + SendOutsideWasm + SyncOutsideWasm + 'static,
    ) {
        self.open_window_checked(CHECK, alive);
    }

    fn open_window_checked(
        &self,
        check: Duration,
        alive: impl Fn(u32) -> bool + SendOutsideWasm + SyncOutsideWasm + 'static,
    ) {
        let windows = self.windows.clone();
        let id = windows.change(|state| {
            state.last += 1;
            state.open.insert(state.last, false);
            state.last
        });
        self.spawn(async move {
            let mut state = windows.state.subscribe();
            while alive(id) {
                sleep(check).await;
                // Nobody has to look while it is not on screen.
                let on_screen = |state: &State| state.open.get(&id) != Some(&false);
                if state.wait_for(on_screen).await.is_err() {
                    return;
                }
            }
            windows.change(|state| state.open.remove(&id));
        });
    }

    /// For [`Self::say_presence`], taken before Ghost Mode is looked up.
    pub fn presence_ticket(&self) -> u32 {
        self.windows.state.borrow().ghosts
    }

    /// Says whether `window` is on screen, and whether Ghost Mode is on,
    /// which is the same for all of them. That it is off is taken only if no
    /// window has said it is on since `ticket`: whoever says so may have
    /// looked before. False then, and Ghost Mode is still on here.
    ///
    /// Without a `window`, only Ghost Mode is said, and without `ghost` only
    /// whether the window is on screen.
    pub fn say_presence(
        &self,
        window: Option<u32>,
        on_screen: bool,
        ghost: Option<bool>,
        ticket: u32,
    ) -> bool {
        self.windows.change(|state| {
            if let Some(known) = window.and_then(|id| state.open.get_mut(&id)) {
                *known = on_screen;
            }
            let Some(ghost) = ghost else {
                return true;
            };
            if ghost {
                state.ghost = true;
                state.ghosts = state.ghosts.wrapping_add(1);
                return true;
            }
            let newest = ticket == state.ghosts;
            state.ghost &= !newest;
            newest
        })
    }

    /// The one window of a test.
    #[cfg(test)]
    pub(crate) async fn set_ghost_presence(&self, offline: bool) -> anyhow::Result<()> {
        self.windows.change(|state| {
            state.open.insert(0, true);
            state.ghost = offline;
        });
        Ok(())
    }
}

#[cfg(all(test, not(target_family = "wasm")))]
mod tests {
    use super::*;
    use std::sync::{
        Arc, Mutex,
        atomic::{AtomicBool, Ordering},
    };

    struct Window(u32, Arc<AtomicBool>);

    async fn open(loom: &LoomClient) -> Window {
        let alive = Arc::new(AtomicBool::new(true));
        let number = Arc::new(Mutex::new(None));
        let (listens, told) = (alive.clone(), number.clone());
        loom.open_window_checked(Duration::from_millis(20), move |id| {
            *told.lock().unwrap() = Some(id);
            listens.load(Ordering::SeqCst)
        });
        loop {
            if let Some(id) = *number.lock().unwrap() {
                return Window(id, alive);
            }
            tokio::time::sleep(Duration::from_millis(1)).await;
        }
    }

    async fn client() -> LoomClient {
        let server = crate::tests::own_server().await;
        LoomClient::new(server.client_builder().build().await, std::env::temp_dir())
    }

    fn online(loom: &LoomClient) -> bool {
        loom.sync_presence.is_online()
    }

    fn say(loom: &LoomClient, window: &Window, on_screen: bool, ghost: bool) {
        assert!(loom.say_presence(
            Some(window.0),
            on_screen,
            Some(ghost),
            loom.presence_ticket()
        ));
    }

    #[tokio::test]
    async fn the_account_is_online_while_any_window_is_on_screen() {
        let loom = client().await;
        let (one, two) = (open(&loom).await, open(&loom).await);
        assert!(!online(&loom), "neither has said so");
        say(&loom, &one, true, false);
        say(&loom, &two, false, false);
        assert!(online(&loom));
        // The new one is up before the old one hears that it is gone.
        say(&loom, &two, true, false);
        say(&loom, &one, false, false);
        assert!(online(&loom));
        say(&loom, &two, false, false);
        assert!(!online(&loom));
        loom.stop().await;
    }

    #[tokio::test]
    async fn a_window_that_dies_on_screen_stops_counting() {
        let loom = client().await;
        let (one, two) = (open(&loom).await, open(&loom).await);
        say(&loom, &one, true, false);
        say(&loom, &two, true, false);
        let gone = async |window: &Window| {
            window.1.store(false, Ordering::SeqCst);
            let mut state = loom.windows.state.subscribe();
            let gone = state.wait_for(|state| !state.open.contains_key(&window.0));
            let wait = Duration::from_secs(5);
            drop(tokio::time::timeout(wait, gone).await.unwrap().unwrap());
        };
        gone(&one).await;
        assert!(online(&loom), "the other is still there");
        gone(&two).await;
        assert!(!online(&loom));
        // Its last words may come late.
        loom.say_presence(Some(two.0), true, Some(false), loom.presence_ticket());
        assert!(!online(&loom));
        loom.stop().await;
    }

    #[tokio::test]
    async fn ghost_mode_in_one_window_holds_for_all() {
        let loom = client().await;
        let (one, two) = (open(&loom).await, open(&loom).await);
        say(&loom, &one, true, false);
        say(&loom, &two, true, false);
        // The second looks Ghost Mode up just before the first turns it on.
        let before = loom.presence_ticket();
        say(&loom, &one, true, true);
        assert!(!online(&loom));
        assert!(!loom.say_presence(Some(two.0), true, Some(false), before));
        assert!(!online(&loom));
        // Leaving the screen and coming back does not turn it off.
        for on_screen in [false, true] {
            assert!(loom.say_presence(Some(two.0), on_screen, None, 0));
            assert!(!online(&loom));
        }
        // It looked again, and it is off.
        say(&loom, &two, true, false);
        assert!(online(&loom));
        loom.stop().await;
    }
}
