// ignore: unused_import
import 'package:intl/intl.dart' as intl;

import 'app_localizations.dart';

// ignore_for_file: type=lint

/// The translations for Bengali Bangla (`bn`).
class AppLocalizationsBn extends AppLocalizations {
  AppLocalizationsBn([String locale = 'bn']) : super(locale);

  @override
  String get appName => 'হিসাবফ্লো';

  @override
  String get prototypeBannerTitle =>
      'ফেজ ২ টেন্যান্সি সক্রিয় · বিক্রয় ও ইনভেন্টরি সূচক মক প্রিভিউ';

  @override
  String get prototypeBannerSubtitle =>
      'ব্যবসা, স্টাফ ও আরবিএসি, অডিট লগ এবং লাইসেন্স এনক্রিপ্টেড SQLite-এ সংরক্ষিত হয়। বাস্তব বিক্রয়, ইনভেন্টরি ও ক্লাউড সিঙ্ক পরবর্তী ধাপে যুক্ত হবে।';

  @override
  String get navDashboard => 'ড্যাশবোর্ড';

  @override
  String get navPos => 'পিওএস';

  @override
  String get navInventory => 'ইনভেন্টরি';

  @override
  String get navParties => 'গ্রাহক ও সরবরাহকারী';

  @override
  String get navReports => 'রিপোর্ট';

  @override
  String get navSettings => 'সেটিংস';

  @override
  String get navMore => 'আরও';

  @override
  String get navCollapseSidebar => 'সাইডবার ছোট করুন';

  @override
  String get navExpandSidebar => 'সাইডবার বড় করুন';

  @override
  String get syncStatusMock => 'লোকাল প্রোটোটাইপ (মক)';

  @override
  String get syncPendingZero => '০ অপেক্ষমাণ';

  @override
  String get storeSelectorLabel => 'সক্রিয় শাখা';

  @override
  String get storeDhanmondi => 'ধানমন্ডি ফ্ল্যাগশিপ';

  @override
  String get storeMirpur => 'মিরপুর-১০ শাখা';

  @override
  String get storeChattogram => 'চট্টগ্রাম জিইসি';

  @override
  String get roleOwnerLabel => 'ব্যবসার মালিক';

  @override
  String get languageToggleLabel => 'English';

  @override
  String get previewStateLabel => 'UI অবস্থা';

  @override
  String get previewStateNormal => 'ডেটা';

  @override
  String get previewStateLoading => 'লোডিং';

  @override
  String get previewStateEmpty => 'খালি';

  @override
  String get previewStateError => 'ত্রুটি';

  @override
  String get actionQuickProductCheck => 'ফর্ম যাচাই করুন';

  @override
  String get actionSampleDialog => 'নিশ্চিতকরণ ডায়ালগ';

  @override
  String get actionRefreshMock => 'মক ডেটা রিফ্রেশ';

  @override
  String get actionRetry => 'আবার চেষ্টা করুন';

  @override
  String get actionCancel => 'বাতিল';

  @override
  String get actionConfirm => 'নিশ্চিত করুন';

  @override
  String get actionSave => 'সংরক্ষণ';

  @override
  String get actionReset => 'রিসেট';

  @override
  String get kpiTodaySales => 'আজকের বিক্রয় (মক)';

  @override
  String get kpiInvoicesCount => 'মোট চালান (মক)';

  @override
  String get kpiLowStockAlerts => 'কম স্টক সতর্কতা (মক)';

  @override
  String get kpiCustomerDue => 'বাকি পাওনা (মক)';

  @override
  String get kpiTrendToday => 'গতকালের তুলনায় +১২.৪%';

  @override
  String get kpiAvgTicket => 'গড় বিল ৳১,০১৫';

  @override
  String get kpiNeedsReorder => '৪টি পণ্য অর্ডার প্রয়োজন';

  @override
  String get kpiAcrossCustomers => '১৯ জন গ্রাহকের কাছে';

  @override
  String get sectionPaymentMix => 'পেমেন্ট মাধ্যম বিন্যাস (মক)';

  @override
  String get sectionRecentSales => 'সাম্প্রতিক মক লেনদেন';

  @override
  String get sectionStockAlerts => 'মক স্টক ও মেয়াদ সতর্কতা';

  @override
  String get paymentCash => 'নগদ';

  @override
  String get paymentBkash => 'বিকাশ / এমএফএস';

  @override
  String get paymentCard => 'কার্ড';

  @override
  String get paymentDue => 'গ্রাহক বাকি';

  @override
  String get colInvoice => 'চালান';

  @override
  String get colCustomer => 'গ্রাহক';

