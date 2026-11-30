// utils/plan_gate_logic.dart
// Pure decision logic for the post-login subscription gate (imports only the
// plain data model, so it stays unit-testable without a widget tree).
import '../models/subscription_model.dart';

/// What the app should show right after login.
enum PlanGateDecision {
  /// Keep waiting: the plan has not been resolved yet and nothing is recorded.
  waiting,

  /// Show the subscription screen (plans, prices, payment sheets).
  showPlans,

  /// Go straight into the app.
  proceed,
}

/// Identifies the plan state a "Continue on Free" choice was made for.
///
/// Storing this (instead of a plain boolean) is what makes the gate re-open
/// when the situation changes: a company that acknowledged the gate while on
/// `free` is prompted again once their paid plan has expired
/// (`starter:active` -> `starter:expired`), and a brand-new company never skips
/// the gate on someone else's acknowledgement.
String planSignature(SubscriptionInfo info) => '${info.plan}:${info.status}';

/// Storage key for the per-company acknowledgement. Company-scoped, so switching
/// companies re-shows the gate, while every user of a company on this device
/// shares the choice.
String planGateAckKey(int? companyId) => 'plan_gate_ack_$companyId';

/// Identifies the SESSION a plan belongs to: the company AND the user.
///
/// A plan is not a property of the device. On a shared till one company signs out
/// and another signs in, so the answer must be re-fetched for the new session and
/// dropped when nobody is signed in. This is the key that says which session an
/// answer belongs to.
///
/// Returns null when there is no real user yet — an empty id, or the placeholder
/// id the login flow uses while it is still resolving the account. Null means
/// "signed out", which is what makes the caller clear the plan instead of
/// fetching one on behalf of somebody who has gone.
String? planSessionKey({int? companyId, String? userId}) {
  final id = (userId ?? '').trim();
  if (id.isEmpty || id == 'temp_id') return null;
  return '${companyId ?? 'null'}:$id';
}

/// Decides whether the subscription screen must be shown before the app.
///
/// Rules, in order:
///   1. An active plan (starter/pro with time left) -> straight in.
///   2. A recorded choice that still matches the current plan state -> straight
///      in. This also means a returning user is never blocked by a failed
///      network call (the gate does not wait for the refetch).
///   3. The plan has not been resolved yet -> keep the loader up.
///   4. Otherwise -> show the plans (first login, free plan, expired plan).
PlanGateDecision planGateDecision({
  required bool hasLoaded,
  required bool planActive,
  required String signature,
  required String? ackSignature,
  bool fetchFailed = false,
}) {
  if (planActive) return PlanGateDecision.proceed;
  if (ackSignature != null && ackSignature == signature) {
    return PlanGateDecision.proceed;
  }
  if (!hasLoaded) return PlanGateDecision.waiting;
  // 🛡️ A plan we could not READ is not a plan that is Free.
  //
  // This is the shared-till bug's other half: the fetch used to be retried by the gate
  // alone, and its failure was recorded as an answer, so a paying company arriving after
  // another shop's logout was parked on the plans screen until they opened the
  // subscription screen by hand. The fetch is now retried in the background, which makes
  // this state temporary — and until it resolves, letting the shop work is the safer
  // mistake.
  //
  // It is a UX default, not a security hole: every paid route is still refused by the
  // backend's `requirePlan`, which reads the session and never trusts the app.
  if (fetchFailed) return PlanGateDecision.proceed;
  return PlanGateDecision.showPlans;
}

/// Does this user get into a plan-gated feature?
///
/// A platform administrator bypasses the plan entirely. That is not a new rule
/// invented here: the backend already lets administrators through `requirePlan`
/// (`middleware/planAuth.js`, "Owners / administrators always have full access"),
/// so hiding a screen from them in the app would only hide a door that is already
/// open on the server — the worst of both worlds, a feature they cannot see but
/// could use.
///
/// Everyone else is decided by their company's plan, exactly as before.
bool featureAccessAllowed({
  required bool isAdmin,
  required bool planGrants,
}) =>
    isAdmin || planGrants;