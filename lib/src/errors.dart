/// Everything this package throws, so a caller catches one type and switches
/// on a reason rather than matching strings the engine happens to send.
library;

/// Why a call failed, as the engine's own error codes where it has one.
enum WalletKitReason {
  /// The sign-in request was never minted, or was already spent. Ask again.
  challengeExpired,

  /// The signature did not recover to the address that claimed it.
  signatureInvalid,

  /// This address already belongs to another account.
  walletLinkedElsewhere,

  /// The refresh token was presented twice, so the family was revoked. The
  /// person signs in again; there is no recovery that keeps the session.
  sessionReplayed,

  /// The session was signed out or the account suspended.
  sessionRevoked,

  /// The access or refresh token is past its expiry.
  sessionExpired,

  /// No session is stored, so there is nothing to authenticate with.
  notSignedIn,

  /// The person dismissed the wallet prompt, or the wallet refused.
  walletRejected,

  /// No wallet is connected, so there is nothing to sign with.
  walletNotConnected,

  /// The wallet is on a chain this app does not use, and did not switch.
  wrongChain,

  /// The chain this wallet is on cannot do what was asked. Connecting and
  /// signing in work on every family; paying does not yet.
  unsupported,

  /// Billing has not shipped the endpoint this call needs. Not a failure the
  /// person caused, and not one retrying fixes.
  contractMissing,

  /// The request was refused for asking too often.
  rateLimited,

  /// The call was wrong before it left: a missing key, a malformed amount.
  invalidRequest,

  /// Reclack could not be reached, or answered 5xx.
  unavailable,

  /// Anything the package could not classify.
  unknown,
}

/// A failure from Reclack, a wallet, or this package.
class WalletKitException implements Exception {
  const WalletKitException(this.reason, this.message, {this.code, this.status});

  final WalletKitReason reason;

  /// Written for a person where Reclack wrote one. Safe to show.
  final String message;

  /// Reclack's own error code, where it sent one.
  final String? code;

  /// The HTTP status, where the failure came from a response.
  final int? status;

  /// Whether signing in again is the only way forward.
  bool get needsSignIn =>
      reason == WalletKitReason.sessionReplayed ||
      reason == WalletKitReason.sessionRevoked ||
      reason == WalletKitReason.sessionExpired ||
      reason == WalletKitReason.notSignedIn;

  @override
  String toString() => 'WalletKitException(${reason.name}): $message';
}

/// Maps Reclack's error code onto a reason. Unknown codes fall through to
/// the status, so a new refusal is still classified as something sensible.
WalletKitReason reasonFor(String? code, int? status) {
  switch (code) {
    case 'challenge_expired':
      return WalletKitReason.challengeExpired;
    case 'signature_invalid':
      return WalletKitReason.signatureInvalid;
    case 'wallet_linked_elsewhere':
      return WalletKitReason.walletLinkedElsewhere;
    case 'session_replayed':
      return WalletKitReason.sessionReplayed;
    case 'session_revoked':
      return WalletKitReason.sessionRevoked;
    case 'session_expired':
      return WalletKitReason.sessionExpired;
  }
  if (status == 401) return WalletKitReason.sessionExpired;
  if (status == 429) return WalletKitReason.rateLimited;
  if (status != null && status >= 500) return WalletKitReason.unavailable;
  return WalletKitReason.unknown;
}
