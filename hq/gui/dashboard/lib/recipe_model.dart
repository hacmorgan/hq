// Recipe logic with no widgets in it, shared by the recipe view, the ingredient
// list and the multi-recipe selection: which parts of a recipe are reachable
// with a given variant selected, how it scales, and how ingredient lists and
// step timelines combine across recipes.

/// Format a (possibly scaled) numeric amount for display: adaptive precision,
/// trailing zeros stripped. e.g. 0.15, 2.5, 22.5, 1800.
String fmtNum(num value) {
  final double v = value.toDouble();
  final double abs = v.abs();
  String s;
  if (abs >= 100) {
    s = v.toStringAsFixed(0);
  } else if (abs >= 1) {
    s = v.toStringAsFixed(1);
  } else {
    s = v.toStringAsFixed(2);
  }
  if (s.contains('.')) {
    s = s.replaceAll(RegExp(r'0+$'), '').replaceAll(RegExp(r'\.$'), '');
  }
  return s;
}

/// A qty with its unit, e.g. "3", "2 parts", "1 tbsp". `ea` is a plain count.
String _qtyText(String q, String unit) {
  if (unit.isEmpty || unit == 'ea') return q;
  if (unit == 'part') return '$q ${q == '1' ? 'part' : 'parts'}';
  return '$q $unit';
}

/// Human-readable, scaled amount string for one ingredient, e.g.
/// "500g", "1 tbsp", "20g (1 tbsp)", "3", "2 parts".
String ingredientAmount(Map ing, double scale) {
  String? massStr;
  String? qtyStr;
  if (ing['mass'] is num) {
    massStr = '${fmtNum((ing['mass'] as num) * scale)}g';
  }
  if (ing['qty'] is num) {
    qtyStr = _qtyText(
        fmtNum((ing['qty'] as num) * scale), (ing['unit'] ?? '').toString());
  }
  if (massStr != null && qtyStr != null) return '$massStr ($qtyStr)';
  return massStr ?? qtyStr ?? '';
}

/// Find the single ingredient flagged `basis: true` in `scopes`, searching each
/// scope's top-level ingredients first, then its components' ingredients.
///
/// Scopes are searched in order, so passing the selected variant ahead of the
/// recipe lets a variant override the recipe-wide basis with its own.
Map? findBasis(List<Map> scopes) {
  Map? scan(dynamic list) {
    if (list is List) {
      for (final ing in list) {
        if (ing is Map && ing['basis'] == true) return ing;
      }
    }
    return null;
  }

  for (final scope in scopes) {
    final top = scan(scope['ingredients']);
    if (top != null) return top;
    final comps = scope['components'];
    if (comps is List) {
      for (final c in comps) {
        if (c is Map) {
          final found = scan(c['ingredients']);
          if (found != null) return found;
        }
      }
    }
  }
  return null;
}

List _list(dynamic v) => v is List ? v : const [];

/// The recipe's `variants:` entries, or empty when it has none.
List<Map> recipeVariants(Map recipe) =>
    _list(recipe['variants']).whereType<Map>().toList();

String variantName(Map variant, int index) {
  final name = (variant['name'] ?? '').toString().trim();
  return name.isEmpty ? 'variant ${index + 1}' : name;
}

/// `- variants: here` in a components list is a placeholder, not a component:
/// it marks where the selected variant's body belongs.
bool isVariantMarker(dynamic comp) =>
    comp is Map && comp['variants'] != null && comp['name'] == null;

/// One block of a recipe as it reads with a variant selected: the recipe's own
/// ingredients and steps, a component, or the variant's (and its components').
class RecipeSection {
  const RecipeSection({
    required this.name,
    required this.ingredients,
    required this.steps,
    this.inVariant = false,
    this.isComponent = false,
  });

  final String name;
  final List ingredients;
  final List steps;
  final bool inVariant;
  final bool isComponent;
}