  @override
  String get colStore => 'শাখা';

  @override
  String get colMethod => 'মাধ্যম';

  @override
  String get colAmount => 'পরিমাণ';

  @override
  String get colStatus => 'সিঙ্ক অবস্থা';

  @override
  String get colSku => 'এসকেইউ';

  @override
  String get colProduct => 'পণ্য';

  @override
  String get colCategory => 'বিভাগ';

  @override
  String get colStock => 'মজুত';

  @override
  String get colThreshold => 'সর্বনিম্ন স্তর';

  @override
  String get statusLocalOnly => 'শুধু লোকাল';

  @override
  String get statusPendingSync => 'সিঙ্ক বাকি';

  @override
  String get statusConfirmed => 'নিশ্চিত (মক)';

  @override
  String get statusConflict => 'সংঘাত';

  @override
  String get searchTransactionsHint => 'চালান, গ্রাহক বা এসকেইউ খুঁজুন...';

  @override
  String get emptyDashboardTitle => 'এখনও কোনো ড্যাশবোর্ড তথ্য নেই';

  @override
  String get emptyDashboardMessage =>
      'ডেটা অবস্থায় ফিরে যান অথবা পরবর্তী ধাপে লেনদেন শুরু করুন।';

  @override
  String get errorDashboardTitle => 'ড্যাশবোর্ড প্রিভিউ লোড করা যায়নি';

  @override
  String get errorDashboardMessage =>
      'বিভিন্ন স্ক্রিনে ত্রুটি অবস্থা ও পুনঃচেষ্টা যাচাইয়ের জন্য সিমুলেটেড ত্রুটি।';

  @override
  String get loadingDashboardLabel => 'হিসাবফ্লো শাখার সারসংক্ষেপ লোড হচ্ছে...';

  @override
  String get formModalTitle => 'ফাউন্ডেশন ফর্ম ও ভ্যালিডেশন পরীক্ষা';

  @override
  String get formModalSubtitle =>
      'ডেস্কটপ/ট্যাবলেটে ডায়ালগ এবং ফোনে বটম শিট আচরণ যাচাই করে।';

  @override
  String get fieldProductName => 'পণ্যের নাম';

  @override
  String get fieldProductNameHint => 'যেমন: নাপা এক্সট্রা ৫০০ মিগ্রা স্ট্রিপ';

  @override
  String get fieldSku => 'এসকেইউ কোড';

  @override
  String get fieldSkuHint => 'যেমন: PHM-1042';

  @override
  String get fieldPhone => 'গ্রাহকের মোবাইল (বাংলাদেশ)';

  @override
  String get fieldPhoneHint => '01XXXXXXXXX';

  @override
  String get fieldPrice => 'বিক্রয় মূল্য (টাকা)';

  @override
  String get fieldPriceHint => '0.00';

  @override
  String get fieldCategory => 'ব্যবসার ধরন';

  @override
  String get categoryPharmacy => 'ফার্মেসি';

  @override
  String get categoryGrocery => 'মুদি দোকান';

  @override
  String get categoryElectronics => 'ইলেকট্রনিক্স';

  @override
  String get categoryClothing => 'পোশাক';

  @override
  String get confirmResetTitle => 'মক প্রিভিউ রিসেট করবেন?';

  @override
  String get confirmResetMessage =>
      'এটি ধ্বংসাত্মক নিশ্চিতকরণ ডায়ালগ এবং ফোকাস হ্যান্ডলিং যাচাই করে। কোনো বাস্তব ডেটা পরিবর্তিত হবে না।';

  @override
  String get validationSuccessBanner => 'সবগুলো ঘর সঠিকভাবে যাচাই হয়েছে।';

  @override
  String placeholderRouteTitle(String section) {
    return '$section — ফাউন্ডেশন প্রস্তুত';
  }

  @override
  String placeholderRouteBody(String section) {
    return 'নেভিগেশন রুট, আরবিএসি গার্ড এবং রেসপন্সিভ শেল যুক্ত হয়েছে। বাস্তব $section যুক্তি পরবর্তী ধাপে তৈরি হবে।';
  }

  @override
  String get backToDashboard => 'ড্যাশবোর্ডে ফিরুন';

  @override
  String alertMinThreshold(String value) {
    return 'সর্বনিম্ন $value';
  }

  @override
  String tableShowingCount(int count, int total) {
    return 'মোট $totalটির মধ্যে $countটি মক সারি';
  }

  @override
  String get onboardingTitle => 'আপনার ব্যবসা সেটআপ করুন';

