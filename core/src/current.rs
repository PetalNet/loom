//! Which of the clients opened in this process is the account's.

use std::sync::Arc;

/// One client per process: whoever restores a session while the app is open
/// (a push handler), or opens the app after one did, gets the one that is
/// here instead of opening its store twice.
///
/// A sign-in puts another client in its place while the old one still runs.
/// The old one stays the account's until the new one's record is saved: until
/// then the sign-in can be given up.
pub struct Current<T> {
    here: Option<Here<T>>,
}

struct Here<T> {
    data_dir: String,
    now: Arc<T>,
    /// The one whose record is still the saved one, while `now`'s is not.
    before: Option<Arc<T>>,
}

impl<T> Default for Current<T> {
    fn default() -> Self {
        Self::new()
    }
}

impl<T> Current<T> {
    pub const fn new() -> Self {
        Self { here: None }
    }

    pub fn get(&self, data_dir: &str) -> Option<Arc<T>> {
        self.here
            .as_ref()
            .filter(|h| h.data_dir == data_dir)
            .map(|h| h.now.clone())
    }

    /// A sign-in succeeded. Its record is saved next ([`Self::kept`]), or it
    /// is given up ([`Self::forget`]).
    pub fn signed_in(&mut self, data_dir: &str, client: Arc<T>) {
        let before = self
            .here
            .take()
            .filter(|h| h.data_dir == data_dir)
            .map(|h| h.before.unwrap_or(h.now));
        self.here = Some(Here {
            data_dir: data_dir.to_owned(),
            now: client,
            before,
        });
    }

    /// A saved session was restored. The client to use: another, if one came
    /// here meanwhile.
    pub fn restored(&mut self, data_dir: &str, client: Arc<T>) -> Arc<T> {
        if let Some(now) = self.get(data_dir) {
            return now;
        }
        self.signed_in(data_dir, client.clone());
        client
    }

    /// The record of the client that is here is saved. Returns the one it
    /// replaces, which must stop and never write a record again.
    pub fn kept(&mut self, data_dir: &str) -> Option<Arc<T>> {
        self.here
            .as_mut()
            .filter(|h| h.data_dir == data_dir)?
            .before
            .take()
    }

    /// `client` is over. If its record was never saved, the one before it is
    /// the account's again.
    pub fn forget(&mut self, client: &Arc<T>) {
        let Some(mut here) = self.here.take() else {
            return;
        };
        here.before = here.before.filter(|b| !Arc::ptr_eq(b, client));
        self.here = if !Arc::ptr_eq(&here.now, client) {
            Some(here)
        } else {
            here.before.map(|now| Here {
                data_dir: here.data_dir,
                now,
                before: None,
            })
        };
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    const DIR: &str = "loom";

    #[test]
    fn a_replaced_client_is_handed_over_once_the_new_record_is_saved() {
        let mut current = Current::new();
        let (old, new) = (Arc::new("old"), Arc::new("new"));
        assert!(Arc::ptr_eq(&current.restored(DIR, old.clone()), &old));
        assert!(current.kept(DIR).is_none(), "nothing was replaced");
        current.signed_in(DIR, new.clone());
        assert!(Arc::ptr_eq(&current.get(DIR).unwrap(), &new));
        assert!(Arc::ptr_eq(&current.kept(DIR).unwrap(), &old));
        assert!(current.kept(DIR).is_none(), "handed over twice");
        current.forget(&new);
        assert!(current.get(DIR).is_none());
    }

    #[test]
    fn a_sign_in_that_is_given_up_leaves_the_client_before_it() {
        let mut current = Current::new();
        let (old, given_up, new) = (Arc::new(1), Arc::new(2), Arc::new(3));
        current.restored(DIR, old.clone());
        current.signed_in(DIR, given_up.clone());
        // Another sign-in may come before the first is over.
        current.signed_in(DIR, new.clone());
        current.forget(&given_up);
        assert!(Arc::ptr_eq(&current.get(DIR).unwrap(), &new));
        current.forget(&new);
        assert!(Arc::ptr_eq(&current.get(DIR).unwrap(), &old));
        assert!(current.kept(DIR).is_none());
    }

    #[test]
    fn a_restore_that_ends_after_a_sign_in_does_not_replace_it() {
        let mut current = Current::new();
        let (new, late) = (Arc::new("new"), Arc::new("late"));
        current.signed_in(DIR, new.clone());
        assert!(Arc::ptr_eq(&current.restored(DIR, late), &new));
        assert!(current.kept(DIR).is_none());
    }
}
