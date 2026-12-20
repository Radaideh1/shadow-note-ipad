# Shadow Note for iPad — the plan

The goal: a real iPad app that is **yours** — notes kept as open files on the iPad, a copy on your own
server, no account with any company, and the best pen experience the iPad can give.

Built with Apple's own tools: **Swift + SwiftUI**, **PencilKit** for ink (the engine behind Apple Notes),
**PDFKit** for PDFs. It speaks the same data format and sync protocol as the web version, so the iPad app,
the web app and (later) the Windows app all share one library through your server.

Legend: ☐ to do · ◐ in progress · ☑ done

---

## Phase 0 — Foundation
| | Task | Notes |
|---|---|---|
| ☑ | 0.1 Repository layout, plan, data contract | `docs/FORMAT.md` is the contract every version follows |
| ☑ | 0.2 `ShadowCore` package: records, strokes, lossless JSON | Unknown fields are kept, so nothing the web app writes is ever lost |
| ☑ | 0.3 File storage on the iPad | `Files › On My iPad › Shadow Note`, atomic writes |
| ☑ | 0.4 App shell that opens and lists the library | |
| ☑ | 0.5 GitHub builds the app on a Mac and runs the tests on every push | Produces `ShadowNote.ipa` |
| ☐ | 0.6 Install on the iPad with AltStore (free) | One-time setup on your Windows PC |

## Phase 1 — Library and sync
| | Task |
|---|---|
| ☑ | 1.1 Sidebar: bags → book groups → books → sections → pages, with colours |
| ☑ | 1.2 Create, rename, move, reorder, delete (with Recycle bin) |
| ☑ | 1.3 Sync client: same WebSocket protocol as the PC server, pairing code, works offline |
| ◐ | 1.4 First import: pull every page and file from the server, then check counts match (counts are in Settings; to check on the iPad) |
| ☑ | 1.5 Settings: server address, pairing code, what is stored (themes come with the page canvas in Phase 2) |

## Look and feel (done)
| | Task |
|---|---|
| ☑ | Same layout as the web app: Bags pane, book pane (sections and pages), top bar with Home / Insert / Draw / View, ribbon, night theme and gold accent |
| ☑ | View tab: rule lines and colour, margin, page colour, A4 guides, portrait or landscape, zoom, fit, reading mode |
| ☑ | Insert a picture from Photos; opens the last book and page |

