import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';
import 'package:material_ui/material_ui.dart' show GlobalMaterialLocalizations;
import 'package:intl/intl.dart' as intl;

import 'app_localizations_bn.dart';
import 'app_localizations_en.dart';

// ignore_for_file: type=lint

/// Callers can lookup localized strings with an instance of AppLocalizations
/// returned by `AppLocalizations.of(context)`.
///
/// Applications need to include `AppLocalizations.delegate()` in their app's
/// `localizationDelegates` list, and the locales they support in the app's
/// `supportedLocales` list. For example:
///
/// ```dart
/// import 'l10n/app_localizations.dart';
///
/// return MaterialApp(
///   localizationsDelegates: AppLocalizations.localizationsDelegates,
///   supportedLocales: AppLocalizations.supportedLocales,
///   home: MyApplicationHome(),
/// );
/// ```
///
/// ## Update pubspec.yaml
///
/// Please make sure to update your pubspec.yaml to include the following
/// packages:
///
/// ```yaml
/// dependencies:
///   # Internationalization support.
///   flutter_localizations:
///     sdk: flutter
///   intl: any # Use the pinned version from flutter_localizations
///
///   # Rest of dependencies
/// ```
///
/// ## iOS Applications
///
/// iOS applications define key application metadata, including supported
/// locales, in an Info.plist file that is built into the application bundle.
/// To configure the locales supported by your app, you’ll need to edit this
/// file.
///
/// First, open your project’s ios/Runner.xcworkspace Xcode workspace file.
/// Then, in the Project Navigator, open the Info.plist file under the Runner
/// project’s Runner folder.
///
/// Next, select the Information Property List item, select Add Item from the
/// Editor menu, then select Localizations from the pop-up menu.
///
/// Select and expand the newly-created Localizations item then, for each
/// locale your application supports, add a new item and select the locale
/// you wish to add from the pop-up menu in the Value field. This list should
/// be consistent with the languages listed in the AppLocalizations.supportedLocales
/// property.
abstract class AppLocalizations {
  AppLocalizations(String locale)
    : localeName = intl.Intl.canonicalizedLocale(locale.toString());

  final String localeName;

  static AppLocalizations of(BuildContext context) {
    return Localizations.of<AppLocalizations>(context, AppLocalizations)!;
  }

  static const LocalizationsDelegate<AppLocalizations> delegate =
      _AppLocalizationsDelegate();

  /// A list of this localizations delegate along with the default localizations
  /// delegates.
  ///
  /// Returns a list of localizations delegates containing this delegate along with
  /// GlobalMaterialLocalizations.delegates.
  ///
  /// Additional delegates can be added by appending to this list in
  /// MaterialApp. This list does not have to be used at all if a custom list
  /// of delegates is preferred or required.
  static const List<LocalizationsDelegate<dynamic>> localizationsDelegates =
      <LocalizationsDelegate<dynamic>>[
        delegate,
        ...GlobalMaterialLocalizations.delegates,
      ];

  /// A list of this localizations delegate's supported locales.
  static const List<Locale> supportedLocales = <Locale>[
    Locale('bn'),
    Locale('en'),
  ];

  /// No description provided for @appName.
  ///
  /// In en, this message translates to:
  /// **'HishabFlow'**
  String get appName;

  /// No description provided for @prototypeBannerTitle.
  ///
  /// In en, this message translates to:
  /// **'PHASE 2 TENANCY ACTIVE · SALES & INVENTORY KPIs ARE MOCK PREVIEW'**
  String get prototypeBannerTitle;

  /// No description provided for @prototypeBannerSubtitle.
  ///
  /// In en, this message translates to:
  /// **'Business setup, RBAC, hash-chained audit logs & licensing persist in encrypted SQLite. Live sales, inventory & cloud sync arrive in Phases 3–5.'**
  String get prototypeBannerSubtitle;

  /// No description provided for @navDashboard.
  ///
  /// In en, this message translates to:
  /// **'Dashboard'**
  String get navDashboard;

  /// No description provided for @navPos.
  ///
  /// In en, this message translates to:
  /// **'POS'**
  String get navPos;

  /// No description provided for @navInventory.
  ///
  /// In en, this message translates to:
  /// **'Inventory'**
  String get navInventory;

