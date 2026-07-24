import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../core/rpc/zuka_rpc_exception.dart';
import '../../core/theme/zuka_colors.dart';
import '../../core/theme/zuka_spacing.dart';
import '../../core/theme/zuka_typography.dart';
import '../organiser/widgets/form_banner.dart';
import '../organiser/widgets/form_fields.dart';
import 'vendor_booth_widgets.dart';
import 'vendor_booths_models.dart';
import 'vendor_booths_providers.dart';

/// What the editor is opened with (rides `extra`). [booth] null → a blank new
/// booth; [booth] set + [duplicate] false → edit that lineage; [booth] set +
/// [duplicate] true → a NEW lineage seeded from it (`<name> (copy)`). [company] is
/// the acting vendor company (drives `save_menu_template` + the cap-race copy).
class BoothEditorArgs {
  const BoothEditorArgs({
    required this.company,
    this.booth,
    this.duplicate = false,
  });

  final VendorBoothCompany company;
  final VendorBooth? booth;
  final bool duplicate;

  bool get isEditingExisting => booth != null && !duplicate;
}

/// `/vendor/booths/new` · `/vendor/booths/:id/edit` — the 3-band booth editor
/// (F035 · §17). Core (name + category, category read-only when locked) · Body
/// (the curated per-category item list) · Settings (design-ahead placeholders).
/// Autosave keeps the draft on this phone; [Save booth] is a commit-once
/// `save_menu_template` (versioned — one in-flight save, never a per-keystroke
/// or auto-retry loop). A cold deep-link with no args degrades to a "reopen from
/// your booths" note (the in-app path always supplies args).
class BoothEditorScreen extends ConsumerStatefulWidget {
  const BoothEditorScreen({super.key, this.args});

  final BoothEditorArgs? args;

  @override
  ConsumerState<BoothEditorScreen> createState() => _BoothEditorScreenState();
}

class _BoothItemRow {
  _BoothItemRow({
    required this.key,
    String name = '',
    String price = '',
    String extra = '',
    this.available = true,
  })  : nameCtrl = TextEditingController(text: name),
        priceCtrl = TextEditingController(text: price),
        extraCtrl = TextEditingController(text: extra);

  final String key;
  final TextEditingController nameCtrl;
  final TextEditingController priceCtrl;
  final TextEditingController extraCtrl;
  bool available;

  void dispose() {
    nameCtrl.dispose();
    priceCtrl.dispose();
    extraCtrl.dispose();
  }
}

class _BoothEditorScreenState extends ConsumerState<BoothEditorScreen> {
  final _nameCtrl = TextEditingController();
  final List<_BoothItemRow> _rows = [];
  int _rowSeq = 0;

  String? _selectedCategoryId;
  bool _categoryLocked = false;

  bool _loadingItems = false;
  bool _saving = false;
  BoothSyncStatus _sync = BoothSyncStatus.hidden;
  String? _syncMessage;

  String? _nameError;
  String? _categoryError;
  String? _itemsError;
  String? _banner;
  bool _bannerOffline = false;

  BoothEditorArgs? get _args => widget.args;

  @override
  void initState() {
    super.initState();
    final args = _args;
    if (args == null) return;
    final booth = args.booth;
    if (booth != null) {
      _selectedCategoryId = booth.vendorCategoryId;
      // A duplicate is a fresh lineage, so it is never category-locked.
      _categoryLocked = booth.categoryLocked && !args.duplicate;
      _nameCtrl.text = args.duplicate ? '${booth.name} (copy)' : booth.name;
      _loadItemsFrom(booth.templateId);
    } else {
      // Blank new booth — start with one empty item so the vendor can type.
      _rows.add(_BoothItemRow(key: 'r${_rowSeq++}'));
    }
  }

  Future<void> _loadItemsFrom(String templateId) async {
    setState(() => _loadingItems = true);
    try {
      final items =
          await ref.read(vendorBoothsRepositoryProvider).loadBoothItems(templateId);
      if (!mounted) return;
      setState(() {
        _rows
          ..clear()
          ..addAll(items.map(_rowFromDraft));
        if (_rows.isEmpty) _rows.add(_BoothItemRow(key: 'r${_rowSeq++}'));
        _loadingItems = false;
      });
    } on ZukaRpcException catch (e) {
      if (!mounted) return;
      setState(() {
        _loadingItems = false;
        _banner = e.userMessage;
        _bannerOffline = e.isNetwork;
        if (_rows.isEmpty) _rows.add(_BoothItemRow(key: 'r${_rowSeq++}'));
      });
    }
  }

