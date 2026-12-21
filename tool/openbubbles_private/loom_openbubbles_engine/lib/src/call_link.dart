// Keep the fragment intact. It carries the invitation and must not be
// disclosed to a preview server, diagnostics or analytics.
final _invitation = RegExp(
  r"^https://facetime\.apple\.com/join#v=1&p=[A-Za-z0-9_-]+={0,2}&k=[A-Za-z0-9_-]+={0,2}$",
);

Uri? faceTimeLink(String message) {
  if (!message.contains("https://facetime.apple.com/join#")) return null;
  Uri? match;
  for (final word in message.split(RegExp(r"\s+"))) {
    if (word.length > 2048 || !_invitation.hasMatch(word)) continue;
    if (match != null) return null;
    match = Uri.tryParse(word);
  }
  return match;
}
