import 'package:get/get.dart';
import 'dart:async';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import '../interfaces/i_subscription_manager.dart';
import '../interfaces/i_license_service.dart';
import '../interfaces/i_device_service.dart';
import '../interfaces/i_crypto_service.dart';
import '../../models/subscription_status.dart';
import '../../models/license_data.dart';
import '../../../../../core/config/app_config.dart';
import 'secure_time_service.dart';
import '../license_log.dart';
import '../license_key_backup.dart';
import '../trial_marker.dart';

/// Modes de dégradation de l'application
enum DegradationMode {
  normal,
  warning,
  urgentWarning,
  gracePeriod,
  blocked,
}

/// Niveaux de priorité des notifications
enum NotificationPriority {
  none,
  warning,
  urgent,
  critical,
  blocking,
}

/// Implémentation principale du gestionnaire d'abonnements
class SubscriptionManager implements ISubscriptionManager {
  final ILicenseService _licenseService;
  final IDeviceService _deviceService;
  final ICryptoService _cryptoService;
  final FlutterSecureStorage _secureStorage;
  final SecureTimeService _secureTimeService;

  // Clés de stockage sécurisé
  static const String _trialStartKey = 'trial_start_date';
  static const String _trialActiveKey = 'trial_active';
  /// Témoin « un essai a déjà été consommé sur ce poste » : n'est écrit qu'une fois, jamais remis à zéro sauf
  /// par resetLicenseData (support client). Empêche qu'un essai expiré soit relancé.
  static const String _trialEverUsedKey = 'trial_ever_used';
  static const String _lastValidationKey = 'last_validation';
  static const String _gracePeriodStartKey = 'grace_period_start';

  // Configuration
  static const int _trialDurationDays = 7;
  static const int _gracePeriodDays = 3;
  static const int _validationIntervalMinutes = 30;
  static const int _warningDaysThreshold = 3;
  static const int _urgentWarningDaysThreshold = 1;

  // Contrôleurs de stream
  final StreamController<SubscriptionStatus> _statusController = StreamController<SubscriptionStatus>.broadcast();

  // PLUS de timer périodique - tout fonctionne avec le cache

  // Cache du statut actuel avec optimisations
  SubscriptionStatus? _cachedStatus;
  DateTime? _lastCacheUpdate;
  // Un statut "non fiable" (issu d'une exception ou d'une absence de
  // licence qui pourrait venir d'un echec de lecture transitoire, ex.
  // machine lente) ne beneficie que du cache rapide (30s) — jamais des 5
  // minutes complets, pour ne pas bloquer l'appli sur un faux "non actif".
  bool _cachedStatusReliable = true;

  // Cache en mémoire pour les validations fréquentes
  final Map<String, dynamic> _validationCache = {};
  final Map<String, DateTime> _cacheTimestamps = {};

  // Configuration du cache
  static const int _cacheValidityMinutes = 5;
  static const int _fastCacheValiditySeconds = 30;

  /// Copie durable de la clé de licence (hors du coffre de Windows) : permet de restaurer la licence seule
  final LicenseKeyBackup _keyBackup;

  /// Second témoin de l'essai, hors du stockage sécurisé (voir trial_marker.dart)
  final TrialMarker _trialMarker;
  DateTime? _derniereRestauration;

  SubscriptionManager({
    required ILicenseService licenseService,
    required IDeviceService deviceService,
    required ICryptoService cryptoService,
    FlutterSecureStorage? secureStorage,
    SecureTimeService? secureTimeService,
    LicenseKeyBackup? keyBackup,
    TrialMarker? trialMarker,
  })  : _licenseService = licenseService,
        _deviceService = deviceService,
        _cryptoService = cryptoService,
        _secureStorage = secureStorage ?? const FlutterSecureStorage(),
        _secureTimeService = secureTimeService ?? SecureTimeService(),
        _keyBackup = keyBackup ?? LicenseKeyBackup(),
        _trialMarker = trialMarker ?? TrialMarker();

  @override
  Stream<SubscriptionStatus> get statusStream => _statusController.stream;

  /// Initie le service - NTP check uniquement ici
  @override
  Future<void> initialize() async {
    LicenseLog.log('démarrage', '──── démarrage de l\'application (vérification de licence) ────');
    try {
      // Initialiser le SecureTimeService (NTP check au démarrage UNIQUEMENT)
      await _secureTimeService.initialize();

      // Recoupe le stockage sécurisé et le témoin local : un des deux vidés ne doit pas redonner un essai neuf
      await _reconcilierTemoinEssai();

      // Vérifier si c'est le premier lancement
      final isFirstLaunch = await _isFirstLaunch();

      if (isFirstLaunch) {
        // Démarrer automatiquement la période d'essai
        await startTrialPeriod();
      } else {
        // Mettre à jour le statut de la période d'essai existante
        await updateTrialStatus();
      }

      // Effectuer une validation initiale (avec les données mises en cache)
      final status = await getCurrentStatus();
      LicenseLog.log('démarrage', 'statut initial: actif=${status.isActive}, type=${status.type.name}, jours restants=${status.remainingDays}, avertissements=${status.warnings.join(' | ')}');
      _updateStatus(status);

      // NE PAS démarrer de validations périodiques
      // Tout fonctionne avec le cache
    } catch (e) {
      LicenseLog.error('démarrage', 'erreur d\'initialisation', e);
      // En cas d'erreur, créer un statut d'erreur
      final errorStatus = SubscriptionStatus(
        isActive: false,
        type: SubscriptionType.trial,
        warnings: ['Erreur d\'initialisation: ${e.toString()}'],
      );
      _updateStatus(errorStatus);
    }
  }

