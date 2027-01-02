import "../application/matrix_delivery.dart";

/// A preference and the current connection are separate. Automatic delivery
/// may have a live connection while this phone waits for its first push.
enum DeliveryMode {
  auto(
    "Automatic",
    "Stay connected until push works, then switch to push to save battery.",
  ),
  always(
    "Always connected",
    "Keep a connection open for alerts. Uses more battery.",
  ),
  push(
    "Push only",
    "Needs a push app like ntfy. Without it, you may miss alerts.",
  );

  new(this.title, this.detail);
  final String title;
  final String detail;

  static DeliveryMode of(MatrixDeliveryStatus status) => status.disabled
      ? push
      : status.pinned
      ? always
      : auto;
}
