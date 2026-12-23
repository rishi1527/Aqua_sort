import 'dart:async';
import 'dart:convert';

import 'package:material_ui/material_ui.dart';

import '../config/release_config.dart';
import '../models/theme_model.dart';
import '../models/bottle_model.dart';
import '../models/customization_models.dart';
import 'level_generator.dart';
import 'rewarded_ad_service.dart';
import 'storage_stub.dart' if (dart.library.io) 'storage_io.dart';
import 'leaderboard_service.dart';
import 'offline_sync_service.dart';

class GameService extends ChangeNotifier {
  static final GameService instance = GameService._internal();

  factory GameService() => instance;

  Future<void>? _initFuture;

  Future<void> initialize({bool forceReload = false}) {
    if (forceReload || _initFuture == null) {
      _initFuture = _loadFromStorage();
    }
    return _initFuture!;
  }

  GameService._internal() {
    initialize();
  }

  static const String storageFileName = 'aquasort_savedata.json';

  StorageAdapter _storage = getStorageAdapter(fileName: storageFileName);
  int _storageGeneration = 0;

  @visibleForTesting
  void setStorageAdapterForTesting(StorageAdapter adapter) {
    _storage = adapter;
    _storageGeneration++;
  }

  int _currentLevel = 1;
  final Set<int> _completedLevels = {};
  final Set<int> _rewardedLevelIds = {};
  String? _lastDailyClaimDate;
  DateTime Function() _nowProvider = () => DateTime.now();
  bool _isClaimingDaily = false;
  bool _isPurchasing = false;

  int? _activeAdHintLevel;
  int _adHintsUsedInLevel = 0;
  int? _activeFreeHintLevel;
  int _freeHintsUsedInLevel = 0;

  static const int maxAdHintsPerLevel = 2;
  static const int maxOfflineFreeHintsPerLevel = 1;
  static const int hintCoinCost = 25;
  static const int extraTimeCoinCost = 25;

  final Map<int, int> _starsPerLevel = {};
  int _totalMoves = 0;
  int _gamesPlayed = 0;
  int _bestStreak = 0;
  int _currentStreak = 0;
  int _coins = 0;
  int _lifetimeEarnedCoins = 0;
  bool _economyV2MigrationDone = true;
  Timer? _midnightTimer;
  bool _autoMidnightTimerEnabled = true;

  // 1. Themes
  String _selectedThemeId = 'simple';
  final Set<String> _unlockedThemeIds = {'simple'};

  // 2. Bottles / Tubes
  String _selectedBottleId = 'classic_tube';
  final Set<String> _unlockedBottleIds = {'classic_tube', 'classic_flask'};

  // 3. Bottle Caps
  String _selectedCapId = 'cap_none';
  final Set<String> _unlockedCapIds = {'cap_none', 'cap_cork'};

  // 4. Bubble FX
  String _selectedBubbleFxId = 'fx_soda_fizz';
  final Set<String> _unlockedBubbleFxIds = {'fx_soda_fizz', 'fx_none'};

  // 5. Backgrounds
  String _selectedBackgroundId = 'bg_purple_white';
  final Set<String> _unlockedBackgroundIds = {'bg_purple_white'};

  // 6. Color Palettes
  String _selectedPaletteId = 'palette_vibrant_pop';
  final Set<String> _unlockedPaletteIds = {'palette_vibrant_pop'};

  bool _soundEnabled = true;
  bool _hapticsEnabled = true;

  // Getters
  int get currentLevel => _currentLevel;
  Set<int> get completedLevels => Set.unmodifiable(_completedLevels);
  int get completedLevelsCount => _completedLevels.length;
  int get totalMoves => _totalMoves;
  int get gamesPlayed => _gamesPlayed;
  int get bestStreak => _bestStreak;
  int get currentStreak => _currentStreak;
  int get coins => _coins;
  int get lifetimeEarnedCoins => _lifetimeEarnedCoins;
  int getBalance() => _coins;
  int? get activeAdHintLevel => _activeAdHintLevel;
  int get adHintsUsedInCurrentLevel => _adHintsUsedInLevel;

  int adHintsUsedForLevel(int level) {
    if (_activeAdHintLevel != level) return 0;
    return _adHintsUsedInLevel.clamp(0, maxAdHintsPerLevel);
  }

  int remainingAdHintsForLevel(int level) {
    return (maxAdHintsPerLevel - adHintsUsedForLevel(level))
        .clamp(0, maxAdHintsPerLevel);
  }

  bool canWatchAdForHint(int level) =>
      ReleaseConfig.enableAds && remainingAdHintsForLevel(level) > 0;

  int get activeFreeHintLevel => _activeFreeHintLevel ?? 0;
  int get freeHintsUsedInCurrentLevel => _freeHintsUsedInLevel;

  int freeHintsUsedForLevel(int level) {
    if (_activeFreeHintLevel != level) return 0;
    return _freeHintsUsedInLevel.clamp(0, maxOfflineFreeHintsPerLevel);
  }

  int remainingFreeHintsForLevel(int level) {
    return (maxOfflineFreeHintsPerLevel - freeHintsUsedForLevel(level))
        .clamp(0, maxOfflineFreeHintsPerLevel);
  }

  bool canUseFreeHint(int level) => remainingFreeHintsForLevel(level) > 0;

  bool get isEconomyV2MigrationDone => _economyV2MigrationDone;
  Set<int> get rewardedLevelIds => Set.unmodifiable(_rewardedLevelIds);
  bool isLevelRewarded(int levelId) => _rewardedLevelIds.contains(levelId);
  String? get lastDailyClaimDate => _lastDailyClaimDate;

