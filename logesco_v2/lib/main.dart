import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:get/get.dart';
import 'package:get_storage/get_storage.dart';
import 'core/bindings/initial_bindings.dart';
import 'core/routes/app_pages.dart';
import 'core/config/app_config.dart';
import 'core/services/app_initialization_service.dart';
import 'core/services/backend_service.dart' if (dart.library.html) 'core/services/backend_service_stub.dart';
import 'core/utils/app_logger.dart';
import 'core/utils/error_handler.dart';
import 'core/translations/app_translations.dart';
import 'shared/themes/app_theme.dart';
import 'core/utils/snackbar_helper.dart';

void main() async {
  WidgetsFlutterBinding.ensureInitialized();

  await AppLogger.initialize();
  AppLogger.info('Application LOGESCO v2 starting...');

  await GetStorage.init();
  AppLogger.info('GetStorage initialized');

  // Adresse du serveur choisie par l'utilisateur (web, mobile, poste client) : relue avant toute connexion
  await AppConfig.loadSavedServer();

  // Démarre le backend embarqué en arrière-plan — ne bloque PAS runApp()
  // L'UI s'affiche immédiatement ; la SplashPage attend le /health en parallèle
  if (!AppConfig.isClientMode && !kIsWeb) {
    final backendService = BackendService();
    // Callback déclenché quand le backend se relance après une panne silencieuse
    backendService.onBackendRestored = () {
      try {
        SnackbarHelper.success(
          'Service restauré',
          title: 'main_connexion_retablie'.tr,
          duration: const Duration(seconds: 3),
        );
      } catch (_) {}
    };
    backendService.initialize().then((started) {
      AppLogger.info(started ? 'Backend service started successfully' : 'Backend service failed to start - running in offline mode');
    });
    WidgetsBinding.instance.addObserver(_AppLifecycleObserver(backendService));
  } else {
    AppLogger.info('Mode client — backend embarqué ignoré');
  }

  AppLogger.cleanupOldLogs(); // non-bloquant

  FlutterError.onError = (FlutterErrorDetails details) {
    AppLogger.error(
      'Flutter Error: ${details.exception}',
      error: details.exception,
      stackTrace: details.stack,
    );
  };

  AppLogger.info('Application LOGESCO v2 started successfully');
  runApp(const LogescoApp());
}

/// Gère le cycle de vie de l'app en mode serveur embarqué.
/// - detached → arrêt propre du backend
/// - resume   → vérification silencieuse + redémarrage automatique si mort
class _AppLifecycleObserver extends WidgetsBindingObserver {
  final BackendService _backend;
  bool _isRestarting = false;

  _AppLifecycleObserver(this._backend);

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.detached) {
      _backend.stop();
    } else if (state == AppLifecycleState.resumed) {
      _checkAndRestoreBackend();
    }
  }

  Future<void> _checkAndRestoreBackend() async {
    if (_isRestarting) return;

    // Attendre un court instant que le réseau soit restauré après la veille
    await Future.delayed(const Duration(seconds: 1));

    final healthy = await _backend.checkHealth();
    if (healthy) {
      _backend.markRunning();
      AppLogger.info('Backend OK après resume');
      return;
    }

    // Backend mort → relance silencieuse
    _isRestarting = true;
    AppLogger.warning('Backend inaccessible après resume — relance automatique...');

    try {
      final ok = await _backend.restart();
      if (ok) {
        AppLogger.info('Backend relancé avec succès après resume');
      } else {
        AppLogger.error('Échec relance backend après resume');
      }
    } finally {
      _isRestarting = false;
    }
  }
}

/// Application principale LOGESCO v2
class LogescoApp extends StatelessWidget {
  const LogescoApp({super.key});

  @override
  Widget build(BuildContext context) {
    final storage = GetStorage();
    final savedLanguage = storage.read('app_language') ?? 'fr';

    Locale locale;
    switch (savedLanguage) {
      case 'en':
        locale = const Locale('en', 'US');
        break;
      case 'es':
        locale = const Locale('es', 'ES');
        break;
      case 'fr':
      default:
        locale = const Locale('fr', 'FR');
        break;
    }

    return GetMaterialApp(
      title: 'LOGESCO v2',
      debugShowCheckedModeBanner: false,
      theme: AppTheme.lightTheme,
      scaffoldMessengerKey: rootScaffoldMessengerKey,
      translations: AppTranslations(),
      locale: locale,
      fallbackLocale: AppTranslations.fallbackLocale,
      localizationsDelegates: const [
        GlobalMaterialLocalizations.delegate,
        GlobalWidgetsLocalizations.delegate,
        GlobalCupertinoLocalizations.delegate,
      ],
      supportedLocales: AppTranslations.supportedLocales,
      initialRoute: AppConfig.initialRoute,
      getPages: AppPages.pages,
      initialBinding: InitialBindings(),
      defaultTransition: Transition.fadeIn,
      transitionDuration: const Duration(milliseconds: 300),
      unknownRoute: GetPage(
        name: '/not-found',
        page: () => Scaffold(
          body: Center(child: Text('page_not_found'.tr)),
        ),
      ),
      onInit: () async {
        AppLogger.info('Application LOGESCO v2 initialized');
        try {
          final initService = Get.find<AppInitializationService>();
          await initService.initialize();
          AppLogger.info('App initialization service completed');
        } catch (e) {
          AppLogger.error('Error during app initialization', error: e);
          ErrorHandler.showError(e, context: 'App Initialization');
        }
      },
    );
  }
}
