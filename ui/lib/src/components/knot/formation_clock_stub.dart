import "package:clock/clock.dart";

/// Milliseconds since the epoch at which the formation timeline began. Off
/// the web there is no page splash, so it begins now.
double formationEpochStart() => clock.now().microsecondsSinceEpoch / 1000;

/// Off the web there is no page splash.
bool hasPageSplash() => false;

bool pageSplashUp() => false;

void pageSplashShow() {}

void pageSplashStatus(String status) {}

void pageSplashDone() {}
