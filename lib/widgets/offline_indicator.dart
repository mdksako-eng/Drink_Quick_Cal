// widgets/offline_indicator.dart
// COMPLETE FIXED VERSION WITH RESPONSIVE DESIGN & INTERNET QUALITY DETECTION

import 'dart:async';
import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import 'package:connectivity_plus/connectivity_plus.dart';
import 'package:drinks_calculator_fixed/providers/auth_provider.dart';
import 'package:drinks_calculator_fixed/providers/drink_provider.dart';
import 'package:drinks_calculator_fixed/providers/order_provider.dart';
import 'package:drinks_calculator_fixed/providers/inventory_provider.dart';
import '../utils/connection_status.dart';
import '../utils/i18n.dart';
import 'package:http/http.dart' as http;
import '../config/api_config.dart';
import '../theme/app_theme.dart';

class OfflineIndicator extends StatefulWidget {
  final Widget child;
  final bool showForAllUsers; // ✅ Option to show for all users

  const OfflineIndicator({
    super.key,
    required this.child,
    this.showForAllUsers = false,
  });

  @override
  State<OfflineIndicator> createState() => _OfflineIndicatorState();
}

class _OfflineIndicatorState extends State<OfflineIndicator>
    with SingleTickerProviderStateMixin {
  // ========== CONNECTIVITY STATE ==========
  // ONE value instead of two booleans. "Mobile data on, no internet" had nowhere to live in
  // the old pair (`_isOffline`, `_isSlowConnection`) — which is precisely why the banner
  // stayed quiet in that case. See utils/connection_status.dart.
  ConnectionStatus _status = ConnectionStatus.unknown;
  bool _isChecking = true;

  /// The server cannot be reached: no interface at all, OR an interface with no internet.
  bool get _isOffline => ConnectionStatusRules.blocksServerActions(_status);

  bool get _isSlowConnection => _status == ConnectionStatus.slow;

  // ========== ANIMATION ==========
  late AnimationController _slideController;
  late Animation<Offset> _slideAnimation;

  // ========== TIMERS ==========
  Timer? _qualityCheckTimer;
  Timer? _hideTimer;

  /// True when an ancestor already owns the banner (the global indicator is mounted in
  /// `MaterialApp.builder`, above the Navigator, so every pushed screen is its
  /// descendant). A nested instance renders its child and monitors NOTHING — otherwise
  /// each screen would run its own health probe every ten seconds and paint a second
  /// banner on top of the first.
  bool _nested = false;

  @override
  void initState() {
    super.initState();

    // ✅ Initialize animation
    _slideController = AnimationController(
      duration: const Duration(milliseconds: 400),
      vsync: this,
    );
    _slideAnimation = Tween<Offset>(
      begin: const Offset(0, -1),
      end: Offset.zero,
    ).animate(CurvedAnimation(
      parent: _slideController,
      curve: Curves.easeOut,
    ));

    _checkConnectivity();

    // ✅ Listen to connectivity changes
    Connectivity().onConnectivityChanged.listen((result) {
      final interfaceUp = result != ConnectivityResult.none;

      if (_nested) return; // an ancestor owns the banner

      // 🔌 An interface going DOWN is immediate: there is nothing to ask.
      if (!interfaceUp) {
        if (_status == ConnectionStatus.noInterface) return;
        setState(() {
          _status = ConnectionStatus.noInterface;
          _isChecking = false;
        });
        _showWarningToast(ConnectionStatus.noInterface);
        _slideController.forward();
        return;
      }

      // An interface coming UP is only a HINT. "Mobile data is on" arrives here as a
      // non-none result even when nothing reaches the internet (no credit, dead mast,
      // Wi-Fi with no uplink) — the old code flipped straight to online on this event,
      // hid the banner and announced "Back online!" on a phone with no internet at all.
      // Now it earns a probe, and only the probe may say we are online.
      _checkConnectionQuality(announceRecovery: true);
    });

    // ✅ Check connection quality periodically
    _qualityCheckTimer = Timer.periodic(const Duration(seconds: 10), (timer) {
      if (_nested) return; // an ancestor owns the banner and the probe
      _checkConnectionQuality();
    });
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    // Only now can we see the ancestors: one banner per tree.
    _nested = context.findAncestorStateOfType<_OfflineIndicatorState>() != null;
  }

  @override
  void dispose() {
    _slideController.dispose();
    _qualityCheckTimer?.cancel();
    _hideTimer?.cancel();
    super.dispose();
  }

  // ============================================================
  // 🔍 CONNECTIVITY CHECKS
  // ============================================================

  Future<void> _checkConnectivity() async {
    var interfaceUp = true; // an unreadable interface is unknown — the probe decides
    try {
      final result = await Connectivity().checkConnectivity();
      interfaceUp = result != ConnectivityResult.none;
    } catch (e) {
      // No plugin on this platform (desktop/web) or a refused call. That is UNKNOWN, not
      // "online": the health probe below still decides. What must not happen is leaving
      // `_isChecking` true — the banner renders only once that flag is false, so a throw
      // here hid it for the whole session.
      debugPrint('⚠️ Connectivity check failed: $e');
    }

    if (!mounted) return;

    if (!interfaceUp) {
      setState(() {
        _status = ConnectionStatus.noInterface;
        _isChecking = false; // on EVERY path, so the banner can never be stuck "checking"
      });
      _slideController.forward();
      return;
    }

    // An interface (or an unreadable one) is only a hint: ask the server and let the
    // answer decide. This is what catches "mobile data on, internet absent".
    await _checkConnectionQuality();
  }

  /// Is the backend actually reachable, and how fast?
  ///
  /// The everyday failure at a till is a phone that is "connected" to a Wi-Fi network that
  /// has no internet. This method used to lose that case twice over: a non-200 answer
  /// returned early leaving `_isChecking` true for good, and a timeout or socket error was
  /// swallowed by the catch — so the banner never appeared exactly when it was needed. A
  /// failed probe IS the offline signal now, and every exit clears the checking flag.
  Future<void> _checkConnectionQuality({bool announceRecovery = false}) async {
    // An ancestor owns the banner and the probe; asking as well would double the traffic.
    if (_nested) return;

    bool? answered;
    int? latencyMs;

    try {
      // Measure real internet latency by pinging the backend.
      final stopwatch = Stopwatch()..start();
      final resp = await http
          .get(Uri.parse('${ApiConfig.baseUrl}/health'))
          .timeout(const Duration(seconds: 6));
      stopwatch.stop();
      latencyMs = stopwatch.elapsedMilliseconds;
      answered = resp.statusCode == 200; // answered, but not with health = unreachable
    } catch (_) {
      answered = false; // no answer at all
    }

    if (!mounted) return;

    final previous = _status;
    final next = ConnectionStatusRules.resolve(
      interfaceUp: true,
      answered: answered,
      latencyMs: latencyMs,
    );
    final blocking = ConnectionStatusRules.blocksServerActions(next);
    final slow = next == ConnectionStatus.slow;

    // Only rebuild when something actually changed. This runs every 10 s; an
    // unconditional setState() rebuilt the overlay while the user was simply
    // moving the mouse, which is exactly the kind of rebuild that trips
    // Flutter's mouse-tracker re-entrancy assertion on web/desktop.
    if (next != previous || _isChecking) {
      setState(() {
        _status = next;
        _isChecking = false;
      });
    }

    if (blocking || slow) {
      // On the TRANSITION only: this runs every ten seconds, and a toast every ten
      // seconds is noise a shop learns to ignore.
      if (!ConnectionStatusRules.blocksServerActions(previous) &&
          previous != ConnectionStatus.slow) {
        _showWarningToast(next);
      }
      _slideController.forward();
      return;
    }

    // Recovered. "Back online" only when we were genuinely blocked before: never on the
    // strength of an interface event, which is what used to fire on a dead connection.
    if (announceRecovery && ConnectionStatusRules.blocksServerActions(previous)) {
      _showOnlineToast();
    }
    _hideBannerAfterDelay();
  }

  // The old `_calculateQuality` scale is gone: ConnectionStatusRules.resolve() owns the
  // threshold now (one definition, unit tested), so a change of opinion happens in one
  // place instead of two.

  void _hideBannerAfterDelay() {
    _hideTimer?.cancel();
    _hideTimer = Timer(const Duration(seconds: 3), () {
      if (mounted && !_isOffline && !_isSlowConnection) {
        _slideController.reverse();
      }
    });
  }

  // ============================================================
  // 🎨 TOAST NOTIFICATIONS
  // ============================================================

  /// One warning toast for every "cannot reach the server" state, worded BY the state.
  ///
  /// This is the payoff of the split: "you are offline" and "your data is on but there is
  /// no internet" send the operator looking in two different places, so they must not
  /// share a sentence.
  void _showWarningToast(ConnectionStatus status) {
    final user = Provider.of<AuthProvider>(context, listen: false).currentUser;
    final isCompanyUser = _isCompanyUser(user);

    if (!isCompanyUser && !widget.showForAllUsers) return;

    final slow = status == ConnectionStatus.slow;
    final key = ConnectionStatusRules.bannerKey(status) ?? 'offlineBanner';
    final detail =
        ConnectionStatusRules.detailKey(status, companyTill: isCompanyUser);

    if (mounted && context.mounted) {
      ScaffoldMessenger.of(context).clearSnackBars();
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Row(
            children: [
              Icon(
                slow
                    ? Icons.signal_wifi_4_bar
                    : (status == ConnectionStatus.noInternet
                        ? Icons.signal_wifi_connected_no_internet_4
                        : Icons.wifi_off),
                color: Colors.white,
                size: 20,
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Text(
                  t(key)
                      .replaceAll('@detail', detail == null ? '' : t(detail)),
                ),
              ),
            ],
          ),
          backgroundColor: slow ? Colors.orange : Colors.red,
          duration: Duration(seconds: slow ? 4 : 5),
          behavior: SnackBarBehavior.floating,
          shape: RoundedRectangleBorder(
            borderRadius: AppRadius.mediumAll,
          ),
        ),
      );
    }
  }


  void _showOnlineToast() {
    final user = Provider.of<AuthProvider>(context, listen: false).currentUser;
    final isCompanyUser = _isCompanyUser(user);

    if (!isCompanyUser && !widget.showForAllUsers) return;

    if (mounted && context.mounted) {
      ScaffoldMessenger.of(context).clearSnackBars();
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Row(
            children: [
              const Icon(Icons.wifi, color: Colors.white, size: 20),
              const SizedBox(width: 12),
              Expanded(
                child: Text(
                  t('backOnline').replaceAll(
                    '@detail',
                    isCompanyUser ? t('backOnlineCompanyDetail') : '',
                  ),
                ),
              ),
            ],
          ),
          backgroundColor: Colors.green,
          duration: const Duration(seconds: 3),
          behavior: SnackBarBehavior.floating,
          shape: RoundedRectangleBorder(
            borderRadius: AppRadius.mediumAll,
          ),
        ),
      );
    }
  }

  // ============================================================
  // 🔍 HELPER METHODS
  // ============================================================

  bool _isCompanyUser(User? user) {
    if (user == null) return false;
    return user.role == 'Manager' ||
        user.role == 'Staff' ||
        user.role == 'Administrator';
  }

  bool _shouldShowBanner(User? user) {
    if (widget.showForAllUsers) return true;
    return _isCompanyUser(user);
  }

  // ============================================================
  // 🔄 REFRESH DATA
  // ============================================================

  Future<void> _refreshData() async {
    final authProvider = Provider.of<AuthProvider>(context, listen: false);
    final user = authProvider.currentUser;

    if (!_shouldShowBanner(user)) return;

    // ✅ Check if back online
    if (_isOffline) {
      if (mounted && context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(t('connectInternet')),
            backgroundColor: Colors.orange,
            duration: const Duration(seconds: 2),
          ),
        );
      }
      return;
    }

    final drinkProvider = Provider.of<DrinkProvider>(context, listen: false);
    final orderProvider = Provider.of<OrderProvider>(context, listen: false);
    final inventoryProvider =
        Provider.of<InventoryProvider>(context, listen: false);

    try {
      if (mounted && context.mounted) {
        ScaffoldMessenger.of(context).clearSnackBars();
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Row(
              children: [
                SizedBox(
                  width: 20,
                  height: 20,
                  child: CircularProgressIndicator(
                    strokeWidth: 2,
                    color: Colors.white,
                  ),
                ),
                const SizedBox(width: 12),
                Text(t('refreshingData')),
              ],
            ),
            backgroundColor: Colors.blue,
            duration: const Duration(seconds: 2),
            behavior: SnackBarBehavior.floating,
            shape: RoundedRectangleBorder(
              borderRadius: AppRadius.mediumAll,
            ),
          ),
        );
      }

      await drinkProvider.loadDrinksFromSupabase();
      await orderProvider.loadOrdersFromSupabase();
      await inventoryProvider.loadInventoryFromSupabase();

      if (mounted && context.mounted) {
        ScaffoldMessenger.of(context).clearSnackBars();
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Row(
              children: [
                const Icon(Icons.check_circle, color: Colors.white, size: 20),
                const SizedBox(width: 12),
                Text(t('dataRefreshed')),
              ],
            ),
            backgroundColor: Colors.green,
            duration: const Duration(seconds: 2),
            behavior: SnackBarBehavior.floating,
            shape: RoundedRectangleBorder(
              borderRadius: AppRadius.mediumAll,
            ),
          ),
        );
      }

      _slideController.reverse();
    } catch (e) {
      if (mounted && context.mounted) {
        ScaffoldMessenger.of(context).clearSnackBars();
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Row(
              children: [
                const Icon(Icons.error, color: Colors.white, size: 20),
                const SizedBox(width: 12),
                Expanded(
                  child: Text(t('refreshFailed') + ': $e'),
                ),
              ],
            ),
            backgroundColor: Colors.red,
            duration: const Duration(seconds: 3),
            behavior: SnackBarBehavior.floating,
            shape: RoundedRectangleBorder(
              borderRadius: AppRadius.mediumAll,
            ),
          ),
        );
      }
    }
  }

  // ============================================================
  // 🏗️ BUILD - RESPONSIVE
  // ============================================================

  @override
  Widget build(BuildContext context) {
    // A nested instance (see `_nested`) renders its child and nothing else.
    if (_nested) return widget.child;

    final authProvider = Provider.of<AuthProvider>(context);
    final user = authProvider.currentUser;
    final shouldShow = _shouldShowBanner(user);
    final screenWidth = MediaQuery.of(context).size.width;
    final isMobile = screenWidth < 600;

    // ✅ Only show offline indicator for company users (or if enabled for all)
    if (!shouldShow) {
      return widget.child;
    }

    // ✅ Show loading while checking
    if (_isChecking) {
      return widget.child;
    }

    // ✅ Only show the banner when OFFLINE or SLOW CONNECTION
    final bool showBanner = _isOffline || _isSlowConnection;

    return Stack(
      children: [
        widget.child,
        if (showBanner && shouldShow)
          Positioned(
            top: 0,
            left: 0,
            right: 0,
            child: SlideTransition(
              position: _slideAnimation,
              child: Material(
                elevation: 4,
                child: Container(
                  padding: EdgeInsets.symmetric(
                    vertical: isMobile ? 10 : 12,
                    horizontal: isMobile ? 12 : 20,
                  ),
                  decoration: BoxDecoration(
                    gradient: LinearGradient(
                      // Three states, three colours: no interface = red, data ON but no
                      // internet = deep orange, slow = amber. The wording differs too —
                      // see ConnectionStatusRules.bannerKey.
                      colors: _status == ConnectionStatus.noInternet
                          ? [Colors.deepOrange.shade700, Colors.deepOrange.shade900]
                          : _isOffline
                              ? [Colors.red.shade700, Colors.red.shade900]
                              : [Colors.orange.shade600, Colors.orange.shade800],
                      begin: Alignment.topLeft,
                      end: Alignment.bottomRight,
                    ),
                    boxShadow: [
                      BoxShadow(
                        color: Colors.black.withValues(alpha: AppAlpha.medium),
                        blurRadius: 8,
                        offset: const Offset(0, 2),
                      ),
                    ],
                  ),
                  child: SafeArea(
                    child: Row(
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                        // ✅ Icon
                        Container(
                          padding: const EdgeInsets.all(4),
                          decoration: BoxDecoration(
                            color: Colors.white.withValues(alpha: AppAlpha.medium),
                            shape: BoxShape.circle,
                          ),
                          child: Icon(
                            _status == ConnectionStatus.noInternet
                                ? Icons.signal_wifi_connected_no_internet_4
                                : _isOffline
                                    ? Icons.wifi_off
                                    : Icons.signal_wifi_4_bar,
                            color: Colors.white,
                            size: isMobile ? 18 : 20,
                          ),
                        ),
                        const SizedBox(width: 10),

                        // ✅ Message
                        Expanded(
                          child: Text(
                            t(ConnectionStatusRules.bannerKey(_status) ??
                                    'offlineBanner')
                                .replaceAll(
                              '@detail',
                              t(ConnectionStatusRules.detailKey(_status,
                                          companyTill: _isCompanyUser(user)) ??
                                      'offlineGeneralDetail'),
                            ),
                            style: TextStyle(
                              color: Colors.white,
                              fontSize: isMobile ? 12 : 14,
                              fontWeight: FontWeight.w500,
                            ),
                            overflow: TextOverflow.ellipsis,
                            maxLines: 2,
                          ),
                        ),

                        // ✅ Retry Button
                        GestureDetector(
                          onTap: _refreshData,
                          child: Container(
                            padding: EdgeInsets.symmetric(
                              horizontal: isMobile ? 10 : 14,
                              vertical: isMobile ? 6 : 8,
                            ),
                            decoration: BoxDecoration(
                              color: Colors.white.withValues(alpha: AppAlpha.medium),
                              borderRadius: AppRadius.xlargeAll,
                              border: Border.all(
                                color: Colors.white.withValues(alpha: AppAlpha.strong),
                                width: 1,
                              ),
                            ),
                            child: Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                Icon(
                                  Icons.refresh,
                                  color: Colors.white,
                                  size: isMobile ? 14 : 16,
                                ),
                                if (!isMobile) ...[
                                  const SizedBox(width: 4),
                                  Text(
                                    t('retry'),
                                    style: TextStyle(
                                      color: Colors.white,
                                      fontSize: 12,
                                      fontWeight: FontWeight.w600,
                                    ),
                                  ),
                                ],
                              ],
                            ),
                          ),
                        ),

                        // ✅ Close Button (only for slow connection)
                        if (_isSlowConnection && !_isOffline)
                          IconButton(
                            icon: Icon(
                              Icons.close,
                              color: Colors.white,
                              size: isMobile ? 18 : 20,
                            ),
                            padding: EdgeInsets.zero,
                            constraints: const BoxConstraints(),
                            onPressed: () {
                              _slideController.reverse();
                              _hideTimer?.cancel();
                            },
                            tooltip: t('dismiss'),
                          ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
          ),
      ],
    );
  }
}