  @override
  String get onboardingSubtitle =>
      'সব তথ্য আপনার এনক্রিপ্টেড SQLite ডেটাবেসে নিরাপদে থাকবে। ক্লাউড সিঙ্ক পরেও যুক্ত করা যাবে।';

  @override
  String get onboardingStepBusiness => '১. ব্যবসার তথ্য ও ধরন';

  @override
  String get onboardingStepStore => '২. প্রথম শাখা ও স্টক নীতি';

  @override
  String get onboardingStepOwner => '৩. ব্যবসার মালিক অ্যাকাউন্ট';

  @override
  String get fieldBusinessName => 'প্রতিষ্ঠানের নাম';

  @override
  String get fieldLegalName => 'আইনি / মূসক নাম (ঐচ্ছিক)';

  @override
  String get fieldBinNumber => 'ভ্যাট বিআইএন নম্বর (ঐচ্ছিক)';

  @override
  String get fieldCategoriesLabel => 'ব্যবসার ধরন নির্বাচন করুন (একাধিক সম্ভব)';

  @override
  String get fieldStoreName => 'প্রধান শাখার নাম';

  @override
  String get fieldStoreCode => 'শাখা কোড';

  @override
  String get fieldOfflineStockMode => 'অফলাইন স্টক নীতি';

  @override
  String get stockModeStrictTitle => 'স্ট্রিক্ট স্টক মোড';

  @override
  String get stockModeStrictDesc =>
      'মাল্টি-ডিভাইসে অতিরিক্ত বিক্রি রোধে ট্র্যাকড স্টকের জন্য অনলাইন নিশ্চিতকরণ প্রয়োজন।';

  @override
  String get stockModeAllocatedTitle => 'বরাদ্দকৃত অফলাইন স্টক মোড';

  @override
  String get stockModeAllocatedDesc =>
      'প্রতিটি কাউন্টারে নির্দিষ্ট স্টক কোটা বরাদ্দ রেখে অফলাইনে নিরাপদ বিক্রয়।';

  @override
  String get fieldFullName => 'পূর্ণ নাম';

  @override
  String get fieldUsername => 'ইউজারনেম';

  @override
  String get fieldPassword => 'পাসওয়ার্ড (কমপক্ষে ৬ অক্ষর)';

  @override
  String get fieldPinOptional => 'দ্রুত পিওএস পিন (৪–৬ সংখ্যা, ঐচ্ছিক)';

  @override
  String get actionCreateBusiness => 'ব্যবসা তৈরি ও সাইন ইন করুন';

  @override
  String get loginTitle => 'হিসাবফ্লোতে সাইন ইন করুন';

  @override
  String get loginSubtitle =>
      'ব্যবসা নির্বাচন করে পাসওয়ার্ড বা দ্রুত পিন দিয়ে প্রবেশ করুন।';

  @override
  String get loginSelectBusiness => 'ব্যবসা';

  @override
  String get loginModePassword => 'পাসওয়ার্ড';

  @override
  String get loginModePin => 'দ্রুত স্টাফ পিন';

  @override
  String get loginActionSignIn => 'সাইন ইন';

  @override
  String get loginAddAnotherBusiness => 'নতুন ব্যবসা যুক্ত করুন';

  @override
  String get navLockSwitchUser => 'লক / স্টাফ পরিবর্তন';

  @override
  String get accessDeniedTitle => 'ভূমিকা নীতি অনুযায়ী প্রবেশ সীমিত';

  @override
  String accessDeniedBody(String role, String permission) {
    return 'আপনার বর্তমান ভূমিকা ($role) এই অংশের ($permission) অনুমতির অধিকারী নয়।';
  }

  @override
  String get settingsTabBusiness => 'ব্যবসা ও শাখা';

  @override
  String get settingsTabStaffRoles => 'স্টাফ ও রোল';

  @override
  String get settingsTabAudit => 'অডিট লগ';

  @override
  String get settingsTabLicense => 'লাইসেন্স';

  @override
  String get actionAddStore => 'নতুন শাখা';

  @override
  String get actionAddStaff => 'স্টাফ যুক্ত করুন';

  @override
  String get actionNewCustomRole => 'কাস্টম রোল';

  @override
  String get actionVerifyAuditChain => 'হ্যাশ চেইন যাচাই';

  @override
  String get actionActivateLicense => 'লাইসেন্স সক্রিয় করুন';

  @override
  String get actionTransferOwnership => 'মালিকানা হস্তান্তর';

  @override
  String get onboardingGoogleConnectTitle => 'গুগল অ্যাকাউন্ট (ঐচ্ছিক)';

