import 'package:geolocator/geolocator.dart';
import 'package:latlong2/latlong.dart';

/// Thin `geolocator` wrapper (ADR-033 Decision #4). The ONLY place device
/// location is read — and it is only ever called from an explicit "Use my
/// location" tap, never on map open (zero-permission default mirrors zero-login).
///
/// Total try/catch: a plugin error, a service-off, or a denied permission all
/// resolve to `null` ("no dot"), which the map treats as "nothing changes" —
/// discovery never crashes on a location failure (DPPA-clean: precise location
/// is untouched until the tap, and a failure reveals nothing).
class LocationService {
  const LocationService._();

  /// The device's current position as a [LatLng], or `null` if location is
  /// unavailable, disabled, or the user denies the OS prompt. Requesting
  /// permission here is what triggers the OS prompt — so this must never be
  /// called on open.
  static Future<LatLng?> currentLatLng() async {
    try {
      if (!await Geolocator.isLocationServiceEnabled()) return null;

      var permission = await Geolocator.checkPermission();
      if (permission == LocationPermission.denied) {
        permission = await Geolocator.requestPermission(); // the OS prompt
      }
      if (permission == LocationPermission.denied ||
          permission == LocationPermission.deniedForever) {
        return null;
      }

      final position = await Geolocator.getCurrentPosition();
      return LatLng(position.latitude, position.longitude);
    } catch (_) {
      return null;
    }
  }
}
