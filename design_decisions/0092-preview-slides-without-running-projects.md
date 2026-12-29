# 0092. Preview slides without running Office or project code

Date 2026-12-29 · Proposed · Extends [0085](0085-require-trust-before-office-conversion.md) and [0090](0090-refresh-the-local-slide-library.md)

## Context

Text alone can turn a PowerPoint chart into a heading with no evidence.
An unsupported Slidev component used to stop the entire presentation.
Opening a search result must remain a local read, including on machines
without a browser, Office or a JavaScript toolchain.

## Decision

Allow the local preview of modern PowerPoints to include bounded,
embedded PNGs and JPEGs from visible pictures. Do not extract a crop or
an obscured image as its complete original. Keep generated filenames
and private files under the existing per-open owner. Use Emacs's native
image decoders. Share the stage and caption layout with local Slidev
pictures. Directory scans never extract artwork.

Keep the [Office trust boundary](0085-require-trust-before-office-conversion.md)
for conversion, legacy binaries and thumbnails. `g` requests full layout
from the tree or the viewer. Approval covers one revision and one
conversion. An unchanged open result can be reused. The profile opt-out
also disables embedded PowerPoint pictures.

Read static Slidev content locally. Omit unsupported parts with a visible
explanation. Reject uncertain visibility or malformed note boundaries.
Never start Node, follow imports or download a resource. Fileless note
previews stay strict. Refuse incomplete native exports before writing.

## Consequences

The preview can reflow content. A native Office chart or a custom Vue
component needs its original renderer for fidelity. Workbench supports
opening a pre-rendered PNG directory for this purpose. The local preview
uses the system's image libraries. The optional Office process retains the
user's permissions. The text-only setting remains available for untrusted
PowerPoints.
