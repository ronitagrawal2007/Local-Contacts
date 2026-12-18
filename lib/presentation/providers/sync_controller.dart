import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../data/data_providers.dart';
import '../../data/sync/sync_service.dart';
import '../../domain/use_cases/contact_use_cases.dart';
import 'connectivity_provider.dart';

/// Reads the queue so the controller can count failed operations.
final getPendingOpsProvider = Provider<GetPendingOps>((ref) {
  return GetPendingOps(ref.watch(contactRepositoryProvider));
});

/// Resets failed operations before a manual Retry flush.
final resetFailedOpsProvider = Provider<ResetFailedOps>((ref) {
  return ResetFailedOps(ref.watch(contactRepositoryProvider));
});

/// Everything the UI needs to know about background sync.
class SyncState {
  const SyncState({
    this.isSyncing = false,
    this.failedCount = 0,
    this.revision = 0,
  });

  /// True while a flush is running, so buttons and auto-flush do not overlap.
  final bool isSyncing;

  /// Number of queued operations whose status is "failed".
  final int failedCount;

  /// Bumped after every flush/reset so open screens reload badges from Hive.
  final int revision;

  SyncState copyWith({bool? isSyncing, int? failedCount, int? revision}) {
    return SyncState(
      isSyncing: isSyncing ?? this.isSyncing,
      failedCount: failedCount ?? this.failedCount,
      revision: revision ?? this.revision,
    );
  }
}

/// Owns sync progress and starts a flush when the device comes online.
class SyncController extends Notifier<SyncState> {
  late SyncService _syncService;
  late GetPendingOps _getPendingOps;
  late ResetFailedOps _resetFailedOps;
  Timer? _flushTimer;
  bool _flushAgain = false;

  @override
  SyncState build() {
    _syncService = ref.watch(syncServiceProvider);
    _getPendingOps = ref.watch(getPendingOpsProvider);
    _resetFailedOps = ref.watch(resetFailedOpsProvider);
    ref.onDispose(() => _flushTimer?.cancel());

    // Auto-flush only on the offline -> online edge.
    ref.listen<AsyncValue<bool>>(connectivityProvider, (previous, next) {
      final wasOnline = previous?.valueOrNull ?? false;
      final isOnline = next.valueOrNull ?? false;
      if (isOnline && !wasOnline) {
        // Do not await here: this callback can run during a widget build.
        Future<void>.microtask(flush);
      }
    });

    // If the first connectivity result arrived before this controller existed,
    // treat it as the app-start check and flush once.
    if (ref.read(connectivityProvider).valueOrNull == true) {
      Future<void>.microtask(flush);
    }

    return SyncState(failedCount: _failedCount());
  }

  /// Coalesces mutations made while online into one flush after ~300 ms.
  void scheduleFlush() {
    if (ref.read(connectivityProvider).valueOrNull == false) return;
    if (state.isSyncing) {
      _flushAgain = true;
      return;
    }
    _flushTimer?.cancel();
    _flushTimer = Timer(const Duration(milliseconds: 300), () {
      _flushTimer = null;
      if (state.isSyncing) {
        _flushAgain = true;
        return;
      }
      flush();
    });
  }

  /// Sends pending operations; does nothing if a flush is already running.
  Future<void> flush() async {
    if (state.isSyncing) return;
    state = state.copyWith(isSyncing: true);
    try {
      await _syncService.flush();
    } finally {
      _finish();
    }
  }

  /// Puts failed operations back to pending, then flushes them immediately.
  Future<void> retryFailed() async {
    if (state.isSyncing) return;
    state = state.copyWith(isSyncing: true);
    try {
      await _resetFailedOps.execute();
      // Badges flip from Failed to Pending before the network calls start.
      state = state.copyWith(
        failedCount: _failedCount(),
        revision: state.revision + 1,
      );
      await _syncService.flush();
    } finally {
      _finish();
    }
  }

  /// Copies the real queue failure count and tells screens to reload Hive.
  void _finish() {
    state = state.copyWith(
      isSyncing: false,
      failedCount: _failedCount(),
      revision: state.revision + 1,
    );
    if (_flushAgain) {
      _flushAgain = false;
      scheduleFlush();
    }
  }

  int _failedCount() {
    return _getPendingOps.execute().where((op) => op.status == 'failed').length;
  }
}

/// The app root and screens watch this; buttons call its notifier methods.
final syncControllerProvider = NotifierProvider<SyncController, SyncState>(
  SyncController.new,
);
