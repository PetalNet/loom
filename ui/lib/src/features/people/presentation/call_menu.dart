import "dart:async";

import "package:fast_immutable_collections/fast_immutable_collections.dart";
import "package:flutter/foundation.dart"
    show
        DiagnosticPropertiesBuilder,
        IterableProperty,
        ObjectFlagProperty,
        TargetPlatform,
        defaultTargetPlatform,
        kIsWeb;
import "package:hooks_riverpod/hooks_riverpod.dart";
import "package:material_symbols_icons/symbols.dart";
import "package:material_ui/material_ui.dart";
import "package:url_launcher/url_launcher.dart";

import "../../session/domain/session.dart";
import "../domain/people_book.dart";

/// One call Loom can place for a person today: a phone number handed to the
/// phone's own dialer, with the saved kind of number ("Mobile") as its label.
typedef CallOption = ({String uri, String number, String label});

bool get _phone =>
    defaultTargetPlatform == TargetPlatform.android ||
    defaultTargetPlatform == TargetPlatform.iOS;

/// Whether this device has something to place a phone call with (#397): a
/// dialer on a phone, a calling app on a computer. Where it has not, every
/// Call control is left out.
///
/// `main` asks once with [findDialer] before the first frame and overrides
/// this with the answer, so a Call button is there from the start or not at
/// all. Left alone it says phones can call and nothing else can.
final Provider<bool> dialerProvider = Provider<bool>((ref) => _phone);

/// Asks the device whether anything answers a phone number. A browser says
/// yes to every `tel:` link whatever is behind it, so on the web only a
/// phone's or tablet's browser counts.
Future<bool> findDialer() async {
  if (kIsWeb) return _phone;
  try {
    return await canLaunchUrl(Uri(scheme: "tel", path: "+15555550100"));
  } on Object {
    return false;
  }
}

/// Every call that works for a person (#397), one per phone number, from
/// their saved [handles] and the numbers their chat [routes] reach. Numbers
/// behind [current], the identifiers of the network in use, come first, so
/// the nearest choice is the chat being looked at. Empty when the person
/// cannot be called, or when the device has no [dialer] to call with; the
/// Call control is then left out, never greyed.
IList<CallOption> callOptions({
  required bool dialer,
  required Iterable<String> handles,
  required Iterable<Endpoint> routes,
  Map<String, String> labels = const {},
  Iterable<String> current = const [],
}) {
  if (!dialer) return const IListConst([]);
  final found = <String, CallOption>{};
  for (final String handle in [...handles, ...routes.map((r) => r.handle)]) {
    final String? key = mergeKey(handle);
    if (key == null || !key.startsWith("tel:") || found.containsKey(key)) {
      continue;
    }
    final String label = labels[key] ?? labels[handle] ?? "mobile";
    found[key] = (
      uri: handle.trim(),
      number: handle.trim().substring(4).trim(),
      label: "${label[0].toUpperCase()}${label.substring(1)}",
    );
  }
  final Set<String> first = current.map(mergeKey).nonNulls.toSet();
  return [
    for (final e in found.entries)
      if (first.contains(e.key)) e.value,
    for (final e in found.entries)
      if (!first.contains(e.key)) e.value,
  ].lock;
}

/// The one Call control (#397), around whatever button [builder] draws: the
/// chat header's icon and the contact page's dock button. A press answers on
/// the same frame. With one number it goes straight to the dialer, which is
/// its own confirmation; with several it opens the picker at once, the
/// number for the network in use on top. With nothing to call it draws
/// nothing.
class CallMenu extends StatefulWidget {
  const new({required this.options, required this.builder, super.key});
  final IList<CallOption> options;
  final Widget Function(BuildContext context, VoidCallback call) builder;

  @override
  State<CallMenu> createState() => _CallMenuState();

  @override
  void debugFillProperties(DiagnosticPropertiesBuilder properties) {
    super.debugFillProperties(properties);
    properties
      ..add(IterableProperty<CallOption>("options", options))
      ..add(
        ObjectFlagProperty<
          Widget Function(BuildContext context, VoidCallback call)
        >.has("builder", builder),
      );
  }
}

class _CallMenuState extends State<CallMenu> {
  final _menu = MenuController();

  // A dialer that refuses the number has nothing to report here.
  static void _dial(CallOption option) => unawaited(
    launchUrl(Uri.parse(option.uri)).then((_) {}, onError: (Object _) {}),
  );

  void _press() {
    if (widget.options.length == 1) return _dial(widget.options.single);
    _menu.isOpen ? _menu.close() : _menu.open();
  }

  @override
  Widget build(BuildContext context) {
    if (widget.options.isEmpty) return const SizedBox.shrink();
    final ThemeData theme = Theme.of(context);
    return MenuAnchor(
      controller: _menu,
      reservedPadding: const EdgeInsets.all(12),
      clipBehavior: Clip.antiAlias,
      style: const MenuStyle(
        shape: WidgetStatePropertyAll(
          RoundedRectangleBorder(
            borderRadius: BorderRadius.all(Radius.circular(16)),
          ),
        ),
      ),
      menuChildren: [
        for (final (i, option) in widget.options.indexed)
          MenuItemButton(
            // Enter or Space right after opening calls the top number.
            autofocus: i == 0,
            leadingIcon: const Icon(Symbols.call_rounded, size: 20),
            onPressed: () => _dial(option),
            child: Padding(
              padding: const EdgeInsets.symmetric(vertical: 8),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(option.number),
                  Text(
                    option.label,
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: theme.colorScheme.onSurfaceVariant,
                    ),
                  ),
                ],
              ),
            ),
          ),
      ],
      builder: (context, _, _) => widget.builder(context, _press),
    );
  }
}