  /// No description provided for @navParties.
  ///
  /// In en, this message translates to:
  /// **'Parties'**
  String get navParties;

  /// No description provided for @navReports.
  ///
  /// In en, this message translates to:
  /// **'Reports'**
  String get navReports;

  /// No description provided for @navSettings.
  ///
  /// In en, this message translates to:
  /// **'Settings'**
  String get navSettings;

  /// No description provided for @navMore.
  ///
  /// In en, this message translates to:
  /// **'More'**
  String get navMore;

  /// No description provided for @navCollapseSidebar.
  ///
  /// In en, this message translates to:
  /// **'Collapse sidebar'**
  String get navCollapseSidebar;

  /// No description provided for @navExpandSidebar.
  ///
  /// In en, this message translates to:
  /// **'Expand sidebar'**
  String get navExpandSidebar;

  /// No description provided for @syncStatusMock.
  ///
  /// In en, this message translates to:
  /// **'Local Prototype (Mock)'**
  String get syncStatusMock;

  /// No description provided for @syncPendingZero.
  ///
  /// In en, this message translates to:
  /// **'0 pending'**
  String get syncPendingZero;

  /// No description provided for @storeSelectorLabel.
  ///
  /// In en, this message translates to:
  /// **'Active Store'**
  String get storeSelectorLabel;

  /// No description provided for @storeDhanmondi.
  ///
  /// In en, this message translates to:
  /// **'Dhanmondi Flagship'**
  String get storeDhanmondi;

  /// No description provided for @storeMirpur.
  ///
  /// In en, this message translates to:
  /// **'Mirpur-10 Branch'**
  String get storeMirpur;

  /// No description provided for @storeChattogram.
  ///
  /// In en, this message translates to:
  /// **'Chattogram GEC'**
  String get storeChattogram;

  /// No description provided for @roleOwnerLabel.
  ///
  /// In en, this message translates to:
  /// **'Business Owner'**
  String get roleOwnerLabel;

  /// No description provided for @languageToggleLabel.
  ///
  /// In en, this message translates to:
  /// **'বাংলা'**
  String get languageToggleLabel;

  /// No description provided for @previewStateLabel.
  ///
  /// In en, this message translates to:
  /// **'UI State'**
  String get previewStateLabel;

  /// No description provided for @previewStateNormal.
  ///
  /// In en, this message translates to:
  /// **'Data'**
  String get previewStateNormal;

  /// No description provided for @previewStateLoading.
  ///
  /// In en, this message translates to:
  /// **'Loading'**
  String get previewStateLoading;

  /// No description provided for @previewStateEmpty.
  ///
  /// In en, this message translates to:
  /// **'Empty'**
  String get previewStateEmpty;

  /// No description provided for @previewStateError.
  ///
  /// In en, this message translates to:
  /// **'Error'**
  String get previewStateError;

  /// No description provided for @actionQuickProductCheck.
  ///
  /// In en, this message translates to:
  /// **'Validate Product Form'**
  String get actionQuickProductCheck;

  /// No description provided for @actionSampleDialog.
  ///
  /// In en, this message translates to:
  /// **'Confirm Modal'**
  String get actionSampleDialog;

  /// No description provided for @actionRefreshMock.
  ///
  /// In en, this message translates to:
  /// **'Reload Mock Data'**
  String get actionRefreshMock;

  /// No description provided for @actionRetry.
  ///
  /// In en, this message translates to:
  /// **'Try Again'**
  String get actionRetry;

  /// No description provided for @actionCancel.
  ///
  /// In en, this message translates to:
  /// **'Cancel'**
  String get actionCancel;

  /// No description provided for @actionConfirm.
  ///
  /// In en, this message translates to:
  /// **'Confirm'**
  String get actionConfirm;

  /// No description provided for @actionSave.
  ///
  /// In en, this message translates to:
  /// **'Save'**
  String get actionSave;

  /// No description provided for @actionReset.
  ///
  /// In en, this message translates to:
  /// **'Reset'**
  String get actionReset;

  /// No description provided for @kpiTodaySales.
  ///
  /// In en, this message translates to:
  /// **'Today\'s Sales (Mock)'**
  String get kpiTodaySales;

