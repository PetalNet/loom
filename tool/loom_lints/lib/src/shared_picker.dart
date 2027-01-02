import "package:analyzer/analysis_rule/analysis_rule.dart";
import "package:analyzer/analysis_rule/rule_context.dart";
import "package:analyzer/analysis_rule/rule_visitor_registry.dart";
import "package:analyzer/dart/ast/ast.dart";
import "package:analyzer/dart/ast/visitor.dart";
import "package:analyzer/error/error.dart";

/// A popup with an arbitrary child stands in for a choice field. Icon
/// overflow menus remain available for actions.
class SharedPicker extends AnalysisRule {
  new() : super(name: code.lowerCaseName, description: code.problemMessage);
  static const code = LintCode(
    "shared_picker",
    "Use Loom's shared field picker.",
    correctionMessage: "Use pickOne for choices. Keep action menus on an icon.",
    severity: .WARNING,
  );
  @override
  LintCode get diagnosticCode => code;
  @override
  void registerNodeProcessors(
    RuleVisitorRegistry registry,
    RuleContext context,
  ) {
    if (context.isInLibDir) {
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
    final String name = type.name.lexeme;
    if (name == "DropdownButton" ||
        name == "DropdownMenu" ||
        name == "PopupMenuButton" &&
            node.argumentList.arguments.whereType<NamedArgument>().any(
              (a) =>
                  const {"child", "initialValue"}.contains(a.beginToken.lexeme),
            )) {
      rule.reportAtToken(type.name);
    }
  }
}