  @override
  Future<SubscriptionStatus> getCurrentStatus() async {
    // Utiliser le cache rapide si très récent (moins de 30 secondes)
    if (_cachedStatus != null && _lastCacheUpdate != null) {
      final cacheAge = DateTime.now().difference(_lastCacheUpdate!);
      if (cacheAge.inSeconds < _fastCacheValiditySeconds) {
        return _cachedStatus!;
      }
      // Utiliser le cache normal si récent (moins de 5 minutes) — seulement
      // pour un statut fiable (voir _cachedStatusReliable).
      if (_cachedStatusReliable && cacheAge.inMinutes < _cacheValidityMinutes) {
        return _cachedStatus!;
      }
    }

    try {
      // Vérifier d'abord s'il y a une licence active
      var storedLicense = await _licenseService.getStoredLicense();

      // Aucune licence lue : avant de conclure « pas de licence » (et d'afficher l'écran de blocage), on tente de la
      // RESTAURER depuis la copie durable de la clé, en la revalidant complètement. Le coffre de Windows peut avoir
      // répondu mal ou avoir été vidé : la personne ne doit pas avoir à ressaisir sa clé pour ça.
      storedLicense ??= await _restaurerDepuisCopieDeCle();

      if (storedLicense != null) {
        return await _getSubscriptionStatus(storedLicense);
      }

      LicenseLog.log('statut', 'pas de licence stockée → vérification de la période d\'essai');
      // Sinon, vérifier la période d'essai
      final isTrialActive = await this.isTrialActive();
      if (isTrialActive) {
        final remainingDays = await getRemainingTrialDays();
        final warnings = _generateTrialWarnings(remainingDays);

        final status = SubscriptionStatus.trialActive(
          remainingDays: remainingDays,
          warnings: warnings,
        );

        _updateCachedStatus(status);
        return status;
      }

      // Aucun abonnement actif — peut aussi venir d'un echec de lecture
      // transitoire de la licence stockee (machine lente, plugin natif
      // lent) plutot que d'une reelle absence : ne pas figer ce verdict 5
      // minutes, seulement le cache rapide de 30s.
      LicenseLog.log('statut', 'RÉSULTAT: AUCUN ABONNEMENT ACTIF (pas de licence lisible et essai terminé/absent)');
      final expiredStatus = SubscriptionStatus(
        isActive: false,
        type: SubscriptionType.trial,
        remainingDays: 0,
        warnings: ['Aucun abonnement actif'],
      );

      _updateCachedStatus(expiredStatus, reliable: false);
      return expiredStatus;
    } catch (e) {
      LicenseLog.error('statut', 'RÉSULTAT: erreur de validation', e);
      final errorStatus = SubscriptionStatus(
        isActive: false,
        type: SubscriptionType.trial,
        warnings: ['Erreur de validation: ${e.toString()}'],
      );

      _updateCachedStatus(errorStatus, reliable: false);
      return errorStatus;
    }
  }

  @override
  Future<bool> activateLicense(String licenseKey) async {
    try {
      // Valider la clé de licence
      final validationResult = await _licenseService.validateLicense(licenseKey);

      if (!validationResult.isValid) {
        LicenseLog.log('activation', 'activation REFUSÉE: ${validationResult.error?.error.name} — ${validationResult.error?.message}');
        return false;
      }

      // Stocker la nouvelle licence (remplace toute licence existante)
      await _licenseService.storeLicense(validationResult.licenseData!);

      // Copie durable de la clé, hors du coffre de Windows : si la licence disparaît un jour du coffre, elle sera
      // restaurée seule (voir _restaurerDepuisCopieDeCle) au lieu de redemander la clé à la personne.
      final copie = await _keyBackup.save(licenseKey);
      LicenseLog.log('copie-cle', copie ? 'copie durable de la clé enregistrée' : 'copie durable de la clé NON enregistrée (dossier inaccessible)');

      // Enregistrer la date de première activation (pour la fenêtre de grâce NTP 7 jours)
      final existingActivation = await _secureTimeService.getFirstActivation();
      if (existingActivation == null) {
        await _secureTimeService.recordFirstActivation(DateTime.now());
      }

      // Désactiver la période d'essai (et la marquer comme consommée : sans licence, elle ne repart pas)
      await _secureStorage.write(key: _trialActiveKey, value: 'false');
      await _secureStorage.write(key: _trialEverUsedKey, value: 'true');
      await _reconcilierTemoinEssai();

      // Invalider TOUT le cache pour forcer le rechargement immédiat
      _invalidateCache();

      // Calculer et diffuser le nouveau statut immédiatement
      final newStatus = await _getSubscriptionStatus(validationResult.licenseData!);
      _updateStatus(newStatus);

      LicenseLog.log('activation', 'activation RÉUSSIE (type=${newStatus.type.name}, actif=${newStatus.isActive}, jours restants=${newStatus.remainingDays})');
      return true;
    } catch (e) {
      LicenseLog.error('activation', 'activation en ERREUR', e);
      return false;
    }
  }