  /// No description provided for @kpiInvoicesCount.
  ///
  /// In en, this message translates to:
  /// **'Invoices Issued (Mock)'**
  String get kpiInvoicesCount;

  /// No description provided for @kpiLowStockAlerts.
  ///
  /// In en, this message translates to:
  /// **'Low Stock Alerts (Mock)'**
  String get kpiLowStockAlerts;

  /// No description provided for @kpiCustomerDue.
  ///
  /// In en, this message translates to:
  /// **'Pending Due / Baki (Mock)'**
  String get kpiCustomerDue;

  /// No description provided for @kpiTrendToday.
  ///
  /// In en, this message translates to:
  /// **'+12.4% vs yesterday'**
  String get kpiTrendToday;

  /// No description provided for @kpiAvgTicket.
  ///
  /// In en, this message translates to:
  /// **'Avg ticket ৳1,015'**
  String get kpiAvgTicket;

  /// No description provided for @kpiNeedsReorder.
  ///
  /// In en, this message translates to:
  /// **'4 require reorder'**
  String get kpiNeedsReorder;

  /// No description provided for @kpiAcrossCustomers.
  ///
  /// In en, this message translates to:
  /// **'Across 19 customers'**
  String get kpiAcrossCustomers;

  /// No description provided for @sectionPaymentMix.
  ///
  /// In en, this message translates to:
  /// **'Payment Channel Mix (Mock)'**
  String get sectionPaymentMix;

  /// No description provided for @sectionRecentSales.
  ///
  /// In en, this message translates to:
  /// **'Recent Mock Transactions'**
  String get sectionRecentSales;

  /// No description provided for @sectionStockAlerts.
  ///
  /// In en, this message translates to:
  /// **'Mock Stock & Expiry Alerts'**
  String get sectionStockAlerts;

  /// No description provided for @paymentCash.
  ///
  /// In en, this message translates to:
  /// **'Cash'**
  String get paymentCash;

  /// No description provided for @paymentBkash.
  ///
  /// In en, this message translates to:
  /// **'bKash / MFS'**
  String get paymentBkash;

  /// No description provided for @paymentCard.
  ///
  /// In en, this message translates to:
  /// **'Card'**
  String get paymentCard;

  /// No description provided for @paymentDue.
  ///
  /// In en, this message translates to:
  /// **'Customer Due'**
  String get paymentDue;

  /// No description provided for @colInvoice.
  ///
  /// In en, this message translates to:
  /// **'Invoice'**
  String get colInvoice;

  /// No description provided for @colCustomer.
  ///
  /// In en, this message translates to:
  /// **'Customer'**
  String get colCustomer;

  /// No description provided for @colStore.
  ///
  /// In en, this message translates to:
  /// **'Store'**
  String get colStore;

  /// No description provided for @colMethod.
  ///
  /// In en, this message translates to:
  /// **'Tender'**
  String get colMethod;

  /// No description provided for @colAmount.
  ///
  /// In en, this message translates to:
  /// **'Amount'**
  String get colAmount;

  /// No description provided for @colStatus.
  ///
  /// In en, this message translates to:
  /// **'Sync State'**
  String get colStatus;

  /// No description provided for @colSku.
  ///
  /// In en, this message translates to:
  /// **'SKU'**
  String get colSku;

  /// No description provided for @colProduct.
  ///
  /// In en, this message translates to:
  /// **'Product'**
  String get colProduct;

  /// No description provided for @colCategory.
  ///
  /// In en, this message translates to:
  /// **'Category'**
  String get colCategory;

  /// No description provided for @colStock.
  ///
  /// In en, this message translates to:
  /// **'On Hand'**
  String get colStock;

  /// No description provided for @colThreshold.
  ///
  /// In en, this message translates to:
  /// **'Min Level'**
  String get colThreshold;

  /// No description provided for @statusLocalOnly.
  ///
  /// In en, this message translates to:
  /// **'Local Only'**
  String get statusLocalOnly;

  /// No description provided for @statusPendingSync.
  ///
  /// In en, this message translates to:
  /// **'Pending Sync'**
  String get statusPendingSync;

  /// No description provided for @statusConfirmed.
  ///
  /// In en, this message translates to:
  /// **'Confirmed (Mock)'**
  String get statusConfirmed;

