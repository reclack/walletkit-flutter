# reclack_walletkit

Take a Reclack payment inside your own Flutter app, from a wallet the
customer already owns.

The Flutter sibling of [`@reclack/widget`](https://github.com/reclack/walletkit),
and the same four things: initialize a checkout, open one, configure where it
comes back to, and handle what it reports.

- **No key material, ever.** The wallet signs; this package carries the
  result. Nothing here reads, stores or asks for a seed phrase or a private
  key.
- **No secret key.** An app bundle is readable by anyone who downloads it, so
  a secret key passed here throws before a request leaves the device.
- **No third-party SDK in your code.** `ReclackConnector` is the wallet
  layer; what it uses underneath is ours to change. An app that already
  connects wallets its own way implements `WalletConnector` instead.
- **Typed refusals.** Every failure is a `WalletKitException` with a reason,
  so a screen switches on the reason rather than matching message strings.

## Install

```sh
flutter pub add reclack_walletkit
```

```yaml
dependencies:
  reclack_walletkit: ^0.1.0
```

Or straight from GitHub, for a fix that is merged but not published:

```yaml
dependencies:
  reclack_walletkit:
    git:
      url: https://github.com/reclack/walletkit-flutter.git
      ref: v0.1.0   # a tag, a branch, or a commit
```

## Take a payment

Create the checkout on your server with your secret key and send the app its
reference. The app never needs a key for this.

```dart
final reclack = Reclack();

final open = await reclack.checkout.launch(
  reference,
  options: LaunchOptions(
    onSuccess: (payment) => context.go('/thanks'),
    onError: (message) => showError(message),
    onClose: () => Navigator.pop(context),
  ),
);
```

`launch` opens the hosted checkout in a browser tab over your app:
SFSafariViewController on iOS, a Custom Tab on Android. Pass
`CheckoutLaunchMode.external` to use the system browser instead, where a
wallet extension the payer relies on lives there.

## Coming back

A phone has no iframe to listen to, so a launched checkout finishes the way a
web redirect does. Set the checkout's `redirect_url` to your own deep link,
and hand the url you receive to the checkout you opened:

```dart
// Wherever your app handles incoming links.
open.complete(incomingUri);

final outcome = await open.result;
if (outcome.isPaid) {
  // outcome.transaction is the hash, where the return url carried one.
}
```

Anything the url does not say is read as cancelled rather than paid. A payer
who closes the tab must never look like money arriving.

> **`paid` is not settled.** It reports what one device believes, and a
> device is not where money settles. Move somebody along with it; release
> what they bought on the webhook.

## Creating a checkout from the app

For an app with no server of its own to call. Needs a publishable key, and
can set less than a server can.

```dart
final reclack = Reclack(publicKey: 'pk_live_…');

final session = await reclack.checkout.initialize(
  const CheckoutParams(
    amount: '20.00',
    networks: ['base'],
    redirectUrl: 'yourapp://pay/done',
  ),
);

await reclack.checkout.launch(session.reference);
```

## Sending them to the hosted page

No tab to manage, no callbacks. They leave your app and come back through
your own deep link.

```dart
reclack.checkout.url(reference, theme: CheckoutTheme.dark);
await reclack.checkout.redirect(reference);
```

## Paying in your own screen

Where you would rather not hand the payer to a web page at all, run the
payment against a wallet you connected yourself. The runner does what the
hosted checkout does, in the same order and against the same contract.

```dart
final runner = PaymentRunner(connector: connector, client: reclack.client);

await for (final step in runner.pay(
  checkout: await reclack.checkout.read(reference),
  network: network,
  payer: address,
)) {
  switch (step.stage) {
    case PaymentStage.approving:  // the allowance a subscription needs
    case PaymentStage.signing:    // the payer is approving in their wallet
    case PaymentStage.submitted:  // step.txHash exists; not a payment yet
    case PaymentStage.settled:    // Reclack says the chain agrees
  }
}
```

## Connecting a wallet

```dart
final connector = ReclackConnector(
  context: () => navigatorKey.currentContext!,
  identity: WalletAppIdentity(
    name: 'Your app',
    description: 'What your app does',
    url: 'https://yourapp.com',
    icons: ['https://yourapp.com/icon.png'],
    nativeScheme: 'yourapp://',
    universalLink: 'https://yourapp.com',
  ),
);

final result = await connector.open(
  onConnect: (result) => setState(() => address = result.address),
  onCancel: () => Navigator.pop(context),
  onError: (message) => showError(message),
);
```

Closing the sheet is `onCancel`, not `onError`. A screen that shows a red
banner because somebody changed their mind is a screen that nags.

### What to ask for

```dart
ReclackConnector(
  context: () => navigatorKey.currentContext!,
  identity: identity,
  request: const ConnectRequest(
    family: ChainFamily.evm,
    chainId: 8453,
    intent: [ConnectIntent.address, ConnectIntent.balance],
    assets: [
      ConnectAsset(chainId: 8453, token: usdc, decimals: 6, symbol: 'USDC'),
    ],
  ),
);
```

`intent` takes a list because an address and a balance are not alternatives.
Asking for a balance needs an asset to be a balance of, which is why
`assets` carries the chain, the token and its decimals.

`result.balances` holds one entry per asset that answered. An asset whose
node would not answer is absent rather than zero: not knowing and holding
nothing are different facts, and a checkout that treats them alike tells
somebody they are broke.

There is no `variant`. A wallet picker on a phone is a sheet, so the choice
the browser package offers between inline and modal does not arise.

Which wallet library sits underneath is this package's business, not yours,
and there is nothing to register for: Reclack's own relay project id ships
with the package. Pass `walletConnectProjectId` only where you would rather
the relay saw your app's name instead of ours.

`WalletConnector` is the whole contract: an address, a chain, signing, and
sending a transaction. Implement it against whatever your app already uses
and the rest of this package works unchanged.

## A different deployment

```dart
Reclack(
  apiUrl: 'https://api.sandbox.reclack.com',
  checkoutOrigin: 'https://pay.sandbox.reclack.com',
);
```

## Reference

### `Reclack`

| Argument | Type | Default | What it does |
| --- | --- | --- | --- |
| `publicKey` | `String?` | none | Publishable key, for `checkout.initialize`. A secret key throws |
| `apiUrl` | `String` | `https://api.reclack.com` | A different deployment, such as a sandbox |
| `checkoutOrigin` | `String` | `https://pay.reclack.com` | Where the hosted checkout is served |
| `appName` | `String?` | none | Sent as `Reclack-Client`, so your app is named in logs |
| `headers` | `AuthHeaders?` | none | Extra headers per request, for a host app's own credential |
| `dio` | `Dio?` | its own | A client to share, for interceptors you already have |

### `checkout`

| Method | Returns | What it does |
| --- | --- | --- |
| `initialize(params)` | `CheckoutSession` | Creates a checkout with the publishable key |
| `read(reference)` | `Checkout` | Reads one your server created |
| `url(reference, theme:)` | `String` | Where the hosted page is |
| `redirect(reference, theme:, mode:)` | `bool` | Opens it and forgets about it |
| `launch(reference, options:)` | `LaunchedCheckout` | Opens it and tells you how it ended |

### `CheckoutParams`

| Field | Type | What it does |
| --- | --- | --- |
| `priceId` | `String?` | The catalogue price to sell. Recurring prices start a subscription |
| `amount` | `String?` | What to charge with no price, as `"100.00"`. A `priceId` wins |
| `networks` | `List<String>?` | The chains to offer, the first leading |
| `customer` | `Map<String, Object?>?` | What you know about the payer. Shown, never trusted as identity |
| `redirectUrl` | `String?` | Your deep link, which is how a launched checkout comes back |
| `feePayer` | `String?` | Who bears the fees. The merchant by default |
| `expiresIn` | `int?` | How long the page stays payable, in seconds |
| `metadata` | `Map<String, Object?>?` | Yours, carried through |

### `LaunchOptions`

| Field | Type | Default | What it does |
| --- | --- | --- | --- |
| `mode` | `CheckoutLaunchMode` | `inApp` | A tab over your app, or the system browser |
| `theme` | `WalletKitTheme?` | none | How the page looks. Merchant branding wins |
| `onReady` | `void Function(String)?` | none | The page is open |
| `onSuccess` | `void Function(CheckoutOutcome)?` | none | Paid, as far as this device knows |
| `onError` | `void Function(String)?` | none | A message a person can read |
| `onClose` | `void Function()?` | none | They closed it, or came back without paying |

### `LaunchedCheckout`

| Member | Type | What it does |
| --- | --- | --- |
| `reference` | `String` | The checkout this opened |
| `url` | `String` | The page that was opened |
| `result` | `Future<CheckoutOutcome>` | Completes when it finishes, one way or another |
| `isDone` | `bool` | Whether it already finished |
| `complete(uri)` | `void` | Reads the deep link it came back to |
| `close()` | `void` | Gives up, for a web view you dismissed |

`CheckoutOutcome` carries `status` (`paid`, `cancelled`, `failed`),
`reference`, `transaction` and `message`, with `isPaid` for the common check.

### `ConnectRequest`

| Field | Type | Default | What it does |
| --- | --- | --- | --- |
| `family` | `ChainFamily` | `evm` | Which wallets to offer |
| `chainId` | `int?` | none | Require this chain, switching the wallet if needed |
| `intent` | `List<ConnectIntent>` | `[address]` | What to return |
| `assets` | `List<ConnectAsset>` | `[]` | What to read a balance of |

`ConnectAsset` takes `chainId`, `token`, `decimals`, `family` and `symbol`.

There is no `variant` and no `keepAlive`. A wallet picker on a phone is
always a sheet, and a connection stays open until you disconnect it.

### `connector.open`

| Argument | Called with |
| --- | --- |
| `request` | The `ConnectRequest` above |
| `onConnect` | `ConnectResult`: address, chainId, connector, family, balances |
| `onCancel` | nothing, the person closed the sheet |
| `onError` | a message a person can read |

### `ReclackConnector`

| Argument | Type | Default | What it does |
| --- | --- | --- | --- |
| `identity` | `WalletAppIdentity` | required | How your app introduces itself to a wallet |
| `context` | `BuildContext Function()` | required | A navigator key's context, which outlives a screen |
| `request` | `ConnectRequest` | `ConnectRequest()` | What to ask the wallet for |
| `walletConnectProjectId` | `String` | Reclack's | Only to have the relay see your name, not ours |

### `WalletKitTheme`

| Field | Type | Default | What it does |
| --- | --- | --- | --- |
| `mode` | `ThemeMode` | `system` | `light`, `dark`, or the phone's setting |
| `brand` | `String?` | Reclack's | Worn by the primary action, as `#rrggbb` |
| `radius` | `double?` | none | The corner radius surfaces use |
| `fontFamily` | `String?` | inherited | The type family |

Colours must be `#rrggbb`. Anything else is ignored and the default stands,
so a value from an API response can never end up inside a style.

### `PaymentRunner`

| Argument | Type | Default | What it does |
| --- | --- | --- | --- |
| `connector` | `WalletConnector` | required | The wallet that signs |
| `client` | `ReclackClient` | required | Where the hash is confirmed |
| `planner` | `PaymentPlanner` | its own | The calldata builder, for a test |
| `poll` | `Duration` | 3s | How often to ask whether it settled |
| `deadline` | `Duration` | 3m | How long to keep asking |

`pay()` yields `PaymentProgress` with a `stage` of `checking`, `approving`,
`waitingForApproval`, `signing`, `submitted`, `confirming` or `settled`.

### `WalletKitException`

Every failure. `reason` is one of `challengeExpired`, `signatureInvalid`,
`walletLinkedElsewhere`, `sessionReplayed`, `sessionRevoked`,
`sessionExpired`, `notSignedIn`, `walletRejected`, `walletNotConnected`,
`wrongChain`, `contractMissing`, `rateLimited`, `invalidRequest`,
`unavailable` or `unknown`. `needsSignIn` covers the four that only signing
in again fixes.
