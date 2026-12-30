import 'dart:io';
import 'package:flutter/foundation.dart';
import 'package:get_storage/get_storage.dart';

/// Configuration centralisée de l'application LOGESCO
/// Les paramètres de déploiement sont injectés via --dart-define au moment du build.
/// Utiliser le script build.ps1 pour construire l'application.
class AppConfig {
  // ============================================================================
  // 1. MODE DE DÉPLOIEMENT
  // ============================================================================

  /// Mode client (true) ou serveur local (false)
  /// Injecté via --dart-define=IS_CLIENT_MODE=true
  static const bool isClientMode = bool.fromEnvironment('IS_CLIENT_MODE', defaultValue: false);

  // ============================================================================
  // 2. DÉTECTION PLATEFORME
  // ============================================================================

  /// Retourne true si la version web
  static bool get isWeb => kIsWeb;

  /// Retourne true si la version desktop (Windows, Mac, Linux)
  static bool get isDesktop => !kIsWeb && (Platform.isWindows || Platform.isMacOS || Platform.isLinux);

  /// Retourne true si la version mobile (iOS, Android)
  static bool get isMobile => !kIsWeb && (Platform.isAndroid || Platform.isIOS);

  // ============================================================================
  // 3. CONFIGURATION DU SERVEUR
  // ============================================================================

  static const String _localhostUrl = 'http://localhost:8080/api/v1';

  /// URL de base injectée via --dart-define=BASE_URL=http://192.168.x.x:8080/api/v1
  static const String _definedBaseUrl = String.fromEnvironment('BASE_URL', defaultValue: _localhostUrl);

  /// Alias statique pour compatibilité avec les services existants
  static String get baseUrl => _customBaseUrl;

  /// URL de base dynamique (modifiable au runtime via setBaseUrl)
  static String _customBaseUrl = _definedBaseUrl;

  /// Retourne l'URL de base actuelle
  static String get currentBaseUrl => _customBaseUrl;

  /// Définit une URL de base personnalisée
  static void setBaseUrl(String url) {
    _customBaseUrl = url;
  }

  /// Réinitialise l'URL à la valeur définie au build
  static void resetBaseUrl() {
    _customBaseUrl = _definedBaseUrl;
  }

  // ── Adresse du serveur choisie par l'utilisateur (versions clientes) ─────────────────────────────────────────────

  static const String _serverUrlKey = 'logesco_server_url';

  /// L'utilisateur peut choisir le serveur depuis l'écran de connexion : web, mobile, et poste de bureau en mode client.
  /// Un poste de bureau « serveur local » héberge son propre serveur : rien à configurer.
  static bool get canConfigureServer => isWeb || isMobile || isClientMode;

  /// Adresse définie à la compilation (valeur de repli quand l'utilisateur n'en a pas choisi)
  static String get defaultBaseUrl => _definedBaseUrl;

  /// L'utilisateur a choisi une adresse différente de celle de la compilation
  static bool get hasCustomServer => _customBaseUrl != _definedBaseUrl;

  /// Relit l'adresse enregistrée au lancement de l'application (sans effet sur un poste serveur local)
  static Future<void> loadSavedServer() async {
    if (!canConfigureServer) return;
    try {
      final saved = GetStorage().read<String>(_serverUrlKey);
      if (saved != null && saved.isNotEmpty) _customBaseUrl = saved;
    } catch (_) {/* stockage indisponible : adresse de la compilation */}
  }

  /// Adopte [url] (adresse d'API complète, déjà normalisée) et la mémorise pour les lancements suivants
  static Future<void> saveServer(String url) async {
    _customBaseUrl = url;
    try {
      await GetStorage().write(_serverUrlKey, url);
    } catch (_) {/* adresse active pour cette session au moins */}
  }

  /// Revient à l'adresse de la compilation et oublie le choix de l'utilisateur
  static Future<void> resetServer() async {
    _customBaseUrl = _definedBaseUrl;
    try {
      await GetStorage().remove(_serverUrlKey);
    } catch (_) {}
  }

  /// Contrôle des licences activé UNIQUEMENT sur desktop
  /// Web: toujours désactivé (freemium)
  /// Desktop: activé par défaut (peut être override via --dart-define=ENABLE_LICENSE_CONTROL=false)
  /// Mobile: activé par défaut
  ///
  /// IMPORTANT: doit être `static const` pour que bool.fromEnvironment soit
  /// évalué au compile-time et reflète correctement le --dart-define passé au build.
  static const bool _licenseControlDefined = bool.fromEnvironment('ENABLE_LICENSE_CONTROL', defaultValue: true);

  static bool get enableLicenseControl {
    // Sur web: licence toujours désactivée
    if (isWeb) return false;
    return _licenseControlDefined;
  }

  // ============================================================================
  // 4. CONFIGURATION DE DÉVELOPPEMENT
  // ============================================================================

  static const bool isDevelopmentMode = bool.fromEnvironment('DEV_MODE', defaultValue: false);
  static const bool bypassAuth = bool.fromEnvironment('BYPASS_AUTH', defaultValue: false);
  static const bool useMockServices = false;
  static const bool enableLogging = true;
  static const bool useTestData = false;

  // ============================================================================
  // 5. TIMEOUTS
  // ============================================================================

  static const Duration connectTimeout = Duration(seconds: 30);
  static const Duration receiveTimeout = Duration(seconds: 30);
  static const Duration requestTimeout = Duration(seconds: 30);

  // ============================================================================
  // 6. ENDPOINTS API
  // ============================================================================

  static const String authEndpoint = '/auth';
  static const String productsEndpoint = '/products';
  static const String inventoryEndpoint = '/inventory';
  static const String customersEndpoint = '/customers';
  static const String suppliersEndpoint = '/suppliers';
  static const String salesEndpoint = '/sales';
  static const String procurementEndpoint = '/procurement';
  static const String accountsEndpoint = '/accounts';
  static const String companyEndpoint = '/company';
  static const String financialMovementsEndpoint = '/financial-movements';
  static const String movementCategoriesEndpoint = '/movement-categories';
  static const String proformaEndpoint = '/proformas';

  // ============================================================================
  // 7. PAGINATION
  // ============================================================================

  static const int defaultPageSize = 20;
  static const int maxPageSize = 100;

  // ============================================================================
  // 8. RECHERCHE
  // ============================================================================

  static const Duration searchDebounceDelay = Duration(milliseconds: 500);

  // ============================================================================
  // 9. MESSAGES
  // ============================================================================

  static const String defaultErrorMessage = 'Une erreur inattendue s\'est produite';
  static const String noInternetMessage = 'Pas de connexion internet';

  // ============================================================================
  // 10. HEADERS HTTP
  // ============================================================================

  static Map<String, String> get defaultHeaders => {
        'Content-Type': 'application/json',
        'Accept': 'application/json',
        'User-Agent': 'LOGESCO-Mobile/1.0.0',
      };

  // ============================================================================
  // 11. LOGGING
  // ============================================================================

  static const bool isDevelopment = bool.fromEnvironment('DEV_MODE', defaultValue: false);

  // ============================================================================
  // 12. ROUTES
  // ============================================================================

  static String get initialRoute {
    if (isDevelopmentMode && bypassAuth) {
      return '/dashboard';
    }
    return '/';
  }
}