  // Themes
  String get selectedThemeId => _selectedThemeId;
  GameTheme get currentTheme => GameTheme.getById(_selectedThemeId);
  Set<String> get unlockedThemeIds => Set.unmodifiable(_unlockedThemeIds);
  Set<String> getOwnedThemes() => Set.unmodifiable(_unlockedThemeIds);

  // Bottles
  String get selectedBottleId => _selectedBottleId;
  BottleStyle get currentBottle => BottleStyle.getById(_selectedBottleId);
  Set<String> get unlockedBottleIds => Set.unmodifiable(_unlockedBottleIds);
  Set<String> getOwnedBottleSkins() => Set.unmodifiable(_unlockedBottleIds);

  bool isThemeOwned(String themeId) {
    if (themeId == 'simple') return true;
    return _unlockedThemeIds.contains(themeId);
  }

  bool isBottleOwned(String bottleId) {
    if (bottleId == 'classic_tube' || bottleId == 'classic_flask') return true;
    return _unlockedBottleIds.contains(bottleId);
  }

  int getThemePrice(String themeId) {
    if (themeId == 'simple') return 0;
    final theme = GameTheme.getById(themeId);
    return theme.coinCost;
  }

  int getBottlePrice(String bottleId) {
    if (bottleId == 'classic_tube' || bottleId == 'classic_flask') return 0;
    final bottle = BottleStyle.getById(bottleId);
    return bottle.coinCost;
  }

  // Caps
  String get selectedCapId => _selectedCapId;
  BottleCapStyle get currentCap => BottleCapStyle.getById(_selectedCapId);
  Set<String> get unlockedCapIds => Set.unmodifiable(_unlockedCapIds);

  // Bubble FX
  String get selectedBubbleFxId => _selectedBubbleFxId;
  BubbleFxStyle get currentBubbleFx =>
      BubbleFxStyle.getById(_selectedBubbleFxId);
  Set<String> get unlockedBubbleFxIds => Set.unmodifiable(_unlockedBubbleFxIds);

  // Backgrounds
  String get selectedBackgroundId => _selectedBackgroundId;
  BackgroundStyle get currentBackground =>
      BackgroundStyle.getById(_selectedBackgroundId);
  Set<String> get unlockedBackgroundIds =>
      Set.unmodifiable(_unlockedBackgroundIds);

  // Color Palettes
  String get selectedPaletteId => _selectedPaletteId;
  ColorPaletteStyle get currentPalette =>
      ColorPaletteStyle.getById(_selectedPaletteId);
  Set<String> get unlockedPaletteIds => Set.unmodifiable(_unlockedPaletteIds);

  Color getLiquidColor(int index) {
    return currentPalette.getColor(index);
  }

  bool get soundEnabled => _soundEnabled;
  bool get hapticsEnabled => _hapticsEnabled;

  void toggleSound() {
    _soundEnabled = !_soundEnabled;
    _saveToStorage();
    notifyListeners();
  }

  void setSoundEnabled(bool value) {
    if (_soundEnabled != value) {
      _soundEnabled = value;
      _saveToStorage();
      notifyListeners();
    }
  }

  void toggleHaptics() {
    _hapticsEnabled = !_hapticsEnabled;
    _saveToStorage();
    notifyListeners();
  }

  void setHapticsEnabled(bool value) {
    if (_hapticsEnabled != value) {
      _hapticsEnabled = value;
      _saveToStorage();
      notifyListeners();
    }
  }

  // Progress metrics
  static const int maxLevel = 100;

  int get progressInTier {
    if (_completedLevels.length >= maxLevel) return 10;
    return _completedLevels.length % 10;
  }

  double get tierProgressRatio {
    if (_completedLevels.length >= maxLevel) return 1.0;
    return (_completedLevels.length % 10) / 10.0;
  }

  String get progressFraction => '$progressInTier/10';

  bool isLevelUnlocked(int level) {
    if (level < 1 || level > maxLevel) return false;
    if (level == 1) return true;
    return _completedLevels.contains(level - 1) || level <= _currentLevel;
  }

  int getStarsForLevel(int level) {
    return _starsPerLevel[level] ?? 0;
  }

  int get totalStars => _starsPerLevel.values.fold(0, (sum, s) => sum + s);

  int get maxPossibleStars => maxLevel * 3;

  void saveBestStars(int level, int stars) {
    if (level < 1 || level > maxLevel) return;
    final int existing = _starsPerLevel[level] ?? 0;
    final int validStars = stars.clamp(0, 3);
    if (validStars > existing) {
      _starsPerLevel[level] = validStars;
      _saveToStorage();
      notifyListeners();
    }
  }

  // State modifiers
  void setSound(bool enabled) {
    _soundEnabled = enabled;
    _saveToStorage();
    notifyListeners();
  }

  void setHaptics(bool enabled) {
    _hapticsEnabled = enabled;
    _saveToStorage();
    notifyListeners();
  }

  void recordGameStarted() {
    _gamesPlayed++;
    _saveToStorage();
    notifyListeners();
  }

