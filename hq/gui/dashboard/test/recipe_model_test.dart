// Tests for the recipe logic behind the views: scaling by any ingredient,
// keeping settings across edits, ingredient lists and the combined timeline.

import 'package:flutter_test/flutter_test.dart';

import 'package:emily_dashboard/recipe_model.dart';

final Map<String, dynamic> _bread = {
  'ingredients': [
    {'item': 'salt', 'mass': 10},
  ],
  'components': [
    {
      'name': 'dough',
      'ingredients': [
        {'item': 'water', 'mass': 350},
        {'item': 'egg', 'mass': 50, 'qty': 1, 'unit': 'ea'},
      ],
    },
    {'variants': 'here'},
  ],
  'variants': [
    {
      'name': 'first way',
      'ingredients': [
        {'item': 'bread flour', 'mass': 500, 'basis': true},
      ],
    },
    {
      'name': 'second way',
      'ingredients': [
        {'item': 'bread flour', 'mass': 250, 'basis': true},
        {'item': 'yeast', 'mass': 3},
      ],
    },
  ],
};

ScaleOption _opt(ScaledRecipe r, String label) =>
    r.options.firstWhere((o) => r.labelOf(o) == label);

void main() {
  group('scaling', () {
    test('defaults to the basis, and can scale by any other amount', () {
      var r = ScaledRecipe(_bread);
      expect(r.option!.item, 'bread flour');
      expect(r.amount, '500');
      expect(r.scale, 1);

      r = r.withOption(_opt(r, 'salt (g)').key).withAmount('25');
      expect(r.scale, 2.5);
      expect(ingredientLines([r]), contains('bread flour (1250g)'));
    });

    test('switching what it scales by keeps the scale', () {
      var r = ScaledRecipe(_bread).withAmount('750');
      r = r.withOption(_opt(r, 'water (g)').key);
      expect(r.scale, 1.5);
      expect(r.amount, '525');
    });

    test('a count can drive the scale too', () {
      var r = ScaledRecipe(_bread);
      r = r.withOption(_opt(r, 'egg').key).withAmount('3');
      expect(r.scale, 3);
      expect(ingredientLines([r]), contains('egg (150g, 3)'));
    });

    test('a recipe with no basis scales by its first amount', () {
      final r = ScaledRecipe({
        'ingredients': [
          'lettuce',
          {'item': 'oil', 'mass': 20},
          {'item': 'vinegar', 'mass': 10},
        ],
      });
      expect(r.option!.item, 'oil');
      expect(ingredientLines([r.withAmount('40')]), contains('vinegar (20g)'));
    });

    test('nothing to scale by means no option', () {
      final r = ScaledRecipe({'steps': ['set pan to 150°C']});
      expect(r.option, isNull);
      expect(r.scale, 1);
    });

    test('a picked ingredient missing from the next variant falls back to '
        'the basis at the same scale', () {
      var r = ScaledRecipe(_bread).withVariant(1);
      r = r.withOption(_opt(r, 'yeast (g)').key).withAmount('6');
      expect(r.scale, 2);
      r = r.withVariant(0);
      expect(r.option!.item, 'bread flour');
      expect(r.scale, 2);
      expect(r.amount, '1000');
    });

    test('the basis keeps the amount across variants, not the scale', () {
      var r = ScaledRecipe(_bread).withAmount('750').withVariant(1);
      expect(r.amount, '750');
      expect(r.scale, 3);
    });

    test('untouched, switching variants starts each at its own amount', () {
      final r = ScaledRecipe(_bread).withVariant(1);
      expect(r.amount, '250');
      expect(r.scale, 1);
    });

    test('settings survive an edit of the recipe', () {
      var r = ScaledRecipe(_bread).withVariant(1);
      r = r.withOption(_opt(r, 'water (g)').key).withAmount('700');
      final edited = Map<String, dynamic>.from(_bread)
        ..['ingredients'] = [
          {'item': 'salt', 'mass': 12},
        ];
      final again = ScaledRecipe(edited, r.settings);
      expect(again.variantLabel, 'second way');
      expect(again.option!.item, 'water');
      expect(again.amount, '700');
      expect(ingredientLines([again]), contains('salt (24g)'));
    });

    test('a variant that was renamed away falls back to the first', () {
      final s = ScaledRecipe(_bread).withVariant(1).withAmount('500').settings;
      final edited = Map<String, dynamic>.from(_bread)
        ..['variants'] = [
          (_bread['variants'] as List)[0],
          {...(_bread['variants'] as List)[1], 'name': 'renamed'},
        ];
      final again = ScaledRecipe(edited, s);
      expect(again.variantIndex, 0);
      expect(again.amount, '500');
      expect(again.scale, 1);
    });
  });

  group('ingredient lists', () {
    test('one line each, scaled and rounded, variant included', () {
      final r = ScaledRecipe({
        'ingredients': [
          {'item': 'bread flour', 'mass': 333.3333333},
          {'item': 'carrots', 'qty': 2, 'unit': 'ea'},
          'bay leaves',
          {'item': 'milk', 'qty': 1, 'unit': 'cup'},
          {'item': 'pepper', 'mass': 0.1000001},
          {'item': 'chives', 'optional': true},
          {'item': 'sugar', 'mass': 3.0000001, 'optional': true},
        ],
      });
      expect(ingredientLines([r]), [
        'bread flour (333g)',
        'carrots (2)',
        'bay leaves',
        'milk (1 cup)',
        'pepper (0.1g)',
        'chives (optional)',
        'sugar (3g, optional)',
      ]);
      expect(ingredientLines([r.withAmount('666.6666666')]).first,
          'bread flour (667g)');
    });

    test('only the selected variant contributes', () {
      final lines = ingredientLines([ScaledRecipe(_bread).withVariant(1)]);
      expect(lines, contains('bread flour (250g)'));
      expect(lines, contains('yeast (3g)'));
      expect(lines.where((l) => l.startsWith('bread flour')), hasLength(1));
    });

    test('merges the same item across recipes when the units match', () {
      final a = ScaledRecipe({
        'ingredients': [
          {'item': 'butter', 'mass': 50},
          {'item': 'carrots', 'qty': 2, 'unit': 'ea'},
          {'item': 'stock', 'qty': 1, 'unit': 'cup'},
          'salt',
          {'item': 'brown sugar', 'mass': 20, 'qty': 1, 'unit': 'tbsp'},
        ],
      });
      final b = ScaledRecipe({
        'ingredients': [
          {'item': 'Butter', 'mass': 25, 'basis': true},
          {'item': 'carrots', 'qty': 1},
          {'item': 'stock', 'qty': 250, 'unit': 'ml'},
          {'item': 'salt', 'mass': 3},
          'salt',
          {'item': 'brown sugar', 'mass': 10},
        ],
      }).withAmount('50');
      expect(ingredientLines([a, b]), [
        'butter (100g)',
        'carrots (4)',
        'stock (1 cup)',
        'salt',
        'brown sugar (40g)',
        'stock (500 ml)',
        'salt (6g)',
      ]);
    });
  });

  group('timeline', () {
    RecipeStep s(String text, [int? t]) => RecipeStep(text, tMinus: t);

    test('orders by t_minus, keeping untimed steps after their anchor', () {
      final rib = [
        s('season', 240),
        s('brown'),
        s('into the oven', 200),
        s('rest', 20),
        s('strain sauce'),
      ];
      final mash = [
        s('prick potatoes'),
        s('bake', 60),
        s('rice', 15),
      ];
      final salad = [s('toss')];
      final t = buildTimeline([rib, mash, salad]);
      expect(t.timed.map((e) => e.step.text), [
        'season',
        'brown',
        'into the oven',
        'prick potatoes',
        'bake',
        'rest',
        'strain sauce',
        'rice',
      ]);
      expect(t.timed[3].recipe, 1);
      expect(t.untimed.map((e) => e.step.text), ['toss']);
    });

    test('equal times keep each recipe together, in selection order', () {
      final t = buildTimeline([
        [s('a1', 30), s('a2')],
        [s('b1', 30), s('b2')],
      ]);
      expect(t.timed.map((e) => e.step.text), ['a1', 'a2', 'b1', 'b2']);
    });

    test('reads t_minus off step mappings', () {
      final r = ScaledRecipe({
        'steps': [
          'plain',
          {'step': 'into the oven at 140°C for 3 hours', 't_minus': 200},
          {
            'step': 'with substeps',
            'substeps': ['one'],
            't_minus': 15
          },
        ],
      });
      expect(r.steps.map((x) => x.tMinus), [null, 200, 15]);
      expect(r.steps.last.substeps, ['one']);
    });

    test('formats times', () {
      expect(formatTMinus(200), 'T-3h20');
      expect(formatTMinus(180), 'T-3h');
      expect(formatTMinus(65), 'T-1h05');
      expect(formatTMinus(45), 'T-45m');
      expect(formatTMinus(0), 'T-0');
      expect(clockAt(19 * 60, 200), '15:40');
      expect(clockAt(19 * 60, 0), '19:00');
      expect(clockAt(19 * 60, 24 * 60), '19:00 −1d');
      expect(clockAt(60, 120), '23:00 −1d');
    });
  });
}
