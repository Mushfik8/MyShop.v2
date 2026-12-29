// ignore: unused_import
import 'package:intl/intl.dart' as intl;

import 'app_localizations.dart';

// ignore_for_file: type=lint

/// The translations for English (`en`).
class AppLocalizationsEn extends AppLocalizations {
  AppLocalizationsEn([String locale = 'en']) : super(locale);

  @override
  String get appName => 'HishabFlow';

  @override
  String get prototypeBannerTitle =>
      'PHASE 2 TENANCY ACTIVE · SALES & INVENTORY KPIs ARE MOCK PREVIEW';

  @override
  String get prototypeBannerSubtitle =>
      'Business setup, RBAC, hash-chained audit logs & licensing persist in encrypted SQLite. Live sales, inventory & cloud sync arrive in Phases 3–5.';

  @override
  String get navDashboard => 'Dashboard';

  @override
  String get navPos => 'POS';

  @override
  String get navInventory => 'Inventory';

  @override
  String get navParties => 'Parties';

  @override
  String get navReports => 'Reports';

  @override
  String get navSettings => 'Settings';

  @override
  String get navMore => 'More';

  @override
  String get navCollapseSidebar => 'Collapse sidebar';

  @override
  String get navExpandSidebar => 'Expand sidebar';

  @override
  String get syncStatusMock => 'Local Prototype (Mock)';

  @override
  String get syncPendingZero => '0 pending';

  @override
  String get storeSelectorLabel => 'Active Store';

  @override
  String get storeDhanmondi => 'Dhanmondi Flagship';

  @override
  String get storeMirpur => 'Mirpur-10 Branch';

  @override
  String get storeChattogram => 'Chattogram GEC';

  @override
  String get roleOwnerLabel => 'Business Owner';

  @override
  String get languageToggleLabel => 'বাংলা';

  @override
  String get previewStateLabel => 'UI State';

  @override
  String get previewStateNormal => 'Data';

  @override
  String get previewStateLoading => 'Loading';

  @override
  String get previewStateEmpty => 'Empty';

  @override
  String get previewStateError => 'Error';

  @override
  String get actionQuickProductCheck => 'Validate Product Form';

  @override
  String get actionSampleDialog => 'Confirm Modal';

  @override
  String get actionRefreshMock => 'Reload Mock Data';

  @override
  String get actionRetry => 'Try Again';

  @override
  String get actionCancel => 'Cancel';

  @override
  String get actionConfirm => 'Confirm';

  @override
  String get actionSave => 'Save';

  @override
  String get actionReset => 'Reset';

  @override
  String get kpiTodaySales => 'Today\'s Sales (Mock)';

  @override
  String get kpiInvoicesCount => 'Invoices Issued (Mock)';

  @override
  String get kpiLowStockAlerts => 'Low Stock Alerts (Mock)';

  @override
  String get kpiCustomerDue => 'Pending Due / Baki (Mock)';

  @override
  String get kpiTrendToday => '+12.4% vs yesterday';

  @override
  String get kpiAvgTicket => 'Avg ticket ৳1,015';

  @override
  String get kpiNeedsReorder => '4 require reorder';

  @override
  String get kpiAcrossCustomers => 'Across 19 customers';

  @override
  String get sectionPaymentMix => 'Payment Channel Mix (Mock)';

  @override
  String get sectionRecentSales => 'Recent Mock Transactions';

  @override
  String get sectionStockAlerts => 'Mock Stock & Expiry Alerts';

  @override
  String get paymentCash => 'Cash';

  @override
  String get paymentBkash => 'bKash / MFS';

  @override
  String get paymentCard => 'Card';

  @override
  String get paymentDue => 'Customer Due';

  @override
  String get colInvoice => 'Invoice';

  @override
  String get colCustomer => 'Customer';

  @override
  String get colStore => 'Store';

  @override
  String get colMethod => 'Tender';

  @override
  String get colAmount => 'Amount';

  @override
  String get colStatus => 'Sync State';

  @override
  String get colSku => 'SKU';

  @override
  String get colProduct => 'Product';

  @override
  String get colCategory => 'Category';

  @override
  String get colStock => 'On Hand';

  @override
  String get colThreshold => 'Min Level';

  @override
  String get statusLocalOnly => 'Local Only';

  @override
  String get statusPendingSync => 'Pending Sync';

  @override
  String get statusConfirmed => 'Confirmed (Mock)';

  @override
  String get statusConflict => 'Conflict';

  @override
  String get searchTransactionsHint => 'Search invoice, customer or SKU...';