  int completeLevel(int levelNumber, int movesUsed, {int? earnedStars}) {
    _completedLevels.add(levelNumber);
    _totalMoves += movesUsed;

    int stars;
    if (earnedStars != null) {
      stars = earnedStars.clamp(0, 3);
    } else {
      final config = LevelGenerator.getLevelConfig(levelNumber);
      if (movesUsed <= config.threeStarThreshold) {
        stars = 3;
      } else if (movesUsed <= config.twoStarThreshold) {
        stars = 2;
      } else {
        stars = 1;
      }
    }

    final int existingStars = _starsPerLevel[levelNumber] ?? 0;
    if (stars > existingStars) {
      _starsPerLevel[levelNumber] = stars;
    }

    _currentStreak++;
    if (_currentStreak > _bestStreak) {
      _bestStreak = _currentStreak;
    }

    if (levelNumber >= _currentLevel) {
      if (levelNumber < maxLevel) {
        _currentLevel = levelNumber + 1;
      } else {
        _currentLevel = maxLevel;
      }
    }

    // Award exactly 50 coins ONLY on first successful completion; 0 on replay
    int coinsAwarded = 0;
    if (!_rewardedLevelIds.contains(levelNumber)) {
      _rewardedLevelIds.add(levelNumber);
      _coins += 50;
      _lifetimeEarnedCoins += 50;
      coinsAwarded = 50;

      if (ReleaseConfig.enableOnlineSync) {
        try {
          LeaderboardService.instance.queueLevelCompletion(
            levelId: levelNumber,
            movesUsed: movesUsed,
            stars: stars,
          );
        } catch (_) {}
      }
    }

    _checkAutoUnlocks();
    _saveToStorage();
    notifyListeners();
    return coinsAwarded;
  }

  /// Claims first-completion reward of 50 coins for a level if not yet claimed.
  /// Returns 50 if rewarded, 0 if already rewarded or invalid.
  Future<int> claimLevelCompletionReward(int levelId) async {
    if (levelId < 1 || levelId > maxLevel) return 0;
    if (_rewardedLevelIds.contains(levelId)) return 0;

    final prevCoins = _coins;
    final prevLifetimeCoins = _lifetimeEarnedCoins;
    _coins += 50;
    _lifetimeEarnedCoins += 50;
    _rewardedLevelIds.add(levelId);
    _completedLevels.add(levelId);

    try {
      await _saveToStorage();
      notifyListeners();
      return 50;
    } catch (e) {
      _coins = prevCoins;
      _lifetimeEarnedCoins = prevLifetimeCoins;
      _rewardedLevelIds.remove(levelId);
      return 0;
    }
  }

  static String formatCalendarDate(DateTime dt) {
    final y = dt.year.toString().padLeft(4, '0');
    final m = dt.month.toString().padLeft(2, '0');
    final d = dt.day.toString().padLeft(2, '0');
    return '$y-$m-$d';
  }

  bool canClaimDailyReward() {
    if (_lastDailyClaimDate == null) return true;
    final todayStr = formatCalendarDate(_nowProvider());
    // Defensive check: if clock is moved backwards, todayStr <= _lastDailyClaimDate, so cannot claim
    return todayStr.compareTo(_lastDailyClaimDate!) > 0;
  }

  void _scheduleMidnightCheck() {
    _midnightTimer?.cancel();
    _midnightTimer = null;
    if (!_autoMidnightTimerEnabled) return;

    final now = _nowProvider();
    final tomorrow = DateTime(now.year, now.month, now.day + 1);
    final durationUntilMidnight =
        tomorrow.difference(now) + const Duration(milliseconds: 50);

    if (durationUntilMidnight.isNegative) {
      checkMidnightRefresh();
      return;
    }

    _midnightTimer = Timer(durationUntilMidnight, () {
      checkMidnightRefresh();
    });
  }

  /// Refreshes midnight reward availability and notifies listeners in real-time.
  void checkMidnightRefresh() {
    _scheduleMidnightCheck();
    notifyListeners();
  }

  Future<bool> claimDailyReward() async {
    if (_isClaimingDaily) return false;
    if (!canClaimDailyReward()) return false;

    _isClaimingDaily = true;
    final todayStr = formatCalendarDate(_nowProvider());
    final prevCoins = _coins;
    final prevLifetimeCoins = _lifetimeEarnedCoins;
    final prevDate = _lastDailyClaimDate;

    _coins += 30;
    _lifetimeEarnedCoins += 30;
    _lastDailyClaimDate = todayStr;

    if (ReleaseConfig.enableOnlineSync) {
      try {
        LeaderboardService.instance.queueDailyReward(
          calendarDate: todayStr,
        );
      } catch (_) {}
    }

    try {
      await _saveToStorage();
      _scheduleMidnightCheck();
      notifyListeners();
      _isClaimingDaily = false;
      return true;
    } catch (e) {
      _coins = prevCoins;
      _lifetimeEarnedCoins = prevLifetimeCoins;
      _lastDailyClaimDate = prevDate;
      _isClaimingDaily = false;
      return false;
    }
  }

  Future<bool> purchaseTheme(String themeId, {int? customPrice}) async {
    if (_isPurchasing) return false;
    if (!GameTheme.allThemes.any((t) => t.id == themeId)) return false;
    if (themeId == 'simple') return false; // Default theme already owned
    if (_unlockedThemeIds.contains(themeId)) return false; // Already owned

    final cost = customPrice ?? getThemePrice(themeId);
    if (_coins < cost) return false;

    _isPurchasing = true;
    final prevCoins = _coins;
    _coins -= cost;
    _unlockedThemeIds.add(themeId);

    try {
      await _saveToStorage();
      notifyListeners();
      _isPurchasing = false;
      return true;
    } catch (e) {
      _coins = prevCoins;
      _unlockedThemeIds.remove(themeId);
      _isPurchasing = false;
      return false;
    }
  }

