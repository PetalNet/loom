import "package:analyzer/analysis_rule/analysis_rule.dart";
import "package:analyzer/analysis_rule/rule_context.dart";
import "package:analyzer/analysis_rule/rule_visitor_registry.dart";
import "package:analyzer/dart/ast/ast.dart";
import "package:analyzer/dart/ast/visitor.dart";
import "package:analyzer/error/error.dart";

/// A test opens nothing of the repository's but the tables in core/testdata
/// that the core and the app are both held to.
class TestFiles extends AnalysisRule {
  new() : super(name: code.lowerCaseName, description: code.problemMessage);

  static const code = LintCode(
    "test_files",
    "A test doesn't open the repository's files.",
    correctionMessage:
        "Put the data in the test, or make this a check. See docs/testing.md.",
    severity: .WARNING,
  );

  @override
  LintCode get diagnosticCode => code;

  @override
  void registerNodeProcessors(
    RuleVisitorRegistry registry,
    RuleContext context,
  ) {
    if (context.isInTestDirectory) {
      registry.addInstanceCreationExpression(this, _Visitor(this));
    }
  }
}

class _Visitor extends SimpleAstVisitor<void> {
  new(this.rule);
  final AnalysisRule rule;

  @override
  void visitInstanceCreationExpression(InstanceCreationExpression node) {
    final NamedType type = node.constructorName.type;
    if (!const {"File", "Directory"}.contains(type.name.lexeme) ||
        "${type.element?.library?.uri}" != "dart:io") {
      return;
    }
    // A path that a test puts together leads to its own temporary folder.
    for (final Object argument in node.argumentList.arguments) {
      if (argument is! StringLiteral) continue;
      final String? path = argument.stringValue;
      if (path == null ||
          path.startsWith("/") ||
          path.startsWith("../core/testdata/")) {
        continue;
      }
      rule.reportAtNode(argument);
    }
  }
}
