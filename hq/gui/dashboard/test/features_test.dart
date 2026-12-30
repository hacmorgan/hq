// Widget tests for scaling by any ingredient, keeping the scale through the
// editor, copying ingredient lists, and selecting several recipes at once.

import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

import 'package:emily_dashboard/main.dart';
import 'package:emily_dashboard/recipe_model.dart';

Map<String, dynamic> _bread({int salt = 10}) => {
      'name': 'test bread',
      'ingredients': [
        {'item': 'salt', 'mass': salt},
        {'item': 'water', 'mass': 350},
      ],
      'steps': [
        'mix',
        {'step': 'into the oven at 140°C for 3 hours', 't_minus': 200},
      ],
      'variants': [
        {
          'name': 'first way',
          'ingredients': [
            {'item': 'flour', 'mass': 500, 'basis': true},
          ],
        },
        {
          'name': 'second way',
          'ingredients': [
            {'item': 'flour', 'mass': 250, 'basis': true},
          ],
        },
      ],
    };

final Map<String, dynamic> _carrots = {
  'name': 'poached carrot',
  'ingredients': [
    {'item': 'carrots', 'qty': 2, 'unit': 'ea', 'basis': true},
    {'item': 'salt', 'mass': 2},
    'bay leaf',
  ],
  'steps': [
    {'step': 'poach', 't_minus': 30},
    'glaze',
  ],
};

Finder _inDialog<T>(Finder f) =>
    find.descendant(of: find.byType(T), matching: f);

/// Captures what's copied to the clipboard.
String? _clipboard;
void _mockClipboard(WidgetTester tester) {
  _clipboard = null;
  tester.binding.defaultBinaryMessenger
      .setMockMethodCallHandler(SystemChannels.platform, (call) async {
    if (call.method == 'Clipboard.setData') {
      _clipboard = (call.arguments as Map)['text'] as String;
    }
    return null;
  });
}

Future<void> _pumpRecipe(WidgetTester tester, Map<String, dynamic> recipe,
    {ValueChanged<RecipeSettings>? onSettingsChanged}) async {
  await tester.pumpWidget(MaterialApp(
    home: Scaffold(
      body: RecipeDetailDialog(
        title: 'test',
        recipe: recipe,
        onEdit: () {},
        onSettingsChanged: onSettingsChanged,
      ),
    ),
  ));
}

