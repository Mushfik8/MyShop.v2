import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:material_ui/material_ui.dart';

import 'app/app.dart';
import 'core/state/app_provider_observer.dart';

void main() {
  WidgetsFlutterBinding.ensureInitialized();
  LucideIcons.forceCompileTimeTreeShaking();

  runApp(
    const ProviderScope(
      observers: <ProviderObserver>[AppProviderObserver()],
      child: HishabFlowApp(),
    ),
  );
}
