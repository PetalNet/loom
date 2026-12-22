import "dart:typed_data";

import "package:flutter/widgets.dart";

/// Only browsers have a menu of their own.
class NativeImage extends StatelessWidget {
  const new({required this.bytes, required this.child, super.key});
  // Read only on the web.
  // ignore: diagnostic_describe_all_properties
  final Uint8List bytes;
  final Widget child;

  @override
  Widget build(BuildContext context) => child;
}
