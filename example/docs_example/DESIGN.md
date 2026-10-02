# DESIGN — Hard Copy

The design system of `docs_example`: the landing page, the docs and the demo
app share it. The code is in `lib/design/` (import
`package:docs_example/design/design.dart`, nothing under `src/`), every piece
is on show in `DesignGallery` at `/design`, and the rules are below.

## The direction

**Hard Copy** is ink on paper. Pages are warm newsprint, text and outlines are
near-black ink, and everything you can pick up — a card, a button, a toast, a
sheet — is a sheet of paper with a 2 px ink outline and a solid, unblurred
shadow offset to the bottom right. State is printed on flat stickers
(highlighter yellow, lime, sky, orange, pink, tomato, putty) that always carry
their own black ink. It is a neo-brutalist print style, chosen over a quiet
editorial one because the library is about *copies*: a local copy, a server
copy, an outbox of copies waiting to be sent. The hard shadow is that idea
drawn — the logo is two sheets, the second one drifted — and it makes "is this
raised, is this pressed, is this mine" readable at a glance. Reading stays
calm: long text is Inter on a 720 px column, shadows and stickers are kept for
things that act. The old VitePress site's purple (`#7c3aed` family),
gradients, radial glows and glass navbar are **not** carried over — they
contradict flat ink on paper. Its hero animation is: redrawn as
`AppSyncDiagram` (below).

## Tokens

Screens take every number from `AppTokens`, every color from `AppColors.of`
(or the theme's `ColorScheme`), every text style from the text theme or
`AppTypography.of`. Nothing else.

### Colors

Three rules decide every color:

1. **Page surfaces** — `paper` (the page), `sheet` (raised things), `wash` (a
   quiet fill: hovered rows, table heads, inline code, tracks) — carry page ink
   (`ink`, `inkMuted`) and are outlined in `ink`.
2. **Stickers** — the tone fills, `AppColors.fill(tone)` — carry `stickerInk`
   (`#151515`) for their text, icons and outline **in both themes**. A sticker
   is printed once and looks the same on any page: a sticker that holds
   content of its own — a toned `AppCard`, the armed experiment — prints it
   in the sticker's print, `AppTheme.onSticker` (the paper's inks: sticker
   ink, muted ink 5.5:1 and the negative text 4.6:1 on the accent fill), so
   text that names a style of the theme is never the dark page's near-white
   ink on yellow.
3. **Hard shadows** are `shadow`. A pastel fill never stands on the page
   without an ink outline: it is too close to the paper to be seen alone
   (lime on paper is 1.2:1).

Page roles, contrast measured with the WCAG 2 formula (the same numbers are
asserted in `test/design/contrast_test.dart`):

| Role | Light | on paper / sheet / wash | Dark | on paper / sheet / wash |
|---|---|---|---|---|
| `paper` | `#F4EFE6` | — | `#141414` | — |
| `sheet` | `#FFFDF8` | — | `#1D1D1D` | — |
| `wash` | `#EAE3D6` | — | `#262626` | — |
| `ink` | `#151515` | 15.9 / 18.0 / 14.3 | `#F1EBDF` | 15.5 / 14.2 / 12.7 |
| `inkMuted` | `#58534A` | 6.7 / 7.5 / 6.0 | `#B3AB9C` | 8.1 / 7.4 / 6.6 |
| `link` | `#1F45E6` | 6.0 / 6.8 / 5.4 | `#9DB1FF` | 8.9 / 8.2 / 7.3 |
| `focus` (ring) | `#1F45E6` | 6.0 on paper | `#9DB1FF` | 8.9 on paper |
| `shadow` | `#151515` | 15.9 on paper | `#7C766C` | 4.1 on paper |
| `rule` (hairlines) | `#D3CBBC` | decorative | `#34312C` | decorative |
| `selection` | yellow, 55 % | ink on it: 14.3 | yellow, 35 % | ink on it: 5.9 |
| `scrim` | ink, 40 % | — | black, 60 % | — |

The dark theme is the same print as a negative: paper and ink swap, the
stickers do not change, and the shadow is a dimmed ink (`#7C766C`) so it reads
as shade rather than glare.

Tones — `AppTone` — are what a colored thing *means*. Toasts, chips, callouts,
stamps and scenario results all pick a tone, never a color:

| Tone | Means | Fill (both themes) | sticker ink on fill | text on the page, light | text on the page, dark |
|---|---|---|---|---|---|
| `accent` | the one highlight: primary action, search hit, selected destination | `#FFD93D` | 13.3 | `#7A5A00` 5.6 / 6.3 | `#FFD93D` 13.4 / 12.2 |
| `positive` | synced, passed, saved | `#B4EC84` | 13.3 | `#2C6B12` 5.7 / 6.4 | `#B4EC84` 13.4 / 12.3 |
| `info` | queued, running, worth knowing | `#A6D4FF` | 11.7 | `#0A5AA6` 6.1 / 6.8 | `#A6D4FF` 11.8 / 10.8 |
| `caution` | waiting to retry, warning | `#FFB25B` | 10.2 | `#8A4600` 6.2 / 7.0 | `#FFB25B` 10.3 / 9.4 |
| `conflict` | needs a decision | `#FFA8DC` | 10.3 | `#9A1C69` 6.7 / 7.5 | `#FFA8DC` 10.4 / 9.5 |
| `negative` | error, stuck, failed | `#FF7A6A` | 7.2 | `#B8261B` 5.5 / 6.2 | `#FF7A6A` 7.2 / 6.6 |
| `neutral` | offline, not run, a note | `#D7D1C5` | 12.0 | `#58534A` 6.7 / 7.5 | `#B3AB9C` 8.1 / 7.4 |

(`text` columns: on paper / on sheet.) `AppColors.fill(tone)` is the sticker,
`AppColors.text(tone)` the tone as text or an icon directly on the page.

The Material `ColorScheme` is mapped so Material's own defaults land right:
`primary` is ink (switches, checkboxes, progress, the cursor), `primaryContainer`
and `secondaryContainer` are the yellow (selected chips, navigation
indicators), `secondary` is the link blue, `error` is the negative text color,
`outline` is ink, `outlineVariant` the rule, every `surfaceContainer*` is the
sheet (the highest one the wash).

### Type

Three families, bundled under `assets/design/fonts/` and declared in the
`fonts:` list of `pubspec.yaml`; nothing is downloaded at run time. All are SIL
OFL 1.1 (license text next to each family, registered on the license page by
`AppFonts.registerLicenses()`). The files are subsets made with fontTools —
Latin, Latin Extended (Turkish included), Cyrillic where the family has it,
punctuation, arrows, symbols; hinting removed — 744 KB for all eight files.

| Family | Name in code | Files | Used for |
|---|---|---|---|
| Space Grotesk | `AppFonts.display` | 500, 600, 700 | headings, titles, buttons, labels, chips |
| Inter | `AppFonts.text` | 400, 400 italic, 600 | everything that is read |
| JetBrains Mono | `AppFonts.mono` | 400, 700 | code, ids, times, counts, stamps (no ligatures: what is shown is what is typed) |

The Material scale (`Theme.of(context).textTheme`):

| Role | Font | Size / line height | Weight | Tracking |
|---|---|---|---|---|
| displayLarge / Medium / Small | Space Grotesk | 56 / 1.05 · 44 / 1.08 · 36 / 1.1 | 700 | −1.6 · −1.1 · −0.7 |
| headlineLarge / Medium / Small | Space Grotesk | 32 · 28 · 24 | 700 | −0.5 · −0.4 · −0.2 |
| titleLarge | Space Grotesk | 20 / 1.3 | 700 | −0.1 |
| titleMedium / Small | Space Grotesk | 16 · 14 | 600 | 0 · 0.1 |
| bodyLarge / Medium / Small | Inter | 16 / 1.5 · 15 / 1.5 · 13 / 1.45 | 400 | bodySmall is muted ink |
| labelLarge / Medium / Small | Space Grotesk | 15 · 13 · 11.5 | 600 | 0.1 · 0.2 · 0.4 |

The extra roles (`AppTypography.of(context)`): `prose` Inter 17/1.65 (docs
paragraphs), `lead` Inter 19/1.55 (the landing paragraph), `code` JetBrains
Mono 13.5/1.6, `codeInline` Mono 15, `data` Mono 12.5 (ids, timestamps,
counts), `stamp` Mono Bold 11.5 tracked 1.1, upper case (PASS, FAIL, DART),
`eyebrow` Space Grotesk 600 12 tracked 1.4, upper case, `chip` Space Grotesk
600 12.5. Every style uses even leading so text sits centered in chips and
buttons.

### Space, radii, lines, shadows

- **Spacing** (`AppTokens.space*`): 2 · 4 · 8 · 12 (`spaceSmPlus`) · 16 · 24 ·
  32 · 48 · 64 · 96. Everything sits on the 4 px grid.
- **Radii**: `radiusSm` 4 (chips, stamps, inputs, tables, tooltips),
  `radiusMd` 6 (buttons, cards, code, dialogs), `radiusLg` 10 (sheets,
  toasts). Small on purpose: this is paper, not glass. **No pill shapes
  anywhere.**
- **Lines**: `borderWidth` 2 (every outline), `hairline` 1 (rules between rows,
  inside tables), `focusWidth` 3 (the focus ring).