  @override
  String get emptyDashboardTitle => 'No dashboard activity yet';

  @override
  String get emptyDashboardMessage =>
      'Switch back to Data mode or start recording retail transactions once Phase 3–4 modules are active.';

  @override
  String get errorDashboardTitle => 'Unable to load dashboard preview';

  @override
  String get errorDashboardMessage =>
      'Simulated repository failure for testing error state layout and retry behavior across viewports.';

  @override
  String get loadingDashboardLabel => 'Loading HishabFlow store summary...';

  @override
  String get formModalTitle => 'Foundation Form & Validation Check';

  @override
  String get formModalSubtitle =>
      'Tests adaptive Dialog (desktop/tablet) vs Bottom Sheet (phone) and validator rules.';

  @override
  String get fieldProductName => 'Product Name';

  @override
  String get fieldProductNameHint => 'e.g. Napa Extra 500mg Strip';

  @override
  String get fieldSku => 'SKU Code';

  @override
  String get fieldSkuHint => 'e.g. PHM-1042';

  @override
  String get fieldPhone => 'Customer Phone (BD)';

  @override
  String get fieldPhoneHint => '01XXXXXXXXX';

  @override
  String get fieldPrice => 'Selling Price (BDT)';

  @override
  String get fieldPriceHint => '0.00';

  @override
  String get fieldCategory => 'Retail Category';

  @override
  String get categoryPharmacy => 'Pharmacy';

  @override
  String get categoryGrocery => 'Grocery';

  @override
  String get categoryElectronics => 'Electronics';

  @override
  String get categoryClothing => 'Clothing';

  @override
  String get confirmResetTitle => 'Reset Mock Preview?';

  @override
  String get confirmResetMessage =>
      'This verifies the destructive confirmation dialog styling and keyboard/touch focus handling. No real database is modified.';

  @override
  String get validationSuccessBanner => 'All fields validated cleanly.';

  @override
  String placeholderRouteTitle(String section) {
    return '$section — Foundation Ready';
  }

  @override
  String placeholderRouteBody(String section) {
    return 'Navigation route, RBAC guard hook, and responsive shell are wired. Real $section persistence, business logic, and sync are intentionally deferred to later phases.';
  }

  @override
  String get backToDashboard => 'Back to Dashboard';

  @override
  String alertMinThreshold(String value) {
    return 'Min $value';
  }

  @override
  String tableShowingCount(int count, int total) {
    return 'Showing $count of $total mock rows';
  }

  @override
  String get onboardingTitle => 'Set Up Your Retail Business';

  @override
  String get onboardingSubtitle =>
      'All data stays locally in your encrypted SQLite database. Cloud sync can be added anytime later.';

  @override
  String get onboardingStepBusiness => '1. Business Profile & Categories';

  @override
  String get onboardingStepStore => '2. First Store & Stock Policy';

  @override
  String get onboardingStepOwner => '3. Business Owner Account';

  @override
  String get fieldBusinessName => 'Business Name';

  @override
  String get fieldLegalName => 'Legal / Mushak Name (Optional)';

  @override
  String get fieldBinNumber => 'VAT BIN Number (Optional)';

  @override
  String get fieldCategoriesLabel =>
      'Select Business Categories (Multi-select)';

  @override
  String get fieldStoreName => 'Primary Store / Branch Name';

  @override
  String get fieldStoreCode => 'Branch Code';

  @override
  String get fieldOfflineStockMode => 'Offline Stock Policy';

  @override
  String get stockModeStrictTitle => 'Strict Stock Mode';

  @override
  String get stockModeStrictDesc =>
      'Prevents overselling by requiring online confirmation for tracked stock in multi-device setups.';

  @override
  String get stockModeAllocatedTitle => 'Allocated Offline Stock Mode';

  @override
  String get stockModeAllocatedDesc =>
      'Reserves dedicated stock quotas per register so cashiers can sell safely offline.';

  @override
  String get fieldFullName => 'Full Name';

  @override
  String get fieldUsername => 'Username';

  @override
  String get fieldPassword => 'Password (min 6 chars)';

  @override
  String get fieldPinOptional => 'Fast POS PIN (4–6 digits, optional)';

  @override
  String get actionCreateBusiness => 'Create Business & Sign In';

  @override
  String get loginTitle => 'Sign In to HishabFlow';

  @override
  String get loginSubtitle =>
      'Select your business and sign in with password or fast staff PIN.';

  @override
  String get loginSelectBusiness => 'Business';

  @override
  String get loginModePassword => 'Password';

  @override
  String get loginModePin => 'Fast Staff PIN';

