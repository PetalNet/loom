import "package:analyzer/analysis_rule/analysis_rule.dart";
import "package:analyzer/analysis_rule/rule_context.dart";
import "package:analyzer/analysis_rule/rule_visitor_registry.dart";
import "package:analyzer/dart/ast/ast.dart";
import "package:analyzer/dart/ast/visitor.dart";
import "package:analyzer/error/error.dart";

/// #56: a yes or no is asked with the shared dialog. One that holds something
/// to do or read ignores this rule and says what.
class SharedConfirm extends AnalysisRule {
  new() : super(name: code.lowerCaseName, description: code.problemMessage);

  static const code = LintCode(
    "shared_confirm",
    "A yes or no is asked with the shared dialog.",
    correctionMessage:
        "Use the shared dialog, or ignore this and say what the dialog holds.",
    severity: .WARNING,
  );

  @override
  LintCode get diagnosticCode => code;

  @override
  void registerNodeProcessors(
    RuleVisitorRegistry registry,
    RuleContext context,
  ) {
    if (context.isInLibDir) registry.addConstructorName(this, _Dialogs(this));
  }
}

class _Dialogs extends SimpleAstVisitor<void> {
  new(this.rule);
  final AnalysisRule rule;

  @override
  void visitConstructorName(ConstructorName node) {
    if (node.type.name.lexeme == "AlertDialog") rule.reportAtNode(node);
  }
}

/// #56: every way to take someone out of Loom asks the same question.
class SharedRemoval extends AnalysisRule {
  new() : super(name: code.lowerCaseName, description: code.problemMessage);

  static const code = LintCode(
    "shared_removal",
    "Only remove_from_loom.dart asks this.",
    correctionMessage: "Call what it has there.",
    severity: .WARNING,
  );

  @override
  LintCode get diagnosticCode => code;

  @override
  void registerNodeProcessors(
    RuleVisitorRegistry registry,
    RuleContext context,
  ) {
    if (context.isInLibDir &&
        context.definingUnit.file.shortName != "remove_from_loom.dart") {
      registry.addSimpleStringLiteral(this, _Removals(this));
    }
  }
}

class _Removals extends SimpleAstVisitor<void> {
  new(this.rule);
  final AnalysisRule rule;

  @override
  void visitSimpleStringLiteral(SimpleStringLiteral node) {
    // This is the question the rule looks for.
    // ignore: loom_lints/shared_removal
    if (node.value == "Remove from Loom?") rule.reportAtNode(node);
  }
}