  @override
  Future<void> startTrialPeriod() async {
    final now = DateTime.now();

    // Vérifier s'il y a déjà une licence active
    final storedLicense = await _licenseService.getStoredLicense();
    if (storedLicense != null) {
      // Il y a déjà une licence, ne pas démarrer d'essai
      return;
    }

    // Vérifier si une période d'essai est déjà active
    final isCurrentlyTrialActive = await isTrialActive();
    if (isCurrentlyTrialActive) {
      // Une période d'essai est déjà en cours
      return;
    }

    // Un seul essai par poste : si un essai a déjà été consommé (témoin posé, ou date de début présente sur une
    // installation antérieure au témoin), on ne le relance PAS.
    if (await _isTrialAlreadyUsed()) {
      LicenseLog.log('essai', 'nouvel essai refusé : un essai a déjà été consommé sur ce poste');
      return;
    }

    // Stocker la date de début d'essai
    await _secureStorage.write(
      key: _trialStartKey,
      value: now.toIso8601String(),
    );

    // Marquer l'essai comme actif, et comme consommé (ne pourra plus être relancé)
    await _secureStorage.write(key: _trialActiveKey, value: 'true');
    await _secureStorage.write(key: _trialEverUsedKey, value: 'true');
    await _trialMarker.save(now);

    // Nettoyer toute période de grâce précédente
    await _secureStorage.delete(key: _gracePeriodStartKey);

    // Mettre à jour le statut
    final status = SubscriptionStatus.trialActive(
      remainingDays: _trialDurationDays,
      warnings: ['subscription_trial_activated_days'.trParams({'days': '$_trialDurationDays'})],
    );

    _updateStatus(status);
  }

  @override
  Future<bool> isTrialActive() async {
    try {
      final trialActiveStr = await _secureStorage.read(key: _trialActiveKey);
      if (trialActiveStr != 'true') return false;

      final trialStartStr = await _secureStorage.read(key: _trialStartKey);
      if (trialStartStr == null) return false;

      final trialStart = DateTime.parse(trialStartStr);

      // Utiliser l'heure sécurisée — bloquer si manipulation détectée
      DateTime secureNow;
      bool manipulationDetected = false;
      try {
        final timeResult = await _secureTimeService.getSecureTime(throwOnManipulation: false);
        secureNow = timeResult.trustedTime;
        manipulationDetected = timeResult.isManipulationDetected;
      } catch (_) {
        secureNow = DateTime.now();
      }

      // Manipulation détectée → retourner false sans invalider définitivement
      // (peut être un faux positif dû au cache NTP mal initialisé)
      if (manipulationDetected) {
        return false;
      }

      // Retour en arrière : date actuelle avant le début de l'essai
      // On ne désactive pas définitivement — peut être un artefact de cache NTP mal initialisé
      if (secureNow.isBefore(trialStart)) {
        return false;
      }

      final daysSinceStart = secureNow.difference(trialStart).inDays;
      return daysSinceStart < _trialDurationDays;
    } catch (e) {
      return false;
    }
  }

  @override
  Future<int> getRemainingTrialDays() async {
    try {
      final trialStartStr = await _secureStorage.read(key: _trialStartKey);
      if (trialStartStr == null) return 0;

      final trialStart = DateTime.parse(trialStartStr);

      DateTime secureNow;
      bool manipulationDetected = false;
      try {
        final timeResult = await _secureTimeService.getSecureTime(throwOnManipulation: false);
        secureNow = timeResult.trustedTime;
        manipulationDetected = timeResult.isManipulationDetected;
      } catch (_) {
        secureNow = DateTime.now();
      }

      if (manipulationDetected || secureNow.isBefore(trialStart)) return 0;

      final daysSinceStart = secureNow.difference(trialStart).inDays;
      final remaining = _trialDurationDays - daysSinceStart;
      return remaining > 0 ? remaining : 0;
    } catch (e) {
      return 0;
    }
  }

  @override
  Future<DateTime?> getExpirationDate() async {
    try {
      final storedLicense = await _licenseService.getStoredLicense();
      if (storedLicense != null) {
        return storedLicense.expiresAt;
      }

      // Pour la période d'essai
      final trialStartStr = await _secureStorage.read(key: _trialStartKey);
      if (trialStartStr != null) {
        final trialStart = DateTime.parse(trialStartStr);
        return trialStart.add(Duration(days: _trialDurationDays));
      }

      return null;
    } catch (e) {
      return null;
    }
  }

  @override
  Future<void> performPeriodicValidation() async {
    await _executeWithErrorRecovery(() async {
      // Enregistrer l'heure de la dernière validation
      await _secureStorage.write(
        key: _lastValidationKey,
        value: DateTime.now().toIso8601String(),
      );

      // Nettoyer les entrées de cache expirées
      _cleanupExpiredCacheEntries();

      // Vérifier l'intégrité des licences stockées avec récupération
      await _executeWithErrorRecovery(
        () => _validateStoredLicenseIntegrity(),
        'validation intégrité licence',
      );

      // Mettre à jour le statut de la période d'essai si nécessaire
      await _executeWithErrorRecovery(
        () => updateTrialStatus(),
        'mise à jour statut essai',
      );

      // Obtenir le statut actuel
      final status = await getCurrentStatus();

      // Vérifier et appliquer les modes de dégradation
      await _executeWithErrorRecovery(
        () => _applyDegradationMode(status),
        'application mode dégradation',
      );

      // Vérifier si l'application doit être bloquée
      final shouldBlock = await shouldBlockApplication();

      if (shouldBlock && status.isActive) {
        // Forcer la mise à jour du statut si nécessaire
        final updatedStatus = SubscriptionStatus(
          isActive: false,
          type: status.type,
          expirationDate: status.expirationDate,
          remainingDays: 0,
          isInGracePeriod: status.isInGracePeriod,
          warnings: [...status.warnings, 'subscription_expired_title'.tr],
        );

        _updateStatus(updatedStatus);
      }

      // Nettoyer le cache si nécessaire
      await _cleanupExpiredCache();

      print(' [SubscriptionManager] Validation périodique terminée avec succès');
    }, 'validation périodique');
  }

