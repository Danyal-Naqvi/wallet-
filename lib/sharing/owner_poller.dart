import 'dart:async';
import 'dart:math';

import 'package:flutter/widgets.dart';

import 'owner_models.dart';
import 'owner_repository.dart';

const Duration kPollInterval = Duration(minutes: 5);
const Duration _maxBackoff = Duration(minutes: 30);

class OwnerPoller with WidgetsBindingObserver {
  final OwnerRepository _repository;
  final Random _random;
  final Map<String, int> _failureCounts = {};
  Timer? _timer;
  bool _isForeground = true;
  bool _started = false;

  OwnerPoller({OwnerRepository? repository, Random? random})
      : _repository = repository ?? OwnerRepository(),
        _random = random ?? Random();

  Future<void> start() async {
    if (_started) return;
    _started = true;
    WidgetsBinding.instance.addObserver(this);
    await checkNow();
  }

  Future<void> stop() async {
    _timer?.cancel();
    WidgetsBinding.instance.removeObserver(this);
    _started = false;
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    _isForeground = state == AppLifecycleState.resumed;
    if (_isForeground) {
      checkNow();
    } else {
      _timer?.cancel();
    }
  }

  Future<void> checkNow() async {
    if (!_isForeground) return;
    final subscriptions = await _repository.subscriptions();
    for (final subscription in subscriptions) {
      if (subscription.isSharingEnded) continue;
      await _checkSubscription(subscription);
    }
    _scheduleNext();
  }

  Future<void> _checkSubscription(OwnerSubscription subscription) async {
    try {
      await _repository.importFromManifestId(
        subscription.manifestFileId,
        ifNoneMatch: subscription.lastEtag,
      );
      _failureCounts.remove(subscription.manifestFileId);
    } catch (_) {
      _failureCounts.update(
        subscription.manifestFileId,
        (count) => count + 1,
        ifAbsent: () => 1,
      );
    }
  }

  void _scheduleNext() {
    _timer?.cancel();
    if (!_isForeground) return;
    final failureCount = _failureCounts.values.fold<int>(0, max);
    _timer = Timer(nextDelay(failureCount), checkNow);
  }

  Duration nextDelay(int failureCount) {
    final base = backoffDelay(failureCount);
    final jitter = 0.8 + (_random.nextDouble() * 0.4);
    return Duration(milliseconds: (base.inMilliseconds * jitter).round());
  }

  static Duration backoffDelay(int failureCount) {
    if (failureCount <= 0) return kPollInterval;
    final multiplier = 1 << min(failureCount, 10);
    final milliseconds = kPollInterval.inMilliseconds * multiplier;
    return Duration(milliseconds: min(milliseconds, _maxBackoff.inMilliseconds));
  }
}
