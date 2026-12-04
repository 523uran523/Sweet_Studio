import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:provider/provider.dart';
import 'core/notifications_core.dart';
import 'features/onboarding_screen.dart';
import 'features/shell_screen.dart';
import 'state/studio_store.dart';
import 'theme/soft_atelier.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  await LocalReminderService.instance.init();
  runApp(const SweetStudioBootstrapApp());
}

/// Keeps startup failures visible without resetting or replacing local data.
class SweetStudioBootstrapApp extends StatefulWidget {
  const SweetStudioBootstrapApp({super.key, this.loadStore = StudioStore.bootstrap});

  final Future<StudioStore> Function() loadStore;

  @override
  State<SweetStudioBootstrapApp> createState() => _SweetStudioBootstrapAppState();
}

class _SweetStudioBootstrapAppState extends State<SweetStudioBootstrapApp> {
  late Future<StudioStore> _store;

  @override
  void initState() {
    super.initState();
    _store = Future.sync(widget.loadStore);
  }

  @override
  Widget build(BuildContext context) => FutureBuilder<StudioStore>(
        future: _store,
        builder: (context, snapshot) {
          if (snapshot.hasData) return SweetStudioPersonalApp(store: snapshot.data!);
          return MaterialApp(
            title: 'SweetStudio',
            debugShowCheckedModeBanner: false,
            locale: const Locale('ru', 'RU'),
            supportedLocales: const [Locale('ru', 'RU'), Locale('en', 'US')],
            localizationsDelegates: const [
              GlobalMaterialLocalizations.delegate,
              GlobalWidgetsLocalizations.delegate,
              GlobalCupertinoLocalizations.delegate,
            ],
            theme: buildAtelierTheme(paletteForIndex(0)),
            home: Scaffold(
              body: SafeArea(
                child: Center(
                  child: Padding(
                    padding: const EdgeInsets.all(24),
                    child: snapshot.hasError
                        ? SingleChildScrollView(child: Column(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              const Icon(Icons.error_outline, size: 48),
                              const SizedBox(height: 16),
                              const Text('Не удалось открыть данные приложения',
                                  textAlign: TextAlign.center,
                                  style: TextStyle(fontSize: 20, fontWeight: FontWeight.w700)),
                              const SizedBox(height: 12),
                              Text(
                                snapshot.error is UnfinishedRestoreException
                                    ? snapshot.error.toString()
                                    : 'Повторите запуск. Если ошибка сохранится, не удаляйте приложение и его данные: они могут храниться только на этом устройстве.',
                                textAlign: TextAlign.center,
                              ),
                              const SizedBox(height: 20),
                              FilledButton(
                                onPressed: () => setState(() {
                                  _store = Future.sync(widget.loadStore);
                                }),
                                child: const Text('Повторить'),
                              ),
                            ],
                          ))
                        : const CircularProgressIndicator(),
                  ),
                ),
              ),
            ),
          );
        },
      );
}

class SweetStudioPersonalApp extends StatelessWidget {
  const SweetStudioPersonalApp({super.key, required this.store});

  final StudioStore store;

  @override
  Widget build(BuildContext context) {
    return ChangeNotifierProvider<StudioStore>.value(
      value: store,
      child: Consumer<StudioStore>(
        builder: (context, store, _) {
          final palette = paletteForIndex(store.profile.themeIndex);
          return MaterialApp(
            title: 'SweetStudio',
            debugShowCheckedModeBanner: false,
            locale: const Locale('ru', 'RU'),
            supportedLocales: const [
              Locale('ru', 'RU'),
              Locale('en', 'US'),
            ],
            localizationsDelegates: const [
              GlobalMaterialLocalizations.delegate,
              GlobalWidgetsLocalizations.delegate,
              GlobalCupertinoLocalizations.delegate,
            ],
            theme: buildAtelierTheme(palette),
            home: store.profile.onboardingCompleted
                ? const ShellScreen()
                : const OnboardingScreen(),
          );
        },
      ),
    );
  }
}
