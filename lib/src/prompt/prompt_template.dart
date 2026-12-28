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

  /// The variables that the template reads from the outside, with the line
  /// of each use. A name that `@let` or `@each` always makes before the use
  /// is not one.
  List<PromptVariable> get variables {
    _VariableFinder finder = _VariableFinder(_exprLines);
    for (MessageNode block in _blocks) {
      finder.nodes(block.body, <String, bool>{});
    }
    return finder.found;
  }
}

/// The use of a variable in a prompt template. With [maybeMade], a `@let`
/// in a branch can make it before the use. When that branch does not run,
/// the value comes from the outside.
typedef PromptVariable = ({String name, int line, bool maybeMade});

/// Walks a prompt in the order of the render, with the names that `@let`
/// and `@each` made so far: true when every way through the template makes
/// the name, false when only some branches do.
class _VariableFinder {
  _VariableFinder(this._lines);

  final Map<Expr, int> _lines;
  final List<PromptVariable> found = <PromptVariable>[];

  void nodes(List<Node> nodes, Map<String, bool> made) {
    for (Node node in nodes) {
      switch (node) {
        case TextNode():
          break;
        case OutputNode():
          _expr(node.expr, made, node.line);
        case IfNode():
          List<Map<String, bool>> ends = <Map<String, bool>>[];
          for ((Expr, List<Node>) branch in node.branches) {
            _expr(branch.$1, made, node.line);
            ends.add(_branch(branch.$2, made));
          }
          ends.add(_branch(node.otherwise, made));
          _join(made, ends);
        case EachNode():
          _expr(node.iterable, made, node.line);
          this.nodes(node.body, <String, bool>{
            ...made,
            node.item: true,
            ?node.key: true,
            r'$loop': true,
          });
          // the body has its own scope. @else has not, but it runs only for
          // an empty list.
          _join(made, <Map<String, bool>>[
            <String, bool>{...made},
            _branch(node.otherwise, made),
          ]);
        case LetNode():
          _expr(node.value, made, node.line);
          if (node.assign) {
            _use(node.name, made, node.line);
          } else {
            made[node.name] = true;
          }
        default:
          // the parser stops on the other tags
          throw StateError('no check for ${node.runtimeType} in a prompt');
      }
    }
  }

  /// the names there are after [body], which starts with the names [made]
  Map<String, bool> _branch(List<Node> body, Map<String, bool> made) {
    Map<String, bool> inner = <String, bool>{...made};
    nodes(body, inner);
    return inner;
  }

  /// [made] after one of the branches ran. [ends] has the names of each one.
  static void _join(Map<String, bool> made, List<Map<String, bool>> ends) {
    for (Map<String, bool> end in ends) {
      for (String name in end.keys) {
        made[name] = ends.every((Map<String, bool> e) => e[name] ?? false);
      }
    }
  }

  void _use(String name, Map<String, bool> made, int line) {
    bool? always = made[name];
    if (always == true) return;
    found.add((name: name, line: line, maybeMade: always == false));
  }

  void _expr(Expr expr, Map<String, bool> made, int line) {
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
