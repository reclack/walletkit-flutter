/// Reclack for Flutter: take a payment in your own app, from a wallet the
/// customer already owns.
///
/// Create the checkout session on your server, send the app its reference,
/// and this runs the payment: connect a wallet, approve where an allowance
/// is needed, sign, and wait for Reclack to confirm the chain agrees.
///
/// No key material is ever read, stored or asked for. The wallet signs; this
/// package carries the result.
library;

export 'src/api_client.dart';
export 'src/checkout/checkout_api.dart';
export 'src/checkout/launch.dart';
export 'src/checkout/params.dart';
export 'src/chain/abi.dart';
export 'src/chain/base58.dart';
export 'src/connect_request.dart';
export 'src/chain/payment.dart';
export 'src/chain/payment_runner.dart';
export 'src/catalog.dart';
export 'src/connectors/catalog_connector.dart';
export 'src/connectors/coinbase_connector.dart';
export 'src/connectors/phantom_connector.dart';
export 'src/connectors/picker.dart';
export 'src/connectors/walletconnect_connector.dart';
export 'src/connectors/connector.dart';
export 'src/connectors/reown_connector.dart';
export 'src/connectors/reown_theme.dart';
export 'src/errors.dart';
export 'src/icons.dart';
export 'src/models/models.dart';
export 'src/reclack.dart';
export 'src/theme.dart';
export 'src/wallet_connector.dart';