  /// No description provided for @statusConflict.
  ///
  /// In en, this message translates to:
  /// **'Conflict'**
  String get statusConflict;

  /// No description provided for @searchTransactionsHint.
  ///
  /// In en, this message translates to:
  /// **'Search invoice, customer or SKU...'**
  String get searchTransactionsHint;

  /// No description provided for @emptyDashboardTitle.
  ///
  /// In en, this message translates to:
  /// **'No dashboard activity yet'**
  String get emptyDashboardTitle;

  /// No description provided for @emptyDashboardMessage.
  ///
  /// In en, this message translates to:
  /// **'Switch back to Data mode or start recording retail transactions once Phase 3–4 modules are active.'**
  String get emptyDashboardMessage;

  /// No description provided for @errorDashboardTitle.
  ///
  /// In en, this message translates to:
  /// **'Unable to load dashboard preview'**
  String get errorDashboardTitle;

  /// No description provided for @errorDashboardMessage.
  ///
  /// In en, this message translates to:
  /// **'Simulated repository failure for testing error state layout and retry behavior across viewports.'**
  String get errorDashboardMessage;

  /// No description provided for @loadingDashboardLabel.
  ///
  /// In en, this message translates to:
  /// **'Loading HishabFlow store summary...'**
  String get loadingDashboardLabel;

  /// No description provided for @formModalTitle.
  ///
  /// In en, this message translates to:
  /// **'Foundation Form & Validation Check'**
  String get formModalTitle;

  /// No description provided for @formModalSubtitle.
  ///
  /// In en, this message translates to:
  /// **'Tests adaptive Dialog (desktop/tablet) vs Bottom Sheet (phone) and validator rules.'**
  String get formModalSubtitle;

  /// No description provided for @fieldProductName.
  ///
  /// In en, this message translates to:
  /// **'Product Name'**
  String get fieldProductName;

  /// No description provided for @fieldProductNameHint.
  ///
  /// In en, this message translates to:
  /// **'e.g. Napa Extra 500mg Strip'**
  String get fieldProductNameHint;

  /// No description provided for @fieldSku.
  ///
  /// In en, this message translates to:
  /// **'SKU Code'**
  String get fieldSku;

  /// No description provided for @fieldSkuHint.
  ///
  /// In en, this message translates to:
  /// **'e.g. PHM-1042'**
  String get fieldSkuHint;

  /// No description provided for @fieldPhone.
  ///
  /// In en, this message translates to:
  /// **'Customer Phone (BD)'**
  String get fieldPhone;

  /// No description provided for @fieldPhoneHint.
  ///
  /// In en, this message translates to:
  /// **'01XXXXXXXXX'**
  String get fieldPhoneHint;

  /// No description provided for @fieldPrice.
  ///
  /// In en, this message translates to:
  /// **'Selling Price (BDT)'**
  String get fieldPrice;

  /// No description provided for @fieldPriceHint.
  ///
  /// In en, this message translates to:
  /// **'0.00'**
  String get fieldPriceHint;

  /// No description provided for @fieldCategory.
  ///
  /// In en, this message translates to:
  /// **'Retail Category'**
  String get fieldCategory;

  /// No description provided for @categoryPharmacy.
  ///
  /// In en, this message translates to:
  /// **'Pharmacy'**
  String get categoryPharmacy;

  /// No description provided for @categoryGrocery.
  ///
  /// In en, this message translates to:
  /// **'Grocery'**
  String get categoryGrocery;

  /// No description provided for @categoryElectronics.
  ///
  /// In en, this message translates to:
  /// **'Electronics'**
  String get categoryElectronics;

  /// No description provided for @categoryClothing.
  ///
  /// In en, this message translates to:
  /// **'Clothing'**
  String get categoryClothing;

  /// No description provided for @confirmResetTitle.
  ///
  /// In en, this message translates to:
  /// **'Reset Mock Preview?'**
  String get confirmResetTitle;

  /// No description provided for @confirmResetMessage.
  ///
  /// In en, this message translates to:
  /// **'This verifies the destructive confirmation dialog styling and keyboard/touch focus handling. No real database is modified.'**
  String get confirmResetMessage;

