import 'package:dox_view/prompt.dart';

part 'reply_prompt.g.dart';

const String name = 'a top-level name that must not win';

@Prompt('support/reply')
class ReplyPrompt {
  const ReplyPrompt({
    required this.shop,
    required this.name,
    required this.question,
    this.orders = const <String>[],
    this.vip = false,
  });

  final String shop;
  final String name;
  final String question;
  final List<String> orders;
  final bool vip;
}