  @override
  Future<bool> shouldBlockApplication() async {
    // Contrle de licence dÊtesactiv - ne jamais bloquer
    if (!AppConfig.enableLicenseControl) return false;

    const cacheKey = 'should_block_application';

    // Vérifier le cache rapide pour cette vérification critique
    if (_isValidCacheEntry(cacheKey, _fastCacheValiditySeconds)) {
      return _validationCache[cacheKey] as bool;
    }

    try {
      final status = await getCurrentStatus();

      bool shouldBlock = true;

      // Ne pas bloquer si l'abonnement est actif
      if (status.isActive) {
        shouldBlock = false;
      }
      // Vérifier la période de grâce
      else if (status.isInGracePeriod) {
        shouldBlock = false;
      }
      // Mode offline : ne pas bloquer si une licence est stockée localement
      // (même si le NTP était indisponible lors de la validation du statut)
      else if (_secureTimeService.isOfflineMode) {
        final storedLicense = await _licenseService.getStoredLicense();
        shouldBlock = storedLicense == null;
      }
      // Bloquer si aucun abonnement actif et pas de période de grâce
      else {
        shouldBlock = true;
      }

      // Mettre en cache le résultat
      _setCacheEntry(cacheKey, shouldBlock);

      return shouldBlock;
    } catch (e) {
      // En cas d'erreur, laisser travailler plutôt que de bloquer
      // C'est plus user-friendly, la validation se fera à la prochaine connexion
      return false;
    }
  }

  @override
  Future<List<String>> getExpirationNotifications() async {
    try {
      final status = await getCurrentStatus();
      final notifications = <String>[];

      if (!status.isActive) {
        if (status.isInGracePeriod) {
          final gracePeriodStart = await _getGracePeriodStart();
          if (gracePeriodStart != null) {
            final graceDaysRemaining = _gracePeriodDays - DateTime.now().difference(gracePeriodStart).inDays;
            if (graceDaysRemaining > 0) {
              notifications.add('subscription_periode_grace_jour_s_restant_s'.trParams({'graceDaysRemaining': '${graceDaysRemaining}'}));
            } else {
              notifications.add('subscription_periode_grace_expiree_activez_licence_immediatement'.tr);
            }
          } else {
            notifications.add('subscription_periode_grace_active_renouvelez_votre_abonnement'.tr);
          }
        } else {
          notifications.add('subscription_abonnement_expire_activez_licence_continuer'.tr);
        }
        return notifications;
      }

      final remainingDays = status.remainingDays ?? 0;
      final expirationDate = status.expirationDate;

      if (remainingDays <= _urgentWarningDaysThreshold) {
        if (remainingDays == 0) {
          notifications.add('subscription_critique_votre_abonnement_expire_aujourd_hui'.tr);
        } else {
          notifications.add('subscription_urgent_votre_abonnement_expire_dans_jour'.trParams({'remainingDays': '${remainingDays}'}));
        }

        if (expirationDate != null) {
          notifications.add('subscription_date_expiration'.trParams({'formatDate': '${_formatDate(expirationDate)}'}));
        }

        notifications.add('subscription_renouvelez_maintenant_eviter_interruption_service'.tr);
      } else if (remainingDays <= _warningDaysThreshold) {
        notifications.add('subscription_attention_votre_abonnement_expire_dans_jours'.trParams({'remainingDays': '${remainingDays}'}));

        if (expirationDate != null) {
          notifications.add('subscription_date_expiration'.trParams({'formatDate': '${_formatDate(expirationDate)}'}));
        }

        notifications.add('subscription_pensez_renouveler_votre_abonnement'.tr);
      }

      // Ajouter des notifications spécifiques au type d'abonnement
      if (status.type == SubscriptionType.trial && remainingDays <= 2) {
        notifications.add('subscription_fin_periode_essai_choisissez_votre_abonnement'.tr);
      }

      return notifications;
    } catch (e) {
      return ['subscription_notifications_check_error'.tr];
    }
  }

  /// Obtient les notifications critiques qui nécessitent une action immédiate
  Future<List<String>> getCriticalNotifications() async {
    try {
      final status = await getCurrentStatus();
      final notifications = <String>[];

      if (!status.isActive && !status.isInGracePeriod) {
        notifications.add('subscription_acces_bloque_activez_licence_continuer'.tr);
        return notifications;
      }

      if (status.isInGracePeriod) {
        notifications.add('subscription_periode_grace_renouvelez_immediatement'.tr);
        return notifications;
      }

      final remainingDays = status.remainingDays ?? 0;
      if (remainingDays == 0) {
        notifications.add('EXPIRATION AUJOURD\'HUI: Renouvelez maintenant');
      } else if (remainingDays == 1) {
        notifications.add('EXPIRATION DEMAIN: Action requise');
      }

      return notifications;
    } catch (e) {
      return ['subscription_license_system_critical_error'.tr];
    }
  }

  /// Vérifie si des notifications doivent être affichées
  Future<bool> shouldShowNotifications() async {
    final notifications = await getExpirationNotifications();
    return notifications.isNotEmpty;
  }

  /// Vérifie si des notifications critiques doivent être affichées
  Future<bool> shouldShowCriticalNotifications() async {
    final criticalNotifications = await getCriticalNotifications();
    return criticalNotifications.isNotEmpty;
  }

  /// Obtient le niveau de priorité des notifications
  Future<NotificationPriority> getNotificationPriority() async {
    try {
      final status = await getCurrentStatus();

      if (!status.isActive) {
        if (status.isInGracePeriod) {
          return NotificationPriority.critical;
        } else {
          return NotificationPriority.blocking;
        }
      }

      final remainingDays = status.remainingDays ?? 0;
      if (remainingDays <= _urgentWarningDaysThreshold) {
        return NotificationPriority.urgent;
      } else if (remainingDays <= _warningDaysThreshold) {
        return NotificationPriority.warning;
      }

      return NotificationPriority.none;
    } catch (e) {
      return NotificationPriority.critical;
    }
  }

