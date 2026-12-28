import "package:analyzer/analysis_rule/analysis_rule.dart";
import "package:analyzer/analysis_rule/rule_context.dart";
import "package:analyzer/analysis_rule/rule_visitor_registry.dart";
import "package:analyzer/dart/ast/ast.dart";
import "package:analyzer/dart/ast/visitor.dart";
import "package:analyzer/dart/element/element.dart";
import "package:analyzer/error/error.dart";

/// The time comes from `package:clock`, which a test can set.
class InjectedClock extends AnalysisRule {
  new() : super(name: code.lowerCaseName, description: code.problemMessage);

  static const code = LintCode(
    "injected_clock",
    "A test can't set the time this reads.",
    correctionMessage: "Use clock.now() from package:clock.",
    severity: .WARNING,
  );

  @override
  LintCode get diagnosticCode => code;

  @override
  void registerNodeProcessors(
    RuleVisitorRegistry registry,
    RuleContext context,
  ) {
    if (!context.isInLibDir && !context.isInTestDirectory) return;
    final visitor = _Visitor(this);
    registry
      ..addConstructorName(this, visitor)
      ..addDotShorthandConstructorInvocation(this, visitor);
  }
}

class _Visitor extends SimpleAstVisitor<void> {
  new(this.rule);
  final AnalysisRule rule;

  void _check(AstNode node, Element? constructor) {
    final Element? type = constructor?.enclosingElement;
    if (type?.name == "DateTime" &&
        (type?.library?.isDartCore ?? false) &&
        const {"now", "timestamp"}.contains(constructor?.name)) {
      rule.reportAtNode(node);
    }
  }

  @override
  void visitConstructorName(ConstructorName node) => _check(node, node.element);

  @override
  void visitDotShorthandConstructorInvocation(
    DotShorthandConstructorInvocation node,
  ) => _check(node, node.constructorName.element);
}
