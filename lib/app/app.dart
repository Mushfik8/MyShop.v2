import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../core/design_system/design_system.dart';
import '../core/l10n/app_localizations.dart';
import '../core/state/app_session_provider.dart';
import 'router/app_router.dart';

class HishabFlowApp extends ConsumerWidget {
  const HishabFlowApp({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final router = ref.watch(appRouterProvider);
    final locale = ref.watch(
      appSessionProvider.select((session) => session.locale),
    );

    return MaterialApp.router(
      debugShowCheckedModeBanner: false,
      title: 'HishabFlow',
      theme: HishabTheme.light(),
      locale: locale,
      supportedLocales: AppLocalizations.supportedLocales,
      localizationsDelegates: AppLocalizations.localizationsDelegates,
      routerConfig: router,
    );
  }
}