  /// Marque une notification comme vue par l'utilisateur
  Future<void> markNotificationAsSeen(String notificationId) async {
    final seenNotifications = await _getSeenNotifications();
    seenNotifications.add(notificationId);

    await _secureStorage.write(
      key: 'seen_notifications',
      value: seenNotifications.join(','),
    );
  }

  /// Vérifie si une notification a déjà été vue
  Future<bool> isNotificationSeen(String notificationId) async {
    final seenNotifications = await _getSeenNotifications();
    return seenNotifications.contains(notificationId);
  }

  /// Nettoie les notifications vues anciennes
  Future<void> cleanupSeenNotifications() async {
    // Nettoyer les notifications vues de plus de 7 jours
    await _secureStorage.delete(key: 'seen_notifications');
  }

  /// Obtient les jours restants dans la période de grâce
  Future<int> getGracePeriodRemainingDays() async {
    final gracePeriodStart = await _getGracePeriodStart();
    if (gracePeriodStart == null) return 0;

    final daysSinceGraceStart = DateTime.now().difference(gracePeriodStart).inDays;
    final remaining = _gracePeriodDays - daysSinceGraceStart;
    return remaining > 0 ? remaining : 0;
  }

  /// Vérifie si la période d'essai peut être démarrée
  Future<bool> canStartTrial() async {
    final storedLicense = await _licenseService.getStoredLicense();
    final isCurrentlyTrialActive = await isTrialActive();

    // Un essai n'est possible que s'il n'y a ni licence, ni essai en cours, ni essai déjà consommé
    return storedLicense == null && !isCurrentlyTrialActive && !await _isTrialAlreadyUsed();
  }

  /// Obtient la date de début de la période d'essai
  Future<DateTime?> getTrialStartDate() async {
    try {
      final trialStartStr = await _secureStorage.read(key: _trialStartKey);
      return trialStartStr != null ? DateTime.parse(trialStartStr) : null;
    } catch (e) {
      return null;
    }
  }

  /// Obtient la date de fin de la période d'essai
  Future<DateTime?> getTrialEndDate() async {
    final startDate = await getTrialStartDate();
    return startDate?.add(Duration(days: _trialDurationDays));
  }

  /// Force l'expiration de la période d'essai
  Future<void> expireTrial() async {
    await _secureStorage.write(key: _trialActiveKey, value: 'false');
    await _secureStorage.write(key: _trialEverUsedKey, value: 'true');
    await _reconcilierTemoinEssai();

    // Mettre à jour le statut
    final expiredStatus = SubscriptionStatus(
      isActive: false,
      type: SubscriptionType.trial,
      remainingDays: 0,
      warnings: ['subscription_trial_expired'.tr],
    );

    _updateStatus(expiredStatus);
  }

  /// Gère la transition automatique vers l'abonnement payant
  Future<void> handleTrialToSubscriptionTransition() async {
    final isTrialActive = await this.isTrialActive();

    if (!isTrialActive) {
      // La période d'essai est expirée, vérifier s'il y a une licence
      final storedLicense = await _licenseService.getStoredLicense();

      if (storedLicense != null) {
        // Transition vers l'abonnement payant
        final newStatus = await _getSubscriptionStatus(storedLicense);
        _updateStatus(newStatus);
      } else {
        // Aucune licence, marquer comme expiré
        await expireTrial();
      }
    }
  }

  /// Vérifie et met à jour automatiquement le statut de la période d'essai
  Future<void> updateTrialStatus() async {
    final isTrialActive = await this.isTrialActive();

    if (isTrialActive) {
      final remainingDays = await getRemainingTrialDays();

      if (remainingDays <= 0) {
        // La période d'essai vient d'expirer
        await handleTrialToSubscriptionTransition();
      } else {
        // Mettre à jour le statut avec les jours restants
        final warnings = _generateTrialWarnings(remainingDays);
        final status = SubscriptionStatus.trialActive(
          remainingDays: remainingDays,
          warnings: warnings,
        );

        _updateStatus(status);
      }
    }
  }

  /// Vérifie l'intégrité de la licence stockée — SANS JAMAIS LA SUPPRIMER.
  ///
  /// Défaut corrigé : cette vérification (toutes les 30 minutes) EFFAÇAIT la licence et ses clés dès qu'une lecture
  /// ou la vérification échouait, même une seule fois et pour une panne passagère du stockage sécurisé de Windows
  /// (reproduit : un seul échec de lecture de la copie de sauvegarde suffisait). L'écran de blocage réapparaissait alors
  /// en plein travail, et la personne devait ressaisir sa clé.
  ///
  /// Maintenant :
  ///  - la vérification est retentée (3 essais) : une panne passagère ne compte pas ;
  ///  - si elle échoue toujours, la licence LISIBLE est réécrite (réparation de la copie de sauvegarde, de l'intégrité et de
  ///    l'empreinte d'appareil enregistrée) ; rien n'est supprimé ;
  ///  - si aucune licence n'est lisible, on tente de la restaurer depuis la copie durable de la clé ;
  ///  - chaque étape est journalisée : plus aucun effacement silencieux.
  Future<void> _validateStoredLicenseIntegrity() async {
    LicenseData? storedLicense;
    try {
      storedLicense = await _licenseService.getStoredLicense();
    } catch (e) {
      LicenseLog.error('intégrité', 'lecture de la licence en échec pendant la vérification périodique (rien n\'est supprimé)', e);
    }

    if (storedLicense == null) {
      await _restaurerDepuisCopieDeCle();
      return;
    }

    var valide = false;
    for (var essai = 1; essai <= 3 && !valide; essai++) {
      try {
        valide = await _licenseService.verifyLicenseIntegrity();
      } catch (e) {
        LicenseLog.error('intégrité', 'vérification d\'intégrité en exception (essai $essai/3)', e);
      }
      if (!valide && essai < 3) await Future.delayed(Duration(milliseconds: 300 * essai));
    }
    if (valide) return;

    LicenseLog.log('intégrité', 'vérification d\'intégrité en échec après 3 essais → AUCUNE suppression : réécriture de la licence lisible');
    try {
      await _licenseService.storeLicense(storedLicense);
      LicenseLog.log('intégrité', 'licence réécrite (sauvegarde, intégrité et empreinte remises à jour)');
    } catch (e) {
      LicenseLog.error('intégrité', 'réécriture de la licence impossible (la licence existante est conservée)', e);
    }
  }

