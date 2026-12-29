/// Supported Bangladesh and regional retail currencies.
enum RegionalCurrency {
  bdt('BDT', '৳', 'Bangladeshi Taka (BDT)'),
  usd('USD', r'$', 'US Dollar (USD)'),
  inr('INR', '₹', 'Indian Rupee (INR)'),
  gbp('GBP', '£', 'British Pound (GBP)'),
  eur('EUR', '€', 'Euro (EUR)'),
  sar('SAR', 'SAR ', 'Saudi Riyal (SAR)');

  const RegionalCurrency(this.code, this.symbol, this.displayName);
  final String code;
  final String symbol;
  final String displayName;

  static RegionalCurrency fromCode(String code) {
    return RegionalCurrency.values.firstWhere(
      (c) => c.code.toUpperCase() == code.toUpperCase(),
      orElse: () => RegionalCurrency.bdt,
    );
  }
}

/// Supported Bangladesh retail business categories selectable individually
/// or in combination per business.
enum BusinessCategory {
  grocery('grocery', 'Grocery & General'),
  pharmacy('pharmacy', 'Pharmacy'),
  superShop('super_shop', 'Super Shop'),
  electronics('electronics', 'Electronics'),
  clothing('clothing', 'Clothing & Apparel'),
  other('other', 'Other Retail');

  const BusinessCategory(this.code, this.displayName);
  final String code;
  final String displayName;

  static BusinessCategory fromCode(String code) {
    return BusinessCategory.values.firstWhere(
      (c) => c.code == code,
      orElse: () => BusinessCategory.other,
    );
  }
}

enum DeploymentMode {
  localOnly('local_only'),
  cloudSynced('cloud_synced');

  const DeploymentMode(this.code);
  final String code;

  static DeploymentMode fromCode(String code) {
    return DeploymentMode.values.firstWhere(
      (m) => m.code == code,
      orElse: () => DeploymentMode.localOnly,
    );
  }
}

enum OfflineStockMode {
  strict('strict'),
  allocated('allocated');

  const OfflineStockMode(this.code);
  final String code;

  static OfflineStockMode fromCode(String code) {
    return OfflineStockMode.values.firstWhere(
      (m) => m.code == code,
      orElse: () => OfflineStockMode.strict,
    );
  }
}

enum DevicePlatform {
  windows('windows'),
  android('android'),
  ios('ios');

  const DevicePlatform(this.code);
  final String code;

  static DevicePlatform fromCode(String code) {
    return DevicePlatform.values.firstWhere(
      (p) => p.code == code,
      orElse: () => DevicePlatform.android,
    );
  }
}

/// Precision-safe currency representation stored in minor units (1 BDT = 100 paisa).
class MoneyPaisa {
  const MoneyPaisa(this.paisa);

  factory MoneyPaisa.fromBdt(double bdt) => MoneyPaisa((bdt * 100).round());

  static const MoneyPaisa zero = MoneyPaisa(0);

  final int paisa;

  double get asBdt => paisa / 100.0;

  MoneyPaisa operator +(MoneyPaisa other) => MoneyPaisa(paisa + other.paisa);
  MoneyPaisa operator -(MoneyPaisa other) => MoneyPaisa(paisa - other.paisa);

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is MoneyPaisa &&
          runtimeType == other.runtimeType &&
          paisa == other.paisa;

  @override
  int get hashCode => paisa.hashCode;

  @override
  String toString() => 'MoneyPaisa($paisa)';
}

/// Precision-safe quantity scaled by 10,000 (supports 0.0001 precision for kg/L).
class ScaledQty {
  const ScaledQty(this.scaled);

  static const int scale = 10000;
  static const ScaledQty zero = ScaledQty(0);

  factory ScaledQty.fromDouble(double qty) => ScaledQty((qty * scale).round());

  final int scaled;

  double get asDouble => scaled / scale;

  ScaledQty operator +(ScaledQty other) => ScaledQty(scaled + other.scaled);
  ScaledQty operator -(ScaledQty other) => ScaledQty(scaled - other.scaled);

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is ScaledQty &&
          runtimeType == other.runtimeType &&
          scaled == other.scaled;

  @override
  int get hashCode => scaled.hashCode;

  @override
  String toString() => 'ScaledQty($scaled)';
}
