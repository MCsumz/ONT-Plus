import 'dart:convert';
import 'dart:io';
import 'dart:isolate';

import 'package:collection/collection.dart';
import 'package:flutter/services.dart';
import 'package:opennutritracker/features/add_meal/data/dto/sp/sp_const.dart';

/// The food databases ONT+ carries with it: USDA FoodData Central and the
/// Bundeslebensmittelschlüssel, built by tool/foods/build_foods.py. Nothing
/// that is searched for leaves the phone, and it works without a connection.
///
/// It answers the five questions the original app asks a server, by the same
/// rules and in the same form, and one more: all sizes of a food.
class FoodBook {
  FoodBook({Future<ByteData> Function()? load})
    : _load = load ?? (() => rootBundle.load(asset));

  static const asset = 'assets/foods/foods.bin';

  final Future<ByteData> Function() _load;
  Future<FoodPages>? _pages;

  /// Read once, when it is first needed, and apart from the screen.
  Future<FoodPages> get _ready => _pages ??= _read();

  Future<FoodPages> _read() async {
    try {
      final data = await _load();
      final bytes = Uint8List.sublistView(data);
      return await Isolate.run(() => FoodPages.of(bytes));
    } catch (_) {
      // To be tried again the next time.
      _pages = null;
      rethrow;
    }
  }

  /// The rows [question], one of the names in [SPConst], is answered with.
  Future<List<Map<String, dynamic>>> ask(
    String question,
    Map<String, dynamic> params,
  ) async {
    final pages = await _ready;
    List<int> ids() => (params['ids'] as List).cast<int>();
    final sources = (params['sources'] as List?)?.cast<String>().toSet();
    return switch (question) {
      SPConst.searchFoodSummaryFn => pages.search(
        params['term'] as String,
        sources: sources,
        most: params['max_rows'] as int,
      ),
      SPConst.searchFoodTranslationFn =>
        params['loc'] == 'de'
            ? pages.searchGerman(
                params['term'] as String,
                most: params['max_rows'] as int,
              )
            : const [],
      SPConst.foodSummaryByIdsFn => pages.byIds(ids(), sources: sources),
      SPConst.portionsByFoodIdsFn => pages.portions(ids()),
      SPConst.sizesByFoodIdsFn => pages.portions(ids(), all: true),
      // None that a person has looked at, so far.
      SPConst.portionLabelsByFoodIdsFn => const [],
      _ => throw ArgumentError.value(question, 'question'),
    };
  }
}

const _plain = {
  ...{'ä': 'a', 'á': 'a', 'à': 'a', 'â': 'a', 'å': 'a', 'ã': 'a'},
  ...{'ö': 'o', 'ó': 'o', 'ò': 'o', 'ô': 'o', 'õ': 'o', 'ø': 'o', 'ő': 'o'},
  ...{'ü': 'u', 'ú': 'u', 'ù': 'u', 'û': 'u', 'ű': 'u'},
  ...{'é': 'e', 'è': 'e', 'ê': 'e', 'ë': 'e', 'í': 'i', 'ì': 'i'},
  ...{'î': 'i', 'ï': 'i', 'ç': 'c', 'ñ': 'n', 'ß': 'ss'},
};
final _accented = RegExp('[${_plain.keys.join()}]');

/// [text] in small letters without accents, so that Äpfel is found as Apfel.
String plainLetters(String text) =>
    text.toLowerCase().replaceAllMapped(_accented, (m) => _plain[m[0]]!);

/// What is in the book, and where to find each word of it.
class FoodPages {
  FoodPages._(this._sources, this._categories, this._foods) {
    for (final (at, food) in _foods.indexed) {
      _at[food[_id] as int] = at;
      _english.add(at, food[_name] as String, stem: true);
      if (food[_german] case final String name) _inGerman.add(at, name);
    }
  }

  factory FoodPages.of(Uint8List packed) {
    final json =
        jsonDecode(utf8.decode(gzip.decode(packed))) as Map<String, dynamic>;
    return FoodPages._(
      (json['sources'] as List).cast<String>(),
      (json['categories'] as List).cast<String>(),
      (json['foods'] as List).cast<List<dynamic>>(),
    );
  }

