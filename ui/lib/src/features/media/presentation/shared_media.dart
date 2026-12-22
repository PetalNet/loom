import "package:flutter/foundation.dart"
    show DiagnosticPropertiesBuilder, DiagnosticsProperty;
import "package:hooks_riverpod/hooks_riverpod.dart";
import "package:material_ui/material_ui.dart";

import "../../../app/theme.dart";
import "../../../components/section.dart";
import "../../conversation/application/timeline.dart";
import "../../conversation/presentation/message_parts.dart";
import "../../people/application/people.dart";
import "../../session/domain/session.dart";

class SharedMediaPage extends ConsumerWidget {
  const new(this.person, this.session, {super.key});
  final Contact person;
  final LoomSession session;

  @override
  Widget build(BuildContext c, WidgetRef ref) {
    final photos = ref.watch(sharedPhotosProvider(person.id))?.entries.toList();
    // Preview data is asset-backed. Live chats already have decrypted
    // media references in the loaded portion of their merged timeline.
    final timeline = photos == null
        ? ref.watch(mergedConversationProvider(session, person.id))
        : null;
    final live = [
      for (final e in timeline?.value?.unlockView.reversed ?? const <Event>[])
        if (e.media case final m? when (m.mimetype ?? "").startsWith("image/"))
          m,
    ];
    final count = photos?.length ?? live.length;
    return Scaffold(
      appBar: AppBar(title: const Text("Shared media")),
      body: SafeArea(
        top: false,
        child: CustomScrollView(
          slivers: [
            SliverToBoxAdapter(
              child: Section(
                person.name,
                detail: count == 1 ? "1 photo" : "$count photos",
              ),
            ),
            if (count == 0)
              SliverFillRemaining(
                hasScrollBody: false,
                child: Center(
                  child: timeline?.isLoading == true
                      ? const CircularProgressIndicator()
                      : Text(
                          timeline?.hasError == true
                              ? "Couldn’t load shared photos."
                              : photos == null
                              ? "No photos in loaded messages."
                              : "No shared photos.",
                        ),
                ),
              )
            else
              SliverGrid.builder(
                gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
                  crossAxisCount: 3,
                  crossAxisSpacing: 2,
                  mainAxisSpacing: 2,
                ),
                itemCount: count,
                itemBuilder: (c, i) {
                  if (photos == null) {
                    final media = live[i];
                    return MediaView(
                      key: ValueKey((media.source, i)),
                      session: session,
                      media: media,
                      radius: 0,
                    );
                  }
                  final MapEntry(key: id, value: label) = photos[i];
                  final path = "assets/media/$id.jpg";
                  return Semantics(
                    button: true,
                    label: label,
                    child: InkWell(
                      onTap: () => c.openPage<void>(
                        Scaffold(
                          appBar: AppBar(title: Text(label)),
                          body: Center(
                            child: InteractiveViewer(
                              child: Image.asset(path, semanticLabel: label),
                            ),
                          ),
                        ),
                      ),
                      child: Image.asset(
                        path,
                        fit: BoxFit.cover,
                        excludeFromSemantics: true,
                      ),
                    ),
                  );
                },
              ),
          ],
        ),
      ),
    );
  }

  @override
  void debugFillProperties(DiagnosticPropertiesBuilder properties) {
    super.debugFillProperties(properties);
    properties
      ..add(DiagnosticsProperty<Contact>("person", person))
      ..add(DiagnosticsProperty<LoomSession>("session", session));
  }
}