  Future<bool> purchaseBottleSkin(String skinId, {int? customPrice}) async {
    if (_isPurchasing) return false;
    if (!BottleStyle.allBottles.any((b) => b.id == skinId)) return false;
    if (skinId == 'classic_tube' || skinId == 'classic_flask') return false;
    if (_unlockedBottleIds.contains(skinId)) return false;

    final cost = customPrice ?? getBottlePrice(skinId);
    if (_coins < cost) return false;

    _isPurchasing = true;
    final prevCoins = _coins;
    _coins -= cost;
    _unlockedBottleIds.add(skinId);

    try {
      await _saveToStorage();
      notifyListeners();
      _isPurchasing = false;
      return true;
    } catch (e) {
      _coins = prevCoins;
      _unlockedBottleIds.remove(skinId);
      _isPurchasing = false;
      return false;
    }
  }

  /// Unlocks an eligible unowned theme via rewarded ad verification.
  /// Deducts 0 coins, updates the shared ownership set, and persists safely.
  Future<bool> unlockThemeWithAd(String themeId) async {
    if (!ReleaseConfig.enableAds) return false;
    if (_isPurchasing) return false;
    if (!GameTheme.allThemes.any((t) => t.id == themeId)) return false;
    if (themeId == 'simple') return false;
    if (_unlockedThemeIds.contains(themeId)) return false;

    final adService = RewardedAdService.instance;
    if (!adService.isAdAvailable) return false;

    _isPurchasing = true;
    try {
      final result = await adService.showRewardedAd();
      if (result == RewardedAdResult.rewardEarned) {
        if (!_unlockedThemeIds.contains(themeId)) {
          _unlockedThemeIds.add(themeId);
          await _saveToStorage();
          notifyListeners();
          _isPurchasing = false;
          return true;
        }
      }
      _isPurchasing = false;
      return false;
    } catch (e) {
      _unlockedThemeIds.remove(themeId);
      _isPurchasing = false;
      return false;
    }
  }

  /// Unlocks an eligible unowned bottle skin via rewarded ad verification.
  /// Deducts 0 coins, updates the shared ownership set, and persists safely.
  Future<bool> unlockBottleSkinWithAd(String skinId) async {
    if (!ReleaseConfig.enableAds) return false;
    if (_isPurchasing) return false;
    if (!BottleStyle.allBottles.any((b) => b.id == skinId)) return false;
    if (skinId == 'classic_tube' || skinId == 'classic_flask') return false;
    if (_unlockedBottleIds.contains(skinId)) return false;

    final adService = RewardedAdService.instance;
    if (!adService.isAdAvailable) return false;

    _isPurchasing = true;
    try {
      final result = await adService.showRewardedAd();
      if (result == RewardedAdResult.rewardEarned) {
        if (!_unlockedBottleIds.contains(skinId)) {
          _unlockedBottleIds.add(skinId);
          await _saveToStorage();
          notifyListeners();
          _isPurchasing = false;
          return true;
        }
      }
      _isPurchasing = false;
      return false;
    } catch (e) {
      _unlockedBottleIds.remove(skinId);
      _isPurchasing = false;
      return false;
    }
  }

  /// Tracks the active level for per-level free/ad hint limits.
  ///
  /// Resets usage to 0 only when a genuinely different level starts; restarting,
  /// pausing, resuming, or reopening the same level preserves the count.
  void beginLevelSession(int levelNumber, {bool notify = false}) {
    bool changed = false;
    if (_activeAdHintLevel != levelNumber) {
      _activeAdHintLevel = levelNumber;
      _adHintsUsedInLevel = 0;
      changed = true;
    }
    if (_activeFreeHintLevel != levelNumber) {
      _activeFreeHintLevel = levelNumber;
      _freeHintsUsedInLevel = 0;
      changed = true;
    }
    if (!changed) {
      return;
    }
    unawaited(_saveToStorage());
    if (notify) {
      notifyListeners();
    }
  }

  /// Grants an offline free hint for [level] (0 coins, max [maxOfflineFreeHintsPerLevel] per level).
  Future<bool> claimFreeHint(int level) async {
    if (_isPurchasing) return false;
    if (remainingFreeHintsForLevel(level) <= 0) return false;

    _isPurchasing = true;
    final prevLevel = _activeFreeHintLevel;
    final prevUsed = _freeHintsUsedInLevel;

    if (_activeFreeHintLevel != level) {
      _activeFreeHintLevel = level;
      _freeHintsUsedInLevel = 1;
    } else {
      _freeHintsUsedInLevel =
          (_freeHintsUsedInLevel + 1).clamp(0, maxOfflineFreeHintsPerLevel);
    }

    try {
      await _saveToStorage();
      notifyListeners();
      _isPurchasing = false;
      return true;
    } catch (e) {
      _activeFreeHintLevel = prevLevel;
      _freeHintsUsedInLevel = prevUsed;
      _isPurchasing = false;
      return false;
    }
  }

  /// Purchases +60s extra time on timeout using coins (replaces rewarded ad in V1).
  Future<bool> purchaseExtraTime() async {
    if (_isPurchasing) return false;
    const cost = extraTimeCoinCost;
    if (_coins < cost) return false;

    _isPurchasing = true;
    final prevCoins = _coins;
    _coins -= cost;

    try {
      await _saveToStorage();
      notifyListeners();
      _isPurchasing = false;
      return true;
    } catch (e) {
      _coins = prevCoins;
      _isPurchasing = false;
      return false;
    }
  }

  Future<bool> purchaseHint() async {
    if (_isPurchasing) return false;
    const cost = hintCoinCost;
    if (_coins < cost) return false;

    _isPurchasing = true;
    final prevCoins = _coins;
    _coins -= cost;

    try {
      await _saveToStorage();
      notifyListeners();
      _isPurchasing = false;
      return true;
    } catch (e) {
      _coins = prevCoins;
      _isPurchasing = false;
      return false;
    }
  }