  /// Restaure la licence depuis la copie durable de la clé, en la REVALIDANT complètement (signature, appareil,
  /// expiration : les mêmes contrôles qu'une activation). Une clé expirée ou liée à un autre appareil est refusée.
  /// Au plus une tentative par minute. Renvoie la licence restaurée, ou null.
  Future<LicenseData?> _restaurerDepuisCopieDeCle() async {
    final maintenant = DateTime.now();
    if (_derniereRestauration != null && maintenant.difference(_derniereRestauration!).inSeconds < 60) return null;
    _derniereRestauration = maintenant;

    try {
      final cle = await _keyBackup.load();
      if (cle == null) return null;

      final resultat = await _licenseService.validateLicense(cle);
      if (!resultat.isValid || resultat.licenseData == null) {
        LicenseLog.log('copie-cle', 'copie de la clé présente mais refusée à la revalidation : ${resultat.error?.error.name} — la licence n\'est pas restaurée');
        return null;
      }

      await _licenseService.storeLicense(resultat.licenseData!);
      _invalidateCache();
      LicenseLog.log('copie-cle', 'licence RESTAURÉE depuis la copie durable de la clé (type=${resultat.licenseData!.subscriptionType.name})');
      return resultat.licenseData;
    } catch (e) {
      LicenseLog.error('copie-cle', 'restauration depuis la copie de la clé en échec', e);
      return null;
    }
  }

  /// Applique les modes de dégradation selon le statut
  Future<void> _applyDegradationMode(SubscriptionStatus status) async {
    if (!status.isActive) {
      if (status.isInGracePeriod) {
        // Mode dégradé : fonctionnalités limitées
        await _setDegradationMode(DegradationMode.gracePeriod);
      } else {
        // Mode bloqué : lecture seule
        await _setDegradationMode(DegradationMode.blocked);
      }
    } else if (status.shouldShowUrgentWarning) {
      // Mode avertissement urgent
      await _setDegradationMode(DegradationMode.urgentWarning);
    } else if (status.shouldShowExpirationWarning) {
      // Mode avertissement
      await _setDegradationMode(DegradationMode.warning);
    } else {
      // Mode normal
      await _setDegradationMode(DegradationMode.normal);
    }
  }

  /// Définit le mode de dégradation actuel
  Future<void> _setDegradationMode(DegradationMode mode) async {
    await _secureStorage.write(
      key: 'degradation_mode',
      value: mode.toString(),
    );
  }

  /// Obtient le mode de dégradation actuel
  Future<DegradationMode> getDegradationMode() async {
    try {
      final modeStr = await _secureStorage.read(key: 'degradation_mode');
      if (modeStr != null) {
        return DegradationMode.values.firstWhere(
          (mode) => mode.toString() == modeStr,
          orElse: () => DegradationMode.normal,
        );
      }
      return DegradationMode.normal;
    } catch (e) {
      return DegradationMode.normal;
    }
  }

  /// Nettoie le cache expiré
  Future<void> _cleanupExpiredCache() async {
    if (_lastCacheUpdate != null) {
      final cacheAge = DateTime.now().difference(_lastCacheUpdate!);
      if (cacheAge.inHours > 1) {
        // Nettoyer le cache s'il est trop ancien
        _cachedStatus = null;
        _lastCacheUpdate = null;
      }
    }
  }

  /// Obtient la dernière validation effectuée
  Future<DateTime?> getLastValidationTime() async {
    try {
      final lastValidationStr = await _secureStorage.read(key: _lastValidationKey);
      return lastValidationStr != null ? DateTime.parse(lastValidationStr) : null;
    } catch (e) {
      return null;
    }
  }

  /// Vérifie si une validation périodique est nécessaire
  Future<bool> isPeriodicValidationDue() async {
    final lastValidation = await getLastValidationTime();
    if (lastValidation == null) return true;

    final timeSinceLastValidation = DateTime.now().difference(lastValidation);
    return timeSinceLastValidation.inMinutes >= _validationIntervalMinutes;
  }

  /// Force une validation immédiate
  Future<void> forceValidation() async {
    await performPeriodicValidation();
  }

  // Méthodes d'aide privées

  /// Formate une date pour l'affichage
  String _formatDate(DateTime date) {
    return '${date.day.toString().padLeft(2, '0')}/${date.month.toString().padLeft(2, '0')}/${date.year}';
  }

  /// Obtient la liste des notifications vues
  Future<List<String>> _getSeenNotifications() async {
    try {
      final seenStr = await _secureStorage.read(key: 'seen_notifications');
      if (seenStr != null && seenStr.isNotEmpty) {
        return seenStr.split(',');
      }
      return [];
    } catch (e) {
      return [];
    }
  }

  @override
  Future<void> dispose() async {
    await _statusController.close();
  }

  // Méthodes privées

  Future<bool> _isFirstLaunch() async {
    final trialStartStr = await _secureStorage.read(key: _trialStartKey);
    final storedLicense = await _licenseService.getStoredLicense();

    // Témoin « essai déjà consommé » présent : ce n'est plus un premier lancement, même si la date de début a disparu
    final dejaUtilise = await _secureStorage.read(key: _trialEverUsedKey) == 'true';

    return trialStartStr == null && storedLicense == null && !dejaUtilise;
  }