  _BoothItemRow _rowFromDraft(BoothItemDraft d) {
    // Seed the schema-specific field from whichever draft field holds it.
    final extra = d.section ?? d.variant ?? d.durationMin?.toString() ?? '';
    return _BoothItemRow(
      key: 'r${_rowSeq++}',
      name: d.name,
      price: d.priceUgx == null ? '' : PriceInput.format(d.priceUgx!),
      extra: extra,
      available: d.available,
    );
  }

  @override
  void dispose() {
    _nameCtrl.dispose();
    for (final r in _rows) {
      r.dispose();
    }
    super.dispose();
  }

  /// The active category kind — from the selected category (once categories load),
  /// else from the booth's category name (edit/duplicate before the list lands, or
  /// an inactive category), else generic.
  BoothCategoryKind _kind(List<VendorCategory> categories) {
    if (_selectedCategoryId != null) {
      for (final c in categories) {
        if (c.id == _selectedCategoryId) return c.kind;
      }
    }
    final booth = _args?.booth;
    if (booth != null) return BoothCategoryKind.fromName(booth.categoryName);
    return BoothCategoryKind.generic;
  }

  void _markDirty() {
    if (_sync == BoothSyncStatus.localDraft) return;
    setState(() {
      _sync = BoothSyncStatus.localDraft;
      _syncMessage = null;
    });
  }

  void _addItem() {
    setState(() {
      _rows.add(_BoothItemRow(key: 'r${_rowSeq++}'));
      _itemsError = null;
    });
    _markDirty();
  }

  void _removeItem(int index) {
    final removed = _rows.removeAt(index);
    // Capture the values so Undo can restore the row (§17.9 "remove is undoable").
    // The controllers are disposed now; Undo re-creates a fresh row from the
    // captured text at the same position.
    final name = removed.nameCtrl.text;
    final price = removed.priceCtrl.text;
    final extra = removed.extraCtrl.text;
    final available = removed.available;
    removed.dispose();
    setState(() {});
    _markDirty();
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(
        SnackBar(
          content: const Text('Item removed.'),
          action: SnackBarAction(
            label: 'Undo',
            onPressed: () {
              setState(() {
                final at = index <= _rows.length ? index : _rows.length;
                _rows.insert(
                  at,
                  _BoothItemRow(
                    key: 'r${_rowSeq++}',
                    name: name,
                    price: price,
                    extra: extra,
                    available: available,
                  ),
                );
                _itemsError = null;
              });
              _markDirty();
            },
          ),
        ),
      );
  }

  void _reorder(int oldIndex, int newIndex) {
    setState(() {
      if (newIndex > oldIndex) newIndex -= 1;
      final row = _rows.removeAt(oldIndex);
      _rows.insert(newIndex, row);
    });
    _markDirty();
  }

  bool _validate() {
    // Category is "required to sell" (§17.5) — enforced at register-time (A2),
    // NOT at booth-save (the backend stores a nullable category). So a booth
    // saves without one; the Core band nudges the vendor to add it to sell.
    setState(() {
      _nameError =
          _nameCtrl.text.trim().isEmpty ? 'Give your booth a name.' : null;
      _categoryError = null;
      _itemsError = null;
    });
    if (_rows.isEmpty) {
      setState(() => _itemsError = 'Add at least one item.');
      return false;
    }
    for (final r in _rows) {
      if (r.nameCtrl.text.trim().isEmpty) {
        setState(() => _itemsError = 'Every item needs a name.');
        return false;
      }
      if (PriceInput.parse(r.priceCtrl.text) == null) {
        setState(() =>
            _itemsError = 'Every item needs a price (0 or more).');
        return false;
      }
    }
    return _nameError == null && _categoryError == null;
  }

  BoothItemDraft _draftFromRow(_BoothItemRow r, BoothCategoryKind kind) {
    final extra = r.extraCtrl.text.trim();
    return BoothItemDraft(
      name: r.nameCtrl.text,
      priceUgx: PriceInput.parse(r.priceCtrl.text),
      available: r.available,
      section:
          kind.extraField == BoothItemExtraField.section && extra.isNotEmpty
              ? extra
              : null,
      variant:
          kind.extraField == BoothItemExtraField.variant && extra.isNotEmpty
              ? extra
              : null,
      durationMin: kind.extraField == BoothItemExtraField.duration
          ? int.tryParse(extra)
          : null,
    );
  }

