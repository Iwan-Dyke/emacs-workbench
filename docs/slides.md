# Slides

Press **`SPC w v`** in either profile, or run `M-x workbench/open-slides`.
The first visit outside Org opens [After hours](../doom/examples/after-hours.org),
a four-slide example with fictional data. Further visits resume the deck.
Opening Slides from a saved Org file starts at the heading containing point.

| Key | Action |
| --- | --- |
| `→`, `l`, `j`, `n`, `RET`, `Page Down` | Next slide |
| `←`, `h`, `k`, `p`, `Page Up` | Previous slide |
| `Home`, `End` | First or last slide |
| `/` | Pick a numbered title with completion |
| `1` to `4` | Follow a numbered choice on a menu slide |
| `F11` | Toggle full screen for the Emacs frame |
| `f` | Hide or show the control strip |
| `v` | Switch between text and automatic display |
| `o` | Choose another saved Org file or image folder |
| `e` | Visit the slide heading or original image |
| `g` | Reload from disk and try to keep the same slide |
| `q` | Return to the workspace that opened Slides |

## Make a deck

Copy the example or save this as `talk.org`. Each top-level heading starts
a slide. The optional `#+title` labels the deck. Keep the opening and
closing text short for the illustrated layout.

```org
#+title: Station survey

* Where do people board?
We counted riders on four Friday nights.

** Notes
Ask the audience to guess the busiest stop.

* Two changes to try
- Run one later departure.
- Time the connection with the last bus.

* Friday boardings by station
| Central | 148 |
| Quays   |  74 |
```

Start each list item with `-` or `+` and a space for numbered points.
For horizontal bars, use a table on its own with up to six label and number
pairs. Use nonnegative numbers with at least one positive value and omit
the column header. Orange marks every row tied for the largest value.

Subheadings are for notes and stay off the slide. The viewer skips
top-level `COMMENT` and `:noexport:` headings.

Press `e` to edit the source. Save it and press `SPC w v` to preview that
slide. If you edit elsewhere, use `g` in Slides. A failed read leaves the
previous deck in place.

## More layouts

These slides also work together as a short deck.

```org
* Pick a question
- [[*Friday totals][How many people boarded?]]
- [[*By station][Which stop changed most?]]
- [[*Check the sum][How did we count them?]]

* Friday totals
- 222 :: last week
- 250 :: this week
- +28 :: change

* By station
| Station | Last week | This week |
|---------+-----------+-----------|
| Central |       148 |       150 |
| Quays   |        74 |       100 |

* Check the sum
#+begin_src emacs-lisp -n
(+ 150 100)
#+end_src
```

- **Menu.** Put one to four links to headings in a list. Press the
  corresponding number to jump. Each target must exactly match one
  visible title. Use `/` to return to the menu.
- **Figures.** Write two or three numeric description items with `::`
  between the number and its caption. Signs, decimals and percentages work.
- **Comparison.** Use a three-column table with a header, a separator and
  up to five rows. Both numeric columns share one scale. Use nonnegative
  values with at least one positive number.
- **Code.** Give a single source block a language and the `-n` switch.
  Keep it to six lines or fewer, indent with spaces and omit other options.
  Slides displays the code without evaluating it. Press `v` for the original
  Org text.

## View an existing presentation

Export one PNG or JPEG per slide to a dedicated directory. Press `o` and
choose the directory. The viewer fits each image to the window and orders
filenames naturally, so `Slide2.PNG` precedes `Slide10.PNG`. It reads the
images directly. PowerPoint and PDF decks need this export step.

## Display

Org slides use a centred 16:9 Canvas in graphical Emacs 32. Each page
fits between 640 × 360 and 3840 × 2160 logical pixels. Slides tries large
type first and a smaller layout if needed. Small splits, dense pages,
unsupported tables or code, missing glyphs and sessions without Canvas
use ordinary text. Use Emacs text scaling in that view.
Image decks use Emacs image support and show filenames in text mode.

The viewer shares one deck and page across the profile’s client frames.
It fits the smallest visible window. For the largest slide, show Slides
in one window, press `F11` and hide the controls with `f`.
Slides opens on demand unless you
add `slides` to the [startup order](profiles.md#startup-order).
See the [Canvas module guide](canvas.md) to build another graphical view.
