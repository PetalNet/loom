import "package:web/web.dart" as web;

Stream<void> preferenceChanges(String prefix) => web
    .EventStreamProviders
    .storageEvent
    .forTarget(web.window)
    .where((event) => event.key == null || event.key!.contains(prefix))
    .map((_) {});