  /// No description provided for @validationSuccessBanner.
  ///
  /// In en, this message translates to:
  /// **'All fields validated cleanly.'**
  String get validationSuccessBanner;

  /// No description provided for @placeholderRouteTitle.
  ///
  /// In en, this message translates to:
  /// **'{section} — Foundation Ready'**
  String placeholderRouteTitle(String section);

  /// No description provided for @placeholderRouteBody.
  ///
  /// In en, this message translates to:
  /// **'Navigation route, RBAC guard hook, and responsive shell are wired. Real {section} persistence, business logic, and sync are intentionally deferred to later phases.'**
  String placeholderRouteBody(String section);

  /// No description provided for @backToDashboard.
  ///
  /// In en, this message translates to:
  /// **'Back to Dashboard'**
  String get backToDashboard;

  /// No description provided for @alertMinThreshold.
  ///
  /// In en, this message translates to:
  /// **'Min {value}'**
  String alertMinThreshold(String value);

  /// No description provided for @tableShowingCount.
  ///
  /// In en, this message translates to:
  /// **'Showing {count} of {total} mock rows'**
  String tableShowingCount(int count, int total);

  /// No description provided for @onboardingTitle.
  ///
  /// In en, this message translates to:
  /// **'Set Up Your Retail Business'**
  String get onboardingTitle;

  /// No description provided for @onboardingSubtitle.
  ///
  /// In en, this message translates to:
  /// **'All data stays locally in your encrypted SQLite database. Cloud sync can be added anytime later.'**
  String get onboardingSubtitle;

  /// No description provided for @onboardingStepBusiness.
  ///
  /// In en, this message translates to:
  /// **'1. Business Profile & Categories'**
  String get onboardingStepBusiness;

  /// No description provided for @onboardingStepStore.
  ///
  /// In en, this message translates to:
  /// **'2. First Store & Stock Policy'**
  String get onboardingStepStore;

  /// No description provided for @onboardingStepOwner.
  ///
  /// In en, this message translates to:
  /// **'3. Business Owner Account'**
  String get onboardingStepOwner;

  /// No description provided for @fieldBusinessName.
  ///
  /// In en, this message translates to:
  /// **'Business Name'**
  String get fieldBusinessName;

  /// No description provided for @fieldLegalName.
  ///
  /// In en, this message translates to:
  /// **'Legal / Mushak Name (Optional)'**
  String get fieldLegalName;

  /// No description provided for @fieldBinNumber.
  ///
  /// In en, this message translates to:
  /// **'VAT BIN Number (Optional)'**
  String get fieldBinNumber;

  /// No description provided for @fieldCategoriesLabel.
  ///
  /// In en, this message translates to:
  /// **'Select Business Categories (Multi-select)'**
  String get fieldCategoriesLabel;

  /// No description provided for @fieldStoreName.
  ///
  /// In en, this message translates to:
  /// **'Primary Store / Branch Name'**
  String get fieldStoreName;

  /// No description provided for @fieldStoreCode.
  ///
  /// In en, this message translates to:
  /// **'Branch Code'**
  String get fieldStoreCode;

  /// No description provided for @fieldOfflineStockMode.
  ///
  /// In en, this message translates to:
  /// **'Offline Stock Policy'**
  String get fieldOfflineStockMode;

  /// No description provided for @stockModeStrictTitle.
  ///
  /// In en, this message translates to:
  /// **'Strict Stock Mode'**
  String get stockModeStrictTitle;

  /// No description provided for @stockModeStrictDesc.
  ///
  /// In en, this message translates to:
  /// **'Prevents overselling by requiring online confirmation for tracked stock in multi-device setups.'**
  String get stockModeStrictDesc;

  /// No description provided for @stockModeAllocatedTitle.
  ///
  /// In en, this message translates to:
  /// **'Allocated Offline Stock Mode'**
  String get stockModeAllocatedTitle;

  /// No description provided for @stockModeAllocatedDesc.
  ///
  /// In en, this message translates to:
  /// **'Reserves dedicated stock quotas per register so cashiers can sell safely offline.'**
  String get stockModeAllocatedDesc;

  /// No description provided for @fieldFullName.
  ///
  /// In en, this message translates to:
  /// **'Full Name'**
  String get fieldFullName;

