import 'dart:async';
import 'package:flutter/foundation.dart';
import '../config/release_config.dart';
import '../models/leaderboard_entry.dart';
import '../models/pending_sync_event.dart';
import 'auth_service.dart';
import 'offline_sync_service.dart';

/// Offline V1 Leaderboard Service for AquaSort.
///
/// Removes `cloud_firestore` dependency in V1 while preserving local validation,
/// offline rank summary formatting, and queue hooks for V2 recoverability.
class LeaderboardService extends ChangeNotifier
    implements ILeaderboardProvider {
  static final LeaderboardService instance = LeaderboardService._internal();
  factory LeaderboardService() => instance;
  LeaderboardService._internal();

  AuthService _auth = AuthService.instance;
  OfflineSyncService _sync = OfflineSyncService.instance;

  LeaderboardStatus _status = LeaderboardStatus.offline;
  List<LeaderboardEntry> _top100 = [];
  String? _lastError;

  String _localNickname = 'AquaMaster#7421';
  String _localAvatarId = 'avatar_droplet';
  DateTime? _nicknameLastChangedAt;
  int? _cachedPlayerRank;

  @visibleForTesting
  void setAuthServiceForTesting(AuthService auth) {
    _auth = auth;
  }

  @visibleForTesting
  void setSyncServiceForTesting(OfflineSyncService sync) {
    _sync = sync;
  }

  @override
  @visibleForTesting
  void setStatusForTesting(LeaderboardStatus status) {
    _status = status;
    notifyListeners();
  }

  @visibleForTesting
  void setTop100ForTesting(List<LeaderboardEntry> list) {
    _top100 = List.from(list);
    _status = list.isEmpty ? LeaderboardStatus.empty : LeaderboardStatus.loaded;
    notifyListeners();
  }

  @visibleForTesting
  void setNicknameLastChangedAtForTesting(DateTime? dt) {
    _nicknameLastChangedAt = dt;
    notifyListeners();
  }

  @override
  LeaderboardStatus get status => _status;
  List<LeaderboardEntry> get top100Players => List.unmodifiable(_top100);
  String? get lastError => _lastError;
  String get playerNickname => _localNickname;
  String get playerAvatarId => _localAvatarId;
  DateTime? get nicknameLastChangedAt => _nicknameLastChangedAt;

  Future<void> initialize() async {
    _status = LeaderboardStatus.offline;
    _top100 = const [];
    notifyListeners();
  }

  Future<void> fetchTop100() async {
    _status = LeaderboardStatus.offline;
    _lastError = null;
    notifyListeners();
  }

  @override
  PlayerRankSummary getPlayerRankSummary(int localLifetimeCoins) {
    final uid = _auth.currentUid;

    final topIndex = _top100.indexWhere((e) => e.uid == uid);
    if (topIndex >= 0) {
      final topEntry = _top100[topIndex];
      return PlayerRankSummary(
        rank: topEntry.rank,
        nickname: topEntry.nickname,
        avatarId: topEntry.avatarId,
        lifetimeCoinsEarned: topEntry.lifetimeCoinsEarned,
        isTop100: true,
        nicknameLastChangedAt: _nicknameLastChangedAt,
      );
    }

    return PlayerRankSummary(
      rank: _cachedPlayerRank,
      nickname: _localNickname,
      avatarId: _localAvatarId,
      lifetimeCoinsEarned: localLifetimeCoins,
      isTop100: false,
      nicknameLastChangedAt: _nicknameLastChangedAt,
    );
  }

  @override
  List<LeaderboardEntry> getTop100Players() => _top100;

  @override
  Future<bool> updateNickname(String newNickname, {String? avatarId}) async {
    final trimmed = newNickname.trim();

    if (trimmed.length < 3 || trimmed.length > 15) {
      throw ArgumentError('Nickname must be between 3 and 15 characters.');
    }

    final validCharacters = RegExp(r'^[a-zA-Z0-9 _]+$');
    if (!validCharacters.hasMatch(trimmed)) {
      throw ArgumentError('Nickname contains invalid characters.');
    }

    if (_nicknameLastChangedAt != null) {
      final difference = DateTime.now().difference(_nicknameLastChangedAt!);
      if (difference.inDays < 7) {
        throw StateError(
          'Nickname cooldown active. Please wait ${7 - difference.inDays} more days.',
        );
      }
    }

    _localNickname = trimmed;
    if (avatarId != null) _localAvatarId = avatarId;
    _nicknameLastChangedAt = DateTime.now();
    notifyListeners();

    if (!ReleaseConfig.enableOnlineSync) {
      return true;
    }

    final uid = _auth.currentUid;
    final eventId =
        'nickname_${uid}_${_nicknameLastChangedAt!.millisecondsSinceEpoch}';

    await _sync.enqueue(
      PendingSyncEvent(
        eventId: eventId,
        uid: uid,
        type: SyncEventType.nicknameChange,
        payload: {
          'nickname': trimmed,
          'avatarId': _localAvatarId,
        },
        createdAt: DateTime.now(),
      ),
    );

    return true;
  }

  Future<void> queueLevelCompletion({
    required int levelId,
    required int movesUsed,
    int? stars,
  }) async {
    if (!ReleaseConfig.enableOnlineSync) return;

    final uid = _auth.currentUid;
    final eventId = 'level_${levelId}_$uid';

    await _sync.enqueue(
      PendingSyncEvent(
        eventId: eventId,
        uid: uid,
        type: SyncEventType.levelCompletion,
        payload: {
          'levelId': levelId,
          'movesUsed': movesUsed,
          'stars': stars ?? 3,
        },
        createdAt: DateTime.now(),
      ),
    );
  }

  Future<void> queueDailyReward({required String calendarDate}) async {
    if (!ReleaseConfig.enableOnlineSync) return;

    final uid = _auth.currentUid;
    final eventId = 'daily_${calendarDate}_$uid';

    await _sync.enqueue(
      PendingSyncEvent(
        eventId: eventId,
        uid: uid,
        type: SyncEventType.dailyReward,
        payload: {
          'calendarDate': calendarDate,
        },
        createdAt: DateTime.now(),
      ),
    );
  }

  Future<void> queueHistoricalMigration({
    required Set<int> verifiedRewardedLevelIds,
    String? lastDailyClaimDate,
  }) async {
    if (!ReleaseConfig.enableOnlineSync) return;

    final uid = _auth.currentUid;
    final eventId = 'migration_$uid';

    await _sync.enqueue(
      PendingSyncEvent(
        eventId: eventId,
        uid: uid,
        type: SyncEventType.historicalMigration,
        payload: {
          'rewardedLevelIds': verifiedRewardedLevelIds.toList(),
          'lastDailyClaimDate': lastDailyClaimDate,
        },
        createdAt: DateTime.now(),
      ),
    );
  }
}
