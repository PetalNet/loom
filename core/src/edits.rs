//! Lists sent to the app as the part that changed.
//!
//! A room list or a timeline is mostly the last one again, and each one sent
//! whole is copied, encoded and decoded in full: on the web, on the page's
//! only thread.

use std::sync::Mutex;

/// One change to a list: at `start`, drop `remove` items and put `insert`
/// in their place.
#[derive(Clone, Debug, PartialEq)]
pub struct ListEdit<T> {
    pub start: usize,
    pub remove: usize,
    pub insert: Vec<T>,
}

/// Turns each new list into the edit that makes it from the one before.
pub struct ListEdits<T>(Mutex<Option<Vec<T>>>);

impl<T> Default for ListEdits<T> {
    fn default() -> Self {
        Self(Mutex::new(None))
    }
}

impl<T: Clone + PartialEq> ListEdits<T> {
    /// The one span in which `next` differs from the last list, or None when
    /// it doesn't. The first list always makes an edit, even an empty one:
    /// it says that the list has loaded.
    pub fn next(&self, next: Vec<T>) -> Option<ListEdit<T>> {
        let mut last = self.0.lock().unwrap_or_else(|e| e.into_inner());
        let old = last.as_deref().unwrap_or_default();
        let start = old.iter().zip(&next).take_while(|(a, b)| a == b).count();
        let kept = old[start..]
            .iter()
            .rev()
            .zip(next[start..].iter().rev())
            .take_while(|(a, b)| a == b)
            .count();
        let edit = ListEdit {
            start,
            remove: old.len() - kept - start,
            insert: next[start..next.len() - kept].to_vec(),
        };
        let same = last.is_some() && edit.remove == 0 && edit.insert.is_empty();
        *last = Some(next);
        (!same).then_some(edit)
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    /// Applies each list's edit to a copy, as the app does, and returns how
    /// many items each edit carried.
    fn sent(lists: &[&[u8]]) -> Vec<Option<usize>> {
        let edits = ListEdits::default();
        let mut copy = Vec::new();
        lists
            .iter()
            .map(|list| {
                let edit = edits.next(list.to_vec());
                let carried = edit.as_ref().map(|e| e.insert.len());
                if let Some(e) = edit {
                    copy.splice(e.start..e.start + e.remove, e.insert);
                }
                assert_eq!(copy, *list);
                carried
            })
            .collect()
    }

    #[test]
    fn only_the_changed_span_is_sent() {
        assert_eq!(
            sent(&[
                &[1, 2, 3, 4],
                // A new message, an edited one, an older page.
                &[1, 2, 3, 4, 5],
                &[1, 2, 9, 4, 5],
                &[7, 8, 1, 2, 9, 4, 5],
                // A chat that moves to the top.
                &[9, 7, 8, 1, 2, 4, 5],
                &[9, 7, 5],
                &[],
            ]),
            [4, 1, 1, 2, 5, 0, 0].map(Some),
        );
    }

    #[test]
    fn a_repeated_item_is_not_matched_twice() {
        assert_eq!(
            sent(&[&[1, 1], &[1, 1, 1], &[1], &[2, 1, 1]]),
            [2, 1, 0, 2].map(Some),
        );
    }

    #[test]
    fn an_unchanged_list_is_not_sent_but_an_empty_first_one_is() {
        assert_eq!(
            sent(&[&[], &[], &[1], &[1]]),
            [Some(0), None, Some(1), None]
        );
    }
}