/// Every section reachable with `variant` selected, in the order the recipe
/// view shows them: the variant body goes where its marker is, or first.
List<RecipeSection> recipeSections(Map recipe, Map? variant,
    {String variantLabel = ''}) {
  List<RecipeSection> scope(Map s, bool inVariant, List<RecipeSection> body) {
    final out = [
      RecipeSection(
        name: inVariant ? variantLabel : '',
        ingredients: _list(s['ingredients']),
        steps: _list(s['steps']),
        inVariant: inVariant,
      ),
    ];
    for (final comp in _list(s['components'])) {
      if (comp is! Map) continue;
      if (isVariantMarker(comp)) {
        out.addAll(body);
        continue;
      }
      out.add(RecipeSection(
        name: (comp['name'] ?? '').toString(),
        ingredients: _list(comp['ingredients']),
        steps: _list(comp['steps']),
        inVariant: inVariant,
        isComponent: true,
      ));
    }
    return out;
  }

  final body = variant == null ? <RecipeSection>[] : scope(variant, true, []);
  final hasMarker = _list(recipe['components']).any(isVariantMarker);
  return [if (!hasMarker) ...body, ...scope(recipe, false, body)];
}

/// An ingredient amount the whole recipe can be scaled by: its mass, or its
/// qty when scaling by count suits better (eggs, carrots, cans).
class ScaleOption {
  ScaleOption(this.key, this.ingredient,
      {required this.byMass, this.section = ''});

  /// Stable across rebuilds and edits, and shared between variants for the
  /// same ingredient in the same place, so a choice survives switching.
  final String key;
  final Map ingredient;
  final bool byMass;
  final String section;

  double get reference =>
      ((byMass ? ingredient['mass'] : ingredient['qty']) as num).toDouble();

  String get item => (ingredient['item'] ?? '').toString();

  String get unit {
    if (byMass) return 'g';
    final u = (ingredient['unit'] ?? '').toString();
    if (u == 'ea') return '';
    return u == 'part' ? 'parts' : u;
  }

  String get label => unit.isEmpty ? item : '$item ($unit)';
}

List<ScaleOption> scaleOptions(List<RecipeSection> sections) {
  final out = <ScaleOption>[];
  final seen = <String, int>{};
  for (final sec in sections) {
    for (final ing in sec.ingredients) {
      if (ing is! Map || ing['item'] == null) continue;
      for (final byMass in const [true, false]) {
        final v = byMass ? ing['mass'] : ing['qty'];
        if (v is! num || v <= 0) continue;
        final base = '${sec.inVariant ? 'v' : ''}/'
            '${sec.isComponent ? sec.name : ''}/${ing['item']}/'
            '${byMass ? 'g' : 'q'}';
        final n = seen[base] = (seen[base] ?? 0) + 1;
        out.add(ScaleOption(n == 1 ? base : '$base#$n', ing,
            byMass: byMass, section: sec.name));
      }
    }
  }
  return out;
}

/// How a recipe is being viewed: the variant, and what it's scaled by.
///
/// Kept by whoever opens a recipe, so the view survives a trip through the
/// editor and the selection can scale each of its recipes.
class RecipeSettings {
  const RecipeSettings({
    this.variant,
    this.scaleKey,
    this.chosen = false,
    this.basis = false,
    this.amount,
    this.scale = 1.0,
  });

  final String? variant;

  /// The [ScaleOption.key] scaled by, whether it was picked by hand (else it's
  /// the default, which follows the selected variant's basis), and whether it
  /// was the basis.
  final String? scaleKey;
  final bool chosen;
  final bool basis;

  /// The amount as typed, or null for the recipe's own amount.
  final String? amount;
  final double scale;

  /// Nothing set: the recipe as written.
  bool get isDefault =>
      variant == null && !chosen && amount == null && scale == 1.0;

  Map<String, dynamic> toJson() => {
        if (variant != null) 'variant': variant,
        if (scaleKey != null) 'scaleKey': scaleKey,
        'chosen': chosen,
        'basis': basis,
        if (amount != null) 'amount': amount,
        'scale': scale,
      };

