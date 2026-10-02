import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

/// `android/app/src/main/AndroidManifest.xml`: what Android knows of the
/// app before it runs — a release build has this manifest alone (the debug
/// and profile ones add the network for Flutter's tools) — read beside
/// `ios/Runner/Info.plist`, which says the same things to iOS.
void main() {
  late String manifest;
  late String plist;
  setUpAll(() {
    manifest = File('android/app/src/main/AndroidManifest.xml')
        .readAsStringSync();
    plist = File('ios/Runner/Info.plist').readAsStringSync();
  });

  /// The `<string>` after `<key>[key]</key>` in the plist — the first one
  /// for an array.
  String? plistString(String key) => RegExp(
    '<key>${RegExp.escape(key)}</key>\\s*(?:<array>\\s*(?:<dict>.*?)?)?'
    '<string>([^<]*)</string>',
    dotAll: true,
  ).firstMatch(plist)?.group(1);

  /// The intent filters of the activity the launcher starts.
  List<String> mainActivityFilters() {
    final activity = RegExp(
      '<activity[^>]*android:name="\\.MainActivity".*?</activity>',
      dotAll: true,
    ).firstMatch(manifest);
    expect(activity, isNotNull, reason: 'the manifest has a MainActivity');
    return [
      for (final filter in RegExp(
        '<intent-filter[^>]*>(.*?)</intent-filter>',
        dotAll: true,
      ).allMatches(activity!.group(0)!))
        filter.group(1)!,
    ];
  }

  test('a release build reaches the backend: the main manifest asks for the '
      'network, not only the debug one Flutter adds for its tools', () {
    expect(
      manifest,
      contains('<uses-permission android:name="android.permission.INTERNET"/>'),
    );
  });

  test("the app's own links open it — the scheme iOS has, from a browser "
      'too — and Flutter hands their path to the router', () {
    final scheme = plistString('CFBundleURLSchemes');
    expect(scheme, 'docsexample');
    final links = [
      for (final filter in mainActivityFilters())
        if (filter.contains('android:scheme="$scheme"')) filter,
    ];
    expect(links, hasLength(1), reason: 'one filter takes $scheme: URLs');
    expect(
      links.single,
      allOf(
        contains('<action android:name="android.intent.action.VIEW"/>'),
        contains('<category android:name="android.intent.category.DEFAULT"/>'),
        contains(
          '<category android:name="android.intent.category.BROWSABLE"/>',
        ),
      ),
    );
    expect(
      manifest,
      contains(
        '<meta-data android:name="flutter_deeplinking_enabled" '
        'android:value="true"/>',
      ),
      reason: "said as iOS's FlutterDeepLinkingEnabled says it",
    );
  });

  test("the launcher names the app as iOS's home screen does", () {
    final label = RegExp('<application[^>]*android:label="([^"]*)"')
        .firstMatch(manifest)
        ?.group(1);
    expect(label, plistString('CFBundleDisplayName'));
    expect(label, 'Docs Example');
  });
}
