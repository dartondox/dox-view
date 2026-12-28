/// The class of a prompt template. `@Prompt('support/reply')` is the file
/// `resources/prompts/support/reply.dox.md`. The public fields of the class
/// are the variables of the template.
/// ```
/// import 'package:dox_view/prompt.dart';
///
/// part 'reply_prompt.g.dart';
///
/// @Prompt('support/reply')
/// class ReplyPrompt {
///   const ReplyPrompt({required this.name, required this.question});
///
///   final String name;
///   final String question;
/// }
///
/// List<PromptMessage> messages =
///     ReplyPrompt(name: 'Mia', question: text).messages();
/// ```
/// `build_runner` writes `messages()`. The build fails when the template
/// uses a variable that is not a field.
class Prompt {
  const Prompt(this.template);

  /// the path in `resources/prompts/`, without `.dox.md`
  final String template;
}
