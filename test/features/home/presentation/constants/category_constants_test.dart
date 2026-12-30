import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:moneko/features/home/presentation/constants/category_catalog.generated.dart'
    show catalogCategoryArtwork;
import 'package:moneko/features/home/presentation/constants/category_constants.dart';
import 'package:moneko/features/home/presentation/constants/custom_category_icon_options.dart';
import 'package:moneko/features/home/presentation/constants/custom_category_style_overrides.dart';
import 'package:moneko/features/home/presentation/models/parsed_expense.dart';
import 'package:moneko/l10n/app_localizations.dart';

void main() {
  tearDown(() {
    setUserCustomCategoryNames(const <String>[]);
    setCustomCategoryStyleOverrides(<String, CustomCategoryStyle>{});
  });

  // Support tickets: a custom "vacation" showed and saved as Travel; Production
  // has users whose own "car", "lunch", "transport" or "gas" categories were
  // shown as Car repairs, Food & drinks, Public transport, Heating & gas.
  group("a user's own category is never read as a built-in look-alike", () {
    setUp(
      () => setUserCustomCategoryNames([
        'Vacation',
        'car',
        ' Lunch ',
        'gas',
        'transport',
        'Reisen',
      ]),
    );

    test('keeps its key, label source and grouping', () {
      for (final name in ['vacation', 'car', 'lunch', 'gas', 'transport']) {
        expect(canonicalizeCategoryKey(name), name);
        expect(canonicalizeCategoryKey(name.toUpperCase()), name);
        expect(normalizeCategory(name), name);
        expect(resolveBuiltinCategoryKeyAcrossLocales(name), isNull);
      }
      // A custom name that is a built-in label in another language.
      expect(canonicalizeCategoryKey('Reisen'), 'reisen');
    });

    test('AI results keep the user category', () {
      final parsed = ParsedExpense.fromJson({
        'amount': 120,
        'category': 'Vacation',
        'currency': 'EUR',
        'date': '2026-12-18',
      });
      expect(parsed.category, 'vacation');
    });

    test('a built-in filter does not include a user category', () {
      expect(
        categoryFeedFilterValuesForKey('travel'),
        isNot(contains('vacation')),
      );
      expect(
        categoryFeedFilterValuesForKey('car repairs'),
        isNot(contains('car')),
      );
      expect(categoryFeedFilterValuesForKey('vacation'), ['vacation']);
      setUserCustomCategoryNames(const <String>[]);
      expect(categoryFeedFilterValuesForKey('travel'), contains('vacation'));
    });

    test('built-in names and other aliases are unchanged', () {
      expect(canonicalizeCategoryKey('travel'), 'travel');
      expect(normalizeCategory('hotel'), 'hotels');
      expect(canonicalizeCategoryKey('dining'), 'restaurants');
    });

    test('without a custom category the alias still applies', () {
      setUserCustomCategoryNames(const <String>[]);
      expect(normalizeCategory('vacation'), 'travel');
      expect(canonicalizeCategoryKey('car'), 'car repairs');
    });
  });

  group('shared transaction category styling', () {
    test('ignores a viewer-specific category style override', () {
      setCustomCategoryStyleOverrides({
        'groceries': CustomCategoryStyle(
          colorArgb: Colors.red.toARGB32(),
          iconKey: 'restaurant',
        ),
      });

      expect(getCategoryColor('groceries').toARGB32(), Colors.red.toARGB32());
      expect(
        getSharedTransactionCategoryColor('groceries').toARGB32(),
        categoryColors['groceries']!.toARGB32(),
      );

      final sharedImage =
          buildCategoryIcon('groceries', useCustomStyleOverrides: false)
              as Image;
      final personalImage =
          buildCategoryIcon('groceries', useCustomStyleOverrides: true)
              as Image;
      expect(
        (sharedImage.image as AssetImage).assetName,
        'lib/assets/images/category/life-home/groceries.png',
      );
      expect(
        (personalImage.image as AssetImage).assetName,
        'lib/assets/images/category/restaurant.png',
      );
    });
  });

  test('every saved custom category key has a bundled image file', () {
    expect(customCategoryIconKeys, hasLength(53));

    for (final key in customCategoryIconKeys) {
      final asset = getCustomCategoryIconImageAsset(key);
      expect(asset, isNotNull, reason: 'No image path for $key');
      expect(
        File(asset!).existsSync(),
        isTrue,
        reason: 'Missing image for $key',
      );
    }
  });

  test('every built-in category resolves to an existing image file', () {
    final categories = categoryColors.keys;
    expect(categories, hasLength(151));

    for (final category in categories) {
      final asset = getCategoryImageAsset(category);
      expect(asset, isNotNull, reason: 'No image path for $category');
      expect(
        File(asset!).existsSync(),
        isTrue,
        reason: 'Missing image for $category',
      );
    }
  });

  test('no two default categories share the same picture', () {
    final categoryByPicture = <String, String>{};
    for (final category in catalogCategoryArtwork.keys) {
      final picture = base64Encode(
        File(getCategoryImageAsset(category)!).readAsBytesSync(),
      );
      expect(
        categoryByPicture[picture],
        isNull,
        reason: '$category has the picture of ${categoryByPicture[picture]}',
      );
      categoryByPicture[picture] = category;
    }
  });

  test('no two custom category icons share the same picture', () {
    final keyByPicture = <String, String>{};
    for (final key in customCategoryIconKeys) {
      final picture = base64Encode(
        File(getCustomCategoryIconImageAsset(key)!).readAsBytesSync(),
      );
      expect(
        keyByPicture[picture],
        isNull,
        reason: '$key has the picture of ${keyByPicture[picture]}',
      );
      keyByPicture[picture] = key;
    }
  });

  testWidgets('every category image is present in the Flutter asset bundle', (
    tester,
  ) async {
    final assets = (await AssetManifest.loadFromAssetBundle(
      rootBundle,
    )).listAssets().toSet();
    for (final category in [
      ...getExpenseCategories(),
      ...getIncomeCategories(),
    ]) {
      expect(
        assets,
        contains(getCategoryImageAsset(category)),
        reason: category,
      );
    }
    for (final key in customCategoryIconKeys) {
      expect(
        assets,
        contains(getCustomCategoryIconImageAsset(key)),
        reason: key,
      );
    }
  });

  test('custom categories use the generic tag image', () {
    final image = buildCategoryIcon('custom category') as Image;

    expect(
      (image.image as AssetImage).assetName,
      'lib/assets/images/category/tag.png',
    );
  });

  group('normalizeCategory', () {
    test('returns canonical category when already normalized', () {
      expect(normalizeCategory('groceries'), 'groceries');
      expect(normalizeCategory('restaurants'), 'restaurants');
      expect(normalizeCategory('rent'), 'rent');
      expect(normalizeCategory('travel'), 'travel');
    });

    test('normalizes to lowercase and trims whitespace', () {
      expect(normalizeCategory('  Groceries  '), 'groceries');
      expect(normalizeCategory('RESTAURANTS'), 'restaurants');
      expect(normalizeCategory('  RENT  '), 'rent');
    });

    test('maps food aliases to food & drinks', () {
      expect(normalizeCategory('food'), 'food & drinks');
      expect(normalizeCategory('food and drinks'), 'food & drinks');
      expect(normalizeCategory('Food'), 'food & drinks');
    });

    test('maps restaurant alias to restaurants', () {
      expect(normalizeCategory('restaurant'), 'restaurants');
      expect(normalizeCategory('Restaurant'), 'restaurants');
    });

    test('maps takeout and delivery aliases', () {
      expect(normalizeCategory('takeout'), 'takeout & delivery');
      expect(normalizeCategory('delivery'), 'takeout & delivery');
      expect(normalizeCategory('Takeout'), 'takeout & delivery');
    });

    test('maps coffee and tea aliases', () {
      expect(normalizeCategory('coffee'), 'coffee & tea');
      expect(normalizeCategory('tea'), 'coffee & tea');
      expect(normalizeCategory('Coffee'), 'coffee & tea');
    });

    test('maps snack to snacks', () {
      expect(normalizeCategory('snack'), 'snacks');
      expect(normalizeCategory('Snack'), 'snacks');
    });

    test('maps grocery to groceries', () {
      expect(normalizeCategory('grocery'), 'groceries');
      expect(normalizeCategory('Grocery'), 'groceries');
    });

    test('maps home to home repairs', () {
      expect(normalizeCategory('home'), 'home repairs');
      expect(normalizeCategory('Home'), 'home repairs');
    });

    test('maps appliance to appliances', () {
      expect(normalizeCategory('appliance'), 'appliances');
      expect(normalizeCategory('Appliance'), 'appliances');
    });

    test('maps decor to home decor', () {
      expect(normalizeCategory('decor'), 'home decor');
      expect(normalizeCategory('Decor'), 'home decor');
    });

    test('maps electric to electricity', () {
      expect(normalizeCategory('electric'), 'electricity');
      expect(normalizeCategory('Electric'), 'electricity');
    });

    test('maps gas to heating & gas', () {
      expect(normalizeCategory('gas'), 'heating & gas');
      expect(normalizeCategory('Gas'), 'heating & gas');
    });

    test('maps phone to phone bill', () {
      expect(normalizeCategory('phone'), 'phone bill');
      expect(normalizeCategory('Phone'), 'phone bill');
    });

    test('maps trash to trash & recycling', () {
      expect(normalizeCategory('trash'), 'trash & recycling');
      expect(normalizeCategory('Trash'), 'trash & recycling');
    });

    test('maps security to home security', () {
      expect(normalizeCategory('security'), 'home security');
      expect(normalizeCategory('Security'), 'home security');
    });

    test('maps laundry to laundry / dry cleaning', () {
      expect(normalizeCategory('laundry'), 'laundry / dry cleaning');
      expect(normalizeCategory('Laundry'), 'laundry / dry cleaning');
    });

    test('maps moving to moving costs', () {
      expect(normalizeCategory('moving'), 'moving costs');
      expect(normalizeCategory('Moving'), 'moving costs');
    });

    test('maps transport to public transport', () {
      expect(normalizeCategory('transport'), 'public transport');
      expect(normalizeCategory('Transport'), 'public transport');
    });

    test('maps uber and taxi to taxi & ride apps', () {
      expect(normalizeCategory('uber'), 'taxi & ride apps');
      expect(normalizeCategory('taxi'), 'taxi & ride apps');
      expect(normalizeCategory('Uber'), 'taxi & ride apps');
      expect(normalizeCategory('Taxi'), 'taxi & ride apps');
    });

    test('maps public transit aliases', () {
      expect(normalizeCategory('bus'), 'public transport');
      expect(normalizeCategory('train'), 'public transport');
      expect(normalizeCategory('subway'), 'public transport');
      expect(normalizeCategory('metro'), 'public transport');
      expect(normalizeCategory('Bus'), 'public transport');
    });

    test('maps gasoline and fuel to fuel / gas', () {
      expect(normalizeCategory('gasoline'), 'fuel / gas');
      expect(normalizeCategory('fuel'), 'fuel / gas');
      expect(normalizeCategory('Fuel'), 'fuel / gas');
    });

    test('maps car and auto to car repairs', () {
      expect(normalizeCategory('car'), 'car repairs');
      expect(normalizeCategory('auto'), 'car repairs');
      expect(normalizeCategory('Car'), 'car repairs');
    });

    test('maps generic insurance to insurance', () {
      expect(normalizeCategory('insurance'), 'insurance');
      expect(normalizeCategory('Insurance'), 'insurance');
      expect(normalizeCategory('auto insurance'), 'car insurance');
    });

    test('maps health aliases to medical care', () {
      expect(normalizeCategory('health'), 'medical care');
      expect(normalizeCategory('dental'), 'dental care');
      expect(normalizeCategory('vision'), 'eye care');
      expect(normalizeCategory('pharmacy'), 'pharmacy');
      expect(normalizeCategory('doctor'), 'medical care');
      expect(normalizeCategory('hospital'), 'medical care');
    });

    test('maps gym and fitness aliases', () {
      expect(normalizeCategory('gym'), 'fitness & gym');
      expect(normalizeCategory('fitness'), 'fitness');
      expect(normalizeCategory('sports'), 'sports & exercise');
      expect(normalizeCategory('Gym'), 'fitness & gym');
    });

    test('maps education aliases', () {
      expect(normalizeCategory('education'), 'education');
      expect(normalizeCategory('school'), 'courses & classes');
      expect(normalizeCategory('university'), 'courses & classes');
      expect(normalizeCategory('college'), 'courses & classes');
      expect(normalizeCategory('course'), 'courses & classes');
    });

    test('maps book aliases', () {
      expect(normalizeCategory('book'), 'books & study materials');
      expect(normalizeCategory('books'), 'books & study materials');
      expect(normalizeCategory('supplies'), 'household supplies');
    });

    test('maps clothing aliases', () {
      expect(normalizeCategory('clothing'), 'clothing & shoes');
      expect(normalizeCategory('shoes'), 'clothing & shoes');
      expect(normalizeCategory('accessories'), 'clothing & shoes');
      expect(normalizeCategory('Clothing'), 'clothing & shoes');
    });

    test('maps entertainment aliases', () {
      expect(normalizeCategory('entertainment'), 'entertainment');
      expect(normalizeCategory('movie'), 'movies & shows');
      expect(normalizeCategory('cinema'), 'movies & shows');
      expect(normalizeCategory('theater'), 'movies & shows');
      expect(normalizeCategory('concert'), 'concerts & events');
      expect(normalizeCategory('music'), 'music & streaming');
      expect(normalizeCategory('game'), 'games & apps');
      expect(normalizeCategory('gaming'), 'games & apps');
      expect(normalizeCategory('streaming'), 'music & streaming');
      expect(normalizeCategory('netflix'), 'music & streaming');
      expect(normalizeCategory('disney'), 'music & streaming');
    });

    test('maps travel aliases', () {
      expect(normalizeCategory('travel'), 'travel');
      expect(normalizeCategory('vacation'), 'travel');
      expect(normalizeCategory('hotel'), 'hotels');
      expect(normalizeCategory('airbnb'), 'hotels');
      expect(normalizeCategory('flight'), 'flights');
      expect(normalizeCategory('airline'), 'flights');
    });

    test('maps donation and charity', () {
      expect(normalizeCategory('donation'), 'charity');
      expect(normalizeCategory('charity'), 'charity');
      expect(normalizeCategory('Donation'), 'charity');
    });

    test('maps pet aliases', () {
      expect(normalizeCategory('pet'), 'pet supplies');
      expect(normalizeCategory('pet food'), 'pet food');
      expect(normalizeCategory('pet supplies'), 'pet supplies');
      expect(normalizeCategory('vet'), 'vet visits');
    });

    test('maps personal care aliases', () {
      expect(normalizeCategory('personal'), 'personal care');
      expect(normalizeCategory('haircut'), 'personal care');
      expect(normalizeCategory('salon'), 'personal care');
      expect(normalizeCategory('spa'), 'personal care');
      expect(normalizeCategory('beauty'), 'personal care');
      expect(normalizeCategory('cosmetics'), 'personal care');
      expect(normalizeCategory('skincare'), 'personal care');
    });

    test('maps banking aliases', () {
      expect(normalizeCategory('bank'), 'bank fees');
      expect(normalizeCategory('atm'), 'bank fees');
      expect(normalizeCategory('fee'), 'bank fees');
      expect(normalizeCategory('interest'), 'interest income');
    });

    test('maps tax aliases', () {
      expect(normalizeCategory('tax'), 'taxes');
      expect(normalizeCategory('government'), 'taxes');
      expect(normalizeCategory('fine'), 'fines');
    });

    test('maps legal aliases', () {
      expect(normalizeCategory('legal'), 'professional services');
      expect(normalizeCategory('lawyer'), 'professional services');
      expect(normalizeCategory('court'), 'professional services');
    });

    test('maps business aliases', () {
      expect(normalizeCategory('business'), 'business expenses');
      expect(normalizeCategory('office'), 'business expenses');
      expect(normalizeCategory('work'), 'business expenses');
      expect(normalizeCategory('professional'), 'business expenses');
    });

    test('performs fuzzy matching for partial matches', () {
      expect(normalizeCategory('grocery store'), 'groceries');
      expect(normalizeCategory('restaurant bill'), 'restaurants');
      expect(normalizeCategory('car payment'), 'car repairs');
    });

    test('returns normalized input when no mapping found', () {
      expect(normalizeCategory('unknown category'), 'unknown category');
      expect(normalizeCategory('random'), 'random');
      expect(normalizeCategory('xyz'), 'xyz');
    });

    test('handles empty string', () {
      expect(normalizeCategory(''), '');
    });

    test('handles special characters', () {
      expect(normalizeCategory('food & drinks'), 'food & drinks');
      expect(
        normalizeCategory('laundry / dry cleaning'),
        'laundry / dry cleaning',
      );
    });

    test('handles mixed case with spaces', () {
      expect(normalizeCategory('  Food And Drinks  '), 'food & drinks');
      expect(normalizeCategory('  GROCERY STORE  '), 'groceries');
    });
  });

  group('canonicalizeCategoryKey', () {
    test('merges separator variants for built-in categories', () {
      expect(canonicalizeCategoryKey('takeout/delivery'), 'takeout & delivery');
      expect(
        canonicalizeCategoryKey('Takeout / Delivery'),
        'takeout & delivery',
      );
      expect(
        canonicalizeCategoryKey('takeout and delivery'),
        'takeout & delivery',
      );
    });

    test('preserves custom categories containing built-in words', () {
      expect(canonicalizeCategoryKey('cat insurance'), 'cat insurance');
      expect(canonicalizeCategoryKey('food truck'), 'food truck');
    });
  });

  group('categoryFeedFilterValuesForKey', () {
    test('includes aliases that canonicalize to the selected category', () {
      final filters = categoryFeedFilterValuesForKey('food & drinks');

      expect(filters, contains('food & drinks'));
      expect(filters, contains('food'));
      expect(filters, contains('food and drinks'));
      expect(filters, contains('lunch'));
    });

    test('falls back to the custom category key when no aliases exist', () {
      expect(categoryFeedFilterValuesForKey('weekend market'), [
        'weekend market',
      ]);
    });
  });

  test(
    'the default catalogue contains 38 expense, 10 income and 4 special categories',
    () {
      expect(getExpenseCategories(), [
        'groceries',
        'dining out',
        'coffee & snacks',
        'shopping',
        'clothing & shoes',
        'electronics & tech',
        'rent',
        'mortgage',
        'utilities',
        'household',
        'home maintenance',
        'insurance',
        'internet & phone',
        'furniture & appliances',
        'transportation',
        'fuel gas',
        'car maintenance',
        'parking & tolls',
        'travel',
        'flights',
        'hotels',
        'healthcare',
        'pharmacy',
        'fitness',
        'personal care',
        'kids',
        'pets',
        'business expenses',
        'education',
        'entertainment',
        'subscriptions',
        'hobbies',
        'gifts',
        'charity',
        'debt payments',
        'taxes',
        'fees & charges',
        'other',
        'savings',
        'transfers',
        'uncategorized',
      ]);
      expect(getIncomeCategories(), [
        'salary',
        'bonus and tips',
        'freelance income',
        'rental income',
        'investment income',
        'pension',
        'cashback',
        'refunds',
        'gift',
        'income',
        'transfers',
        'investments',
      ]);
      expect({
        ...getExpenseCategories(),
        ...getIncomeCategories(),
      }, hasLength(52));
    },
  );

  test('retains existing category keys and assets for historical entries', () {
    expect(canonicalizeCategoryKey('fuel / gas'), 'fuel / gas');
    expect(canonicalizeCategoryKey('fuel gas'), 'fuel gas');
    expect(
      getCategoryImageAsset('fuel gas'),
      getCategoryImageAsset('fuel / gas'),
    );
    expect(normalizeCategory('restaurants'), 'restaurants');
    expect(normalizeCategory('gifts and donations'), 'gifts and donations');
    expect(normalizeCategory('taxes and fees'), 'taxes and fees');
    expect(
      isSupportedBuiltinCategoryForType('restaurants', isIncome: false),
      isTrue,
    );
    expect(
      isSupportedBuiltinCategoryForType('interest income', isIncome: true),
      isTrue,
    );
  });

  test('uses the requested English labels', () {
    final labels = categoryTranslationsForLocale('en');
    expect(labels['transportation'], 'Transport');
    expect(labels['business expenses'], 'Work & Business');
    expect(labels['income'], 'Other Income');
    expect(labels['fuel gas'], 'Fuel');
    expect(labels['bonus and tips'], 'Bonus & Tips');
    expect(labels['hotels'], 'Accommodation');
    expect(labels['gift'], 'Gifts Received');
  });

  test('each selectable category has localized labels and bundled artwork', () {
    final keys = {...getExpenseCategories(), ...getIncomeCategories()};
    for (final locale in AppLocalizations.supportedLocales) {
      final labels = categoryTranslationsForLocale(locale.toString());
      for (final key in keys) {
        expect(labels[key], isNotEmpty, reason: '$locale/$key');
        expect(getCategoryImageAsset(key), isNotNull, reason: key);
      }
    }
    expect(categoryTranslationsForLocale('ja')['dining out'], '外食');
    expect(categoryTranslationsForLocale('zh-TW')['gift'], '收到的禮物');
    expect(
      categoryTranslationsForLocale('ur')['fees & charges'],
      'فیس اور چارجز',
    );
  });

  group('resolveBuiltinCategoryKey', () {
    Future<String?> resolveForLocale(
      WidgetTester tester,
      String value, {
      Locale locale = const Locale('en'),
    }) async {
      String? result;
      await tester.pumpWidget(
        MaterialApp(
          locale: locale,
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: Builder(
            builder: (context) {
              result = resolveBuiltinCategoryKey(context, value);
              return const SizedBox.shrink();
            },
          ),
        ),
      );
      await tester.pumpAndSettle();
      return result;
    }

    testWidgets('returns canonical key for canonical category', (tester) async {
      expect(await resolveForLocale(tester, 'groceries'), 'groceries');
    });

    testWidgets('returns canonical key for localized builtin category', (
      tester,
    ) async {
      late String localizedGroceries;
      await tester.pumpWidget(
        MaterialApp(
          locale: const Locale('zh'),
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: Builder(
            builder: (context) {
              localizedGroceries = getCategoryTranslation(context, 'groceries');
              return const SizedBox.shrink();
            },
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(
        await resolveForLocale(
          tester,
          localizedGroceries,
          locale: const Locale('zh'),
        ),
        'groceries',
      );
    });

    testWidgets('returns null for non-builtin custom category', (tester) async {
      expect(await resolveForLocale(tester, 'stationery club'), isNull);
    });
  });

  group('resolveBuiltinCategoryKeyAcrossLocales', () {
    test(
      'resolves localized built-in categories across all supported locales',
      () {
        for (final locale in AppLocalizations.supportedLocales) {
          final l10n = lookupAppLocalizations(locale);

          expect(
            resolveBuiltinCategoryKeyAcrossLocales(l10n.categorySoftwareTools),
            'software tools',
            reason: 'software tools should resolve for $locale',
          );
          expect(
            resolveBuiltinCategoryKeyAcrossLocales(l10n.categoryLicensingFees),
            'licensing & fees',
            reason: 'licensing & fees should resolve for $locale',
          );
          expect(
            resolveBuiltinCategoryKeyAcrossLocales(l10n.categoryUncategorized),
            'uncategorized',
            reason: 'uncategorized should resolve for $locale',
          );
        }
      },
    );

    test('keeps custom categories unresolved', () {
      expect(resolveBuiltinCategoryKeyAcrossLocales('My custom label'), isNull);
    });
  });
}
