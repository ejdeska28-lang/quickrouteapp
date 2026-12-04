import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:geolocator/geolocator.dart';
import 'package:latlong2/latlong.dart';

enum LocationFailureReason {
  serviceDisabled,
  permissionDenied,
  permissionDeniedForever,
  permissionRequestInProgress,
  permissionConfiguration,
  timeout,
  unavailable,
}

class CurrentLocationFailure implements Exception {
  const CurrentLocationFailure(this.reason);

  final LocationFailureReason reason;
}

abstract interface class CurrentLocationService {
  Future<LatLng> getCurrentLocation();

  Future<bool> openAppSettings();

  Future<bool> openLocationSettings();
}

class GeolocatorCurrentLocationService implements CurrentLocationService {
  const GeolocatorCurrentLocationService();

  static const _cachedLocationLifetime = Duration(seconds: 15);
  static const _lastKnownLocationLifetime = Duration(seconds: 45);
  static const _maximumLastKnownAccuracyMeters = 100.0;
  static LatLng? _cachedLocation;
  static DateTime? _cachedLocationAt;
  static Future<LatLng>? _locationRequest;

  @override
  Future<LatLng> getCurrentLocation() {
    final request = _locationRequest;
    if (request != null) return request;

    late final Future<LatLng> acquisition;
    acquisition = _acquireLocation()
        .then((location) {
          _cachedLocation = location;
          _cachedLocationAt = DateTime.now();
          return location;
        })
        .whenComplete(() {
          if (identical(_locationRequest, acquisition)) {
            _locationRequest = null;
          }
        });
    _locationRequest = acquisition;
    return acquisition;
  }

  Future<LatLng> _acquireLocation() async {
    try {
      await _checkLocationAccess();
      final cachedLocation = _cachedLocation;
      final cachedAt = _cachedLocationAt;
      if (cachedLocation != null && cachedAt != null) {
        final age = DateTime.now().difference(cachedAt);
        if (age >= Duration.zero && age <= _cachedLocationLifetime) {
          return cachedLocation;
        }
      }
      final lastKnownPosition = await Geolocator.getLastKnownPosition();
      if (lastKnownPosition != null &&
          _isUsableLastKnownPosition(lastKnownPosition)) {
        return LatLng(
          lastKnownPosition.latitude,
          lastKnownPosition.longitude,
        );
      }

      final position = await Geolocator.getCurrentPosition(
        locationSettings: const LocationSettings(
          accuracy: LocationAccuracy.high,
          timeLimit: Duration(seconds: 20),
        ),
      );
      if (!position.latitude.isFinite ||
          position.latitude < -90 ||
          position.latitude > 90 ||
          !position.longitude.isFinite ||
          position.longitude < -180 ||
          position.longitude > 180) {
        throw const CurrentLocationFailure(LocationFailureReason.unavailable);
      }
      return LatLng(position.latitude, position.longitude);
    } on CurrentLocationFailure {
      rethrow;
    } on TimeoutException {
      throw const CurrentLocationFailure(LocationFailureReason.timeout);
    } on LocationServiceDisabledException {
      throw const CurrentLocationFailure(LocationFailureReason.serviceDisabled);
    } on PermissionDeniedException {
      final permission = await Geolocator.checkPermission();
      throw CurrentLocationFailure(
        permission == LocationPermission.deniedForever
            ? LocationFailureReason.permissionDeniedForever
            : LocationFailureReason.permissionDenied,
      );
    } on PermissionRequestInProgressException {
      throw const CurrentLocationFailure(
        LocationFailureReason.permissionRequestInProgress,
      );
    } on PermissionDefinitionsNotFoundException {
      throw const CurrentLocationFailure(
        LocationFailureReason.permissionConfiguration,
      );
    } on PlatformException catch (error) {
      debugPrint('Geolocator platform error: $error');
      throw const CurrentLocationFailure(LocationFailureReason.unavailable);
    }
  }

  Future<void> _checkLocationAccess() async {
    if (!await Geolocator.isLocationServiceEnabled()) {
      throw const CurrentLocationFailure(LocationFailureReason.serviceDisabled);
    }

    var permission = await Geolocator.checkPermission();
    if (permission == LocationPermission.denied) {
      permission = await Geolocator.requestPermission();
    }

    switch (permission) {
      case LocationPermission.denied:
        throw const CurrentLocationFailure(
          LocationFailureReason.permissionDenied,
        );
      case LocationPermission.deniedForever:
        throw const CurrentLocationFailure(
          LocationFailureReason.permissionDeniedForever,
        );
      case LocationPermission.whileInUse:
      case LocationPermission.always:
      case LocationPermission.unableToDetermine:
        return;
    }
  }

  bool _isUsableLastKnownPosition(Position? position) {
    if (position == null ||
        !position.accuracy.isFinite ||
        position.accuracy > _maximumLastKnownAccuracyMeters ||
        !position.latitude.isFinite ||
        position.latitude < -90 ||
        position.latitude > 90 ||
        !position.longitude.isFinite ||
        position.longitude < -180 ||
        position.longitude > 180) {
      return false;
    }
    final age = DateTime.now().difference(position.timestamp);
    return age >= Duration.zero && age <= _lastKnownLocationLifetime;
  }

  @override
  Future<bool> openAppSettings() => Geolocator.openAppSettings();

  @override
  Future<bool> openLocationSettings() => Geolocator.openLocationSettings();
}
