import 'dart:async';
import 'dart:io';
import 'dart:math';

import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';

import 'package:flutter/material.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:adaptive_platform_ui/adaptive_platform_ui.dart';
import 'package:moneko/core/core.dart';
import 'package:moneko/core/theme/moneko_text_scaling.dart';
import 'package:moneko/features/households/presentation/providers/selected_household_provider.dart';
import 'package:path_provider/path_provider.dart';
import 'package:record/record.dart';

import 'package:moneko/core/l10n/l10n.dart';
import 'package:moneko/core/ui/notifications/app_toast.dart';
import 'package:moneko/core/utils/error_handler.dart';
import 'package:moneko/features/auth/auth.dart';
import 'package:moneko/features/profile/presentation/providers/user_profile_provider.dart';
import 'package:moneko/features/home/presentation/state/home_filter_provider.dart';
import 'package:moneko/features/households/domain/entities/household.dart';
import 'package:moneko/features/households/presentation/providers/household_providers.dart';
import 'package:moneko/features/households/presentation/providers/household_scope_provider.dart';
import 'package:moneko/features/home/presentation/utils/ai_input_wallet_filter.dart';
import 'package:moneko/features/wallets/domain/entities/wallet.dart';
import 'package:moneko/features/wallets/presentation/providers/wallet_providers.dart';

import 'package:moneko/shared/widgets/primary_adaptive_button.dart';
import 'package:moneko/shared/widgets/modal_sheet_handle.dart';

import 'package:moneko/features/home/presentation/widgets/ai_space_label_utils.dart';
import 'package:moneko/features/home/presentation/widgets/ai_input_target.dart';
import 'package:moneko/features/home/presentation/widgets/hold_recording_indicator.dart';
import 'package:moneko/features/home/presentation/widgets/microphone_access_sheet.dart';

const int _minimumAudioRecordingMs = 1000;
const double _silentRecordingPeakDb = -160.0;
const double _minimumVoicePeakDb = -55.0;
const double _recordCancelDragThreshold = 110;
const Duration _cancelFeedbackDuration = Duration(milliseconds: 900);

/// Leaving the cancel zone needs ~20px of back-travel, so a finger resting
/// on the edge cannot flicker it on and off.
const double _cancelDisarmProgress = 0.82;

/// While armed, the mic is pulled a little past the finger into the bin.
const double _cancelSnapOvershoot = 12;
const Duration _cancelSnapDuration = Duration(milliseconds: 160);

/// A fast leftward flick past this share of the threshold discards on release.
const double _cancelFlickVelocity = -800;
const double _cancelFlickMinimumProgress = 0.35;

/// Lets the drawer's entrance settle so the OS prompt lands over the voice
/// surface that explains why it is being asked.
const Duration _micPromptDelay = Duration(milliseconds: 350);
const String _micPromptDeclinedKey = 'ai_text_input_mic_prompt_declined';

enum _MicAccess { unknown, granted, denied }

typedef AiTextInputSubmit = Future<void> Function(
  String text,
  AiInputTarget target,
);

typedef AiAudioInputSubmit = Future<void> Function(
  Uint8List audioBytes,
  String contentType,
  AiInputTarget target,
);

Future<void> showTextInputDrawer(
  BuildContext parentContext,
  AiTextInputSubmit onSubmit, {
  AiAudioInputSubmit? onSubmitAudio,
  ValueChanged<Future<void>>? onExitTransition,
}) {
  final colorScheme = Theme.of(parentContext).colorScheme;

  return showModalBottomSheet<void>(
    context: parentContext,
    barrierColor: Colors.black.withValues(alpha: 0.5),
    enableDrag: true,
    useSafeArea: true,
    isScrollControlled: true,
    backgroundColor: colorScheme.sheetBackground,
    builder: (modalContext) {
      final route = ModalRoute.of(modalContext);
      if (route != null) onExitTransition?.call(route.completed);
      return _TextInputContent(
        parentContext: parentContext,
        colorScheme: colorScheme,
        onSubmit: onSubmit,
        onSubmitAudio: onSubmitAudio,
      );
    },
  );
}

class _TextInputContent extends ConsumerStatefulWidget {
  final BuildContext parentContext;
  final ColorScheme colorScheme;
  final AiTextInputSubmit onSubmit;
  final AiAudioInputSubmit? onSubmitAudio;

  const _TextInputContent({
    required this.parentContext,
    required this.colorScheme,
    required this.onSubmit,
    this.onSubmitAudio,
  });

  @override
  ConsumerState<_TextInputContent> createState() => _TextInputContentState();
}

