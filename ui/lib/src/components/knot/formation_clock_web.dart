import "package:web/web.dart" as web;

/// Milliseconds since the epoch at which the formation timeline began: the
/// page's navigation, when `web/index.html` starts the same formation, so a
/// later Flutter splash runs on the page's timeline.
double formationEpochStart() => web.window.performance.timeOrigin;

/// Whether `web/index.html` has a splash, which then carries every splash:
/// Flutter's splash draws only the ground under it.
bool hasPageSplash() => web.document.getElementById("splash") != null;

/// Whether the page splash covers the app, or is fading out.
bool pageSplashUp() =>
    web.document.querySelector("#splash:not(.down)") != null;

/// Brings the page splash back over the app, its formation playing on.
void pageSplashShow() =>
    web.window.dispatchEvent(web.Event("loom-splash-show"));

/// Shows [status] on the page splash's status line.
void pageSplashStatus(String status) =>
    web.document.querySelector("#splash .status")?.textContent = status;

/// Tells the page that the app's screen is up, so its splash fades.
void pageSplashDone() => web.window.dispatchEvent(web.Event("loom-app-ready"));
