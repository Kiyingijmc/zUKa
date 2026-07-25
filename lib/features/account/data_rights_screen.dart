import 'package:flutter/material.dart';

import '../../core/theme/zuka_colors.dart';
import '../../core/theme/zuka_spacing.dart';
import '../../core/theme/zuka_typography.dart';

/// §5D DPPA-rights stub (A-12 NAMED SEAM, F020). Reached from the signed-in
/// AccountSheet's "Your data (DPPA rights)" row. Top-level / chrome-less; Back
/// returns to whatever raised it.
///
/// This is deliberately a STUB — it *states* the data-subject rights the Uganda
/// Data Protection and Privacy Act, 2019 grants (access · correction · deletion)
/// and the support channel to exercise them. It does NOT ship a self-serve
/// access/correction/deletion flow — that is a later build (out of scope this
/// pass). The wording is INTERIM: qualified Ugandan counsel review of the final
/// copy and process remains the founder's standing action item (CLAUDE.md §8,
/// Bible Vol 23), so nothing here should be read as a settled legal notice.
///
/// The support address is a placeholder pending that counsel review; it is named
/// honestly as interim rather than implying a finished self-serve process.
class DataRightsScreen extends StatelessWidget {
  const DataRightsScreen({super.key});

  /// Interim support channel for data-rights requests. On a domain ZUKA owns
  /// (zukaapp.com, registered 2026-07-25) — the previous `zuka.ug` address was on a
  /// domain owned by a THIRD PARTY, so any request sent to it left ZUKA entirely.
  /// Mailbox routing is a founder/ops action; the wording stays interim pending the
  /// counsel review of ZUKA's data-rights process (CLAUDE.md §8).
  static const supportEmail = 'privacy@zukaapp.com';

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: ZukaColors.midnight,
      appBar: AppBar(
        backgroundColor: ZukaColors.midnight,
        elevation: 0,
        iconTheme: const IconThemeData(color: ZukaColors.ink4),
        title: Text(
          'Your data',
          style: ZukaTypography.h3.copyWith(color: ZukaColors.ink5),
        ),
      ),
      body: SafeArea(
        child: SingleChildScrollView(
          padding: const EdgeInsets.all(ZukaSpacing.lg),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                'Under the Uganda Data Protection and Privacy Act, 2019, you '
                'have rights over the personal data ZUKA holds about you.',
                style: ZukaTypography.body.copyWith(color: ZukaColors.ink4),
              ),
              const SizedBox(height: ZukaSpacing.lg),
              const _RightItem(
                title: 'See it',
                body: 'Ask for a copy of the personal data we hold about you '
                    '(access).',
              ),
              const _RightItem(
                title: 'Fix it',
                body: 'Ask us to correct anything that is wrong or out of date '
                    '(correction).',
              ),
              const _RightItem(
                title: 'Remove it',
                body: 'Ask us to delete your personal data, except records we '
                    'must keep by law (deletion).',
              ),
              const SizedBox(height: ZukaSpacing.lg),
              Text(
                'How to ask',
                style: ZukaTypography.bodyStrong.copyWith(color: ZukaColors.ink5),
              ),
              const SizedBox(height: ZukaSpacing.xs),
              Text(
                'To exercise any of these rights, email $supportEmail. We will '
                'confirm who you are before we act, and reply within a '
                'reasonable time.',
                style: ZukaTypography.body.copyWith(color: ZukaColors.ink4),
              ),
              const SizedBox(height: ZukaSpacing.xl),
              Container(
                padding: const EdgeInsets.all(ZukaSpacing.md),
                decoration: BoxDecoration(
                  color: ZukaColors.ink1,
                  borderRadius: BorderRadius.circular(12),
                ),
                child: Text(
                  'This is interim wording while ZUKA finalises its data-rights '
                  'process with Ugandan counsel. Self-serve tools will come '
                  'later; for now a request goes to a person.',
                  style: ZukaTypography.caption.copyWith(color: ZukaColors.ink3),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _RightItem extends StatelessWidget {
  const _RightItem({required this.title, required this.body});

  final String title;
  final String body;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(bottom: ZukaSpacing.md),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            title,
            style: ZukaTypography.bodyStrong.copyWith(color: ZukaColors.ink5),
          ),
          const SizedBox(height: ZukaSpacing.xs),
          Text(
            body,
            style: ZukaTypography.body.copyWith(color: ZukaColors.ink4),
          ),
        ],
      ),
    );
  }
}