  /// Un essai a déjà été consommé sur ce poste : témoin posé, ou date de début présente (installations
  /// antérieures à l'introduction du témoin).
  Future<bool> _isTrialAlreadyUsed() async {
    if (await _secureStorage.read(key: _trialEverUsedKey) == 'true') return true;
    if (await _secureStorage.read(key: _trialStartKey) != null) return true;
    return await _trialMarker.load() != null;
  }

  /// Recoupe les deux témoins de l'essai (stockage sécurisé + fichier local) pour qu'en vider un seul ne redonne
  /// pas 7 jours : le témoin qui reste restaure l'autre, avec la date de début la PLUS ANCIENNE des deux.
  Future<void> _reconcilierTemoinEssai() async {
    try {
      final marqueur = await _trialMarker.load();
      final debutSecureStr = await _secureStorage.read(key: _trialStartKey);
      final debutSecure = debutSecureStr == null ? null : DateTime.tryParse(debutSecureStr);

      if (marqueur == null && debutSecure == null) return; // jamais d'essai sur ce poste

      final debut = (marqueur != null && debutSecure != null) ? (marqueur.isBefore(debutSecure) ? marqueur : debutSecure) : (marqueur ?? debutSecure!);

      if (debutSecure == null || debut.isBefore(debutSecure)) {
        LicenseLog.log('essai', 'date de début d\'essai restaurée depuis le témoin local ($debut)');
        await _secureStorage.write(key: _trialStartKey, value: debut.toIso8601String());
        // Actif : isTrialActive() compare ensuite la date aux 7 jours, il expirera donc normalement
        await _secureStorage.write(key: _trialActiveKey, value: 'true');
      }
      if (await _secureStorage.read(key: _trialEverUsedKey) != 'true') {
        await _secureStorage.write(key: _trialEverUsedKey, value: 'true');
      }
      if (marqueur == null || debut.isBefore(marqueur)) {
        await _trialMarker.save(debut);
      }
    } catch (e) {
      LicenseLog.error('essai', 'recoupement des témoins d\'essai en échec', e);
    }
  }

  void _startPeriodicValidation() {
    // DÉSACTIVÉ - Plus de validations périodiques
    // Tout fonctionne avec le cache depuis l'initialization
  }

  Future<SubscriptionStatus> _getSubscriptionStatus(LicenseData license) async {
    // Cas spécial : licence à vie
    if (license.subscriptionType == SubscriptionType.lifetime) {
      final status = SubscriptionStatus(
        isActive: true,
        type: SubscriptionType.lifetime,
        expirationDate: null,
        remainingDays: null,
        warnings: [],
      );
      _updateCachedStatus(status);
      return status;
    }

    // Obtenir l'heure sécurisée — bloquer si manipulation détectée
    DateTime secureNow;
    bool manipulationDetected = false;
    try {
      final timeResult = await _secureTimeService.getSecureTime(throwOnManipulation: false);
      secureNow = timeResult.trustedTime;
      manipulationDetected = timeResult.isManipulationDetected;
    } catch (_) {
      secureNow = DateTime.now();
    }

    LicenseLog.log('statut', 'licence type=${license.subscriptionType.name} expire=${license.expiresAt.toIso8601String()} | heure de référence=${secureNow.toIso8601String()} | horloge système=${DateTime.now().toIso8601String()} | manipulation=$manipulationDetected');

    // Si manipulation détectée, bloquer immédiatement
    if (manipulationDetected) {
      LicenseLog.log('statut', 'RÉSULTAT: BLOQUÉ — manipulation de la date système détectée');
      return SubscriptionStatus(
        isActive: false,
        type: license.subscriptionType,
        expirationDate: license.expiresAt,
        remainingDays: 0,
        isInGracePeriod: false,
        warnings: ['subscription_system_date_tampered'.tr],
      );
    }

    final isExpired = license.isExpiredSecure(secureNow);
    final isInGracePeriod = license.isInGracePeriodSecure(secureNow);
    final remainingDays = license.remainingDaysSecure(secureNow);

    List<String> warnings = [];

    if (isExpired) {
      LicenseLog.log('statut', 'RÉSULTAT: licence EXPIRÉE (période de grâce=$isInGracePeriod)');
      if (isInGracePeriod) {
        warnings.add('subscription_grace_period_active'.tr);
        final gracePeriodStart = await _getGracePeriodStart();
        if (gracePeriodStart == null) {
          await _setGracePeriodStart(license.expiresAt);
        }
      } else {
        warnings.add('subscription_expired_title'.tr);
      }

      return SubscriptionStatus.expired(
        type: license.subscriptionType,
        expirationDate: license.expiresAt,
        isInGracePeriod: isInGracePeriod,
        warnings: warnings,
      );
    }

    LicenseLog.log('statut', 'RÉSULTAT: licence ACTIVE, $remainingDays jour(s) restant(s)');
    if (remainingDays <= _urgentWarningDaysThreshold) {
      warnings.add('subscription_expiration_imminente_dans_jour_s'.trParams({'remainingDays': '${remainingDays}'}));
    } else if (remainingDays <= _warningDaysThreshold) {
      warnings.add('subscription_expiration_dans_jours'.trParams({'remainingDays': '${remainingDays}'}));
    }

    final status = SubscriptionStatus.subscriptionActive(
      type: license.subscriptionType,
      expirationDate: license.expiresAt,
      remainingDays: remainingDays,
      warnings: warnings,
    );

    _updateCachedStatus(status);
    return status;
  }

