import 'package:connectivity_plus/connectivity_plus.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

/// Emits true while the device has a network interface, false when offline.
/// A result list containing only ConnectivityResult.none means offline.
final connectivityProvider = StreamProvider<bool>((ref) async* {
  final connectivity = Connectivity();

  // Emit the current status first so the app knows the state at launch.
  final current = await connectivity.checkConnectivity();
  yield current.any((result) => result != ConnectivityResult.none);

  // Then forward every later change from the platform.
  yield* connectivity.onConnectivityChanged.map(
    (results) => results.any((result) => result != ConnectivityResult.none),
  );
});
