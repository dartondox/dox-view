/// The build_runner builder of dox_view: `messages()` for each `@Prompt`
/// class of the app.
library;

import 'package:build/build.dart';
import 'package:source_gen/source_gen.dart';

import 'src/prompt/prompt_generator.dart';

/// Writes into the `.g.dart` part of the file, next to the code of
/// dox_builder.
Builder doxPromptBuilder(BuilderOptions options) => SharedPartBuilder(
  const <Generator>[PromptGenerator()],
  'dox_prompt_generator',
);