  factory RecipeSettings.fromJson(Map json) => RecipeSettings(
        variant: json['variant']?.toString(),
        scaleKey: json['scaleKey']?.toString(),
        chosen: json['chosen'] == true,
        basis: json['basis'] == true,
        amount: json['amount']?.toString(),
        scale: (json['scale'] is num) ? (json['scale'] as num).toDouble() : 1.0,
      );
}

/// A recipe resolved against [RecipeSettings]: the selected variant, what it
/// scales by and the scale itself.
class ScaledRecipe {
  ScaledRecipe._(this.recipe, this.variants, this.variantIndex, this.sections,
      this.options, this.option, this.basisOption, this.chosen, this.amount,
      this.scale, this._typed);

  factory ScaledRecipe(Map recipe,
      [RecipeSettings settings = const RecipeSettings()]) {
    final variants = recipeVariants(recipe);
    var vi = 0;
    if (settings.variant != null) {
      final i = [
        for (var i = 0; i < variants.length; i++) variantName(variants[i], i)
      ].indexOf(settings.variant!);
      if (i >= 0) vi = i;
    }
    final variant = variants.isEmpty ? null : variants[vi];
    final sections = recipeSections(recipe, variant,
        variantLabel: variant == null ? '' : variantName(variant, vi));
    final options = scaleOptions(sections);
    final basisIng = findBasis([if (variant != null) variant, recipe]);
    // Mass first, as the basis has always scaled by its mass when it has one.
    final basisOpt = basisIng == null
        ? null
        : options.where((o) => identical(o.ingredient, basisIng)).firstOrNull;
    ScaleOption? opt = settings.chosen
        ? options.where((o) => o.key == settings.scaleKey).firstOrNull
        : null;
    final chosen = opt != null;
    opt ??= basisOpt ?? options.firstOrNull;

    var amount = '';
    var scale = 1.0;
    if (opt != null && settings.amount == null) {
      amount = fmtNum(opt.reference);
    } else if (opt != null &&
        (opt.key == settings.scaleKey ||
            (identical(opt, basisOpt) && settings.basis))) {
      // Same thing as before (or the basis, whichever variant's it is): the
      // amount you have hasn't changed, so re-derive the scale from it.
      amount = settings.amount!;
      if (amount == fmtNum(opt.reference * settings.scale)) {
        scale = settings.scale;
      } else {
        final entered = double.tryParse(amount.trim());
        if (entered != null) scale = entered / opt.reference;
      }
    } else if (opt != null) {
      // Scaling by something else now, so keep the scale instead.
      scale = settings.scale;
      amount = fmtNum(opt.reference * scale);
    }
    return ScaledRecipe._(recipe, variants, vi, sections, options, opt,
        basisOpt, chosen, amount, scale, settings.amount != null);
  }

  final Map recipe;
  final List<Map> variants;
  final int variantIndex;
  final List<RecipeSection> sections;
  final List<ScaleOption> options;

  /// What the amount box is for, or null when nothing in the recipe has a
  /// number to scale by.
  final ScaleOption? option;
  final ScaleOption? basisOption;
  final bool chosen;
  final String amount;
  final double scale;
  final bool _typed;

  /// [ScaleOption.label], naming the component when two would read the same.
  String labelOf(ScaleOption o) {
    final twins = options.where((x) => x.label == o.label).length;
    return twins > 1 && o.section.isNotEmpty
        ? '${o.label} · ${o.section}'
        : o.label;
  }

  Map? get variant => variants.isEmpty ? null : variants[variantIndex];

  String? get variantLabel =>
      variant == null ? null : variantName(variant!, variantIndex);

  RecipeSettings get settings => RecipeSettings(
        variant: variantLabel,
        scaleKey: option?.key,
        chosen: chosen,
        basis: option != null && identical(option, basisOption),
        amount: _typed ? amount : null,
        scale: scale,
      );

  RecipeSettings _with(
          {String? variant, String? amount, double? scale, bool typed = true}) =>
      RecipeSettings(
        variant: variant ?? variantLabel,
        scaleKey: option?.key,
        chosen: chosen,
        basis: settings.basis,
        amount: typed ? amount : null,
        scale: scale ?? this.scale,
      );

