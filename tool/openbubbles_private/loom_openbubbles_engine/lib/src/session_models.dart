/// Plain setup data; no native pointers, credentials, push tokens or hardware
/// serials cross the worker boundary.
class OpenBubblesAuthSnapshot {
  const OpenBubblesAuthSnapshot({
    this.stage = 'needs_login',
    this.challengeId,
    this.trustedPhones = const [],
    this.proximitySessionId,
    this.extraStep,
    this.termsHtml,
    this.handles = const [],
    this.phoneNumbers = const [],
    this.appleAccount = false,
    this.savedSignIn = false,
    this.lifecycle = 'unconfigured',
    this.busy = false,
    this.errorCode,
    this.registrationFailed = false,
    this.hardware,
  });

  final String stage;
  final String? challengeId;
  final List<OpenBubblesTrustedPhone> trustedPhones;
  final String? proximitySessionId;
  final String? extraStep;

  /// Display as inert text in Loom; never execute this remote document.
  final String? termsHtml;
  final List<String> handles;
  final List<String> phoneNumbers;
  final bool appleAccount;
  final bool savedSignIn;
  final String lifecycle;
  final bool busy;
  final String? errorCode;
  final bool registrationFailed;
  final OpenBubblesHardware? hardware;

  Map<String, Object?> toJson() => {
        'stage': stage,
        'challengeId': challengeId,
        'trustedPhones': trustedPhones.map((e) => e.toJson()).toList(),
        'proximitySessionId': proximitySessionId,
        'extraStep': extraStep,
        'termsHtml': termsHtml,
        'handles': handles,
        'phoneNumbers': phoneNumbers,
        'appleAccount': appleAccount,
        'savedSignIn': savedSignIn,
        'lifecycle': lifecycle,
        'busy': busy,
        'errorCode': errorCode,
        'registrationFailed': registrationFailed,
        'hardware': hardware?.toJson(),
      };
}

class OpenBubblesTrustedPhone {
  const OpenBubblesTrustedPhone(this.id, this.display);
  final int id;
  final String display;
  Map<String, Object> toJson() => {'id': id, 'display': display};
}

class OpenBubblesHardware {
  const OpenBubblesHardware(this.model, this.osVersion);
  final String model;
  final String osVersion;
  bool get usesRelayValidation =>
      model.contains('iPhone') ||
      model.contains('iPad') ||
      model.contains('iPod');
  Map<String, Object> toJson() => {
        'kind': usesRelayValidation ? 'relay' : 'mac',
        'model': model,
        'osVersion': osVersion,
      };
}

/// Only fixed application codes are exposed. Native errors can contain account
/// response bodies and must not be logged or forwarded as display strings.
class OpenBubblesSessionException implements Exception {
  const OpenBubblesSessionException(this.code);
  final String code;
  @override
  String toString() => 'OpenBubblesSessionException($code)';
}

/// Shared setup/renewal boundary for the existing Loom AuthSnapshot wire shape.
/// Only current IDS registration handles may be promoted into that snapshot.
List<String> validatedRegisteredHandles(List<String> handles) {
  final phones = handles.where((handle) => handle.startsWith('tel:'));
  if (handles.isEmpty ||
      handles.length > 256 ||
      handles.any((handle) => handle.isEmpty || handle.length > 512) ||
      phones.length > 16 ||
      phones.any((handle) => handle.length > 36)) {
    throw const OpenBubblesSessionException('invalid_registration');
  }
  return List.unmodifiable(handles);
}
