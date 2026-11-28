// utils/connection_status.dart
// "Mobile data is on" is NOT "the internet works".
//
// THE CASE THIS EXISTS FOR. A shop's phone shows the data icon (or full Wi-Fi bars) while
// nothing can actually reach the outside world: no credit left on the SIM, a mast that is up
// but dead, a Wi-Fi router with no uplink, a captive portal. `connectivity_plus` reports the
// INTERFACE, and it happily answers "mobile" in every one of those cases — so an app that
// trusts it tells the operator they are online and then fails every single request. Worse,
// the transition said "back online" on a phone with no internet at all.
//
// THE RULE: an interface that is up only earns a PROBE. The probe's answer decides.
//
// Pure Dart on purpose (no Flutter import), so the distinction is unit tested rather than
// trusted — see test/connection_status_test.dart.
enum ConnectionStatus {
  /// Nothing confirmed yet: the first probe is still in flight.
  unknown,

  /// The device reports no network interface at all (airplane mode, no SIM, no Wi-Fi).
  noInterface,

  /// An interface is UP but nothing answered: mobile data on, internet absent.
  noInternet,

  /// Reachable, but slower than a shop can comfortably work with.
  slow,

  /// Reachable and fast enough.
  online,
}

class ConnectionStatusRules {
  ConnectionStatusRules._();

  /// Answered latency at or above this counts as [ConnectionStatus.slow].
  static const int slowThresholdMs = 1000;

  /// Decides the status from two independent facts.
  ///
  /// [interfaceUp] comes from the OS (cheap, but only a hint). [answered] is the result of a
  /// real request — null when none has completed yet, true when the server replied, false
  /// when it did not. A missing probe is NEVER treated as success: an unknown connection is
  /// not an online one.
  static ConnectionStatus resolve({
    required bool interfaceUp,
    required bool? answered,
    int? latencyMs,
    int slowMs = slowThresholdMs,
  }) {
    if (!interfaceUp) return ConnectionStatus.noInterface;
    if (answered == null) return ConnectionStatus.unknown;
    if (!answered) return ConnectionStatus.noInternet;
    if (latencyMs != null && latencyMs >= slowMs) return ConnectionStatus.slow;
    return ConnectionStatus.online;
  }

  /// True when the server cannot be reached right now — the states that must stop
  /// electronic money, block a server-only action, or explain a failed request.
  static bool blocksServerActions(ConnectionStatus status) =>
      status == ConnectionStatus.noInterface ||
      status == ConnectionStatus.noInternet;

  /// The sentence for the banner, or null when there is nothing to warn about.
  ///
  /// [noInterface] and [noInternet] are deliberately DIFFERENT sentences: one means "turn
  /// your data on", the other means "your data is already on — the internet is the
  /// problem". Telling a shop the wrong one sends them looking in the wrong place.
  static String? bannerKey(ConnectionStatus status) {
    switch (status) {
      case ConnectionStatus.noInterface:
        return 'offlineBanner';
      case ConnectionStatus.noInternet:
        return 'noInternetBanner';
      case ConnectionStatus.slow:
        return 'slowConnection';
      case ConnectionStatus.unknown:
      case ConnectionStatus.online:
        return null;
    }
  }

  /// The "what happens to my sales" half of the banner, or null when not applicable.
  static String? detailKey(ConnectionStatus status, {required bool companyTill}) {
    switch (status) {
      case ConnectionStatus.noInternet:
        return companyTill ? 'noInternetCompanyDetail' : 'offlineGeneralDetail';
      case ConnectionStatus.noInterface:
        return companyTill ? 'offlineCompanyDetail' : 'offlineGeneralDetail';
      case ConnectionStatus.slow:
      case ConnectionStatus.unknown:
      case ConnectionStatus.online:
        return null;
    }
  }
}