  ScaledRecipe withVariant(int index) => ScaledRecipe(
      recipe,
      _with(
          variant: variantName(variants[index], index),
          amount: amount,
          typed: _typed));

  /// Scale by another ingredient, at the current scale.
  ScaledRecipe withOption(String key) {
    final opt = options.firstWhere((o) => o.key == key);
    return ScaledRecipe(
        recipe,
        RecipeSettings(
          variant: variantLabel,
          scaleKey: key,
          chosen: true,
          basis: identical(opt, basisOption),
          amount: _typed ? fmtNum(opt.reference * scale) : null,
          scale: scale,
        ));
  }

  ScaledRecipe withAmount(String text) {
    final entered = double.tryParse(text.trim());
    final ref = option?.reference ?? 0;
    return ScaledRecipe(
        recipe,
        _with(
            amount: text,
            scale: entered != null && ref > 0 ? entered / ref : 1.0));
  }

  /// Back to the recipe as written: first variant, its own basis and amount.
  ScaledRecipe reset() => ScaledRecipe(recipe);

  /// Whether this is the recipe as written, so there's nothing to reset or save.
  bool get isDefault =>
      variantIndex == 0 &&
      !chosen &&
      scale == 1.0 &&
      (!_typed || amount == fmtNum(option?.reference ?? 0));

  /// What's worth keeping: nothing at all when it's the recipe as written.
  RecipeSettings get savedSettings =>
      isDefault ? const RecipeSettings() : settings;

  List<RecipeStep> get steps => [
        for (final sec in sections)
          for (final s in sec.steps)
            if (s != null) RecipeStep.from(s, section: sec.name),
      ];
}

// ---------------------------------------------------------------------------
// Ingredient lists
// ---------------------------------------------------------------------------

class _ListLine {
  _ListLine(this.item);

  final String item;
  double? mass;
  double? qty;
  String unit = '';
  bool qtyOk = true;
  bool optional = true;
  bool first = true;

  void add(double? m, double? q, String u, bool opt) {
    optional = optional && opt;
    if (m != null) mass = (mass ?? 0) + m;
    if (first) {
      qty = q;
      unit = u;
    } else if (qtyOk && q != null && qty != null && u == unit) {
      qty = qty! + q;
    } else {
      // Grams already add up; a count in mixed units (or missing from some)
      // can't, so drop it rather than show a misleading total.
      qtyOk = false;
      qty = null;
    }
    first = false;
  }

  @override
  String toString() {
    final parts = [
      if (mass != null) '${fmtNum(mass!)}g',
      if (qty != null) _qtyText(fmtNum(qty!), unit),
      if (optional) 'optional',
    ];
    return parts.isEmpty ? item : '$item (${parts.join(', ')})';
  }
}

/// One line per ingredient across `recipes`, scaled, e.g. "bread flour (500g)",
/// "carrots (2)", "bay leaves", for pasting into a shopping list.
///
/// The same item is merged where its amounts add up: grams with grams, counts
/// with counts in the same unit, and items without amounts with each other.
/// Anything else stays on its own line.
List<String> ingredientLines(Iterable<ScaledRecipe> recipes) {
  final lines = <String, _ListLine>{};
  for (final r in recipes) {
    for (final sec in r.sections) {
      for (final ing in sec.ingredients) {
        String item;
        double? mass;
        double? qty;
        var unit = '';
        var optional = false;
        if (ing is String || ing is num) {
          item = ing.toString().trim();
        } else if (ing is Map && ing['item'] != null) {
          item = ing['item'].toString().trim();
          if (ing['mass'] is num) mass = (ing['mass'] as num) * r.scale;
          if (ing['qty'] is num) {
            qty = (ing['qty'] as num) * r.scale;
            unit = (ing['unit'] ?? '').toString().trim();
            if (unit == 'ea') unit = '';
          }
          optional = ing['optional'] == true;
        } else {
          continue;
        }
        if (item.isEmpty) continue;
        final name = item.toLowerCase().replaceAll(RegExp(r'\s+'), ' ');
        final kind = mass != null ? 'g' : (qty != null ? 'q:$unit' : '');
        lines
            .putIfAbsent('$name|$kind', () => _ListLine(item))
            .add(mass, qty, unit, optional);
      }
    }
  }
  return [for (final l in lines.values) l.toString()];
}

