# Adding a Loom feature

Define the behavior once in Loom. A chat has one or more routes. A route has a
stable room ID and belongs to exactly one registered adapter. The network icon,
display name, phone number and currently selected inbox filter never authorize
delivery.

## Feature boundaries

1. Describe the feature with Loom types. Incoming messages become `Event`s.
   The inbox and directory consume `RoomSummary`s. Use the pair of room ID and
   event ID for actions that target an existing message.
2. Add the behavior and any availability checks to `ChatAdapter`. Use
   `NetworkAdapter` for room streams, account details and room operations.
   Keep native SDK values in the adapter.
3. Render the feature once in the shared conversation. Select the adapter
   using `networkRegistryProvider(session).forRoom(roomId)`. A new message uses
   the selected sender. A reaction, reply, edit or removal uses the original
   message's route. Never silently substitute another account or retry an
   uncertain submission.
4. Implement each supported wire representation in its adapter. Register
   new transports in `registry.dart`. Matrix bridges share the Matrix
   transport. Local bridges use a reserved `local:` namespace and device
   storage. Read-only sources provide history without outgoing commands.
5. Test with one merged person, two accounts on the same service, a
   disconnected adapter, a filtered inbox and a read-only source. Check the
   other transport receives no calls. Include Ghost Mode and draft isolation.

A bridged network's limits come from its bridge (`com.beeper.room_features`)
and reach the app on `RoomSummary`: `formatting`, `replies`, `edits`,
`deletes`, `reactions`, `locations`, `threads`, `polls`, `pollEnds` and
`hiddenPolls`. Plain Matrix carries all of them. The shared conversation leaves out what the network cannot carry instead
of disabling it, the core sends text exactly as typed where there is no
formatting, and `limitsNotice` is the one sentence that tells the user why. A
Loom-only extra needs the same kind of check on the other person before it is
offered.

For example, a future message effect would have a Loom effect type, a single
renderer and a reduced-motion fallback. A Matrix adapter could encode it in a
versioned custom event with readable fallback text. A local adapter could map
the native effect to that same type. Displaying the effect would require no
cross-posting. Effects are an example, not a currently supported event.

## Current scope

Combined is the default. Split limits the timeline and automatic read tracking
to the selected route. Sender changes preserve the person and scope drafts by
room. Account filters change inbox rows only. Exact identifiers can link direct
chats, and manual links involving a device-only route stay on the device.

The current local iMessage worker accepts direct conversations. It supports
six classic reactions and single live attachments up to 16 MiB per transfer.
A live media ticket expires when the worker loses its corresponding message.
Apple read sharing requires an explicit opt-in. A backup without verified
routing information stays a separate read-only conversation.