## Phase 2 — Writing
| | Task |
|---|---|
| ☑ | 2.1 Page canvas: fixed board of 6 × 3 A4 pages, smooth zoom and scroll (zoom kept per page) |
| ☑ | 2.2 PencilKit ink ↔ Shadow Note strokes (both directions; untouched strokes kept exactly) |
| ◐ | 2.3 Pens and highlighters (done: the web app's 4 pens and 2 highlighters; to do: one even highlighter layer, choosing colours and widths) |
| ◐ | 2.4 Erasers and lasso (done: stroke eraser, lasso, Pencil double-tap; to do: point eraser, erase all, scribble to erase) |
| ☑ | 2.5 Rule lines, grid, dots, page colour, A4 guides (1 4 7 / 2 5 8 / 3 6 9) |
| ☐ | 2.6 Hold the pen for the tool wheel; shapes; ruler |
| ◐ | 2.7 Undo / redo (done); palm rejection (PencilKit's own; to check on the iPad) |

## Phase 3 — Everything else on a page
| | Task |
|---|---|
| ☑ | 3.1 Text boxes: tap to type (Arabic and English), Home tab like the web app: font, size, bold, italic, underline, strike, colour, highlight, bullets, numbers, indent, headings, code, quote, to-dos, Auto / RTL / LTR, clear, copy a line's link |
| ◐ | 3.2 Pictures: insert, move, resize, rotate, lock (shown; editing to do) |
| ☐ | 3.3 Templates: maths, K-maps, logic, all the ESP and IoT parts, your own |
| ◐ | 3.4 PDF pages (PDFKit) with ink on top, page jump (shown sharp with ink; page jump to do) |

## Phase 4 — Output and comfort
| | Task |
|---|---|
| ☐ | 4.1 Print and Save PDF (only A4 pages with writing, column by column) |
| ☐ | 4.2 Reading mode, two pages side by side (iPad multitasking) |
| ☐ | 4.3 Search titles and typed text |

## Phase 5 — Safety of your data
| | Task |
|---|---|
| ☐ | 5.1 Full backup to a single file in Files, and restore |
| ☐ | 5.2 Integrity check on start; a broken file never stops the app |
| ☐ | 5.3 Move from the web app: compare every page with the server before switching |

## Later
- **Windows app** — C# with WinUI 3 and Windows Ink, same format and server.
- **Your own server** — a small home server that keeps everything.

---

## How each step is checked
- `ShadowCore` has tests that run on GitHub's Mac on every push, including a sync test against the real PC server.
- A simulator test opens the app on an iPad simulator, opens a page, writes a stroke, waits for the save and undoes it.
- The app is built for the iPad on every push; the `.ipa` is attached to the run.
- Pen feel and anything visual is checked by you on the iPad.

## Pen tools (done)
- ☑ Own pen list: add, edit (colour, thickness, pen/highlighter), reorder, delete; first 6 in the wheel
- ☑ Tool wheel: hold the pen still ~0.45 s → 6 pens + eraser + lasso
- ☑ Short ruler (520 pt): one finger moves, two turn; lines starting at its edge snap straight
- ☑ Shapes: line, arrow, rectangle, circle; hold still at the end of a line to straighten
- ☑ Eraser options: whole stroke / part, erase whole page (undoable), scribble-to-erase switch

## PDF (done)
- ☑ Import from Files / Open in / Share, as a new page or into this page (web format: x 40, y 110, w 794)
- ☑ Background rendering, most wanted page first; memory + disk (Caches) cache: going back to a page is instant
- ☑ Only pages near the screen hold pictures; very zoomed in: visible part redrawn at full sharpness
- ☑ Page pill (n / total): go to page, first/last, pages panel with thumbnails
- ☑ Export / print: A4 pages with writing in 1 4 7 order, or all PDF pages; vector PDF, lines and ink
- ☑ Tests: core (sizes, rotation, cache order/cancel/disk, export cells, colours) and simulator
  (page 2 → 10 → back to 2 from memory, main-thread stall < 1.5 s after each jump, export of 40 pages)
- ☐ Next: split screen (two pages side by side, iPad multi-window)

## Look (done)
- ☑ Settings → Appearance: Light, Dark, Black & grey (OneNote-like) + accent colour (8 + custom)
- ☑ Pages without a colour, paper ink and text follow the look
- ☑ OneNote-style panes: -><- shows sections & pages, < opens bags | books | sections & pages;
  they open over the page when there isn't room beside it
- ☑ User's white icons tinted by item colour (bag > book > group > section), pen/highlighter pictures
  in the ribbon and tool wheel; SHADOW NOTE cover as app icon and in the bags column
- ☑ + Section / + Page / + PDF at the bottom of the sections column
- ☐ Next: split screen (two pages side by side, iPad multi-window)

## Page and tools polish (done)
- ☑ Page title + date at the top of the page like the web (tap to type; Scribble works)
- ☑ Highlighter: one even layer under the writing (no darker overlaps), lighter; export matches
- ☑ Rule lines / Page colour windows like the web, "Always create pages like this"
- ☑ Undo/redo fixed on the left of the ribbon; undo keeps 200 steps per page
- ☑ Hold a pen and drag it to reorder; ruler turning handle; sync cloud shows its status

## Split screen (done)
- ☑ View › Split view: the next page (or the one before, or one you pick) opens on the right, like the web
- ☑ Page menu › Open on the right; drag the bar between them (each side at least 280 pt); swap; close
- ☑ The ribbon works on the side touched last (accent line on top of it)

## Templates (done)
- ☑ The web's 82 templates (scripts/make-templates.js runs the web code → App/Resources/templates.json)
- ☑ Native SVG drawing (ShadowCore `SVGImage`): sharp at any zoom, vector in exports; light pages turn
  them dark with the web's colours (invert + hue 180°), boards with real colours (`keep`) stay as they are
- ☑ Insert › Templates (and Draw, like the web): search, categories, tap to place in the middle of the screen
- ☑ Press and hold to choose several, Remove → Removed (restore; your own can be deleted for good);
  kept in the `tpl-lib` doc like the web, so it syncs both ways
- ☑ My templates: "New from the page", draw a box around writing, name it
- ☑ Tap a picture or template (finger, or the pen with the lasso): move, resize from a corner, turn with the
  handle or two fingers, turn 90°, straighten, lock, delete — all with Undo
- ☑ Tests: renderer (every web template, paths, arcs, text, nested templates), library doc, picture geometry;
  simulator test of the whole flow; CI warms the simulator and retries once if its test runner can't start
- ☐ Next: text and image editing (step 4)

## Speed on well-used pages (in progress)
- ◐ Rule lines and A4 guides drawn in tiles (only where you look, sharper as you zoom): no more redrawing the
  whole dashed board on every zoom/scroll frame; the "A4 · n" numbers no longer jump or fade after a zoom
- ◐ Less work after each stroke (the page's stroke list is read once; highlight check without building strings)
- ◐ Test: "Busy page" (4 sheets, ~2000 strokes) — zoom, scroll, write; stall meter in test mode (`BUSY STALL` lines)
- ◐ Highlighters drawn in tiles too (they were an off-screen group redrawn every zoom/scroll frame, and once more
  per stroke cut by the eraser); new highlights are drawn out of sight and swapped in, so nothing blinks
- ◐ After a save the page is no longer read back from disk (it was, on every pause in writing); the last few
  saved pages stay in memory
- ◐ Pages open in the background (reading the file and building the ink), the page takes no input until shown
- ◐ Sync: pages go to the server 4 s after you stop writing (not after every pause), and messages are written and
  read in the background; a message made for a dropped connection is never sent on the next one
- ◐ Text on the page drawn at most ~16 MB a label (was up to 8× the screen, hundreds of MB on long text)
- ◐ Zoom number in the ribbon updates when the pinch ends; stroke fingerprints are small values, not text
- ☐ Check on the iPad (lag, A4 numbers, heat after 10 minutes)
