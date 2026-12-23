import 'package:material_ui/material_ui.dart';

import '../config/release_config.dart';
import '../services/game_service.dart';
import '../services/rewarded_ad_service.dart';
import '../services/sound_service.dart';

/// Glassmorphic hint options dialog letting players spend 25 coins or use
/// the offline free-hint allowance (or watch a rewarded ad when enabled).
class HintOptionsDialog extends StatefulWidget {
  final int level;
  final Future<bool> Function() onUseCoins;
  final Future<bool> Function()? onUseFreeHint;
  final Future<RewardedAdResult> Function()? onWatchAd;

  const HintOptionsDialog({
    super.key,
    required this.level,
    required this.onUseCoins,
    this.onUseFreeHint,
    this.onWatchAd,
  });

  @override
  State<HintOptionsDialog> createState() => _HintOptionsDialogState();
}

class _HintOptionsDialogState extends State<HintOptionsDialog> {
  bool _isProcessing = false;
  String? _statusMessage;

  Future<void> _handleCoinHint() async {
    if (_isProcessing) return;
    setState(() {
      _isProcessing = true;
      _statusMessage = null;
    });

    SoundService.instance.playButtonTap();
    final bool granted = await widget.onUseCoins();
    if (!mounted) return;

    if (granted) {
      Navigator.of(context).pop(true);
    } else {
      setState(() {
        _isProcessing = false;
        _statusMessage = 'Not enough coins for a hint! (Costs 25 coins)';
      });
    }
  }

  Future<void> _handleFreeHint() async {
    final useFreeHint = widget.onUseFreeHint;
    if (_isProcessing || useFreeHint == null) return;
    setState(() {
      _isProcessing = true;
      _statusMessage = null;
    });

    SoundService.instance.playButtonTap();
    final bool granted = await useFreeHint();
    if (!mounted) return;

    if (granted) {
      Navigator.of(context).pop(true);
    } else {
      setState(() {
        _isProcessing = false;
        _statusMessage = 'Free hint unavailable for this level.';
      });
    }
  }

  Future<void> _handleWatchAdHint() async {
    final onWatchAd = widget.onWatchAd;
    if (_isProcessing || onWatchAd == null) return;
    setState(() {
      _isProcessing = true;
      _statusMessage = null;
    });

    SoundService.instance.playButtonTap();
    final RewardedAdResult result = await onWatchAd();
    if (!mounted) return;

    if (result == RewardedAdResult.rewardEarned) {
      Navigator.of(context).pop(true);
      return;
    }

    final String message = switch (result) {
      RewardedAdResult.skipped => 'Watch the full ad to earn a free hint.',
      RewardedAdResult.failed => 'Ad failed to display. Please try again.',
      RewardedAdResult.unavailable => 'Rewarded ad unavailable right now.',
      RewardedAdResult.rewardEarned => '',
    };

    setState(() {
      _isProcessing = false;
      _statusMessage = message;
    });
  }