// ---------------------------------------------------------------------------
// Steps and timelines
// ---------------------------------------------------------------------------

class RecipeStep {
  const RecipeStep(this.text,
      {this.substeps = const [], this.tMinus, this.section = ''});

  factory RecipeStep.from(dynamic step, {String section = ''}) {
    if (step is Map) {
      return RecipeStep(
        (step['step'] ?? '').toString(),
        substeps: [for (final s in _list(step['substeps'])) s.toString()],
        tMinus: stepTMinus(step),
        section: section,
      );
    }
    return RecipeStep(step.toString(), section: section);
  }

  final String text;
  final List<String> substeps;

  /// Minutes before the dish is ready to serve at which this step starts.
  final int? tMinus;
  final String section;
}

/// A step's `t_minus`, or null when it doesn't have one.
int? stepTMinus(dynamic step) {
  if (step is! Map) return null;
  final v = step['t_minus'];
  if (v is num) return v.round();
  if (v is String) return int.tryParse(v.trim());
  return null;
}

/// e.g. T-3h20, T-3h, T-45m, T-0.
String formatTMinus(int minutes) {
  final sign = minutes < 0 ? '+' : '-';
  final m = minutes.abs();
  if (m == 0) return 'T-0';
  if (m < 60) return 'T$sign${m}m';
  final rem = m % 60;
  return 'T$sign${m ~/ 60}h${rem == 0 ? '' : rem.toString().padLeft(2, '0')}';
}

/// The clock time `tMinus` minutes before `serveAt` (minutes past midnight),
/// e.g. "14:40", or "21:00 −1d" when it's the day before.
String clockAt(int serveAt, int tMinus) {
  final t = serveAt - tMinus;
  final day = (t / 1440).floor();
  final m = t - day * 1440;
  final hhmm = '${(m ~/ 60).toString().padLeft(2, '0')}:'
      '${(m % 60).toString().padLeft(2, '0')}';
  if (day == 0) return hhmm;
  return '$hhmm ${day < 0 ? '−' : '+'}${day.abs()}d';
}

class TimelineEntry {
  const TimelineEntry(this.recipe, this.step);

  /// Index of the recipe the step came from, in the order given.
  final int recipe;
  final RecipeStep step;
}

/// Every step of every recipe in one order, earliest first.
///
/// Steps with a `t_minus` are ordered by it, latest-starting last. A step
/// without one follows the annotated step before it in its own recipe (or
/// leads up to the recipe's first annotated step), so a recipe's untimed
/// steps stay with the timed step they belong to. Recipes with no timings at
/// all can't be placed, so they come back separately, in order.
({List<TimelineEntry> timed, List<TimelineEntry> untimed}) buildTimeline(
    List<List<RecipeStep>> recipes) {
  final keyed = <(int, int, int, TimelineEntry)>[];
  final untimed = <TimelineEntry>[];
  for (var r = 0; r < recipes.length; r++) {
    final steps = recipes[r];
    final first = steps.map((s) => s.tMinus).whereType<int>().firstOrNull;
    if (first == null) {
      untimed.addAll(steps.map((s) => TimelineEntry(r, s)));
      continue;
    }
    var anchor = first;
    for (var i = 0; i < steps.length; i++) {
      anchor = steps[i].tMinus ?? anchor;
      keyed.add((anchor, r, i, TimelineEntry(r, steps[i])));
    }
  }
  keyed.sort((a, b) {
    if (a.$1 != b.$1) return b.$1.compareTo(a.$1);
    if (a.$2 != b.$2) return a.$2.compareTo(b.$2);
    return a.$3.compareTo(b.$3);
  });
  return (timed: [for (final k in keyed) k.$4], untimed: untimed);
}
