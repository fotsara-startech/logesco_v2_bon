import '../core/config/app_config.dart';

class CloudConfig {
  /// Même adresse que le reste de l'application (AppConfig) : celle de la compilation (BASE_URL) ou celle que l'utilisateur
  /// a choisie sur l'écran de connexion. Elle était auparavant lue dans une autre variable de compilation (API_URL), de sorte que
  /// les écrans passant par ApiClient visaient localhost sur le web et le mobile.
  static String get apiBaseUrl => AppConfig.currentBaseUrl;

  static String get apiHealthUrl => '${AppConfig.currentBaseUrl.replaceAll('/api/v1', '')}/api/health';

  static const Duration connectionTimeout = Duration(seconds: 30);
  static const Duration receiveTimeout = Duration(seconds: 30);

  // Configuration pour déploiement cloud
  static const bool isCloudDeployment = true;
  static const bool enableOfflineMode = false;

  // Paramètres de reconnexion automatique
  static const int maxRetryAttempts = 3;
  static const Duration retryDelay = Duration(seconds: 2);

  // Configuration de stockage cloud
  static const String cloudStoragePrefix = 'logesco_cloud_';

  // Paramètres d'interface pour web
  static const double minViewportWidth = 768;
  static const double minViewportHeight = 600;

  // Configuration de sécurité
  static const bool enableCSRFProtection = true;
  static const bool enableSecureStorage = true;

  // Configuration de performance
  static const bool enableCaching = true;
  static const Duration cacheTimeout = Duration(minutes: 5);

  // Configuration de monitoring
  static const bool enableAnalytics = true;
  static const bool enableErrorReporting = true;
}
