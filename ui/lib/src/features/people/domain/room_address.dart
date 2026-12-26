/// The address of a Matrix room as someone types or links it (#260). Strictly
/// written, as the core takes one: visible ASCII only, so that what is shown
/// for a yes is all there is of it.
library;

/// What follows an address's first colon: a hostname, an IPv4 address or a
/// bracketed IPv6 address, with an optional port.
const _server =
    r"([A-Za-z0-9](?:[A-Za-z0-9.-]*)|\[[0-9A-Fa-f:.]{1,45}\])(:[0-9]{1,5})?";
const _local = r"[\x21-\x39\x3b-\x7e]+";
final _serverName = RegExp("^$_server\$");
final _address = RegExp("^[#!]$_local:$_server\$");

/// The newer room IDs, which are a hash and name no server.
final _hashId = RegExp(r"^![A-Za-z0-9_-]{43}$");

/// A room to ask about: its address, and the servers whoever linked to it
/// said know it. `message` is set when the link was to one message in it.
typedef RoomLink = ({String address, List<String> via, bool message});

/// The most servers taken from a link, which its writer chose.
const _viaMax = 3;

/// [text] when it is a room's full address, or null: `#name:server`,
/// `!id:server`, or a room ID without a server.
String? roomAddress(String text) =>
    text.length <= 255 && (_address.hasMatch(text) || _hashId.hasMatch(text))
    ? text
    : null;

/// The room the matrix.to link [uri] leads to, or null when it leads to a
/// person or nowhere. Of a link to a message only the room is taken.
RoomLink? roomLink(Uri uri) {
  if (uri.scheme != "https" ||
      uri.host != "matrix.to" ||
      uri.hasPort ||
      uri.userInfo.isNotEmpty ||
      !const {"", "/"}.contains(uri.path) ||
      uri.hasQuery ||
      !uri.fragment.startsWith("/")) {
    return null;
  }
  final String rest = uri.fragment.substring(1);
  final int query = rest.indexOf("?");
  final String path = query < 0 ? rest : rest.substring(0, query);
  try {
    final List<String> parts = path.split("/");
    // Decoded once, so that an address in it can't be written to turn into
    // another one later.
    final String? address = roomAddress(Uri.decodeComponent(parts.first));
    if (address == null) return null;
    final via = <String>{};
    for (final String part
        in query < 0
            ? const <String>[]
            : rest.substring(query + 1).split("&")) {
      if (!part.startsWith("via=")) continue;
      final String server = Uri.decodeComponent(part.substring(4));
      if (server.length <= 255 && _serverName.hasMatch(server)) via.add(server);
      if (via.length == _viaMax) break;
    }
    return (
      address: address,
      via: [...via],
      message: parts.length > 1 && parts[1].isNotEmpty,
    );
  } on Object {
    // An escape that spells no text.
    return null;
  }
}

/// The room [text] names, typed or pasted: an address, or a link to one.
RoomLink? typedRoom(String text) {
  final String? address = roomAddress(text);
  if (address != null) return (address: address, via: const [], message: false);
  final Uri? uri = Uri.tryParse(text);
  return uri == null ? null : roomLink(uri);
}