- **Elevation is a hard shadow, never a blur.** `shadowSm` 2 (selected chips,
  the status pill, the rail and bar indicator), `shadowMd` 4 (buttons, cards,
  code blocks), `shadowLg` 6 (toasts, dialogs, menus, floating sheets). Every
  Material elevation in the theme is 0. The shadow is painted outside the
  widget's box, like a CSS box-shadow: keep at least the shadow's depth of room
  to the right and below (the gaps below are all ≥ 8).
  `AppHardShadowBorder` draws it for Material widgets (it disappears when that
  Material clips — clip the child instead); `AppDecorations.raised` /
  `.sticker` for everything else.
- **Sizes**: `minTarget` 44, icons 16 / 20 / 24 (`iconSm/Md/Lg`, 20 is the
  default), app bar 64; every action of the masthead 40 tall
  (`mastheadActionHeight`), 12 from one outline to the next
  (`mastheadGap`). The demo's window: title bar 52
  (`windowTitleBarHeight`; it grows with the text), tab strip 48
  (`tabStripHeight`; a tab is 44 tall and at most 240 wide, `tabMaxWidth`),
  sidebar 240 open and 72 as a rail (`windowSidebarWidth`, `windowRailWidth`),
  bottom bar at least 64 (`windowBottomBarHeight`), the window at most 1280
  wide (`windowMaxWidth`).

### Motion

Short and mechanical: things press, slide and settle; nothing bounces, pulses
or loops for decoration.

| Token | Value | What |
|---|---|---|
| `AppMotion.fast` | 90 ms | press and hover feedback (cards, chips, the pill) |
| `AppMotion.base` | 160 ms | a state that changes in place |
| `AppMotion.slow` | 240 ms | page transitions in (200 ms out) |
| curves | `enter` easeOutCubic, `exit` easeInCubic, `move` easeInOutCubic | |
| sheets | Cupertino smooth spring, 400 ms | `AppSheetPage.defaultMotion` |
| toasts | zentoast's springs, then 5 s on screen | `AppToastLayer.duration` |
| `AppMotion.pendingDelay` | 200 ms | how long something on its way goes unshown (below) |
| `AppMotion.pendingMinimum` | 400 ms | how long an indicator stays once it shows |

What animates: a press sinks the face onto its shadow (buttons do it at once,
cards over `fast`); hover lifts a chip's shadow; the bottom bar's indicator
(the rail's sticker does not: it is drawn with the selected icon, so it can
never be left under a section that is no longer selected);
pages fade in and rise 2 %; sheets and toasts slide; the tab strip scrolling
the active tab into view (`base`, `move`; a jump with reduced motion); the
syncing spinner in the status pill, on a running scenario and in a busy
button; a loader and what it loaded cross-fading (`base`), and a surface's
edge following a content that changed height (`base`, `enter`) — "Transient
states" below; the hero diagram.

What never animates: list rows reordering or appearing during a sync, a chip
changing state (it swaps), counts (no counting up), text size or color in
running text, column widths, the page background, anything on its own in a
loop other than the two spinners and the hero.

Reduced motion (`MediaQuery.disableAnimations`, `AppMotion.reduced`): page
transitions stop (iOS keeps its slide, which carries the swipe back), cards
and chips change without a tween, sheets use a 120 ms plain slide, the spinners
become still icons, the hero diagram stands still with its packets parked
halfway. zentoast's own entrance is the one thing it cannot switch off.

## Transient states

What is on its way — a list, a page, a sheet's content, a download of a
part of the app, a sync, the work a button started — is shown by five rules,
and by the widgets of `lib/design/src/components/pending.dart`, never by a
screen's own spinner or timer. A naked `CircularProgressIndicator` or
`LinearProgressIndicator` has no place in a screen.

