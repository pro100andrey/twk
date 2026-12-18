// The widgets of the interactive prompts in a terminal narrower than the
// question: it wraps rather than overflows its row (failOnOverflow, on by
// default, fails the test on a flex the children overflow).
import 'package:test/test.dart';
import 'package:twk/cli.dart';
import 'package:twk/src/cli/prompt_views.dart';
import 'package:twk_test/twk_test.dart';

const _long =
    'Do you really want to remove every generated file under the build '
    'directory, including the caches that are slow to build again?';

void main() {
  const size = (24, 12);
  const theme = CliTheme();
  late PromptAnswer<Object?> answer;

  setUp(() => answer = PromptAnswer<Object?>(_long));

  testTwk('a yes or no with a question wider than the terminal wraps', (
    t,
  ) async {
    await t.pumpWidget(
      ConfirmPromptView(
        answer: answer,
        theme: theme,
        question: _long,
        submit: (_) {},
        defaultValue: true,
      ),
      size: size,
    );
    expect(t.lines.join('\n'), contains('caches'));
    expect(t.lines.join('\n'), contains('(y/n)'));
  });

  testTwk('a text prompt with a question wider than the terminal wraps', (
    t,
  ) async {
    await t.pumpWidget(
      TextPromptView(
        answer: answer,
        theme: theme,
        question: _long,
        hint: 'a hint that is long too, as defaults can be',
        submit: (_) => null,
      ),
      size: size,
    );
    expect(t.lines.join('\n'), contains('caches'));
  });

  testTwk('a choice prompt with a question wider than the terminal wraps', (
    t,
  ) async {
    await t.pumpWidget(
      ChoicePromptView(
        answer: answer,
        theme: theme,
        question: _long,
        labels: const ['first choice that is long, too', 'second'],
        multiple: false,
        submit: (_) => null,
      ),
      size: size,
    );
    expect(t.lines.join('\n'), contains('caches'));
  });

  testTwk('a short question keeps its answers on its row', (t) async {
    await t.pumpWidget(
      ConfirmPromptView(
        answer: answer,
        theme: theme,
        question: 'Sure?',
        submit: (_) {},
        defaultValue: true,
      ),
      size: size,
    );
    expect(t.lines.first, startsWith('? Sure? (y/n) '));
    expect(t.lines[1].trim(), isEmpty);
  });
}