  /// No description provided for @fieldUsername.
  ///
  /// In en, this message translates to:
  /// **'Username'**
  String get fieldUsername;

  /// No description provided for @fieldPassword.
  ///
  /// In en, this message translates to:
  /// **'Password (min 6 chars)'**
  String get fieldPassword;

  /// No description provided for @fieldPinOptional.
  ///
  /// In en, this message translates to:
  /// **'Fast POS PIN (4–6 digits, optional)'**
  String get fieldPinOptional;

  /// No description provided for @actionCreateBusiness.
  ///
  /// In en, this message translates to:
  /// **'Create Business & Sign In'**
  String get actionCreateBusiness;

  /// No description provided for @loginTitle.
  ///
  /// In en, this message translates to:
  /// **'Sign In to HishabFlow'**
  String get loginTitle;

  /// No description provided for @loginSubtitle.
  ///
  /// In en, this message translates to:
  /// **'Select your business and sign in with password or fast staff PIN.'**
  String get loginSubtitle;

  /// No description provided for @loginSelectBusiness.
  ///
  /// In en, this message translates to:
  /// **'Business'**
  String get loginSelectBusiness;

  /// No description provided for @loginModePassword.
  ///
  /// In en, this message translates to:
  /// **'Password'**
  String get loginModePassword;

  /// No description provided for @loginModePin.
  ///
  /// In en, this message translates to:
  /// **'Fast Staff PIN'**
  String get loginModePin;

  /// No description provided for @loginActionSignIn.
  ///
  /// In en, this message translates to:
  /// **'Sign In'**
  String get loginActionSignIn;

  /// No description provided for @loginAddAnotherBusiness.
  ///
  /// In en, this message translates to:
  /// **'Create Another Business'**
  String get loginAddAnotherBusiness;

  /// No description provided for @navLockSwitchUser.
  ///
  /// In en, this message translates to:
  /// **'Lock / Switch Staff'**
  String get navLockSwitchUser;

  /// No description provided for @accessDeniedTitle.
  ///
  /// In en, this message translates to:
  /// **'Access Restricted by Role Policy'**
  String get accessDeniedTitle;

  /// No description provided for @accessDeniedBody.
  ///
  /// In en, this message translates to:
  /// **'Your current role ({role}) does not have permission ({permission}) to access this section.'**
  String accessDeniedBody(String role, String permission);

  /// No description provided for @settingsTabBusiness.
  ///
  /// In en, this message translates to:
  /// **'Business & Stores'**
  String get settingsTabBusiness;

  /// No description provided for @settingsTabStaffRoles.
  ///
  /// In en, this message translates to:
  /// **'Staff & Roles'**
  String get settingsTabStaffRoles;

  /// No description provided for @settingsTabAudit.
  ///
  /// In en, this message translates to:
  /// **'Audit Log'**
  String get settingsTabAudit;

  /// No description provided for @settingsTabLicense.
  ///
  /// In en, this message translates to:
  /// **'License'**
  String get settingsTabLicense;

  /// No description provided for @actionAddStore.
  ///
  /// In en, this message translates to:
  /// **'Add Store'**
  String get actionAddStore;

  /// No description provided for @actionAddStaff.
  ///
  /// In en, this message translates to:
  /// **'Add Staff Member'**
  String get actionAddStaff;

  /// No description provided for @actionNewCustomRole.
  ///
  /// In en, this message translates to:
  /// **'New Custom Role'**
  String get actionNewCustomRole;

  /// No description provided for @actionVerifyAuditChain.
  ///
  /// In en, this message translates to:
  /// **'Verify Hash Chain'**
  String get actionVerifyAuditChain;

  /// No description provided for @actionActivateLicense.
  ///
  /// In en, this message translates to:
  /// **'Activate License Key'**
  String get actionActivateLicense;

  /// No description provided for @actionTransferOwnership.
  ///
  /// In en, this message translates to:
  /// **'Transfer Ownership'**
  String get actionTransferOwnership;

  /// No description provided for @onboardingGoogleConnectTitle.
  ///
  /// In en, this message translates to:
  /// **'Google Account (Optional)'**
  String get onboardingGoogleConnectTitle;

