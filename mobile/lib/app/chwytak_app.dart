import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../core/config/app_assets.dart';
import '../core/theme/app_colors.dart';
import '../core/theme/app_theme.dart';
import 'app_router.dart';
import 'providers.dart';

class ChwytakApp extends ConsumerWidget {
  const ChwytakApp({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final appState = ref.watch(appControllerProvider);
    ref.watch(syncCoordinatorProvider);
    final router = ref.watch(routerProvider);
    return MaterialApp.router(
      title: 'Chwytak',
      builder: (context, child) => _LaunchTransition(child: child!),
      debugShowCheckedModeBanner: false,
      theme: AppTheme.light(),
      darkTheme: AppTheme.dark(),
      themeMode: appState.themeMode,
      routerConfig: router,
      locale: const Locale('pl', 'PL'),
      supportedLocales: const [Locale('pl', 'PL'), Locale('en', 'US')],
      localizationsDelegates: GlobalMaterialLocalizations.delegates,
    );
  }
}

class _LaunchTransition extends StatelessWidget {
  const _LaunchTransition({required this.child});
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final reduceMotion = MediaQuery.disableAnimationsOf(context);
    return Stack(
      fit: StackFit.expand,
      children: [
        child,
        IgnorePointer(
          child: TweenAnimationBuilder<double>(
            tween: Tween(begin: reduceMotion ? 1.0 : 0.0, end: 1),
            duration: reduceMotion
                ? Duration.zero
                : const Duration(milliseconds: 540),
            child: Image.asset(
              AppAssets.brandMark,
              width: 168,
              excludeFromSemantics: true,
            ),
            builder: (context, value, mark) {
              if (value == 1) return const SizedBox.shrink();
              return Opacity(
                opacity:
                    1 -
                    const Interval(
                      .35,
                      1,
                      curve: Curves.easeInOut,
                    ).transform(value),
                child: ColoredBox(
                  color: AppColors.launchBackground,
                  child: Center(
                    child: Transform.scale(scale: 1 + .14 * value, child: mark),
                  ),
                ),
              );
            },
          ),
        ),
      ],
    );
  }
}
