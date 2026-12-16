import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:muan/src/core/catalog.dart';

void main() {
  final source = File('assets/catalog/websites.json').readAsStringSync();

  test('bundled catalog has the configured sites once', () {
    final c = Catalog.parse(source);
    expect(c.sites.map((s) => s.name), [
      'SerieDay',
      '037HDD',
      'GoSeries4K',
      'Movie2FreeHD',
      'AnimeRuka',
      'YouTube',
      'YouTube Music',
      'Spotify',
      'ค้นหาเว็บ',
    ]);
    expect(c.sites.map((s) => s.id).toSet().length, c.sites.length);
    expect(c.sites.every((s) => s.url.scheme == 'https'), isTrue);
    expect(c.sites.map((s) => s.categories), [
      ['หนัง', 'ซีรี่ย์'],
      ['หนัง', 'ซีรี่ย์'],
      ['หนัง', 'ซีรี่ย์'],
      ['หนัง'],
      ['อนิเมะ'],
      ['วิดีโอ'],
      ['เพลง'],
      ['เพลง'],
      ['ค้นหา'],
    ]);
  });

  test(
    'Google is last and opens HTTPS search results in-app only for its session',
    () {
      final catalog = Catalog.parse(source);
      final google = catalog.sites.last;
      expect(google.id, 'google');
      expect(google.url.toString(), 'https://www.google.com/');
      expect(
        buildSearchUri(google, 'แมว & dog').queryParameters['q'],
        'แมว & dog',
      );
      final result = Uri.parse('https://example.org/article');
      expect(
        decideNavigation(result, catalog, siteId: 'google'),
        NavDecision.allowInApp,
      );
      expect(
        decideNavigation(result, catalog, siteId: 'youtube'),
        NavDecision.openExternal,
      );
      expect(decideNavigation(result, catalog), NavDecision.openExternal);
      for (final url in [
        'http://example.org/',
        'javascript:alert(1)',
        'intent://example.org/',
        'https://user@example.org/',
        'https:example.org',
      ]) {
        expect(
          decideNavigation(Uri.parse(url), catalog, siteId: 'google'),
          NavDecision.openExternal,
        );
      }
    },
  );

  test('Spotify search encodes a single path segment and allows login only over HTTPS', () {
    final catalog = Catalog.parse(source);
    final spotify = catalog.sites.singleWhere((site) => site.id == 'spotify');
    final uri = buildSearchUri(spotify, 'รัก / & +?#');
    expect(uri.pathSegments, ['search', 'รัก / & +?#']);
    expect(uri.query, isEmpty);
    expect(uri.fragment, isEmpty);
    expect(uri.host, 'open.spotify.com');
    expect(
      decideNavigation(
        Uri.parse('https://accounts.spotify.com/login'),
        catalog,
      ),
      NavDecision.allowInApp,
    );
    expect(
      decideNavigation(
        Uri.parse('https://accounts.spotify.com.evil.example/'),
        catalog,
      ),
      NavDecision.openExternal,
    );
    expect(
      decideNavigation(Uri.parse('http://accounts.spotify.com/'), catalog),
      NavDecision.openExternal,
    );
  });

  test(
    'Spotify OAuth stays in-app without allowing unrelated provider pages',
    () {
      final catalog = Catalog.parse(source);
      for (final url in [
        'https://www.facebook.com/v23.0/dialog/oauth',
        'https://www.facebook.com/login.php',
        'https://m.facebook.com/v23.0/dialog/oauth',
        'https://m.facebook.com/login.php',
        'https://m.facebook.com/unified/login_via/app/',
        'https://m.facebook.com/oauth2/redirect/',
        'https://m.facebook.com/privacy/consent/lite/',
        'https://m.facebook.com/dialog/consent/complete/',
        'https://m.facebook.com/checkpoint/123',
        'https://www.facebook.com/checkpoint/123',
        'https://appleid.apple.com/auth/authorize',
      ]) {
        expect(
          decideNavigation(Uri.parse(url), catalog, siteId: 'spotify'),
          NavDecision.allowInApp,
        );
        expect(
          decideNavigation(Uri.parse(url), catalog, siteId: 'youtube'),
          NavDecision.openExternal,
        );
        expect(
          decideNavigation(Uri.parse(url), catalog),
          NavDecision.openExternal,
        );
      }
      for (final url in [
        'http://www.facebook.com/v23.0/dialog/oauth',
        'https://www.facebook.com.evil.example/v23.0/dialog/oauth',
        'https://appleid.apple.com.evil.example/auth/authorize',
        'https://www.facebook.com/feed',
        'https://m.facebook.com/feed',
        'https://m.facebook.com/unified/other/',
        'https://m.facebook.com/oauth2/other/',
        'https://m.facebook.com/privacy/other/',
        'https://m.facebook.com.evil.example/v23.0/dialog/oauth',
        'http://m.facebook.com/v23.0/dialog/oauth',
        'https://www.facebook.com:444/v23.0/dialog/oauth',
        'https://user@appleid.apple.com/auth/authorize',
        'https://www.spotify.com/premium/',
      ]) {
        expect(
          decideNavigation(Uri.parse(url), catalog, siteId: 'spotify'),
          NavDecision.openExternal,
        );
      }
    },
  );

  test('categories must be a list of nonempty strings', () {
    for (final invalid in [
      'หนัง',
      [1],
      [''],
    ]) {
      final json = jsonDecode(source) as Map<String, dynamic>;
      json['sites'][0]['categories'] = invalid;
      expect(
        () => Catalog.parse(jsonEncode(json)),
        throwsA(isA<CatalogException>()),
      );
    }
  });

  test('configured search URLs encode Thai text and reserved characters', () {
    final c = Catalog.parse(source);
    final site = c.sites.singleWhere((s) => s.id == 'serieday');
    expect(
      buildSearchUri(site, 'รักนะ & 2026').toString(),
      'https://www.seriedays-z.com/search_movie/?keyword=%E0%B8%A3%E0%B8%B1%E0%B8%81%E0%B8%99%E0%B8%B0+%26+2026',
    );
    expect(
      buildSearchUri(
        c.sites.singleWhere((s) => s.id == '037hdd'),
        'a+b',
      ).toString(),
      'https://www.037hddmovie.net/?s=a%2Bb',
    );
    expect(
      buildSearchUri(
        c.sites.singleWhere((s) => s.id == 'goseries4k'),
        'test',
      ).toString(),
      'https://www.goseries4k.com/?s=test',
    );
    expect(
      buildSearchUri(
        c.sites.singleWhere((s) => s.id == 'movie2freehd'),
        'test',
      ).toString(),
      'https://movie2freehd.com/?s=test',
    );
    expect(
      buildSearchUri(
        c.sites.singleWhere((s) => s.id == 'animeruka'),
        'รัก & a+b',
      ).toString(),
      'https://animeruka.com/?s=%E0%B8%A3%E0%B8%B1%E0%B8%81+%26+a%2Bb',
    );
    expect(
      buildSearchUri(
        c.sites.singleWhere((s) => s.id == 'youtube'),
        'เพลง & a+b',
      ).toString(),
      'https://www.youtube.com/results?search_query=%E0%B9%80%E0%B8%9E%E0%B8%A5%E0%B8%87+%26+a%2Bb',
    );
    expect(
      buildSearchUri(
        c.sites.singleWhere((s) => s.id == 'youtube-music'),
        'เพลง & a+b',
      ).toString(),
      'https://music.youtube.com/search?q=%E0%B9%80%E0%B8%9E%E0%B8%A5%E0%B8%87+%26+a%2Bb',
    );
    expect(
      c.sites
          .singleWhere((s) => s.id == 'animeruka')
          .rules
          .single
          .actions
          .single
          .selectors,
      [
        '#box-side-r',
        '#box-side-l',
        '[id^="ad-group-"]',
        '#box-footer-fix',
        '.ar-adgrid',
      ],
    );
  });

  test(
    'rejects http urls, unknown actions and out-of-allowlist rule hosts',
    () {
      expect(
        () => Catalog.parse(
          source.replaceFirst(
            'https://www.seriedays-z.com/',
            'http://www.seriedays-z.com/',
          ),
        ),
        throwsA(isA<CatalogException>()),
      );
      expect(
        () => Catalog.parse(source.replaceFirst('"hide"', '"eval"')),
        throwsA(isA<CatalogException>()),
      );
      final json = jsonDecode(source) as Map<String, dynamic>;
      json['sites'][0]['rules'][0]['hosts'] = ['evil.example'];
      expect(
        () => Catalog.parse(jsonEncode(json)),
        throwsA(isA<CatalogException>()),
      );
    },
  );

  test('navigation policy keeps allowlisted https in-app only', () {
    final c = Catalog.parse(source);
    NavDecision d(String u) => decideNavigation(Uri.parse(u), c);
    expect(d('https://www.037-hdd.com/x'), NavDecision.allowInApp);
    expect(d('http://www.037-hdd.com/x'), NavDecision.openExternal);
    for (final host in [
      'youtube.com',
      'www.youtube.com',
      'm.youtube.com',
      'music.youtube.com',
    ]) {
      expect(d('https://$host/watch?v=test'), NavDecision.allowInApp);
    }
    for (final host in [
      'www.037hddmovie.net',
      'www.seriedays-z.com',
      'accounts.google.com',
      'accounts.google.co.th',
      'myaccount.google.com',
      'gds.google.com',
      'accounts.youtube.com',
    ]) {
      expect(d('https://$host/search?q=test'), NavDecision.allowInApp);
      expect(d('http://$host/'), NavDecision.openExternal);
      expect(d('https://$host.evil.example/'), NavDecision.openExternal);
    }
    expect(d('https://ads.example/'), NavDecision.openExternal);
    expect(d('intent://foo'), NavDecision.openExternal);
  });

  test('037 search form destination stays in-app', () {
    final catalog = Catalog.parse(source);
    expect(
      decideNavigation(
        Uri.parse('https://www.037-hddmovies.com/?s=test'),
        catalog,
        siteId: '037hdd',
      ),
      NavDecision.allowInApp,
    );
    expect(
      decideNavigation(
        Uri.parse('https://www.037-hddmovies.com.evil.example/?s=test'),
        catalog,
        siteId: '037hdd',
      ),
      NavDecision.openExternal,
    );
  });

  test('YouTube account verification and return stay in-app', () {
    final c = Catalog.parse(source);
    final signIn = Uri.https('accounts.google.com', '/ServiceLogin', {
      'continue': 'https://www.youtube.com/signin?next=https%3A%2F%2Fmusic.youtube.com%2F',
      'service': 'youtube',
    });
    final verification = Uri.https(
      'myaccount.google.com',
      '/verification/selfie/precollection',
      {
        'service': 'youtube',
        'next': signIn.toString(),
        'return': signIn.toString(),
      },
    );
    for (final uri in [
      verification,
      Uri.parse('https://gds.google.com/web/landing'),
      signIn,
      Uri.parse('https://accounts.youtube.com/accounts/SetSID'),
      Uri.parse('https://accounts.google.co.th/accounts/SetSID'),
      Uri.parse('https://www.youtube.com/signin'),
      Uri.parse('https://music.youtube.com/'),
    ]) {
      expect(
        decideNavigation(uri, c),
        NavDecision.allowInApp,
        reason: uri.host,
      );
    }
  });

  test('rule script only includes enabled sites', () {
    final c = Catalog.parse(source);
    final s = buildRuleScript(
      'R=__RULES__;',
      c.sites,
      (s) => s.id == 'goseries4k',
    );
    expect(s, contains('goseries4k-hide-ads'));
    final real = buildRuleScript(
      File('assets/runtime/rule_runtime.js').readAsStringSync(),
      c.sites,
      (_) => true,
    );
    expect(real, isNot(contains('__RULES__')));
    expect(c.globalRules.single.hosts, ['*']);
    final g = buildRuleScript(
      'R=__RULES__;',
      c.sites,
      (_) => false,
      globalRules: c.globalRules,
    );
    expect(g, contains('global-adgate-skip'));
    expect(s, isNot(contains('serieday-hide-ads')));
  });
}
