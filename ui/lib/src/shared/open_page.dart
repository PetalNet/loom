import "package:url_launcher/url_launcher.dart";

/// Opens [page] in the browser, outside Loom; false when nothing would. Call
/// it from the tap that asks for it: a browser lets only a tap open a tab.
Future<bool> openPage(String page) async {
  try {
    return await launchUrl(
      Uri.parse(page),
      mode: LaunchMode.externalApplication,
    );
  } on Object {
    return false;
  }
}