  /// Grants an ad-funded hint for [level] only after [RewardedAdResult.rewardEarned].
  ///
  /// Deducts 0 coins, enforces [maxAdHintsPerLevel] per level, and never
  /// consumes the allowance on skipped, failed, or unavailable ads.
  Future<RewardedAdResult> claimHintWithAd(int level) async {
    if (!ReleaseConfig.enableAds) return RewardedAdResult.unavailable;
    if (_isPurchasing) return RewardedAdResult.unavailable;
    if (remainingAdHintsForLevel(level) <= 0) {
      return RewardedAdResult.unavailable;
    }

    final adService = RewardedAdService.instance;
    if (!adService.isAdAvailable) {
      adService.preloadIfNeeded();
      return RewardedAdResult.unavailable;
    }

    _isPurchasing = true;
    notifyListeners();
    final prevLevel = _activeAdHintLevel;
    final prevUsed = _adHintsUsedInLevel;

    try {
      final result = await adService.showRewardedAd();
      if (result == RewardedAdResult.rewardEarned) {
        if (_activeAdHintLevel != level) {
          _activeAdHintLevel = level;
          _adHintsUsedInLevel = 1;
        } else {
          _adHintsUsedInLevel =
              (_adHintsUsedInLevel + 1).clamp(0, maxAdHintsPerLevel);
        }
        await _saveToStorage();
        notifyListeners();
      }
      return result;
    } catch (e) {
      _activeAdHintLevel = prevLevel;
      _adHintsUsedInLevel = prevUsed;
      return RewardedAdResult.failed;
    } finally {
      _isPurchasing = false;
      notifyListeners();
    }
  }

  // Economy methods
  bool spendCoins(int amount) {
    if (amount <= 0) return true;
    if (_coins >= amount) {
      _coins -= amount;
      _saveToStorage();
      notifyListeners();
      return true;
    }
    return false;
  }

  void addCoins(int amount) {
    if (amount > 0) {
      _coins += amount;
      _lifetimeEarnedCoins += amount;
      _saveToStorage();
      notifyListeners();
    }
  }

  // 1. Theme selection & unlock
  void selectTheme(String themeId) {
    final effectiveThemeId = (themeId == 'royal_castle') ? 'simple' : themeId;
    if (isThemeOwned(effectiveThemeId)) {
      _selectedThemeId = effectiveThemeId;
      _saveToStorage();
      notifyListeners();
    }
  }

  bool unlockThemeWithCoins(String themeId) {
    final effectiveThemeId = (themeId == 'royal_castle') ? 'simple' : themeId;
    if (_unlockedThemeIds.contains(effectiveThemeId)) return true;
    final theme = GameTheme.getById(effectiveThemeId);
    if (spendCoins(theme.coinCost)) {
      _unlockedThemeIds.add(effectiveThemeId);
      _selectedThemeId = effectiveThemeId;
      _saveToStorage();
      notifyListeners();
      return true;
    }
    return false;
  }

  // 2. Bottle selection & unlock
  void selectBottle(String bottleId) {
    if (isBottleOwned(bottleId)) {
      _selectedBottleId = bottleId;
      _saveToStorage();
      notifyListeners();
    }
  }

  bool unlockBottleWithCoins(String bottleId) {
    if (_unlockedBottleIds.contains(bottleId)) return true;
    final bottle = BottleStyle.getById(bottleId);
    if (spendCoins(bottle.coinCost)) {
      _unlockedBottleIds.add(bottleId);
      _selectedBottleId = bottleId;
      _saveToStorage();
      notifyListeners();
      return true;
    }
    return false;
  }

  // 3. Cap selection & unlock
  void selectCap(String capId) {
    if (_unlockedCapIds.contains(capId)) {
      _selectedCapId = capId;
      _saveToStorage();
      notifyListeners();
    }
  }

  bool unlockCapWithCoins(String capId) {
    if (_unlockedCapIds.contains(capId)) return true;
    final cap = BottleCapStyle.getById(capId);
    if (spendCoins(cap.coinCost)) {
      _unlockedCapIds.add(capId);
      _selectedCapId = capId;
      _saveToStorage();
      notifyListeners();
      return true;
    }
    return false;
  }

  // 4. Bubble FX selection & unlock
  void selectBubbleFx(String fxId) {
    if (_unlockedBubbleFxIds.contains(fxId)) {
      _selectedBubbleFxId = fxId;
      _saveToStorage();
      notifyListeners();
    }
  }

  bool unlockBubbleFxWithCoins(String fxId) {
    if (_unlockedBubbleFxIds.contains(fxId)) return true;
    final fx = BubbleFxStyle.getById(fxId);
    if (spendCoins(fx.coinCost)) {
      _unlockedBubbleFxIds.add(fxId);
      _selectedBubbleFxId = fxId;
      _saveToStorage();
      notifyListeners();
      return true;
    }
    return false;
  }

  // 5. Background selection & unlock
  void selectBackground(String bgId) {
    if (_unlockedBackgroundIds.contains(bgId)) {
      _selectedBackgroundId = bgId;
      _saveToStorage();
      notifyListeners();
    }
  }

  bool unlockBackgroundWithCoins(String bgId) {
    if (_unlockedBackgroundIds.contains(bgId)) return true;
    final bg = BackgroundStyle.getById(bgId);
    if (spendCoins(bg.coinCost)) {
      _unlockedBackgroundIds.add(bgId);
      _selectedBackgroundId = bgId;
      _saveToStorage();
      notifyListeners();
      return true;
    }
    return false;
  }

