/// The worker advertises only implemented transport operations. Native model
/// availability is never authorization to show a button or submit a command.
Map<String, Object> localCapabilities({
  required bool connected,
  bool scoped = false,
}) => {
  "version": 1,
  "scope": "androidLocal",
  "conversation": "direct",
  "commands": <String>[
    if (connected) ...[
      "send",
      if (scoped) ...["sendMedia", "reregister"],
      "reaction",
      "edit",
      "unsend",
      "clearHistory",
      "typing",
      "read",
    ],
  ],
  "cloudHistory": <String>[
    if (connected && scoped) ...[
      "cloud.preview",
      "cloud.trust",
      "cloud.next",
      "cloud.apply",
      "cloud.discard",
    ],
  ],
  "callSignaling": <String>[
    if (connected && scoped) ...[
      "facetime.sessions",
      "facetime.link",
      "facetime.place",
      "facetime.cancel",
      "facetime.decline",
    ],
  ],
  "callMedia": false,
  "reply": connected,
  "requiresActionableTarget": ["reply", "reaction", "edit", "unsend"],
  "automaticSendRetry": false,
};
