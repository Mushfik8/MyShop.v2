import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

/// Diagnostic observer for Riverpod state containers.
/// Logs unhandled provider failures explicitly without suppressing errors.
base class AppProviderObserver extends ProviderObserver {
  const AppProviderObserver();

  @override
  void providerDidFail(
    ProviderObserverContext context,
    Object error,
    StackTrace stackTrace,
  ) {
    debugPrint(
      '[RiverpodError] provider=${context.provider.name ?? context.provider.runtimeType} '
      'error=$error\n$stackTrace',
    );
  }
}
