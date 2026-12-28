import "package:analyzer/analysis_rule/analysis_rule.dart";
import "package:analyzer/analysis_rule/rule_context.dart";
import "package:analyzer/analysis_rule/rule_visitor_registry.dart";
import "package:analyzer/dart/ast/ast.dart";
import "package:analyzer/dart/ast/visitor.dart";
import "package:analyzer/error/error.dart";

const _features = "package:loom_ui_shell/src/features";

/// What the web build downloads after its first screen (#73), and every
/// library that imports one of these without `deferred as`.
const _waiting = {
  "$_features/media/presentation/lightbox.dart",
  "$_features/openbubbles/presentation/local_page.dart",
  "$_features/people/presentation/contact_edit_page.dart",
  "$_features/people/presentation/contact_link_page.dart",
  "$_features/people/presentation/contact_media_viewer.dart",
  "$_features/people/presentation/new_group_page.dart",
  "$_features/people/presentation/people_screens.dart",
  "$_features/people/presentation/room_settings_page.dart",
  "$_features/push/presentation/notification_settings.dart",
  "$_features/settings/presentation/account_devices.dart",
  "$_features/settings/presentation/bridge_down_page.dart",
  "$_features/settings/presentation/chat_accounts.dart",
  "$_features/settings/presentation/route_settings_page.dart",
  "$_features/settings/presentation/security_page.dart",
  "$_features/settings/presentation/settings_page.dart",
  "$_features/shares/presentation/share_viewer.dart",
  "$_features/verification/presentation/verification_page.dart",
};

/// Only a library that waits may import another that does, unless it is
/// deferred. main.dart doesn't wait, so nothing it needs at once leads to one.
class WaitingScreens extends MultiAnalysisRule {
  new({this.waiting = _waiting})
    : super(
        name: "waiting_screens",
        description: "What waits stays out of the web's first download.",
      );

  /// The URIs of the libraries that wait.
  final Set<String> waiting;

  static const eager = LintCode(
    "waiting_screens",
    "This puts a screen that waits in the web's first download.",
    correctionMessage:
        "Open it through screens.dart. If this library waits too, add it to "
        "the list in waiting_screens.dart.",
    severity: .WARNING,
    uniqueName: "waiting_screens_eager",
  );

  static const unlisted = LintCode(
    "waiting_screens",
    "Nothing keeps this library out of the web's first download.",
    correctionMessage: "Add it to the list in waiting_screens.dart.",
    severity: .WARNING,
    uniqueName: "waiting_screens_unlisted",
  );

  @override
  List<LintCode> get diagnosticCodes => const [eager, unlisted];

  @override
  void registerNodeProcessors(
    RuleVisitorRegistry registry,
    RuleContext context,
  ) {
    final Uri? library = context.libraryElement?.uri;
    if (!context.isInLibDir || library == null) return;
    final visitor = _Visitor(this, library);
    registry
      ..addImportDirective(this, visitor)
      ..addExportDirective(this, visitor);
  }
}

class _Visitor extends SimpleAstVisitor<void> {
  new(this.rule, this.library);
  final WaitingScreens rule;
  final Uri library;

  void _check(NamespaceDirective node, {required bool deferred}) {
    // The analyzer follows one side of a conditional import; the web may take
    // the other.
    for (final StringLiteral uri in [
      node.uri,
      for (final c in node.configurations) c.uri,
    ]) {
      final String? value = uri.stringValue;
      if (value == null) continue;
      final bool waits = rule.waiting.contains("${library.resolve(value)}");
      if (deferred && !waits) {
        rule.reportAtNode(uri, diagnosticCode: WaitingScreens.unlisted);
      } else if (!deferred && waits && !rule.waiting.contains("$library")) {
        rule.reportAtNode(uri, diagnosticCode: WaitingScreens.eager);
      }
    }
  }

  @override
  void visitImportDirective(ImportDirective node) =>
      _check(node, deferred: node.deferredKeyword != null);

  @override
  void visitExportDirective(ExportDirective node) =>
      _check(node, deferred: false);
}
