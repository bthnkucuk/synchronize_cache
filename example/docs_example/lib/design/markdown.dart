/// How the docs render Markdown ([AppMarkdownStyle]) — a library of the
/// design of its own, apart from `design.dart`.
///
/// It is markdown_widget, whose code blocks bring highlight.js's 190
/// languages: a fifth of the app. The web build loads it on demand, with
/// the docs pages' renderer and the design gallery, and a library the main
/// bundle imports would bring it back into the main bundle. So `design.dart`
/// does not export it: only code that is itself loaded on demand imports
/// this file.
library;

export 'src/components/markdown.dart' show AppMarkdownStyle, AppTableFrame;