  @override
  Widget build(BuildContext context) {
    final gameService = GameService.instance;
    final adService = RewardedAdService.instance;
    final bool useAds = ReleaseConfig.enableAds && widget.onWatchAd != null;

    return PopScope(
      canPop: !_isProcessing,
      child: Dialog(
        backgroundColor: Colors.transparent,
        insetPadding: const EdgeInsets.symmetric(horizontal: 24),
        child: ListenableBuilder(
          listenable: useAds
              ? Listenable.merge([gameService, adService])
              : gameService,
          builder: (context, _) {
            final int coins = gameService.coins;
            final bool hasEnoughCoins = coins >= GameService.hintCoinCost;
            final int remainingAdHints =
                gameService.remainingAdHintsForLevel(widget.level);
            final int remainingFreeHints =
                gameService.remainingFreeHintsForLevel(widget.level);
            final bool canShowAdOption = useAds && remainingAdHints > 0;
            final bool canShowFreeOption =
                !useAds &&
                widget.onUseFreeHint != null &&
                remainingFreeHints > 0;
            final bool isAdAvailable = useAds && adService.isAdAvailable;

            return Container(
              constraints: const BoxConstraints(maxWidth: 360),
              padding: const EdgeInsets.fromLTRB(22, 22, 22, 18),
              decoration: BoxDecoration(
                gradient: const LinearGradient(
                  begin: Alignment.topCenter,
                  end: Alignment.bottomCenter,
                  colors: [Color(0xFF28114B), Color(0xFF16082C)],
                ),
                borderRadius: BorderRadius.circular(28),
                border: Border.all(
                  color: const Color(0xFF8B5CF6).withValues(alpha: 0.65),
                  width: 1.8,
                ),
                boxShadow: [
                  BoxShadow(
                    color: const Color(0xFF7C3AED).withValues(alpha: 0.35),
                    blurRadius: 28,
                    spreadRadius: 2,
                  ),
                ],
              ),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  // Glowing Lightbulb Badge
                  Container(
                    width: 56,
                    height: 56,
                    decoration: BoxDecoration(
                      shape: BoxShape.circle,
                      gradient: const RadialGradient(
                        colors: [Color(0xFFFDE047), Color(0xFFD97706)],
                      ),
                      boxShadow: [
                        BoxShadow(
                          color: const Color(0xFFFBBF24).withValues(alpha: 0.45),
                          blurRadius: 14,
                          spreadRadius: 1,
                        ),
                      ],
                    ),
                    child: const Icon(
                      Icons.lightbulb_rounded,
                      color: Color(0xFF451A03),
                      size: 30,
                    ),
                  ),
                  const SizedBox(height: 14),

                  const Text(
                    'GET A HINT',
                    style: TextStyle(
                      fontFamily: 'Outfit',
                      fontSize: 22,
                      fontWeight: FontWeight.w900,
                      letterSpacing: 1.1,
                      color: Colors.white,
                    ),
                  ),
                  const SizedBox(height: 4),
                  const Text(
                    'Highlight the next valid water pour',
                    textAlign: TextAlign.center,
                    style: TextStyle(
                      fontFamily: 'Manrope',
                      fontSize: 13,
                      color: Color(0xFFDDD0F7),
                    ),
                  ),
                  const SizedBox(height: 12),

                  // Balance pill
                  Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 12,
                      vertical: 5,
                    ),
                    decoration: BoxDecoration(
                      color: Colors.white.withValues(alpha: 0.08),
                      borderRadius: BorderRadius.circular(14),
                      border: Border.all(
                        color: const Color(0xFFF59E0B).withValues(alpha: 0.4),
                      ),
                    ),
                    child: Text(
                      '🪙 Balance: $coins coins',
                      style: const TextStyle(
                        fontFamily: 'Outfit',
                        fontSize: 12.5,
                        fontWeight: FontWeight.w700,
                        color: Color(0xFFFDE68A),
                      ),
                    ),
                  ),
                  const SizedBox(height: 18),

                  // Option 1: Use 25 Coins (always shown)
                  Material(
                    color: Colors.transparent,
                    child: InkWell(
                      key: const ValueKey('hint_option_coins'),
                      onTap: !_isProcessing && hasEnoughCoins
                          ? _handleCoinHint
                          : null,
                      borderRadius: BorderRadius.circular(16),
                      child: Container(
                        width: double.infinity,
                        padding: const EdgeInsets.symmetric(
                          vertical: 13,
                          horizontal: 16,
                        ),
                        decoration: BoxDecoration(
                          gradient: hasEnoughCoins
                              ? const LinearGradient(
                                  colors: [
                                    Color(0xFFF59E0B),
                                    Color(0xFFD97706),
                                  ],
                                )
                              : LinearGradient(
                                  colors: [
                                    Colors.grey.shade700,
                                    Colors.grey.shade800,
                                  ],
                                ),
                          borderRadius: BorderRadius.circular(16),
                          border: Border.all(
                            color: hasEnoughCoins
                                ? const Color(0xFFFDE68A)
                                : Colors.grey.shade600,
                            width: 1.4,
                          ),
                        ),
                        child: Row(
                          mainAxisAlignment: MainAxisAlignment.center,
                          children: [
                            const Text('🪙', style: TextStyle(fontSize: 16)),
                            const SizedBox(width: 8),
                            Flexible(
                              child: Text(
                                hasEnoughCoins
                                    ? 'Use Hint (25 Coins)'
                                    : 'Need 25 Coins',
                                style: TextStyle(
                                  fontFamily: 'Outfit',
                                  fontSize: 15,
                                  fontWeight: FontWeight.bold,
                                  color: hasEnoughCoins
                                      ? Colors.white
                                      : Colors.white70,
                                ),
                                overflow: TextOverflow.ellipsis,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),

                  const SizedBox(height: 12),

                  // Option 2: Free Offline Hint (V1) or Rewarded Ad Hint (when enabled)
                  if (!useAds) ...[
                    if (canShowFreeOption)
                      Material(
                        color: Colors.transparent,
                        child: InkWell(
                          key: const ValueKey('hint_option_free_hint'),
                          onTap: !_isProcessing ? _handleFreeHint : null,
                          borderRadius: BorderRadius.circular(16),
                          child: Container(
                            width: double.infinity,
                            padding: const EdgeInsets.symmetric(
                              vertical: 13,
                              horizontal: 16,
                            ),
                            decoration: BoxDecoration(
                              gradient: const LinearGradient(
                                colors: [
                                  Color(0xFF10B981),
                                  Color(0xFF059669),
                                ],
                              ),
                              borderRadius: BorderRadius.circular(16),
                              border: Border.all(
                                color: const Color(0xFF34D399),
                                width: 1.4,
                              ),
                            ),
                            child: _isProcessing
                                ? const Center(
                                    child: SizedBox(
                                      width: 22,
                                      height: 22,
                                      child: CircularProgressIndicator(
                                        strokeWidth: 2.4,
                                        color: Colors.white,
                                      ),
                                    ),
                                  )
                                : Row(
                                    mainAxisAlignment: MainAxisAlignment.center,
                                    children: [
                                      const Icon(
                                        Icons.auto_awesome_rounded,
                                        color: Colors.white,
                                        size: 20,
                                      ),
                                      const SizedBox(width: 8),
                                      Flexible(
                                        child: Text(
                                          'Free Hint ($remainingFreeHints left)',
                                          style: const TextStyle(
                                            fontFamily: 'Outfit',
                                            fontSize: 15,
                                            fontWeight: FontWeight.bold,
                                            color: Colors.white,
                                          ),
                                          overflow: TextOverflow.ellipsis,
                                        ),
                                      ),
                                    ],
                                  ),
                          ),
                        ),
                      )
                    else
                      Container(
                        key: const ValueKey('hint_free_limit_notice'),
                        width: double.infinity,
                        padding: const EdgeInsets.symmetric(
                          vertical: 10,
                          horizontal: 12,
                        ),
                        decoration: BoxDecoration(
                          color: Colors.white.withValues(alpha: 0.06),
                          borderRadius: BorderRadius.circular(14),
                          border: Border.all(
                            color: const Color(0xFFA78BFA).withValues(alpha: 0.3),
                          ),
                        ),
                        child: const Text(
                          'Free hint used for this level (1/1). Use 25-coin hints for more!',
                          textAlign: TextAlign.center,
                          style: TextStyle(
                            fontFamily: 'Manrope',
                            fontSize: 12,
                            color: Color(0xFFDDD0F7),
                            height: 1.35,
                          ),
                        ),
                      ),
                  ] else if (canShowAdOption) ...[
                    Material(
                      color: Colors.transparent,
                      child: InkWell(
                        key: const ValueKey('hint_option_watch_ad'),
                        onTap: !_isProcessing ? _handleWatchAdHint : null,
                        borderRadius: BorderRadius.circular(16),
                        child: Container(
                          width: double.infinity,
                          padding: const EdgeInsets.symmetric(
                            vertical: 13,
                            horizontal: 16,
                          ),
                          decoration: BoxDecoration(
                            gradient: isAdAvailable
                                ? const LinearGradient(
                                    colors: [
                                      Color(0xFF10B981),
                                      Color(0xFF059669),
                                    ],
                                  )
                                : LinearGradient(
                                    colors: [
                                      const Color(0xFF31224D),
                                      const Color(0xFF231639),
                                    ],
                                  ),
                            borderRadius: BorderRadius.circular(16),
                            border: Border.all(
                              color: isAdAvailable
                                  ? const Color(0xFF34D399)
                                  : const Color(0xFF6D28D9),
                              width: 1.4,
                            ),
                          ),
                          child: _isProcessing
                              ? const Center(
                                  child: SizedBox(
                                    width: 22,
                                    height: 22,
                                    child: CircularProgressIndicator(
                                      strokeWidth: 2.4,
                                      color: Colors.white,
                                    ),
                                  ),
                                )
                              : Row(
                                  mainAxisAlignment: MainAxisAlignment.center,
                                  children: [
                                    Icon(
                                      isAdAvailable
                                          ? Icons.play_circle_fill_rounded
                                          : Icons.videocam_off_outlined,
                                      color: Colors.white,
                                      size: 20,
                                    ),
                                    const SizedBox(width: 8),
                                    Flexible(
                                      child: Text(
                                        'Watch Ad ($remainingAdHints left)',
                                        style: const TextStyle(
                                          fontFamily: 'Outfit',
                                          fontSize: 15,
                                          fontWeight: FontWeight.bold,
                                          color: Colors.white,
                                        ),
                                        overflow: TextOverflow.ellipsis,
                                      ),
                                    ),
                                  ],
                                ),
                        ),
                      ),
                    ),
                    if (!isAdAvailable && !_isProcessing) ...[
                      const SizedBox(height: 6),
                      const Text(
                        'Ads currently unavailable (offline or loading)',
                        textAlign: TextAlign.center,
                        style: TextStyle(
                          fontFamily: 'Manrope',
                          fontSize: 11,
                          color: Color(0xFFC084FC),
                        ),
                      ),
                    ],
                  ] else ...[
                    Container(
                      key: const ValueKey('hint_ad_limit_notice'),
                      width: double.infinity,
                      padding: const EdgeInsets.symmetric(
                        vertical: 10,
                        horizontal: 12,
                      ),
                      decoration: BoxDecoration(
                        color: Colors.white.withValues(alpha: 0.06),
                        borderRadius: BorderRadius.circular(14),
                        border: Border.all(
                          color: const Color(0xFFA78BFA).withValues(alpha: 0.3),
                        ),
                      ),
                      child: const Text(
                        'Free ad hint limit reached for this level (2/2 used). Only 25-coin hints remain.',
                        textAlign: TextAlign.center,
                        style: TextStyle(
                          fontFamily: 'Manrope',
                          fontSize: 12,
                          color: Color(0xFFDDD0F7),
                          height: 1.35,
                        ),
                      ),
                    ),
                  ],

                  if (_statusMessage != null && _statusMessage!.isNotEmpty) ...[
                    const SizedBox(height: 10),
                    Text(
                      _statusMessage!,
                      textAlign: TextAlign.center,
                      style: const TextStyle(
                        fontFamily: 'Outfit',
                        fontSize: 12.5,
                        color: Color(0xFFFB7185),
                      ),
                    ),
                  ],

                  const SizedBox(height: 10),
                  TextButton(
                    onPressed: _isProcessing
                        ? null
                        : () => Navigator.of(context).pop(false),
                    child: const Text(
                      'Cancel',
                      style: TextStyle(
                        fontFamily: 'Outfit',
                        color: Color(0xFFDDD0F7),
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ),
                ],
              ),
            );
          },
        ),
      ),
    );
  }
}