void main() {
  testWidgets('scales by an ingredient picked from the amount box',
      (tester) async {
    await _pumpRecipe(tester, _bread());
    expect(find.text('flour (g)'), findsOneWidget);

    await tester.tap(find.byTooltip('scale by…'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('salt (g)').last);
    await tester.pumpAndSettle();

    await tester.enterText(find.byType(TextField), '20');
    await tester.pumpAndSettle();
    expect(find.text('×2'), findsOneWidget);
    expect(find.textContaining('1000g flour', findRichText: true),
        findsOneWidget);
    expect(find.textContaining('700g water', findRichText: true),
        findsOneWidget);
  });

  testWidgets('a recipe without a basis can still be scaled', (tester) async {
    await _pumpRecipe(tester, {
      'ingredients': [
        {'item': 'oil', 'mass': 20},
        {'item': 'vinegar', 'mass': 10},
      ],
    });
    await tester.enterText(find.byType(TextField), '60');
    await tester.pumpAndSettle();
    expect(find.textContaining('30g vinegar', findRichText: true),
        findsOneWidget);
  });

  testWidgets('copies the scaled ingredient list for the selected variant',
      (tester) async {
    _mockClipboard(tester);
    await _pumpRecipe(tester, _bread());
    await tester.tap(find.widgetWithText(ChoiceChip, 'second way'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField), '500');
    await tester.pumpAndSettle();

    await tester.tap(find.byTooltip('copy ingredient list'));
    await tester.pumpAndSettle();
    expect(_clipboard, 'flour (500g)\nsalt (20g)\nwater (700g)');
    expect(find.byIcon(Icons.check), findsOneWidget);
    await tester.pump(const Duration(seconds: 3));
  });

  testWidgets('shows a step\'s t_minus as a small chip', (tester) async {
    await _pumpRecipe(tester, _bread());
    expect(find.text('T-3h20'), findsOneWidget);
    expect(
        find.textContaining('into the oven at 140°C for 3 hours',
            findRichText: true),
        findsOneWidget);
  });

  testWidgets('keeps the scale and variant through the editor',
      (tester) async {
    var salt = 10;
    final client = MockClient((req) async {
      final path = req.url.path;
      Object? body;
      if (path == '/state') {
        body = <String, dynamic>{};
      } else if (req.method == 'PUT') {
        salt = 12;
        body = {'success': 'ok'};
      } else if (path == '/recipes') {
        body = ['bakery/bread'];
      } else if (path == '/recipe-index') {
        body = [
          {
            'path': 'bakery/bread',
            'category': 'bakery',
            'name': 'bread',
            'hasBasis': true,
            'ingredients': <String>[],
            'uses': <String>[],
          }
        ];
      } else if (path == '/recipes/bakery..bread') {
        body = {'name': 'bakery/bread', 'raw': 'x', 'recipe': _bread(salt: salt)};
      }
      return http.Response.bytes(utf8.encode(json.encode(body)), 200);
    });

    await http.runWithClient(() async {
      await tester.pumpWidget(MyApp());
      await tester.pumpAndSettle();
      await tester.tap(find.text('bakery  (1)'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('bread'));
      await tester.pumpAndSettle();

      final amount = _inDialog<RecipeDetailDialog>(find.byType(TextField));
      await tester.tap(find.widgetWithText(ChoiceChip, 'second way'));
      await tester.pumpAndSettle();
      await tester.enterText(amount, '750');
      await tester.pumpAndSettle();
      expect(find.textContaining('30g salt', findRichText: true),
          findsOneWidget);

      await tester.tap(find.text('edit'));
      await tester.pumpAndSettle();
      await tester.enterText(
          _inDialog<RecipeEditDialog>(find.byType(TextField)), 'edited');
      await tester.tap(find.text('done'));
      await tester.pumpAndSettle();

      // Back in the recipe, edited (12g salt), still on the second variant
      // with the same 750g: 3 × 12g.
      expect(find.byType(RecipeDetailDialog), findsOneWidget);
      final chip = tester.widget<ChoiceChip>(
          find.widgetWithText(ChoiceChip, 'second way'));
      expect(chip.selected, isTrue);
      expect(tester.widget<TextField>(amount).controller!.text, '750');
      expect(find.textContaining('36g salt', findRichText: true),
          findsOneWidget);

      // Closing it keeps the settings, so it resumes where it was left.
      await tester.tap(find.text('close'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('bread'));
      await tester.pumpAndSettle();
      expect(tester.widget<TextField>(amount).controller!.text, '750');
      expect(tester.widget<ChoiceChip>(
              find.widgetWithText(ChoiceChip, 'second way')).selected,
          isTrue);

      // Resetting forgets them, and the reset button goes away.
      await tester.tap(find.byTooltip('reset to original'));
      await tester.pumpAndSettle();
      expect(tester.widget<TextField>(amount).controller!.text, '500');
      expect(find.byTooltip('reset to original'), findsNothing);
      await tester.tap(find.text('close'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('bread'));
      await tester.pumpAndSettle();
      expect(tester.widget<TextField>(amount).controller!.text, '500');
    }, () => client);
  });

  group('saved state', () {
    test('settings round-trip, and default ones are not kept', () {
      final sel = RecipeSelection(load: (p) async => null);
      final scaled = ScaledRecipe(_bread()).withVariant(1).withAmount('750');
      sel.setSettings('bakery/bread', scaled.savedSettings);
      sel.setSettings('veg/carrot', ScaledRecipe(_carrots).savedSettings);
      expect(sel.settings.keys, ['bakery/bread']);

      final back = RecipeSettings.fromJson(
          json.decode(json.encode(sel.settings['bakery/bread']!.toJson())));
      final again = ScaledRecipe(_bread(), back);
      expect(again.variantLabel, 'second way');
      expect(again.amount, '750');
      expect(again.scale, 3.0);

      expect(scaled.isDefault, isFalse);
      expect(scaled.reset().isDefault, isTrue);
      expect(sel.settings['bakery/bread']!.isDefault, isFalse);
      sel.setSettings('bakery/bread', scaled.reset().savedSettings);
      expect(sel.settings, isEmpty);
    });

    test('the selection round-trips through JSON', () {
      final recipes = {'bakery/bread': _bread(), 'veg/carrot': _carrots};
      LoadedRecipe? lookup(String p) =>
          LoadedRecipe(title: recipes[p]!['name'], recipe: recipes[p], raw: '');
      final sel = RecipeSelection(load: (p) async => lookup(p));
      sel.toggle('bakery/bread', lookup('bakery/bread'));
      sel.toggle('veg/carrot', lookup('veg/carrot'));
      sel.setSettings('bakery/bread',
          ScaledRecipe(_bread()).withVariant(1).withAmount('750').settings);
      final step = ScaledRecipe(_carrots).steps.first;
      sel.toggleDone('veg/carrot', step);
      sel.setServeAt(19 * 60 + 30);

      final copy = RecipeSelection(load: (p) async => lookup(p));
      copy.restore(json.decode(json.encode(sel.toJson())));
      expect(copy.paths, ['bakery/bread', 'veg/carrot']);
      expect(copy.settings['bakery/bread']!.variant, 'second way');
      expect(copy.settings['bakery/bread']!.amount, '750');
      expect(copy.isDone('veg/carrot', step), isTrue);
      expect(copy.serveAt, 19 * 60 + 30);

      // Junk is skipped rather than breaking the restore.
      copy.restore({'paths': 3, 'settings': {'a': 1}, 'done': 'x'});
      expect(copy.paths, isEmpty);
      expect(copy.settings, isEmpty);

      sel.clear();
      expect(sel.toJson()['paths'], isEmpty);
      expect(sel.toJson().containsKey('serveAt'), isFalse);
    });

    test('loads and saves through the API, and shrugs off it being down',
        () async {
      Map<String, dynamic>? saved;
      final up = MockClient((req) async {
        if (req.method == 'PUT') {
          saved = json.decode(req.body);
          return http.Response('{}', 200);
        }
        return http.Response(
            json.encode({
              'selection': {
                'paths': ['veg/carrot'],
                'serveAt': 1140,
              }
            }),
            200);
      });
      final sel = RecipeSelection(load: (p) async => null);
      final sync = StateSync(sel);
      await http.runWithClient(() async {
        await sync.load();
        expect(sel.paths, ['veg/carrot']);
        expect(sel.serveAt, 1140);
        sel.setServeAt(1200);
        await Future.delayed(const Duration(milliseconds: 700));
      }, () => up);
      expect(saved!['selection']['serveAt'], 1200);
      sync.dispose();

      final down = MockClient((req) async => throw http.ClientException('no'));
      final sel2 = RecipeSelection(load: (p) async => null);
      final sync2 = StateSync(sel2);
      await http.runWithClient(() async {
        await sync2.load();
        sel2.setServeAt(60);
        await Future.delayed(const Duration(milliseconds: 700));
      }, () => down);
      expect(sel2.serveAt, 60);
      sync2.dispose();
    });
  });

  group('selection', () {
    RecipeSelection selectionOf(Map<String, Map<String, dynamic>> recipes) {
      final sel = RecipeSelection(
          load: (p) async =>
              LoadedRecipe(title: recipes[p]!['name'], recipe: recipes[p], raw: ''));
      for (final e in recipes.entries) {
        sel.toggle(e.key,
            LoadedRecipe(title: e.value['name'], recipe: e.value, raw: ''));
      }
      return sel;
    }

    Future<void> pumpSelection(WidgetTester tester, RecipeSelection sel) async {
      tester.view.physicalSize = const Size(1000, 1400);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(MaterialApp(
        home: Scaffold(
          body: RecipeSelectionDialog(selection: sel, onOpen: (_) {}),
        ),
      ));
    }

    testWidgets('ticks recipes on the recipes page', (tester) async {
      final sel = RecipeSelection(load: (p) async => null);
      await tester.pumpWidget(MaterialApp(
        home: RecipesPage(
          index: const [
            {'path': 'veg/carrot', 'category': 'veg', 'name': 'carrot'},
            {'path': 'veg/leeks', 'category': 'veg', 'name': 'leeks'},
          ],
          fallbackPaths: const [],
          onOpen: (_) => fail('should select, not open'),
          selection: sel,
        ),
      ));
      await tester.tap(find.text('veg  (2)'));
      await tester.tap(find.widgetWithText(FilterChip, 'select'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('carrot'));
      await tester.tap(find.text('leeks'));
      await tester.pumpAndSettle();
      expect(sel.paths, ['veg/carrot', 'veg/leeks']);
      expect(find.textContaining('2 selected'), findsOneWidget);

      await tester.tap(find.text('clear'));
      await tester.pumpAndSettle();
      expect(sel.paths, isEmpty);
      expect(find.textContaining('selected ·'), findsNothing);
    });

    testWidgets('one merged, copyable list at each recipe\'s own scale',
        (tester) async {
      _mockClipboard(tester);
      final sel = selectionOf({'bakery/bread': _bread(), 'veg/carrot': _carrots});
      await pumpSelection(tester, sel);

      // Scale the carrots up from the Recipes tab.
      final carrotField = find.descendant(
          of: find.ancestor(
              of: find.text('poached carrot'), matching: find.byType(Card)),
          matching: find.byType(TextField));
      await tester.enterText(carrotField, '6');
      await tester.pumpAndSettle();
      expect(find.text('×3'), findsOneWidget);
      // And switch the bread to its second variant.
      await tester.tap(find.text('first way'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('second way').last);
      await tester.pumpAndSettle();

      await tester.tap(find.text('Ingredients'));
      await tester.pumpAndSettle();
      const expected = 'flour (250g)\nsalt (16g)\nwater (350g)\n'
          'carrots (6)\nbay leaf';
      expect(find.text(expected), findsOneWidget);
      await tester.tap(find.text('copy'));
      await tester.pumpAndSettle();
      expect(_clipboard, expected);
      await tester.pump(const Duration(seconds: 3));
    });

    testWidgets('one timeline across recipes, with clock times',
        (tester) async {
      final sel = selectionOf({'bakery/bread': _bread(), 'veg/carrot': _carrots});
      await pumpSelection(tester, sel);
      await tester.tap(find.text('Timeline'));
      await tester.pumpAndSettle();

      // Each step follows its recipe's label, which is a WidgetSpan.
      double top(String text) => tester
          .getTopLeft(find.text('\uFFFC$text', findRichText: true))
          .dy;
      // bread's untimed 'mix' leads up to its T-3h20 step; carrots follow.
      expect(top('mix'), lessThan(top('into the oven at 140°C for 3 hours')));
      expect(top('into the oven at 140°C for 3 hours'), lessThan(top('poach')));
      expect(top('poach'), lessThan(top('glaze')));
      expect(find.text('T-30m'), findsOneWidget);

      await tester.tap(find.text('set serving time'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('OK'));
      await tester.pumpAndSettle();
      expect(find.text('serving at 19:00'), findsOneWidget);
      expect(find.text('15:40'), findsOneWidget);
      expect(find.text('18:30'), findsOneWidget);
    });

    testWidgets('steps tick off on the timeline', (tester) async {
      final sel = selectionOf({'bakery/bread': _bread(), 'veg/carrot': _carrots});
      await pumpSelection(tester, sel);
      await tester.tap(find.text('Timeline'));
      await tester.pumpAndSettle();

      Finder box(String text) => find.descendant(
          of: find
              .ancestor(
                  of: find.text('\uFFFC$text', findRichText: true),
                  matching: find.byType(Row))
              .last,
          matching: find.byType(Checkbox));
      await tester.tap(box('poach'));
      await tester.pumpAndSettle();
      expect(tester.widget<Checkbox>(box('poach')).value, isTrue);
      expect(tester.widget<Checkbox>(box('glaze')).value, isFalse);
      expect(find.text('untick 1 done'), findsOneWidget);

      // Kept with the selection, so closing the dialog doesn't lose it.
      expect(sel.done, hasLength(1));
      sel.toggle('veg/carrot');
      expect(sel.done, isEmpty);
    });
  });
}