  // 6. Color Palette selection & unlock
  void selectPalette(String paletteId) {
    if (_unlockedPaletteIds.contains(paletteId)) {
      _selectedPaletteId = paletteId;
      _saveToStorage();
      notifyListeners();
    }
  }

  bool unlockPaletteWithCoins(String paletteId) {
    if (_unlockedPaletteIds.contains(paletteId)) return true;
    final p = ColorPaletteStyle.getById(paletteId);
    if (spendCoins(p.coinCost)) {
      _unlockedPaletteIds.add(paletteId);
      _selectedPaletteId = paletteId;
      _saveToStorage();
      notifyListeners();
      return true;
    }
    return false;
  }

  /// Ad reward fallback or testing
  bool confirmAdRewardItem({String? themeId, String? bottleId}) {
    bool changed = false;
    if (themeId != null && !_unlockedThemeIds.contains(themeId)) {
      _unlockedThemeIds.add(themeId);
      _selectedThemeId = themeId;
      changed = true;
    }
    if (bottleId != null && !_unlockedBottleIds.contains(bottleId)) {
      _unlockedBottleIds.add(bottleId);
      _selectedBottleId = bottleId;
      changed = true;
    }
    if (changed) {
      _saveToStorage();
      notifyListeners();
    }
    return changed;
  }

  void resetProgress({int defaultCoins = 0}) {
    _currentLevel = 1;
    _completedLevels.clear();
    _rewardedLevelIds.clear();
    _lastDailyClaimDate = null;
    _activeAdHintLevel = null;
    _adHintsUsedInLevel = 0;
    _activeFreeHintLevel = null;
    _freeHintsUsedInLevel = 0;
    _starsPerLevel.clear();
    _totalMoves = 0;
    _gamesPlayed = 0;
    _bestStreak = 0;
    _currentStreak = 0;
    _coins = defaultCoins;
    _lifetimeEarnedCoins = defaultCoins;
    _economyV2MigrationDone = true;

    _selectedThemeId = 'simple';
    _unlockedThemeIds.clear();
    _unlockedThemeIds.add('simple');

    _selectedBottleId = 'classic_tube';
    _unlockedBottleIds.clear();
    _unlockedBottleIds.addAll(['classic_tube', 'classic_flask']);

    _selectedCapId = 'cap_none';
    _unlockedCapIds.clear();
    _unlockedCapIds.addAll(['cap_none', 'cap_cork']);

    _selectedBubbleFxId = 'fx_soda_fizz';
    _unlockedBubbleFxIds.clear();
    _unlockedBubbleFxIds.addAll(['fx_soda_fizz', 'fx_none']);

    _selectedBackgroundId = 'bg_purple_white';
    _unlockedBackgroundIds.clear();
    _unlockedBackgroundIds.add('bg_purple_white');

    _selectedPaletteId = 'palette_vibrant_pop';
    _unlockedPaletteIds.clear();
    _unlockedPaletteIds.add('palette_vibrant_pop');

    _saveToStorage();
    notifyListeners();
  }

  void _checkAutoUnlocks() {
    if (!ReleaseConfig.enableAds) {
      for (final theme in GameTheme.allThemes) {
        final unlockLevel = theme.offlineUnlockLevel;
        if (unlockLevel != null && _currentLevel >= unlockLevel) {
          _unlockedThemeIds.add(theme.id);
        }
      }
      for (final bottle in BottleStyle.allBottles) {
        final unlockLevel = bottle.offlineUnlockLevel;
        if (unlockLevel != null && _currentLevel >= unlockLevel) {
          _unlockedBottleIds.add(bottle.id);
        }
      }
    }
    for (final cap in BottleCapStyle.allCaps) {
      if ((cap.isFree || cap.coinCost == 0) &&
          _currentLevel >= cap.requiredLevel) {
        _unlockedCapIds.add(cap.id);
      }
    }
    for (final fx in BubbleFxStyle.allEffects) {
      if ((fx.isFree || fx.coinCost == 0) &&
          _currentLevel >= fx.requiredLevel) {
        _unlockedBubbleFxIds.add(fx.id);
      }
    }
    for (final bg in BackgroundStyle.allBackgrounds) {
      if ((bg.isFree || bg.coinCost == 0) &&
          _currentLevel >= bg.requiredLevel) {
        _unlockedBackgroundIds.add(bg.id);
      }
    }
    for (final p in ColorPaletteStyle.allPalettes) {
      if ((p.isFree || p.coinCost == 0) && _currentLevel >= p.requiredLevel) {
        _unlockedPaletteIds.add(p.id);
      }
    }
  }

  Future<void> _saveToStorage() async {
    final Map<String, dynamic> data = {
      'currentLevel': _currentLevel,
      'completedLevels': _completedLevels.toList(),
      'rewardedLevelIds': _rewardedLevelIds.toList(),
      'lastDailyClaimDate': _lastDailyClaimDate,
      'activeAdHintLevel': _activeAdHintLevel,
      'adHintsUsedInLevel': _adHintsUsedInLevel,
      'activeFreeHintLevel': _activeFreeHintLevel,
      'freeHintsUsedInLevel': _freeHintsUsedInLevel,
      'starsPerLevel': _starsPerLevel.map((k, v) => MapEntry(k.toString(), v)),
      'totalMoves': _totalMoves,
      'gamesPlayed': _gamesPlayed,
      'bestStreak': _bestStreak,
      'currentStreak': _currentStreak,
      'coins': _coins,
      'lifetimeEarnedCoins': _lifetimeEarnedCoins,
      'economyV2MigrationDone': _economyV2MigrationDone,
      'selectedThemeId': _selectedThemeId,
      'unlockedThemeIds': _unlockedThemeIds.toList(),
      'selectedBottleId': _selectedBottleId,
      'unlockedBottleIds': _unlockedBottleIds.toList(),
      'selectedCapId': _selectedCapId,
      'unlockedCapIds': _unlockedCapIds.toList(),
      'selectedBubbleFxId': _selectedBubbleFxId,
      'unlockedBubbleFxIds': _unlockedBubbleFxIds.toList(),
      'selectedBackgroundId': _selectedBackgroundId,
      'unlockedBackgroundIds': _unlockedBackgroundIds.toList(),
      'selectedPaletteId': _selectedPaletteId,
      'unlockedPaletteIds': _unlockedPaletteIds.toList(),
      'soundEnabled': _soundEnabled,
      'hapticsEnabled': _hapticsEnabled,
    };
    await _storage.save(jsonEncode(data));
  }

