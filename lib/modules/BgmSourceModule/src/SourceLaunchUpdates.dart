// BgmSourceModule
// Launch-time sampled update checks and sequential silent installs.

import 'dart:math' as math;

import 'BgmSourceModule.dart';
import 'SourceModuleModels.dart';
import 'SourceModuleStore.dart';
import 'SourceUpdateClient.dart';

/// A compatible update retained between the launch check and user confirmation.
class SourceLaunchUpdate {
  final InstalledSourceRecord installed;
  final SourceRemoteUpdateManifest manifest;

  const SourceLaunchUpdate({required this.installed, required this.manifest});
}

extension SourceLaunchUpdates on SourceUpdateClient {
  /// Check a sample of the installed sources, including disabled sources.
  Future<List<SourceLaunchUpdate>> checkForLaunchUpdates(
    List<InstalledSourceRecord> installed, {
    math.Random? random,
  }) async {
    final candidates = installed
        .where((record) => record.updateURL != null)
        .toList();
    candidates.shuffle(random);
    final sample = candidates.take(5);
    final results = await Future.wait(
      sample.map((record) async {
        try {
          final result = await checkForUpdate(record);
          if (result case SourceUpdateAvailable(:final remoteManifest)) {
            return SourceLaunchUpdate(
              installed: record,
              manifest: remoteManifest,
            );
          }
        } catch (error) {
          BgmSourceModule.logger.e(
            "Launch check failed for '${record.packageName}'",
            error: error,
          );
        }
        return null;
      }),
    );
    final updates = results.whereType<SourceLaunchUpdate>().toList();
    updates.sort(
      (a, b) => a.installed.sortOrder.compareTo(b.installed.sortOrder),
    );
    return updates;
  }

  /// Apply confirmed updates one archive at a time to bound memory use.
  Future<List<InstalledSourceRecord>> performLaunchUpdates(
    List<SourceLaunchUpdate> updates, {
    required SourceModuleStore store,
    bool Function()? isCancelled,
  }) async {
    final updated = <InstalledSourceRecord>[];
    for (final update in updates) {
      if (isCancelled?.call() == true) break;
      final packageName = update.installed.packageName;
      try {
        final outcome = await performUpdate(
          packageName: packageName,
          remoteManifest: update.manifest,
          store: store,
        );
        updated.add(outcome.record);
      } catch (error) {
        BgmSourceModule.logger.e(
          "Silent update failed for '$packageName'",
          error: error,
        );
      }
    }
    return updated;
  }
}