class _TextInputContentState extends ConsumerState<_TextInputContent>
    with SingleTickerProviderStateMixin, WidgetsBindingObserver {
  bool _isProcessing = false;
  bool _isRecording = false;
  bool _isStartingRecording = false;
  bool _isMicPointerDown = false;
  _MicAccess _micAccess = _MicAccess.unknown;
  bool _isRequestingMicAccess = false;
  bool _didOsPromptInterrupt = false;
  Timer? _micPromptTimer;
  DateTime? _recordingStartTime;
  Timer? _mockTranscribingTimer;
  Timer? _recordingAmplitudeTimer;
  final AudioRecorder _recorder = AudioRecorder();
  final FocusNode _textFocusNode = FocusNode();
  late final TextEditingController _textController;
  double? _keyboardInsetOnRecordStart;
  double _recordingPeakDb = _silentRecordingPeakDb;
  final HoldRecordingLevels _recordingLevels = HoldRecordingLevels();
  double? _recordStartGlobalX;
  double _recordDragDeltaX = 0;
  bool _hasCancelDetent = false;
  bool _isCancelArmed = false;
  double _rawDragDeltaX = 0;
  VelocityTracker? _dragVelocityTracker;
  DateTime? _snapCatchUpUntil;
  bool _isDiscardingRecording = false;
  bool _isRecordCancelled = false;
  bool _isCancelFeedbackVisible = false;
  Timer? _cancelFeedbackTimer;
  ActiveWalletType _selectedAccountType = ActiveWalletType.personal;
  String? _selectedHouseholdId;
  String? _selectedWalletId;
  bool _hasManuallySelectedWallet = false;

  // Animation for the mic button scale
  late AnimationController _micScaleController;
  late Animation<double> _micScaleAnimation;

  @override
  void initState() {
    super.initState();
    _textController = TextEditingController();
    final initialSelection = resolveInitialAiInputTargetSelection(ref);
    _selectedAccountType = initialSelection.accountType;
    _selectedHouseholdId = initialSelection.householdId;
    _selectedWalletId = initialSelection.walletId;
    _hasManuallySelectedWallet = initialSelection.hasManuallySelectedWallet;
    _micScaleController = AnimationController(
        vsync: this, duration: const Duration(milliseconds: 200));
    _micScaleAnimation = Tween<double>(begin: 1.0, end: 1.2).animate(
      CurvedAnimation(parent: _micScaleController, curve: Curves.easeInOut),
    );
    WidgetsBinding.instance.addObserver(this);
    unawaited(_prepareMicAccessOnOpen());
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _micPromptTimer?.cancel();
    _textController.dispose();
    _micScaleController.dispose();
    _mockTranscribingTimer?.cancel();
    _recordingAmplitudeTimer?.cancel();
    _cancelFeedbackTimer?.cancel();
    _recordingLevels.dispose();
    _recorder.dispose();
    _textFocusNode.dispose();
    super.dispose();
  }

  List<AiInputSpaceOption> _spaceOptions(List<Household> households) {
    final personalLabel = _personalLabel();
    return buildAiInputSpaceOptions(
      context,
      households: households,
      personalLabel: personalLabel,
    );
  }

  String _spaceLabel(List<Household> households) {
    return resolveAiSelectedSpaceLabel(
      context,
      accountType: _selectedAccountType,
      selectedHouseholdId: _selectedHouseholdId,
      households: households,
      personalLabel: _personalLabel(),
    );
  }

  String _personalLabel() {
    final user = ref.read(authProvider);
    final profileFullName = user.uid.isEmpty
        ? null
        : ref.read(userProfileProvider(user.uid)).valueOrNull?.fullName;
    return resolveAiPersonalSpaceLabel(
      user,
      profileFullName: profileFullName,
    );
  }

  Future<void> _applySpaceSelection(AiInputSpaceOption selected) async {
    if (selected.accountType == _selectedAccountType &&
        selected.householdId == _selectedHouseholdId) {
      return;
    }
    setState(() {
      _selectedAccountType = selected.accountType;
      _selectedHouseholdId = selected.accountType == ActiveWalletType.personal
          ? null
          : selected.householdId;
      _selectedWalletId = null;
      _hasManuallySelectedWallet = false;
    });
    final prefs = ref.read(sharedPreferencesProvider);
    await prefs.setString(
      aiInputTargetSpaceTypePreferenceKey,
      aiInputTargetAccountTypeToStorage(selected.accountType),
    );
    if (selected.householdId == null) {
      await prefs.remove(aiInputTargetSpaceHouseholdPreferenceKey);
    } else {
      await prefs.setString(
        aiInputTargetSpaceHouseholdPreferenceKey,
        selected.householdId!,
      );
    }
  }

  String? _savedWalletId() {
    return resolveAiInputTargetSavedWalletId(
      ref,
      accountType: _selectedAccountType,
      householdId: _selectedHouseholdId,
    );
  }

  String _walletLabel(List<WalletEntity> wallets) {
    if (wallets.isEmpty) return context.l10n.noWallet;
    final selectedId = _selectedWalletId;
    if (selectedId != null) {
      for (final wallet in wallets) {
        if (wallet.id == selectedId) return wallet.name;
      }
    }
    final savedId = _savedWalletId();
    if (savedId != null) {
      for (final wallet in wallets) {
        if (wallet.id == savedId) return wallet.name;
      }
    }
    final defaultId = resolveAiInputTargetDefaultWalletId(wallets);
    if (defaultId != null) {
      for (final wallet in wallets) {
        if (wallet.id == defaultId) return wallet.name;
      }
    }
    return context.l10n.tapToSet;
  }

  Future<void> _applyWalletSelection(WalletEntity selected) async {
    if (selected.id == _selectedWalletId) return;
    setState(() {
      _selectedWalletId = selected.id;
      _hasManuallySelectedWallet = true;
    });
    await ref.read(sharedPreferencesProvider).setString(
          aiInputTargetWalletPreferenceKey(
            accountType: _selectedAccountType,
            householdId: _selectedHouseholdId,
            currency: ref.read(selectedHomeCurrencyCodeProvider),
          ),
          selected.id,
        );
  }

  void _syncWalletSelection(List<WalletEntity> wallets) {
    final desiredId = () {
      if (wallets.isEmpty) return null;
      final currentId = _selectedWalletId;
      final currentExists =
          currentId != null && wallets.any((wallet) => wallet.id == currentId);
      if (_hasManuallySelectedWallet && currentExists) return currentId;
      return resolveAiInputTargetWalletId(
        ref,
        accountType: _selectedAccountType,
        householdId: _selectedHouseholdId,
        wallets: wallets,
        selectedWalletId: _hasManuallySelectedWallet ? currentId : null,
      );
    }();

    if (desiredId == _selectedWalletId) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || _selectedWalletId == desiredId) return;
      setState(() {
        _selectedWalletId = desiredId;
      });
    });
  }

  void _syncSpaceSelectionWithHeader(List<Household> households) {
    if (_selectedAccountType == ActiveWalletType.personal) return;
    final hasSelectedSpace = _selectedHouseholdId != null &&
        households.any((household) => household.id == _selectedHouseholdId);
    if (hasSelectedSpace) return;

    final scope = ref.read(householdScopeProvider);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      setState(() {
        _selectedAccountType = scope.activeAccountType;
        _selectedHouseholdId = scope.activeAccountHouseholdId;
        _selectedWalletId = null;
        _hasManuallySelectedWallet = false;
      });
    });
  }

  AiInputTarget _targetFromSelection(
    List<Household> households,
    List<WalletEntity> wallets,
  ) {
    return buildAiInputTargetFromSelection(
      ref,
      accountType: _selectedAccountType,
      householdId: _selectedHouseholdId,
      selectedWalletId: _selectedWalletId,
      households: households,
      wallets: wallets,
      spaceLabel: _spaceLabel(households),
    );
  }

  List<WalletEntity> _currentWallets() {
    final wallets = ref
            .read(walletsByHouseholdIdProvider(
              _selectedAccountType == ActiveWalletType.personal
                  ? null
                  : _selectedHouseholdId,
            ))
            .valueOrNull ??
        const <WalletEntity>[];
    return filterAiInputTargetWallets(wallets, ref.read(homeFilterProvider));
  }

  Widget _buildTargetSelector({
    required ColorScheme scheme,
    required List<Household> households,
    required AsyncValue<List<WalletEntity>> walletsAsync,
    required List<WalletEntity> wallets,
  }) {
    final spaceOptions = _spaceOptions(households);
    return Row(
      children: [
        Expanded(
          child: AdaptivePopupMenuButton.widget(
            child: _TargetPickerPill(
              icon: Icons.grid_view_rounded,
              value: _spaceLabel(households),
            ),
            items: spaceOptions.reversed
                .map(
                  (option) => AdaptivePopupMenuItem(
                    label: option.label,
                    icon: option.accountType == ActiveWalletType.personal
                        ? Icons.person_outline
                        : Icons.people_outline,
                    value: option,
                  ),
                )
                .toList(growable: false),
            onSelected: (index, item) async {
              final selected = item.value;
              if (selected is! AiInputSpaceOption) return;
              HapticFeedback.selectionClick();
              await _applySpaceSelection(selected);
            },
          ),
        ),
        const SizedBox(width: 8),
        Expanded(
          child: wallets.isEmpty
              ? _TargetPickerPill(
                  icon: Icons.account_balance_wallet_rounded,
                  value: walletsAsync.when(
                    data: (_) => context.l10n.noWallet,
                    loading: () => context.l10n.loading,
                    error: (_, __) => context.l10n.tapToSet,
                  ),
                  isPlaceholder: true,
                  isEnabled: false,
                )
              : AdaptivePopupMenuButton.widget(
                  child: _TargetPickerPill(
                    icon: Icons.account_balance_wallet_rounded,
                    value: walletsAsync.when(
                      data: (_) => _walletLabel(wallets),
                      loading: () => context.l10n.loading,
                      error: (_, __) => context.l10n.tapToSet,
                    ),
                    isPlaceholder: wallets.isEmpty,
                  ),
                  items: wallets.reversed
                      .map(
                        (wallet) => AdaptivePopupMenuItem(
                          label: wallet.name,
                          icon: Icons.account_balance_wallet_rounded,
                          value: wallet,
                        ),
                      )
                      .toList(growable: false),
                  onSelected: (index, item) async {
                    final selected = item.value;
                    if (selected is! WalletEntity) return;
                    HapticFeedback.selectionClick();
                    await _applyWalletSelection(selected);
                  },
                ),
        ),
      ],
    );
  }

  Future<void> _processExpense() async {
    if (_isProcessing) return;

    final text = _textController.text.trim();
    if (text.isEmpty) {
      AppToast.info(widget.parentContext,
          widget.parentContext.l10n.pleaseEnterExpenseDetails);
      return;
    }

    if (mounted) {
      final households = ref
              .read(userHouseholdsProvider(ref.read(authProvider).uid))
              .valueOrNull ??
          const <Household>[];
      final target = _targetFromSelection(households, _currentWallets());

      // The Home AI flow now owns its progress in a non-blocking top banner.
      // Close this input surface first so the two loading experiences never
      // overlap, then continue the request using the parent context.
      setState(() => _isProcessing = true);
      Navigator.of(context).pop();
      await widget.onSubmit(text, target);
    }
  }

  /// Always pick up current access silently. Only prompt on open until the
  /// first decline, after which the mic button controls further requests.
  Future<void> _prepareMicAccessOnOpen() async {
    try {
      final granted = await _recorder.hasPermission(request: false);
      if (!mounted) return;
      if (granted) {
        _setMicAccess(_MicAccess.granted);
        return;
      }
    } catch (_) {}
    if (!mounted || _isRequestingMicAccess) return;
    if (ref.read(sharedPreferencesProvider).getBool(_micPromptDeclinedKey) ==
        true) {
      _setMicAccess(_MicAccess.denied);
      return;
    }
    _micPromptTimer = Timer(_micPromptDelay, () {
      if (mounted) unawaited(_requestMicAccess());
    });
  }

  /// Offers Settings when the OS refuses without showing its prompt.
  Future<void> _requestMicAccess() async {
    if (!mounted || _isRequestingMicAccess || _isProcessing) return;
    _micPromptTimer?.cancel();
    _isRequestingMicAccess = true;
    final prefs = ref.read(sharedPreferencesProvider);
    try {
      if (await _recorder.hasPermission(request: false)) {
        if (mounted) _setMicAccess(_MicAccess.granted);
        return;
      }
      if (!mounted || _isProcessing) return;
      _didOsPromptInterrupt = false;
      final granted = await _recorder.hasPermission();
      final showSettings = !granted && !_didOsPromptInterrupt;
      if (!granted && prefs.getBool(_micPromptDeclinedKey) != true) {
        // Save before showing Settings so any way of dismissing the sheet
        // leaves future drawer opens quiet.
        try {
          await prefs.setBool(_micPromptDeclinedKey, true);
        } catch (_) {
          // A storage error should still allow microphone recovery.
        }
      }
      if (!mounted || _isProcessing) return;
      _setMicAccess(granted ? _MicAccess.granted : _MicAccess.denied);
      if (granted) {
        HapticFeedback.lightImpact();
      } else if (showSettings) {
        await _presentMicSettingsSheet();
      }
    } catch (_) {
      if (mounted) _setMicAccess(_MicAccess.denied);
    } finally {
      _isRequestingMicAccess = false;
    }
  }

  Future<void> _presentMicSettingsSheet() async {
    final hadKeyboardFocus = _textFocusNode.hasFocus;
    // The sheet would otherwise sit behind the keyboard.
    _textFocusNode.unfocus();
    await showMicrophoneAccessSheet(context);
    if (mounted && hadKeyboardFocus) _textFocusNode.requestFocus();
  }

  void _setMicAccess(_MicAccess access) {
    if (_micAccess == access) return;
    setState(() => _micAccess = access);
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    // The OS prompt backgrounds the app, which is how a shown-and-denied
    // prompt is told apart from a silent permanent refusal.
    if (_isRequestingMicAccess && state != AppLifecycleState.resumed) {
      _didOsPromptInterrupt = true;
      return;
    }
    if (state == AppLifecycleState.resumed &&
        !_isRequestingMicAccess &&
        _micAccess != _MicAccess.granted) {
      unawaited(_refreshMicAccessAfterResume());
    }
  }

  /// Picks up a grant made in system Settings without re-prompting.
  Future<void> _refreshMicAccessAfterResume() async {
    try {
      final granted = await _recorder.hasPermission(request: false);
      if (!mounted || !granted) return;
      HapticFeedback.lightImpact();
      _setMicAccess(_MicAccess.granted);
    } catch (_) {}
  }

  void _onMicPointerDown(PointerDownEvent event) {
    _isMicPointerDown = true;
    _recordStartGlobalX = event.position.dx;
    _rawDragDeltaX = 0;
    _dragVelocityTracker = VelocityTracker.withKind(event.kind)
      ..addPosition(event.timeStamp, event.position);
    if (_micAccess == _MicAccess.granted) unawaited(_onRecordStart());
  }

  void _onMicPointerMove(PointerMoveEvent event) {
    final startX = _recordStartGlobalX;
    if (startX == null) return;
    _dragVelocityTracker?.addPosition(event.timeStamp, event.position);
    _rawDragDeltaX = event.position.dx - startX;
    _applyRecordDragDelta(_rawDragDeltaX);
  }

  /// A quick leftward flick that is already partway to the zone counts as a
  /// discard, so users don't need to drag the full distance.
  bool _isCancelFlick() {
    final tracker = _dragVelocityTracker;
    if (tracker == null || _recordStartGlobalX == null) return false;
    final velocityX = tracker.getVelocity().pixelsPerSecond.dx;
    final progress =
        holdCancelProgress(_rawDragDeltaX, _recordCancelDragThreshold);
    return velocityX <= _cancelFlickVelocity &&
        progress >= _cancelFlickMinimumProgress;
  }

  void _onMicPointerUp(PointerUpEvent event) {
    _isMicPointerDown = false;
    final isFlick = _isCancelFlick();
    _recordStartGlobalX = null;
    _dragVelocityTracker = null;
    if ((_isCancelArmed || isFlick) && _isRecording) {
      unawaited(_cancelRecording());
    } else if (_micAccess == _MicAccess.granted || _isRecording) {
      _onRecordEnd();
    } else {
      unawaited(_requestMicAccess());
    }
  }

  void _onMicPointerCancel(PointerCancelEvent event) {
    _isMicPointerDown = false;
    _recordStartGlobalX = null;
    _dragVelocityTracker = null;
    if (_isCancelArmed && _isRecording) {
      unawaited(_cancelRecording());
    } else {
      _onRecordEnd();
    }
  }

  void _applyRecordDragDelta(double deltaX) {
    if (!_isRecording || _isStartingRecording || !mounted) return;

    final progress = holdCancelProgress(deltaX, _recordCancelDragThreshold);

    // A single detent tick at the halfway point tells the user the gesture is
    // registering before it commits; it re-arms once they back off.
    if (!_hasCancelDetent && progress >= 0.5) {
      _hasCancelDetent = true;
      HapticFeedback.selectionClick();
    } else if (_hasCancelDetent && progress < 0.3) {
      _hasCancelDetent = false;
    }

    // Reaching the zone only arms the discard; releasing commits it, and
    // sliding back out disarms so a change of heart keeps the recording.
    final isArmed =
        _isCancelArmed ? progress >= _cancelDisarmProgress : progress >= 1;
    if (isArmed != _isCancelArmed) {
      // The decisive nudge lands on entering the zone; release then discards
      // silently, since the user already felt the commitment point.
      isArmed ? HapticFeedback.heavyImpact() : HapticFeedback.selectionClick();
      // Lets the mic ease back to the finger instead of jumping off the bin.
      if (!isArmed) {
        _snapCatchUpUntil = DateTime.now().add(_cancelSnapDuration);
      }
    }

    final visualDeltaX = isArmed
        ? -(_recordCancelDragThreshold + _cancelSnapOvershoot)
        : holdDragVisualOffset(deltaX, _recordCancelDragThreshold);
    if (visualDeltaX == _recordDragDeltaX && isArmed == _isCancelArmed) return;
    setState(() {
      _recordDragDeltaX = visualDeltaX;
      _isCancelArmed = isArmed;
    });
  }

  /// Runs on release inside the cancel zone: stops and deletes the recording
  /// without sending it.
  Future<void> _cancelRecording() async {
    if (!_isRecording || _isStartingRecording) return;
    // A flick discards without ever entering the zone, so it still needs its
    // one confirming nudge.
    if (!_isCancelArmed) HapticFeedback.heavyImpact();
    _isCancelArmed = false;
    _recordStartGlobalX = null;
    _recordingStartTime = null;
    _isDiscardingRecording = true;
    _recordingAmplitudeTimer?.cancel();
    _micScaleController.reverse();
    _cancelFeedbackTimer?.cancel();
    setState(() {
      _isRecording = false;
      _isRecordCancelled = true;
      _isCancelFeedbackVisible = true;
      _recordDragDeltaX = 0;
    });
    _cancelFeedbackTimer = Timer(_cancelFeedbackDuration, () {
      if (mounted) setState(() => _isCancelFeedbackVisible = false);
    });

    try {
      final path = await _recorder.stop();
      if (path != null) {
        final file = File(path);
        if (await file.exists()) await file.delete();
      }
    } catch (_) {
    } finally {
      _isDiscardingRecording = false;
    }
  }

  Future<void> _onRecordStart() async {
    if (_isProcessing ||
        _isRecording ||
        _isStartingRecording ||
        _isDiscardingRecording) {
      return;
    }

    _isStartingRecording = true;
    _cancelFeedbackTimer?.cancel();
    _recordingLevels.clear();

    setState(() {
      _isRecording = true;
      _isRecordCancelled = false;
      _isCancelFeedbackVisible = false;
      _hasCancelDetent = false;
      _isCancelArmed = false;
      _recordDragDeltaX = 0;
      _recordingStartTime = DateTime.now();
      final currentInset = MediaQuery.of(context).viewInsets.bottom;
      _keyboardInsetOnRecordStart =
          currentInset > 0 ? currentInset : _keyboardInsetOnRecordStart;
    });
    _micScaleController.forward();

    try {
      final tempDir = await getTemporaryDirectory();
      final filePath =
          '${tempDir.path}/moneko_voice_${DateTime.now().millisecondsSinceEpoch}.m4a';

      await _recorder.start(
        const RecordConfig(encoder: AudioEncoder.aacLc),
        path: filePath,
      );
      // The "you're live" nudge lands once the mic is actually capturing, so
      // the first words after feeling it are never clipped.
      if (_isMicPointerDown) HapticFeedback.heavyImpact();
      _startRecordingAmplitudeProbe();
    } catch (error) {
      _isStartingRecording = false;
      _recordingStartTime = null;
      _micScaleController.reverse();
      if (mounted) setState(() => _isRecording = false);
      if (widget.parentContext.mounted) {
        AppToast.error(
          widget.parentContext,
          widget.parentContext.l10n.unableToStartRecording(
            ErrorHandler.getUserFriendlyMessage(
              error,
              context: BackendErrorContext.recording,
            ),
          ),
        );
      }
      return;
    }
    _isStartingRecording = false;
    // The finger lifted while the recorder was starting; finish now so the
    // too-short path runs instead of leaving a recording with nobody holding.
    if (!_isMicPointerDown && mounted) _onRecordEnd();
  }

  void _startRecordingAmplitudeProbe() {
    _recordingPeakDb = _silentRecordingPeakDb;
    _recordingAmplitudeTimer?.cancel();
    _recordingAmplitudeTimer =
        Timer.periodic(const Duration(milliseconds: 100), (_) {
      unawaited(_captureRecordingAmplitude());
    });
  }

  Future<void> _captureRecordingAmplitude() async {
    try {
      final amp = await _recorder.getAmplitude();
      final peak = max(amp.current, amp.max);
      if (peak > _recordingPeakDb) {
        _recordingPeakDb = peak;
      }
      if (_isRecording && mounted) _recordingLevels.addDecibels(amp.current);
    } catch (_) {}
  }

  void _onRecordEnd() async {
    if (_isProcessing || _isStartingRecording) return;

    _micScaleController.reverse();
    final startedAt = _recordingStartTime;
    if (startedAt == null) {
      return;
    }
    _recordingStartTime = null;

    final duration = DateTime.now().difference(startedAt);

    final isTooShort = duration.inMilliseconds < _minimumAudioRecordingMs;
    if (isTooShort) {
      HapticFeedback.mediumImpact();
    } else {
      HapticFeedback.lightImpact();
    }
    setState(() {
      _isRecording = false;
      _isCancelArmed = false;
      _recordDragDeltaX = 0;
    });

    await _captureRecordingAmplitude();
    _recordingAmplitudeTimer?.cancel();
    final path = await _recorder.stop();
    if (isTooShort) {
      // A quick tap is usually a user discovering the mic, so teach the
      // gesture instead of reporting an error.
      if (widget.parentContext.mounted) {
        AppToast.info(
          widget.parentContext,
          widget.parentContext.l10n.holdToRecordReleaseToSend,
        );
      }
      if (path != null) {
        final file = File(path);
        try {
          if (await file.exists()) {
            await file.delete();
          }
        } catch (_) {}
      }
      return;
    }

    if (path == null) {
      if (widget.parentContext.mounted) {
        AppToast.error(
            widget.parentContext, widget.parentContext.l10n.recordingFailed);
      }
      return;
    }

    final hasVoiceInput = _recordingPeakDb > _minimumVoicePeakDb;
    if (!hasVoiceInput) {
      if (widget.parentContext.mounted) {
        AppToast.error(
            widget.parentContext, widget.parentContext.l10n.recordingIsEmpty);
      }
      final file = File(path);
      try {
        if (await file.exists()) {
          await file.delete();
        }
      } catch (_) {}
      return;
    }

    final file = File(path);
    if (!await file.exists()) {
      if (widget.parentContext.mounted) {
        AppToast.error(widget.parentContext,
            widget.parentContext.l10n.recordingFileMissing);
      }
      return;
    }

    final bytes = await file.readAsBytes();

    if (bytes.isEmpty) {
      if (widget.parentContext.mounted) {
        AppToast.error(
            widget.parentContext, widget.parentContext.l10n.recordingIsEmpty);
      }
      return;
    }

    if (widget.onSubmitAudio != null) {
      final households = ref
              .read(userHouseholdsProvider(ref.read(authProvider).uid))
              .valueOrNull ??
          const <Household>[];
      final target = _targetFromSelection(households, _currentWallets());

      // Keep one continuous loading story: input closes, then the persistent
      // Home AI progress banner takes over.
      if (!mounted) return;
      setState(() => _isProcessing = true);
      Navigator.of(context).pop();
      await widget.onSubmitAudio!(bytes, 'audio/aac', target);
    }
  }

  @override
  Widget build(BuildContext context) {
    final scheme = widget.colorScheme;
    final isMicMuted = _micAccess == _MicAccess.denied;
    final reduceMotion = MediaQuery.of(context).disableAnimations;
    final isRecordIndicatorVisible = _isRecording || _isCancelFeedbackVisible;
    final cancelProgress =
        holdCancelProgress(_recordDragDeltaX, _recordCancelDragThreshold);
    final snapCatchUpUntil = _snapCatchUpUntil;
    final isSnapAnimating = _isCancelArmed ||
        (snapCatchUpUntil != null && DateTime.now().isBefore(snapCatchUpUntil));
    final isLargeText = MonekoTextScale.isAtLeast(context, 1.5);
    final userId = ref.watch(authProvider).uid;
    if (userId.isNotEmpty) {
      ref.watch(userProfileProvider(userId));
    }
    final householdsAsync = userId.isEmpty
        ? const AsyncValue<List<Household>>.data([])
        : ref.watch(userHouseholdsProvider(userId));
    final households = householdsAsync.valueOrNull ?? const <Household>[];
    if (householdsAsync.hasValue) {
      _syncSpaceSelectionWithHeader(households);
    }
    final homeFilter = ref.watch(homeFilterProvider);
    final targetHouseholdId = _selectedAccountType == ActiveWalletType.personal
        ? null
        : _selectedHouseholdId;
    final walletsAsync = ref.watch(walletsByHouseholdIdProvider(
      targetHouseholdId,
    ));
    final wallets = filterAiInputTargetWallets(
      walletsAsync.valueOrNull ?? const <WalletEntity>[],
      homeFilter,
    );
    _syncWalletSelection(wallets);
    final rawBottomInset = MediaQuery.of(context).viewInsets.bottom;
    final safeBottomInset = MediaQuery.of(context).viewPadding.bottom;
    final minimumBottomPadding = max(20.0, safeBottomInset + 12);
    final effectiveBottomInset = _isRecording
        ? (_keyboardInsetOnRecordStart ?? rawBottomInset)
        : rawBottomInset;

    final String dynamicTitle = context.l10n.addEntry;
    final String placeholder = context.l10n.enterExpenseDetails;

    return Container(
      decoration: BoxDecoration(
        color: scheme.sheetBackground,
        borderRadius: const BorderRadius.vertical(top: Radius.circular(24)),
        boxShadow: [
          BoxShadow(
            color: scheme.shadow.withValues(alpha: 0.12),
            blurRadius: 20,
            offset: const Offset(0, -6),
          ),
        ],
      ),
      child: Padding(
        padding: EdgeInsets.only(
          left: 20,
          right: 20,
          top: 10,
          bottom: effectiveBottomInset > 0
              ? effectiveBottomInset
              : minimumBottomPadding,
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            // Modal Sheet Drag Handle
            const ModalSheetHandle(),

            // Header row
            Row(
              children: [
                Expanded(
                  child: Text(
                    dynamicTitle,
                    style: TextStyle(
                      fontSize: 20,
                      fontWeight: FontWeight.w600,
                      color: scheme.onSurface,
                    ),
                  ),
                ),
                IconButton(
                  icon: Icon(Icons.close, color: scheme.onSurfaceVariant),
                  onPressed: () => Navigator.pop(context),
                ),
              ],
            ),

            const SizedBox(height: 8),

            // Guidance text
            Text(
              context.l10n.describeYourExpense,
              style: TextStyle(
                fontSize: 13,
                color: scheme.onSurfaceVariant.withValues(alpha: 0.8),
                letterSpacing: -0.1,
              ),
            ),

            const SizedBox(height: 16),

            _buildTargetSelector(
              scheme: scheme,
              households: households,
              walletsAsync: walletsAsync,
              wallets: wallets,
            ),

            const SizedBox(height: 16),

            // Content Area (Stack to maintain TextField focus/keyboard stability)
            Container(
              height: 140,
              decoration: BoxDecoration(
                color: scheme.sheetElementBackground.withValues(alpha: 0.5),
                borderRadius: BorderRadius.circular(16),
                border: Border.all(
                  color: scheme.outlineVariant.withValues(alpha: 0.3),
                  width: 0.5,
                ),
              ),
              child: Stack(
                children: [
                  // TextField always in tree to prevent keyboard dismissal
                  TextField(
                    key: const ValueKey('textField'),
                    controller: _textController,
                    focusNode: _textFocusNode,
                    autofocus: true,
                    maxLines: null,
                    expands: true,
                    textAlignVertical: TextAlignVertical.top,
                    style: TextStyle(
                      fontSize: 16,
                      fontWeight: FontWeight.w400,
                      color: scheme.onSurface,
                      letterSpacing: -0.2,
                    ),
                    decoration: InputDecoration(
                      hintText: placeholder,
                      hintStyle: TextStyle(
                        color: scheme.onSurfaceVariant.withValues(alpha: 0.4),
                      ),
                      contentPadding: const EdgeInsets.all(16),
                      border: InputBorder.none,
                      enabledBorder: InputBorder.none,
                      focusedBorder: InputBorder.none,
                    ),
                  ),

                  // Visualizer Overlay
                  if (_isRecording)
                    Positioned.fill(
                      child: Container(
                        decoration: BoxDecoration(
                          color: scheme.sheetElementBackground,
                          borderRadius: BorderRadius.circular(16),
                        ),
                        child: _RecordingVisualizer(
                          colorScheme: scheme,
                          recorder: _recorder,
                        ),
                      ),
                    ),
                ],
              ),
            ),

            const SizedBox(height: 16),

            // Action Row: the mic stays on the physical right so
            // slide-to-cancel always travels leftward, matching Home's FAB.
            Row(
              textDirection: TextDirection.ltr,
              children: [
                Expanded(
                  child: LayoutBuilder(
                    builder: (context, constraints) {
                      final button = PrimaryAdaptiveButton(
                        onPressed: _isProcessing ? null : _processExpense,
                        child: _isProcessing
                            ? SizedBox(
                                width: 20,
                                height: 20,
                                child: CircularProgressIndicator(
                                  strokeWidth: 2,
                                  valueColor: AlwaysStoppedAnimation<Color>(
                                      scheme.onPrimary),
                                ),
                              )
                            : Text(
                                dynamicTitle,
                                style: const TextStyle(
                                  fontWeight: FontWeight.w600,
                                  fontSize: 16,
                                  letterSpacing: -0.2,
                                ),
                              ),
                      );
                      final sizedButton = isLargeText
                          ? ConstrainedBox(
                              constraints: const BoxConstraints(minHeight: 50),
                              child: button,
                            )
                          : SizedBox(height: 50, child: button);
                      return Stack(
                        alignment: Alignment.centerRight,
                        clipBehavior: Clip.none,
                        children: [
                          IgnorePointer(
                            ignoring: isRecordIndicatorVisible,
                            child: AnimatedOpacity(
                              duration: reduceMotion
                                  ? Duration.zero
                                  : const Duration(milliseconds: 180),
                              curve: Curves.easeOut,
                              opacity: isRecordIndicatorVisible ? 0 : 1,
                              child: sizedButton,
                            ),
                          ),
                          HoldRecordingIndicator(
                            isVisible: isRecordIndicatorVisible,
                            isRecording: _isRecording,
                            isCancelled: _isRecordCancelled,
                            cancelProgress: cancelProgress,
                            isCancelArmed: _isCancelArmed,
                            levels: _recordingLevels,
                            startedAt: _recordingStartTime,
                            width: constraints.maxWidth,
                          ),
                        ],
                      );
                    },
                  ),
                ),
                const SizedBox(width: 12),
                // Claims the pointer on contact so the sheet's own drag can
                // never steal a slide-to-cancel gesture.
                RawGestureDetector(
                  gestures: {
                    EagerGestureRecognizer:
                        GestureRecognizerFactoryWithHandlers<
                            EagerGestureRecognizer>(
                      EagerGestureRecognizer.new,
                      (_) {},
                    ),
                  },
                  child: Listener(
                    onPointerDown: _onMicPointerDown,
                    onPointerMove: _onMicPointerMove,
                    onPointerUp: _onMicPointerUp,
                    onPointerCancel: _onMicPointerCancel,
                    // Tracks the finger 1:1 toward cancel, snaps magnetically
                    // into the bin while armed, then springs home on release.
                    child: TweenAnimationBuilder<double>(
                      tween: Tween<double>(end: _recordDragDeltaX),
                      duration: reduceMotion
                          ? Duration.zero
                          : !_isRecording
                              ? const Duration(milliseconds: 280)
                              : isSnapAnimating
                                  ? _cancelSnapDuration
                                  : Duration.zero,
                      curve: _isRecording
                          ? Curves.easeOutCubic
                          : Curves.easeOutBack,
                      builder: (context, dx, child) => Transform.translate(
                        offset: Offset(dx, 0),
                        child: child,
                      ),
                      child: Stack(
                        alignment: Alignment.center,
                        clipBehavior: Clip.none,
                        children: [
                          HoldRecordingVoiceHalo(
                            levels: _recordingLevels,
                            isActive: _isRecording,
                            cancelProgress: cancelProgress,
                            diameter: 50,
                          ),
                          AnimatedScale(
                            duration: reduceMotion
                                ? Duration.zero
                                : _cancelSnapDuration,
                            curve: Curves.easeOutBack,
                            scale: _isCancelArmed ? 0.86 : 1,
                            child: _buildMicButton(scheme, isMicMuted),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              ],
            ),

            const SizedBox(height: 8),
          ],
        ),
      ),
    );
  }

  Widget _buildMicButton(ColorScheme scheme, bool isMicMuted) {
    return ScaleTransition(
      scale: _micScaleAnimation,
      child: Container(
        width: 50,
        height: 50,
        decoration: BoxDecoration(
          color: _isRecording
              ? scheme.error
              : scheme.sheetElementBackground.withValues(alpha: 0.8),
          shape: BoxShape.circle,
          border: Border.all(
            color: _isRecording
                ? scheme.error
                : scheme.outlineVariant.withValues(alpha: 0.5),
            width: 0.5,
          ),
          boxShadow: [
            if (_isRecording)
              BoxShadow(
                color: scheme.error.withValues(alpha: 0.4),
                blurRadius: 12,
                spreadRadius: 2,
              )
          ],
        ),
        child: AnimatedSwitcher(
          duration: const Duration(milliseconds: 200),
          transitionBuilder: (child, animation) => ScaleTransition(
            scale: animation,
            child: FadeTransition(
              opacity: animation,
              child: child,
            ),
          ),
          child: Icon(
            _isRecording
                ? _isCancelArmed
                    ? Icons.delete_rounded
                    : Icons.stop_rounded
                : isMicMuted
                    ? Icons.mic_off_rounded
                    : Icons.mic_rounded,
            key: ValueKey<String>(
              _isRecording
                  ? _isCancelArmed
                      ? 'delete'
                      : 'stop'
                  : isMicMuted
                      ? 'muted'
                      : 'mic',
            ),
            color: _isRecording
                ? scheme.onError
                : isMicMuted
                    ? scheme.onSurfaceVariant
                    : scheme.primary,
            size: 26,
            semanticLabel: isMicMuted ? context.l10n.microphoneOffTitle : null,
          ),
        ),
      ),
    );
  }
}

class _RecordingVisualizer extends StatefulWidget {
  final ColorScheme colorScheme;
  final AudioRecorder recorder;

  const _RecordingVisualizer({
    required this.colorScheme,
    required this.recorder,
  });

  @override
  State<_RecordingVisualizer> createState() => _RecordingVisualizerState();
}

class _TargetPickerPill extends StatelessWidget {
  const _TargetPickerPill({
    required this.value,
    required this.icon,
    this.onTap,
    this.isPlaceholder = false,
    this.isEnabled = true,
  });

  final String value;
  final VoidCallback? onTap;
  final IconData icon;
  final bool isPlaceholder;
  final bool isEnabled;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Material(
      color: Colors.transparent,
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(20),
        child: Container(
          height: 32,
          padding: const EdgeInsets.symmetric(horizontal: 10),
          decoration: BoxDecoration(
            color: scheme.sheetElementBackground.withValues(alpha: 0.5),
            borderRadius: BorderRadius.circular(20),
            border: Border.all(
              color: scheme.outlineVariant.withValues(alpha: 0.5),
              width: 0.5,
            ),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(
                icon,
                size: 14,
                color: scheme.onSurfaceVariant
                    .withValues(alpha: isEnabled ? 0.8 : 0.4),
              ),
              const SizedBox(width: 6),
              Flexible(
                child: Text(
                  value,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 12,
                    fontWeight: FontWeight.w600,
                    color: isPlaceholder || !isEnabled
                        ? scheme.onSurfaceVariant.withValues(alpha: 0.5)
                        : scheme.onSurface,
                  ),
                ),
              ),
              if (isEnabled) ...[
                const SizedBox(width: 2),
                Icon(
                  Icons.keyboard_arrow_down_rounded,
                  size: 14,
                  color: scheme.onSurfaceVariant.withValues(alpha: 0.5),
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}

class _RecordingVisualizerState extends State<_RecordingVisualizer> {
  Timer? _timer;
  // Initialize with small values for a "ready" state
  final List<double> _history = List.filled(15, 0.0);
  double _phase = 0;

  @override
  void initState() {
    super.initState();
    // Update frequency: 50ms for smoother animation (20fps)
    _timer = Timer.periodic(const Duration(milliseconds: 50), (_) {
      _updateAmplitude();
    });
  }

  Future<void> _updateAmplitude() async {
    try {
      final amp = await widget.recorder.getAmplitude();
      final currentDb = amp.current;

      // Normalize dBFS (-160 to 0)
      // Lower noise floor to -60dB to catch quieter input
      double normalized;

      // Map a practical voice range (around -60dB..-20dB) into 0..1
      const double minDb = -60.0;
      const double maxDb = -20.0;
      final double clampedDb = currentDb.clamp(minDb, maxDb);
      normalized = (clampedDb - minDb) / (maxDb - minDb);

      if (normalized < 0) normalized = 0;
      if (normalized > 1.0) normalized = 1.0;

      if (mounted) {
        setState(() {
          _phase += 0.7;
          for (var i = 0; i < _history.length; i++) {
            final angle = ((_phase + i) / _history.length) * 2 * pi;
            final wave = sin(angle).abs(); // 0..1

            // Silence → almost flat, loud voice → tall moving wave
            final double value = 0.005 + (normalized * wave);
            _history[i] = value.clamp(0.005, 1.0);
          }
        });
      }
    } catch (e) {
      // Ignore errors when recorder is not ready or disposed
    }
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Container(
      width: double.infinity,
      decoration: BoxDecoration(
        color: widget.colorScheme.sheetElementBackground,
        borderRadius: BorderRadius.circular(16),
      ),
      child: Center(
        child: Row(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.center,
          children: List.generate(_history.length, (index) {
            // Visualize history from left to right
            return AnimatedContainer(
              duration: const Duration(milliseconds: 100),
              curve: Curves.easeOutQuad,
              margin: const EdgeInsets.symmetric(horizontal: 4),
              width: 4,
              // Further lower baseline when silent, still within visual bounds
              height: 12 + (_history[index] * 80),
              decoration: BoxDecoration(
                color: widget.colorScheme.primary
                    .withValues(alpha: 0.8 + (_history[index] * 0.2)),
                borderRadius: BorderRadius.circular(4),
              ),
            );
          }),
        ),
      ),
    );
  }
}