  Future<void> _loadFromStorage() async {
    final int loadGeneration = _storageGeneration;
    try {
      final raw = await _storage.load();
      if (loadGeneration != _storageGeneration) return;
      if (raw != null && raw.isNotEmpty) {
        final decoded = jsonDecode(raw);
        if (decoded is! Map<String, dynamic>) return;
        final Map<String, dynamic> data = decoded;

        final bool hasLegacySyncKeys =
            data.containsKey('pendingEvents') ||
            data.containsKey('failedEvents');
        final bool hasPlayerSaveKeys =
            data.containsKey('currentLevel') ||
            data.containsKey('completedLevels') ||
            data.containsKey('rewardedLevelIds') ||
            data.containsKey('coins') ||
            data.containsKey('lifetimeEarnedCoins') ||
            data.containsKey('starsPerLevel') ||
            data.containsKey('unlockedThemeIds') ||
            data.containsKey('unlockedBottleIds');

        bool legacySyncMigrated = true;
        if (hasLegacySyncKeys && ReleaseConfig.enableOnlineSync) {
          legacySyncMigrated =
              await OfflineSyncService.instance.migrateFromLegacyData(data);
          if (loadGeneration != _storageGeneration) return;
          if (!hasPlayerSaveKeys) {
            return;
          }
        } else if (hasLegacySyncKeys && !hasPlayerSaveKeys) {
          return;
        }

        _currentLevel = ((data['currentLevel'] as num?)?.toInt() ?? 1).clamp(
          1,
          maxLevel,
        );
        if (data['completedLevels'] is List) {
          _completedLevels.clear();
          for (final item in (data['completedLevels'] as List)) {
            _completedLevels.add((item as num).toInt());
          }
        }
        if (data['rewardedLevelIds'] is List) {
          _rewardedLevelIds.clear();
          for (final item in (data['rewardedLevelIds'] as List)) {
            if (item is num) {
              _rewardedLevelIds.add(item.toInt());
            } else if (item is String) {
              final parsed = int.tryParse(item);
              if (parsed != null) _rewardedLevelIds.add(parsed);
            }
          }
        } else {
          // Conservative migration: existing completed levels are marked as rewarded
          // so existing players do not receive retroactive 50-coin rewards!
          _rewardedLevelIds.clear();
          _rewardedLevelIds.addAll(_completedLevels);
        }
        _lastDailyClaimDate = data['lastDailyClaimDate'] as String?;
        _activeAdHintLevel = (data['activeAdHintLevel'] as num?)?.toInt();
        _adHintsUsedInLevel = ((data['adHintsUsedInLevel'] as num?)?.toInt() ?? 0)
            .clamp(0, maxAdHintsPerLevel);
        _activeFreeHintLevel = (data['activeFreeHintLevel'] as num?)?.toInt();
        _freeHintsUsedInLevel =
            ((data['freeHintsUsedInLevel'] as num?)?.toInt() ?? 0)
                .clamp(0, maxOfflineFreeHintsPerLevel);

        if (data['starsPerLevel'] is Map) {
          _starsPerLevel.clear();
          (data['starsPerLevel'] as Map).forEach((k, v) {
            final key = int.tryParse(k.toString());
            if (key != null) {
              _starsPerLevel[key] = (v as num).toInt();
            }
          });
        }
        _totalMoves = (data['totalMoves'] as num?)?.toInt() ?? 0;
        _gamesPlayed = (data['gamesPlayed'] as num?)?.toInt() ?? 0;
        _bestStreak = (data['bestStreak'] as num?)?.toInt() ?? 0;
        _currentStreak = (data['currentStreak'] as num?)?.toInt() ?? 0;
        bool needsSave = false;

        final bool migrationDone =
            data['economyV2MigrationDone'] as bool? ?? false;
        if (!migrationDone) {
          // One-time economy migration: reset existing coin balance to 0
          _coins = 0;
          _economyV2MigrationDone = true;
          needsSave = true;
        } else {
          _coins = ((data['coins'] as num?)?.toInt() ?? 0).clamp(0, 999999999);
          _economyV2MigrationDone = true;
        }

        if (data.containsKey('lifetimeEarnedCoins') &&
            data['lifetimeEarnedCoins'] is num) {
          _lifetimeEarnedCoins = ((data['lifetimeEarnedCoins'] as num).toInt())
              .clamp(0, 999999999);
        } else {
          // One-time backward-compatible migration for existing players:
          // Approved baseline: max(currentCoins, rewardedLevelIds.length * 50)
          final int levelCoins = _rewardedLevelIds.length * 50;
          final int baseline = _coins > levelCoins ? _coins : levelCoins;
          _lifetimeEarnedCoins = baseline.clamp(0, 999999999);
          needsSave = true;
        }
        final loadedThemeId = data['selectedThemeId'] as String? ?? 'simple';
        if (loadedThemeId == 'royal_castle') {
          _selectedThemeId = 'simple';
          needsSave = true;
        } else {
          _selectedThemeId = loadedThemeId;
        }
        if (!GameTheme.allThemes.any((t) => t.id == _selectedThemeId) &&
            _selectedThemeId != 'purple_white' &&
            _selectedThemeId != 'ocean_deep') {
          _selectedThemeId = 'simple';
          needsSave = true;
        }
        _unlockedThemeIds.clear();
        if (data['unlockedThemeIds'] is List) {
          for (final t in (data['unlockedThemeIds'] as List)) {
            final tid = t.toString();
            if (tid == 'royal_castle') {
              needsSave = true;
            } else {
              _unlockedThemeIds.add(tid);
            }
          }
        }
        _unlockedThemeIds.remove('royal_castle');
        _unlockedThemeIds.add('simple');

        final loadedBottleId =
            data['selectedBottleId'] as String? ?? 'classic_tube';
        _selectedBottleId = (loadedBottleId == 'classic_flask')
            ? 'classic_tube'
            : loadedBottleId;
        _unlockedBottleIds.clear();
        if (data['unlockedBottleIds'] is List) {
          for (final b in (data['unlockedBottleIds'] as List)) {
            _unlockedBottleIds.add(b.toString());
          }
        }
        _unlockedBottleIds.addAll(['classic_tube', 'classic_flask']);

        _selectedCapId = data['selectedCapId'] as String? ?? 'cap_none';
        if (data['unlockedCapIds'] is List) {
          for (final c in (data['unlockedCapIds'] as List)) {
            _unlockedCapIds.add(c.toString());
          }
        }
        _unlockedCapIds.addAll(['cap_none', 'cap_cork']);

        _selectedBubbleFxId =
            data['selectedBubbleFxId'] as String? ?? 'fx_soda_fizz';
        if (data['unlockedBubbleFxIds'] is List) {
          for (final f in (data['unlockedBubbleFxIds'] as List)) {
            _unlockedBubbleFxIds.add(f.toString());
          }
        }
        _unlockedBubbleFxIds.addAll(['fx_soda_fizz', 'fx_none']);

        _selectedBackgroundId =
            data['selectedBackgroundId'] as String? ?? 'bg_purple_white';
        if (data['unlockedBackgroundIds'] is List) {
          for (final bg in (data['unlockedBackgroundIds'] as List)) {
            _unlockedBackgroundIds.add(bg.toString());
          }
        }
        _unlockedBackgroundIds.add('bg_purple_white');

        _selectedPaletteId =
            data['selectedPaletteId'] as String? ?? 'palette_vibrant_pop';
        if (data['unlockedPaletteIds'] is List) {
          for (final p in (data['unlockedPaletteIds'] as List)) {
            _unlockedPaletteIds.add(p.toString());
          }
        }
        _unlockedPaletteIds.add('palette_vibrant_pop');

        _soundEnabled = data['soundEnabled'] as bool? ?? true;
        _hapticsEnabled = data['hapticsEnabled'] as bool? ?? true;

        _checkAutoUnlocks();
        if (needsSave && legacySyncMigrated) {
          await _saveToStorage();
        }
        _scheduleMidnightCheck();
        notifyListeners();
      }
    } catch (_) {
      // Default to initial state on error
    }
  }

