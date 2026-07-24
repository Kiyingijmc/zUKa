// F035 — the Vendor Booths Manager (sub-project A1, §17): booth/company/item
// models + mapping, the pure category-kind + price parsing, the error
// classifiers, and the `/vendor/booths` list + editor through the REAL router
// (loading / first-time / populated / at-cap / error states, and the 3-band
// editor). No Supabase, no network — a FakeVendorBoothsRepository backs it all.
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:zuka/app/router.dart';
import 'package:zuka/core/rpc/zuka_rpc_client.dart';
import 'package:zuka/core/rpc/zuka_rpc_exception.dart';
import 'package:zuka/core/theme/zuka_theme.dart';
import 'package:zuka/features/vendor/booth_editor_screen.dart';
import 'package:zuka/features/vendor/vendor_booth_widgets.dart';
import 'package:zuka/features/vendor/vendor_booths_models.dart';
import 'package:zuka/features/vendor/vendor_booths_providers.dart';
import 'package:zuka/features/vendor/vendor_booths_repository.dart';

// autoRefreshToken OFF — the default GoTrueClient starts a periodic refresh timer
// that leaks past widget-tree disposal (same guard as vendor_events_test).
final _dummy = SupabaseClient(
  'http://localhost',
  'k',
  authOptions: const AuthClientOptions(autoRefreshToken: false),
);

VendorBoothCompany _company({
  bool vendorStatus = true,
  String plan = 'free',
  int? max = 3,
  int active = 1,
}) =>
    VendorBoothCompany(
      companyId: 'c-1',
      name: 'Mama Aisha Co',
      vendorStatus: vendorStatus,
      plan: plan,
      maxActiveTemplates: max,
      activeTemplateCount: active,
    );

VendorBooth _booth({
  String id = 't-1',
  String name = 'Mama Aisha Kitchen',
  String? categoryName = 'Food & Drink',
  String? categoryId = 'cat-food',
  int usedAt = 0,
  bool locked = false,
  List<String> live = const [],
}) =>
    VendorBooth(
      templateId: id,
      vendorCompanyId: 'c-1',
      name: name,
      vendorCategoryId: categoryId,
      categoryName: categoryName,
      version: 1,
      usedAtCount: usedAt,
      categoryLocked: locked,
      liveGatheringRefs: live,
    );

class FakeBoothsRepo extends VendorBoothsRepository {
  FakeBoothsRepo() : super(ZukaRpcClient(_dummy), _dummy);

  List<VendorBoothCompany> companies = [_company()];
  List<VendorBooth> booths = const [];
  List<VendorCategory> categories = const [
    VendorCategory(id: 'cat-food', name: 'Food & Drink', sortOrder: 1),
    VendorCategory(id: 'cat-merch', name: 'Merch / Goods', sortOrder: 2),
  ];
  Object? boothsError;

  @override
  Future<List<VendorBoothCompany>> listMyCompanies() async => companies;

  @override
  Future<List<VendorBooth>> listMyBooths() async {
    if (boothsError != null) throw boothsError!;
    return booths;
  }

  @override
  Future<List<VendorCategory>> listActiveCategories() async => categories;

  @override
  Future<List<BoothItemDraft>> loadBoothItems(String templateId) async =>
      const [];
}

Future<void> _pumpBooths(WidgetTester t, FakeBoothsRepo repo) async {
  await t.pumpWidget(
    ProviderScope(
      overrides: [vendorBoothsRepositoryProvider.overrideWithValue(repo)],
      child: MaterialApp.router(
        theme: ZukaTheme.dark,
        routerConfig: buildRouter(initialLocation: '/vendor/booths'),
      ),
    ),
  );
  await t.pumpAndSettle();
}

