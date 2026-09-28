/// The syntax highlighter of `AppCodeBlock`: markdown_widget's
/// `highLightSpans`, which is highlight.js's Dart port with all of its 190
/// languages — more than a million bytes of the web build, a fifth of the
/// app.
///
/// `code_block.dart` imports it `deferred as highlighter`: on the web it is
/// a part of its own, downloaded the first time a code block is on screen,
/// and the block shows its code in plain ink until it is there.
library;

import 'package:flutter/painting.dart';
import 'package:markdown_widget/markdown_widget.dart' show highLightSpans;

/// [code] in [language], each token in the style [theme] gives its
/// highlight.js class.
List<InlineSpan> highlight(
  String code, {
  required String language,
  required Map<String, TextStyle> theme,
}) => highLightSpans(code, language: language, theme: theme);
