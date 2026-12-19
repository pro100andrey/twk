// The widgets of the interactive prompts in a terminal narrower than the
// question: it wraps rather than overflows its row (failOnOverflow, on by
// default, fails the test on a flex the children overflow).
import 'package:test/test.dart';
import 'package:twk/cli.dart';
import 'package:twk/src/cli/prompt_views.dart';
import 'package:twk/twk.dart';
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

  testTwk('a yes or no one column short of its row wraps: the answers are '
      'five columns wider than their labels', (t) async {
    // `? Sure? (y/n) ` is 14 columns, ` Yes  No ` 10: 24 fit, 23 do not
    await t.pumpWidget(
      ConfirmPromptView(
        answer: answer,
        theme: theme,
        question: 'Sure?',
        submit: (_) {},
        defaultValue: true,
      ),
      size: (23, 6),
    );
    expect(t.lines.first, startsWith('? Sure? (y/n)'));
    expect(t.lines[1], contains('Yes'));
  });

  testTwk('the answers of a yes or no wider than the terminal do not '
      'overflow it', (t) async {
    await t.pumpWidget(
      TwkLocalizations(
        strings: const TwkStrings(yesLabel: 'Yes, remove', noLabel: 'No, keep'),
        child: ConfirmPromptView(
          answer: answer,
          theme: theme,
          question: 'Sure?',
          submit: (_) {},
          defaultValue: true,
        ),
      ),
      size: (12, 6),
    );
    for (final line in t.lines) {
      expect(line.trimRight().length, lessThanOrEqualTo(12));
    }
  });

  testTwk('a text being typed keeps its caret and text as the terminal '
      'narrows past its row', (t) async {
    await t.pumpWidget(
      TextPromptView(
        answer: answer,
        theme: theme,
        question: 'Name',
        submit: (_) => null,
      ),
      size: (30, 6),
    );
    await t.pump();
    await t.press('a');
    await t.press('b');
    await t.pump();
    expect(t.lines.first, contains('ab'));
    final field = t.state<State>(find.byType(TextField));
    await t.resize(14, 6);
    await t.pump();
    expect(t.lines.join('\n'), contains('ab'));
    expect(t.state<State>(find.byType(TextField)), same(field));
  });

  testTwk('a choice with a label wider than the terminal does not overflow '
      'it', (t) async {
    await t.pumpWidget(
      ChoicePromptView(
        answer: answer,
        theme: theme,
        question: 'Pick',
        labels: const ['a label much wider than twelve columns', 'b'],
        multiple: false,
        submit: (_) => null,
      ),
      size: (12, 6),
    );
    for (final line in t.lines) {
      expect(line.trimRight().length, lessThanOrEqualTo(12));
    }
  });
}