  Future<void> _save(BoothCategoryKind kind) async {
    if (_saving) return; // commit-once — one in-flight save per booth
    FocusScope.of(context).unfocus();
    if (!_validate()) return;

    final args = _args!;
    final items = <Map<String, dynamic>>[
      for (var i = 0; i < _rows.length; i++)
        _draftFromRow(_rows[i], kind).toItemJson(i),
    ];
    // A new lineage: a blank new booth or an explicit Duplicate. An edit NEVER
    // forks — the name is read-only once a booth exists (rename = Duplicate, see
    // _coreBand / RF035-1), so a re-save always supersedes the same lineage.
    final isNewLineage = args.booth == null || args.duplicate;

    setState(() {
      _saving = true;
      _sync = BoothSyncStatus.saving;
      _syncMessage = null;
      _banner = null;
    });

    // The app-level messenger survives the pop, so the success toast shows on the
    // list the editor returns to (post-save feedback — RF035 designer gap #2).
    final messenger = ScaffoldMessenger.of(context);
    try {
      await ref.read(vendorBoothsRepositoryProvider).saveBooth(
            vendorCompanyId: args.company.companyId,
            name: _nameCtrl.text.trim(),
            items: items,
            vendorCategoryId: _selectedCategoryId,
          );
      // Success — refresh the list + cap and leave the editor (the new/updated
      // BoothCard lands on the list). No values are lost on the way out.
      ref.invalidate(myVendorBoothsProvider);
      ref.invalidate(vendorBoothsCompaniesProvider);
      if (mounted) context.pop();
      messenger
        ..hideCurrentSnackBar()
        ..showSnackBar(const SnackBar(content: Text('Booth saved.')));
    } on ZukaRpcException catch (e) {
      if (!mounted) return;
      final outcome = classifySaveError(e, isNewLineage: isNewLineage);
      setState(() {
        _saving = false;
        if (outcome.isNetwork) {
          // Offline — the draft is kept here; [Save booth] queues one reconcile
          // save on the next tap (commit-once, never an auto-retry loop).
          _sync = BoothSyncStatus.offline;
        } else {
          _sync = BoothSyncStatus.syncFailed;
          _syncMessage = outcome.message;
          _banner = outcome.message;
          _bannerOffline = false;
        }
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    if (_args == null) return _noArgsFallback(context);

    final categoriesAsync = ref.watch(vendorCategoriesProvider);
    final categories = categoriesAsync.valueOrNull ?? const <VendorCategory>[];
    final kind = _kind(categories);
    final editing = _args!.isEditingExisting;

    return Scaffold(
      backgroundColor: ZukaColors.midnight,
      appBar: AppBar(
        backgroundColor: ZukaColors.midnight,
        elevation: 0,
        iconTheme: const IconThemeData(color: ZukaColors.ink4),
        title: Text(editing ? 'Edit booth' : 'New booth',
            style: ZukaTypography.h3.copyWith(color: ZukaColors.ink5)),
        leading: IconButton(
          icon: const Icon(Icons.arrow_back),
          onPressed: () => context.canPop() ? context.pop() : context.go('/'),
        ),
        actions: [
          Padding(
            padding: const EdgeInsets.only(right: ZukaSpacing.md),
            child: Center(
              child: SyncStatusChip(
                status: _sync,
                message: _syncMessage,
                onRetry: () => _save(kind),
              ),
            ),
          ),
        ],
      ),
      body: SafeArea(
        top: false,
        child: _loadingItems
            ? const Center(
                child: CircularProgressIndicator(color: ZukaColors.emberGold))
            : ListView(
                padding: const EdgeInsets.fromLTRB(ZukaSpacing.md,
                    ZukaSpacing.md, ZukaSpacing.md, ZukaSpacing.xxl),
                children: [
                  if (_banner != null)
                    FormBanner(message: _banner!, offline: _bannerOffline),
                  _coreBand(categoriesAsync, categories),
                  const SizedBox(height: ZukaSpacing.lg),
                  _bodyBand(kind),
                  const SizedBox(height: ZukaSpacing.lg),
                  _pushToLiveBand(),
                  _settingsBand(),
                ],
              ),
      ),
      bottomNavigationBar: SafeArea(
        top: false,
        child: Padding(
          padding: const EdgeInsets.all(ZukaSpacing.md),
          child: SizedBox(
            height: 52,
            child: FilledButton(
              onPressed: _saving ? null : () => _save(kind),
              style: FilledButton.styleFrom(
                backgroundColor: ZukaColors.emberGold,
                foregroundColor: ZukaColors.midnight,
                disabledBackgroundColor: ZukaColors.ink2,
                disabledForegroundColor: ZukaColors.ink4,
                shape: const RoundedRectangleBorder(
                  borderRadius: BorderRadius.all(Radius.circular(10)),
                ),
              ),
              child: _saving
                  ? const SizedBox(
                      width: 18,
                      height: 18,
                      child: CircularProgressIndicator(
                          strokeWidth: 2, color: ZukaColors.midnight),
                    )
                  : Text('Save booth',
                      style: ZukaTypography.bodyStrong
                          .copyWith(color: ZukaColors.midnight)),
            ),
          ),
        ),
      ),
    );
  }

  // ── Band 1 · Core ────────────────────────────────────────────────────────
  Widget _coreBand(
    AsyncValue<List<VendorCategory>> categoriesAsync,
    List<VendorCategory> categories,
  ) {
    return _Band(
      title: 'Core',
      children: [
        ZukaTextField(
          label: 'Booth name',
          controller: _nameCtrl,
          hint: 'e.g. Mama Aisha Kitchen',
          error: _nameError,
          maxLength: 80,
          // The name is the lineage key server-side: changing it on an existing
          // booth would FORK a new lineage (a silent duplicate + a plan-cap slot),
          // not rename in place. So the name is fixed once a booth exists; a
          // different name is the explicit Duplicate path. (RF035-1)
          enabled: !_args!.isEditingExisting,
          onChanged: (_) => _markDirty(),
        ),
        if (_args!.isEditingExisting) ...[
          const SizedBox(height: ZukaSpacing.xs),
          Text(
            'The name stays put once a booth exists. Want a different name? '
            'Duplicate this booth instead.',
            style: ZukaTypography.caption.copyWith(color: ZukaColors.ink4),
          ),
        ],
        const SizedBox(height: ZukaSpacing.md),
        if (_categoryLocked)
          CategorySelector(
            options: categories,
            selectedId: _selectedCategoryId,
            onSelect: (_) {},
            locked: true,
            lockedLabel: _args?.booth?.categoryName,
          )
        else if (categoriesAsync.isLoading)
          Text('Loading categories…',
              style: ZukaTypography.caption.copyWith(color: ZukaColors.ink3))
        else ...[
          CategorySelector(
            options: categories,
            selectedId: _selectedCategoryId,
            error: _categoryError,
            onSelect: (c) {
              setState(() {
                _selectedCategoryId = c.id;
                _categoryError = null;
              });
              _markDirty();
            },
          ),
          if (_selectedCategoryId == null) ...[
            const SizedBox(height: ZukaSpacing.xs),
            Text(
              'Add a category to sell this booth at gatherings.',
              style: ZukaTypography.caption.copyWith(color: ZukaColors.ink3),
            ),
          ],
        ],
        const SizedBox(height: ZukaSpacing.md),
        const _ComingSoonNote(
          'Tagline and photo are coming soon — for now a booth is its name, '
          'category, and items.',
        ),
      ],
    );
  }

  // ── Band 2 · Body (the curated per-category item list) ────────────────────
  Widget _bodyBand(BoothCategoryKind kind) {
    return _Band(
      title: kind.bodyNoun,
      children: [
        if (_itemsError != null) ...[
          FieldError(_itemsError),
          const SizedBox(height: ZukaSpacing.sm),
        ],
        if (_rows.isEmpty)
          Padding(
            padding: const EdgeInsets.symmetric(vertical: ZukaSpacing.md),
            child: Text(
              'Add your first ${kind.bodyNoun.toLowerCase()} — tap "+ Add item".',
              style: ZukaTypography.caption.copyWith(color: ZukaColors.ink3),
            ),
          )
        else
          ReorderableListView.builder(
            shrinkWrap: true,
            physics: const NeverScrollableScrollPhysics(),
            buildDefaultDragHandles: false,
            itemCount: _rows.length,
            onReorder: _reorder,
            itemBuilder: (context, i) {
              final r = _rows[i];
              return ItemEditorRow(
                key: ValueKey(r.key),
                index: i,
                kind: kind,
                nameController: r.nameCtrl,
                priceController: r.priceCtrl,
                extraController: r.extraCtrl,
                available: r.available,
                onAvailableChanged: (v) {
                  setState(() => r.available = v);
                  _markDirty();
                },
                onRemove: () => _removeItem(i),
              );
            },
          ),
        const SizedBox(height: ZukaSpacing.sm),
        Align(
          alignment: Alignment.centerLeft,
          child: TextButton.icon(
            onPressed: _addItem,
            icon: const Icon(Icons.add_rounded, color: ZukaColors.emberGold),
            label: Text('Add item',
                style: ZukaTypography.bodyStrong
                    .copyWith(color: ZukaColors.emberGold)),
          ),
        ),
      ],
    );
  }

  // ── Push-to-live (design-ahead; only when the booth is live somewhere) ─────
  Widget _pushToLiveBand() {
    final booth = _args?.booth;
    if (booth == null || _args!.duplicate || !booth.isLiveNow) {
      return const SizedBox.shrink();
    }
    return Padding(
      padding: const EdgeInsets.only(bottom: ZukaSpacing.lg),
      child: Container(
        padding: const EdgeInsets.all(ZukaSpacing.md),
        decoration: BoxDecoration(
          color: ZukaColors.ink1,
          borderRadius: BorderRadius.circular(10),
          border: Border.all(color: ZukaColors.liveCoral),
        ),
        child: Row(
          children: [
            Expanded(
              child: Text(
                "This booth is live at a gathering — push your latest menu so "
                'buyers see the current items.',
                style: ZukaTypography.caption.copyWith(color: ZukaColors.ink5),
              ),
            ),
            const SizedBox(width: ZukaSpacing.sm),
            TextButton(
              onPressed: () => _pushToLive(booth.liveGatheringRefs.first),
              child: Text('Push',
                  style: ZukaTypography.bodyStrong
                      .copyWith(color: ZukaColors.emberGold)),
            ),
          ],
        ),
      ),
    );
  }

  Future<void> _pushToLive(String gatheringId) async {
    final messenger = ScaffoldMessenger.of(context);
    try {
      await ref.read(vendorBoothsRepositoryProvider).pushToLive(gatheringId);
      messenger.showSnackBar(
        const SnackBar(content: Text('Pushed your latest menu.')),
      );
    } on ZukaRpcException catch (e) {
      messenger.showSnackBar(SnackBar(content: Text(e.userMessage)));
    }
  }

  // ── Band 3 · Settings (all design-ahead / non-persistable in A1) ──────────
  Widget _settingsBand() {
    return _Band(
      title: 'Settings',
      children: const [
        _ComingSoonNote(
          'Accept orders, prep time, and how buyers pay you are coming soon. '
          'They are not saved yet — your booth is its name, category, and items '
          'for now.',
        ),
      ],
    );
  }

  Widget _noArgsFallback(BuildContext context) {
    return Scaffold(
      backgroundColor: ZukaColors.midnight,
      appBar: AppBar(
        backgroundColor: ZukaColors.midnight,
        elevation: 0,
        iconTheme: const IconThemeData(color: ZukaColors.ink4),
        leading: IconButton(
          icon: const Icon(Icons.arrow_back),
          onPressed: () => context.canPop() ? context.pop() : context.go('/'),
        ),
      ),
      body: Center(
        child: Padding(
          padding: const EdgeInsets.all(ZukaSpacing.lg),
          child: Text(
            'Open a booth from your booths list to edit it.',
            textAlign: TextAlign.center,
            style: ZukaTypography.caption.copyWith(color: ZukaColors.ink4),
          ),
        ),
      ),
    );
  }
}

/// A titled band wrapper (progressive disclosure — one clear section at a time).
class _Band extends StatelessWidget {
  const _Band({required this.title, required this.children});
  final String title;
  final List<Widget> children;

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(title, style: ZukaTypography.h3.copyWith(color: ZukaColors.ink5)),
        const SizedBox(height: ZukaSpacing.sm),
        ...children,
      ],
    );
  }
}

/// An honest "coming soon" placeholder — a clearly-labelled design-ahead field
/// that never silently fails to persist (§17 Core tagline/photo · Settings band).
class _ComingSoonNote extends StatelessWidget {
  const _ComingSoonNote(this.text);
  final String text;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(ZukaSpacing.md),
      decoration: BoxDecoration(
        color: ZukaColors.ink1,
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: ZukaColors.ink2),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Icon(Icons.schedule_rounded, size: 16, color: ZukaColors.ink3),
          const SizedBox(width: ZukaSpacing.sm),
          Expanded(
            child: Text(text,
                style: ZukaTypography.caption.copyWith(color: ZukaColors.ink3)),
          ),
        ],
      ),
    );
  }
}
