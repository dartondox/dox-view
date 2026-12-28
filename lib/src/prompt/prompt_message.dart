/// Who a message of a prompt is from.
enum PromptRole {
  /// `@system`: the instructions of the app
  system,

  /// `@user`: the question or the data
  user,
}

/// One message of a prompt, eg. for the chat API of a model.
class PromptMessage {
  const PromptMessage(this.role, this.text);

  final PromptRole role;
  final String text;

  @override
  String toString() => '${role.name}: $text';
}