  /// No description provided for @onboardingGoogleConnectSubtitle.
  ///
  /// In en, this message translates to:
  /// **'Link a Google account for fast sign-in, or continue completely offline in local-only mode.'**
  String get onboardingGoogleConnectSubtitle;

  /// No description provided for @actionConnectGoogle.
  ///
  /// In en, this message translates to:
  /// **'Connect Google Account'**
  String get actionConnectGoogle;

  /// No description provided for @actionSignInWithGoogle.
  ///
  /// In en, this message translates to:
  /// **'Sign in with Google'**
  String get actionSignInWithGoogle;

  /// No description provided for @actionChange.
  ///
  /// In en, this message translates to:
  /// **'Change'**
  String get actionChange;

  /// No description provided for @actionDisconnect.
  ///
  /// In en, this message translates to:
  /// **'Disconnect'**
  String get actionDisconnect;

  /// No description provided for @fieldBusinessPhoneOptional.
  ///
  /// In en, this message translates to:
  /// **'Business Phone (Optional)'**
  String get fieldBusinessPhoneOptional;

  /// No description provided for @fieldBusinessEmailOptional.
  ///
  /// In en, this message translates to:
  /// **'Business Email (Optional)'**
  String get fieldBusinessEmailOptional;

  /// No description provided for @fieldBusinessAddressOptional.
  ///
  /// In en, this message translates to:
  /// **'Business Address (Optional)'**
  String get fieldBusinessAddressOptional;

  /// No description provided for @fieldCurrency.
  ///
  /// In en, this message translates to:
  /// **'Currency'**
  String get fieldCurrency;

  /// No description provided for @fieldLanguage.
  ///
  /// In en, this message translates to:
  /// **'Default Language'**
  String get fieldLanguage;

  /// No description provided for @fieldStoreNameOptional.
  ///
  /// In en, this message translates to:
  /// **'Primary Store / Branch Name (Optional)'**
  String get fieldStoreNameOptional;

  /// No description provided for @fieldStoreCodeOptional.
  ///
  /// In en, this message translates to:
  /// **'Branch Code (Optional)'**
  String get fieldStoreCodeOptional;

  /// No description provided for @fieldStorePhoneOptional.
  ///
  /// In en, this message translates to:
  /// **'Store Phone (Optional)'**
  String get fieldStorePhoneOptional;

  /// No description provided for @fieldStoreAddressOptional.
  ///
  /// In en, this message translates to:
  /// **'Store Address (Optional)'**
  String get fieldStoreAddressOptional;

  /// No description provided for @fieldSkipStoreDetails.
  ///
  /// In en, this message translates to:
  /// **'Skip branch details for now (create default Main Store)'**
  String get fieldSkipStoreDetails;

  /// No description provided for @onboardingStepStaffDevice.
  ///
  /// In en, this message translates to:
  /// **'4. Terminal Device & Optional Staff'**
  String get onboardingStepStaffDevice;

  /// No description provided for @fieldDeviceNameOptional.
  ///
  /// In en, this message translates to:
  /// **'This Terminal / Device Name (Optional)'**
  String get fieldDeviceNameOptional;

  /// No description provided for @actionAddInitialStaff.
  ///
  /// In en, this message translates to:
  /// **'Add Staff Member (Optional)'**
  String get actionAddInitialStaff;

  /// No description provided for @onboardingOwnerOnlyHint.
  ///
  /// In en, this message translates to:
  /// **'Owner-only setup active. You can add staff anytime later in Settings.'**
  String get onboardingOwnerOnlyHint;

  /// No description provided for @actionEditBusinessProfile.
  ///
  /// In en, this message translates to:
  /// **'Edit Profile'**
  String get actionEditBusinessProfile;

  /// No description provided for @actionRenameDevice.
  ///
  /// In en, this message translates to:
  /// **'Edit / Assign'**
  String get actionRenameDevice;

  /// No description provided for @actionRevokeDevice.
  ///
  /// In en, this message translates to:
  /// **'Revoke'**
  String get actionRevokeDevice;

  /// No description provided for @sectionRegisteredDevices.
  ///
  /// In en, this message translates to:
  /// **'Registered Terminals / Devices'**
  String get sectionRegisteredDevices;

  /// No description provided for @sectionConnectedGoogle.
  ///
  /// In en, this message translates to:
  /// **'Connected Google Account'**
  String get sectionConnectedGoogle;