  List<String> _generateTrialWarnings(int remainingDays) {
    final warnings = <String>[];

    if (remainingDays <= _urgentWarningDaysThreshold) {
      warnings.add('subscription_periode_essai_expire_dans_jour_s'.trParams({'remainingDays': '${remainingDays}'}));
    } else if (remainingDays <= _warningDaysThreshold) {
      warnings.add('subscription_periode_essai_expire_dans_jours'.trParams({'remainingDays': '${remainingDays}'}));
    }

    return warnings;
  }

  void _updateStatus(SubscriptionStatus status) {
    _updateCachedStatus(status);
    _statusController.add(status);
  }

  void _updateCachedStatus(SubscriptionStatus status, {bool reliable = true}) {
    _cachedStatus = status;
    _lastCacheUpdate = DateTime.now();
    _cachedStatusReliable = reliable;
  }

  Future<DateTime?> _getGracePeriodStart() async {
    try {
      final gracePeriodStartStr = await _secureStorage.read(key: _gracePeriodStartKey);
      return gracePeriodStartStr != null ? DateTime.parse(gracePeriodStartStr) : null;
    } catch (e) {
      return null;
    }
  }

  Future<void> _setGracePeriodStart(DateTime expirationDate) async {
    await _secureStorage.write(
      key: _gracePeriodStartKey,
      value: expirationDate.toIso8601String(),
    );
  }

  // Méthodes de gestion du cache en mémoire

  /// Vérifie si une entrée de cache est valide
  bool _isValidCacheEntry(String key, int validitySeconds) {
    if (!_cacheTimestamps.containsKey(key)) return false;

    final age = DateTime.now().difference(_cacheTimestamps[key]!).inSeconds;
    return age < validitySeconds;
  }

  /// Définit une entrée dans le cache
  void _setCacheEntry(String key, dynamic value) {
    _validationCache[key] = value;
    _cacheTimestamps[key] = DateTime.now();
  }

  void _cleanupExpiredCacheEntries() {
    final now = DateTime.now();
    final expiredKeys = <String>[];

    for (final entry in _cacheTimestamps.entries) {
      final age = now.difference(entry.value);
      if (age.inMinutes > _cacheValidityMinutes) {
        expiredKeys.add(entry.key);
      }
    }

    for (final key in expiredKeys) {
      _validationCache.remove(key);
      _cacheTimestamps.remove(key);
    }
  }

  /// Invalide tout le cache
  void _invalidateCache() {
    _validationCache.clear();
    _cacheTimestamps.clear();
    _cachedStatus = null;
    _lastCacheUpdate = null;
  }

  /// Gestion robuste des erreurs avec récupération automatique
  Future<T?> _executeWithErrorRecovery<T>(Future<T> Function() operation, String operationName, {T? fallbackValue}) async {
    try {
      return await operation();
    } catch (e) {
      print(' [SubscriptionManager] Erreur $operationName: $e');

      // Tentative de récupération automatique
      try {
        print('');

        // Nettoyer le cache en cas d'erreur
        _invalidateCache();

        // Réessayer une fois
        await Future.delayed(const Duration(milliseconds: 500));
        return await operation();
      } catch (recoveryError) {
        print(' [SubscriptionManager] Échec de récupération pour $operationName: $recoveryError');

        // Retourner la valeur de fallback si disponible
        if (fallbackValue != null) {
          return fallbackValue;
        }

        // Créer un statut d'erreur sécurisé
        if (T == SubscriptionStatus) {
          return SubscriptionStatus(
            isActive: false,
            type: SubscriptionType.trial,
            warnings: ['Erreur système: $operationName'],
          ) as T;
        }

        rethrow;
      }
    }
  }

  /// Récupère la licence actuellement active
  @override
  Future<LicenseData?> getCurrentLicense() async {
    try {
      return await _licenseService.getStoredLicense();
    } catch (e) {
      return null;
    }
  }

  /// Récupère l'empreinte de l'appareil
  @override
  Future<String> getDeviceFingerprint() async {
    return await _deviceService.generateDeviceFingerprint();
  }

  /// Réinitialise complètement la licence et la période d'essai
  /// Êtes️ ATTENTION: Cette méthode supprime toutes les données de licence
  /// À utiliser uniquement pour les tests ou le support client
  Future<void> resetLicenseData() async {
    try {
      print('');

      // Supprimer la licence stockée
      await _licenseService.revokeLicense();

      // ... et sa copie durable : une réinitialisation VOULUE ne doit pas être annulée par la restauration automatique
      await _keyBackup.clear();
      LicenseLog.log('copie-cle', 'réinitialisation explicite : copie durable de la clé supprimée');

      // Supprimer les données de période d'essai
      await _secureStorage.delete(key: _trialStartKey);
      await _secureStorage.delete(key: _trialActiveKey);
      await _secureStorage.delete(key: _trialEverUsedKey);
      await _trialMarker.clear();

      // Supprimer les données de validation
      await _secureStorage.delete(key: _lastValidationKey);
      await _secureStorage.delete(key: _gracePeriodStartKey);

      // Supprimer le cache
      await _secureStorage.delete(key: 'degradation_mode');
      await _secureStorage.delete(key: 'seen_notifications');

      // Invalider le cache en mémoire
      _cachedStatus = null;
      _lastCacheUpdate = null;
      _validationCache.clear();
      _cacheTimestamps.clear();

      print(' Réinitialisation terminée');

      // mettre un statut vide
      final emptyStatus = SubscriptionStatus(
        isActive: false,
        type: SubscriptionType.trial,
        remainingDays: 0,
        warnings: ['subscription_license_reset'.tr],
      );
      _statusController.add(emptyStatus);

      print('🔄 Réinitialisation de l\'application pour démarrer une nouvelle période d\'essai');
    } catch (e) {
      print(' Erreur lors de la réinitialisation: $e');
      rethrow;
    }
  }
}
