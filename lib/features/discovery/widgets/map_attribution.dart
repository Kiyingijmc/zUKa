import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../../core/theme/zuka_colors.dart';
import '../../../core/theme/zuka_spacing.dart';
import '../../../core/theme/zuka_typography.dart';

/// Mapbox + OpenStreetMap attribution. REQUIRED by Mapbox's terms whenever
/// their tiles are displayed — this is compliance, not chrome.
///
/// Deliberately PERSISTENT rather than behind an info button: the tap-to-reveal
/// exception applies only to Mapbox's own iOS/Android SDKs, and ZUKA renders
/// raster tiles through flutter_map, so no exception applies here.
class MapAttribution extends StatelessWidget {
  const MapAttribution({super.key});

  static final _links = <String, String>{
    '© Mapbox': 'https://www.mapbox.com/about/maps',
    '© OpenStreetMap': 'https://www.openstreetmap.org/copyright',
    'Improve this map': 'https://apps.mapbox.com/feedback/',
  };

  Future<void> _open(String url) async {
    final uri = Uri.parse(url);
    // Total try/catch: a failed launch must never break discovery.
    try {
      await launchUrl(uri, mode: LaunchMode.externalApplication);
    } catch (_) {
      /* attribution stays visible; only the link failed */
    }
  }

  @override
  Widget build(BuildContext context) {
    final style = ZukaTypography.caption.copyWith(
      color: ZukaColors.ink4,
      fontSize: 10,
    );

    return Container(
      width: double.infinity,
      color: ZukaColors.ink1.withValues(alpha: 0.72),
      padding: const EdgeInsets.symmetric(
        horizontal: ZukaSpacing.sm,
        vertical: 3,
      ),
      child: Text.rich(
        TextSpan(
          children: [
            for (final entry in _links.entries) ...[
              TextSpan(
                text: entry.key,
                style: style,
                recognizer: TapGestureRecognizer()..onTap = () => _open(entry.value),
              ),
              if (entry.key != _links.keys.last)
                TextSpan(text: '  ', style: style),
            ],
          ],
        ),
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
      ),
    );
  }
}
