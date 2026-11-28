// test/connection_status_test.dart
// The rule behind "mobile data is on, but there is no internet".
//
// Every case below is a phone a shop actually holds: airplane mode, data on with no credit,
// a Wi-Fi router with no uplink, a healthy connection, and the moment before the first
// probe answers. The last one matters most — an unknown connection must never be reported
// as online, because that is exactly the lie that makes the banner disappear.
import 'package:flutter_test/flutter_test.dart';

import 'package:drinks_calculator_fixed/utils/connection_status.dart';

void main() {
  group('resolve', () {
    test('no interface is noInterface, whatever the probe said', () {
      expect(
        ConnectionStatusRules.resolve(interfaceUp: false, answered: true),
        ConnectionStatus.noInterface,
      );
      expect(
        ConnectionStatusRules.resolve(interfaceUp: false, answered: null),
        ConnectionStatus.noInterface,
      );
    });

    test('data ON and nothing answered is noInternet — the case this exists for', () {
      expect(
        ConnectionStatusRules.resolve(interfaceUp: true, answered: false),
        ConnectionStatus.noInternet,
      );
    });

    test('an unanswered probe is unknown, never online', () {
      expect(
        ConnectionStatusRules.resolve(interfaceUp: true, answered: null),
        ConnectionStatus.unknown,
      );
    });

    test('an answered probe is online when it was quick', () {
      expect(
        ConnectionStatusRules.resolve(
            interfaceUp: true, answered: true, latencyMs: 180),
        ConnectionStatus.online,
      );
    });

    test('an answered probe is slow past the threshold', () {
      expect(
        ConnectionStatusRules.resolve(
            interfaceUp: true, answered: true, latencyMs: 2500),
        ConnectionStatus.slow,
      );
      expect(
        ConnectionStatusRules.resolve(
            interfaceUp: true,
            answered: true,
            latencyMs: 300,
            slowMs: 200),
        ConnectionStatus.slow,
      );
    });

    test('a 200 with no latency figure is still online, not slow', () {
      expect(
        ConnectionStatusRules.resolve(interfaceUp: true, answered: true),
        ConnectionStatus.online,
      );
    });
  });

  group('blocksServerActions', () {
    test('both "cannot reach the server" states block', () {
      expect(
          ConnectionStatusRules.blocksServerActions(ConnectionStatus.noInterface),
          isTrue);
      expect(ConnectionStatusRules.blocksServerActions(ConnectionStatus.noInternet),
          isTrue);
    });

    test('slow, online and unknown do not block', () {
      expect(ConnectionStatusRules.blocksServerActions(ConnectionStatus.slow),
          isFalse);
      expect(ConnectionStatusRules.blocksServerActions(ConnectionStatus.online),
          isFalse);
      expect(ConnectionStatusRules.blocksServerActions(ConnectionStatus.unknown),
          isFalse);
    });
  });

  group('what the operator is told', () {
    test('offline and no-internet get DIFFERENT sentences', () {
      final offline =
          ConnectionStatusRules.bannerKey(ConnectionStatus.noInterface);
      final noInternet =
          ConnectionStatusRules.bannerKey(ConnectionStatus.noInternet);
      expect(offline, 'offlineBanner');
      expect(noInternet, 'noInternetBanner');
      expect(offline, isNot(noInternet));
    });

    test('online and unknown have nothing to announce', () {
      expect(ConnectionStatusRules.bannerKey(ConnectionStatus.online), isNull);
      expect(ConnectionStatusRules.bannerKey(ConnectionStatus.unknown), isNull);
      expect(ConnectionStatusRules.detailKey(ConnectionStatus.online,
          companyTill: true), isNull);
    });

    test('the detail explains the sales question, and differs by state', () {
      expect(
        ConnectionStatusRules.detailKey(ConnectionStatus.noInternet,
            companyTill: true),
        'noInternetCompanyDetail',
      );
      expect(
        ConnectionStatusRules.detailKey(ConnectionStatus.noInterface,
            companyTill: true),
        'offlineCompanyDetail',
      );
      expect(
        ConnectionStatusRules.detailKey(ConnectionStatus.noInternet,
            companyTill: false),
        'offlineGeneralDetail',
      );
    });

    test('a slow connection carries no @detail to fill', () {
      expect(ConnectionStatusRules.detailKey(ConnectionStatus.slow,
          companyTill: true), isNull);
      expect(ConnectionStatusRules.bannerKey(ConnectionStatus.slow),
          'slowConnection');
    });
  });
}
