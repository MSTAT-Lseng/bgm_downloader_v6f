// BgmURLRewrite
// Unit tests for URLRewriteRule, URLRewriteEngine, and URLRewriteStore.

import 'dart:io';

import 'package:bgm_downloader/modules/BgmURLRewrite/BgmURLRewrite.dart';
import 'package:cupertino_ui/cupertino_ui.dart' show CupertinoTextField;
import 'package:flutter_test/flutter_test.dart';
import 'package:liquid_glass_widgets/liquid_glass_widgets.dart';
import 'package:material_ui/material_ui.dart';

void main() {
  late Directory tempDir;

  setUp(() {
    tempDir = Directory.systemTemp.createTempSync('bgm_url_rewrite_test_');
  });

  tearDown(() {
    if (tempDir.existsSync()) {
      tempDir.deleteSync(recursive: true);
    }
  });

  URLRewriteStore makeStore({
    List<URLRewriteBuiltInRule> builtInRules = const <URLRewriteBuiltInRule>[],
    File? file,
    DateTime Function()? now,
  }) {
    final target =
        file ??
        File('${tempDir.path}${Platform.pathSeparator}url-rewrite-rules.json');
    final store = URLRewriteStore(
      file: target,
      builtInRules: builtInRules,
      now: now,
    );
    addTearDown(store.dispose);
    return store;
  }

  test('first match wins', () {
    final store = makeStore();
    store.addRule(
      name: 'second',
      originalURLPattern: r'^https://example\.com/',
      replacementURL: 'https://second.example.com/',
      version: 1,
    );
    store.addRule(
      name: 'first',
      originalURLPattern: r'^https://example\.com/',
      replacementURL: 'https://first.example.com/',
      version: 1,
    );

    final output = store.rewrittenURL(Uri.parse('https://example.com/a'));
    expect(output.toString(), 'https://first.example.com/a');
  });

  test(
    'capture group replaces only first match and handles optional/escaped \$',
    () {
      final store = makeStore();
      store.addRule(
        name: 'capture',
        originalURLPattern: 'foo=([0-9]+)',
        replacementURL: r'bar=$1',
        version: 1,
      );
      expect(
        store
            .rewrittenURL(Uri.parse('https://example.com/?foo=1&foo=2'))
            .toString(),
        'https://example.com/?bar=1&foo=2',
      );

      final apiStore = makeStore(
        file: File('${tempDir.path}${Platform.pathSeparator}api.json'),
        builtInRules: URLRewriteBuiltInRules.all,
      );
      expect(
        apiStore.rewrittenURL(Uri.parse('https://api.bgm.tv')).toString(),
        'https://bgmapi.anibt.net',
      );
      expect(
        apiStore
            .rewrittenURL(Uri.parse('https://api.bgm.tv/calendar'))
            .toString(),
        'https://bgmapi.anibt.net/calendar',
      );

      final escapedResult = URLRewriteEngine.rewrite(
        Uri.parse('https://example.com/item'),
        rules: <URLRewriteRule>[
          URLRewriteRule(
            name: 'escaped',
            originalURLPattern: r'^https://example\.com/item$',
            replacementURL: r'https://cdn.example.com/\$1',
          ),
        ],
      );
      expect(escapedResult.url.toString(), r'https://cdn.example.com/$1');
    },
  );

  test('empty replacement is skipped and next rule matches', () {
    final store = makeStore();
    store.addRule(
      name: 'fallback',
      originalURLPattern: r'^https://example\.com/',
      replacementURL: 'https://fallback.example.com/',
      version: 1,
    );
    store.addRule(
      name: 'empty',
      originalURLPattern: r'^https://example\.com/',
      replacementURL: '   ',
      version: 1,
    );

    expect(
      store.rewrittenURL(Uri.parse('https://example.com/path')).toString(),
      'https://fallback.example.com/path',
    );
  });

  test('invalid result returns original URL and stops matching', () {
    final store = makeStore();
    store.addRule(
      name: 'fallback',
      originalURLPattern: r'^https://example\.com/.*',
      replacementURL: 'https://fallback.example.com/',
      version: 1,
    );
    store.addRule(
      name: 'bad-output',
      originalURLPattern: r'^https://example\.com/.*',
      replacementURL: 'not a valid url with spaces',
      version: 1,
    );

    final original = Uri.parse('https://example.com/ok');
    expect(store.rewrittenURL(original), original);
  });

  test(
    'addRule inserts at top, validates fields, and rejects duplicate names',
    () {
      final store = makeStore();
      store.addRule(
        name: 'one',
        originalURLPattern: 'a',
        replacementURL: 'https://a.example',
        version: 1,
      );
      store.addRule(
        name: 'two',
        originalURLPattern: 'b',
        replacementURL: 'https://b.example',
        version: 1,
      );
      expect(store.listRules().map((r) => r.name).toList(), <String>[
        'two',
        'one',
      ]);

      expect(
        () => store.addRule(
          name: 'one',
          originalURLPattern: 'c',
          replacementURL: 'https://c.example',
          version: 1,
        ),
        throwsA(const URLRewriteStoreError.duplicateName('one')),
      );
      expect(
        () => store.addRule(
          name: '  ',
          originalURLPattern: 'c',
          replacementURL: 'https://c.example',
          version: 1,
        ),
        throwsA(const URLRewriteStoreError.emptyName()),
      );
      expect(
        () => store.addRule(
          name: 'empty-pattern',
          originalURLPattern: ' ',
          replacementURL: 'https://c.example',
          version: 1,
        ),
        throwsA(const URLRewriteStoreError.emptyPattern()),
      );
      expect(
        () => store.addRule(
          name: 'bad-regex',
          originalURLPattern: '[unclosed',
          replacementURL: 'https://c.example',
          version: 1,
        ),
        throwsA(isA<InvalidRulePatternError>()),
      );
      expect(
        () => store.addRule(
          name: 'bad-version',
          originalURLPattern: 'c',
          replacementURL: 'https://c.example',
          version: -1,
        ),
        throwsA(const URLRewriteStoreError.invalidVersion()),
      );
    },
  );

  test('built-in rule protection allows editing only replacementURL', () {
    const builtIn = URLRewriteBuiltInRule(
      name: 'builtin',
      originalURLPattern: r'^https://old\.example/',
      replacementURL: 'https://new.example/',
      version: 1,
    );
    final store = makeStore(
      builtInRules: const <URLRewriteBuiltInRule>[builtIn],
    );
    final rule = store.listRules().first;

    expect(
      () => store.deleteRule(rule.id),
      throwsA(const URLRewriteStoreError.builtInRuleNotDeletable()),
    );
    expect(
      () => store.updateRule(
        id: rule.id,
        name: 'renamed',
        originalURLPattern: rule.originalURLPattern,
        replacementURL: rule.replacementURL,
        version: rule.version,
      ),
      throwsA(const URLRewriteStoreError.builtInRuleFieldLocked()),
    );

    store.updateRule(
      id: rule.id,
      name: rule.name,
      originalURLPattern: rule.originalURLPattern,
      replacementURL: '',
      version: rule.version,
    );
    expect(store.listRules().first.replacementURL, '');
  });

  test('built-in sync adds new at top, upgrades newer, converts collision, and removes missing', () {
    final file = File('${tempDir.path}${Platform.pathSeparator}sync.json');
    const v1 = <URLRewriteBuiltInRule>[
      URLRewriteBuiltInRule(
        name: 'keep',
        originalURLPattern: 'keep1',
        replacementURL: 'https://k1.example',
        version: 1,
      ),
      URLRewriteBuiltInRule(
        name: 'remove',
        originalURLPattern: 'rem',
        replacementURL: 'https://r.example',
        version: 1,
      ),
    ];
    final store = makeStore(builtInRules: v1, file: file);
    store.addRule(
      name: 'collide',
      originalURLPattern: 'user-pattern',
      replacementURL: 'https://user.example',
      version: 10,
    );
    expect(store.listRules().map((r) => r.name).toList(), <String>[
      'collide',
      'keep',
      'remove',
    ]);

    const v2 = <URLRewriteBuiltInRule>[
      URLRewriteBuiltInRule(
        name: 'added',
        originalURLPattern: 'add',
        replacementURL: 'https://a.example',
        version: 1,
      ),
      URLRewriteBuiltInRule(
        name: 'keep',
        originalURLPattern: 'keep2',
        replacementURL: 'https://k2.example',
        version: 2,
      ),
      URLRewriteBuiltInRule(
        name: 'collide',
        originalURLPattern: 'builtin-pattern',
        replacementURL: 'https://builtin.example',
        version: 1,
      ),
    ];
    final reloaded = makeStore(builtInRules: v2, file: file);
    final rules = reloaded.listRules();
    expect(rules.map((r) => r.name).toList(), <String>[
      'added',
      'collide',
      'keep',
    ]);
    expect(rules[1].isBuiltIn, isTrue);
    expect(rules[1].originalURLPattern, 'builtin-pattern');
    expect(rules[1].version, 1);
    expect(rules[2].originalURLPattern, 'keep2');
    expect(rules[2].replacementURL, 'https://k2.example');
    expect(rules[2].version, 2);
  });

  test('importRules handles insert, update, skip, and invalid entries', () {
    const builtIn = URLRewriteBuiltInRule(
      name: 'builtin',
      originalURLPattern: r'^https://b\.example/',
      replacementURL: 'https://b2.example/',
      version: 1,
    );
    final store = makeStore(
      builtInRules: const <URLRewriteBuiltInRule>[builtIn],
    );
    store.addRule(
      name: 'user-update',
      originalURLPattern: 'old',
      replacementURL: 'https://old.example',
      version: 2,
    );
    store.addRule(
      name: 'user-skip',
      originalURLPattern: 'keep',
      replacementURL: 'https://keep.example',
      version: 5,
    );

    final summary = store.importRules(<URLRewriteRule>[
      URLRewriteRule(
        id: 'ignored-id',
        name: 'brand-new',
        originalURLPattern: 'new',
        replacementURL: 'https://new.example',
        version: 1,
        isBuiltIn: true,
      ),
      URLRewriteRule(
        name: 'brand-new',
        originalURLPattern: 'dup',
        replacementURL: 'https://dup.example',
        version: 9,
      ),
      URLRewriteRule(
        name: 'user-update',
        originalURLPattern: 'newer',
        replacementURL: 'https://newer.example',
        version: 3,
      ),
      URLRewriteRule(
        name: 'user-skip',
        originalURLPattern: 'older',
        replacementURL: 'https://older.example',
        version: 4,
      ),
      URLRewriteRule(
        name: 'builtin',
        originalURLPattern: 'hack',
        replacementURL: 'https://hack.example',
        version: 99,
      ),
      URLRewriteRule(
        name: 'bad',
        originalURLPattern: '[invalid',
        replacementURL: 'https://bad.example',
        version: 1,
      ),
    ]);

    expect(
      summary,
      const URLRewriteImportSummary(
        inserted: 1,
        updated: 1,
        skipped: 2,
        invalid: 2,
      ),
    );
    final byName = <String, URLRewriteRule>{
      for (final rule in store.listRules()) rule.name: rule,
    };
    expect(byName['brand-new']!.isBuiltIn, isFalse);
    expect(byName['brand-new']!.id, isNot('ignored-id'));
    expect(byName['user-update']!.version, 3);
    expect(byName['user-update']!.originalURLPattern, 'newer');
    expect(byName['user-skip']!.version, 5);
    expect(byName['builtin']!.version, 1);
  });

  test('moveRule reorders priority, persists, and emits onDidChange', () async {
    final file = File('${tempDir.path}${Platform.pathSeparator}move.json');
    final store = makeStore(file: file);
    var changes = 0;
    final sub = store.onDidChange.listen((_) => changes++);
    addTearDown(sub.cancel);

    store.addRule(
      name: 'first',
      originalURLPattern: 'a',
      replacementURL: 'https://a.example',
      version: 1,
    );
    store.addRule(
      name: 'second',
      originalURLPattern: 'b',
      replacementURL: 'https://b.example',
      version: 1,
    );
    store.moveRule(from: 1, to: 0);
    await Future<void>.delayed(Duration.zero);

    expect(store.listRules().map((r) => r.name).toList(), <String>[
      'first',
      'second',
    ]);
    expect(changes, 3);

    final reloaded = makeStore(file: file);
    expect(reloaded.listRules().map((r) => r.name).toList(), <String>[
      'first',
      'second',
    ]);
  });

  test('corrupt JSON file is backed up and store recovers cleanly', () {
    final file = File('${tempDir.path}${Platform.pathSeparator}rules.json');
    file.writeAsStringSync('{not valid json');

    final store = makeStore(
      file: file,
      builtInRules: URLRewriteBuiltInRules.all,
      now: () => DateTime(2026, 12, 24, 15, 30, 45),
    );

    final backup = File(
      '${tempDir.path}${Platform.pathSeparator}'
      'url-rewrite-rules.corrupt-20261224-153045.json',
    );
    expect(backup.existsSync(), isTrue);
    expect(store.listRules().length, URLRewriteBuiltInRules.all.length);
  });

  testWidgets(
    'URLRewriteListPage adds user rule and edits built-in replacement URL',
    (tester) async {
      final store = makeStore(builtInRules: URLRewriteBuiltInRules.all);
      final builtIn = store.listRules().first;

      await tester.pumpWidget(
        LiquidGlassWidgets.wrap(
          brightnessResolver: Theme.maybeBrightnessOf,
          theme: const GlassThemeData(),
          child: MaterialApp(home: URLRewriteListPage(store: store)),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text(builtIn.name), findsOneWidget);

      await tester.tap(find.bySemanticsLabel('新增规则'));
      await tester.pumpAndSettle();
      expect(find.text('新增规则'), findsOneWidget);

      await tester.tap(find.text('保存'));
      await tester.pumpAndSettle();
      expect(find.text('保存失败'), findsOneWidget);
      expect(find.text('名称不能为空'), findsOneWidget);
      await tester.tap(find.text('好'));
      await tester.pumpAndSettle();

      final addFields = find.byType(CupertinoTextField);
      await tester.enterText(addFields.at(0), '自定义规则');
      await tester.enterText(addFields.at(1), r'^https://example\.com/(.*)$');
      await tester.enterText(addFields.at(2), r'https://mirror.example/$1');
      await tester.enterText(addFields.at(3), '2');
      await tester.tap(find.text('保存'));
      await tester.pumpAndSettle();

      expect(find.text('自定义规则'), findsOneWidget);
      expect(store.listRules().first.name, '自定义规则');
      expect(store.listRules().first.version, 2);

      await tester.tap(find.text(builtIn.name));
      await tester.pumpAndSettle();
      expect(find.text('编辑规则'), findsOneWidget);
      expect(find.textContaining('内置规则不可修改名称'), findsOneWidget);

      final editFields = tester
          .widgetList<CupertinoTextField>(find.byType(CupertinoTextField))
          .toList();
      expect(editFields.length, 4);
      expect(editFields[0].enabled, isFalse);
      expect(editFields[1].enabled, isFalse);
      expect(editFields[2].enabled, isTrue);
      expect(editFields[3].enabled, isFalse);
      for (final index in const <int>[0, 1, 3]) {
        expect(editFields[index].decoration, isNotNull);
        expect(editFields[index].decoration!.color, isNull);
      }
      expect(editFields[2].contextMenuBuilder, GlassEditMenu.adaptiveBuilder);
      expect(
        editFields[2].magnifierConfiguration,
        GlassTextMagnifier.adaptiveConfiguration,
      );

      await tester.enterText(
        find.byType(CupertinoTextField).at(2),
        'https://custom.mirror.example/',
      );
      await tester.tap(find.text('保存'));
      await tester.pumpAndSettle();

      final updatedBuiltIn = store.listRules().firstWhere(
        (rule) => rule.id == builtIn.id,
      );
      expect(updatedBuiltIn.replacementURL, 'https://custom.mirror.example/');
    },
  );
}
