# Slides

On [Home](home.md), press **`s`** to open the Slides library or resume
your existing session. The library scans only your configured folders
after you open it. Presentations stay closed until you choose one.
Use **`SPC w s`** to open or resume Slides. Press **`SPC w l`** to
[browse PowerPoint, Org, Slidev and PDF together](#slide-library).

**Missing a deck?** Press `u` in the library, then `/` to search all local
Org, Markdown and PDF names. **Missing the design?** Press `g` on a trusted
Slidev project or PowerPoint. If you already have an export, just open the
source with `RET`. You can keep using your normal authoring tools.

Press **`SPC f v`** on a PowerPoint in Dired or in a saved Org or Slidev
Markdown file to present from the slide at point.
In a KNOT reader it previews the [verified saved note](#saved-knot-notes).
Elsewhere, `SPC f v` resumes the last deck or opens an example on first use.

**Try it in a minute.** Press `SPC f v` then `d` for [After hours](../doom/examples/after-hours.org)
or [The 7am feed](../doom/examples/pipeline.md). Step through with `j` and `k`.
Press `e` to inspect the source. Copy the example before editing it, save
and press `SPC f v` again. Both examples use fictional data.

| Org • After hours | Slidev Markdown • The 7am feed |
| --- | --- |
| ![A train crosses a viaduct at night](images/slides-rail.png) | ![An isometric chart above three data layers](images/slides-layers.png) |

| Trend from a table | Code with a line range |
| --- | --- |
| ![Five trials plotted from the source table](images/slides-trend.png) | ![A Python example with lines three and four highlighted](images/slides-code.png) |

These are full HD exports from the same Canvas painter used in Emacs.

## Slide library

1. Press `SPC w l`, then `a`. Choose a local parent folder. Slides includes
   all its subfolders and remembers this choice in the current profile.
   Existing folders pick up the new formats automatically.
2. Press `/` to search or expand folders with `l`. Press `RET` on a deck
   to open it. Use `TAB` to see its slide titles, then `RET` to jump to one.
3. In the preview, use `j/k` to turn pages. The triangle marks the current
   slide. `TAB` focuses that slide in the tree. `q` closes the preview
   and returns to your original row. Press `q` again to leave Slides.

![A Slidev deck expanded beside Org and PowerPoint in the same Doom workspace](images/slides-mixed.png)

### Which files appear?

| Format | How Slides recognises it |
| --- | --- |
| PowerPoint | `.pptx`, `.ppsx`, `.ppt` and `.pps` |
| Org | `slides.org`, `Talk.slides.org` or a slide directive such as `#+slides_art: rail`, `#+slide_layout: cover` or `#+slides: true` |
| Slidev | `slides.md`, `Talk.slidev.md` or `.md` / `.markdown` with slide settings such as `theme`, `colorSchema` or `src`, or peer headings separated by a `---` break |
| PDF | `Talk.slides.pdf`, `slides-export.pdf` and similar presentation names. A matching fresh PDF normally appears under its source. |

Ordinary Org headings and Markdown titles alone are ambiguous. `u` includes
unmarked documents by name for this session, without reading their contents.
Press it again to return to decks. For permanent discovery, an Org file
can use `#+slides: true` near the top. `o` opens a file or image folder directly.
Detection checks the name and, if needed, up to 16 KiB of an Org or Markdown
file. Search itself matches names and paths. The viewer parses a deck only
when you select it. See [Slidev support](#present-slidev-markdown) for rendering limits.

### Keep the original layout

In a graphical frame, `RET` first looks for a matching local export. For
`Talk.md`, `Talk.org`, `Talk.pptx` or `Talk.ppsx`, these names work beside the file.

| Saved layout | Example |
| --- | --- |
| PDF from the original application | `Talk.pdf` or `Talk-export.pdf` |
| PDF for one specific source, even if names clash | `Talk.md.pdf` |
| Folder containing consecutive, numbered PNGs | `Talk-export/1.png`, `Talk-export/2.png` and so on |

The newest candidate must be at least as recent as the source and match
its visible page count. For a PNG folder, every page must be current.
Keep notes, hidden pages and incremental click steps out of exports. Names,
timestamps and counts cannot verify what an image depicts or whether a
dependency changed. Check the exported content before presenting.
When several sources could own the same PDF, use the full filename plus
`.pdf`. For example, `Talk-export.pdf` could belong to either `Talk.md` or
`Talk-export.pptx`. Slides keeps that PDF separate. Use `Talk.md.pdf` to
pair it with the Markdown deck. Ordinary notes with matching names also
count when checking for ambiguity.
An older, incomplete or unreadable export falls back to the local preview.
Press `?` to see why. `o` works for other filenames, imports with extra pages
and standalone PDF or PNG presentations.

PDF support needs Poppler (`pdfinfo` and `pdftoppm`) on the Emacs PATH.
Use `brew install poppler` on macOS or `sudo apt install poppler-utils` on
Ubuntu or WSL where permitted. Numbered PNGs work without Poppler.
Saved layouts are static. Opening them does not run Office or project code.

### Automatic updates

While the library is visible, creating, editing, renaming or deleting files
updates the list. Returning from another workspace checks for changes too.
The library keeps your filters, expanded folders and selection where possible.
Press `r` in the library for an immediate full rescan.

An expanded text preview follows saved changes and tries to keep the same
slide by title. If a sync client leaves an incomplete PowerPoint, the text
reader retries when the file changes again.

A full-width presentation, blank screen or explicitly rendered deck
stays on the version you opened. Press `r` in the viewer when ready to
reload. Reloading Markdown returns to a saved export or the local preview.
It never reruns Slidev. Use `g` to approve another render.
For large text replacements over 2 MiB, reopen the file explicitly.

### Local PowerPoints

Press **`RET`** to read a modern PowerPoint. If there is no matching export,
Workbench builds a local preview without starting Office. It uses the
slide dimensions, solid colours, visible text and supported embedded pictures.
A slide made from one picture can fill the viewer.

Simple text boxes, rectangles and circles can stay in their original
positions. If the drawing is too complex or a label would clip, the viewer
reflows the text. Short rectangular tables keep their rows and columns,
including empty cells. Large or merged tables use the text reader.

**Stored values** identifies data saved inside a PowerPoint chart.
The preview supports a single visible bar or column series of up to six
non-negative values with complete category labels and general number
formatting. It never opens or refreshes the spreadsheet. The saved data can
be out of date. Check the original before relying on it. Unsupported
charts, diagrams and image fills may need a saved export or `g`.

Return and keypad Enter both open the selected file. Opening and failure
messages name the requested deck. If a sync changes a PowerPoint while
the tree is expanded, selecting a slide reopens the file. Workbench checks
the slide number and title, then looks for a unique matching title if the
slide moved. If neither works, it starts at slide one and tells you.
If the file moved or became unavailable, check the local copy and press
`r` in the library to rescan. An earlier preview can be resumed separately.

For the **full layout and thumbnails** of a deck you trust, press **`g`**
on its name, on a slide in the tree or in the viewer. Confirm the file
before LibreOffice opens it. Click a **title or thumbnail** to jump to
a slide. Use `?` to check the display mode and any limitations.

| Browse the expanded deck | Click a thumbnail to preview that slide |
| --- | --- |
| ![Three numbered slide thumbnails and titles in an expanded PowerPoint folder](images/slides-library.png) | ![The selected chart thumbnail and its full slide side by side in Emacs](images/slides-powerpoint.png) |

The tree shows folders containing presentations. With one source it starts
at that folder's contents. Several folders can stay open. Expanding a deck
loads that file locally and folds the previous deck. Reopening the same
unchanged deck resumes the last page. `Home` goes to the start.

At 106 columns or wider, Workbench opens a preview on the right when the
window can split. In graphical mode, it narrows the tree to leave at least
640 pixels for the slide. If the tree would have fewer than 28 columns,
`RET` uses the full window. In smaller windows, press `TAB` on a deck to browse its
slides in place, then `RET` on a slide to use the full window.
During a presentation, `f` hides the tree and controls. `q` restores the
library. These actions only close the preview split created by Slides.

**Press `T` in the tree or its preview to switch between thumbnails and
compact titles.** The cursor and slide stay put. The images fit the pane
and keep the slide's proportions. Use `i` on a row to see a long title.
Terminals, very narrow panes and text-only decks keep the numbered titles.
To start with compact rows, set `(setq workbench-slide-library-thumbnails nil)`
in `doom/profiles/local.el`. The large preview still works.

For a direct list of matches, press `/` and type part of a name or path.
For example, `planning evening` matches `Delivery/Planning/Evening service.pptx`.
Words match literally, in any order and without regard to case. Typing
filters the in-memory index. **`RET` opens a single matching deck** or
leaves multiple results for you to choose from. Press `TAB` in the search
prompt to keep just the list, or `C-g` to cancel. With unmarked files
visible (`u`) or an incomplete scan, search only filters the list. Select
a file and press `RET` to open it. Press `c` to reveal it in its folder.
Keep synced files locally available for offline use.

| Library key | Action |
| --- | --- |
| `/`, `f`, `c` | Search, narrow to a folder and its subfolders, clear both filters |
| `j`, `k`, `[`, `]` | Move by row or page. Search covers every page |
| `l` or right, `h` or left | Expand or enter a branch, fold or move to its parent |
| `TAB`, `RET` | Toggle the branch in place, open the selected folder, deck or slide |
| `g` | Request full layout for the selected Slidev or PowerPoint deck |
| `u` | Toggle unmarked Org, Markdown and PDF files |
| `T` | Show or hide thumbnails for this library session |
| `t`, `o` | Switch between the tree and all files, open any supported deck directly |
| `s`, `i`, `r` | Sort files by date, name or folder. Inspect a row. Rescan |
| `R`, `c` | Temporarily rescan one configured source, then clear filters and return to all sources |
| `a`, `D` | Remember or forget a folder. The files stay in place |
| `+`, `-`, `0`, `C-c v` | Zoom in, zoom out, reset text size, toggle the Canvas header |
| `?`, `q` | Show shortcuts, dismiss help, close the preview or leave the library |

### Viewing options

| Viewer label | What you see |
| --- | --- |
| **PPT preview** | A local rendering of supported text, shapes, charts, tables and images. No Office process runs. |
| **PPT text** | Extracted words in slide order. Press `?` for the reason or `v` to leave a manual text view. |
| **PPT** | A static page from an approved LibreOffice conversion. The same PDF supplies thumbnails. |
| **Markdown preview** or **Simplified** | Workbench reads public content locally. `?` explains omitted elements. |
| **PDF layout** or **PNG layout** | Pages from a saved export. PDFs also supply tree thumbnails. |
| **Slidev layout** | The approved project rendered the pages using its own theme. |
| **Export skipped** | The preview is still usable. Check `?` for the reason. |

Declining conversion keeps the local preview of a modern deck. Approval
covers one conversion of that file revision. Pressing `g` again can reuse
the open, unchanged result. Use `r` to reload the file and request a new
conversion. A changed file never inherits earlier approval.

The scanner and text reader use Python 3.8+ and its standard library.
For a static preview with the original graphics, install **LibreOffice**
and **Poppler** where permitted. On a Mac with Homebrew, the optional
commands are `brew install --cask libreoffice` and `brew install poppler`.
Workbench checks the usual Mac application folders for LibreOffice and
looks for `soffice` or `libreoffice`, `pdfinfo` and `pdftoppm` on the
daemon's PATH. Restart that profile after changing its environment.

Thumbnails use the same local PDF as the large preview. Once the PDF
is ready, Workbench fills visible rows in batches of up to eight as you
scroll. You can select a title while its image loads. If thumbnail rendering
fails, keep browsing by title or fold and reopen the deck to retry.

- For `.pptx` and `.ppsx` the reader skips hidden slides, hidden shapes,
  speaker notes and comments. It reads up to four simple embedded PNGs or
  JPEGs per slide. It skips cropped, masked, grouped, linked, off-slide or
  potentially covered images. It does no OCR. **`!`** flags a skipped picture,
  chart, diagram or image fill. Use `i` in the tree or `?` in the viewer to
  see the reason. Use `g` for Office graphics, slide masters and complex
  object placement.
- Older `.ppt` and `.pps` files require the graphics tools. Use graphical
  Emacs with PNG support. Slides are static. Fonts, diagrams and spacing
  can differ from Microsoft PowerPoint. Check the deck before presenting.
- Previews are read-only. Use `r` to refresh trusted graphics after saving changes in PowerPoint.
  Press `q` to cancel a pending import. If you need a precise reproduction,
  open a folder of exported PNGs with `o`.

### Folders, privacy and limits

`a` saves folder paths in
`$XDG_STATE_HOME/emacs-workbench/<profile>/slide-folders.json`, with
`~/.local/state` as the default state directory. The index stays in memory.
To configure additional roots in `doom/profiles/local.el`, use a profile
guard. Remove those roots in the same file. `D` only forgets interactive
additions.

```elisp
(when (equal workbench/profile "work")
  (setq workbench-slide-library-roots '("~/Documents/Delivery/" "~/Talks/")))
```

The library watches up to 128 directories, including empty ones, and
checks the full folder tree every 30 seconds while visible. This catches
changes on synced drives and systems without file notifications. Closing
the workspace releases the watches, timer and pending scan.

Some sync clients download files when their headers are read. To rely on
filenames alone, set `(setq workbench-slide-library-probe-text nil)` in
`doom/profiles/local.el`. Text filenames ending in `slides`, `slidev`,
`deck` or `presentation` as a separate word before the extension still work.
To use manual refresh only, set `(setq workbench-slide-library-refresh-seconds nil)`.
No text from the probes goes into the index or the saved folder list.

Scans skip hidden entries, Office lock files, nested symbolic links and
common build and dependency directories. Overlapping roots share results.
The library reports inaccessible locations and stops at the first 20,000
matches in filesystem traversal order. Sorting and filtering that result
can still miss a newer file. The warning stays visible. Use `R` to rescan
one configured source, or add a smaller branch with `a`. `c` restores the
full scope. The PowerPoint reader limits input
to 512 MiB and 1,500 slides, with separate XML and process output limits.
The local picture preview allows up to 128 distinct images and 64 MiB per
deck. Each image is limited to 12 MiB, 8,192 pixels per edge and 16,777,216
pixels overall. Repeated pictures share one private file. The local drawing
limit is 64 simple shapes on one slide and 2 MiB of drawing descriptions
per deck. Chart XML has a separate 192 KiB per chart and 2 MiB per deck
budget. The library scan never extracts media.

LibreOffice runs with your account's [file and network permissions](../design_decisions/0085-require-trust-before-office-conversion.md). The
temporary profile keeps conversions separate from ordinary Office sessions
and disables macros. It provides no process isolation. Detected active
content or external media in modern files still prevent conversion even
after approval. To avoid both Office and embedded picture decoding, set
`(setq workbench-slides-powerpoint-graphics nil)` in your profile before
opening the file. `v` changes the view of an already opened deck.
No cloud account or upload is required. A converted deck keeps a private
temporary PDF and up to six page images for quick navigation.
The tree separately keeps up to 48 small thumbnails in memory. Folding
the deck releases them. Temporary thumbnail files are removed after each
batch. Searching folders never requests previews of unopened decks.
`q` leaves the deck available to resume. Replacing the deck, killing
`*Workbench Slides*` or a normal daemon exit releases these files.

PowerPoint checks the file identifier, size, modification and status change
times and graphics preference before publishing a conversion or resuming it.
These are metadata checks. Filesystems with coarse timestamps may miss an
in-place edit. Use `r` to reload after changing a file. If a conversion
became stale, dismiss the warning to recover the previous good presentation.

## Saved KNOT notes

From the current KNOT reader press `C-c C-p` or `SPC f v`. Check the short
revision and public slide count, then confirm. The note must be a clean,
current Org or Markdown revision in the active, verified dataset. Wait
for an outstanding save or refresh. Resolve conflicts or a stale snapshot
before retrying. Historical notes and unsaved drafts never fall through
to an unrelated presentation.

The normal public slide rules apply. Fileless notes cannot resolve image
paths. Preview uses a separate transient buffer and leaves the Slides
workspace alone. `q` or `e` returns to the reader. `E` requires a separate
confirmation to export to a new local directory. Workbench rechecks the
revision before publishing the folder. A preview ends with its reader.

## Present

| Key | Action |
| --- | --- |
| `j`, `l`, `→`, `n`, `RET`, `Page Down` | Next slide |
| `k`, `h`, `←`, `p`, `Page Up` | Previous slide |
| `Home`, `End` | First or last slide |
| `/` | Jump by title or slide number |
| `1` to `4` | Follow a numbered choice on an Org menu |
| `TAB` | Focus the current slide in the tree. A full-width viewer returns to the library |
| `T` | Toggle thumbnails when the tree is beside the preview |
| `F11`, `f` | Toggle frame fullscreen, hide the tree and toggle the viewer's controls |
| `b` | Blank the slide. Move with `j` or `k` and press `b` to resume |
| `?` | Show the shortcuts and current rendering size |
| `v` or `C-c v` | Switch between public source text and automatic display |
| `L`, `o`, `d` | Browse the slide library, open a file or image folder, choose an example |
| `e`, `r` | Visit the source, or reload the saved deck at the same slide |
| `g` | Full layout for a trusted PowerPoint or Slidev project |
| `E` | Export the loaded Canvas deck to a new full HD or 4K PNG folder |
| `q` | Dismiss the guide or blank screen, then return to the library or previous workspace |

For a projector, use `F11` then `f`. All copies of the viewer in a profile
share the current page. `b` hides the adjacent library in the current frame
and blanks the viewer buffer. Other windows, messages, prompts and the source editor remain
visible on a shared screen. Leave screen sharing before editing private notes.

You can also use `M-x workbench/open-slides`. With a prefix argument it asks
for a file or folder. A failed read leaves the previous deck available.
If you use a [custom startup order](profiles.md#startup-order), include
`slide-library` for the browser or `slides` for the viewer.

## Write an Org deck

Each visible top-level heading starts a slide. Use `#+title` for the running
label. Nested headings stay off screen, as do top-level `COMMENT` and
`:noexport:` headings. Slides reads the saved file without visiting it or
evaluating links, Babel code or file-local variables.

```org
#+title: Station survey
#+slides_art: rail

* A later train
Can station staff catch the last service?

** Notes
Ask the audience when they think the shift finishes.

* Eight minutes too late
#+slide_layout: timeline
- 23:00 :: The hospital shift ends.
- 23:10 :: The last train leaves.
- 23:18 :: Staff reach the station on foot.

* Friday boardings
#+slide_layout: trend
| Week | Riders |
|------+--------|
| One  |    148 |
| Two  |    171 |
| Three |   162 |

* Run the pilot
#+slide_layout: center
Count riders for four Fridays.
```

A short opening or closing paragraph uses the available width by default.
Choose `rail`, `layers` or `lake` in `#+slides_art` for an illustration.
`#+slide_art` within a heading changes just that illustration.
`#+slide_layout: cover` forces a cover on an interior slide.
Use `#+slide_background: #fef4df` within a slide for a solid colour.
Literal Reveal background colours work too. Put `[[file:chart.png]]`
on a separate paragraph line beside your words to include a local picture.

### Let the content choose the layout

- Begin each point with `- ` or `+ `. Paragraphs and lists share the available height.
- Put positive or zero values in a two-column table, with at least one
  positive value. Up to six rows become horizontal bars. All maxima are
  orange. A header with a rule is optional.
- To show a trend, set `#+slide_layout: trend`. Two to eight points are
  equally spaced in source order with a zero baseline. Label irregular
  time intervals explicitly or use bars.
- A three-column table with a header and rule compares two series on a
  common scale, with up to five rows. An unsupported table stays in text.
- Set `#+slide_layout: timeline` for two to four `- Label :: Description`
  items. The spacing shows order only. For headline figures, omit the
  layout and use two or three numeric labels, optionally signed or percentages.
- For side-by-side notes, use `#+slide_layout: two-cols`. Put `::right::`
  on its own line followed by the second heading as plain text, then its list.
- For a full-image slide, use a single `[[file:images/plot.png]]` link.
  The heading identifies the slide in the jump list. Press `e` to visit
  the heading. Only relative PNG or JPEG files inside the deck folder work.
- For a code slide, put one named language and `-n` on the source block.
  Keep to six lines, use spaces for indentation and omit other options.
  Set `#+slide_focus: 1,3-4` to highlight selected lines.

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
#+slide_focus: 2
#+begin_src emacs-lisp -n
(let ((counts '(150 100)))
  (apply #'+ counts))
#+end_src
```

On a menu slide use one to four links to unique visible headings.
Press the corresponding number to jump, then `/` to return to the menu.

## Present Slidev Markdown

Press **`RET`** on `slides.md`. You can read and present it without first
exporting PNGs. With no [matching export](#keep-the-original-layout),
Workbench previews a static subset of [Slidev syntax](https://sli.dev/guide/syntax).
This preview never starts a browser, installs packages, fetches assets or runs Vue.
The [technical example](../doom/examples/pipeline.md) works in both viewers.

```markdown
---
theme: default
title: Delivery lab
workbenchArt: layers
---

# The 7am feed

Can we publish before the morning shift?

<!-- Speaker notes stay off screen. -->

---
workbenchLayout: trend
---

# Runtime across three trials

| Trial | Minutes |
| --- | ---: |
| A | 48 |
| B | 26 |
| C | 12 |

---

# Check the result

- Compare totals.
- Publish the report.
```

- Leave a blank line after a plain `---` divider. For slide options,
  put simple `key: value` pairs immediately after it, then a closing `---`.
  Leading YAML fences are also supported. The first heading is the
  displayed title. An initial `title` option labels the deck.
- Static layouts include `cover`, `intro`, `section`, `center`, `statement`,
  `end`, `default`, `fact`, `quote` and `two-cols`. For `two-cols` use a
  heading on each side of `::right::`. Use `workbenchLayout` for `timeline`
  and `trend`. `workbenchArt` selects the same illustrations as Org.
- Paragraphs, lists, headings, link labels, bold text, numeric tables and
  fenced code beside prose work directly. Short text tables with a header
  rule keep up to four columns and six rows, including the header. A
  static line range such as `{3-4}` after the language highlights code.
  Simple reveal lists such as `<v-clicks>` display their public items at once.
- Literal solid backgrounds and `colorSchema: light` or `dark` can change
  the preview per page. Workbench can also read opaque colours from a
  simple rule such as `.slidev-layout { background: #182447; color: #fff4d4 }`
  at the start of a trailing style block. It keeps a short caption above
  the heading and separates labelled figures in simple block markup.
  Other styling, components and scripts are skipped. Use a saved export
  or a trusted render to see the full design.
- Put `![Chart](./chart.png)` on its own for a full picture, or add text
  on the same slide. The viewer also recognises literal `<img src="…">`,
  `image` and `background` fields, including `image-left` and `image-right`.
  Up to four local PNG or JPEG images can share a page. A relative path
  starts beside the deck. `/chart.png` resolves to `public/chart.png` there.
  Images outside the deck folder and remote resources are skipped.
- HTML comments outside code are omitted. `hide: true`, `disabled: true` and `export: false`
  skip a slide. Code fences keep literal comments and dividers as source.
  Use simple metadata and check the public text with `v` before presenting.
  The reader is not a general YAML, Markdown or Slidev runtime.

**If a row has `!` or the viewer says Simplified**, press `i` on the row or
`?` in the viewer for the reason. Missing images, web components, diagrams
and imports can leave a partial slide. The surrounding slides remain
available. Ambiguous visibility settings, unclosed notes and unfinished
code fences still stop the read. Fileless KNOT previews cannot load pictures
from disk and reject unsupported content.

### Render a trusted Slidev project

For custom themes, diagrams, imports and components, press **`g`** in
the tree or preview. Confirm the path to use [Slidev's own exporter](https://sli.dev/guide/exporting).
If complex metadata prevents a local preview, use `g` directly on the file
in the tree. When imports change the page count, the viewer uses slide
numbers instead of guessing which source heading belongs to a page.

**Only confirm projects you trust.** Slidev runs project code, including
dependencies, with your account's file and network access. A private
output folder provides no process isolation. Approval covers this saved
revision and this render only. Scanning, opening a file and switching
slides never grant approval. KNOT note previews cannot run the exporter.

Workbench needs Node on the daemon's PATH, an installed Slidev CLI, the
project's theme and a browser supported by Playwright. It looks for
`node_modules/.bin/slidev` up to the repository or package root, then
`slidev` on PATH. It uses the project's existing setup and never calls
`npx` or installs missing packages. The tested project used
`@slidev/cli` 53.5.2, `@slidev/theme-default` and `playwright-chromium`.
The renderer prefers PDF and uses numbered PNGs without Poppler.
The temporary render is released when the deck is replaced or closed.
If Emacs's temporary path is too long for Chromium's socket on Mac or
Linux, the confirmed browser export uses an owner-only directory in
`/tmp` when its sticky bit is set. Ordinary previews stay in Emacs's
configured temporary directory.

**If a trusted export stalls**, check for remote assets. Even Slidev's
default tab icon can hold up a print on a restricted connection. For a
deck you maintain, `favicon: "data:,"` in its opening front matter
disables that fetch. Use local pictures and fonts too. If excluded slides
leave gaps in the PNG numbers, use PDF. Workbench rejects incomplete
number sequences to avoid presenting the wrong slide.

To keep a reusable export, run one of these commands in a trusted,
already installed project. The next ordinary open can use it directly.

```sh
./node_modules/.bin/slidev export slides.md --format pdf --output slides-export.pdf
./node_modules/.bin/slidev export slides.md --format png --scale 2 --output slides-export
```

Press `o` and select `slides-export/` to open the pictures on their own.
Images preserve the exported appearance as static pages. Use the actual
Slidev runtime for interactive components or motion. A folder of PNGs
or JPEGs also works for PowerPoint, Keynote and PDF exports. Names are
sorted naturally so `Slide2.png` comes before `Slide10.png`.

## Resolution, export and fallback

Graphical Emacs 32 normally uses a 16:9 page. The local PowerPoint preview
also fits source proportions from square through 2:1, including 4:3.
Canvas needs a page at least 640 pixels wide, and the backing store stays
within 3840 × 2160. Outline glyphs and paths are rasterised at
the backing resolution. The smallest visible window and the safest
display density across those windows determine the shared size. On a
compatible high-density frame up to 1920 × 1080, the backing store can
be twice as wide and tall. Cocoa and Mac frames retain the
[one-to-one safeguard](../design_decisions/0075-separate-jira-zoom-from-display-density.md)
to prevent clipping after a refresh.

Use `E` to choose 1920 × 1080 or 3840 × 2160 independently of the window.
Give it a **new local folder**. The optional exporter uses Python 3 and
its standard library locally. It renders the loaded public pages from
scratch and publishes the numbered PNGs together. Press `r` first if
the saved deck changed. Workbench stops at a text-only, simplified or
picture page and identifies it by number. It never publishes a partial
deck. For image decks or mixed decks, keep the originals or use the
upstream exporter. Org, Markdown and image folders work without Python.

Small splits, terminals, very dense content and missing glyphs use native
Emacs text. Graphical PowerPoint and Slidev previews keep their page
colours and scale the text when a glyph needs a system font. Scroll long
pages, try a larger window or use `v` to inspect the extracted text.
Without zlib or JSON
support, Canvas uses the bundled bitmap fonts. Image folders use Emacs's
native PNG and JPEG display and show filenames in text mode.

## Update and rollback

On an existing Workbench installation, switch to the checkout containing
these changes. Save any work and restart only the affected profile with
`workbench restart personal` or `workbench restart work`. No Doom package
change is needed. Verify `SPC w l`, `a`, `TAB`, `RET` and `q` with a trusted file.
Use `t` for the previous all-files layout. To roll back the tree entirely,
restore the previous checkout and restart that profile. Deck files and the
profile's folder settings are unchanged.

See [Canvas](canvas.md) for the drawing API and [the rendering decision](../design_decisions/0079-render-slide-outlines-at-display-size.md)
for the performance and compatibility tradeoffs.