  static const _id = 0, _source = 1, _code = 2, _name = 3, _title = 4;
  static const _category = 5, _german = 6, _serving = 7, _portions = 8;
  static const _amounts = 9, _described = 10;

  /// In the order of the file.
  static const _nutrients = [
    'energy_kcal_100',
    'carbohydrates_100',
    'fat_100',
    'proteins_100',
    'sugars_100',
    'saturated_fat_100',
    'fiber_100',
    'monounsaturated_fat_100',
    'polyunsaturated_fat_100',
    'trans_fat_100',
    'cholesterol_100',
    'sodium_100',
    'potassium_100',
    'magnesium_100',
    'calcium_100',
    'iron_100',
    'zinc_100',
    'phosphorus_100',
    'vitamin_a_100',
    'vitamin_c_100',
    'vitamin_d_100',
    'vitamin_b6_100',
    'vitamin_b12_100',
    'niacin_100',
  ];

  final List<String> _sources;
  final List<String> _categories;
  final List<List<dynamic>> _foods;
  final _at = <int, int>{};
  final _english = _Words();
  final _inGerman = _Words();

  String _sourceOf(int at) => _sources[_foods[at][_source] as int];
  /// Whether the source describes its portions in words of their own. The
  /// order of a search and the meal entry go by that.
  bool _hasPortion(int at) => _foods[at][_described] == 1;

  List<Map<String, dynamic>> search(
    String term, {
    Set<String>? sources,
    required int most,
  }) => [
    for (final at in _find(
      _english,
      term,
      _name,
      stem: true,
      wanted: (at) => sources == null || sources.contains(_sourceOf(at)),
    ).take(most))
      _row(at),
  ];

  List<Map<String, dynamic>> searchGerman(String term, {required int most}) => [
    for (final at in _find(_inGerman, term, _german).take(most))
      {
        SPConst.translationFoodId: _foods[at][_id],
        SPConst.translationDescription: _foods[at][_german],
        SPConst.translationSource: 'native',
        SPConst.translationHasPortion: _hasPortion(at),
      },
  ];

  List<Map<String, dynamic>> byIds(List<int> ids, {Set<String>? sources}) => [
    for (final id in ids)
      if (_at[id] case final at?)
        if (sources == null || sources.contains(_sourceOf(at))) _row(at),
  ];

  /// The portions the meal entry counts in, or with [all] every size there is.
  List<Map<String, dynamic>> portions(List<int> ids, {bool all = false}) => [
    for (final id in ids)
      if (_at[id] case final at? when all || _hasPortion(at))
        for (final (i, portion) in (_foods[at][_portions] as List).indexed)
          {
            'food_id': id,
            'seq': i + 1,
            'label': (portion as List)[0],
            'localized': false,
            'gram_weight': portion[1],
            'label_en': portion[0],
          },
  ];

  /// Those with all words of [term] first, then those with words that only
  /// begin that way, and if there are none at all, with words that hold them:
  /// German writes them in one, such as Vollmilch. Within each, those with a
  /// portion, then those whose title is just the term, then the shortest name.
  Iterable<int> _find(
    _Words words,
    String term,
    int nameAt, {
    bool stem = false,
    bool Function(int at)? wanted,
  }) {
    final asked = _Words.of(term, stem: stem, search: true);
    if (asked.isEmpty) return const [];
    final title = term.trim().toLowerCase();
    String name(int at) => _foods[at][nameAt] as String;
    List<int> sorted(Iterable<int> found) => found
        .where((at) => wanted?.call(at) ?? true)
        .sorted((a, b) {
          int first(bool a, bool b) => a == b ? 0 : (a ? -1 : 1);
          bool isTitle(int at) =>
              name(at).split(',').first.trim().toLowerCase() == title;
          final portion = first(_hasPortion(a), _hasPortion(b));
          if (portion != 0) return portion;
          final titled = first(isTitle(a), isTitle(b));
          if (titled != 0) return titled;
          final length = name(a).length.compareTo(name(b).length);
          return length != 0 ? length : a.compareTo(b);
        });
    final whole = words.withAll(asked, (word, part) => word == part);
    final begun = words
        .withAll(asked, (word, part) => word.startsWith(part))
        .difference(whole);
    final found = [...sorted(whole), ...sorted(begun)];
    if (found.isNotEmpty || asked.any((part) => part.length < 4)) return found;
    return sorted(words.withAll(asked, (word, part) => word.contains(part)));
  }