  /// No description provided for @languageEnglish.
  ///
  /// In en, this message translates to:
  /// **'English'**
  String get languageEnglish;

  /// No description provided for @languageBangla.
  ///
  /// In en, this message translates to:
  /// **'বাংলা (Bangla)'**
  String get languageBangla;

  /// No description provided for @inventoryTitle.
  ///
  /// In en, this message translates to:
  /// **'Product & Inventory Management'**
  String get inventoryTitle;

  /// No description provided for @inventoryTabCatalog.
  ///
  /// In en, this message translates to:
  /// **'Catalog & Stock'**
  String get inventoryTabCatalog;

  /// No description provided for @inventoryTabAlerts.
  ///
  /// In en, this message translates to:
  /// **'Low Stock & Expiry'**
  String get inventoryTabAlerts;

  /// No description provided for @inventoryTabMovements.
  ///
  /// In en, this message translates to:
  /// **'Stock History'**
  String get inventoryTabMovements;

  /// No description provided for @inventoryTabSetup.
  ///
  /// In en, this message translates to:
  /// **'Units & Metadata'**
  String get inventoryTabSetup;

  /// No description provided for @inventoryActionAddProduct.
  ///
  /// In en, this message translates to:
  /// **'Add Product'**
  String get inventoryActionAddProduct;

  /// No description provided for @inventoryActionScanBarcode.
  ///
  /// In en, this message translates to:
  /// **'Scan / Lookup'**
  String get inventoryActionScanBarcode;

  /// No description provided for @inventoryActionImportExport.
  ///
  /// In en, this message translates to:
  /// **'Excel / CSV'**
  String get inventoryActionImportExport;

  /// No description provided for @inventoryActionTransferStock.
  ///
  /// In en, this message translates to:
  /// **'Transfer Stock'**
  String get inventoryActionTransferStock;

  /// No description provided for @inventoryActionAdjustStock.
  ///
  /// In en, this message translates to:
  /// **'Adjust Stock'**
  String get inventoryActionAdjustStock;

  /// No description provided for @inventorySearchHint.
  ///
  /// In en, this message translates to:
  /// **'Search name, SKU, brand, barcode or generic...'**
  String get inventorySearchHint;

  /// No description provided for @inventoryLowStockOnly.
  ///
  /// In en, this message translates to:
  /// **'Low Stock Only'**
  String get inventoryLowStockOnly;

  /// No description provided for @inventoryActiveOnly.
  ///
  /// In en, this message translates to:
  /// **'Active Only'**
  String get inventoryActiveOnly;

  /// No description provided for @inventoryAllStores.
  ///
  /// In en, this message translates to:
  /// **'All Assigned Stores'**
  String get inventoryAllStores;

  /// No description provided for @inventoryNoProductsTitle.
  ///
  /// In en, this message translates to:
  /// **'No products in this view'**
  String get inventoryNoProductsTitle;

  /// No description provided for @inventoryNoProductsBody.
  ///
  /// In en, this message translates to:
  /// **'Add a product manually, scan a barcode, or import from Excel/CSV to start managing store stock.'**
  String get inventoryNoProductsBody;
}

class _AppLocalizationsDelegate
    extends LocalizationsDelegate<AppLocalizations> {
  const _AppLocalizationsDelegate();

  @override
  Future<AppLocalizations> load(Locale locale) {
    return SynchronousFuture<AppLocalizations>(lookupAppLocalizations(locale));
  }

  @override
  bool isSupported(Locale locale) =>
      <String>['bn', 'en'].contains(locale.languageCode);

  @override
  bool shouldReload(_AppLocalizationsDelegate old) => false;
}

AppLocalizations lookupAppLocalizations(Locale locale) {
  // Lookup logic when only language code is specified.
  switch (locale.languageCode) {
    case 'bn':
      return AppLocalizationsBn();
    case 'en':
      return AppLocalizationsEn();
  }

  throw FlutterError(
    'AppLocalizations.delegate failed to load unsupported locale "$locale". This is likely '
    'an issue with the localizations generation tool. Please file an issue '
    'on GitHub with a reproducible sample app and the gen-l10n configuration '
    'that was used.',
  );
}
