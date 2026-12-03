import 'package:flutter_map/flutter_map.dart';
import 'package:flutter_dotenv/flutter_dotenv.dart';
import 'package:latlong2/latlong.dart';

abstract final class MapConfig {
  static const cartoApiKey = String.fromEnvironment('CARTO_API_KEY');

  static const manila = LatLng(14.5995, 120.9842);
  static const eacManila = LatLng(14.5824, 120.9863);
  static const initialZoom = 14.0;
  static const minZoom = 12.0;
  static const maxZoom = 17.0;
  static const maxNativeZoom = 17;
  static final bounds = LatLngBounds(
    const LatLng(14.54, 120.94),
    const LatLng(14.66, 121.04),
  );
  static const sampleOrigin = LatLng(14.618, 120.985);
  static const bambang = LatLng(14.6109, 120.982);
  static const doroteoJose = LatLng(14.6053, 120.982);
  static const carriedo = LatLng(14.5991, 120.981);
  static const centralTerminal = LatLng(14.5928, 120.982);
  static const pedroGil = LatLng(14.5763, 120.988);
  static const sampleDestination = LatLng(14.574, 120.99);

  static String get tileUrlTemplate {
    final envUrl = dotenv.isInitialized
        ? dotenv.env['CARTO_RASTER_TILE_URL']
        : null;
    const dartDefineUrl = String.fromEnvironment('CARTO_RASTER_TILE_URL');
    if (envUrl != null && envUrl.trim().isNotEmpty) return envUrl.trim();
    if (dartDefineUrl.isNotEmpty) return dartDefineUrl;
    return 'https://{s}.basemaps.cartocdn.com/rastertiles/voyager/{z}/{x}/{y}.png';
  }

  static const tileSubdomains = ['a', 'b', 'c', 'd'];
  static const userAgentPackageName = 'org.quickroute.eacmanila';
  static const attribution = '© OpenStreetMap contributors © CARTO';

  static Uri cartoStyleUri(String apiKey) => Uri.https(
    'basemaps.cartocdn.com',
    '/gl/voyager-gl-style/style.json',
    {'key': apiKey},
  );

  static String? get cartoStyleUrl => null;
}
