# Changelog

## 0.5.0

Changed:

- `key_names` knows the key `begin` (the keypad's 5 without Num Lock, now a
  `KeyCode`).
- Depends on `twk`, `twk_core` and `twk_test` `^0.5.0`.

## 0.4.0

Changed:

- `context_after_await` continues after a `try`/`finally` along the paths that
  completed normally (including separate `break` and `continue` records); the
  mounted-check fix is not offered for an unbraced `if`, loop or `case`
  branch.
- `context_after_await`, `set_state_after_dispose` and `dispose_controllers`
  check `HookState` subclasses in addition to `State`.
- `dispose_controllers` checks a `mixin M on State<X>` that has a `dispose` of
  its own, and the `dispose_field` fix disposes fields reliably.
- `key_names` and `unnamed_control` find positional arguments after named ones;
  `untyped_table` and the `add_row_type` fix catch untyped and `dynamic`
  `Table` instantiations; `missing_key_in_children` and the
  `extract_widget`/`wrap` assists handle edge cases cleanly.

## 0.3.0

- `key_names` reads the `shortcuts:` map of `Shortcuts`.
- `wall_time_in_tests` reports a `Future.timeout` with no `onTimeout`.

## 0.2.0

- Takes twk, twk_core and twk_test at 0.2.0, which have breaking
  changes; nothing of this package changed.

## 0.1.0

The first release.

- A plugin of the analysis server's plugin system, enabled by including
  `package:twk_lints/recommended.yaml`.
- Warnings: `set_state_after_dispose`, `context_after_await`,
  `dispose_controllers`, `key_names`.
- Lints: `missing_key_in_children`, `untyped_table`,
  `prefer_key_bindings`, `unnamed_control`, `wall_time_in_tests`.
- Fixes: a mounted check, a row type, a semantics label, a value key, a
  field disposed, a fake clock elapsed, key bindings for a listener.
- Assists: wrap a widget (in a widget, a builder, a row or a column),
  remove, move and swap widgets, extract a widget, convert between a
  stateless and a stateful widget.