1. **An indicator is never shown for a state that resolves quickly.** For
   the first `AppMotion.pendingDelay` (200 ms) nothing is shown; then the
   indicator; and once shown it stays at least `AppMotion.pendingMinimum`
   (400 ms), however soon what it waited for arrives — it never flickers.
   - A region that is read (a list, a page, a sheet's content):
     `AppPending(pending:, label:, builder:)` — the loading stamp saying
     `label` ("Loading the todos"), or a `placeholder` of its own;
     `LoadableView` (`lib/core/loadable_view.dart`) for a `Loadable`.
   - A value with a transient state — the status pill's "Syncing", a
     scenario's RUNNING, "Searching…", "Reading the log…", a part's
     loading stamp: `AppSettled(value:, isPending:, builder:)`. A state that
     flips and flips back within the delay is never seen; two flips in a
     row are one settled state.
   - A button that awaits its work: `AppPendingBuilder` (or `AppBusyButton`,
     which follows its own press) gives the button its busy look after the
     delay — disabled, with `AppButtonProgress` in its icon or label: its
     own progress, **in place**. Never a spinner, a bar or a callout under
     it or beside it. The press was the acknowledgement: work that ends
     within the delay leaves the button as it was. The work ignores a
     second press while it runs (the cubit's guard), since the button
     does not look busy yet.
2. **A transient state never moves layout.** A placeholder keeps its room
   from the first frame (`AppPending` lays it out, unseen, during the
   delay). A busy button keeps its size and its words ("Save", never
   "Saving…"). A slot that changes keeps the room of its widest state: the
   pill's width, a verdict stamp's (`AppResultRow`), a button that is always
   there and only disabled (the generator's Stop, a result row's Run). A
   status line that says "Syncing…" or "Running …" is always there, saying
   what ran last otherwise. Toasts lie over the page; they never push it.
   Switching from a loader to what it loaded cross-fades over
   `AppMotion.base`; contents with keys of their own (an empty state, a
   list) cross-fade as well.
3. **Empty → loaded.** What is read within the delay is simply there, with
   no intermediate frame; an empty state is only ever what a *finished*
   read found. Read again, what is there stays through the delay. Parts
   read together (the docs index's pages and their paragraphs, a page and
   its renderer) wait for each other, so a row never grows when its second
   half comes.
4. **Feedback after a tap** (create, save, sync now, resolve, run, copy):
   the control acknowledges at once — its face sinks — and shows its work
   in place if the work lasts (rule 1); the result is a state change or a
   toast. The two never race: **a toast never comes while a sheet, a dialog
   or a palette is closing** (`AppOverPage`, mixed into every sheet,
   dialog and palette route); it waits until that is out of sight, and the
   demo's toasts wait while anything covers the window.
5. **A surface never jumps in size; its content changes animate.** A
   sheet, the palette's answers, a card, a dialog whose content changes
   (the conflict dialog's merge editor), a block of a page that swaps
   states (the note's attachment, the docs sidebar's outline, the search
   tab's controls, the Search lab's indexing line): their height follows
   the content over `AppMotion.base` (`AppAnimatedBody` — built into
   `AppSheetSurface`, `AppPalette`'s body and `AppCard`). What changes
   the room — a resize, the keyboard — is followed at once, and every
   change is at once under reduced motion.

Tested with the fake clock (`test/design/pending_test.dart` and the
screens' tests): a load of 30 ms renders no indicator at any frame; one of
2 s shows it after the delay and keeps it at least the minimum; the pill
flipping twice within 100 ms shows one settled state; a sheet's height
mid-animation is between its two heights; a toast sent as a sheet closes
comes once the sheet is out of sight.

## Layout

Breakpoints (window width): **compact** < 640 ≤ **medium** < 1024 ≤
**expanded**; docs get a third column from 1280 (`AppTokens.wideBreakpoint`).
`AppWindowSize.of(context)` tells which. Columns: content ≤ 880
(`contentMaxWidth`), prose ≤ 720 (`readingMaxWidth`), full pages ≤ 1200
(`pageMaxWidth`), docs sidebar 272, on-page TOC 224, sheets ≤ 640, dialogs ≤
560, toasts 380.

### The frame (`AppMasthead`, `AppNavRail`, `AppBottomBar`)

There is no frame widget: the router's layout route that owns the screen
builds the frame — one `Scaffold` with an `AppMasthead` as its app bar — from
these pieces.

- **Phone**: the masthead (app bar on the paper, 2 px ink rule under it), the
  body at full width, a bottom bar (`AppBottomBar`: 2 px rule on top; the
  selected destination on a yellow sticker). At most 5 destinations; the
  masthead holds the search icon and at most 2 actions — put the rest in a
  menu (the demo's status pill shows its lamp and count only). While the
  demo's window is on screen the site's bottom bar steps aside: the window
  has a bottom bar of its own, and two bars of tabs one over the other are
  one too many at 390; the window's close button ("Back to the site") is the
  way back.
- **Tablet**: the masthead over a rail (`AppNavRail`: icons with labels,
  yellow sticker for the selected one, 2 px ink rule at its edge); the body at
  full width.
- **Desktop**: the same; a section that is not laid out in columns of its own
  (the demo) is centered and capped at `contentMaxWidth` (880).
- The masthead's `search` slot, first of its actions, holds the site's
  search on every page: `AppSearchTrigger`, a button that looks like the
  field it opens — search icon, "Search the docs…", the ⌘K / Ctrl K keycap —
  280 wide on a desktop, 200 on a tablet, the search icon on a phone. It
  opens the search palette (below); so do ⌘K, Ctrl+K and `/` anywhere
  outside a text field (a page with a search field of its own — the log —
  takes `/` for that field).
- **Every action of the masthead is one height and one style**, whatever a
  section puts there: `AppMasthead` lays each out in an `AppMastheadAction`
  — drawn 40 tall (`mastheadActionHeight`), hit 44 — as a sheet with a 2 px
  ink outline, radius 4 and a 2 px hard shadow; hovered, the wash; pressed,
  the face sinks onto its shadow; focused, the ring over the outline. The
  search trigger and the status pill draw it themselves; an `IconButton`
  (the theme switch, Contents, a menu's icon) becomes a 40 square and a
  `Chip` (a user's name) 40 tall through the action's themes. 12 px
  (`mastheadGap`) from one outline to the next — the search to the actions,
  an action to the next — and an action with nothing to show takes no gap.
  Nothing in the row changes size on hover, press, focus or a new state:
  a neighbour never moves.
- One tree at every width: only the chrome around the body changes — the
  rail, the bottom bar, the cap — so a resize keeps the navigators, the
  routes pushed on them and what was typed.
- A `selectedIndex` outside the destinations selects nothing (a page that is
  none of them). The rail scrolls on a short window instead of overflowing.
- **The keyboard goes round the frame by regions** (`AppFocusRegion`,
  `AppFrameRegion`): the masthead, the rail, the section — in a docs page
  its sidebar, page and outline — and a phone's bottom bar, in that order
  whatever is scrolled where; reading order inside each. `AppMasthead`,
  `AppNavRail`, `AppBottomBar` and `AppDocsLayout`'s columns are regions by
  themselves; the layout route puts the section's slot in
  `AppFocusRegion(region: AppFrameRegion.section)`. One group in reading
  order, sorted again at every press, let a list that scrolled under the
  focus reorder the walk: at 900 px of height Tab never reached the
  masthead, the rail or most of the sidebar (QA round 7, N48).
- **Back** — Android's key and gesture — pops what the section shows first:
  a sheet, a dialog that may be closed, a page over the section's first (a
  dialog no back closes stays); in the demo an item tab goes to its section,
  as its head's arrow does. Then back goes where the site's own way back
  goes: the demo to the page it was opened from — its window's close, "Back
  to the site" — the docs and the log to Home. Only at Home does back leave
  the app, as at any app's start. The frame's `PopScope`
  (`SiteNavigation.back`) is what tells the engine that the app takes back
  everywhere but Home — Android 16 hands an app a back only then — and a
  navigator a section builds itself takes the router's key for its path
  (`routerDelegate.navigatorKeyFor`), so a back asks it first.
- The floating action button sits bottom-right of the scaffold at every width.

### The landing page

Full width inside the shell (or without it), content capped at 1200 with
24 px (phone 16 px) gutters.

1. **Masthead**: `AppLogo()` (stacked) on the left; on the right `TextButton`s
   Docs / Demo / GitHub (desktop), a menu `IconButton` on a phone, and the
   theme switch (`LucideIcons.sun` / `moon`): light or dark — the paper, the
   default, or its negative — one tap to the other, never the system's,
   remembered on the device.
2. **Hero** — desktop: two columns (7 : 5). Left: an eyebrow ("OFFLINE-FIRST
   SYNC FOR DART & FLUTTER"), `displayLarge` "Read locally. Sync when ready.",
   the lead paragraph (`AppTypography.lead`, ≤ 560 wide), `FilledButton`
   "Quick start" and `OutlinedButton` "Try the demo", and the install line as
   an `AppCodeBlock` (`bash`). Right: `AppSyncDiagram()` and, under it,
   `AppSyncDiagram(scene: AppSyncScene.multi)`. Tablet: one column, the
   diagrams under the buttons. **Phone**: `displaySmall` headline, the lead,
   the two buttons stacked at full width, then the two diagrams at full
   width (they work from 280 px). At every width the two are one group in
   the hero, the single client above the multi-client, 24 apart.
3. **Features**: an `AppSectionHeader` (eyebrow + title), then `AppCard`s in
   3 / 2 / 1 columns (≥ 1024 / ≥ 640 / below) with 24 px gaps. A card: a
   32 px sticker with the icon, the title on the same line, the text below.
   Icons (the old site's emoji, in lucide): `send`, `gitMerge`, `database`,
   `plug`, `puzzle`, `radioTower`, `scale`, `activity`.
4. **How it works**: four steps, each an `AppStamp` ("01"…"04"), a title and a
   sentence — in a row on a desktop, stacked on a phone — then the quick-start
   code (`AppCodeBlock` with a `title`).
5. **The family**: one flat card (`AppCard(raised: false)`) per package — the
   name in `data` style, the version as a stamp, a sentence, links.
6. **Footer**: a 2 px ink rule, the mark, the license line in `bodySmall`,
   links as `TextButton`s.

### The docs page

Inside the frame at its whole width (uncapped), laid out by
`AppDocsLayout(sidebar:, content:, toc:)`; `AppDocsColumns.of(context)` says
which columns are showing. The text keeps its state while the columns
around it come and go with the window's width.

- **≥ 1280**: sidebar (272) | 2 px ink rule | text | hairline | on-page TOC
  (224). **1024–1279**: sidebar | text. **< 1024**: the text alone.
- **Sidebar** (scrolls on its own): the pages in groups — group titles in
  `eyebrow` style (Getting started, Guides, Deep dive, Reference) — each page
  an `AppListRow(dense: true)`; the current page is `selected` (highlighter
  wash and a 4 px ink bar). The search is the masthead's, at every width.
- **Text column**: centered, prose ≤ 720 with 32 px gutters; an eyebrow with
  the group, the page through `MarkdownWidget(config: AppMarkdownStyle.of(…),
  markdownGenerator: AppMarkdownStyle.generator())`, then previous / next as
  two `AppCard`s. Front matter is stripped before rendering. The blocks are
  built as they scroll into view; the scroll view is built through
  `AppLazyTraversal`, so Tab and Shift+Tab reach every "Link to this
  section" and "Copy" in order all the same, and come into the page at its
  first (last) stop.
- **On-page TOC** (≥ 1280, scrolls on its own): "ON THIS PAGE" as an eyebrow,
  the h2 and h3 headings as text links (h3 indented 12) in `bodyMedium`,
  muted; the current section in ink with a 2 px ink bar at its start — the
  same type, so following the reader never re-wraps a heading.
- **Below 1024**: a "Contents" `IconButton` (`LucideIcons.panelLeft`) in the
  masthead pushes the page's contents as a sheet route
  (`/docs/:slug/contents`); the TOC folds into
  an "On this page" `ExpansionTile` over the text.
- **Search results** are the search palette's: an `AppListRow` per page,
  the page and the section its snippet is in as the title (`Page › Section`),
  the snippet as the subtitle, both through `AppSearchMark`; the active
  answer is the `selected` row with a `↵` keycap, whose room every answer
  keeps: moving the active answer — the arrows, the pointer — moves no row.

### The log (`/logs`)

The app's own log, on the app's own packages: a `CustomScrollView` at the
section's whole width, 32 px gutters (16 on a phone).

- **Head**: an `AppSectionHeader` (eyebrow "Log"), then the page's own
  masthead — how many lines of each level the log keeps, as `AppStamp`s in
  the level's tone (critical and error negative, warning caution, info info,
  the rest neutral) — with the page's `IconButton`s at its end: pause /
  follow (`pause` / `play`), copy, download (a menu: text or JSON), clear
  (`trash2`, a dialog route that asks first).
- **Search**: the `TextField` (≤ 420 wide; `/` focuses it while the page is
  on screen, Esc clears it; `#error #sync` name a level and a type) with the
  filter button at its end (`listFilter`): the log's filters sheet
  (`/logs/filters`), and on the button an `AppIconBadge` with how many of
  its filters are on.
- **Under the search, only the types**: `FilterChip`s with their counts in
  `data` style, in a row that scrolls sideways on a narrow window. A picked
  chip stays while it is picked, whether or not the log has its lines.
- **The filters sheet** (`/logs/filters`, a sheet route over the log): the
  levels as `FilterChip`s with their counts (every level, with lines or
  not), how far back as `ChoiceChip`s (Last 5 min, Last hour, This session,
  All), the order as a `SegmentedButton` (Newest first / As written); Reset
  and Done. It edits the log's own URL queries, live: the list beneath
  follows each pick.
- **The summary** in `data` style — "12 matches of 1,234 kept · showing 12 ·
  live" — a live region.
- **Lines**: `AppListRow(dense: true)` in a `SuperSliverList`, the level as a
  stamp in an 84 px column, the head of the message as the title (the
  search's words marked with `AppSearchMark`), the time to the millisecond
  and the type as the subtitle in `data` style, and the snippet of the error
  or the stack trace where the search found it there. A line opens as a
  sheet route with its message, its error in a negative `AppCallout`, its
  stack trace in an `AppCodeBlock`, and Copy.
- Under the lines, "Show 100 older lines" (`OutlinedButton`); an empty or a
  failed read is an `AppEmptyState`.

### The demo's window (`AppWindow`)

The demo is an app of its own inside the site, the way a desktop app sits in
a window: the `/app` layout route draws **one** `AppWindow` per device around
everything the demo shows on that device — one window, or several side by side
(`AppWindowRow`, below). It is the frame of a device, not of a screen — no
screen wraps itself in a window — and the landing page and the docs never use
one.

- **Outside the window**: the site's masthead (the logo, Docs / Demo /
  GitHub, the search trigger, the theme switch) and the page's paper. Nothing
  of the demo: its device, user and sync status are pills in the window's
  title bar, its navigation is the window's sidebar or bottom bar, its toasts
  appear over the window's body, a floating action button sits in the body.
  Sheets and dialogs stay routes over the page, as everywhere. On a phone
  the site's bottom bar is not drawn while the window is: the window's own
  bar is the only one.
- **Title bar** (the wash, a 2 px ink rule under it): the mark and the app's
  name (`logo`, `title` in `titleMedium`); `leading` after them — the device
  stamp and the user pill; `trailing` before the window buttons — the
  online/offline stamp or the status pill. Pills that do not fit scroll
  sideways behind a fade; the name ends in an ellipsis but keeps at least
  128 px. On a phone the bar has two lines: the name and the buttons, then
  every pill (`leading` at the start, `trailing` at the end) — keep them short
  there (the user as an icon, as the masthead does).
- **Window buttons**: only the ones a web page can honor, each drawn only
  when its callback is given — a new window (`plus`, sky on hover; `onNew`,
  with a `newTooltip` such as "New device — Device B"), maximize/restore
  (`maximize2` / `minimize2`, yellow on hover; `onMaximizedChanged`) and close
  (`x`, tomato on hover; `onClose`, with a `closeTooltip` such as "Back to the
  site": the page the demo was opened from — or "Close Device B" when other
  windows stay). Small raised squares, 44 to hit, a tooltip each. No
  minimize, no traffic lights, no dragging or resizing: a page has nowhere to
  minimize a window to. A double click on the title bar's empty part
  maximizes and restores.
- **Maximized** is the caller's state (`maximized`), not the window's: the
  window fills the whole viewport — the layout drops the site's masthead —
  with no margin, outline, radius or shadow, and keeps the safe areas inside
  (the title bar under the status bar, the bottom bar over the home
  indicator).
- **Widths** — the window's own width decides, from the space it is given:
  below 640, 8 px of page around it, the bottom bar, the title bar on two
  lines; 640–1023, 16 px around and the sidebar as a rail of icons; from 1024,
  24 px around and the sidebar open; the window stops at 1280 and is centered
  (80 px of page on each side at 1440). Radius 10, a 2 px ink outline, a 6 px
  hard shadow.
- **Inside**: the tab strip over the body; the sidebar at the start behind a
  2 px ink rule, or the bottom bar under the body. While the keyboard is up,
  the bottom bar steps aside — the keyboard covers it, as it covers a phone's
  own tab bar — and the body keeps the room above the keyboard. The body is
  the demo's world: its `MediaQuery.sizeOf` is the body's own size and the
  safe-area padding is gone, so a screen adapts to the window, not to the
  browser; `AppWindow.sizeOf(context)` is the window's size class. With
  `scopeToasts` (on by default) a toast shown from anywhere in the window — a
  screen, a pill, a tab — appears over its body: bottom-right, or at the top
  on a phone.
- **One tree**: a resize across the breakpoints and a maximize change only
  the chrome around the body; the body — the demo's navigator, the routes on
  it, what was typed — keeps its state.

### Windows side by side (`AppWindowRow`, `AppWindowSwitcher`)

The demo can show several devices at once — a window each, so a change made on
one can be watched arriving on another. `AppWindowRow` lays them out; each
item is an ordinary `AppWindow`.

- **How many show** is the row's own width: three from 1024
  (`expandedBreakpoint`), two from 640 (`compactBreakpoint`), one below
  (`AppWindowRow.capacityFor`). At most three windows are open on a page, so a
  desktop shows them all. The ones shown are the window the reader is in and
  the most recently used others, always in the row's order (by device), so a
  window never jumps from one side to the other.
- **Side by side**: equal widths, the page's margin around the row (as around
  one window), 12 px (`mastheadGap`) from one window's outline to the next;
  each window keeps its shadow's room to its right and below
  (`AppWindowRow.windowMarginOf`). A third of a desktop is a phone's width, so
  each window there is a phone's window: its bottom bar, its title bar on two
  lines. One window alone is laid out exactly as before, the page's margin
  around it.
- **The window the reader is in is lifted**: its hard shadow is the deep one
  (`shadowLg`), the others lie lower (`shadowSm`) — the only difference, so
  nothing moves when the reader goes from one to another. A pointer down
  anywhere in a window, or the keyboard moving into it (Tab, an arrow), puts
  the reader in it — before the tap does anything. Focus a window takes by
  itself (an autofocus, a page its navigator pushes) never moves the reader.
- **Out of sight, not gone**: a window that does not fit stays mounted — not
  painted, not hit, not read by a screen reader, its tickers stopped, laid out
  where it was last shown — so it keeps its tabs, scroll positions and what was
  typed in it.
- **The switcher** (`AppWindowSwitcher`) sits over the row whenever not every
  window shows (a phone always shows one): each device a small raised sheet
  with its icon and name — the one the reader is in on the yellow sticker, the
  others on screen on the sheet, the ones out of sight on the wash; a tap puts
  the reader in that window. "New device" at its end, which never scrolls;
  the devices scroll sideways behind a fade. To a screen reader each device is
  a button: "Device B, out of sight".
- **Maximized**, a window fills the row alone (and the site's masthead and
  rail step aside, as for one window); going to another window puts it back.
  Maximizing a window puts the reader in it — also when the click comes
  through the accessibility tree, which taps the button alone — and every
  tooltip goes: what it was about has moved.
- **"New device"** is a window button on every window's title bar — and under
  the sign-in while the page shows one device — until the page has three; then
  it is not drawn. A window's close with others on the page closes that
  window; the last window's close goes back to the site. The window that
  slides into the closed one's place is not under a still pointer: the spot
  under it takes no hover, tooltip or click until the pointer moves (4 px) or
  presses elsewhere — a double click on a × closes one window. With the
  accessibility tree on a click is the button's own tap, which no hit test
  sees: for a double click's while after a window goes
  (`AppWindowRow.closeSettle`, 500 ms) the windows' buttons take no tap at
  all, so the second click neither closes the next window nor, with one
  left, takes the reader out of the demo.
- **The site's "App" item** has the devices as its menu (`AppMenu`, below):
  the windows on the page (the one the reader is in checked; a pick goes
  there), "Open device B/C" for the free ids, "Close device X" with two or
  more — next to the rail's item on a tablet or a desktop, a sheet route
  (`/app/devices`) from the bottom bar on a phone. A tap on the item still
  opens the demo.

### Menus (`AppMenu`)

A menu is the secondary way to what something offers — a right-click or a
long-press on it, the keyboard's menu key or Shift+F10 while it has the
focus, or a button that opens it — never `PopupMenuButton`, never an overlay
of a screen's own. The one adaptive rule: **on a tablet or a desktop the menu
opens next to what it is for; on a phone the same entries open as a sheet
route** (`AppMenu.onSheet`: every sheet is a route, and the design routes
nothing). The site's "App" item uses it for the demo's devices, the window's
user pill for its users (`/app/user` on a phone) and the tab strip's "+" for
what can be made (`/app/new` on a phone). The menu itself has no URL: what
its items open — a sheet, a dialog — are routes.

- **The surface**: a sheet with the 2 px ink outline, radius 6 and the deep
  hard shadow (`shadowLg`), 220–320 wide, next to its trigger — at a rail's
  item's end (`AppMenuPlacement.end`), under a pill (`below`) — and kept on
  screen (it flips, shifts, then shrinks and scrolls). Under it, nothing
  dims: a tap outside closes it.
- **Entries** (`AppMenuEntry`): an item (`AppMenuItem` — an icon, a label, a
  `hint` in `data` at its end, a check when `selected`, the negative ink when
  `destructive`, faded without `onSelected`), a hairline between groups
  (`AppMenuDivider`), a group's name as an eyebrow (`AppMenuHeading`). Items
  are 44 tall at least; the wash under the pointer, the 3 px focus ring under
  the keyboard. The entries are built when the menu opens: they say what is
  true then.
- **Keyboard** (the WAI-ARIA menu pattern, from `base_menu`, which draws
  nothing itself): **however it opens** — a key, a click, a right-click, a
  screen reader's activation — the first item has the focus (the menu
  button's pattern; a menu that left it on the trigger lost the browser's
  focus to the body with the tree on, QA round 6, N40); ↑/↓ move, Home/End
  jump, Enter or Space picks, Esc and Tab close; closing gives the focus
  back to the trigger. Esc closes an open menu wherever the focus is. A
  screen reader hears a menu of menu items, called what the menu is (the
  rail's "Devices"), and the long-press action on the trigger's own node.
- **A trigger that opens it on a tap** (`AppMenu.builder` — the user pill,
  the "+"): a tap, Enter or Space opens it and a second tap closes it; a
  long-press on a touch screen opens it too, so such a trigger's tooltip is
  for the mouse only (`TooltipTriggerMode.manual`). It says itself what it
  is — one node, a button — and the menu adds no action of its own to it.
- **The order of a section's own**: a menu of what can be made puts the kind
  of the section on screen first (the "+" on the Notes tab: "New note",
  "New todo", "New device"), so the keyboard's Enter, Enter makes one; a tap
  still opens the menu — it never makes something by itself.
- **Its sheet** (`AppMenuSheetList`): the same entries as the rows of an
  `AppSheetLayout` — `AppListRow`s, the selected one marked, the destructive
  one in the negative ink; a pick closes the sheet, then does what it says.

### Tabs (`AppTabStrip`)

- **Pinned tabs** are the fixed sections: first in the strip, drawn as their
  icon (the name in the tooltip), never closed.
- **A closable tab** is one opened item — a todo, a note: its icon and its
  title, at most 240 wide and then an ellipsis. Opening an item that already
  has a tab activates that tab; there is never a second one.
- **The active tab is the URL.** It is a sheet of the page below — outlined
  on three sides, open at the bottom, so the body runs into it — while the
  others lie on the strip's wash. Selecting a tab moves nothing.
- **Closing**: the × shows on hover and on the active tab with a pointer, on
  every closable tab on a touch screen; a middle click and Delete close too,
  and a screen reader gets a "Close tab" action — and, where the × shows, a
  button of its own ("Close Todo 42"), since on the web the accessibility
  tree is what a click lands on. Closing the active tab
  activates its right-hand neighbour, or the left one when it was the last;
  when that one is pinned, the tab it was opened from, if it is still open
  (a todo opened from the search goes back to the search), else its section.
  A tab with unsaved changes (`dirty`: a small orange square after its title)
  asks before it closes, with a dialog route.
- **Overflow**: the strip scrolls sideways — drag, mouse wheel, keyboard —
  with a fade on each side that has more, and scrolls the active tab into
  view, clear of the fade, whenever it changes. The actions at its end (the
  `+`, a menu of what can be made: "New…") never scroll.
- **Keyboard**: the strip is one stop in the tab order, the active tab;
  ←/→, Home and End move between the tabs, Enter or Space selects, Delete
  closes. `shortcutHint` puts the chord that closes the active tab in its ×
  tooltip ("Close tab (⌘W)"). The strip does not bind it — the window's
  layout does — and on the web it cannot be ⌘W or Ctrl+W: browsers keep
  those (and Ctrl+T, Ctrl+Tab) for their own tabs and never hand them to the
  page, so the web build shows the chord it really binds.

### The window's navigation (`AppSidebar`, `AppWindowBottomBar`)

- **`AppSidebar`**: sections, an eyebrow title each, of dense `AppListRow`s —
  the icon, the name and the section's counts as dense `AppStatusChip`s:
  changes waiting to be sent (`AppSidebarBadge.pending`, sky) and conflicts
  (`AppSidebarBadge.conflicts`, pink), the most urgent first. The selected
  one has the highlighter and the ink bar.
- **As a rail** (72): the icons, the selected one on the yellow sticker, the
  most urgent count as a small sticker on its corner, the name and every
  count in the tooltip. `collapsed: null` follows the window — a rail below
  1024, open from there; the reader's choice, from the button at its foot
  (`onCollapsedChanged`), wins. The width changes at once: column widths
  never animate.
- **`AppWindowBottomBar`**: the same items on a phone, in a row under the
  body over a 2 px ink rule — at most five; the selected icon on the yellow
  sticker, the most urgent count on its corner, the name under it.
- **A group as one entry** (`AppSidebarSection.barEntry`,
  `AppWindowBottomBar.ofSections`): a group that would take the bar past
  five is one entry — its title and an icon of its own — which opens a
  sheet route listing the group's items (an `AppMenuSheetList`, the one
  on screen checked). The entry is selected while one of its items is, and
  carries their counts. The demo's "Look inside" (Lab, Sync log, and a
  section that joins them later) is one: `/app/inside`. The sidebar and
  the rail list the items themselves.
- A screen reader hears an item once: its name, its counts in words ("Todos,
  1 conflict, 3 waiting to be sent"), and whether it is selected.

## Components

Every component is in `DesignGallery`; states are listed as they appear.

- **Buttons** (Material, themed) — three weights and a danger:
  `FilledButton` — the one main action: a yellow sticker, ink outline, 4 px
  shadow. `OutlinedButton` — secondary: a sheet with an outline and the same
  shadow (`ElevatedButton` looks the same). `TextButton` — tertiary and
  "Cancel": flat ink, a wash on hover. `FilledButton(style:
  AppButtonStyles.danger(context))` — only for the one destructive confirm,
  inside the dialog or sheet that asks. `FilledButton.tonal` is not used (it
  looks like `FilledButton`). States: hover (a light ink overlay), **pressed**
  (the face moves 4 px onto its shadow, at once), focused (3 px focus-blue
  outline), disabled (wash fill, faded ink, no shadow). Height 44, hit area
  48. `AppIconButton`: Flutter's `IconButton` — 44 square, flat ink —
  always with a `tooltip`, which is the button's own to a screen reader;
  `AppIconButton.filled` is an ink square, `filledTonal` a yellow one.
  `AppButtonStyles.compact` for dense rows (a code block's header).
- **Tooltips** (`AppTooltip`) — Flutter's tooltip as it behaves (the
  theme's wait on hover, 400 ms; a long press on touch; gone at any other
  press, at Esc while it shows, when the pointer leaves), drawn by the theme
  (ink, paper words, `radiusSm`), and never Flutter's widget:
  `IconButton(tooltip:)`, `Tooltip` and `RawTooltip` are not used in the app
  (a test holds it; a segmented button's segments are the one exception, as
  Flutter builds them). **Its box is no part of the semantics tree, and
  nothing that holds it is**: it goes into the overlay as an `OverlayEntry`
  under `ExcludeSemantics`. Flutter's goes in through an `OverlayPortal`,
  whose overlay child always carries a semantics annotation of its own: the
  route's scope beside it had to form a node of its own, and the page's
  elements moved under it while a tooltip showed — with the tree on the
  browser blurs the element with its focus when it moves (QA round 5, N34:
  a focused control lost the focus, a dialog's opener lost it again under
  its own tooltip, a focused field had its text selected whole). The
  message is the control's own node's `tooltip`. A tooltip goes when the
  page moves under it: every navigation (a sheet, a dialog, a tab, a
  window) and a maximize dismiss them all (`AppTooltip.dismissAll`) — with
  the accessibility tree on the browser takes the pointer, and the leave
  that hides a hovered tooltip never comes. And it **ends at once when it
  cannot be where it points**: its tickers stop (its tab, window or section
  went out of sight), it would show on stopped tickers, or the widget under
  it moves while it shows. Flutter's own fades out on its tickers — a hidden
  tab's never finish — and a tooltip that never finishes is "open" for
  good: the app root answered every Esc by dismissing it (QA round 4, N30).
  An ended tooltip is gone that frame; the widget under it is not rebuilt.
- **Cards** (`AppCard`) — a sheet with an outline and a 4 px shadow. States:
  plain; interactive (`onTap`: sinks onto its shadow while pressed, focus
  ring, a button to a screen reader); toned (`tone:` — a sticker, e.g. an
  armed experiment in `accent`, its content in the sticker's print in both
  themes); flat (`raised: false` — outline only, for
  cards inside cards and dense lists). Material `Card` looks the same through
  the theme.
- **List rows** (`AppListRow`) — rows lie on the page: no outline, no shadow,
  hairline rules between. Leading (checkbox / icon) aligned with the title's
  first line; title Space Grotesk 16 (2 lines), subtitle muted Inter 15 (2
  lines), `meta` for chips and stamps, trailing actions. States: hover (wash),
  pressed (ink 8 %), selected (highlighter wash + 4 px ink bar), focused (focus
  ring), disabled (faded ink), `dense`. At least 44 tall. They work as
  `SuperSliverList` items as they are (no intrinsic sizing anywhere).
- **Sync-state chips** (`AppStatusChip`) — a sticker with icon and words:
  `synced` (lime, cloud-check), `queued` (sky, cloud-upload), `retrying`
  (orange, refresh), `conflict` (pink, git-merge), `error` (tomato,
  octagon-alert), `offline` (putty, cloud-off). A screen maps its states and
  may use its own words (below). With `onTap` it is 44 tall to hit, lifts a
  2 px shadow on hover, shows the focus ring; with `tooltip` it explains
  itself; `dense` for crowded rows; long labels ellipsize.
- **Status pill** (`AppStatusPill`) — the masthead's sync summary: a small lamp
  (lime online, sky syncing — a spinner while it syncs —, putty offline, tomato
  "Sync failed"), the state, and how many changes wait, on a sky
  `AppCountSticker`. A masthead action — 40 tall, the masthead's style;
  tapping opens the sync panel — of **one width whatever it says**: as wide
  as its widest words and its widest count ("99+"), measured in its own
  style at the reader's text size, its content centered. A tap, a sync
  that starts or ends, a change queued: nothing beside it moves. `compact`
  (a phone's masthead, which also holds the search) keeps the lamp and the
  count; the words, and "N waiting", stay in what a screen reader hears and
  in the tooltip. "Syncing" is settled (`AppSettled`): a sync shorter than
  the pending delay never shows, one that shows stays the minimum; its
  `tooltip`, the reason, is settled with it.
- **Count stickers** (`AppCountSticker`, `AppIconBadge`) — a count on a
  small sticker of a tone, mono, at least 18 square, "99+" past 99: the
  rail's most urgent count, the filters a button has on (`AppIconBadge`
  puts one on an icon's top end corner, drawn outside the icon's box so the
  icon never moves). A picture of the number: say the count in the
  control's words.
- **Stamps** (`AppStamp`) — verdicts and labels in mono capitals on a
  sticker: PASS, FAIL, ARMED, CHANGED, DART, `#channel`, "P1", "Due today".
  Something on its way is the loading stamp (`AppLoadingStamp`): sky, with a
  small spinner — a still icon where motion is reduced — a running
  scenario's verdict, a region being read (`AppPending`'s placeholder:
  "Loading the todos"), and a part of the app downloading on the web (the
  first visit to the demo, the log or this gallery: the stamp stands at the
  top of the window, over the page being left). Always after the pending
  delay, never for a part the browser has cached ("Transient states").
- **Chips** — `ChoiceChip` / `FilterChip`: a sheet with an ink outline;
  selected is the yellow sticker with a 2 px shadow (no checkmark). Focus ring,
  disabled faded.
- **Inputs** — `TextField`: a sheet, 2 px ink outline, radius 4, floating
  label. Focused: focus-blue outline and a 3 px focus-blue hard shadow. Error:
  tomato-text outline, the message in bold `bodySmall`, and a tomato shadow
  when focused. A helper or an error wraps, up to three lines — never cut to
  one with "…", Material's default, which a phone's width hits. Disabled:
  faded outline. Checkbox: square, 2 px ink, filled ink with a paper check.
  Switch: yellow track with an ink outline when on.
  `SegmentedButton`: outlined, the selected segment yellow. Progress: ink on a
  wash track, 6 px — shown in a screen only through the transient-state
  widgets; a button's progress is `AppButtonProgress`, in its icon or label.
- **Toasts** (`AppToast.show`) — a sticker in the kind's tone, 2 px sticker-ink
  outline, 6 px hard shadow, radius 10: an icon in a small white box, the
  message in Space Grotesk 15 bold, the detail in Inter 13.5 (3 lines), a close
  button (44 px). Kinds: `success` (lime, check), `info` (sky, info),
  `warning` (orange, triangle), `error` (tomato, octagon). Phone: at the top,
  full width, swipe up to dismiss. Wider: the bottom-right corner, 380 wide,
  stacked. Each stays 5 s; hover or touch holds the stack. Toasts are for
  results nobody has to act on; a problem that needs action is a callout or a
  sheet. A toast shown while a sheet, a dialog or a palette closes waits
  until it is out of sight (`AppOverPage`).
- **Sheets** (`AppSheet`) — a sheet of paper that slides up: 2 px ink outline,
  radius 10 on top, a drag handle, never under the status bar and always with a
  strip of the page above it. Phone: edge to edge, clear of the home
  indicator, above the keyboard. Wider: floating, centered, at most 640 wide,
  24 above the bottom edge, all corners rounded and a 6 px shadow. The content
  scrolls inside the sheet. **Every sheet is a route** (`AppSheet.page` from
  the router — pushed over the page on screen, which stays; the back button
  closes it, a refresh brings it back, a link opens it). A picker is a sheet
  route that pops what was picked. There is no other way to open a sheet.
  `dismissible: false` ignores the barrier and back and springs back when
  dragged; its content must offer the way out.
  `AppSheetLayout(title:, body:, actions:)` gives a sheet a header with a
  close button, a scrolling body and actions pinned under a 2 px rule. A
  content that changes height moves the sheet's edge over `base`
  (`AppAnimatedBody`, in `AppSheetSurface`); a content that is read shows
  through `AppPending`.
- **Dialogs** (`AppDialog.page` from the router + `AlertDialog`, themed) — a
  route as well, popped with the decision; a sheet, 2 px outline, 6 px shadow,
  radius 6, ≤ 560 wide; title in `headlineSmall`; actions `TextButton` (way
  back) then the main button. Keep dialogs for confirmations; anything with
  fields is a sheet route.
- **Search palette** (`AppPalette`, `AppPalettePage`, `AppPaletteInput`) —
  the site's search, and anything else typed into and picked from: a ROUTE
  with a path (`/search?q=`), like a sheet, pushed over whatever page is on
  screen — which stays mounted and painted under a flat ink scrim
  (`scrim`; never a blur, which costs a pass over the window on every frame
  of the web build). Back, Esc and a tap on the scrim close it. The panel is
  a sheet with a 2 px ink outline: floating at the top on a tablet or a
  desktop (a tenth of the way down, ≤ 640 wide, radius 10, 6 px shadow),
  edge to edge under the status bar on a phone (bottom corners rounded); it
  never goes under the keyboard, and its list scrolls in what is left. Inside:
  `AppPaletteInput` (search icon, borderless field in `titleMedium`, the `esc`
  keycap — a close button on a phone), the filter chips, a 2 px ink rule,
  the answers as `AppListRow`s (the active one `selected`, with a `↵`
  keycap), and a wash footer with the keys and the count (a live region).
  It fades in over 240 ms (`AppMotion.slow`, 200 out) while its last 2 %
  drops into place, the scrim darkening and clearing with it; every way
  out — Esc, the scrim, the close key, ⌘K again, back, a result picked —
  plays the exit. Nothing moves with reduced motion.
- **Search trigger** (`AppSearchTrigger`) — the masthead's way into the
  palette: a masthead action — a sheet with a 2 px ink outline, radius 4
  and a 2 px shadow, 40 tall — that looks like the field it opens: search
  icon, placeholder in muted ink, the shortcut as a keycap. Hover washes
  it; the focus ring lies over the outline. `compact` is the search
  `IconButton`, which the masthead draws the same way. A screen reader
  hears "Search the docs, ⌘K".
- **Key hints** (`AppKeyHint`) — a key printed like a keycap: mono on the
  wash, a hairline of muted ink, radius 4 — `⌘K` (`AppKeyHint.command('K')`
  writes `Ctrl K` off Apple's systems), `/`, `↑`, `↓`, `↵`, `esc`. It says
  which key does something; it is never the thing to press.
- **Empty and error states** (`AppEmptyState`, `AppEmptyState.error`) — an
  icon on a 64 px raised square (tomato sticker for errors), a `titleLarge`
  title, one sentence that says what to do, at most one action. Centered, ≤ 440
  wide, scrolls if the space is short; in a sliver list put it in
  `SliverFillRemaining(hasScrollBody: false)`.
- **Code blocks** (`AppCodeBlock`) — a raised sheet: a wash header across
  the whole block with the language as a yellow stamp at its start (at most
  a third of it), the file name in `data` style, and Copy at its end (it
  turns into "Copied" with a check for 2 s; an icon button when the header
  is narrow) — at every width, however long a line of the code; the code in JetBrains Mono 13.5 with syntax colors from the tone
  inks (keywords info blue and bold, strings positive green, numbers conflict
  pink, types caution, comments muted, meta negative), all ≥ 4.5:1; long lines
  scroll sideways with a scrollbar, nothing wraps; selectable. Unknown
  languages (mermaid, text) show as plain text.
- **Docs Markdown** (`AppMarkdownStyle`) — `prose` paragraphs, which flow
  to the column: a line break in the source is CommonMark's soft break, a
  space (two spaces or a backslash at a line's end make a hard one; code
  keeps its lines); h1
  `headlineLarge` with an ink rule under it, h2 `headlineSmall` with a hairline
  rule and 24 of space above, h3 `titleLarge`, h4–h6 titles; inline code in
  mono on the wash; links in the link blue, underlined; bullets are small ink
  squares (hollow at the second level, a dash at the third), numbers in mono;
  fenced code as `AppCodeBlock`; tables in an `AppTableFrame` (2 px outline,
  wash header row, hairline rules, cells wrap at 320, the table scrolls
  sideways when wider than the column); every blockquote is an `AppCallout`
  toned by its first word (Important / Warning / Caution → caution, Note /
  Info → info, Tip → positive, Danger → negative, anything else a plain note);
  `---` is a 2 px ink rule. Pass `onLinkTap` to route the docs' own
  `./page.md#anchor` links.
- **Callouts** (`AppCallout`) — a calm box (sheet, 2 px outline, no shadow)
  with a small tone sticker for the icon, so a long note stays readable in
  both themes.
- **The search mark** (`AppSearchMark`) — a matched `SearchSegment` is drawn
  with the highlighter: yellow behind sticker ink, one weight bolder; the rest
  plain. `AppSearchMark.span` for a `Text.rich` of your own.
- **Scenario results** (`AppResultRow`) — a card per scenario: the id in mono,
  the title, a stamp with the verdict (NOT RUN putty, RUNNING sky with a
  spinner, PASS lime, FAIL tomato), "Expected: …", the evidence in mono on a
  wash with a 4 px bar (tomato for a fail), and "Run S3" — always there,
  disabled while it or another runs, with its own spinner while it runs.
  RUNNING is settled: a quick run goes from one verdict to the next, its
  evidence kept meanwhile; the verdict keeps the room of the widest. A
  screen reader, and a test, hear "S3 result: PASS".
- **Pager** (`AppPager`) — pages with one on screen at a time: the records
  of a sync run, a page each. A bar over the page: the previous and next
  arrows (`IconButton`s with tooltips, disabled at the ends), a small ink
  square per page up to twelve (the current one filled) and `2 of 4` in
  `data` style; past twelve only the words. The page turns with the arrows,
  a swipe, ← and → (Home, End) while the pager has the focus — it shows the
  focus ring around the squares; it can take the focus when it appears. The
  next page slides in a little from its side and fades over `base`, at once
  with reduced motion; the surface around follows its height
  (`AppAnimatedBody`). The page on screen is the caller's — a route's query
  in the app (`?op=`), so a link or a refresh opens it. A screen reader hears
  one control that increases and decreases: "Operation, 2 of 4".
- **Table sections** (`AppTableSection`, `AppTableRow`, `AppTableNote`) — a
  table of the device's database, row by row: the demo's Tables page. A
  section is a raised sheet (it holds buttons) with a wash head under a 2 px
  ink rule: the table's name in mono bold, its row count in `data` style,
  its badges as stamps (a strategy in pink with the merge icon, a feature in
  yellow), one sentence, then each feature it shows as a line with its name
  in bold, then the table's own buttons (compact, wrapping). Its rows lie
  under the head with hairlines between; a table without rows says so in a
  sentence. A row is at least 44 tall: an optional leading (a checkbox, a
  colour), the value as the title (struck through and muted when deleted),
  its version and its device under it in `data` style and stamps, and the
  sync chip at the end of the title's line — at most half of it, so a long
  chip ellipsizes rather than pushing the title off a phone. Under the row
  come its notes and its buttons. A child row hangs `spaceLg` further in per
  level (a checklist's items). A note is the wash with a 4 px bar in its
  tone's text colour at its start (ink for neutral): its label in the
  eyebrow's capitals ("THE SERVER, AT 14:03:12", "SEND NOW · 14:03:20"),
  the text in `bodySmall` ink, an action at its end ("See the run"). A peek
  that takes the pending delay shows the loading stamp in the note's place
  (`AppPending`); the section's edge follows a note that comes or goes
  (`AppAnimatedBody`).
- **Choices** (`AppChoiceCard`) — one of a few options with what it holds:
  "LOCAL" / "SERVER" in the merge editor, a user on the sign-in screen.
  Selected is the yellow sticker with a checked square and a 2 px shadow;
  `busy`, the work it started showing, a spinner in its square.
- **Logo** (`AppLogo`) — the mark (two sheets, the yellow copy drifted) and the
  package name in JetBrains Mono Bold, "sync_drift" under the highlighter.
  `AppLogo()` stacks the name for the masthead, `AppLogo.hero()` prints it on
  one line, `AppLogo.mark()` is the mark alone. The same mark as a file, for
  a favicon or the web manifest, is `assets/design/logo/mark.svg` (not a
  Flutter asset, so it costs the bundle nothing).
- **Hero diagram** (`AppSyncDiagram`) — the old site's animation in this print:
  a device and a server (or a phone, a tablet and a laptop) as raised boxes,
  joined by ink lines with arrowheads; square packets travel on them —
  yellow up (push), lime down (pull) — with the old timings (3 s cycles, 1 s
  apart; 3–4 s per device in the multi scene); a legend under it. One ticker;
  still with reduced motion.
- **Section headers** (`AppSectionHeader`) — like a newspaper's: a 2 px ink
  rule, an optional eyebrow, the title in `headlineSmall`, a muted subtitle.
  `dense` is a list group's head: `titleSmall`, the count in mono, a hairline.
- **The demo's window** (`AppWindow`, `AppTabStrip`, `AppSidebar`,
  `AppWindowBottomBar`) — see "The demo's window" under Layout. In the gallery
  at 1440, 900 and 390 wide and maximized, with twelve tabs: try the tabs, the
  sidebar's foot and the window buttons.
- **Windows side by side** (`AppWindowRow`, `AppWindowSwitcher`) — see
  "Windows side by side" under Layout. In the gallery at 1440 (three), 900
  (two and the switcher) and 390 (one and the switcher): try "New device",
  close, maximize and the switcher.
- **Menus** (`AppMenu`, `AppMenuSheetList`, and `AppDestination.menu` for a
  navigation item) — see "Menus" under Layout. In the gallery: a card with a
  menu (right-click, long-press, the menu key), a button that opens one, and
  the sheet's body.

### The demo's screens in these parts

| Screen part | Build it with |
|---|---|
| The demo's frame | One `AppWindow` per device from the `/app` layout route, side by side in an `AppWindowRow` when there are several: `leading` = the device stamp, `trailing` = the user pill and the status pill, `onNew` = "New device", `AppTabStrip` (the sections pinned, opened todos and notes closable, `dirty` while a form holds unsaved edits), `AppSidebar` / `AppWindowBottomBar` with each section's pending and conflict counts. |
| Item sync chip | `AppStatusChip`: synced → `synced`; only on this device / changes not sent / delete not sent → `queued` with those words; waiting to retry → `retrying`; stuck → `error`, "Stuck"; conflict → `conflict`, "Conflict — needs your decision". `tooltip`: the state's explanation; `onTap`: the item's sync sheet route. |
| App bar sync summary | `AppStatusPill` (idle + connected → `online`, syncing → `syncing`, error → `error`, connection switched off → `offline`; `pending`) and an `IconButton` for the log. Conflicts waiting: an `AppStamp('2 conflicts', tone: AppTone.conflict)`. |
| Todo / note rows | `AppListRow` in a sliver list: checkbox leading, title (struck through and muted when done), description subtitle, `meta` = the sync chip, the due date as an `AppStamp` with `LucideIcons.calendar` (tomato overdue, orange today, putty later) and the priority as a stamp ("P1" tomato … "P5" putty), trailing delete `IconButton`. |
| Todo / note form | A sheet route with `AppSheetLayout`: `TextField`s, the priority as a `SegmentedButton`, the due date through the themed date picker, Save as the `FilledButton`. |
| Conflict | A sheet route, `dismissible: false`, `AppSheetLayout`: the fields side by side with an `AppStamp('Changed', tone: AppTone.caution)` on each that differs; the merge editor as pairs of `AppChoiceCard` (LOCAL / SERVER) per field; actions "Use server" (`OutlinedButton`), "Apply merge" or "Use local" (`FilledButton`). A deleted-here conflict asks one question with "Keep their version" / "Delete anyway" (`AppButtonStyles.danger`). |
| Sync panel, item sheet | Sheet routes with `AppSheetLayout`: switches as `SwitchListTile`, intervals as `ChoiceChip`s, reasons as `AppCallout`, queued operations as flat `AppCard`s with times in `data` style. |
| Lab experiments | `AppCard` per experiment (armed: `tone: AppTone.accent` and an "Armed" stamp); "Do this" / "You should see" / "What must not happen" as icon lines, the last in the negative text color. |
| Scenario runners | A summary line, a "Run all" `FilledButton` and a "Reset the scratch database…" `OutlinedButton` (off while a scenario runs; a dialog route over the page, `/app/lab/<list>/reset`, `/app/tables/reset`), then `AppResultRow`s. |
| Search | The search `TextField`, kinds as `ChoiceChip`s, sort as a `SegmentedButton`, channels as `FilterChip`s, the result line in `data` style, hits as `AppListRow` with `AppSearchMark`, groups under dense `AppSectionHeader`s with their counts. |
| Sign-in | `AppLogo`, a `headlineSmall` question, the users as `AppChoiceCard`s ("data on this device" as the value), "Another name" `TextField`, "Sign in" `FilledButton`; a failure as a negative `AppCallout`. |
| Tables | `/app/tables`, an item tab of the "Look inside" part (its section the Sync log). The groups (Conflicts, Relations, Transport, Writing) as `AppSectionHeader`s with a subtitle; a table each as an `AppTableSection` (badges: its strategy or its features; features: a line each with the case id); its rows as `AppTableRow`s with the item's `AppStatusChip` (the session's chips; the readings their own: "Waiting to be sent", "Retrying at 14:02:07", "Refused 1 of 5"), the device as a stamp ("THIS DEVICE", or the device's id in sky); a change here and a change elsewhere ("Rename here" / "Rename elsewhere", "+1 here" / "+2 elsewhere") and "Ask the server" as compact buttons under each row; the peek and the last run's story as `AppTableNote`s ("See the run" opens the run's sheet at that record). `?table=` opens the page at that table. |
| Sync log | A dense `AppListRow` per run, newest first: what started it as the leading icon and the title ("Sync", "Live update", …), the counts as the subtitle, the time and how long it took in `data` style (a running run: `AppLoadingStamp`, settled), stamps for a failure and conflicts; `AppEmptyState` when empty. A `SegmentedButton` switches to every line (the level as a leading icon in its tone's text color). A run opens a sheet route: stamps and a sentence for what started it, then an `AppPager` of its records — a verdict stamp, the story in plain words, and a row per field with a winner stamp (Yours, Server, Merged, Same, Arrived) and why. |

## Accessibility

- **Contrast**: every text role ≥ 4.5:1 on every surface it is used on, in both
  themes; outlines, the focus ring and the shadow ≥ 3:1 against the page (the
  tables above; asserted in `test/design/contrast_test.dart`). Color is never
  the only signal: every state also has an icon and words.
- **Focus**: every control shows a 3 px focus-blue ring (`AppColors.focus`) —
  buttons, chips, cards, rows, the pill. Nothing removes it, and **the ring
  never changes what is built**: it is a foreground decoration that is there
  either way, drawn or not (`AppDecorations.focusRing`) — one that came and
  went rebuilt what it was drawn over, and a row's Delete, a card's button,
  the row itself lost the focus the moment they took it, the ring left
  behind (QA round 4, N18, N19). For the same reason a list keeps a row by its
  key as rows arrive above it (`findChildIndexCallback`): the live log grows
  while a line's sheet is open. **A route over
  the page keeps the keyboard while it is on top** — every sheet, dialog and
  the palette (`AppRouteFocusTrap`, built into `AppSheetRoute`, the dialog
  route and `AppPaletteRoute`): the focus is in it from its first frame,
  whether a tap pushed it or a link or a refresh brought it; Tab and
  Shift+Tab go round inside it (a closed loop — on the web a route would
  otherwise let the browser walk the page under the barrier); Esc closes it
  wherever the focus is in it (a dialog that is not dismissible waits for
  its answer); the page beneath never takes the focus back while it is
  there. Once it closes it gives the focus back to what opened it
  (`AppFocusReturn`), so the keys — ⌘K, Alt+W — work at once, with no click
  first; and a page whose focus is lost altogether (the browser's focus left
  it) still answers the site's keys (`LostFocusKeys` in the app). **With the
  accessibility tree on** a click focuses the element under the pointer, and
  when that element goes — covered by the route it opened, or closed with
  one — the view loses the focus and Flutter parks it where no key is heard:
  while the page keeps the browser's focus (`AppPageFocus`, the web's
  `document.hasFocus()`), the route on top takes it back, and a route that
  closed gives it back to its opener, also when the browser says so a turn
  later. **The browser's own focus follows** (QA round 4, N31, N18): a sheet
  is a modal dialog to assistive technology — its node, built by the trap
  (`AppRouteFocusTrap.asDialog`), takes the focus as the sheet takes it, so
  the browser's focus and a screen reader are in the sheet before the first
  Tab (a dialog's route gives its title the focus by itself); and it is back
  on the opener's element once the route is gone, and stays there: **what
  shows over the page never moves its elements** — a move blurs the one
  with the browser's focus (a tooltip's box is out of the tree, above). The
  contract is tested both ways (`test/app/focus_contract_test.dart` with a
  model of the browser that moves its focus as the web engine does — a
  removed element, a moved one — and, opened by a tap, the pointer resting
  on the opener, `test/helpers/web_a11y.dart`;
  `test/app/focus_browser_test.dart` and `tooltip_semantics_test.dart` with
  the browser telling the page of a lost focus at once, a turn later, or
  never). **Every Tab stop is an element the browser's focus can be on,
  with a name** (`test/app/tab_stops_test.dart` walks the app's surfaces
  with Tab): a tappable piece is `MergeSemantics` → `Semantics(button,
  label, tooltip)` → its pressable, with only what it draws under
  `ExcludeSemantics` — the ink well's tap, focus action and focus merge into
  the one named node (the status pill and chip, the search trigger, a
  switcher's device, a toast's ×; QA rounds 5–6, N35, N39); a control that
  must leave its own node out (the user pill over its chip) tells its focus
  — `focusable`, `focused`, `onFocus` — and its tap on the node it keeps. A
  gesture detector that only adds a menu to something says nothing but a
  long-press on that thing's node (N42). Selectable text is no Tab stop:
  `AppSelectionArea`, never Flutter's `SelectionArea` (a stop with no
  node) — nor is the platform view the web lays under its text for the
  browser's context menu, which the area takes out of the Tab order as it
  appears (QA round 7, N46: a nameless first stop on every docs page).
  **Tab's walk** (QA round 7, N46–N50; `test/app/tab_order_test.dart` walks
  a docs page at 1440×900 and 1440×1200 with the browser model,
  `test/design/focus_traversal_test.dart` each piece against Flutter's
  defaults): `AppFocusTraversal`, at the app's root, gives every group one
  policy — the frame's regions in their order (above, "The frame"), reading
  order inside them, over what is laid out on screen (an item a list keeps
  alive off stage is no stop) — and **every stop a press lands on is
  scrolled into view from whichever side it is on** (Flutter's own scrolls
  only for a stop on the press's side: presses landed on stops above or
  below the viewport, nothing on screen focused). A traversal group is an
  `AppFocusRegion` or an `AppLazyTraversal`, never a `FocusTraversalGroup`
  with Flutter's default policy, which scrolls the default way. **A lazily
  built scroll view whose stops can lie further apart than its cache extent
  is built through `AppLazyTraversal`** (the docs page): Flutter's traversal
  knows only the stops that are built, and went from the few at the top of
  an article to its footer. Tab goes round the app, a closed loop: on the
  web it never leaves the Flutter view for the browser's own controls —
  **and a press with nowhere else to go is still handled**: in a sheet with
  one stop Flutter called the key not handled, and the browser's own Tab
  walked out of the sheet onto the masthead under it, where Esc no longer
  closed it (N51).
- **Targets**: 44 px minimum for everything tappable (`AppTokens.minTarget`;
  Material's padded tap target makes buttons 48). Small visuals like chips keep
  their size and take a 44 px hit area.
- **Text size**: nothing has a fixed text height; every component is tested at
  320 px wide with text at 1.5×. Long words ellipsize in chips and stamps,
  wrap elsewhere.
- **Reduced motion**: see Motion.
- **Semantics**: toasts are live regions; chips, the pill and result stamps
  read as one sentence ("S3 result: PASS", "Syncing, 3 waiting"); section
  headers are headers; the logo reads as the package name. The site's
  navigation — the rail, the docs' pages, "On this page" — reads as buttons,
  the one on screen selected; a page's headings are headings at their level.
  A section's body is a semantics container of its own (a navigator's page
  lies over a modal barrier, which hides what was painted before it in the
  same container). A key hint is for the eyes: a screen reader does not
  read it. A tab that is not on screen is not read. **Every visible text is
  in a node of its own, or of its row — never a whole section in one**: a
  table section (`AppTableSection`) is a group whose name is a heading of
  its own (level 3) and whose rows are a node each (QA round 5, N37: a
  section was one `<header>` landmark named by all it said). **No field
  autofills** (`autofillHints: null` on every `TextField`): a field that
  asked for it left its last value behind in a hidden form, with a Submit,
  which the tree showed (QA round 5, N38).

## What the app root needs

```dart
void main() {
  AppFonts.registerLicenses();
  runApp(ToastProvider.create(child: const App())); // zentoast
}

MaterialApp.router(
  theme: AppTheme.light(),
  darkTheme: AppTheme.dark(),
  themeMode: …,
  scrollBehavior: const AppScrollBehavior(),              // scrollbars everywhere
  builder: (context, child) => AppFocusTraversal(         // how Tab goes round
    child: AppToastLayer(child: child!),                  // where toasts appear
  ),
  routerConfig: …,
);
```

- `AppFocusTraversal` goes around everything the builder builds: the app's
  traversal policy for every group — the navigators take it from the group
  around them — and the closed loop Tab goes round in (Accessibility).

- `ToastProvider.create` around the app is zentoast's provider;
  `AppToastLayer` uses it, or makes one when there is none. The layer must be
  in `MaterialApp.builder` (under the theme, over the navigator) — without it
  `AppToast.show` falls back to a snack bar.
- `AppScrollBehavior` shows scrollbars on every platform and in both
  directions (always visible on desktops, while scrolling on phones) and keeps
  Material's physics, which stupid_simple_sheet relies on. Do not put another
  `ScrollConfiguration` inside a sheet.
- A notch of a mouse wheel glides for 200 ms instead of jumping; notches on
  the way turn the glide from where the page is, at the speed it has, and
  the pointer stays live while it glides (a click or a hover reaches what is
  under it). What may be a trackpad — a step under 32 px, or a stream of steps
  of changing sizes, which is what Firefox reports a trackpad as — lands at
  once, as do Shift, horizontal steps and every step with reduced motion.
- Sheet routes: `StackTransition.custom(builder: …, pageBuilder: (context,
  key, child) => AppSheet.page(key: key, child: child))` on a route that mixes
  in `RouteTransition`; dialog routes the same with `AppDialog.page`, palette
  routes with `AppPalettePage(key: key, child: child)`. A sheet page that is
  there when the navigator is built (after a refresh) opens without
  animation, fully open.
- The `assets:` list in `pubspec.yaml` already holds the fonts' license texts;
  add other assets to the same list.

## Before a screen is done

- [ ] No `Color(…)`, `Colors.*` (but `transparent`), font size, font family,
      or literal number for padding, gap or radius in the screen: only
      `AppTokens`, `AppColors.of`, the text theme, `AppTypography.of`.
- [ ] Icons are `LucideIcons.*` (default weight), sized from `AppTokens.icon*`;
      an icon button is an `AppIconButton`, with its tooltip; any other
      tooltip is an `AppTooltip`.
- [ ] With the accessibility tree on: every Tab stop is an element the
      browser's focus follows, and named (the screen is in
      `tab_stops_test`); every text is read in a node that is not a whole
      section; a text field passes `autofillHints: null`; selectable text is
      an `AppSelectionArea`.
- [ ] At a real window's height, Tab and Shift+Tab from a fresh load go
      through the frame's regions in order and reach every stop, each in
      view when it has the focus (a long page: `tab_order_test`); a lazily
      built list with stops far apart is an `AppLazyTraversal`.
- [ ] Looked at 320, 390, 900 and 1440 wide, light and dark, and at 1.5× text:
      nothing overflows, nothing is cut without an ellipsis.
- [ ] Every tappable thing is ≥ 44 px and shows the focus ring from the
      keyboard.
- [ ] Hover, focus, selection and a new state change colors, never sizes:
      no weight, family, outline width, padding or text that comes and
      goes — or its room is kept (a transparent outline, a hidden keycap
      that keeps its size). Nothing next to it moves.
- [ ] Loading, empty and error states exist (`AppEmptyState`,
      `AppEmptyState.error`), and loading goes through the transient-state
      widgets: `AppPending` / `LoadableView` for what is read, `AppSettled`
      for a transient word, `AppPendingBuilder` or `AppBusyButton` with
      `AppButtonProgress` for a button that waits. No spinner of the
      screen's own, nothing under or beside a button, no "…ing" label that
      changes a button's width; a surface that changes height animates.
- [ ] Item sync state is an `AppStatusChip`, connection state the
      `AppStatusPill`, verdicts `AppStamp`s.
- [ ] A form, a pick list or a decision is a route — a sheet
      (`AppSheet.page`), a dialog (`AppDialog.page`) or a palette
      (`AppPalettePage`) — pushed over the page on screen; every sheet has a
      way out.
- [ ] Toasts only for results nobody must act on; destructive actions are
      confirmed with `AppButtonStyles.danger`.
- [ ] Lists keep room for shadows (padding ≥ `shadowMd` right and below, gaps
      ≥ `spaceSm`), rows are `AppListRow` or cards.
- [ ] No animation of your own; checked with reduced motion.
- [ ] A demo screen lives in the window's body: no masthead, rail, bottom bar
      or toast layer of its own, and it lays out for `MediaQuery.sizeOf` — the
      window's body — not for the browser. On a phone the site's bottom bar
      is not under the window's.