  @visibleForTesting
  void setNowProviderForTesting(DateTime Function() provider) {
    _nowProvider = provider;
  }

  @visibleForTesting
  void resetNowProviderForTesting() {
    _nowProvider = () => DateTime.now();
  }

  @visibleForTesting
  void lockThemeForTesting(String themeId) {
    if (themeId != 'simple') {
      _unlockedThemeIds.remove(themeId);
      notifyListeners();
    }
  }

  @visibleForTesting
  void lockBottleForTesting(String bottleId) {
    if (bottleId != 'classic_tube' && bottleId != 'classic_flask') {
      _unlockedBottleIds.remove(bottleId);
      notifyListeners();
    }
  }

  @visibleForTesting
  void unlockThemeForTesting(String themeId) {
    _unlockedThemeIds.add(themeId);
    notifyListeners();
  }

  @visibleForTesting
  void unlockBottleForTesting(String bottleId) {
    _unlockedBottleIds.add(bottleId);
    notifyListeners();
  }

  @visibleForTesting
  void setCoinsForTesting(int amount) {
    _coins = amount < 0 ? 0 : amount;
    notifyListeners();
  }

  @visibleForTesting
  void setLifetimeCoinsForTesting(int amount) {
    _lifetimeEarnedCoins = amount < 0 ? 0 : amount;
    notifyListeners();
  }

  @override
  void dispose() {
    _midnightTimer?.cancel();
    _midnightTimer = null;
    super.dispose();
  }

  @visibleForTesting
  void cancelMidnightTimerForTesting() {
    _midnightTimer?.cancel();
    _midnightTimer = null;
  }

  @visibleForTesting
  void disableMidnightTimerForTesting() {
    _autoMidnightTimerEnabled = false;
    _midnightTimer?.cancel();
    _midnightTimer = null;
  }

  @visibleForTesting
  void enableMidnightTimerForTesting() {
    _autoMidnightTimerEnabled = true;
    _scheduleMidnightCheck();
  }

  @visibleForTesting
  void triggerMidnightForTesting() {
    checkMidnightRefresh();
  }

  @visibleForTesting
  void setEconomyV2MigrationDoneForTesting(bool value) {
    _economyV2MigrationDone = value;
  }

  @visibleForTesting
  Future<void> reloadForTesting() => initialize(forceReload: true);
}