void main() {
  group('VendorBooth / VendorBoothCompany mapping (mutation teeth)', () {
    test('VendorBooth.fromRow maps the RPC row shape, refs + nullable category',
        () {
      final b = VendorBooth.fromRow(<String, dynamic>{
        'template_id': 't-9',
        'vendor_company_id': 'c-9',
        'name': 'Craft Stall',
        'vendor_category_id': null,
        'category_name': null,
        'version': 3,
        'used_at_count': 2,
        'category_locked': true,
        'live_gathering_refs': ['g-1', 'g-2'],
      });
      expect(b.templateId, 't-9');
      expect(b.vendorCategoryId, isNull);
      expect(b.categoryName, isNull);
      expect(b.version, 3);
      expect(b.categoryLocked, isTrue);
      expect(b.isLiveNow, isTrue);
      expect(b.liveGatheringRefs, ['g-1', 'g-2']);
      expect(b.usedAtLabel, 'used at 2 gatherings');
    });

    test('usedAtLabel is null (never "used at 0") when the count is zero', () {
      expect(_booth(usedAt: 0).usedAtLabel, isNull);
      expect(_booth(usedAt: 1).usedAtLabel, 'used at 1 gathering');
    });

    test('isLiveNow only when a live gathering ref exists', () {
      expect(_booth(live: const []).isLiveNow, isFalse);
      expect(_booth(live: const ['g-1']).isLiveNow, isTrue);
    });

    test('company cap logic: capKnown + atCap', () {
      expect(_company(max: 3, active: 2).atCap, isFalse);
      expect(_company(max: 3, active: 3).atCap, isTrue);
      expect(_company(max: 3, active: 4).atCap, isTrue);
      expect(_company(max: null, active: 99).atCap, isFalse); // uncapped
      expect(_company(max: null).capKnown, isFalse);
      expect(_company(max: 3).capKnown, isTrue);
    });

    test('VendorBoothCompany.fromRow maps the extended get_vendor_company shape',
        () {
      final c = VendorBoothCompany.fromRow(<String, dynamic>{
        'id': 'c-1',
        'name': 'Co',
        'vendor_status': true,
        'plan': 'free',
        'max_active_templates': 3,
        'active_template_count': 3,
      });
      expect(c.vendorStatus, isTrue);
      expect(c.maxActiveTemplates, 3);
      expect(c.atCap, isTrue);
    });
  });

  group('actingBoothCompany (pure selection)', () {
    test('picks the first vendor_status company; null when none', () {
      expect(actingBoothCompany(const []), isNull);
      expect(
        actingBoothCompany([_company(vendorStatus: false)]),
        isNull,
      );
      final picked = actingBoothCompany([
        _company(vendorStatus: false),
        _company(vendorStatus: true),
      ]);
      expect(picked, isNotNull);
      expect(picked!.vendorStatus, isTrue);
    });
  });

  group('BoothCategoryKind.fromName (heuristic + generic fallback)', () {
    test('maps the three curated kinds and falls back to generic', () {
      expect(BoothCategoryKind.fromName('Food & Drink'), BoothCategoryKind.food);
      expect(BoothCategoryKind.fromName('Bar'), BoothCategoryKind.food);
      expect(BoothCategoryKind.fromName('Merch / Goods'), BoothCategoryKind.merch);
      expect(BoothCategoryKind.fromName('Crafts'), BoothCategoryKind.merch);
      expect(BoothCategoryKind.fromName('Services'), BoothCategoryKind.service);
      expect(BoothCategoryKind.fromName('Henna & Nails'),
          BoothCategoryKind.generic);
      expect(BoothCategoryKind.fromName(null), BoothCategoryKind.generic);
    });
  });

  group('BoothItemDraft <-> JSON (curated schema storage)', () {
    test('food item maps section→category, note→attributes.note', () {
      final d = const BoothItemDraft(
        name: 'Rolex',
        priceUgx: 3000,
        available: true,
        section: 'Mains',
        note: 'spicy',
      );
      final j = d.toItemJson(0);
      expect(j['name'], 'Rolex');
      expect(j['price_ugx'], 3000);
      expect(j['category'], 'Mains');
      expect(j['available'], true);
      expect(j['sort_order'], 0);
      expect((j['attributes'] as Map)['note'], 'spicy');
    });

    test('service item maps duration→attributes.duration_min', () {
      final d = const BoothItemDraft(
          name: 'Braids', priceUgx: 50000, durationMin: 90);
      final j = d.toItemJson(2);
      expect((j['attributes'] as Map)['duration_min'], 90);
      expect(j['category'], isNull);
    });

    test('fromMenuItemRow round-trips section + attributes', () {
      final d = BoothItemDraft.fromMenuItemRow(<String, dynamic>{
        'name': 'Tee',
        'price_ugx': 25000,
        'category': null,
        'available': false,
        'attributes': {'variant': 'Large'},
      });
      expect(d.name, 'Tee');
      expect(d.priceUgx, 25000);
      expect(d.available, isFalse);
      expect(d.variant, 'Large');
    });
  });

  group('PriceInput parse/format (UGX integer, no decimals)', () {
    test('parse strips grouping; blank → null', () {
      expect(PriceInput.parse('3,000'), 3000);
      expect(PriceInput.parse('UGX 12000'), 12000);
      expect(PriceInput.parse(''), isNull);
      expect(PriceInput.parse('abc'), isNull);
      expect(PriceInput.parse('0'), 0);
    });
    test('format groups thousands', () {
      expect(PriceInput.format(3000), '3,000');
      expect(PriceInput.format(1234567), '1,234,567');
      expect(PriceInput.format(50), '50');
    });
  });

  group('classifySaveError (pure copy mapping)', () {
    test('network → the calm offline path', () {
      final o = classifySaveError(
        const ZukaRpcException(userMessage: 'x', isNetwork: true),
        isNewLineage: true,
      );
      expect(o.isNetwork, isTrue);
      expect(o.message, contains('Offline'));
    });
    test('new-lineage 23514 → the exact plan-cap race copy', () {
      final o = classifySaveError(
        const ZukaRpcException(userMessage: 'x', rawCode: '23514'),
        isNewLineage: true,
      );
      expect(o.message, "Couldn't add this booth — you're at your plan limit now.");
    });
    test('re-save 23514 → the category-lock copy', () {
      final o = classifySaveError(
        const ZukaRpcException(userMessage: 'x', rawCode: '23514'),
        isNewLineage: false,
      );
      expect(o.message, contains('category is fixed'));
    });
  });

  group('classifyDeactivateError (pure — distinguished by category_locked)', () {
    test('locked booth → the paid-used guard copy', () {
      final m = classifyDeactivateError(
        const ZukaRpcException(userMessage: 'x', rawCode: '23514'),
        categoryLocked: true,
      );
      expect(m, contains('sold at a paid event'));
    });
    test('unlocked booth → the attached-to-gathering guard copy', () {
      final m = classifyDeactivateError(
        const ZukaRpcException(userMessage: 'x', rawCode: '23514'),
        categoryLocked: false,
      );
      expect(m, contains('upcoming or live gathering'));
    });
    test('network → re-check copy, never auto-retry', () {
      final m = classifyDeactivateError(
        const ZukaRpcException(userMessage: 'x', isNetwork: true),
        categoryLocked: false,
      );
      expect(m, contains('refresh'));
    });
  });

  group('/vendor/booths list (real router)', () {
    testWidgets('first-time empty state — copy verbatim + create CTA',
        (t) async {
      await _pumpBooths(t, FakeBoothsRepo()..booths = const []);
      expect(find.text('Set up your first booth.'), findsOneWidget);
      expect(find.textContaining('build it once, reuse it anywhere'),
          findsOneWidget);
      expect(find.text('Create your first booth'), findsOneWidget);
    });

    testWidgets('populated — a BoothCard per lineage + PlanCapMeter', (t) async {
      final repo = FakeBoothsRepo()
        ..companies = [_company(active: 2)]
        ..booths = [_booth(name: 'Kitchen'), _booth(id: 't-2', name: 'Drinks')];
      await _pumpBooths(t, repo);
      expect(find.byType(BoothCard), findsNWidgets(2));
      expect(find.text('Kitchen'), findsOneWidget);
      expect(find.text('2 of 3 booths'), findsOneWidget);
      expect(find.text('+ New booth'), findsOneWidget);
    });

    testWidgets('at-cap — + New booth disabled with the exact copy, no Upgrade',
        (t) async {
      final repo = FakeBoothsRepo()
        ..companies = [_company(active: 3)]
        ..booths = [
          _booth(id: 't-1'),
          _booth(id: 't-2'),
          _booth(id: 't-3'),
        ];
      await _pumpBooths(t, repo);
      expect(find.textContaining("You're using all 3 booths on the free plan"),
          findsOneWidget);
      expect(find.textContaining('edit or remove a booth to free a slot'),
          findsOneWidget);
      expect(find.text('Upgrade'), findsNothing);
      final button = t.widget<FilledButton>(
        find.ancestor(
          of: find.text('+ New booth'),
          matching: find.byType(FilledButton),
        ),
      );
      expect(button.onPressed, isNull); // disabled at cap
    });

    testWidgets('error → offline/inline note + Retry', (t) async {
      final repo = FakeBoothsRepo()
        ..boothsError = const ZukaRpcException(
            userMessage: 'Something went wrong — try again.');
      await _pumpBooths(t, repo);
      expect(find.text('Retry'), findsOneWidget);
    });

    testWidgets('coral spine + "Live now" only when the booth is live now',
        (t) async {
      final repo = FakeBoothsRepo()
        ..booths = [_booth(name: 'Live Stall', live: const ['g-1'])];
      await _pumpBooths(t, repo);
      expect(find.text('Live now'), findsOneWidget);
    });
  });

  group('booth editor (real router, opened from the list)', () {
    testWidgets('Create → 3-band editor with category chips + Save booth',
        (t) async {
      await _pumpBooths(t, FakeBoothsRepo()..booths = const []);
      await t.tap(find.text('Create your first booth'));
      await t.pumpAndSettle();

      expect(find.byType(BoothEditorScreen), findsOneWidget);
      expect(find.text('New booth'), findsWidgets);
      expect(find.text('Core'), findsOneWidget);
      // Category chips from the fake categories (Core band, on screen).
      expect(find.text('Food & Drink'), findsOneWidget);
      // Save booth lives in the always-visible bottom bar.
      expect(find.text('Save booth'), findsOneWidget);
      // The Settings band is the last child of the editor's lazy ListView, so
      // it is below the fold and unbuilt until scrolled into view. Scroll to it
      // before asserting — it is honest design-ahead, never a silently-dropped
      // field.
      await t.scrollUntilVisible(
        find.text('Settings'),
        300,
        scrollable: find
            .descendant(
              of: find.byType(BoothEditorScreen),
              matching: find.byType(Scrollable),
            )
            .first,
      );
      await t.pumpAndSettle();
      expect(find.text('Settings'), findsOneWidget);
      expect(find.textContaining('coming soon'), findsWidgets);
    });

    testWidgets('empty name → validation blocks the save (no pop)', (t) async {
      await _pumpBooths(t, FakeBoothsRepo()..booths = const []);
      await t.tap(find.text('Create your first booth'));
      await t.pumpAndSettle();

      await t.tap(find.text('Save booth'));
      await t.pumpAndSettle();
      // Still on the editor; the name error surfaced.
      expect(find.byType(BoothEditorScreen), findsOneWidget);
      expect(find.text('Give your booth a name.'), findsOneWidget);
    });

    testWidgets('Edit → name is fixed (rename would fork; use Duplicate) — RF035-1',
        (t) async {
      await _pumpBooths(
        t,
        FakeBoothsRepo()..booths = [_booth(name: 'Mama Aisha Kitchen')],
      );
      // Tap the booth card to open it in EDIT mode.
      await t.tap(find.text('Mama Aisha Kitchen'));
      await t.pumpAndSettle();

      expect(find.byType(BoothEditorScreen), findsOneWidget);
      // The read-only-name affordance renders only when editing an existing booth.
      expect(find.textContaining('Duplicate this booth instead'), findsOneWidget);
      // The name field itself is disabled — a rename would fork a duplicate
      // lineage server-side (save is name-keyed), so it is fixed once a booth
      // exists. This guards RF035-1 from silently returning.
      final nameField = t.widget<TextField>(
        find.widgetWithText(TextField, 'Mama Aisha Kitchen'),
      );
      expect(nameField.enabled, isFalse);
    });
  });
}
