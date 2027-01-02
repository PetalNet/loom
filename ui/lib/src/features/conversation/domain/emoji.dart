/// One emoji: flags, keycaps, and emoji
/// with a skin tone or joined into one. A character that is text unless it
/// asks to be an emoji, such as "™", counts only when it asks.
final String _emoji = () {
  const part = r"\p{Extended_Pictographic}(?:\uFE0F|\p{Emoji_Modifier})?";
  const tags = r"(?:[\u{E0020}-\u{E007E}]+\u{E007F})?";
  const emoji = [
    r"\p{Regional_Indicator}{2}", // 🇨🇦
    r"[0-9#*]\uFE0F?\u20E3", // 1️⃣
    "$part(?:\\u200D$part)+", // 👩‍🚀
    r"\p{Extended_Pictographic}(?:\uFE0F|\p{Emoji_Modifier})", // ❤️ 👍🏽
    // 😀, and 🏴 with the tags that make it Scotland's.
    "(?!\\p{Regional_Indicator})\\p{Emoji_Presentation}(?!\\uFE0E)$tags",
  ];
  return "(?:${emoji.join("|")})";
}();

final onlyEmoji = RegExp("^(?:\\s*$_emoji)+\\s*\$", unicode: true);
final singleEmoji = RegExp("^$_emoji\$", unicode: true);
