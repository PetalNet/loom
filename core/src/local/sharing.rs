//! Admission of companion commands on a local connector host (#593).
//!
//! No receiver is registered yet. Only the authenticated transport adapter
//! supplies `Source`, and only the host supplies a live `Grant`. Neither
//! comes from deserializing the companion's command.

use std::num::NonZeroU64;

/// Current SDK identity, including the actual signing key, not a display name.
#[derive(Clone, Copy, PartialEq, Eq)]
pub struct Device<'a> {
    pub owner: &'a str,
    pub id: &'a str,
    pub signing_key: &'a [u8; 32],
}

/// Transport facts. Plaintext, unknown or unverified senders fail closed.
#[derive(Clone, Copy)]
pub enum Source<'a> {
    Untrusted,
    VerifiedOlm {
        host: Device<'a>,
        sender: Device<'a>,
    },
}

/// A host-issued random handle. No network address or room ID goes on the wire.
pub type Handle = [u8; 16];

/// One authorized route in a specific connector login. Re-pairing, changing
/// permissions or changing either key requires a fresh grant ID and sequence.
pub struct Grant<'a> {
    pub id: Handle,
    pub host: Device<'a>,
    pub companion: Device<'a>,
    pub connector: &'a str,
    pub login: &'a str,
    pub route: Handle,
    pub can_send: bool,
}

/// Untrusted header of a send request. The body is validated separately.
#[derive(Clone, Copy)]
pub struct Request {
    pub grant: Handle,
    pub route: Handle,
    pub sequence: NonZeroU64,
    pub expires_ms: u64,
}

#[derive(Debug, PartialEq, Eq)]
pub enum Admission {
    Denied,
    /// Return the previously stored outcome. Never dispatch again.
    Recorded,
    Missing(NonZeroU64),
    /// Record a terminal outcome without touching the outbox.
    Expired,
    /// Enqueue once, without calling the external network in the transaction.
    Queue,
}

/// Trusted host state, read inside the same transaction that records the
/// outcome. A missing or revoked grant never authorizes a duplicate receipt.
pub struct Host<'a> {
    pub connector: &'a str,
    pub login: &'a str,
    pub grant: Option<Grant<'a>>,
    /// Highest contiguous committed companion sequence under this grant.
    pub through: u64,
}

impl Host<'_> {
    /// Decide inside a serialized encrypted store transaction. For Queue and
    /// Expired, persist the outcome and advance the cursor atomically. No ack
    /// until commit, and recheck scope and deadline before external handoff.
    #[must_use]
    pub fn admit(&self, source: Source<'_>, request: Request, now_ms: u64) -> Admission {
        let (Some(grant), Source::VerifiedOlm { host, sender }) = (&self.grant, source) else {
            return Admission::Denied;
        };
        if host != grant.host
            || sender != grant.companion
            || host.owner.is_empty()
            || host.owner != sender.owner
            || host.id.is_empty()
            || sender.id.is_empty()
            || host.id == sender.id
            || host.signing_key == sender.signing_key
            || self.connector.is_empty()
            || self.connector != grant.connector
            || self.login.is_empty()
            || self.login != grant.login
            || !grant.can_send
            || request.grant != grant.id
            || request.route != grant.route
        {
            return Admission::Denied;
        }
        if request.sequence.get() <= self.through {
            return Admission::Recorded;
        }
        // The comparison above proves through is below u64::MAX.
        if let Some(next) = NonZeroU64::new(self.through + 1)
            && request.sequence != next
        {
            return Admission::Missing(next);
        }
        if request.expires_ms <= now_ms {
            return Admission::Expired;
        }
        Admission::Queue
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    const PHONE: Device<'static> = Device {
        owner: "@person:example.org",
        id: "phone",
        signing_key: &[1; 32],
    };
    const DESKTOP: Device<'static> = Device {
        id: "desktop",
        signing_key: &[2; 32],
        ..PHONE
    };

    fn from(sender: Device<'static>) -> Source<'static> {
        Source::VerifiedOlm {
            host: PHONE,
            sender,
        }
    }

    fn phone(through: u64) -> Host<'static> {
        Host {
            connector: "example",
            login: "current",
            grant: Some(Grant {
                id: [3; 16],
                host: PHONE,
                companion: DESKTOP,
                connector: "example",
                login: "current",
                route: [4; 16],
                can_send: true,
            }),
            through,
        }
    }

    fn send(sequence: u64) -> Request {
        Request {
            grant: [3; 16],
            route: [4; 16],
            sequence: NonZeroU64::new(sequence).unwrap(),
            expires_ms: 100,
        }
    }

    #[test]
    fn only_the_paired_devices_on_the_same_account_can_send() {
        for source in [
            Source::Untrusted,
            from(Device {
                id: "other",
                ..DESKTOP
            }),
            from(Device {
                signing_key: &[9; 32],
                ..DESKTOP
            }),
            Source::VerifiedOlm {
                host: Device {
                    signing_key: &[8; 32],
                    ..PHONE
                },
                sender: DESKTOP,
            },
        ] {
            assert_eq!(phone(0).admit(source, send(1), 1), Admission::Denied);
        }
        let foreign = Device {
            owner: "@another:example.org",
            ..DESKTOP
        };
        let mut host = phone(0);
        host.grant.as_mut().unwrap().companion = foreign;
        assert_eq!(host.admit(from(foreign), send(1), 1), Admission::Denied);
    }

    #[test]
    fn old_login_revoked_read_only_or_unrelated_route_never_authorizes_a_send() {
        let check = |host: Host<'_>, request| {
            assert_eq!(host.admit(from(DESKTOP), request, 1), Admission::Denied);
        };
        check(
            Host {
                login: "next",
                ..phone(0)
            },
            send(1),
        );
        check(
            Host {
                connector: "other",
                ..phone(0)
            },
            send(1),
        );
        check(
            Host {
                grant: None,
                ..phone(1)
            },
            send(1),
        );
        check(
            phone(0),
            Request {
                route: [5; 16],
                ..send(1)
            },
        );
        check(
            phone(0),
            Request {
                grant: [6; 16],
                ..send(1)
            },
        );
        let mut host = phone(0);
        host.grant.as_mut().unwrap().can_send = false;
        check(host, send(1));
    }

    #[test]
    fn lost_ack_and_reordering_do_not_authorize_a_second_handoff() {
        let source = from(DESKTOP);
        assert_eq!(
            phone(0).admit(source, send(2), 1),
            Admission::Missing(NonZeroU64::MIN)
        );
        assert_eq!(phone(0).admit(source, send(1), 1), Admission::Queue);
        assert_eq!(phone(1).admit(source, send(1), 101), Admission::Recorded);
        assert_eq!(phone(1).admit(source, send(2), 100), Admission::Expired);
        assert_eq!(phone(2).admit(source, send(2), 99), Admission::Recorded);
        assert_eq!(
            phone(u64::MAX).admit(source, send(u64::MAX), 1),
            Admission::Recorded
        );
    }
}