  @override
  String get loginActionSignIn => 'Sign In';

  @override
  String get loginAddAnotherBusiness => 'Create Another Business';

  @override
  String get navLockSwitchUser => 'Lock / Switch Staff';

  @override
  String get accessDeniedTitle => 'Access Restricted by Role Policy';

  @override
  String accessDeniedBody(String role, String permission) {
    return 'Your current role ($role) does not have permission ($permission) to access this section.';
  }

  @override
  String get settingsTabBusiness => 'Business & Stores';

  @override
  String get settingsTabStaffRoles => 'Staff & Roles';

  @override
  String get settingsTabAudit => 'Audit Log';

  @override
  String get settingsTabLicense => 'License';

  @override
  String get actionAddStore => 'Add Store';

  @override
  String get actionAddStaff => 'Add Staff Member';

  @override
  String get actionNewCustomRole => 'New Custom Role';

  @override
  String get actionVerifyAuditChain => 'Verify Hash Chain';

  @override
  String get actionActivateLicense => 'Activate License Key';

  @override
  String get actionTransferOwnership => 'Transfer Ownership';

  @override
  String get onboardingGoogleConnectTitle => 'Google Account (Optional)';

  @override
  String get onboardingGoogleConnectSubtitle =>
      'Link a Google account for fast sign-in, or continue completely offline in local-only mode.';

  @override
  String get actionConnectGoogle => 'Connect Google Account';

  @override
  String get actionSignInWithGoogle => 'Sign in with Google';

  @override
  String get actionChange => 'Change';

  @override
  String get actionDisconnect => 'Disconnect';

  @override
  String get fieldBusinessPhoneOptional => 'Business Phone (Optional)';

  @override
  String get fieldBusinessEmailOptional => 'Business Email (Optional)';

  @override
  String get fieldBusinessAddressOptional => 'Business Address (Optional)';

  @override
  String get fieldCurrency => 'Currency';

  @override
  String get fieldLanguage => 'Default Language';

  @override
  String get fieldStoreNameOptional => 'Primary Store / Branch Name (Optional)';

  @override
  String get fieldStoreCodeOptional => 'Branch Code (Optional)';

  @override
  String get fieldStorePhoneOptional => 'Store Phone (Optional)';

  @override
  String get fieldStoreAddressOptional => 'Store Address (Optional)';

  @override
  String get fieldSkipStoreDetails =>
      'Skip branch details for now (create default Main Store)';

  @override
  String get onboardingStepStaffDevice => '4. Terminal Device & Optional Staff';

  @override
  String get fieldDeviceNameOptional =>
      'This Terminal / Device Name (Optional)';

  @override
  String get actionAddInitialStaff => 'Add Staff Member (Optional)';

  @override
  String get onboardingOwnerOnlyHint =>
      'Owner-only setup active. You can add staff anytime later in Settings.';

  @override
  String get actionEditBusinessProfile => 'Edit Profile';

  @override
  String get actionRenameDevice => 'Edit / Assign';

  @override
  String get actionRevokeDevice => 'Revoke';

  @override
  String get sectionRegisteredDevices => 'Registered Terminals / Devices';

  @override
  String get sectionConnectedGoogle => 'Connected Google Account';

  @override
  String get languageEnglish => 'English';

  @override
  String get languageBangla => 'বাংলা (Bangla)';

  @override
  String get inventoryTitle => 'Product & Inventory Management';

  @override
  String get inventoryTabCatalog => 'Catalog & Stock';

  @override
  String get inventoryTabAlerts => 'Low Stock & Expiry';

  @override
  String get inventoryTabMovements => 'Stock History';

  @override
  String get inventoryTabSetup => 'Units & Metadata';

  @override
  String get inventoryActionAddProduct => 'Add Product';

  @override
  String get inventoryActionScanBarcode => 'Scan / Lookup';

  @override
  String get inventoryActionImportExport => 'Excel / CSV';

  @override
  String get inventoryActionTransferStock => 'Transfer Stock';

  @override
  String get inventoryActionAdjustStock => 'Adjust Stock';

  @override
  String get inventorySearchHint =>
      'Search name, SKU, brand, barcode or generic...';

  @override
  String get inventoryLowStockOnly => 'Low Stock Only';

  @override
  String get inventoryActiveOnly => 'Active Only';

  @override
  String get inventoryAllStores => 'All Assigned Stores';

  @override
  String get inventoryNoProductsTitle => 'No products in this view';

  @override
  String get inventoryNoProductsBody =>
      'Add a product manually, scan a barcode, or import from Excel/CSV to start managing store stock.';
}
