import "package:analyzer/analysis_rule/analysis_rule.dart";
import "package:analyzer/analysis_rule/rule_context.dart";
import "package:analyzer/analysis_rule/rule_visitor_registry.dart";
import "package:analyzer/dart/ast/ast.dart";
import "package:analyzer/dart/ast/token.dart";
import "package:analyzer/dart/ast/visitor.dart";
import "package:analyzer/error/error.dart";

/// #56: a result is shown where it happened.
class NoSnackbars extends AnalysisRule {
  new() : super(name: code.lowerCaseName, description: code.problemMessage);

  static const code = LintCode(
    "no_snackbars",
    "Loom has no snackbars or toasts.",
    correctionMessage: "Show the result where it happened.",
    severity: .WARNING,
  );

  @override
  LintCode get diagnosticCode => code;

  @override
  void registerNodeProcessors(
    RuleVisitorRegistry registry,
    RuleContext context,
  ) {
    if (!context.isInLibDir) return;
    final visitor = _Visitor(this);
    registry
      ..addNamedType(this, visitor)
      ..addSimpleIdentifier(this, visitor);
  }
}

class _Visitor extends SimpleAstVisitor<void> {
  new(this.rule);
  final AnalysisRule rule;

  static const _banned = {
    "Fluttertoast",
    "ScaffoldMessenger",
    "SnackBar",
    "showSnackBar",
    "showToast",
  };

  void _check(Token name) {
    if (_banned.contains(name.lexeme)) rule.reportAtToken(name);
  }

  @override
  void visitNamedType(NamedType node) => _check(node.name);

  @override
  void visitSimpleIdentifier(SimpleIdentifier node) => _check(node.token);
}