  @override
  String get onboardingGoogleConnectSubtitle =>
      'দ্রুত সাইন ইন-এর জন্য গুগল সংযুক্ত করুন অথবা ইন্টারনেট ছাড়াই লোকাল-অনলি মোডে চালিয়ে যান।';

  @override
  String get actionConnectGoogle => 'গুগল অ্যাকাউন্ট সংযুক্ত করুন';

  @override
  String get actionSignInWithGoogle => 'গুগল দিয়ে সাইন ইন';

  @override
  String get actionChange => 'পরিবর্তন';

  @override
  String get actionDisconnect => 'বিচ্ছিন্ন করুন';

  @override
  String get fieldBusinessPhoneOptional => 'প্রতিষ্ঠানের ফোন (ঐচ্ছিক)';

  @override
  String get fieldBusinessEmailOptional => 'প্রতিষ্ঠানের ইমেইল (ঐচ্ছিক)';

  @override
  String get fieldBusinessAddressOptional => 'প্রতিষ্ঠানের ঠিকানা (ঐচ্ছিক)';

  @override
  String get fieldCurrency => 'মুদ্রা';

  @override
  String get fieldLanguage => 'ডিফল্ট ভাষা';

  @override
  String get fieldStoreNameOptional => 'প্রধান শাখার নাম (ঐচ্ছিক)';

  @override
  String get fieldStoreCodeOptional => 'শাখা কোড (ঐচ্ছিক)';

  @override
  String get fieldStorePhoneOptional => 'শাখার ফোন (ঐচ্ছিক)';

  @override
  String get fieldStoreAddressOptional => 'শাখার ঠিকানা (ঐচ্ছিক)';

  @override
  String get fieldSkipStoreDetails =>
      'এখন শাখার তথ্য এড়িয়ে যান (ডিফল্ট মেইন স্টোর তৈরি হবে)';

  @override
  String get onboardingStepStaffDevice => '৪. ডিভাইস ও ঐচ্ছিক স্টাফ';

  @override
  String get fieldDeviceNameOptional => 'এই ডিভাইস / টার্মিনালের নাম (ঐচ্ছিক)';

  @override
  String get actionAddInitialStaff => 'এখনই স্টাফ যুক্ত করুন (ঐচ্ছিক)';

  @override
  String get onboardingOwnerOnlyHint =>
      'শুধু মালিক সেটআপ সক্রিয়। পরে সেটিংস থেকে যেকোনো সময় স্টাফ যুক্ত করতে পারবেন।';

  @override
  String get actionEditBusinessProfile => 'প্রোফাইল সম্পাদনা';

  @override
  String get actionRenameDevice => 'নাম / শাখা পরিবর্তন';

  @override
  String get actionRevokeDevice => 'বাতিল করুন';

  @override
  String get sectionRegisteredDevices => 'নিবন্ধিত টার্মিনাল / ডিভাইস';

  @override
  String get sectionConnectedGoogle => 'সংযুক্ত গুগল অ্যাকাউন্ট';

  @override
  String get languageEnglish => 'ইংরেজি (English)';

  @override
  String get languageBangla => 'বাংলা';

  @override
  String get inventoryTitle => 'পণ্য ও ইনভেন্টরি ব্যবস্থাপনা';

  @override
  String get inventoryTabCatalog => 'পণ্য ও মজুত';

  @override
  String get inventoryTabAlerts => 'কম স্টক ও মেয়াদ';

  @override
  String get inventoryTabMovements => 'মজুতের ইতিহাস';

  @override
  String get inventoryTabSetup => 'একক ও তথ্য';

  @override
  String get inventoryActionAddProduct => 'নতুন পণ্য';

  @override
  String get inventoryActionScanBarcode => 'স্ক্যান / খুঁজুন';

  @override
  String get inventoryActionImportExport => 'এক্সেল / সিএসভি';

  @override
  String get inventoryActionTransferStock => 'শাখা স্থানান্তর';

  @override
  String get inventoryActionAdjustStock => 'স্টক সমন্বয়';

  @override
  String get inventorySearchHint =>
      'নাম, এসকেইউ, ব্র্যান্ড বা বারকোড খুঁজুন...';

  @override
  String get inventoryLowStockOnly => 'শুধু কম স্টক';

  @override
  String get inventoryActiveOnly => 'শুধু সক্রিয়';

  @override
  String get inventoryAllStores => 'সব শাখা';

  @override
  String get inventoryNoProductsTitle => 'এই তালিকায় কোনো পণ্য নেই';

  @override
  String get inventoryNoProductsBody =>
      'হাতে পণ্য যুক্ত করুন, বারকোড স্ক্যান করুন অথবা এক্সেল/সিএসভি থেকে ইমপোর্ট করুন।';
}
