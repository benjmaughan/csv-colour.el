# csv-colour

Subtle per-column colouring for CSV, TSV and other delimited text files in Emacs.

Each column gets its own faint tint, blended from your theme's background, so you can follow a column down the page at a glance without the buffer turning into a rainbow. It works on light and dark themes and updates when you switch theme.

## Features

- **Subtle column tints** that cycle through a configurable palette.
- **Quote-aware parsing**: `"a, b"` is a single field and `""` is an escaped quote.
- **Automatic separator detection** (`,` `;` TAB `|`), with `.tsv` files treated as tab-separated. You can override it per buffer.
- **Optional visual alignment** of columns. This uses display properties only, so the file's contents are never changed.
- **Header-line display** of the current column number and its header name, e.g. `col 3/4  price`.
- **Bold header row** (optional).
- **Field navigation** commands.
- **Theme-aware**: colours are recalculated whenever a theme is enabled or disabled.

## Requirements

Emacs 27.1 or later. No external packages are needed.

## Installation

Put `csv-colour.el` somewhere on your `load-path`, then add to your init file:

```elisp
(require 'csv-colour)
(add-to-list 'auto-mode-alist '("\\.[ct]sv\\'" . csv-colour-mode))
```

Or, without changing `load-path`:

```elisp
(load-file "~/path/to/csv-colour.el")
(add-to-list 'auto-mode-alist '("\\.[ct]sv\\'" . csv-colour-mode))
```

With `use-package`:

```elisp
(use-package csv-colour
  :load-path "~/path/to/"
  :mode ("\\.[ct]sv\\'" . csv-colour-mode))
```

## Usage

There are two ways to use it.

### Major mode

`csv-colour-mode` is a standalone major mode for delimited files. Open a file and run `M-x csv-colour-mode`, or use the `auto-mode-alist` entry above to enable it automatically.

### Minor mode

If you prefer to keep another mode such as `csv-mode`, enable the minor mode on top of it:

```elisp
(add-hook 'csv-mode-hook #'csv-colour-columns-mode)
```

You can also toggle it in any buffer with `M-x csv-colour-columns-mode`.

## Key bindings

These are active in both the major and minor modes.

| Key         | Command                     | Description                              |
|-------------|-----------------------------|------------------------------------------|
| `C-c C-f`   | `csv-colour-forward-field`  | Move to the start of the next field      |
| `C-c C-b`   | `csv-colour-backward-field` | Move to the start of the previous field  |
| `C-c C-a`   | `csv-colour-toggle-align`   | Toggle visual column alignment           |
| `C-c C-s`   | `csv-colour-set-separator`  | Set the separator character              |
| `C-c C-r`   | `csv-colour-refresh`        | Recompute colours and column widths      |

## Customisation

Use `M-x customize-group RET csv-colour RET`, or set the variables directly.

| Variable                           | Default       | Description                                                                 |
|------------------------------------|---------------|-----------------------------------------------------------------------------|
| `csv-colour-style`                 | `background`  | `background`, `foreground` or `both`                                        |
| `csv-colour-background-strength`   | `0.10`        | How strongly colours blend into the background (0.0 to 1.0). 0.06 to 0.14 stays subtle |
| `csv-colour-foreground-strength`   | `0.45`        | How strongly colours blend into the text colour (used for `foreground`/`both`) |
| `csv-colour-palette-size`          | `6`           | Number of distinct colours before the pattern repeats                       |
| `csv-colour-palette`               | `nil`         | List of your own colours (names or hex) instead of automatic hues           |
| `csv-colour-header-bold`           | `t`           | Show the first line in bold                                                 |
| `csv-colour-header-info`           | `t`           | Show the current column and its name in the header line                     |
| `csv-colour-align`                 | `nil`         | Visually align columns (also toggled with `C-c C-a`)                        |
| `csv-colour-align-padding`         | `2`           | Spaces between columns when aligning                                        |
| `csv-colour-align-max-width`       | `60`          | Columns are never padded wider than this                                    |
| `csv-colour-align-sample-rows`     | `2000`        | Rows scanned from the top to measure column widths                          |

Two faces can also be customised: `csv-colour-separator` (the delimiter characters, inherits `shadow`) and `csv-colour-header` (added to the first line).

### Examples

A bolder foreground tint instead of a background one:

```elisp
(setq csv-colour-style 'foreground
      csv-colour-foreground-strength 0.6)
```

A custom palette, with alignment on by default:

```elisp
(setq csv-colour-palette '("#4e79a7" "#f28e2b" "#59a14f" "#b07aa1")
      csv-colour-align t)
```

After changing a setting in a buffer that is already open, press `C-c C-r` to apply it.

## Limitations

- **Multi-line quoted fields**: continuation lines inside a quoted field that spans several lines are not coloured.
- **Alignment** is based on the first `csv-colour-align-sample-rows` rows. After large edits, press `C-c C-r` to remeasure. Fields longer than their column's measured width push the rest of that row out of alignment.
- **Terminals** with limited colour support may not display very subtle tints accurately. Raise `csv-colour-background-strength` or switch to `foreground` style if the stripes are invisible.
- **Very wide lines** are parsed field by field in Emacs Lisp, so extremely long lines can be slow to fontify.

## Troubleshooting

- **No colours appear**: check that font-lock is on (`M-x font-lock-mode`) and that `csv-colour-mode` or `csv-colour-columns-mode` is active in the buffer.
- **Wrong separator detected**: use `C-c C-s` and type the character (press `C-q TAB` for a tab).
- **Tints look wrong after a theme change**: press `C-c C-r`.

## Licence

Released under the GNU General Public Licence, version 3 or later, like Emacs itself, unless you choose otherwise.