  Map<String, dynamic> _row(int at) {
    final food = _foods[at];
    final serving = food[_serving] as List?;
    final amounts = food[_amounts] as List;
    return {
      SPConst.foodId: food[_id],
      SPConst.foodSource: _sourceOf(at),
      SPConst.foodSourceCode: food[_code],
      SPConst.foodName: food[_name],
      SPConst.foodShortTitle: food[_title],
      if (food[_category] case final int category)
        SPConst.foodCategory: _categories[category],
      SPConst.servingQuantity: serving?[0],
      SPConst.servingUnit: serving?[1],
      SPConst.servingSize: serving?[2],
      SPConst.servingGramWeight: serving?[3],
      for (final (i, nutrient) in _nutrients.indexed) nutrient: amounts[i],
      SPConst.foodHasPortion: _hasPortion(at),
    };
  }
}

/// Where each word occurs.
class _Words {
  final _places = <String, List<int>>{};

  void add(int at, String text, {bool stem = false}) {
    for (final word in of(text, stem: stem)) {
      (_places[word] ??= []).add(at);
    }
  }

  /// The places that have, for each of [parts], a word it [fits].
  Set<int> withAll(
    Iterable<String> parts,
    bool Function(String word, String part) fits,
  ) {
    Set<int>? all;
    for (final part in parts) {
      final places = <int>{
        for (final MapEntry(key: word, value: at) in _places.entries)
          if (fits(word, part)) ...at,
      };
      all = all == null ? places : all.intersection(places);
      if (all.isEmpty) break;
    }
    return all ?? {};
  }

  static final _between = RegExp(r'[^\p{L}\p{N}]+', unicode: true);
  static const _small = {
    ...{'a', 'an', 'and', 'for', 'from', 'in', 'of', 'on', 'or', 'the', 'to'},
    'with',
  };
  /// The words of [text], without accents. With [stem] an English word is cut
  /// back to what its forms have in common. In a [search], small words such as
  /// "with" are left out.
  static Set<String> of(String text, {bool stem = false, bool search = false}) {
    final words = plainLetters(text)
        .split(_between)
        .where((word) => word.isNotEmpty)
        .toSet();
    final telling = search && stem ? words.difference(_small) : words;
    final used = telling.isEmpty ? words : telling;
    return stem ? {for (final word in used) _stem(word)} : used;
  }

  static final _hissing = RegExp(r'(ss|x|z|ch|sh|o)es$');
  static final _double = RegExp(r'([bdfgmnprt])\1$');

  /// Rough, but the same for what is searched and what is found.
  static String _stem(String word) {
    var stem = word;
    if (stem.length > 4 && stem.endsWith('ies')) {
      stem = '${stem.substring(0, stem.length - 3)}y';
    } else if (stem.length > 4 && _hissing.hasMatch(stem)) {
      stem = stem.substring(0, stem.length - 2);
    } else if (stem.length > 3 &&
        stem.endsWith('s') &&
        !stem.endsWith('ss') &&
        !stem.endsWith('us')) {
      stem = stem.substring(0, stem.length - 1);
    }
    for (final ending in const ['ing', 'ed']) {
      if (stem.length >= ending.length + 4 && stem.endsWith(ending)) {
        stem = stem
            .substring(0, stem.length - ending.length)
            .replaceFirstMapped(_double, (m) => m[1]!);
        break;
      }
    }
    return stem.length > 3 && stem.endsWith('e')
        ? stem.substring(0, stem.length - 1)
        : stem;
  }
}
