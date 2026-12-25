import "package:flutter_hooks/flutter_hooks.dart";
import "package:material_ui/material_ui.dart";

import "../../../app/theme.dart";

/// Changes what a part of the page holds while it does not show: it fades
/// out, changes, and fades in again (#390). What was picked last is what it
/// ends on, however quickly it was picked, and it always ends fully shown.
class FadeSwap {
  new(this._shown);
  final AnimationController _shown;

  /// How much of the part shows.
  Animation<double> get shown => _shown;

  /// What is still to be done, once nothing shows.
  VoidCallback? _change;

  /// Runs [change] once the part has faded out. Another one on its way there
  /// is dropped for it, and one that is fading in turns back from there.
  void run(BuildContext c, VoidCallback change) {
    if (c.motion == Duration.zero) {
      cancel();
      return change();
    }
    final leaving = _change != null;
    _change = change;
    if (leaving) return;
    final Duration enter = c.enterMotion;
    _shown
        .animateTo(0, duration: c.leaveMotion * _shown.value, curve: easeLeave)
        .whenCompleteOrCancel(() {
          final VoidCallback? change = _change;
          if (change == null || !c.mounted) return;
          _change = null;
          change();
          _shown.animateTo(1, duration: enter, curve: easeEnter);
        });
  }

  /// Drops a change that is still to come, for when the whole page has been
  /// changed, and shows the part at once.
  void cancel() {
    _change = null;
    _shown.value = 1;
  }
}

/// A [FadeSwap] for as long as the widget is there.
FadeSwap useFadeSwap() {
  final AnimationController shown = useAnimationController(initialValue: 1);
  return useMemoized(() => FadeSwap(shown));
}
