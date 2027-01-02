import "dart:async";

import "package:material_ui/material_ui.dart";

import "../../../components/settings_rows.dart";
import "../../session/data/mobile_data.dart";

const mobileDataTitle = "Use mobile data if Wi-Fi fails";

class MobileDataSwitch extends StatefulWidget {
  const new({super.key});

  @override
  State<MobileDataSwitch> createState() => _MobileDataSwitchState();
}

class _MobileDataSwitchState extends State<MobileDataSwitch> {
  bool? _enabled;
  bool _busy = true;
  bool _failed = false;

  @override
  void initState() {
    super.initState();
    unawaited(_update());
  }

  Future<void> _update([bool? enabled]) async {
    if (!_busy) setState(() => _busy = true);
    final bool? value = await mobileFallback(enabled);
    if (!mounted) return;
    setState(() {
      _busy = false;
      _failed = value == null;
      _enabled = value ?? _enabled;
    });
  }

  @override
  Widget build(BuildContext context) => SettingsRow(
    mobileDataTitle,
    detail: _failed ? "Couldn’t check this setting. Try again." : "If Wi-Fi can’t reach Matrix, Loom can use mobile data, including for media. Data charges may apply.",
    failed: _failed,
    value: _enabled ?? false,
    onChanged: _busy ? null : _update,
  );
}
