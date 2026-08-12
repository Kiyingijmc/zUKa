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
class MapAttribution extends StatefulWidget {
  const MapAttribution({super.key});

  static const _links = <String, String>{
    '© Mapbox': 'https://www.mapbox.com/about/maps',
    '© OpenStreetMap': 'https://www.openstreetmap.org/copyright',
    'Improve this map': 'https://apps.mapbox.com/feedback/',
  };

  @override
  State<MapAttribution> createState() => _MapAttributionState();
}

class _MapAttributionState extends State<MapAttribution> {
  // Created once and disposed once — recognizers built fresh on every
  // build() leak (GestureRecognizer wants explicit disposal, same as any
  // other listener-holding object).
  late final Map<String, TapGestureRecognizer> _recognizers = {
    for (final entry in MapAttribution._links.entries)
      entry.key: TapGestureRecognizer()..onTap = () => _open(entry.value),
  };

  @override
  void dispose() {
    for (final recognizer in _recognizers.values) {
      recognizer.dispose();
    }
    super.dispose();
  }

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
      // No maxLines/ellipsis: on a narrow Africa-first screen the three links
      // must WRAP onto a second line rather than truncate — a silently
      // dropped "Improve this map" link defeats the compliance purpose of
      // this widget. A slightly taller bar is the correct trade.
      child: Text.rich(
        TextSpan(
          children: [
            for (final entry in MapAttribution._links.entries) ...[
              TextSpan(
                text: entry.key,
                style: style,
                recognizer: _recognizers[entry.key],
              ),
              if (entry.key != MapAttribution._links.keys.last)
                TextSpan(text: '  ', style: style),
            ],
          ],
        ),
      ),
    );
  }
}
