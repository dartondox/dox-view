import '../expression.dart';
import '../nodes.dart';
import '../scope.dart';
import '../template_loader.dart';
import '../template_parser.dart';
import '../view_engine.dart';
import '../view_exception.dart';
import 'prompt_message.dart';

/// A parsed prompt: `@system` and `@user` blocks with the syntax of a view
/// in them. The generated `messages()` of a `@Prompt` class uses it.
///
/// The source is parsed once, before there are any values. A value is only
/// text in the block that prints it: a `@user` or `{{ }}` in a value stays
/// text.
class PromptTemplate {
  /// [warnings] gets a line for each Blade name in the source, like
  /// `@foreach`. A syntax error throws a [ViewException].
  factory PromptTemplate(String name, String source, {StringSink? warnings}) {
    ViewEngine engine = ViewEngine(
      const MemoryTemplateLoader(<String, String>{}),
      environment: '',
      bladeWarnings: warnings != null,
      warningSink: warnings,
    );
    TemplateParser parser = TemplateParser(name, source, engine, prompt: true);
    List<MessageNode> blocks = <MessageNode>[];
    for (Node node in parser.parse().nodes) {
      if (node is MessageNode) {
        blocks.add(node);
      } else if (node is! TextNode || node.text.trim().isNotEmpty) {
        throw ViewException(
          'only @system and @user blocks can be at the top level of a prompt. '
          'Put @system or @user alone on a line, and @end after the block',
          template: name,
          line: node.line + (node is TextNode ? _blankLines(node.text) : 0),
        );
      }
    }
    if (blocks.isEmpty) {
      throw ViewException(
        'a prompt needs a @system or a @user block',
        template: name,
        line: 1,
      );
    }
    return PromptTemplate._(name, engine, blocks, parser.exprLines);
  }

  PromptTemplate._(this.name, this._engine, this._blocks, this._exprLines);

  /// the name of the template, eg. `support/reply`
  final String name;

  final ViewEngine _engine;
  final List<MessageNode> _blocks;
  final Map<Expr, int> _exprLines;

  /// the number of line breaks before the first text of [text]
  static int _blankLines(String text) => '\n'
      .allMatches(text.substring(0, text.length - text.trimLeft().length))
      .length;

  /// One message for each block, in the order of the file. A value is not
  /// escaped. The spaces and line breaks around a message are removed.
  List<PromptMessage> render(Map<String, Object?> values) {
    RenderContext ctx = RenderContext(_engine, _engine.globals)
      ..template = name;
    return <PromptMessage>[
      for (MessageNode block in _blocks)
        PromptMessage(
          block.role,
          // a new map for each block, so its @let stays in the block
          ctx
              .capture(
                block.body,
                Scope(<String, Object?>{...values}, _engine.globals),
              )
              .trim(),
        ),
    ];
  }

  /// The variables that the template reads and does not make with `@let`
  /// or `@each`, with the line of each use.
  List<PromptVariable> get variables {
    _VariableFinder finder = _VariableFinder(_exprLines);
    for (MessageNode block in _blocks) {
      finder.nodes(block.body, <String>{});
    }
    return finder.found;
  }
}

/// The use of a variable in a prompt template.
typedef PromptVariable = ({String name, int line});

/// Walks a prompt in the order of the render, with the names that `@let`
/// and `@each` made so far.
class _VariableFinder {
  _VariableFinder(this._lines);

  final Map<Expr, int> _lines;
  final List<PromptVariable> found = <PromptVariable>[];

  void nodes(List<Node> nodes, Set<String> made) {
    for (Node node in nodes) {
      switch (node) {
        case TextNode():
          break;
        case OutputNode():
          _expr(node.expr, made, node.line);
        case IfNode():
          // `@let` in a branch is there after the @if too, but not in the
          // next branch
          Set<String> after = <String>{};
          for ((Expr, List<Node>) branch in node.branches) {
            _expr(branch.$1, made, node.line);
            after.addAll(_branch(branch.$2, made));
          }
          after.addAll(_branch(node.otherwise, made));
          made.addAll(after);
        case EachNode():
          _expr(node.iterable, made, node.line);
          this.nodes(node.body, <String>{
            ...made,
            node.item,
            ?node.key,
            r'$loop',
          });
          this.nodes(node.otherwise, made);
        case LetNode():
          _expr(node.value, made, node.line);
          if (node.assign) {
            _use(node.name, made, node.line);
          } else {
            made.add(node.name);
          }
        default:
          // the parser stops on the other tags
          throw StateError('no check for ${node.runtimeType} in a prompt');
      }
    }
  }

  /// the names there are after [body], which starts with the names [made]
  Set<String> _branch(List<Node> body, Set<String> made) {
    Set<String> inner = <String>{...made};
    nodes(body, inner);
    return inner;
  }

  void _use(String name, Set<String> made, int line) {
    if (!made.contains(name)) found.add((name: name, line: line));
  }

  void _expr(Expr expr, Set<String> made, int line) {
    line = _lines[expr] ?? line;
    List<Expr> parts;
    switch (expr) {
      case VariableExpr(:String name) || OuterExpr(:String name):
        _use(name, made, line);
        return;
      case LiteralExpr():
        return;
      case ListExpr():
        parts = expr.items;
      case MapExpr():
        parts = expr.entries.values.toList();
      case MemberExpr():
        parts = <Expr>[expr.object];
      case IndexExpr():
        parts = <Expr>[expr.object, expr.index];
      case CallExpr():
        parts = <Expr>[expr.callee, ...expr.args];
      case UnaryExpr():
        parts = <Expr>[expr.operand];
      case BinaryExpr():
        parts = <Expr>[expr.left, expr.right];
      case IssetExpr():
        parts = <Expr>[expr.expr];
      case EnvExpr():
        parts = <Expr>[expr.names];
      case DirectiveExpr():
        parts = expr.args;
      case ConditionalExpr():
        parts = <Expr>[expr.condition, expr.then, expr.otherwise];
    }
    for (Expr part in parts) {
      _expr(part, made, line);
    }
  }
}
