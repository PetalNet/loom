import "dart:async";

import "package:flutter/foundation.dart";
import "package:flutter/services.dart";
import "package:flutter_hooks/flutter_hooks.dart";
import "package:material_ui/material_ui.dart";

import "../../../components/loom_dialog.dart";
import "../../networks/chat_adapter.dart";
import "forward_picker.dart";

const _channel = MethodChannel("dev.petalnet.loom/incoming_share");

// During a route transition the next shell can attach before the old one
// disposes. Its listener must survive that disposal.
Object? _owner;

/// Only the front shell, after sign-in and unlock, presents incoming shares.
/// Pull again after dismissal so another intent never covers the first one.
void useIncomingShares(BuildContext context, {required bool active}) {
  useEffect(() {
    if (!active || kIsWeb || defaultTargetPlatform != TargetPlatform.android) {
      return null;
    }
    final owner = Object();
    _owner = owner;
    bool listening() => identical(owner, _owner);
    var busy = false;
    var again = false;

    Future<void> report(String message) async {
      if (listening() && context.mounted) {
        await showLoomDialog<void>(
          context: context,
          constraints: const BoxConstraints(maxWidth: 440),
          builder: (_) => Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const LoomDialogHeader(title: "Couldn’t share"),
              Padding(
                padding: const EdgeInsets.fromLTRB(24, 8, 24, 24),
                child: Text(message),
              ),
            ],
          ),
        );
      }
    }

    Future<void> drain() async {
      if (busy) {
        again = true;
        return;
      }
      busy = true;
      try {
        while (listening()) {
          again = false;
          final Map<String, Object?>? data;
          try {
            data = await _channel.invokeMapMethod<String, Object?>("take");
          } on MissingPluginException {
            return;
          } on PlatformException catch (error) {
            await report(error.message ?? "Couldn’t open this share.");
            continue;
          }
          if (data == null) {
            if (again) continue;
            return;
          }
          if (!listening() || !context.mounted) return;
          final text = data["text"]! as String;
          final files = data["files"]! as List<Object?>;
          final attachments = <ChatAttachment>[
            for (final (index, file)
                in files.cast<Map<Object?, Object?>>().indexed)
              (
                id: "share-$index",
                name: file["name"]! as String,
                mime: file["mime"]! as String,
                bytes: file["bytes"]! as Uint8List,
                caption: index == 0 ? text : "",
                width: null,
                height: null,
                durationMs: null,
                voice: false,
                waveform: null,
              ),
          ];
          await showSharePicker(
            context,
            text: text,
            suggestedRoom: data["room"] as String?,
            files: attachments,
            failedUnseen: (message) => unawaited(report(message)),
          );
        }
      } finally {
        busy = false;
      }
    }

    _channel.setMethodCallHandler((call) async {
      if (call.method == "available") unawaited(drain());
    });
    WidgetsBinding.instance.addPostFrameCallback((_) => unawaited(drain()));
    return () {
      if (!listening()) return;
      _owner = null;
      _channel.setMethodCallHandler(null);
    };
  }, [active, context]);
}
